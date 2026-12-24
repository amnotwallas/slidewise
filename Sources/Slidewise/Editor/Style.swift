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
        case .leftClick, .rightClick, .middleClick: .green
        case .shortcut, .openApplication: .indigo
        case .windowLeftHalf, .windowRightHalf, .windowTopHalf, .windowBottomHalf,
            .windowMaximize, .windowCenter:
            .teal
        }
    }
}

extension Zone {
    /// Follows the first direction that does something.
    var color: Color {
        (action == .none && usesReverseAction ? reverseAction : action).kind.color
    }
}

/// Liquid Glass where macOS has it, and a standard material elsewhere.
///
/// `NSGlassEffectView` is public since macOS 26. It is looked up by name so the
/// app still builds with older SDKs and runs on macOS 14.
struct GlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat
    var blending = NSVisualEffectView.BlendingMode.withinWindow

    func makeNSView(context: Context) -> NSView {
        if let type = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = type.init(frame: .zero)
            if glass.responds(to: Selector(("setCornerRadius:"))) {
                glass.setValue(cornerRadius, forKey: "cornerRadius")
                return glass
            }
        }
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = blending
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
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
