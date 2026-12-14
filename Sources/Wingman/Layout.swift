import AppKit

/// A zone is a rect in unit coordinates (0…1) of a screen's visible frame, origin top-left.
/// Fractions keep a layout valid on any resolution: 5120×1440, 3440×1440 or a laptop.
struct Zone: Codable, Hashable {
    var rect: CGRect
    var name: String

    init(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ name: String) {
        rect = CGRect(x: x, y: y, width: w, height: h)
        self.name = name
    }
}

struct Layout: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var zones: [Zone]
    /// SF Symbol shown in menus.
    var symbol: String
}

extension Layout {
    /// Full-height columns with the given width fractions.
    static func columns(_ id: String, _ name: String, _ fractions: [CGFloat], names: [String], symbol: String) -> Layout {
        var x: CGFloat = 0
        var zones: [Zone] = []
        for (i, f) in fractions.enumerated() {
            zones.append(Zone(x, 0, f, 1, names[i]))
            x += f
        }
        return Layout(id: id, name: name, zones: zones, symbol: symbol)
    }

    /// A uniform grid, numbered left to right, then top to bottom.
    static func grid(_ id: String, _ name: String, columns: Int, rows: Int, symbol: String) -> Layout {
        var zones: [Zone] = []
        let rowNames = rows == 2 ? ["Top", "Bottom"] : (1...rows).map { "Row \($0)" }
        for r in 0..<rows {
            for c in 0..<columns {
                zones.append(Zone(CGFloat(c) / CGFloat(columns), CGFloat(r) / CGFloat(rows),
                                  1 / CGFloat(columns), 1 / CGFloat(rows), "\(rowNames[r]) \(c + 1)"))
            }
        }
        return Layout(id: id, name: name, zones: zones, symbol: symbol)
    }

    static let builtIns: [Layout] = [
        .columns("halves", "Halves", [1 / 2, 1 / 2], names: ["Left", "Right"], symbol: "rectangle.split.2x1"),
        .columns("thirds", "Thirds", [1 / 3, 1 / 3, 1 / 3], names: ["Left", "Center", "Right"], symbol: "rectangle.split.3x1"),
        .columns("fourths", "Fourths", [1 / 4, 1 / 4, 1 / 4, 1 / 4], names: ["1", "2", "3", "4"], symbol: "rectangle.split.3x1.fill"),
        .columns("focus", "Focus  ¼ ½ ¼", [1 / 4, 1 / 2, 1 / 4], names: ["Left", "Focus", "Right"], symbol: "rectangle.center.inset.filled"),
        .columns("wide-focus", "Wide Focus  ⅕ ⅗ ⅕", [1 / 5, 3 / 5, 1 / 5], names: ["Left", "Focus", "Right"], symbol: "rectangle.inset.filled"),
        .columns("two-thirds-left", "Wide Left  ⅔ ⅓", [2 / 3, 1 / 3], names: ["Main", "Side"], symbol: "rectangle.leadinghalf.inset.filled"),
        .columns("two-thirds-right", "Wide Right  ⅓ ⅔", [1 / 3, 2 / 3], names: ["Side", "Main"], symbol: "rectangle.trailinghalf.inset.filled"),
        Layout(id: "coding", name: "Coding", zones: [
            Zone(0, 0, 1 / 4, 1, "Browser"),
            Zone(1 / 4, 0, 1 / 2, 1, "Editor"),
            Zone(3 / 4, 0, 1 / 4, 1 / 2, "Docs"),
            Zone(3 / 4, 1 / 2, 1 / 4, 1 / 2, "Terminal"),
        ], symbol: "chevron.left.forwardslash.chevron.right"),
        Layout(id: "dashboard", name: "Dashboard", zones: [
            Zone(0, 0, 1 / 4, 1 / 2, "Top Left"),
            Zone(0, 1 / 2, 1 / 4, 1 / 2, "Bottom Left"),
            Zone(1 / 4, 0, 1 / 2, 1, "Center"),
            Zone(3 / 4, 0, 1 / 4, 1 / 2, "Top Right"),
            Zone(3 / 4, 1 / 2, 1 / 4, 1 / 2, "Bottom Right"),
        ], symbol: "square.grid.3x2"),
        .grid("sixths", "Sixths  3×2", columns: 3, rows: 2, symbol: "square.grid.3x2"),
        .grid("eighths", "Eighths  4×2", columns: 4, rows: 2, symbol: "square.grid.4x3.fill"),
    ]

    static func builtIn(_ id: String) -> Layout? { builtIns.first { $0.id == id } }

    /// A sensible default for a display's shape: 32:9 gets four columns, 21:9 three, others two.
    static func defaultLayout(forAspect aspect: CGFloat) -> Layout {
        switch aspect {
        case 3.2...: builtIn("fourths")!
        case 2.2...: builtIn("thirds")!
        default: builtIn("halves")!
        }
    }

    /// The union of some zones, in unit coordinates.
    func unitRect(_ zoneIndexes: Set<Int>) -> CGRect {
        zoneIndexes.compactMap { zones.indices.contains($0) ? zones[$0].rect : nil }
            .reduce(CGRect.null) { $0.union($1) }
    }
}

enum Geometry {
    /// Converts a unit rect to pixels on a screen's visible frame. Every zone gets `gap` on the outside
    /// edges of the screen and `gap / 2` on shared edges, so neighbours end up exactly `gap` apart.
    static func pixelRect(unit u: CGRect, in visible: CGRect, gap: CGFloat) -> CGRect {
        let eps: CGFloat = 0.001
        let x0 = visible.minX + u.minX * visible.width, x1 = visible.minX + u.maxX * visible.width
        let y0 = visible.minY + u.minY * visible.height, y1 = visible.minY + u.maxY * visible.height
        let left = u.minX < eps ? gap : gap / 2, right = u.maxX > 1 - eps ? gap : gap / 2
        let top = u.minY < eps ? gap : gap / 2, bottom = u.maxY > 1 - eps ? gap : gap / 2
        return CGRect(x: x0 + left, y: y0 + top, width: x1 - x0 - left - right, height: y1 - y0 - top - bottom).integral
    }

    /// Converts a pixel rect back to unit coordinates of a visible frame.
    static func unitRect(of rect: CGRect, in visible: CGRect) -> CGRect {
        guard visible.width > 0, visible.height > 0 else { return .zero }
        return CGRect(x: (rect.minX - visible.minX) / visible.width, y: (rect.minY - visible.minY) / visible.height,
                      width: rect.width / visible.width, height: rect.height / visible.height)
    }
}
