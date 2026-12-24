import SlidewiseCore
import SwiftUI

struct InspectorView: View {
    let model: AppModel

    var body: some View {
        if let zone = model.selectedZone {
            ZoneInspector(model: model, zone: zone.withoutFrame).id(zone.id)
        } else {
            ProfileInspector(model: model)
        }
    }
}

private struct ProfileInspector: View {
    let model: AppModel

    var body: some View {
        if let profile = model.selectedProfile {
            Form {
                Section("Profile") {
                    LabeledContent("Name", value: profile.displayName)
                    Toggle(
                        "Enabled",
                        isOn: Binding(
                            get: { profile.isEnabled },
                            set: { model.setProfile(profile.id, enabled: $0) }))
                }
                Section {
                    if profile.isGlobal {
                        Text("Used in every application that has no profile of its own.")
                    } else {
                        Text("Replaces the Global profile while \(profile.displayName) is active.")
                    }
                    Text("Select a zone to edit it.")
                }
                .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
        }
    }
}

extension Zone {
    /// All that changes during a drag is the frame. Without it, the form is
    /// laid out again only when something else changes.
    fileprivate var withoutFrame: Zone {
        var zone = self
        zone.frame = ZoneFrame(x: 0, y: 0, width: 0, height: 0)
        return zone
    }
}

private struct ZoneInspector: View {
    let model: AppModel
    /// Its frame is empty. `LengthField` reads the real one.
    let zone: Zone

