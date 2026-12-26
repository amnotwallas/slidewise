import AppKit
import Carbon.HIToolbox
import SlidewiseCore

/// Shows the radial menu around the pointer and reports what was chosen. The
/// window of the last menu is kept, hidden, so that showing it again is
/// immediate. Nothing runs while it is closed.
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
    private var ready: (content: AnyHashable, appearance: NSAppearance.Name, panel: RadialMenuPanel)?
    private var escape: HotKey?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    /// The pointer stays in the middle unless the menu would leave the screen.
    static func center(for pointer: CGPoint, in area: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(pointer.x, area.minX + margin.side), area.maxX - margin.side),
            y: min(max(pointer.y, area.minY + margin.bottom), area.maxY - margin.top))
    }

    /// Makes the window of a menu ahead of showing it. `content` tells one
    /// menu from another, and `entries` is only called for a new one.
    @discardableResult
    func prepare(_ content: AnyHashable, entries: () -> [RadialEntry]) -> RadialMenuPanel {
        let appearance = NSApplication.shared.effectiveAppearance
        if let ready, ready.content == content, ready.appearance == appearance.name {
            return ready.panel
        }
        ready?.panel.close()
        let view = RadialMenuView(entries: entries(), appearance: appearance)
        view.onClick = { [weak self] in self?.clicked(at: $0) }
        let panel = RadialMenuPanel(center: .zero, content: view)
        ready = (content, appearance.name, panel)
        return panel
    }

    func open(
        _ content: AnyHashable, entries: () -> [RadialEntry], choose: @escaping (Int) -> Void
    ) {
        close(animated: false)
        let start = ProcessInfo.processInfo.systemUptime
        let pointer = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let center = Self.center(for: pointer, in: screen.visibleFrame)

        let panel = prepare(content, entries: entries)
        guard let view = panel.contentView as? RadialMenuView else { return }
        view.reset()
        panel.reset(to: center)
        self.panel = panel
        self.choose = choose
        session = RadialSession(center: center, pointer: pointer, count: view.count)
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

    /// The pointer moved while the mouse button that opened the menu is held.
    func pointerDragged() { track() }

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

    private func listen() {
        // Taken from the application in front only while the menu is open.
        escape = HotKey(keyCode: UInt16(kVK_Escape), modifiers: []) { [weak self] in
            self?.cancel()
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
        // The pointer is followed only while the menu is open, and nothing
        // runs while it stays still.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .otherMouseDragged]
        let pointerElsewhere = NSEvent.addGlobalMonitorForEvents(matching: moves) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        let pointerHere = NSEvent.addLocalMonitorForEvents(matching: moves) {
            [weak self] event in
            MainActor.assumeIsolated { self?.track() }
            return event
        }
        monitors = [elsewhere, own, pointerElsewhere, pointerHere].compactMap { $0 }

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
        escape?.invalidate()
        escape = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                // Unless the same window is being shown again by now.
                MainActor.assumeIsolated { if self?.panel !== panel { panel.orderOut(nil) } }
            }
        } else {
            panel.orderOut(nil)
        }
        onClose()
    }
}
