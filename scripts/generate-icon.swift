#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resourcesDir = rootDir.appendingPathComponent("Resources", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let iconsetDir = rootDir.appendingPathComponent(".build/MountWatch.iconset", isDirectory: true)

try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    let nsContext = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsContext
    let ctx = nsContext.cgContext

    let s = CGFloat(pixelSize)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS squircle inset (standard ~10% margin)
    let margin = s * 0.08
    let rect = CGRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let corner = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Background gradient (deep slate -> indigo)
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.13, green: 0.19, blue: 0.30, alpha: 1.0),
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.minY),
        options: []
    )

    // Subtle top rim highlight
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.addPath(squircle)
    ctx.strokePath()
    ctx.restoreGState()

    // External drive enclosure silhouette
    let driveW = rect.width * 0.64
    let driveH = rect.height * 0.56
    let driveX = rect.midX - driveW / 2
    let driveY = rect.midY - driveH / 2
    let driveRect = CGRect(x: driveX, y: driveY, width: driveW, height: driveH)
    let drivePath = CGPath(
        roundedRect: driveRect,
        cornerWidth: rect.width * 0.09,
        cornerHeight: rect.width * 0.09,
        transform: nil
    )

    ctx.saveGState()
    ctx.setFillColor(CGColor(red: 0.94, green: 0.96, blue: 0.99, alpha: 0.94))
    ctx.addPath(drivePath)
    ctx.fillPath()
    ctx.restoreGState()

    // Drive bottom slot bar
    let slotW = driveW * 0.62
    let slotH = max(2.0, driveH * 0.11)
    let slotRect = CGRect(
        x: driveRect.midX - slotW / 2,
        y: driveRect.minY + driveH * 0.14,
        width: slotW,
        height: slotH
    )
    let slotPath = CGPath(roundedRect: slotRect, cornerWidth: slotH / 2, cornerHeight: slotH / 2, transform: nil)
    ctx.setFillColor(CGColor(red: 0.16, green: 0.22, blue: 0.32, alpha: 0.22))
    ctx.addPath(slotPath)
    ctx.fillPath()

    // Emerald activity pulse waveform across the drive face
    let waveY = driveRect.minY + driveH * 0.57
    let waveLeft = driveRect.minX + driveW * 0.14
    let waveRight = driveRect.maxX - driveW * 0.14
    let span = waveRight - waveLeft

    let wave = CGMutablePath()
    wave.move(to: CGPoint(x: waveLeft, y: waveY))
    wave.addLine(to: CGPoint(x: waveLeft + span * 0.25, y: waveY))
    wave.addLine(to: CGPoint(x: waveLeft + span * 0.37, y: waveY + driveH * 0.20))
    wave.addLine(to: CGPoint(x: waveLeft + span * 0.52, y: waveY - driveH * 0.20))
    wave.addLine(to: CGPoint(x: waveLeft + span * 0.65, y: waveY + driveH * 0.09))
    wave.addLine(to: CGPoint(x: waveLeft + span * 0.76, y: waveY))
    wave.addLine(to: CGPoint(x: waveRight, y: waveY))

    ctx.setStrokeColor(CGColor(red: 0.10, green: 0.72, blue: 0.45, alpha: 1.0))
    ctx.setLineWidth(max(1.5, s * 0.042))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(wave)
    ctx.strokePath()

    // Status LED dot on top-right of drive
    let ledRadius = max(1.5, s * 0.028)
    let ledCenter = CGPoint(
        x: driveRect.maxX - driveW * 0.16,
        y: driveRect.maxY - driveH * 0.18
    )
    ctx.setFillColor(CGColor(red: 0.10, green: 0.75, blue: 0.48, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(
        x: ledCenter.x - ledRadius,
        y: ledCenter.y - ledRadius,
        width: ledRadius * 2,
        height: ledRadius * 2
    ))

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(name: String, size: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for spec in specs {
    let rep = renderIcon(pixelSize: spec.size)
    let pngData = rep.representation(using: .png, properties: [:])!
    try pngData.write(to: iconsetDir.appendingPathComponent(spec.name))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icnsURL.path, iconsetDir.path]
try iconutil.run()
iconutil.waitUntilExit()

guard iconutil.terminationStatus == 0 else {
    fputs("error: iconutil failed with status \(iconutil.terminationStatus)\n", stderr)
    exit(1)
}

try? FileManager.default.removeItem(at: iconsetDir)
print("Generated \(icnsURL.path)")
