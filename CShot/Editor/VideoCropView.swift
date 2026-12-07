import SwiftUI

/// Crop mode in the video editor: the whole screen picture with a rectangle to drag and resize, the rest dimmed.
/// Return applies, Esc cancels.
struct VideoCropView: View {
    let picture: CGImage
    /// nil: show the whole picture again.
    let done: (VideoCrop?) -> Void
    let cancel: () -> Void

    enum Shape: String, CaseIterable {
        case free = "Free", original = "Original", wide = "16:9", square = "1:1", tall = "9:16"

        /// Width / height in pixels; nil when anything goes.
        func ratio(of picture: CGImage) -> CGFloat? {
            switch self {
            case .free: nil
            case .original: CGFloat(picture.width) / CGFloat(picture.height)
            case .wide: 16 / 9
            case .square: 1
            case .tall: 9 / 16
            }
        }
    }

    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// 0...1 of the picture, origin top-left (as it's drawn).
    @State private var rect: CGRect
    @State private var shape = Shape.free
    /// The rectangle when a drag began, and which of its sides the drag moves (-1 left/top, 1 right/bottom); nil sides move all of it.
    @State private var grabbed: (rect: CGRect, sides: (x: Int, y: Int)?, new: Bool)?
    @FocusState private var focused: Bool

    init(picture: CGImage, crop: VideoCrop?, done: @escaping (VideoCrop?) -> Void, cancel: @escaping () -> Void) {
        self.picture = picture
        self.done = done
        self.cancel = cancel
        _rect = State(initialValue: crop.map { CGRect(x: $0.rect.minX, y: 1 - $0.rect.maxY, width: $0.rect.width, height: $0.rect.height) } ?? Self.whole)
    }

    /// The shape's ratio in the picture's own terms: 1 is the picture's shape.
    private var ratio: CGFloat? { shape.ratio(of: picture).map { $0 * CGFloat(picture.height) / CGFloat(picture.width) } }

    var body: some View {
        VStack(spacing: 0) {
            Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
                .overlay { GeometryReader { geo in frame(in: geo.size) } }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
            HStack(spacing: 8) {
                Picker("Shape", selection: $shape) {
                    ForEach(Shape.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).fixedSize()
                .onChange(of: shape) { if let ratio { rect = VideoCrop.fitting(ratio, around: rect) } }
                Text("Drag the corners or the area. Arrow keys move it.").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Reset") { shape = .free; rect = Self.whole }
                    .disabled(rect == Self.whole)
                    .help("Show the whole picture again")
                Button("Cancel", role: .cancel) { cancel() }.keyboardShortcut(.cancelAction)
                Button("Done") { done(VideoCrop(CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height))) }
                    .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(.glass)
            .padding(12)
        }
        .onAppear { focused = true }
    }

    private func frame(in size: CGSize) -> some View {
        let r = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
        return Canvas { ctx, _ in
            var dim = Path(CGRect(origin: .zero, size: size))
            dim.addRect(r)
            ctx.fill(dim, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
            ctx.stroke(Path(r), with: .color(.white), lineWidth: 1.5)
            for x in [r.minX, r.midX, r.maxX] {
                for y in [r.minY, r.midY, r.maxY] where x != r.midX || y != r.midY {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(.white))
                }
            }
        }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag($0, in: size) }
            .onEnded { _ in grabbed = nil; if rect.width < VideoCrop.smallest || rect.height < VideoCrop.smallest { rect = Self.whole } })
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            let step = 0.01
            switch direction {
            case .left: rect.origin.x = max(0, rect.minX - step)
            case .right: rect.origin.x = min(1 - rect.width, rect.minX + step)
            case .up: rect.origin.y = max(0, rect.minY - step)
            case .down: rect.origin.y = min(1 - rect.height, rect.minY + step)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Crop area")
        .accessibilityValue("\(Int(rect.width * 100)) percent wide, \(Int(rect.height * 100)) percent tall")
        .accessibilityAdjustableAction { direction in
            // Grows or shrinks around its middle.
            let k: CGFloat = direction == .increment ? 1.1 : 0.9
            let w = min(max(rect.width * k, VideoCrop.smallest), 1), h = min(max(rect.height * k, VideoCrop.smallest), 1)
            let grown = CGRect(x: min(max(rect.midX - w / 2, 0), 1 - w), y: min(max(rect.midY - h / 2, 0), 1 - h), width: w, height: h)
            rect = ratio.map { VideoCrop.fitting($0, around: grown) } ?? grown
        }
    }

    private func drag(_ value: DragGesture.Value, in size: CGSize) {
        let start = CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
        let dx = value.translation.width / size.width, dy = value.translation.height / size.height
        if grabbed == nil {
            // A side or corner within reach, else the area itself, else a new rectangle from here.
            let reach = CGSize(width: 12 / size.width, height: 12 / size.height)
            let around = rect.insetBy(dx: -reach.width, dy: -reach.height)
            let x = abs(start.x - rect.minX) < reach.width ? -1 : abs(start.x - rect.maxX) < reach.width ? 1 : 0
            let y = abs(start.y - rect.minY) < reach.height ? -1 : abs(start.y - rect.maxY) < reach.height ? 1 : 0
            if around.contains(start), x != 0 || y != 0 { grabbed = (rect, (x, y), false) }
            else if rect.contains(start) { grabbed = (rect, nil, false) }
            else { grabbed = (CGRect(origin: start, size: .zero), (1, 1), true) }
        }
        guard let grabbed else { return }
        let old = grabbed.rect
        guard var sides = grabbed.sides else {
            rect = CGRect(x: min(max(old.minX + dx, 0), 1 - old.width), y: min(max(old.minY + dy, 0), 1 - old.height), width: old.width, height: old.height)
            return
        }
        if grabbed.new { sides = (dx < 0 ? -1 : 1, dy < 0 ? -1 : 1) }
        rect = VideoCrop.resized(old, sides: sides, by: CGSize(width: dx, height: dy), ratio: ratio, least: grabbed.new ? 0 : VideoCrop.smallest)
    }
}
