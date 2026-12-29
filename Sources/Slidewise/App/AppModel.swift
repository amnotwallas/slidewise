import AppKit
import ApplicationServices
import Observation
import ServiceManagement
import SlidewiseCore

/// Owns the configuration and connects it with the input pipeline.
@MainActor
@Observable
final class AppModel {
    enum TrackpadStatus { case stopped, running, unavailable }

    // MARK: State

    private(set) var configuration: Configuration { didSet { configurationWasSet() } }
    /// The profiles without their zones. Changes less often than the
    /// configuration, so its views stay still while a zone is dragged.
    private(set) var profileList: [Profile] = []
    private var currentPreferences = Preferences()
    private(set) var isFirstLaunch = false
    private(set) var hasAccessibility = AXIsProcessTrusted()
    private(set) var trackpadStatus = TrackpadStatus.stopped
    private(set) var trackpadSize = TrackpadSize.fallback
    private(set) var nativeGestures: NativeGestures = []
    var alert: AlertMessage?

    var selectedProfileID: Profile.ID {
        didSet { if selectedProfileID != oldValue { (selectedZoneID, pickingZoneID) = (nil, nil) } }
    }
    var selectedZoneID: Zone.ID?
    /// The zone whose action is being asked for, beside it.
    var pickingZoneID: Zone.ID?
    /// The gesture the inspector edits, when the selected zone has several.
    var editedGestureID: GestureBinding.ID?
    var editorSection = EditorSection.trackpad {
        didSet { if editorSection != .trackpad { (isTesting, pickingZoneID) = (false, nil) } }
    }
    var selectedItemID: RadialItem.ID?

    enum EditorSection { case trackpad, radialMenu }

    /// The gesture of the active zone that was recognized.
    private(set) var activeGestureID: GestureBinding.ID?
    /// The combination chosen for the radial menu belongs to someone else.
    private(set) var isRadialShortcutTaken = false
    /// While a shortcut or a button is being recorded, neither opens the menu.
    var isRecordingTrigger = false { didSet { updateRadialTriggers() } }

    // Test mode.
    var isTesting = false { didSet { if isTesting != oldValue { testingChanged() } } }
    private(set) var contacts: [TouchContact] = []
    private(set) var activeZoneID: Zone.ID?
    private(set) var lastRecognized: String?
    /// Color of the last recognized zone.
    private(set) var lastRecognizedKind = Action.Kind.none
    /// Grows with every recognized step; its changes drive the animations.
    private(set) var recognitionCount = 0
    /// Steps of the current slide, positive up or right.
    private(set) var slideSteps = 0

    struct AlertMessage: Identifiable {
        let id = UUID()
        var title: String
        var text: String
    }

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored var onStatusChange: () -> Void = {}

    // MARK: Private

    @ObservationIgnored private let store: ConfigurationStore
    @ObservationIgnored private var performer: ActionPerformer!
    @ObservationIgnored private var pipeline: InputPipeline!
    @ObservationIgnored private var source: MultitouchSource!
    @ObservationIgnored private var hasTap = false
    @ObservationIgnored let radialMenu = RadialMenuController()
    @ObservationIgnored private var hotKey: (value: HotKey, shortcut: Shortcut)?
    @ObservationIgnored private var mouseTrigger: (value: MouseButtonTrigger, button: Int)?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var lastEdit: (key: String, time: Date)?
    @ObservationIgnored private var highlightTask: Task<Void, Never>?
    @ObservationIgnored private var lastContactUpdate: TimeInterval = 0
    @ObservationIgnored private var knownIssues:
        (zones: [Zone], native: NativeGestures, size: TrackpadSize, issues: [ZoneIssue])?

    init(store: ConfigurationStore = .standard) {
        self.store = store
        let result = store.load()
        let loaded =
            switch result {
            case .loaded(let value), .firstLaunch(let value), .recovered(let value, _): value
            }
        configuration = loaded
        selectedProfileID = loaded.profiles[0].id
        configurationWasSet()
        if case .firstLaunch = result { isFirstLaunch = true }
        if case .recovered(_, let backup) = result {
            let name = backup?.lastPathComponent ?? store.fileURL.lastPathComponent
            alert = AlertMessage(
                title: String(localized: "Your settings could not be read"),
                text: String(
                    localized:
                        "Slidewise started with the default gestures. The previous file was kept as “\(name)”."
                ))
        }
    }

