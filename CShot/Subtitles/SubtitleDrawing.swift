import CoreImage
import CoreText

/// Draws subtitles at the bottom of a video: white on a dark rounded box. Pictures are cached, since a cue stays up for many frames.
nonisolated final class SubtitleDrawing: @unchecked Sendable {   // the cache is thread-safe, the rest never changes
    private let cues: [Cue]   // in the video's own time
    private let canvas: CGSize
    private let cache = NSCache<NSNumber, CIImage>()

    init(_ cues: [Cue], canvas: CGSize) {
        self.cues = cues
        self.canvas = canvas
        cache.countLimit = 8
    }

    func add(to picture: CIImage, at time: Double) -> CIImage {
        guard let i = cues.lastIndex(where: { $0.start <= time }), time < cues[i].end, let image = image(i) else { return picture }
        return image.composited(over: picture)
    }

    private func image(_ i: Int) -> CIImage? {
        if let image = cache.object(forKey: i as NSNumber) { return image }
        guard let image = draw(cues[i].text) else { return nil }
        cache.setObject(image, forKey: i as NSNumber)
        return image
    }

    private func draw(_ text: String) -> CIImage? {
        // Fits about 42 characters on a line, also in a tall video.
        let size = min(canvas.height * 0.042, canvas.width * 0.036), pad = size * 0.5, widest = min(canvas.width * 0.8, size * 24)
        var center = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &center) {
            [CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0)].withUnsafeBufferPointer {
                CTParagraphStyleCreate($0.baseAddress, 1)
            }
        }
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil),
              let string = CFAttributedStringCreate(nil, text as CFString, [
                kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1),
                kCTParagraphStyleAttributeName: paragraph] as CFDictionary) else { return nil }
        let setter = CTFramesetterCreateWithAttributedString(string), all = CFRange()
        func fit(_ width: CGFloat) -> CGSize {
            CTFramesetterSuggestFrameSizeWithConstraints(setter, all, nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        }
        var area = fit(widest)
        // Balance the lines: the narrowest width that doesn't need another line.
        if area.height > size * 1.8 {
            for width in stride(from: widest, to: size * 6, by: -size) {
                let tighter = fit(width)
                if tighter.height > area.height + 1 { break }
                area.width = tighter.width
            }
        }
        area = CGSize(width: area.width.rounded(.up) + 2, height: area.height.rounded(.up))
        let box = CGRect(x: 0, y: 0, width: area.width + pad * 2, height: area.height + pad)
        guard let ctx = CGContext(data: nil, width: Int(box.width.rounded(.up)), height: Int(box.height.rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: size * 0.35, cornerHeight: size * 0.35, transform: nil))
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.85))
        ctx.fillPath()
        let path = CGPath(rect: CGRect(x: pad, y: pad / 2, width: area.width, height: area.height), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(setter, all, path, nil), ctx)
        return ctx.makeImage().map {
            CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: ((canvas.width - box.width) / 2).rounded(), y: (canvas.height * 0.045).rounded()))
        }
    }
}
