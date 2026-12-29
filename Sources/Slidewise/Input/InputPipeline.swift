import CoreGraphics
import Foundation
import SlidewiseCore
import os

let log = Logger(subsystem: "dev.slidewise.Slidewise", category: "input")

/// What the editor shows while testing.
struct TouchSnapshot: Sendable {
    /// `nil` when they did not change.
    var contacts: [TouchContact]?
    var events: [GestureEvent]
}

/// Connects contacts, the gesture engine and the event tap.
///
/// Contacts arrive on a framework thread and native events on the tap's thread;
/// `lock` serializes both. Actions are always performed elsewhere, so neither
/// thread ever waits for one. Each trackpad has its own engine, so touches on
/// two of them never become one gesture.
final class InputPipeline: @unchecked Sendable {
    /// Performs an action outside the input threads.
    typealias Performer = @Sendable (GestureEvent) -> Void

    private enum ButtonOverride {
        case swallow
        case replace(CGMouseButton)
    }

    /// A trackpad and the gesture in progress on it.
    private struct Surface {
        let size: TrackpadSize
        var engine: GestureEngine
        /// The last answer of the engine.
        var output: EngineOutput?
        var isTouching = false
        /// When the first finger landed, for the current touch or the last one.
        var touchBegan: TimeInterval = 0
        var lastFrame: TimeInterval = 0
        /// When the last finger lifted.
        var lifted: TimeInterval = 0

        var isArmed: Bool { output?.isArmed ?? false }
        var isCapturing: Bool { output?.isCapturing ?? false }
    }

    /// Without contact frames for this long, the pointer is always released.
    private static let captureTimeout: TimeInterval = 0.3
    private static let typingGuard: TimeInterval = 0.25
    /// How long after a lift Tap to Click may report it, as in the engine.
    private static let clickAfterLift: TimeInterval = 0.35
    /// Inertial scrolling may continue after a captured two-finger slide.
    private static let momentumTimeout: TimeInterval = 2

    private let lock = NSLock()
    private let perform: Performer
    private let modifiers: @Sendable () -> Modifiers
    private let timers = DispatchQueue(label: "dev.slidewise.timers", qos: .userInteractive)

    // Protected by `lock`.
    private var surfaces: [Trackpad.ID: Surface] = [:]
    private var zones: [Zone] = []
    private var tap: EventTap?
    private var isTapEnabled = false
    private var isCapturing = false
    private var anchor: CGPoint?
    private var overrides: [CGMouseButton: ButtonOverride] = [:]
    private var silencesMomentumUntil: TimeInterval = 0
    private var deadlineTimer: DispatchSourceTimer?
    private var scheduledDeadline: TimeInterval?
    private var ignoresTyping = true
    private var observer: (@Sendable (TouchSnapshot) -> Void)?
    /// While the radial menu is open, new touches and clicks only control it.
    private var isSuspended = false

    /// `modifiers` reads the keys held down; tests replace it.
    init(
        modifiers: @escaping @Sendable () -> Modifiers = {
            Modifiers(CGEventSource.flagsState(.combinedSessionState))
        },
        perform: @escaping Performer
    ) {
        self.modifiers = modifiers
        self.perform = perform
    }

    // MARK: Setup

    /// Ends the gestures on the trackpads that are gone and leaves the others.
    func setTrackpads(_ trackpads: [Trackpad]) {
        process {
            var events: [GestureEvent] = []
            for (id, surface) in surfaces
            where !trackpads.contains(Trackpad(id: id, size: surface.size)) {
                events += surface.engine.reset().events
                surfaces[id] = nil
            }
            for trackpad in trackpads where surfaces[trackpad.id] == nil {
                surfaces[trackpad.id] = Surface(
                    size: trackpad.size, engine: makeEngine(size: trackpad.size))
            }
            return events
        }
    }

