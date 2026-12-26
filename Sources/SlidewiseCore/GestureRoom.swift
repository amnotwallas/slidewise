import CSlidewiseEngine

/// Whether a gesture can be made where its zone is, as the engine sees it. A
/// zone only says where the fingers start: the edge of the trackpad is what
/// ends a movement.
public struct GestureRoom: Equatable, Sendable {
    /// Order matches `Room` in the engine.
    public enum Fit: UInt8, Sendable {
        case fits
        /// A swipe that only works from less than half of the zone.
        case narrow
        /// A slide that can only go down or right.
        case onlyForward
        /// A slide that can only go up or left.
        case onlyBackward
        case none
    }

    public var fit: Fit
    /// Travel the gesture needs, in millimeters. Zero if it does not move.
    public var travel: Double

    public init(_ binding: GestureBinding, in frame: ZoneFrame, size: TrackpadSize) {
        var raw = SWZone(binding, in: frame, id: 0)
        var travel: Float = 0
        let fit = sw_room(&raw, Float(size.width), Float(size.height), &travel)
        self.fit = Fit(rawValue: fit) ?? .fits
        self.travel = Double(travel)
    }

    /// For a gesture that the zone does not have yet. Slides are measured as
    /// for the volume, which is what they start with.
    public init(
        of gesture: Gesture, sensitivity: Double = 1, in frame: ZoneFrame, size: TrackpadSize
    ) {
        self.init(
            GestureBinding(
                gesture: gesture, sensitivity: sensitivity,
                action: Action(gesture.isSlide ? .volume : .copy)),
            in: frame, size: size)
    }
}
