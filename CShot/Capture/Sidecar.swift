import AVFoundation

/// Files recorded along with a zoom recording and kept next to it, for the editor.
nonisolated enum Sidecar: String, CaseIterable {
    /// The camera. It starts at the same moment as the recording.
    case webcam
    /// The same screen without the mouse pointer, which the editor draws itself. It starts at `PointerTrack.plainStart`.
    case plain = "no pointer"

    func url(for recording: URL) -> URL {
        recording.deletingLastPathComponent().appending(path: recording.deletingPathExtension().lastPathComponent + " (\(rawValue)).mov")
    }

    /// nil when there's none or it can't be played.
    func asset(for recording: URL) async -> AVURLAsset? {
        let file = url(for: recording)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let asset = AVURLAsset(url: file)
        return (try? await asset.load(.isPlayable)) == true ? asset : nil
    }
}
