import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case select, arrow, rectangle, ellipse, line, pen, text, highlight, pixelate, counter, crop
    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: "Select"
        case .arrow: "Arrow"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .line: "Line"
        case .pen: "Pen"
        case .text: "Text"
        case .highlight: "Highlight"
        case .pixelate: "Pixelate"
        case .counter: "Step Counter"
        case .crop: "Crop"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .pen: "scribble"
        case .text: "textformat"
        case .highlight: "highlighter"
        case .pixelate: "checkerboard.rectangle"
        case .counter: "1.circle"
        case .crop: "crop"
        }
    }

    /// The key that picks the tool in the editor.
    var key: KeyEquivalent {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .line: "l"
        case .pen: "p"
        case .text: "t"
        case .highlight: "h"
        case .pixelate: "x"
        case .counter: "n"
        case .crop: "c"
        }
    }
}

/// One annotation, in image pixel coordinates (top-left origin).
struct Annotation: Identifiable {
    enum Kind {
        case arrow(CGPoint, CGPoint)
        case line(CGPoint, CGPoint)
        case rectangle(CGRect)
        case ellipse(CGRect)
        case highlight(CGRect)
        case pixelate(CGRect)
        case pen([CGPoint])
        case text(String, CGPoint)
        case counter(Int, CGPoint)
    }

    var id = UUID()
    var kind: Kind
    var color: Color
    var width: CGFloat
    /// Text: on a box of its colour rather than plain.
    var filled = true

    var textSize: CGFloat { width * 5 }
    /// Space between a text's box and its letters.
    var textPadding: CGSize { CGSize(width: textSize * 0.5, height: textSize * 0.22) }
    var textCornerRadius: CGFloat { textSize * 0.32 }
    var textFont: NSFont { .systemFont(ofSize: textSize, weight: .semibold) }
    /// What reads on the box: dark on the light colours.
    var textColor: Color { !filled ? color : color == .yellow || color == .white ? .black : .white }
    var counterDiameter: CGFloat { width * 7 }

    var bounds: CGRect {
        switch kind {
        case .arrow(let a, let b), .line(let a, let b):
            return Geometry.rect(from: a, to: b).insetBy(dx: -width * 3, dy: -width * 3)
        case .rectangle(let r), .ellipse(let r), .highlight(let r), .pixelate(let r):
            return r.insetBy(dx: -width, dy: -width)
        case .pen(let pts):
            let xs = pts.map(\.x), ys = pts.map(\.y)
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0),
                          height: (ys.max() ?? 0) - (ys.min() ?? 0)).insetBy(dx: -width * 2, dy: -width * 2)
        case .text(let s, let p):
            // Measured, so the box, the selection and what's clicked all match what's drawn.
            let size = NSAttributedString(string: s.isEmpty ? " " : s, attributes: [.font: textFont]).size()
            return CGRect(x: p.x, y: p.y, width: ceil(size.width) + textPadding.width * 2, height: ceil(size.height) + textPadding.height * 2)
        case .counter(_, let p):
            return CGRect(x: p.x - counterDiameter / 2, y: p.y - counterDiameter / 2, width: counterDiameter, height: counterDiameter)
        }
    }

    func offset(by d: CGSize) -> Annotation {
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.width, y: p.y + d.height) }
        func m(_ r: CGRect) -> CGRect { r.offsetBy(dx: d.width, dy: d.height) }
        var c = self
        switch kind {
        case .arrow(let a, let b): c.kind = .arrow(m(a), m(b))
        case .line(let a, let b): c.kind = .line(m(a), m(b))
        case .rectangle(let r): c.kind = .rectangle(m(r))
        case .ellipse(let r): c.kind = .ellipse(m(r))
        case .highlight(let r): c.kind = .highlight(m(r))
        case .pixelate(let r): c.kind = .pixelate(m(r))
        case .pen(let pts): c.kind = .pen(pts.map { m($0) })
        case .text(let s, let p): c.kind = .text(s, m(p))
        case .counter(let n, let p): c.kind = .counter(n, m(p))
        }
        return c
    }

    var isPixelate: Bool { if case .pixelate = kind { true } else { false } }

    /// Whether the annotation is big enough to keep after a drag.
    var isMeaningful: Bool {
        switch kind {
        case .arrow(let a, let b), .line(let a, let b): hypot(a.x - b.x, a.y - b.y) > 4
        case .rectangle(let r), .ellipse(let r), .highlight(let r), .pixelate(let r): r.width > 3 && r.height > 3
        case .pen(let pts): pts.count > 1
        case .text, .counter: true
        }
    }
}

