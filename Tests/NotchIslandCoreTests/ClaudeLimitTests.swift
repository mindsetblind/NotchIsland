import Foundation
import Testing
@testable import NotchIslandCore

struct ClaudeLimitTests {
    private let config = Data(#"""
    {"cachedUsageUtilization":{"fetchedAtMs":1000000000000,"utilization":{"limits":[
     {"kind":"session","percent":67,"resets_at":"2001-09-09T03:00:00.558214+00:00"},
     {"kind":"weekly_all","percent":15,"resets_at":"2001-09-14T04:00:00+00:00"},
     {"kind":"weekly_scoped","percent":99,"resets_at":null}]}}}
    """#.utf8)

    @Test func showsTheFullerWindow() throws {
        let now = Date(timeIntervalSince1970: 1_000_000_000)   // 2001-09-09 01:46:40 UTC
        let found = try #require(AgentHistoryParser.claudeLimit(config, now: now))
        #expect(found.limit.usedPercent == 67)
        #expect(found.limit.resetsAt == Date(timeIntervalSince1970: 1_000_004_400))
        #expect(found.fetchedAt == now)
    }

    @Test func aResetWindowNoLongerCounts() throws {
        let later = Date(timeIntervalSince1970: 1_000_010_000)
        #expect(try #require(AgentHistoryParser.claudeLimit(config, now: later)).limit.usedPercent == 15)
    }

    @Test func missingUsageIsNotAZero() {
        #expect(AgentHistoryParser.claudeLimit(Data("{}".utf8), now: Date()) == nil)
        #expect(AgentHistoryParser.claudeLimit(Data("[]".utf8), now: Date()) == nil)
    }
}

struct CodexLimitAnswerTests {
    @Test func readsTheLiveAnswer() throws {
        let line = Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":0,"resetsAt":100},"secondary":{"usedPercent":100,"resetsAt":200}}}}"#.utf8)
        let limit = try #require(AgentHistoryParser.codexLimit(answer: line, id: 2))
        #expect(limit == AgentLimit(usedPercent: 100, resetsAt: Date(timeIntervalSince1970: 200)))
        #expect(limit.isOut)
        #expect(AgentHistoryParser.codexLimit(answer: line, id: 1) == nil)
        #expect(AgentHistoryParser.codexLimit(answer: Data(#"{"id":2,"error":{"code":-1}}"#.utf8), id: 2) == nil)
    }
}
