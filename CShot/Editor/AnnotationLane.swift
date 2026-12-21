import SwiftUI

/// The annotations under the zooms: click one to select and change it, drag it to move it in time, drag its ends to
/// make it longer or shorter. Ones that overlap in time go on rows of their own.
struct AnnotationLane: View {
    let model: VideoEditorModel
    /// The annotation being dragged as it was when the drag began, and which end is held (-1 start, 1 end, 0 all of it).
    @State private var held: (annotation: VideoAnnotation, end: Int)?
    @FocusState private var focused: UUID?

    /// Rows get thinner past four, so the lane never takes more than that from the preview.
    private static func row(_ count: Int) -> CGFloat { count <= 4 ? 24 : max(14, 88 / CGFloat(count)) }

    var body: some View {
        let rows = VideoAnnotations.rows(model.annotations), count = (rows.max() ?? 0) + 1, row = Self.row(count)
        GeometryReader { geo in
            let scale = geo.size.width / max(model.clips.duration, 0.001)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if model.annotations.isEmpty {
                    Text("No annotations. Add one at the playhead with +").font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(Array(model.annotations.enumerated()), id: \.element.id) { i, n in
                    block(n, width: max(8, (n.end - n.start) * scale), scale: scale)
                        .frame(height: row)
                        .offset(x: n.start * scale, y: CGFloat(rows[i]) * row)
                }
            }
            .coordinateSpace(.named("annotations"))
        }
        .frame(height: CGFloat(count) * row)
        .onChange(of: focused) {
            model.laneAnnotationFocused = focused != nil
            if let focused { model.selectedAnnotation = focused }
        }
    }

    private func block(_ n: VideoAnnotation, width: CGFloat, scale: CGFloat) -> some View {
        func seconds(_ t: Double) -> String { t.formatted(.number.precision(.fractionLength(1))) }
        let id = n.id, selected = model.selectedAnnotation == id
        let name = n.kind == .text ? (n.text.isEmpty ? "Text" : n.text) : n.kind == .step ? "Step \(n.number)" : n.kind.title
        let tint = n.kind.isDrawn ? Color(.sRGB, red: n.tint.rgb.r, green: n.tint.rgb.g, blue: n.tint.rgb.b) : .gray
        return RoundedRectangle(cornerRadius: 5)
            .fill(Color.accentColor.opacity(selected ? 0.95 : 0.5))
            .strokeBorder(.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5)
            .overlay(alignment: .leading) {
                if width > 26 {
                    HStack(spacing: 4) {
                        Image(systemName: n.kind.symbol).foregroundStyle(tint == .gray || n.tint == .black ? .white : tint)
                        if width > 60 { Text(name).lineLimit(1) }
                    }
                    .font(.caption2).foregroundStyle(.white).padding(.horizontal, 6)
                }
            }
            .frame(width: width)
            .padding(.vertical, 1.5)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("annotations"))   // its own space moves along
                .onChanged { drag in
                    if held == nil {
                        let x = drag.startLocation.x - n.start * scale
                        held = (n, width > 24 && x < 7 ? -1 : width > 24 && x > width - 7 ? 1 : 0)
                    }
                    guard let held, abs(drag.translation.width) > 2 else { return }
                    let by = drag.translation.width / scale
                    model.openAnnotation = nil
                    var start = held.annotation.start, end = held.annotation.end
                    if held.end <= 0 { start += by }
                    if held.end >= 0 { end += by }
                    // An end can't pass the other one.
                    if held.end == -1 { start = min(start, end - VideoAnnotations.shortest) }
                    if held.end == 1 { end = max(end, start + VideoAnnotations.shortest) }
                    model.timeAnnotation(id, start: start, end: end)
                }
                .onEnded { drag in
                    held = nil
                    if abs(drag.translation.width) <= 2 {   // a click
                        model.select(id)
                        model.openAnnotation = model.openAnnotation == id ? nil : id
                    }
                })
            .contextMenu {
                Button("Edit Annotation", systemImage: "slider.horizontal.3") { model.select(id); model.openAnnotation = id }
                Button("Remove Annotation", systemImage: "minus.circle", role: .destructive) { model.removeAnnotation(id) }
            }
            .focusable()
            .focused($focused, equals: id)
            .onMoveCommand { direction in
                let by = direction == .left ? -0.1 : direction == .right ? 0.1 : 0
                if by != 0, let n = model.annotation(id) { model.timeAnnotation(id, start: n.start + by, end: n.end + by) }
            }
            .onDeleteCommand { model.removeAnnotation(id) }
            .help("Click to change this annotation, drag to move it, drag an end to make it longer or shorter")
            .accessibilityElement()
            .accessibilityLabel("\(n.kind.title) annotation\(n.kind == .text ? ": \(n.text)" : "")")
            .accessibilityValue("\(seconds(n.start)) to \(seconds(n.end)) seconds")
            .accessibilityAdjustableAction { direction in
                let by = direction == .increment ? 0.5 : -0.5
                if let n = model.annotation(id) { model.timeAnnotation(id, start: n.start + by, end: n.end + by) }
            }
            .accessibilityAction(named: "Change") { model.select(id); model.openAnnotation = id }
            .accessibilityAction(named: "Remove") { model.removeAnnotation(id) }
    }
}

