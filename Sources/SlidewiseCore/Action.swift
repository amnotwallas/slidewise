import Foundation

public struct Shortcut: Codable, Hashable, Sendable {
    /// Virtual key code, independent of the keyboard layout.
    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public struct Action: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case none
        // Follow the direction of a slide.
        case volume, brightness, switchTab
        case volumeUp, volumeDown, mute
        case brightnessUp, brightnessDown
        case playPause, nextTrack, previousTrack
        case copy, paste
        case radialMenu
        case leftClick, rightClick, middleClick
        case shortcut, openApplication
        case windowLeftHalf, windowRightHalf, windowTopHalf, windowBottomHalf
        case windowMaximize, windowCenter
    }

    public var kind: Kind
    public var shortcut: Shortcut?
    /// Bundle identifier of the application to open.
    public var application: String?

    public init(_ kind: Kind, shortcut: Shortcut? = nil, application: String? = nil) {
        self.kind = kind
        self.shortcut = shortcut
        self.application = application
    }

    public static let none = Action(.none)

    /// Adjusts a level in small increments.
    public var isContinuous: Bool { kind == .volume || kind == .brightness }

    /// Handles both directions of a slide without a reverse action.
    public var isBidirectional: Bool { isContinuous || kind == .switchTab }

    public var isClick: Bool {
        kind == .leftClick || kind == .rightClick || kind == .middleClick
    }

    /// Whether macOS requires the Accessibility permission to perform it.
    public var needsAccessibility: Bool {
        switch kind {
        case .none, .volume, .volumeUp, .volumeDown, .mute,
            .brightness, .brightnessUp, .brightnessDown, .openApplication, .radialMenu:
            false
        default: true
        }
    }

    /// The kinds that make sense for a gesture. A slide repeats its action, so
    /// it cannot open the radial menu.
    public static func kinds(for gesture: Gesture) -> [Kind] {
        Kind.allCases.filter {
            gesture.isSlide ? $0 != .radialMenu : !Action($0).isBidirectional
        }
    }

    /// The kinds that an item of the radial menu can have.
    public static var radialKinds: [Kind] {
        Kind.allCases.filter { $0 != .radialMenu && !Action($0).isBidirectional }
    }
}
