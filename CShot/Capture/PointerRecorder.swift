import AppKit

/// Notes mouse position and clicks while a recording runs, and when (never what) the user types or scrolls, for automatic zoom.
final class PointerRecorder {
    private let rect: CGRect   // recorded area, Cocoa global coordinates
    private var clicks: [PointerTrack.Sample] = []
    private var moves: [PointerTrack.Sample] = []
    private var keys: [Double] = []
    private var scrolls: [Double] = []
    private var looks: [PointerTrack.Look] = []
    private var prints: [Int] = []   // one per look, to recognise it again
    private var changes: [PointerTrack.Change] = []
    private var monitor: Any?
    private var timer: Timer?
    /// System uptime at the video's first frame. Samples are timed by uptime until `stop`.
    var videoStart: TimeInterval?

    init(rect: CGRect) {
        self.rect = rect
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self else { return }
            let p = self.position
            if CGRect(x: 0, y: 0, width: 1, height: 1).contains(p) { self.clicks.append(.init(time: e.timestamp, point: p)) }
        }
        timer = .onMain(every: 1 / 30) { [weak self] in
            guard let self else { return }
            let p = self.position
            let now = ProcessInfo.processInfo.systemUptime
            if p != self.moves.last?.point { self.moves.append(.init(time: now, point: p)) }
            Self.note(.keyDown, at: now, in: &self.keys)
            Self.note(.scrollWheel, at: now, in: &self.scrolls)
            self.noteLook(at: now)
        }
    }

    /// Notes the pointer's picture when it changes. Animated pointers would add up, so there's a limit.
    private func noteLook(at now: TimeInterval) {
        guard let cursor = NSCursor.currentSystem else { return }
        let reps = cursor.image.representations.compactMap { $0 as? NSBitmapImageRep }
        var hasher = Hasher()
        hasher.combine(cursor.hotSpot.x); hasher.combine(cursor.hotSpot.y)
        hasher.combine(cursor.image.size.width); hasher.combine(cursor.image.size.height)
        if let small = reps.first, let bytes = small.bitmapData {
            hasher.combine(bytes: UnsafeRawBufferPointer(start: bytes, count: small.bytesPerRow * small.pixelsHigh))
        }
        let print = hasher.finalize()
        var look = prints.firstIndex(of: print)
        if look == nil, looks.count < 40, cursor.image.size.width > 0, cursor.image.size.height > 0,
           let png = reps.max(by: { $0.pixelsWide < $1.pixelsWide })?.representation(using: .png, properties: [:]) {
            looks.append(.init(png: png, size: cursor.image.size, hotSpot: cursor.hotSpot))
            prints.append(print)
            look = looks.count - 1
        }
        if let look, look != changes.last?.look { changes.append(.init(time: now, look: look)) }
    }

    /// Adds when the system last saw such an event, if that's news. It tells the time only, and needs no permission.
    private static func note(_ type: CGEventType, at now: TimeInterval, in times: inout [Double]) {
        let time = now - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
        if time > (times.last ?? now - 1) + 0.25 { times.append(time) }
    }

    private var position: CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: (p.x - rect.minX) / rect.width, y: (p.y - rect.minY) / rect.height)
    }

    /// Stops and returns what was noted, timed from the start of the video.
    func stop() -> PointerTrack? {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        timer?.invalidate()
        timer = nil
        guard let videoStart else { return nil }
        func shift(_ s: PointerTrack.Sample) -> PointerTrack.Sample { .init(time: s.time - videoStart, point: s.point) }
        var track = PointerTrack(clicks: clicks.map(shift).filter { $0.time >= 0 }, moves: moves.map(shift),
                                 keys: keys.map { $0 - videoStart }.filter { $0 >= 0 }, scrolls: scrolls.map { $0 - videoStart }.filter { $0 >= 0 })
        track.looks = looks
        track.changes = changes.map { .init(time: $0.time - videoStart, look: $0.look) }
        track.area = rect.size
        return track
    }
}
