import AppKit
import NotchIslandCore
import SwiftUI

/// Experiment, not part of the app: `NotchIsland --lock-prototype [--level 400]` waits for the Mac to be locked and
/// shows the cover and the words of the playing song over the lock screen, then quits after unlocking.
/// `--probe` checks, without locking, that macOS accepts such a window; `--picture <file> <cover>` draws the design.
///
/// The public API has no window above the lock screen. This uses SkyLight's private spaces: a space of its own
/// with a level above the lock screen's. Apple may change or close it in any update.
@MainActor
enum LockScreenPrototype {
    static func runIfRequested() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--picture"), i + 2 < args.count { picture(args[i + 1], cover: args[i + 2]) }
        guard args.contains("--lock-prototype") else { return }
        NSApplication.shared.setActivationPolicy(.accessory)
        let level = args.firstIndex(of: "--level").flatMap { $0 + 1 < args.count ? Int32(args[$0 + 1]) : nil } ?? 400
        let run = LockScreenRun(level: level)
        if args.contains("--probe") { run.probe() } else { run.wait() }
        NSApp.run()
    }

    private static func picture(_ path: String, cover: String) {
        let state = LockScreenState()
        state.title = "Название трека"
        state.artist = "Исполнитель"
        state.cover = NSImage(contentsOfFile: cover)
        state.lines = ["Строка, которая уже прозвучала", "Строка, которую поют прямо сейчас", "Следующая строка песни"]
        let renderer = ImageRenderer(content: LockScreenView(state: state).frame(width: 1058, height: 420).background(Color(white: 0.16)))
        renderer.scale = 1
        if let cg = renderer.cgImage {
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        exit(0)
    }
}

private final class LockScreenState: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var cover: NSImage?
    /// Previous, current and next line.
    @Published var lines = ["", "", ""]
}

private struct LockScreenView: View {
    @ObservedObject var state: LockScreenState

    var body: some View {
        HStack(spacing: 36) {
            if let cover = state.cover {
                Image(nsImage: cover).resizable().aspectRatio(contentMode: .fill).frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(state.lines[0]).font(.system(size: 20, weight: .medium)).opacity(0.45)
                Text(state.lines[1]).font(.system(size: 32, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    .id(state.lines[1]).transition(.push(from: .bottom).combined(with: .opacity))
                Text(state.lines[2]).font(.system(size: 20, weight: .medium)).opacity(0.45)
                Text([state.title, state.artist].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 14)).opacity(0.6).padding(.top, 10)
            }
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 90)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if let cover = state.cover {
                Image(nsImage: cover).resizable().blur(radius: 60).opacity(0.75).overlay(Color.black.opacity(0.35))
                    .mask(RoundedRectangle(cornerRadius: 90).padding(50).blur(radius: 36))
            }
        }
        .animation(.spring(duration: 0.5, bounce: 0.15), value: state.lines)
    }
}

@MainActor
private final class LockScreenRun {
    private let media = MediaService()
    private let state = LockScreenState()
    private let sky: SkySpace?
    private var window: NSWindow?
    private var playing: NowPlaying?
    private var key: String?
    private var lyrics: SyncedLyrics?
    private var timers: [Timer] = []
    private var wasLocked = false

    init(level: Int32) {
        sky = SkySpace(level: level)
        debugLog("lock prototype: \(sky == nil ? "private functions are missing" : "space created, level \(level)")")
    }

