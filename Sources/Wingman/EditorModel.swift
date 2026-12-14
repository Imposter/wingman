import CoreGraphics
import Foundation

/// A line between zones that can be dragged: zones on one side end at `position`, zones on the other
/// start there, and together they cover `range` along the line.
struct Divider: Equatable {
    enum Axis { case vertical, horizontal } // vertical: a line at some x; horizontal: at some y

    var axis: Axis
    var position: CGFloat
    var range: ClosedRange<CGFloat>
    /// Zones left of (or above) the line.
    var before: [Int]
    /// Zones right of (or below) the line.
    var after: [Int]
}

/// The layout editor's model. Zones are unit rects (0…1, top-left origin); every operation keeps them
/// inside the screen and at least `minSize` across.
struct EditorModel {
    var zones: [Zone]

    static let eps: CGFloat = 0.0005
    static let minSize: CGFloat = 0.04

    // MARK: Splitting

    /// Splits a zone at an absolute unit coordinate. Returns false if either half would be too small.
    @discardableResult
    mutating func split(zone i: Int, at p: CGFloat, axis: Divider.Axis) -> Bool {
        guard zones.indices.contains(i) else { return false }
        let r = zones[i].rect
        let (lo, hi) = axis == .vertical ? (r.minX, r.maxX) : (r.minY, r.maxY)
        guard p > lo + Self.minSize - Self.eps, p < hi - Self.minSize + Self.eps else { return false }
        var first = zones[i], second = zones[i]
        if axis == .vertical {
            first.rect = CGRect(x: r.minX, y: r.minY, width: p - r.minX, height: r.height)
            second.rect = CGRect(x: p, y: r.minY, width: r.maxX - p, height: r.height)
        } else {
            first.rect = CGRect(x: r.minX, y: r.minY, width: r.width, height: p - r.minY)
            second.rect = CGRect(x: r.minX, y: p, width: r.width, height: r.maxY - p)
        }
        second.name = ""
        zones[i] = first
        zones.insert(second, at: i + 1)
        return true
    }

    mutating func delete(zone i: Int) {
        guard zones.indices.contains(i) else { return }
        zones.remove(at: i)
    }

    /// Index of the zone containing a unit point.
    func zone(at p: CGPoint) -> Int? {
        zones.indices.last { zones[$0].rect.insetBy(dx: -Self.eps, dy: -Self.eps).contains(p) }
    }

    /// Splits a zone into `n` equal parts.
    mutating func splitEvenly(zone i: Int, into n: Int, axis: Divider.Axis) {
        guard zones.indices.contains(i), n > 1 else { return }
        let r = zones[i].rect
        let (lo, size) = axis == .vertical ? (r.minX, r.width) : (r.minY, r.height)
        for k in 1..<n where !split(zone: i + k - 1, at: lo + size * CGFloat(k) / CGFloat(n), axis: axis) { return }
    }

    /// Fills the empty area under a point (left by deleting a zone) with the largest rectangle that grows
    /// from the grid cell there without covering any zone.
    @discardableResult
    mutating func fillEmpty(at p: CGPoint) -> Bool {
        guard zone(at: p) == nil, (0...1).contains(p.x), (0...1).contains(p.y) else { return false }
        func edges(_ values: [CGFloat]) -> [CGFloat] {
            var out: [CGFloat] = []
            for v in (values + [0, 1]).sorted() where out.last.map({ v - $0 > Self.eps }) ?? true { out.append(v) }
            return out
        }
        let xs = edges(zones.flatMap { [$0.rect.minX, $0.rect.maxX] })
        let ys = edges(zones.flatMap { [$0.rect.minY, $0.rect.maxY] })
        guard let cx = xs.indices.dropLast().last(where: { xs[$0] <= p.x }),
              let cy = ys.indices.dropLast().last(where: { ys[$0] <= p.y }) else { return false }
        func covered(_ x: Int, _ y: Int) -> Bool {
            let c = CGPoint(x: (xs[x] + xs[x + 1]) / 2, y: (ys[y] + ys[y + 1]) / 2)
            return zones.contains { $0.rect.contains(c) }
        }
        var x0 = cx, x1 = cx, y0 = cy, y1 = cy
        while x0 > 0, !covered(x0 - 1, cy) { x0 -= 1 }
        while x1 < xs.count - 2, !covered(x1 + 1, cy) { x1 += 1 }
        while y0 > 0, (x0...x1).allSatisfy({ !covered($0, y0 - 1) }) { y0 -= 1 }
        while y1 < ys.count - 2, (x0...x1).allSatisfy({ !covered($0, y1 + 1) }) { y1 += 1 }
        zones.append(Zone(xs[x0], ys[y0], xs[x1 + 1] - xs[x0], ys[y1 + 1] - ys[y0], ""))
        return true
    }

