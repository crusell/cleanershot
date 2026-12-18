import Foundation
import CoreGraphics

/// A callout, arrow, box, step marker, spotlight or blur shown over a recording for a while. Times are in the original's
/// seconds, like `Zoom`. Points are 0...1 of the whole screen picture, origin bottom-left, so they stay on what they point
/// at through crops and zooms.
nonisolated struct VideoAnnotation: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case text, arrow, box, step, spotlight, blur

        var title: String {
            switch self {
            case .text: "Text"
            case .arrow: "Arrow"
            case .box: "Box"
            case .step: "Step"
            case .spotlight: "Spotlight"
            case .blur: "Blur"
            }
        }

        var symbol: String {
            switch self {
            case .text: "text.bubble"
            case .arrow: "arrow.up.right"
            case .box: "rectangle"
            case .step: "1.circle"
            case .spotlight: "light.max"
            case .blur: "drop.halffull"
            }
        }

        /// Placed by its middle and drawn at a size, rather than spanning two points.
        var isCentered: Bool { self == .text || self == .step }
        /// Has a colour and size to choose.
        var isDrawn: Bool { self != .spotlight && self != .blur }
    }

    enum Tint: String, Codable, CaseIterable, Sendable {
        case red, orange, yellow, green, blue, purple, white, black

        var title: String { rawValue.capitalized }

        /// sRGB, 0...1.
        var rgb: (r: CGFloat, g: CGFloat, b: CGFloat) {
            switch self {
            case .red: (1, 0.27, 0.23)
            case .orange: (1, 0.62, 0.04)
            case .yellow: (1, 0.84, 0.04)
            case .green: (0.19, 0.82, 0.35)
            case .blue: (0.04, 0.52, 1)
            case .purple: (0.75, 0.35, 0.95)
            case .white: (1, 1, 1)
            case .black: (0.11, 0.11, 0.12)
            }
        }

        /// Text on this colour reads best dark.
        var isLight: Bool { self == .yellow || self == .white }
    }

    var id = UUID()
    var kind: Kind
    var start: Double
    var end: Double
    /// Arrow: its tail. Box, spotlight, blur: one corner. Text, step: the middle.
    var a: CGPoint
    /// Arrow: its head. Box, spotlight, blur: the opposite corner. Text, step: unused.
    var b: CGPoint
    var text = ""
    var number = 1
    var tint = Tint.red
    /// Text: on a coloured box rather than plain. Box: filled lightly with its colour.
    var filled = true
    /// Text size, line width, marker size: 1 is the default.
    var size: CGFloat = 1

    /// Box, spotlight and blur: the area, in the same terms as the points.
    var rect: CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }

    func visible(at time: Double) -> Bool { time >= start && time < end }
}

