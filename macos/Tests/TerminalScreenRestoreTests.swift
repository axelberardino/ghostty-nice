import Testing
@testable import Ghostty

struct TerminalScreenRestoreTests {
    @Test func offWhenOptionIsOff() {
        #expect(!TerminalScreenRestore.isEnabled(option: false, saveState: "always", systemKeepsWindows: true))
    }

    @Test func onWithAlways() {
        #expect(TerminalScreenRestore.isEnabled(option: true, saveState: "always", systemKeepsWindows: false))
    }

    @Test func offWithNever() {
        #expect(!TerminalScreenRestore.isEnabled(option: true, saveState: "never", systemKeepsWindows: true))
    }

    /// With `default`, macOS decides whether windows come back, so text is
    /// only saved when it will reopen them.
    @Test func defaultFollowsTheSystemSetting() {
        #expect(TerminalScreenRestore.isEnabled(option: true, saveState: "default", systemKeepsWindows: true))
        #expect(!TerminalScreenRestore.isEnabled(option: true, saveState: "default", systemKeepsWindows: false))
    }
}
