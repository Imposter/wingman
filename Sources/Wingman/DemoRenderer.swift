#if DEBUG
import AppKit
import CoreImage

/// Renders the README screenshots offscreen from Wingman's real views over a made-up ultrawide desktop,
/// so nothing from your screen ever ends up in the docs. Debug builds only:
///
///     swift build && WINGMAN_RENDER_DEMO=docs .build/debug/Wingman
///
/// The one approximation: system glass can't be captured offscreen, so it's imitated by blurring and
/// tinting the pixels behind it.
@MainActor
enum DemoRenderer {
    /// A 32:9 desktop, the shape Wingman was built for.
    private static let size = CGSize(width: 2560, height: 720)
    private static let scale: CGFloat = 1
    private static let menuBar: CGFloat = 24
    private static var visible: CGRect { CGRect(x: 0, y: menuBar, width: size.width, height: size.height - menuBar) }

    enum Scene: String, CaseIterable { case drag, picker, editor, fill }

    static func runIfRequested() -> Bool {
        guard let path = ProcessInfo.processInfo.environment["WINGMAN_RENDER_DEMO"] else { return false }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for scene in Scene.allCases {
            for dark in [false, true] {
                let url = dir.appendingPathComponent("screenshot-\(scene.rawValue)-\(dark ? "dark" : "light").png")
                guard let image = render(scene, dark: dark) else { continue }
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                print("wrote \(url.path)")
            }
        }
        return true
    }

    // MARK: Scenes

    private static let coding = Layout.builtIn("coding")!

    private static func render(_ scene: Scene, dark: Bool) -> CGImage? {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        NSApp.appearance = appearance
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Top-left origin, like the AX coordinates the views use.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }

