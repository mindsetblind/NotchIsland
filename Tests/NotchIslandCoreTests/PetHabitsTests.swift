import Foundation
import Testing
@testable import NotchIslandCore

@Suite struct PetHabitsTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func stroke(_ xs: [Double], every step: Double) -> [Bool] {
        var d = StrokeDetector()
        return xs.enumerated().map { d.move(x: $1, at: start.addingTimeInterval(Double($0) * step)) }
    }

    @Test func backAndForthIsStroking() {
        #expect(stroke([0, 10, 20, 10, 0, 10, 20, 10, 0], every: 0.05).last == true)
    }

    @Test func passingByIsNot() {
        #expect(!stroke(Array(stride(from: 0, to: 60, by: 4)), every: 0.02).contains(true))
    }

    @Test func aShakyHandIsNot() {
        #expect(!stroke([10, 11, 10, 11, 10, 11, 10, 11, 10], every: 0.05).contains(true))
    }

    @Test func slowTurnsAreNot() {
        #expect(!stroke([0, 20, 0, 20, 0, 20, 0], every: 1).contains(true))
    }

    /// Checks every minute; returns the minutes when the pet yawned.
    private func yawns(minutes: Int, idle: (Int) -> TimeInterval) -> [Int] {
        var work = LongWork()
        return (0...minutes).filter { work.check(idle: idle($0), at: start.addingTimeInterval(Double($0) * 60)) }
    }

    @Test func yawnsAfterAnHourAndAHalfThenNowAndAgain() {
        #expect(yawns(minutes: 135) { _ in 0 } == [90, 110, 130])
    }

    @Test func aBreakStartsOver() {
        #expect(yawns(minutes: 150) { $0 == 80 ? 400 : 0 }.isEmpty)
    }

    @Test func aDarkScreenIsABreak() {
        var work = LongWork()
        _ = work.check(idle: 0, at: start)
        let tired = work.check(idle: 0, at: start.addingTimeInterval(3 * 3600))
        #expect(!tired)
    }
}

@Suite struct ChorusTests {
    private func lyrics(_ texts: [String]) -> SyncedLyrics? {
        SyncedLyrics(lrc: texts.enumerated().map { String(format: "[%02d:%02d.00] %@", $0 * 4 / 60, $0 * 4 % 60, $1) }.joined(separator: "\n"))
    }
    private let chorus = ["Come on", "Sing it loud", "All night"]

    @Test func theRepeatedPartIsTheChorus() throws {
        let l = try #require(lyrics(["a1", "a2", "a3", "a4"] + chorus + ["b1", "b2", "b3", "b4"] + chorus.map { $0 + "!" } + ["c1"]))
        #expect(l.choruses.map(\.lowerBound) == [16, 44])
        #expect(l.isChorus(at: 20))
        #expect(!l.isChorus(at: 32))
    }

    @Test func nothingRepeatsOrEverythingDoes() throws {
        #expect(try #require(lyrics(["a", "b", "c", "d", "e"])).choruses.isEmpty)
        #expect(try #require(lyrics(chorus + chorus + chorus)).choruses.isEmpty)
    }
}
