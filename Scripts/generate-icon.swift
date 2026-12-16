#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates Resources/AppIcon.icns following docs/DESIGN_SYSTEM.md.

struct IconSpec {
    let filename: String
    let pixelSize: Int
}

let specs: [IconSpec] = [
    IconSpec(filename: "icon_16x16.png", pixelSize: 16),
    IconSpec(filename: "icon_16x16@2x.png", pixelSize: 32),
    IconSpec(filename: "icon_32x32.png", pixelSize: 32),
    IconSpec(filename: "icon_32x32@2x.png", pixelSize: 64),
    IconSpec(filename: "icon_128x128.png", pixelSize: 128),
    IconSpec(filename: "icon_128x128@2x.png", pixelSize: 256),
    IconSpec(filename: "icon_256x256.png", pixelSize: 256),
    IconSpec(filename: "icon_256x256@2x.png", pixelSize: 512),
    IconSpec(filename: "icon_512x512.png", pixelSize: 512),
    IconSpec(filename: "icon_512x512@2x.png", pixelSize: 1024),
]

func srgbColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    return CGColor(colorSpace: space, components: [r / 255.0, g / 255.0, b / 255.0, a])!
}

func renderIcon(pixelSize: Int) -> CGImage {
    let width = pixelSize
    let height = pixelSize
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip coordinate system so (0, 0) is top-left in 1024x1024 master units.
    let scale = CGFloat(pixelSize) / 1024.0
    ctx.translateBy(x: 0, y: CGFloat(pixelSize))
    ctx.scaleBy(x: scale, y: -scale)

    // 1. Tile: 824x824 continuous-corner rounded rect at (100, 100), radius 185.
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Subtle macOS icon template drop shadow (exported once on larger sizes).
    ctx.saveGState()
    if pixelSize >= 64 {
        ctx.setShadow(
            offset: CGSize(width: 0, height: -18 * scale),
            blur: 28 * scale,
            color: srgbColor(0, 0, 0, 0.36)
        )
        ctx.addPath(tilePath)
        ctx.setFillColor(srgbColor(20, 24, 29, 1.0))
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Gradient fill #2B3139 -> #14181D
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let gradientColors = [
        srgbColor(0x2B, 0x31, 0x39),
        srgbColor(0x14, 0x18, 0x1D),
    ] as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: gradientColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 512, y: 100),
        end: CGPoint(x: 512, y: 924),
        options: []
    )

    // 4 px inset rim in white at 10% and top highlight arc at 18% (omitted at 16 and 32 px).
    if pixelSize > 32 {
        let insetRect = tileRect.insetBy(dx: 2, dy: 2)
        let rimPath = CGPath(roundedRect: insetRect, cornerWidth: 183, cornerHeight: 183, transform: nil)
        ctx.addPath(rimPath)
        ctx.setStrokeColor(srgbColor(255, 255, 255, 0.10))
        ctx.setLineWidth(4)
        ctx.strokePath()

        ctx.saveGState()
        ctx.clip(to: CGRect(x: 100, y: 100, width: 824, height: 180))
        ctx.addPath(rimPath)
        ctx.setStrokeColor(srgbColor(255, 255, 255, 0.18))
        ctx.setLineWidth(4)
        ctx.strokePath()
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // 2. Eye centerline path.
    let eyePath = CGMutablePath()
    eyePath.move(to: CGPoint(x: 214, y: 512))
    eyePath.addCurve(to: CGPoint(x: 512, y: 322), control1: CGPoint(x: 300, y: 376), control2: CGPoint(x: 407, y: 322))
    eyePath.addCurve(to: CGPoint(x: 810, y: 512), control1: CGPoint(x: 617, y: 322), control2: CGPoint(x: 724, y: 376))
    eyePath.addCurve(to: CGPoint(x: 512, y: 702), control1: CGPoint(x: 724, y: 648), control2: CGPoint(x: 617, y: 702))
    eyePath.addCurve(to: CGPoint(x: 214, y: 512), control1: CGPoint(x: 407, y: 702), control2: CGPoint(x: 300, y: 648))
    eyePath.closeSubpath()

    let emerald = srgbColor(0x54, 0xE5, 0xAE)
    let strokeWidth: CGFloat
    if pixelSize <= 16 {
        strokeWidth = 1.0 / scale
    } else if pixelSize <= 32 {
        strokeWidth = 2.0 / scale
    } else {
        strokeWidth = 52.0
    }

    ctx.addPath(eyePath)
    ctx.setStrokeColor(emerald)
    ctx.setLineWidth(strokeWidth)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // 3. Signal pupil centered at (512, 512), radius 97, inner graphite cutout radius 39 (omitted at <= 32 px).
    let pupilRadius: CGFloat = pixelSize <= 32 ? 104 : 97
    let pupilRect = CGRect(x: 512 - pupilRadius, y: 512 - pupilRadius, width: pupilRadius * 2, height: pupilRadius * 2)
    ctx.setFillColor(emerald)
    ctx.fillEllipse(in: pupilRect)

    if pixelSize > 32 {
        let innerRadius: CGFloat = 39
        let innerRect = CGRect(x: 512 - innerRadius, y: 512 - innerRadius, width: innerRadius * 2, height: innerRadius * 2)
        ctx.setFillColor(srgbColor(0x1C, 0x21, 0x27))
        ctx.fillEllipse(in: innerRect)
    }

    guard let image = ctx.makeImage() else {
        fatalError("Failed to make CGImage")
    }
    return image
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "KeepAwakeIconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

let fm = FileManager.default
let rootDir = URL(fileURLWithPath: fm.currentDirectoryPath)
let resourcesDir = rootDir.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let previewURL = resourcesDir.appendingPathComponent("AppIcon-512.png")

try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

for spec in specs {
    let image = renderIcon(pixelSize: spec.pixelSize)
    try savePNG(image, to: iconsetDir.appendingPathComponent(spec.filename))
    if spec.filename == "icon_256x256@2x.png" {
        try savePNG(image, to: previewURL)
    }
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(1)
}

try? fm.removeItem(at: iconsetDir)
print("Generated \(icnsURL.path) and \(previewURL.path)")
