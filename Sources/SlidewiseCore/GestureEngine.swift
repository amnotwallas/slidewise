import CSlidewiseEngine
import Foundation

/// Physical size of the trackpad in millimeters.
public struct TrackpadSize: Hashable, Sendable {
    public var width, height: Double
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
    /// MacBook Air (M4), as reported by the hardware.
    public static let fallback = TrackpadSize(width: 121.94, height: 74.08)
}

public struct TouchContact: Hashable, Identifiable, Sendable {
    public var id: Int32
    /// Normalized, with the origin at the top left.
    public var x, y: Double
    public var sizeInMillimeters: Double

    public init(id: Int32, x: Double, y: Double, sizeInMillimeters: Double) {
        self.id = id
        self.x = x
        self.y = y
        self.sizeInMillimeters = sizeInMillimeters
    }
}

public enum GestureEvent: Equatable, Sendable {
    case slideBegan(Zone)
    /// Positive steps point up or right.
    case slideStepped(Zone, steps: Int)
    case slideEnded(Zone)
    case triggered(Zone)
}

public struct EngineOutput: Equatable, Sendable {
    public var events: [GestureEvent] = []
    /// Native button and pointer events should be observed.
    public var isArmed = false
    /// A slide owns the pointer.
    public var isCapturing = false
    /// The engine failed and lets everything through.
    public var hasFailed = false
    public var deadline: TimeInterval?
}

public enum ButtonDecision: Equatable, Sendable {
    case pass, swallow
    case trigger(Zone)
}

/// Swift face of the Rust engine. Not thread safe; the owner serializes access.
public final class GestureEngine {
    private let handle: OpaquePointer?
    private var zones: [Zone] = []

    public init(size: TrackpadSize) {
        handle = sw_engine_new(Float(size.width), Float(size.height))
    }

    deinit { sw_engine_free(handle) }

    public func setZones(_ newZones: [Zone]) -> EngineOutput {
        let active = newZones.filter(\.isActive)
        let raw = active.enumerated().map { SWZone($1, id: UInt32($0)) }
        // Convert first: the closing events refer to the previous zones.
        let output = convert(sw_engine_set_zones(handle, raw, raw.count))
        zones = active
        return output
    }

    public func frame(
        time: TimeInterval, contacts: [TouchContact], modifiers: Modifiers, isSuppressed: Bool
    ) -> EngineOutput {
        let raw = contacts.map {
            SWContact(
                id: $0.id, x: Float($0.x), y: Float($0.y), size_mm: Float($0.sizeInMillimeters))
        }
        return convert(
            sw_engine_frame(handle, time, raw, raw.count, modifiers.rawValue, isSuppressed))
    }

    public func tick(time: TimeInterval) -> EngineOutput { convert(sw_engine_tick(handle, time)) }

    public func reset() -> EngineOutput { convert(sw_engine_reset(handle)) }

    public func buttonDown(
        time: TimeInterval, modifiers: Modifiers
    ) -> (ButtonDecision, EngineOutput) {
        let result = sw_engine_button_down(handle, time, modifiers.rawValue)
        let decision: ButtonDecision =
            switch result.decision {
            case 1: .swallow
            case 2: zone(result.zone).map { .trigger($0) } ?? .pass
            default: .pass
            }
        return (decision, convert(result.output))
    }

    private func zone(_ id: UInt32) -> Zone? {
        zones.indices.contains(Int(id)) ? zones[Int(id)] : nil
    }

    private func convert(_ raw: SWOutput) -> EngineOutput {
        let slots = [raw.events.0, raw.events.1, raw.events.2, raw.events.3]
        let events = slots.prefix(Int(raw.event_count)).compactMap { event -> GestureEvent? in
            guard let zone = zone(event.zone) else { return nil }
            return switch event.kind {
            case 0: .slideBegan(zone)
            case 1: .slideStepped(zone, steps: Int(event.steps))
            case 2: .slideEnded(zone)
            default: .triggered(zone)
            }
        }
        return EngineOutput(
            events: events, isArmed: raw.armed, isCapturing: raw.capturing,
            hasFailed: raw.failed, deadline: raw.deadline > 0 ? raw.deadline : nil)
    }
}

extension SWZone {
    init(_ zone: Zone, id: UInt32) {
        self.init(
            id: id, x: Float(zone.frame.x), y: Float(zone.frame.y),
            width: Float(zone.frame.width), height: Float(zone.frame.height),
            step: Float(zone.step), modifiers: zone.modifiers.rawValue,
            gesture: zone.gesture.engineValue, fingers: UInt8(clamping: zone.fingers))
    }
}
