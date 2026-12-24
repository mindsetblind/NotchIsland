import Accelerate
import Foundation

/// Tempo, key and the shape of a sound, from its samples. An estimate: half and double tempo, or a key
/// and its relative, sound alike even to people.
public enum AudioAnalysis {
    // MARK: - Waveform

    /// Loudness of `count` equal parts, the loudest is 1.
    public static func waveform(_ samples: [Float], count: Int) -> [Float] {
        guard !samples.isEmpty, count > 0 else { return [] }
        let bars = (0..<count).map { i -> Float in
            let from = samples.count * i / count, to = max(from + 1, samples.count * (i + 1) / count)
            guard from < samples.count else { return 0 }
            return samples[from..<min(to, samples.count)].withUnsafeBufferPointer { vDSP.rootMeanSquare($0) }
        }
        let top = bars.max() ?? 0
        return top > 0.0001 ? bars.map { $0 / top } : bars.map { _ in 0 }
    }

    // MARK: - Tempo

    static let slowest = 70.0, fastest = 180.0

    /// After how many beats a rhythm sounds like itself, and how much that says: a bar most of all.
    /// Picked on two hundred beats and loops with the tempo in the name (85 % come out exactly).
    private static let repeats = [(0.5, 0.5), (1, 0.5), (2, 1), (4, 2), (8, 1), (16, 1)]

    /// Beats per minute, or nil when there is no steady beat. `loop`: the file is a cut loop, so it
    /// holds a whole number of beats.
    public static func tempo(_ samples: [Float], rate: Double, loop: Bool) -> Double? {
        let hop = max(1, Int(rate / 100))
        let length = Double(samples.count) / rate
        guard length >= 1.5 else { return nil }
        // Whole bars at a whole tempo: that is how a loop is cut. Otherwise it's only a short recording.
        let cut = !loop ? [] : stride(from: 4.0, through: 256, by: 4).map { $0 * 60 / length }
            .filter { $0 >= slowest && $0 <= fastest && abs($0 - $0.rounded()) < 0.06 }
        var envelope = onsets(samples, rate: rate, hop: hop)
        guard envelope.count > 100 else { return nil }
        // A held sound only flickers.
        guard (envelope.max() ?? 0) > 1 else { return nil }
        let fps = rate / Double(hop)
        // Only what stands out from its surroundings counts.
        let around = Int(fps / 2)
        var sums: [Float] = [0]
        sums.reserveCapacity(envelope.count + 1)
        for v in envelope { sums.append(sums.last! + v) }
        envelope = envelope.indices.map { i in
            let a = max(0, i - around), b = min(envelope.count, i + around)
            return max(0, envelope[i] - (sums[b] - sums[a]) / Float(b - a))
        }
        let energy = vDSP.sumOfSquares(envelope)
        guard energy > 0 else { return nil }

        // How alike the sound is to itself some time later.
        func alike(_ seconds: Double) -> Double {
            let lag = seconds * fps, low = Int(lag), part = Float(lag - Double(low))
            func at(_ lag: Int) -> Float {
                guard lag > 0, lag < envelope.count else { return 0 }
                return envelope.withUnsafeBufferPointer { e in
                    let n = e.count - lag
                    var sum = vDSP.dot(UnsafeBufferPointer(rebasing: e[0..<n]), UnsafeBufferPointer(rebasing: e[lag...]))
                    sum *= Float(e.count) / Float(max(n, e.count / 4))
                    return sum / energy
                }
            }
            return Double(at(low) * (1 - part) + at(low + 1) * part)
        }
        func score(_ bpm: Double) -> Double {
            let beat = 60 / bpm
            var sum = 0.0, weights = 0.0
            for (k, w) in Self.repeats where beat * k < length * 0.8 {
                sum += w * alike(beat * k)
                weights += w
            }
            // People tap along somewhere around 120.
            let octaves = log2(bpm / 120)
            // Something has to sound on the beat or between two, or it's three beats against four.
            let onBeat = max(0, min(1, 2 * (alike(beat) + alike(beat / 2))))
            return weights > 0 ? sum / weights * (0.5 + 0.5 * onBeat) * exp(-0.5 * pow(octaves / 0.6, 2)) : 0
        }

        let free = stride(from: slowest, through: fastest, by: 0.5).map { (bpm: $0, score: score($0)) }
        let whole = cut.map { (bpm: $0, score: score($0) * 2) }
        guard let best = (free + whole).max(by: { $0.score < $1.score }), best.score > 0.06 else { return nil }
        if whole.contains(where: { $0 == best }) { return best.bpm.rounded() }

        // Over a minute even a small error drifts off the beat: the sharpest pulse wins.
        func pulse(_ bpm: Double) -> Double {
            [1.0, 2, 4].reduce(0) { total, k in
                let step = 2 * Double.pi * bpm / 60 * k / fps
                var re = 0.0, im = 0.0
                for (i, v) in envelope.enumerated() where v > 0 { re += Double(v) * cos(step * Double(i)); im += Double(v) * sin(step * Double(i)) }
                return total + (re * re + im * im).squareRoot()
            }
        }
        let near = stride(from: best.bpm - 1.5, through: best.bpm + 1.5, by: 0.05)
        let exact = near.map { ($0, pulse($0)) }.max { $0.1 < $1.1 }?.0 ?? best.bpm
        // Music is mostly made at whole tempos.
        return abs(exact - exact.rounded()) < 0.25 ? exact.rounded() : (exact * 10).rounded() / 10
    }

