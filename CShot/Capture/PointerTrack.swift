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

    private static let attribute = "com.cshot.pointer.v1"

    /// Little file format: the number of clicks, then time, x, y for every click and move, all as Float32.
    var data: Data {
        let values = [Float(clicks.count)] + (clicks + moves).flatMap { [Float($0.time), Float($0.point.x), Float($0.point.y)] }
        return values.withUnsafeBytes { Data($0) }
    }

    init(clicks: [Sample] = [], moves: [Sample] = []) {
        self.clicks = clicks
        self.moves = moves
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

    func save(to url: URL) { ExtendedAttribute.write(data, Self.attribute, to: url) }

    static func load(from url: URL) -> PointerTrack? { ExtendedAttribute.read(attribute, from: url).flatMap(PointerTrack.init(data:)) }
}

nonisolated enum ExtendedAttribute {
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
