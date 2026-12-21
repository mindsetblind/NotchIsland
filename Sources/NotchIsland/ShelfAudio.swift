import AVFoundation
import NotchIslandCore
import SwiftUI
import UniformTypeIdentifiers

/// What the shelf shows about a sound.
struct AudioFacts: Equatable {
    static let bars = 36
    var waveform: [Float]
    var length: Double
    var tempo: Double?
    var key: String?
    /// The key was worked out from the sound, so it may be a neighbouring one.
    var keyIsGuess = false

    /// "128 BPM · Am"
    var line: String {
        let bpm = tempo.map { $0 == $0.rounded() ? "\(Int($0)) BPM" : String(format: "%.1f BPM", $0) }
        let parts = [bpm, key.map { keyIsGuess ? $0 + "?" : $0 }].compactMap { $0 }
        return parts.isEmpty ? Self.clock(length) : parts.joined(separator: " · ")
    }

    static func clock(_ s: Double) -> String {
        s < 10 ? String(format: "%.1f с", s).replacingOccurrences(of: ".", with: ",") : String(format: "%d:%02d", Int(s) / 60, Int(s) % 60)
    }
}

enum ShelfAudio {
    static func isAudio(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
    }

    private struct Stamp: Hashable { let url: URL; let changed: Date?; let studied: Bool }
    @MainActor private static var cache = LRUCache<Stamp, AudioFacts>(capacity: 40)

    /// Decoded once per version of the file, off the main thread. nil = it can't be played.
    /// `study`: the tempo and key too.
    @MainActor static func facts(_ url: URL, study: Bool) async -> AudioFacts? {
        let stamp = Stamp(url: url, changed: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, studied: study)
        if let known = cache.value(for: stamp) { return known }
        let tags = study ? await Self.tags(url) : AudioHints()
        let facts = await Task.detached(priority: .utility) { read(url, tags: tags, study: study) }.value
        if let facts { cache.set(facts, for: stamp) }
        return facts
    }

    /// A loop is cut to whole bars; longer files are songs.
    private static let longestLoop = 35.0
    /// A minute and a half from the middle says as much as the whole song.
    private static let studied = 90.0

    nonisolated static func read(_ url: URL, tags: AudioHints = AudioHints(), trustFile: Bool = true, study: Bool = true) -> AudioFacts? {
        guard let (samples, rate) = samples(url), !samples.isEmpty else { return nil }
        let length = Double(samples.count) / rate
        var facts = AudioFacts(waveform: AudioAnalysis.waveform(samples, count: AudioFacts.bars), length: length)
        guard study else { return facts }
        var hints = trustFile ? AudioHints(name: url.deletingPathExtension().lastPathComponent) : AudioHints()
        hints.tempo = hints.tempo ?? tags.tempo
        hints.key = hints.key ?? tags.key
        if trustFile, hints.tempo == nil, length > 1, let beats = beats(url) {
            // Some programs write half of it.
            var bpm = Double(beats) * 60 / length
            if (35..<70).contains(bpm) { bpm *= 2 }
            if (70...200).contains(bpm) { hints.tempo = (bpm * 10).rounded() / 10 }
        }
        let half = Int(min(length, studied) * rate / 2), middle = samples.count / 2
        let part = length > studied ? Array(samples[(middle - half)..<(middle + half)]) : samples
        let estimate = hints.tempo == nil ? AudioAnalysis.tempo(part, rate: rate, loop: length < longestLoop) : nil
        facts.tempo = hints.settle(tempo: estimate)
        // A single hit has a pitch, not a key.
        facts.key = (hints.key ?? (length > 3 ? AudioAnalysis.key(part, rate: rate) : nil))?.name
        facts.keyIsGuess = hints.key == nil
        return facts
    }

    private nonisolated static func beats(_ url: URL) -> Int? {
        guard url.pathExtension.lowercased() == "wav", let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count < 60_000_000 else { return nil }
        return AudioHints.beats(inWAV: data)
    }