    /// How much new sound starts at every step.
    private static func onsets(_ samples: [Float], rate: Double, hop: Int) -> [Float] {
        let size = 1024
        guard let fft = Spectrum(size: size), samples.count > size else { return [] }
        // About a third of an octave each, so a hi-hat counts as much as a kick.
        var edges: [Int] = []
        var f = 40.0
        while f < rate / 2 {
            let bin = Int(f / rate * Double(size))
            if bin > edges.last ?? 0 { edges.append(bin) }
            f *= 1.26
        }
        var bands: [[Float]] = []
        for start in stride(from: 0, to: samples.count - size, by: hop) {
            let power = fft.power(samples, at: start)
            bands.append((0..<edges.count - 1).map { power[edges[$0]..<edges[$0 + 1]].reduce(0, +) })
        }
        // Against the loudest moment, so a quiet file counts as much as a loud one.
        let top = bands.lazy.map { $0.max() ?? 0 }.max() ?? 0
        guard top > 0 else { return [] }
        let levels = bands.map { $0.map { log10(1 + 1000 * $0 / top) } }
        return levels.indices.map { i in i == 0 ? 0 : zip(levels[i], levels[i - 1]).reduce(0) { $0 + max(0, $1.0 - $1.1) } }
    }

    // MARK: - Key

    public struct Key: Equatable, Sendable {
        /// 0 = C.
        public let tonic: Int
        /// nil = only the note is known.
        public let isMinor: Bool?
        public init(tonic: Int, isMinor: Bool?) { self.tonic = tonic; self.isMinor = isMinor }

        static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        /// "Am", "F#".
        public var name: String { Self.names[tonic] + (isMinor == true ? "m" : "") }
        /// "Am", "F#", "Bb", "Am?" back to a key.
        public init?(name: String) {
            var text = name.trimmingCharacters(in: CharacterSet(charactersIn: "? "))
            let minor = text.hasSuffix("m") && text.count > 1
            if minor { text.removeLast() }
            let flats = ["Db": "C#", "Eb": "D#", "Gb": "F#", "Ab": "G#", "Bb": "A#"]
            guard let tonic = Self.names.firstIndex(of: flats[text] ?? text) else { return nil }
            self.init(tonic: tonic, isMinor: minor)
        }
    }

