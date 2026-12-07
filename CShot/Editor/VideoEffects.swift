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

    /// Longest side of a video with effects: 4K keeps preview and export fast.
    private static let maxSide: CGFloat = 3840

    /// The effects for `video`, or nil when there's nothing to apply. `subtitles` are in edited time.
    func composition(for video: EditedVideo, subtitles: [Cue]) async throws -> AVVideoComposition? {
        let track = video.recording.track, clips = video.clips
        guard background || (autoZoom && track?.clicks.isEmpty == false) || video.webcam != nil || !subtitles.isEmpty,
              let screen = try await video.asset.loadTrack(withTrackID: video.screen) else { return nil }
        let source = try await screen.load(.naturalSize)
        let duration = try await video.asset.load(.duration)

        let pad = background ? padding * max(source.width, source.height) : 0
        let fit = min(1, Self.maxSide / (max(source.width, source.height) + pad * 2))
        let canvas = CGSize(width: Geometry.evenPixels(source.width + pad * 2, scale: fit),
                            height: Geometry.evenPixels(source.height + pad * 2, scale: fit))
        let content = CGRect(origin: .zero, size: canvas).insetBy(dx: pad * fit, dy: pad * fit)
        let radius = min(content.width, content.height) * 0.018

        var plan: ZoomPlan?
        if autoZoom, let track {
            // Into the canvas, and into edited time: clicks in cut parts don't count.
            func map(_ s: PointerTrack.Sample) -> PointerTrack.Sample? {
                guard let time = clips.edited(s.time) else { return nil }
                return .init(time: time, point: CGPoint(x: (content.minX + s.point.x * content.width) / canvas.width,
                                                        y: (content.minY + s.point.y * content.height) / canvas.height))
            }
            plan = ZoomPlan(track: PointerTrack(clicks: track.clicks.compactMap(map), moves: track.moves.compactMap(map)),
                            duration: duration.seconds, style: zoom)
        }
        let renderer = FrameRenderer(canvas: canvas, content: content, radius: radius, zoom: zoom.amount, plan: plan,
                                     backdrop: background ? backdrop(canvas).map { CIImage(cgImage: $0) } : nil,
                                     shadow: background ? shadow(canvas, content, radius).map { CIImage(cgImage: $0) } : nil,
                                     webcamStyle: webcam, layouts: clips.timeline.map { ($0.start, $0.clip.layout) },
                                     subtitles: subtitles.isEmpty ? nil : SubtitleDrawing(subtitles, canvas: canvas))
        let instruction = EffectsInstruction(timeRange: CMTimeRange(start: .zero, duration: duration), screen: video.screen,
                                             webcam: video.webcam, renderer: renderer)
        // A still screen records few frames; render a steady 60 so the camera moves smoothly over it.
        return AVVideoComposition(configuration: .init(
            customVideoCompositorClass: EffectsCompositor.self, frameDuration: CMTime(value: 1, timescale: 60),
            instructions: [instruction], renderSize: canvas, sourceTrackIDForFrameTiming: kCMPersistentTrackID_Invalid))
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

/// A video file with what was recorded alongside it.
struct Recording {
    let screen: AVURLAsset
    let duration: CMTime
    let track: PointerTrack?
    /// The webcam's own file. It starts at the same moment as the screen recording.
    let webcam: AVURLAsset?
    let hasSound: Bool

    static func load(_ url: URL) async throws -> Recording {
        let screen = AVURLAsset(url: url), track = PointerTrack.load(from: url)
        let file = WebcamRecorder.url(for: url)
        let webcam = track != nil && FileManager.default.fileExists(atPath: file.path) ? AVURLAsset(url: file) : nil
        let usable = (try? await webcam?.load(.isPlayable)) ?? false
        return Recording(screen: screen, duration: try await screen.load(.duration), track: track, webcam: usable ? webcam : nil,
                         hasSound: try await !screen.loadTracks(withMediaType: .audio).isEmpty)
    }
}

/// A recording with its cut parts left out.
struct EditedVideo {
    let recording: Recording
    let clips: Clips
    let asset: AVAsset
    let screen: CMPersistentTrackID
    let webcam: CMPersistentTrackID?

    init(_ recording: Recording, _ clips: Clips) async throws {
        let result = AVMutableComposition()
        var screen = kCMPersistentTrackID_Invalid, webcam: CMPersistentTrackID?

        func copy(_ source: AVAssetTrack) async throws -> CMPersistentTrackID {
            guard let track = result.addMutableTrack(withMediaType: source.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CaptureError.writeFailed }
            let available = CMTimeRange(start: .zero, end: try await source.load(.timeRange).end)
            for (start, clip) in clips.timeline {
                func time(_ t: Double) -> CMTime { CMTime(value: CMTimeValue((t * 600).rounded()), timescale: 600) }
                let end = clip.end >= clips.duration ? recording.duration : time(clip.end)
                // The camera or microphone can stop a moment before the screen does.
                let range = CMTimeRange(start: time(clip.start), end: end).intersection(available)
                if range.duration > .zero { try track.insertTimeRange(range, of: source, at: time(start) + (range.start - time(clip.start))) }
            }
            return track.trackID
        }
        for track in try await recording.screen.load(.tracks) where track.mediaType == .video || track.mediaType == .audio {
            let id = try await copy(track)
            if track.mediaType == .video, screen == kCMPersistentTrackID_Invalid { screen = id }
        }
        if let track = try await recording.webcam?.loadTracks(withMediaType: .video).first { webcam = try await copy(track) }
        self.recording = recording
        self.clips = clips
        self.asset = result
        self.screen = screen
        self.webcam = webcam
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

