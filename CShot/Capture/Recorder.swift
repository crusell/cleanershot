import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit

/// Screen recording to HEVC .mov via SCRecordingOutput.
@Observable
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private(set) var isRecording = false
    @ObservationIgnored var onFinish: ((URL) -> Void)?
    @ObservationIgnored var onError: ((Error) -> Void)?

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var frame: NSWindow?

    func start(rect: CGRect, on screen: NSScreen, systemAudio: Bool, microphone: Bool) async throws {
        if microphone, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            throw NSError(domain: "CShot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Microphone access was denied."])
        }
        let content = try await Capture.shareableContent()
        let filter = Capture.filterExcludingSelf(try Capture.display(for: screen, in: content), content)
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
    }

    func stop() async {
        guard let stream else { return }
        try? await stream.stopCapture()   // file is finalized -> recordingOutputDidFinishRecording
    }

    private func cleanUp() {
        frame?.orderOut(nil)
        frame = nil
        stream = nil
        isRecording = false
    }

    /// Dashed frame marking the recorded region. Belongs to CShot, so it's excluded from the recording.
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
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.systemRed.setStroke()
        path.stroke()
    }
}
