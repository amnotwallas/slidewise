import SlidewiseCore
import SwiftUI

/// A proportional drawing of the trackpad where zones are arranged.
struct TrackpadCanvas: View {
    let model: AppModel
    var palette: PaletteDrag?
    @State private var feedback = DragFeedback()
    /// The frame a drag started from.
    @State private var dragOrigin: ZoneFrame?
    @State private var isResizing = false
    @State private var pointer = PointerPosition()
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// Snapping distance in points, regardless of the window size.
    private static let snapDistance = 6.0
    private static let coordinates = "trackpad"

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let warned = Set(model.issues.flatMap { [$0.zone, $0.other].compactMap { $0 } })
            ZStack(alignment: .topLeading) {
                surface(in: size)
                if model.preferences.showsGrid, !model.isTesting {
                    MillimeterGrid(
                        trackpad: model.trackpadSize, spacing: model.preferences.gridSpacing
                    )
                    .clipShape(TrackpadShape())
                    .transition(.opacity)
                    Rulers(trackpad: model.trackpadSize).transition(.opacity)
                    RulerSelection(model: model, feedback: feedback).transition(.opacity)
                    PointerMarks(pointer: pointer)
                }
                ForEach(model.selectedProfile?.zones ?? []) { zone in
                    zoneView(
                        zone, hasIssue: warned.contains(zone.id) || model.isBlocked(zone), in: size
                    )
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                if let zone = model.selectedZone, !model.isTesting {
                    GesturePath(
                        zone: zone,
                        binding: zone.gestures.first { $0.id == model.editedGestureID }
                            ?? zone.gestures[0],
                        trackpad: model.trackpadSize, size: size)
                }
                DraftZone(feedback: feedback, trackpad: model.trackpadSize, size: size)
                GuideLines(feedback: feedback)
                if let zone = model.selectedZone, !model.isTesting {
                    handles(zone, in: size)
                    if dragOrigin != nil {
                        Measurement(
                            frame: zone.frame, color: zone.color, showsSize: isResizing,
                            trackpad: model.trackpadSize, size: size)
                    }
                }
                if model.isTesting {
                    Fingers(model: model, size: size)
                } else if let palette {
                    CanvasDropTarget(model: model, drag: palette, align: aligned)
                }
            }
            .coordinateSpace(name: Self.coordinates)
            .popover(
                isPresented: isPicking,
                attachmentAnchor: .rect(.rect(pickingRect(in: size))), arrowEdge: .trailing
            ) { picker }
            .onContinuousHover(coordinateSpace: .named(Self.coordinates)) { phase in
                if case .active(let location) = phase {
                    pointer.location = location
                } else {
                    pointer.location = nil
                }
            }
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

    // MARK: Choosing what a zone does

    private var pickingZone: Zone? {
        model.selectedProfile?.zones.first { $0.id == model.pickingZoneID }
    }

    private var isPicking: Binding<Bool> {
        Binding(get: { pickingZone != nil }, set: { if !$0 { model.pickingZoneID = nil } })
    }

    private func pickingRect(in size: CGSize) -> CGRect {
        guard let frame = pickingZone?.frame else { return .zero }
        return CGRect(
            x: frame.x * size.width, y: frame.y * size.height, width: frame.width * size.width,
            height: frame.height * size.height)
    }

    @ViewBuilder private var picker: some View {
        if let zone = pickingZone {
            let binding =
                zone.gestures.first { $0.id == model.editedGestureID } ?? zone.gestures[0]
            ActionPicker(
                kinds: Action.kinds(for: binding.gesture), current: binding.action.kind
            ) { kind in
                model.pickingZoneID = nil
                PaletteItem.action(kind).whenDropped { model.choose($0, for: zone.id) }
            }
        }
    }

    private var motion: Animation? { reducesMotion ? nil : .snappy(duration: 0.25) }

    private func surface(in size: CGSize) -> some View {
        TrackpadShape()
            .fill(Color(nsColor: .controlBackgroundColor))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .overlay { TrackpadShape().strokeBorder(.primary.opacity(0.18), lineWidth: 1) }
            .contentShape(Rectangle())
            .onTapGesture {
                model.selectedZoneID = nil
                isFocused = true
            }
            .gesture(drawGesture(in: size), including: model.isTesting ? .none : .all)
            .cursor(.draw, isEnabled: !model.isTesting)
            .accessibilityHidden(true)
    }

    // MARK: Drawing

    /// Dragging on the empty surface draws a new zone.
    private func drawGesture(in size: CGSize) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                // Even an equal value would redraw everything that depends on it.
                if model.selectedZoneID != nil { model.selectedZoneID = nil }
                func normalized(_ point: CGPoint) -> (x: Double, y: Double) {
                    (point.x / size.width, point.y / size.height)
                }
                let (draft, guides) = Snapping.draw(
                    from: normalized(value.startLocation), to: normalized(value.location),
                    others: (model.selectedProfile?.zones ?? []).map(\.frame),
                    tolerance: tolerance(in: size), grid: grid)
                feedback.show(draft: draft, guides: guides)
            }
            .onEnded { _ in
                if let draft = feedback.draft, draft.isLargeEnough {
                    model.addAndAsk(.drawn(draft, on: model.trackpadSize))
                }
                feedback.show()
                isFocused = true
            }
    }

    // MARK: Zones

    private func zoneView(_ zone: Zone, hasIssue: Bool, in size: CGSize) -> some View {
        let frame = zone.frame
        let isActive = model.activeZoneID == zone.id
        return ZoneShape(
            zone: zone,
            ring: model.radialItems,
            isSelected: model.selectedZoneID == zone.id && !model.isTesting,
            isActive: isActive,
            isDragged: dragOrigin != nil && model.selectedZoneID == zone.id,
            hasIssue: hasIssue,
            slideSteps: isActive ? model.slideSteps : 0,
            recognitionCount: model.recognitionCount
        )
        .frame(width: frame.width * size.width, height: frame.height * size.height)
        .offset(x: frame.x * size.width, y: frame.y * size.height)
        .cursor(.move, isEnabled: !model.isTesting)
        .onTapGesture { select(zone) }
        .gesture(moveGesture(zone, in: size), including: model.isTesting ? .none : .all)
        .contextMenu {
            Button("Change Action…") {
                select(zone)
                model.pickingZoneID = zone.id
            }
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
                var (dx, dy) = (value.translation.width, value.translation.height)
                if NSEvent.modifierFlags.contains(.shift) {
                    // Along one axis only.
                    if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 }
                }
                frame.x += dx / size.width
                frame.y += dy / size.height
                let tolerance = tolerance(in: size)
                let (result, lines) = Snapping.move(
                    frame, others: otherFrames(zone), tolerance: tolerance ?? (-1, -1),
                    grid: tolerance == nil ? nil : grid)
                feedback.show(guides: lines)
                model.updateZone(zone.id, key: "move") { $0.frame = result }
            }
            .onEnded { _ in endDrag() }
    }

    private func handles(_ zone: Zone, in size: CGSize) -> some View {
        // Small zones keep only the handles that can be told apart.
        let handles = ResizeHandle.all.filter {
            ($0.x != 0.5 || zone.frame.width * size.width >= 44)
                && ($0.y != 0.5 || zone.frame.height * size.height >= 44)
        }
        return ForEach(handles, id: \.edges.rawValue) { handle in
            Circle()
                .fill(.white)
                .stroke(zone.color, lineWidth: 2)
                .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                .frame(width: 9, height: 9)
                .padding(5)
                .contentShape(Rectangle())
                .cursor(.resize(handle.edges))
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
                isResizing = true
                let (result, lines) = Snapping.resize(
                    origin, edges: edges, dx: value.translation.width / size.width,
                    dy: value.translation.height / size.height, others: otherFrames(zone),
                    tolerance: tolerance(in: size), grid: grid)
                feedback.show(guides: lines)
                model.updateZone(zone.id, key: "resize") { $0.frame = result }
            }
            .onEnded { _ in endDrag() }
    }

    /// Where a zone dropped from the palette ends up.
    private func aligned(_ frame: ZoneFrame, in size: CGSize) -> ZoneFrame {
        let tolerance = tolerance(in: size)
        var (result, _) = Snapping.move(
            frame, others: (model.selectedProfile?.zones ?? []).map(\.frame),
            tolerance: tolerance ?? (-1, -1), grid: tolerance == nil ? nil : grid)
        if tolerance == nil || grid == nil {
            result = result.roundedToMillimeters(on: model.trackpadSize)
        }
        return result
    }

    private func endDrag() {
        dragOrigin = nil
        isResizing = false
        feedback.show()
    }

    private func otherFrames(_ zone: Zone) -> [ZoneFrame] {
        (model.selectedProfile?.zones ?? []).filter { $0.id != zone.id }.map(\.frame)
    }

    private func tolerance(in size: CGSize) -> (x: Double, y: Double)? {
        guard model.preferences.snapsZones, !NSEvent.modifierFlags.contains(.command) else {
            return nil
        }
        // Neighbors must not hide the lines of a fine grid.
        let spacing = Double(model.preferences.gridSpacing) * size.width / model.trackpadSize.width
        let distance =
            model.preferences.showsGrid ? min(Self.snapDistance, spacing * 0.5) : Self.snapDistance
        return (distance / size.width, distance / size.height)
    }

    /// Zones follow the grid only while it is visible.
    private var grid: (x: Double, y: Double)? {
        guard model.preferences.showsGrid else { return nil }
        let spacing = Double(model.preferences.gridSpacing)
        return (spacing / model.trackpadSize.width, spacing / model.trackpadSize.height)
    }

    /// Arrow keys move the selection 1 mm, or 5 mm with Shift. With Option they
    /// resize it from the bottom right corner.
    private func nudge(_ press: KeyPress) -> KeyPress.Result {
        guard let id = model.selectedZoneID, !model.isTesting else { return .ignored }
        let distance = press.modifiers.contains(.shift) ? 5.0 : 1.0
        var (dx, dy) = (0.0, 0.0)
        switch press.key {
        case .leftArrow: dx = -distance / model.trackpadSize.width
        case .rightArrow: dx = distance / model.trackpadSize.width
        case .upArrow: dy = -distance / model.trackpadSize.height
        default: dy = distance / model.trackpadSize.height
        }
        model.updateZone(id, key: "nudge") { zone in
            if press.modifiers.contains(.option) {
                (zone.frame, _) = Snapping.resize(
                    zone.frame, edges: [.right, .bottom], dx: dx, dy: dy, others: [],
                    tolerance: nil)
            } else {
                zone.frame.x += dx
                zone.frame.y += dy
                zone.frame = zone.frame.clamped
            }
        }
        return .handled
    }
}

