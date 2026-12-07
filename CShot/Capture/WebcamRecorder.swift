import AVFoundation

/// Writes the webcam to its own file next to a zoom recording, so the editor can keep it in place while the screen zooms.
/// The file starts at the same moment as the screen recording. State is only touched on `queue`.
nonisolated final class WebcamRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "cshot.webcam")
    private var clock: CMClock?
    private var start: CMTime?
    private var url: URL?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?

    static func url(for recording: URL) -> URL {
        recording.deletingLastPathComponent().appending(path: recording.deletingPathExtension().lastPathComponent + " (webcam).mov")
    }

    override init() {
        super.init()
        output.setSampleBufferDelegate(self, queue: queue)
    }

    /// `uptime`: when the screen recording's first frame was taken.
    func begin(at uptime: TimeInterval, recording: URL, clock: CMClock?) {
        queue.async { [self] in
            self.clock = clock
            start = CMTime(seconds: uptime, preferredTimescale: 1_000_000_000)
            url = Self.url(for: recording)
        }
    }

    func finish() async {
        let writer = queue.sync { () -> AVAssetWriter? in
            start = nil
            input?.markAsFinished()
            defer { self.writer = nil; input = nil }
            return self.writer
        }
        await writer?.finishWriting()
    }

    /// Throws away an unfinished file; does nothing after `finish`.
    func cancel() {
        queue.async { [self] in
            start = nil
            writer?.cancelWriting()
            writer = nil
            input = nil
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let start, let url else { return }
        // Camera time -> the Mac's clock, which the screen recording is timed by.
        let time = clock.map { CMSyncConvertTime(sample.presentationTimeStamp, from: $0, to: CMClockGetHostTimeClock()) } ?? sample.presentationTimeStamp
        guard time >= start else { return }
        if writer == nil {
            guard let size = sample.formatDescription?.dimensions, let w = try? AVAssetWriter(url: url, fileType: .mov) else { return }
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            ])
            i.expectsMediaDataInRealTime = true
            w.add(i)
            guard w.startWriting() else { self.start = nil; return }
            w.startSession(atSourceTime: start)
            writer = w
            input = i
        }
        guard let input, input.isReadyForMoreMediaData else { return }
        if let retimed = try? CMSampleBuffer(copying: sample, withNewTiming: [CMSampleTimingInfo(duration: sample.duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)]) {
            input.append(retimed)
        }
    }
}
