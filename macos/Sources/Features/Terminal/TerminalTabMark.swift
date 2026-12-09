import Foundation

/// A state the user sets by hand on a tab, shown as a small icon at the left
/// of the tab. A click on the icon moves to the next state. The raw values
/// are saved with the window state, so they must never change.
enum TerminalTabMark: Int, CaseIterable, Codable {
    /// Nothing is drawn, but the icon's spot still takes clicks.
    case none
    case on
    case wait
    case off

    /// The state a click moves to. "on" and "wait" come first because they
    /// are the ones in use, so they take the fewest clicks from a new tab.
    var next: TerminalTabMark {
        switch self {
        case .none: return .on
        case .on: return .wait
        case .wait: return .off
        case .off: return .none
        }
    }
}
