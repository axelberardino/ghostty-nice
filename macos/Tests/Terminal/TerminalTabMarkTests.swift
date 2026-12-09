import Testing
@testable import Ghostty

struct TerminalTabMarkTests {
    @Test func clicksCycleThroughEveryState() {
        #expect(TerminalTabMark.none.next == .on)
        #expect(TerminalTabMark.on.next == .wait)
        #expect(TerminalTabMark.wait.next == .off)
        #expect(TerminalTabMark.off.next == .none)
    }

    @Test func storedValuesStayTheSame() {
        #expect(TerminalTabMark.allCases.map(\.rawValue) == [0, 1, 2, 3])
    }
}
