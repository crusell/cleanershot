import Testing
import CoreGraphics
import Foundation

struct ZoomPlanTests {
    private func sample(_ t: Double, _ x: Double, _ y: Double) -> PointerTrack.Sample { .init(time: t, point: CGPoint(x: x, y: y)) }

    @Test func noClicksNoZoom() {
        let plan = ZoomPlan(track: PointerTrack(moves: [sample(1, 0.1, 0.1)]), duration: 10, style: ZoomStyle())
        #expect(plan.camera(at: 5) == ZoomPlan.Camera())
    }

    @Test func zoomsInAroundClickAndBackOut() {
        let plan = ZoomPlan(track: PointerTrack(clicks: [sample(5, 0.4, 0.6)]), duration: 20, style: ZoomStyle())
        #expect(plan.camera(at: 4).scale == 1)
        #expect(plan.camera(at: 6.5).scale > 1.95)
        #expect(abs(plan.camera(at: 6.5).center.x - 0.4) < 0.01)
        #expect(plan.camera(at: 12).scale < 1.01)
    }

    @Test func nearbyClicksShareAZoomAndLastClickIsIgnored() {
        let clicks = [sample(2, 0.5, 0.5), sample(5, 0.5, 0.5), sample(15, 0.5, 0.5), sample(19.5, 0.5, 0.5)]
        #expect(ZoomPlan(track: PointerTrack(clicks: clicks), duration: 20, style: ZoomStyle()).segments.count == 2)
    }

    @Test func viewStaysInsideAndMovesSmoothly() {
        let corners = [sample(1, 0, 0), sample(3, 1, 1), sample(5, 0, 1), sample(12, 1, 0), sample(17, 0, 0)]
        let plan = ZoomPlan(track: PointerTrack(clicks: corners, moves: corners), duration: 25, style: ZoomStyle(amount: 2.5))
        var last = plan.camera(at: 0)
        for i in 0...1500 {
            let c = plan.camera(at: Double(i) / 60), half = 0.5 / c.scale
            #expect(c.center.x >= half - 1e-9 && c.center.x <= 1 - half + 1e-9)
            #expect(c.center.y >= half - 1e-9 && c.center.y <= 1 - half + 1e-9)
            #expect(abs(c.center.x - last.center.x) < 0.04 && abs(c.scale - last.scale) < 0.09)
            last = c
        }
    }

    @Test func followsTheMouseWhileZoomedIn() {
        let track = PointerTrack(clicks: [sample(2, 0.3, 0.5)], moves: [sample(2, 0.3, 0.5), sample(2.5, 0.7, 0.5)])
        #expect(ZoomPlan(track: track, duration: 10, style: ZoomStyle()).camera(at: 3.9).center.x > 0.5)
    }

    @Test func fasterSpeedZoomsInSooner() {
        func scale(_ speed: ZoomStyle.Speed, after t: Double) -> CGFloat {
            let plan = ZoomPlan(track: PointerTrack(clicks: [sample(5, 0.5, 0.5)]), duration: 20, style: ZoomStyle(speed: speed))
            return plan.camera(at: plan.segments[0].lowerBound + t).scale
        }
        #expect(scale(.fast, after: 0.3) > scale(.normal, after: 0.3))
        #expect(scale(.normal, after: 0.3) > scale(.slow, after: 0.3))
        for speed in ZoomStyle.Speed.allCases { #expect(scale(speed, after: 1.2) > 1.98 || speed == .slow) }
    }

    @Test func withoutFollowingOnlyClicksMoveTheView() {
        let track = PointerTrack(clicks: [sample(2, 0.3, 0.5)], moves: [sample(2, 0.3, 0.5), sample(2.5, 0.7, 0.5)])
        #expect(abs(ZoomPlan(track: track, duration: 10, style: ZoomStyle(followsMouse: false)).camera(at: 3.9).center.x - 0.3) < 0.01)
    }

    @Test func trackSurvivesTheFileAndRejectsJunk() throws {
        let track = PointerTrack(clicks: [sample(1.5, 0.25, 0.5)], moves: (0..<20_000).map { sample(Double($0), 0.5, 0.75) })
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(PointerTrack.load(from: url) == nil)
        track.save(to: url)
        #expect(PointerTrack.load(from: url) == track)
        #expect(PointerTrack(data: Data([1, 2, 3])) == nil)
        #expect(PointerTrack(data: [Float(5)].withUnsafeBytes { Data($0) }) == nil)
        #expect(PointerTrack(data: [Float(0), .nan, 0, 0].withUnsafeBytes { Data($0) }) == nil)
    }
}
