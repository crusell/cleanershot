import AppKit
import SwiftUI

/// Opens annotation editor windows; one per file.
final class EditorWindows {
    static let shared = EditorWindows()
    private let windows = FileWindows()
    var onSaved: ((URL) -> Void)?

    func close(_ url: URL, into target: CGRect?) { windows.close(url, into: target) }

    func open(_ url: URL) {
        windows.show(url) {
            guard let model = EditorModel(url: url) else { return nil }
            let screen = NSScreen.underMouse?.visibleFrame ?? .init(x: 0, y: 0, width: 1440, height: 900)
            let pt = CGSize(width: model.imageSize.width / model.scale, height: model.imageSize.height / model.scale)
            let size = CGSize(width: min(max(pt.width + 60, 940), screen.width * 0.9),
                              height: min(max(pt.height + 110, 480), screen.height * 0.85))
            // A hosting controller, so the view's toolbar becomes the window's.
            let w = NSWindow(contentViewController: NSHostingController(rootView: EditorView(model: model) { [weak self] in self?.onSaved?(url) }))
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.setContentSize(size)
            return w
        }
    }
}
