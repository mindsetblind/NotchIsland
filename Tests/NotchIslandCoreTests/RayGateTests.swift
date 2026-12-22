import Foundation
import Testing
@testable import NotchIslandCore

@Suite struct RayGateTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    /// Which of the showings, in this order, fire.
    private func fired(_ shows: [(ActivityID, Double)]) -> [Bool] {
        var gate = RayGate(quiet: 10)
        return shows.map { gate.fires($0.0, at: start.addingTimeInterval($0.1)) }
    }
    private let claude = ActivityID(.agent, "NotchIsland"), airpods = ActivityID(.device, "AirPods")

    @Test func everyNewAlertFires() {
        #expect(fired([(claude, 0), (airpods, 1)]) == [true, true])
    }

    @Test func anAlertBackFromTheQueueDoesNot() {
        #expect(fired([(airpods, 0), (claude, 2), (airpods, 5.5)]) == [true, true, false])
    }

    @Test func updatesKeepItOneAlert() {
        #expect(fired([0, 5, 10, 15, 20].map { (claude, $0) }) == [true, false, false, false, false])
    }

    @Test func laterItIsNewsAgain() {
        #expect(fired([(claude, 0), (claude, 10)]) == [true, true])
    }
}
