import AppKit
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
    private let showLevel: @MainActor @Sendable (LevelIndicator.Level) -> Void
    // Only used on `queue`.
    private var stepsSinceFeedback = 0
    private var usesLevelKeys = false

    init(showLevel: @escaping @MainActor @Sendable (LevelIndicator.Level) -> Void) {
        self.showLevel = showLevel
    }

    /// Whether levels change through the keyboard's own keys, which makes macOS
    /// show its notice. Needs the Accessibility permission. Otherwise levels are
    /// set directly and reported to `showLevel`.
    func setUsesLevelKeys(_ value: Bool) {
        queue.async { self.usesLevelKeys = value }
    }

    func perform(_ event: GestureEvent) {
        switch event {
        case .slideBegan(let zone):
            queue.async {
                log.debug("Slide: \(zone.action.kind.rawValue, privacy: .public)")
                self.stepsSinceFeedback = 0
            }
        case .slideStepped(let zone, let steps): queue.async { self.slide(zone, steps) }
        case .slideEnded: break
        case .triggered(let zone):
            queue.async {
                log.debug("Triggered: \(zone.action.kind.rawValue, privacy: .public)")
                self.run(zone.action, direction: 1)
                if zone.hapticFeedback { self.tick(.generic) }
            }
        }
    }

    private func slide(_ zone: Zone, _ steps: Int) {
        if zone.action.isContinuous {
            let delta = Float(steps) * Self.fineStep
            let isAtLimit = adjust(zone.action.kind, by: delta)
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
        report(isVolume ? .volume(level) : .brightness(level))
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
            if !usesLevelKeys, let isMuted = SystemVolume.toggleMute() {
                report(.volume(isMuted ? 0 : SystemVolume.current ?? 0))
            } else {
                EventPoster.press(.mute)
            }
        case .playPause: EventPoster.press(.playPause)
        case .nextTrack: EventPoster.press(.next)
        case .previousTrack: EventPoster.press(.previous)
        case .leftClick, .rightClick, .middleClick:
            action.mouseButton.map(EventPoster.click)
        case .shortcut: action.shortcut.map(EventPoster.press)
        case .openApplication: action.application.map(open)
        case .windowLeftHalf, .windowRightHalf, .windowTopHalf, .windowBottomHalf,
            .windowMaximize, .windowCenter:
            placeWindow(action.kind)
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

    private func report(_ level: LevelIndicator.Level) {
        DispatchQueue.main.async { [showLevel] in
            MainActor.assumeIsolated { showLevel(level) }
        }
    }

    private func tick(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
    }
}
