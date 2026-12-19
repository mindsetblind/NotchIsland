import Testing
@testable import NotchIslandCore

struct FirstRunTests {
    @Test func greetsOnlyNewUsers() {
        #expect(FirstRun.shouldGreet(seen: nil, hasSettings: false))
        #expect(!FirstRun.shouldGreet(seen: nil, hasSettings: true))
    }

    @Test func greetsAgainUntilItWasSeen() {
        #expect(FirstRun.shouldGreet(seen: false, hasSettings: true))
        #expect(!FirstRun.shouldGreet(seen: true, hasSettings: true))
    }
}
