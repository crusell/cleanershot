import AppKit
import AVFoundation
import QuartzCore

/// Click-through window that draws a ring at every mouse click. It's included in the recording.
final class ClickHighlighter {
    private let window: NSWindow
    private var monitor: Any?

    init(screen: NSScreen) {
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSView()
        window.contentView?.wantsLayer = true
    }

    var windowID: CGWindowID { CGWindowID(window.windowNumber) }

    func start() {
        window.orderFrontRegardless()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            self?.ring(at: NSEvent.mouseLocation, color: e.type == .rightMouseDown ? .systemBlue : .systemYellow)
        }
    }

    func stop() {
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

/// Round, draggable webcam bubble. It's included in the recording.
final class WebcamBubble {
    private let panel: NSPanel
    private let box = SessionBox()

    init?(near rect: CGRect) async {
        guard await AVCaptureDevice.requestAccess(for: .video),
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), box.session.canAddInput(input) else { return nil }
        box.session.addInput(input)

        let size: CGFloat = 180
        panel = NSPanel(contentRect: CGRect(x: rect.maxX - size - 24, y: rect.minY + 24, width: size, height: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = NSView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true
        view.layer?.cornerRadius = size / 2
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        let preview = AVCaptureVideoPreviewLayer(session: box.session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        preview.connection?.automaticallyAdjustsVideoMirroring = false
        preview.connection?.isVideoMirrored = true
        view.layer?.addSublayer(preview)
        panel.contentView = view
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }

    func show() {
        let box = box
        Task.detached { box.start() }
        panel.orderFrontRegardless()
    }

    func close() {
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
