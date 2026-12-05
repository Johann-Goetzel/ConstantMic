#!/usr/bin/env swift
import AppKit
import Foundation

// Generates a crisp native macOS AppIcon.icns directly in Swift using AppKit/CoreGraphics.
// Usage: swift scripts/generate-icon.swift <output-icns-path>

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]

func renderPNG(pixelSize: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let size = CGFloat(pixelSize)
    let inset = size * 0.08
    let cardRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let path = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.22, alpha: 1.0),
        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 1.0)
    ])!
    gradient.draw(in: path, angle: -90)

    NSColor.white.withAlphaComponent(0.12).setStroke()
    path.lineWidth = max(1.0, size * 0.012)
    path.stroke()

    let orange = NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.05, alpha: 1.0)
    let symbolConfig = NSImage.SymbolConfiguration(pointSize: size * 0.42, weight: .semibold)
        .applying(.init(paletteColors: [NSColor.white]))
    if let micSymbol = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig)
    {
        let origin = NSPoint(
            x: (size - micSymbol.size.width) / 2.0 - size * 0.03,
            y: (size - micSymbol.size.height) / 2.0
        )
        micSymbol.draw(in: NSRect(origin: origin, size: micSymbol.size))
    }

    // Vibrant orange privacy/status dot in the top-right corner
    let dotDiameter = size * 0.17
    let dotRect = NSRect(
        x: cardRect.maxX - dotDiameter - size * 0.12,
        y: cardRect.maxY - dotDiameter - size * 0.12,
        width: dotDiameter,
        height: dotDiameter
    )
    let glowRect = dotRect.insetBy(dx: -size * 0.035, dy: -size * 0.035)
    orange.withAlphaComponent(0.32).setFill()
    NSBezierPath(ovalIn: glowRect).fill()

    orange.setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode \(pixelSize)x\(pixelSize) PNG\n", stderr)
        exit(1)
    }
    return data
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

// Standard macOS ICNS PNG entry types covering 16pt..512pt @1x and @2x.
let entries: [(String, Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("icp6", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var pngCache: [Int: Data] = [:]
var body = Data()

for (ostype, pixelSize) in entries {
    let pngData = pngCache[pixelSize] ?? {
        let rendered = renderPNG(pixelSize: pixelSize)
        pngCache[pixelSize] = rendered
        return rendered
    }()
    body.append(contentsOf: ostype.utf8)
    appendUInt32BE(UInt32(8 + pngData.count), to: &body)
    body.append(pngData)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputPath))
