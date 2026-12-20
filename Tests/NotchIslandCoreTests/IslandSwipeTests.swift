import Testing
@testable import NotchIslandCore

@Suite struct IslandSwipeTests {
    private func run(_ moves: [(Double, Double)]) -> [IslandSwipe.Action] {
        var swipe = IslandSwipe()
        return moves.compactMap { swipe.move(dx: $0.0, dy: $0.1) }
    }

    @Test func fingersLeftIsTheNextTrackOnce() {
        #expect(run(Array(repeating: (-10, 1), count: 20)) == [.next])
        #expect(run(Array(repeating: (10, -1), count: 20)) == [.previous])
    }

    @Test func aShortSwipeDoesNothing() {
        #expect(run([(-10, 0), (-10, 0), (-10, 0)]).isEmpty)
    }

    @Test func fingersUpIsLouder() {
        let up = run(Array(repeating: (0, 6), count: 12))
        #expect(up.allSatisfy { if case .volume(let v) = $0 { return v > 0 } else { return false } })
        #expect(run([(0, -9), (0, -9)]) == [.volume(-3)])
    }

    @Test func slowMovementAddsUp() {
        let steps = run([(0, 8)] + Array(repeating: (0.0, 1.0), count: 30))
        #expect(steps == Array(repeating: .volume(1), count: 10))
    }

    @Test func theVolumeGestureNeverChangesTheTrack() {
        let actions = run([(0, 10), (-60, 0), (-60, 0)])
        #expect(actions.isEmpty)
    }

    @Test func aDiagonalWaitsUntilItIsClear() {
        #expect(run([(-10, 10), (-60, 0), (-1, 0)]) == [.next])
    }
}
