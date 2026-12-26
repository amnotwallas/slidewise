import SlidewiseCore
import SwiftUI

struct EditorView: View {
    @Bindable var model: AppModel
    @State private var showsInspector = true
    @State private var asksForPermission = false
    @State private var palette = PaletteDrag()

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            VStack(spacing: 0) {
                switch model.editorSection {
                case .trackpad:
                    NoticeBar(model: model)
                    VStack(spacing: 14) {
                        TrackpadCanvas(model: model, palette: palette)
                            .frame(maxWidth: 1100, maxHeight: .infinity)
                        if !model.isTesting {
                            ActionPalette(
                                items: PaletteItem.trackpad,
                                hint:
                                    "Drag an action onto the trackpad. Drop it on a zone to add a gesture.",
                                drag: palette, choose: add, ring: model.radialItems,
                                editRing: { model.editorSection = .radialMenu })
                        }
                        CanvasBar(model: model)
                    }
                    .padding(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 24))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .radialMenu:
                    RadialEditorView(model: model, palette: palette)
                    ActionPalette(
                        items: PaletteItem.radialMenu,
                        hint: "Drag an action onto the ring. Drop it on an item to replace it.",
                        drag: palette, choose: addToRing
                    )
                    .disabled(model.usesGlobalRadialMenu)
                    .opacity(model.usesGlobalRadialMenu ? 0.55 : 1)
                    .padding([.horizontal, .bottom], 16)
                }
            }
            .overlay { PaletteDragIcon(drag: palette) }
            .navigationTitle(
                model.profileList.first { $0.id == model.selectedProfileID }?.displayName ?? "")
            .inspector(isPresented: $showsInspector) {
                Group {
                    switch model.editorSection {
                    case .trackpad: InspectorView(model: model)
                    case .radialMenu: RadialItemInspector(model: model)
                    }
                }
                .inspectorColumnWidth(min: 260, ideal: 290, max: 360)
            }
            .toolbar { toolbar }
        }
        .alert(item: $model.alert) {
            Alert(title: Text($0.title), message: Text($0.text))
        }
        .sheet(isPresented: $asksForPermission) {
            PermissionView(model: model) { asksForPermission = false }
        }
        .onAppear { asksForPermission = !model.hasAccessibility }
        .onChange(of: model.hasAccessibility) { _, isAllowed in
            if isAllowed { asksForPermission = false }
        }
    }

    /// Starts with whole millimeters.
    private func add(_ zone: Zone) {
        var zone = zone
        zone.frame = zone.frame.roundedToMillimeters(on: model.trackpadSize)
        model.addZone(zone)
    }

    /// A click on the palette adds the zone in its usual place.
    private func add(_ item: PaletteItem) {
        guard item != .mediaControls else { return model.addMediaControls() }
        guard let action = item.completedAction() else { return }
        var zone: Zone =
            action.isContinuous
            ? .newVerticalSlider : action.isBidirectional ? .newHorizontalSlider : .newButton
        zone.gestures[0].action = action
        if action.isClick { zone.gestures[0].gesture = .click }
        add(zone)
    }

    /// A click on the palette adds the item to the ring, or replaces the
    /// selected one if the ring is full.
    private func addToRing(_ item: PaletteItem) {
        let items = model.radialItems
        let isFull = items.count >= RadialLayout.itemRange.upperBound
        let selected = items.firstIndex { $0.id == model.selectedItemID }
        guard !isFull || selected != nil, let action = item.completedAction() else { return }
        model.place(action, in: isFull ? .replace(selected!) : .insert(items.count))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Section", selection: $model.editorSection) {
                Text("Trackpad").tag(AppModel.EditorSection.trackpad)
                Text("Radial Menu").tag(AppModel.EditorSection.radialMenu)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        ToolbarItemGroup {
            Menu {
                Button("Button", systemImage: "hand.tap") { add(.newButton) }
                Button("Vertical Slider", systemImage: "arrow.up.and.down") {
                    add(.newVerticalSlider)
                }
                Button("Horizontal Slider", systemImage: "arrow.left.and.right") {
                    add(.newHorizontalSlider)
                }
                Divider()
                Button("Media Controls", systemImage: "playpause") { model.addMediaControls() }
            } label: {
                Label("Add Zone", systemImage: "plus")
            }
            .help("Add a virtual button or a slider. You can also draw it on the trackpad.")
            .disabled(model.editorSection != .trackpad)

            Toggle(isOn: $model.isPaused) {
                Label("Pause Gestures", systemImage: "pause")
            }
            .help("Pause or resume every gesture")
        }
        ToolbarItem {
            Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .help("Show or hide the inspector")
        }
    }
}

