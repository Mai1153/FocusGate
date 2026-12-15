// Renders the app icon into an .iconset folder. Usage: swift make_icon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.23, yRadius: rect.width * 0.23)
    let gradient = NSGradient(colors: [NSColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1),
                                       NSColor(red: 0.85, green: 0.27, blue: 0.62, alpha: 1)])
    gradient?.draw(in: path, angle: -60)

    // Shield
    let w = rect.width * 0.50, h = rect.height * 0.60
    let cx = rect.midX, top = rect.midY + h * 0.5, bottom = rect.midY - h * 0.5
    let shield = NSBezierPath()
    shield.move(to: NSPoint(x: cx, y: top))
    shield.curve(to: NSPoint(x: cx + w / 2, y: top - h * 0.12), controlPoint1: NSPoint(x: cx + w * 0.2, y: top - h * 0.02), controlPoint2: NSPoint(x: cx + w * 0.4, y: top - h * 0.06))
    shield.curve(to: NSPoint(x: cx, y: bottom), controlPoint1: NSPoint(x: cx + w / 2, y: top - h * 0.6), controlPoint2: NSPoint(x: cx + w * 0.25, y: bottom + h * 0.12))
    shield.curve(to: NSPoint(x: cx - w / 2, y: top - h * 0.12), controlPoint1: NSPoint(x: cx - w * 0.25, y: bottom + h * 0.12), controlPoint2: NSPoint(x: cx - w / 2, y: top - h * 0.6))
    shield.curve(to: NSPoint(x: cx, y: top), controlPoint1: NSPoint(x: cx - w * 0.4, y: top - h * 0.06), controlPoint2: NSPoint(x: cx - w * 0.2, y: top - h * 0.02))
    shield.close()
    NSColor.white.withAlphaComponent(0.95).setFill()
    shield.fill()

    // Pause bars ("gate")
    let barW = w * 0.13, barH = h * 0.38
    let barY = rect.midY - barH * 0.5 + h * 0.03
    NSColor(red: 0.45, green: 0.30, blue: 0.85, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: cx - barW * 1.6, y: barY, width: barW, height: barH), xRadius: barW / 2, yRadius: barW / 2).fill()
    NSBezierPath(roundedRect: NSRect(x: cx + barW * 0.6, y: barY, width: barW, height: barH), xRadius: barW / 2, yRadius: barW / 2).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        if let data = render(base * scale) {
            try data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
        }
    }
}
print("Icon written to \(out)")
