import Foundation

/// A rectangle in normalized trackpad coordinates, with the origin at the top left.
public struct ZoneFrame: Codable, Hashable, Sendable {
    public var x, y, width, height: Double

    public static let minimumSize = 0.04

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    /// Whether both sides reach the smallest size that can be used.
    public var isLargeEnough: Bool {
        min(width, height) >= Self.minimumSize - 1e-9
    }

    /// The closest frame that fits inside the trackpad.
    public var clamped: ZoneFrame {
        let width = min(max(width, Self.minimumSize), 1)
        let height = min(max(height, Self.minimumSize), 1)
        return ZoneFrame(
            x: min(max(x, 0), 1 - width),
            y: min(max(y, 0), 1 - height),
            width: width,
            height: height
        )
    }
}

public enum Gesture: String, Codable, CaseIterable, Sendable {
    case slideVertical, slideHorizontal
    case swipeUp, swipeDown, swipeLeft, swipeRight
    case tap, doubleTap, longPress, click

    public var isSlide: Bool { self == .slideVertical || self == .slideHorizontal }
    public var isSwipe: Bool {
        [.swipeUp, .swipeDown, .swipeLeft, .swipeRight].contains(self)
    }

    /// Whether travel, and therefore sensitivity, matters.
    public var moves: Bool { isSlide || isSwipe }

    /// Order matters: it matches the engine's numbering.
    var engineValue: UInt8 { UInt8(Self.allCases.firstIndex(of: self)!) }
}

public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let shift = Modifiers(rawValue: 1)
    public static let control = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)

    /// Order used by macOS when displaying shortcuts.
    public static let all: [(name: String, value: Modifiers, symbol: String)] = [
        ("control", .control, "⌃"), ("option", .option, "⌥"),
        ("shift", .shift, "⇧"), ("command", .command, "⌘"),
    ]

    public var symbols: String {
        Self.all.filter { contains($0.value) }.map(\.symbol).joined()
    }

    // Stored as names so that the files stay readable.
    public init(from decoder: Decoder) throws {
        let names = try decoder.singleValueContainer().decode([String].self)
        self = Self.all.filter { names.contains($0.name) }.reduce(into: []) { $0.insert($1.value) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.all.filter { contains($0.value) }.map(\.name))
    }
}

/// One gesture of a zone and what it does.
public struct GestureBinding: Codable, Hashable, Identifiable, Sendable {
    public static let sensitivityRange = 0.25...4.0
    public static let fingerRange = 1...4

    public var id: UUID
    public var gesture: Gesture
    public var fingers: Int
    public var modifiers: Modifiers
    public var sensitivity: Double
    public var action: Action
    /// Used by slides for the opposite direction (down or left).
    public var reverseAction: Action
    public var hapticFeedback: Bool

    public init(
        id: UUID = UUID(), gesture: Gesture, fingers: Int = 1, modifiers: Modifiers = [],
        sensitivity: Double = 1, action: Action, reverseAction: Action = .none,
        hapticFeedback: Bool = true
    ) {
        self.id = id
        self.gesture = gesture
        self.fingers = fingers
        self.modifiers = modifiers
        self.sensitivity = sensitivity
        self.action = action
        self.reverseAction = reverseAction
        self.hapticFeedback = hapticFeedback
    }

    /// Travel per step as a fraction of the trackpad's extent along the axis.
    var step: Double {
        (action.isContinuous && gesture.isSlide ? 0.0125 : 0.1) / sensitivity
    }

    /// Whether the engine needs to know about this gesture.
    public var isActive: Bool {
        action != .none || (gesture.isSlide && reverseAction != .none)
    }

    public var usesReverseAction: Bool { gesture.isSlide && !action.isBidirectional }

    /// Forces values coming from a file into their supported ranges.
    var sanitized: GestureBinding {
        var copy = self
        copy.fingers = min(max(fingers, Self.fingerRange.lowerBound), Self.fingerRange.upperBound)
        copy.sensitivity = min(
            max(sensitivity, Self.sensitivityRange.lowerBound), Self.sensitivityRange.upperBound)
        return copy
    }
}

/// An area of the trackpad and the gestures that start in it.
public struct Zone: Codable, Hashable, Identifiable, Sendable {
    public static let maximumGestures = 8

    public var id: UUID
    /// Empty when the interface should show a name derived from the actions.
    public var name: String
    public var isEnabled: Bool
    public var frame: ZoneFrame
    /// Never empty.
    public var gestures: [GestureBinding]

    public init(
        id: UUID = UUID(), name: String = "", isEnabled: Bool = true, frame: ZoneFrame,
        gestures: [GestureBinding]
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.frame = frame
        self.gestures = gestures
    }

    /// A zone with a single gesture.
    public init(
        id: UUID = UUID(), name: String = "", isEnabled: Bool = true, frame: ZoneFrame,
        gesture: Gesture, fingers: Int = 1, modifiers: Modifiers = [], sensitivity: Double = 1,
        action: Action, reverseAction: Action = .none, hapticFeedback: Bool = true
    ) {
        self.init(
            id: id, name: name, isEnabled: isEnabled, frame: frame,
            gestures: [
                GestureBinding(
                    id: id, gesture: gesture, fingers: fingers, modifiers: modifiers,
                    sensitivity: sensitivity, action: action, reverseAction: reverseAction,
                    hapticFeedback: hapticFeedback)
            ])
    }

    private enum CodingKeys: String, CodingKey { case id, name, isEnabled, frame, gestures }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        isEnabled = try values.decode(Bool.self, forKey: .isEnabled)
        frame = try values.decode(ZoneFrame.self, forKey: .frame)
        // Up to version 1, a zone was its only gesture, stored beside its frame.
        gestures =
            try values.decodeIfPresent([GestureBinding].self, forKey: .gestures)
            ?? [GestureBinding(from: decoder)]
    }

    /// Forces values coming from a file into their supported ranges.
    var sanitized: Zone {
        var copy = self
        copy.name = String(name.prefix(80))
        copy.frame = frame.clamped
        var seen = Set<UUID>()
        copy.gestures = gestures.prefix(Self.maximumGestures).map { binding in
            var binding = binding.sanitized
            if !seen.insert(binding.id).inserted { binding.id = UUID() }
            return binding
        }
        if copy.gestures.isEmpty {
            copy.gestures = [GestureBinding(gesture: .doubleTap, action: .none)]
        }
        return copy
    }
}
