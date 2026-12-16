#!/usr/bin/env swift
import AppKit

// Regenerates Resources/AppIcon.icns and Resources/MenuBarIcon.png.
// Usage: swift scripts/generate-icons.swift   (run from anywhere; paths resolve from the repository root)

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let root = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appendingPathComponent("Resources")
let work = root.appendingPathComponent(".build/icon")
let iconset = work.appendingPathComponent("AppIcon.iconset")

func makeBitmap(pixels: Int) -> (NSBitmapImageRep, NSGraphicsContext) {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Could not allocate a \(pixels)px bitmap")
    }
    rep.size = NSSize(width: pixels, height: pixels)
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Could not create a bitmap graphics context")
    }
    return (rep, context)
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "WiFiSwitchIcons", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try data.write(to: url, options: .atomic)
}

func drawWifiGlyph(
    in rect: NSRect,
    centerYFraction: CGFloat,
    radii: [CGFloat],
    dotRadius: CGFloat,
    lineWidth: CGFloat,
    color: NSColor,
    includeDot: Bool = true
) {
    let center = NSPoint(x: rect.midX, y: rect.minY + rect.height * centerYFraction)
    let base = min(rect.width, rect.height)
    color.setStroke()
    color.setFill()

    for fraction in radii {
        let arc = NSBezierPath()
        arc.appendArc(
            withCenter: center,
            radius: base * fraction,
            startAngle: 42,
            endAngle: 138,
            clockwise: false
        )
        arc.lineWidth = base * lineWidth
        arc.lineCapStyle = .round
        arc.stroke()
    }

    if includeDot {
        let r = base * dotRadius
        let dot = NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        dot.fill()
    }
}

/// Draws the bookmark part of the icon: a saved Wi-Fi profile that the user can return to.
func drawBookmark(in rect: NSRect, notchDepth: CGFloat, color: NSColor) {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: rect.minX, y: rect.maxY))
    path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
    path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
    path.line(to: NSPoint(x: rect.midX, y: rect.minY + notchDepth))
    path.line(to: NSPoint(x: rect.minX, y: rect.minY))
    path.close()
    path.lineJoinStyle = .round
    path.lineWidth = rect.width * 0.18
    color.setFill()
    color.setStroke()
    path.fill()
    path.stroke()
}

