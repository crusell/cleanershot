import Foundation
import CoreGraphics

/// The part of the screen picture a recording shows: 0...1 of it, origin bottom-left. One for the whole recording.
/// Saved with the recording like `Clips`; the file itself keeps the whole picture, exports only get this part.
nonisolated struct VideoCrop: Codable, Equatable, Sendable {
    private(set) var rect: CGRect

    /// No side gets smaller than this part of the picture.
    static let smallest: CGFloat = 0.05
    private static let attribute = "com.cshot.crop.v1"
    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// nil when `rect` is (as good as) the whole picture or nothing sensible.
    init?(_ rect: CGRect) {
        guard [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) else { return nil }
        let r = rect.standardized.intersection(Self.whole)
        guard r.width >= Self.smallest, r.height >= Self.smallest, r.width < 0.999 || r.height < 0.999 else { return nil }
        self.rect = r
    }

    /// The part in the video's pixels: whole pixels, even sizes (HEVC needs them), inside the picture.
    func pixels(in size: CGSize) -> CGRect {
        func even(_ v: CGFloat, upTo limit: CGFloat) -> CGFloat { min(max(2, (v / 2).rounded() * 2), (limit / 2).rounded(.down) * 2) }
        let width = even(rect.width * size.width, upTo: size.width), height = even(rect.height * size.height, upTo: size.height)
        return CGRect(x: min((rect.minX * size.width).rounded(), size.width - width), y: min((rect.minY * size.height).rounded(), size.height - height),
                      width: width, height: height)
    }

    /// `track` in the cropped picture's terms. Clicks outside it are gone, so they can't cause a zoom; the mouse may
    /// still wander outside (points beyond 0...1), which reads as "somewhere else".
    func applied(to track: PointerTrack) -> PointerTrack {
        func moved(_ s: PointerTrack.Sample) -> PointerTrack.Sample { .init(time: s.time, point: inside(s.point)) }
        var result = track
        result.clicks = track.clicks.filter { rect.contains($0.point) }.map(moved)
        result.moves = track.moves.map(moved)
        result.area = CGSize(width: track.area.width * rect.width, height: track.area.height * rect.height)
        return result
    }

    /// A point of the whole picture in the crop's terms, and back.
    func inside(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - rect.minX) / rect.width, y: (p.y - rect.minY) / rect.height) }
    func whole(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height) }

    /// The largest part with `ratio` (width / height, as part of the picture's own) that fits around the middle of `rect`.
    static func fitting(_ ratio: CGFloat, around rect: CGRect) -> CGRect {
        let c = CGPoint(x: min(max(rect.midX, 0), 1), y: min(max(rect.midY, 0), 1))
        var w = max(rect.width, rect.height * ratio, smallest, smallest * ratio)
        w = min(w, 1, 1 * ratio)
        let h = w / ratio
        return CGRect(x: min(max(c.x - w / 2, 0), 1 - w), y: min(max(c.y - h / 2, 0), 1 - h), width: w, height: h)
    }

    /// `old` with some of its sides dragged `by` (all in 0...1, either origin): -1 moves the left or top side, 1 the
    /// right or bottom one, 0 neither. The other sides stay put. With a `ratio` the shape is kept, as large as fits.
    static func resized(_ old: CGRect, sides: (x: Int, y: Int), by d: CGSize, ratio: CGFloat?, least: CGFloat = smallest) -> CGRect {
        func clamp(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
        // The fixed side or, for a side that isn't dragged, the middle.
        let ax = sides.x < 0 ? old.maxX : sides.x > 0 ? old.minX : old.midX, ay = sides.y < 0 ? old.maxY : sides.y > 0 ? old.minY : old.midY
        var w = sides.x < 0 ? ax - clamp(old.minX + d.width) : sides.x > 0 ? clamp(old.maxX + d.width) - ax : old.width
        var h = sides.y < 0 ? ay - clamp(old.minY + d.height) : sides.y > 0 ? clamp(old.maxY + d.height) - ay : old.height
        w = max(w, least); h = max(h, least)
        if let ratio {
            if sides.x != 0 { h = w / ratio } else { w = h * ratio }
            let roomW = sides.x < 0 ? ax : sides.x > 0 ? 1 - ax : 2 * min(ax, 1 - ax)
            let roomH = sides.y < 0 ? ay : sides.y > 0 ? 1 - ay : 2 * min(ay, 1 - ay)
            let fit = min(1, roomW / max(w, 1e-6), roomH / max(h, 1e-6))
            w *= fit; h *= fit
        }
        return CGRect(x: sides.x < 0 ? ax - w : sides.x > 0 ? ax : ax - w / 2, y: sides.y < 0 ? ay - h : sides.y > 0 ? ay : ay - h / 2, width: w, height: h)
    }

    // MARK: Saved with the recording

    static func save(_ crop: VideoCrop?, to url: URL) { ExtendedAttribute.save(crop, attribute, to: url) }

    static func load(from url: URL) -> VideoCrop? {
        ExtendedAttribute.load(VideoCrop.self, attribute, from: url).flatMap { VideoCrop($0.rect) }
    }
}
