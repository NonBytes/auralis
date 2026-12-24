#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path> [master-png-path]\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let masterImagePath = CommandLine.arguments.count >= 3
    ? CommandLine.arguments[2]
    : rootDir.appendingPathComponent("Resources/AppIcon-Master.png").path

let masterCGImage: CGImage? = {
    guard FileManager.default.fileExists(atPath: masterImagePath),
          let nsImg = NSImage(contentsOfFile: masterImagePath) else { return nil }
    var rect = NSRect(origin: .zero, size: nsImg.size)
    return nsImg.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}()

let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("auralis-icon-\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

func renderIcon(pixelSize: Int) -> Data {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Standard macOS icon squircle inset (~9.6% margin on each side)
    let inset = size * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft macOS dock drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.015),
        blur: size * 0.036,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to rounded squircle and draw Auralis Vinyl & Waveform master artwork
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    if let master = masterCGImage {
        // Draw slightly inset/fitted cleanly inside the squircle so vinyl edge breathes nicely
        ctx.draw(master, in: cardRect)
    } else {
        // Fallback dark obsidian gradient + crimson ring
        let bgColors = [
            CGColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 1.0),
            CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1.0)
        ] as CFArray
        if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                bgGrad,
                start: CGPoint(x: size * 0.5, y: cardRect.maxY),
                end: CGPoint(x: size * 0.5, y: cardRect.minY),
                options: []
            )
        }
    }

    // Crisp subtle glass inner specular border matching modern macOS icons
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(max(1.0, size * 0.011))
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else {
        fatalError("Failed to make CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return pngData
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in entries {
    let data = renderIcon(pixelSize: px)
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputIcnsPath]
try proc.run()
proc.waitUntilExit()

if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}

print("Generated Auralis icon at \(outputIcnsPath)")