// MARK: - Feedback

/// What changes with every movement of a drag. Kept apart from the canvas so
/// that only the views that show it are updated.
@MainActor @Observable
private final class DragFeedback {
    /// A zone being drawn on the empty surface.
    private(set) var draft: ZoneFrame?
    private(set) var guides = Snapping.Guides()

    func show(draft: ZoneFrame? = nil, guides: Snapping.Guides = Snapping.Guides()) {
        if self.draft != draft { self.draft = draft }
        if self.guides != guides { self.guides = guides }
    }
}

/// Dashed and gray while it is too small to become a zone.
private struct DraftZone: View {
    let feedback: DragFeedback
    let trackpad: TrackpadSize
    let size: CGSize

    var body: some View {
        if let frame = feedback.draft {
            let zone = Zone.drawn(frame, on: trackpad)
            let color = frame.isLargeEnough ? zone.color : .gray
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color.opacity(0.2))
                .strokeBorder(
                    color,
                    style: StrokeStyle(lineWidth: 1.5, dash: frame.isLargeEnough ? [] : [4, 3])
                )
                .overlay {
                    if frame.isLargeEnough {
                        Image(systemName: zone.mainGesture.gesture.symbol).foregroundStyle(color)
                    }
                }
                .frame(width: frame.width * size.width, height: frame.height * size.height)
                .offset(x: frame.x * size.width, y: frame.y * size.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Measurement(frame: frame, color: color, showsSize: true, trackpad: trackpad, size: size)
        }
    }
}

