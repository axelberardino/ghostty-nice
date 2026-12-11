import Testing
@testable import Ghostty

struct SurfaceFocusClickTests {
    @Test func focusClickIsThrownAwayByDefault() {
        #expect(Ghostty.SurfaceView.consumesFocusClick(appActive: true, keyWindow: true, clickThrough: false))
    }

    @Test func focusClickGoesThroughWhenTurnedOn() {
        #expect(!Ghostty.SurfaceView.consumesFocusClick(appActive: true, keyWindow: true, clickThrough: true))
    }

    @Test func clickThatActivatesTheWindowIsNeverThrownAway() {
        #expect(!Ghostty.SurfaceView.consumesFocusClick(appActive: false, keyWindow: true, clickThrough: false))
        #expect(!Ghostty.SurfaceView.consumesFocusClick(appActive: true, keyWindow: false, clickThrough: false))
    }
}
