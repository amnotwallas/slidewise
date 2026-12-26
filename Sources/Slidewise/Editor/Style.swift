import AppKit
import SlidewiseCore
import SwiftUI

extension Action.Kind {
    /// Groups actions by color. Icons and text always say the same thing.
    var color: Color {
        switch self {
        case .none: .gray
        case .brightness, .brightnessUp, .brightnessDown: .orange
        case .volume, .volumeUp, .volumeDown, .mute: .blue
        case .switchTab: .purple
        case .playPause, .nextTrack, .previousTrack: .pink
        case .radialMenu: .cyan
        case .leftClick, .rightClick, .middleClick: .green
        case .copy, .paste, .shortcut, .openApplication: .indigo
        case .windowLeftHalf, .windowRightHalf, .windowTopHalf, .windowBottomHalf,
            .windowMaximize, .windowCenter:
            .teal
        }
    }
}

extension Zone {
    var color: Color { mainGesture.mainAction.kind.color }
}

/// Liquid Glass where macOS has it, and a standard material elsewhere.
///
/// `NSGlassEffectView` is public since macOS 26. It is looked up by name so the
/// app still builds with older SDKs and runs on macOS 14.
struct GlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView { Self.view(cornerRadius: cornerRadius) }

    func updateNSView(_ view: NSView, context: Context) {}

    /// `behindWindow` blurs what is under a transparent window.
    @MainActor static func view(cornerRadius: CGFloat, behindWindow: Bool = false) -> NSView {
        if let type = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = type.init(frame: .zero)
            if glass.responds(to: Selector(("setCornerRadius:"))) {
                glass.setValue(cornerRadius, forKey: "cornerRadius")
                return glass
            }
        }
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = behindWindow ? .behindWindow : .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        // The layer does not clip the blur of what is behind the window.
        if behindWindow { view.maskImage = roundedMask(cornerRadius) }
        return view
    }

    /// Puts `content` in a view made by `view(cornerRadius:behindWindow:)`.
    @MainActor static func embed(_ content: NSView, in glass: NSView) {
        content.frame = glass.bounds
        content.autoresizingMask = [.width, .height]
        // Glass adapts what is its content view to what shows through.
        if !(glass is NSVisualEffectView), glass.responds(to: Selector(("setContentView:"))) {
            glass.setValue(content, forKey: "contentView")
        } else {
            glass.addSubview(content)
        }
    }

    private static func roundedMask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.set()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// An icon on a colored tile, as used by System Settings.
struct ActionTile: View {
    let kind: Action.Kind
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(kind.color, in: RoundedRectangle(cornerRadius: size * 0.24))
            .accessibilityHidden(true)
    }
}
