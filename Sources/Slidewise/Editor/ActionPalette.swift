import SlidewiseCore
import SwiftUI

/// Something that can be dragged onto the trackpad or the radial menu.
enum PaletteItem: Hashable {
    case action(Action.Kind)
    /// The set of gestures for music, in one zone.
    case mediaControls

    static let trackpad: [PaletteItem] =
        [.mediaControls]
        + [
            Action.Kind.volume, .brightness, .switchTab, .playPause, .previousTrack, .nextTrack,
            .mute, .copy, .paste, .shortcut, .openApplication, .windowLeftHalf, .windowRightHalf,
            .windowMaximize, .windowCenter, .leftClick, .rightClick,
        ].map(PaletteItem.action)

    static let radialMenu: [PaletteItem] = [
        Action.Kind.playPause, .previousTrack, .nextTrack, .mute, .volumeDown, .volumeUp,
        .brightnessDown, .brightnessUp, .copy, .paste, .shortcut, .openApplication,
        .windowLeftHalf, .windowRightHalf, .windowMaximize, .windowCenter, .leftClick, .rightClick,
    ].map(PaletteItem.action)

    var title: String {
        switch self {
        case .action(let kind): kind.title
        case .mediaControls: String(localized: "Media Controls")
        }
    }

    var symbol: String {
        switch self {
        case .action(let kind): kind.symbol
        case .mediaControls: "music.note.list"
        }
    }

    var color: Color {
        switch self {
        case .action(let kind): kind.color
        case .mediaControls: .pink
        }
    }

    /// The action, after asking for what it lacks. Nil if the user cancels.
    @MainActor func completedAction() -> Action? {
        guard case .action(let kind) = self else { return nil }
        var action = Action(kind)
        if kind == .openApplication {
            guard let application = ApplicationPanel.choose() else { return nil }
            action.application = application
        }
        return action
    }

    /// Runs `body` with the action once a drag has ended.
    @MainActor func whenDropped(_ body: @escaping @MainActor (Action) -> Void) {
        guard case .action(let kind) = self else { return }
        guard kind == .openApplication else { return body(Action(kind)) }
        // The panel to choose it waits for the drag to be over.
        Task {
            if let action = completedAction() { body(action) }
        }
    }
}

/// The item being dragged from the palette. Kept apart from the model so that
/// only the views that follow the pointer are updated.
@MainActor @Observable
final class PaletteDrag {
    private(set) var item: PaletteItem?
    /// In the coordinates of the window.
    private(set) var location = CGPoint.zero
    /// Grows with every release, so that whatever is under it can take the item.
    private(set) var releases = 0
    private(set) var released: (item: PaletteItem, location: CGPoint)?

    func move(_ item: PaletteItem, to location: CGPoint) {
        if self.item != item { self.item = item }
        self.location = location
    }

    func end() {
        guard let item else { return }
        released = (item, location)
        self.item = nil
        releases += 1
    }

    func cancel() { item = nil }
}

/// Actions to drag, or to click to add them without dragging.
struct ActionPalette: View {
    let items: [PaletteItem]
    let hint: LocalizedStringKey
    let drag: PaletteDrag
    let choose: (PaletteItem) -> Void
    /// The ring of the radial menu, offered apart from the single actions.
    var ring: [RadialItem]? = nil
    var editRing: () -> Void = {}
    @State private var hovered: PaletteItem?