/// In the annotation lane's header.
struct AnnotationLaneButtons: View {
    let model: VideoEditorModel

    var body: some View {
        Menu("Add Annotation", systemImage: "plus") {
            ForEach(VideoAnnotation.Kind.allCases, id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) { model.addAnnotation(kind) }
                    .disabled(!model.canAddAnnotation(kind))
            }
        }
        .help("Add a text box, arrow, box, step number, spotlight or blur at the playhead")
        Menu("More Annotation Actions", systemImage: "ellipsis") {
            Button("Edit Annotation at Playhead", systemImage: "slider.horizontal.3") { model.openAnnotation = model.currentAnnotation }
                .disabled(model.currentAnnotation == nil)
            Button("Split Annotation at Playhead", systemImage: "scissors") { model.splitAnnotation() }
                .disabled(!model.canSplitAnnotation)
            Button("Remove Annotation at Playhead", systemImage: "minus.circle") { model.removeAnnotation(model.currentAnnotation) }
                .disabled(model.currentAnnotation == nil)
        }
        .help("Edit, split or remove the annotation at the playhead")
    }
}

/// One annotation's text, colour, style and size.
struct AnnotationDetails: View {
    let model: VideoEditorModel
    let id: UUID
    @FocusState private var editing: Bool

    var body: some View {
        if let n = model.annotation(id) {
            Form {
                if n.kind == .text {
                    TextField("Text", text: binding(n, \.text), prompt: Text("Text"), axis: .vertical)
                        .lineLimit(1...5)
                        .focused($editing)
                        .onAppear { editing = true }
                        .onChange(of: editing) { model.typingText = editing }
                        .onDisappear { model.typingText = false }
                }
                if n.kind == .step {
                    Stepper("Number: \(n.number)", value: binding(n, \.number), in: 1...99)
                }
                if n.kind.isDrawn {
                    LabeledContent("Colour") {
                        HStack(spacing: 6) {
                            ForEach(VideoAnnotation.Tint.allCases, id: \.self) { tint in
                                Button { var c = n; c.tint = tint; model.update(c) } label: {
                                    Circle().fill(Color(.sRGB, red: tint.rgb.r, green: tint.rgb.g, blue: tint.rgb.b))
                                        .overlay { Circle().strokeBorder(.secondary.opacity(0.6), lineWidth: 0.5) }
                                        .overlay { if n.tint == tint { Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3) } }
                                        .frame(width: 16, height: 16)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(tint.title)
                                .accessibilityAddTraits(n.tint == tint ? .isSelected : [])
                            }
                        }
                    }
                }
                if n.kind == .text { Toggle("Background", isOn: binding(n, \.filled)) }
                if n.kind == .box { Toggle("Fill", isOn: binding(n, \.filled)) }
                if n.kind.isDrawn {
                    Slider(value: binding(n, \.size), in: 0.5...3) { Text("Size") }
                }
                LabeledContent("Shows", value: "\(seconds(n.start)) – \(seconds(n.end)) s")
                Button("Remove Annotation", role: .destructive) { model.removeAnnotation(id) }
            }
            .formStyle(.grouped)
        }
    }

    private func binding<T>(_ n: VideoAnnotation, _ key: WritableKeyPath<VideoAnnotation, T>) -> Binding<T> {
        Binding(get: { model.annotation(id)?[keyPath: key] ?? n[keyPath: key] },
                set: { value in guard var c = model.annotation(id) else { return }; c[keyPath: key] = value; model.update(c) })
    }

    private func seconds(_ t: Double) -> String { t.formatted(.number.precision(.fractionLength(1))) }
}
