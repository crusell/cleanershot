import AppKit
import AVKit
import UniformTypeIdentifiers

/// Plays a recording with trimming and exports to MOV, MP4 or GIF.
final class VideoEditors: NSObject, NSWindowDelegate {
    static let shared = VideoEditors()
    private var windows: [URL: NSWindow] = [:]
    var onExported: ((URL, Bool) -> Void)?   // (url, isVideo)

    func open(_ url: URL) {
        NSApp.activate()
        if let w = windows[url] { return w.makeKeyAndOrderFront(nil) }
        let vc = VideoEditorController(url: url) { [weak self] out, isVideo in self?.onExported?(out, isVideo) }
        let w = NSWindow(contentViewController: vc)
        w.title = url.lastPathComponent
        w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        w.setContentSize(CGSize(width: 900, height: 600))
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.makeKeyAndOrderFront(nil)
        windows[url] = w
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        (w.contentViewController as? VideoEditorController)?.player.pause()
        windows = windows.filter { $0.value !== w }
    }
}

private final class VideoEditorController: NSViewController {
    let url: URL
    let player: AVPlayer
    private let playerView = AVPlayerView()
    private let onExported: (URL, Bool) -> Void
    private let status = NSTextField(labelWithString: "")
    private var buttons: [NSButton] = []

    init(url: URL, onExported: @escaping (URL, Bool) -> Void) {
        self.url = url
        self.player = AVPlayer(url: url)
        self.onExported = onExported
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        playerView.player = player
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = true

        func button(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .glass
            buttons.append(b)
            return b
        }
        status.textColor = .secondaryLabelColor
        let bar = NSStackView(views: [button("Trim", #selector(trim)), status, NSView(),
                                      button("Save MOV", #selector(saveMOV)), button("Export MP4", #selector(exportMP4)),
                                      button("Export GIF", #selector(exportGIF))])
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.setHuggingPriority(.defaultHigh, for: .vertical)
        let stack = NSStackView(views: [playerView, bar])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        playerView.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            playerView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        view = stack
    }

    /// The trimmed range, or the full duration.
    private func range() async -> CMTimeRange {
        let duration = (try? await player.currentItem?.asset.load(.duration)) ?? .zero
        let item = player.currentItem
        let start = item?.reversePlaybackEndTime.isValid == true ? item!.reversePlaybackEndTime : .zero
        let end = item?.forwardPlaybackEndTime.isValid == true ? item!.forwardPlaybackEndTime : duration
        return CMTimeRange(start: start, end: end)
    }

    @objc private func trim() {
        guard playerView.canBeginTrimming else { return }
        playerView.beginTrimming { _ in }
    }

    @objc private func saveMOV() { export(ext: "mov", type: .mov, preset: AVAssetExportPresetPassthrough) }
    @objc private func exportMP4() { export(ext: "mp4", type: .mp4, preset: AVAssetExportPresetHEVCHighestQuality) }

    private func export(ext: String, type: AVFileType, preset: String) {
        run("Exporting…") { [self] in
            let asset = AVURLAsset(url: url)
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw CaptureError.writeFailed }
            session.timeRange = await range()
            let out = Library.newURL(ext: ext)
            try await session.export(to: out, as: type)
            return (out, true)
        }
    }

    @objc private func exportGIF() {
        run("Making GIF…") { [self] in
            let r = await range()
            let out = Library.newURL(ext: "gif")
            try await GIFMaker.make(from: AVURLAsset(url: url), range: r, to: out)
            return (out, false)
        }
    }

    private func run(_ message: String, _ work: @escaping () async throws -> (URL, Bool)) {
        status.stringValue = message
        buttons.forEach { $0.isEnabled = false }
        Task {
            do {
                let (out, isVideo) = try await work()
                status.stringValue = "Saved \(out.lastPathComponent)"
                onExported(out, isVideo)
            } catch {
                status.stringValue = error.localizedDescription
            }
            buttons.forEach { $0.isEnabled = true }
        }
    }
}

enum GIFMaker {
    /// 15 fps, max 960 px wide, looping.
    nonisolated static func make(from asset: AVAsset, range: CMTimeRange, to url: URL, fps: Int = 15) async throws {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 960)
        let tol = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        let count = max(1, Int(range.duration.seconds * Double(fps)))
        let times = (0..<count).map { range.start + CMTime(value: CMTimeValue($0), timescale: CMTimeScale(fps)) }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw CaptureError.writeFailed
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / Double(fps)]] as CFDictionary
        for await result in gen.images(for: times) {
            if let image = try? result.image { CGImageDestinationAddImage(dest, image, frameProps) }
        }
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
    }
}
