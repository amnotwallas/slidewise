import AppKit
import SlidewiseCore

// Display text for the model. Every string is looked up in Localizable.xcstrings.

extension Gesture {
    var title: String {
        switch self {
        case .slideVertical: String(localized: "Vertical Slide")
        case .slideHorizontal: String(localized: "Horizontal Slide")
        case .swipeUp: String(localized: "Swipe Up")
        case .swipeDown: String(localized: "Swipe Down")
        case .swipeLeft: String(localized: "Swipe Left")
        case .swipeRight: String(localized: "Swipe Right")
        case .tap: String(localized: "Tap")
        case .doubleTap: String(localized: "Double Tap")
        case .longPress: String(localized: "Long Press")
        case .click: String(localized: "Click")
        }
    }

    var symbol: String {
        switch self {
        case .slideVertical: "arrow.up.and.down"
        case .slideHorizontal: "arrow.left.and.right"
        case .swipeUp: "arrow.up"
        case .swipeDown: "arrow.down"
        case .swipeLeft: "arrow.left"
        case .swipeRight: "arrow.right"
        case .tap: "hand.tap"
        case .doubleTap: "hand.tap.fill"
        case .longPress: "timer"
        case .click: "cursorarrow.click"
        }
    }

    func arrow(isForward: Bool) -> String {
        self == .slideVertical ? (isForward ? "↑" : "↓") : (isForward ? "→" : "←")
    }
}

extension Action.Kind {
    var title: String {
        switch self {
        case .none: String(localized: "No Action")
        case .volume: String(localized: "Volume")
        case .brightness: String(localized: "Brightness")
        case .switchTab: String(localized: "Switch Tabs")
        case .volumeUp: String(localized: "Volume Up")
        case .volumeDown: String(localized: "Volume Down")
        case .mute: String(localized: "Mute")
        case .brightnessUp: String(localized: "Brightness Up")
        case .brightnessDown: String(localized: "Brightness Down")
        case .playPause: String(localized: "Play or Pause")
        case .nextTrack: String(localized: "Next Track")
        case .previousTrack: String(localized: "Previous Track")
        case .copy: String(localized: "Copy")
        case .paste: String(localized: "Paste")
        case .radialMenu: String(localized: "Radial Menu")
        case .leftClick: String(localized: "Left Click")
        case .rightClick: String(localized: "Right Click")
        case .middleClick: String(localized: "Middle Click")
        case .shortcut: String(localized: "Keyboard Shortcut")
        case .openApplication: String(localized: "Open Application")
        case .windowLeftHalf: String(localized: "Window to Left Half")
        case .windowRightHalf: String(localized: "Window to Right Half")
        case .windowTopHalf: String(localized: "Window to Top Half")
        case .windowBottomHalf: String(localized: "Window to Bottom Half")
        case .windowMaximize: String(localized: "Fill Screen with Window")
        case .windowCenter: String(localized: "Center Window")
        }
    }

    var symbol: String {
        switch self {
        case .none: "minus.circle"
        case .volume, .volumeUp: "speaker.wave.2"
        case .volumeDown: "speaker.wave.1"
        case .mute: "speaker.slash"
        case .brightness, .brightnessUp: "sun.max"
        case .brightnessDown: "sun.min"
        case .switchTab: "square.on.square"
        case .playPause: "playpause"
        case .nextTrack: "forward.end"
        case .previousTrack: "backward.end"
        case .copy: "doc.on.doc"
        case .paste: "clipboard"
        case .radialMenu: "circle.dotted.circle"
        case .leftClick, .middleClick: "cursorarrow.click"
        case .rightClick: "contextualmenu.and.cursorarrow"
        case .shortcut: "command"
        case .openApplication: "app"
        case .windowLeftHalf: "rectangle.lefthalf.filled"
        case .windowRightHalf: "rectangle.righthalf.filled"
        case .windowTopHalf: "rectangle.tophalf.filled"
        case .windowBottomHalf: "rectangle.bottomhalf.filled"
        case .windowMaximize: "rectangle.fill"
        case .windowCenter: "rectangle.center.inset.filled"
        }
    }

    /// Menu sections, in order.
    static var groups: [(title: String, kinds: [Action.Kind])] {
        [
            (
                String(localized: "Follow the Slide"), [.volume, .brightness, .switchTab]
            ),
            (
                String(localized: "Sound and Display"),
                [.volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown]
            ),
            (String(localized: "Media"), [.playPause, .nextTrack, .previousTrack]),
            (String(localized: "Mouse"), [.leftClick, .rightClick, .middleClick]),
            (
                String(localized: "Keyboard and Applications"),
                [.copy, .paste, .shortcut, .openApplication]
            ),
            (
                String(localized: "Windows"),
                [
                    .windowLeftHalf, .windowRightHalf, .windowTopHalf, .windowBottomHalf,
                    .windowMaximize, .windowCenter,
                ]
            ),
            (String(localized: "Slidewise"), [.radialMenu]),
        ]
    }
}

