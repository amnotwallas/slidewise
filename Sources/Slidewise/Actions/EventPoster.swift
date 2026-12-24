import AppKit
import SlidewiseCore

/// Posts synthetic input. Requires the Accessibility permission.
enum EventPoster {
    /// Marks our own events so that the event tap never processes them.
    static let signature: Int64 = 0x534C_4457

    enum MediaKey: Int {
        case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3
        case mute = 7, playPause = 16, next = 17, previous = 18
    }

    // A private source keeps physically held modifiers out of the result.
    private nonisolated(unsafe) static let source = CGEventSource(stateID: .privateState)

    private static func post(_ event: CGEvent?, at tap: CGEventTapLocation = .cgSessionEventTap) {
        event?.setIntegerValueField(.eventSourceUserData, value: signature)
        event?.post(tap: tap)
    }

    static func press(_ shortcut: Shortcut) {
        for isDown in [true, false] {
            let event = CGEvent(
                keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: isDown)
            event?.flags = shortcut.modifiers.eventFlags
            post(event)
        }
    }

    /// With `isFine`, volume and brightness keys move a quarter of a step, as
    /// they do on the keyboard with Shift and Option.
    static func press(_ key: MediaKey, isFine: Bool = false) {
        for isDown in [true, false] {
            // Where the real keys enter, so that every listener receives them.
            post(event(key, isDown: isDown, isFine: isFine)?.cgEvent, at: .cghidEventTap)
        }
    }

    static func event(_ key: MediaKey, isDown: Bool, isFine: Bool) -> NSEvent? {
        let state = isDown ? 0xA : 0xB
        var flags = NSEvent.ModifierFlags(rawValue: UInt(state << 8))
        if isFine { flags.formUnion([.shift, .option]) }
        return NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, subtype: 8,
            data1: key.rawValue << 16 | state << 8, data2: -1)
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
