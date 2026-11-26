// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

// Draws Bento's original brand masters:
//   Resources/Brand/AppIcon-Default.png  (1024 px app icon master)
//   Resources/Brand/logo.png             (1024 px monochrome mark; MakeIcon turns
//                                         it into the menu bar template glyph)
// Run: swift Tools/DrawBrand.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()

func canvas(_ px: Int) -> (NSBitmapImageRep, NSGraphicsContext) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    return (rep, NSGraphicsContext(bitmapImageRep: rep)!)
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func save(_ rep: NSBitmapImageRep, _ path: String) {
    let url = root.appendingPathComponent(path)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}

/// The three compartments of the box, in a unit square (origin bottom-left).
/// One tall compartment on the left, two stacked on the right — the shape that
/// reads as "bento" even at 16 px.
func compartments(in r: CGRect, gap: CGFloat) -> [CGRect] {
    let leftW = (r.width - gap) * 0.54
    let rightW = r.width - gap - leftW
    let halfH = (r.height - gap) / 2
    return [
        CGRect(x: r.minX, y: r.minY, width: leftW, height: r.height),
        CGRect(x: r.minX + leftW + gap, y: r.minY + halfH + gap, width: rightW, height: halfH),
        CGRect(x: r.minX + leftW + gap, y: r.minY, width: rightW, height: halfH),
    ]
}

// MARK: App icon

do {
    let px = 1024
    let (rep, ctx) = canvas(px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // macOS icon grid: 824 pt body centred in 1024 with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    color(0x15172B).setFill()
    bodyPath.fill()
    cg.restoreGState()

    // Lacquer body: deep ink with a warm glow from the top.
    NSGradient(colors: [color(0x2B2E52), color(0x17182E)])!.draw(in: bodyPath, angle: -90)
    NSGradient(colors: [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)])!
        .draw(in: NSBezierPath(roundedRect: body.insetBy(dx: 0, dy: 0), xRadius: 186, yRadius: 186), relativeCenterPosition: NSPoint(x: 0, y: 0.9))

    // Tray rim.
    let tray = body.insetBy(dx: 118, dy: 118)
    let trayPath = NSBezierPath(roundedRect: tray, xRadius: 78, yRadius: 78)
    NSGradient(colors: [color(0xE9E4DA), color(0xC9C1B3)])!.draw(in: trayPath, angle: -90)

    // Compartments, each holding its own colour: coral, amber, mint.
    let inner = tray.insetBy(dx: 34, dy: 34)
    let fills: [(UInt32, UInt32)] = [(0xFF7A59, 0xF0476B), (0xFFC94A, 0xF59E0B), (0x5EE6C1, 0x14B8A6)]
    for (i, rect) in compartments(in: inner, gap: 28).enumerated() {
        let path = NSBezierPath(roundedRect: rect, xRadius: 46, yRadius: 46)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        NSGradient(colors: [color(fills[i].0), color(fills[i].1)])!.draw(in: path, angle: -70)
        cg.restoreGState()
        // Specular highlight along the top edge of each compartment.
        let hl = NSBezierPath(roundedRect: rect.insetBy(dx: 14, dy: 14).offsetBy(dx: 0, dy: rect.height * 0.28)
            .intersection(rect.insetBy(dx: 14, dy: 14)), xRadius: 34, yRadius: 34)
        NSGradient(colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)])!.draw(in: hl, angle: -90)
    }

    // Glassy top sheen on the whole icon.
    NSGraphicsContext.current?.saveGraphicsState()
    bodyPath.addClip()
    let sheen = NSBezierPath(ovalIn: CGRect(x: body.minX - 200, y: body.midY + 120, width: body.width + 400, height: 700))
    NSGradient(colors: [color(0xFFFFFF, 0.08), color(0xFFFFFF, 0)])!.draw(in: sheen, angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    save(rep, "Resources/Brand/AppIcon-Default.png")
}

// MARK: Monochrome mark (menu bar glyph master)

do {
    let px = 1024
    let (rep, ctx) = canvas(px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    // A wide tray so the glyph sits well in a 26×20 menu bar canvas.
    let outer = CGRect(x: 112, y: 232, width: 800, height: 560)
    let outerPath = NSBezierPath(roundedRect: outer, xRadius: 120, yRadius: 120)
    let inner = outer.insetBy(dx: 78, dy: 78)
    // Outline ring: outer minus inner tray.
    let ring = NSBezierPath()
    ring.append(outerPath)
    ring.append(NSBezierPath(roundedRect: inner.insetBy(dx: -30, dy: -30), xRadius: 70, yRadius: 70).reversed)
    NSColor.black.setFill()
    ring.fill()
    // Filled compartments inside.
    for rect in compartments(in: inner.insetBy(dx: 24, dy: 24), gap: 66) {
        NSBezierPath(roundedRect: rect, xRadius: 40, yRadius: 40).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    save(rep, "Resources/Brand/logo.png")
}
