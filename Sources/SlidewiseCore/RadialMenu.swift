import Foundation

/// One entry of the radial menu.
public struct RadialItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Empty when the interface should show a name derived from the action.
    public var name: String
    public var action: Action
    /// An SF Symbol chosen by the user instead of the one of the action.
    public var symbol: String?

    public init(id: UUID = UUID(), name: String = "", action: Action, symbol: String? = nil) {
        self.id = id
        self.name = name
        self.action = action
        self.symbol = symbol
    }
}

/// The geometry and limits of the radial menu. The first item is at the top
/// and the rest follow clockwise. Points have their y axis growing upward.
public enum RadialLayout {
    public static let itemRange = 4...8

    /// The center of an item, relative to the center of the menu.
    public static func position(of index: Int, count: Int, radius: Double) -> (x: Double, y: Double)
    {
        let angle = 2 * Double.pi * Double(index) / Double(max(count, 1))
        return (radius * sin(angle), radius * cos(angle))
    }

    /// The item in the direction of a point, or `nil` at the center and far
    /// outside, where choosing means cancelling.
    public static func item(
        atX x: Double, y: Double, count: Int, inner: Double, outer: Double
    ) -> Int? {
        let distance = hypot(x, y)
        guard count > 0, distance >= inner, distance <= outer else { return nil }
        let turn = atan2(x, y) / (2 * Double.pi)
        let index = Int((turn * Double(count)).rounded())
        return (index % count + count) % count
    }
}

extension RadialItem {
    /// What the menu offers until it is edited. The identifiers are fixed so
    /// that the editor can follow an item before the menu is saved.
    public static let standard: [RadialItem] = [
        Action.Kind.copy, .paste, .playPause, .nextTrack, .mute, .previousTrack,
    ].enumerated().map { index, kind in
        RadialItem(
            id: UUID(uuidString: "5C1D0000-0000-4000-8000-00000000000\(index)")!,
            action: Action(kind))
    }

    /// Between 4 and 8 items with their own identifiers.
    static func sanitized(_ items: [RadialItem]) -> [RadialItem] {
        var seen = Set<UUID>()
        var result = items.prefix(RadialLayout.itemRange.upperBound).map { item in
            var item = item
            item.name = String(item.name.prefix(80))
            if !seen.insert(item.id).inserted { item.id = UUID() }
            return item
        }
        while result.count < RadialLayout.itemRange.lowerBound {
            result.append(RadialItem(action: .none))
        }
        return result
    }
}

/// What the pointer and the keys mean while the menu is open. Selecting and
/// cancelling are decided here, apart from any window.
public struct RadialSession: Sendable {
    /// Closer to the center than this is no item.
    public static let innerRadius = 40.0
    /// Farther than this is outside the menu.
    public static let outerRadius = 170.0
    /// The pointer must move this far before releasing a button chooses.
    public static let releaseTravel = 20.0
    /// Right after opening, a click at the center is the tap that opened it.
    public static let guardTime = 0.4

    public enum Outcome: Equatable, Sendable {
        case choose(Int)
        case cancel
        case stay
    }

    public let center: CGPoint
    public let count: Int
    private let origin: CGPoint
    private var hasMoved = false

    public init(center: CGPoint, pointer: CGPoint, count: Int) {
        self.center = center
        self.origin = pointer
        self.count = count
    }

    public func item(at point: CGPoint) -> Int? {
        RadialLayout.item(
            atX: point.x - center.x, y: point.y - center.y, count: count,
            inner: Self.innerRadius, outer: Self.outerRadius)
    }

    /// Returns the item under the pointer.
    public mutating func pointerMoved(to point: CGPoint) -> Int? {
        if hypot(point.x - origin.x, point.y - origin.y) >= Self.releaseTravel { hasMoved = true }
        return item(at: point)
    }

    /// The button that opened the menu was released. Holding it, pointing and
    /// letting go chooses; a short press leaves the menu open.
    public mutating func buttonReleased(at point: CGPoint) -> Outcome {
        guard let index = pointerMoved(to: point), hasMoved else { return .stay }
        return .choose(index)
    }

    public func clicked(at point: CGPoint, after elapsed: TimeInterval) -> Outcome {
        if let index = item(at: point) { return .choose(index) }
        let atCenter = hypot(point.x - center.x, point.y - center.y) < Self.innerRadius
        return atCenter && elapsed < Self.guardTime ? .stay : .cancel
    }
}
