import AppKit

/// What every surface draws with: the theme for this Mac and your settings, the highlight colours, type,
/// and the label capsules. Shapes and materials come from the theme; views never check the macOS version.
@MainActor
enum Style {
    /// Set while rendering README pictures offscreen. Only the window server can composite real
    /// materials, so views draw the theme's stand-in by hand then.
    static var offscreen = false

    /// Whether this Mac has Liquid Glass (macOS 26 and later), and this build its SDK.
    static var liquidGlassAvailable: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Whether Wingman draws in Liquid Glass: on macOS 26 and later, unless you chose Classic.
    static var usesLiquidGlass: Bool { liquidGlassAvailable && Settings.shared.interfaceStyle != .classic }

    /// The theme in use: your choice in Settings, or for Automatic, the one that matches this macOS.
    static var theme: Theme {
        #if compiler(>=6.2)
        if usesLiquidGlass, #available(macOS 26.0, *) { return LiquidGlassTheme() }
        #endif
        return ClassicTheme()
    }

    // MARK: Colour

    /// Whether you picked an accent colour in System Settings → Appearance. With Multicolor (the default)
    /// macOS hands apps plain blue; Wingman stays neutral then instead.
    static var hasSystemAccent: Bool { UserDefaults.standard.object(forKey: "AppleAccentColor") != nil }

    /// Your custom highlight colour, your accent colour, or a neutral grey with Multicolor.
    static var accent: NSColor {
        if Settings.shared.highlight == .custom { return Settings.shared.customHighlight }
        return hasSystemAccent ? .controlAccentColor : .systemGray
    }

    /// Whether the highlight is a real colour, rather than the neutral one used with Multicolor.
    static var hasHue: Bool { Settings.shared.highlight == .custom || hasSystemAccent }

    /// How much the fill board and layout editor darken the screen behind them.
    static var dimming: CGFloat { CGFloat(Settings.shared.dimming) }

    /// How tinted you set Liquid Glass to be in System Settings → Appearance, from 0 (clear) to 1.
    static var glassTintAmount: CGFloat {
        let v = UserDefaults.standard.object(forKey: "NSGlassTintAmount") as? Double ?? 0
        return CGFloat(min(max(v, 0), 1))
    }

    /// Text on label chips and plates.
    static var labelText: NSColor { theme.labelText }
    static var labelSecondaryText: NSColor { theme.labelSecondaryText }
    static var labelEmphasisText: NSColor { theme.labelEmphasisText }

    // MARK: Accessibility (System Settings → Accessibility → Display)

    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    static func isDark(_ view: NSView) -> Bool {
        view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: Type

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular, rounded: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: d, size: size) ?? base
    }

    // MARK: Labels

    nonisolated static let chipHeight: CGFloat = 40

    /// A label for a capsule: an optional number in the highlight colour, then the text.
    static func chipText(number: String?, _ text: String, size: CGFloat = 15, lit: Bool = false) -> NSAttributedString {
        let s = NSMutableAttributedString()
        if let number {
            s.append(NSAttributedString(string: number, attributes: [
                .font: font(size + 2, .bold, rounded: true),
                .foregroundColor: lit ? labelEmphasisText : labelSecondaryText,
            ]))
            if !text.isEmpty { s.append(NSAttributedString(string: "   ")) }
        }
        s.append(NSAttributedString(string: text, attributes: [.font: font(size, .semibold), .foregroundColor: labelText]))
        return s
    }

    /// Where a capsule goes, centred on `center`, sized to its text and kept inside `limit`.
    static func chipRect(for text: NSAttributedString, center: CGPoint, height: CGFloat = chipHeight,
                         within limit: CGRect? = nil) -> CGRect {
        var w = (text.size().width + height * 0.9).rounded()
        if let limit { w = min(w, max(height, limit.width - 16)) }
        return CGRect(x: (center.x - w / 2).rounded(), y: (center.y - height / 2).rounded(), width: w, height: height)
    }

    /// Draws a capsule's text, centred and truncated to fit.
    static func drawChipText(_ text: NSAttributedString, in r: CGRect) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let t = NSMutableAttributedString(attributedString: text)
        t.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: t.length))
        let h = text.size().height
        t.draw(in: CGRect(x: r.minX + r.height * 0.4, y: r.midY - h / 2, width: r.width - r.height * 0.8, height: h))
    }

    /// A container for controls (the picker, toolbars, toasts) in the theme's material.
    static func container(_ content: NSView, cornerRadius: CGFloat, behindWindow: Bool = false) -> NSView {
        theme.makeContainer(content: content, cornerRadius: cornerRadius, behindWindow: behindWindow)
    }
}
