// 앱 아이콘(.iconset)을 그린다. 사용: swift Scripts/make_icon.swift build/AppIcon.iconset
import AppKit

let outDir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let blue = NSColor(red: 0.19, green: 0.51, blue: 0.96, alpha: 1)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.18)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -8 * s)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s),
                 xRadius: 185 * s, yRadius: 185 * s).fill()
    NSGraphicsContext.restoreGraphicsState()

    for (i, done) in [true, false, false].enumerated() {
        let cy = (690 - CGFloat(i) * 180) * s
        let r = 48 * s
        let circle = NSRect(x: 260 * s - r, y: cy - r, width: 2 * r, height: 2 * r)
        if done {
            blue.setFill()
            NSBezierPath(ovalIn: circle).fill()
            let check = NSBezierPath()
            check.move(to: NSPoint(x: 238 * s, y: cy + 1 * s))
            check.line(to: NSPoint(x: 255 * s, y: cy - 16 * s))
            check.line(to: NSPoint(x: 284 * s, y: cy + 18 * s))
            check.lineWidth = 14 * s
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
        } else {
            let ring = NSBezierPath(ovalIn: circle.insetBy(dx: 7 * s, dy: 7 * s))
            ring.lineWidth = 13 * s
            NSColor(white: 0.74, alpha: 1).setStroke()
            ring.stroke()
        }
        let width: CGFloat = done ? 300 : (i == 1 ? 420 : 340)
        (done ? NSColor(white: 0.87, alpha: 1) : NSColor(white: 0.22, alpha: 1)).setFill()
        NSBezierPath(roundedRect: NSRect(x: 350 * s, y: cy - 19 * s, width: width * s, height: 38 * s),
                     xRadius: 19 * s, yRadius: 19 * s).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(base)x\(base).png"))
    try render(base * 2).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(base)x\(base)@2x.png"))
}
