import CoreGraphics

/// How the pointer the editor draws looks.
nonisolated struct CursorStyle: Codable, Equatable, Sendable {
    var size: CGFloat = 1.5         // times its size on screen
    var hidesWhenStill = false
}

/// The recorded mouse movement, smoothed for drawing: no jitter, but exactly on the spot at every click.
nonisolated struct CursorPath: Sendable {
    struct State: Sendable, Equatable {
        var point: CGPoint          // 0...1 of the recorded screen, origin bottom-left
        var look: Int               // index into the track's looks
        var press: CGFloat = 1      // size: dips at a click
        var opacity: CGFloat = 1
    }

    private static let smoothing = 0.06    // seconds; the mouse's path is averaged over about three times this
    private static let still = 2.0         // hidden after this long without moving, if the style says so

    private let samples: [PointerTrack.Sample]   // moves and clicks, in order
    private let clicks: [Double]
    private let changes: [PointerTrack.Change]
    private let hidesWhenStill: Bool

    /// nil when the track has nothing to draw.
    init?(track: PointerTrack, style: CursorStyle) {
        guard track.hasLooks, !(track.moves.isEmpty && track.clicks.isEmpty) else { return nil }
        // At the same moment the click comes last: that's where the pointer is then.
        samples = (track.moves.map { ($0, 0) } + track.clicks.map { ($0, 1) }).sorted { ($0.0.time, $0.1) < ($1.0.time, $1.1) }.map(\.0)
        clicks = track.clicks.map(\.time).sorted()
        changes = track.changes.sorted { $0.time < $1.time }
        hidesWhenStill = style.hidesWhenStill
    }

    /// The last sample at or before `time`, or the first one.
    private func index(at time: Double) -> Int {
        var low = 0, high = samples.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if samples[middle].time <= time { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// Where the mouse really was. It's only noted when it moves, so between far-apart notes it rested and then moved.
    private func raw(_ time: Double) -> CGPoint {
        let i = index(at: time), a = samples[i]
        guard a.time <= time, i + 1 < samples.count else { return a.point }
        let b = samples[i + 1], start = max(a.time, b.time - 1 / 30)
        let k = min(max((time - start) / max(b.time - start, 1e-6), 0), 1)
        return CGPoint(x: a.point.x + (b.point.x - a.point.x) * k, y: a.point.y + (b.point.y - a.point.y) * k)
    }

    func state(at time: Double) -> State {
        // Average over a moment before and after, so nothing lags; ever less near a click, and nothing at it.
        var dip = 0.0, apart = Double.infinity
        for click in clicks {
            apart = min(apart, abs(click - time))
            dip = max(dip, time < click ? 1 - (click - time) / 0.05 : 1 - (time - click) / 0.25)   // down just before, back up after
        }
        let sigma = min(Self.smoothing, apart * 0.5), step = 1 / 240.0
        var sum = CGPoint.zero, total = 0.0
        for k in -Int(sigma * 3 / step)...Int(sigma * 3 / step) {
            let weight = sigma > 0 ? exp(-pow(Double(k) * step / sigma, 2) / 2) : 1, p = raw(time + Double(k) * step)
            sum.x += p.x * weight; sum.y += p.y * weight; total += weight
        }

        // Fades out when it's been still for a while, and is back just as it moves again.
        var opacity = 1.0
        if hidesWhenStill {
            let i = index(at: time)
            let since = time - samples[i].time, until = i + 1 < samples.count ? samples[i + 1].time - time : .infinity
            opacity = min(max(1 - (since - Self.still) / 0.4, 1 - (until - 0.05) / 0.15, 0), 1)
        }
        return State(point: CGPoint(x: sum.x / total, y: sum.y / total), look: changes.last { $0.time <= time }?.look ?? changes[0].look,
                     press: 1 - 0.2 * dip, opacity: opacity)
    }
}
