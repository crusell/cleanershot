import AppKit
import SwiftUI

/// Opens annotation editor windows; one per file.
final class EditorWindows: NSObject, NSWindowDelegate {
    static let shared = EditorWindows()
    private var windows: [URL: NSWindow] = [:]
    var onSaved: ((URL) -> Void)?

    func open(_ url: URL) {
        NSApp.activate()
        if let w = windows[url] { return w.makeKeyAndOrderFront(nil) }
        guard let model = EditorModel(url: url) else { return }
        let screen = NSScreen.main?.visibleFrame ?? .init(x: 0, y: 0, width: 1440, height: 900)
        let pt = CGSize(width: model.imageSize.width / model.scale, height: model.imageSize.height / model.scale)
        let size = CGSize(width: min(max(pt.width + 60, 760), screen.width * 0.85),
                          height: min(max(pt.height + 110, 480), screen.height * 0.85))
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = url.lastPathComponent
        w.titlebarAppearsTransparent = false
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: EditorView(model: model) { [weak self] in self?.onSaved?(url) })
        w.center()
        w.makeKeyAndOrderFront(nil)
        windows[url] = w
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== w }
    }
}
