// Renders the CleanSlate app icon into icon/AppIcon.iconset, then build.sh runs iconutil.
// Usage: swift icon/make_icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: 824/1024 body, centred, with soft drop shadow
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset * 1.15, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let path = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.set()
    NSColor.black.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Fresh teal → blue gradient
    NSGradient(colors: [NSColor(srgbRed: 0.20, green: 0.85, blue: 0.80, alpha: 1),
                        NSColor(srgbRed: 0.13, green: 0.45, blue: 0.95, alpha: 1)])!
        .draw(in: path, angle: -60)

    // Glossy "wiped" streak across the top-left
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    let streak = NSBezierPath()
    streak.move(to: NSPoint(x: body.minX, y: body.maxY - body.height * 0.18))
    streak.line(to: NSPoint(x: body.minX + body.width * 0.55, y: body.maxY))
    streak.line(to: NSPoint(x: body.minX + body.width * 0.80, y: body.maxY))
    streak.line(to: NSPoint(x: body.minX, y: body.maxY - body.height * 0.48))
    streak.close()
    NSColor.white.withAlphaComponent(0.16).setFill(); streak.fill()
    NSGraphicsContext.restoreGraphicsState()

    func symbol(_ name: String, pt: CGFloat, weight: NSFont.Weight, at center: NSPoint, alpha: CGFloat = 1) {
        let cfg = NSImage.SymbolConfiguration(pointSize: pt, weight: weight)
            .applying(.init(paletteColors: [NSColor.white.withAlphaComponent(alpha)]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) else { return }
        let r = NSRect(x: center.x - img.size.width / 2, y: center.y - img.size.height / 2,
                       width: img.size.width, height: img.size.height)
        img.draw(in: r)
    }

    // Keyboard, with sparkles
    symbol("keyboard", pt: s * 0.36, weight: .medium,
           at: NSPoint(x: body.midX, y: body.midY - body.height * 0.06))
    symbol("sparkle", pt: s * 0.15, weight: .semibold,
           at: NSPoint(x: body.maxX - body.width * 0.24, y: body.maxY - body.height * 0.22))
    symbol("sparkle", pt: s * 0.075, weight: .semibold,
           at: NSPoint(x: body.maxX - body.width * 0.40, y: body.maxY - body.height * 0.14), alpha: 0.85)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon/AppIcon.iconset")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: dir.deletingLastPathComponent().appendingPathComponent("icon-1024.png"))
print("Wrote \(dir.path)")
