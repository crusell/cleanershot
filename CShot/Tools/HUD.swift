import AppKit
import SwiftUI

/// Small transient glass panels: toasts and countdowns. Not activating, never captured.
enum HUD {
    private static var toastPanel: NSPanel?

    static func toast(_ text: String, symbol: String = "checkmark.circle.fill") {
        toastPanel?.orderOut(nil)
        let panel = makePanel(NSHostingView(rootView:
            Label(text, systemImage: symbol)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassEffect(.regular, in: .capsule)
                .padding(10)))
        place(panel, yFraction: 0.12)
        toastPanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if toastPanel === panel { panel.orderOut(nil); toastPanel = nil }
        }
    }

    /// Shows a big countdown in the middle of `screen`; returns false if cancelled with Esc.
    static func countdown(_ seconds: Int, on screen: NSScreen?) async -> Bool {
        let state = CountdownState(remaining: seconds)
        let panel = makePanel(NSHostingView(rootView: CountdownView(state: state)))
        place(panel, on: screen, yFraction: 0.5)
        var cancelled = false
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { if $0.keyCode == 53 { cancelled = true } }
        defer { if let monitor { NSEvent.removeMonitor(monitor) }; panel.orderOut(nil) }
        while state.remaining > 0 {
            try? await Task.sleep(for: .seconds(1))
            if cancelled { return false }
            state.remaining -= 1
        }
        return true
    }

    private static func makePanel(_ view: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private static func place(_ panel: NSPanel, on screen: NSScreen? = nil, yFraction: CGFloat) {
        guard let s = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: s.frame.midX - size.width / 2, y: s.frame.minY + s.frame.height * yFraction - size.height / 2))
        panel.orderFrontRegardless()
    }
}

@Observable private final class CountdownState {
    var remaining: Int
    init(remaining: Int) { self.remaining = remaining }
}

private struct CountdownView: View {
    let state: CountdownState
    var body: some View {
        Text("\(state.remaining)")
            .font(.system(size: 72, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .animation(.snappy, value: state.remaining)
            .frame(width: 140, height: 140)
            .glassEffect(.regular, in: .circle)
            .padding(20)
    }
}