/// The real size while it changes, or the distance to the top left corner.
private struct Measurement: View {
    let frame: ZoneFrame
    let color: Color
    let showsSize: Bool
    let trackpad: TrackpadSize
    let size: CGSize

    private var text: String {
        func millimeters(_ value: Double, _ total: Double) -> String {
            (value * total).formatted(.number.precision(.fractionLength(0...1)))
        }
        return showsSize
            ? "\(millimeters(frame.width, trackpad.width)) × \(millimeters(frame.height, trackpad.height)) mm"
            : "← \(millimeters(frame.x, trackpad.width))  ↑ \(millimeters(frame.y, trackpad.height)) mm"
    }

    var body: some View {
        Text(verbatim: text)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color, in: Capsule())
            .fixedSize()
            .position(
                x: min(max((frame.x + frame.width / 2) * size.width, 48), size.width - 48),
                y: frame.maxY > 0.9 ? frame.y * size.height - 16 : frame.maxY * size.height + 16)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The fingers on the trackpad, in test mode.
private struct Fingers: View {
    let model: AppModel
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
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
    /// Shown in a zone that opens the radial menu.
    let ring: [RadialItem]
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
            .overlay(alignment: .bottom) {
                // A faded zone alone is easy to take for one that is on.
                if !zone.isEnabled {
                    ViewThatFits(in: .horizontal) {
                        Label("Off", systemImage: "nosign")
                        Image(systemName: "nosign")
                    }
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .padding(4)
                }
            }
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

