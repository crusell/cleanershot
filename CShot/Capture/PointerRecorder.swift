import AppKit

/// Notes mouse position and clicks while a recording runs, for automatic zoom.
final class PointerRecorder {
    private let rect: CGRect   // recorded area, Cocoa global coordinates
    private var clicks: [PointerTrack.Sample] = []
    private var moves: [PointerTrack.Sample] = []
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
            if p != self.moves.last?.point { self.moves.append(.init(time: ProcessInfo.processInfo.systemUptime, point: p)) }
        }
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
        return PointerTrack(clicks: clicks.map(shift).filter { $0.time >= 0 }, moves: moves.map(shift))
    }
}
