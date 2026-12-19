import Foundation
import NotchIslandCore

/// The line being sung right now. Off by default: the words come from lrclib.net, which gets the
/// title, artist, album and length of the track (and nothing else).
@MainActor
final class LyricsService: ObservableObject {
    @Published private(set) var line: String?

    private var key: String?
    private var lyrics: SyncedLyrics?
    private var cache = LRUCache<String, SyncedLyrics>(capacity: 30)
    private var missing = FailureMemo<String>(retryAfter: 30 * 60)
    private var fetch: Task<Void, Never>?
    private var tick: DispatchWorkItem?

    func update(_ np: NowPlaying?, enabled: Bool) {
        tick?.cancel()
        // A browser video's title is rarely "artist + track".
        guard enabled, let np, np.source != .youtube, !np.title.isEmpty else {
            fetch?.cancel()
            key = nil
            lyrics = nil
            return show(nil)
        }
        if np.trackKey != key {
            key = np.trackKey
            fetch?.cancel()
            lyrics = cache.value(for: np.trackKey)
            show(nil)
            if lyrics == nil, missing.shouldTry(np.trackKey, now: Date()) { load(np) }
        }
        guard let lyrics else { return }
        let position = np.position(at: Date())
        show(lyrics.line(at: position))
        // One wake-up per line, only while playing.
        guard np.isPlaying, let next = lyrics.nextChange(after: position) else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.update(np, enabled: true) } }
        tick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, next - position + 0.02), execute: work)
    }

    private func show(_ text: String?) {
        if text != line { line = text }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "lyrics-client/1.0"]
        return URLSession(configuration: c)
    }()

    private func load(_ np: NowPlaying) {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [.init(name: "track_name", value: np.title), .init(name: "artist_name", value: np.artist),
                        .init(name: "album_name", value: np.album), .init(name: "duration", value: String(Int(np.duration.rounded())))]
        guard let url = c.url else { return }
        let key = np.trackKey
        fetch = Task { [weak self] in
            let answer = try? await Self.session.data(from: url)
            guard let self, !Task.isCancelled, self.key == key else { return }
            let json = answer.flatMap { try? JSONSerialization.jsonObject(with: $0.0) as? [String: Any] }
            guard let found = (json?["syncedLyrics"] as? String).flatMap(SyncedLyrics.init(lrc:)) else {
                return self.missing.failed(key, now: Date())
            }
            self.cache.set(found, for: key)
            self.lyrics = found
            self.onLoaded?()
        }
    }

    /// The position has moved on while the words were loading: the owner calls `update` again.
    var onLoaded: (() -> Void)?
}
