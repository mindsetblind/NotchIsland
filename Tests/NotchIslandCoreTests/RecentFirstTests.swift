import Testing
@testable import NotchIslandCore

struct RecentFirstTests {
    @Test func newOnesComeFirstInTheirOwnOrder() {
        #expect(RecentFirst.adding(["c", "d"], to: ["a", "b"]) == ["c", "d", "a", "b"])
    }

    @Test func oneAddedAgainMovesToTheFront() {
        #expect(RecentFirst.adding(["b"], to: ["a", "b", "c"]) == ["b", "a", "c"])
        #expect(RecentFirst.adding(["x", "x"], to: ["a"]) == ["x", "a"])
    }
}
