import AVFoundation
import NotchIslandCore

/// A sample brought to the beat's tempo and key, beside the original.
enum SampleStretch {
    enum Failure: LocalizedError {
        case already(String), unknown, noKey
        var errorDescription: String? {
            switch self {
            case .already(let target): "Уже в \(target)"
            case .unknown: "Не слышу ни темпа, ни ноты"
            case .noKey: "Выбери тональность в «Напеть»"
            }
        }
    }

    /// A hit is shorter than this: it has a note, not a tempo or a key.
    static let longestHit = 3.0

    static func fit(_ url: URL, toTempo: Double, toKey: AudioAnalysis.Key?) async throws -> URL {
        let (fit, hit) = try await Task.detached(priority: .userInitiated) { () -> (SampleFit, Bool) in
            guard let facts = ShelfAudio.read(url), let (mono, rate) = ShelfAudio.samples(url) else { throw ShelfTool.Failure.unreadable }
            let hit = facts.length < longestHit
            let key = hit ? nil : facts.key.flatMap(AudioAnalysis.Key.init(name:))
            let pitch = hit ? SampleFit.pitch(mono, rate: rate) : nil
            guard (!hit && facts.tempo != nil) || key != nil || pitch != nil else { throw Failure.unknown }
            return (SampleFit.plan(tempo: hit ? nil : facts.tempo, key: key, pitch: pitch, toTempo: toTempo, toKey: toKey), hit)
        }.value
        let target = SampleFit.name("", toTempo: hit ? nil : toTempo, toKey: toKey)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ()"))
        guard !fit.changesNothing else { throw target.isEmpty ? Failure.noKey : Failure.already(target) }
        let base = url.deletingPathExtension()
        let name = base.deletingLastPathComponent().appendingPathComponent(SampleFit.name(base.lastPathComponent, toTempo: hit ? nil : toTempo, toKey: toKey))
        return try await ShelfConverter.deliver(beside: url, as: name, "wav") { out in
            try await Task.detached(priority: .userInitiated) { try render(url, fit, to: out) }.value
        }
    }

    /// Time and pitch apart, offline and faster than real time. A loop keeps an exact length, so it
    /// still repeats on the bar.
    nonisolated static func render(_ url: URL, _ fit: SampleFit, to out: URL) throws {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), shift = AVAudioUnitTimePitch()
        shift.rate = Float(fit.rate)
        shift.pitch = Float(fit.semitones * 100)
        shift.overlap = 16
        engine.attach(player)
        engine.attach(shift)
        engine.connect(player, to: shift, format: format)
        engine.connect(shift, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        defer { engine.stop() }
        player.scheduleFile(input, at: nil)
        player.play()

        let wanted = AVAudioFrameCount((Double(input.length) / fit.rate).rounded())
        // The stretcher answers a little late: skip that much at the start.
        let late = AVAudioFrameCount((shift.latency * format.sampleRate).rounded())
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false]
        let output = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else { throw ShelfTool.Failure.failed }
        var skipped: AVAudioFrameCount = 0, written: AVAudioFrameCount = 0
        while written < wanted {
            let ask = min(buffer.frameCapacity, wanted - written + late - skipped)
            guard try engine.renderOffline(ask, to: buffer) == .success else { throw ShelfTool.Failure.failed }
            var from: AVAudioFrameCount = 0
            if skipped < late { from = min(late - skipped, buffer.frameLength); skipped += from }
            let count = buffer.frameLength - from
            guard count > 0 else { continue }
            if from > 0, let channels = buffer.floatChannelData {
                for c in 0..<Int(format.channelCount) { channels[c].update(from: channels[c] + Int(from), count: Int(count)) }
                buffer.frameLength = count
            }
            try output.write(from: buffer)
            written += count
        }
    }
}
