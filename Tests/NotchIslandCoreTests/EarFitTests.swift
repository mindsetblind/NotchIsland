import CoreGraphics
import Testing
@testable import NotchIslandCore

struct EarFitTests {
    @Test func symmetricWhenTheMenuIsShort() {
        #expect(EarFit(ear: 52, minLeft: 38, menuRoom: .infinity) == EarFit(left: 52, right: 52))
        #expect(EarFit(ear: 52, minLeft: 38, menuRoom: 52).shift == 0)
    }

    @Test func shrinksTheLeftSideBeforeMovingIt() {
        // The browser whose menus end 43 pt before the notch used to hide the island.
        let fit = EarFit(ear: 52, minLeft: 38, menuRoom: 43.6)
        #expect(fit == EarFit(left: 43, right: 52))
        #expect(fit.shift == 4.5)
    }

    @Test func neverDisappearsUnderALongMenu() {
        let fit = EarFit(ear: 52, minLeft: 38, menuRoom: 0)
        #expect(fit == EarFit(left: 0, right: 90, leftMoved: true))
        #expect(fit.shift == 45)
    }
}

struct MenuRoomTests {
    private func title(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 0, width: width, height: 24) }

    @Test func measuresToTheNearestTitle() {
        #expect(MenuRoom.left(of: 600...800, titles: [title(0, 50), title(500, 60)]) == 40)
        #expect(MenuRoom.left(of: 600...800, titles: []) == .infinity)
    }

    @Test func aTitleUnderTheNotchLeavesNoRoom() {
        #expect(MenuRoom.left(of: 600...800, titles: [title(100, 50), title(590, 60)]) == 0)
    }

    @Test func titlesRightOfTheNotchAndEmptyOnesDoNotCount() {
        #expect(MenuRoom.left(of: 600...800, titles: [title(100, 50), title(700, 0), title(850, 60)]) == 450)
    }
}
