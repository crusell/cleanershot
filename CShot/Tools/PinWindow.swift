import AppKit
import SwiftUI

/// Pins a screenshot above all windows. Drag to move, resize from edges, scroll to change opacity,
/// double-click or Esc to close.
final class PinWindows: NSObject, NSWindowDelegate {
    static let shared = PinWindows()
    private var panels: Set<NSPanel> = []

    func pin(_ url: URL) {
        guard let image = NSImage(contentsOf: url), let cg = Library.loadImage(url) else { return }
        let scale = Library.scale(of: url)
        var size = CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
        if let vf = NSScreen.main?.visibleFrame, size.width > vf.width * 0.6 {
            size = CGSize(width: vf.width * 0.6, height: size.height * vf.width * 0.6 / size.width)
        }
        let panel = PinPanel(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentAspectRatio = size
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: PinView(image: image, url: url) { [weak panel] in panel?.close() })
        panel.center()
        panel.orderFrontRegardless()
        panels.insert(panel)
    }

    func windowWillClose(_ notification: Notification) {
        if let p = notification.object as? NSPanel { panels.remove(p) }
    }
}

private final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func scrollWheel(with event: NSEvent) {
        alphaValue = min(1, max(0.2, alphaValue + event.scrollingDeltaY * 0.005))
    }
}

private struct PinView: View {
    let image: NSImage
    let url: URL
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: close) { Label("Close", systemImage: "xmark").labelStyle(.iconOnly) }
                        .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.small).padding(6)
                }
            }
            .onHover { hovering = $0 }
            .onTapGesture(count: 2, perform: close)
            .contextMenu {
                Button("Copy") { Library.copyToPasteboard(url, isVideo: false) }
                Button("Close", action: close)
            }
            .accessibilityLabel("Pinned screenshot")
    }
}
