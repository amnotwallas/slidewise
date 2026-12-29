import AppKit
import Carbon.HIToolbox
import SlidewiseCore

/// Turns recognized gestures into actions on a dedicated queue.
final class ActionPerformer: @unchecked Sendable {
    /// Size of one step of a continuous slide, and of a single press.
    private static let fineStep: Float = 1 / 64
    private static let coarseStep: Float = 1 / 16
    /// More steps than this in one frame can only come from a glitch.
    private static let maximumRepeats = 4
    private static let maximumFinePresses = 16

    private let queue = DispatchQueue(label: "dev.slidewise.actions", qos: .userInteractive)
    // Only used on `queue`.
    private var stepsSinceFeedback = 0
    private var usesLevelKeys = false
    private lazy var volumeSlider = makeSlider(
        isVolume: true, source: { SystemVolume.output }, read: { SystemVolume.current },
        write: SystemVolume.set)
    // Setting the level and pressing its key must change the same display.
    private lazy var brightnessSlider = makeSlider(
        isVolume: false, source: { DisplayBrightness.builtInDisplay },
        read: { [unowned self] in
            usesLevelKeys && !DisplayBrightness.isOnlyDisplay ? nil : DisplayBrightness.current
        },
        write: DisplayBrightness.set)
    private var openRadialMenu: @Sendable () -> Void = {}

    /// The menu belongs to the interface, which opens it on the main thread.
    func setRadialMenuHandler(_ handler: @escaping @Sendable () -> Void) {
        queue.async { self.openRadialMenu = handler }
    }

    /// Whether levels change through the keyboard's own keys, which makes macOS
    /// show its notice. Needs the Accessibility permission. Otherwise levels are
    /// set directly, without any notice.
    func setUsesLevelKeys(_ value: Bool) {
        queue.async { self.usesLevelKeys = value }
    }

    func perform(_ event: GestureEvent) {
        switch event {
        case .slideBegan(let trigger):
            queue.async {
                log.debug("Slide: \(trigger.binding.action.kind.rawValue, privacy: .public)")
                self.stepsSinceFeedback = 0
            }
        case .slideStepped(let trigger, let steps):
            queue.async { self.slide(trigger.binding, steps) }
        case .slideEnded: break
        case .triggered(let trigger):
            queue.async {
                let binding = trigger.binding
                log.debug("Triggered: \(binding.action.kind.rawValue, privacy: .public)")
                self.run(binding.action, direction: 1)
                if binding.hapticFeedback { self.tick(.generic) }
            }
        }
    }

    /// Runs an action once, as chosen in the radial menu.
    func perform(_ action: Action) {
        queue.async {
            log.debug("Chosen: \(action.kind.rawValue, privacy: .public)")
            self.run(action, direction: 1)
        }
    }

    private func slide(_ zone: GestureBinding, _ steps: Int) {
        if zone.action.isContinuous {
            let slider = zone.action.kind == .volume ? volumeSlider : brightnessSlider
            slider.usesKeys = usesLevelKeys
            let limit = Self.maximumFinePresses
            let isAtLimit = slider.move(by: min(max(steps, -limit), limit))
            stepsSinceFeedback += abs(steps)
            if isAtLimit || stepsSinceFeedback >= 4 {
                if zone.hapticFeedback, stepsSinceFeedback > 0 { tick(.levelChange) }
                stepsSinceFeedback = isAtLimit ? .min / 2 : 0
            }
            return
        }
        let direction = steps.signum()
        let isReversed = direction < 0 && !zone.action.isBidirectional
        let action = isReversed ? zone.reverseAction : zone.action
        for _ in 0..<min(abs(steps), Self.maximumRepeats) { run(action, direction: direction) }
        if zone.hapticFeedback, action != .none { tick(.alignment) }
    }

    private func makeSlider(
        isVolume: Bool, source: @escaping () -> UInt32?, read: @escaping () -> Float?,
        write: @escaping (Float) -> Bool
    ) -> LevelSlider {
        LevelSlider(
            control: .init(
                source: source, read: read, write: write,
                press: { isUp, isFine in
                    EventPoster.press(Self.levelKey(isVolume: isVolume, isUp: isUp), isFine: isFine)
                }),
            schedule: { [queue] delay, work in
                // It is created on this queue and never leaves it.
                nonisolated(unsafe) let work = work
                queue.asyncAfter(deadline: .now() + delay) { work() }
            })
    }

