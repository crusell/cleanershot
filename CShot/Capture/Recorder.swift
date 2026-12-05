import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit

/// Screen recording to HEVC .mov via SCRecordingOutput.
@Observable
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private(set) var isRecording = false
    private(set) var elapsed: Duration?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored var onFinish: ((URL) -> Void)?
    @ObservationIgnored var onError: ((Error) -> Void)?

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var frame: NSWindow?

    func start(rect: CGRect, on screen: NSScreen, systemAudio: Bool, microphone: Bool, including: Set<CGWindowID> = []) async throws {
        if microphone, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            throw NSError(domain: "CShot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Microphone access was denied."])
        }
        let content = try await Capture.shareableContent()
        let filter = Capture.filter(try Capture.display(for: screen, in: content), content, including: including)
        let scale = screen.backingScaleFactor

        let config = SCStreamConfiguration()
        config.sourceRect = Geometry.displayLocalRect(rect, screenFrame: screen.frame)
        config.width = Geometry.evenPixels(rect.width, scale: scale)
        config.height = Geometry.evenPixels(rect.height, scale: scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = true
        config.capturesAudio = systemAudio
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = microphone

        let url = Library.newURL(ext: "mov")
        let outConfig = SCRecordingOutputConfiguration()
        outConfig.outputURL = url
        outConfig.outputFileType = .mov
        outConfig.videoCodecType = .hevc

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: outConfig, delegate: self))
        try await stream.startCapture()

        self.stream = stream
        self.url = url
        isRecording = true
        showFrame(around: rect)
        let began = Date.now
        elapsed = .zero
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.elapsed = .seconds(Int(Date.now.timeIntervalSince(began))) }
        }
        RunLoop.main.add(t, forMode: .common)   // keeps ticking while the menu is open
        ticker = t
    }

    func stop() async {
        guard let stream else { return }
        try? await stream.stopCapture()   // file is finalized -> recordingOutputDidFinishRecording
    }

    private func cleanUp() {
        frame?.orderOut(nil)
        frame = nil
        ticker?.invalidate()
        ticker = nil
        elapsed = nil
        stream = nil
        isRecording = false
    }

    /// Red frame marking the recorded region. Belongs to CShot, so it's excluded from the recording.
    private func showFrame(around rect: CGRect) {
        let w = NSWindow(contentRect: rect.insetBy(dx: -3, dy: -3), styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .statusBar
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.contentView = RecordingFrameView()
        w.orderFrontRegardless()
        frame = w
    }

    // MARK: Delegates (called off the main thread)

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            let url = self.url
            self.cleanUp()
            if let url { self.onFinish?(url) }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.cleanUp(); self.onError?(error) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.cleanUp(); self.onError?(error) }
    }
}

private final class RecordingFrameView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let halo = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.3).setStroke()
        halo.lineWidth = 1
        halo.stroke()
        let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3)
        NSColor.systemRed.setStroke()
        line.lineWidth = 2
        line.stroke()
    }
}
