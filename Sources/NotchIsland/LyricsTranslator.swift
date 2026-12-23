import AppKit
import NotchIslandCore
import SwiftUI
import Translation

/// Translates a song's words with the translator built into macOS (15 and newer): on this Mac, nothing
/// is sent anywhere. The whole song is done at once when its words arrive, so lines change without a delay.
@MainActor
final class LyricsTranslator: ObservableObject {
    /// `ready`: the language is on this Mac; `download`: macOS has to fetch it first, and asks about it.
    enum Offer { case none, ready, download }
    /// What the button can do for the song playing now.
    @Published private(set) var offer = Offer.none
    /// Line → its Russian version, for the song playing now. Empty until the translation is done.
    @Published private(set) var table: [String: String] = [:]

    struct Job: Equatable {
        let song: String
        let source: String
        let lines: [String]
    }
    /// Picked up by `TranslationHost`: Apple hands out a translation session only to a view.
    @Published private(set) var job: Job?

    private var song: String?
    private var source: String?
    private var lyrics: SyncedLyrics?
    private var enabled = false
    private var cache = LRUCache<String, [String: String]>(capacity: 30)
    private var check: Task<Void, Never>?
    /// Failed in this playing of the song: not again on every line.
    private var failed: String?
    private var downloading = false

    func update(song: String?, lyrics: SyncedLyrics?, enabled: Bool) {
        let switched = enabled != self.enabled
        self.enabled = enabled
        guard let song, let lyrics else {
            if self.song != nil { forget() }
            return
        }
        if song != self.song {
            forget()
            self.song = song
            self.lyrics = lyrics
            source = LyricsTranslation.source(of: lyrics)
            look()
        } else if switched {
            failed = nil
            start()
        } else if downloading, offer == .download, check == nil {
            look()   // The language may have finished downloading since the last line.
        }
    }

    private func forget() {
        check?.cancel()
        check = nil
        song = nil
        source = nil
        lyrics = nil
        failed = nil
        if job != nil { job = nil }
        if offer != .none { offer = .none }
        if !table.isEmpty { table = [:] }
    }

    private func look() {
        guard #available(macOS 15, *), let source, let song else { return }
        check = Task { [weak self] in
            let status = await LanguageAvailability().status(from: .init(identifier: source), to: .init(identifier: LyricsTranslation.target))
            guard let self, !Task.isCancelled, self.song == song else { return }
            self.check = nil
            let offer: Offer = status == .installed ? .ready : status == .supported ? .download : .none
            if offer != self.offer { self.offer = offer }
            if offer == .ready { self.downloading = false }
            self.start()
        }
    }

    private func start() {
        guard enabled, offer == .ready, let song, let source, let lyrics else {
            if job != nil { job = nil }
            if !enabled, !table.isEmpty { table = [:] }
            return
        }
        if let known = cache.value(for: song) { table = known; return }
        guard failed != song, job?.song != song else { return }
        let lines = LyricsTranslation.lines(of: lyrics, from: source)
        if !lines.isEmpty { job = Job(song: song, source: source, lines: lines) }
    }

    @available(macOS 15, *)
    func run(_ job: Job, in session: TranslationSession) async {
        do {
            let answers = try await session.translations(from: job.lines.map { .init(sourceText: $0) })
            let done = Dictionary(answers.map { ($0.sourceText, $0.targetText) }, uniquingKeysWith: { a, _ in a })
            debugLog("lyrics: translated \(done.count) lines from \(job.source)")
            cache.set(done, for: job.song)
            guard self.job == job else { return }
            self.job = nil
            if enabled { table = done }
        } catch {
            guard self.job == job, !Task.isCancelled else { return }
            debugLog("lyrics: translation failed: \(error)")
            failed = job.song
            self.job = nil
        }
    }

    // MARK: - Downloading a language

    private var window: NSWindow?

    /// macOS asks about the download in a sheet, so it needs an ordinary window: the island closes when left.
    func download() {
        guard #available(macOS 15, *), let source, window == nil else { return }
        let name = Locale(identifier: "ru").localizedString(forIdentifier: source) ?? source
        let view = DownloadView(source: source, name: name) { [weak self] in
            self?.window?.close()
            self?.window = nil
            self?.look()
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 340), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Перевод текста песен"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view)
        w.center()
        window = w
        downloading = true
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

@available(macOS 15, *)
private struct DownloadView: View {
    let source: String
    let name: String
    let done: () -> Void
    @State private var setup: TranslationSession.Configuration?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "translate").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("Чтобы переводить эту песню, macOS нужно один раз скачать язык: \(name).")
                .multilineTextAlignment(.center)
            Button("Закрыть", action: done)
        }
        .padding(30)
        .frame(width: 720, height: 340)
        .onAppear { setup = .init(source: .init(identifier: source), target: .init(identifier: LyricsTranslation.target)) }
        .translationTask(setup) { session in
            do { try await session.prepareTranslation() } catch { debugLog("lyrics: language not downloaded: \(error)") }
            done()
        }
    }
}

/// Gives the translator its session. Sits on the island's root view, which is always there.
struct TranslationHost: ViewModifier {
    @ObservedObject var translator: LyricsTranslator

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.background { Worker(translator: translator) }
        } else {
            content
        }
    }

    @available(macOS 15, *)
    private struct Worker: View {
        @ObservedObject var translator: LyricsTranslator
        @State private var setup: TranslationSession.Configuration?

        var body: some View {
            Color.clear
                .onChange(of: translator.job, initial: true) { _, job in
                    guard let job else { return }
                    let source = Locale.Language(identifier: job.source)
                    // The same language again: the task only restarts when told the session is stale.
                    if setup?.source == source { setup?.invalidate() } else {
                        setup = .init(source: source, target: .init(identifier: LyricsTranslation.target))
                    }
                }
                .translationTask(setup) { session in
                    guard let job = translator.job else { return }
                    await translator.run(job, in: session)
                }
        }
    }
}
