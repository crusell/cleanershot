import CoreGraphics

/// How the automatic zoom behaves.
nonisolated struct ZoomStyle: Codable, Equatable, Sendable {
    enum Speed: String, Codable, CaseIterable { case slow, normal, fast }

    var amount: CGFloat = 2
    var speed = Speed.normal
    var hold = 2.0           // seconds to stay zoomed in after the last click
    var followsMouse = true

    /// Spring speed; the zoom is nearly done after about 5 / this many seconds.
    fileprivate var spring: CGFloat {
        switch speed { case .slow: 5.5; case .normal: 8.5; case .fast: 13 }
    }
    /// Starts this long before the click, so it's mostly zoomed in when the click happens.
    fileprivate var lead: Double { 3.8 / spring }
}

/// Turns clicks into smooth camera moves: zoom in just before a click, follow the mouse, zoom out when it goes quiet.
nonisolated struct ZoomPlan: Sendable {
    struct Camera: Sendable, Equatable {
        var scale: CGFloat = 1
        /// Middle of the visible part, 0...1. Always keeps the view inside the picture.
        var center = CGPoint(x: 0.5, y: 0.5)
    }

    static let tail = 1.5       // ignore clicks this close to the end (stopping the recording)
    private static let fps = 60.0

    let segments: [ClosedRange<Double>]
    private let cameras: [Camera]   // one per 1/60 s; empty when nothing zooms

    init(track: PointerTrack, duration: Double, style: ZoomStyle) {
        let zoom = style.amount, lead = style.lead, pan = style.spring * 0.75
        let joinGap = style.hold + lead + 1.2   // closer clicks share one zoom instead of bouncing out and in
        let clicks = track.clicks.filter { $0.time < duration - Self.tail }.sorted { $0.time < $1.time }
        var groups: [(first: PointerTrack.Sample, last: Double)] = []
        for c in clicks {
            if let g = groups.last, c.time - g.last < joinGap { groups[groups.count - 1].last = c.time }
            else { groups.append((c, c.time)) }
        }
        segments = groups.map { max(0, $0.first.time - lead)...($0.last + style.hold) }
        guard !groups.isEmpty, zoom > 1 else { cameras = []; return }

        let half = 0.5 / zoom   // half the visible part when fully zoomed in
        func inside(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, half), 1 - half), y: min(max(p.y, half), 1 - half))
        }
        var scale = Spring(value: 1, speed: style.spring)
        var x = Spring(value: 0.5, speed: pan), y = Spring(value: 0.5, speed: pan)
        var target = CGPoint(x: 0.5, y: 0.5)
        var group = 0, entered = -1, move = 0
        var result: [Camera] = []
        result.reserveCapacity(Int(duration * Self.fps) + 1)

        for i in 0...Int(duration * Self.fps) {
            let t = Double(i) / Self.fps
            while group < segments.count, t > segments[group].upperBound { group += 1 }
            let active = group < segments.count && segments[group].contains(t)
            if active {
                if entered != group {
                    entered = group
                    target = inside(groups[group].first.point)
                    if scale.value < 1.002 { x = Spring(value: target.x, speed: pan); y = Spring(value: target.y, speed: pan) }
                }
                // Without following, go from click to click.
                let moves = style.followsMouse ? track.moves : clicks
                while move + 1 < moves.count, moves[move + 1].time <= t { move += 1 }
                // Follow the mouse once it nears the edge of the view; small movements don't move the camera.
                if t >= groups[group].first.time, move < moves.count, moves[move].time <= t {
                    let p = moves[move].point, slack = half * 0.6
                    target = inside(CGPoint(x: min(max(target.x, p.x - slack), p.x + slack),
                                            y: min(max(target.y, p.y - slack), p.y + slack)))
                }
            }
            scale.step(to: active ? zoom : 1, dt: 1 / Self.fps)
            x.step(to: target.x, dt: 1 / Self.fps)
            y.step(to: target.y, dt: 1 / Self.fps)
            // Move towards the target in step with the zoom, so the view never leaves the picture.
            let s = min(max(scale.value, 1), zoom)
            let k = (1 - 1 / s) / (1 - 1 / zoom)
            result.append(Camera(scale: s, center: CGPoint(x: 0.5 + (x.value - 0.5) * k, y: 0.5 + (y.value - 0.5) * k)))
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
        let speed: CGFloat

        init(value: CGFloat, speed: CGFloat) { self.value = value; self.speed = speed }

        mutating func step(to target: CGFloat, dt: CGFloat) {
            velocity += (speed * speed * (target - value) - 2 * speed * velocity) * dt
            value += velocity * dt
        }
    }
}
