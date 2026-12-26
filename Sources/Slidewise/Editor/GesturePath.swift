import SlidewiseCore
import SwiftUI

/// Where the finger starts and how far it has to go for the gesture being
/// edited, which can be well outside the zone. A direction without room ends at
/// the edge of the trackpad, in red.
struct GesturePath: View {
    let zone: Zone
    let binding: GestureBinding
    let trackpad: TrackpadSize
    /// Of the trackpad as drawn.
    let size: CGSize

    private struct Arrow {
        var start, end: CGPoint
        var isBlocked: Bool
    }

    var body: some View {
        let room = GestureRoom(binding, in: zone.frame, size: trackpad)
        let arrows = arrows(room)
        let color: Color = room.fit == .narrow ? .orange : .primary
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for arrow in arrows {
                    draw(arrow, color: arrow.isBlocked ? .red : color, in: context)
                }
            }
            if let blocked = arrows.first(where: \.isBlocked) {
                // Beside the arrow, so that it does not hide it.
                let middle = CGPoint(
                    x: (blocked.start.x + blocked.end.x) / 2,
                    y: (blocked.start.y + blocked.end.y) / 2)
                let isVertical = blocked.start.x == blocked.end.x
                Text("No Room")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.red, in: Capsule())
                    .fixedSize()
                    .position(
                        x: min(max(middle.x - (isVertical ? 44 : 0), 34), size.width - 34),
                        y: min(max(middle.y + (isVertical ? 0 : 18), 12), size.height - 12))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func arrows(_ room: GestureRoom) -> [Arrow] {
        let gesture = binding.gesture
        guard room.travel > 0 else { return [] }
        let isVertical =
            gesture == .slideVertical || gesture == .swipeUp || gesture == .swipeDown
        // Along the movement, and across it.
        let frame = zone.frame
        let total = isVertical ? trackpad.height : trackpad.width
        let near = (isVertical ? frame.y : frame.x) * total
        let far = near + (isVertical ? frame.height : frame.width) * total
        let crossTotal = isVertical ? trackpad.width : trackpad.height
        let crossNear = (isVertical ? frame.x : frame.y) * crossTotal
        let crossLength = (isVertical ? frame.width : frame.height) * crossTotal
        // Beside the icons, which are in the middle of the zone.
        let cross = crossNear + crossLength * (crossLength > 25 ? 0.22 : 0.82)

        let forward: [Bool] =
            switch gesture {
            case .swipeDown, .swipeRight: [true]
            case .swipeUp, .swipeLeft: [false]
            default: [true, false]
            }
        func point(_ along: Double) -> CGPoint {
            let (x, y) = isVertical ? (cross, along) : (along, cross)
            return CGPoint(
                x: x / trackpad.width * size.width, y: y / trackpad.height * size.height)
        }
        func isBlocked(_ isForward: Bool) -> Bool {
            room.fit == .none || room.fit == (isForward ? .onlyBackward : .onlyForward)
        }
        // Beside the icons: the middle of the zone, or a little lower where
        // its name is above them, or as far back as the movement needs.
        let name = isVertical && zone.gestures.count > 1 ? 18 / size.height * total : 0
        func start(_ isForward: Bool) -> Double {
            let middle = min((near + far) / 2 + name, far)
            if isBlocked(isForward) { return isForward ? near : far }
            return isForward
                ? max(near, min(middle, total - room.travel))
                : min(far, max(middle, room.travel))
        }
        return forward.map { isForward in
            // Both directions of a slide leave from the same place.
            let other = forward.first { $0 != isForward && !isBlocked($0) }
            let from = isBlocked(isForward) ? other.map(start) ?? start(isForward) : start(isForward)
            let to =
                isBlocked(isForward)
                ? (isForward ? total : 0)
                : from + (isForward ? room.travel : -room.travel)
            return Arrow(start: point(from), end: point(to), isBlocked: isBlocked(isForward))
        }
    }

    private func draw(_ arrow: Arrow, color: Color, in context: GraphicsContext) {
        var line = Path()
        line.move(to: arrow.start)
        line.addLine(to: arrow.end)
        context.stroke(
            line, with: .color(color),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4]))
        context.fill(
            Path(ellipseIn: CGRect(x: arrow.start.x - 4, y: arrow.start.y - 4, width: 8, height: 8)),
            with: .color(color))

        let angle = atan2(arrow.end.y - arrow.start.y, arrow.end.x - arrow.start.x)
        func tip(_ turn: Double) -> CGPoint {
            CGPoint(
                x: arrow.end.x - 9 * cos(angle + turn), y: arrow.end.y - 9 * sin(angle + turn))
        }
        var head = Path()
        head.move(to: tip(0.55))
        head.addLine(to: arrow.end)
        head.addLine(to: tip(-0.55))
        context.stroke(
            head, with: .color(color),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }
}
