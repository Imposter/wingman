import AppKit
import ScreenCaptureKit

/// Window pictures for the fill board. Optional: they need Screen Recording permission, which macOS asks
/// you to confirm again every month, so by default the board shows app icons instead.
@MainActor
enum Thumbnails {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks for Screen Recording (macOS shows its own prompt, or sends you to System Settings).
    @discardableResult
    static func requestAccess() -> Bool { CGRequestScreenCaptureAccess() }

    /// Captures each window, at most `maxSide` points on its longer side, calling back as each arrives.
    static func capture(_ ids: [CGWindowID], maxSide: CGFloat, done: @escaping @MainActor (CGWindowID, CGImage) -> Void) {
        guard !ids.isEmpty, isAllowed else { return }
        Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            for id in ids {
                guard let window = content.windows.first(where: { $0.windowID == id }) else { continue }
                let config = SCStreamConfiguration()
                let fit = min(1, maxSide / max(window.frame.width, window.frame.height))
                config.width = max(1, Int(window.frame.width * fit * scale))
                config.height = max(1, Int(window.frame.height * fit * scale))
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: window)
                if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                    done(id, image)
                }
            }
        }
    }
}