    func setZones(_ newZones: [Zone], ignoresTouchesWhileTyping: Bool) {
        process {
            ignoresTyping = ignoresTouchesWhileTyping
            guard newZones != zones else { return [] }
            zones = newZones
            return updateAll { $0.setZones(newZones) }
        }
    }

    /// In test mode gestures are reported to the observer and nothing is performed.
    func setObserver(_ newObserver: (@Sendable (TouchSnapshot) -> Void)?) {
        process {
            observer = newObserver
            return updateAll { $0.reset() }
        }
    }

    func setSuspended(_ value: Bool) {
        lock.withLock { isSuspended = value }
    }

    func setTap(_ newTap: EventTap?) {
        let old = lock.withLock {
            defer { tap = newTap; isTapEnabled = false; overrides = [:] }
            return tap
        }
        old?.invalidate()
    }

    /// Drops any gesture in progress and releases the pointer.
    func reset() { process { updateAll { $0.reset() } } }

    // MARK: Contacts

    func receive(_ contacts: [TouchContact], from id: Trackpad.ID) {
        let now = Self.now
        process(contacts: contacts, from: id) {
            // A last frame may arrive from a trackpad that is gone.
            guard var surface = surfaces[id] else { return [] }
            surface.lastFrame = now
            let begins = !surface.isTouching && !contacts.isEmpty
            if surface.isTouching, contacts.isEmpty { surface.lifted = now }
            surface.isTouching = !contacts.isEmpty
            if begins {
                surface.touchBegan = now
                silencesMomentumUntil = 0
            }
            surfaces[id] = surface
            let isTyping =
                begins && ignoresTyping
                && CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
                    < Self.typingGuard
            return update(id) {
                $0.frame(
                    time: now, contacts: contacts, modifiers: modifiers(),
                    isSuppressed: isTyping || isSuspended)
            }
        }
    }

    /// Runs `body` with the lock held and delivers the events it returns.
    private func process(
        contacts: [TouchContact]? = nil, from id: Trackpad.ID? = nil, _ body: () -> [GestureEvent]
    ) {
        let (events, observer, isShown) = lock.withLock {
            () -> ([GestureEvent], (@Sendable (TouchSnapshot) -> Void)?, Bool) in
            let events = body()
            refresh()
            // The editor draws one trackpad, so it shows one at a time.
            let isShown =
                self.observer != nil && contacts != nil && [nil, id].contains(currentSurface)
            return (events, self.observer, isShown)
        }
        if let observer {
            if isShown || !events.isEmpty {
                observer(TouchSnapshot(contacts: isShown ? contacts : nil, events: events))
            }
        } else {
            events.forEach(perform)
        }
    }

    /// The trackpad touched last, of those with a touch or a recent lift, whose
    /// click may still arrive. Call with the lock held.
    private var currentSurface: Trackpad.ID? {
        let now = Self.now
        return surfaces.filter {
            $0.value.isTouching || now - $0.value.lifted <= Self.clickAfterLift
        }
            .max { $0.value.touchBegan < $1.value.touchBegan }?.key
    }

    /// Call with the lock held.
    private func makeEngine(size: TrackpadSize) -> GestureEngine {
        let engine = GestureEngine(size: size)
        _ = engine.setZones(zones)
        return engine
    }

    /// Call with the lock held.
    private func update(
        _ id: Trackpad.ID, _ body: (GestureEngine) -> EngineOutput
    ) -> [GestureEvent] {
        guard let surface = surfaces[id] else { return [] }
        let output = body(surface.engine)
        surfaces[id]?.output = output
        if output.hasFailed {
            log.fault("Gesture engine failed; recreating it")
            surfaces[id]?.engine = makeEngine(size: surface.size)
        }
        return output.events
    }

    /// Call with the lock held.
    private func updateAll(_ body: (GestureEngine) -> EngineOutput) -> [GestureEvent] {
        surfaces.keys.flatMap { update($0, body) }
    }

