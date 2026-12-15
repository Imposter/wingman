import AppKit
import SwiftUI

/// Settings → Appearance: the design, zone glass, highlight colour and dimming, with a live preview.
@MainActor
final class AppearanceModel: ObservableObject {
    @Published var style = Settings.shared.interfaceStyle
    @Published var zoneGlass = Settings.shared.zoneGlass
    @Published var highlight = Settings.shared.highlight
    @Published var custom = Color(nsColor: Settings.shared.customHighlight)
    @Published var dimming = Settings.shared.dimming
    /// Bumped on every change, to redraw the preview.
    @Published var version = 0

    func changed() { version += 1 }
}

struct AppearanceTab: View {
    @ObservedObject var m: AppearanceModel

    private var automaticTitle: String {
        "Automatic (\(Style.liquidGlassAvailable ? "Liquid Glass" : "Classic") on this Mac)"
    }

    var body: some View {
        Form {
            Section {
                ThemePreview(version: m.version)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            }
            Section("Design") {
                Picker("Style", selection: $m.style) {
                    ForEach(Settings.InterfaceStyle.allCases, id: \.self) { style in
                        Text(style == .automatic ? automaticTitle : style.title).tag(style)
                            .disabled(style == .liquidGlass && !Style.liquidGlassAvailable)
                    }
                }
                .onChange(of: m.style) { _, v in Settings.shared.interfaceStyle = v; m.changed() }
                if m.style == .liquidGlass && !Style.liquidGlassAvailable {
                    Text("Liquid Glass needs macOS 26 or later, so Wingman uses Classic here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Zones", selection: $m.zoneGlass) {
                    ForEach(Settings.ZoneGlass.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!Style.usesLiquidGlass)
                .onChange(of: m.zoneGlass) { _, v in Settings.shared.zoneGlass = v; m.changed() }
            }
            Section("Colour") {
                Picker("Highlight", selection: $m.highlight) {
                    ForEach(Settings.Highlight.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: m.highlight) { _, v in Settings.shared.highlight = v; m.changed() }
                if m.highlight == .custom {
                    ColorPicker("Colour", selection: $m.custom, supportsOpacity: false)
                        .onChange(of: m.custom) { _, v in Settings.shared.customHighlight = NSColor(v); m.changed() }
                } else if !Style.hasSystemAccent {
                    Text("Your accent colour is Multicolor, so Wingman highlights in neutral tones. Pick an accent colour in System Settings → Appearance, or a custom one here.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Background") {
                LabeledContent("Darken behind the fill board and editor") {
                    HStack {
                        Slider(value: $m.dimming, in: 0...0.6)
                            .frame(width: 160)
                            .onChange(of: m.dimming) { _, v in Settings.shared.dimming = v; m.changed() }
                        Text(m.dimming < 0.005 ? "Off" : "\(Int((m.dimming * 100).rounded()))%")
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Three zones over some sample content, drawn by the theme in use: one lit, one chosen, with labels.
private struct ThemePreview: NSViewRepresentable {
    let version: Int

    func makeNSView(context: Context) -> PreviewHost { PreviewHost() }

    func updateNSView(_ view: PreviewHost, context: Context) {
        // Themes and settings are read when panes are set up, so start afresh.
        view.rebuild()
    }
}

/// Holds the sample content and the zones, sized to itself.
private final class PreviewHost: FlippedView {
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 600, height: 150))
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        layer?.backgroundColor = nil
        addSubview(SampleContent(frame: bounds))
        PreviewZones(frame: bounds).install(in: self)
    }

    override func layout() {
        super.layout()
        for view in subviews { view.frame = bounds }
    }
}

/// Colourful stand-in windows for the preview's glass to show.
private final class SampleContent: NSView {
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(colors: [.systemIndigo, .systemTeal, .systemPink])?.draw(in: bounds, angle: -15)
        let dark = Style.isDark(self)
        let colors: [NSColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPurple, .labelColor]
        var y: CGFloat = 16
        var i = 0
        while y < bounds.height {
            var x: CGFloat = 14
            while x < bounds.width {
                let w = CGFloat(30 + (i * 37) % 70)
                colors[i % colors.count].withAlphaComponent(dark ? 0.8 : 0.7).setFill()
                NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: 6), xRadius: 3, yRadius: 3).fill()
                x += w + 10
                i += 1
            }
            y += 14
        }
    }
}

private final class PreviewZones: PaneView {
    private var zoneRects: [CGRect] {
        let inset = bounds.insetBy(dx: 10, dy: 10)
        let w = (inset.width - 16) / 3
        return (0..<3).map { CGRect(x: inset.minX + CGFloat($0) * (w + 8), y: inset.minY, width: w, height: inset.height) }
    }

    private var labels: [(Pane, NSAttributedString)] {
        zip(zoneRects, ["Browser", "Editor", "Terminal"]).enumerated().map { i, item in
            let text = Style.chipText(number: "\(i + 1)", item.1, size: 13, lit: i == 1)
            let r = item.0
            return (Pane(Style.chipRect(for: text, center: CGPoint(x: r.midX, y: r.midY), height: 32, within: r), .chip), text)
        }
    }

    override var panes: [Pane] {
        let states: [Pane.State] = [.normal, .lit, .chosen]
        return zip(zoneRects, states).map { Pane($0, .zone, $1) } + labels.map(\.0)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawPanesIfOffscreen()
        for (pane, text) in labels { Style.drawChipText(text, in: pane.rect) }
    }
}
