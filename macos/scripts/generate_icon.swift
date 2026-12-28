#!/usr/bin/env swift
import AppKit
import CoreText
import Foundation
import SwiftUI

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir> [--doc [APK|APKS|XAPK]]\n", stderr)
    exit(1)
}

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1])
let documentFormat = CommandLine.arguments.firstIndex(of: "--doc").map { index in
    CommandLine.arguments.dropFirst(index + 1).first ?? "APK"
}
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func loadAppArtwork() -> CGImage {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/AppIcon.png")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == image.height else {
        fputs("Expected a square app icon at \(url.path)\n", stderr)
        exit(1)
    }
    return image
}

func renderIcon(size: Int, artwork: CGImage) -> Data? {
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
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    let canvas = CGRect(x: 0, y: 0, width: s, height: s)
    if let documentFormat {
        drawDocumentIcon(in: ctx, artwork: artwork, format: documentFormat, size: s)
    } else {
        // Use an 824 px tile on a 1024 px canvas, with less padding at Finder list sizes.
        let inset = size <= 32 ? s / 16 : (s * 100 / 1024).rounded()
        let rect = canvas.insetBy(dx: inset, dy: inset)
        let tile = RoundedRectangle(cornerRadius: rect.width * 0.225, style: .continuous)
            .path(in: rect).cgPath
        applyShadowAndClip(in: ctx, to: tile, size: s)
        ctx.interpolationQuality = .high
        ctx.draw(artwork, in: rect)

        // Catch a little light along the inside edge on dark desktops.
        ctx.addPath(tile)
        ctx.setLineWidth(max(1, s / 160))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.strokePath()
    }

    return rep.representation(using: .png, properties: [:])
}

func applyShadowAndClip(in ctx: CGContext, to path: CGPath, size s: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path)
    ctx.clip()
}

// Finder's file icon and Quick Look's missing-icon preview share this artwork.
func drawDocumentIcon(in ctx: CGContext, artwork: CGImage, format: String, size s: CGFloat) {
    let small = s < 32
    let sheet = CGRect(x: (s * (small ? 0.125 : 0.14)).rounded(), y: (s * 0.06).rounded(),
                       width: (s * (small ? 0.75 : 0.72)).rounded(), height: (s * 0.89).rounded())
    let radius = s * 0.074
    let fold = (s * 0.135).rounded()
    let x = sheet.maxX - fold, y = sheet.maxY - fold
    let outline = CGMutablePath()
    outline.move(to: CGPoint(x: sheet.minX, y: sheet.midY))
    outline.addArc(tangent1End: CGPoint(x: sheet.minX, y: sheet.maxY),
                   tangent2End: CGPoint(x: x, y: sheet.maxY), radius: radius)
    outline.addLine(to: CGPoint(x: x, y: sheet.maxY))
    outline.addLine(to: CGPoint(x: sheet.maxX, y: y))
    outline.addArc(tangent1End: CGPoint(x: sheet.maxX, y: sheet.minY),
                   tangent2End: CGPoint(x: sheet.minX, y: sheet.minY), radius: radius)
    outline.addArc(tangent1End: CGPoint(x: sheet.minX, y: sheet.minY),
                   tangent2End: CGPoint(x: sheet.minX, y: sheet.midY), radius: radius)
    outline.closeSubpath()

    ctx.saveGState()
    ctx.setFillColor(NSColor.white.cgColor)
    applyShadowAndClip(in: ctx, to: outline, size: s)
    let picture = CGRect(x: sheet.minX, y: sheet.maxY - sheet.width, width: sheet.width, height: sheet.width)
    ctx.interpolationQuality = .high
    ctx.draw(artwork, in: picture)

    // Fade the artwork's white ledge into the type area below the robot's hands.
    let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(fade, start: CGPoint(x: sheet.midX, y: picture.minY),
                           end: CGPoint(x: sheet.midX, y: picture.minY + sheet.width * 0.16),
                           options: [.drawsBeforeStartLocation])

    let flap = CGMutablePath()
    flap.move(to: CGPoint(x: x, y: sheet.maxY))
    flap.addArc(tangent1End: CGPoint(x: x, y: y),
                tangent2End: CGPoint(x: sheet.maxX, y: y), radius: radius * 0.85)
    flap.addLine(to: CGPoint(x: sheet.maxX, y: y))
    flap.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025,
                  color: NSColor(srgbRed: 0.05, green: 0.19, blue: 0.35, alpha: 0.32).cgColor)
    ctx.setFillColor(NSColor(white: 1, alpha: 0.92).cgColor)
    ctx.addPath(flap)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.restoreGState()

    ctx.setStrokeColor(NSColor(white: 0, alpha: 0.14).cgColor)
    ctx.setLineWidth(max(0.5, s / 300))
    ctx.addPath(outline)
    ctx.strokePath()

    guard !small else { return }
    let fontSize = s * (format.count == 3 ? 0.17 : 0.155)
    let base = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base
    let label = NSAttributedString(string: format, attributes: [
        .font: font,
        .foregroundColor: NSColor(srgbRed: 0.18, green: 0.24, blue: 0.31, alpha: 1)
    ])
    let line = CTLineCreateWithAttributedString(label)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: sheet.midX - bounds.midX, y: sheet.minY + s * 0.146 - bounds.midY)
    CTLineDraw(line, ctx)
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

let artwork = loadAppArtwork()
for (filename, px) in entries {
    guard let data = renderIcon(size: px, artwork: artwork) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}
