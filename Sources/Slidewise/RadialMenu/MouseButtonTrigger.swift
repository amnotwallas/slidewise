import CoreGraphics
import Foundation

/// Takes one button of the mouse for the radial menu: applications stop
/// receiving it. Needs the Accessibility permission. It sees no other button
/// than the middle and side ones, and never the movement of the pointer.
final class MouseButtonTrigger: @unchecked Sendable {
    private var tap: EventTap?

    /// `onChange` receives whether the button went down.
    init?(button: Int, onChange: @escaping @MainActor @Sendable (Bool) -> Void) {
        let tap = EventTap(
            types: [.otherMouseDown, .otherMouseUp, .otherMouseDragged],
            handler: { type, event in
                guard event.getIntegerValueField(.mouseEventButtonNumber) == Int64(button),
                    event.getIntegerValueField(.eventSourceUserData) != EventPoster.signature
                else { return event }
                if type != .otherMouseDragged {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { onChange(type == .otherMouseDown) }
                    }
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
