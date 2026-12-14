import AppKit

@MainActor
enum Mover {
    /// Moves and resizes a window, returning the frame it actually ended up with.
    @discardableResult
    static func move(_ window: AXWindow, to target: CGRect) -> CGRect {
        let app = AXUIElement.application(window.pid)
        // Apps with "enhanced user interface" on (set by assistive tools) animate their own frame
        // changes, which makes them land in the wrong place. Switch it off for the move.
        let enhanced: Bool = app.value("AXEnhancedUserInterface") ?? false
        if enhanced { app.set("AXEnhancedUserInterface", false) }
        defer { if enhanced { app.set("AXEnhancedUserInterface", true) } }

        // Size, position, size: the first resize can be clamped by the old position (a window can't
        // grow past the screen edge), and moving to another display can clamp it again.
        if let current = window.frame, NSScreen.best(for: current) !== NSScreen.best(for: target) {
            window.setPosition(target.origin)
        }
        window.setSize(target.size)
        window.setPosition(target.origin)
        window.setSize(target.size)

        guard let actual = window.frame else { return target }
        if actual.approximatelyEquals(target, tolerance: 2) { return actual }

        // The app refused the size (a minimum size or a character grid, like Terminal): centre it in the zone.
        let x = target.minX + max(0, (target.width - actual.width) / 2)
        let y = target.minY + max(0, (target.height - actual.height) / 2)
        window.setPosition(CGPoint(x: x.rounded(), y: y.rounded()))
        return window.frame ?? actual
    }
}

/// Where each window was before Wingman last moved it, for ⌃⌥Z.
@MainActor
enum History {
    private static var stacks: [CGWindowID: [CGRect]] = [:]
    private static let limit = 30

    static func push(_ frame: CGRect, for id: CGWindowID) {
        var stack = stacks[id] ?? []
        if stack.last?.approximatelyEquals(frame) == true { return }
        stack.append(frame)
        if stack.count > limit { stack.removeFirst(stack.count - limit) }
        stacks[id] = stack
    }

    static func pop(for id: CGWindowID) -> CGRect? {
        stacks[id]?.popLast()
    }

    static func peek(for id: CGWindowID) -> CGRect? { stacks[id]?.last }
}
