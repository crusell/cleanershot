import SwiftUI

/// Lies over the video editor's preview where the webcam bubble is: drag it anywhere, also partly or wholly off the
/// screen picture. While dragging, an outline shows where it will go; the picture settles when it's dropped.
struct WebcamHandle: View {
    let canvas: VideoCanvas
    /// Newer than the canvas's while the preview catches up, so quick nudges add up. nil: in its corner.
    let place: CGPoint?
    /// nil: back to its corner.
    let moved: (CGPoint?) -> Void
    @State private var dragged: CGPoint?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            // The preview shows the canvas scaled to fit, in the middle.
            let fit = min(geo.size.width / canvas.size.width, geo.size.height / canvas.size.height)
            let left = (geo.size.width - canvas.size.width * fit) / 2, top = (geo.size.height - canvas.size.height * fit) / 2
            let bubble = canvas.webcamFrame(scale: 1)
            let target = dragged.map(canvas.webcamFrame(at:)) ?? bubble
            let radius = (canvas.webcam ?? WebcamStyle()).radius(height: bubble.height) * fit
            let active = hovering || focused || dragged != nil

            RoundedRectangle(cornerRadius: radius)
                .fill(.white.opacity(dragged == nil ? 0.001 : 0.25))
                .strokeBorder(.white.opacity(active ? 0.95 : 0), style: StrokeStyle(lineWidth: 2, dash: dragged == nil ? [] : [6, 4]))
                .shadow(radius: active ? 3 : 0)
                .frame(width: target.width * fit, height: target.height * fit)
                .contentShape(.rect(cornerRadius: radius))
                .onHover { inside in
                    guard inside != hovering else { return }
                    hovering = inside
                    if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)   // its own space moves along
                    .onChanged { drag in
                        let middle = CGPoint(x: bubble.midX + drag.translation.width / fit, y: bubble.midY - drag.translation.height / fit)
                        dragged = canvas.place(at: middle, snap: 10 / fit)
                    }
                    .onEnded { _ in
                        if let dragged { moved(dragged) }
                        dragged = nil
                    })
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onMoveCommand { nudge($0) }
                .contextMenu { Button("Back to Its Corner") { moved(nil) }.disabled(place == nil) }
                .help("Drag to move the webcam, also off the screen. Arrow keys nudge it.")
                .accessibilityElement()
                .accessibilityLabel("Webcam")
                .accessibilityValue(place == nil ? "In its corner" : "Moved")
                .accessibilityAction(named: "Move Left") { nudge(.left) }
                .accessibilityAction(named: "Move Right") { nudge(.right) }
                .accessibilityAction(named: "Move Up") { nudge(.up) }
                .accessibilityAction(named: "Move Down") { nudge(.down) }
                .accessibilityAction(named: "Back to Its Corner") { moved(nil) }
                .offset(x: left + target.minX * fit, y: top + (canvas.size.height - target.maxY) * fit)
        }
        .onDisappear { if hovering { NSCursor.pop() } }
    }

    /// A step of 2% of the screen picture.
    private func nudge(_ direction: MoveCommandDirection) {
        var p = place ?? canvas.webcamPlace
        switch direction {
        case .left: p.x -= 0.02
        case .right: p.x += 0.02
        case .up: p.y += 0.02
        case .down: p.y -= 0.02
        default: return
        }
        moved(canvas.limited(p))
    }
}
