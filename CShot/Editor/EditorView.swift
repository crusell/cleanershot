import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    var onSaved: () -> Void
    /// The press that ended typing does nothing else.
    @State private var swallow = false
    @State private var showBackground = false
    @FocusState private var textFocused: Bool

    var body: some View {
        GeometryReader { geo in canvasArea(in: geo.size) }
            .safeAreaInset(edge: .bottom, spacing: 0) { styleBar.padding(.bottom, 14) }
            .background(.background.secondary)
            // Wide enough for every toolbar item: ones in the overflow menu are easy to miss.
            .frame(minWidth: 900, minHeight: 420)
            .toolbar { toolbar }
            .onDeleteCommand { model.deleteSelection() }
            .onExitCommand { model.editingText != nil ? model.endTextEditing() : (model.cropRect = nil) }
    }

    // MARK: Toolbar

    /// The tools in groups, as in Preview's markup toolbar: pointer, shapes, labels, cover-ups, crop.
    private static let groups: [[Tool]] = [[.select], [.arrow, .line, .rectangle, .ellipse, .pen], [.text, .counter], [.highlight, .pixelate], [.crop]]

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                .keyboardShortcut("z").disabled(!model.canUndo).help("Undo (⌘Z)")
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo).help("Redo (⇧⌘Z)")
        }
        ToolbarSpacer(.flexible)
        ForEach(Self.groups.indices, id: \.self) { i in
            ToolbarItemGroup {
                ForEach(Self.groups[i]) { tool in
                    Toggle(isOn: Binding(get: { model.tool == tool }, set: { _ in model.tool = tool })) {
                        Label(tool.title, systemImage: tool.symbol)
                    }
                    // A letter picks a tool, except while typing a text.
                    .keyboardShortcut(model.editingText == nil ? KeyboardShortcut(tool.key, modifiers: []) : nil)
                    .help("\(tool.title) (\(tool.key.character.uppercased()))")
                }
            }
            if i < Self.groups.count - 1 { ToolbarSpacer(.fixed) }
        }
        ToolbarSpacer(.flexible)
        ToolbarItem {
            Button("Background", systemImage: "rectangle.inset.filled") { showBackground.toggle() }
                .help("Put the screenshot on a background")
                .popover(isPresented: $showBackground, arrowEdge: .bottom) { BackgroundControls(style: $model.background) }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Copy", systemImage: "doc.on.doc") { Task { await model.copy() } }
                .keyboardShortcut("c").help("Copy the picture (⌘C)")
        }
        ToolbarItem(placement: .confirmationAction) {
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
            .keyboardShortcut("s").help("Save over the screenshot and close (⌘S)")
        }
    }

    // MARK: Style bar

    /// Floats over the bottom of the canvas: colour and line width, or the crop's buttons.
    private var styleBar: some View {
        let sizes = model.stylesText ? ["Small", "Medium", "Large"] : ["Thin", "Medium", "Thick"]
        return HStack(spacing: 10) {
            if model.tool == .crop {
                if model.cropRect == nil {
                    Text("Drag over the part to keep").foregroundStyle(.secondary).padding(.horizontal, 4)
                } else {
                    Button("Cancel") { model.cropRect = nil }.buttonStyle(.glass)
                    Button("Crop") { model.applyCrop() }.keyboardShortcut(.return, modifiers: []).buttonStyle(.glassProminent)
                }
            } else {
                HStack(spacing: 7) {
                    ForEach(EditorModel.palette, id: \.self) { c in
                        Button { model.color = c } label: {
                            Circle().fill(c).frame(width: 18, height: 18)
                                .overlay { Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 0.5) }
                                .overlay { if model.color == c { Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3.5) } }
                                .padding(3.5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.description.capitalized)
                        .accessibilityAddTraits(model.color == c ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Colour")
                Divider().frame(height: 18)
                HStack(spacing: 2) {
                    ForEach(0..<3) { i in
                        Button { model.strokeSize = i } label: {
                            Group {
                                if model.stylesText { Text("A").font(.system(size: [10, 13, 17][i], weight: .semibold)) }
                                else { Capsule().fill(.primary).frame(width: 16, height: [1.5, 3, 5.5][i]) }
                            }
                            .frame(width: 28, height: 24)
                                .background(.primary.opacity(model.strokeSize == i ? 0.14 : 0), in: .rect(cornerRadius: 7))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(sizes[i])
                        .accessibilityLabel(sizes[i])
                        .accessibilityAddTraits(model.strokeSize == i ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(model.stylesText ? "Text Size" : "Line Width")
                if model.stylesText {
                    Divider().frame(height: 18)
                    Toggle("Text Background", systemImage: "character.textbox", isOn: $model.textFilled)
                        .toggleStyle(.button).buttonStyle(.borderless).labelStyle(.iconOnly)
                        .help("Put the text on a box of its colour")
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy(duration: 0.2), value: model.tool == .crop)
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
                // The text being typed is the field below.
                AnnotationRenderer.draw(ctx, base: model.base, pixelated: model.pixelated, annotations: model.annotations.filter { $0.id != model.editingText })
                if let d = model.draft {
                    AnnotationRenderer.draw(d, in: ctx, size: model.imageSize, pixelated: model.pixelated)
                }
                if let id = model.selection, id != model.editingText, let a = model.annotations.first(where: { $0.id == id }) {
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
                    if model.editingText != nil { model.endTextEditing(); swallow = true }
                    if !swallow { model.dragChanged(start: px(v.startLocation, vs), current: px(v.location, vs)) }
                }
                .onEnded { v in
                    if swallow { swallow = false; return }
                    model.dragEnded(start: px(v.startLocation, vs), end: px(v.location, vs))
                    textFocused = model.editingText != nil
                })
            if let id = model.editingText, let a = model.annotations.first(where: { $0.id == id }), case .text(let s, let p) = a.kind {
                // Looks like the finished text, so nothing jumps when typing ends. ⌥Return starts a new line.
                TextField("Text", text: Binding(get: { s }, set: { model.setText(id, $0) }),
                          prompt: Text("Text").foregroundStyle(a.textColor.opacity(0.5)), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Font(a.textFont.withSize(a.textSize * vs)))
                    .foregroundStyle(a.textColor)
                    .tint(a.textColor)
                    .fixedSize()
                    .padding(.horizontal, a.textPadding.width * vs)
                    .padding(.vertical, a.textPadding.height * vs)
                    .background(a.filled ? a.color : .clear, in: .rect(cornerRadius: a.textCornerRadius * vs, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: a.textCornerRadius * vs, style: .continuous)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: a.filled ? [] : [5, 4])).padding(-3)
                    }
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
        .formStyle(.grouped)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }
}
