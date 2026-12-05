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
    static func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func display(for screen: NSScreen, in content: SCShareableContent) throws -> SCDisplay {
        let id = displayID(of: screen)
        guard let d = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noDisplay }
        return d
    }

    static func filterExcludingSelf(_ display: SCDisplay, _ content: SCShareableContent) -> SCContentFilter {
        let me = content.applications.filter { $0.processID == getpid() }
        return SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
    }

    /// Captures `rect` (Cocoa global coordinates) on `screen` at native pixel resolution.
    static func area(_ rect: CGRect, on screen: NSScreen) async throws -> CGImage {
        let content = try await shareableContent()
        let filter = filterExcludingSelf(try display(for: screen, in: content), content)
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = Geometry.displayLocalRect(rect, screenFrame: screen.frame)
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.displayP3
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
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

/// Where captures live on disk and how they're written.
enum Library {
    /// Real ~/Pictures/CShot (not the sandbox container path), so dragged files have a normal path.
    static let folder: URL = {
        let home = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir))
        let url = home.appending(path: "Pictures/CShot", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func newURL(ext: String) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        var url = folder.appending(path: "CShot \(f.string(from: .now)).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "CShot \(f.string(from: .now)) (\(n)).\(ext)"); n += 1
        }
        return url
    }

    /// Writes a PNG off the main thread, tagged with Retina DPI so it opens at point size.
    nonisolated static func writePNG(_ image: CGImage, scale: CGFloat, to url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CaptureError.writeFailed }
            let dpi = 72 * scale
            CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
        }.value
    }

    static func copyToPasteboard(_ url: URL, isVideo: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        if !isVideo, let data = try? Data(contentsOf: url) { pb.setData(data, forType: .png) }
    }
}
