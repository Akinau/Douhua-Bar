#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates @1x (680x440) and @2x (1360x880) macOS DMG background PNGs using CoreGraphics + AppKit.
guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate_dmg_bg.swift <out_1x.png> <out_2x.png>\n", stderr)
    exit(1)
}

let out1xURL = URL(fileURLWithPath: CommandLine.arguments[1])
let out2xURL = URL(fileURLWithPath: CommandLine.arguments[2])

let logicalWidth: CGFloat = 680
let logicalHeight: CGFloat = 440

func drawArtwork(scale: CGFloat) -> CGImage? {
    let pxW = Int(logicalWidth * scale)
    let pxH = Int(logicalHeight * scale)
    let cs = CGColorSpaceCreateDeviceRGB()

    guard let ctx = CGContext(
        data: nil,
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bytesPerRow: pxW * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    // Set up flipped logical point coordinate system (top-left origin, 680x440 points).
    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(pxH))
    ctx.scaleBy(x: scale, y: -scale)

    // 1. Soft macOS 27 pastel aurora base gradient
    let baseColors = [
        CGColor(red: 0.995, green: 0.962, blue: 0.975, alpha: 1.0), // creamy rose milk
        CGColor(red: 0.955, green: 0.950, blue: 0.996, alpha: 1.0), // soft lavender mist
        CGColor(red: 0.925, green: 0.962, blue: 0.998, alpha: 1.0)  // airy sky glass
    ] as CFArray
    if let baseGrad = CGGradient(colorsSpace: cs, colors: baseColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            baseGrad,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: logicalWidth, y: logicalHeight),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // 2. Dreamy ambient pastel light blobs
    func drawRadialGlow(center: CGPoint, radius: CGFloat, color: CGColor, edgeAlphaColor: CGColor) {
        if let g = CGGradient(colorsSpace: cs, colors: [color, edgeAlphaColor] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(
                g,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: [.drawsAfterEndLocation]
            )
        }
    }

    drawRadialGlow(
        center: CGPoint(x: 130, y: 90),
        radius: 250,
        color: CGColor(red: 1.0, green: 0.72, blue: 0.80, alpha: 0.42),
        edgeAlphaColor: CGColor(red: 1.0, green: 0.72, blue: 0.80, alpha: 0.0)
    )
    drawRadialGlow(
        center: CGPoint(x: 560, y: 110),
        radius: 260,
        color: CGColor(red: 0.67, green: 0.63, blue: 1.0, alpha: 0.34),
        edgeAlphaColor: CGColor(red: 0.67, green: 0.63, blue: 1.0, alpha: 0.0)
    )
    drawRadialGlow(
        center: CGPoint(x: 340, y: 380),
        radius: 280,
        color: CGColor(red: 0.62, green: 0.88, blue: 1.0, alpha: 0.32),
        edgeAlphaColor: CGColor(red: 0.62, green: 0.88, blue: 1.0, alpha: 0.0)
    )

    // Subtle floating translucent bubbles / pearls in background
    let bubbles: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (58, 72, 16, 0.45),
        (94, 48, 8, 0.55),
        (596, 62, 14, 0.45),
        (626, 98, 9, 0.50),
        (68, 355, 11, 0.40),
        (615, 340, 15, 0.38),
        (340, 392, 6, 0.45)
    ]
    for (bx, by, br, alpha) in bubbles {
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
        ctx.fillEllipse(in: CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2))
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: min(1.0, alpha + 0.3)))
        ctx.setLineWidth(1.2)
        ctx.strokeEllipse(in: CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2))
    }

    // Sparkle 4-point stars
    func drawSparkle(center: CGPoint, size: CGFloat, color: CGColor) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: center.x, y: center.y - size))
        p.addQuadCurve(to: CGPoint(x: center.x + size, y: center.y), control: CGPoint(x: center.x + size * 0.18, y: center.y - size * 0.18))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + size), control: CGPoint(x: center.x + size * 0.18, y: center.y + size * 0.18))
        p.addQuadCurve(to: CGPoint(x: center.x - size, y: center.y), control: CGPoint(x: center.x - size * 0.18, y: center.y + size * 0.18))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - size), control: CGPoint(x: center.x - size * 0.18, y: center.y - size * 0.18))
        p.closeSubpath()
        ctx.setFillColor(color)
        ctx.addPath(p)
        ctx.fillPath()
    }

    drawSparkle(center: CGPoint(x: 245, y: 58), size: 9, color: CGColor(red: 0.97, green: 0.56, blue: 0.72, alpha: 0.85))
    drawSparkle(center: CGPoint(x: 432, y: 52), size: 11, color: CGColor(red: 0.56, green: 0.50, blue: 0.96, alpha: 0.85))
    drawSparkle(center: CGPoint(x: 452, y: 84), size: 6, color: CGColor(red: 0.98, green: 0.75, blue: 0.36, alpha: 0.90))
    drawSparkle(center: CGPoint(x: 224, y: 92), size: 5.5, color: CGColor(red: 0.45, green: 0.76, blue: 0.98, alpha: 0.85))
    drawSparkle(center: CGPoint(x: 340, y: 192), size: 8, color: CGColor(red: 0.95, green: 0.45, blue: 0.62, alpha: 0.85))

    // 3. Cute Kawaii Douhua Bowl Mascot (centered at x = 340, y = 76)
    let mascotCX: CGFloat = 340
    let mascotCY: CGFloat = 76

    // Soft ground shadow under bowl
    ctx.setFillColor(CGColor(red: 0.42, green: 0.34, blue: 0.65, alpha: 0.12))
    ctx.fillEllipse(in: CGRect(x: mascotCX - 40, y: mascotCY + 24, width: 80, height: 12))

    // Cute silver/cream spoon peeking from top-right of the pudding dome
    ctx.saveGState()
    ctx.translateBy(x: mascotCX + 26, y: mascotCY - 18)
    ctx.rotate(by: 0.48)
    let spoonHandle = CGPath(roundedRect: CGRect(x: -3.5, y: -18, width: 7, height: 26), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
    ctx.setFillColor(CGColor(red: 0.98, green: 0.87, blue: 0.62, alpha: 1.0))
    ctx.addPath(spoonHandle)
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 0.86, green: 0.68, blue: 0.36, alpha: 0.8))
    ctx.setLineWidth(1.2)
    ctx.addPath(spoonHandle)
    ctx.strokePath()
    ctx.restoreGState()

    // Bouncy creamy Douhua pudding dome sticking out of the bowl
    let domePath = CGMutablePath()
    domePath.move(to: CGPoint(x: mascotCX - 34, y: mascotCY + 2))
    domePath.addCurve(
        to: CGPoint(x: mascotCX + 34, y: mascotCY + 2),
        control1: CGPoint(x: mascotCX - 34, y: mascotCY - 38),
        control2: CGPoint(x: mascotCX + 34, y: mascotCY - 38)
    )
    domePath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(domePath)
    ctx.clip()
    let puddingGradColors = [
        CGColor(red: 1.0, green: 0.995, blue: 0.975, alpha: 1.0),
        CGColor(red: 0.995, green: 0.96, blue: 0.91, alpha: 1.0)
    ] as CFArray
    if let pGrad = CGGradient(colorsSpace: cs, colors: puddingGradColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            pGrad,
            start: CGPoint(x: mascotCX, y: mascotCY - 32),
            end: CGPoint(x: mascotCX, y: mascotCY + 4),
            options: []
        )
    }
    // Warm honey-amber syrup drizzle cap on top of pudding
    let syrupPath = CGMutablePath()
    syrupPath.move(to: CGPoint(x: mascotCX - 28, y: mascotCY - 22))
    syrupPath.addLine(to: CGPoint(x: mascotCX + 28, y: mascotCY - 22))
    syrupPath.addLine(to: CGPoint(x: mascotCX + 26, y: mascotCY - 12))
    syrupPath.addCurve(to: CGPoint(x: mascotCX + 8, y: mascotCY - 14), control1: CGPoint(x: mascotCX + 20, y: mascotCY - 8), control2: CGPoint(x: mascotCX + 13, y: mascotCY - 17))
    syrupPath.addCurve(to: CGPoint(x: mascotCX - 10, y: mascotCY - 11), control1: CGPoint(x: mascotCX + 2, y: mascotCY - 10), control2: CGPoint(x: mascotCX - 4, y: mascotCY - 6))
    syrupPath.addCurve(to: CGPoint(x: mascotCX - 26, y: mascotCY - 14), control1: CGPoint(x: mascotCX - 17, y: mascotCY - 17), control2: CGPoint(x: mascotCX - 22, y: mascotCY - 10))
    syrupPath.closeSubpath()
    ctx.setFillColor(CGColor(red: 0.97, green: 0.67, blue: 0.42, alpha: 0.86))
    ctx.addPath(syrupPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Soft outline around pudding dome
    ctx.setStrokeColor(CGColor(red: 0.90, green: 0.80, blue: 0.72, alpha: 0.8))
    ctx.setLineWidth(1.4)
    ctx.addPath(domePath)
    ctx.strokePath()

    // Cute Kawaii face on Douhua pudding
    let eyeY = mascotCY - 9
    for dx in [-11.5, 11.5] as [CGFloat] {
        ctx.setFillColor(CGColor(red: 0.24, green: 0.19, blue: 0.30, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: mascotCX + dx - 3.2, y: eyeY - 3.6, width: 6.4, height: 7.2))
        // Catchlight
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
        ctx.fillEllipse(in: CGRect(x: mascotCX + dx - 1.5, y: eyeY - 2.3, width: 2.3, height: 2.3))
        // Rosy blush cheek
        ctx.setFillColor(CGColor(red: 1.0, green: 0.58, blue: 0.68, alpha: 0.60))
        ctx.fillEllipse(in: CGRect(x: mascotCX + (dx < 0 ? dx - 7.5 : dx + 1.5), y: eyeY + 3.2, width: 8.5, height: 4.5))
    }
    // Cute "w" smile
    let smilePath = CGMutablePath()
    smilePath.move(to: CGPoint(x: mascotCX - 5, y: eyeY + 3.5))
    smilePath.addQuadCurve(to: CGPoint(x: mascotCX, y: eyeY + 4.2), control: CGPoint(x: mascotCX - 2.5, y: eyeY + 6.8))
    smilePath.addQuadCurve(to: CGPoint(x: mascotCX + 5, y: eyeY + 3.5), control: CGPoint(x: mascotCX + 2.5, y: eyeY + 6.8))
    ctx.setStrokeColor(CGColor(red: 0.30, green: 0.22, blue: 0.34, alpha: 1.0))
    ctx.setLineWidth(1.8)
    ctx.setLineCap(.round)
    ctx.addPath(smilePath)
    ctx.strokePath()

    // Frosted pastel coral-lavender bowl body
    let bowlPath = CGMutablePath()
    bowlPath.move(to: CGPoint(x: mascotCX - 44, y: mascotCY - 1))
    bowlPath.addCurve(
        to: CGPoint(x: mascotCX - 18, y: mascotCY + 27),
        control1: CGPoint(x: mascotCX - 43, y: mascotCY + 16),
        control2: CGPoint(x: mascotCX - 32, y: mascotCY + 26)
    )
    bowlPath.addLine(to: CGPoint(x: mascotCX + 18, y: mascotCY + 27))
    bowlPath.addCurve(
        to: CGPoint(x: mascotCX + 44, y: mascotCY - 1),
        control1: CGPoint(x: mascotCX + 32, y: mascotCY + 26),
        control2: CGPoint(x: mascotCX + 43, y: mascotCY + 16)
    )
    bowlPath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(bowlPath)
    ctx.clip()
    let bowlColors = [
        CGColor(red: 0.96, green: 0.44, blue: 0.58, alpha: 0.94),
        CGColor(red: 0.50, green: 0.38, blue: 0.94, alpha: 0.96)
    ] as CFArray
    if let bGrad = CGGradient(colorsSpace: cs, colors: bowlColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            bGrad,
            start: CGPoint(x: mascotCX - 44, y: mascotCY),
            end: CGPoint(x: mascotCX + 44, y: mascotCY + 28),
            options: []
        )
    }
    ctx.restoreGState()

    // White bowl rim highlight + tiny heart/dot motif on bowl
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
    ctx.setLineWidth(2.4)
    ctx.move(to: CGPoint(x: mascotCX - 44, y: mascotCY - 1))
    ctx.addLine(to: CGPoint(x: mascotCX + 44, y: mascotCY - 1))
    ctx.strokePath()

    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
    ctx.setLineWidth(1.3)
    ctx.addPath(bowlPath)
    ctx.strokePath()

    // Cute three pearls emblem on the bowl (echoing Douhua Bar's AppIcon!)
    for (idx, ox) in [-10.0, 0.0, 10.0].enumerated() {
        let r: CGFloat = 2.6
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: idx == 2 ? 0.95 : 0.72))
        ctx.fillEllipse(in: CGRect(x: mascotCX + ox - r, y: mascotCY + 12 - r, width: r * 2, height: r * 2))
    }

    // Floating little pearls next to the bowl
    ctx.setFillColor(CGColor(red: 0.98, green: 0.70, blue: 0.42, alpha: 0.95))
    ctx.fillEllipse(in: CGRect(x: mascotCX - 54, y: mascotCY + 14, width: 7, height: 7))
    ctx.setFillColor(CGColor(red: 0.96, green: 0.48, blue: 0.64, alpha: 0.90))
    ctx.fillEllipse(in: CGRect(x: mascotCX + 49, y: mascotCY + 16, width: 6, height: 6))

    // 4. Two Liquid Glass Drop Pedestals for "Douhua Bar.app" (x=185) and "Applications" (x=495)
    func drawGlassCard(rect: CGRect, tint: CGColor, shadowTint: CGColor) {
        let cardPath = CGPath(roundedRect: rect, cornerWidth: 28, cornerHeight: 28, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: shadowTint)
        ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.68))
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        // Subtle inner top gloss
        let glossColors = [
            tint,
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.05)
        ] as CFArray
        if let gg = CGGradient(colorsSpace: cs, colors: glossColors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                gg,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        ctx.restoreGState()

        // Specular glass border
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.92))
        ctx.setLineWidth(1.8)
        ctx.addPath(cardPath)
        ctx.strokePath()
    }

    let leftCard = CGRect(x: 99, y: 174, width: 172, height: 172)
    let rightCard = CGRect(x: 409, y: 174, width: 172, height: 172)

    drawGlassCard(
        rect: leftCard,
        tint: CGColor(red: 0.98, green: 0.72, blue: 0.80, alpha: 0.22),
        shadowTint: CGColor(red: 0.88, green: 0.36, blue: 0.56, alpha: 0.14)
    )
    drawGlassCard(
        rect: rightCard,
        tint: CGColor(red: 0.66, green: 0.72, blue: 0.99, alpha: 0.22),
        shadowTint: CGColor(red: 0.36, green: 0.38, blue: 0.88, alpha: 0.14)
    )

    // Subtle dashed inner drop guide ring inside right ("Applications") pedestal
    let dropRing = CGPath(roundedRect: rightCard.insetBy(dx: 10, dy: 10), cornerWidth: 20, cornerHeight: 20, transform: nil)
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.45, green: 0.38, blue: 0.92, alpha: 0.22))
    ctx.setLineWidth(1.4)
    ctx.setLineDash(phase: 0, lengths: [6, 5])
    ctx.addPath(dropRing)
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Playful Curved Bubble Drag Arrow pointing Left -> Right
    let arrowStart = CGPoint(x: 286, y: 244)
    let arrowCtrl = CGPoint(x: 340, y: 202)
    let arrowEnd = CGPoint(x: 392, y: 244)

    // Sample points along quadratic Bezier for cute gradient pearls
    func quadPoint(_ p0: CGPoint, _ c: CGPoint, _ p1: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * p0.x + 2 * u * t * c.x + t * t * p1.x,
            y: u * u * p0.y + 2 * u * t * c.y + t * t * p1.y
        )
    }

    let beadTs: [CGFloat] = [0.06, 0.22, 0.38, 0.54, 0.70]
    for (idx, t) in beadTs.enumerated() {
        let pt = quadPoint(arrowStart, arrowCtrl, arrowEnd, t: t)
        let radius: CGFloat = 3.2 + CGFloat(idx) * 0.45
        let frac = CGFloat(idx) / CGFloat(max(1, beadTs.count - 1))
        let r = 0.95 * (1 - frac) + 0.45 * frac
        let g = 0.44 * (1 - frac) + 0.36 * frac
        let b = 0.58 * (1 - frac) + 0.92 * frac
        ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 0.90))
        ctx.fillEllipse(in: CGRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2))
    }

    // Crisp rounded arrowhead seamlessly continuing the quadratic pearl arc
    let prevPt = quadPoint(arrowStart, arrowCtrl, arrowEnd, t: 0.80)
    let tipPt = quadPoint(arrowStart, arrowCtrl, arrowEnd, t: 0.93)
    let angle = atan2(tipPt.y - prevPt.y, tipPt.x - prevPt.x)
    ctx.saveGState()
    ctx.translateBy(x: tipPt.x, y: tipPt.y)
    ctx.rotate(by: angle)
    let headPath = CGMutablePath()
    headPath.move(to: CGPoint(x: -11, y: -7.5))
    headPath.addLine(to: CGPoint(x: 0, y: 0))
    headPath.addLine(to: CGPoint(x: -11, y: 7.5))
    ctx.setStrokeColor(CGColor(red: 0.45, green: 0.34, blue: 0.92, alpha: 0.95))
    ctx.setLineWidth(3.8)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(headPath)
    ctx.strokePath()
    ctx.restoreGState()

    // 6. Typography via NSGraphicsContext (AppKit)
    // Helper so NSString draws right-side up in our flipped context
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    // Instruction Pill under header
    let pillRect = NSRect(x: 200, y: 122, width: 280, height: 28)
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 14, yRadius: 14)
    NSColor.white.withAlphaComponent(0.75).setFill()
    pillPath.fill()
    NSColor.white.withAlphaComponent(0.95).setStroke()
    pillPath.lineWidth = 1.2
    pillPath.stroke()

    let pillPara = NSMutableParagraphStyle()
    pillPara.alignment = .center
    let pillAttr: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.25, green: 0.22, blue: 0.38, alpha: 0.92),
        .paragraphStyle: pillPara
    ]
    let pillTitle = "拖入 Applications 完成安装 · Drag to Install" as NSString
    pillTitle.draw(in: NSRect(x: pillRect.minX, y: pillRect.minY + 6, width: pillRect.width, height: 18), withAttributes: pillAttr)

    // Small cute micro-hint under arrow
    let arrowHintAttr: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: NSColor(calibratedRed: 0.42, green: 0.34, blue: 0.62, alpha: 0.82),
        .paragraphStyle: pillPara
    ]
    ("拖到这里 ›" as NSString).draw(in: NSRect(x: 280, y: 266, width: 120, height: 16), withAttributes: arrowHintAttr)

    // Footer subtle Liquid Glass caption
    let footerAttr: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: NSColor(calibratedRed: 0.35, green: 0.32, blue: 0.48, alpha: 0.72),
        .paragraphStyle: pillPara
    ]
    ("Douhua Bar  ·  macOS 27 Liquid Glass Menu Bar Organizer" as NSString)
        .draw(in: NSRect(x: 120, y: 392, width: 440, height: 18), withAttributes: footerAttr)

    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()

    return ctx.makeImage()
}

func savePNG(_ image: CGImage, dpi: CGFloat, to url: URL) throws {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "DouhuaBar", code: 1)
    }
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "DouhuaBar", code: 2)
    }
    try (data as Data).write(to: url, options: .atomic)
}

guard let img1x = drawArtwork(scale: 1.0),
      let img2x = drawArtwork(scale: 2.0) else {
    fputs("Failed to render background artwork\n", stderr)
    exit(1)
}

try savePNG(img1x, dpi: 72.0, to: out1xURL)
try savePNG(img2x, dpi: 144.0, to: out2xURL)
print("Generated \(out1xURL.path) (680x440@1x) and \(out2xURL.path) (1360x880@2x)")
