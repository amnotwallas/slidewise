import AppKit
import ApplicationServices
import SlidewiseCore

/// Moves the focused window through the Accessibility API.
enum WindowPlacer {
    /// Unresponsive applications must not hold the action queue for long.
    private static let timeout: Float = 0.5

    /// `screens` are visible frames in AppKit coordinates; the first is primary.
    static func place(
        _ kind: Action.Kind, processIdentifier: pid_t, screens: [(full: CGRect, visible: CGRect)]
    ) {
        let application = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(application, timeout)
        guard let window = focusedWindow(of: application), let frame = frame(of: window),
            let primary = screens.first
        else { return }
        AXUIElementSetMessagingTimeout(window, timeout)

        // Accessibility uses a top-left origin on the primary screen.
        func flip(_ rect: CGRect) -> CGRect {
            CGRect(
                x: rect.minX, y: primary.full.maxY - rect.maxY, width: rect.width,
                height: rect.height)
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = screens.first { flip($0.full).contains(center) } ?? primary
        guard let target = target(for: kind, window: frame, in: flip(screen.visible)) else {
            return
        }
        // Size first so it fits, then position, then size again for apps that
        // clamp it to the space left on the previous position.
        set(window, kAXSizeAttribute, target.size, .cgSize)
        set(window, kAXPositionAttribute, target.origin, .cgPoint)
        set(window, kAXSizeAttribute, target.size, .cgSize)
    }

    static func target(for kind: Action.Kind, window: CGRect, in area: CGRect) -> CGRect? {
        let half = CGSize(width: (area.width / 2).rounded(), height: (area.height / 2).rounded())
        switch kind {
        case .windowLeftHalf:
            return CGRect(x: area.minX, y: area.minY, width: half.width, height: area.height)
        case .windowRightHalf:
            return CGRect(
                x: area.minX + half.width, y: area.minY, width: area.width - half.width,
                height: area.height)
        case .windowTopHalf:
            return CGRect(x: area.minX, y: area.minY, width: area.width, height: half.height)
        case .windowBottomHalf:
            return CGRect(
                x: area.minX, y: area.minY + half.height, width: area.width,
                height: area.height - half.height)
        case .windowMaximize:
            return area
        case .windowCenter:
            let size = CGSize(
                width: min(window.width, area.width), height: min(window.height, area.height))
            return CGRect(
                x: (area.midX - size.width / 2).rounded(),
                y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        default:
            return nil
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return status == .success ? value : nil
    }

    private static func focusedWindow(of application: AXUIElement) -> AXUIElement? {
        guard let value = attribute(application, kAXFocusedWindowAttribute),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = attribute(window, kAXPositionAttribute),
            let size = attribute(window, kAXSizeAttribute),
            CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
            AXValueGetValue(size as! AXValue, .cgSize, &rect.size)
        else { return nil }
        return rect
    }

    private static func set<T>(
        _ window: AXUIElement, _ name: String, _ value: T, _ type: AXValueType
    ) {
        let boxed = withUnsafePointer(to: value) { AXValueCreate(type, $0) }
        if let boxed { AXUIElementSetAttributeValue(window, name as CFString, boxed) }
    }
}
