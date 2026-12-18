import AVFoundation
import CoreImage.CIFilterBuiltins

/// Draws one frame: the screen (zoomed, on its background) and the webcam, arranged by layout. Immutable.
nonisolated struct FrameRenderer: @unchecked Sendable {
    let layout: VideoCanvas
    /// The part of the screen video to show, in its pixels; nil for all of it. Nothing outside it is ever drawn.
    let crop: CGRect?
    let radius: CGFloat
    /// The screen has rounded corners and a shadow (the background is on).
    let framed: Bool
    let zoom: CGFloat
    let plan: ZoomPlan?
    /// Set when the recording has no pointer in the picture.
    let pointer: PointerDrawing?
    let backdrop: CIImage?
    /// Canvas-sized, for the screen at `content`.
    let shadow: CIImage?
    /// Layouts and when they start, in order.
    let layouts: [(start: Double, layout: VideoLayout)]
    let subtitles: SubtitleDrawing?
    /// Drawn on the screen picture, so they move with it.
    let annotations: AnnotationDrawing?

    private static let transition = 0.45

    var canvas: CGSize { layout.size }
    /// Where the screen goes, except in split screen.
    private var content: CGRect { layout.content }

    /// Where everything is at one moment. Layout changes glide from one stage to the next.
    private struct Stage {
        var screen: CGRect
        var webcam: CGRect
        var webcamRadius: CGFloat
        var border: CGFloat
        var split: CGFloat   // 1 = split screen: zooming happens inside the screen's frame, not across the whole picture

        func mixed(with b: Stage, _ t: CGFloat) -> Stage {
            func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
            func mix(_ r: CGRect, _ s: CGRect) -> CGRect {
                CGRect(x: mix(r.minX, s.minX), y: mix(r.minY, s.minY), width: mix(r.width, s.width), height: mix(r.height, s.height))
            }
            return Stage(screen: mix(screen, b.screen), webcam: mix(webcam, b.webcam), webcamRadius: mix(webcamRadius, b.webcamRadius),
                         border: mix(border, b.border), split: mix(split, b.split))
        }
    }

    func render(_ source: CIImage, webcam: CIImage?, at time: Double) -> CIImage {
        let camera = plan?.camera(at: time) ?? ZoomPlan.Camera()
        let source = crop.map { source.cropped(to: $0).transformed(by: CGAffineTransform(translationX: -$0.minX, y: -$0.minY)) } ?? source
        // No webcam picture (yet): just the screen.
        let stage = webcam == nil ? stage(.screen, camera) : stage(at: time, camera)
        var picture = screen(source, stage, camera, at: time)
        if let webcam, stage.webcam.height > 4 { picture = add(webcam, stage, over: picture) }
        if let subtitles { picture = subtitles.add(to: picture, at: time) }
        return picture.cropped(to: CGRect(origin: .zero, size: canvas))
    }

    private func stage(at time: Double, _ camera: ZoomPlan.Camera) -> Stage {
        guard let i = layouts.lastIndex(where: { $0.start <= time }) else { return stage(.screen, camera) }
        let now = stage(layouts[i].layout, camera), t = (time - layouts[i].start) / Self.transition
        guard i > 0, t < 1, layouts[i - 1].layout != layouts[i].layout else { return now }
        return stage(layouts[i - 1].layout, camera).mixed(with: now, t * t * (3 - 2 * t))
    }

    private func stage(_ layout: VideoLayout, _ camera: ZoomPlan.Camera) -> Stage {
        let whole = CGRect(origin: .zero, size: canvas), side = self.layout.side, margin = self.layout.margin
        let webcamStyle = self.layout.webcam ?? WebcamStyle()
        func bubble(_ scale: CGFloat, screen: CGRect) -> Stage {
            let frame = self.layout.webcamFrame(scale: scale)
            return Stage(screen: screen, webcam: frame, webcamRadius: webcamStyle.radius(height: frame.height),
                         border: webcamStyle.border ? frame.height * 0.018 : 0, split: 0)
        }
        switch layout {
        case .overlay: return bubble(webcamStyle.scale(zoomProgress: zoom > 1 ? min((camera.scale - 1) / (zoom - 1), 1) : 0), screen: content)
        // Without the webcam, room made for it would look lopsided: the screen takes the middle.
        case .screen: return bubble(0, screen: self.layout.centered)
        case .camera: return Stage(screen: content, webcam: whole, webcamRadius: 0, border: 0, split: 0)
        case .split:
            let area = whole.insetBy(dx: margin, dy: margin)
            let room = CGSize(width: (area.width - margin) * 0.66, height: area.height)
            let fit = min(room.width / content.width, room.height / content.height)
            let size = CGSize(width: content.width * fit, height: content.height * fit)
            let cameraWidth = area.width - margin - size.width
            let right = webcamStyle.corner == .bottomRight || webcamStyle.corner == .topRight
            return Stage(screen: CGRect(x: right ? area.minX : area.maxX - size.width, y: area.midY - size.height / 2, width: size.width, height: size.height),
                         webcam: CGRect(x: right ? area.maxX - cameraWidth : area.minX, y: area.minY, width: cameraWidth, height: area.height),
                         webcamRadius: side * 0.018, border: 0, split: 1)
        }
    }

    /// Where the shown screen picture's pixels (`size` of them) land on the canvas at `time`: what the editor's
    /// annotation handles go by. `webcam`: the video has one.
    func placement(of size: CGSize, at time: Double, webcam: Bool) -> CGAffineTransform {
        let camera = plan?.camera(at: time) ?? ZoomPlan.Camera()
        return placement(of: size, webcam ? stage(at: time, camera) : stage(.screen, camera), camera).place
    }

    /// `place` moves the screen picture's pixels to the canvas; `outer` is the zoom across the whole picture.
    private func placement(of size: CGSize, _ stage: Stage, _ camera: ZoomPlan.Camera) -> (place: CGAffineTransform, outer: CGAffineTransform) {
        // The camera looks at the screen picture, wherever the layout has put it.
        var camera = camera
        camera.center.x += (stage.screen.midX - content.midX) / canvas.width * (1 - stage.split)
        camera.center.y += (stage.screen.midY - content.midY) / canvas.height * (1 - stage.split)
        camera = camera.keptInside
        let outer = camera.weakened(1 - stage.split).transform(canvas)
        // Split screen: the same spot, but within the screen's own frame.
        var inner = camera
        inner.center = CGPoint(x: (camera.center.x * canvas.width - content.minX) / content.width,
                               y: (camera.center.y * canvas.height - content.minY) / content.height)
        inner = inner.keptInside.weakened(stage.split)

        // Scale the source only once, straight to its place on screen, so zoomed text stays as sharp as it can.
        let place = CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height)
            .concatenating(inner.transform(CGSize(width: 1, height: 1)))
            .concatenating(CGAffineTransform(scaleX: stage.screen.width, y: stage.screen.height))
            .concatenating(CGAffineTransform(translationX: stage.screen.minX, y: stage.screen.minY))
            .concatenating(outer)
        return (place, outer)
    }

    private func screen(_ source: CIImage, _ stage: Stage, _ camera: ZoomPlan.Camera, at time: Double) -> CIImage {
        let (place, outer) = placement(of: source.extent.size, stage, camera)
        let frame = CGRect(origin: .zero, size: canvas)
        var video = source.clampedToExtent().transformed(by: place).cropped(to: frame)
        if let annotations { video = annotations.add(to: video, at: time, place: place, frame: frame) }
        // The pointer goes the same way in one step, from its own large picture: sharp however far it's zoomed in.
        if let image = pointer?.image(at: time, on: source.extent.size) {
            video = image.transformed(by: place, highQualityDownsample: true).cropped(to: frame).composited(over: video)
        }
        if backdrop == nil, stage.split == 0 { return video }

        var below = backdrop?.clampedToExtent().transformed(by: outer).cropped(to: frame) ?? CIImage(color: .black).cropped(to: frame)
        if let shadow {
            let move = CGAffineTransform(translationX: -content.minX, y: -content.minY)
                .concatenating(CGAffineTransform(scaleX: stage.screen.width / content.width, y: stage.screen.height / content.height))
                .concatenating(CGAffineTransform(translationX: stage.screen.minX, y: stage.screen.minY))
            below = shadow.transformed(by: move.concatenating(outer)).composited(over: below)
        }
        return masked(video, to: stage.screen.applying(outer), radius: (framed ? radius : radius * stage.split) * max(outer.a, 0.01), over: below)
    }

    private func add(_ webcam: CIImage, _ stage: Stage, over picture: CIImage) -> CIImage {
        let rect = stage.webcam
        let fill = max(rect.width / webcam.extent.width, rect.height / webcam.extent.height)
        let image = webcam.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -webcam.extent.midX, y: -webcam.extent.midY)
                .concatenating(CGAffineTransform(scaleX: layout.webcam?.mirrored == true ? -fill : fill, y: fill))
                .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)), highQualityDownsample: true)
            .cropped(to: rect)
        guard stage.border > 0.5 else { return masked(image, to: rect, radius: stage.webcamRadius, over: picture) }
        return masked(image, to: rect.insetBy(dx: stage.border, dy: stage.border), radius: max(0, stage.webcamRadius - stage.border),
                      over: masked(CIImage(color: .white).cropped(to: rect), to: rect, radius: stage.webcamRadius, over: picture))
    }

    private func masked(_ image: CIImage, to rect: CGRect, radius: CGFloat, over background: CIImage) -> CIImage {
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = rect
        shape.radius = Float(radius)
        shape.color = .white
        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = image
        blend.backgroundImage = background
        blend.maskImage = shape.outputImage
        return blend.outputImage ?? background
    }
}

