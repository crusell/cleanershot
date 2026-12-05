import AppKit
import SwiftUI

/// Repeatedly captures an area while the user scrolls, and stitches the frames into one tall image.
final class ScrollingCapture {
    private let rect: CGRect
    private let screen: NSScreen
    private var frames: [CGImage] = []
    private var offsets: [Int] = []
    private var lastLuma: Stitcher.Luma?
    private var running = true
    private var panel: NSPanel?
    private var border: NSWindow?
    private let state = ScrollState()
    private static let maxHeight = 30_000

    init(rect: CGRect, screen: NSScreen) {
        self.rect = rect
        self.screen = screen
    }

    /// Returns the stitched image, or nil if cancelled.
    func run() async -> CGImage? {
        showChrome()
        defer { panel?.orderOut(nil); border?.orderOut(nil) }
        while running {
            await grab()
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard !state.cancelled, frames.count > 0 else { return nil }
        return Stitcher.compose(frames, offsets: offsets)
    }

    private func grab() async {
        guard let image = try? await Capture.area(rect, on: screen), let luma = Stitcher.Luma(image) else { return }
        guard let last = lastLuma else {
            frames = [image]; offsets = [0]; lastLuma = luma
            return
        }
        guard let dy = Stitcher.offset(last, luma), dy > 0 else { return }
        frames.append(image)
        offsets.append(dy)
        lastLuma = luma
        let height = image.height + offsets.dropFirst().reduce(0, +)
        state.pixelHeight = height
        if height >= Self.maxHeight { running = false }
    }

    private func showChrome() {
        let b = NSWindow(contentRect: rect.insetBy(dx: -3, dy: -3), styleMask: .borderless, backing: .buffered, defer: false)
        b.level = .statusBar
        b.isOpaque = false
        b.backgroundColor = .clear
        b.ignoresMouseEvents = true
        b.isReleasedWhenClosed = false
        b.contentView = BorderView()
        b.orderFrontRegardless()
        border = b

        let view = NSHostingView(rootView: ScrollControls(state: state,
            done: { [weak self] in self?.running = false },
            cancel: { [weak self] in self?.state.cancelled = true; self?.running = false }))
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = view
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        let size = view.fittingSize
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
        if origin.y < screen.frame.minY { origin.y = rect.minY + 8 }
        p.setFrameOrigin(origin)
        p.orderFrontRegardless()
        panel = p
    }
}

@Observable private final class ScrollState {
    var pixelHeight = 0
    var cancelled = false
}

private struct ScrollControls: View {
    let state: ScrollState
    let done: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
            Text(state.pixelHeight == 0 ? "Scroll down slowly" : "\(state.pixelHeight) px")
                .monospacedDigit()
                .frame(minWidth: 120, alignment: .leading)
            Button("Cancel", action: cancel).buttonStyle(.glass)
            Button("Done", action: done).buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(8)
    }
}

private final class BorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3)
        path.lineWidth = 2
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}
