import PadKeysCore
import SwiftUI

/// A proportional drawing of the trackpad where zones are arranged.
struct TrackpadCanvas: View {
    let model: AppModel
    @State private var guides = Snapping.Guides()
    /// The frame a drag started from.
    @State private var dragOrigin: ZoneFrame?
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// Snapping distance in points, regardless of the window size.
    private static let snapDistance = 6.0
    /// Spacing of the grid in millimeters of the real trackpad.
    static let gridSpacing = 5.0
    private static let coordinates = "trackpad"

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let warned = Set(model.issues.flatMap { [$0.zone, $0.other].compactMap { $0 } })
            ZStack(alignment: .topLeading) {
                surface
                if model.preferences.showsGrid, !model.isTesting {
                    MillimeterGrid(trackpad: model.trackpadSize, spacing: Self.gridSpacing)
                        .clipShape(TrackpadShape())
                        .transition(.opacity)
                    Rulers(trackpad: model.trackpadSize, selection: model.selectedZone?.frame)
                        .transition(.opacity)
                }
                ForEach(model.selectedProfile?.zones ?? []) { zone in
                    zoneView(zone, hasIssue: warned.contains(zone.id), in: size)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                GuideLines(guides: guides)
                if let zone = model.selectedZone, !model.isTesting {
                    handles(zone, in: size)
                    if dragOrigin != nil { measurement(zone, in: size) }
                }
                if model.isTesting { fingers(in: size) }
            }
            .coordinateSpace(name: Self.coordinates)
            .animation(motion, value: model.selectedZoneID)
            .animation(motion, value: model.selectedProfile?.zones.map(\.id))
            .animation(motion, value: model.preferences.showsGrid)
            .animation(motion, value: model.isTesting)
        }
        .aspectRatio(model.trackpadSize.width / model.trackpadSize.height, contentMode: .fit)
        .padding([.top, .leading], Rulers.thickness)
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

    private var motion: Animation? { reducesMotion ? nil : .snappy(duration: 0.25) }

    private var surface: some View {
        TrackpadShape()
            .fill(Color(nsColor: .controlBackgroundColor))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .overlay { TrackpadShape().strokeBorder(.primary.opacity(0.18), lineWidth: 1) }
            .contentShape(Rectangle())
            .onTapGesture {
                model.selectedZoneID = nil
                isFocused = true
            }
            .accessibilityHidden(true)
    }

    // MARK: Zones

    private func zoneView(_ zone: Zone, hasIssue: Bool, in size: CGSize) -> some View {
        let frame = zone.frame
        let isActive = model.activeZoneID == zone.id
        return ZoneShape(
            zone: zone,
            isSelected: model.selectedZoneID == zone.id && !model.isTesting,
            isActive: isActive,
            isDragged: dragOrigin != nil && model.selectedZoneID == zone.id,
            hasIssue: hasIssue,
            slideSteps: isActive ? model.slideSteps : 0,
            recognitionCount: model.recognitionCount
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
                    frame, others: otherFrames(zone), tolerance: tolerance(in: size) ?? (-1, -1),
                    grid: grid)
                guides = lines
                model.updateZone(zone.id, key: "move") { $0.frame = result }
            }
            .onEnded { _ in endDrag() }
    }

    private func handles(_ zone: Zone, in size: CGSize) -> some View {
        ForEach(ResizeHandle.all, id: \.edges.rawValue) { handle in
            Circle()
                .fill(.white)
                .stroke(zone.color, lineWidth: 2)
                .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                .frame(width: 9, height: 9)
                .padding(5)
                .contentShape(Rectangle())
                .position(
                    x: (zone.frame.x + zone.frame.width * handle.x) * size.width,
                    y: (zone.frame.y + zone.frame.height * handle.y) * size.height)
                .gesture(resizeGesture(zone, handle.edges, in: size))
        }
        .transition(.opacity)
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
                    tolerance: tolerance(in: size), grid: grid)
                guides = lines
                model.updateZone(zone.id, key: "resize") { $0.frame = result }
            }
            .onEnded { _ in endDrag() }
    }

    private func endDrag() {
        dragOrigin = nil
        guides = Snapping.Guides()
    }

    /// The real size of the zone, shown while it changes.
    private func measurement(_ zone: Zone, in size: CGSize) -> some View {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        let width = (zone.frame.width * model.trackpadSize.width).formatted(format)
        let height = (zone.frame.height * model.trackpadSize.height).formatted(format)
        let isNearBottom = zone.frame.maxY > 0.88
        return Text(verbatim: "\(width) × \(height) mm")
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(zone.color, in: Capsule())
            .fixedSize()
            .position(
                x: min(max((zone.frame.x + zone.frame.width / 2) * size.width, 40), size.width - 40),
                y: isNearBottom
                    ? zone.frame.y * size.height - 16 : zone.frame.maxY * size.height + 16)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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

    /// Zones follow the grid only while it is visible.
    private var grid: (x: Double, y: Double)? {
        guard model.preferences.showsGrid else { return nil }
        return (
            Self.gridSpacing / model.trackpadSize.width,
            Self.gridSpacing / model.trackpadSize.height
        )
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
            // Drawn at the measured size of the fingertip.
            let diameter = max(
                contact.sizeInMillimeters / model.trackpadSize.width * size.width * 1.4, 26)
            Circle()
                .fill(Color.accentColor.opacity(0.3))
                .stroke(Color.accentColor, lineWidth: 2)
                .background {
                    Circle().stroke(Color.accentColor.opacity(0.25), lineWidth: 8)
                }
                .frame(width: diameter, height: diameter)
                .position(x: contact.x * size.width, y: contact.y * size.height)
                .transition(.scale(scale: 1.6).combined(with: .opacity))
        }
        .animation(reducesMotion ? nil : .easeOut(duration: 0.2), value: model.contacts.map(\.id))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TrackpadShape: InsettableShape {
    static let radius = 18.0
    var inset = 0.0

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: Self.radius - inset, style: .continuous)
            .path(in: rect.insetBy(dx: inset, dy: inset))
    }

    func inset(by amount: CGFloat) -> TrackpadShape { TrackpadShape(inset: inset + amount) }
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

