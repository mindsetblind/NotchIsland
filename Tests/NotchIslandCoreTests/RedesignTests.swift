import Foundation
import Testing
@testable import NotchIslandCore

struct CoverPaletteTests {
    typealias RGB = CoverPalette.RGB

    @Test func redCoverGivesRedAccent() {
        let p = CoverPalette.make(from: Array(repeating: RGB(0.7, 0.2, 0.15), count: 30) + Array(repeating: RGB(0, 0, 0), count: 70))
        #expect(p.accent.r > p.accent.g && p.accent.r > p.accent.b)
        #expect(p.accent.luma >= 0.44)
    }

    @Test func greyCoverIsSilver() {
        #expect(CoverPalette.make(from: (0..<100).map { let v = Double($0) / 100; return RGB(v, v, v) }) == .silver)
        #expect(CoverPalette.make(from: []) == .silver)
    }

    @Test func darkBlueStaysReadable() {
        let p = CoverPalette.make(from: Array(repeating: RGB(0.02, 0.05, 0.4), count: 50))
        #expect(p.accent.luma >= 0.44)
        #expect(p.accent.b > p.accent.r)
    }
}

struct SyncedLyricsTests {
    @Test func picksTheLineByTime() throws {
        let l = try #require(SyncedLyrics(lrc: "[ar:Someone]\n[00:10.50] one\n[00:20.00]\n[00:05.00][00:30.00] again"))
        #expect(l.line(at: 1) == nil)
        #expect(l.line(at: 6) == "again")
        #expect(l.line(at: 11) == "one")
        #expect(l.line(at: 25) == nil)      // instrumental gap
        #expect(l.line(at: 99) == "again")
        #expect(l.nextChange(after: 6) == 10.5)
        #expect(l.nextChange(after: 30) == nil)
    }

    @Test func plainTextIsNotSynced() { #expect(SyncedLyrics(lrc: "just words\nand more") == nil) }
}

struct AgentHistoryTests {
    private func claude(_ extra: String) -> RecentSession? {
        AgentHistoryParser.claudeSession(Data(#"{"sessionId":"local_1","cliSessionId":"c1","title":"T","lastActivityAt":1797710999876\#(extra)}"#.utf8))
    }

    @Test func claudeStates() {
        #expect(claude("")?.status == .done)
        #expect(claude(#","turnOpenAt":1797710996826"#)?.status == .working)
        #expect(claude(#","turnOpenAt":null,"error":"limit""#)?.status == .failed)
        #expect(claude(#","interruptedByQuitAt":1"#)?.status == .interrupted)
        #expect(claude(#","isArchived":true"#) == nil)
        #expect(AgentHistoryParser.claudeSession(Data("[]".utf8)) == nil)
    }

    @Test func codexTailGivesStateAndTheTightestLimit() {
        let text = """
        {"type":"event_msg","payload":{"type":"task_started"}}
        {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":76.0,"resets_at":100},"secondary":{"used_percent":86.0,"resets_at":200}}}}
        {"type":"event_msg","payload":{"type":"task_complete"}}
        """
        let tail = AgentHistoryParser.codexTail(text)
        #expect(tail.status == .done)
        #expect(tail.limit?.usedPercent == 86)
        #expect(tail.limit?.resetsAt == Date(timeIntervalSince1970: 200))
        #expect(AgentHistoryParser.codexTail("broken {").status == nil)
    }

    @Test func codexHelpersAndNames() {
        #expect(AgentHistoryParser.isCodexHelper(firstLine: #"{"payload":{"source":{"subagent":{"other":"guardian"}}}}"#))
        #expect(!AgentHistoryParser.isCodexHelper(firstLine: #"{"payload":{"source":"vscode"}}"#))
        #expect(AgentHistoryParser.codexIndex("{\"id\":\"a\",\"thread_name\":\"old\"}\n{\"id\":\"a\",\"thread_name\":\"new\"}") == ["a": "new"])
    }

    @Test func timesInWords() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_797_681_600)   // 2026-12-19 12:00 UTC, Saturday
        #expect(AgentHistoryParser.ago(now.addingTimeInterval(-720), now: now, calendar: cal) == "12 мин")
        #expect(AgentHistoryParser.ago(now.addingTimeInterval(-20 * 3600), now: now, calendar: cal) == "вчера")
        #expect(AgentHistoryParser.ago(now.addingTimeInterval(-5 * 86400), now: now, calendar: cal) == "5 дн.")
        #expect(AgentLimit(usedPercent: 1, resetsAt: now.addingTimeInterval(7200)).resetText(now: now, calendar: cal) == "сброс через 2 ч")
        #expect(AgentLimit(usedPercent: 1, resetsAt: now.addingTimeInterval(5 * 86400)).resetText(now: now, calendar: cal) == "сброс в четверг")
        #expect(AgentLimit(usedPercent: 1, resetsAt: now.addingTimeInterval(-1)).resetText(now: now, calendar: cal) == nil)
    }

    @Test func clipLooks() {
        func look(_ s: String, _ k: ClipItem.Kind = .text) -> ClipLook { .of(ClipItem(text: s, kind: k, copiedAt: Date())) }
        #expect(look("#8fb4ff") == .color("#8FB4FF"))
        #expect(look("https://www.github.com/a/b", .link) == .link(host: "github.com", rest: "a/b"))
        #expect(look("let i = Island()\nfunc a() -> Int { 1 }") == .code)
        #expect(look("Просто текст") == .text)
    }
}
