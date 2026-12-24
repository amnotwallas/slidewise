import PadKeysCore
import SwiftUI

struct EditorView: View {
    @Bindable var model: AppModel
    @State private var showsInspector = true

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            VStack(spacing: 0) {
                NoticeBar(model: model)
                VStack(spacing: 20) {
                    TrackpadCanvas(model: model)
                        .frame(maxWidth: 860, maxHeight: .infinity)
                    CanvasBar(model: model)
                }
                .padding(EdgeInsets(top: 20, leading: 28, bottom: 20, trailing: 28))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(.snappy, value: model.hasAccessibility)
            .navigationTitle(model.selectedProfile?.displayName ?? "")
            .inspector(isPresented: $showsInspector) {
                InspectorView(model: model)
                    .inspectorColumnWidth(min: 260, ideal: 290, max: 360)
            }
            .toolbar { toolbar }
        }
        .alert(item: $model.alert) {
            Alert(title: Text($0.title), message: Text($0.text))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Menu {
                Button("Button", systemImage: "hand.tap") { model.addZone(.newButton) }
                Button("Vertical Slider", systemImage: "arrow.up.and.down") {
                    model.addZone(.newVerticalSlider)
                }
                Button("Horizontal Slider", systemImage: "arrow.left.and.right") {
                    model.addZone(.newHorizontalSlider)
                }
            } label: {
                Label("Add Zone", systemImage: "plus")
            }
            .help("Add a virtual button or a slider")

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

extension Zone {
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

/// Explains why gestures may not be working, and how to fix it.
private struct NoticeBar: View {
    let model: AppModel

    var body: some View {
        if model.trackpadStatus == .unavailable {
            notice("No compatible trackpad was found. You can still edit your profiles.")
        } else if !model.hasAccessibility {
            notice("Shortcuts, clicks and windows need the Accessibility permission.") {
                Button("Allow…") { model.requestAccessibility() }
            }
        }
    }

    private func notice(
        _ text: LocalizedStringKey, @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Label(text, systemImage: "exclamationmark.triangle")
                Spacer()
                action()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
    }
}

/// Floating controls of the canvas, and what was recognized while testing.
private struct CanvasBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            if model.isTesting {
                Text("Fingers: \(model.contacts.count)")
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.secondary)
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
                .help("Show or hide a grid of 5 millimeters")
                Toggle(isOn: $model.preferences.snapsZones) {
                    Label("Align Automatically", systemImage: "align.horizontal.left")
                }
                .help("Align zones while dragging. Hold Command to place them freely.")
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
