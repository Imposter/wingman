import AppKit

/// Accessibility and CoreGraphics use global coordinates with the origin at the top-left of the
/// primary display and y pointing down. AppKit uses the bottom-left of the primary display, y up.
/// Everything in Wingman that touches windows works in the top-left ("AX") space.
enum Coords {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Converts between AppKit and AX rects (the conversion is its own inverse).
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// The display's UUID, as SkyLight's "Display Identifier" spells it.
    var uuidString: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "\(displayID)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// Frame without the menu bar and Dock, in AX coordinates.
    var axVisibleFrame: CGRect { Coords.flip(visibleFrame) }
    var axFrame: CGRect { Coords.flip(frame) }

    var aspect: CGFloat { frame.height > 0 ? frame.width / frame.height : 16.0 / 9.0 }

    /// The screen that holds most of an AX rect, or the one nearest its centre.
    static func best(for axRect: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        let scored = screens.map { ($0, $0.axFrame.intersection(axRect).area) }
        if let hit = scored.max(by: { $0.1 < $1.1 }), hit.1 > 0 { return hit.0 }
        return screens.min { $0.axFrame.center.distance(to: axRect.center) < $1.axFrame.center.distance(to: axRect.center) }
    }

    static var underMouse: NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }
}

extension CGRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    /// Intersection over union: 1 for identical rects, 0 for disjoint ones.
    func iou(_ other: CGRect) -> CGFloat {
        let i = intersection(other).area
        let u = area + other.area - i
        return u > 0 ? i / u : 0
    }

    func approximatelyEquals(_ other: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    var integral: CGRect { CGRect(x: minX.rounded(), y: minY.rounded(), width: width.rounded(), height: height.rounded()) }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}

/// Trace to stderr, the unified log and ~/Library/Logs/Wingman.log (trimmed to 256 KB at launch).
func trace(_ message: @autoclosure () -> String) {
    let m = message()
    FileHandle.standardError.write(Data("[Wingman] \(m)\n".utf8))
    NSLog("%@", m)
    LogFile.append(m)
}

enum LogFile {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Wingman.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
    private static let handle: FileHandle? = {
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 256 * 1024 {
            try? fm.removeItem(at: url)
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: url)
        h?.seekToEndOfFile()
        return h
    }()

    static func append(_ line: String) {
        handle?.write(Data("\(formatter.string(from: Date())) \(line)\n".utf8))
    }
}
