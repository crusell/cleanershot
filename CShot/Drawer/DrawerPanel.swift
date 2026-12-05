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
        panel.contentView = NSHostingView(rootView: DrawerView(store: store))
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        guard !store.items.isEmpty else { return hide() }
        layout()
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }

    func toggle() { isVisible ? hide() : show() }

    /// Re-fits the panel after the item list changes.
    func refresh() {
        if store.items.isEmpty { hide() } else if isVisible { layout() }
    }

    private func layout() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let height = min(CGFloat(store.items.count) * 143 + 60, vf.height - 24)
        panel.setFrame(NSRect(x: vf.minX + 12, y: vf.minY + 12, width: 232, height: height), display: true)
    }
}
