import AppKit
import UniformTypeIdentifiers
@preconcurrency import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case noDisplay, writeFailed, microphoneDenied
    var errorDescription: String? {
        switch self {
        case .noDisplay: "Could not find the display to capture."
        case .writeFailed: "Could not write the capture to disk."
        case .microphoneDenied: "CleanerShot doesn't have access to the microphone."
        }
    }
}

/// Still-image capture via ScreenCaptureKit. CleanerShot's own windows (overlay, drawer, menu) are always excluded.
enum Capture {
    /// `onScreenOnly: false` also lists windows that were just created and aren't composited yet.
    static func shareableContent(onScreenOnly: Bool = true) async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly)
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func display(for screen: NSScreen, in content: SCShareableContent) throws -> SCDisplay {
        let id = displayID(of: screen)
        guard let d = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noDisplay }
        return d
    }

    /// Display filter that hides CleanerShot's own windows (except `including`, e.g. webcam / click overlays that
    /// should appear in a recording). Exclusion is by app, so CleanerShot windows opened later are hidden too.
    /// Hiding desktop icons needs a per-window list instead, which only covers windows that exist now.
    static func filter(_ display: SCDisplay, _ content: SCShareableContent, including: Set<CGWindowID> = [],
                       hidingDesktopIcons: Bool) -> SCContentFilter {
        let me = getpid()
        guard hidingDesktopIcons else {
            return SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == me },
                                   exceptingWindows: content.windows.filter { including.contains($0.windowID) })
        }
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let excluded = content.windows.filter { w in
            if including.contains(w.windowID) { return false }
            if w.owningApplication?.processID == me { return true }
            return w.owningApplication?.bundleIdentifier == "com.apple.finder" && w.windowLayer == iconLevel
        }
        return SCContentFilter(display: display, excludingWindows: excluded)
    }

    /// Filter + configuration for capturing `rect` (Cocoa global coordinates) on `screen` at native resolution.
    /// Shared by screenshots and recordings; callers add their own extras (cursor, audio, frame rate).
    static func setup(_ rect: CGRect, on screen: NSScreen, including: Set<CGWindowID> = [], hidingDesktopIcons: Bool,
                      onScreenOnly: Bool = true) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await shareableContent(onScreenOnly: onScreenOnly)
        let filter = filter(try display(for: screen, in: content), content, including: including,
                            hidingDesktopIcons: hidingDesktopIcons)
        return (filter, configuration(rect, on: screen))
    }

    static func configuration(_ rect: CGRect, on screen: NSScreen) -> SCStreamConfiguration {
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = Geometry.displayLocalRect(rect, screenFrame: screen.frame)
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.displayP3
        return config
    }

    /// Captures `rect` (Cocoa global coordinates) on `screen` at native pixel resolution.
    static func area(_ rect: CGRect, on screen: NSScreen, hidingDesktopIcons: Bool) async throws -> CGImage {
        try await AreaCapturer(rect: rect, screen: screen, hidingDesktopIcons: hidingDesktopIcons).capture()
    }

    /// Every display as it looks now. One that can't be captured is left out.
    static func displays(hidingDesktopIcons: Bool) async -> [CGDirectDisplayID: CGImage] {
        guard let content = try? await shareableContent() else { return [:] }
        let shots = NSScreen.screens.map { screen in
            Task { () -> (CGDirectDisplayID, CGImage)? in
                guard let display = try? display(for: screen, in: content) else { return nil }
                let config = configuration(screen.frame, on: screen)
                config.showsCursor = false
                let filter = filter(display, content, hidingDesktopIcons: hidingDesktopIcons)
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
                return (display.displayID, image)
            }
        }
        var result: [CGDirectDisplayID: CGImage] = [:]
        for shot in shots { if let (id, image) = await shot.value { result[id] = image } }
        return result
    }

    /// Captures a single window including its shadow, on a transparent background.
    static func window(_ window: SCWindow) async throws -> (CGImage, CGFloat) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * scale)
        config.height = Int(filter.contentRect.height * scale)
        config.showsCursor = false
        config.captureResolution = .best
        config.backgroundColor = .clear
        config.colorSpaceName = CGColorSpace.displayP3
        return (try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config), scale)
    }
}

/// Filter and configuration for one area, built once so repeated captures (scrolling) skip the setup.
struct AreaCapturer {
    let filter: SCContentFilter
    let config: SCStreamConfiguration

    init(rect: CGRect, screen: NSScreen, hidingDesktopIcons: Bool) async throws {
        (filter, config) = try await Capture.setup(rect, on: screen, hidingDesktopIcons: hidingDesktopIcons)
        config.showsCursor = false
    }

    func capture() async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

/// Where captures live on disk and how they're written.
enum Library {
    static var folder: URL { Settings.shared.saveFolder }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()

    /// Names handed out this session: writes are async, so a file may not exist yet when the next name is picked.
    private static var issued: Set<URL> = []

    static func newURL(ext: String) -> URL {
        let name = "CleanerShot \(stamp.string(from: .now))"
        var url = folder.appending(path: "\(name).\(ext)")
        var n = 2
        while issued.contains(url) || FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(name) (\(n)).\(ext)"); n += 1
        }
        issued.insert(url)
        return url
    }

    /// Encodes a PNG off the main thread, tagged with Retina DPI so it opens at point size.
    @concurrent
    nonisolated static func encodePNG(_ image: CGImage, scale: CGFloat) async throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CaptureError.writeFailed }
        let dpi = 72 * scale
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
        return data as Data
    }

    /// Encodes and writes a PNG off the main thread; returns the data so callers can reuse it (clipboard).
    @discardableResult @concurrent
    nonisolated static func writePNG(_ image: CGImage, scale: CGFloat, to url: URL) async throws -> Data {
        let data = try await encodePNG(image, scale: scale)
        try data.write(to: url, options: .atomic)
        return data
    }

    /// Decodes an image and its Retina scale (from DPI, default 1) with a single file open.
    nonisolated static func loadImage(_ url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = props?[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        return (image, dpi > 0 ? dpi / 72 : 1)
    }

    /// Puts a capture file on the clipboard, plus its image data for apps that paste images.
    static func copyToPasteboard(_ url: URL, data: Data?, type: NSPasteboard.PasteboardType = .png) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        if let data { pb.setData(data, forType: type) }
    }

    /// Copies a capture from disk. Images also go on as data of their own type (PNG, GIF), read off the main thread.
    static func copy(_ url: URL, isVideo: Bool) async {
        guard !isVideo, let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else {
            return copyToPasteboard(url, data: nil, type: .png)
        }
        copyToPasteboard(url, data: await readFile(url), type: NSPasteboard.PasteboardType(type.identifier))
    }

    @concurrent
    private nonisolated static func readFile(_ url: URL) async -> Data? { try? Data(contentsOf: url) }

    static func copyPNG(_ data: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    /// `secret`: marks it concealed, so clipboard managers don't keep it in their history.
    static func copyText(_ text: String, secret: Bool = false) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        if secret { NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
    }
}