    /// The gesture that gives the zone its symbol and its rail.
    private var main: GestureBinding { zone.mainGesture }

    private var content: some View {
        Group {
            if zone.gestures.count > 1 {
                gestureList
            } else if main.mainAction.kind == .radialMenu {
                radialContent
            } else {
                singleGesture
            }
        }
        .font(.callout)
        .opacity(zone.isEnabled ? 1 : 0.6)
    }

    /// The radial menu is told apart from single actions by its ring.
    private var radialContent: some View {
        ViewThatFits {
            HStack(spacing: 8) {
                MiniRing(items: ring, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(zone.displayName).fontWeight(.medium)
                    Image(systemName: main.gesture.symbol).foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            MiniRing(items: ring, size: 34).padding(3)
            MiniRing(items: ring, size: 22)
        }
    }

    /// Every gesture beside what it does, as far as there is room.
    private var gestureList: some View {
        let bindings = Array(zone.gestures.filter(\.isActive).prefix(5))
        return ViewThatFits {
            VStack(spacing: 8) {
                Text(zone.displayName).fontWeight(.medium)
                ForEach(bindings) { row($0) }
            }
            .fixedSize()
            .padding(6)
            VStack(spacing: 6) { ForEach(bindings) { row($0) } }
                .fixedSize()
                .padding(4)
            HStack(spacing: 8) { ForEach(bindings) { actionIcon($0.mainAction) } }
                .fixedSize()
                .padding(4)
            icon.imageScale(.small)
        }
    }

    private func row(_ binding: GestureBinding) -> some View {
        HStack(spacing: 5) {
            Image(systemName: binding.gesture.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            actionIcon(binding.mainAction).frame(width: 20)
        }
    }

    private func actionIcon(_ action: Action) -> some View {
        Image(systemName: action.kind.symbol)
            .fontWeight(.semibold)
            .foregroundStyle(action.kind.color)
    }

    private var singleGesture: some View {
        // Narrow strips only have room for the symbols.
        ViewThatFits {
            if main.gesture != .slideVertical {
                HStack(spacing: 6) {
                    if main.gesture.isSlide { track.frame(width: 28) }
                    icon
                    Text(zone.displayName).fontWeight(.medium)
                    if main.gesture.isSlide { track.frame(width: 28) }
                }
                .fixedSize()
                .padding(6)
            }
            VStack(spacing: 8) {
                if main.gesture == .slideVertical { track.frame(height: 44) }
                icon
                if main.gesture == .slideVertical {
                    track.frame(height: 44)
                } else {
                    Image(systemName: main.gesture.symbol).foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            icon.imageScale(.small)
        }
    }

    private var icon: some View {
        Image(systemName: main.mainAction.kind.symbol)
            .fontWeight(.semibold)
            .foregroundStyle(zone.color)
            .symbolEffect(.bounce, value: bounces)
    }

    /// The rail of a slider. While testing, its ticks light up with the slide.
    private var track: some View {
        let isVertical = main.gesture == .slideVertical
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
        let position = main.action.isContinuous ? slideSteps / 2 : slideSteps
        let wrapped = ((position % 5) + 5) % 5
        return index == (isVertical ? 4 - wrapped : wrapped)
    }

    private var accessibilityValue: String {
        var parts = zone.gestures.map(\.gesture.title)
        if !zone.isEnabled { parts.append(String(localized: "Off")) }
        if hasIssue { parts.append(String(localized: "Has warnings")) }
        return parts.formatted(.list(type: .and, width: .narrow))
    }
}

// MARK: - Grid and rulers

/// Graph paper in real millimeters, with stronger lines every 5 and 10.
private struct MillimeterGrid: View {
    let trackpad: TrackpadSize
    let spacing: Int

    var body: some View {
        Canvas { context, size in
            let scale = size.width / trackpad.width
            var levels = [Path(), Path(), Path()]
            func add(_ millimeter: Int, _ line: (Double) -> (CGPoint, CGPoint)) {
                let level = millimeter.isMultiple(of: 10) ? 2 : millimeter.isMultiple(of: 5) ? 1 : 0
                let (start, end) = line(Double(millimeter) * scale)
                levels[level].move(to: start)
                levels[level].addLine(to: end)
            }
            for x in stride(from: spacing, to: Int(trackpad.width.rounded(.up)), by: spacing) {
                add(x) { (CGPoint(x: $0, y: 0), CGPoint(x: $0, y: size.height)) }
            }
            for y in stride(from: spacing, to: Int(trackpad.height.rounded(.up)), by: spacing) {
                add(y) { (CGPoint(x: 0, y: $0), CGPoint(x: size.width, y: $0)) }
            }
            for (path, opacity) in zip(levels, [0.07, 0.13, 0.24]) {
                context.stroke(path, with: .color(.primary.opacity(opacity)), lineWidth: 0.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Kept apart so that moving the pointer only redraws its marks.
@MainActor @Observable
private final class PointerPosition {
    var location: CGPoint?
}

/// The position of the pointer on both rulers.
private struct PointerMarks: View {
    let pointer: PointerPosition

    var body: some View {
        if let location = pointer.location {
            ZStack(alignment: .topLeading) {
                Rectangle().frame(width: 1, height: 11).offset(x: location.x - 0.5, y: -14)
                Rectangle().frame(width: 11, height: 1).offset(x: -14, y: location.y - 0.5)
            }
            .foregroundStyle(.red)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private enum CanvasCursor {
    case draw, move
    case resize(Snapping.Edges)
}

extension View {
    /// Cursor shapes need macOS 15. Earlier versions keep the arrow.
    @ViewBuilder fileprivate func cursor(_ cursor: CanvasCursor, isEnabled: Bool = true)
        -> some View
    {
        if #available(macOS 15, *) {
            pointerStyle(isEnabled ? cursor.style : nil)
        } else {
            self
        }
    }
}

@available(macOS 15, *)
extension CanvasCursor {
    fileprivate var style: PointerStyle {
        switch self {
        case .draw: .rectSelection
        case .move: .grabIdle
        case .resize(let edges):
            switch edges {
            case .left: .frameResize(position: .leading)
            case .right: .frameResize(position: .trailing)
            case .top: .frameResize(position: .top)
            case .bottom: .frameResize(position: .bottom)
            case [.left, .top]: .frameResize(position: .topLeading)
            case [.right, .top]: .frameResize(position: .topTrailing)
            case [.left, .bottom]: .frameResize(position: .bottomLeading)
            default: .frameResize(position: .bottomTrailing)
            }
        }
    }
}

/// Marks on both rulers what is selected or being drawn.
private struct RulerSelection: View {
    let model: AppModel
    let feedback: DragFeedback

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            if let frame = feedback.draft ?? model.selectedZone?.frame {
                Path { path in
                    path.addRect(
                        CGRect(
                            x: frame.x * size.width, y: -9, width: frame.width * size.width,
                            height: 5))
                    path.addRect(
                        CGRect(
                            x: -9, y: frame.y * size.height, width: 5,
                            height: frame.height * size.height))
                }
                .fill(Color.accentColor.opacity(0.25))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Millimeter rulers outside the top and left edges.
private struct Rulers: View {
    static let thickness = 22.0
    let trackpad: TrackpadSize

    var body: some View {
        Canvas { context, size in
            let inset = Self.thickness
            let scale = (size.width - inset) / trackpad.width
            func ruler(length: Double, isVertical: Bool) {
                var ticks = Path()
                for millimeter in 0...Int(length) {
                    let position = inset + Double(millimeter) * scale
                    let isMajor = millimeter.isMultiple(of: 10)
                    let end = inset - 4
                    let start = end - (isMajor ? 6 : millimeter.isMultiple(of: 5) ? 4 : 2)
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
    let feedback: DragFeedback

    var body: some View {
        let guides = feedback.guides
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
