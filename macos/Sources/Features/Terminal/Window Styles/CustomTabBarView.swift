import AppKit
import SwiftUI

/// A tab bar drawn by Ghostty in place of the native macOS one. The native bar
/// draws rounded tabs at a fixed system height and only shows the tab color as a
/// dot. This bar draws square tabs, fills each tab with its color, and uses the
/// look of the iTerm2 "Dark" tab theme.
///
/// Tabs are still native window tabs. Each tab is an NSWindow in the same
/// NSWindowTabGroup, so creating, closing, moving and restoring tabs keeps going
/// through AppKit and the existing controller code. This view only reads the tab
/// group and asks AppKit to select, close or reorder windows in it.
///
/// Every window in a group owns one of these views. Only the selected window is
/// on screen, so the view that is visible always belongs to the selected tab.
final class CustomTabBarView: NSView {
    /// Height of the bar in points. iTerm2 is set to 25 points, but its bar looks
    /// shorter than this one at the same value, so this one is a little smaller.
    static let height: CGFloat = 22

    /// Horizontal space between a tab edge and its content.
    private static let tabInnerMargin: CGFloat = 8

    /// How far the mouse must move before a press on a tab turns into a drag.
    private static let dragThreshold: CGFloat = 4

    private static let titleFont = NSFont.systemFont(ofSize: 11)

    /// Side of the clickable square that holds a tab's state icon, at the left
    /// of the tab where a close button used to be.
    static let markSize: CGFloat = 14

    /// Space between the tab's left edge and the state icon.
    private static let markLeading: CGFloat = 5

    /// Space kept between the state icon and the title.
    private static let markSpacing: CGFloat = 4

    /// The clickable square of a tab's state icon, centered vertically and
    /// kept inside the tab even when the tab is very narrow.
    static func markRect(in tab: NSRect) -> NSRect {
        let square = NSRect(
            x: tab.minX + markLeading,
            y: tab.midY - markSize / 2,
            width: markSize,
            height: markSize)
        return square.intersection(tab)
    }

    /// How far the title stays from both tab edges, so it stays centered. The
    /// right side reserves room for the shortcut, and the left side at least
    /// room for the state icon. Tabs with a shortcut already reserve more than
    /// the icon needs, so the icon does not move their title.
    static func titleInset(tab: NSRect, titleMaxX: CGFloat) -> CGFloat {
        let markRoom = markRect(in: tab).maxX - tab.minX + markSpacing
        return max(tabInnerMargin, tab.maxX - titleMaxX, markRoom)
    }

    /// The window this bar is drawn in.
    weak var hostWindow: TerminalWindow?

    /// Tab under the mouse, used for the hover highlight.
    private var hoveredIndex: Int?

    /// State of a press that started on a tab. It becomes a drag once the mouse
    /// moves past the drag threshold.
    private struct Press {
        let window: NSWindow
        let index: Int
        let startX: CGFloat
        var isDragging = false
        var currentX: CGFloat
    }

    private var press: Press?

    private var trackingArea: NSTrackingArea?

    /// Redraws the bar while a tab shows the sliding "working" line.
    private var animationTimer: Timer?

    /// Thickness of the progress line at the top of a tab.
    private static let progressLineHeight: CGFloat = 1

    /// Time for the moving glow to cross the tab once, from entering on the
    /// left to leaving on the right.
    private static let progressSlideDuration: TimeInterval = 1.2

    override var isFlipped: Bool { true }

    override var mouseDownCanMoveWindow: Bool { false }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Model

    /// Windows of the tab group in tab order. A window that is not in a group yet
    /// is its own single tab.
    private var tabWindows: [NSWindow] {
        guard let hostWindow else { return [] }
        return hostWindow.tabGroup?.windows ?? [hostWindow]
    }

    /// The tab drawn as selected. The visible bar belongs to the selected window,
    /// so this is the host window itself.
    private var selectedWindow: NSWindow? { hostWindow }

    /// Whether to draw the bar as active. iTerm2 dims tab text and colors when its
    /// window is not key or the app is in the background.
    private var isActive: Bool {
        (hostWindow?.isKeyWindow ?? false) && NSApp.isActive
    }

