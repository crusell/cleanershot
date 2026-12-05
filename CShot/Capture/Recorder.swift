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
    /// Seconds since the recording started; nil while idle.
    private(set) var elapsed: Duration?
    var isRecording: Bool { elapsed != nil }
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
        if microphone, !(await AVCaptureDevice.requestAccess(for: .audio)) { throw CaptureError.microphoneDenied }
        // Overlays were just created and may not be composited yet; list all windows so they're found.
        let (filter, config) = try await Capture.setup(rect, on: screen, including: Set(overlays.map(\.windowID)),
                                                       hidingDesktopIcons: hidingDesktopIcons, onScreenOnly: overlays.isEmpty)
        let scale = screen.backingScaleFactor
        config.width = Geometry.evenPixels(rect.width, scale: scale)    // HEVC needs even sizes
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
        let frame = NSPanel.regionFrame(around: rect, color: .systemRed)   // CleanerShot's own, so not recorded
        frame.orderFrontRegardless()
        self.frame = frame
        let began = Date.now
        elapsed = .zero
        ticker = .onMain(every: 1) { [weak self] in self?.elapsed = .seconds(Int(Date.now.timeIntervalSince(began))) }
    }

    func stop() async {
        guard let stream else { return }
        do {
            try await stream.stopCapture()   // file is finalized -> recordingOutputDidFinishRecording
        } catch {
            cleanUp()
            onError?(error)
        }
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
