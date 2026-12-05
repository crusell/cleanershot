import AppKit
import UniformTypeIdentifiers
@preconcurrency import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case noDisplay, writeFailed
    var errorDescription: String? {
        switch self {
        case .noDisplay: "Could not find the display to capture."
        case .writeFailed: "Could not write the capture to disk."
        }
    }
}

/// Still-image capture via ScreenCaptureKit. CShot's own windows (overlay, drawer, menu) are always excluded.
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

    /// Display filter that hides CShot's own windows (except `including`, e.g. webcam / click overlays that
    /// should appear in a recording). Exclusion is by app, so CShot windows opened later are hidden too.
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

    /// Captures `rect` (Cocoa global coordinates) on `screen` at native pixel resolution.
    static func area(_ rect: CGRect, on screen: NSScreen, hidingDesktopIcons: Bool) async throws -> CGImage {
        try await AreaCapturer(rect: rect, screen: screen, hidingDesktopIcons: hidingDesktopIcons).capture()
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
        let content = try await Capture.shareableContent()
        filter = Capture.filter(try Capture.display(for: screen, in: content), content, hidingDesktopIcons: hidingDesktopIcons)
        let scale = screen.backingScaleFactor
        config = SCStreamConfiguration()
        config.sourceRect = Geometry.displayLocalRect(rect, screenFrame: screen.frame)
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.displayP3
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

    static func newURL(ext: String) -> URL {
        let name = "CShot \(stamp.string(from: .now))"
        var url = folder.appending(path: "\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(name) (\(n)).\(ext)"); n += 1
        }
        return url
    }

    /// Encodes a PNG off the main thread, tagged with Retina DPI so it opens at point size.
    nonisolated static func encodePNG(_ image: CGImage, scale: CGFloat) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
            else { throw CaptureError.writeFailed }
            let dpi = 72 * scale
            CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
            return data as Data
        }.value
    }

    /// Encodes and writes a PNG; returns the data so callers can reuse it (clipboard) without re-reading the file.
    @discardableResult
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

    /// Copies a capture file; for screenshots also its PNG data (pass `png` to avoid re-reading the file).
    static func copyToPasteboard(_ url: URL, isVideo: Bool, png: Data? = nil) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        if !isVideo, let data = png ?? (try? Data(contentsOf: url)) { pb.setData(data, forType: .png) }
    }

    static func copyPNG(_ data: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    static func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
