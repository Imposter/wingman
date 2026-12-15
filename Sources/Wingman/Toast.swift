import AppKit

/// A small, non-activating HUD confirmation with a thumbnail. Click it to act (e.g. reveal in Finder).
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func dismiss() {
        hideWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    static func show(_ title: String, subtitle: String? = nil, image: CGImage? = nil, onClick: (() -> Void)? = nil) {
        dismiss()

        var views: [NSView] = []
        if let image {
            let h: CGFloat = 40
            let w = min(max(h * CGFloat(image.width) / CGFloat(max(image.height, 1)), 24), 90)
            let iv = NSImageView(image: NSImage(cgImage: image, size: CGSize(width: w, height: h)))
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.cornerRadius = 10
            iv.layer?.cornerCurve = .continuous
            iv.layer?.masksToBounds = true
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.widthAnchor.constraint(equalToConstant: w).isActive = true
            iv.heightAnchor.constraint(equalToConstant: h).isActive = true
            views.append(iv)
        }
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        var labels: [NSView] = [titleLabel]
        if let subtitle {
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = .systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingMiddle
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
            labels.append(sub)
        }
        let textStack = NSStackView(views: labels)
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        views.append(textStack)

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 10, left: image == nil ? 20 : 10, bottom: 10, right: 20)
        stack.frame = CGRect(origin: .zero, size: stack.fittingSize)

        // A bar, or for a picture, corners concentric with the picture's (its radius plus the inset).
        let radius = image == nil ? Style.theme.barRadius(height: stack.frame.height) : 20
        let container = Style.container(stack, cornerRadius: radius, behindWindow: true)
        let size = container.frame.size
        let click = ClickView(frame: CGRect(origin: .zero, size: size))
        click.onClick = { onClick?(); dismiss() }
        click.addSubview(container)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let frame = CGRect(x: (visible.midX - size.width / 2).rounded(), y: visible.minY + 48,
                           width: size.width, height: size.height)

        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = click
        p.alphaValue = 0
        p.orderFrontRegardless()
        panel = p
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            p.animator().alphaValue = 1
        }

        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard panel === p else { return }
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.3
                    p.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        p.orderOut(nil)
                        if panel === p { panel = nil }
                    }
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (onClick == nil ? 1.8 : 3.0), execute: work)
    }
}

private final class ClickView: NSView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseUp(with event: NSEvent) { onClick?() }
}
