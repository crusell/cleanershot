import Foundation
import CoreGraphics

/// How the automatic zoom behaves.
nonisolated struct ZoomStyle: Codable, Equatable, Sendable {
    enum Speed: String, Codable, CaseIterable { case slow, normal, fast }

    var amount: CGFloat = 2  // the most it zooms in; less when the action is spread out
    var speed = Speed.normal
    var hold = 2.0           // seconds of quiet before it zooms out
    var followsMouse = true

    /// Spring speed; the zoom is nearly done after about 5 / this many seconds.
    fileprivate var spring: CGFloat {
        switch speed { case .slow: 5.5; case .normal: 8.5; case .fast: 13 }
    }
    /// Starts this long before the click, so it's mostly zoomed in when the click happens.
    var lead: Double { 3.8 / spring }
}

/// One zoom. Times are in seconds, points 0...1 of the picture with the origin bottom-left.
nonisolated struct Zoom: Codable, Equatable, Sendable {
    var start: Double       // starts zooming in
    var end: Double         // starts zooming out, unless the next zoom starts right here: then the view glides over
    var amount: CGFloat
    var focus: CGPoint?     // nil: its clicks, then the mouse
    var continues: Bool?    // split off the zoom before it: while they touch, the view carries on from there
}

/// Zooms the user changed by hand, in the original's time and the whole screen's terms. Saved with the recording like
/// `Clips`; without them the zooms are automatic.
nonisolated enum Zooms {
    private static let attribute = "com.cshot.zooms.v1"
    static let shortest = 0.3
    static let amounts: ClosedRange<CGFloat> = 1.25...4

    static func save(_ zooms: [Zoom]?, to url: URL) { ExtendedAttribute.save(zooms, attribute, to: url) }

    static func load(from url: URL, duration: Double) -> [Zoom]? {
        guard let zooms = ExtendedAttribute.load([Zoom].self, attribute, from: url),
              zooms.allSatisfy({ $0.start.isFinite && $0.start >= 0 && $0.end.isFinite && $0.end <= duration + 0.01 && $0.end > $0.start
                                 && amounts.contains($0.amount) && ($0.focus.map { $0.x.isFinite && $0.y.isFinite } ?? true) }),
              zip(zooms, zooms.dropFirst()).allSatisfy({ $0.end <= $1.start + 0.001 }) else { return nil }
        return zooms
    }

    /// `zooms` with number `i` moved or resized to `start...end`, as far as its neighbours and the video allow.
    static func moving(_ i: Int, in zooms: [Zoom], start: Double, end: Double, duration: Double) -> [Zoom] {
        var result = zooms
        let low = i > 0 ? zooms[i - 1].end : 0, high = i + 1 < zooms.count ? zooms[i + 1].start : duration
        guard high - low >= shortest else { return zooms }
        let length = min(max(end - start, shortest), high - low)
        let from = min(max(start, low), high - length)
        result[i].start = from
        result[i].end = min(from + length, high)
        return result
    }

    /// `zooms` with a new one of up to `length` seconds at `time`; nil where there's already one or no room.
    static func adding(at time: Double, length: Double, amount: CGFloat, to zooms: [Zoom], duration: Double) -> (zooms: [Zoom], index: Int)? {
        guard !zooms.contains(where: { time >= $0.start && time < $0.end }) else { return nil }
        let i = zooms.firstIndex { $0.start > time } ?? zooms.count
        let end = min(time + length, i < zooms.count ? zooms[i].start : duration)
        guard end - time >= shortest else { return nil }
        var result = zooms
        result.insert(Zoom(start: time, end: end, amount: amount), at: i)
        return (result, i)
    }

    /// `zooms` with the one at `time` split in two there, and the second part's number; nil where there's none or a part would be too short.
    static func splitting(at time: Double, in zooms: [Zoom]) -> (zooms: [Zoom], index: Int)? {
        guard let i = zooms.firstIndex(where: { time - $0.start >= shortest && $0.end - time >= shortest }) else { return nil }
        var result = zooms, second = zooms[i]
        result[i].end = time
        second.start = time
        second.continues = true
        result.insert(second, at: i + 1)
        return (result, i + 1)
    }

    /// Number `i` was split off the one before it, and they still touch.
    static func isSplit(_ i: Int, in zooms: [Zoom]) -> Bool {
        i > 0 && i < zooms.count && zooms[i].continues == true && abs(zooms[i].start - zooms[i - 1].end) < 0.001
    }

    /// `zooms` with the split between number `i` and the one before it moved to `time`, as far as both parts allow.
    static func movingSplit(_ i: Int, in zooms: [Zoom], to time: Double) -> [Zoom] {
        let low = zooms[i - 1].start + shortest, high = zooms[i].end - shortest
        guard low <= high else { return zooms }
        var result = zooms
        result[i].start = min(max(time, low), high)
        result[i - 1].end = result[i].start
        return result
    }
}

