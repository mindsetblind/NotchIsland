import Accelerate
import Foundation

/// One note of a melody. Times are in beats inside a MIDI file, in seconds right after listening.
public struct MelodyNote: Equatable, Sendable {
    public var start: Double
    public var length: Double
    /// Before rounding to a semitone: 69.2 is a slightly sharp A4.
    public var exact: Double
    public var pitch: Int
    public var velocity: Int

    public init(start: Double, length: Double, pitch: Int, exact: Double? = nil, velocity: Int = 96) {
        self.start = start; self.length = length; self.pitch = pitch
        self.exact = exact ?? Double(pitch); self.velocity = velocity
    }
    public var end: Double { start + length }
}

/// Turns one voice (hummed, whistled, a lead line) into notes. Chords come out as nonsense.
public enum Melody {
    private static let step = 0.01
    private static let lowest = 70.0, highest = 2100.0

    /// Notes with times in seconds.
    public static func notes(in samples: [Float], rate: Double) -> [MelodyNote] {
        let hop = Int(rate * step), window = Int(rate * 0.045), maxLag = Int(rate / lowest)
        guard samples.count > window + maxLag + hop else { return [] }

        // The pitch and loudness a hundred times a second.
        var pitches: [Double?] = [], loud: [Double] = []
        samples.withUnsafeBufferPointer { all in
            for start in stride(from: 0, to: all.count - window - maxLag, by: hop) {
                let rms = Double(vDSP.rootMeanSquare(UnsafeBufferPointer(rebasing: all[start..<start + window])))
                loud.append(rms)
                pitches.append(rms > 0.0015 ? hertz(all, at: start, window: window, maxLag: maxLag, rate: rate).map { 69 + 12 * log2($0 / 440) } : nil)
            }
        }
        let sorted = loud.sorted(), top = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
        let quiet = max(0.0015, top * 0.1)
        for i in pitches.indices where loud[i] < quiet { pitches[i] = nil }
        pitches = smooth(pitches)

        // People hum between the keys of a piano: find by how much.
        var re = 0.0, im = 0.0
        for p in pitches.compactMap({ $0 }) { re += cos(2 * .pi * p); im += sin(2 * .pi * p) }
        guard re != 0 || im != 0 else { return [] }
        let detune = atan2(im, re) / (2 * .pi)
        pitches = pitches.map { $0.map { $0 - detune } }

        var found: [MelodyNote] = []
        var i = 0
        while i < pitches.count {
            guard let first = pitches[i] else { i += 1; continue }
            // A note goes on until the voice leaves it for longer than a wobble.
            var level = first, j = i + 1, away = 0, gap = 0, inside = [first]
            while j < pitches.count {
                if let p = pitches[j] {
                    gap = 0
                    if abs(p - level) > 0.65 {
                        away += 1
                        if away >= 5 { break }
                    } else {
                        away = 0
                        inside.append(p)
                        level = median(Array(inside.suffix(25)))
                    }
                } else {
                    gap += 1
                    if gap >= 4 { break }
                }
                j += 1
            }
            let end = max(i + 1, j - (away >= 5 ? 4 : 0) - gap)
            for part in syllables(i..<end, loud) {
                let held = part.compactMap { pitches[$0] }
                guard !held.isEmpty else { continue }
                // The start slides into the note: its middle tells more.
                let core = held.count > 8 ? Array(held[(held.count / 4)..<(held.count * 9 / 10)]) : held
                let exact = median(core), peak = part.map { loud[$0] }.max() ?? 0
                found.append(MelodyNote(start: Double(part.lowerBound) * step, length: Double(part.count) * step, pitch: Int(exact.rounded()),
                                        exact: exact, velocity: min(120, max(45, Int(50 + 65 * peak / max(top, 0.0001))))))
            }
            i = max(end, i + 1)
        }
        return tidy(found)
    }

