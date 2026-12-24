import AppKit
import Combine
import NotchIslandCore

/// While music plays, the lamps that are on take the colours of its cover; a minute after it stops
/// (or when the mode is turned off) they go back to what they were.
@MainActor
final class RoomLight {
    static let shared = RoomLight()

    private let home = SmartHomeController.shared
    private let settings = AppSettings.shared
    /// What each lamp was before the music, and the colour it was given.
    /// Kept on disk: the app may be updated or restarted while the room is coloured.
    private var painted = UserDefaults.standard.data(forKey: RoomLight.key)
        .flatMap { try? JSONDecoder().decode([String: CoverLight.Painted].self, from: $0) } ?? [:] {
        didSet {
            guard painted != oldValue else { return }
            UserDefaults.standard.set(painted.isEmpty ? nil : try? JSONEncoder().encode(painted), forKey: Self.key)
        }
    }
    private static let key = "paintedLamps"
    private var lastTrack: String?
    private var pending: Task<Void, Never>?
    private var watching: [AnyCancellable] = []
    private weak var model: IslandModel?
    static let restoreAfter = 60.0

    func attach(_ model: IslandModel) {
        self.model = model
        watching = [
            model.$artwork.combineLatest(model.$nowPlaying.map { $0?.isPlaying == true }.removeDuplicates())
                .debounce(for: .seconds(1.2), scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.update() },
            settings.$coverLight.dropFirst().sink { [weak self] on in
                Task { @MainActor in on ? self?.update(force: true) : self?.restore() }
            },
        ]
        // Turned off or restarted before the lamps went back.
        if !settings.coverLight, !painted.isEmpty { restore() }
    }

    private func update(force: Bool = false) {
        guard settings.coverLight, home.loggedIn, let model else { return }
        let playing = model.nowPlaying?.isPlaying == true
        pending?.cancel()
        if playing {
            let track = model.nowPlaying.map { "\($0.artist)\u{1}\($0.title)" }
            guard force || track != lastTrack || painted.isEmpty, let cover = model.artwork else { return }
            lastTrack = track
            pending = Task { await paint(cover) }
        } else if !painted.isEmpty {
            pending = Task {
                try? await Task.sleep(for: .seconds(Self.restoreAfter))
                guard !Task.isCancelled else { return }
                await restoreNow()
            }
        }
    }

    private func paint(_ cover: NSImage) async {
        guard let pixels = CoverPalette.pixels(of: cover) else { return }
        let hues = CoverLight.hues(from: pixels)
        guard !hues.isEmpty, let lamps = try? await home.yandex.snapshot().lamps, !Task.isCancelled else { return }
        let commands = CoverLight.paint(lamps, with: hues)
        for (id, action) in commands {
            guard case let .hsv(h, s, _) = action else { continue }
            let was = painted[id]?.was ?? lamps.first { $0.id == id }?.color
            painted[id] = CoverLight.Painted(was: was, hue: CoverLight.Hue(h: h, s: s))
        }
        debugLog("room light: \(hues.map { "\($0.h)/\($0.s)" }) → \(commands.count) lamps")
        home.apply(commands, byHand: false)
    }

    private func restore() {
        pending?.cancel()
        pending = Task { await restoreNow() }
    }

    private func restoreNow() async {
        guard !painted.isEmpty, let lamps = try? await home.yandex.snapshot().lamps else { return }
        let commands = painted.compactMap { id, record -> (lampID: String, action: LampAction)? in
            guard let was = record.was, let lamp = lamps.first(where: { $0.id == id }),
                  let action = CoverLight.restore(lamp, was: was, painted: record.hue) else { return nil }
            return (id, action)
        }
        painted = [:]
        lastTrack = nil
        debugLog("room light: back for \(commands.count) lamps")
        home.apply(commands, byHand: false)
    }
}