    /// Applies what the engines ask for together. Call with the lock held.
    private func refresh() {
        let captures = observer == nil && surfaces.values.contains(where: \.isCapturing)
        if captures, !isCapturing {
            anchor = CGEvent(source: nil)?.location
        } else if !captures, isCapturing {
            anchor = nil
            // Ends the short suppression that follows a pointer warp.
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        isCapturing = captures

        updateTap()
        schedule(surfaces.values.compactMap(\.output?.deadline).min())
    }

    /// A slide owns the pointer and its frames keep arriving.
    /// Call with the lock held.
    private func holdsPointer(at now: TimeInterval) -> Bool {
        isCapturing
            && surfaces.values.contains {
                $0.isCapturing && now - $0.lastFrame < Self.captureTimeout
            }
    }

    /// Listens only while a touch, a held button or inertia may need it.
    /// Call with the lock held.
    private func updateTap() {
        let enabled =
            surfaces.values.contains(where: \.isArmed) || !overrides.isEmpty
            || Self.now < silencesMomentumUntil
        guard enabled != isTapEnabled, let tap else { return }
        isTapEnabled = enabled
        tap.setEnabled(enabled)
    }

    /// One-shot timer for long presses, delayed taps and disarming.
    private func schedule(_ deadline: TimeInterval?) {
        guard deadline != scheduledDeadline else { return }
        deadlineTimer?.cancel()
        deadlineTimer = nil
        scheduledDeadline = deadline
        guard let deadline else { return }
        let timer = DispatchSource.makeTimerSource(queue: timers)
        timer.schedule(deadline: .now() + max(deadline - Self.now, 0) + 0.001)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            process {
                scheduledDeadline = nil
                return updateAll { $0.tick(time: Self.now) }
            }
        }
        deadlineTimer = timer
        timer.resume()
    }

    // MARK: Native events