    /// Tempo and key as DJ programs write them into the tags.
    private nonisolated static func tags(_ url: URL) async -> AudioHints {
        var hints = AudioHints()
        guard let items = try? await AVURLAsset(url: url).load(.metadata) else { return hints }
        for item in items {
            switch item.identifier {
            case .id3MetadataBeatsPerMinute?, .iTunesMetadataBeatsPerMin?:
                let number = try? await item.load(.numberValue)?.doubleValue
                let text = try? await item.load(.stringValue)
                if let v = number ?? text.flatMap({ Double($0) }), (40...250).contains(v) { hints.tempo = v }
            case .id3MetadataInitialKey?:
                if let text = try? await item.load(.stringValue) { hints.key = AudioHints(name: text).key }
            default: break
            }
        }
        return hints
    }

    /// Mono at about 11 kHz: enough for rhythm and harmony, and quick to study.
    /// A mix of an hour is not a sound for the shelf.
    nonisolated static func samples(_ url: URL, around target: Double = 11025, upTo seconds: Double = 1200) -> ([Float], Double)? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let format = file.processingFormat
        let step = max(1, Int((format.sampleRate / target).rounded()))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(step * 16384)) else { return nil }
        var out: [Float] = []
        out.reserveCapacity(Int(file.length) / step + 1)
        let channels = Int(format.channelCount)
        while file.framePosition < file.length, Double(out.count) < target * seconds {
            guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            let n = Int(buffer.frameLength)
            for i in stride(from: 0, to: n, by: step) {
                var sum: Float = 0
                let end = min(n, i + step)
                for c in 0..<channels { for j in i..<end { sum += data[c][j] } }
                out.append(sum / Float((end - i) * channels))
            }
        }
        return (out, format.sampleRate / Double(step))
    }
}

/// Plays a sound right on the shelf, one at a time.
@MainActor
final class ShelfPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = ShelfPlayer()
    @Published private(set) var url: URL?
    private var player: AVAudioPlayer?
    private var midi: AVMIDIPlayer?
    /// Pauses the music while a sound plays and lets it go on afterwards.
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?

    var progress: Double {
        if let midi, midi.duration > 0 { return min(1, midi.currentPosition / midi.duration) }
        guard let player, player.duration > 0 else { return 0 }
        return player.currentTime / player.duration
    }

    func toggle(_ file: URL) {
        if url == file { stop() } else { play(file, from: 0) }
    }

    /// `share`: 0…1 of the file.
    func play(_ file: URL, from share: Double) {
        if url != file {
            let wasPlaying = url != nil
            player?.stop()
            player = nil
            midi?.stop()
            midi = nil
            if ShelfAudio.isMIDI(file) {
                guard let new = try? AVMIDIPlayer(contentsOf: file, soundBankURL: nil) else { return stop() }
                new.prepareToPlay()
                midi = new
            } else {
                guard let new = try? AVAudioPlayer(contentsOf: file) else { return stop() }
                new.delegate = self
                player = new
            }
            url = file
            if !wasPlaying { onStart?() }
        }
        if let midi {
            midi.currentPosition = share * midi.duration
            let playing = ObjectIdentifier(midi)
            return midi.play { Task { @MainActor in if let m = self.midi, ObjectIdentifier(m) == playing { self.stop() } } }
        }
        player?.currentTime = share * (player?.duration ?? 0)
        player?.play()
    }

    func stop() {
        guard url != nil else { return }
        player?.stop()
        player = nil
        midi?.stop()
        midi = nil
        url = nil
        onStop?()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let done = ObjectIdentifier(player)
        Task { @MainActor in if let p = self.player, ObjectIdentifier(p) == done { self.stop() } }
    }
}

/// The sound drawn as bars: a click plays it from there, another one stops.
struct SoundPreview: View {
    let url: URL
    let facts: AudioFacts
    let hover: Bool
    @ObservedObject private var player = ShelfPlayer.shared

