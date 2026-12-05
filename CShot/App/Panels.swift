import AppKit

extension NSPanel {
    /// Borderless, transparent, non-activating panel on every Space. Used for HUDs, frames and overlays.
    static func overlay(_ rect: CGRect, level: NSWindow.Level = .statusBar, clickThrough: Bool = true,
                        content: NSView) -> NSPanel {
        let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.setFrame(rect, display: false)
        p.contentView = content
        p.level = level
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = clickThrough
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return p
    }

    /// A coloured frame drawn just outside `rect`, so it never appears inside a capture of that rect.
    static func regionFrame(around rect: CGRect, color: NSColor) -> NSPanel {
        overlay(rect.insetBy(dx: -3, dy: -3), content: RegionFrameView(color: color))
    }
}

private final class RegionFrameView: NSView {
    let color: NSColor
    init(color: NSColor) { self.color = color; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let halo = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.3).setStroke()
        halo.lineWidth = 1
        halo.stroke()
        let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3)
        color.setStroke()
        line.lineWidth = 2
        line.stroke()
    }
}

extension NSScreen {
    static var underMouse: NSScreen? {
        screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? main
    }
}

enum SystemSettings {
    enum Pane: String { case screenRecording = "Privacy_ScreenCapture", microphone = "Privacy_Microphone", camera = "Privacy_Camera" }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}
