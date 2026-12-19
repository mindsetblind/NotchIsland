import Foundation

/// Lyrics with a time for every line (LRC format: `[01:23.45] text`).
public struct SyncedLyrics: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public let time: Double
        public let text: String
    }

    public let lines: [Line]

    public init?(lrc: String) {
        var out: [Line] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [Double] = []
            // One text may carry several stamps: "[00:10.00][01:10.00] chorus".
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                guard let t = Self.seconds(rest[rest.index(after: rest.startIndex)..<end]) else { break }
                times.append(t)
                rest = rest[rest.index(after: end)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            out += times.map { Line(time: $0, text: text) }
        }
        guard !out.isEmpty else { return nil }
        lines = out.sorted { $0.time < $1.time }
    }

    /// The line being sung at `position`; nil before the first one and during instrumental gaps (empty lines).
    public func line(at position: Double) -> String? {
        guard let i = index(at: position), !lines[i].text.isEmpty else { return nil }
        return lines[i].text
    }

    /// When the shown line changes next, so nobody has to poll.
    public func nextChange(after position: Double) -> Double? {
        lines.first { $0.time > position }?.time
    }

    private func index(at position: Double) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    private static func seconds(_ s: Substring) -> Double? {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]), m >= 0, sec >= 0 else { return nil }
        return m * 60 + sec
    }
}