extension Action {
    /// More specific than the kind when there is something to add.
    @MainActor var title: String {
        switch kind {
        case .shortcut: shortcut?.title ?? kind.title
        case .openApplication: application.map(InstalledApplication.name) ?? kind.title
        default: kind.title
        }
    }
}

extension GestureBinding {
    /// The action that stands for the gesture: the first direction that does something.
    var mainAction: Action { action == .none && usesReverseAction ? reverseAction : action }

    var needsAccessibility: Bool {
        gesture == .click || action.needsAccessibility
            || (usesReverseAction && reverseAction.needsAccessibility)
    }
}

extension Zone {
    /// The first gesture that does something.
    var mainGesture: GestureBinding { gestures.first(where: \.isActive) ?? gestures[0] }

    @MainActor var displayName: String {
        if !name.isEmpty { return name }
        let title = mainGesture.mainAction.title
        let more = gestures.filter(\.isActive).count - 1
        return more > 0 ? "\(title) +\(more)" : title
    }
}

extension Profile {
    var displayName: String { isGlobal ? String(localized: "Global") : name }
}

@MainActor
enum InstalledApplication {
    static func name(_ identifier: String) -> String {
        guard let url = url(identifier) else { return identifier }
        return FileManager.default.displayName(atPath: url.path)
    }

    static func icon(_ identifier: String) -> NSImage? {
        url(identifier).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private static func url(_ identifier: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
    }
}

extension ZoneIssue {
    @MainActor
    func message(for zone: Zone.ID, in zones: [Zone]) -> String {
        let otherID = self.zone == zone ? other : self.zone
        let name = zones.first { $0.id == otherID }?.displayName ?? ""
        // Both gestures can belong to the same zone.
        if other == self.zone {
            switch kind {
            case .overlap:
                return String(
                    localized: "Two gestures here use the same movement. Only one of them runs.")
            case .delayedTap:
                return String(localized: "Taps here wait briefly in case a second tap follows.")
            case .tapHidesClick:
                return String(
                    localized:
                        "With Tap to Click on, taps here are recognized before clicks.")
            default: break
            }
        }
        let title = gesture?.title ?? ""
        let isVertical = gesture == .slideVertical
        return switch kind {
        case .noRoom:
            String(
                localized:
                    "“\(title)” has no room here: the finger would reach the edge of the trackpad first. Move the zone away from it or make it larger."
            )
        case .onlyForward:
            isVertical
                ? String(
                    localized: "“\(title)” can only go down here: there is no room to slide up.")
                : String(
                    localized: "“\(title)” can only go right here: there is no room to slide left.")
        case .onlyBackward:
            isVertical
                ? String(
                    localized: "“\(title)” can only go up here: there is no room to slide down.")
                : String(
                    localized: "“\(title)” can only go left here: there is no room to slide right.")
        case .overlap:
            String(
                localized:
                    "Overlaps “\(name)”, which uses the same gesture. The smaller zone wins.")
        case .delayedTap:
            String(
                localized:
                    "Overlaps “\(name)”. Taps wait briefly in case a second tap follows.")
        case .tapHidesClick:
            String(
                localized:
                    "Overlaps “\(name)”. With Tap to Click on, taps are recognized before clicks.")
        case .tooSmall:
            String(localized: "This zone may be too small to hit reliably.")
        case .coversPointerArea:
            String(
                localized:
                    "This slide covers an area used to move the pointer. A strip along an edge works better."
            )
        case .nativeScroll:
            String(localized: "macOS uses two-finger slides to scroll.")
        case .nativeNotificationCenter:
            String(
                localized:
                    "macOS opens Notification Center with two fingers from the right edge.")
        case .nativeSwipe:
            String(
                localized:
                    "macOS uses slides with this many fingers for Mission Control and spaces. Both will respond."
            )
        case .nativeSecondaryClick:
            String(localized: "macOS uses two fingers for the secondary click.")
        case .nativeSmartZoom:
            String(localized: "macOS uses a two-finger double tap for smart zoom.")
        case .nativeLookUp:
            String(localized: "macOS uses a three-finger tap to look up words.")
        }
    }
}