/// Draws an image plus annotations into a GraphicsContext (pixel space).
enum AnnotationRenderer {
    static func draw(_ ctx: GraphicsContext, base: CGImage, pixelated: CGImage?, annotations: [Annotation]) {
        let size = CGSize(width: base.width, height: base.height)
        ctx.draw(Image(decorative: base, scale: 1), in: CGRect(origin: .zero, size: size))
        for a in annotations { draw(a, in: ctx, size: size, pixelated: pixelated) }
    }

    static func draw(_ a: Annotation, in ctx: GraphicsContext, size: CGSize, pixelated: CGImage?) {
        let stroke = StrokeStyle(lineWidth: a.width, lineCap: .round, lineJoin: .round)
        var shadowed = ctx
        shadowed.addFilter(.shadow(color: .black.opacity(0.35), radius: a.width * 0.6, y: a.width * 0.25))

        switch a.kind {
        case .arrow(let from, let to):
            let angle = atan2(to.y - from.y, to.x - from.x)
            let head = max(a.width * 4, 14)
            let base = CGPoint(x: to.x - cos(angle) * head * 0.8, y: to.y - sin(angle) * head * 0.8)
            var shaft = Path(); shaft.move(to: from); shaft.addLine(to: base)
            var tip = Path()
            tip.move(to: to)
            tip.addLine(to: CGPoint(x: to.x - head * cos(angle - .pi / 7), y: to.y - head * sin(angle - .pi / 7)))
            tip.addLine(to: CGPoint(x: to.x - head * cos(angle + .pi / 7), y: to.y - head * sin(angle + .pi / 7)))
            tip.closeSubpath()
            shadowed.drawLayer { l in
                l.stroke(shaft, with: .color(a.color), style: stroke)
                l.fill(tip, with: .color(a.color))
            }
        case .line(let from, let to):
            var p = Path(); p.move(to: from); p.addLine(to: to)
            shadowed.stroke(p, with: .color(a.color), style: stroke)
        case .rectangle(let r):
            shadowed.stroke(Path(roundedRect: r, cornerRadius: a.width), with: .color(a.color), style: stroke)
        case .ellipse(let r):
            shadowed.stroke(Path(ellipseIn: r), with: .color(a.color), style: stroke)
        case .highlight(let r):
            var l = ctx
            l.blendMode = .multiply
            l.fill(Path(r), with: .color(a.color.opacity(0.4)))
        case .pixelate(let r):
            guard let pixelated else { break }
            var l = ctx
            l.clip(to: Path(r))
            l.draw(Image(decorative: pixelated, scale: 1), in: CGRect(origin: .zero, size: size))
        case .pen(let pts):
            var p = Path()
            p.addLines(pts)
            shadowed.stroke(p, with: .color(a.color), style: stroke)
        case .text(let s, let pt):
            let text = Text(s).font(Font(a.textFont)).foregroundStyle(a.textColor)
            let at = CGPoint(x: pt.x + a.textPadding.width, y: pt.y + a.textPadding.height)
            if a.filled {
                shadowed.fill(Path(roundedRect: a.bounds, cornerRadius: a.textCornerRadius, style: .continuous), with: .color(a.color))
                ctx.draw(text, at: at, anchor: .topLeading)
            } else {
                shadowed.draw(text, at: at, anchor: .topLeading)
            }
        case .counter(let n, let pt):
            let d = a.counterDiameter
            let r = CGRect(x: pt.x - d / 2, y: pt.y - d / 2, width: d, height: d)
            shadowed.fill(Path(ellipseIn: r), with: .color(a.color))
            ctx.stroke(Path(ellipseIn: r.insetBy(dx: a.width * 0.3, dy: a.width * 0.3)), with: .color(.white), lineWidth: a.width * 0.4)
            ctx.draw(Text("\(n)").font(.system(size: d * 0.5, weight: .heavy, design: .rounded)).foregroundStyle(.white), at: pt)
        }
    }
}
