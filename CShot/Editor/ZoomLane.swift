import SwiftUI

/// The zooms under the timeline: click one to change it, drag it to move it, drag its ends to resize it.
/// Untouched, they're the automatic ones; any change makes them the recording's own until "Automatic Zooms" brings those back.
struct ZoomLane: View {
    let model: VideoEditorModel
    /// The zoom being dragged as it was when the drag began, and which end is held (-1 start, 1 end, 0 all of it).
    @State private var held: (zoom: Zoom, end: Int)?
    @FocusState private var focused: Int?

    /// As wide as the timeline above it, so a zoom sits right under what it shows.
    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / max(model.clips.duration, 0.001)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if model.zooms.isEmpty {
                    Text(model.effects.autoZoom ? "No zooms" : "No zooms: automatic zooms are off").font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
                }
                ForEach(Array(model.zooms.enumerated()), id: \.offset) { i, zoom in
                    block(i, zoom, width: max(8, (zoom.end - zoom.start) * scale), scale: scale).offset(x: zoom.start * scale)
                }
            }
            .coordinateSpace(.named("lane"))
        }
        .onChange(of: focused) { model.zoomFocused = focused != nil }
    }

    private func block(_ i: Int, _ zoom: Zoom, width: CGFloat, scale: CGFloat) -> some View {
        func seconds(_ t: Double) -> String { t.formatted(.number.precision(.fractionLength(1))) }
        let amount = Double(zoom.amount).formatted(.number.precision(.fractionLength(0...2)))
        let step: (AccessibilityAdjustmentDirection) -> Void = { direction in
            let by = direction == .increment ? 0.5 : -0.5
            model.moveZoom(i, start: zoom.start + by, end: zoom.end + by)
        }
        return RoundedRectangle(cornerRadius: 5)
            .fill(Color.accentColor.opacity(i == model.openZoom ? 0.95 : 0.55))
            .overlay {
                if width > 34 { Text("\(amount)×").font(.caption2.monospacedDigit()).foregroundStyle(.white) }
            }
            .frame(width: width)
            .padding(.vertical, 2)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("lane"))   // its own space moves along
                .onChanged { drag in
                    if held == nil {
                        let x = drag.startLocation.x - zoom.start * scale
                        held = (zoom, width > 24 && x < 7 ? -1 : width > 24 && x > width - 7 ? 1 : 0)
                    }
                    guard let held, abs(drag.translation.width) > 2 else { return }
                    let by = drag.translation.width / scale
                    model.openZoom = nil
                    // Where a zoom was split, both parts follow.
                    if held.end == -1, Zooms.isSplit(i, in: model.zooms) { return model.moveZoomSplit(i, to: held.zoom.start + by) }
                    if held.end == 1, Zooms.isSplit(i + 1, in: model.zooms) { return model.moveZoomSplit(i + 1, to: held.zoom.end + by) }
                    var start = held.zoom.start, end = held.zoom.end
                    if held.end <= 0 { start += by }
                    if held.end >= 0 { end += by }
                    // An end can't pass the other one.
                    if held.end == -1 { start = min(start, end - Zooms.shortest) }
                    if held.end == 1 { end = max(end, start + Zooms.shortest) }
                    model.moveZoom(i, start: start, end: end)
                }
                .onEnded { drag in
                    held = nil
                    if abs(drag.translation.width) <= 2 { model.openZoom = model.openZoom == i ? nil : i }   // a click
                })
            .contextMenu {
                Button("Edit Zoom", systemImage: "slider.horizontal.3") { model.openZoom = i }
                Button("Remove Zoom", systemImage: "minus.magnifyingglass", role: .destructive) { model.openZoom = nil; model.removeZoom(i) }
            }
            .focusable()
            .focused($focused, equals: i)
            .onMoveCommand { direction in
                let by = direction == .left ? -0.1 : direction == .right ? 0.1 : 0
                if by != 0 { model.moveZoom(i, start: zoom.start + by, end: zoom.end + by) }
            }
            .onDeleteCommand { model.openZoom = nil; model.removeZoom(i) }
            .help("Click to change this zoom, drag to move it, drag an end to make it longer or shorter")
            .accessibilityElement()
            .accessibilityLabel("Zoom \(i + 1)")
            .accessibilityValue("\(seconds(zoom.start)) to \(seconds(zoom.end)) seconds, \(amount) times")
            .accessibilityAdjustableAction(step)
            .accessibilityAction(named: "Change") { model.openZoom = i }
            .accessibilityAction(named: "Remove") { model.openZoom = nil; model.removeZoom(i) }
    }
}

