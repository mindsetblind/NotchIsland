import Accelerate
import Foundation

/// How to bring a sample to a beat's tempo and key: by how much to speed it up and to shift it.
public struct SampleFit: Equatable, Sendable {
    /// Playback speed: 1.25 = a quarter faster. 1 = left as is.
    public var rate: Double
    /// Shift in semitones, -6…5.
    public var semitones: Int

    public init(rate: Double, semitones: Int) { self.rate = rate; self.semitones = semitones }

    public var changesNothing: Bool { rate == 1 && semitones == 0 }

    /// `tempo`/`key` are the sample's (nil = unknown), `pitch` the note of a single hit like an 808.
    /// A loop at half or double the tempo is kept in its groove rather than stretched twice as far.
    /// A key is reached by the shortest way, and a relative key (Am for C) already counts as there.
    public static func plan(tempo: Double?, key: AudioAnalysis.Key?, pitch: Double? = nil,
                            toTempo: Double, toKey: AudioAnalysis.Key?) -> SampleFit {
        var rate = 1.0
        if let tempo, tempo > 0, toTempo > 0 {
            let near = [tempo / 2, tempo, tempo * 2].min { abs(log($0 / toTempo)) < abs(log($1 / toTempo)) }!
            rate = toTempo / near
            if abs(rate - 1) < 0.003 { rate = 1 }
        }
        var semitones = 0
        if let toKey {
            if let key {
                semitones = shortest(major(toKey) - major(key))
            } else if let pitch {
                semitones = shortest(toKey.tonic - Int(pitch.rounded()))
            }
        }
        return SampleFit(rate: rate, semitones: semitones)
    }

    /// Minor keys by their relative major: A minor and C major share every note.
    private static func major(_ k: AudioAnalysis.Key) -> Int { k.isMinor == true ? k.tonic + 3 : k.tonic }
    private static func shortest(_ s: Int) -> Int { let m = ((s % 12) + 12) % 12; return m > 5 ? m - 12 : m }

    /// The note a single hit rings at (MIDI, 33 = A1), down to the low tail of an 808. nil = no clear note.
    public static func pitch(_ samples: [Float], rate: Double) -> Double? {
        guard let peak = samples.indices.max(by: { abs(samples[$0]) < abs(samples[$1]) }) else { return nil }
        // The attack is noise; the ring after it is the note.
        let start = peak + Int(rate * 0.03), size = Int(rate * 0.25)
        let minLag = Int(rate / 1000), maxLag = Int(rate / 27)
        guard start + size + maxLag <= samples.count else { return nil }
        let part = Array(samples[start..<start + size + maxLag])
        let energy = Double(vDSP.sumOfSquares(part[0..<size]))
        guard energy > 1e-6 else { return nil }
        var score = [Double](repeating: 0, count: maxLag + 1)
        part.withUnsafeBufferPointer { p in
            for lag in minLag...maxLag {
                var sum: Float = 0
                vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &sum, vDSP_Length(size))
                score[lag] = Double(sum) / energy
            }
        }
        // Near zero a slow wave still looks like itself: look only past the first dip.
        guard let dip = (minLag...maxLag).first(where: { score[$0] < 0 }),
              let best = score[dip...maxLag].max(), best > 0.5 else { return nil }
        // The first lag that comes close to the best one: further peaks are the octaves below.
        var lag = max(dip, minLag + 1)
        while lag < maxLag, !(score[lag] > best * 0.9 && score[lag] >= score[lag - 1] && score[lag] >= score[lag + 1]) { lag += 1 }
        // Between samples.
        let a = score[lag - 1], b = score[lag], c = score[lag + 1]
        let exact = Double(lag) + (a - 2 * b + c == 0 ? 0 : 0.5 * (a - c) / (a - 2 * b + c))
        return 69 + 12 * log2(rate / exact / 440)
    }

    /// "Loop 140 BPM Am" → "Loop 150 BPM Am", or the target added: "Kick (150 BPM, Am)".
    public static func name(_ old: String, toTempo: Double?, toKey: AudioAnalysis.Key?) -> String {
        let parts = [toTempo.map { "\(Int($0.rounded())) BPM" }, toKey?.name].compactMap { $0 }
        return "\(old) (\(parts.joined(separator: ", ")))"
    }
}
