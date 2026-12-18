import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// Zoom, background and webcam for recordings, applied in the video editor. The recording itself isn't changed.
struct VideoEffects: Codable, Equatable {
    var autoZoom = true
    var zoom = ZoomStyle()
    var background = true
    var gradient = 1
    var useImage = false            // the user's own picture instead of a gradient
    var padding: CGFloat = 0.05     // of the video's longer side
    var webcam = WebcamStyle()
    var cursor = CursorStyle()

    init() {}

    /// Settings saved before `cursor` existed don't have it: they keep everything else.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoZoom = try c.decode(Bool.self, forKey: .autoZoom)
        zoom = try c.decode(ZoomStyle.self, forKey: .zoom)
        background = try c.decode(Bool.self, forKey: .background)
        gradient = try c.decode(Int.self, forKey: .gradient)
        useImage = try c.decode(Bool.self, forKey: .useImage)
        padding = try c.decode(CGFloat.self, forKey: .padding)
        webcam = try c.decode(WebcamStyle.self, forKey: .webcam)
        cursor = try c.decodeIfPresent(CursorStyle.self, forKey: .cursor) ?? CursorStyle()
    }

    /// The effects for `video`, or nil when there's nothing to apply. `zooms` come from `zooms(for:)`, `subtitles` are
    /// in edited time, `annotations` as saved. Fewer than 60 frames a second count as something to apply.
    func composition(for video: EditedVideo, zooms: [Zoom], subtitles: [Cue], annotations: [VideoAnnotation] = [], drawn: DrawnBackground,
                     fps: Int32 = 60) async throws -> AVVideoComposition? {
        let annotations = Self.annotations(annotations, in: video)
        guard background || !zooms.isEmpty || video.webcam != nil || !subtitles.isEmpty || !annotations.isEmpty || video.drawsPointer
                || video.crop != nil || fps != 60,
              video.screen != kCMPersistentTrackID_Invalid else { return nil }
        let duration = try await video.asset.load(.duration)

        let layout = canvas(for: video)
        let canvas = layout.size, content = layout.content
        let radius = min(content.width, content.height) * 0.018

        let frame = CGRect(x: content.minX / canvas.width, y: content.minY / canvas.height,
                           width: content.width / canvas.width, height: content.height / canvas.height)
        let plan = zooms.isEmpty ? nil : video.track.map { ZoomPlan(zooms: zooms, track: $0, duration: duration.seconds, style: zoom, frame: frame) }
        let pointer = video.drawsPointer ? video.track.flatMap { PointerDrawing(track: $0, style: cursor, source: video.source.size) } : nil
        // Where a moved webcam needs more room than the picture has, the background fills it, also when it's otherwise off.
        let renderer = FrameRenderer(layout: layout, crop: video.crop == nil ? nil : video.source, radius: radius, framed: background, zoom: zoom.amount, plan: plan, pointer: pointer,
                                     backdrop: background || layout.grown ? drawn.backdrop(for: [canvas.width, canvas.height, CGFloat(gradient), useImage ? 1 : 0]) { backdrop(canvas) } : nil,
                                     shadow: background ? drawn.shadow(for: [canvas.width, canvas.height, content.minX, content.minY, content.width, content.height]) { shadow(canvas, content, radius) } : nil,
                                     layouts: video.clips.timeline.map { ($0.start, $0.clip.layout) },
                                     subtitles: subtitles.isEmpty ? nil : SubtitleDrawing(subtitles, canvas: canvas),
                                     annotations: annotations.isEmpty ? nil : annotationDrawing(annotations, video: video, content: content, zooms: zooms))
        let instruction = EffectsInstruction(timeRange: CMTimeRange(start: .zero, duration: duration), screen: video.screen,
                                             webcam: video.webcam, renderer: renderer)
        // A still screen records few frames; render a steady rate so the camera moves smoothly over it.
        return AVVideoComposition(configuration: .init(
            customVideoCompositorClass: EffectsCompositor.self, frameDuration: CMTime(value: 1, timescale: fps),
            instructions: [instruction], renderSize: canvas, sourceTrackIDForFrameTiming: kCMPersistentTrackID_Invalid))
    }

    /// `annotations` (original time, whole screen) in edited time and the shown picture's terms.
    static func annotations(_ annotations: [VideoAnnotation], in video: EditedVideo) -> [VideoAnnotation] {
        video.clips.edited(annotations).map { n in
            var e = n
            if let crop = video.crop { e.a = crop.inside(n.a); e.b = crop.inside(n.b) }
            return e
        }
    }

    /// Sizes go by the whole screen, so cropping doesn't change them; pictures are drawn sharp enough for the closest zoom.
    private func annotationDrawing(_ annotations: [VideoAnnotation], video: EditedVideo, content: CGRect, zooms: [Zoom]) -> AnnotationDrawing {
        let crop = video.crop?.rect ?? CGRect(x: 0, y: 0, width: 1, height: 1), source = video.source.size
        let closest = zooms.map(\.amount).max() ?? 1
        return AnnotationDrawing(annotations, source: source, side: min(source.width / crop.width, source.height / crop.height),
                                 duration: video.clips.editedDuration, sharpness: content.width / max(source.width, 1) * max(closest, 1))
    }

    /// The zooms to show, in the same terms as `video.track`: the user's own if there are any, else automatic.
    func zooms(for video: EditedVideo) -> [Zoom] {
        guard let track = video.track else { return [] }
        // Zooms added by hand count even with the automatic ones off.
        guard let own = video.zooms else { return autoZoom ? ZoomPlan.automatic(track: track, duration: video.clips.editedDuration, style: zoom) : [] }
        return video.clips.edited(own).map { zoom in
            var z = zoom
            if let crop = video.crop, let focus = zoom.focus { z.focus = crop.inside(focus) }
            z.focus = z.focus.map { CGPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            return z
        }
    }

    /// The finished picture's geometry.
    func canvas(for video: EditedVideo) -> VideoCanvas {
        let source = video.source.size
        return VideoCanvas(source: source, padding: background ? padding * max(source.width, source.height) : 0,
                           webcam: video.webcam == nil ? nil : webcam, place: video.webcamPlace)
    }

    private func context(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Gradient or picture.
    private func backdrop(_ canvas: CGSize) -> CGImage? {
        guard let ctx = context(canvas) else { return nil }
        if useImage, let image = BackgroundPicture.load() {
            let s = max(canvas.width / CGFloat(image.width), canvas.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * s, height: CGFloat(image.height) * s)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height))
        } else {
            let colors = BackgroundStyle.gradients[min(max(gradient, 0), BackgroundStyle.gradients.count - 1)].map { NSColor($0).cgColor }
            if let g = CGGradient(colorsSpace: ctx.colorSpace, colors: colors as CFArray, locations: nil) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: canvas.height), end: CGPoint(x: canvas.width, y: 0), options: [])
            }
        }
        return ctx.makeImage()
    }

    /// The shadow the screen casts on the backdrop.
    private func shadow(_ canvas: CGSize, _ content: CGRect, _ radius: CGFloat) -> CGImage? {
        guard let ctx = context(canvas) else { return nil }
        let side = max(canvas.width, canvas.height)
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.006), blur: side * 0.025, color: CGColor(gray: 0, alpha: 0.5))
        ctx.addPath(CGPath(roundedRect: content, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath()
        return ctx.makeImage()
    }
}