/// In the zoom lane's header.
struct ZoomLaneButtons: View {
    let model: VideoEditorModel

    var body: some View {
        Button("Add Zoom", systemImage: "plus") { model.openZoom = model.addZoom() }
            .disabled(!model.canAddZoom)
            .help("Zoom in at the playhead")
        Menu("More Zoom Actions", systemImage: "ellipsis") {
            Button("Split Zoom at Playhead", systemImage: "scissors") { split() }
                .disabled(!model.canSplitZoom)
            Button("Remove Zoom at Playhead", systemImage: "minus.magnifyingglass") {
                if let i = model.currentZoom { model.openZoom = nil; model.removeZoom(i) }
            }
            .disabled(model.currentZoom == nil)
            Divider()
            Button("Automatic Zooms", systemImage: "wand.and.sparkles") { model.openZoom = nil; model.automaticZooms() }
                .disabled(!model.hasOwnZooms)
        }
        .help("Split or remove the zoom at the playhead (split: ⇧⌘B), or let CleanerShot place the zooms again")
        // A menu's items only take their keys while it's open, so the key has a button of its own.
        .background {
            Button("Split Zoom") { split() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(!model.canSplitZoom)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func split() { model.openZoom = model.splitZoom() }
}

/// One zoom's amount and what it looks at.
struct ZoomDetails: View {
    let model: VideoEditorModel
    let index: Int
    let close: () -> Void

    private var zoom: Zoom? { model.zooms.indices.contains(index) ? model.zooms[index] : nil }

    var body: some View {
        if let zoom {
            Form {
                Slider(value: Binding(get: { zoom.amount }, set: { model.setZoom(index, amount: $0, focus: zoom.focus) }), in: Zooms.amounts, step: 0.25) {
                    Text("Amount: \(zoom.amount.formatted())×")
                }
                Picker("Looks at", selection: Binding(get: { zoom.focus != nil }, set: { model.setZoom(index, amount: zoom.amount, focus: $0 ? model.middle : nil) })) {
                    Text("The mouse").tag(false)
                    Text("One spot").tag(true)
                }
                .pickerStyle(.segmented)
                if let focus = zoom.focus, let picture = model.thumbnail(at: (zoom.start + zoom.end) / 2) {
                    spot(focus, on: picture)
                }
                Button("Remove Zoom", role: .destructive) { close(); model.removeZoom(index) }
            }
            .formStyle(.grouped)
        }
    }

    /// The picture with a dot where the zoom looks: click or drag to move it, or use the arrow keys.
    private func spot(_ focus: CGPoint, on picture: CGImage) -> some View {
        let p = model.crop?.inside(focus) ?? focus   // in the picture as shown
        return Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    Circle().fill(Color.accentColor).stroke(.white, lineWidth: 2).frame(width: 14, height: 14)
                        .position(x: p.x * geo.size.width, y: (1 - p.y) * geo.size.height)
                    Color.clear.contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            set(CGPoint(x: drag.location.x / geo.size.width, y: 1 - drag.location.y / geo.size.height))
                        })
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            .focusable()
            .onMoveCommand { direction in
                let step = 0.02
                set(CGPoint(x: p.x + (direction == .left ? -step : direction == .right ? step : 0), y: p.y + (direction == .down ? -step : direction == .up ? step : 0)))
            }
            .accessibilityElement()
            .accessibilityLabel("Spot to zoom in on")
            .accessibilityValue("\(Int(p.x * 100)) percent from the left, \(Int((1 - p.y) * 100)) percent from the top")
            .accessibilityAction(named: "Move Left") { set(CGPoint(x: p.x - 0.05, y: p.y)) }
            .accessibilityAction(named: "Move Right") { set(CGPoint(x: p.x + 0.05, y: p.y)) }
            .accessibilityAction(named: "Move Up") { set(CGPoint(x: p.x, y: p.y + 0.05)) }
            .accessibilityAction(named: "Move Down") { set(CGPoint(x: p.x, y: p.y - 0.05)) }
    }

    /// `p` in the picture as shown (cropped), 0...1.
    private func set(_ p: CGPoint) {
        guard let zoom else { return }
        let inside = CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
        model.setZoom(index, amount: zoom.amount, focus: model.crop?.whole(inside) ?? inside)
    }
}
