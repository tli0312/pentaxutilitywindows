// make-icon.swift — draws the app icon into an .iconset folder.
// Run by build-app.sh:  swift scripts/make-icon.swift build/AppIcon.iconset

import AppKit

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func circle(center: NSPoint, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}

func renderIcon(pixels: Int) -> Data? {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { return nil }
    bitmap.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

    let s = CGFloat(pixels)
    let inset = s * 0.1
    let body = NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset),
                            xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(white: 0.24, alpha: 1), ending: NSColor(white: 0.04, alpha: 1))?.draw(in: body, angle: -90)

    // A lens: silver ring, black barrel, blue glass with a highlight.
    let c = NSPoint(x: s / 2, y: s / 2)
    NSColor(white: 0.78, alpha: 1).setFill()
    circle(center: c, radius: s * 0.27).fill()
    NSColor(white: 0.07, alpha: 1).setFill()
    circle(center: c, radius: s * 0.225).fill()
    NSColor(calibratedRed: 0.10, green: 0.46, blue: 0.40, alpha: 1).setFill()
    circle(center: c, radius: s * 0.14).fill()
    NSColor(white: 1, alpha: 0.55).setFill()
    circle(center: NSPoint(x: c.x - s * 0.05, y: c.y + s * 0.05), radius: s * 0.035).fill()

    // A USB cable leaving the bottom edge.
    let cable = NSBezierPath()
    cable.move(to: NSPoint(x: c.x, y: c.y - s * 0.27))
    cable.curve(to: NSPoint(x: s * 0.80, y: s * 0.02),
                controlPoint1: NSPoint(x: c.x, y: s * 0.10),
                controlPoint2: NSPoint(x: s * 0.70, y: s * 0.16))
    cable.lineWidth = s * 0.035
    cable.lineCapStyle = .round
    NSColor(white: 0.85, alpha: 1).setStroke()
    cable.stroke()

    // Red "live" dot for tethering.
    NSColor(calibratedRed: 0.92, green: 0.22, blue: 0.16, alpha: 1).setFill()
    circle(center: NSPoint(x: s * 0.74, y: s * 0.74), radius: s * 0.045).fill()

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let data = renderIcon(pixels: base * scale) else {
            FileHandle.standardError.write("could not draw \(name)\n".data(using: .utf8)!)
            exit(1)
        }
        try data.write(to: outputDirectory.appendingPathComponent(name))
    }
}
