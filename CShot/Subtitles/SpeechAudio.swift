import AVFoundation

/// A recording's sound (microphone and system audio mixed) as a small mono file, on the recording's own timeline.
nonisolated enum SpeechAudio {
    /// The parts in `silenced` (seconds) are left silent. The caller deletes the file.
    @concurrent
    static func extract(from url: URL, silenced: [ClosedRange<Double>]) async throws -> URL {
        let asset = AVURLAsset(url: url), rate = 16_000.0
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: try await asset.loadTracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CaptureError.writeFailed }

        let out = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        do {
            let file = try AVAudioFile(forWriting: out, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                                                     AVEncoderBitRateKey: 48_000],
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            var written = 0
            func write(_ count: Int, _ fill: (UnsafeMutablePointer<Float>) -> Void) throws {
                guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)) else { return }
                buffer.frameLength = AVAudioFrameCount(count)
                fill(buffer.floatChannelData![0])
                try file.write(from: buffer)
                written += count
            }
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let block = sample.dataBuffer else { continue }
                // The microphone can start after the screen does.
                var gap = Int((sample.presentationTimeStamp.seconds * rate).rounded()) - written
                while gap > 160 {
                    let n = min(gap, Int(rate))
                    try write(n) { $0.update(repeating: 0, count: n) }
                    gap -= n
                }
                let start = written
                try write(sample.numSamples) { samples in
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: sample.numSamples * 4, destination: samples)
                    for i in 0..<sample.numSamples where silenced.contains(where: { $0.contains(Double(start + i) / rate) }) { samples[i] = 0 }
                }
            }
            if let error = reader.error { throw error }
            file.close()
            return out
        } catch {
            try? FileManager.default.removeItem(at: out)
            throw error
        }
    }
}
