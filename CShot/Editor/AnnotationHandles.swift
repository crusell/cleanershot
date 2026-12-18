import SwiftUI

/// Lies over the video editor's preview while it's paused: click an annotation to select it, drag it to move it, drag
/// its handles to reshape or resize it, double-click it to change its text and look. Arrow keys nudge the selected
/// one, ⌫ removes it, Esc lets go of it. While dragging, an outline shows the change; the picture follows when it's dropped.
struct AnnotationHandles: View {
    let model: VideoEditorModel
    /// The annotation being changed, as it will be when dropped.
    @State private var dragged: VideoAnnotation?
    @State private var held: (original: VideoAnnotation, grip: Grip)?
    @FocusState private var focused: UUID?

    private enum Grip: Equatable {
        case body
        /// Arrow ends.
        case tail, head
        /// Box, spotlight, blur: -1 the left or bottom side, 1 the right or top one.
        case corner(Int, Int)
        /// Text and steps: from the middle.
        case scale(CGPoint)
    }

    /// From the preview's points to the screen picture's pixels and back, at the playhead.
    private struct Space {
        let place: CGAffineTransform
        let fit: CGFloat
        let origin: CGPoint
        let height: CGFloat   // the canvas's
        let source: CGSize
        let side: CGFloat
        let crop: VideoCrop?

        func point(_ px: CGPoint) -> CGPoint {
            let c = px.applying(place)
            return CGPoint(x: origin.x + c.x * fit, y: origin.y + (height - c.y) * fit)
        }

        func rect(_ px: CGRect) -> CGRect {
            let a = point(CGPoint(x: px.minX, y: px.minY)), b = point(CGPoint(x: px.maxX, y: px.maxY))
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }

        /// A drag of `t` points in the whole screen's 0...1 terms.
        func delta(_ t: CGSize) -> CGVector {
            let view = crop?.rect.size ?? CGSize(width: 1, height: 1)
            return CGVector(dx: t.width / fit / place.a / source.width * view.width, dy: -t.height / fit / place.d / source.height * view.height)
        }

        /// `n` in the shown picture's terms.
        func shown(_ n: VideoAnnotation) -> VideoAnnotation {
            guard let crop else { return n }
            var e = n
            e.a = crop.inside(n.a)
            e.b = crop.inside(n.b)
            return e
        }

        func frame(_ n: VideoAnnotation) -> CGRect { rect(AnnotationDrawing.frame(shown(n), source: source, side: side)) }
        func a(_ n: VideoAnnotation) -> CGPoint { let s = shown(n).a; return point(CGPoint(x: s.x * source.width, y: s.y * source.height)) }
        func b(_ n: VideoAnnotation) -> CGPoint { let s = shown(n).b; return point(CGPoint(x: s.x * source.width, y: s.y * source.height)) }
    }

    var body: some View {
        GeometryReader { geo in
            if let space = space(in: geo.size) {
                ForEach(model.annotations.filter { $0.visible(at: model.position) }) { n in
                    let shown = dragged?.id == n.id ? dragged! : n
                    annotation(shown, selected: model.selectedAnnotation == n.id, space: space)
                }
            }
        }
        .onChange(of: focused) { model.canvasAnnotationFocused = focused != nil }
        .onChange(of: model.selectedAnnotation) { if model.selectedAnnotation == nil { focused = nil } }
    }

    private func space(in size: CGSize) -> Space? {
        guard let renderer = model.renderer, let drawing = renderer.annotations, let canvas = model.canvas,
              let edited = model.clips.edited(model.position) else { return nil }
        // The preview shows the canvas scaled to fit, in the middle.
        let fit = min(size.width / canvas.size.width, size.height / canvas.size.height)
        return Space(place: renderer.placement(of: drawing.source, at: edited, webcam: model.rendererHasWebcam), fit: fit,
                     origin: CGPoint(x: (size.width - canvas.size.width * fit) / 2, y: (size.height - canvas.size.height * fit) / 2),
                     height: canvas.size.height, source: drawing.source, side: drawing.side, crop: model.crop)
    }

