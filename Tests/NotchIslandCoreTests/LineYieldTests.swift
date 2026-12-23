import CoreGraphics
import Foundation
import Testing
@testable import NotchIslandCore

@Suite("The line of a song gets out of the way")
struct LineYieldTests {
    private let screen = ScreenInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950), safeTop: 32)
    private var zone: CGRect { LineYield.zone(island: CGSize(width: 290, height: 60), strip: 32, line: 28, on: screen) }

    @Test func hidesAtOnceAndComesBackAfterAMoment() {
        var y = LineYield()
        let t = Date(timeIntervalSince1970: 0)
        #expect(y.update(near: true, now: t) == nil)
        #expect(y.hidden)
        #expect(y.update(near: false, now: t + 1) == LineYield.returnAfter)
        #expect(y.hidden)
        #expect(y.update(near: false, now: t + 1 + LineYield.returnAfter) == nil)
        #expect(!y.hidden)
    }

    @Test func movingBetweenTabsDoesNotBringItBack() {
        var y = LineYield()
        let t = Date(timeIntervalSince1970: 0)
        _ = y.update(near: true, now: t)
        _ = y.update(near: false, now: t + 1)
        _ = y.update(near: true, now: t + 1.5)
        #expect(y.update(near: false, now: t + 1.7) == LineYield.returnAfter)
        #expect(y.hidden)
    }

    @Test func theZoneIsRightBelowTheMenuBar() {
        #expect(zone == CGRect(x: 611, y: 922, width: 290, height: 28))
        #expect(LineYield.isNear(CGPoint(x: 756, y: 935), zone: zone))
        #expect(LineYield.isNear(CGPoint(x: 756, y: 912), zone: zone))
        #expect(!LineYield.isNear(CGPoint(x: 756, y: 900), zone: zone))
        #expect(!LineYield.isNear(CGPoint(x: 580, y: 935), zone: zone))
        // In the menu bar the pointer is after the island itself.
        #expect(!LineYield.isNear(CGPoint(x: 756, y: 950), zone: zone))
    }

    @Test func onlyOrdinaryWindowsOfOthersCount() {
        func covered(_ frame: CGRect, owner: Int32 = 7, layer: Int = 0, alpha: Double = 1) -> Bool {
            LineYield.isCovered(zone, by: [.init(owner: owner, layer: layer, alpha: alpha, frame: frame)], me: 1)
        }
        let full = CGRect(x: 0, y: 0, width: 1512, height: 950)
        #expect(covered(full))
        #expect(!covered(full, owner: 1))
        #expect(!covered(full, layer: 25))
        #expect(!covered(full, alpha: 0))
        #expect(!covered(CGRect(x: 0, y: 0, width: 1512, height: 922)))   // ends where the line begins
        #expect(!covered(CGRect(x: 0, y: 0, width: 600, height: 950)))    // beside it
    }
}
