import AppKit
import SwiftUI

extension NSPanel {
    /// Borderless, transparent, non-activating panel on every Space. Used for HUDs, frames and overlays.
    static func overlay(_ rect: CGRect, level: NSWindow.Level = .statusBar, clickThrough: Bool = true,
                        extraStyle: NSWindow.StyleMask = [], content: NSView) -> Self {
        let p = Self(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel, extraStyle], backing: .buffered, defer: false)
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

    /// A panel sized to fit a SwiftUI view, at `origin(size)`.
    static func hosting(_ view: some View, clickThrough: Bool = true, origin: (CGSize) -> CGPoint = { _ in .zero }) -> NSPanel {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        return overlay(CGRect(origin: origin(size), size: size), clickThrough: clickThrough, content: host)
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
    /// The screen containing `point` (Cocoa global coordinates), else the main screen.
    static func containing(_ point: CGPoint) -> NSScreen? {
        screens.first { $0.frame.contains(point) } ?? main
    }

    static var underMouse: NSScreen? { containing(NSEvent.mouseLocation) }
}

extension Timer {
    /// A repeating main-run-loop timer that keeps firing while menus are open.
    static func onMain(every interval: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
        let t = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated(body) }
        RunLoop.main.add(t, forMode: .common)
        return t
    }
}

extension NSWindow {
    /// Titled, chrome-less guide window (welcome guide, sharing setup) hosting `view`.
    static func guide(_ view: some View, size: CGSize, delegate: NSWindowDelegate) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = delegate
        w.contentView = NSHostingView(rootView: view)
        w.center()
        return w
    }

    /// Brings it forward even when the app isn't active yet (e.g. at login).
    func present() {
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    /// Tallest a guide window may be on the main screen, so short (low-res) displays scroll instead of clipping.
    static var guideMaxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 60 }
}

enum SystemSettings {
    enum Pane: String {
        case screenRecording = "com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"
        case microphone = "com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"
        case camera = "com.apple.settings.PrivacySecurity.extension?Privacy_Camera"
        case keyboard = "com.apple.Keyboard-Settings.extension"
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:\(pane.rawValue)") { NSWorkspace.shared.open(url) }
    }
}
