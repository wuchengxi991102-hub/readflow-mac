import AppKit
import CoreGraphics
import Foundation

// Renders a pastel French Macaron gradient squircle app icon:
// Sakura Pink -> Taro Lavender -> Pistachio Mint with a creamy white page card,
// soft lemon-yellow highlight strip, and rose-pink play dot.

let outIcnsPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".build/AppIcon.icns"
let tmpIconset = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("ReadFlow-\(UUID().uuidString).iconset")

try FileManager.default.createDirectory(at: tmpIconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpIconset) }

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    let inset = s * 0.08
    let squircleRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = squircleRect.width * 0.225
    let path = NSBezierPath(roundedRect: squircleRect, xRadius: radius, yRadius: radius)

    // Soft pastel Macaron 3-stop diagonal gradient: Sakura Pink -> Taro Lavender -> Mint
    ctx.saveGState()
    path.addClip()
    let gradColors = [
        NSColor(srgbRed: 0.980, green: 0.831, blue: 0.878, alpha: 1.0).cgColor, // #FAD4E0 Sakura
        NSColor(srgbRed: 0.898, green: 0.863, blue: 0.980, alpha: 1.0).cgColor, // #E5DCFA Lavender
        NSColor(srgbRed: 0.831, green: 0.953, blue: 0.910, alpha: 1.0).cgColor, // #D4F3E8 Mint
    ] as CFArray
    if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            g,
            start: CGPoint(x: squircleRect.minX, y: squircleRect.maxY),
            end: CGPoint(x: squircleRect.maxX, y: squircleRect.minY),
            options: []
        )
    }

    // Creamy white floating page card inside icon
    let pageRect = CGRect(x: s * 0.22, y: s * 0.20, width: s * 0.56, height: s * 0.60)
    let pagePath = NSBezierPath(roundedRect: pageRect, xRadius: s * 0.085, yRadius: s * 0.085)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.045, color: NSColor(srgbRed: 0.42, green: 0.34, blue: 0.52, alpha: 0.18).cgColor)
    NSColor(srgbRed: 0.996, green: 0.992, blue: 0.984, alpha: 0.96).setFill()
    pagePath.fill()
    ctx.restoreGState()

    // Minimalist pastel reading lines
    let leftX = s * 0.305
    let lineH = s * 0.056
    let lineR = lineH * 0.5

    // Line 1 (soft mauve-gray)
    NSColor(srgbRed: 0.82, green: 0.79, blue: 0.87, alpha: 0.75).setFill()
    NSBezierPath(roundedRect: CGRect(x: leftX, y: s * 0.625, width: s * 0.32, height: lineH), xRadius: lineR, yRadius: lineR).fill()

    // Active lemon-yellow highlight strip + dark cocoa line
    let hlRect = CGRect(x: leftX - s * 0.03, y: s * 0.455, width: s * 0.45, height: s * 0.125)
    NSColor(srgbRed: 0.992, green: 0.902, blue: 0.467, alpha: 0.62).setFill()
    NSBezierPath(roundedRect: hlRect, xRadius: s * 0.032, yRadius: s * 0.032).fill()

    NSColor(srgbRed: 0.31, green: 0.27, blue: 0.36, alpha: 0.85).setFill()
    NSBezierPath(roundedRect: CGRect(x: leftX + s * 0.01, y: s * 0.490, width: s * 0.36, height: lineH), xRadius: lineR, yRadius: lineR).fill()

    // Line 3 (soft mauve-gray)
    NSColor(srgbRed: 0.82, green: 0.79, blue: 0.87, alpha: 0.65).setFill()
    NSBezierPath(roundedRect: CGRect(x: leftX, y: s * 0.325, width: s * 0.26, height: lineH), xRadius: lineR, yRadius: lineR).fill()

    // Rose-pink play accent badge on bottom right of page
    let badgeSize = s * 0.19
    let badgeRect = CGRect(x: s * 0.61, y: s * 0.22, width: badgeSize, height: badgeSize)
    NSColor(srgbRed: 0.976, green: 0.706, blue: 0.788, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: badgeRect).fill()

    let tri = NSBezierPath()
    let cx = badgeRect.midX + s * 0.008
    let cy = badgeRect.midY
    let tr = badgeSize * 0.25
    tri.move(to: CGPoint(x: cx - tr * 0.75, y: cy + tr))
    tri.line(to: CGPoint(x: cx + tr * 1.05, y: cy))
    tri.line(to: CGPoint(x: cx - tr * 0.75, y: cy - tr))
    tri.close()
    NSColor(srgbRed: 0.412, green: 0.141, blue: 0.220, alpha: 1.0).setFill()
    tri.fill()

    ctx.restoreGState()

    // Delicate white glass rim
    NSColor(white: 1.0, alpha: 0.45).setStroke()
    path.lineWidth = max(1.0, s * 0.012)
    path.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

for (px, filename) in specs {
    let data = renderIcon(size: px)
    try data.write(to: tmpIconset.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset.path, "-o", outIcnsPath]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated Macaron icon: \(outIcnsPath)")