    var body: some View {
        let playing = player.url == url
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !playing)) { _ in
                let done = playing ? player.progress : 0
                HStack(alignment: .center, spacing: 1.5) {
                    ForEach(facts.waveform.indices, id: \.self) { i in
                        Capsule()
                            .fill(.white.opacity(playing ? (Double(i) / Double(facts.waveform.count) <= done ? 1 : 0.3) : hover ? 0.75 : 0.5))
                            .frame(height: max(2, CGFloat(facts.waveform[i]) * geo.size.height))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                if playing { player.stop() } else {
                    // Near the start means from the start.
                    let share = point.x / max(1, geo.size.width)
                    player.play(url, from: share < 0.15 ? 0 : min(0.98, share))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(playing ? "Остановить" : "Послушать")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.toggle(url) }
    }
}

/// Debug aid: `--audio-check <list of files> [--out file]`: what the estimate alone says about each.
enum AudioCheck {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--audio-check"), i + 2 < args.count,
              let list = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else { return }
        var out = ""
        // `--fit <tempo> <key>`: each brought there, then studied again.
        if let f = args.firstIndex(of: "--fit"), f + 2 < args.count, let tempo = Double(args[f + 1]) {
            for path in list.split(separator: "\n").map(String.init) {
                let url = URL(fileURLWithPath: path)
                var done = false
                Task {
                    do {
                        let made = try await SampleStretch.fit(url, toTempo: tempo, toKey: AudioAnalysis.Key(name: args[f + 2]))
                        let before = ShelfAudio.read(url, trustFile: false), after = ShelfAudio.read(made, trustFile: false)
                        let pitch = { (u: URL) in ShelfAudio.samples(u).flatMap { SampleFit.pitch($0.0, rate: $0.1) }.map { String(format: "%.2f", $0) } ?? "-" }
                        out += "\(url.lastPathComponent)\t\(before?.line ?? "-") \(String(format: "%.3f", before?.length ?? 0)) note \(pitch(url))"
                            + "\t→ \(made.lastPathComponent)\t\(after?.line ?? "-") \(String(format: "%.3f", after?.length ?? 0)) note \(pitch(made))\n"
                    } catch { out += "\(url.lastPathComponent)\t\(error.localizedDescription)\n" }
                    done = true
                }
                while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            }
            try? out.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
            exit(0)
        }
        // `--notes`: the melody instead.
        if args.contains("--notes") {
            for path in list.split(separator: "\n").map(String.init) {
                let url = URL(fileURLWithPath: path), start = Date()
                let midi = ShelfAudio.samples(url, around: 22050).flatMap { IdeaRecorder.notes($0.0, rate: $0.1, tempo: 120, onGrid: false) }
                out += "\(url.lastPathComponent)\t\(String(format: "%.2f s", -start.timeIntervalSinceNow))\t\(midi.map { MelodyFacts($0).line } ?? "-")\n"
                for n in midi?.notes ?? [] { out += String(format: "  %.2f %.2f %d\n", n.start / 2, n.length / 2, n.pitch) }
            }
            try? out.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
            exit(0)
        }
        for path in list.split(separator: "\n").map(String.init) {
            let url = URL(fileURLWithPath: path), start = Date()
            let blind = ShelfAudio.read(url, trustFile: false), full = ShelfAudio.read(url)
            out += "\(blind?.tempo.map { "\($0)" } ?? "-")\t\(blind?.key ?? "-")\t\(full?.line ?? "unreadable")\t\(String(format: "%.1f", blind?.length ?? 0))\t\(String(format: "%.2f", -start.timeIntervalSinceNow / 2))\t\(url.lastPathComponent)"
            let hints = AudioHints(name: url.deletingPathExtension().lastPathComponent)
            out += "\t\(hints.tempo.map { "\($0)" } ?? "-")\t\(hints.key.flatMap { $0.isMinor == nil ? nil : $0.name } ?? "-")\n"
        }
        try? out.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
        exit(0)
    }
}
