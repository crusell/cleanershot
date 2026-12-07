import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit

/// A window shown during a recording (webcam, click rings).
protocol RecordingOverlay: AnyObject {
    /// The window to capture along with the screen; nil keeps it out of the video.
    var windowID: CGWindowID? { get }
    /// The video's first frame was taken at this system uptime.
    func videoStarted(at uptime: TimeInterval, url: URL)
    /// Completes anything recorded separately.
    func finish() async
    func close()
}

extension RecordingOverlay {
    func videoStarted(at uptime: TimeInterval, url: URL) {}
    func finish() async {}
}

/// Screen recording to HEVC .mov via SCRecordingOutput.
@Observable
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    /// Seconds since the recording started; nil while idle.
    private(set) var elapsed: Duration?
    var isRecording: Bool { elapsed != nil }
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored var onFinish: ((URL, _ zoom: Bool) -> Void)?
    @ObservationIgnored var onError: ((Error) -> Void)?

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var frame: NSPanel?
    @ObservationIgnored private var overlays: [RecordingOverlay] = []
    @ObservationIgnored private var pointer: PointerRecorder?
    @ObservationIgnored private var plain: PlainScreen?

    /// Starts recording `rect`. The recorder owns `overlays` from here on and closes them when the recording ends.
    func start(rect: CGRect, on screen: NSScreen, systemAudio: Bool, microphone: Bool, hidingDesktopIcons: Bool,
               zoom: Bool, overlays: [RecordingOverlay] = []) async throws {
        self.overlays = overlays
        do {
            try await begin(rect: rect, screen: screen, systemAudio: systemAudio, microphone: microphone,
                            hidingDesktopIcons: hidingDesktopIcons, zoom: zoom)
        } catch {
            cleanUp()
            throw error
        }
    }

    private func begin(rect: CGRect, screen: NSScreen, systemAudio: Bool, microphone: Bool, hidingDesktopIcons: Bool,
                       zoom: Bool) async throws {
        if microphone, !(await AVCaptureDevice.requestAccess(for: .audio)) { throw CaptureError.microphoneDenied }
        // Overlays were just created and may not be composited yet; list all windows so they're found.
        let (filter, config) = try await Capture.setup(rect, on: screen, including: Set(overlays.compactMap(\.windowID)),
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

        self.url = url
        if zoom {
            pointer = PointerRecorder(rect: rect)
            // Started first, so it covers the whole recording. Without it the recording still works: the editor then
            // keeps the pointer that's in the picture.
            let plainConfig = Capture.configuration(rect, on: screen)
            plainConfig.width = config.width
            plainConfig.height = config.height
            plainConfig.minimumFrameInterval = config.minimumFrameInterval
            plain = try? await PlainScreen(recording: url, filter: filter, configuration: plainConfig)
        }
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: outConfig, delegate: self))
        try await stream.startCapture()

        self.stream = stream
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
        _ = pointer?.stop()
        pointer = nil
        plain?.cancel()   // does nothing once it's finished
        plain = nil
        overlays.forEach { $0.close() }
        overlays = []
        ticker?.invalidate()
        ticker = nil
        elapsed = nil
        stream = nil
    }

    // MARK: Delegates (called off the main thread)

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let now = ProcessInfo.processInfo.systemUptime
        Task { @MainActor in
            self.pointer?.videoStart = now
            if let url = self.url { self.overlays.forEach { $0.videoStarted(at: now, url: url) } }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            let url = self.url, zoom = self.pointer != nil, videoStart = self.pointer?.videoStart
            self.stream = nil   // already stopped: ignore another Stop while the webcam file completes
            var track = self.pointer?.stop()
            let plain = self.plain
            self.plain = nil
            if let start = await plain?.finish(), let videoStart, track?.looks.isEmpty == false {
                track?.plainStart = start - videoStart
            } else {
                plain?.cancel()     // no use without pointer pictures
                track?.looks = []   // the pointer is in the picture: nothing to draw
            }
            if let url { track?.save(to: url) }
            for overlay in self.overlays { await overlay.finish() }
            self.cleanUp()
            if let url { self.onFinish?(url, zoom) }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.cleanUp(); self.onError?(error) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.cleanUp(); self.onError?(error) }
    }
}