    /// Returns whether the level reached one of its limits.
    @discardableResult
    private func adjust(_ kind: Action.Kind, by delta: Float) -> Bool {
        let isVolume = kind == .volume
        if usesLevelKeys { return pressLevelKey(isVolume: isVolume, by: delta) }
        let level = isVolume ? SystemVolume.adjust(by: delta) : DisplayBrightness.adjust(by: delta)
        guard let level else {
            // Not directly controllable, for example some external outputs.
            if abs(delta) >= Self.coarseStep {
                EventPoster.press(Self.levelKey(isVolume: isVolume, isUp: delta > 0))
            }
            return false
        }
        return level <= 0 || level >= 1
    }

    private static func levelKey(isVolume: Bool, isUp: Bool) -> EventPoster.MediaKey {
        isVolume
            ? (isUp ? .volumeUp : .volumeDown) : (isUp ? .brightnessUp : .brightnessDown)
    }

    private func pressLevelKey(isVolume: Bool, by delta: Float) -> Bool {
        let level = isVolume ? SystemVolume.current : DisplayBrightness.current
        let key = Self.levelKey(isVolume: isVolume, isUp: delta > 0)
        let presses = Int((abs(delta) / Self.fineStep).rounded())
        for _ in 0..<min(presses, Self.maximumFinePresses) { EventPoster.press(key, isFine: true) }
        // The keys take effect later, so the result is predicted.
        guard let level else { return false }
        return level + delta <= 0 || level + delta >= 1
    }

    private func run(_ action: Action, direction: Int) {
        switch action.kind {
        case .none, .volume, .brightness: break
        case .switchTab:
            EventPoster.press(
                Shortcut(keyCode: 48, modifiers: direction > 0 ? .control : [.control, .shift]))
        case .volumeUp: adjust(.volume, by: Self.coarseStep)
        case .volumeDown: adjust(.volume, by: -Self.coarseStep)
        case .brightnessUp: adjust(.brightness, by: Self.coarseStep)
        case .brightnessDown: adjust(.brightness, by: -Self.coarseStep)
        case .mute:
            if usesLevelKeys || SystemVolume.toggleMute() == nil { EventPoster.press(.mute) }
        case .playPause: EventPoster.press(.playPause)
        case .nextTrack: EventPoster.press(.next)
        case .previousTrack: EventPoster.press(.previous)
        case .copy: pressCommand("C", fallback: kVK_ANSI_C)
        case .paste: pressCommand("V", fallback: kVK_ANSI_V)
        case .radialMenu: openRadialMenu()
        case .leftClick, .rightClick, .middleClick:
            action.mouseButton.map(EventPoster.click)
        case .shortcut: action.shortcut.map(EventPoster.press)
        case .openApplication: action.application.map(open)
        case .windowLeftHalf, .windowRightHalf, .windowTopHalf, .windowBottomHalf,
            .windowMaximize, .windowCenter:
            placeWindow(action.kind)
        }
    }

    /// The keyboard layout can only be read on the main thread.
    private func pressCommand(_ letter: String, fallback: Int) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let key = KeyNames.keyCode(forCommand: letter, fallback: fallback)
                EventPoster.press(Shortcut(keyCode: key, modifiers: .command))
            }
        }
    }

    private func open(_ identifier: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
        else {
            log.error("Application not found: \(identifier, privacy: .private)")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func placeWindow(_ kind: Action.Kind) {
        DispatchQueue.main.async { [queue] in
            guard let application = NSWorkspace.shared.frontmostApplication else { return }
            let identifier = application.processIdentifier
            let screens = NSScreen.screens.map { (full: $0.frame, visible: $0.visibleFrame) }
            queue.async {
                WindowPlacer.place(kind, processIdentifier: identifier, screens: screens)
            }
        }
    }

    private func tick(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
    }
}
