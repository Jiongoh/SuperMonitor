#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("supermonitor-icon-\(UUID().uuidString)")
let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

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
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        NSGraphicsContext.restoreGraphicsState()
        return Data()
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS standard icon inset (~10% padding) + continuous squircle background
    let pad = s * 0.095
    let box = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let corner = box.width * 0.225
    let squircle = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Deep obsidian dark backdrop
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgColors = [
        NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.11, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.03, green: 0.03, blue: 0.04, alpha: 1).cgColor
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(bgGrad, start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY), options: [])
    }

    // Subtle multi-color ambient glow behind the central orb
    let center = CGPoint(x: s / 2, y: s / 2)
    let orbR = box.width * 0.34

    let quadrantColors: [(CGColor, CGFloat, CGFloat)] = [
        (NSColor(calibratedRed: 0.06, green: 0.73, blue: 0.51, alpha: 0.95).cgColor, 0, .pi / 2),       // Codex emerald
        (NSColor(calibratedRed: 0.88, green: 0.48, blue: 0.37, alpha: 0.95).cgColor, .pi / 2, .pi),     // Claude terracotta
        (NSColor(calibratedRed: 0.38, green: 0.65, blue: 0.98, alpha: 0.95).cgColor, .pi, 1.5 * .pi),   // Gemini azure
        (NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.02, alpha: 0.95).cgColor, 1.5 * .pi, 2 * .pi) // Antigravity gold/Google
    ]

    // Soft glowing colored arcs around the pure black inner orb
    ctx.saveGState()
    ctx.setLineCap(.round)
    for (color, startA, endA) in quadrantColors {
        let gap: CGFloat = 0.14
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.035, color: color)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(s * 0.026)
        ctx.addArc(center: center, radius: orbR, startAngle: startA + gap, endAngle: endA - gap, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // Pure black inner dial
    let innerR = orbR * 0.84
    ctx.setFillColor(NSColor(calibratedRed: 0.03, green: 0.03, blue: 0.04, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))

    // 4 crisp subtle cross dividers
    ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.18).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.0045))
    let hubR = orbR * 0.23
    for i in 0..<4 {
        let a = CGFloat(i) * (.pi / 2)
        ctx.move(to: CGPoint(x: center.x + cos(a) * hubR, y: center.y + sin(a) * hubR))
        ctx.addLine(to: CGPoint(x: center.x + cos(a) * innerR, y: center.y + sin(a) * innerR))
    }
    ctx.strokePath()

    // 4 luminous micro dots in each quadrant center
    let dotR = s * 0.026
    let orbitR = orbR * 0.54
    for (idx, item) in quadrantColors.enumerated() {
        let midA = CGFloat(idx) * (.pi / 2) + (.pi / 4)
        let pt = CGPoint(x: center.x + cos(midA) * orbitR, y: center.y + sin(midA) * orbitR)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.02, color: item.0)
        ctx.setFillColor(NSColor(white: 0.97, alpha: 0.95).cgColor)
        ctx.fillEllipse(in: CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2))
        ctx.restoreGState()
    }

    // Center dark hub + ring
    ctx.setFillColor(NSColor(calibratedRed: 0.02, green: 0.02, blue: 0.03, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2))
    ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.35).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.005))
    ctx.strokeEllipse(in: CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2))

    ctx.restoreGState()

    // Crisp Apple glass outer rim highlight
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.20).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.006))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:]) ?? Data()
}

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    let png = renderIcon(size: px)
    try png.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
