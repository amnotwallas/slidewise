import Foundation

/// Magnetic alignment used while zones are moved or resized.
public enum Snapping {
    public struct Edges: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let left = Edges(rawValue: 1)
        public static let right = Edges(rawValue: 2)
        public static let top = Edges(rawValue: 4)
        public static let bottom = Edges(rawValue: 8)
    }

    public struct Guides: Equatable, Sendable {
        public var x: Double?
        public var y: Double?
        public init(x: Double? = nil, y: Double? = nil) {
            self.x = x
            self.y = y
        }
    }

    /// Moves a frame, aligning any of its edges or its center.
    ///
    /// With a `grid`, the leading edges always end on one of its lines unless
    /// something else is within `tolerance`.
    public static func move(
        _ frame: ZoneFrame, others: [ZoneFrame], tolerance: (x: Double, y: Double),
        grid: (x: Double, y: Double)? = nil
    ) -> (ZoneFrame, Guides) {
        var result = frame.clamped
        var guides = Guides()
        let x = nearest(
            [result.x, result.x + result.width / 2, result.maxX],
            to: lines(others, \.x, \.maxX), within: tolerance.x)
        let y = nearest(
            [result.y, result.y + result.height / 2, result.maxY],
            to: lines(others, \.y, \.maxY), within: tolerance.y)
        if let x {
            result.x += x.offset
            guides.x = x.line
        } else if let grid {
            result.x = align(result.x, to: grid.x)
        }
        if let y {
            result.y += y.offset
            guides.y = y.line
        } else if let grid {
            result.y = align(result.y, to: grid.y)
        }
        return (result.clamped, guides)
    }

    /// Moves only the given edges, keeping the opposite ones in place.
    public static func resize(
        _ frame: ZoneFrame, edges: Edges, dx: Double, dy: Double, others: [ZoneFrame],
        tolerance: (x: Double, y: Double)?, grid: (x: Double, y: Double)? = nil
    ) -> (ZoneFrame, Guides) {
        var guides = Guides()
        var (left, right, top, bottom) = (frame.x, frame.maxX, frame.y, frame.maxY)
        let minimum = ZoneFrame.minimumSize

        func snap(
            _ value: Double, _ lines: [Double], _ tolerance: Double?, _ spacing: Double?
        ) -> (Double, Double?) {
            guard let tolerance else { return (value, nil) }
            if let hit = nearest([value], to: lines, within: tolerance) {
                return (hit.line, hit.line)
            }
            return (spacing.map { align(value, to: $0) } ?? value, nil)
        }
        /// The smallest size, up to the next line of the grid.
        func smallest(_ fixed: Double, _ sign: Double, _ spacing: Double?) -> Double {
            let limit = fixed + sign * minimum
            guard tolerance != nil, let spacing else { return limit }
            let line = (sign * limit / spacing - 1e-6).rounded(.up) * spacing * sign
            return (0...1).contains(line) ? line : limit
        }
        let vertical = lines(others, \.x, \.maxX)
        let horizontal = lines(others, \.y, \.maxY)
        if edges.contains(.left) {
            (left, guides.x) = snap(left + dx, vertical, tolerance?.x, grid?.x)
            left = min(max(left, 0), smallest(right, -1, grid?.x))
        } else if edges.contains(.right) {
            (right, guides.x) = snap(right + dx, vertical, tolerance?.x, grid?.x)
            right = max(min(right, 1), smallest(left, 1, grid?.x))
        }
        if edges.contains(.top) {
            (top, guides.y) = snap(top + dy, horizontal, tolerance?.y, grid?.y)
            top = min(max(top, 0), smallest(bottom, -1, grid?.y))
        } else if edges.contains(.bottom) {
            (bottom, guides.y) = snap(bottom + dy, horizontal, tolerance?.y, grid?.y)
            bottom = max(min(bottom, 1), smallest(top, 1, grid?.y))
        }
        return (ZoneFrame(x: left, y: top, width: right - left, height: bottom - top), guides)
    }

    /// The frame drawn between two points, in any direction.
    public static func draw(
        from start: (x: Double, y: Double), to end: (x: Double, y: Double), others: [ZoneFrame],
        tolerance: (x: Double, y: Double)?, grid: (x: Double, y: Double)? = nil
    ) -> (ZoneFrame, Guides) {
        func snap(_ value: Double, _ lines: [Double], _ tolerance: Double?, _ spacing: Double?)
            -> (value: Double, guide: Double?)
        {
            let value = min(max(value, 0), 1)
            guard let tolerance else { return (value, nil) }
            if let hit = nearest([value], to: lines, within: tolerance) {
                return (hit.line, hit.line)
            }
            return (min(spacing.map { align(value, to: $0) } ?? value, 1), nil)
        }
        let vertical = lines(others, \.x, \.maxX)
        let horizontal = lines(others, \.y, \.maxY)
        let x = [start.x, end.x].map { snap($0, vertical, tolerance?.x, grid?.x) }
        let y = [start.y, end.y].map { snap($0, horizontal, tolerance?.y, grid?.y) }
        let frame = ZoneFrame(
            x: min(x[0].value, x[1].value), y: min(y[0].value, y[1].value),
            width: abs(x[1].value - x[0].value), height: abs(y[1].value - y[0].value))
        return (frame, Guides(x: x[1].guide, y: y[1].guide))
    }

    private static func align(_ value: Double, to spacing: Double) -> Double {
        (value / spacing).rounded() * spacing
    }

    private static func lines(
        _ others: [ZoneFrame], _ start: KeyPath<ZoneFrame, Double>, _ end: KeyPath<ZoneFrame, Double>
    ) -> [Double] {
        [0, 0.5, 1] + others.flatMap { [$0[keyPath: start], $0[keyPath: end]] }
    }

    private static func nearest(
        _ values: [Double], to lines: [Double], within tolerance: Double
    ) -> (offset: Double, line: Double)? {
        values.flatMap { value in lines.map { (offset: $0 - value, line: $0) } }
            .filter { abs($0.offset) <= tolerance }
            .min { abs($0.offset) < abs($1.offset) }
    }
}
