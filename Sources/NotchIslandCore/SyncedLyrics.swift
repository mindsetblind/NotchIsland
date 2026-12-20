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
        choruses = Self.choruses(in: lines)
    }

    /// Parts sung more than once, three lines or longer. Empty when nearly everything repeats: then
    /// there is nothing to single out.
    public let choruses: [ClosedRange<Double>]

    public func isChorus(at position: Double) -> Bool { choruses.contains { $0.contains(position) } }

    private static func choruses(in all: [Line]) -> [ClosedRange<Double>] {
        let lines = all.filter { !$0.text.isEmpty }
        func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let keys = lines.map { key($0.text) }
        /// The same three lines in a row somewhere else.
        var seen: [[String]: [Int]] = [:]
        for i in keys.indices.dropLast(2) { seen[Array(keys[i...i + 2]), default: []].append(i) }
        var inside = Array(repeating: false, count: lines.count)
        for (run, at) in seen where Set(run).count > 1 && (at.last ?? 0) - (at.first ?? 0) >= 3 {
            for i in at { for j in i...i + 2 { inside[j] = true } }
        }
        guard let first = lines.first, let last = lines.last, inside.contains(true) else { return [] }
        var out: [ClosedRange<Double>] = []
        var i = 0
        while i < lines.count {
            guard inside[i] else { i += 1; continue }
            var j = i
            while j + 1 < lines.count, inside[j + 1], lines[j + 1].time - lines[j].time < 15 { j += 1 }
            let end = j + 1 < lines.count ? min(lines[j + 1].time, lines[j].time + 6) : lines[j].time + 6
            out.append(lines[i].time...end)
            i = j + 1
        }
        let sung = out.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return sung > 0.7 * (last.time - first.time) ? [] : out
    }

    /// The line being sung at `position`; nil before the first one and during instrumental gaps (empty lines).
    /// A pause of a few seconds between verses keeps the last line, so the island doesn't jump.
    public func line(at position: Double) -> String? {
        shownIndex(at: position).map { lines[$0].text }
    }

    /// When the line shown at `position` starts and when its singing ends (nil for the last line).
    public func span(at position: Double) -> (start: Double, end: Double?)? {
        shownIndex(at: position).map { (lines[$0].time, $0 + 1 < lines.count ? lines[$0 + 1].time : nil) }
    }

    private func shownIndex(at position: Double) -> Int? {
        guard let i = index(at: position) else { return nil }
        if !lines[i].text.isEmpty { return i }
        guard i > 0, i + 1 < lines.count, lines[i + 1].time - lines[i].time <= 6, !lines[i - 1].text.isEmpty else { return nil }
        return i - 1
    }

    /// When the shown line changes next, so nobody has to poll.
    public func nextChange(after position: Double) -> Double? {
        let line = lines.first { $0.time > position }?.time
        let end = choruses.first { $0.contains(position) && $0.upperBound > position }?.upperBound
        return [line, end].compactMap { $0 }.min()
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
        let time = m * 60 + sec
        return time < 86400 ? time : nil
    }
}
