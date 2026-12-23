import Combine
import Foundation
import NotchIslandCore

/// Where the player is inside the line being sung.
struct LinePace: Equatable {
    let start: Double
    let end: Double?
    let position: Double
    let at: Date
    let moving: Bool

    func elapsed(at date: Date) -> Double { position - start + (moving ? date.timeIntervalSince(at) : 0) }

    /// Players report the position with a small jitter: that is not a reason to start the line over.
    static func == (a: LinePace, b: LinePace) -> Bool {
        guard a.start == b.start, a.end == b.end, a.moving == b.moving else { return false }
        let now = Date()
        return abs(a.elapsed(at: now) - b.elapsed(at: now)) < 0.4
    }
}

/// The line being sung right now. Off by default: the words come from lrclib.net, which gets the
/// title, artist, album and length of the track (and nothing else).
@MainActor
final class LyricsService: ObservableObject {
    @Published private(set) var line: String?
    /// How far the singing of `line` has got: a long line runs along with it.
    @Published private(set) var pace: LinePace?
    enum Status { case off, loading, found, missing }
    @Published private(set) var status = Status.off
    /// The part that repeats is being sung: the pet dances harder.
    @Published private(set) var chorus = false

    /// The Russian version of `line`, when the song is being translated and the two differ.
    @Published private(set) var translation: String?
    let translator = LyricsTranslator()
    private var translate = false

    private var key: String?
    private var lyrics: SyncedLyrics?
    private var cache = LRUCache<String, SyncedLyrics>(capacity: 30)
    /// The library answered and has no words for it: no point in asking again soon.
    private var missing = FailureMemo<String>(retryAfter: 30 * 60)
    private var fetch: Task<Void, Never>?
    private var tick: DispatchWorkItem?

    func update(_ np: NowPlaying?, enabled: Bool, translate: Bool) {
        tick?.cancel()
        self.translate = translate
        defer { translator.update(song: lyrics == nil ? nil : key, lyrics: lyrics, enabled: translate) }
        // A browser video's title is rarely "artist + track".
        guard enabled, let np, np.source != .youtube, !np.title.isEmpty else {
            stopLoading()
            key = nil
            lyrics = nil
            set(.off)
            return show(nil, chorus: false)
        }
        if np.trackKey != key {
            stopLoading()
            key = np.trackKey
            lyrics = cache.value(for: np.trackKey)
            show(nil, chorus: false)
        }
        guard let lyrics else {
            if !missing.shouldTry(np.trackKey, now: Date()) { return set(.missing) }
            set(.loading)
            // Right after a track change players may not know its length yet; the next update will.
            if fetch == nil, np.duration > 0 { load(np) }
            return
        }
        set(.found)
        let position = np.position(at: Date())
        show(lyrics.line(at: position), chorus: lyrics.isChorus(at: position), pace: lyrics.span(at: position).map {
            LinePace(start: $0.start, end: $0.end, position: position, at: Date(), moving: np.isPlaying)
        })
        // One wake-up per line, only while playing.
        guard np.isPlaying, let next = lyrics.nextChange(after: position) else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self.map { $0.update(np, enabled: true, translate: $0.translate) } } }
        tick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, next - position + 0.02), execute: work)
    }

    private func stopLoading() {
        fetch?.cancel()
        fetch = nil
    }

    private func set(_ value: Status) {
        if value != status { status = value }
    }

    private func show(_ text: String?, chorus: Bool, pace: LinePace? = nil) {
        if pace != self.pace { self.pace = pace }
        if text != line { line = text }
        showTranslation()
        if chorus != self.chorus { self.chorus = chorus }
    }

    /// The line has changed, or the translation has arrived.
    private func showTranslation(_ table: [String: String]? = nil) {
        let text = line.flatMap { LyricsTranslation.shown((table ?? translator.table)[$0], under: $0) }
        if text != translation { translation = text }
    }

    private var tableObserver: AnyCancellable?

    init() {
        tableObserver = translator.$table.dropFirst().sink { [weak self] in self?.showTranslation($0) }
    }

    /// Debug aid: words for a made-up track.
    func remember(_ lyrics: SyncedLyrics, for key: String) { cache.set(lyrics, for: key) }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "lyrics-client/1.0"]
        return URLSession(configuration: c)
    }()

    private func load(_ np: NowPlaying) {
        let key = np.trackKey
        fetch = Task { [weak self] in
            let answer = await Self.find(np)
            guard let self, !Task.isCancelled, self.key == key else { return }
            switch answer {
            case .found(let lyrics):
                self.cache.set(lyrics, for: key)
                self.lyrics = lyrics
            case .missing:
                self.missing.failed(key, now: Date())
            case .offline:
                // A timeout says nothing about the song: try again while it still plays.
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, self.key == key else { return }
            }
            self.fetch = nil
            self.onLoaded?()
        }
    }

    private enum Answer { case found(SyncedLyrics), missing, offline }

    /// First this very release, then the same recording on any other album.
    private nonisolated static func find(_ np: NowPlaying) async -> Answer {
        let cutTail = np.source == .spotify ? LyricsMatch.spotifyCutTail : 0
        // No length in the question: the library wants it to the second, and the player's may be cut.
        let exact = await ask("get", ["track_name": np.title, "artist_name": np.artist, "album_name": np.album])
        if let data = exact.data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let length = (json["duration"] as? NSNumber)?.doubleValue,
           LyricsMatch.fits(length, duration: np.duration, cutTail: cutTail),
           let lyrics = (json["syncedLyrics"] as? String).flatMap(SyncedLyrics.init(lrc:)) {
            debugLog("lyrics: found by album")
            return .found(lyrics)
        }
        let search = await ask("search", ["track_name": LyricsMatch.cleanTitle(np.title), "artist_name": LyricsMatch.firstArtist(np.artist)])
        if let data = search.data, let lyrics = LyricsMatch.pick(from: data, title: np.title, duration: np.duration, cutTail: cutTail) {
            debugLog("lyrics: found by search")
            return .found(lyrics)
        }
        // The library drops some requests: "no words" only counts when both questions were answered.
        let answered = exact.answered && search.answered
        debugLog("lyrics: \(answered ? "none for this track" : "no answer, will retry")")
        return answered ? .missing : .offline
    }

    private nonisolated static func ask(_ path: String, _ query: [String: String]) async -> (data: Data?, answered: Bool) {
        var c = URLComponents(string: "https://lrclib.net/api/" + path)!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, and servers read it as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url, let (data, response) = try? await session.data(from: url),
              let code = (response as? HTTPURLResponse)?.statusCode else { return (nil, false) }
        return (code == 200 ? data : nil, code < 500 && code != 429)
    }

    /// The position has moved on while the words were loading: the owner calls `update` again.
    var onLoaded: (() -> Void)?
}
