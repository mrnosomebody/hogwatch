// Draws the app icon: swift tools/icon.swift <folder.iconset>
import AppKit

let folder = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let plate = NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(red: 0.20, green: 0.22, blue: 0.28, alpha: 1), ending: NSColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1))!.draw(in: plate, angle: -90)
    // One process among the others takes everything.
    let bars: [CGFloat] = [0.16, 0.26, 0.52, 0.20]
    for (i, h) in bars.enumerated() {
        (i == 2 ? NSColor(red: 1.0, green: 0.36, blue: 0.25, alpha: 1) : NSColor(red: 0.45, green: 0.62, blue: 0.95, alpha: 1)).setFill()
        let r = NSRect(x: s * (0.225 + CGFloat(i) * 0.145), y: s * 0.24, width: s * 0.105, height: s * h)
        NSBezierPath(roundedRect: r, xRadius: s * 0.03, yRadius: s * 0.03).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}
