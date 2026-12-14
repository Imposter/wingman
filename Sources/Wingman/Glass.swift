import AppKit

/// Wraps content in Liquid Glass on macOS 26+, or a vibrant material on older systems.
@MainActor
func makeGlassContainer(content: NSView, cornerRadius: CGFloat, behindWindow: Bool = false) -> NSView {
    let frame = CGRect(origin: .zero, size: content.frame.size)
    content.frame = frame
    content.autoresizingMask = [.width, .height]
    #if compiler(>=6.2) // NSGlassEffectView ships in the macOS 26 SDK
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView(frame: frame)
        glass.cornerRadius = cornerRadius
        glass.contentView = content
        return glass
    }
    #endif
    let host = NSView(frame: frame)
    host.wantsLayer = true
    host.layer?.shadowColor = NSColor.black.cgColor
    host.layer?.shadowOpacity = 0.28
    host.layer?.shadowRadius = 12
    host.layer?.shadowOffset = CGSize(width: 0, height: -3)
    let fx = NSVisualEffectView(frame: frame)
    fx.material = .popover
    fx.blendingMode = behindWindow ? .behindWindow : .withinWindow
    fx.state = .active
    fx.wantsLayer = true
    fx.layer?.cornerRadius = cornerRadius
    fx.layer?.cornerCurve = .continuous
    fx.layer?.masksToBounds = true
    fx.layer?.borderWidth = 0.5
    fx.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
    fx.autoresizingMask = [.width, .height]
    fx.addSubview(content)
    host.addSubview(fx)
    return host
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
