import CoreGraphics
import Foundation

/// Takes one button of the mouse for the radial menu: applications stop
/// receiving it. Needs the Accessibility permission. It sees no other button
/// than the middle and side ones, and follows the pointer only while this one
/// is held.
final class MouseButtonTrigger: @unchecked Sendable {
    enum Change { case pressed, moved, released }

    private var tap: EventTap?

    init?(button: Int, onChange: @escaping @MainActor @Sendable (Change) -> Void) {
        let tap = EventTap(
            types: [.otherMouseDown, .otherMouseUp, .otherMouseDragged],
            handler: { type, event in
                guard event.getIntegerValueField(.mouseEventButtonNumber) == Int64(button),
                    event.getIntegerValueField(.eventSourceUserData) != EventPoster.signature
                else { return event }
                let change: Change =
                    switch type {
                    case .otherMouseDown: .pressed
                    case .otherMouseUp: .released
                    default: .moved
                    }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { onChange(change) }
                }
                return nil
            },
            onInterruption: { [weak self] in self?.tap?.setEnabled(true) })
        guard let tap else { return nil }
        self.tap = tap
        tap.setEnabled(true)
    }

    func invalidate() {
        tap?.invalidate()
        tap = nil
    }
}