    var body: some View {
        HStack(spacing: 14) {
            actions
            if let ring {
                Divider()
                ringComponent(ring)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: 760)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.primary.opacity(0.1))
        }
    }

    private func ringComponent(_ ring: [RadialItem]) -> some View {
        let item = PaletteItem.action(.radialMenu)
        return VStack(spacing: 5) {
            PaletteHandle(item: item, drag: drag, choose: choose) {
                VStack(spacing: 4) {
                    MiniRing(items: ring, size: 56)
                    Text(verbatim: item.title).font(.callout.weight(.semibold))
                }
            }
            Button("Customize", systemImage: "pencil", action: editRing)
                .controlSize(.small)
                .help("Edit Radial Menu")
        }
        .frame(minWidth: 92)
    }

    private var actions: some View {
        VStack(spacing: 8) {
            // The name of the icon under the pointer, or else how to use them.
            Group {
                if let hovered { Text(verbatim: hovered.title) } else { Text(hint) }
            }
            .font(.callout)
            .foregroundStyle(hovered == nil ? .secondary : .primary)
            .lineLimit(1)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 30, maximum: 34), spacing: 6)]) {
                ForEach(items, id: \.self) { item in
                    PaletteHandle(item: item, drag: drag, choose: choose) {
                        PaletteTile(item: item, size: 30)
                    }
                        .onHover { isHovered in
                            if isHovered {
                                hovered = item
                            } else if hovered == item {
                                hovered = nil
                            }
                        }
                }
            }
        }
    }
}

/// Drags its item, or chooses it on a click.
private struct PaletteHandle<Content: View>: View {
    let item: PaletteItem
    let drag: PaletteDrag
    let choose: (PaletteItem) -> Void
    @ViewBuilder var content: Content
    /// Returns to false also when the system cancels the gesture.
    @GestureState private var isDragging = false

    var body: some View {
        content
            .opacity(drag.item == item ? 0.35 : 1)
            .contentShape(Rectangle())
            .onTapGesture { choose(item) }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($isDragging) { _, state, _ in state = true }
                    .onChanged { drag.move(item, to: $0.location) }
                    .onEnded { _ in drag.end() }
            )
            .onChange(of: isDragging) { if !isDragging { drag.cancel() } }
            .help(item.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { choose(item) }
    }
}

private struct PaletteTile: View {
    let item: PaletteItem
    let size: CGFloat

    var body: some View {
        Image(systemName: item.symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(item.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24))
    }
}

/// The radial menu in small: its buttons around the center.
struct MiniRing: View {
    let items: [RadialItem]
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().strokeBorder(Action.Kind.radialMenu.color, lineWidth: max(size / 28, 1))
            Circle().fill(Color(white: 0.55)).frame(width: size * 0.09, height: size * 0.09)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let offset = RadialLayout.position(
                    of: index, count: items.count, radius: size * 0.32)
                Group {
                    if let icon = item.applicationIcon {
                        Image(nsImage: icon).resizable().scaledToFit()
                    } else {
                        Image(systemName: item.symbolName)
                            .resizable().scaledToFit()
                            .foregroundStyle(.primary)
                            .padding(size * 0.02)
                    }
                }
                .frame(width: size * 0.17, height: size * 0.17)
                .offset(x: offset.x, y: -offset.y)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The icon that travels with the pointer.
struct PaletteDragIcon: View {
    let drag: PaletteDrag