/// The last backdrop and shadow drawn. At 4K they take a moment, and most changes in the editor leave them as they are.
final class DrawnBackground {
    private var backdrop: (key: [CGFloat], image: CIImage?)?
    private var shadow: (key: [CGFloat], image: CIImage?)?

    /// `key` is everything the picture depends on; after the user's own picture is replaced, call `clear`.
    func backdrop(for key: [CGFloat], draw: () -> CGImage?) -> CIImage? { Self.drawn(&backdrop, key, draw) }
    func shadow(for key: [CGFloat], draw: () -> CGImage?) -> CIImage? { Self.drawn(&shadow, key, draw) }
    func clear() { backdrop = nil }

    private static func drawn(_ last: inout (key: [CGFloat], image: CIImage?)?, _ key: [CGFloat], _ draw: () -> CGImage?) -> CIImage? {
        if let last, last.key == key { return last.image }
        let image = draw().map { CIImage(cgImage: $0) }
        last = (key, image)
        return image
    }
}

/// A video file with what was recorded alongside it.
struct Recording {
    let screen: AVURLAsset
    let duration: CMTime
    let track: PointerTrack?
    let webcam: AVURLAsset?
    let plain: AVURLAsset?
    let hasSound: Bool

    static func load(_ url: URL) async throws -> Recording {
        let screen = AVURLAsset(url: url), track = PointerTrack.load(from: url)
        // Without the pointerless file (moved, deleted, older recording) the pointer in the picture is the one to show.
        return Recording(screen: screen, duration: try await screen.load(.duration), track: track,
                         webcam: track != nil ? await Sidecar.webcam.asset(for: url) : nil,
                         plain: track?.hasLooks == true ? await Sidecar.plain.asset(for: url) : nil, hasSound: try await !screen.loadTracks(withMediaType: .audio).isEmpty)
    }
}