    private func bind<Value>(
        _ path: WritableKeyPath<Zone, Value>, key: String? = nil
    ) -> Binding<Value> {
        Binding(
            get: { zone[keyPath: path] },
            set: { value in model.updateZone(zone.id, key: key) { $0[keyPath: path] = value } })
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    ActionTile(kind: zone.action.kind, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(zone.displayName).font(.headline)
                        Text(zone.gesture.title).font(.callout).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .animation(.snappy, value: zone.action.kind)
            }
            if model.isBlocked(zone) {
                Section {
                    LabeledContent {
                        Button("Allow…") { model.requestAccessibility() }
                    } label: {
                        Label {
                            Text("This zone will not work without the Accessibility permission.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .symbolRenderingMode(.multicolor)
                        }
                        .font(.callout)
                    }
                }
            }
            ZoneWarnings(model: model, id: zone.id)
            Section("Position and Size") {
                LengthField(
                    model: model, title: "Left", path: \.x, total: model.trackpadSize.width)
                LengthField(
                    model: model, title: "Top", path: \.y, total: model.trackpadSize.height)
                LengthField(
                    model: model, title: "Width", path: \.width, total: model.trackpadSize.width)
                LengthField(
                    model: model, title: "Height", path: \.height, total: model.trackpadSize.height)
                alignment
            }
            Section("Zone") {
                TextField("Name", text: bind(\.name, key: "name"), prompt: Text(zone.action.title))
                Toggle("Enabled", isOn: bind(\.isEnabled))
            }
            gestureSection
            actionSection
            Section {
                HStack {
                    Button("Duplicate") { model.duplicateZone(zone.id) }
                    Spacer()
                    Button("Delete", role: .destructive) { model.deleteZone(zone.id) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var gestureSection: some View {
        Section("Gesture") {
            Picker("Gesture", selection: gesture) {
                ForEach(Gesture.allCases, id: \.self) {
                    Label($0.title, systemImage: $0.symbol).tag($0)
                }
            }
            Picker("Fingers", selection: bind(\.fingers)) {
                ForEach(Zone.fingerRange, id: \.self) { Text($0.formatted()).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent("Modifiers") {
                HStack(spacing: 4) {
                    ForEach(Modifiers.all, id: \.name) { modifier in
                        Toggle(modifier.symbol, isOn: contains(modifier.value))
                            .toggleStyle(.button)
                            .accessibilityLabel(modifier.value.title)
                            .help(modifier.value.title)
                    }
                }
            }
            if zone.gesture.moves {
                LabeledContent {
                    Slider(
                        value: Binding(
                            get: { log2(zone.sensitivity) },
                            set: { value in
                                model.updateZone(zone.id, key: "sensitivity") {
                                    $0.sensitivity = exp2(value)
                                }
                            }), in: -2...2
                    ) {
                        Text("Sensitivity")
                    }
                    .labelsHidden()
                    .accessibilityValue(sensitivity)
                } label: {
                    Text("Sensitivity")
                    Text(sensitivity).monospacedDigit()
                }
            }
        }
    }

    private var sensitivity: String {
        zone.sensitivity.formatted(.percent.precision(.fractionLength(0)))
    }

    /// Changing the gesture may leave the action without meaning.
    private var gesture: Binding<SlidewiseCore.Gesture> {
        Binding(
            get: { zone.gesture },
            set: { value in
                model.updateZone(zone.id) {
                    $0.gesture = value
                    if !Action.kinds(for: value).contains($0.action.kind) { $0.action = .none }
                }
            })
    }

    private func contains(_ modifier: Modifiers) -> Binding<Bool> {
        Binding(
            get: { zone.modifiers.contains(modifier) },
            set: { isOn in
                model.updateZone(zone.id) {
                    if isOn { $0.modifiers.insert(modifier) } else { $0.modifiers.remove(modifier) }
                }
            })
    }

    private var actionSection: some View {
        Section("Action") {
            if zone.usesReverseAction {
                let isVertical = zone.gesture == .slideVertical
                ActionEditor(
                    title: isVertical ? "Up" : "Right", action: bind(\.action),
                    kinds: Action.kinds(for: zone.gesture))
                ActionEditor(
                    title: isVertical ? "Down" : "Left", action: bind(\.reverseAction),
                    kinds: Action.kinds(for: .tap))
            } else {
                ActionEditor(
                    title: "Action", action: bind(\.action),
                    kinds: Action.kinds(for: zone.gesture))
            }
            Toggle("Haptic feedback", isOn: bind(\.hapticFeedback))
        }
    }

    private var alignment: some View {
        LabeledContent("Align") {
            HStack(spacing: 2) {
                alignButton("Align Left", "align.horizontal.left") { $0.x = 0 }
                alignButton("Center Horizontally", "align.horizontal.center") {
                    $0.x = (1 - $0.width) / 2
                }
                alignButton("Align Right", "align.horizontal.right") { $0.x = 1 - $0.width }
                Divider().frame(height: 14).padding(.horizontal, 3)
                alignButton("Align Top", "align.vertical.top") { $0.y = 0 }
                alignButton("Center Vertically", "align.vertical.center") {
                    $0.y = (1 - $0.height) / 2
                }
                alignButton("Align Bottom", "align.vertical.bottom") { $0.y = 1 - $0.height }
            }
            .buttonStyle(.borderless)
        }
    }

    private func alignButton(
        _ title: LocalizedStringKey, _ symbol: String, _ change: @escaping (inout ZoneFrame) -> Void
    ) -> some View {
        Button(title, systemImage: symbol) { withAnimation(.snappy) { setFrame(change) } }
            .labelStyle(.iconOnly)
            .frame(width: 22)
            .help(title)
    }

    private func setFrame(_ change: (inout ZoneFrame) -> Void) {
        model.updateZone(zone.id, key: "frame") {
            change(&$0.frame)
            $0.frame = $0.frame.clamped
        }
    }
}

private struct ZoneWarnings: View {
    let model: AppModel
    let id: Zone.ID

    var body: some View {
        let issues = model.issues.filter { $0.involves(id) }
        if !issues.isEmpty {
            Section("Warnings") {
                ForEach(issues, id: \.self) { issue in
                    Label {
                        Text(issue.message(for: id, in: model.selectedProfile?.zones ?? []))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                    }
                    .font(.callout)
                }
            }
        }
    }
}

/// A distance on the real trackpad. The stepper goes to whole millimeters.
private struct LengthField: View {
    let model: AppModel
    let title: LocalizedStringKey
    let path: WritableKeyPath<ZoneFrame, Double>
    let total: Double

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                // An overlay cannot change the layout, so a new number does not
                // make the whole form measure itself again.
                Text(verbatim: "0").hidden().frame(width: 56)
                    .overlay { LengthText(title: title, value: value) }
                Text(verbatim: "mm").foregroundStyle(.secondary)
                Stepper(title) {
                    value.wrappedValue = (value.wrappedValue + 0.01).rounded(.down) + 1
                } onDecrement: {
                    value.wrappedValue = max((value.wrappedValue - 0.01).rounded(.up) - 1, 0)
                }
                .labelsHidden()
            }
        }
    }

    private var value: Binding<Double> {
        Binding(
            get: { ((model.selectedZone?.frame[keyPath: path] ?? 0) * total * 10).rounded() / 10 },
            set: { value in
                guard let id = model.selectedZoneID else { return }
                model.updateZone(id, key: "frame") {
                    $0.frame[keyPath: path] = value / total
                    // Growing stops at the edge instead of moving the zone.
                    $0.frame.width = min($0.frame.width, path == \.width ? 1 - $0.frame.x : 1)
                    $0.frame.height = min($0.frame.height, path == \.height ? 1 - $0.frame.y : 1)
                    $0.frame = $0.frame.clamped
                }
            })
    }
}

/// Kept apart so that only it is updated when the number changes.
private struct LengthText: View {
    let title: LocalizedStringKey
    @Binding var value: Double

    var body: some View {
        TextField(title, value: $value, format: .number.precision(.fractionLength(0...1)))
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
    }
}

extension Modifiers {
    var title: String {
        switch self {
        case .control: String(localized: "Control")
        case .option: String(localized: "Option")
        case .shift: String(localized: "Shift")
        default: String(localized: "Command")
        }
    }
}

/// Picks an action and, when it needs one, its shortcut or application.
private struct ActionEditor: View {
    let title: LocalizedStringKey
    @Binding var action: Action
    let kinds: [Action.Kind]

    var body: some View {
        Picker(title, selection: kind) {
            Text(Action.Kind.none.title).tag(Action.Kind.none)
            ForEach(Action.Kind.groups, id: \.title) { group in
                let available = group.kinds.filter(kinds.contains)
                if !available.isEmpty {
                    Section(group.title) {
                        ForEach(available, id: \.self) {
                            Label($0.title, systemImage: $0.symbol).tag($0)
                        }
                    }
                }
            }
        }
        switch action.kind {
        case .shortcut:
            LabeledContent("Shortcut") {
                ShortcutRecorder(shortcut: $action.shortcut)
            }
        case .openApplication:
            LabeledContent("Application") {
                Button(
                    action.application.map(InstalledApplication.name)
                        ?? String(localized: "Choose…")
                ) {
                    if let identifier = ApplicationPanel.choose() {
                        action.application = identifier
                    }
                }
            }
        default: EmptyView()
        }
    }

    private var kind: Binding<Action.Kind> {
        Binding(get: { action.kind }, set: { action = Action($0) })
    }
}

/// A button that records the next key combination.
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var monitor: Any?

    var body: some View {
        Button {
            monitor == nil ? start() : stop()
        } label: {
            if monitor != nil {
                Text("Type a shortcut…")
            } else if let shortcut {
                Text(shortcut.title)
            } else {
                Text("Record…")
            }
        }
        .help("Press Escape to cancel")
        .onDisappear(perform: stop)
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = Modifiers(CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)))
            if event.keyCode != 53 || !modifiers.isEmpty {
                shortcut = Shortcut(keyCode: event.keyCode, modifiers: modifiers)
            }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