    /// Splits where the voice dips and comes back: "na-na-na" on one pitch.
    private static func syllables(_ range: Range<Int>, _ loud: [Double]) -> [Range<Int>] {
        guard range.count >= 16 else { return [range] }
        var out: [Range<Int>] = [], from = range.lowerBound
        var i = range.lowerBound + 7
        while i < range.upperBound - 7 {
            let before = loud[max(from, i - 15)..<i].max() ?? 0, after = loud[(i + 1)..<min(range.upperBound, i + 16)].max() ?? 0
            let around = loud[(i - 3)...(i + 3)].min() ?? 0
            if loud[i] <= around, loud[i] < 0.55 * min(before, after) {
                out.append(from..<i)
                from = i
                i += 7
            } else { i += 1 }
        }
        return out + [from..<range.upperBound]
    }

    /// Slides between notes and clicks are too short to be notes.
    private static func tidy(_ notes: [MelodyNote]) -> [MelodyNote] {
        var out: [MelodyNote] = [], early: Double?
        for note in notes {
            guard note.length >= 0.08 else {
                // The next note starts where the slide to it did.
                if early == nil { early = note.start }
                continue
            }
            var n = note
            if let e = early, n.start - e < 0.12 { n.length += n.start - e; n.start = e }
            early = nil
            out.append(n)
        }
        return out
    }