    var body: some View {
        GeometryReader { geometry in
            if let item = drag.item {
                let origin = geometry.frame(in: .global).origin
                PaletteTile(item: item, size: 34)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    // Beside the pointer, so that it does not hide where it lands.
                    .position(
                        x: drag.location.x - origin.x + 30, y: drag.location.y - origin.y - 34)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Lies over the trackpad. Shows what a dragged item would do and does it.
struct CanvasDropTarget: View {
    let model: AppModel
    let drag: PaletteDrag
    /// Aligns the frame of a new zone as when it is moved.
    let align: (ZoneFrame, CGSize) -> ZoneFrame

    private enum Plan {
        case placement(Placement)
        case mediaControls(ZoneFrame)
    }

    var body: some View {
        GeometryReader { geometry in
            let frame = geometry.frame(in: .global)
            ZStack(alignment: .topLeading) {
                if let item = drag.item, let plan = plan(item, at: drag.location, in: frame) {
                    preview(plan, item: item, in: geometry.size)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .onChange(of: drag.releases) {
                if let released = drag.released,
                    let plan = plan(released.item, at: released.location, in: frame)
                {
                    perform(plan, item: released.item)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func plan(_ item: PaletteItem, at location: CGPoint, in frame: CGRect) -> Plan? {
        guard frame.contains(location), var profile = model.selectedProfile else { return nil }
        switch item {
        case .mediaControls:
            let id = profile.addMediaControls(named: item.title)
            guard let zone = profile.zones.first(where: { $0.id == id }) else { return nil }
            return .mediaControls(zone.frame)
        case .action(let kind):
            var placement = Placement.drop(
                Action(kind), x: (location.x - frame.minX) / frame.width,
                y: (location.y - frame.minY) / frame.height, zones: profile.zones,
                trackpad: model.trackpadSize)
            if case .newZone(var zone) = placement {
                zone.frame = align(zone.frame, frame.size)
                placement = .newZone(zone)
            }
            return .placement(placement)
        }
    }

    private func perform(_ plan: Plan, item: PaletteItem) {
        switch plan {
        case .mediaControls: model.addMediaControls()
        case .placement(let placement):
            item.whenDropped { model.place(placement.with($0)) }
        }
    }

    @ViewBuilder
    private func preview(_ plan: Plan, item: PaletteItem, in size: CGSize) -> some View {
        switch plan {
        case .mediaControls(let frame):
            ghost(frame, color: item.color, in: size)
            label(item.title, symbol: item.symbol, color: item.color, over: frame, in: size)
        case .placement(.newZone(let zone)):
            ghost(zone.frame, color: item.color, in: size)
            let gesture = zone.gestures[0].gesture
            label(
                gesture.title, symbol: gesture.symbol, color: item.color, over: zone.frame,
                in: size)
        case .placement(.addGesture(let gesture, let id)):
            existing(id, in: size) { frame in
                ghost(frame, color: item.color, in: size)
                label(
                    "+ " + gesture.gesture.title, symbol: gesture.gesture.symbol,
                    color: item.color, over: frame, in: size)
            }
        case .placement(.replaceAction(_, let id, _)):
            existing(id, in: size) { frame in
                ghost(frame, color: item.color, in: size)
                label(
                    item.title, symbol: "arrow.triangle.2.circlepath", color: item.color,
                    over: frame, in: size)
            }
        case .placement(.full(let id)):
            existing(id, in: size) { frame in
                ghost(frame, color: .gray, in: size)
                label(item.title, symbol: "nosign", color: .gray, over: frame, in: size)
            }
        }
    }

    @ViewBuilder
    private func existing(
        _ id: Zone.ID, in size: CGSize, @ViewBuilder content: (ZoneFrame) -> some View
    ) -> some View {
        if let zone = model.selectedProfile?.zones.first(where: { $0.id == id }) {
            content(zone.frame)
        }
    }

    private func ghost(_ frame: ZoneFrame, color: Color, in size: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(color.opacity(0.2))
            .strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
            .frame(width: frame.width * size.width, height: frame.height * size.height)
            .offset(x: frame.x * size.width, y: frame.y * size.height)
    }

    private func label(
        _ text: String, symbol: String, color: Color, over frame: ZoneFrame, in size: CGSize
    ) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color, in: Capsule())
            .fixedSize()
            .position(
                x: min(max((frame.x + frame.width / 2) * size.width, 70), size.width - 70),
                y: (frame.y + frame.height / 2) * size.height)
    }
}

extension Placement {
    /// The same place for the action once it is complete.
    func with(_ action: Action) -> Placement {
        switch self {
        case .newZone(var zone):
            zone.gestures[0].action = action
            return .newZone(zone)
        case .addGesture(var gesture, let zone):
            gesture.action = action
            return .addGesture(gesture, to: zone)
        case .replaceAction(let gesture, let zone, _):
            return .replaceAction(gesture, in: zone, with: action)
        case .full: return self
        }
    }
}