// MARK: - Zone

private struct ZoneShape: View {
    let zone: Zone
    let isSelected: Bool
    let isActive: Bool
    let isDragged: Bool
    let hasIssue: Bool
    let slideSteps: Int
    let recognitionCount: Int

    @State private var isHovered = false
    /// Recognitions of this zone only.
    @State private var bounces = 0
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var fillOpacity: Double {
        if isActive { return 0.42 }
        if isSelected { return 0.28 }
        return (isHovered ? 0.22 : 0.15) * (zone.isEnabled ? 1 : 0.4)
    }

    /// Zones in a corner of the trackpad follow its curve.
    private var shape: UnevenRoundedRectangle {
        func radius(_ touchesX: Bool, _ touchesY: Bool) -> Double {
            touchesX && touchesY ? TrackpadShape.radius : 9
        }
        let (left, right) = (zone.frame.x < 0.005, zone.frame.maxX > 0.995)
        let (top, bottom) = (zone.frame.y < 0.005, zone.frame.maxY > 0.995)
        return UnevenRoundedRectangle(
            topLeadingRadius: radius(left, top), bottomLeadingRadius: radius(left, bottom),
            bottomTrailingRadius: radius(right, bottom), topTrailingRadius: radius(right, top),
            style: .continuous)
    }