        appearance.performAsCurrentDrawingAppearance {
            drawDesktop(dark: dark)
            switch scene {
            case .drag: drawDragScene(dark: dark)
            case .picker: drawPickerScene(ctx: ctx, dark: dark, appearance: appearance)
            case .editor: drawEditorScene(ctx: ctx, dark: dark, appearance: appearance)
            case .fill: drawFillScene(dark: dark)
            }
            drawMenuBar(dark: dark)
        }
        return ctx.makeImage()
    }

    /// Shift-drag: windows tiled in Coding, one being dragged into the Docs zone.
    private static func drawDragScene(dark: Bool) {
        let zones = coding.zones.map { Geometry.pixelRect(unit: $0.rect, in: visible, gap: 8) }
        drawWindow(.browser, in: zones[0], dark: dark)
        drawWindow(.code, in: zones[1], dark: dark)
        drawWindow(.terminal, in: zones[3], dark: dark)

        let overlay = ZoneView(frame: visible)
        overlay.layout = coding
        overlay.highlight = [2]
        overlay.title = "Coding"
        draw(overlay)

        let dragged = CGRect(x: zones[2].minX - 120, y: zones[2].minY + 46, width: 560, height: 330)
        drawWindow(.notes, in: dragged, dark: dark, lifted: true)
        drawPointer(at: CGPoint(x: dragged.midX + 40, y: dragged.minY + 14))
        drawKeyCap("⇧", at: CGPoint(x: dragged.midX + 64, y: dragged.minY + 36))
    }

    /// ⌃⌥Space: the zone picker over a tiled desktop.
    private static func drawPickerScene(ctx: CGContext, dark: Bool, appearance: NSAppearance) {
        let zones = coding.zones.map { Geometry.pixelRect(unit: $0.rect, in: visible, gap: 8) }
        for (kind, r) in zip([WindowKind.browser, .code, .notes, .terminal], zones) { drawWindow(kind, in: r, dark: dark) }

        let (stack, _, _) = ZonePicker.makeContent(layout: coding, title: "Desktop 1  ·  Coding", highlight: [1],
                                                   screenSize: visible.size)
        let host = hostWindow(stack, appearance: appearance)
        defer { host.orderOut(nil) }
        let r = CGRect(x: (visible.midX - stack.frame.width / 2).rounded(), y: (visible.midY - stack.frame.height / 2).rounded(),
                       width: stack.frame.width, height: stack.frame.height)
        drawGlass(in: r, radius: 22, ctx: ctx, dark: dark)
        if let image = snapshot(stack, appearance: appearance) { drawImage(image, in: r, ctx: ctx) }
    }

    /// The layout editor drawing a custom layout, with a split about to happen.
    private static func drawEditorScene(ctx: CGContext, dark: Bool, appearance: NSAppearance) {
        let streaming = [
            Zone(0, 0, 1 / 5, 1, "Chat"), Zone(1 / 5, 0, 3 / 5, 1, "Main"),
            Zone(4 / 5, 0, 1 / 5, 1 / 2, "Preview"), Zone(4 / 5, 1 / 2, 1 / 5, 1 / 2, ""),
        ]
        for (kind, z) in zip([WindowKind.chat, .code, .browser, .terminal], streaming) {
            drawWindow(kind, in: Geometry.pixelRect(unit: z.rect, in: visible, gap: 8), dark: dark)
        }

        let view = EditorView(frame: CGRect(origin: .zero, size: size))
        view.area = visible
        view.model = EditorModel(zones: streaming)
        let toolbar = LayoutEditor.shared.makeToolbarContent(name: "Streaming", view: view, deletable: false)
        let host = hostWindow(toolbar, appearance: appearance)
        defer { host.orderOut(nil) }
        let bar = CGRect(x: (visible.midX - toolbar.frame.width / 2).rounded(), y: visible.minY + 18,
                         width: toolbar.frame.width, height: toolbar.frame.height)
        let placeholder = NSView(frame: bar)
        view.addSubview(placeholder)
        view.toolbar = placeholder
        let mouse = CGPoint(x: visible.minX + visible.width * (1 / 5 + 3 / 5 / 3) + 1, y: visible.midY + 120)
        view.demoSetMouse(mouse)
        draw(view)

        drawGlass(in: bar, radius: 16, ctx: ctx, dark: dark)
        if let image = snapshot(toolbar, appearance: appearance) { drawImage(image, in: bar, ctx: ctx) }
        drawPointer(at: mouse, crosshair: true)
    }

    /// "Fill the rest": the first window went into the middle of Focus; the board offers the others.
    private static func drawFillScene(dark: Bool) {
        let focus = Layout.builtIn("focus")!
        let zones = focus.zones.map { Geometry.pixelRect(unit: $0.rect, in: visible, gap: 8) }
        drawWindow(.notes, in: CGRect(x: 180, y: 110, width: 620, height: 420), dark: dark)
        drawWindow(.terminal, in: CGRect(x: 1900, y: 260, width: 520, height: 360), dark: dark)
        drawWindow(.code, in: zones[1], dark: dark)

        let app = "/System/Applications/"
        let candidates = [
            FillItem.demo(app: app + "Notes.app", name: "Notes", title: "Launch checklist", size: CGSize(width: 620, height: 420)),
            FillItem.demo(app: app + "Utilities/Terminal.app", name: "Terminal", title: "zsh — build", size: CGSize(width: 520, height: 360)),
            FillItem.demo(app: app + "Calendar.app", name: "Calendar", title: "This week", size: CGSize(width: 900, height: 640)),
            FillItem.demo(app: app + "Mail.app", name: "Mail", title: "Inbox", size: CGSize(width: 1000, height: 700)),
        ]
        let placed = FillItem.demo(app: "/System/Applications/TextEdit.app", name: "TextEdit", title: "main.swift",
                                   size: zones[1].size)
        let view = FillBoardView(frame: CGRect(origin: .zero, size: size))
        view.area = visible
        view.layout = focus
        view.gap = 10
        var state = FillState()
        state.placed = [(placed, [1])]
        state.candidates = candidates
        state.emptyZones = [0, 2]
        let cardHover = CGPoint(x: zones[0].midX - 60, y: zones[0].midY - 40)
        view.demoApply(state, mouse: cardHover)
        draw(view)
        drawPointer(at: cardHover)
    }

    // MARK: Made-up desktop

    private static func drawDesktop(dark: Bool) {
        let colors: [NSColor] = dark
            ? [NSColor(srgbRed: 0.05, green: 0.10, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.18, green: 0.10, blue: 0.32, alpha: 1),
               NSColor(srgbRed: 0.04, green: 0.24, blue: 0.30, alpha: 1)]
            : [NSColor(srgbRed: 0.55, green: 0.80, blue: 0.96, alpha: 1), NSColor(srgbRed: 0.78, green: 0.70, blue: 0.98, alpha: 1),
               NSColor(srgbRed: 0.98, green: 0.78, blue: 0.80, alpha: 1)]
        NSGradient(colors: colors)!.draw(in: CGRect(origin: .zero, size: size), angle: -12)
        // Soft hills, so the wallpaper isn't flat.
        for (i, alpha) in [(0, 0.10), (1, 0.08)] {
            let path = NSBezierPath()
            let base = size.height * (0.62 + CGFloat(i) * 0.12)
            path.move(to: CGPoint(x: 0, y: size.height))
            path.line(to: CGPoint(x: 0, y: base))
            path.curve(to: CGPoint(x: size.width, y: base - 40), controlPoint1: CGPoint(x: size.width * 0.3, y: base - 160),
                       controlPoint2: CGPoint(x: size.width * 0.6, y: base + 120))
            path.line(to: CGPoint(x: size.width, y: size.height))
            NSColor.white.withAlphaComponent(alpha).setFill()
            path.fill()
        }
    }

    private static func drawMenuBar(dark: Bool) {
        let bar = CGRect(x: 0, y: 0, width: size.width, height: menuBar)
        (dark ? NSColor(white: 0.08, alpha: 0.55) : NSColor(white: 1, alpha: 0.55)).setFill()
        bar.fill()
        let text = dark ? NSColor.white : NSColor.black
        let apple = NSAttributedString(string: "", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: text])
        apple.draw(at: CGPoint(x: 18, y: 3))
        var x: CGFloat = 46
        for (i, item) in ["Finder", "File", "Edit", "View", "Go", "Window", "Help"].enumerated() {
            let s = NSAttributedString(string: item, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: i == 0 ? .bold : .regular), .foregroundColor: text,
            ])
            s.draw(at: CGPoint(x: x, y: 4))
            x += s.size().width + 20
        }
        let clock = NSAttributedString(string: "Mon 9:41 AM", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: text])
        clock.draw(at: CGPoint(x: size.width - clock.size().width - 18, y: 4))
        if let symbol = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) {
            let tinted = symbol.tinted(text)
            tinted.draw(in: CGRect(x: size.width - clock.size().width - 56, y: 5, width: tinted.size.width, height: tinted.size.height))
        }
    }

    enum WindowKind { case browser, code, terminal, notes, chat }

    private static func drawWindow(_ kind: WindowKind, in r: CGRect, dark: Bool, lifted: Bool = false) {
        let radius: CGFloat = 12
        let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(lifted ? 0.45 : 0.25)
        shadow.shadowBlurRadius = lifted ? 40 : 16
        shadow.shadowOffset = CGSize(width: 0, height: lifted ? -18 : -6)
        shadow.set()
        let terminal = kind == .terminal
        let bg = terminal ? NSColor(white: dark ? 0.08 : 0.14, alpha: 1) : (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.99, alpha: 1))
        bg.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let titleBar = CGRect(x: r.minX, y: r.minY, width: r.width, height: 38)
        (terminal ? NSColor(white: dark ? 0.13 : 0.2, alpha: 1) : (dark ? NSColor(white: 0.21, alpha: 1) : NSColor(white: 0.94, alpha: 1))).setFill()
        titleBar.fill()
        for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            c.setFill()
            NSBezierPath(ovalIn: CGRect(x: r.minX + 14 + CGFloat(i) * 20, y: r.minY + 13, width: 12, height: 12)).fill()
        }
        let ink = dark || terminal ? NSColor.white : NSColor.black
        let body = CGRect(x: r.minX, y: titleBar.maxY, width: r.width, height: r.height - titleBar.height)
        func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 9, _ c: NSColor) {
            c.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: y, width: max(w, 0), height: h), xRadius: h / 2, yRadius: h / 2).fill()
        }
        switch kind {
        case .browser:
            bar(r.minX + 90, r.minY + 10, r.width - 120, 18, ink.withAlphaComponent(0.08))
            let hero = CGRect(x: body.minX + 18, y: body.minY + 18, width: body.width - 36, height: min(150, body.height * 0.3))
            NSGradient(colors: [NSColor.systemTeal.withAlphaComponent(0.7), NSColor.systemIndigo.withAlphaComponent(0.7)])!
                .draw(in: NSBezierPath(roundedRect: hero, xRadius: 10, yRadius: 10), angle: 0)
            bar(hero.minX + 20, hero.midY - 14, hero.width * 0.5, 16, .white.withAlphaComponent(0.9))
            bar(hero.minX + 20, hero.midY + 10, hero.width * 0.35, 10, .white.withAlphaComponent(0.7))
            var y = hero.maxY + 22
            let cardW = (body.width - 36 - 16) / 2
            while y + 110 < body.maxY {
                for c in 0..<2 {
                    let card = CGRect(x: body.minX + 18 + CGFloat(c) * (cardW + 16), y: y, width: cardW, height: 96)
                    ink.withAlphaComponent(0.05).setFill()
                    NSBezierPath(roundedRect: card, xRadius: 8, yRadius: 8).fill()
                    bar(card.minX + 12, card.minY + 14, card.width * 0.6, 10, ink.withAlphaComponent(0.35))
                    bar(card.minX + 12, card.minY + 34, card.width * 0.8, 8, ink.withAlphaComponent(0.15))
                    bar(card.minX + 12, card.minY + 50, card.width * 0.7, 8, ink.withAlphaComponent(0.15))
                }
                y += 112
            }
        case .code:
            let sidebar = CGRect(x: body.minX, y: body.minY, width: min(200, body.width * 0.18), height: body.height)
            ink.withAlphaComponent(0.04).setFill()
            sidebar.fill()
            for i in 0..<Int(sidebar.height / 26) - 1 {
                bar(sidebar.minX + 16 + (i % 4 == 0 ? 0 : 14), sidebar.minY + 16 + CGFloat(i) * 26, sidebar.width * 0.5, 8,
                    ink.withAlphaComponent(i == 3 ? 0.5 : 0.2))
            }
            let palette: [NSColor] = [.systemPink, .systemBlue, .systemPurple, .systemOrange, .systemGreen, ink.withAlphaComponent(0.4)]
            var seed: UInt64 = 7
            func rand() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(1 << 31) }
            for line in 0..<Int((body.height - 24) / 22) {
                let y = body.minY + 16 + CGFloat(line) * 22
                bar(sidebar.maxX + 14, y, 18, 8, ink.withAlphaComponent(0.15))
                var x = sidebar.maxX + 48 + CGFloat(line % 5 == 0 ? 0 : (line % 3 + 1) * 24)
                for _ in 0..<(line % 7 == 6 ? 0 : 2 + Int(rand() * 3)) {
                    let w = 30 + rand() * 110
                    guard x + w < body.maxX - 20 else { break }
                    bar(x, y, w, 8, palette[Int(rand() * CGFloat(palette.count)) % palette.count].withAlphaComponent(0.75))
                    x += w + 10
                }
            }
        case .terminal:
            for line in 0..<Int((body.height - 20) / 20) {
                let y = body.minY + 14 + CGFloat(line) * 20
                if line % 4 == 0 {
                    bar(body.minX + 14, y, 14, 8, .systemGreen)
                    bar(body.minX + 36, y, body.width * 0.4, 8, .white.withAlphaComponent(0.8))
                } else {
                    bar(body.minX + 14, y, body.width * (0.3 + CGFloat((line * 37) % 50) / 100), 8, .white.withAlphaComponent(0.35))
                }
            }
        case .notes:
            bar(body.minX + 24, body.minY + 24, body.width * 0.45, 16, ink.withAlphaComponent(0.7))
            for line in 0..<Int((body.height - 80) / 20) {
                bar(body.minX + 24, body.minY + 62 + CGFloat(line) * 20, (body.width - 48) * (line % 5 == 4 ? 0.5 : 0.92), 8,
                    ink.withAlphaComponent(0.18))
            }
        case .chat:
            var y = body.minY + 20
            var i = 0
            while y + 50 < body.maxY {
                let mine = i % 3 == 2
                let w = body.width * (0.45 + CGFloat((i * 29) % 30) / 100)
                let bubble = CGRect(x: mine ? body.maxX - 16 - w : body.minX + 16, y: y, width: w, height: 40)
                (mine ? NSColor.systemBlue : ink.withAlphaComponent(0.08)).setFill()
                NSBezierPath(roundedRect: bubble, xRadius: 16, yRadius: 16).fill()
                bar(bubble.minX + 14, bubble.midY - 4, bubble.width * 0.7, 8, mine ? .white.withAlphaComponent(0.85) : ink.withAlphaComponent(0.3))
                y += 52
                i += 1
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        ink.withAlphaComponent(dark ? 0.12 : 0.1).setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }

    private static func drawPointer(at p: CGPoint, crosshair: Bool = false) {
        let cursor = crosshair ? NSCursor.crosshair : NSCursor.arrow
        let image = cursor.image
        let hot = cursor.hotSpot
        image.draw(in: CGRect(x: p.x - hot.x, y: p.y - hot.y, width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func drawKeyCap(_ key: String, at p: CGPoint) {
        let s = NSAttributedString(string: key, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
        let box = CGRect(x: p.x, y: p.y, width: 30, height: 26)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        s.draw(at: CGPoint(x: box.midX - s.size().width / 2, y: box.midY - s.size().height / 2))
    }

    // MARK: Drawing helpers

    private static func draw(_ view: NSView) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: view.frame.minX, y: view.frame.minY)
        view.draw(view.bounds)
        ctx.restoreGState()
    }

    /// Controls need a window to lay out and pick up the appearance.
    private static func hostWindow(_ view: NSView, appearance: NSAppearance) -> NSWindow {
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    private static func snapshot(_ view: NSView, appearance: NSAppearance) -> CGImage? {
        let s = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s.width * 2), pixelsHigh: Int(s.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = s
        appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        return rep.cgImage
    }

    /// Draws a CGImage right side up in the flipped context.
    private static func drawImage(_ image: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private static func drawGlass(in r: CGRect, radius: CGFloat, ctx: CGContext, dark: Bool) {
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 26, color: NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.2).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        if let backdrop = ctx.makeImage() {
            let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale)
            let pad: CGFloat = 60
            if let crop = backdrop.cropping(to: px.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: backdrop.width, height: backdrop.height))) {
                let ci = CIImage(cgImage: crop).clampedToExtent().applyingGaussianBlur(sigma: 18)
                    .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
                    .cropped(to: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
                let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
                if let blurred = context.createCGImage(ci, from: ci.extent) {
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip()
                    let origin = CGPoint(x: max(px.minX - pad, 0) / scale, y: max(px.minY - pad, 0) / scale)
                    drawImage(blurred, in: CGRect(origin: origin, size: CGSize(width: CGFloat(crop.width) / scale, height: CGFloat(crop.height) / scale)), ctx: ctx)
                    ctx.restoreGState()
                }
            }
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(dark ? NSColor(white: 0.12, alpha: 0.6).cgColor : NSColor(white: 1, alpha: 0.62).cgColor)
        ctx.fill(r)
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(dark ? 0.16 : 0.7).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let image = copy() as! NSImage
        image.lockFocus()
        color.set()
        CGRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        image.unlockFocus()
        return image
    }
}
#endif