    private static func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }

    private static func smooth(_ p: [Double?]) -> [Double?] {
        p.indices.map { i in
            let near = p[max(0, i - 3)...min(p.count - 1, i + 3)].compactMap { $0 }
            guard p[i] != nil, near.count >= 4 else { return nil }
            return median(near)
        }
    }

    /// YIN: the shortest shift after which the sound repeats itself.
    private static func hertz(_ all: UnsafeBufferPointer<Float>, at start: Int, window: Int, maxLag: Int, rate: Double) -> Double? {
        guard let base = all.baseAddress else { return nil }
        let here = base + start
        var difference = [Double](repeating: 1, count: maxLag + 1), sum = 0.0
        for lag in 1...maxLag {
            var squared: Float = 0
            vDSP_distancesq(here, 1, here + lag, 1, &squared, vDSP_Length(window))
            let d = Double(squared)
            sum += d
            difference[lag] = sum > 0 ? d * Double(lag) / sum : 1
        }
        var lag = max(2, Int(rate / highest))
        while lag < maxLag, difference[lag] > 0.15 { lag += 1 }
        if lag >= maxLag {
            // A breathy voice never gets that clean: take the best there is.
            lag = (max(2, Int(rate / highest))..<maxLag).min { difference[$0] < difference[$1] }!
            guard difference[lag] < 0.3 else { return nil }
        }
        while lag + 1 < maxLag, difference[lag + 1] < difference[lag] { lag += 1 }
        let a = difference[lag - 1], b = difference[lag], c = difference[lag + 1], bend = a - 2 * b + c
        return rate / (Double(lag) + (bend > 0 ? 0.5 * (a - c) / bend : 0))
    }

    // MARK: - Tidying up

    public static func inBeats(_ notes: [MelodyNote], tempo: Double) -> [MelodyNote] {
        notes.map { var n = $0; n.start *= tempo / 60; n.length *= tempo / 60; return n }
    }

    /// Onto sixteenths. `fromFirst`: there was no metronome, so the first note sets the grid.
    public static func onGrid(_ notes: [MelodyNote], grid: Double = 0.25, fromFirst: Bool) -> [MelodyNote] {
        guard let first = notes.first else { return [] }
        let shift = fromFirst ? first.start : lag(notes, grid)
        var out: [MelodyNote] = []
        for note in notes {
            var n = note
            let end = ((note.end - shift) / grid).rounded() * grid
            n.start = max(0, ((note.start - shift) / grid).rounded() * grid)
            n.length = max(grid, end - n.start)
            if let last = out.last {
                // Two on one step: the longer one stays.
                if last.start >= n.start {
                    if last.length < n.length { out[out.count - 1] = n }
                    continue
                }
                if last.end > n.start { out[out.count - 1].length = n.start - last.start }
            }
            out.append(n)
        }
        return out
    }

    /// Most people come in a little late, always by about the same: that much isn't a rhythm.
    private static func lag(_ notes: [MelodyNote], _ grid: Double) -> Double {
        guard notes.count >= 4 else { return 0 }
        var re = 0.0, im = 0.0
        for n in notes { re += cos(2 * .pi * n.start / grid); im += sin(2 * .pi * n.start / grid) }
        guard (re * re + im * im).squareRoot() > 0.6 * Double(notes.count) else { return 0 }
        let part = atan2(im, re) / (2 * .pi)
        // Late far more often than early.
        return (part < -0.3 ? part + 1 : part) * grid
    }

    public static func key(of notes: [MelodyNote]) -> AudioAnalysis.Key? {
        var chroma = [Double](repeating: 0, count: 12)
        for n in notes { chroma[((n.pitch % 12) + 12) % 12] += n.length }
        guard chroma.filter({ $0 > 0 }).count >= 3 else { return nil }
        return AudioAnalysis.key(chroma: chroma.map { $0.squareRoot() })
    }

    /// Puts a hummed tune into a chosen key. A voice is often a little off as a whole, so it first finds
    /// the shift (under half a semitone) that brings most of the singing onto the scale, then moves every
    /// note to the nearest step of it. Keeps the octave and the shape: what is left is touch-up work.
    public static func fitted(_ notes: [MelodyNote], to key: AudioAnalysis.Key) -> [MelodyNote] {
        let scale = key.isMinor == true ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
        func nearest(_ x: Double) -> Int {
            let low = Int(floor(x)) - 2
            return (low...low + 4).filter { scale.contains((($0 - key.tonic) % 12 + 12) % 12) }
                .min { abs(Double($0) - x) < abs(Double($1) - x) } ?? Int(x.rounded())
        }
        func miss(_ shift: Double) -> Double {
            notes.reduce(0) { $0 + $1.length * abs($1.exact + shift - Double(nearest($1.exact + shift))) }
        }
        // Smallest shift first, so a voice already in tune stays where it is.
        let shifts = (0...9).flatMap { i -> [Double] in i == 0 ? [0] : [Double(i) * 0.05, -Double(i) * 0.05] }
        var best = 0.0, least = miss(0)
        for shift in shifts.dropFirst() where miss(shift) < least - 0.02 * notes.reduce(0, { $0 + $1.length }) {
            best = shift; least = miss(shift)
        }
        return notes.map { n in
            var n = n
            n.pitch = nearest(n.exact + best)
            n.exact = Double(n.pitch)
            return n
        }
    }

    /// Moves what is out of the scale to its nearest step.
    public static func inKey(_ notes: [MelodyNote], _ key: AudioAnalysis.Key) -> [MelodyNote] {
        let scale = key.isMinor == true ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
        func fits(_ p: Int) -> Bool { scale.contains(((p - key.tonic) % 12 + 12) % 12) }
        return notes.map { n in
            guard !fits(n.pitch) else { return n }
            var n = n
            n.pitch = [n.pitch - 1, n.pitch + 1].filter(fits).min { abs(Double($0) - n.exact) < abs(Double($1) - n.exact) } ?? n.pitch
            n.exact = Double(n.pitch)
            return n
        }
    }
}

/// A MIDI file reduced to notes in beats and one tempo.
public struct MIDINotes: Equatable, Sendable {
    public var tempo: Double
    public var notes: [MelodyNote]
    public init(tempo: Double, notes: [MelodyNote]) { self.tempo = tempo; self.notes = notes }

    public var beats: Double { notes.map(\.end).max() ?? 0 }

    private static let ticks = 480.0