extension ZoneFrame {
    func roundedToMillimeters(on trackpad: TrackpadSize) -> ZoneFrame {
        ZoneFrame(
            x: (x * trackpad.width).rounded() / trackpad.width,
            y: (y * trackpad.height).rounded() / trackpad.height,
            width: (width * trackpad.width).rounded() / trackpad.width,
            height: (height * trackpad.height).rounded() / trackpad.height)
    }
}

extension Zone {
    /// The kind of control that suits a shape drawn by the user.
    static func drawn(_ frame: ZoneFrame, on trackpad: TrackpadSize) -> Zone {
        let ratio = frame.width * trackpad.width / max(frame.height * trackpad.height, 0.001)
        var zone: Zone =
            ratio >= 2 ? .newHorizontalSlider : ratio <= 0.5 ? .newVerticalSlider : .newButton
        zone.frame = frame
        return zone
    }

    static var newButton: Zone {
        Zone(
            frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), gesture: .doubleTap,
            action: Action(.playPause))
    }
    static var newVerticalSlider: Zone {
        Zone(
            frame: ZoneFrame(x: 0.12, y: 0.2, width: 0.08, height: 0.6), gesture: .slideVertical,
            action: Action(.volume))
    }
    static var newHorizontalSlider: Zone {
        Zone(
            frame: ZoneFrame(x: 0.2, y: 0.12, width: 0.6, height: 0.1), gesture: .slideHorizontal,
            action: Action(.volume))
    }
}

/// Explains why gestures are not working.
private struct NoticeBar: View {
    let model: AppModel

    var body: some View {
        if model.trackpadStatus == .unavailable {
            VStack(spacing: 0) {
                Label(
                    "No compatible trackpad was found. You can still edit your profiles.",
                    systemImage: "exclamationmark.triangle"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()
            }
        }
    }
}

/// Kept apart because contacts change with every movement of a finger.
private struct FingerCount: View {
    let model: AppModel

    var body: some View {
        Text("Fingers: \(model.contacts.count)")
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(.secondary)
    }
}

/// Floating controls of the canvas, and what was recognized while testing.
private struct CanvasBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            if model.isTesting {
                FingerCount(model: model)
                Divider().frame(height: 16)
                HStack(spacing: 6) {
                    if model.lastRecognized != nil {
                        Image(systemName: model.lastRecognizedKind.symbol)
                            .foregroundStyle(model.lastRecognizedKind.color)
                            .symbolEffect(.bounce, value: model.recognitionCount)
                    }
                    Text(
                        model.lastRecognized
                            ?? String(localized: "Touch the trackpad to try a gesture"))
                }
                .frame(minWidth: 220)
            } else {
                Toggle(isOn: $model.preferences.showsGrid) {
                    Label("Show Grid", systemImage: "grid")
                }
                .help("Show or hide the grid")
                Picker("Grid Spacing", selection: $model.preferences.gridSpacing) {
                    ForEach(Preferences.gridSpacings, id: \.self) {
                        Text(verbatim: "\($0.formatted()) mm").tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!model.preferences.showsGrid)
                .help("Distance between the lines of the grid")
                Toggle(isOn: $model.preferences.snapsZones) {
                    Label("Align Automatically", systemImage: "align.horizontal.left")
                }
                .help("Align zones to the grid and to each other. Hold Command to place them freely.")
            }
            Divider().frame(height: 16)
            Button {
                withAnimation(.snappy) { model.isTesting.toggle() }
            } label: {
                Label(
                    model.isTesting ? "Done" : "Test",
                    systemImage: model.isTesting ? "checkmark" : "hand.point.up.left.fill"
                )
                .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .help("Show your fingers and recognized gestures without performing actions")
        }
        .toggleStyle(.button)
        .labelStyle(.iconOnly)
        .lineLimit(1)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 42)
        .background(GlassBackground(cornerRadius: 21))
        .fixedSize()
    }
}