/// The mouse pointer as the editor draws it: on a smoothed path, in the look it had.
nonisolated struct PointerDrawing: @unchecked Sendable {
    private let path: CursorPath
    /// Each look's picture, moved and scaled so its hot spot is at the origin and its size is in the video's pixels.
    private let looks: [CIImage?]

    /// nil when `track` has nothing to draw. `source` is the screen video's size.
    init?(track: PointerTrack, style: CursorStyle, source: CGSize) {
        guard let path = CursorPath(track: track, style: style) else { return nil }
        self.path = path
        looks = track.looks.map { look in
            guard let image = CIImage(data: look.png), !image.extent.isEmpty else { return nil }
            let scale = look.size.width / track.area.width * source.width * style.size / image.extent.width
            let spot = CGPoint(x: look.hotSpot.x / look.size.width * image.extent.width,
                               y: (1 - look.hotSpot.y / look.size.height) * image.extent.height)
            return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -spot.x, y: -spot.y))
        }
    }

    /// The pointer at `time`, placed on a screen video of `size`.
    func image(at time: Double, on size: CGSize) -> CIImage? {
        let state = path.state(at: time)
        guard state.opacity > 0.01, let look = looks[state.look] else { return nil }
        let image = look.transformed(by: CGAffineTransform(translationX: state.point.x * size.width, y: state.point.y * size.height)
            .scaledBy(x: state.press, y: state.press))
        return state.opacity > 0.99 ? image : image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: state.opacity)])
    }
}

