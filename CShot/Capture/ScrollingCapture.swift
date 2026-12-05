import AppKit
import SwiftUI

/// Repeatedly captures an area while the user scrolls, and stitches the frames into one tall image.
final class ScrollingCapture {
    private let rect: CGRect
    private let screen: NSScreen
    private let hidingDesktopIcons: Bool
    private let state = ScrollState()
    /// The first frame, then only the rows each later frame revealed.
    private var pieces: [CGImage] = []
    private var lastLuma: Stitcher.Luma?
    private static let maxHeight = 30_000

    init(rect: CGRect, screen: NSScreen, hidingDesktopIcons: Bool) {
        self.rect = rect
        self.screen = screen
        self.hidingDesktopIcons = hidingDesktopIcons
    }

    /// Returns the stitched image, or nil if cancelled.
    func run() async -> CGImage? {
        guard let capturer = try? await AreaCapturer(rect: rect, screen: screen, hidingDesktopIcons: hidingDesktopIcons)
        else { return nil }
        let frame = NSPanel.regionFrame(around: rect, color: .controlAccentColor)
        let controls = makeControls()
        frame.orderFrontRegardless()
        controls.orderFrontRegardless()
        defer { frame.orderOut(nil); controls.orderOut(nil) }

        while state.outcome == .running {
            if let image = try? await capturer.capture() { await add(image) }
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard state.outcome == .done, !pieces.isEmpty else { return nil }
        let pieces = pieces
        return await Task.detached { Stitcher.stack(pieces) }.value
    }

    private func add(_ image: CGImage) async {
        let last = lastLuma
        // Row matching is CPU-heavy; keep it off the main thread.
        let (luma, dy) = await Task.detached { () -> (Stitcher.Luma?, Int?) in
            guard let luma = Stitcher.Luma(image) else { return (nil, nil) }
            return (luma, last.flatMap { Stitcher.offset($0, luma) })
        }.value
        guard let luma else { return }
        if last == nil {
            pieces = [image]
        } else {
            guard let dy, dy > 0, let strip = Stitcher.bottomStrip(of: image, rows: dy) else { return }
            pieces.append(strip)
        }
        lastLuma = luma
        state.pixelHeight += last == nil ? image.height : dy ?? 0
        if state.pixelHeight >= Self.maxHeight { state.outcome = .done }
    }

    private func makeControls() -> NSPanel {
        let state = state
        let view = NSHostingView(rootView: ScrollControls(state: state,
                                                          done: { state.outcome = .done },
                                                          cancel: { state.outcome = .cancelled }))
        let size = view.fittingSize
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
        if origin.y < screen.frame.minY { origin.y = rect.minY + 8 }
        return .overlay(CGRect(origin: origin, size: size), clickThrough: false, content: view)
    }
}

@Observable private final class ScrollState {
    enum Outcome { case running, done, cancelled }
    var outcome = Outcome.running
    var pixelHeight = 0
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