/// The recording's annotations, saved with it like `Zooms`.
nonisolated enum VideoAnnotations {
    private static let attribute = "com.cshot.annotations.v1"
    static let shortest = 0.2
    static let sizes: ClosedRange<CGFloat> = 0.4...4
    static let length = 3.0
    /// Fading in and out takes this long.
    static let fade = 0.25
    private static let most = 500

    static func save(_ annotations: [VideoAnnotation], to url: URL) {
        ExtendedAttribute.save(annotations.isEmpty ? nil : annotations, attribute, to: url)
    }

    /// The saved annotations; none when there are none or they make no sense for a video of `duration`.
    static func load(from url: URL, duration: Double) -> [VideoAnnotation] {
        guard let all = ExtendedAttribute.load([VideoAnnotation].self, attribute, from: url), all.count <= most,
              Set(all.map(\.id)).count == all.count, all.allSatisfy({ valid($0, duration: duration) }) else { return [] }
        return all
    }

    private static func valid(_ n: VideoAnnotation, duration: Double) -> Bool {
        func sensible(_ p: CGPoint) -> Bool { p.x.isFinite && p.y.isFinite && (-1...2).contains(p.x) && (-1...2).contains(p.y) }
        return n.start.isFinite && n.end.isFinite && n.start >= 0 && n.end > n.start && n.end <= duration + 0.01
            && sensible(n.a) && sensible(n.b) && sizes.contains(n.size) && (1...99).contains(n.number) && n.text.count <= 1000
    }

    /// A new one of `kind` at `time`, lasting up to `length`, in the middle of `view` (the part of the screen picture shown).
    /// It starts a moment early so it's fully there at `time`, unless that's the very start.
    static func make(_ kind: VideoAnnotation.Kind, at time: Double, duration: Double, view: CGRect, number: Int) -> VideoAnnotation? {
        let start = time < fade ? 0 : time - fade
        let end = min(start + length, duration)
        guard end - start >= shortest else { return nil }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: view.minX + x * view.width, y: view.minY + y * view.height) }
        var n = VideoAnnotation(kind: kind, start: start, end: end, a: p(0.5, 0.5), b: p(0.5, 0.5))
        switch kind {
        case .text: n.text = "Text"; n.tint = .black
        case .arrow: n.a = p(0.36, 0.64); n.b = p(0.48, 0.52)
        case .box, .spotlight: n.a = p(0.35, 0.38); n.b = p(0.65, 0.62)
        case .blur: n.a = p(0.4, 0.45); n.b = p(0.6, 0.55)
        case .step: n.number = min(max(number, 1), 99)
        }
        n.filled = kind == .text
        return n
    }

    /// The next step marker's number: one more than the last one showing up before `time`.
    static func nextNumber(_ all: [VideoAnnotation], at time: Double) -> Int {
        (all.filter { $0.kind == .step && $0.start <= time }.max { $0.start < $1.start }?.number ?? 0) + 1
    }

    /// A row for each annotation, the first one free, so ones that overlap in time are on different rows.
    static func rows(_ all: [VideoAnnotation]) -> [Int] {
        var ends: [Double] = [], result = Array(repeating: 0, count: all.count)
        for i in all.indices.sorted(by: { all[$0].start < all[$1].start }) {
            let row = ends.firstIndex { $0 <= all[i].start + 0.0001 } ?? ends.count
            if row == ends.count { ends.append(all[i].end) } else { ends[row] = all[i].end }
            result[i] = row
        }
        return result
    }

    /// `n` moved or resized in time to `start...end`, within the video and never shorter than `shortest`.
    static func timed(_ n: VideoAnnotation, start: Double, end: Double, duration: Double) -> VideoAnnotation {
        guard duration >= shortest else { return n }
        var result = n
        let length = min(max(end - start, shortest), duration)
        result.start = min(max(start, 0), duration - length)
        result.end = result.start + length
        return result
    }

    /// `n` split at `time` into two that look the same; nil when a part would be too short.
    static func split(_ n: VideoAnnotation, at time: Double) -> (VideoAnnotation, VideoAnnotation)? {
        guard time - n.start >= shortest, n.end - time >= shortest else { return nil }
        var first = n, second = n
        first.end = time
        second.start = time
        second.id = UUID()
        return (first, second)
    }

    /// `n` with its place moved by `d`, kept on the screen picture.
    static func moved(_ n: VideoAnnotation, by d: CGVector) -> VideoAnnotation {
        var result = n
        let points = n.kind.isCentered ? [n.a] : [n.a, n.b]
        // As far as the furthest point allows, so the shape keeps its size.
        let dx = min(max(d.dx, -points.map(\.x).min()!), 1 - points.map(\.x).max()!)
        let dy = min(max(d.dy, -points.map(\.y).min()!), 1 - points.map(\.y).max()!)
        result.a = CGPoint(x: n.a.x + dx, y: n.a.y + dy)
        result.b = CGPoint(x: n.b.x + dx, y: n.b.y + dy)
        return result
    }
}

nonisolated extension Clips {
    /// Annotations (original time) in edited time: shorter where they span a cut, gone when they're all cut.
    func edited(_ annotations: [VideoAnnotation]) -> [VideoAnnotation] {
        annotations.compactMap { n in
            var e = n
            e.start = nearestEdited(n.start)
            e.end = nearestEdited(n.end)
            return e.end - e.start >= VideoAnnotations.shortest - 0.001 ? e : nil
        }
    }
}
