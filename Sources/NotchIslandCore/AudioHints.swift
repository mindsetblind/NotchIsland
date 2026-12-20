import Foundation

/// What a file says about itself: loop packs put the tempo and key in the name, and WAV loops carry the
/// number of beats inside. Better than any estimate.
public struct AudioHints: Equatable, Sendable {
    public var tempo: Double?
    public var key: AudioAnalysis.Key?
    /// Numbers that may be a tempo: trusted only when the sound agrees.
    public var maybe: [Double] = []

    public init(tempo: Double? = nil, key: AudioAnalysis.Key? = nil, maybe: [Double] = []) {
        self.tempo = tempo; self.key = key; self.maybe = maybe
    }

    public init(name: String) {
        let lower = name.lowercased()
        for pattern in [#"(\d{2,3}(?:\.\d+)?)[ _-]?bpm"#, #"bpm[ _-]?(\d{2,3})(?!\d)"#] {
            if let m = lower.firstGroup(pattern), let v = Double(m), (40...250).contains(v) { tempo = v; break }
        }
        let words = name.split { " _-()[],.".contains($0) }.map(String.init)
        for (i, word) in words.enumerated() {
            if word.count <= 3, let v = Double(word), (60...200).contains(v) { maybe.append(v) }
            if key == nil { key = Self.key(word, next: i + 1 < words.count ? words[i + 1] : nil) }
        }
        // "142 D#min name": the way beats are shared.
        if tempo == nil, key != nil, let first = words.first, let v = maybe.first, Double(first) == v { tempo = v }
    }

    private static let minors: Set = ["m", "min", "minor", "phrygian", "dorian", "aeolian"]
    private static let majors: Set = ["maj", "major", "lydian", "mixolydian"]

    /// "Am", "F#", "Bbmin", "a minor". A lone letter is more often just a letter.
    private static func key(_ word: String, next: String?) -> AudioAnalysis.Key? {
        guard let m = word.firstMatch(of: #/^([A-Ga-g])([#♯b♭]?)([A-Za-z]*)$/#) else { return nil }
        let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][m.1.uppercased()]!
        let shift = m.2 == "#" || m.2 == "♯" ? 1 : m.2.isEmpty ? 0 : -1
        let isCapital = m.1.first!.isUppercase
        let own = m.3 == "M" ? "maj" : m.3.lowercased()
        guard own.isEmpty || minors.contains(own) || majors.contains(own) else { return nil }
        // "am" and "em" are words, "Am" and "a#m" are keys.
        if own == "m", !isCapital, m.2.isEmpty { return nil }
        let mode = own.isEmpty ? next?.lowercased() ?? "" : own
        let isMinor: Bool? = minors.contains(mode) ? true : majors.contains(mode) ? false : nil
        guard isMinor != nil || (isCapital && !m.2.isEmpty) || (m.2 == "#" && own.isEmpty) else { return nil }
        return .init(tonic: (base + shift + 12) % 12, isMinor: isMinor)
    }

    /// The ACID chunk of a WAV loop says how many beats it holds. `head`: the file, or enough of it.
    public static func beats(inWAV data: Data) -> Int? {
        let d = [UInt8](data)
        func number(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24 }
        guard d.count > 12, d[0..<4].elementsEqual("RIFF".utf8), d[8..<12].elementsEqual("WAVE".utf8) else { return nil }
        var i = 12
        while i + 8 <= d.count {
            let size = number(i + 4)
            if d[i..<i + 4].elementsEqual("acid".utf8) {
                // Bit 0: a one-shot, the beats mean nothing.
                guard size >= 24, i + 24 <= d.count, number(i + 8) & 1 == 0 else { return nil }
                let beats = number(i + 20)
                return (1...1024).contains(beats) ? beats : nil
            }
            i += 8 + size + size % 2
        }
        return nil
    }

    /// The tempo to show: what the file says, else the estimate, moved to a number from the name it fits.
    public func settle(tempo estimate: Double?) -> Double? {
        if let tempo { return tempo }
        guard let estimate else { return nil }
        for hint in maybe {
            for k in [1.0, 2, 0.5] where abs(estimate * k / hint - 1) < 0.02 { return hint }
        }
        return estimate
    }
}

private extension String {
    func firstGroup(_ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let r = Range(m.range(at: 1), in: self) else { return nil }
        return String(self[r])
    }
}