    func wait() {
        guard sky != nil else { exit(1) }
        let session = DistributedNotificationCenter.default()
        session.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show() }
        }
        session.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wasLocked else { return }
                debugLog("lock prototype: unlocked, quitting")
                self.window?.orderOut(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
            }
        }
        // Forgotten and never locked.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15 * 60) { [weak self] in if self?.wasLocked != true { exit(0) } }
    }

    func probe() {
        place(alpha: 0.01)
        poll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [self] in report("probe"); exit(0) }
    }

    private func show() {
        wasLocked = true
        place(alpha: 1)
        poll()
        let polling = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        let ticking = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timers = [polling, ticking]
        timers.forEach { RunLoop.main.add($0, forMode: .common) }
        for delay in [1.0, 4.0] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.report("locked +\(Int(delay)) s") } }
    }

    /// The middle of the screen: the clock above and the password field below stay free.
    private func place(alpha: CGFloat) {
        guard let screen = NSScreen.main, let sky else { return }
        let size = CGSize(width: screen.frame.width * 0.7, height: min(420, screen.frame.height * 0.42))
        let frame = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2, width: size.width, height: size.height)
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.alphaValue = alpha
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: LockScreenView(state: state))
        w.orderFrontRegardless()
        sky.add(w)
        window = w
    }

    private func report(_ moment: String) {
        guard let window else { return }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = list.firstIndex { $0[kCGWindowNumber as String] as? Int == window.windowNumber }
        let login = list.firstIndex { $0[kCGWindowOwnerName as String] as? String == "loginwindow" }
        debugLog("lock prototype, \(moment): in our space \(sky?.holds(window) ?? false), on screen \(mine != nil), visible \(window.occlusionState.contains(.visible)), "
                 + "place in front-to-back order \(mine ?? -1), lock screen's \(login ?? -1), track \(playing != nil), words \(lyrics != nil)")
    }

    private func poll() {
        media.fetchAsync { [weak self] poll in
            MainActor.assumeIsolated {
                guard let self, let np = poll.nowPlaying, np.source != .youtube else { return }
                self.playing = np
                guard np.trackKey != self.key else { return }
                self.key = np.trackKey
                self.lyrics = nil
                (self.state.title, self.state.artist, self.state.lines) = (np.title, np.artist, ["", "", ""])
                self.media.loadArtwork(for: np) { image in
                    MainActor.assumeIsolated { if self.key == np.trackKey { self.state.cover = image } }
                }
                Task {
                    let found = await LyricsService.words(for: np)
                    if self.key == np.trackKey { self.lyrics = found }
                }
            }
        }
    }

    private func tick() {
        guard let lyrics, let playing else { return }
        let now = playing.position(at: Date()), lines = lyrics.lines.filter { !$0.text.isEmpty }
        let i = lines.lastIndex { $0.time <= now } ?? -1
        let text = { (n: Int) in lines.indices.contains(n) ? lines[n].text : "" }
        let new = [text(i - 1), text(i), text(i + 1)]
        if new != state.lines { state.lines = new }
    }
}

/// A space of our own, above the lock screen's (its level is said to be 300).
private final class SkySpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let connection: Int32, space: UInt64
    private let addWindows: Add

    init?(level: Int32) {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let connection = dlsym(lib, "SLSMainConnectionID"), let create = dlsym(lib, "SLSSpaceCreate"),
              let setLevel = dlsym(lib, "SLSSpaceSetAbsoluteLevel"), let show = dlsym(lib, "SLSShowSpaces"),
              let add = dlsym(lib, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        self.connection = unsafeBitCast(connection, to: Connection.self)()
        space = unsafeBitCast(create, to: Create.self)(self.connection, 1, nil)
        addWindows = unsafeBitCast(add, to: Add.self)
        guard space != 0 else { return nil }
        let leveled = unsafeBitCast(setLevel, to: SetLevel.self)(self.connection, space, level)
        guard leveled == 0 else { return nil }
        _ = unsafeBitCast(show, to: Show.self)(self.connection, [space] as CFArray)
    }

    /// Asks where the window really is (15: spaces of every kind): the other calls return no useful result.
    func holds(_ window: NSWindow) -> Bool {
        typealias Spaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SLSCopySpacesForWindows") else { return false }
        let found = unsafeBitCast(f, to: Spaces.self)(connection, 15, [window.windowNumber] as CFArray)?.takeRetainedValue() as? [Int] ?? []
        return found.contains(Int(space))
    }

    func add(_ window: NSWindow) { _ = addWindows(connection, space, [window.windowNumber] as CFArray, 7) }
}