nonisolated private extension ZoomPlan.Camera {
    /// Moves and scales a picture of `size` so this camera's view fills it.
    func transform(_ size: CGSize) -> CGAffineTransform {
        CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -center.x * size.width, y: -center.y * size.height)
    }

    /// The same move at a part (0...1) of its zoom.
    func weakened(_ weight: CGFloat) -> Self {
        guard scale > 1.0001 else { return Self() }
        let s = 1 + (scale - 1) * weight
        let k = (1 - 1 / s) / (1 - 1 / scale)
        return Self(scale: s, center: CGPoint(x: 0.5 + (center.x - 0.5) * k, y: 0.5 + (center.y - 0.5) * k))
    }
}

nonisolated final class EffectsInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let screen: CMPersistentTrackID
    let webcam: CMPersistentTrackID?
    let renderer: FrameRenderer

    init(timeRange: CMTimeRange, screen: CMPersistentTrackID, webcam: CMPersistentTrackID?, renderer: FrameRenderer) {
        self.timeRange = timeRange
        self.screen = screen
        self.webcam = webcam
        self.renderer = renderer
        requiredSourceTrackIDs = ([screen] + (webcam.map { [$0] } ?? [])).map { NSNumber(value: $0) }
    }
}

nonisolated final class EffectsCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let supportsWideColorSourceFrames = true   // recordings are Display P3

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? EffectsInstruction,
              let source = request.sourceFrame(byTrackID: instruction.screen),
              let output = request.renderContext.newPixelBuffer() else {
            return request.finish(with: CocoaError(.featureUnsupported))
        }
        // Nil until the camera's first frame.
        let webcam = instruction.webcam.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
        let image = instruction.renderer.render(CIImage(cvPixelBuffer: source), webcam: webcam, at: request.compositionTime.seconds)
        // Same colors as the recording.
        CVBufferPropagateAttachments(source, output)
        let space = CVImageBufferGetColorSpace(source)?.takeUnretainedValue() ?? CGColorSpace(name: CGColorSpace.itur_709)
        Self.context.render(image, to: output, bounds: CGRect(origin: .zero, size: instruction.renderer.canvas), colorSpace: space)
        request.finish(withComposedVideoFrame: output)
    }
}