    /// Redraws the bar and starts or stops the animation of the progress line.
    /// The timer only runs while this bar is on screen and some tab is working
    /// without a known percentage, so idle windows cost nothing.
    func refresh() {
        needsDisplay = true
        let animating = (window?.isVisible ?? false)
            && tabWindows.contains { Self.progress(for: $0)?.state == .indeterminate }
        if animating && animationTimer == nil {
            animationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                self?.needsDisplay = true
            }
        } else if !animating, let timer = animationTimer {
            timer.invalidate()
            animationTimer = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    /// The progress shown for a tab. A tab can hold several panes, each with its
    /// own report. An error wins, then work with no known end, then a percentage,
    /// then a pause, so the line shows the most important state.
    private static func progress(for window: NSWindow) -> Ghostty.Action.ProgressReport? {
        guard let controller = window.windowController as? BaseTerminalController else { return nil }
        let reports = controller.surfaceTree.compactMap { $0.progressReport }
        func rank(_ state: Ghostty.Action.ProgressReport.State) -> Int {
            switch state {
            case .error: return 4
            case .indeterminate: return 3
            case .set: return 2
            case .pause: return 1
            case .remove: return 0
            }
        }
        return reports
            .filter { $0.state != .remove }
            .max { rank($0.state) < rank($1.state) }
    }

    // MARK: Layout

    /// Tabs fill the whole bar. There is no "+" button, new tabs come from the
    /// new tab shortcut.
    private var tabsWidth: CGFloat { bounds.width }

    /// Rect of the tab at a slot. All tabs share the bar width equally, like iTerm2.
    private func tabRect(slot: Int, count: Int) -> NSRect {
        guard count > 0 else { return .zero }
        let width = tabsWidth / CGFloat(count)
        let minX = (CGFloat(slot) * width).rounded()
        let maxX = (CGFloat(slot + 1) * width).rounded()
        return NSRect(x: minX, y: 0, width: maxX - minX, height: bounds.height)
    }

    private func tabIndex(atX x: CGFloat) -> Int? {
        let count = tabWindows.count
        guard count > 0, x >= 0, x < tabsWidth else { return nil }
        return min(count - 1, Int(x / (tabsWidth / CGFloat(count))))
    }

    /// Slot where a dragged tab would land if released at its current position.
    private func dropSlot(for press: Press) -> Int {
        let count = tabWindows.count
        guard count > 1 else { return 0 }
        let width = tabsWidth / CGFloat(count)
        let center = tabRect(slot: press.index, count: count).midX + (press.currentX - press.startX)
        return min(count - 1, max(0, Int(center / width)))
    }

    /// Tab order to draw. While a tab is dragged, the other tabs already show the
    /// order they will have after the drop.
    private func displayOrder() -> [NSWindow] {
        var windows = tabWindows
        guard let press, press.isDragging, let from = windows.firstIndex(of: press.window) else {
            return windows
        }
        let moved = windows.remove(at: from)
        windows.insert(moved, at: min(dropSlot(for: press), windows.count))
        return windows
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let active = isActive
        let windows = displayOrder()
        let count = windows.count

        // Bar background. iTerm2 darkens the titlebar under the whole bar by 25%.
        NSColor(white: 0, alpha: 0.25).setFill()
        bounds.fill()

        var draggedRect: NSRect?
        for (slot, window) in windows.enumerated() {
            var rect = tabRect(slot: slot, count: count)
            if let press, press.isDragging, window === press.window {
                // The dragged tab follows the mouse and is drawn last, on top.
                rect.origin.x = tabRect(slot: press.index, count: count).minX + (press.currentX - press.startX)
                draggedRect = rect
                continue
            }
            drawTab(window, in: rect, active: active)
        }

        // Separators between tabs. The last tab touches the window edge and needs none.
        NSColor(white: 1, alpha: active ? 0.18 : 0.15).setFill()
        for slot in 0..<max(0, count - 1) {
            let rect = tabRect(slot: slot, count: count)
            NSRect(x: rect.maxX - 1, y: 1, width: 1, height: bounds.height - 1).fill(using: .sourceOver)
        }

        if let draggedRect, let press {
            drawTab(press.window, in: draggedRect, active: active)
        }

        // Dark line under the bar, between the tabs and the terminal.
        NSColor(white: 0, alpha: 0.9).setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    private func drawTab(_ window: NSWindow, in rect: NSRect, active: Bool) {
        let selected = window === selectedWindow
        let index = tabWindows.firstIndex(of: window)
        let hovered = index != nil && index == hoveredIndex && press?.isDragging != true

        // Unselected tabs are darker than the bar. Hovering lifts some of that.
        if !selected {
            let darkness = 0.5 - (hovered ? 0.3 * 0.5 : 0)
            NSColor(white: 0, alpha: darkness).setFill()
            rect.fill(using: .sourceOver)
        }

        let tabColor = (window as? TerminalWindow)?.tabColor.displayColor
        if let tabColor {
            Self.cellColor(for: tabColor, selected: selected, active: active).setFill()
            rect.fill(using: .sourceOver)
        }

        // Tab colors are close to black, so colored tabs get the same light text
        // as the other tabs on the dark bar.
        let textColor: NSColor
        if active {
            textColor = NSColor(white: selected ? 1.0 : 0.38, alpha: 1)
        } else {
            textColor = NSColor(white: selected ? 0.45 : 0.22, alpha: 1)
        }

        // Shortcut on the right, for example "⌘1".
        var titleMaxX = rect.maxX - Self.tabInnerMargin
        if let shortcut = (window as? TerminalWindow)?.keyEquivalent, !shortcut.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Self.titleFont,
                .foregroundColor: textColor.withAlphaComponent(0.7),
            ]
            let text = NSAttributedString(string: shortcut.trimmingCharacters(in: .whitespaces), attributes: attributes)
            let size = text.size()
            let point = NSPoint(x: rect.maxX - Self.tabInnerMargin - size.width, y: rect.midY - size.height / 2)
            if point.x > rect.minX + Self.tabInnerMargin + 20 {
                text.draw(at: point)
                titleMaxX = point.x - 4
            }
        }

        // Title, centered in the tab and cut with an ellipsis when too long. Both
        // sides keep the same margin so the title stays centered next to the shortcut.
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.titleFont,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph,
        ]
        let inset = Self.titleInset(tab: rect, titleMaxX: titleMaxX)
        let lineHeight = ceil(Self.titleFont.ascender - Self.titleFont.descender + Self.titleFont.leading)
        let titleRect = NSRect(
            x: rect.minX + inset,
            y: rect.midY - lineHeight / 2,
            width: max(0, rect.width - 2 * inset),
            height: lineHeight)
        NSAttributedString(string: window.title, attributes: attributes)
            .draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

