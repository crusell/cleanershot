import AppKit
import QuartzCore

/// One window per file: reopening a file focuses its window; closed windows are released.
final class FileWindows: NSObject, NSWindowDelegate {
    private var windows: [URL: NSWindow] = [:]
    var onClose: ((NSWindow) -> Void)?

    func show(_ url: URL, make: () -> NSWindow?) {
        NSApp.activate()
        if let w = windows[url] { return w.makeKeyAndOrderFront(nil) }
        guard let w = make() else { return }
        w.title = url.lastPathComponent
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.makeKeyAndOrderFront(nil)
        windows[url] = w
    }

    /// Closes the file's window, shrinking it into `target` (e.g. the drawer) first when given.
    func close(_ url: URL, into target: CGRect?) {
        guard let w = windows[url] else { return }
        guard let target, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return w.close() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            w.animator().setFrame(target, display: true)
            w.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { w.close() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        onClose?(w)
        windows = windows.filter { $0.value !== w }
    }
}
