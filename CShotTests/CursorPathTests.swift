import Testing
import CoreGraphics
import Foundation

struct CursorPathTests {
    private func sample(_ t: Double, _ x: Double, _ y: Double) -> PointerTrack.Sample { .init(time: t, point: CGPoint(x: x, y: y)) }

    /// A track whose pointer can be drawn: an arrow, then an I-beam from 5 s.
    private func track(clicks: [PointerTrack.Sample] = [], moves: [PointerTrack.Sample]) -> PointerTrack {
        var t = PointerTrack(clicks: clicks, moves: moves)
        t.looks = [.init(png: Data([1]), size: CGSize(width: 17, height: 23), hotSpot: CGPoint(x: 4, y: 4)),
                   .init(png: Data([2]), size: CGSize(width: 9, height: 18), hotSpot: CGPoint(x: 4, y: 9))]
        t.changes = [.init(time: 0, look: 0), .init(time: 5, look: 1)]
        t.area = CGSize(width: 1440, height: 900)
        t.plainStart = -0.1
        return t
    }

    /// Left to right in a straight line from 1 s to 3 s, with the hand shaking up and down.
    private var shaky: [PointerTrack.Sample] {
        (0...60).map { sample(1 + Double($0) / 30, 0.2 + 0.01 * Double($0), 0.5 + ($0 % 2 == 0 ? 0.01 : -0.01)) }
    }

    @Test func nothingToDrawWithoutLooks() {
        #expect(CursorPath(track: PointerTrack(moves: shaky), style: CursorStyle()) == nil)
        #expect(CursorPath(track: track(moves: []), style: CursorStyle()) == nil)
    }

    @Test func smoothsTheShakeWithoutLagging() throws {
        let path = try #require(CursorPath(track: track(moves: shaky), style: CursorStyle()))
        for t in stride(from: 1.5, to: 2.5, by: 0.05) {
            let p = path.state(at: t).point
            #expect(abs(p.y - 0.5) < 0.002)                          // the shake is gone
            #expect(abs(p.x - (0.2 + 0.3 * (t - 1))) < 0.002)        // and it's where the mouse was, not behind it
        }
    }

    @Test func isExactlyOnTheSpotAtAClick() throws {
        // The click is off the shaky line, between two notes of the position.
        let click = sample(2.01, 0.5, 0.53)
        let path = try #require(CursorPath(track: track(clicks: [click], moves: shaky), style: CursorStyle()))
        let p = path.state(at: 2.01).point
        #expect(abs(p.x - 0.5) < 1e-9 && abs(p.y - 0.53) < 1e-9)
        #expect(path.state(at: 2.01).press < 0.85)                   // pressed
        #expect(path.state(at: 1.9).press == 1 && path.state(at: 2.4).press == 1)
    }

    @Test func restsUntilItMoves() throws {
        // Only noted when it moves: between far-apart notes it stayed put, it didn't drift.
        let path = try #require(CursorPath(track: track(moves: [sample(1, 0.2, 0.2), sample(6, 0.8, 0.8)]), style: CursorStyle()))
        #expect(abs(path.state(at: 0).point.x - 0.2) < 1e-9)
        #expect(abs(path.state(at: 5.5).point.x - 0.2) < 0.001)
        #expect(abs(path.state(at: 6.5).point.x - 0.8) < 0.001)
    }

    @Test func takesOnTheRecordedLook() throws {
        let path = try #require(CursorPath(track: track(moves: shaky), style: CursorStyle()))
        #expect(path.state(at: 0).look == 0 && path.state(at: 4.9).look == 0 && path.state(at: 5.1).look == 1)
    }

    @Test func hidesWhenStillOnlyIfAsked() throws {
        let moves = shaky + [sample(8, 0.5, 0.5)]
        let hiding = try #require(CursorPath(track: track(moves: moves), style: CursorStyle(hidesWhenStill: true)))
        #expect(hiding.state(at: 2).opacity == 1 && hiding.state(at: 4.5).opacity == 1)
        #expect(hiding.state(at: 6).opacity == 0)
        #expect(hiding.state(at: 8).opacity == 1)   // back before it moves, not after
        let always = try #require(CursorPath(track: track(moves: moves), style: CursorStyle()))
        #expect(always.state(at: 6).opacity == 1)
    }

    @Test func looksSurviveTheFileAndOldSettingsDecode() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let t = track(clicks: [sample(2, 0.5, 0.5)], moves: [sample(1, 0.25, 0.75)])
        t.save(to: url)
        #expect(PointerTrack.load(from: url) == t && t.hasLooks)
        // A look that points nowhere is dropped rather than drawn wrong.
        var broken = t
        broken.changes = [.init(time: 0, look: 7)]
        broken.save(to: url)
        #expect(PointerTrack.load(from: url)?.hasLooks == false)
        #expect(try JSONDecoder().decode(CursorStyle.self, from: JSONEncoder().encode(CursorStyle(size: 2, hidesWhenStill: true))) == CursorStyle(size: 2, hidesWhenStill: true))
    }
}