/// A recording with its cut parts left out.
struct EditedVideo {
    let recording: Recording
    let clips: Clips
    let asset: AVAsset
    let screen: CMPersistentTrackID
    let webcam: CMPersistentTrackID?
    /// The picture has no mouse pointer: it's drawn from the track.
    let drawsPointer: Bool
    let crop: VideoCrop?
    /// The part of the screen video that's shown, in its pixels: all of it without a crop.
    let source: CGRect
    /// What the pointer did, in the edited video's time and the cropped picture's terms.
    let track: PointerTrack?
    /// Where the webcam was dragged to; nil for its corner.
    let webcamPlace: CGPoint?
    /// Zooms changed by hand, in the original's time; nil for automatic ones.
    let zooms: [Zoom]?

    init(_ recording: Recording, _ clips: Clips, crop: VideoCrop? = nil, webcamPlace: CGPoint? = nil, zooms: [Zoom]? = nil) async throws {
        let result = AVMutableComposition()
        var screen = kCMPersistentTrackID_Invalid, webcam: CMPersistentTrackID?, size = CGSize.zero

        /// `delay`: how long after the recording `source` starts. `holding`: where it starts late or ends early, its first
        /// or last picture fills in, because every moment needs a screen picture.
        func copy(_ source: AVAssetTrack, delay: Double = 0, holding: Bool = false) async throws -> CMPersistentTrackID {
            guard let track = result.addMutableTrack(withMediaType: source.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptureError.writeFailed }
            func time(_ t: Double) -> CMTime { CMTime(value: CMTimeValue((t * 600).rounded()), timescale: 600) }
            let available = CMTimeRange(start: time(delay), end: time(delay) + (try await source.load(.timeRange).end))
            let moment = CMTime(value: 1, timescale: 60)
            func hold(_ picture: CMTime, at start: CMTime, for duration: CMTime) throws {
                guard holding, duration > CMTime(value: 1, timescale: 600) else { return }
                try track.insertTimeRange(CMTimeRange(start: picture, duration: moment), of: source, at: start)
                track.scaleTimeRange(CMTimeRange(start: start, duration: moment), toDuration: duration)
            }
            for (start, clip) in clips.timeline {
                let end = clip.end >= clips.duration ? recording.duration : time(clip.end), from = time(clip.start)
                try hold(.zero, at: time(start), for: min(end, available.start) - from)
                // The camera or microphone can stop a moment before the screen does.
                let range = CMTimeRange(start: from, end: end).intersection(available)
                if range.duration > .zero {
                    try track.insertTimeRange(CMTimeRange(start: range.start - time(delay), duration: range.duration), of: source,
                                              at: time(start) + (range.start - from))
                }
                let rest = max(from, available.end)
                try hold(available.duration - moment, at: time(start) + (rest - from), for: end - rest)
            }
            return track.trackID
        }
        let plain = try await recording.plain?.loadTracks(withMediaType: .video).first
        for track in try await recording.screen.load(.tracks) where track.mediaType == .video || track.mediaType == .audio {
            if track.mediaType == .video {
                guard screen == kCMPersistentTrackID_Invalid else { continue }
                size = try await (plain ?? track).load(.naturalSize)
                if let plain { screen = try await copy(plain, delay: recording.track?.plainStart ?? 0, holding: true) } else { screen = try await copy(track, holding: true) }
            } else {
                _ = try await copy(track)
            }
        }
        if let track = try await recording.webcam?.loadTracks(withMediaType: .video).first { webcam = try await copy(track) }
        self.recording = recording
        self.clips = clips
        self.asset = result
        self.screen = screen
        self.webcam = webcam
        drawsPointer = plain != nil
        self.crop = crop
        source = crop?.pixels(in: size) ?? CGRect(origin: .zero, size: size)
        track = recording.track.map { clips.edited(crop?.applied(to: $0) ?? $0) }
        self.webcamPlace = webcamPlace
        self.zooms = zooms
    }
}

/// The user's own background picture: a copy in the app's container, so it survives the original being moved.
enum BackgroundPicture {
    private static let url = URL.applicationSupportDirectory.appending(path: "background.jpg")

    static func load() -> CGImage? { Library.loadImage(url)?.image }

    /// Asks for a picture and keeps a copy of at most 4K. Returns false when cancelled or unreadable.
    static func choose() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a background picture"
        guard panel.runModal() == .OK, let file = panel.url else { return false }
        return keep(file)
    }

    private static func keep(_ file: URL) -> Bool {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 3840] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            NSSound.beep()
            return false
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}

