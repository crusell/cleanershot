import Foundation
import CoreGraphics

/// Where the webcam sits in a recording when it was dragged off its corner: its middle, in 0...1 of the (cropped)
/// screen picture, origin bottom-left. It may be partly or wholly outside the screen. Saved with the recording.
nonisolated enum WebcamPlace {
    private static let attribute = "com.cshot.webcam.v1"

    static func save(_ place: CGPoint?, to url: URL) { ExtendedAttribute.save(place, attribute, to: url) }

    static func load(from url: URL) -> CGPoint? {
        guard let p = ExtendedAttribute.load(CGPoint.self, attribute, from: url), p.x.isFinite, p.y.isFinite else { return nil }
        return p
    }
}

/// The finished picture's geometry, in pixels with the origin bottom-left: the screen with its padding, plus room on
/// any side where a moved webcam hangs out, so it's never cut off. One size for the whole video.
nonisolated struct VideoCanvas: Equatable, Sendable {
    /// Longest side: 4K keeps preview and export fast.
    static let maxSide: CGFloat = 3840
    /// Around the webcam, as part of `side`.
    private static let margin: CGFloat = 0.035

    let size: CGSize
    /// The screen with its padding: the whole canvas unless the webcam needed more.
    let base: CGRect
    /// The screen picture.
    let content: CGRect
    let webcam: WebcamStyle?
    let place: CGPoint?

    var grown: Bool { base.size != size }
    /// What sizes that don't depend on the webcam go by.
    var side: CGFloat { min(base.width, base.height) }
    var margin: CGFloat { side * Self.margin }

    /// `source`: the (cropped) screen video's size. `padding` in its pixels. `webcam` and `place` when there's a camera.
    init(source: CGSize, padding: CGFloat, webcam: WebcamStyle? = nil, place: CGPoint? = nil) {
        self.webcam = webcam
        self.place = place
        let base = CGRect(x: 0, y: 0, width: source.width + padding * 2, height: source.height + padding * 2)
        let content = base.insetBy(dx: padding, dy: padding)
        var all = base
        if let webcam, let place {
            // Room for the webcam at its full size wherever it is, and a little air around it.
            let side = min(base.width, base.height)
            let bubble = Self.frame(webcam, at: place, scale: 1, base: base, content: content)
            all = base.union(bubble.insetBy(dx: -side * 0.02, dy: -side * 0.02))
        }
        let fit = min(1, Self.maxSide / max(all.width, all.height))
        size = CGSize(width: Geometry.evenPixels(all.width, scale: fit), height: Geometry.evenPixels(all.height, scale: fit))
        func placed(_ r: CGRect) -> CGRect { CGRect(x: (r.minX - all.minX) * fit, y: (r.minY - all.minY) * fit, width: r.width * fit, height: r.height * fit) }
        // Nothing added: exactly the canvas, as before there was anything to add.
        let whole = CGRect(origin: .zero, size: size)
        self.base = all == base ? whole : placed(base)
        self.content = all == base ? whole.insetBy(dx: padding * fit, dy: padding * fit) : placed(content)
    }

    /// The webcam bubble as an overlay, at `scale` of its size (it shrinks while the picture zooms in).
    func webcamFrame(scale: CGFloat) -> CGRect {
        guard let webcam else { return .zero }
        guard let place else { return webcam.frame(in: base, height: side * webcam.fraction * scale, margin: margin) }
        return Self.frame(webcam, at: place, scale: scale, base: base, content: content)
    }

    /// The bubble at full size with its middle at `place`.
    func webcamFrame(at place: CGPoint) -> CGRect {
        webcam.map { Self.frame($0, at: place, scale: 1, base: base, content: content) } ?? .zero
    }

    /// Where the bubble's middle is now, as a place.
    var webcamPlace: CGPoint {
        let f = webcamFrame(scale: 1)
        return CGPoint(x: (f.midX - content.minX) / content.width, y: (f.midY - content.minY) / content.height)
    }

    /// The screen picture in the middle of the canvas, for parts that show the screen only.
    var centered: CGRect { CGRect(x: (size.width - content.width) / 2, y: (size.height - content.height) / 2, width: content.width, height: content.height) }

    /// The place for a bubble whose middle is at `point` (canvas pixels): snapped to the corners' margins when close,
    /// and no further out than just off the screen picture.
    func place(at point: CGPoint, snap: CGFloat) -> CGPoint {
        guard let webcam else { return .zero }
        let height = side * webcam.fraction, width = height * webcam.aspect, inner = base.insetBy(dx: margin, dy: margin)
        var p = point
        for x in [inner.minX + width / 2, inner.maxX - width / 2] where abs(p.x - x) < snap { p.x = x }
        for y in [inner.minY + height / 2, inner.maxY - height / 2] where abs(p.y - y) < snap { p.y = y }
        return limited(CGPoint(x: (p.x - content.minX) / content.width, y: (p.y - content.minY) / content.height))
    }

    /// At most just outside the screen picture, with the margin between them.
    func limited(_ place: CGPoint) -> CGPoint { webcam.map { Self.limited(place, $0, base: base, content: content) } ?? place }

    private static func limited(_ place: CGPoint, _ webcam: WebcamStyle, base: CGRect, content: CGRect) -> CGPoint {
        let side = min(base.width, base.height), height = side * webcam.fraction
        let x = (height * webcam.aspect / 2 + side * margin) / content.width, y = (height / 2 + side * margin) / content.height
        return CGPoint(x: min(max(place.x, -x), 1 + x), y: min(max(place.y, -y), 1 + y))
    }

    /// Shrinking keeps the sides nearest the canvas's edges where they are, as it does in a corner.
    private static func frame(_ webcam: WebcamStyle, at place: CGPoint, scale: CGFloat, base: CGRect, content: CGRect) -> CGRect {
        let full = min(base.width, base.height) * webcam.fraction, place = limited(place, webcam, base: base, content: content)
        let center = CGPoint(x: content.minX + place.x * content.width, y: content.minY + place.y * content.height)
        let whole = CGRect(x: center.x - full * webcam.aspect / 2, y: center.y - full / 2, width: full * webcam.aspect, height: full)
        let width = whole.width * scale, height = whole.height * scale
        return CGRect(x: center.x >= base.midX ? whole.maxX - width : whole.minX, y: center.y >= base.midY ? whole.maxY - height : whole.minY,
                      width: width, height: height)
    }
}
