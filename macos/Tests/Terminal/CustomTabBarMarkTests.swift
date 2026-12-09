import AppKit
import Testing
@testable import Ghostty

struct CustomTabBarMarkTests {
    @Test func markRectStaysInsideTab() {
        let wide = NSRect(x: 100, y: 0, width: 200, height: 22)
        let mark = CustomTabBarView.markRect(in: wide)
        #expect(mark.width == 14 && mark.height == 14)
        #expect(mark.minX == 105 && mark.midY == wide.midY)

        let narrow = NSRect(x: 0, y: 0, width: 10, height: 22)
        #expect(narrow.contains(CustomTabBarView.markRect(in: narrow)))
    }

    @Test func titleInsetLeavesRoomForMark() {
        let tab = NSRect(x: 0, y: 0, width: 200, height: 22)
        // No shortcut: the inset grows past the icon.
        #expect(CustomTabBarView.titleInset(tab: tab, titleMaxX: 192) >= 23)
        // A shortcut already reserves 30 points, and that inset is kept.
        #expect(CustomTabBarView.titleInset(tab: tab, titleMaxX: 170) == 30)
    }
}
