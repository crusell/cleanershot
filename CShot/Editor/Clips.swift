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
    func edited(_ time: Double) -> Double? { Self.edited(time, timeline) }

    private static func edited(_ time: Double, _ timeline: [(start: Double, clip: Clip)]) -> Double? {
        timeline.first { time >= $0.clip.start && time < $0.clip.end }.map { $0.start + time - $0.clip.start }
    }

    /// The same, but a cut moment gives where the video continues after it.
    func nearestEdited(_ time: Double) -> Double {
        edited(time) ?? timeline.first { $0.clip.start >= time }?.start ?? editedDuration
    }

    /// `track` in edited time: what happened in cut parts doesn't count.
    func edited(_ track: PointerTrack) -> PointerTrack {
        let timeline = timeline   // once, not for each of many thousand samples
        func edited(_ time: Double) -> Double? { Self.edited(time, timeline) }
        func sample(_ s: PointerTrack.Sample) -> PointerTrack.Sample? { edited(s.time).map { .init(time: $0, point: s.point) } }
        var result = track
        result.clicks = track.clicks.compactMap(sample)
        result.moves = track.moves.compactMap(sample)
        result.keys = track.keys.compactMap(edited)
        result.scrolls = track.scrolls.compactMap(edited)
        result.changes = track.changes.map { .init(time: nearestEdited($0.time), look: $0.look) }   // a look taken on in a cut part stays
        return result
    }

    /// Hand-made zooms (original time) in edited time: shorter where they span a cut, gone when it's all cut.
    func edited(_ zooms: [Zoom]) -> [Zoom] {
        zooms.compactMap { zoom in
            var z = zoom
            z.start = nearestEdited(zoom.start)
            z.end = nearestEdited(zoom.end)
            return z.end - z.start >= Zooms.shortest - 0.001 ? z : nil
        }
    }

    /// Automatic zooms (edited time) in the original's time, to show on the timeline.
    func original(_ zooms: [Zoom]) -> [Zoom] {
        zooms.map { zoom in
            var z = zoom
            z.start = original(zoom.start)
            // An end right where a cut begins belongs before the cut, not after it.
            z.end = max(z.start, original(zoom.end - 0.0001))
            return z
        }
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
