// Builds the app icon from the drawings in Resources/Icon.
// Usage: swift scripts/make-icon.swift Resources/Icon OUTPUT.icns
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
let detailed = NSImage(contentsOf: folder.appending(path: "icon.svg"))!
let simple = NSImage(contentsOf: folder.appending(path: "icon-small.svg"))!

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    // The margins of the macOS icon grid: 824 of 1024.
    let margin = CGFloat(pixels) * 100 / 1024
    (pixels <= 128 ? simple : detailed).draw(
        in: NSRect(x: 0, y: 0, width: pixels, height: pixels).insetBy(dx: margin, dy: margin))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let output = URL(filePath: CommandLine.arguments[2])
let set = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
// Recent versions of macOS put a gray frame around drawings of 16 and 32 pixels,
// so they are left out. The system scales the one of 128 down instead, which is
// why that size is simple too.
try draw(64).write(to: set.appending(path: "icon_32x32@2x.png"))
for size in [128, 256, 512] {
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
