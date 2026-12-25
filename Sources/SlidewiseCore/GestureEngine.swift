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

/// The gesture of a zone that was recognized.
public struct Trigger: Hashable, Sendable {
    public var zone: Zone.ID
    public var binding: GestureBinding

    public init(zone: Zone.ID, binding: GestureBinding) {
        self.zone = zone
        self.binding = binding
    }
}

public enum GestureEvent: Equatable, Sendable {
    case slideBegan(Trigger)
    /// Positive steps point up or right.
    case slideStepped(Trigger, steps: Int)
    case slideEnded(Trigger)
    case triggered(Trigger)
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
    case trigger(Trigger)
}

/// Swift face of the Rust engine. Not thread safe; the owner serializes access.
public final class GestureEngine {
    private let handle: OpaquePointer?
    /// The gestures known to the engine, by their number in it.
    private var triggers: [Trigger] = []

    public init(size: TrackpadSize) {
        handle = sw_engine_new(Float(size.width), Float(size.height))
    }

    deinit { sw_engine_free(handle) }

    public func setZones(_ newZones: [Zone]) -> EngineOutput {
        let (active, raw) = newZones.engineZones
        // Convert first: the closing events refer to the previous zones.
        let output = convert(sw_engine_set_zones(handle, raw, raw.count))
        triggers = active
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
            case 2: trigger(result.zone).map { .trigger($0) } ?? .pass
            default: .pass
            }
        return (decision, convert(result.output))
    }

    private func trigger(_ id: UInt32) -> Trigger? {
        triggers.indices.contains(Int(id)) ? triggers[Int(id)] : nil
    }

    private func convert(_ raw: SWOutput) -> EngineOutput {
        let slots = [raw.events.0, raw.events.1, raw.events.2, raw.events.3]
        let events = slots.prefix(Int(raw.event_count)).compactMap { event -> GestureEvent? in
            guard let trigger = trigger(event.zone) else { return nil }
            return switch event.kind {
            case 0: .slideBegan(trigger)
            case 1: .slideStepped(trigger, steps: Int(event.steps))
            case 2: .slideEnded(trigger)
            default: .triggered(trigger)
            }
        }
        return EngineOutput(
            events: events, isArmed: raw.armed, isCapturing: raw.capturing,
            hasFailed: raw.failed, deadline: raw.deadline > 0 ? raw.deadline : nil)
    }
}

extension [Zone] {
    /// What the engine is told: one entry for every gesture that does something.
    var engineZones: (triggers: [Trigger], raw: [SWZone]) {
        var triggers: [Trigger] = []
        var raw: [SWZone] = []
        for zone in self where zone.isEnabled {
            for binding in zone.gestures where binding.isActive {
                raw.append(SWZone(binding, in: zone.frame, id: UInt32(triggers.count)))
                triggers.append(Trigger(zone: zone.id, binding: binding))
            }
        }
        return (triggers, raw)
    }
}

extension SWZone {
    init(_ binding: GestureBinding, in frame: ZoneFrame, id: UInt32) {
        self.init(
            id: id, x: Float(frame.x), y: Float(frame.y),
            width: Float(frame.width), height: Float(frame.height),
            step: Float(binding.step), modifiers: binding.modifiers.rawValue,
            gesture: binding.gesture.engineValue, fingers: UInt8(clamping: binding.fingers))
    }
}