    /// Numbers zones in reading order for columns: left to right, then top to bottom.
    mutating func normalize() {
        zones.sort {
            abs($0.rect.minX - $1.rect.minX) > Self.eps ? $0.rect.minX < $1.rect.minX : $0.rect.minY < $1.rect.minY
        }
    }

    // MARK: Dividers

    func dividers() -> [Divider] {
        dividers(.vertical) + dividers(.horizontal)
    }

    private func dividers(_ axis: Divider.Axis) -> [Divider] {
        func lo(_ r: CGRect) -> CGFloat { axis == .vertical ? r.minX : r.minY }
        func hi(_ r: CGRect) -> CGFloat { axis == .vertical ? r.maxX : r.maxY }
        func along(_ r: CGRect) -> (CGFloat, CGFloat) { axis == .vertical ? (r.minY, r.maxY) : (r.minX, r.maxX) }

        var positions: [CGFloat] = []
        for z in zones where hi(z.rect) < 1 - Self.eps {
            if !positions.contains(where: { abs($0 - hi(z.rect)) < Self.eps }) { positions.append(hi(z.rect)) }
        }

        var result: [Divider] = []
        for p in positions.sorted() {
            let before = zones.indices.filter { abs(hi(zones[$0].rect) - p) < Self.eps }
            let after = zones.indices.filter { abs(lo(zones[$0].rect) - p) < Self.eps }
            // Group zones on both sides into connected runs along the line: a zone before the line joins
            // a zone after it when they face each other.
            var items = before.map { (index: $0, isBefore: true) } + after.map { (index: $0, isBefore: false) }
            var parent = Array(items.indices)
            func find(_ x: Int) -> Int { parent[x] == x ? x : find(parent[x]) }
            for a in items.indices where items[a].isBefore {
                for b in items.indices where !items[b].isBefore {
                    let (a0, a1) = along(zones[items[a].index].rect), (b0, b1) = along(zones[items[b].index].rect)
                    if min(a1, b1) - max(a0, b0) > Self.eps { parent[find(a)] = find(b) }
                }
            }
            var groups: [Int: [Int]] = [:]
            for i in items.indices { groups[find(i), default: []].append(i) }
            for members in groups.values {
                let b = members.filter { items[$0].isBefore }.map { items[$0].index }.sorted()
                let a = members.filter { !items[$0].isBefore }.map { items[$0].index }.sorted()
                guard !b.isEmpty, !a.isEmpty else { continue }
                let spans = (b + a).map { along(zones[$0].rect) }
                let start = spans.map(\.0).min()!, end = spans.map(\.1).max()!
                result.append(Divider(axis: axis, position: p, range: start...end, before: b, after: a))
            }
            items.removeAll()
        }
        return result
    }

    /// Moves a divider, clamped so no zone gets smaller than `minSize`. Returns the position used.
    @discardableResult
    mutating func move(_ d: Divider, to p: CGFloat) -> CGFloat {
        let horizontal = d.axis == .vertical
        let lower = d.before.map { horizontal ? zones[$0].rect.minX : zones[$0].rect.minY }.max()! + Self.minSize
        let upper = d.after.map { horizontal ? zones[$0].rect.maxX : zones[$0].rect.maxY }.min()! - Self.minSize
        guard lower <= upper else { return d.position }
        let p = min(max(p, lower), upper)
        for i in d.before {
            let r = zones[i].rect
            zones[i].rect = horizontal
                ? CGRect(x: r.minX, y: r.minY, width: p - r.minX, height: r.height)
                : CGRect(x: r.minX, y: r.minY, width: r.width, height: p - r.minY)
        }
        for i in d.after {
            let r = zones[i].rect
            zones[i].rect = horizontal
                ? CGRect(x: p, y: r.minY, width: r.maxX - p, height: r.height)
                : CGRect(x: r.minX, y: p, width: r.width, height: r.maxY - p)
        }
        return p
    }

    /// A divider can be removed when it separates exactly two zones that line up into one rectangle.
    func canMerge(_ d: Divider) -> Bool {
        guard d.before.count == 1, d.after.count == 1 else { return false }
        let a = zones[d.before[0]].rect, b = zones[d.after[0]].rect
        return d.axis == .vertical
            ? abs(a.minY - b.minY) < Self.eps && abs(a.maxY - b.maxY) < Self.eps
            : abs(a.minX - b.minX) < Self.eps && abs(a.maxX - b.maxX) < Self.eps
    }

