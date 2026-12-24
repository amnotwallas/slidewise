import LinderoCore
import SwiftUI

/// A proportional drawing of the trackpad where zones are arranged.
struct TrackpadCanvas: View {
    let model: AppModel
    @State private var guides = Snapping.Guides()
    /// The frame a drag started from.
    @State private var dragOrigin: ZoneFrame?
    @FocusState private var isFocused: Bool

    /// Snapping distance in points, regardless of the window size.
    private static let snapDistance = 6.0
    private static let coordinates = "trackpad"

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                surface
                if model.preferences.showsGrid { GridLines() }
                ForEach(model.selectedProfile?.zones ?? []) { zoneView($0, in: size) }
                GuideLines(guides: guides)
                if let zone = model.selectedZone, !model.isTesting { handles(zone, in: size) }
                if model.isTesting { fingers(in: size) }
            }
            .coordinateSpace(name: Self.coordinates)
        }
        .aspectRatio(model.trackpadSize.width / model.trackpadSize.height, contentMode: .fit)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onDeleteCommand { model.selectedZoneID.map(model.deleteZone) }
        .onExitCommand { model.selectedZoneID = nil }
        .onKeyPress(
            keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]
        ) { press in nudge(press) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trackpad")
    }

    private var surface: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(nsColor: .controlBackgroundColor))
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            .contentShape(Rectangle())
            .onTapGesture {
                model.selectedZoneID = nil
                isFocused = true
            }
            .accessibilityHidden(true)
    }

    // MARK: Zones

    private func zoneView(_ zone: Zone, in size: CGSize) -> some View {
        let frame = zone.frame
        return ZoneShape(
            zone: zone,
            isSelected: model.selectedZoneID == zone.id,
            isActive: model.activeZoneID == zone.id,
            hasIssue: model.issues.contains { $0.involves(zone.id) }
        )
        .frame(width: frame.width * size.width, height: frame.height * size.height)
        .offset(x: frame.x * size.width, y: frame.y * size.height)
        .onTapGesture { select(zone) }
        .gesture(moveGesture(zone, in: size), including: model.isTesting ? .none : .all)
        .contextMenu {
            Button(zone.isEnabled ? "Disable" : "Enable") {
                model.updateZone(zone.id) { $0.isEnabled.toggle() }
            }
            Button("Duplicate") { model.duplicateZone(zone.id) }
            Divider()
            Button("Delete", role: .destructive) { model.deleteZone(zone.id) }
        }
        .accessibilityAction { select(zone) }
        .accessibilityAddTraits(model.selectedZoneID == zone.id ? .isSelected : [])
    }

    private func select(_ zone: Zone) {
        model.selectedZoneID = zone.id
        isFocused = true
    }

    private func moveGesture(_ zone: Zone, in size: CGSize) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                if dragOrigin == nil { select(zone) }
                var frame = dragOrigin ?? zone.frame
                dragOrigin = frame
                frame.x += value.translation.width / size.width
                frame.y += value.translation.height / size.height
                let (result, lines) = Snapping.move(
                    frame, others: otherFrames(zone), tolerance: tolerance(in: size) ?? (-1, -1))
                guides = lines
                model.updateZone(zone.id, key: "move") { $0.frame = result }
            }
            .onEnded { _ in endDrag() }
    }

    private func handles(_ zone: Zone, in size: CGSize) -> some View {
        ForEach(ResizeHandle.all, id: \.edges.rawValue) { handle in
            Circle()
                .fill(.background)
                .stroke(Color.accentColor, lineWidth: 1.5)
                .frame(width: 9, height: 9)
                .padding(5)
                .contentShape(Rectangle())
                .position(
                    x: (zone.frame.x + zone.frame.width * handle.x) * size.width,
                    y: (zone.frame.y + zone.frame.height * handle.y) * size.height)
                .gesture(resizeGesture(zone, handle.edges, in: size))
        }
        // The inspector offers the same control through numeric fields.
        .accessibilityHidden(true)
    }

    private func resizeGesture(
        _ zone: Zone, _ edges: Snapping.Edges, in size: CGSize
    ) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                let origin = dragOrigin ?? zone.frame
                dragOrigin = origin
                let (result, lines) = Snapping.resize(
                    origin, edges: edges, dx: value.translation.width / size.width,
                    dy: value.translation.height / size.height, others: otherFrames(zone),
                    tolerance: tolerance(in: size))
                guides = lines
                model.updateZone(zone.id, key: "resize") { $0.frame = result }
            }
            .onEnded { _ in endDrag() }
    }

    private func endDrag() {
        dragOrigin = nil
        guides = Snapping.Guides()
    }

    private func otherFrames(_ zone: Zone) -> [ZoneFrame] {
        (model.selectedProfile?.zones ?? []).filter { $0.id != zone.id }.map(\.frame)
    }

    private func tolerance(in size: CGSize) -> (x: Double, y: Double)? {
        guard model.preferences.snapsZones, !NSEvent.modifierFlags.contains(.command) else {
            return nil
        }
        return (Self.snapDistance / size.width, Self.snapDistance / size.height)
    }

    /// Arrow keys move the selection; with Shift, in larger steps.
    private func nudge(_ press: KeyPress) -> KeyPress.Result {
        guard let id = model.selectedZoneID, !model.isTesting else { return .ignored }
        let step = press.modifiers.contains(.shift) ? 0.05 : 0.01
        model.updateZone(id, key: "nudge") { zone in
            switch press.key {
            case .leftArrow: zone.frame.x -= step
            case .rightArrow: zone.frame.x += step
            case .upArrow: zone.frame.y -= step
            default: zone.frame.y += step
            }
            zone.frame = zone.frame.clamped
        }
        return .handled
    }

    // MARK: Test mode

    private func fingers(in size: CGSize) -> some View {
        ForEach(model.contacts) { contact in
            Circle()
                .fill(Color.accentColor.opacity(0.35))
                .stroke(Color.accentColor, lineWidth: 2)
                .frame(width: 30, height: 30)
                .position(x: contact.x * size.width, y: contact.y * size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ResizeHandle {
    let edges: Snapping.Edges
    let x, y: Double

    static let all = [
        ResizeHandle(edges: [.left, .top], x: 0, y: 0),
        ResizeHandle(edges: .top, x: 0.5, y: 0),
        ResizeHandle(edges: [.right, .top], x: 1, y: 0),
        ResizeHandle(edges: .left, x: 0, y: 0.5),
        ResizeHandle(edges: .right, x: 1, y: 0.5),
        ResizeHandle(edges: [.left, .bottom], x: 0, y: 1),
        ResizeHandle(edges: .bottom, x: 0.5, y: 1),
        ResizeHandle(edges: [.right, .bottom], x: 1, y: 1),
    ]
}

private struct ZoneShape: View {
    let zone: Zone
    let isSelected: Bool
    let isActive: Bool
    let hasIssue: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        let color = isSelected || isActive ? Color.accentColor : Color.secondary
        shape
            .fill(color.opacity(isActive ? 0.45 : isSelected ? 0.2 : 0.12))
            .strokeBorder(
                color,
                style: StrokeStyle(
                    lineWidth: isSelected ? 1.5 : 1, dash: zone.isEnabled ? [] : [4, 3]))
            .overlay {
                // Narrow strips only have room for the symbols.
                ViewThatFits {
                    Label(zone.displayName, systemImage: zone.action.kind.symbol)
                        .fixedSize().padding(6)
                    VStack(spacing: 6) {
                        Image(systemName: zone.action.kind.symbol)
                        Image(systemName: zone.gesture.symbol).foregroundStyle(.secondary)
                    }
                    .fixedSize()
                    Image(systemName: zone.action.kind.symbol).imageScale(.small)
                }
                .font(.callout)
                .opacity(zone.isEnabled ? 1 : 0.6)
            }
            .overlay(alignment: .topTrailing) {
                if hasIssue {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .imageScale(.small)
                        .padding(4)
                }
            }
            .contentShape(shape)
            .help(zone.displayName)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(zone.displayName)
            .accessibilityValue(accessibilityValue)
            .accessibilityAddTraits(.isButton)
    }

    private var accessibilityValue: String {
        var parts = [zone.gesture.title]
        if !zone.isEnabled { parts.append(String(localized: "Off")) }
        if hasIssue { parts.append(String(localized: "Has warnings")) }
        return parts.formatted(.list(type: .and, width: .narrow))
    }
}

private struct GridLines: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for index in 1..<20 {
                let x = size.width * Double(index) / 20
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for index in 1..<12 {
                let y = size.height * Double(index) / 12
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct GuideLines: View {
    let guides: Snapping.Guides

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                if let x = guides.x {
                    path.move(to: CGPoint(x: x * geometry.size.width, y: 0))
                    path.addLine(to: CGPoint(x: x * geometry.size.width, y: geometry.size.height))
                }
                if let y = guides.y {
                    path.move(to: CGPoint(x: 0, y: y * geometry.size.height))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: y * geometry.size.height))
                }
            }
            .stroke(Color.accentColor, lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
