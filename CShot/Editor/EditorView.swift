import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    var onSaved: () -> Void
    @State private var dragStart: CGPoint?
    @State private var showBackground = false
    @State private var showColors = false
    @FocusState private var textFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { geo in canvasArea(in: geo.size) }
                .background(.background.secondary)
        }
        .frame(minWidth: 720, minHeight: 420)
        .onDeleteCommand { model.deleteSelection() }
        .onExitCommand { model.editingText != nil ? model.endTextEditing() : (model.cropRect = nil) }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        // Both groups keep their full width, so the window can't shrink past the toolbar.
        HStack(spacing: 10) {
            HStack(spacing: 10) {
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(Tool.allCases) { tool in
                        Button { model.tool = tool } label: {
                            Label(tool.title, systemImage: tool.symbol).labelStyle(.iconOnly).frame(width: 18, height: 18)
                        }
                        .buttonStyle(.glass)
                        .tint(model.tool == tool ? .accentColor : nil)
                        .help(tool.title)
                    }
                }
            }
            Divider().frame(height: 22)
            Button { showColors.toggle() } label: {
                Label {
                    Text("Color")
                } icon: {
                    Circle().fill(model.color).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(.primary.opacity(0.25), lineWidth: 1))
                }
                .labelStyle(.iconOnly).frame(width: 18, height: 18)
            }
            .buttonStyle(.glass)
            .help("Color")
            .popover(isPresented: $showColors, arrowEdge: .bottom) { colorGrid }
            Menu {
                Picker("Line Width", selection: $model.strokeSize) {
                    Text("Thin").tag(0)
                    Text("Medium").tag(1)
                    Text("Thick").tag(2)
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "line.diagonal").fontWeight([.regular, .bold, .black][model.strokeSize])
            }
            .menuIndicator(.visible)
            .fixedSize()
            .buttonStyle(.glass)
            .help("Line Width")
            }
            .fixedSize()
            Spacer()
            HStack(spacing: 10) {
            if model.cropRect != nil {
                Button("Apply Crop") { model.applyCrop() }.keyboardShortcut(.return, modifiers: [])
                    .buttonStyle(.glassProminent)
            }
            Button { showBackground.toggle() } label: { Label("Background", systemImage: "rectangle.inset.filled").labelStyle(.iconOnly) }
                .help("Background")
                .buttonStyle(.glass)
                .tint(model.background.enabled ? .accentColor : nil)
                .popover(isPresented: $showBackground) { BackgroundControls(style: $model.background).padding() }
            Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly) }
                .keyboardShortcut("z").disabled(!model.canUndo).buttonStyle(.glass)
            Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward").labelStyle(.iconOnly) }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo).buttonStyle(.glass)
            Button("Copy") { Task { await model.copy() } }.keyboardShortcut("c").buttonStyle(.glass)
            Button("Save") {
                Task {
                    do {
                        try await model.save()
                        onSaved()
                    } catch {
                        NSAlert(error: error).runModal()   // stay open so no edits are lost
                    }
                }
            }
            .keyboardShortcut("s").buttonStyle(.glassProminent)
            }
            .fixedSize()
        }
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var colorGrid: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<2) { row in
                GridRow {
                    ForEach(EditorModel.palette[row * 4 ..< row * 4 + 4], id: \.self) { c in
                        Button { model.color = c; showColors = false } label: {
                            Circle().fill(c).frame(width: 22, height: 22)
                                .overlay(Circle().stroke(.primary.opacity(model.color == c ? 0.9 : 0.15), lineWidth: model.color == c ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.description)
                    }
                }
            }
        }
        .padding(12)
    }

    // MARK: Canvas

    private func canvasArea(in avail: CGSize) -> some View {
        let img = model.imageSize
        let pad = model.background.enabled ? model.background.padding * model.scale : 0
        let fit = min((avail.width - 40) / (img.width + pad * 2), (avail.height - 40) / (img.height + pad * 2), 1 / model.scale)
        let vs = max(fit, 0.01)
        return ZStack {
            if model.background.enabled {
                BackgroundComposite(image: model.base, style: model.background, scale: model.scale, viewScale: vs)
                    .allowsHitTesting(false)
            }
            canvas(viewScale: vs)
                .frame(width: img.width * vs, height: img.height * vs)
                .clipShape(.rect(cornerRadius: model.background.enabled ? model.background.cornerRadius * model.scale * vs : 0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// View point -> image pixel.
    private func px(_ p: CGPoint, _ vs: CGFloat) -> CGPoint { CGPoint(x: p.x / vs, y: p.y / vs) }

    private func canvas(viewScale vs: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.scaleBy(x: vs, y: vs)
                AnnotationRenderer.draw(ctx, base: model.base, pixelated: model.pixelated, annotations: model.annotations)
                if let d = model.draft {
                    AnnotationRenderer.draw(d, in: ctx, size: model.imageSize, pixelated: model.pixelated)
                }
                if let id = model.selection, let a = model.annotations.first(where: { $0.id == id }) {
                    ctx.stroke(Path(a.bounds), with: .color(.accentColor),
                               style: StrokeStyle(lineWidth: 1.5 / vs, dash: [5 / vs, 4 / vs]))
                }
                if let crop = model.cropRect {
                    var dim = Path(CGRect(origin: .zero, size: model.imageSize))
                    dim.addRect(crop)
                    ctx.fill(dim, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
                    ctx.stroke(Path(crop), with: .color(.white), lineWidth: 1.5 / vs)
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if model.editingText != nil { model.endTextEditing() }
                    model.dragChanged(start: px(v.startLocation, vs), current: px(v.location, vs))
                }
                .onEnded { v in
                    model.dragEnded(start: px(v.startLocation, vs), end: px(v.location, vs))
                    textFocused = model.editingText != nil
                })
            if let id = model.editingText, let a = model.annotations.first(where: { $0.id == id }), case .text(let s, let p) = a.kind {
                TextField("Text", text: Binding(get: { s }, set: { model.setText(id, $0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: a.textSize * vs, weight: .bold))
                    .foregroundStyle(a.color)
                    .frame(width: max(a.bounds.width * vs + 40, 120), alignment: .leading)
                    .background(.background.opacity(0.6), in: .rect(cornerRadius: 4))
                    .offset(x: p.x * vs, y: p.y * vs)
                    .focused($textFocused)
                    .onSubmit { model.endTextEditing() }
            }
        }
        .onHover { inside in
            if inside && model.tool != .select { NSCursor.crosshair.push() } else { NSCursor.pop() }
        }
    }
}

private struct BackgroundControls: View {
    @Binding var style: BackgroundStyle

    var body: some View {
        Form {
            Toggle("Background", isOn: $style.enabled)
            HStack(spacing: 6) {
                ForEach(BackgroundStyle.gradients.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(LinearGradient(colors: BackgroundStyle.gradients[i], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26, height: 26)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary, lineWidth: style.gradient == i ? 2 : 0))
                        .onTapGesture { style.gradient = i; style.enabled = true }
                }
            }
            Slider(value: $style.padding, in: 16...160) { Text("Padding") }
            Slider(value: $style.cornerRadius, in: 0...32) { Text("Corners") }
            Toggle("Shadow", isOn: $style.shadow)
        }
        .frame(width: 260)
    }
}