func drawAppIcon(pixels: Int) -> NSBitmapImageRep {
    let (rep, context) = makeBitmap(pixels: pixels)
    let s = CGFloat(pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context

    let tile = NSRect(x: s * 0.06, y: s * 0.055, width: s * 0.88, height: s * 0.88)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: s * 0.20, yRadius: s * 0.20)

    // Soft drop shadow, as in a standard macOS app icon.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = s * 0.030
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.018)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.set()
    NSColor(calibratedRed: 0.05, green: 0.25, blue: 0.70, alpha: 1).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Blue gradient tile.
    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    let top = NSColor(calibratedRed: 0.16, green: 0.55, blue: 1.00, alpha: 1)
    let bottom = NSColor(calibratedRed: 0.035, green: 0.24, blue: 0.72, alpha: 1)
    if let gradient = NSGradient(starting: top, ending: bottom) {
        gradient.draw(in: tile, angle: -90)
    } else {
        top.setFill()
        tile.fill()
    }

    // Subtle glass highlight in the upper-left corner.
    let highlight = NSBezierPath(ovalIn: NSRect(x: s * -0.05, y: s * 0.55, width: s * 0.85, height: s * 0.58))
    NSColor.white.withAlphaComponent(0.10).setFill()
    highlight.fill()
    NSGraphicsContext.restoreGraphicsState()

    // White Wi-Fi glyph. The toggle below carries the "switch" action; the bookmark
    // inside its track carries "remember this network".
    let glyphRect = NSRect(x: 0, y: 0, width: s, height: s)
    drawWifiGlyph(
        in: glyphRect,
        centerYFraction: 0.575,
        radii: [0.272, 0.186, 0.104],
        dotRadius: 0.048,
        lineWidth: 0.056,
        color: .white
    )

    // Toggle track: remembered profile (bookmark) on the left, active switch knob on the right.
    let trackRect = NSRect(x: s * 0.255, y: s * 0.190, width: s * 0.490, height: s * 0.195)
    let trackPath = NSBezierPath(
        roundedRect: trackRect,
        xRadius: trackRect.height / 2,
        yRadius: trackRect.height / 2
    )

    NSGraphicsContext.saveGraphicsState()
    let trackShadow = NSShadow()
    trackShadow.shadowBlurRadius = s * 0.026
    trackShadow.shadowOffset = NSSize(width: 0, height: -s * 0.016)
    trackShadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
    trackShadow.set()
    NSColor.white.setFill()
    trackPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.setFill()
    trackPath.fill()

    let bookmarkRect = NSRect(x: s * 0.358, y: s * 0.220, width: s * 0.072, height: s * 0.120)
    drawBookmark(
        in: bookmarkRect,
        notchDepth: s * 0.033,
        color: NSColor(calibratedRed: 0.99, green: 0.67, blue: 0.13, alpha: 1)
    )

    let knobRadius = s * 0.068
    let knobCenter = NSPoint(
        x: trackRect.maxX - knobRadius - s * 0.023,
        y: trackRect.midY
    )
    let knob = NSBezierPath(ovalIn: NSRect(
        x: knobCenter.x - knobRadius,
        y: knobCenter.y - knobRadius,
        width: knobRadius * 2,
        height: knobRadius * 2
    ))
    NSColor(calibratedRed: 0.08, green: 0.78, blue: 0.50, alpha: 1).setFill()
    knob.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func drawMenuBarIcon(pixels: Int) -> NSBitmapImageRep {
    let (rep, context) = makeBitmap(pixels: pixels)
    let s = CGFloat(pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    // Wi-Fi arcs + a monochrome toggle below: readable at 18pt even without colour.
    drawWifiGlyph(
        in: NSRect(x: 0, y: 0, width: s, height: s),
        centerYFraction: 0.542,
        radii: [0.306, 0.206, 0.112],
        dotRadius: 0.052,
        lineWidth: 0.078,
        color: .white
    )

    let trackRect = NSRect(x: s * 0.167, y: s * 0.112, width: s * 0.667, height: s * 0.224)
    let track = NSBezierPath(
        roundedRect: trackRect,
        xRadius: trackRect.height / 2,
        yRadius: trackRect.height / 2
    )
    track.lineWidth = s * 0.058
    track.lineCapStyle = .round
    NSColor.white.setStroke()
    track.stroke()

    let knobRadius = s * 0.055
    let knobCenter = NSPoint(x: trackRect.maxX - trackRect.height / 2, y: trackRect.midY)
    let knob = NSBezierPath(ovalIn: NSRect(
        x: knobCenter.x - knobRadius,
        y: knobCenter.y - knobRadius,
        width: knobRadius * 2,
        height: knobRadius * 2
    ))
    NSColor.white.setFill()
    knob.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)

// Each entry is (pixel size, iconset filename). macOS's iconutil expects all ten.
let variants: [(Int, String)] = [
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

for (pixels, name) in variants {
    let rep = drawAppIcon(pixels: pixels)
    try writePNG(rep, to: iconset.appendingPathComponent(name))
}

// 36px @2x template for an 18pt menu bar image. The PNG itself stores the alpha mask;
// NSImage.isTemplate is applied when the app loads it.
let menuIcon = drawMenuBarIcon(pixels: 36)
try writePNG(menuIcon, to: resources.appendingPathComponent("MenuBarIcon.png"))

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(process.terminationStatus)")
}

print("Generated \(resources.appendingPathComponent("AppIcon.icns").path)")
print("Generated \(resources.appendingPathComponent("MenuBarIcon.png").path)")
