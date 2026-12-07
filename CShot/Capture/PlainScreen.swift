import AVFoundation
@preconcurrency import ScreenCaptureKit

/// A second recording of the same area without the mouse pointer, next to a zoom recording. The editor draws a smooth,
/// sharp pointer of its own on this one; the recording itself keeps its pointer for everything else (copy, share, Finder).
final class PlainScreen: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private let url: URL
    private var stream: SCStream?
    private var finished: CheckedContinuation<Void, Never>?
    private var failed = false
    /// System uptime at its first frame; nil until then.
    private(set) var start: TimeInterval?

    /// `configuration` is this recording's own: it's changed to leave out the pointer and all sound.
    init(recording: URL, filter: SCContentFilter, configuration: SCStreamConfiguration) async throws {
        url = Sidecar.plain.url(for: recording)
        super.init()
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.captureMicrophone = false
        let output = SCRecordingOutputConfiguration()
        output.outputURL = url
        output.outputFileType = .mov
        output.videoCodecType = .hevc
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: self))
        try await stream.startCapture()
        self.stream = stream
    }

    /// Completes the file and says when it started, or nil (and no file) if something went wrong.
    func finish() async -> TimeInterval? {
        if let stream, !failed {
            await withCheckedContinuation { done in
                finished = done
                Task {
                    do { try await stream.stopCapture() } catch { self.ended(failed: true) }
                    // The real recording waits for this one, so not forever.
                    try? await Task.sleep(for: .seconds(10))
                    if self.finished != nil { self.ended(failed: true) }
                }
            }
        }
        stream = nil
        guard !failed, let start else { cancel(); return nil }
        return start
    }

    /// Stops and throws the file away.
    func cancel() {
        let stream = stream
        self.stream = nil
        failed = true
        Task {
            try? await stream?.stopCapture()
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func ended(failed: Bool) {
        if failed { self.failed = true }
        finished?.resume()
        finished = nil
    }

    // MARK: Delegates (called off the main thread)

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let now = ProcessInfo.processInfo.systemUptime
        Task { @MainActor in self.start = now }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.ended(failed: false) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.ended(failed: true) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.ended(failed: true) }
    }
}