    /// Called on the tap's thread. Anything unexpected is delivered unchanged.
    func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        if event.getIntegerValueField(.eventSourceUserData) == EventPoster.signature {
            return event
        }
        switch type {
        case .mouseMoved: return handleMove(event)
        case .scrollWheel: return handleScroll(event)
        case .leftMouseDown, .rightMouseDown: return handleDown(type, event)
        case .leftMouseDragged, .rightMouseDragged: return handleHeld(type, event, isUp: false)
        case .leftMouseUp, .rightMouseUp: return handleHeld(type, event, isUp: true)
        default: return event
        }
    }

    func tapWasInterrupted() {
        log.error("macOS disabled the event tap")
        lock.withLock {
            isTapEnabled = false
            overrides = [:]
        }
        reset()
    }

    private func handleMove(_ event: CGEvent) -> CGEvent? {
        let target = lock.withLock { () -> CGPoint? in
            holdsPointer(at: Self.now) ? anchor : nil
        }
        guard let target else { return event }
        // Withholding the event is not guaranteed to hold the cursor itself.
        CGWarpMouseCursorPosition(target)
        return nil
    }

    private func handleScroll(_ event: CGEvent) -> CGEvent? {
        let isSilenced = lock.withLock { () -> Bool in
            let now = Self.now
            if holdsPointer(at: now) {
                if silencesMomentumUntil == 0 { disarmAfterMomentum() }
                silencesMomentumUntil = now + Self.momentumTimeout
                return true
            }
            let isMomentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            return isMomentum && now < silencesMomentumUntil
        }
        guard isSilenced else { return event }
        // Delivered without movement, so applications still see it finish.
        for field: CGEventField in [
            .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
            .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
        ] {
            event.setIntegerValueField(field, value: 0)
        }
        return event
    }

    private func disarmAfterMomentum() {
        timers.asyncAfter(deadline: .now() + Self.momentumTimeout + 0.1) { [self] in
            lock.withLock {
                if Self.now < silencesMomentumUntil {
                    disarmAfterMomentum()
                } else {
                    silencesMomentumUntil = 0
                    updateTap()
                }
            }
        }
    }

    private func handleDown(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        let button: CGMouseButton = type == .leftMouseDown ? .left : .right
        var decision = ButtonDecision.pass
        process {
            // The event does not say which trackpad was pressed.
            var raw = ButtonDecision.pass
            let events =
                currentSurface.map { id in
                    update(id) { engine in
                        let output: EngineOutput
                        (raw, output) = engine.buttonDown(
                            time: Self.now, modifiers: Modifiers(event.flags))
                        return output
                    }
                } ?? []
            // A click on the open menu must reach it, whatever zone it is in.
            var result = raw
            if isSuspended, case .trigger = raw { result = .pass }
            decision = result
            // While testing, native clicks are observed but never changed.
            switch observer == nil ? result : .pass {
            case .pass: overrides[button] = nil
            case .swallow: overrides[button] = .swallow
            case .trigger(let trigger):
                if let target = trigger.binding.action.mouseButton {
                    overrides[button] = target == button ? nil : .replace(target)
                } else {
                    overrides[button] = .swallow
                }
            }
            return events
        }
        if case .trigger(let trigger) = decision {
            log.debug("Click zone: \(trigger.binding.action.kind.rawValue, privacy: .public)")
            // Clicks are delivered by rewriting this event; the rest are performed.
            if let observer = lock.withLock({ observer }) {
                observer(TouchSnapshot(contacts: nil, events: [.triggered(trigger)]))
            } else if trigger.binding.action.mouseButton == nil {
                perform(.triggered(trigger))
            }
        }
        return rewrite(event, type, override: lock.withLock { overrides[button] })
    }

    /// Keeps drags and releases consistent with how their press was handled.
    private func handleHeld(_ type: CGEventType, _ event: CGEvent, isUp: Bool) -> CGEvent? {
        let button: CGMouseButton =
            type == .leftMouseUp || type == .leftMouseDragged ? .left : .right
        let override = lock.withLock {
            () -> ButtonOverride? in
            guard isUp else { return overrides[button] }
            defer { updateTap() }
            return overrides.removeValue(forKey: button)
        }
        return rewrite(event, type, override: override)
    }

    private func rewrite(
        _ event: CGEvent, _ type: CGEventType, override: ButtonOverride?
    ) -> CGEvent? {
        switch override {
        case nil: return event
        case .swallow: return nil
        case .replace(let button):
            event.type = type.replacingButton(with: button)
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.rawValue))
            return event
        }
    }

    // MARK: Helpers

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

extension Modifiers {
    init(_ flags: CGEventFlags) {
        self = []
        if flags.contains(.maskShift) { insert(.shift) }
        if flags.contains(.maskControl) { insert(.control) }
        if flags.contains(.maskAlternate) { insert(.option) }
        if flags.contains(.maskCommand) { insert(.command) }
    }

    var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.command) { flags.insert(.maskCommand) }
        return flags
    }
}

extension Action {
    var mouseButton: CGMouseButton? {
        switch kind {
        case .leftClick: .left
        case .rightClick: .right
        case .middleClick: .center
        default: nil
        }
    }
}

extension CGEventType {
    fileprivate func replacingButton(with button: CGMouseButton) -> CGEventType {
        switch (self, button) {
        case (.leftMouseDown, .left), (.rightMouseDown, .left): .leftMouseDown
        case (.leftMouseUp, .left), (.rightMouseUp, .left): .leftMouseUp
        case (.leftMouseDragged, .left), (.rightMouseDragged, .left): .leftMouseDragged
        case (.leftMouseDown, .right), (.rightMouseDown, .right): .rightMouseDown
        case (.leftMouseUp, .right), (.rightMouseUp, .right): .rightMouseUp
        case (.leftMouseDragged, .right), (.rightMouseDragged, .right): .rightMouseDragged
        case (.leftMouseDown, _), (.rightMouseDown, _): .otherMouseDown
        case (.leftMouseUp, _), (.rightMouseUp, _): .otherMouseUp
        default: .otherMouseDragged
        }
    }
}
