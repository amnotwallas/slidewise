@preconcurrency import CoreFoundation
import CoreGraphics
import Foundation
import os

/// An event tap that stays disabled except while a touch may need it.
///
/// Runs on its own thread so a busy interface can never delay the pointer.
final class EventTap: @unchecked Sendable {
    /// Returns the event to deliver, or `nil` to withhold it.
    typealias Handler = @Sendable (CGEventType, CGEvent) -> CGEvent?

    private let handler: Handler
    private let onInterruption: @Sendable () -> Void
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private let isWanted = OSAllocatedUnfairLock(initialState: false)

    /// What the gestures need to see.
    static let pointerEvents: [CGEventType] = [
        .mouseMoved, .scrollWheel,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
    ]

    /// Fails without the Accessibility permission.
    init?(
        types: [CGEventType] = EventTap.pointerEvents, handler: @escaping Handler,
        onInterruption: @escaping @Sendable () -> Void
    ) {
        self.handler = handler
        self.onInterruption = onInterruption

        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                // Stay disabled: the next touch arms it again if appropriate.
                if tap.wasInterrupted { tap.onInterruption() }
                return nil
            }
            guard let result = tap.handler(type, event) else { return nil }
            return result === event
                ? Unmanaged.passUnretained(event) : Unmanaged.passRetained(result)
        }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        CGEvent.tapEnable(tap: port, enable: false)
        self.port = port

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(runLoop, source, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Slidewise event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    /// macOS also reports the times when the tap was disabled on purpose, which
    /// must not cancel a gesture in progress such as a double tap.
    private var wasInterrupted: Bool {
        guard let port else { return false }
        return isWanted.withLock { $0 } && !CGEvent.tapIsEnabled(tap: port)
    }

    func setEnabled(_ enabled: Bool) {
        guard let port else { return }
        isWanted.withLock { $0 = enabled }
        CGEvent.tapEnable(tap: port, enable: enabled)
    }

    /// Removes the tap. The thread keeps `self` alive until its loop ends.
    func invalidate() {
        setEnabled(false)
        if let port { CFMachPortInvalidate(port) }
        port = nil
        if let runLoop { CFRunLoopStop(runLoop) }
    }
}
