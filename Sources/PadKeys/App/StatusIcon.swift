import AppKit

/// The menu bar version of the app icon: a trackpad with a finger on its edge.
enum StatusIcon {
    static func image(isPaused: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let pad = NSRect(x: 1.75, y: 2, width: 15, height: 12)
            let outline = NSBezierPath(roundedRect: pad, xRadius: 3.25, yRadius: 3.25)
            outline.lineWidth = 1.5
            outline.stroke()
            if isPaused {
                for x in [6.75, 10.0] {
                    NSBezierPath(
                        roundedRect: NSRect(x: x, y: 5.25, width: 1.75, height: 5.5), xRadius: 0.75,
                        yRadius: 0.75
                    ).fill()
                }
            } else {
                // A gap separates the finger from the edge below it.
                let finger = NSRect(x: pad.maxX - 3, y: 5.75, width: 6, height: 6)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: finger.insetBy(dx: -1.25, dy: -1.25)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: finger).fill()
            }
            return true
        }
        // macOS colors it for the menu bar.
        image.isTemplate = true
        return image
    }
}
