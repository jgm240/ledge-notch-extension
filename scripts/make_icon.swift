// Draws Ledge's app icon (original artwork, no system symbols). Usage: swift scripts/make_icon.swift assets
import AppKit

func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func draw(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    // Tile
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let outline = CGPath(roundedRect: tile, cornerWidth: 190, cornerHeight: 190, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.35))
    c.addPath(outline); c.setFillColor(color(0.2, 0.1, 0.45)); c.fillPath()
    c.restoreGState()
    c.addPath(outline); c.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [color(0.31, 0.89, 1), color(0.58, 0.47, 1), color(1, 0.42, 0.78)] as CFArray,
                              locations: [0, 0.52, 1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 924, y: 924), options: [])

    // The extension hanging from the top edge, with flared corners.
    let top: CGFloat = 924, bottom: CGFloat = 506, left: CGFloat = 214, right: CGFloat = 810, flare: CGFloat = 62, r: CGFloat = 116
    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: left - flare, y: top))
    notch.addQuadCurve(to: CGPoint(x: left, y: top - flare), control: CGPoint(x: left, y: top))
    notch.addLine(to: CGPoint(x: left, y: bottom + r))
    notch.addQuadCurve(to: CGPoint(x: left + r, y: bottom), control: CGPoint(x: left, y: bottom))
    notch.addLine(to: CGPoint(x: right - r, y: bottom))
    notch.addQuadCurve(to: CGPoint(x: right, y: bottom + r), control: CGPoint(x: right, y: bottom))
    notch.addLine(to: CGPoint(x: right, y: top - flare))
    notch.addQuadCurve(to: CGPoint(x: right + flare, y: top), control: CGPoint(x: right, y: top))
    notch.closeSubpath()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -22), blur: 46, color: color(0, 0, 0, 0.45))
    c.addPath(notch); c.setFillColor(color(0.02, 0.02, 0.04)); c.fillPath()
    c.restoreGState()

    // Three widgets inside it.
    let tiles: [(CGFloat, CGColor)] = [(268, color(1, 0.42, 0.78)), (436, color(0.58, 0.47, 1)), (604, color(0.31, 0.89, 1))]
    for (x, tint) in tiles {
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: 584, width: 152, height: 152), cornerWidth: 46, cornerHeight: 46, transform: nil))
        c.setFillColor(tint); c.fillPath()
    }
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = out.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(pixels: size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(pixels: size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try draw(pixels: 1024).write(to: out.appendingPathComponent("icon.png"))
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
