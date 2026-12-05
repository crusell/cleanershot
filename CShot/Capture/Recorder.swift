import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit

/// A window shown during a recording that should be captured with it (webcam, click rings).
protocol RecordingOverlay: AnyObject {
    var windowID: CGWindowID { get }
    func close()
}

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
    @ObservationIgnored private var frame: NSPanel?
    @ObservationIgnored private var overlays: [RecordingOverlay] = []

    /// Starts recording `rect`. The recorder owns `overlays` from here on and closes them when the recording ends.
    func start(rect: CGRect, on screen: NSScreen, systemAudio: Bool, microphone: Bool, hidingDesktopIcons: Bool,
               overlays: [RecordingOverlay] = []) async throws {
        self.overlays = overlays
        do {
            try await begin(rect: rect, screen: screen, systemAudio: systemAudio, microphone: microphone,
                            hidingDesktopIcons: hidingDesktopIcons)
        } catch {
            cleanUp()
            throw error
        }
    }

    private func begin(rect: CGRect, screen: NSScreen, systemAudio: Bool, microphone: Bool, hidingDesktopIcons: Bool) async throws {
        if microphone, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            throw NSError(domain: "CShot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Microphone access was denied."])
        }
        // Overlays were just created and may not be composited yet; list all windows so they're found.
        let content = try await Capture.shareableContent(onScreenOnly: overlays.isEmpty)
        let filter = Capture.filter(try Capture.display(for: screen, in: content), content,
                                    including: Set(overlays.map(\.windowID)), hidingDesktopIcons: hidingDesktopIcons)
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
        let frame = NSPanel.regionFrame(around: rect, color: .systemRed)   // CShot's own, so not recorded
        frame.orderFrontRegardless()
        self.frame = frame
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
        overlays.forEach { $0.close() }
        overlays = []
        ticker?.invalidate()
        ticker = nil
        elapsed = nil
        stream = nil
        isRecording = false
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
