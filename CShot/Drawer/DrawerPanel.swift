import AppKit
import Observation
import SwiftUI

/// Floating, non-activating panel in the bottom-left corner that hosts the drawer.
final class DrawerPanel {
    private let store: DrawerStore
    private let panel: NSPanel
    private var hideTask: Task<Void, Never>?

    init(store: DrawerStore, actions: DrawerActions) {
        self.store = store
        panel = .overlay(.zero, level: .floating, clickThrough: false,
                         content: FirstMouseHostingView(rootView: DrawerView(store: store, actions: actions)))
        Task { [weak self] in
            for await _ in Observations({ store.items.count }) { self?.refresh() }
        }
    }

    var isVisible: Bool { panel.isVisible }
    var frame: CGRect { panel.frame }

    /// With `hidingAfter` seconds (0 = never), hides itself then, but not while the pointer is on it or a button is held (e.g. dragging a card out).
    func show(hidingAfter seconds: Int = 0) {
        guard !store.items.isEmpty else { return hide() }
        layout()
        panel.orderFrontRegardless()
        hideTask?.cancel()
        guard seconds > 0 else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            while !Task.isCancelled, let self {
                if !panel.frame.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 { return hide() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func hide() {
        hideTask?.cancel()
        panel.orderOut(nil)
    }

    func toggle() { isVisible ? hide() : show() }

    /// Re-fits the panel after the item list changes.
    /// Grows immediately; shrinks (or hides) after the removal animation so cards aren't clipped.
    private func refresh() {
        guard isVisible else { return }
        if targetHeight() >= panel.frame.height { return layout() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            if store.items.isEmpty { hide() } else if isVisible { layout() }
        }
    }

    private var visibleFrame: CGRect { (NSScreen.underMouse ?? NSScreen.screens[0]).visibleFrame }

    /// Card 125 + padding 8 + spacing 10 per item, plus footer and outer padding (see DrawerView).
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
