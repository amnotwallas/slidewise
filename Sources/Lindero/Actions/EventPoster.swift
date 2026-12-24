import AppKit
import LinderoCore

/// Posts synthetic input. Requires the Accessibility permission.
enum EventPoster {
    /// Marks our own events so that the event tap never processes them.
    static let signature: Int64 = 0x4C49_4E44

    enum MediaKey: Int {
        case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3
        case mute = 7, playPause = 16, next = 17, previous = 18
    }

    // A private source keeps physically held modifiers out of the result.
    private nonisolated(unsafe) static let source = CGEventSource(stateID: .privateState)

    private static func post(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: signature)
        event?.post(tap: .cgSessionEventTap)
    }

    static func press(_ shortcut: Shortcut) {
        for isDown in [true, false] {
            let event = CGEvent(
                keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: isDown)
            event?.flags = shortcut.modifiers.eventFlags
            post(event)
        }
    }

    static func press(_ key: MediaKey) {
        for state in [0xA, 0xB] {
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8,
                data1: key.rawValue << 16 | state << 8, data2: -1)
            post(event?.cgEvent)
        }
    }

    static func click(_ button: CGMouseButton) {
        guard let location = CGEvent(source: nil)?.location else { return }
        let types: [CGEventType] =
            switch button {
            case .left: [.leftMouseDown, .leftMouseUp]
            case .right: [.rightMouseDown, .rightMouseUp]
            default: [.otherMouseDown, .otherMouseUp]
            }
        for type in types {
            let event = CGEvent(
                mouseEventSource: source, mouseType: type, mouseCursorPosition: location,
                mouseButton: button)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            post(event)
        }
    }
}
