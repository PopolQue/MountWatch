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
    ctx.interpolationQuality = .high

    // Standard macOS squircle inset
    let margin = s * 0.0975
    let rect = CGRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let corner = rect.width * 0.2237
    let squircle = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Subtle macOS drop shadow under the squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.032,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
    )
    ctx.setFillColor(CGColor(red: 0.12, green: 0.15, blue: 0.21, alpha: 1.0))
    ctx.addPath(squircle)
    ctx.fillPath()
    ctx.restoreGState()

    // Background dark graphite-slate gradient + radial studio highlight
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.17, green: 0.21, blue: 0.29, alpha: 1.0),
        CGColor(red: 0.08, green: 0.10, blue: 0.15, alpha: 1.0),
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.minY),
        options: []
    )

    let highlightColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.10),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
    ] as CFArray
    let highlightGradient = CGGradient(colorsSpace: colorSpace, colors: highlightColors, locations: [0.0, 1.0])!
    let highlightCenter = CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.18)
    ctx.drawRadialGradient(
        highlightGradient,
        startCenter: highlightCenter,
        startRadius: 0,
        endCenter: highlightCenter,
        endRadius: rect.width * 0.72,
        options: [.drawsAfterEndLocation]
    )

    // Crisp inner bevel stroke
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(squircle)
    ctx.strokePath()
    ctx.restoreGState()

    // Centerpiece SF Symbol: externaldrive.badge.checkmark
    let checkmarkColor = NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.48, alpha: 1.0)
    let driveColor = NSColor(calibratedRed: 0.94, green: 0.96, blue: 0.99, alpha: 0.98)

    let sizeConfig = NSImage.SymbolConfiguration(pointSize: rect.width * 0.44, weight: .medium)
    let colorConfig = NSImage.SymbolConfiguration(paletteColors: [checkmarkColor, driveColor])
    let config = sizeConfig.applying(colorConfig)

    if let symbol = NSImage(systemSymbolName: "externaldrive.badge.checkmark", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let symSize = symbol.size
        let maxW = rect.width * 0.68
        let maxH = rect.height * 0.62
        let scale = min(maxW / max(symSize.width, 1), maxH / max(symSize.height, 1))
        let drawW = symSize.width * scale
        let drawH = symSize.height * scale
        let drawRect = CGRect(
            x: rect.midX - drawW * 0.5,
            y: rect.midY - drawH * 0.5,
            width: drawW,
            height: drawH
        )

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.012),
            blur: s * 0.025,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35)
        )
        symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        ctx.restoreGState()
    } else {
        fputs("warning: failed to load SF Symbol externaldrive.badge.checkmark\n", stderr)
    }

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