/// Decides when to zoom (`automatic`) and turns zooms into smooth camera moves.
nonisolated struct ZoomPlan: Sendable {
    struct Camera: Sendable, Equatable {
        var scale: CGFloat = 1
        /// Middle of the visible part, 0...1. Always keeps the view inside the picture.
        var center = CGPoint(x: 0.5, y: 0.5)

        var keptInside: Self {
            let half = 0.5 / scale
            return Self(scale: scale, center: CGPoint(x: min(max(center.x, half), 1 - half), y: min(max(center.y, half), 1 - half)))
        }
    }

    static let tail = 1.5           // ignore clicks this close to the end (stopping the recording)
    /// Typing can pause this long for thought and still be the same stretch of typing.
    static let thinking = 8.0
    /// A spot is shown at least this long after its click, or not at all.
    static let shortest = 1.0
    private static let fps = 60.0
    private static let least: CGFloat = 1.25   // zooming in less than this isn't worth the movement

    let zooms: [Zoom]
    private let cameras: [Camera]   // one per 1/60 s; empty when nothing zooms

    // MARK: Deciding

    /// Clicks shown together in one zoom.
    private struct Spot {
        var clicks: [PointerTrack.Sample]
        var box: CGRect
        var passed = false   // left again too soon to take in

        init(_ click: PointerTrack.Sample) { clicks = [click]; box = CGRect(origin: click.point, size: .zero) }
        var time: Double { clicks[0].time }
        var center: CGPoint { CGPoint(x: box.midX, y: box.midY) }
    }

    private enum Sign { case move(CGPoint), key, scroll }

    /// The most a view can zoom in and still show `box` with room around it.
    private static func fit(_ box: CGRect) -> CGFloat { 1 / (max(box.width, box.height) + 0.25) }

    /// Within three quarters of a zoomed-in view of each other.
    private static func near(_ a: CGPoint, _ b: CGPoint, _ amount: CGFloat) -> Bool {
        max(abs(a.x - b.x), abs(a.y - b.y)) <= 0.75 / amount
    }

    /// Zooming out and back in takes this long, with a good second zoomed out in between.
    private static func apart(_ style: ZoomStyle) -> Double { 1.2 + 2 * style.lead }

    /// Where to zoom, judged from what the user did:
    /// - zoom in on a click, and stay while typing, scrolling or mouse movement continues there. Typing holds it
    ///   however long it goes on, through pauses of up to `thinking` seconds, until the next click;
    /// - zoom out after `hold` seconds of quiet, or right after the mouse has left for somewhere else;
    /// - clicks close together share a view (zoomed in less if they need the room); from one spot to the next, glide;
    /// - spots left again within a second or two are passed by, and a run of them all over the screen is shown zoomed out;
    /// - nothing shorter than `shortest`, never out and in again within `apart`, and always zoomed out at the end.
    /// Points are 0...1 of the recorded screen.
    static func automatic(track: PointerTrack, duration: Double, style: ZoomStyle) -> [Zoom] {
        let clicks = track.clicks.filter { $0.time < duration - tail }.sorted { $0.time < $1.time }
        guard style.amount > 1, !clicks.isEmpty else { return [] }
        let lead = style.lead, apart = apart(style), screen = CGRect(x: 0, y: 0, width: 1, height: 1)
        let signs = (track.moves.map { ($0.time, Sign.move($0.point)) } + track.keys.map { ($0, Sign.key) }
                     + track.scrolls.map { ($0, Sign.scroll) }).sorted { $0.0 < $1.0 }

        /// When to leave `click`: `hold` after the last sign of work there, sooner when the mouse went elsewhere.
        /// Typing holds on through pauses for thought, with the mouse anywhere or still, until the last key before another click.
        func leave(_ click: PointerTrack.Sample, before next: Double) -> Double {
            var last = click.time, inside = true, left: Double?
            for (time, sign) in signs[signs.partitioningIndex { $0.0 > click.time }...] {
                if time >= next || time - last > thinking { break }
                let recent = time - last <= style.hold
                switch sign {
                case .key:
                    // After a pause, one key alone isn't typing (a shortcut, say); several are.
                    if recent || track.keys.contains(where: { $0 > time && $0 - time <= 1.5 }) { last = time; left = nil }
                case .move(let p):
                    inside = near(p, click.point, style.amount) && screen.contains(p)
                    if recent, inside { last = time; left = nil } else if recent, left == nil { left = time }
                case .scroll: if recent, inside { last = time }
                }
            }
            return left.map { min(last + style.hold, $0 + 0.4) } ?? last + style.hold
        }

        var spots: [Spot] = []
        for click in clicks {
            if let spot = spots.last, click.time - lead - leave(spot.clicks.last!, before: click.time) < apart,
               fit(spot.box.union(CGRect(origin: click.point, size: .zero))) >= style.amount * 0.8 {
                spots[spots.count - 1].clicks.append(click)
                spots[spots.count - 1].box = spot.box.union(CGRect(origin: click.point, size: .zero))
            } else {
                spots.append(Spot(click))
            }
        }
        // A far jump needs longer to follow than a small step.
        for i in spots.indices.dropLast() {
            let stay = spots[i + 1].time - spots[i].time
            spots[i].passed = stay < (near(spots[i].center, spots[i + 1].center, style.amount) ? 1.5 : 2)
        }
        // Spots passed one after the other count as one, spread-out spot.
        var merged: [Spot] = []
        for spot in spots {
            if spot.passed, let last = merged.last, last.passed {
                merged[merged.count - 1].clicks += spot.clicks
                merged[merged.count - 1].box = last.box.union(spot.box)
            } else {
                merged.append(spot)
            }
        }

        var zooms: [Zoom] = [], anchors: [PointerTrack.Sample] = []
        for (i, spot) in merged.enumerated() {
            let next = i + 1 < merged.count ? merged[i + 1].time : duration + lead
            let amount = min(style.amount, fit(spot.box))
            let end = min(leave(spot.clicks.last!, before: next), next - lead, duration - 2 * lead)
            if amount < least || end - spot.time < shortest || (spot.passed && next - spot.time < 2) { continue }
            zooms.append(Zoom(start: max(0, spot.time - lead), end: end, amount: amount))
            anchors.append(spot.clicks.last!)
        }
        // Too close to zoom out in between: glide over when the mouse sets off, but not while there's still work here.
        for i in zooms.indices.dropLast() where zooms[i + 1].start - zooms[i].end < apart {
            let next = zooms[i + 1].start
            let here = track.moves.last { $0.time < next && near($0.point, anchors[i].point, style.amount) }?.time ?? next
            zooms[i].end = min(max(zooms[i].end, here), next)
            zooms[i + 1].start = zooms[i].end
        }
        return zooms
    }

    // MARK: Moving

    /// Automatic zooms.
    init(track: PointerTrack, duration: Double, style: ZoomStyle) {
        self.init(zooms: Self.automatic(track: track, duration: duration, style: style), track: track, duration: duration, style: style)
    }

    /// `zooms` in order and not overlapping. `frame` is where the recorded screen sits in the picture, both 0...1:
    /// zooms and the track are in the screen's terms, the camera in the picture's.
    init(zooms: [Zoom], track: PointerTrack, duration: Double, style: ZoomStyle, frame: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
        self.zooms = zooms
        guard !zooms.isEmpty else { cameras = []; return }
        let screen = CGRect(x: 0, y: 0, width: 1, height: 1)
        func placed(_ p: CGPoint) -> CGPoint { CGPoint(x: frame.minX + p.x * frame.width, y: frame.minY + p.y * frame.height) }
        let clicks = track.clicks.sorted { $0.time < $1.time }.map { PointerTrack.Sample(time: $0.time, point: placed($0.point)) }
        // Without following, go from click to click.
        // A mouse off the screen (or outside a crop) is somewhere else: nothing to follow.
        let moves = style.followsMouse ? track.moves.filter { screen.contains($0.point) }.map { PointerTrack.Sample(time: $0.time, point: placed($0.point)) } : clicks
        let dt = 1 / Self.fps

        // How far it's zoomed in (as a logarithm, so in and out look equally fast) and the view's middle each ease to their target.
        var depth = Spring(value: 0), x = Spring(value: 0.5), y = Spring(value: 0.5)
        var target = CGPoint(x: 0.5, y: 0.5)
        var own: ArraySlice<PointerTrack.Sample> = []   // the current zoom's clicks, with those of the parts it was split into
        var index = 0, entered = -1, move = 0
        var result: [Camera] = []
        result.reserveCapacity(Int(duration * Self.fps) + 1)

        for i in 0...Int(duration * Self.fps) {
            let t = Double(i) / Self.fps
            while index < zooms.count, t >= zooms[index].end { index += 1 }
            let zoom = index < zooms.count && t >= zooms[index].start ? zooms[index] : nil
            while move + 1 < moves.count, moves[move + 1].time <= t { move += 1 }
            let mouse = move < moves.count && moves[move].time <= t ? moves[move].point : nil

            if let zoom {
                let half = 0.5 / zoom.amount
                /// Moves the view no more than it takes to have `p` within `slack` of its middle.
                func show(_ p: CGPoint, _ slack: CGFloat) {
                    target = CGPoint(x: min(max(target.x, p.x - slack), p.x + slack), y: min(max(target.y, p.y - slack), p.y + slack))
                }
                if entered != index {
                    entered = index
                    var first = index, last = index
                    while Zooms.isSplit(first, in: zooms) { first -= 1 }
                    while Zooms.isSplit(last + 1, in: zooms) { last += 1 }
                    own = clicks[clicks.partitioningIndex { $0.time >= zooms[first].start }..<clicks.partitioningIndex { $0.time >= zooms[last].end }]
                    if let focus = zoom.focus {
                        target = placed(focus)
                    } else if first < index {
                        // Split off and otherwise the same: nothing changes. At another amount, keep the latest click in view.
                        if zoom.amount != zooms[index - 1].amount || zooms[index - 1].focus != nil,
                           let p = own.last(where: { $0.time <= t })?.point ?? own.first?.point ?? mouse { show(p, half * 0.6) }
                    } else if let click = own.first?.point {
                        let xs = own.map(\.point.x), ys = own.map(\.point.y)
                        target = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
                        show(click, half * 0.8)   // they may not all fit at an amount set by hand
                    } else {
                        target = mouse ?? target
                    }
                }
                // Follow the mouse once it nears the edge of the view, but not when it's off somewhere else.
                if zoom.focus == nil, let p = mouse, let anchor = own.isEmpty ? p : own.last(where: { $0.time <= t })?.point,
                   Self.near(p, anchor, zoom.amount) {
                    show(p, half * 0.6)
                }
                target = CGPoint(x: min(max(target.x, half), 1 - half), y: min(max(target.y, half), 1 - half))
            }
            let goal = zoom.map { log($0.amount) } ?? 0
            // Zooming, the middle keeps pace so the view stays inside the picture; gliding sideways is gentler.
            let speed = abs(depth.value - goal) > 0.005 ? style.spring : style.spring * 0.6
            depth.step(to: goal, speed: style.spring, dt: dt)
            x.step(to: zoom == nil ? 0.5 : target.x, speed: speed, dt: dt)
            y.step(to: zoom == nil ? 0.5 : target.y, speed: speed, dt: dt)

            result.append(Camera(scale: max(exp(depth.value), 1), center: CGPoint(x: x.value, y: y.value)).keptInside)
        }
        cameras = result
    }

    func camera(at time: Double) -> Camera {
        guard !cameras.isEmpty else { return Camera() }
        return cameras[min(max(Int((time * Self.fps).rounded()), 0), cameras.count - 1)]
    }

    /// Critically damped: eases in and out without overshooting.
    private struct Spring {
        var value: CGFloat
        var velocity: CGFloat = 0

        mutating func step(to target: CGFloat, speed: CGFloat, dt: CGFloat) {
            velocity += (speed * speed * (target - value) - 2 * speed * velocity) * dt
            value += velocity * dt
        }
    }
}

nonisolated private extension Array {
    /// The first index where `belongs` turns true, in an array where it's false and then true.
    func partitioningIndex(where belongs: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if belongs(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
