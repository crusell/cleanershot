import AppKit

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

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        onClose?(w)
        windows = windows.filter { $0.value !== w }
    }
}
