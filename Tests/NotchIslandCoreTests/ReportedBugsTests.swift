import Foundation
import Testing
@testable import NotchIslandCore

/// Bugs from the review of 1.9 (2026-12-20), each with the data that used to trigger it.
@Suite struct ReportedBugsTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-18T20:00:00Z")!
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    private func temporaryFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    @Test func resultsWithTheSameNameAllSurvive() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let base = dir.appendingPathComponent("test")
        let urls = try await withThrowingTaskGroup(of: URL.self) { group in
            for i in 0..<40 {
                group.addTask {
                    let made = dir.appendingPathComponent(".made-\(i)")
                    try Data("\(i)".utf8).write(to: made)
                    return try FreeName.place(made, as: base, "txt")
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(Set(urls).count == 40)
        #expect(Set(try urls.map { try String(contentsOf: $0, encoding: .utf8) }).count == 40)
    }

    @Test func anAbsurdClaudePercentIsSkipped() throws {
        func limit(_ percents: String...) -> Int? {
            let windows = percents.map { #"{"kind":"session","percent":\#($0)}"# }.joined(separator: ",")
            let json = #"{"cachedUsageUtilization":{"fetchedAtMs":1,"utilization":{"limits":[\#(windows)]}}}"#
            return AgentHistoryParser.claudeLimit(Data(json.utf8), now: now)?.limit.usedPercent
        }
        #expect(limit("1e25") == nil)
        #expect(limit("1e25", "40") == 40)
        #expect(limit("0") == 0)
        #expect(limit("100") == 100)
        #expect(limit("104") == 100)
    }

    @Test func anAbsurdCodexPercentIsSkipped() {
        func limit(_ percent: String) -> Int? {
            let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":\#(percent),"resetsAt":1e25}}}}"#
            return AgentHistoryParser.codexLimit(answer: Data(json.utf8), id: 2)?.usedPercent
        }
        #expect(limit("1e25") == nil)
        #expect(limit("-1e25") == nil)
        #expect(limit("55") == 55)
    }

    @Test func anAbsurdResetDateHidesOnlyTheHint() throws {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":99,"resetsAt":1e25}}}}"#
        let limit = try #require(AgentHistoryParser.codexLimit(answer: Data(json.utf8), id: 2))
        #expect(limit.usedPercent == 99)
        #expect(limit.resetText(now: now) == nil)
        #expect(AgentLimit(usedPercent: 1, resetsAt: now.addingTimeInterval(-5)).resetText(now: now) == nil)
        #expect(AgentLimit(usedPercent: 1, resetsAt: now.addingTimeInterval(90 * 60)).resetText(now: now) == "сброс через 2 ч")
    }

    @Test func repeatedHomeIDsDoNotBreakThePlan() throws {
        let json = #"{"rooms":[{"id":"a"},{"id":"a"}],"devices":[{"id":"l","type":"devices.types.light","room":"a"},{"id":"l","type":"devices.types.light","room":"a"}]}"#
        let home = try YandexHome.parseUserInfo(Data(json.utf8))
        #expect(home.rooms.count == 1)
        #expect(home.lamps.count == 1)
        var layout = HomeLayout(lamps: ["l": .init(x: 1, y: 1)])
        #expect(HomePlan.make(home, layout: layout).lamps.first?.x == 1)
        // A saved layout can hold them too.
        let extra = HomeLayout.ExtraRoom(id: "extra-1", name: "x", rect: .init(x: 0, y: 0, width: 2, depth: 2))
        layout.extras = [extra, extra]
        #expect(HomePlan.make(home, layout: layout).lamps.count == 1)
    }

    @Test func anAbsurdTrackLengthIsUnknown() {
        var log = ListeningLog()
        log.add(title: "a", artist: "x", length: 1e-20, seconds: 60, at: now.addingTimeInterval(-60), sameAsLast: false, calendar: utc)
        #expect(log.week(now: now, calendar: utc).tracks.first?.times == 1)
        var long = ListeningLog()
        long.add(title: "a", artist: "x", length: 1, seconds: 1e30, at: now.addingTimeInterval(-60), sameAsLast: false, calendar: utc)
        _ = long.week(now: now, calendar: utc)
    }

    @MainActor @Test func anExpiredAlertDoesNotComeBack() {
        var t = now
        let c = ActivityCoordinator<String>(now: { t }, scheduler: { _, _ in {} })   // the timer is late
        c.post(ActivityID(.battery), "battery", duration: 2, priority: 10)
        t = now.addingTimeInterval(3)
        c.post(ActivityID(.agent), "agent", duration: 3, priority: 90)
        #expect(c.current?.payload == "agent")
        t = now.addingTimeInterval(7)
        c.advance()
        #expect(c.current == nil)
    }

    @MainActor @Test func unpinningAppliesTheLimitsAtOnce() throws {
        var t = now
        let s = ClipboardStore(fileURL: nil, policy: ClipboardPolicy(maxItems: 5, maxAge: 1000), now: { t })
        s.add("first")
        s.setPinned(try #require(s.items.first).id, true)
        for i in 0..<5 { t += 1; s.add("other \(i)") }
        s.setPinned(try #require(s.items.first { $0.text == "first" }).id, false)
        #expect(s.items.count == 5)

        let old = ClipboardStore(fileURL: nil, policy: ClipboardPolicy(maxAge: 10), now: { t })
        old.add("old")
        old.setPinned(try #require(old.items.first).id, true)
        t += 11
        old.setPinned(try #require(old.items.first).id, false)
        #expect(old.items.isEmpty)
    }

    @MainActor @Test func copyingAgainForgetsWhatIsTooOld() {
        var t = now
        let s = ClipboardStore(fileURL: nil, policy: ClipboardPolicy(maxAge: 10), now: { t })
        s.add("B")
        t += 1
        s.add("C")
        t += 10
        #expect(s.add("C") == .bumped)
        #expect(s.items.map(\.text) == ["C"])
    }

    @MainActor @Test func everyUnreadableHistoryIsKept() throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("clip.json")
        func kept() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.contains("unreadable") }.map { try String(contentsOf: $0, encoding: .utf8) })
        }
        for i in 1...2 {
            try Data("bad\(i)".utf8).write(to: file)
            _ = ClipboardStore(fileURL: file)
        }
        #expect(try kept() == ["bad1", "bad2"])
        for i in 3...8 {
            try Data("bad\(i)".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(i))], ofItemAtPath: file.path)
            _ = ClipboardStore(fileURL: file)
        }
        #expect(try kept() == ["bad6", "bad7", "bad8"])
    }

    @Test func aFlickInOneEventChangesTheTrack() {
        var missed = 0
        for length in 40..<140 {
            for parts in 1...10 {
                var swipe = IslandSwipe()
                let actions = (0..<parts).compactMap { _ in swipe.move(dx: -Double(length) / Double(parts), dy: 0) }
                if actions != [.next] { missed += 1 }
            }
        }
        #expect(missed == 0)
    }

    @Test func listeningThroughMidnightIsSplit() {
        let before = ISO8601DateFormatter().date(from: "2026-12-17T23:59:50Z")!
        var log = ListeningLog()
        log.add(title: "a", artist: "x", length: 200, seconds: 60, at: before, sameAsLast: false, calendar: utc)
        log.add(title: "a", artist: "x", length: 200, seconds: 140, at: before.addingTimeInterval(60), sameAsLast: true, calendar: utc)
        let week = log.week(now: now, calendar: utc)
        #expect(week.days.suffix(2).map(\.seconds) == [10, 190])
        // Still one play of the track, also when both halves are long enough to count.
        #expect(week.tracks.first?.times == 1)
        #expect(week.tracks.first?.seconds == 200)
        var even = ListeningLog()
        even.add(title: "a", artist: "x", length: 200, seconds: 200, at: before.addingTimeInterval(-90), sameAsLast: false, calendar: utc)
        #expect(even.week(now: now, calendar: utc).tracks.first?.times == 1)
        #expect(even.week(now: now, calendar: utc).tracks.first?.seconds == 200)
        // A track on repeat from the evening into the next day.
        var log2 = ListeningLog()
        log2.add(title: "a", artist: "x", length: 200, seconds: 10, at: before, sameAsLast: false, calendar: utc)
        log2.add(title: "a", artist: "x", length: 200, seconds: 50, at: before.addingTimeInterval(10), sameAsLast: true, calendar: utc)
        #expect(log2.week(now: now, calendar: utc).days.suffix(2).map(\.seconds) == [10, 50])
    }

    @Test func playsFromTheFutureDoNotCount() {
        var log = ListeningLog()
        log.add(title: "a", artist: "x", length: 200, seconds: 60, at: now.addingTimeInterval(-60), sameAsLast: false, calendar: utc)
        log.add(title: "b", artist: "y", length: 200, seconds: 60, at: now.addingTimeInterval(86400), sameAsLast: false, calendar: utc)
        let week = log.week(now: now, calendar: utc)
        #expect(week.seconds == 60)
        #expect(week.seconds == week.days.reduce(0) { $0 + $1.seconds })
        #expect(week.tracks.map(\.title) == ["a"])
    }

    @Test func anEndlessTimeInTheLyricsIsSkipped() throws {
        let l = try #require(SyncedLyrics(lrc: "[00:01]a\n[1e308:02]b\n[00:05]c"))
        #expect(l.lines.map(\.text) == ["a", "c"])
        #expect(l.nextChange(after: 2) == 5)
        #expect(l.nextChange(after: 6) == nil)
    }

    @MainActor @Test func clearingTheHistoryRemovesItsUnreadableCopiesToo() throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("clip.json")
        let neighbour = dir.appendingPathComponent("usage.json")
        try Data("{}".utf8).write(to: neighbour)
        for clear in [{ (s: ClipboardStore) in s.clearAll() }, { (s: ClipboardStore) in s.fileURL = nil }] {
            try Data("bad".utf8).write(to: file)
            let s = ClipboardStore(fileURL: file)
            s.add("text")
            clear(s)
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["usage.json"])
        }
    }
}
