import SlidewiseCore
import SwiftUI

/// Something that can be dragged onto the trackpad or the radial menu.
enum PaletteItem: Hashable {
    /// A zone to add, whose action is chosen afterwards.
    case button, verticalSlider, horizontalSlider
    /// The set of gestures for music, in one zone.
    case mediaControls
    case action(Action.Kind)

    static let trackpad: [PaletteItem] = [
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
        case .button: String(localized: "Button")
        case .verticalSlider: String(localized: "Vertical Slider")
        case .horizontalSlider: String(localized: "Horizontal Slider")
        case .mediaControls: String(localized: "Media Controls")
        case .action(let kind): kind.title
        }
    }

    var symbol: String {
        switch self {
        case .button: "hand.tap"
        case .verticalSlider: "arrow.up.and.down"
        case .horizontalSlider: "arrow.left.and.right"
        case .mediaControls: "playpause"
        case .action(let kind): kind.symbol
        }
    }

    var color: Color {
        switch self {
        case .button, .verticalSlider, .horizontalSlider: .accentColor
        case .mediaControls: .pink
        case .action(let kind): kind.color
        }
    }

    /// A new zone of this shape.
    var shape: Zone? {
        switch self {
        case .button: .newButton
        case .verticalSlider: .newVerticalSlider
        case .horizontalSlider: .newHorizontalSlider
        case .mediaControls, .action: nil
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

/// What can be dragged onto the trackpad: the shapes of a zone, or actions.
/// A click adds them without dragging.
struct TrackpadTray: View {
    let ring: [RadialItem]
    let drag: PaletteDrag
    let choose: (PaletteItem) -> Void
    let editRing: () -> Void
    @State private var section = Section.components

    private enum Section { case components, actions }

    var body: some View {
        TrayCard {
            HStack(spacing: 12) {
                Picker("Section", selection: $section) {
                    Text("Components").tag(Section.components)
                    Text("Actions").tag(Section.actions)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
                Text(
                    section == .components
                        ? "Drag one onto the trackpad, or draw it."
                        : "Drag an action onto the trackpad or a zone."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
            }
            switch section {
            case .components: components.fixedSize(horizontal: false, vertical: true)
            case .actions: ActionChips(items: PaletteItem.trackpad, drag: drag, choose: choose)
            }
        }
    }

    private var components: some View {
        HStack(spacing: 8) {
            card(.button) { glyph(width: 34, height: 24, symbol: "hand.tap") }
            card(.verticalSlider) { glyph(width: 14, height: 34, symbol: nil) }
            card(.horizontalSlider) { glyph(width: 52, height: 14, symbol: nil) }
            card(.mediaControls) { glyph(width: 26, height: 34, symbol: "playpause") }
            card(.action(.radialMenu)) { MiniRing(items: ring, size: 36) }
                .overlay(alignment: .topTrailing) {
                    Button("Edit Radial Menu", systemImage: "pencil", action: editRing)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .padding(5)
                        .help("Edit Radial Menu")
                }
        }
    }

    private func glyph(width: CGFloat, height: CGFloat, symbol: String?) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.accentColor.opacity(0.18))
            .strokeBorder(Color.accentColor, lineWidth: 1.5)
            .frame(width: width, height: height)
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(.caption).foregroundStyle(Color.accentColor)
                }
            }
    }

    private func card(_ item: PaletteItem, @ViewBuilder glyph: () -> some View) -> some View {
        let glyph = glyph()
        return PaletteHandle(item: item, drag: drag, choose: choose) {
            VStack(spacing: 5) {
                glyph.frame(height: 36)
                Text(verbatim: item.title)
                    .font(.callout)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .background(Hoverable(cornerRadius: 10))
        }
    }
}

/// Actions to drag onto the ring of the radial menu.
struct RingTray: View {
    let drag: PaletteDrag
    let choose: (PaletteItem) -> Void

    var body: some View {
        TrayCard {
            Text("Drag an action onto the ring. Drop it on an item to replace it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ActionChips(items: PaletteItem.radialMenu, drag: drag, choose: choose)
        }
    }
}

private struct TrayCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 10) { content }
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
}

/// A faint tile that darkens under the pointer.
private struct Hoverable: View {
    let cornerRadius: CGFloat
    @State private var isHovered = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.primary.opacity(isHovered ? 0.1 : 0.045))
            .onHover { isHovered = $0 }
    }
}

/// Every action, all in sight: with its name, or only its icon where names
/// would take too many rows.
private struct ActionChips: View {
    let items: [PaletteItem]
    let drag: PaletteDrag
    let choose: (PaletteItem) -> Void
    @State private var width = 0.0

    /// Also before the width is known, so that the first layout is the short one.
    private var isCompact: Bool { width < 440 }

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { item in
                PaletteHandle(item: item, drag: drag, choose: choose) {
                    HStack(spacing: 6) {
                        PaletteTile(item: item, size: 20)
                        if !isCompact {
                            Text(verbatim: item.title).font(.callout).lineLimit(1)
                        }
                    }
                    .padding(.leading, isCompact ? 4 : 5)
                    .padding(.trailing, isCompact ? 4 : 9)
                    .frame(height: 28)
                    .background(Hoverable(cornerRadius: 8))
                }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }
}

/// Places its views in centered rows, as many as they need.
private struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Asked for its smallest size with no width at all, one view per row
        // would make the window taller than the screen.
        let width = max(proposal.width ?? .infinity, 300)
        let rows = rows(of: subviews, within: width)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(
            width: width.isFinite ? width : rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var y = bounds.minY
        for row in rows(of: subviews, within: bounds.width) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(
        of subviews: Subviews, within limit: CGFloat
    ) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if let last = rows.indices.last, rows[last].width + spacing + size.width <= limit {
                rows[last].indices.append(index)
                rows[last].width += spacing + size.width
                rows[last].height = max(rows[last].height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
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
        case shape(Zone)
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
        let x = (location.x - frame.minX) / frame.width
        let y = (location.y - frame.minY) / frame.height
        switch item {
        case .button, .verticalSlider, .horizontalSlider:
            guard var zone = item.shape else { return nil }
            var shape = zone.frame
            (shape.x, shape.y) = (x - shape.width / 2, y - shape.height / 2)
            zone.frame = align(shape.clamped, frame.size)
            return .shape(zone)
        case .mediaControls:
            let id = profile.addMediaControls(named: item.title)
            guard let zone = profile.zones.first(where: { $0.id == id }) else { return nil }
            return .mediaControls(zone.frame)
        case .action(let kind):
            var placement = Placement.drop(
                Action(kind), x: x, y: y, zones: profile.zones, trackpad: model.trackpadSize)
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
        case .shape(let zone): model.addAndAsk(zone)
        case .placement(let placement):
            item.whenDropped { model.place(placement.with($0)) }
        }
    }

    @ViewBuilder
    private func preview(_ plan: Plan, item: PaletteItem, in size: CGSize) -> some View {
        switch plan {
        case .shape(let zone):
            ghost(zone.frame, color: item.color, in: size)
            label(item.title, symbol: item.symbol, color: item.color, over: zone.frame, in: size)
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
