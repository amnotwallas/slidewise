// Draws the app icon: a trackpad with its active edges.
// Usage: swift scripts/make-icon.swift OUTPUT.icns
import AppKit

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()

    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: NSColor) {
        c.setFill()
        NSBezierPath(
            roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r
        ).fill()
    }
    let accent = NSColor(srgbRed: 0.10, green: 0.55, blue: 0.53, alpha: 1)
    box(100, 100, 824, 824, 185, NSColor(srgbRed: 0.13, green: 0.16, blue: 0.19, alpha: 1))
    box(212, 308, 600, 408, 56, NSColor(srgbRed: 0.90, green: 0.92, blue: 0.93, alpha: 1))
    box(240, 372, 52, 280, 26, accent)
    box(732, 372, 52, 280, 26, accent)
    box(332, 636, 360, 52, 26, accent)

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let output = URL(filePath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(filePath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(iconutil.terminationStatus)