    @discardableResult
    mutating func merge(_ d: Divider) -> Bool {
        guard canMerge(d) else { return false }
        let keep = d.before[0], drop = d.after[0]
        zones[keep].rect = zones[keep].rect.union(zones[drop].rect)
        if zones[keep].name.isEmpty { zones[keep].name = zones[drop].name }
        zones.remove(at: drop)
        return true
    }

    // MARK: Snapping

    static let fractionDenominators = [2, 3, 4, 5, 6, 8, 12]

    /// Snaps a unit coordinate to a familiar fraction (½, ⅓, ¼, ⅕, ⅙, ⅛, twelfths) within `tolerance`
    /// points, otherwise to a whole point. `length` is the axis length in points.
    static func snap(_ p: CGFloat, length: CGFloat, tolerance: CGFloat = 10) -> CGFloat {
        var best: (value: CGFloat, distance: CGFloat)?
        for n in fractionDenominators {
            for k in 1..<n {
                let v = CGFloat(k) / CGFloat(n)
                let d = abs(v - p) * length
                if d <= tolerance, d < (best?.distance ?? .infinity) { best = (v, d) }
            }
        }
        if let best { return best.value }
        guard length > 0 else { return p }
        return (p * length).rounded() / length
    }

    /// "⅓", "5⁄12", or nil when the value isn't a familiar fraction.
    static func fractionLabel(_ v: CGFloat) -> String? {
        let glyphs: [String: String] = ["1/2": "½", "1/3": "⅓", "2/3": "⅔", "1/4": "¼", "3/4": "¾", "1/5": "⅕",
                                        "2/5": "⅖", "3/5": "⅗", "4/5": "⅘", "1/6": "⅙", "5/6": "⅚", "1/8": "⅛",
                                        "3/8": "⅜", "5/8": "⅝", "7/8": "⅞"]
        for n in fractionDenominators {
            for k in 1..<n where abs(CGFloat(k) / CGFloat(n) - v) < eps {
                let g = gcd(k, n)
                let key = "\(k / g)/\(n / g)"
                return glyphs[key] ?? "\(k / g)⁄\(n / g)"
            }
        }
        return nil
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    // MARK: Capturing an arrangement

    /// Turns window frames (unit rects of the visible frame) into tidy zones: edges within 1.5% of each
    /// other are merged, edges near the screen's sides go to the sides, and edges near a familiar fraction
    /// snap to it. Overlapping windows stay overlapping zones; duplicates are dropped.
    static func zones(fromWindows windows: [(rect: CGRect, name: String)]) -> [Zone] {
        let clamped = windows.compactMap { w -> (CGRect, String)? in
            let r = w.rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return r.isNull || r.width < minSize || r.height < minSize ? nil : (r, w.name)
        }
        guard !clamped.isEmpty else { return [] }

        func tidy(_ values: [CGFloat]) -> (CGFloat) -> CGFloat {
            var clusters: [[CGFloat]] = []
            for v in values.sorted() {
                if let last = clusters.last?.last, v - last < 0.015 { clusters[clusters.count - 1].append(v) } else { clusters.append([v]) }
            }
            let centres: [CGFloat] = clusters.map { c in
                let mean = c.reduce(0, +) / CGFloat(c.count)
                if mean < 0.02 { return 0 }
                if mean > 0.98 { return 1 }
                for n in fractionDenominators {
                    for k in 1..<n where abs(CGFloat(k) / CGFloat(n) - mean) < 0.008 { return CGFloat(k) / CGFloat(n) }
                }
                return (mean * 1000).rounded() / 1000
            }
            return { v in
                let i = clusters.firstIndex { c in c.contains { abs($0 - v) < 1e-9 } } ?? 0
                return centres[i]
            }
        }
        let xs = tidy(clamped.flatMap { [$0.0.minX, $0.0.maxX] })
        let ys = tidy(clamped.flatMap { [$0.0.minY, $0.0.maxY] })

        var result: [Zone] = []
        for (r, name) in clamped {
            let x0 = xs(r.minX), x1 = xs(r.maxX), y0 = ys(r.minY), y1 = ys(r.maxY)
            guard x1 - x0 >= minSize, y1 - y0 >= minSize else { continue }
            let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            if result.contains(where: { $0.rect.iou(rect) > 0.9 }) { continue }
            result.append(Zone(rect.minX, rect.minY, rect.width, rect.height, name))
        }
        return result.sorted { ($0.rect.minX, $0.rect.minY) < ($1.rect.minX, $1.rect.minY) }
    }
}
