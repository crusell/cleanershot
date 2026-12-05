// CShot app icon. Regenerate with: swift design/icon/render.swift
// Draws in a 1024-unit space (y down), body 824x824 per Apple's macOS icon grid.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, a,
    ])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

func squircle(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

extension CGContext {
    func scoped(_ body: () -> Void) { saveGState(); body(); restoreGState() }

    func linear(_ g: CGGradient, _ a: CGPoint, _ b: CGPoint) {
        drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func radial(_ g: CGGradient, _ c: CGPoint, _ r: CGFloat) {
        drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
    }
}

func render(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: s, y: -s)
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -dy * s), blur: blur * s, color: rgb(0x000000, alpha))
    }

    let small = px <= 32       // 16 and 32 px: bolder glyph, no fine detail
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(body, 185.4)

    // Standard macOS icon drop shadow.
    ctx.scoped {
        shadow(10, 22, 0.32)
        ctx.addPath(shape); ctx.setFillColor(rgb(0x2B2FB8)); ctx.fillPath()
    }

    // Body: indigo -> blue -> aqua, with a soft top-left glow and bottom shade.
    ctx.scoped {
        ctx.addPath(shape); ctx.clip()
        ctx.linear(gradient([(0, rgb(0x5B3DF5)), (0.5, rgb(0x2A6CF6)), (1, rgb(0x17C7E0))]),
                   CGPoint(x: 140, y: 100), CGPoint(x: 884, y: 924))
        ctx.radial(gradient([(0, rgb(0xFFFFFF, 0.34)), (1, rgb(0xFFFFFF, 0))]), CGPoint(x: 260, y: 130), 620)
        ctx.linear(gradient([(0, rgb(0x0A1050, 0)), (1, rgb(0x0A1050, 0.28))]),
                   CGPoint(x: 0, y: 560), CGPoint(x: 0, y: 924))
        // Glass rim light.
        ctx.addPath(shape); ctx.setLineWidth(small ? 20 : 9); ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.7)), (0.45, rgb(0xFFFFFF, 0.06)), (1, rgb(0xFFFFFF, 0.3))]),
                   CGPoint(x: 0, y: 100), CGPoint(x: 0, y: 924))
    }

    let c: CGFloat = 512
    let half: CGFloat = small ? 205 : 212      // bracket centre-line distance from centre
    let lw: CGFloat = small ? 96 : 64
    let arm: CGFloat = small ? 100 : 138
    let bend: CGFloat = small ? 60 : 78

    // Floating glass pane: the "captured region".
    if !small {
        let ph: CGFloat = 128
        let pane = squircle(CGRect(x: c - ph, y: c - ph, width: ph * 2, height: ph * 2), 62)
        ctx.scoped {   // shadow only, under a translucent sheet
            ctx.addRect(CGRect(x: 0, y: 0, width: 1024, height: 1024)); ctx.addPath(pane); ctx.clip(using: .evenOdd)
            shadow(16, 36, 0.3)
            ctx.addPath(pane); ctx.setFillColor(rgb(0x000000)); ctx.fillPath()
        }
        ctx.scoped {
            ctx.addPath(pane); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.42)), (1, rgb(0xFFFFFF, 0.10))]),
                       CGPoint(x: c - ph, y: c - ph), CGPoint(x: c + ph, y: c + ph))
            ctx.addPath(pane); ctx.setLineWidth(8); ctx.replacePathWithStrokedPath(); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.95)), (0.6, rgb(0xFFFFFF, 0.15)), (1, rgb(0xFFFFFF, 0.45))]),
                       CGPoint(x: 0, y: c - ph), CGPoint(x: 0, y: c + ph))
        }
    }

    // Three selection corners; the fourth corner is the record dot.
    let brackets = CGMutablePath()
    for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0)] as [(CGFloat, CGFloat)] {
        let corner = CGPoint(x: c + sx * half, y: c + sy * half)
        brackets.move(to: CGPoint(x: corner.x, y: corner.y - sy * arm))
        brackets.addArc(tangent1End: corner, tangent2End: CGPoint(x: corner.x - sx * arm, y: corner.y), radius: bend)
        brackets.addLine(to: CGPoint(x: corner.x - sx * arm, y: corner.y))
    }
    ctx.scoped {
        shadow(small ? 0 : 10, small ? 0 : 22, 0.28)
        ctx.addPath(brackets)
        ctx.setLineWidth(lw); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.strokePath()
    }

    let dotR: CGFloat = small ? 112 : 86
    let dc = CGPoint(x: c + half - (small ? 30 : 22), y: c + half - (small ? 30 : 22))
    let dot = CGRect(x: dc.x - dotR, y: dc.y - dotR, width: dotR * 2, height: dotR * 2)
    ctx.scoped {
        shadow(small ? 0 : 12, small ? 0 : 24, 0.35)
        ctx.setFillColor(rgb(0xFF3B4E)); ctx.fillEllipse(in: dot)
    }
    ctx.scoped {
        ctx.addEllipse(in: dot); ctx.clip()
        ctx.radial(gradient([(0, rgb(0xFF7A66)), (1, rgb(0xF5253F))]), CGPoint(x: dc.x - dotR * 0.3, y: dc.y - dotR * 0.4), dotR * 1.5)
        if !small {
            // Specular highlight + rim.
            ctx.scoped {
                ctx.addEllipse(in: CGRect(x: dc.x - dotR * 0.62, y: dc.y - dotR * 0.9, width: dotR * 1.24, height: dotR * 0.8)); ctx.clip()
                ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.6)), (1, rgb(0xFFFFFF, 0))]),
                           CGPoint(x: 0, y: dc.y - dotR * 0.9), CGPoint(x: 0, y: dc.y - dotR * 0.1))
            }
            ctx.addEllipse(in: dot); ctx.setLineWidth(8); ctx.replacePathWithStrokedPath(); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.55)), (0.5, rgb(0xFFFFFF, 0)), (1, rgb(0xFFFFFF, 0.25))]),
                       CGPoint(x: 0, y: dot.minY), CGPoint(x: 0, y: dot.maxY))
        }
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, _ url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
}

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let root = here.deletingLastPathComponent().deletingLastPathComponent()
let catalog = root.appendingPathComponent("CShot/Assets.xcassets")
let iconset = catalog.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

var entries: [String] = []
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
        write(render(pt * scale), iconset.appendingPathComponent(name))
        entries.append("""
            { "filename" : "\(name)", "idiom" : "mac", "scale" : "\(scale)x", "size" : "\(pt)x\(pt)" }
        """)
    }
}
let info = #""info" : { "author" : "xcode", "version" : 1 }"#
try "{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n  \(info)\n}\n"
    .write(to: iconset.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
try "{\n  \(info)\n}\n".write(to: catalog.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
write(render(1024), here.appendingPathComponent("preview.png"))
print("Rendered \(entries.count) icons to \(iconset.path)")