    public var data: Data {
        func big(_ v: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        func delta(_ v: Int) -> [UInt8] {
            var out = [UInt8(v & 0x7F)], v = v >> 7
            while v > 0 { out.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            return out
        }
        var events: [(tick: Int, isOn: Bool, bytes: [UInt8])] = []
        for n in notes {
            let pitch = UInt8(min(127, max(0, n.pitch))), start = max(0, Int((n.start * Self.ticks).rounded()))
            events.append((start, true, [0x90, pitch, UInt8(min(127, max(1, n.velocity)))]))
            events.append((max(start + 1, Int((n.end * Self.ticks).rounded())), false, [0x80, pitch, 0]))
        }
        // A note ends before the next one of the same pitch begins.
        events.sort { ($0.tick, $0.isOn ? 1 : 0) < ($1.tick, $1.isOn ? 1 : 0) }
        var track: [UInt8] = [0, 0xFF, 0x51, 3] + big(Int((60_000_000 / tempo).rounded()), 3) + [0, 0xFF, 0x58, 4, 4, 2, 24, 8]
        var now = 0
        for e in events { track += delta(e.tick - now) + e.bytes; now = e.tick }
        track += [0, 0xFF, 0x2F, 0]
        return Data(Array("MThd".utf8) + big(6, 4) + big(0, 2) + big(1, 2) + big(Int(Self.ticks), 2) + Array("MTrk".utf8) + big(track.count, 4) + track)
    }

    public init?(data: Data) {
        let d = [UInt8](data)
        func big(_ i: Int, _ n: Int) -> Int { d[i..<i + n].reduce(0) { $0 << 8 | Int($1) } }
        guard d.count >= 14, d[0..<4].elementsEqual("MThd".utf8), d[12] & 0x80 == 0 else { return nil }
        let division = Double(big(12, 2))
        guard division > 0 else { return nil }
        var tempo: Double?, found: [MelodyNote] = []
        var i = 8 + big(4, 4)
        while i + 8 <= d.count {
            let isTrack = d[i..<i + 4].elementsEqual("MTrk".utf8), end = min(d.count, i + 8 + big(i + 4, 4))
            var p = i + 8
            i = end
            guard isTrack else { continue }
            func length() -> Int? {
                var v = 0
                for _ in 0..<4 { guard p < end else { return nil }; let b = d[p]; p += 1; v = v << 7 | Int(b & 0x7F); if b < 0x80 { return v } }
                return nil
            }
            var tick = 0, status: UInt8 = 0, open: [Int: (Int, Int)] = [:]
            while p < end {
                guard let wait = length(), p < end else { break }
                tick += wait
                if d[p] >= 0x80 { status = d[p]; p += 1 }
                if status == 0xFF {
                    guard p < end else { break }
                    let kind = d[p]
                    p += 1
                    guard let n = length(), p + n <= end else { break }
                    if kind == 0x51, n == 3, tempo == nil, big(p, 3) > 0 { tempo = 60_000_000 / Double(big(p, 3)) }
                    p += n
                } else if status == 0xF0 || status == 0xF7 {
                    guard let n = length() else { break }
                    p += n
                } else if status >= 0x80 {
                    let size = (0xC0...0xDF).contains(status) ? 1 : 2
                    guard p + size <= end else { break }
                    let note = Int(status & 0x0F) << 8 | Int(d[p]), value = size == 2 ? Int(d[p + 1]) : 0
                    p += size
                    let isOn = status & 0xF0 == 0x90 && value > 0
                    guard isOn || status & 0xF0 == 0x80 || status & 0xF0 == 0x90 else { continue }
                    if let (from, velocity) = open.removeValue(forKey: note), tick > from {
                        found.append(MelodyNote(start: Double(from) / division, length: Double(tick - from) / division, pitch: note & 0x7F, velocity: velocity))
                    }
                    if isOn { open[note] = (tick, value) }
                } else { break }
            }
        }
        self.init(tempo: tempo ?? 120, notes: found.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) })
    }
}
