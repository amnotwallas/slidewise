import SlidewiseCore
import SwiftUI

/// The gestures the selected zone can take, apart by whether there is room to
/// make them where it is.
struct GestureMenu<Title: View>: View {
    let model: AppModel
    /// The gesture it has, when the menu changes one.
    var selected: SlidewiseCore.Gesture?
    var sensitivity = 1.0
    let pick: (SlidewiseCore.Gesture) -> Void
    @ViewBuilder var title: Title

    var body: some View {
        Menu {
            items
        } label: {
            title
        }
    }

    @ViewBuilder private var items: some View {
        // Read here, so that dragging the zone does not lay out the whole form.
        if let zone = model.selectedZone {
            let fits = SlidewiseCore.Gesture.allCases.map { gesture in
                (
                    gesture: gesture,
                    fit: GestureRoom(
                        of: gesture, sensitivity: sensitivity, in: zone.frame,
                        size: model.trackpadSize
                    ).fit
                )
            }
            let tight = fits.filter { $0.fit != .fits && $0.fit != .none }
            let without = fits.filter { $0.fit == .none }
            ForEach(fits.filter { $0.fit == .fits }, id: \.gesture) { item($0.gesture, $0.fit) }
            if !tight.isEmpty {
                Section("Tight Here") {
                    ForEach(tight, id: \.gesture) { item($0.gesture, $0.fit) }
                }
            }
            if !without.isEmpty {
                Section("No Room Here") {
                    ForEach(without, id: \.gesture) { item($0.gesture, $0.fit) }
                }
            }
        }
    }

    @ViewBuilder private func item(
        _ gesture: SlidewiseCore.Gesture, _ fit: GestureRoom.Fit
    ) -> some View {
        let label = Label(name(gesture, fit), systemImage: gesture.symbol)
        Group {
            if selected == nil {
                Button {
                    pick(gesture)
                } label: {
                    label
                }
            } else {
                Toggle(isOn: Binding(get: { gesture == selected }, set: { _ in pick(gesture) })) {
                    label
                }
            }
        }
        .disabled(fit == .none && gesture != selected)
    }

    private func name(_ gesture: SlidewiseCore.Gesture, _ fit: GestureRoom.Fit) -> String {
        let title = gesture.title
        let isVertical = gesture == .slideVertical
        return switch fit {
        case .fits, .none: title
        case .narrow: String(localized: "\(title) (short of room)")
        case .onlyForward:
            isVertical
                ? String(localized: "\(title) (only down)")
                : String(localized: "\(title) (only right)")
        case .onlyBackward:
            isVertical
                ? String(localized: "\(title) (only up)")
                : String(localized: "\(title) (only left)")
        }
    }
}
