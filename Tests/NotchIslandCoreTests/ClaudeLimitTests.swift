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

    @Test func keepsEveryWindowAndWhoUsedTheWeek() throws {
        let config = Data(#"""
        {"cachedUsageUtilization":{"fetchedAtMs":1000000000000,"utilization":{"limits":[
         {"kind":"weekly_all","percent":32,"resets_at":"2001-09-14T04:00:00+00:00"},
         {"kind":"session","percent":20,"resets_at":"2001-09-09T03:00:00+00:00"},
         {"kind":"weekly_opus","percent":50,"resets_at":"2001-09-14T04:00:00+00:00"}],
         "seven_day_breakdown":{"rows":[{"display_name":"Chats","percent":17},{"display_name":"Claude Code","percent":77},
                                        {"display_name":"Other","percent":0}]}}}}
        """#.utf8)
        let limit = try #require(AgentHistoryParser.claudeLimit(config, now: Date(timeIntervalSince1970: 1_000_000_000))).limit
        #expect(limit.usedPercent == 50)
        #expect(limit.windows.map(\.title) == ["5 часов", "Неделя", "Неделя · Opus"])
        #expect(limit.windows.map(\.usedPercent) == [20, 32, 50])
        #expect(limit.weekShares.map(\.name) == ["Claude Code", "Чаты"])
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
        #expect(limit.usedPercent == 100)
        #expect(limit.resetsAt == Date(timeIntervalSince1970: 200))
        #expect(limit.isOut)
        #expect(AgentHistoryParser.codexLimit(answer: line, id: 1) == nil)
        let full = Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":100},"secondary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":200},"planType":"plus"}}}"#.utf8)
        let detailed = try #require(AgentHistoryParser.codexLimit(answer: full, id: 2))
        #expect(detailed.windows.map(\.title) == ["5 часов", "Неделя"])
        #expect(detailed.plan == "Plus")
        #expect(AgentHistoryParser.codexLimit(answer: Data(#"{"id":2,"error":{"code":-1}}"#.utf8), id: 2) == nil)
    }
}
