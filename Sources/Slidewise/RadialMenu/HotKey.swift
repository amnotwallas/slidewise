import Carbon.HIToolbox
import SlidewiseCore

/// A key combination that works in every application. macOS reports only that
/// combination, so no permission is needed and no other key is ever seen.
@MainActor
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var lastIdentifier: UInt32 = 0
    private static var isListening = false

    private let identifier: UInt32
    private var reference: EventHotKeyRef?

    /// Fails if another application has taken the combination. It stays
    /// registered until `invalidate()`.
    init?(keyCode: UInt16, modifiers: Modifiers, action: @escaping () -> Void) {
        Self.listen()
        Self.lastIdentifier += 1
        identifier = Self.lastIdentifier
        let status = RegisterEventHotKey(
            UInt32(keyCode), modifiers.carbonFlags,
            EventHotKeyID(signature: OSType(EventPoster.signature), id: identifier),
            GetApplicationEventTarget(), 0, &reference)
        guard status == noErr else {
            log.error("Hot key \(keyCode) not registered: \(status)")
            return nil
        }
        Self.actions[identifier] = action
    }

    func invalidate() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        Self.actions[identifier] = nil
    }

    private static func listen() {
        guard !isListening else { return }
        isListening = true
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, event, _ in
            var pressed = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let identifier = pressed.id
            MainActor.assumeIsolated { HotKey.actions[identifier]?() }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &type, nil, nil)
    }
}

extension Modifiers {
    var carbonFlags: UInt32 {
        var flags = 0
        if contains(.shift) { flags |= shiftKey }
        if contains(.control) { flags |= controlKey }
        if contains(.option) { flags |= optionKey }
        if contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }
}
