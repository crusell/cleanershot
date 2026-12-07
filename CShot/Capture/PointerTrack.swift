import Foundation
import CoreGraphics

/// Where the mouse was and clicked during a recording. Points are 0...1 within the recorded area, origin bottom-left.
/// Kept in an extended attribute of the recording, so it follows the file around; exports and shared copies don't have it.
nonisolated struct PointerTrack: Sendable, Equatable {
    struct Sample: Sendable, Equatable {
        var time: Double   // seconds into the video
        var point: CGPoint
    }

    var clicks: [Sample] = []
    var moves: [Sample] = []
    /// When keys went down and the scroll wheel turned: times only, at most four a second, never which keys.
    var keys: [Double] = []
    var scrolls: [Double] = []
    /// What the pointer looked like, when it was left out of the picture for the editor to draw. Empty when it's in the video.
    var looks: [Look] = []
    var changes: [Change] = []
    /// The recorded area in points, which the looks' sizes are in.
    var area = CGSize.zero
    /// When the pointerless file starts, in seconds into the recording.
    var plainStart: Double?

    /// A picture the pointer had: arrow, I-beam, hand…
    struct Look: Codable, Sendable, Equatable {
        var png: Data
        var size: CGSize       // in points
        var hotSpot: CGPoint   // the spot that sits on the mouse position, from the picture's top-left
    }

    struct Change: Codable, Sendable, Equatable {
        var time: Double
        var look: Int
    }

    /// The pointer can be drawn from this.
    var hasLooks: Bool { !looks.isEmpty && !changes.isEmpty && area.width > 0 && area.height > 0 }

    private static let attribute = "com.cshot.pointer.v1"
    /// What came after 0.6, as JSON in an attribute of its own, so recordings from before and after both open.
    private static let moreAttribute = "com.cshot.activity.v1"

    private struct More: Codable {
        var keys: [Double]?
        var scrolls: [Double]?
        var looks: [Look]?
        var changes: [Change]?
        var area: CGSize?
        var plainStart: Double?
    }

    /// Little file format: the number of clicks, then time, x, y for every click and move, all as Float32.
    var data: Data {
        let values = [Float(clicks.count)] + (clicks + moves).flatMap { [Float($0.time), Float($0.point.x), Float($0.point.y)] }
        return values.withUnsafeBytes { Data($0) }
    }

    init(clicks: [Sample] = [], moves: [Sample] = [], keys: [Double] = [], scrolls: [Double] = []) {
        self.clicks = clicks
        self.moves = moves
        self.keys = keys
        self.scrolls = scrolls
    }

    init?(data: Data) {
        guard data.count % 4 == 0, data.count / 4 % 3 == 1 else { return nil }
        let values = data.withUnsafeBytes { raw in (0..<data.count / 4).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } }
        let samples = stride(from: 1, to: values.count, by: 3).map {
            Sample(time: Double(values[$0]), point: CGPoint(x: Double(values[$0 + 1]), y: Double(values[$0 + 2])))
        }
        guard values.allSatisfy(\.isFinite), values[0] >= 0, values[0] <= Float(samples.count) else { return nil }
        clicks = Array(samples.prefix(Int(values[0])))
        moves = Array(samples.dropFirst(Int(values[0])))
    }

    func save(to url: URL) {
        ExtendedAttribute.write(data, Self.attribute, to: url)
        ExtendedAttribute.save(More(keys: keys, scrolls: scrolls, looks: looks, changes: changes, area: area, plainStart: plainStart), Self.moreAttribute, to: url)
    }

    static func load(from url: URL) -> PointerTrack? {
        guard var track = ExtendedAttribute.read(attribute, from: url).flatMap(PointerTrack.init(data:)) else { return nil }
        if let more = ExtendedAttribute.load(More.self, moreAttribute, from: url) {
            track.keys = (more.keys ?? []).filter(\.isFinite)
            track.scrolls = (more.scrolls ?? []).filter(\.isFinite)
            let looks = more.looks ?? [], changes = (more.changes ?? []).filter { $0.time.isFinite && looks.indices.contains($0.look) }
            if let area = more.area, let start = more.plainStart, start.isFinite, !changes.isEmpty,
               looks.allSatisfy({ $0.size.width > 0 && $0.size.height > 0 }) {
                (track.looks, track.changes, track.area, track.plainStart) = (looks, changes, area, start)
            }
        }
        return track
    }
}

nonisolated enum ExtendedAttribute {
    /// As JSON; nil removes it.
    static func save(_ value: (some Encodable)?, _ name: String, to url: URL) {
        guard let value, let data = try? JSONEncoder().encode(value) else { removexattr(url.path, name, 0); return }
        write(data, name, to: url)
    }

    static func load<T: Decodable>(_ type: T.Type, _ name: String, from url: URL) -> T? {
        read(name, from: url).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func write(_ data: Data, _ name: String, to url: URL) {
        _ = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, $0.count, 0, 0) }
    }

    static func read(_ name: String, from url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        guard data.withUnsafeMutableBytes({ getxattr(url.path, name, $0.baseAddress, size, 0, 0) }) == size else { return nil }
        return data
    }
}
