import Foundation

/// What a part of the video shows, when the webcam was recorded separately.
nonisolated enum VideoLayout: String, Codable, CaseIterable, Sendable {
    case overlay, screen, camera, split

    var title: String {
        switch self {
        case .overlay: "Camera Overlay"
        case .screen: "Screen Only"
        case .camera: "Fullscreen Camera"
        case .split: "Split Screen"
        }
    }
}

/// A part of a recording, in seconds of the original. Cut parts are kept in the list so they can be restored.
nonisolated struct Clip: Codable, Equatable, Sendable {
    var start: Double
    var end: Double
    var layout = VideoLayout.overlay
    var isCut = false
    var length: Double { end - start }
}

/// The recording as consecutive parts. "Edited" time is time in the video with the cut parts left out.
nonisolated struct Clips: Codable, Equatable, Sendable {
    private(set) var all: [Clip]

    private static let attribute = "com.cshot.clips.v1"
    private static let shortest = 0.1

    init(duration: Double) { all = [Clip(start: 0, end: duration)] }

    var kept: [Clip] { all.filter { !$0.isCut } }
    var hasCuts: Bool { all.contains(where: \.isCut) }
    var duration: Double { all.last?.end ?? 0 }
    var editedDuration: Double { kept.reduce(0) { $0 + $1.length } }

    /// Kept parts with their start in edited time.
    var timeline: [(start: Double, clip: Clip)] {
        var t = 0.0
        return kept.map { clip in defer { t += clip.length }; return (t, clip) }
    }

    func index(at time: Double) -> Int { all.lastIndex { $0.start <= time } ?? 0 }

    func canSplit(at time: Double) -> Bool {
        let c = all[index(at: time)]
        return !c.isCut && time - c.start >= Self.shortest && c.end - time >= Self.shortest
    }

    /// Splits the part at `time` in two; returns the index of the second half.
    mutating func split(at time: Double) -> Int? {
        guard canSplit(at: time) else { return nil }
        let i = index(at: time), t = (time * 600).rounded() / 600   // a time AVFoundation can hit exactly
        var second = all[i]
        second.start = t
        all[i].end = t
        all.insert(second, at: i + 1)
        return i + 1
    }

    /// The last part left can't be cut.
    func canCut(_ i: Int) -> Bool { all[i].isCut || kept.count > 1 }

    mutating func setCut(_ cut: Bool, _ i: Int) { if !cut || canCut(i) { all[i].isCut = cut } }
    mutating func setLayout(_ layout: VideoLayout, _ i: Int) { all[i].layout = layout }

    /// Edited time for a moment in the original; nil when it's cut.
    func edited(_ time: Double) -> Double? {
        timeline.first { time >= $0.clip.start && time < $0.clip.end }.map { $0.start + time - $0.clip.start }
    }

    /// The same, but a cut moment gives where the video continues after it.
    func nearestEdited(_ time: Double) -> Double {
        edited(time) ?? timeline.first { $0.clip.start >= time }?.start ?? editedDuration
    }

    func original(_ edited: Double) -> Double {
        guard let part = timeline.last(where: { $0.start <= edited }) ?? timeline.first else { return 0 }
        return min(part.clip.start + max(0, edited - part.start), part.clip.end)
    }

    // MARK: Saved with the recording, like PointerTrack

    func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        ExtendedAttribute.write(data, Self.attribute, to: url)
    }

    static func load(from url: URL, duration: Double) -> Clips {
        guard let data = ExtendedAttribute.read(attribute, from: url), let clips = try? JSONDecoder().decode(Clips.self, from: data),
              !clips.kept.isEmpty, clips.all[0].start == 0, abs(clips.duration - duration) < 0.01,
              clips.all.allSatisfy({ $0.length > 0 }), zip(clips.all, clips.all.dropFirst()).allSatisfy({ $0.end == $1.start })
        else { return Clips(duration: duration) }
        return clips
    }
}