    private func configurationWasSet() {
        let list = configuration.profiles.map { profile in
            var profile = profile
            profile.zones = []
            return profile
        }
        if list != profileList { profileList = list }
        if configuration.preferences != currentPreferences {
            currentPreferences = configuration.preferences
        }
    }

    func start() {
        performer = ActionPerformer()
        pipeline = InputPipeline(perform: performer!.perform)
        source = MultitouchSource(
            onFrame: { [pipeline] in pipeline!.receive($1, from: $0) },
            onChange: { [weak self] trackpads in
                MainActor.assumeIsolated { self?.trackpadsChanged(trackpads) }
            },
            onIncompatible: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.trackpadBecameIncompatible() }
                }
            })

        performer.setRadialMenuHandler { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.showRadialMenu() }
            }
        }
        radialMenu.onClose = { [pipeline] in pipeline!.setSuspended(false) }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.applyZones() }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.stopTrackpad() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.applyConfiguration() }
        // Posted by macOS when any Accessibility permission changes. The new
        // value is only readable a moment later.
        observe(
            DistributedNotificationCenter.default(), .init("com.apple.accessibility.api"),
            delay: 0.3
        ) { $0.refreshSystemState() }

        refreshSystemState()
        applyConfiguration()
        updateRadialTriggers()
        if isFirstLaunch { save() }
        // Once the app has settled, so that the first opening is quick too.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.prepareRadialMenu()
        }
    }

    func stop() {
        removeRadialTriggers()
        stopTrackpad()
        pipeline.setTap(nil)
        saveTask?.cancel()
        writeConfiguration()
    }

    /// Undoes `stop()`.
    func resume() {
        hasTap = false
        refreshSystemState()
        applyConfiguration()
        updateRadialTriggers()
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name, delay: TimeInterval = 0,
        _ action: @escaping @MainActor (AppModel) -> Void
    ) {
        // The model lives as long as the process, so observers are never removed.
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
    }

    // MARK: Status

    var isPaused: Bool {
        get { preferences.isPaused }
        set {
            configuration.preferences.isPaused = newValue
            configurationChanged()
            onStatusChange()
        }
    }

    var statusDescription: String {
        if trackpadStatus == .unavailable { return String(localized: "Trackpad not available") }
        if isPaused { return String(localized: "Gestures paused") }
        guard let profile = configuration.activeProfile(for: Self.frontmostApplication) else {
            return String(localized: "No active profile")
        }
        return String(localized: "Active profile: \(profile.displayName)")
    }

    private static var frontmostApplication: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// Re-reads what the user may have changed in System Settings.
    func refreshSystemState() {
        nativeGestures = NativeGestureSettings.current()
        let trusted = AXIsProcessTrusted()
        guard trusted != hasAccessibility || trusted != hasTap else { return }
        hasAccessibility = trusted
        log.notice("Accessibility allowed: \(trusted)")
        if trusted {
            let tap = EventTap(
                handler: { [pipeline] in pipeline!.handle($0, $1) },
                onInterruption: { [weak self, pipeline] in
                    pipeline!.tapWasInterrupted()
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.refreshSystemState() }
                    }
                })
            hasTap = tap != nil
            pipeline.setTap(tap)
        } else {
            hasTap = false
            pipeline.setTap(nil)
        }
        applyZones()
        updateRadialTriggers()
    }

    /// Shows the system prompt, which also lists the app in System Settings.
    func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        refreshSystemState()
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                alert = AlertMessage(
                    title: String(localized: "The login item could not be changed"),
                    text: error.localizedDescription)
            }
        }
    }

    // MARK: Applying

    private func applyConfiguration() {
        guard pipeline != nil else { return }
        // Test mode needs contacts even while gestures are paused.
        if isPaused && !isTesting { stopTrackpad() } else { startTrackpad() }
        applyZones()
    }

    private func applyZones() {
        guard pipeline != nil else { return }
        performer.setUsesLevelKeys(hasAccessibility)
        let profile =
            isTesting ? selectedProfile : configuration.activeProfile(for: Self.frontmostApplication)
        // Without permission these could only be recognized to no effect.
        var zones = profile?.zones ?? []
        if !hasAccessibility, !isTesting {
            for index in zones.indices {
                zones[index].gestures.removeAll(where: \.needsAccessibility)
            }
        }
        pipeline.setZones(
            isPaused && !isTesting ? [] : zones,
            ignoresTouchesWhileTyping: configuration.preferences.ignoresTouchesWhileTyping)
    }

    private func startTrackpad() {
        guard trackpadStatus != .running else { return }
        trackpadsChanged(source.start())
    }

    private func trackpadsChanged(_ trackpads: [Trackpad]) {
        pipeline.setTrackpads(trackpads)
        guard let first = trackpads.first else {
            log.error("No compatible trackpad")
            trackpadStatus = .unavailable
            return
        }
        // Zones are relative, so the editor draws them on one for all.
        if trackpadSize != first.size { trackpadSize = first.size }
        trackpadStatus = .running
    }

    private func stopTrackpad() {
        source.stop()
        pipeline.setTrackpads([])
        trackpadStatus = .stopped
    }

    private func trackpadBecameIncompatible() {
        log.fault("Contact frames are not readable on this macOS version")
        stopTrackpad()
        trackpadStatus = .unavailable
    }

    // MARK: Radial menu

    /// Opens the menu around the pointer, or closes it if it is open. The
    /// editor passes the items it shows; otherwise the active profile decides.
    func showRadialMenu(_ chosen: [RadialItem]? = nil) {
        guard chosen != nil || !isPaused else { return }
        guard !radialMenu.isOpen else { return radialMenu.cancel() }
        let items = chosen ?? configuration.radialMenu(for: Self.frontmostApplication)
        radialMenu.open(radialContent(items), entries: { radialEntries(items) }) {
            [weak self] index in
            guard let self, items.indices.contains(index), canRun(items[index]) else { return }
            performer?.perform(items[index].action)
        }
        // Closing it resumes the gestures.
        pipeline?.setSuspended(radialMenu.isOpen)
    }

    private struct RadialContent: Hashable {
        var items: [RadialItem]
        var hasAccessibility: Bool
    }

    private func radialContent(_ items: [RadialItem]) -> AnyHashable {
        RadialContent(items: items, hasAccessibility: hasAccessibility)
    }

    private func canRun(_ item: RadialItem) -> Bool {
        hasAccessibility || !item.action.needsAccessibility
    }

    private func radialEntries(_ items: [RadialItem]) -> [RadialEntry] {
        items.map { item in
            RadialEntry(
                title: item.title,
                problem: canRun(item)
                    ? nil : String(localized: "Needs the Accessibility permission"),
                symbol: item.symbolName, applicationIcon: item.applicationIcon,
                tint: NSColor(item.action.kind.color))
        }
    }

    /// Makes the window of the menu before it is first asked for, if anything
    /// can open it. Otherwise the first time takes noticeably longer.
    private func prepareRadialMenu() {
        let isReachable =
            preferences.radialShortcut != nil || preferences.radialMouseButton != nil
            || configuration.profiles.contains { profile in
                profile.zones.contains { zone in
                    zone.isEnabled
                        && zone.gestures.contains { $0.mainAction.kind == .radialMenu }
                }
            }
        guard isReachable, !radialMenu.isOpen else { return }
        let items = configuration.radialMenu(for: Self.frontmostApplication)
        radialMenu.prepare(radialContent(items)) { radialEntries(items) }
    }

    private func updateRadialTriggers() {
        guard pipeline != nil else { return }
        if isPaused { radialMenu.cancel() }
        let isAllowed = !isPaused && !isRecordingTrigger
        let shortcut = isAllowed ? preferences.radialShortcut : nil
        let button = isAllowed && hasAccessibility ? preferences.radialMouseButton : nil

        if hotKey?.shortcut != shortcut {
            hotKey?.value.invalidate()
            hotKey = shortcut.flatMap { shortcut in
                HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
                    self?.showRadialMenu()
                }.map { ($0, shortcut) }
            }
        }
        let isTaken = shortcut != nil && hotKey == nil
        if isRadialShortcutTaken != isTaken { isRadialShortcutTaken = isTaken }

        if mouseTrigger?.button != button {
            mouseTrigger?.value.invalidate()
            mouseTrigger = button.flatMap { button in
                MouseButtonTrigger(button: button) { [weak self] change in
                    guard let self else { return }
                    switch change {
                    case .pressed: showRadialMenu()
                    case .moved: radialMenu.pointerDragged()
                    case .released: radialMenu.buttonReleased()
                    }
                }.map { ($0, button) }
            }
        }
    }

    private func removeRadialTriggers() {
        radialMenu.cancel()
        hotKey?.value.invalidate()
        hotKey = nil
        mouseTrigger?.value.invalidate()
        mouseTrigger = nil
    }

    // MARK: Test mode

    private func testingChanged() {
        contacts = []
        activeZoneID = nil
        activeGestureID = nil
        lastRecognized = nil
        let observer: @Sendable (TouchSnapshot) -> Void = { [weak self] snapshot in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.display(snapshot) }
            }
        }
        pipeline?.setObserver(isTesting ? observer : nil)
        applyConfiguration()
    }

    private func display(_ snapshot: TouchSnapshot) {
        guard isTesting else { return }
        if let contacts = snapshot.contacts {
            // Contacts arrive faster than the screen can show them.
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastContactUpdate >= 1 / 60 || contacts.map(\.id) != self.contacts.map(\.id) {
                lastContactUpdate = now
                self.contacts = contacts
            }
        }
        for event in snapshot.events {
            highlightTask?.cancel()
            switch event {
            case .slideBegan(let trigger):
                activeZoneID = trigger.zone
                activeGestureID = trigger.binding.id
                slideSteps = 0
            case .slideStepped(let trigger, let steps):
                let binding = trigger.binding
                let isForward = steps > 0
                let action =
                    isForward || binding.action.isBidirectional
                    ? binding.action : binding.reverseAction
                lastRecognized = "\(action.title) \(binding.gesture.arrow(isForward: isForward))"
                lastRecognizedKind = action.kind
                slideSteps += steps
                if !action.isContinuous { recognitionCount += 1 }
            case .slideEnded: activeZoneID = nil
            case .triggered(let trigger):
                let binding = trigger.binding
                activeZoneID = trigger.zone
                activeGestureID = binding.id
                lastRecognized = "\(binding.gesture.title): \(binding.action.title)"
                lastRecognizedKind = binding.action.kind
                recognitionCount += 1
                highlightTask = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if !Task.isCancelled { activeZoneID = nil }
                }
            }
        }
    }

    // MARK: Editing

    var selectedProfile: Profile? {
        configuration.profiles.first { $0.id == selectedProfileID }
    }

    var selectedZone: Zone? { selectedProfile?.zones.first { $0.id == selectedZoneID } }

    var issues: [ZoneIssue] {
        let (zones, native, size) = (selectedProfile?.zones ?? [], nativeGestures, trackpadSize)
        if let known = knownIssues, known.zones == zones, known.native == native, known.size == size {
            return known.issues
        }
        let issues = ZoneIssue.find(in: zones, native: native, size: size)
        knownIssues = (zones, native, size, issues)
        return issues
    }

    /// Whether an enabled zone does nothing until the permission is given.
    func isBlocked(_ zone: Zone) -> Bool {
        zone.isEnabled && zone.needsAccessibility && !hasAccessibility
    }

    var preferences: Preferences {
        get { currentPreferences }
        set {
            configuration.preferences = newValue
            configurationChanged()
        }
    }

    /// Changes the configuration and registers an undo step. Consecutive edits
    /// with the same key, such as those of a drag, share one step.
    func edit(_ key: String? = nil, _ change: (inout Configuration) -> Void) {
        var updated = configuration
        change(&updated)
        guard updated != configuration else { return }
        let continues = key != nil && lastEdit?.key == key && lastEdit!.time.timeIntervalSinceNow > -1
        if !continues { registerUndo() }
        lastEdit = key.map { ($0, Date()) }
        configuration = updated
        configurationChanged()
    }

    private func registerUndo() {
        let (previous, profile, zone) = (configuration.profiles, selectedProfileID, selectedZoneID)
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerUndo()
                model.configuration.profiles = previous
                model.selectedProfileID = profile
                model.selectedZoneID = zone
                model.lastEdit = nil
                model.configurationChanged()
            }
        }
    }

    func updateZone(_ id: Zone.ID, key: String? = nil, _ change: (inout Zone) -> Void) {
        editProfile(key: key.map { "\($0)-\(id)" }) { profile in
            guard let index = profile.zones.firstIndex(where: { $0.id == id }) else { return }
            change(&profile.zones[index])
        }
    }

    func editProfile(key: String? = nil, _ change: (inout Profile) -> Void) {
        let id = selectedProfileID
        edit(key) { configuration in
            guard let index = configuration.profiles.firstIndex(where: { $0.id == id }) else {
                return
            }
            change(&configuration.profiles[index])
        }
    }

    func addZone(_ zone: Zone) {
        guard (selectedProfile?.zones.count ?? 0) < Profile.maximumZones else { return }
        editProfile { $0.zones.append(zone) }
        selectedZoneID = zone.id
    }

    /// Puts what was dragged from the palette where it was dropped.
    func place(_ placement: Placement) {
        switch placement {
        case .newZone(let zone): addZone(zone)
        case .addGesture(let gesture, let zone):
            addGesture(gesture, to: zone)
            (selectedZoneID, editedGestureID) = (zone, gesture.id)
        case .replaceAction(let gesture, let zone, let action):
            updateGesture(gesture, in: zone) { $0.action = action }
            (selectedZoneID, editedGestureID) = (zone, gesture)
        case .full(let zone): selectedZoneID = zone
        }
    }

    /// Replaces an item of the radial menu or makes room for a new one.
    func place(_ action: Action, in placement: RadialPlacement) {
        switch placement {
        case .replace(let index):
            guard radialItems.indices.contains(index) else { return }
            let id = radialItems[index].id
            updateRadialItem(id) { $0 = RadialItem(id: id, action: action) }
            selectedItemID = id
        case .insert(let index):
            let item = RadialItem(action: action)
            editRadialMenu { $0.insert(item, at: min(max(index, 0), $0.count)) }
            if radialItems.contains(item) { selectedItemID = item.id }
        }
    }

    /// Adds a zone of a given shape and asks what it does.
    func addAndAsk(_ zone: Zone) {
        addZone(zone)
        if selectedProfile?.zones.contains(where: { $0.id == zone.id }) == true {
            (pickingZoneID, editedGestureID) = (zone.id, zone.gestures[0].id)
        }
    }

    /// What was chosen beside the zone, for the gesture being edited.
    func choose(_ action: Action, for zone: Zone.ID) {
        updateZone(zone) { zone in
            let index = zone.gestures.firstIndex { $0.id == editedGestureID } ?? 0
            zone.gestures[index].action = action
        }
    }

    func addMediaControls() {
        guard (selectedProfile?.zones.count ?? 0) < Profile.maximumZones else { return }
        var added: Zone.ID?
        editProfile { added = $0.addMediaControls(named: String(localized: "Media Controls")) }
        selectedZoneID = added
    }

    func updateGesture(
        _ gesture: GestureBinding.ID, in zone: Zone.ID, key: String? = nil,
        _ change: (inout GestureBinding) -> Void
    ) {
        updateZone(zone, key: key.map { "\($0)-\(gesture)" }) { zone in
            guard let index = zone.gestures.firstIndex(where: { $0.id == gesture }) else { return }
            change(&zone.gestures[index])
        }
    }

    func addGesture(_ gesture: GestureBinding, to zone: Zone.ID) {
        updateZone(zone) { zone in
            guard zone.gestures.count < Zone.maximumGestures else { return }
            zone.gestures.append(gesture)
        }
    }

    /// A zone keeps at least one gesture.
    func deleteGesture(_ gesture: GestureBinding.ID, from zone: Zone.ID) {
        updateZone(zone) { zone in
            guard zone.gestures.count > 1 else { return }
            zone.gestures.removeAll { $0.id == gesture }
        }
    }

    // MARK: Editing the radial menu

    /// What the menu of the selected profile offers, its own or that of Global.
    var radialItems: [RadialItem] {
        selectedProfile?.radialMenu ?? configuration.profiles[0].radialMenu ?? RadialItem.standard
    }

    var usesGlobalRadialMenu: Bool {
        get { selectedProfile.map { !$0.isGlobal && $0.radialMenu == nil } ?? false }
        set {
            let inherited = configuration.profiles[0].radialMenu ?? RadialItem.standard
            editProfile { profile in
                profile.radialMenu =
                    newValue
                    ? nil : inherited.map { RadialItem(name: $0.name, action: $0.action, symbol: $0.symbol) }
            }
            selectedItemID = nil
        }
    }

    private func editRadialMenu(key: String? = nil, _ change: (inout [RadialItem]) -> Void) {
        guard !usesGlobalRadialMenu else { return }
        var items = radialItems
        change(&items)
        guard items != radialItems, RadialLayout.itemRange.contains(items.count) else { return }
        editProfile(key: key) { $0.radialMenu = items }
    }

    func updateRadialItem(
        _ id: RadialItem.ID, key: String? = nil, _ change: (inout RadialItem) -> Void
    ) {
        editRadialMenu(key: key.map { "\($0)-\(id)" }) { items in
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            change(&items[index])
        }
    }

    func addRadialItem() {
        let used = Set(radialItems.map(\.action.kind))
        let kind = [Action.Kind.copy, .paste, .playPause, .nextTrack, .mute, .previousTrack,
            .volumeUp, .volumeDown].first { !used.contains($0) } ?? .playPause
        let item = RadialItem(action: Action(kind))
        editRadialMenu { $0.append(item) }
        if radialItems.contains(item) { selectedItemID = item.id }
    }

    func deleteRadialItem(_ id: RadialItem.ID) {
        editRadialMenu { $0.removeAll { $0.id == id } }
        if !radialItems.contains(where: { $0.id == selectedItemID }) { selectedItemID = nil }
    }

    /// Items are placed clockwise, so this turns one around the ring.
    func moveRadialItem(_ id: RadialItem.ID, to position: Int, key: String? = nil) {
        editRadialMenu(key: key) { items in
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            let item = items.remove(at: index)
            items.insert(item, at: min(max(position, 0), items.count))
        }
    }

    func duplicateZone(_ id: Zone.ID) {
        guard var zone = selectedProfile?.zones.first(where: { $0.id == id }) else { return }
        zone.id = UUID()
        zone.frame.x += 5 / trackpadSize.width
        zone.frame.y += 5 / trackpadSize.height
        zone.frame = zone.frame.clamped
        addZone(zone)
    }

    func deleteZone(_ id: Zone.ID) {
        editProfile { $0.removeZone(id) }
        if selectedZoneID == id { selectedZoneID = nil }
    }

    // MARK: Profiles

    /// New application profiles start as a copy of Global.
    func addProfile(bundleIdentifier: String, name: String) {
        if let existing = configuration.profiles.first(where: {
            $0.bundleIdentifier == bundleIdentifier
        }) {
            selectedProfileID = existing.id
            return
        }
        var profile = configuration.profiles[0].withNewIdentifiers
        profile.name = name
        profile.bundleIdentifier = bundleIdentifier
        profile.isEnabled = true
        profile.radialMenu = nil
        edit { $0.profiles.append(profile) }
        selectedProfileID = profile.id
    }

    func setProfile(_ id: Profile.ID, enabled: Bool) {
        edit { configuration in
            guard let index = configuration.profiles.firstIndex(where: { $0.id == id }) else {
                return
            }
            configuration.profiles[index].isEnabled = enabled
        }
    }

    func deleteProfile(_ id: Profile.ID) {
        edit { $0.profiles.removeAll { $0.id == id && !$0.isGlobal } }
        if selectedProfile == nil { selectedProfileID = configuration.profiles[0].id }
    }

    func exportProfile(_ profile: Profile, to url: URL) {
        do {
            try ConfigurationStore.export(profile).write(to: url, options: .atomic)
        } catch {
            alert = AlertMessage(
                title: String(localized: "The profile could not be exported"),
                text: error.localizedDescription)
        }
    }

    func readProfile(from url: URL) -> Profile? {
        do {
            return try ConfigurationStore.importProfile(Data(contentsOf: url))
        } catch {
            let text =
                switch error {
                case ConfigurationError.newerVersion:
                    String(localized: "It was created with a newer version of Slidewise.")
                case ConfigurationError.notAProfile:
                    String(localized: "The file is not a Slidewise profile.")
                default: error.localizedDescription
                }
            alert = AlertMessage(
                title: String(localized: "The profile could not be imported"), text: text)
            return nil
        }
    }

    func existingProfile(for profile: Profile) -> Profile? {
        configuration.profiles.first { $0.bundleIdentifier == profile.bundleIdentifier }
    }

    func install(_ profile: Profile) {
        edit { configuration in
            if let index = configuration.profiles.firstIndex(where: {
                $0.bundleIdentifier == profile.bundleIdentifier
            }) {
                configuration.profiles[index] = profile
            } else {
                configuration.profiles.append(profile)
            }
        }
        selectedProfileID = profile.id
    }

    // MARK: Saving

    private func configurationChanged() {
        applyConfiguration()
        updateRadialTriggers()
        save()
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { writeConfiguration() }
        }
    }

    private func writeConfiguration() {
        do {
            try store.save(configuration)
        } catch {
            log.error("Saving failed: \(error.localizedDescription, privacy: .public)")
            alert = AlertMessage(
                title: String(localized: "Your changes could not be saved"),
                text: error.localizedDescription)
        }
    }
}

extension Zone {
    /// Whether some of the zone only works with the Accessibility permission.
    var needsAccessibility: Bool { gestures.contains(where: \.needsAccessibility) }
}
