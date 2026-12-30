// Draws the app icon: a day tape, with one block standing up out of a quiet line.
import AppKit
let out = CommandLine.arguments[1]
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    NSColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
    NSColor(white: 1, alpha: 0.85).setFill()
    NSBezierPath(roundedRect: NSRect(x: 230, y: 340, width: 564, height: 56), xRadius: 28, yRadius: 28).fill()
    NSColor(red: 1, green: 0.57, blue: 0.19, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 330, y: 340, width: 110, height: 230), xRadius: 34, yRadius: 34).fill()
    NSBezierPath(roundedRect: NSRect(x: 500, y: 340, width: 190, height: 390), xRadius: 34, yRadius: 34).fill()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
