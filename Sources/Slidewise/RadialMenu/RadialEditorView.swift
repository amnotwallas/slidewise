import AppKit
import SlidewiseCore
import SwiftUI

/// The radial menu of the selected profile: how to open it and what it offers.
struct RadialEditorView: View {
    let model: AppModel
    var palette = PaletteDrag()
    var choose: (PaletteItem) -> Void = { _ in }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if model.selectedProfile?.isGlobal == false {
                    Toggle(
                        "Use the menu of the Global profile",
                        isOn: Binding(
                            get: { model.usesGlobalRadialMenu },
                            set: { model.usesGlobalRadialMenu = $0 })
                    )
                    .toggleStyle(.switch)
                }
                RingCard(model: model, palette: palette)
                RingTray(drag: palette, choose: choose)
                    .disabled(model.usesGlobalRadialMenu)
                    .opacity(model.usesGlobalRadialMenu ? 0.55 : 1)
                TriggerCard(model: model)
            }
            .frame(maxWidth: 620)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.1))
            }
    }
}

/// The mouse button and the shortcut, which are the same for every profile.
private struct TriggerCard: View {
    @Bindable var model: AppModel

    var body: some View {
        Card {
            Text("Open With").font(.headline)
            LabeledContent("Mouse button") {
                MouseButtonRecorder(button: $model.preferences.radialMouseButton) {
                    model.isRecordingTrigger = $0
                }
            }
            if model.preferences.radialMouseButton != nil {
                if model.hasAccessibility {
                    note("Applications stop receiving this button. If you need it there, use the shortcut.")
                } else {
                    HStack {
                        note("The button needs the Accessibility permission. The shortcut works without it.")
                        Button("Allow…") { model.requestAccessibility() }
                    }
                }
            }
            LabeledContent("Keyboard shortcut") {
                HStack {
                    ShortcutRecorder(shortcut: shortcut) { model.isRecordingTrigger = $0 }
                    if model.preferences.radialShortcut != nil {
                        Button("Remove Shortcut", systemImage: "xmark.circle.fill") {
                            model.preferences.radialShortcut = nil
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
            }
            if model.isRadialShortcutTaken {
                note("Another application is using this shortcut.")
            }
            note("A gesture can also open it: choose Radial Menu as its action.")
        }
    }

    /// A plain key would stop being typed everywhere.
    private var shortcut: Binding<Shortcut?> {
        Binding(
            get: { model.preferences.radialShortcut },
            set: { value in
                if value?.isSafeGlobally ?? true {
                    model.preferences.radialShortcut = value
                } else {
                    model.alert = AppModel.AlertMessage(
                        title: String(localized: "That shortcut cannot be used"),
                        text: String(
                            localized:
                                "Include Command, Control or Option, or use a function key.")
                    )
                }
            })
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension Shortcut {
    /// Whether it can be taken from every application without breaking typing.
    var isSafeGlobally: Bool {
        !modifiers.intersection([.command, .control, .option]).isEmpty
            || KeyNames.functionKeys.contains(Int(keyCode))
    }
}

/// A button that records the next button of the mouse.
private struct MouseButtonRecorder: View {
    @Binding var button: Int?
    let onRecording: (Bool) -> Void
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Button {
                monitor == nil ? start() : stop()
            } label: {
                if monitor != nil {
                    Text("Press a mouse button here…")
                } else if let button {
                    // Buttons are numbered from 1 everywhere but in the events.
                    Text("Button \(button + 1)")
                } else {
                    Text("Record…")
                }
            }
            .help("Use the middle or a side button. Click again to cancel.")
            if button != nil, monitor == nil {
                Button("Remove Button", systemImage: "xmark.circle.fill") { button = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        onRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            if Preferences.mouseButtons.contains(event.buttonNumber) { button = event.buttonNumber }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            onRecording(false)
        }
        monitor = nil
    }
}

/// The ring as it will appear. Items are dragged around it to reorder them.
private struct RingCard: View {
    let model: AppModel
    let palette: PaletteDrag

    var body: some View {
        let items = model.radialItems
        let isInherited = model.usesGlobalRadialMenu
        Card {
            Ring(model: model, palette: palette)
                .frame(maxWidth: .infinity)
                .disabled(isInherited)
                .opacity(isInherited ? 0.55 : 1)

            HStack {
                Label("Drag to reorder", systemImage: "circle.grid.cross")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count) of \(RadialLayout.itemRange.upperBound)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Add Item", systemImage: "plus") { model.addRadialItem() }
                    .disabled(isInherited || items.count >= RadialLayout.itemRange.upperBound)
                Button("Show Menu", systemImage: "circle.dotted.circle") {
                    model.showRadialMenu(items)
                }
                .help("Open this menu at the pointer. Escape closes it.")
            }
        }
    }

}

/// The buttons of the ring. While an action is dragged over it, it shows the
/// ring as it would be left.
private struct Ring: View {
    let model: AppModel
    let palette: PaletteDrag
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private static let side = 300.0
    private static let radius = 104.0
    private static let coordinates = "ring"
    /// Identifies the button that is only shown while dragging.
    private static let ghost = UUID()

    var body: some View {
        GeometryReader { geometry in
            let frame = geometry.frame(in: .global)
            let (items, target) = preview(in: frame)
            ZStack {
                Circle()
                    .fill(Color(white: 0.55))
                    .frame(width: 11, height: 11)
                    .accessibilityHidden(true)
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    bubble(item, at: index, of: items.count, isTarget: item.id == target)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .coordinateSpace(name: Self.coordinates)
            .animation(reducesMotion ? nil : .snappy(duration: 0.25), value: items.map(\.id))
            .onChange(of: palette.releases) { drop(in: frame) }
        }
        .frame(width: Self.side, height: Self.side)
    }

    private func placement(at location: CGPoint, in frame: CGRect) -> RadialPlacement? {
        guard !model.usesGlobalRadialMenu else { return nil }
        return RadialPlacement.drop(
            x: location.x - frame.midX, y: frame.midY - location.y,
            count: model.radialItems.count, radius: Self.radius, itemRadius: 32)
    }

    /// The items to show, and the one that is about to change.
    private func preview(in frame: CGRect) -> ([RadialItem], RadialItem.ID?) {
        var items = model.radialItems
        guard case .action(let kind) = palette.item,
            let placement = placement(at: palette.location, in: frame)
        else { return (items, nil) }
        switch placement {
        case .replace(let index):
            items[index] = RadialItem(id: items[index].id, action: Action(kind))
            return (items, items[index].id)
        case .insert(let index):
            items.insert(RadialItem(id: Self.ghost, action: Action(kind)), at: index)
            return (items, Self.ghost)
        }
    }

    private func drop(in frame: CGRect) {
        guard let released = palette.released,
            let placement = placement(at: released.location, in: frame)
        else { return }
        released.item.whenDropped { model.place($0, in: placement) }
    }

    private func bubble(
        _ item: RadialItem, at index: Int, of count: Int, isTarget: Bool
    ) -> some View {
        let offset = RadialLayout.position(of: index, count: count, radius: Self.radius)
        let isSelected = palette.item == nil ? model.selectedItemID == item.id : isTarget
        return RadialBubble(item: item, isSelected: isSelected)
            .opacity(item.id == Self.ghost ? 0.7 : 1)
            .offset(x: offset.x, y: -offset.y)
            .onTapGesture { model.selectedItemID = item.id }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.coordinates))
                    .onChanged { value in
                        model.selectedItemID = item.id
                        let slot = RadialLayout.item(
                            atX: value.location.x - Self.side / 2,
                            y: Self.side / 2 - value.location.y, count: count, inner: 30,
                            outer: Self.side)
                        if let slot { model.moveRadialItem(item.id, to: slot, key: "reorder") }
                    }
            )
            .help(item.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.selectedItemID = item.id }
    }
}

private struct RadialBubble: View {
    let item: RadialItem
    let isSelected: Bool

    var body: some View {
        RadialItemIcon(item: item, size: 24)
            .frame(width: 60, height: 60)
            .background(GlassBackground(cornerRadius: 30))
            .overlay {
                Circle().strokeBorder(
                    isSelected ? item.action.kind.color : .primary.opacity(0.12),
                    lineWidth: isSelected ? 3 : 1)
            }
            .shadow(color: .black.opacity(0.12), radius: 7, y: 3)
            .scaleEffect(isSelected ? 1.1 : 1)
            .contentShape(Circle())
    }
}

/// The application's icon, or a white symbol on the dark buttons.
private struct RadialItemIcon: View {
    let item: RadialItem
    let size: CGFloat

    var body: some View {
        if let icon = item.applicationIcon {
            Image(nsImage: icon).resizable().frame(width: size * 1.6, height: size * 1.6)
        } else {
            Image(systemName: item.symbolName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.primary)
        }
    }
}

struct RadialItemInspector: View {
    let model: AppModel

    var body: some View {
        if let item = model.radialItems.first(where: { $0.id == model.selectedItemID }),
            !model.usesGlobalRadialMenu
        {
            ItemForm(model: model, item: item).id(item.id)
        } else {
            Form {
                Section("Radial Menu") {
                    Text("A ring of shortcuts that opens around the pointer.")
                    Text("Select an item to edit it.")
                }
                .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
        }
    }
}

private struct ItemForm: View {
    let model: AppModel
    let item: RadialItem
    @State private var choosesIcon = false

    private func value<Value>(
        _ path: WritableKeyPath<RadialItem, Value>, key: String? = nil
    ) -> Binding<Value> {
        Binding(
            get: { item[keyPath: path] },
            set: { value in model.updateRadialItem(item.id, key: key) { $0[keyPath: path] = value } })
    }

    var body: some View {
        let count = model.radialItems.count
        let index = model.radialItems.firstIndex { $0.id == item.id } ?? 0
        Form {
            Section("Item") {
                ActionEditor(title: "Action", action: value(\.action), kinds: Action.radialKinds)
                TextField("Name", text: value(\.name, key: "name"), prompt: Text(item.action.title))
                LabeledContent("Icon") {
                    Button {
                        choosesIcon = true
                    } label: {
                        Image(systemName: item.applicationIcon == nil ? item.symbolName : "app")
                            .frame(width: 22)
                    }
                    .accessibilityLabel("Icon")
                    .popover(isPresented: $choosesIcon) { icons }
                }
            }
            if !model.hasAccessibility, item.action.needsAccessibility {
                Section {
                    LabeledContent {
                        Button("Allow…") { model.requestAccessibility() }
                    } label: {
                        Text("Needs the Accessibility permission").font(.callout)
                    }
                }
            }
            Section("Order") {
                HStack {
                    Button("Move Counterclockwise", systemImage: "arrow.counterclockwise") {
                        model.moveRadialItem(item.id, to: (index + count - 1) % count)
                    }
                    Button("Move Clockwise", systemImage: "arrow.clockwise") {
                        model.moveRadialItem(item.id, to: (index + 1) % count)
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { model.deleteRadialItem(item.id) }
                        .disabled(count <= RadialLayout.itemRange.lowerBound)
                }
                .labelStyle(.iconOnly)
            }
        }
        .formStyle(.grouped)
    }

    private var icons: some View {
        VStack(spacing: 10) {
            Button("Automatic") { choose(nil) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30)), count: 6), spacing: 8) {
                ForEach(RadialItem.symbols, id: \.self) { symbol in
                    Button {
                        choose(symbol)
                    } label: {
                        Image(systemName: symbol).frame(width: 28, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(verbatim: symbol))
                }
            }
        }
        .padding(12)
    }

    private func choose(_ symbol: String?) {
        model.updateRadialItem(item.id) { $0.symbol = symbol }
        choosesIcon = false
    }
}