    var body: some View {
        let color = zone.color
        shape
            .fill(color.opacity(fillOpacity))
            .strokeBorder(
                color.opacity(isSelected || isActive ? 1 : zone.isEnabled ? 0.65 : 0.5),
                style: StrokeStyle(
                    lineWidth: isSelected || isActive ? 2 : 1, dash: zone.isEnabled ? [] : [4, 3])
            )
            .overlay { content }
            .overlay(alignment: .topTrailing) {
                if hasIssue {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .imageScale(.small)
                        .padding(5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .shadow(color: color.opacity(isDragged ? 0.45 : 0), radius: 10, y: 3)
            .scaleEffect(isActive && !reducesMotion ? 1.02 : 1)
            .contentShape(shape)
            .onHover { isHovered = $0 }
            .onChange(of: recognitionCount) { if isActive && !reducesMotion { bounces += 1 } }
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(reducesMotion ? nil : .spring(duration: 0.25, bounce: 0.3), value: isActive)
            .animation(.easeOut(duration: 0.15), value: isDragged)
            .animation(.snappy, value: hasIssue)
            .help(zone.displayName)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(zone.displayName)
            .accessibilityValue(accessibilityValue)
            .accessibilityAddTraits(.isButton)
    }

    private var content: some View {
        // Narrow strips only have room for the symbols.
        ViewThatFits {
            if zone.gesture != .slideVertical {
                HStack(spacing: 6) {
                    if zone.gesture.isSlide { track.frame(width: 28) }
                    icon
                    Text(zone.displayName).fontWeight(.medium)
                    if zone.gesture.isSlide { track.frame(width: 28) }
                }
                .fixedSize()
                .padding(6)
            }
            VStack(spacing: 8) {
                if zone.gesture == .slideVertical { track.frame(height: 44) }
                icon
                if zone.gesture == .slideVertical {
                    track.frame(height: 44)
                } else {
                    Image(systemName: zone.gesture.symbol).foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            icon.imageScale(.small)
        }
        .font(.callout)
        .opacity(zone.isEnabled ? 1 : 0.6)
    }

    private var icon: some View {
        Image(systemName: zone.action.kind.symbol)
            .fontWeight(.semibold)
            .foregroundStyle(zone.color)
            .symbolEffect(.bounce, value: bounces)
    }

    /// The rail of a slider. While testing, its ticks light up with the slide.
    private var track: some View {
        let isVertical = zone.gesture == .slideVertical
        let layout =
            isVertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(zone.color.opacity(isLit(index, isVertical: isVertical) ? 1 : 0.35))
                    .frame(width: isVertical ? 10 : 2, height: isVertical ? 2 : 10)
            }
        }
        .animation(.easeOut(duration: 0.12), value: slideSteps)
    }

    /// Ticks run along with the finger, one for every few steps.
    private func isLit(_ index: Int, isVertical: Bool) -> Bool {
        guard isActive, slideSteps != 0 else { return false }
        let position = zone.action.isContinuous ? slideSteps / 2 : slideSteps
        let wrapped = ((position % 5) + 5) % 5
        return index == (isVertical ? 4 - wrapped : wrapped)
    }

    private var accessibilityValue: String {
        var parts = [zone.gesture.title]
        if !zone.isEnabled { parts.append(String(localized: "Off")) }
        if hasIssue { parts.append(String(localized: "Has warnings")) }
        return parts.formatted(.list(type: .and, width: .narrow))
    }
}

// MARK: - Grid and rulers

/// Dots at every division and fine lines every second one, in real millimeters.
private struct MillimeterGrid: View {
    let trackpad: TrackpadSize
    let spacing: Double

    var body: some View {
        Canvas { context, size in
            let scale = size.width / trackpad.width
            let columns = Int(trackpad.width / spacing)
            let rows = Int(trackpad.height / spacing)
            var lines = Path()
            var dots = Path()
            for column in 1...columns {
                let x = Double(column) * spacing * scale
                if column.isMultiple(of: 2) {
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                }
                for row in 1...rows {
                    let y = Double(row) * spacing * scale
                    dots.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                }
            }
            for row in stride(from: 2, through: rows, by: 2) {
                let y = Double(row) * spacing * scale
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(.primary.opacity(0.06)), lineWidth: 0.5)
            context.fill(dots, with: .color(.primary.opacity(0.22)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Millimeter rulers outside the top and left edges, marking the selection.
private struct Rulers: View {
    static let thickness = 22.0
    let trackpad: TrackpadSize
    let selection: ZoneFrame?

    var body: some View {
        Canvas { context, size in
            let inset = Self.thickness
            let scale = (size.width - inset) / trackpad.width
            if let selection {
                let color = GraphicsContext.Shading.color(.accentColor.opacity(0.25))
                let area = CGSize(width: size.width - inset, height: size.height - inset)
                context.fill(
                    Path(
                        CGRect(
                            x: inset + selection.x * area.width, y: inset - 9,
                            width: selection.width * area.width, height: 5)), with: color)
                context.fill(
                    Path(
                        CGRect(
                            x: inset - 9, y: inset + selection.y * area.height, width: 5,
                            height: selection.height * area.height)), with: color)
            }
            func ruler(length: Double, isVertical: Bool) {
                var ticks = Path()
                for millimeter in stride(from: 0, through: Int(length), by: 5) {
                    let position = inset + Double(millimeter) * scale
                    let isMajor = millimeter.isMultiple(of: 20)
                    let end = inset - 4
                    let start = end - (isMajor ? 5 : 2.5)
                    ticks.move(
                        to: isVertical
                            ? CGPoint(x: start, y: position) : CGPoint(x: position, y: start))
                    ticks.addLine(
                        to: isVertical ? CGPoint(x: end, y: position) : CGPoint(x: position, y: end)
                    )
                    if isMajor {
                        let label = Text(millimeter.formatted()).font(.system(size: 8))
                            .foregroundStyle(.secondary)
                        context.draw(
                            label,
                            at: isVertical
                                ? CGPoint(x: 6, y: position) : CGPoint(x: position, y: 6))
                    }
                }
                context.stroke(ticks, with: .color(.secondary.opacity(0.7)), lineWidth: 0.75)
            }
            ruler(length: trackpad.width, isVertical: false)
            ruler(length: trackpad.height, isVertical: true)
        }
        .padding([.top, .leading], -Self.thickness)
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
            .stroke(Color.red, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
