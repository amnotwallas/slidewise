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
    /// `grid` is the spacing of an additional grid. Only the leading edges
    /// follow it, and other zones take precedence.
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
            result.x = align(result.x, to: grid.x, within: tolerance.x)
        }
        if let y {
            result.y += y.offset
            guides.y = y.line
        } else if let grid {
            result.y = align(result.y, to: grid.y, within: tolerance.y)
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
            return (spacing.map { align(value, to: $0, within: tolerance) } ?? value, nil)
        }
        let vertical = lines(others, \.x, \.maxX)
        let horizontal = lines(others, \.y, \.maxY)
        if edges.contains(.left) {
            (left, guides.x) = snap(left + dx, vertical, tolerance?.x, grid?.x)
            left = min(max(left, 0), right - minimum)
        } else if edges.contains(.right) {
            (right, guides.x) = snap(right + dx, vertical, tolerance?.x, grid?.x)
            right = max(min(right, 1), left + minimum)
        }
        if edges.contains(.top) {
            (top, guides.y) = snap(top + dy, horizontal, tolerance?.y, grid?.y)
            top = min(max(top, 0), bottom - minimum)
        } else if edges.contains(.bottom) {
            (bottom, guides.y) = snap(bottom + dy, horizontal, tolerance?.y, grid?.y)
            bottom = max(min(bottom, 1), top + minimum)
        }
        return (ZoneFrame(x: left, y: top, width: right - left, height: bottom - top), guides)
    }

    private static func align(
        _ value: Double, to spacing: Double, within tolerance: Double
    ) -> Double {
        let line = (value / spacing).rounded() * spacing
        return abs(line - value) <= tolerance ? line : value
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
