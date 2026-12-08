import AppKit
import AVFoundation
import QuartzCore

/// Click-through window that draws a ring at every mouse click. It's included in the recording.
final class ClickHighlighter: RecordingOverlay {
    private let window: NSPanel
    private var monitor: Any?

    init(screen: NSScreen) {
        let view = NSView()
        view.wantsLayer = true
        window = .overlay(screen.frame, level: .screenSaver, content: view)
    }

    var windowID: CGWindowID? { CGWindowID(window.windowNumber) }

    func show() {
        window.orderFrontRegardless()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            self?.ring(at: NSEvent.mouseLocation, color: e.type == .rightMouseDown ? .systemBlue : .systemYellow)
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window.orderOut(nil)
    }

    private func ring(at global: CGPoint, color: NSColor) {
        guard let layer = window.contentView?.layer else { return }
        let p = CGPoint(x: global.x - window.frame.minX, y: global.y - window.frame.minY)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -18, y: -18, width: 36, height: 36), transform: nil)
        ring.position = p
        ring.fillColor = color.withAlphaComponent(0.35).cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 3
        layer.addSublayer(ring)

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.5
        grow.toValue = 1.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.opacity = 0
        ring.add(group, forKey: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { ring.removeFromSuperlayer() }
    }
}

/// Draggable webcam bubble. Captured with the screen, or (`separate`) saved to its own file for zoom recordings.
final class WebcamBubble: RecordingOverlay {
    private let panel: NSPanel
    private let box = SessionBox()
    private let recorder: WebcamRecorder?

    init?(near rect: CGRect, webcam: Webcam?, style: WebcamStyle, separate: Bool) async {
        recorder = separate ? WebcamRecorder() : nil
        guard await AVCaptureDevice.requestAccess(for: .video),
              let device = Webcam.device(preferring: webcam),
              let input = try? AVCaptureDeviceInput(device: device), box.session.canAddInput(input) else { return nil }
        box.session.addInput(input)
        if let output = recorder?.output, box.session.canAddOutput(output) { box.session.addOutput(output) }

        let frame = style.frame(in: rect, height: style.points, margin: 24)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.cornerRadius = style.radius(height: frame.height)
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = style.border ? 3 : 0
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        let preview = AVCaptureVideoPreviewLayer(session: box.session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        preview.connection?.automaticallyAdjustsVideoMirroring = false
        preview.connection?.isVideoMirrored = style.mirrored
        view.layer?.addSublayer(preview)
        panel = .overlay(frame, level: .floating, clickThrough: false, content: view)
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
    }

    var windowID: CGWindowID? { recorder == nil ? CGWindowID(panel.windowNumber) : nil }

    func videoStarted(at uptime: TimeInterval, url: URL) {
        recorder?.begin(at: uptime, recording: url, clock: box.session.synchronizationClock)
    }

    func finish() async { await recorder?.finish() }

    func show() {
        let box = box
        Task.detached { box.start() }
        panel.orderFrontRegardless()
    }

    func close() {
        recorder?.cancel()
        let box = box
        Task.detached { box.stop() }
        panel.orderOut(nil)
    }
}

/// AVCaptureSession is thread-safe for start/stop; this lets it cross to a background task.
nonisolated private final class SessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
    func start() { session.startRunning() }
    func stop() { session.stopRunning() }
}