        if let mark = (window as? TerminalWindow)?.tabMark {
            Self.drawMark(mark, in: Self.markRect(in: rect), active: active)
        }

        if let report = Self.progress(for: window) {
            drawProgress(report, in: rect, active: active)
        }
    }

    /// Draws a tab's state icon. "none" draws nothing, but its square still
    /// takes clicks. The icon is dimmed in an inactive window, like the text.
    private static func drawMark(_ mark: TerminalTabMark, in square: NSRect, active: Bool) {
        let symbol: String
        let color: NSColor
        switch mark {
        case .none: return
        case .on: (symbol, color) = ("circle.fill", .systemGreen)
        case .wait: (symbol, color) = ("clock.fill", .systemOrange)
        case .off: (symbol, color) = ("circle", NSColor(white: 1, alpha: 0.35))
        }

        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }

        let size = image.size
        let target = NSRect(
            x: square.midX - size.width / 2,
            y: square.midY - size.height / 2,
            width: size.width,
            height: size.height)
        image.draw(
            in: target,
            from: .zero,
            operation: .sourceOver,
            fraction: active ? 1 : 0.5,
            respectFlipped: true,
            hints: nil)
    }

    /// Draws the progress line along the top of a tab. Work with no known end
    /// shows a glow moving from left to right over the line, again and again.
    /// Both are shades of the system accent blue, on every tab, colored or not,
    /// since the tab colors are close to black. A percentage fills the line from
    /// the left. An error is red and a pause is yellow.
    private func drawProgress(
        _ report: Ghostty.Action.ProgressReport,
        in rect: NSRect,
        active: Bool
    ) {
        let track = NSRect(
            x: rect.minX + 1,
            y: rect.minY,
            width: max(0, rect.width - 2),
            height: Self.progressLineHeight)
        guard track.width > 0 else { return }

        let color: NSColor
        switch report.state {
        case .error: color = .systemRed
        case .pause: color = .systemYellow
        default: color = .controlAccentColor
        }
        let shown = color.withAlphaComponent(color.alphaComponent * (active ? 1 : 0.5))
        let colors = Self.progressColors(for: shown)
        let solid = (report.state == .error || report.state == .pause) ? shown : colors?.line ?? shown
        solid.setFill()

        var line = track
        if report.state == .indeterminate {
            let elapsed = Date().timeIntervalSinceReferenceDate
            let cycle = CGFloat(elapsed.truncatingRemainder(dividingBy: Self.progressSlideDuration)
                / Self.progressSlideDuration)

            // The line covers the whole tab in one color, with a glow of another
            // color that travels left to right. The glow is a gradient as wide
            // as the tab whose ends match the line, so it blends in with no
            // visible edge. It starts fully left of the tab and ends fully right
            // of it, and clipping keeps it inside the tab.
            if let colors, let gradient = Self.progressGradient(line: colors.line, glow: colors.glow) {
                track.fill(using: .sourceOver)
                let glow = NSRect(
                    x: track.minX - track.width + 2 * track.width * cycle,
                    y: track.minY,
                    width: track.width,
                    height: track.height)
                NSGraphicsContext.saveGraphicsState()
                track.clip()
                gradient.draw(in: glow, angle: 0)
                NSGraphicsContext.restoreGraphicsState()
                return
            }

            // A color that cannot be turned into RGB falls back to a solid
            // segment that slides in from the left and out through the right.
            let segment = max(24, track.width * 0.3)
            let x = track.minX - segment + (track.width + segment) * cycle
            line = NSRect(x: x, y: track.minY, width: segment, height: track.height)
                .intersection(track)
            guard !line.isEmpty else { return }
        } else if let percent = report.progress {
            line.size.width = track.width * CGFloat(min(percent, 100)) / 100
        }
        line.fill(using: .sourceOver)
    }

    /// The two colors of the progress line: a dark blue line and a light blue
    /// glow, kept close to blue so it does not turn white.
    private static func progressColors(for color: NSColor) -> (line: NSColor, glow: NSColor)? {
        guard let line = shade(color, by: -0.5), let glow = shade(color, by: 0.25) else { return nil }
        return (line, glow)
    }

    /// Moves a color toward white for a positive amount, toward black for a
    /// negative one.
    private static func shade(_ color: NSColor, by amount: CGFloat) -> NSColor? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func mix(_ c: CGFloat) -> CGFloat { amount >= 0 ? c + (1 - c) * amount : c * (1 + amount) }
        return NSColor(
            srgbRed: mix(rgb.redComponent),
            green: mix(rgb.greenComponent),
            blue: mix(rgb.blueComponent),
            alpha: rgb.alphaComponent)
    }

    /// Gradient for the moving glow: the glow color in the middle, fading to the
    /// line color at both ends. The stops follow a cosine curve, so the fade is
    /// smooth with no visible band where it changes.
    private static func progressGradient(line: NSColor, glow: NSColor) -> NSGradient? {
        guard let from = line.usingColorSpace(.sRGB), let to = glow.usingColorSpace(.sRGB) else { return nil }
        func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        let steps = 16
        var colors: [NSColor] = []
        var locations: [CGFloat] = []
        for step in 0...steps {
            let location = CGFloat(step) / CGFloat(steps)
            // 0 at both ends, 1 in the middle.
            let t = (1 - cos(location * 2 * .pi)) / 2
            colors.append(NSColor(
                srgbRed: mix(from.redComponent, to.redComponent, t),
                green: mix(from.greenComponent, to.greenComponent, t),
                blue: mix(from.blueComponent, to.blueComponent, t),
                alpha: mix(from.alphaComponent, to.alphaComponent, t)))
            locations.append(location)
        }
        return locations.withUnsafeBufferPointer {
            NSGradient(colors: colors, atLocations: $0.baseAddress, colorSpace: .sRGB)
        }
    }

    /// Color filled over a tab that has a tab color, with the iTerm2 formula. The
    /// color is blended toward a dark gray for unselected tabs and for windows
    /// that are not active, so the selected tab of the active window stands out.
    /// iTerm2 blends toward middle gray, but the tab colors are close to black,
    /// so middle gray would make unselected tabs brighter than the selected one.
    private static func cellColor(for color: NSColor, selected: Bool, active: Bool) -> NSColor {
        let strength: CGFloat
        switch (active, selected) {
        case (true, true): strength = 1
        case (true, false): strength = 0.4
        case (false, true): strength = 0.6
        case (false, false): strength = 0.3
        }
        let gray: CGFloat = 0.12
        guard let rgb = color.usingColorSpace(.sRGB) else { return color }
        func blend(_ component: CGFloat) -> CGFloat { component * strength + gray * (1 - strength) }
        return NSColor(
            srgbRed: blend(rgb.redComponent),
            green: blend(rgb.greenComponent),
            blue: blend(rgb.blueComponent),
            alpha: 1)
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        needsDisplay = true
    }

    private func updateHover(at point: NSPoint) {
        let index = tabIndex(atX: point.x)
        guard index != hoveredIndex else { return }
        hoveredIndex = index
        needsDisplay = true
    }

    // MARK: Clicks and drags

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = tabIndex(atX: point.x) else { return }
        let windows = tabWindows

        // A click on the state icon only moves the tab to its next state. It
        // does not select, drag or rename the tab, whatever the click count,
        // so a background tab can be marked without leaving the current one.
        let tab = tabRect(slot: index, count: windows.count)
        if Self.markRect(in: tab).contains(point),
           let terminal = windows[index] as? TerminalWindow {
            press = nil
            terminal.tabMark = terminal.tabMark.next
            needsDisplay = true
            return
        }

        // A double click on a tab renames it, like double clicking a native tab.
        if event.clickCount == 2 {
            press = nil
            (windows[index].windowController as? BaseTerminalController)?.promptTabTitle()
            return
        }

        press = Press(window: windows[index], index: index, startX: point.x, currentX: point.x)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var current = press else { return }
        let point = convert(event.locationInWindow, from: nil)
        current.currentX = point.x
        if !current.isDragging && abs(point.x - current.startX) >= Self.dragThreshold && tabWindows.count > 1 {
            current.isDragging = true
        }
        press = current
        if current.isDragging { needsDisplay = true }
    }

    override func mouseUp(with event: NSEvent) {
        guard let finished = press else { return }
        press = nil

        if finished.isDragging {
            Self.move(finished.window, toSlot: dropSlot(for: finished))
            needsDisplay = true
            select(finished.window)
            return
        }

        select(finished.window)
    }

    private func select(_ window: NSWindow) {
        guard window !== hostWindow else { return }
        window.makeKeyAndOrderFront(nil)
    }

    /// Moves a window to a slot of its tab group. AppKit has no call to reorder a
    /// group, so the window is taken out and put back next to its new neighbor.
    private static func move(_ window: NSWindow, toSlot slot: Int) {
        guard let group = window.tabGroup else { return }
        var others = group.windows
        guard let from = others.firstIndex(of: window), from != slot else { return }
        others.remove(at: from)

        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        group.removeWindow(window)
        if slot < others.count {
            others[slot].addTabbedWindowSafely(window, ordered: .below)
        } else if let last = others.last {
            last.addTabbedWindowSafely(window, ordered: .above)
        }
        NSAnimationContext.endGrouping()

        // Shortcuts like ⌘1 follow the tab position, so they must be recomputed.
        (window.windowController as? TerminalController)?.relabelTabs()
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = tabIndex(atX: point.x) else { return nil }
        let window = tabWindows[index]
        guard let controller = window.windowController as? TerminalController else { return nil }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let newTab = NSMenuItem(title: "New Tab", action: #selector(TerminalController.newWindowForTab(_:)), keyEquivalent: "")
        newTab.target = controller
        newTab.setImageIfDesired(systemSymbolName: "plus")
        menu.addItem(newTab)
        menu.addItem(.separator())

        let close = NSMenuItem(title: "Close Tab", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
        close.target = window
        close.setImageIfDesired(systemSymbolName: "xmark")
        menu.addItem(close)

        let closeOthers = NSMenuItem(title: "Close Other Tabs", action: #selector(TerminalController.closeOtherTabs(_:)), keyEquivalent: "")
        closeOthers.target = controller
        closeOthers.isEnabled = tabWindows.count > 1
        closeOthers.setImageIfDesired(systemSymbolName: "xmark")
        menu.addItem(closeOthers)

        let closeRight = NSMenuItem(title: "Close Tabs to the Right", action: #selector(TerminalController.closeTabsOnTheRight(_:)), keyEquivalent: "")
        closeRight.target = controller
        closeRight.isEnabled = index < tabWindows.count - 1
        closeRight.setImageIfDesired(systemSymbolName: "xmark")
        menu.addItem(closeRight)

        let moveToWindow = NSMenuItem(title: "Move Tab to New Window", action: #selector(NSWindow.moveTabToNewWindow(_:)), keyEquivalent: "")
        moveToWindow.target = window
        moveToWindow.isEnabled = tabWindows.count > 1
        moveToWindow.setImageIfDesired(systemSymbolName: "macwindow.badge.plus")
        menu.addItem(moveToWindow)
        menu.addItem(.separator())

        let rename = NSMenuItem(title: "Rename Tab...", action: #selector(renameTab(_:)), keyEquivalent: "")
        rename.target = self
        rename.representedObject = window
        rename.setImageIfDesired(systemSymbolName: "pencil.line")
        menu.addItem(rename)

        let palette = NSMenuItem()
        palette.view = makeTabColorPaletteView(
            selectedColor: (window as? TerminalWindow)?.tabColor ?? .none
        ) { [weak window] color in
            (window as? TerminalWindow)?.tabColor = color
        }
        menu.addItem(palette)

        return menu
    }

    @objc private func renameTab(_ sender: NSMenuItem) {
        guard let window = sender.representedObject as? NSWindow else { return }
        (window.windowController as? BaseTerminalController)?.promptTabTitle()
    }
}
