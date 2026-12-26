import Foundation

/// Where an action dragged onto the trackpad ends up.
public enum Placement: Equatable, Sendable {
    /// Nothing is there: a zone is created.
    case newZone(Zone)
    /// A zone is there: it gains a gesture.
    case addGesture(GestureBinding, to: Zone.ID)
    /// A zone is there with a gesture to take over: its action changes.
    case replaceAction(GestureBinding.ID, in: Zone.ID, with: Action)
    /// The zone there cannot take it.
    case full(Zone.ID)

    /// `x` and `y` are normalized, with the origin at the top left.
    public static func drop(
        _ action: Action, x: Double, y: Double, zones: [Zone], trackpad: TrackpadSize
    ) -> Placement {
        // The smaller zone wins, as when a gesture is recognized.
        let under = zones.filter {
            x >= $0.frame.x && x <= $0.frame.maxX && y >= $0.frame.y && y <= $0.frame.maxY
        }
        guard let zone = under.min(by: {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        }) else {
            return .newZone(newZone(action, x: x, y: y, trackpad: trackpad))
        }
        return action.isBidirectional
            ? addSlide(action, to: zone, trackpad: trackpad)
            : add(action, to: zone, trackpad: trackpad)
    }

    private static func newZone(
        _ action: Action, x: Double, y: Double, trackpad: TrackpadSize
    ) -> Zone {
        var (width, height) = (0.2, 0.2)
        var gesture = action.isClick ? Gesture.click : .doubleTap
        if action.isBidirectional {
            // A strip along the closest edge.
            let toSide = min(x, 1 - x) * trackpad.width
            let toEnd = min(y, 1 - y) * trackpad.height
            if toSide <= toEnd {
                (width, height, gesture) = (0.08, 0.6, .slideVertical)
            } else {
                (width, height, gesture) = (0.6, 0.1, .slideHorizontal)
            }
        }
        let frame = ZoneFrame(x: x - width / 2, y: y - height / 2, width: width, height: height)
        return Zone(frame: frame.clamped, gesture: gesture, action: action)
    }

    /// Slides take the direction of the zone's longer side, or else the other.
    private static func addSlide(
        _ action: Action, to zone: Zone, trackpad: TrackpadSize
    ) -> Placement {
        let isWide = zone.frame.width * trackpad.width > zone.frame.height * trackpad.height
        let order: [Gesture] =
            isWide ? [.slideHorizontal, .slideVertical] : [.slideVertical, .slideHorizontal]
        if let idle = zone.gestures.first(where: { $0.gesture.isSlide && !$0.isActive }) {
            return .replaceAction(idle.id, in: zone.id, with: action)
        }
        if zone.gestures.count < Zone.maximumGestures,
            let free = order.first(where: {
                isFree($0, in: zone) && hasRoom($0, in: zone, trackpad)
            })
        {
            return .addGesture(GestureBinding(gesture: free, action: action), to: zone.id)
        }
        for gesture in order {
            if let slide = zone.gestures.first(where: { $0.gesture == gesture }) {
                return .replaceAction(slide.id, in: zone.id, with: action)
            }
        }
        return .full(zone.id)
    }

    private static func add(
        _ action: Action, to zone: Zone, trackpad: TrackpadSize
    ) -> Placement {
        if let idle = zone.gestures.first(where: { !$0.gesture.isSlide && !$0.isActive }) {
            return .replaceAction(idle.id, in: zone.id, with: action)
        }
        let natural: [Gesture] =
            switch action.kind {
            case .nextTrack, .windowRightHalf: [.swipeRight]
            case .previousTrack, .windowLeftHalf: [.swipeLeft]
            case .volumeUp, .brightnessUp, .windowMaximize: [.swipeUp]
            case .volumeDown, .brightnessDown: [.swipeDown]
            case .leftClick, .rightClick, .middleClick: [.click]
            default: []
            }
        let others: [Gesture] = [
            .doubleTap, .swipeRight, .swipeLeft, .swipeUp, .swipeDown, .longPress, .tap,
        ]
        guard zone.gestures.count < Zone.maximumGestures,
            let free = (natural + others).first(where: {
                isFree($0, in: zone) && hasRoom($0, in: zone, trackpad)
            })
        else { return .full(zone.id) }
        return .addGesture(GestureBinding(gesture: free, action: action), to: zone.id)
    }

    private static func hasRoom(
        _ gesture: Gesture, in zone: Zone, _ trackpad: TrackpadSize
    ) -> Bool {
        GestureRoom(of: gesture, in: zone.frame, size: trackpad).fit != .none
    }

    /// Whether no gesture of the zone uses the same movement.
    private static func isFree(_ gesture: Gesture, in zone: Zone) -> Bool {
        !zone.gestures.contains { other in
            other.gesture == gesture
                || (gesture.moves && other.gesture.moves && (gesture.isSlide || other.gesture.isSlide)
                    && gesture.isVertical == other.gesture.isVertical)
        }
    }
}

extension Gesture {
    /// The axis of a slide or a swipe.
    var isVertical: Bool { self == .slideVertical || self == .swipeUp || self == .swipeDown }
}

/// Where an action dragged onto the radial menu ends up.
public enum RadialPlacement: Equatable, Sendable {
    case replace(Int)
    case insert(Int)

    /// `x` and `y` are measured from the center of the ring, with `y` pointing
    /// up. Returns nil away from the ring.
    public static func drop(
        x: Double, y: Double, count: Int, radius: Double, itemRadius: Double
    ) -> RadialPlacement? {
        let distance = hypot(x, y)
        guard count > 0, distance <= radius + itemRadius * 2 else { return nil }
        for index in 0..<count {
            let position = RadialLayout.position(of: index, count: count, radius: radius)
            if hypot(x - position.x, y - position.y) <= itemRadius { return .replace(index) }
        }
        // Clockwise from the top, as the items are placed.
        var turns = atan2(x, y) / (2 * .pi)
        if turns < 0 { turns += 1 }
        let step = turns * Double(count)
        if count >= RadialLayout.itemRange.upperBound {
            return .replace(Int(step.rounded()) % count)
        }
        return .insert(Int(step) + 1)
    }
}
