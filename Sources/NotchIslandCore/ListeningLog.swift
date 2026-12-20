import Foundation

/// What played on this Mac and for how long. Kept only here, and only for a few weeks.
public struct ListeningLog: Codable, Equatable, Sendable {
    public struct Play: Codable, Equatable, Sendable {
        public var title: String
        public var artist: String
        public var start: Date
        /// Listened for, not the track's length.
        public var seconds: Double
        /// The track's length; 0 = unknown.
        public var length: Double
        /// The same listening as the entry before, past midnight.
        public var continues: Bool?

        /// How many times it was heard: a track on repeat is one entry. A track skipped early doesn't count.
        static func times(_ seconds: Double, _ length: Double) -> Int {
            guard length >= 1 else { return seconds >= 30 ? 1 : 0 }   // shorter than a second = unknown
            guard seconds >= min(30, length / 2) else { return 0 }
            return max(1, Int(min(100_000, (seconds / length).rounded())))
        }
    }

    public private(set) var plays: [Play] = []
    public static let keepDays = 35

    public init() {}

    /// Adds listening time: to the last entry while the same track goes on, otherwise as a new one.
    /// Every day gets its own entry, so listening through midnight is shared between both.
    public mutating func add(title: String, artist: String, length: Double, seconds: Double, at start: Date, sameAsLast: Bool,
                             calendar: Calendar = .current) {
        guard seconds > 0, !title.isEmpty else { return }
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? .distantFuture
        let today = min(seconds, midnight.timeIntervalSince(start))
        let goesOn = sameAsLast && plays.last?.title == title && plays.last?.artist == artist
        if goesOn, let i = plays.indices.last, calendar.isDate(plays[i].start, inSameDayAs: start) {
            plays[i].seconds += today
            if length > 0 { plays[i].length = length }
        } else {
            plays.append(Play(title: title, artist: artist, start: start, seconds: today, length: length, continues: goesOn ? true : nil))
        }
        // One report covers a track at most; anything past the next day too would be a broken number.
        guard seconds > today else { return }
        let rest = min(seconds - today, 86400)
        plays.append(Play(title: title, artist: artist, start: midnight, seconds: rest, length: length, continues: true))
    }

    public mutating func prune(now: Date = Date(), calendar: Calendar = .current) {
        guard let oldest = calendar.date(byAdding: .day, value: -Self.keepDays, to: now) else { return }
        plays.removeAll { $0.start < oldest || $0.seconds < 5 }
    }

    // MARK: - The week

    public enum PartOfDay: CaseIterable, Sendable { case night, morning, day, evening }

    public struct Week: Equatable, Sendable {
        public struct Item: Equatable, Sendable {
            public let title: String
            public let artist: String
            public let times: Int
            public let seconds: Double
        }
        public struct Day: Equatable, Sendable {
            public let date: Date
            public let seconds: Double
        }

        public var seconds = 0.0
        /// The seven days before these; nil when nothing was kept from then.
        public var before: Double?
        /// Seven, the last one is today.
        public var days: [Day] = []
        public var tracks: [Item] = []
        public var artists: [Item] = []
        public var favouritePart: PartOfDay?
    }

    /// The last seven days including today.
    public func week(now: Date = Date(), calendar: Calendar = .current, top: Int = 5) -> Week {
        var week = Week()
        let today = calendar.startOfDay(for: now)
        func day(_ back: Int) -> Date { calendar.date(byAdding: .day, value: -back, to: today) ?? today }
        let start = day(6), earlier = day(13)

        var byDay: [Date: Double] = [:], byPart: [PartOfDay: Double] = [:]
        var tracks: [[String]: (item: Play, times: Int, seconds: Double)] = [:]
        var artists: [String: (name: String, times: Int, seconds: Double)] = [:]
        var before: (play: Play, seconds: Double)?
        for play in plays {
            // A track heard through midnight is one play, counted on the day it became one.
            let same = play.continues == true && before?.play.title == play.title && before?.play.artist == play.artist
            let heard = same ? before?.seconds ?? 0 : 0
            let total = Play.times(heard + play.seconds, play.length), counted = heard > 0 ? Play.times(heard, play.length) : 0
            before = (play, heard + play.seconds)
            guard play.start >= earlier, play.start <= now else { continue }   // the clock may have been set back
            guard play.start >= start else { week.before = (week.before ?? 0) + play.seconds; continue }
            week.seconds += play.seconds
            byDay[calendar.startOfDay(for: play.start), default: 0] += play.seconds
            byPart[Self.part(calendar.component(.hour, from: play.start)), default: 0] += play.seconds
            guard total > 0 else { continue }
            let times = total - counted, seconds = play.seconds + (counted == 0 ? heard : 0)
            let id = [play.title.lowercased(), play.artist.lowercased()]
            let t = tracks[id] ?? (play, 0, 0)
            tracks[id] = (t.item, t.times + times, t.seconds + seconds)
            guard !play.artist.isEmpty else { continue }
            let a = artists[id[1]] ?? (play.artist, 0, 0)
            artists[id[1]] = (a.name, a.times + times, a.seconds + seconds)
        }
        week.days = (0..<7).reversed().map { .init(date: day($0), seconds: byDay[day($0)] ?? 0) }
        week.favouritePart = PartOfDay.allCases.filter { (byPart[$0] ?? 0) > 0 }.max { byPart[$0]! < byPart[$1]! }
        week.tracks = tracks.values.map { .init(title: $0.item.title, artist: $0.item.artist, times: $0.times, seconds: $0.seconds) }
            .sorted { ($0.times, $0.seconds, $1.title) > ($1.times, $1.seconds, $0.title) }.prefix(top).map { $0 }
        week.artists = artists.values.map { .init(title: $0.name, artist: "", times: $0.times, seconds: $0.seconds) }
            .sorted { ($0.seconds, $1.title) > ($1.seconds, $0.title) }.prefix(top).map { $0 }
        return week
    }

    private static func part(_ hour: Int) -> PartOfDay {
        switch hour {
        case 0..<6: return .night
        case 6..<12: return .morning
        case 12..<18: return .day
        default: return .evening
        }
    }
}

/// Turns "this is playing now" reports, which come seconds or a whole track apart, into listening time.
public struct ListeningMeter: Sendable {
    public struct Report: Equatable, Sendable {
        public var title: String, artist: String
        public var length: Double, position: Double
        public var isPlaying: Bool
        public init(title: String, artist: String, length: Double, position: Double, isPlaying: Bool) {
            self.title = title; self.artist = artist
            self.length = length; self.position = position; self.isPlaying = isPlaying
        }
        func isSame(_ o: Report) -> Bool { title == o.title && artist == o.artist }
    }

    private var last: (report: Report, at: Date)?
    /// The last entry of the log belongs to the track of `last`.
    private var going = false

    public init() {}

    public mutating func report(_ new: Report?, at now: Date, into log: inout ListeningLog) {
        if let last, last.report.isPlaying {
            let r = last.report
            let same = new.map(r.isSame) ?? false
            var heard = max(0, now.timeIntervalSince(last.at))
            if r.length > 0 { heard = min(heard, same ? r.length : max(0, r.length - r.position)) } else { heard = min(heard, 600) }
            log.add(title: r.title, artist: r.artist, length: r.length, seconds: heard, at: last.at, sameAsLast: going)
            if heard > 0 { going = true }
        }
        if let last, let new, last.report.isSame(new) {} else { going = false }
        last = new.map { ($0, now) }
    }

    /// The Mac slept: the time since the last report was not music.
    public mutating func skip(to now: Date) {
        if let l = last { last = (l.report, now) }
    }
}
