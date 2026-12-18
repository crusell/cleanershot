import CoreImage.CIFilterBuiltins
import CoreText

/// Draws annotations onto the screen picture of each frame, before it's placed on the canvas: they move and zoom with
/// what they point at. Shapes and text are drawn once, sharp enough for the closest zoom, and only placed per frame.
/// Immutable.
nonisolated struct AnnotationDrawing: @unchecked Sendable {
    /// In edited time, points 0...1 of the screen picture as shown (cropped).
    let annotations: [VideoAnnotation]
    /// The shown screen picture's size, in its pixels.
    let source: CGSize
    /// The whole (uncropped) screen's shorter side in the same pixels: what sizes go by, so a crop doesn't change them.
    let side: CGFloat
    private let duration: Double
    /// Each drawn annotation's picture, in the screen picture's pixels; nil for spotlight and blur.
    private let images: [CIImage?]

    /// `sharpness`: how many pictures pixels per screen pixel, at the most, the frames will show.
    init(_ annotations: [VideoAnnotation], source: CGSize, side: CGFloat, duration: Double, sharpness: CGFloat) {
        self.annotations = annotations
        self.source = source
        self.side = side
        self.duration = duration
        let k = min(max(sharpness, 1), 4)
        images = annotations.map { Self.picture($0, source: source, side: side, sharpness: k) }
    }

    // MARK: Geometry, shared with the editor's handles

    private static func font(_ n: VideoAnnotation, side: CGFloat) -> CGFloat { side * 0.032 * n.size }
    private static func line(_ n: VideoAnnotation, side: CGFloat) -> CGFloat { side * (n.kind == .arrow ? 0.0065 : 0.005) * n.size }
    private static func diameter(_ n: VideoAnnotation, side: CGFloat) -> CGFloat { side * 0.045 * n.size }

    /// Where `n` is, in the screen picture's pixels (`source` sized): the box it's drawn in, without its shadow.
    static func frame(_ n: VideoAnnotation, source: CGSize, side: CGFloat) -> CGRect {
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * source.width, y: p.y * source.height) }
        switch n.kind {
        case .text:
            let size = textBox(n, side: side).size, c = px(n.a)
            return CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
        case .step:
            let d = diameter(n, side: side), c = px(n.a)
            return CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
        case .arrow:
            let a = px(n.a), b = px(n.b)
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        case .box, .spotlight, .blur:
            let r = n.rect
            return CGRect(x: r.minX * source.width, y: r.minY * source.height, width: r.width * source.width, height: r.height * source.height)
        }
    }

    private static func textColor(_ n: VideoAnnotation) -> CGColor {
        let t = n.tint.rgb
        return !n.filled ? CGColor(srgbRed: t.r, green: t.g, blue: t.b, alpha: 1) : n.tint.isLight ? CGColor(gray: 0.08, alpha: 1) : CGColor(gray: 1, alpha: 1)
    }

    private static func setter(_ n: VideoAnnotation, side: CGFloat) -> CTFramesetter? {
        var center = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &center) {
            [CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0)].withUnsafeBufferPointer {
                CTParagraphStyleCreate($0.baseAddress, 1)
            }
        }
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, font(n, side: side), nil),
              let string = CFAttributedStringCreate(nil, (n.text.isEmpty ? " " : n.text) as CFString, [
                kCTFontAttributeName: font, kCTForegroundColorAttributeName: textColor(n), kCTParagraphStyleAttributeName: paragraph] as CFDictionary)
        else { return nil }
        return CTFramesetterCreateWithAttributedString(string)
    }

    /// The text's box (its padding included, origin zero) and where the text goes in it.
    private static func textBox(_ n: VideoAnnotation, side: CGFloat) -> (size: CGSize, text: CGRect) {
        let f = font(n, side: side)
        guard let setter = setter(n, side: side) else { return (.zero, .zero) }
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: f * 20, height: .greatestFiniteMagnitude), nil)
        let text = CGSize(width: fit.width.rounded(.up) + 2, height: fit.height.rounded(.up))
        let pad = n.filled ? CGSize(width: f * 0.7, height: f * 0.42) : CGSize(width: f * 0.2, height: f * 0.1)
        return (CGSize(width: text.width + pad.width * 2, height: text.height + pad.height * 2),
                CGRect(x: pad.width, y: pad.height, width: text.width, height: text.height))
    }

    // MARK: Pictures

    private static func picture(_ n: VideoAnnotation, source: CGSize, side: CGFloat, sharpness k: CGFloat) -> CIImage? {
        guard n.kind.isDrawn else { return nil }
        let shape = frame(n, source: source, side: side)
        let margin = side * 0.03 + line(n, side: side) * 4
        let box = shape.insetBy(dx: -margin, dy: -margin).integral
        let width = Int((box.width * k).rounded(.up)), height = Int((box.height * k).rounded(.up))
        guard width > 0, height > 0, width * height < 80_000_000,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        // Shadows ignore the scale above.
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.002 * k), blur: side * 0.012 * k, color: CGColor(gray: 0, alpha: 0.35))
        let t = n.tint.rgb, color = CGColor(srgbRed: t.r, green: t.g, blue: t.b, alpha: 1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch n.kind {
        case .text:
            let (_, inner) = textBox(n, side: side)
            if n.filled {
                let r = min(font(n, side: side) * 0.5, shape.height / 2)
                ctx.addPath(CGPath(roundedRect: shape, cornerWidth: r, cornerHeight: r, transform: nil))
                ctx.setFillColor(color.copy(alpha: n.tint == .black ? 0.94 : 1) ?? color)
                ctx.fillPath()
                ctx.setShadow(offset: .zero, blur: 0)
            }
            if let setter = setter(n, side: side) {
                let path = CGPath(rect: inner.offsetBy(dx: shape.minX, dy: shape.minY), transform: nil)
                CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), path, nil), ctx)
            }
        case .step:
            let ring = shape.width * 0.08
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: shape)
            ctx.setShadow(offset: .zero, blur: 0)
            ctx.setFillColor(color)
            ctx.fillEllipse(in: shape.insetBy(dx: ring, dy: ring))
            let digits = "\(n.number)"
            if let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, shape.width * (digits.count > 1 ? 0.44 : 0.54), nil),
               let string = CFAttributedStringCreate(nil, digits as CFString, [
                kCTFontAttributeName: font, kCTForegroundColorAttributeName: n.tint.isLight ? CGColor(gray: 0.08, alpha: 1) : CGColor(gray: 1, alpha: 1)] as CFDictionary) {
                let textLine = CTLineCreateWithAttributedString(string)
                let bounds = CTLineGetImageBounds(textLine, ctx)
                ctx.textPosition = CGPoint(x: shape.midX - bounds.midX, y: shape.midY - bounds.midY)
                CTLineDraw(textLine, ctx)
            }
        case .arrow:
            let a = CGPoint(x: n.a.x * source.width, y: n.a.y * source.height), b = CGPoint(x: n.b.x * source.width, y: n.b.y * source.height)
            let w = line(n, side: side), length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1 else { return nil }
            let head = min(w * 4.2, length * 0.6), half = head * 0.62
            let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
            let base = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
            // Shaft and head as one shape, so the shadow is one shadow.
            let path = CGMutablePath()
            path.move(to: a)
            path.addLine(to: CGPoint(x: base.x + ux * w, y: base.y + uy * w))
            let shaft = path.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10)
            let tip = CGMutablePath()
            tip.move(to: b)
            tip.addLine(to: CGPoint(x: base.x - uy * half, y: base.y + ux * half))
            tip.addLine(to: CGPoint(x: base.x + uy * half, y: base.y - ux * half))
            tip.closeSubpath()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setShadow(offset: .zero, blur: 0)
            ctx.setFillColor(color)
            ctx.addPath(shaft)
            ctx.fillPath()
            ctx.addPath(tip)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w * 0.5)
            ctx.drawPath(using: .fillStroke)   // rounds the head's corners a little
            ctx.endTransparencyLayer()
        case .box:
            let w = line(n, side: side), r = side * 0.008, rect = shape.insetBy(dx: -w / 2, dy: -w / 2)
            let path = CGPath(roundedRect: rect, cornerWidth: r + w / 2, cornerHeight: r + w / 2, transform: nil)
            if n.filled {
                ctx.addPath(path)
                ctx.setFillColor(color.copy(alpha: 0.16) ?? color)
                ctx.fillPath()
            }
            ctx.addPath(path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            ctx.strokePath()
        case .spotlight, .blur: return nil
        }
        return ctx.makeImage().map {
            CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY).scaledBy(x: 1 / k, y: 1 / k))
        }
    }

    // MARK: Frames

    /// How much of `n` shows at `time` (edited): a short fade in and out, except at the video's very start and end.
    func opacity(_ n: VideoAnnotation, at time: Double) -> CGFloat {
        guard n.visible(at: time) else { return 0 }
        let fade = VideoAnnotations.fade
        let inside = n.start < 0.001 ? 1 : (time - n.start) / fade, outside = n.end > duration - 0.001 ? 1 : (n.end - time) / fade
        let t = CGFloat(min(max(min(inside, outside), 0), 1))
        return t * t * (3 - 2 * t)
    }

    /// `video` (the screen picture already on the canvas) with the annotations at `time`. `place` moves the screen
    /// picture's pixels to the canvas.
    func add(to video: CIImage, at time: Double, place: CGAffineTransform, frame: CGRect) -> CIImage {
        var picture = video
        let shown = annotations.indices.filter { annotations[$0].visible(at: time) }
        guard !shown.isEmpty else { return video }
        let scale = hypot(place.a, place.b)

        // Blurs first, then the spotlights, so a spotlight dims a blurred part like any other.
        for i in shown where annotations[i].kind == .blur {
            let rect = Self.frame(annotations[i], source: source, side: side).applying(place).intersection(frame)
            guard rect.width >= 1, rect.height >= 1 else { continue }
            let radius = max(frame.height * 0.006, min(rect.width, rect.height) * 0.2)
            let blurred = picture.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: rect.insetBy(dx: -4, dy: -4))   // past the mask's soft edge
            picture = Self.masked(blurred, by: [rect], radius: side * 0.008 * scale, opacity: opacity(annotations[i], at: time), soft: 0, over: picture)
        }
        let spots = shown.filter { annotations[$0].kind == .spotlight }
        if let strongest = spots.map({ opacity(annotations[$0], at: time) }).max(), strongest > 0.001 {
            let holes = spots.map { Self.frame(annotations[$0], source: source, side: side).applying(place) }
            let dim = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.6 * strongest)).cropped(to: frame).composited(over: picture)
            picture = Self.masked(picture, by: holes, radius: side * 0.012 * scale, opacity: 1, soft: side * 0.004 * scale, over: dim)
        }
        for i in shown {
            guard let image = images[i] else { continue }
            let n = annotations[i], alpha = opacity(n, at: time)
            guard alpha > 0.001 else { continue }
            var move = place
            if n.kind.isCentered {
                // Text and markers grow slightly as they come in.
                let c = CGPoint(x: n.a.x * source.width, y: n.a.y * source.height), s = 0.9 + 0.1 * alpha
                move = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: s, y: s).translatedBy(x: -c.x, y: -c.y).concatenating(place)
            }
            var placed = image.transformed(by: move, highQualityDownsample: true)
            if alpha < 0.999 {
                placed = placed.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
            }
            picture = placed.cropped(to: frame).composited(over: picture)
        }
        return picture
    }

    /// `image` inside `rects` (rounded, optionally with soft edges), `background` elsewhere.
    private static func masked(_ image: CIImage, by rects: [CGRect], radius: CGFloat, opacity: CGFloat, soft: CGFloat, over background: CIImage) -> CIImage {
        var mask: CIImage?
        for rect in rects {
            let shape = CIFilter.roundedRectangleGenerator()
            shape.extent = rect
            shape.radius = Float(min(radius, rect.width / 2, rect.height / 2))
            shape.color = CIColor(red: 1, green: 1, blue: 1, alpha: opacity)
            guard let out = shape.outputImage else { continue }
            mask = mask.map { out.composited(over: $0) } ?? out
        }
        guard var mask else { return background }
        if soft > 0.5 { mask = mask.applyingGaussianBlur(sigma: soft) }
        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = image
        blend.backgroundImage = background
        blend.maskImage = mask
        return blend.outputImage ?? background
    }
}
