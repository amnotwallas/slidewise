import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let model = AppModel()
    private var statusItem: NSStatusItem?
    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var isMenuOpen = false
    private var restartTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        model.onStatusChange = { [weak self] in self?.updateStatusIcon() }
        model.start()
        updateStatusIcon()
        if model.isFirstLaunch || CommandLine.arguments.contains("--editor") { openEditor(nil) }
        if CommandLine.arguments.contains("--radial-menu") { model.showRadialMenu() }
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openEditor(nil)
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.refreshSystemState() }

    // MARK: Status item

    private func updateStatusIcon() {
        let label =
            model.isPaused
            ? String(localized: "Slidewise, paused") : String(localized: "Slidewise")
        let image = StatusIcon.image(isPaused: model.isPaused)
        image.accessibilityDescription = label
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = label
    }

    /// Built on demand, so nothing is kept up to date in the background.
    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refreshSystemState()
        menu.removeAllItems()

        let status = NSMenuItem(title: model.statusDescription, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if !model.hasAccessibility {
            menu.addItem(
                item(
                    String(localized: "Allow Accessibility…"), #selector(requestAccessibility),
                    symbol: "exclamationmark.triangle"))
        }
        menu.addItem(.separator())
        menu.addItem(
            item(
                model.isPaused
                    ? String(localized: "Resume Gestures") : String(localized: "Pause Gestures"),
                #selector(togglePause), symbol: model.isPaused ? "play" : "pause"))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Edit Gestures…"), #selector(openEditor), key: "e"))
        menu.addItem(item(String(localized: "Settings…"), #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: String(localized: "Quit Slidewise"),
                action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }

    func menuWillOpen(_ menu: NSMenu) { isMenuOpen = true }
    func menuDidClose(_ menu: NSMenu) { isMenuOpen = false }

    private func item(
        _ title: String, _ action: Selector, key: String = "", symbol: String? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        return item
    }

    @objc func togglePause(_ sender: Any?) { model.isPaused.toggle() }
    @objc func requestAccessibility(_ sender: Any?) { model.requestAccessibility() }

    // MARK: Windows

    @objc func openEditor(_ sender: Any?) {
        if editorWindow == nil {
            let window = makeWindow(
                title: String(localized: "Slidewise"), size: NSSize(width: 1200, height: 740),
                resizable: true, content: EditorView(model: model))
            window.contentMinSize = NSSize(width: 860, height: 520)
            window.toolbarStyle = .unified
            window.setFrameAutosaveName("Editor")
            editorWindow = window
        }
        show(editorWindow)
    }

    @objc func openSettings(_ sender: Any?) {
        if settingsWindow == nil {
            settingsWindow = makeWindow(
                title: String(localized: "Settings"), size: NSSize(width: 440, height: 300),
                resizable: false, content: SettingsView(model: model))
        }
        show(settingsWindow)
    }

    private func makeWindow(
        title: String, size: NSSize, resizable: Bool, content: some View
    ) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.formUnion([.resizable, .fullSizeContentView]) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered,
            defer: false)
        window.contentViewController = NSHostingController(rootView: content)
        window.setContentSize(size)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func show(_ window: NSWindow?) {
        restartTask?.cancel()
        // A Dock icon and menu bar only while there is a window to work with.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { model.undoManager }

    func windowWillClose(_ notification: Notification) {
        // Dropping the window releases its views, so nothing renders when closed.
        let window = notification.object as? NSWindow
        if window === editorWindow {
            model.isTesting = false
            editorWindow = nil
        } else if window === settingsWindow {
            settingsWindow = nil
        }
        window?.contentViewController = nil
        if editorWindow == nil, settingsWindow == nil {
            NSApp.setActivationPolicy(.accessory)
            restartWhenIdle()
        }
    }

    // MARK: Restart

    /// SwiftUI keeps tens of megabytes after its windows close, and only a new
    /// process gives them back. The app starts over once nobody is using it.
    private func restartWhenIdle() {
        restartTask?.cancel()
        restartTask = Task {
            repeat {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { return }
            } while !isIdle
            restart()
        }
    }

    private var isIdle: Bool {
        let anyInput = CGEventType(rawValue: ~0)!
        let idleTime = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: anyInput)
        return idleTime > 3 && !isMenuOpen && !model.radialMenu.isOpen
            && !NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }

    private func restart() {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        options.activates = false
        options.addsToRecentItems = false
        // Two running copies would perform every action twice.
        model.stop()
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) {
            @Sendable [weak self] application, error in
            let isRunning = application != nil
            let reason = error?.localizedDescription ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if isRunning {
                        NSApp.terminate(nil)
                    } else {
                        log.error("Restarting failed: \(reason, privacy: .public)")
                        self?.model.resume()
                    }
                }
            }
        }
    }
}

/// The standard menus, needed for editing shortcuts while a window is open.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }
        let redo = item(String(localized: "Redo"), Selector(("redo:")), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]

        add(
            "Slidewise",
            [
                item(
                    String(localized: "About Slidewise"),
                    #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
                .separator(),
                item(String(localized: "Settings…"), #selector(AppDelegate.openSettings), ","),
                .separator(),
                item(String(localized: "Hide Slidewise"), #selector(NSApplication.hide), "h"),
                item(String(localized: "Quit Slidewise"), #selector(NSApplication.terminate), "q"),
            ])
        add(
            String(localized: "Edit"),
            [
                item(String(localized: "Undo"), Selector(("undo:")), "z"), redo, .separator(),
                item(String(localized: "Cut"), #selector(NSText.cut), "x"),
                item(String(localized: "Copy"), #selector(NSText.copy), "c"),
                item(String(localized: "Paste"), #selector(NSText.paste), "v"),
                item(String(localized: "Select All"), #selector(NSText.selectAll), "a"),
            ])
        add(
            String(localized: "Window"),
            [
                item(String(localized: "Close"), #selector(NSWindow.performClose), "w"),
                item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize), "m"),
            ])
        return main
    }
}
