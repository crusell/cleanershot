import SwiftUI
import CoreImage

struct BackgroundStyle: Equatable {
    var enabled = false
    var padding: CGFloat = 64        // points
    var cornerRadius: CGFloat = 12   // points
    var shadow = true
    var gradient = 0

    static let gradients: [[Color]] = [
        [Color(red: 0.98, green: 0.45, blue: 0.55), Color(red: 0.55, green: 0.35, blue: 0.95)],
        [Color(red: 0.2, green: 0.6, blue: 1.0), Color(red: 0.4, green: 0.9, blue: 0.8)],
        [Color(red: 1.0, green: 0.75, blue: 0.3), Color(red: 1.0, green: 0.4, blue: 0.35)],
        [Color(red: 0.25, green: 0.8, blue: 0.5), Color(red: 0.1, green: 0.45, blue: 0.6)],
        [Color(white: 0.92), Color(white: 0.78)],
        [Color(white: 0.25), Color(white: 0.08)],
    ]

    var fill: LinearGradient {
        LinearGradient(colors: Self.gradients[gradient], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct Snapshot {
    var base: CGImage
    var annotations: [Annotation]
    var nextCounter: Int
}

@Observable
final class EditorModel {
    let url: URL
    let scale: CGFloat

    private(set) var base: CGImage
    /// Pixelated copy of `base`, made only once a pixelate annotation exists, and cached per base image.
    var pixelated: CGImage? {
        guard draft?.isPixelate == true || annotations.contains(where: \.isPixelate) else { return nil }
        if let c = pixelCache, c.base === base { return c.image }
        let image = Self.pixelate(base, scale: scale)
        pixelCache = (base, image)
        return image
    }
    @ObservationIgnored private var pixelCache: (base: CGImage, image: CGImage?)?
    var annotations: [Annotation] = []
    private var nextCounter = 1

    var tool: Tool = .arrow { didSet { if tool != .crop { cropRect = nil }; selection = nil } }
    /// Picking a colour or width also restyles the selected annotation.
    var color: Color = .red { didSet { restyle(\.color, color) } }
    var strokeSize = 1 { didSet { restyle(\.width, lineWidth) } }   // 0 thin, 1 medium, 2 thick
    /// New texts sit on a box of their colour.
    var textFilled = true { didSet { restyle(\.filled, textFilled) } }
    var background = BackgroundStyle()

    /// The style bar shows text choices.
    var stylesText: Bool {
        if tool == .text { return true }
        if let a = annotations.first(where: { $0.id == selection }), case .text = a.kind { return true }
        return false
    }

    var draft: Annotation?
    /// A selected text shows its own background choice in the style bar.
    var selection: Annotation.ID? {
        didSet { if let a = annotations.first(where: { $0.id == selection }), case .text = a.kind { textFilled = a.filled } }
    }
    var editingText: Annotation.ID?
    var cropRect: CGRect?

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    static let palette: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]

    init?(url: URL) {
        guard let (image, scale) = Library.loadImage(url) else { return nil }
        self.url = url
        self.scale = scale
        self.base = image
    }

    var imageSize: CGSize { CGSize(width: base.width, height: base.height) }
    var lineWidth: CGFloat { [2, 4, 7][strokeSize] * scale }

    // MARK: Undo

    private var snapshot: Snapshot { Snapshot(base: base, annotations: annotations, nextCounter: nextCounter) }

    func checkpoint() {
        undoStack.append(snapshot)
        redoStack.removeAll()
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(s)
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(s)
    }

    private func restore(_ s: Snapshot) {
        base = s.base
        annotations = s.annotations
        nextCounter = s.nextCounter
        selection = nil
        editingText = nil
    }

    // MARK: Editing

    private var dragOrigin: CGPoint?
    @ObservationIgnored private var dragMoved = false
    @ObservationIgnored private var lastClick: (id: Annotation.ID, time: Date)?

    func dragChanged(start: CGPoint, current: CGPoint) {
        switch tool {
        case .select:
            if dragOrigin == nil {
                selection = annotations.last { $0.bounds.contains(start) }?.id
                dragOrigin = start
                dragMoved = false
            }
            guard let id = selection, let i = annotations.firstIndex(where: { $0.id == id }), let o = dragOrigin, current != o else { return }
            if !dragMoved { checkpoint(); dragMoved = true }   // a click alone is nothing to undo
            annotations[i] = annotations[i].offset(by: CGSize(width: current.x - o.x, height: current.y - o.y))
            dragOrigin = current
        case .crop:
            cropRect = Geometry.rect(from: start, to: current).intersection(CGRect(origin: .zero, size: imageSize))
        case .text, .counter:
            break
        default:
            let r = Geometry.rect(from: start, to: current)
            let kind: Annotation.Kind = switch tool {
            case .arrow: .arrow(start, current)
            case .line: .line(start, current)
            case .rectangle: .rectangle(r)
            case .ellipse: .ellipse(r)
            case .highlight: .highlight(r)
            case .pixelate: .pixelate(r)
            case .pen:
                if case .pen(let pts) = draft?.kind { .pen(pts + [current]) } else { .pen([start, current]) }
            default: .line(start, current)
            }
            draft = Annotation(id: draft?.id ?? UUID(), kind: kind, color: color, width: lineWidth)
        }
    }

    func dragEnded(start: CGPoint, end: CGPoint) {
        dragOrigin = nil
        switch tool {
        case .text:
            if let existing = annotations.last(where: { if case .text = $0.kind { $0.bounds.contains(end) } else { false } }) {
                editingText = existing.id
                return
            }
            checkpoint()
            // The click is where the first line's middle goes.
            var a = Annotation(kind: .text("", end), color: color, width: lineWidth, filled: textFilled)
            a = a.offset(by: CGSize(width: -a.textPadding.width, height: -a.bounds.height / 2))
            annotations.append(a)
            selection = nil
            editingText = a.id
        case .select:
            // A second click on a text opens it for typing.
            if let id = selection, hypot(end.x - start.x, end.y - start.y) < 3,
               let a = annotations.first(where: { $0.id == id }), case .text = a.kind {
                if let last = lastClick, last.id == id, Date.now.timeIntervalSince(last.time) < NSEvent.doubleClickInterval { editingText = id }
                lastClick = (id, .now)
            }
        case .counter:
            checkpoint()
            annotations.append(Annotation(kind: .counter(nextCounter, end), color: color, width: lineWidth))
            nextCounter += 1
        default:
            if let d = draft, d.isMeaningful {
                checkpoint()
                annotations.append(d)
            }
            draft = nil
        }
    }

    func setText(_ id: Annotation.ID, _ text: String) {
        guard let i = annotations.firstIndex(where: { $0.id == id }), case .text(_, let p) = annotations[i].kind else { return }
        annotations[i].kind = .text(text, p)
    }

    func endTextEditing() {
        guard editingText != nil else { return }
        if let id = editingText, let a = annotations.first(where: { $0.id == id }), case .text(let s, _) = a.kind,
           s.trimmingCharacters(in: .whitespaces).isEmpty {
            annotations.removeAll { $0.id == id }
        } else {
            selection = editingText   // so a colour or size picked next changes it
        }
        editingText = nil
    }

    /// Changes the text being typed, else the selected annotation; no undo step when it already is that way.
    private func restyle<T: Equatable>(_ key: WritableKeyPath<Annotation, T>, _ value: T) {
        guard let i = annotations.firstIndex(where: { $0.id == editingText ?? selection }), annotations[i][keyPath: key] != value else { return }
        checkpoint()
        annotations[i][keyPath: key] = value
    }

    func deleteSelection() {
        guard let id = selection else { return }
        checkpoint()
        annotations.removeAll { $0.id == id }
        selection = nil
    }

    func applyCrop() {
        guard let r = cropRect?.integral, r.width > 4, r.height > 4, let cropped = base.cropping(to: r) else { return }
        checkpoint()
        base = cropped
        annotations = annotations.map { $0.offset(by: CGSize(width: -r.minX, height: -r.minY)) }
        cropRect = nil
        tool = .select
    }

    // MARK: Output

    /// Flattened image (annotations burned in), plus background if enabled.
    func render() -> CGImage? {
        let size = imageSize
        let base = base, pix = pixelated, ann = annotations
        let flat = ImageRenderer(content: Canvas { ctx, _ in
            AnnotationRenderer.draw(ctx, base: base, pixelated: pix, annotations: ann)
        }.frame(width: size.width, height: size.height))
        flat.scale = 1
        guard let image = flat.cgImage else { return nil }
        guard background.enabled else { return image }
        let bg = ImageRenderer(content: BackgroundComposite(image: image, style: background, scale: scale, viewScale: 1))
        bg.scale = 1
        return bg.cgImage
    }

    func save() async throws {
        guard let image = render() else { throw CaptureError.writeFailed }
        try await Library.writePNG(image, scale: scale, to: url)
    }

    func copy() async {
        guard let image = render(), let data = try? await Library.encodePNG(image, scale: scale) else { return }
        Library.copyPNG(data)
    }

    private static let ciContext = CIContext()

    private static func pixelate(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        guard let f = CIFilter(name: "CIPixellate") else { return nil }
        f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(12 * scale, forKey: kCIInputScaleKey)
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return ciContext.createCGImage(out, from: ci.extent)
    }
}

/// The image on a gradient with padding, rounded corners and shadow. Sizes are in pixels × viewScale.
struct BackgroundComposite: View {
    let image: CGImage
    let style: BackgroundStyle
    let scale: CGFloat
    let viewScale: CGFloat

    var body: some View {
        let pad = style.padding * scale * viewScale
        let w = CGFloat(image.width) * viewScale, h = CGFloat(image.height) * viewScale
        Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: w, height: h)
            .clipShape(.rect(cornerRadius: style.cornerRadius * scale * viewScale))
            .shadow(color: .black.opacity(style.shadow ? 0.35 : 0), radius: 18 * scale * viewScale, y: 8 * scale * viewScale)
            .frame(width: w + pad * 2, height: h + pad * 2)
            .background(style.fill)
    }
}
