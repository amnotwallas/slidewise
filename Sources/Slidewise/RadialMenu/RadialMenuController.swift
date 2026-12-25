import AppKit
import Carbon.HIToolbox
import SlidewiseCore

/// Shows the radial menu around the pointer and reports what was chosen.
/// Nothing stays allocated while it is closed.
@MainActor
final class RadialMenuController {
    /// How close to the edges of a screen the center may be.
    private static let margin = (side: 135.0, top: 135.0, bottom: 158.0)

    var onClose: () -> Void = {}
    private(set) var panel: RadialMenuPanel?
    var isOpen: Bool { panel != nil }

    private var session: RadialSession?
    private var choose: (Int) -> Void = { _ in }
    private var openedAt: TimeInterval = 0
    private var tracking: Timer?
    private var keys: [HotKey] = []
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    /// The pointer stays in the middle unless the menu would leave the screen.
    static func center(for pointer: CGPoint, in area: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(pointer.x, area.minX + margin.side), area.maxX - margin.side),
            y: min(max(pointer.y, area.minY + margin.bottom), area.maxY - margin.top))
    }

    func open(_ entries: [RadialEntry], choose: @escaping (Int) -> Void) {
        close(animated: false)
        let start = ProcessInfo.processInfo.systemUptime
        let pointer = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let center = Self.center(for: pointer, in: screen.visibleFrame)

        let view = RadialMenuView(
            entries: entries, appearance: NSApp.effectiveAppearance,
            scale: screen.backingScaleFactor)
        view.onClick = { [weak self] in self?.clicked(at: $0) }
        let panel = RadialMenuPanel(center: center, content: view)
        self.panel = panel
        self.choose = choose
        session = RadialSession(center: center, pointer: pointer, count: entries.count)
        openedAt = start
        panel.orderFrontRegardless()
        view.animateIn()
        panel.displayIfNeeded()
        CATransaction.flush()
        let milliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
        log.debug("Radial menu shown in \(milliseconds, format: .fixed(precision: 1)) ms")
        listen()
        track()
    }

    func cancel() {
        guard isOpen else { return }
        close(animated: true)
    }

    /// The mouse button that opened the menu was released.
    func buttonReleased() {
        guard var session else { return }
        let outcome = session.buttonReleased(at: NSEvent.mouseLocation)
        self.session = session
        apply(outcome)
    }

    private func clicked(at point: CGPoint) {
        guard let session else { return }
        apply(session.clicked(at: point, after: ProcessInfo.processInfo.systemUptime - openedAt))
    }

    private func apply(_ outcome: RadialSession.Outcome) {
        switch outcome {
        case .stay: break
        case .cancel: cancel()
        case .choose(let index):
            let choose = choose
            // Gone before the action runs, and only once.
            close(animated: false)
            choose(index)
        }
    }

    private func track() {
        guard var session, let view = panel?.contentView as? RadialMenuView else { return }
        let index = session.pointerMoved(to: NSEvent.mouseLocation)
        self.session = session
        guard index != view.highlighted else { return }
        view.highlight(index)
        if index != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    /// Arrows move the highlight and Return chooses it.
    private func move(_ offset: Int) {
        guard let view = panel?.contentView as? RadialMenuView, let count = session?.count else {
            return
        }
        let next = view.highlighted.map { ($0 + offset + count) % count }
        view.highlight(next ?? (offset > 0 ? 0 : count - 1))
    }

    private func listen() {
        // The pointer is read only while the menu is open.
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tracking = timer

        func key(_ code: Int, _ action: @escaping @MainActor (RadialMenuController) -> Void) {
            let hotKey = HotKey(keyCode: UInt16(code), modifiers: []) { [weak self] in
                if let self { action(self) }
            }
            if let hotKey { keys.append(hotKey) }
        }
        key(kVK_Escape) { $0.cancel() }
        key(kVK_LeftArrow) { $0.move(-1) }
        key(kVK_RightArrow) { $0.move(1) }
        key(kVK_Return) { menu in
            if let index = (menu.panel?.contentView as? RadialMenuView)?.highlighted {
                menu.apply(.choose(index))
            }
        }
        let digits = [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
            kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8,
        ]
        for (index, code) in digits.prefix(session?.count ?? 0).enumerated() {
            key(code) { $0.apply(.choose(index)) }
        }

        // A click elsewhere cancels. Mouse events need no permission to be seen.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        let own = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel || event.type != .leftMouseDown {
                    self.cancel()
                }
            }
            return event
        }
        monitors = [elsewhere, own].compactMap { $0 }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification,
        ] {
            observers.append(
                workspace.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in
                    MainActor.assumeIsolated { self?.cancel() }
                })
        }
    }

    private func close(animated: Bool) {
        guard let panel else { return }
        self.panel = nil
        session = nil
        choose = { _ in }
        tracking?.invalidate()
        tracking = nil
        keys.forEach { $0.invalidate() }
        keys = []
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                panel.animator().alphaValue = 0
            } completionHandler: {
                MainActor.assumeIsolated { panel.orderOut(nil) }
            }
        } else {
            panel.orderOut(nil)
        }
        onClose()
    }
}
