import AppKit
import SwiftUI

/// Floating, non-activating panel in the bottom-left corner that hosts the drawer.
final class DrawerPanel {
    private let store: DrawerStore
    private let panel: NSPanel

    init(store: DrawerStore) {
        self.store = store
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = FirstMouseHostingView(rootView: DrawerView(store: store))
    }

    var isVisible: Bool { panel.isVisible }
    var frame: CGRect { panel.frame }

    func show() {
        guard !store.items.isEmpty else { return hide() }
        layout()
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }

    func toggle() { isVisible ? hide() : show() }

    /// Re-fits the panel after the item list changes.
    /// Grows immediately; shrinks (or hides) after the removal animation so cards aren't clipped.
    func refresh() {
        guard isVisible else { return }
        if targetHeight() >= panel.frame.height { return layout() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            if store.items.isEmpty { hide() } else if isVisible { layout() }
        }
    }

    private var visibleFrame: CGRect { (NSScreen.main ?? NSScreen.screens[0]).visibleFrame }

    private func targetHeight() -> CGFloat {
        store.items.isEmpty ? 0 : min(CGFloat(store.items.count) * 143 + 60, visibleFrame.height - 24)
    }

    private func layout() {
        let vf = visibleFrame
        panel.setFrame(NSRect(x: vf.minX + 12, y: vf.minY + 12, width: 232, height: targetHeight()), display: true)
    }
}

/// The panel never becomes key, so every click is a "first mouse" click; deliver it instead of dropping it.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
