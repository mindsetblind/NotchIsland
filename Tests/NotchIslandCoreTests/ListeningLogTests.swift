import Foundation
import Testing
@testable import NotchIslandCore

@Suite struct ListeningLogTests {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    /// Friday, 20:00.
    private let now = ISO8601DateFormatter().date(from: "2026-12-18T20:00:00Z")!

    private func report(_ title: String, _ position: Double = 0, playing: Bool = true, length: Double = 200) -> ListeningMeter.Report {
        .init(title: title, artist: "X", length: length, position: position, isPlaying: playing)
    }

    @Test func pollsOfOneTrackAddUpToOnePlay() {
        var log = ListeningLog(), meter = ListeningMeter()
        for i in 0...10 { meter.report(report("a", Double(i) * 10), at: now.addingTimeInterval(Double(i) * 10), into: &log) }
        #expect(log.plays.count == 1)
        #expect(log.plays[0].seconds == 100)
        #expect(log.plays[0].start == now)
    }

    @Test func aPauseIsNotListening() {
        var log = ListeningLog(), meter = ListeningMeter()
        meter.report(report("a"), at: now, into: &log)
        meter.report(report("a", 50, playing: false), at: now.addingTimeInterval(50), into: &log)
        meter.report(report("a", 50), at: now.addingTimeInterval(1000), into: &log)
        meter.report(nil, at: now.addingTimeInterval(1030), into: &log)
        #expect(log.plays.map(\.seconds) == [80])
    }

    @Test func aLongSilenceCountsOnlyTheRestOfTheTrack() {
        var log = ListeningLog(), meter = ListeningMeter()
        meter.report(report("a", 150), at: now, into: &log)
        meter.report(report("b"), at: now.addingTimeInterval(5000), into: &log)
        #expect(log.plays.map(\.seconds) == [50])
    }

    @Test func sleepIsSkipped() {
        var log = ListeningLog(), meter = ListeningMeter()
        meter.report(report("a"), at: now, into: &log)
        meter.skip(to: now.addingTimeInterval(8000))
        meter.report(report("a", 10), at: now.addingTimeInterval(8010), into: &log)
        #expect(log.plays.map(\.seconds) == [10])
    }

    @Test func returningToATrackIsANewPlay() {
        var log = ListeningLog(), meter = ListeningMeter()
        for (i, t) in ["a", "b", "a", "b"].enumerated() { meter.report(report(t), at: now.addingTimeInterval(Double(i) * 40), into: &log) }
        #expect(log.plays.map(\.title) == ["a", "b", "a"])
    }

    @Test func weekSumsAndRanks() {
        var log = ListeningLog()
        func add(_ title: String, _ artist: String, daysAgo: Double, seconds: Double) {
            log.add(title: title, artist: artist, length: 200, seconds: seconds, at: now.addingTimeInterval(-daysAgo * 86400), sameAsLast: false)
        }
        add("old", "X", daysAgo: 8, seconds: 500)
        add("hit", "X", daysAgo: 1, seconds: 600)      // three times in a row
        add("skipped", "Y", daysAgo: 1, seconds: 10)
        add("long", "Z", daysAgo: 0, seconds: 200)
        add("Hit", "x", daysAgo: 0, seconds: 200)
        let week = log.week(now: now, calendar: utc)
        #expect(week.seconds == 1010)
        #expect(week.before == 500)
        #expect(week.days.map(\.seconds) == [0, 0, 0, 0, 0, 610, 400])
        #expect(week.tracks.map(\.title) == ["hit", "long"])
        #expect(week.tracks.first?.times == 4)
        #expect(week.artists.map(\.title) == ["X", "Z"])
        #expect(week.favouritePart == .evening)
    }

    @Test func oldAndAccidentalPlaysAreDropped() {
        var log = ListeningLog()
        log.add(title: "old", artist: "", length: 0, seconds: 100, at: now.addingTimeInterval(-40 * 86400), sameAsLast: false)
        log.add(title: "blink", artist: "", length: 0, seconds: 1, at: now, sameAsLast: false)
        log.add(title: "kept", artist: "", length: 0, seconds: 100, at: now, sameAsLast: false)
        log.prune(now: now, calendar: utc)
        #expect(log.plays.map(\.title) == ["kept"])
    }

    @Test func emptyWeek() {
        let week = ListeningLog().week(now: now, calendar: utc)
        #expect(week.seconds == 0 && week.before == nil && week.days.count == 7 && week.favouritePart == nil)
    }
}
