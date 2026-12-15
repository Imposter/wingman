import AppKit

// Hover controls from SnapMark's toolbar, so Wingman's editor toolbar looks and behaves the same.

@MainActor
class HoverControl: NSView {
    var onPress: (() -> Void)?
    var isOn = false { didSet { if oldValue != isOn { stateChanged() } } }
    var isEnabled = true { didSet { if oldValue != isEnabled { stateChanged() } } }
    fileprivate var hovering = false { didSet { needsDisplay = true } }
    fileprivate var pressed = false { didSet { needsDisplay = true } }

    init(size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func stateChanged() { needsDisplay = true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; NSCursor.arrow.set() }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside && isEnabled { onPress?() }
    }

    func drawBackground() {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let radius = Style.theme.controlRadius(height: r.height)
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        if isOn {
            Style.accent.setFill()
            path.fill()
        } else if isEnabled && (pressed || hovering) {
            NSColor.labelColor.withAlphaComponent(pressed ? 0.16 : 0.09).setFill()
            path.fill()
        }
    }
}

@MainActor
final class IconButton: HoverControl {
    private let imageView = NSImageView()

    init(symbol: String, tooltip: String, size: CGFloat = 30, onPress: (() -> Void)? = nil) {
        super.init(size: CGSize(width: size, height: size))
        self.onPress = onPress
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        imageView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(config)
        imageView.imageScaling = .scaleNone
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        toolTip = tooltip
        stateChanged()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func stateChanged() {
        imageView.contentTintColor = isOn ? .white : (isEnabled ? .labelColor : .tertiaryLabelColor)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) { drawBackground() }
}

/// A text button in the same style: plain, or filled with the accent colour for the primary action.
@MainActor
final class TextButton: HoverControl {
    private let label: NSTextField
    private let primary: Bool

    init(_ title: String, primary: Bool = false, onPress: (() -> Void)? = nil) {
        self.primary = primary
        label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: primary ? .semibold : .medium)
        // A text field needs a few points beyond its text's width, or it clips the last letter.
        let textWidth = ceil(label.fittingSize.width) + 6
        let width = textWidth + 28
        super.init(size: CGSize(width: width, height: 32))
        self.onPress = onPress
        label.frame = CGRect(x: 14, y: (32 - label.fittingSize.height) / 2, width: textWidth, height: label.fittingSize.height)
        label.alignment = .center
        addSubview(label)
        stateChanged()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func stateChanged() {
        label.textColor = primary ? .white : (isEnabled ? .labelColor : .tertiaryLabelColor)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if primary {
            let r = bounds.insetBy(dx: 1, dy: 1)
            let radius = Style.theme.controlRadius(height: r.height)
            let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
            let accent = Style.accent.withAlphaComponent(isEnabled ? (pressed ? 0.8 : 1) : 0.4)
            NSGradient(starting: accent.blended(withFraction: hovering ? 0.25 : 0.15, of: .white) ?? accent, ending: accent)?
                .draw(in: path, angle: -90)
        } else {
            drawBackground()
        }
    }
}

@MainActor
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = modifiers
    }
    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}
