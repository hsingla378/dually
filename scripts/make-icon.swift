// Draws Dually's app icon (three mixer faders on a rounded square) into an .iconset folder.
// Usage: swift scripts/make-icon.swift <output.iconset>, then iconutil -c icns <output.iconset>.
// Kept as code so the icon is reproducible and needs no design tools or third-party assets.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels)
    // macOS icon grid: the shape is ~80% of the canvas, centred.
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225

    // Shadow under the body.
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    let path = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
    NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.16, alpha: 1).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Background gradient: deep indigo to teal.
    NSGradient(colors: [NSColor(calibratedRed: 0.17, green: 0.16, blue: 0.42, alpha: 1),
                        NSColor(calibratedRed: 0.05, green: 0.42, blue: 0.52, alpha: 1)])!
        .draw(in: path, angle: -60)

    // Three faders.
    let trackWidth = body.width * 0.07
    let knobSize = NSSize(width: body.width * 0.2, height: body.width * 0.11)
    let top = body.maxY - body.height * 0.18
    let bottom = body.minY + body.height * 0.18
    let levels: [CGFloat] = [0.38, 0.78, 0.56]
    for (i, level) in levels.enumerated() {
        let x = body.minX + body.width * (0.27 + 0.23 * CGFloat(i))
        let track = NSRect(x: x - trackWidth / 2, y: bottom, width: trackWidth, height: top - bottom)
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: track, xRadius: trackWidth / 2, yRadius: trackWidth / 2).fill()
        let y = bottom + (top - bottom) * level
        let lit = NSRect(x: track.minX, y: bottom, width: trackWidth, height: y - bottom)
        NSColor(calibratedRed: 0.55, green: 0.95, blue: 0.85, alpha: 0.95).setFill()
        NSBezierPath(roundedRect: lit, xRadius: trackWidth / 2, yRadius: trackWidth / 2).fill()
        let knob = NSRect(x: x - knobSize.width / 2, y: y - knobSize.height / 2, width: knobSize.width, height: knobSize.height)
        NSGraphicsContext.saveGraphicsState()
        let knobShadow = NSShadow()
        knobShadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        knobShadow.shadowBlurRadius = s * 0.012
        knobShadow.shadowOffset = NSSize(width: 0, height: -s * 0.006)
        knobShadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: knob, xRadius: knobSize.height * 0.35, yRadius: knobSize.height * 0.35).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try render(pixels: points * scale).write(to: output.appendingPathComponent(name))
}
print(output.path)
