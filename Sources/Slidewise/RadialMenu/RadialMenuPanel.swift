import AppKit
import SlidewiseCore

/// What the menu shows for one item.
struct RadialEntry {
    var title: String
    /// Set when the item cannot work, and shown instead of the title.
    var problem: String?
    var symbol: String
    var applicationIcon: NSImage?
    var tint: NSColor
}

/// A window that floats over everything and never takes the keyboard, so that
/// the application in use keeps its focus and receives copy and paste.
final class RadialMenuPanel: NSPanel {
    init(center: CGPoint, content: NSView) {
        let size = content.frame.size
        super.init(
            contentRect: NSRect(
                x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width,
                height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Set explicitly, so that the gaps between items do not pass clicks on.
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A ring of round buttons around an empty center.
final class RadialMenuView: NSView {
    static let side = 340.0
    static let radius = 96.0
    static let itemSize = 56.0

    /// Called with a click, in screen coordinates.
    var onClick: (CGPoint) -> Void = { _ in }
    private(set) var highlighted: Int?

    private let entries: [RadialEntry]
    private let stage = CALayer()
    private var bubbles: [CALayer] = []
    private let caption = NSTextField(labelWithString: "")
    private let captionBackground = NSView()
    private let isDark: Bool
    private let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init(entries: [RadialEntry], appearance: NSAppearance, scale: CGFloat) {
        self.entries = entries
        isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        stage.frame = bounds
        layer?.addSublayer(stage)

        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        let dot = circle(diameter: 11, at: middle)
        dot.backgroundColor = NSColor(white: 0.55, alpha: 0.9).cgColor
        dot.borderColor = NSColor.white.withAlphaComponent(0.8).cgColor
        dot.borderWidth = 1.5
        stage.addSublayer(dot)

        for (index, entry) in entries.enumerated() {
            let offset = RadialLayout.position(of: index, count: entries.count, radius: Self.radius)
            let bubble = circle(
                diameter: Self.itemSize,
                at: CGPoint(x: middle.x + offset.x, y: middle.y + offset.y))
            bubble.backgroundColor =
                NSColor(white: isDark ? 0.3 : 0.24, alpha: 0.95).cgColor
            bubble.borderWidth = 1
            bubble.borderColor = NSColor.white.withAlphaComponent(isDark ? 0.18 : 0.08).cgColor
            bubble.shadowColor = NSColor.black.cgColor
            bubble.shadowOpacity = 0.35
            bubble.shadowRadius = 9
            bubble.shadowOffset = CGSize(width: 0, height: -3)
            bubble.addSublayer(icon(for: entry, scale: scale))
            stage.addSublayer(bubble)
            bubbles.append(bubble)
        }

        captionBackground.wantsLayer = true
        captionBackground.layer?.backgroundColor = NSColor(white: 0.18, alpha: 0.96).cgColor
        captionBackground.layer?.cornerRadius = 7
        captionBackground.isHidden = true
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .white
        captionBackground.addSubview(caption)
        addSubview(captionBackground)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func circle(diameter: Double, at center: CGPoint) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        layer.position = center
        layer.cornerRadius = diameter / 2
        return layer
    }

    private func icon(for entry: RadialEntry, scale: CGFloat) -> CALayer {
        let side = entry.applicationIcon == nil ? 28.0 : 38.0
        let image =
            entry.applicationIcon
            ?? NSImage(systemSymbolName: entry.symbol, accessibilityDescription: entry.title)?
            .withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 21, weight: .medium)
                    .applying(.init(paletteColors: [.white])))
        let layer = CALayer()
        layer.frame = CGRect(
            x: (Self.itemSize - side) / 2, y: (Self.itemSize - side) / 2, width: side,
            height: side)
        layer.contentsGravity = .resizeAspect
        if let image {
            // Symbols keep their own size, so wide ones are not stretched.
            if entry.applicationIcon == nil, image.size.width <= side, image.size.height <= side {
                layer.contentsGravity = .center
            }
            layer.contentsScale = scale
            layer.contents = image.layerContents(forContentsScale: scale)
        }
        layer.opacity = entry.problem == nil ? 1 : 0.35
        return layer
    }

    /// The menu grows out of the pointer.
    func animateIn() {
        guard !reducesMotion else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.7
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.14
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        stage.add(group, forKey: "open")
    }

    func highlight(_ index: Int?) {
        guard index != highlighted else { return }
        highlighted = index
        CATransaction.begin()
        CATransaction.setAnimationDuration(reducesMotion ? 0 : 0.12)
        for (position, bubble) in bubbles.enumerated() {
            let isActive = position == index
            bubble.transform =
                isActive ? CATransform3DMakeScale(1.14, 1.14, 1) : CATransform3DIdentity
            bubble.borderWidth = isActive ? 3 : 1
            bubble.borderColor =
                isActive
                ? entries[position].tint.cgColor
                : NSColor.white.withAlphaComponent(isDark ? 0.18 : 0.08).cgColor
        }
        CATransaction.commit()

        guard let index else {
            captionBackground.isHidden = true
            return
        }
        caption.stringValue = entries[index].problem ?? entries[index].title
        caption.sizeToFit()
        let width = min(caption.frame.width + 18, 200)
        let height = caption.frame.height + 8
        caption.frame = NSRect(x: 9, y: 4, width: width - 18, height: caption.frame.height)
        caption.lineBreakMode = .byTruncatingTail
        let center = bubbles[index].position
        captionBackground.frame = NSRect(
            x: min(max(center.x - width / 2, 0), bounds.width - width),
            y: center.y - CGFloat(Self.itemSize / 2) - height - 7, width: width, height: height)
        captionBackground.isHidden = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick(NSEvent.mouseLocation) }
}