    @ViewBuilder
    private func annotation(_ n: VideoAnnotation, selected: Bool, space: Space) -> some View {
        let frame = space.frame(n)
        Group {
            if n.kind == .arrow {
                Path { $0.move(to: space.a(n)); $0.addLine(to: space.b(n)) }
                    .stroke(Color.white.opacity(0.001), style: StrokeStyle(lineWidth: 16, lineCap: .round))
            } else {
                Rectangle().fill(Color.white.opacity(0.001))
                    .overlay {
                        if selected { Rectangle().strokeBorder(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3])).shadow(radius: 1) }
                    }
                    .frame(width: max(frame.width, 12), height: max(frame.height, 12))
                    .position(x: frame.midX, y: frame.midY)
            }
        }
        .gesture(drag(n, .body, space))
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.select(n.id); model.openAnnotation = n.id })
        .focusable()
        .focused($focused, equals: n.id)
        .focusEffectDisabled()
        .onMoveCommand { nudge(n, $0) }
        .onDeleteCommand { model.removeAnnotation(n.id) }
        .onExitCommand { model.selectedAnnotation = nil }
        .onHover { inside in if inside { NSCursor.openHand.set() } else { NSCursor.arrow.set() } }
        .help("Drag to move. Double-click to change it.")
        .accessibilityElement()
        .accessibilityLabel("\(n.kind.title) annotation\(n.kind == .text ? ": \(n.text)" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Change") { model.select(n.id); model.openAnnotation = n.id }
        .accessibilityAction(named: "Move Left") { nudge(n, .left) }
        .accessibilityAction(named: "Move Right") { nudge(n, .right) }
        .accessibilityAction(named: "Move Up") { nudge(n, .up) }
        .accessibilityAction(named: "Move Down") { nudge(n, .down) }
        .accessibilityAction(named: "Remove") { model.removeAnnotation(n.id) }

        if selected {
            switch n.kind {
            case .arrow:
                handle(at: space.a(n)).gesture(drag(n, .tail, space))
                handle(at: space.b(n)).gesture(drag(n, .head, space))
            case .text, .step:
                ForEach([CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                         CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)], id: \.debugDescription) { p in
                    handle(at: p).gesture(drag(n, .scale(p), space))
                }
            case .box, .spotlight, .blur:
                ForEach([[-1, -1], [1, -1], [-1, 1], [1, 1]], id: \.self) { side in
                    let sx = side[0], sy = side[1]
                    // In the view y grows downwards; the grip's sides are the picture's.
                    handle(at: CGPoint(x: sx < 0 ? frame.minX : frame.maxX, y: sy < 0 ? frame.maxY : frame.minY)).gesture(drag(n, .corner(sx, sy), space))
                }
            }
        }
    }

    private func handle(at p: CGPoint) -> some View {
        Circle().fill(.white).stroke(Color.accentColor, lineWidth: 2)
            .frame(width: 10, height: 10)
            .shadow(radius: 1.5)
            .frame(width: 20, height: 20)
            .contentShape(.circle)
            .position(p)
            .onHover { inside in if inside { NSCursor.crosshair.set() } else { NSCursor.arrow.set() } }
    }

    private func drag(_ n: VideoAnnotation, _ grip: Grip, _ space: Space) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)   // the view itself moves along
            .onChanged { drag in
                if held == nil {
                    held = (model.annotation(n.id) ?? n, grip)
                    model.selectedAnnotation = n.id
                    focused = n.id
                }
                guard let held, hypot(drag.translation.width, drag.translation.height) > 2 else { return }
                dragged = changed(held.original, held.grip, by: drag.translation, space)
            }
            .onEnded { _ in
                if let dragged { model.update(dragged) }
                dragged = nil
                held = nil
            }
    }

    private func changed(_ o: VideoAnnotation, _ grip: Grip, by t: CGSize, _ space: Space) -> VideoAnnotation {
        let d = space.delta(t)
        func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1)) }
        var n = o
        switch grip {
        case .body: return VideoAnnotations.moved(o, by: d)
        case .tail: n.a = clamp(CGPoint(x: o.a.x + d.dx, y: o.a.y + d.dy))
        case .head: n.b = clamp(CGPoint(x: o.b.x + d.dx, y: o.b.y + d.dy))
        case .corner(let sx, let sy):
            let r = o.rect
            var low = r.origin, high = CGPoint(x: r.maxX, y: r.maxY)
            if sx < 0 { low.x += d.dx } else { high.x += d.dx }
            if sy < 0 { low.y += d.dy } else { high.y += d.dy }
            n.a = clamp(low)
            n.b = clamp(high)
        case .scale(let corner):
            let c = space.a(o), from = hypot(corner.x - c.x, corner.y - c.y)
            let to = hypot(corner.x + t.width - c.x, corner.y + t.height - c.y)
            n.size = min(max(o.size * to / max(from, 1), VideoAnnotations.sizes.lowerBound), 3)
        }
        return n
    }

    /// A step of 1% of the picture shown.
    private func nudge(_ n: VideoAnnotation, _ direction: MoveCommandDirection) {
        guard let n = model.annotation(n.id) else { return }
        let view = model.view.size, step = 0.01
        let d: CGVector = switch direction {
        case .left: CGVector(dx: -step * view.width, dy: 0)
        case .right: CGVector(dx: step * view.width, dy: 0)
        case .up: CGVector(dx: 0, dy: step * view.height)
        case .down: CGVector(dx: 0, dy: -step * view.height)
        default: .zero
        }
        model.update(VideoAnnotations.moved(n, by: d))
    }
}
