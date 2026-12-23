// Draws the app icon: an infinity loop on a warm tile. Usage: swift make-icon.swift out.iconset
import AppKit
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale, s = CGFloat(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let tile = NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18)
        NSGradient(starting: NSColor(srgbRed: 1, green: 0.56, blue: 0.3, alpha: 1), ending: NSColor(srgbRed: 0.82, green: 0.22, blue: 0.2, alpha: 1))!.draw(in: tile, angle: -70)
        let loop = NSBezierPath()
        for i in 0...200 {
            let t = CGFloat(i) / 200 * 2 * .pi, d = 1 + sin(t) * sin(t)
            let p = NSPoint(x: s * (0.5 + 0.28 * cos(t) / d), y: s * (0.5 + 0.36 * sin(t) * cos(t) / d))
            i == 0 ? loop.move(to: p) : loop.line(to: p)
        }
        loop.close(); loop.lineWidth = s * 0.075; loop.lineJoinStyle = .round
        NSColor.white.setStroke(); loop.stroke()
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