    /// The key, or nil when there is no clear harmony (drums, noise). About half of real beats come out
    /// exactly right, most of the others as a neighbour: the relative key or a fifth away.
    public static func key(_ samples: [Float], rate: Double) -> Key? {
        let size = 4096
        guard let fft = Spectrum(size: size), samples.count > size else { return nil }
        // Thirds of a semitone over four octaves from C2: finds recordings tuned a little off.
        let lowest = 36.0, steps = 48 * 3
        var notes = [Double](repeating: 0, count: steps)
        var tonal = 0.0, frames = 0.0
        let first = Int(60 / rate * Double(size)), last = min(size / 2 - 2, Int(1100 / rate * Double(size)))
        for start in stride(from: 0, to: samples.count - size, by: size / 2) {
            let power = fft.power(samples, at: start)
            let total = power[first...last].reduce(0, +)
            guard total > 1e-7 else { continue }
            var peaks: Float = 0
            for i in first...last where power[i] > power[i - 1] && power[i] >= power[i + 1] && power[i] > total * 1e-5 {
                // The peak lies between bins.
                let a = log(power[i - 1] + 1e-14), b = log(power[i] + 1e-14), c = log(power[i + 1] + 1e-14)
                let shift = a - 2 * b + c == 0 ? 0 : 0.5 * Double((a - c) / (a - 2 * b + c))
                let note = 69 + 12 * log2((Double(i) + shift) * rate / Double(size) / 440)
                let sum = power[i - 1] + power[i] + power[i + 1]
                if power[i] > total / Float(last - first) * 4 { peaks += sum }
                let step = Int(((note - lowest) * 3).rounded())
                if notes.indices.contains(step) { notes[step] += Double(sum / total).squareRoot() }
            }
            tonal += Double(peaks / total)
            frames += 1
        }
        guard frames > 0, tonal / frames > 0.35 else { return nil }
        let tuning = [0, 1, -1].max { a, b in
            func sum(_ t: Int) -> Double { stride(from: (t + 3) % 3, to: steps, by: 3).reduce(0) { $0 + notes[$1] } }
            return sum(a) < sum(b)
        }!
        var chroma = [Double](repeating: 0, count: 12)
        for i in 0..<steps {
            let off = i - tuning, note = Int((Double(off) / 3).rounded())
            chroma[(note + 12) % 12] += notes[i] * (off % 3 == 0 ? 1 : 0.5)
        }
        return key(chroma: chroma.map { $0.squareRoot() })
    }

    /// The key whose notes these are; `chroma`: how much of each of the twelve, from C.
    static func key(chroma: [Double]) -> Key? {
        // How often each degree sounds in electronic music (Faraldo's EDMA profiles).
        let major = [0.165, 0.047, 0.083, 0.067, 0.100, 0.093, 0.053, 0.132, 0.052, 0.074, 0.069, 0.064]
        let minor = [0.172, 0.053, 0.078, 0.120, 0.053, 0.085, 0.055, 0.126, 0.071, 0.058, 0.083, 0.046]
        var best: (key: Key, fit: Double)?
        for tonic in 0..<12 {
            let turned = (0..<12).map { chroma[($0 + tonic) % 12] }
            for (profile, isMinor) in [(major, false), (minor, true)] {
                let fit = correlation(turned, profile)
                if fit > best?.fit ?? 0.6 { best = (Key(tonic: tonic, isMinor: isMinor), fit) }
            }
        }
        return best?.key
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let ma = vDSP.mean(a), mb = vDSP.mean(b)
        let x = a.map { $0 - ma }, y = b.map { $0 - mb }
        let d = (vDSP.sumOfSquares(x) * vDSP.sumOfSquares(y)).squareRoot()
        return d > 0 ? vDSP.dot(x, y) / d : 0
    }
}

/// Windowed power spectrum.
private final class Spectrum {
    private let size: Int
    private let setup: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]
    private var frame: [Float], re: [Float], im: [Float], outRe: [Float], outIm: [Float]

    init?(size: Int) {
        guard let setup = vDSP.FFT(log2n: vDSP_Length(log2(Double(size))), radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }
        self.size = size
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        frame = Array(repeating: 0, count: size)
        re = Array(repeating: 0, count: size / 2)
        im = re; outRe = re; outIm = re
    }

    func power(_ samples: [Float], at start: Int) -> [Float] {
        samples.withUnsafeBufferPointer { vDSP.multiply(UnsafeBufferPointer(rebasing: $0[start..<start + size]), window, result: &frame) }
        var out = [Float](repeating: 0, count: size / 2)
        re.withUnsafeMutableBufferPointer { re in im.withUnsafeMutableBufferPointer { im in
            outRe.withUnsafeMutableBufferPointer { oRe in outIm.withUnsafeMutableBufferPointer { oIm in
                var input = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                var output = DSPSplitComplex(realp: oRe.baseAddress!, imagp: oIm.baseAddress!)
                frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &input, 1, vDSP_Length(size / 2)) }
                setup.forward(input: input, output: &output)
                output.imagp[0] = 0   // the Nyquist bin is packed there
                vDSP.squareMagnitudes(output, result: &out)
            } }
        } }
        var scale = 1 / Float(size * size)
        vDSP_vsmul(out, 1, &scale, &out, 1, vDSP_Length(out.count))
        return out
    }
}
