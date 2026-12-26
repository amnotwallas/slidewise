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
        // For the pointer while Slidewise itself is in front.
        acceptsMouseMovedEvents = true
        contentView = content
    }

    /// Ready to be shown around `center`, even while it was still fading out.
    func reset(to center: CGPoint) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().alphaValue = 1
        }
        ignoresMouseEvents = false
        setFrameOrigin(NSPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A ring of round glass buttons around an empty center.
final class RadialMenuView: NSView {
    static let side = 340.0
    static let radius = 96.0
    static let itemSize = 56.0

    /// Called with a click, in screen coordinates.
    var onClick: (CGPoint) -> Void = { _ in }
    private(set) var highlighted: Int?
    var count: Int { entries.count }

    private let entries: [RadialEntry]
    /// Everything that grows when the menu opens.
    private let stage = NSView()
    private var bubbles: [NSView] = []
    private var captionBackground: NSView?
    private let caption = NSTextField(labelWithString: "")
    private let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init(entries: [RadialEntry], appearance: NSAppearance) {
        self.entries = entries
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        self.appearance = appearance
        wantsLayer = true
        stage.frame = bounds
        stage.wantsLayer = true
        addSubview(stage)

        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        let dot = NSView(frame: NSRect(x: middle.x - 5.5, y: middle.y - 5.5, width: 11, height: 11))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5.5
        dot.layer?.backgroundColor = NSColor(white: 0.55, alpha: 0.9).cgColor
        dot.layer?.borderColor = NSColor.white.withAlphaComponent(0.8).cgColor
        dot.layer?.borderWidth = 1.5
        stage.addSubview(dot)

        for (index, entry) in entries.enumerated() {
            let offset = RadialLayout.position(of: index, count: entries.count, radius: Self.radius)
            let bubble = disc(
                NSRect(
                    x: middle.x + offset.x - Self.itemSize / 2,
                    y: middle.y + offset.y - Self.itemSize / 2, width: Self.itemSize,
                    height: Self.itemSize),
                content: icon(for: entry))
            stage.addSubview(bubble)
            bubbles.append(bubble)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Glass with rounded ends, with room for a ring drawn over its edge.
    private func disc(_ frame: NSRect, content: NSView) -> NSView {
        let disc = NSView(frame: frame)
        disc.wantsLayer = true
        disc.layer?.cornerRadius = frame.height / 2
        disc.layer?.borderWidth = 1
        disc.layer?.borderColor = rim
        let glass = GlassBackground.view(cornerRadius: frame.height / 2, behindWindow: true)
        glass.frame = disc.bounds
        GlassBackground.embed(content, in: glass)
        disc.addSubview(glass)
        return disc
    }

    private var rim: CGColor { NSColor.white.withAlphaComponent(0.25).cgColor }

    private func icon(for entry: RadialEntry) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.itemSize, height: Self.itemSize))
        let side = entry.applicationIcon == nil ? 30.0 : 38.0
        let image = NSImageView(
            frame: NSRect(
                x: (Self.itemSize - side) / 2, y: (Self.itemSize - side) / 2, width: side,
                height: side))
        if let applicationIcon = entry.applicationIcon {
            image.image = applicationIcon
            image.imageScaling = .scaleProportionallyUpOrDown
        } else {
            image.image = NSImage(
                systemSymbolName: entry.symbol, accessibilityDescription: entry.title)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: 21, weight: .medium))
            image.contentTintColor = .labelColor
        }
        image.alphaValue = entry.problem == nil ? 1 : 0.35
        container.addSubview(image)
        return container
    }

    /// Scales a view's layer around its center.
    private func scaled(_ view: NSView, by factor: CGFloat) -> CATransform3D {
        guard let layer = view.layer else { return CATransform3DIdentity }
        let x = (0.5 - layer.anchorPoint.x) * view.bounds.width * (1 - factor)
        let y = (0.5 - layer.anchorPoint.y) * view.bounds.height * (1 - factor)
        return CATransform3DConcat(
            CATransform3DMakeScale(factor, factor, 1), CATransform3DMakeTranslation(x, y, 0))
    }

    /// The menu grows out of the pointer.
    func animateIn() {
        guard !reducesMotion else { return }
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = scaled(stage, by: 0.7)
        grow.toValue = CATransform3DIdentity
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.14
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        stage.layer?.add(group, forKey: "open")
    }

    /// As it was before the pointer touched it.
    func reset() {
        highlight(nil)
    }

    func highlight(_ index: Int?) {
        guard index != highlighted else { return }
        highlighted = index
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reducesMotion ? 0 : 0.12
            context.allowsImplicitAnimation = true
            for (position, bubble) in bubbles.enumerated() {
                let isActive = position == index
                bubble.layer?.transform = scaled(bubble, by: isActive ? 1.14 : 1)
                bubble.layer?.borderWidth = isActive ? 3 : 1
                bubble.layer?.borderColor = isActive ? entries[position].tint.cgColor : rim
            }
        }
        captionBackground?.removeFromSuperview()
        captionBackground = nil
        guard let index else { return }
        showCaption(entries[index].problem ?? entries[index].title, under: bubbles[index].frame)
    }

    private func showCaption(_ text: String, under item: NSRect) {
        caption.removeFromSuperview()
        caption.stringValue = text
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .labelColor
        caption.lineBreakMode = .byTruncatingTail
        caption.sizeToFit()
        let width = min(caption.frame.width + 20, 200)
        let height = caption.frame.height + 10
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        caption.frame = NSRect(x: 10, y: 5, width: width - 20, height: caption.frame.height)
        content.addSubview(caption)
        let background = disc(
            NSRect(
                x: min(max(item.midX - width / 2, 0), bounds.width - width),
                y: item.minY - height - 8, width: width, height: height),
            content: content)
        addSubview(background)
        captionBackground = background
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick(NSEvent.mouseLocation) }
}
