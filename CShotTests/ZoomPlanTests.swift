import Testing
import CoreGraphics
import Foundation

struct ZoomPlanTests {
    private func sample(_ t: Double, _ x: Double, _ y: Double) -> PointerTrack.Sample { .init(time: t, point: CGPoint(x: x, y: y)) }
    private func every(_ step: Double, _ from: Double, _ to: Double) -> [Double] { Array(stride(from: from, to: to, by: step)) }
    /// The mouse going from one place to another, 30 times a second.
    private func glide(_ from: Double, _ to: Double, _ a: (Double, Double), _ b: (Double, Double)) -> [PointerTrack.Sample] {
        let n = Int((to - from) * 30)
        return (0...n).map { let k = Double($0) / Double(n); return sample(from + (to - from) * k, a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k) }
    }
    private func zooms(_ track: PointerTrack, _ duration: Double = 20, _ style: ZoomStyle = ZoomStyle()) -> [Zoom] {
        ZoomPlan.automatic(track: track, duration: duration, style: style)
    }

    // MARK: Deciding

    @Test func noClicksNoZoom() {
        let plan = ZoomPlan(track: PointerTrack(moves: [sample(1, 0.1, 0.1)], keys: every(0.25, 2, 8)), duration: 10, style: ZoomStyle())
        #expect(plan.zooms.isEmpty)
        #expect(plan.camera(at: 5) == ZoomPlan.Camera())
    }

    @Test func zoomsInAroundClickAndBackOutWhenQuiet() {
        let plan = ZoomPlan(track: PointerTrack(clicks: [sample(5, 0.4, 0.6)]), duration: 20, style: ZoomStyle())
        #expect(plan.zooms.count == 1 && plan.zooms[0].end == 7)
        #expect(plan.camera(at: 4).scale == 1)
        #expect(plan.camera(at: 5).scale > 1.8)
        #expect(plan.camera(at: 6.5).scale > 1.95)
        #expect(abs(plan.camera(at: 6.5).center.x - 0.4) < 0.01)
        #expect(plan.camera(at: 8.5).scale < 1.01)
    }

    @Test func staysWhileTypingScrollingOrMovingThere() {
        let click = [sample(2, 0.4, 0.6)]
        #expect(zooms(PointerTrack(clicks: click, keys: every(0.25, 3, 9)))[0].end == 10.75)
        #expect(zooms(PointerTrack(clicks: click, scrolls: every(0.25, 3, 9)))[0].end == 10.75)
        #expect(abs(zooms(PointerTrack(clicks: click, moves: glide(2, 9, (0.4, 0.6), (0.5, 0.5))))[0].end - 11) < 0.05)
        // Typing counts with the mouse parked far away; scrolling over there doesn't.
        let parked = glide(2.2, 2.6, (0.4, 0.6), (0.95, 0.05))
        #expect(zooms(PointerTrack(clicks: click, moves: parked, keys: every(0.25, 2.5, 9)))[0].end == 10.75)
        #expect(zooms(PointerTrack(clicks: click, moves: parked, scrolls: every(0.25, 3, 9))).isEmpty)
    }

    // MARK: Typing

    @Test func holdsWhileTypingHoweverLong() {
        // Two minutes of typing, the mouse resting where it clicked: out only two seconds after the last key.
        let track = PointerTrack(clicks: [sample(2, 0.4, 0.6)], keys: every(0.3, 2.5, 120))
        let plan = ZoomPlan(track: track, duration: 130, style: ZoomStyle())
        #expect(plan.zooms.count == 1 && abs(plan.zooms[0].end - (track.keys.last! + 2)) < 0.001)
        for t in stride(from: 3.0, to: 121, by: 0.5) { #expect(plan.camera(at: t).scale > 1.99) }
        #expect(plan.camera(at: 124).scale < 1.01)
    }

    @Test func holdsThroughPausesForThought() {
        // Words and sentences with 3 to 7 seconds between them.
        let keys = every(0.25, 3, 5) + every(0.25, 8, 9) + every(0.25, 16, 18) + every(0.25, 23, 24)
        let plan = ZoomPlan(track: PointerTrack(clicks: [sample(2, 0.4, 0.6)], keys: keys), duration: 40, style: ZoomStyle())
        #expect(plan.zooms.count == 1 && plan.zooms[0].end == 25.75)
        for t in stride(from: 3.0, to: 25.5, by: 0.25) { #expect(plan.camera(at: t).scale > 1.99) }
    }

    @Test func clickThenAPauseBeforeTypingStaysIn() {
        // Click in a field, think for four seconds, type: no zooming out and straight back in.
        let plan = ZoomPlan(track: PointerTrack(clicks: [sample(2, 0.4, 0.6)], keys: every(0.25, 6, 10)), duration: 20, style: ZoomStyle())
        #expect(plan.zooms.count == 1 && plan.zooms[0].end == 11.75)
        for t in stride(from: 2.5, to: 11.5, by: 0.25) { #expect(plan.camera(at: t).scale > 1.99) }
    }

    @Test func tabbingToTheNextFieldWithoutAClickStaysIn() {
        // Only when keys went down is known, not which: Tab and the typing after it are just more keys.
        let keys = every(0.25, 2.5, 6) + [6.5] + every(0.25, 7.5, 12) + [12.5] + every(0.25, 14, 18)
        let moved = glide(2.1, 2.4, (0.4, 0.6), (0.9, 0.1))   // the mouse out of the way
        let z = zooms(PointerTrack(clicks: [sample(2, 0.4, 0.6)], moves: moved, keys: keys), 30)
        #expect(z.count == 1 && z[0].end == 19.75)
    }

    @Test func oneKeyAfterAPauseIsNotTyping() {
        #expect(zooms(PointerTrack(clicks: [sample(2, 0.4, 0.6)], keys: [6]))[0].end == 4)       // a shortcut, long after
        #expect(zooms(PointerTrack(clicks: [sample(2, 0.4, 0.6)], keys: [3]))[0].end == 5)       // right after the click it counts
        #expect(zooms(PointerTrack(clicks: [sample(2, 0.4, 0.6)], keys: every(0.25, 12, 15)))[0].end == 4)   // too long after
    }

    @Test func typingEndsAtTheNextClick() {
        let z = zooms(PointerTrack(clicks: [sample(2, 0.2, 0.8), sample(12, 0.8, 0.2)], keys: every(0.25, 3, 6) + every(0.25, 12.5, 15)), 30)
        #expect(z.count == 2 && z[0].end == 7.75 && z[1].end == 16.75)
    }

    @Test func recordingsWithoutTypingTimesGoByClicksAndMouse() {
        // Made before 0.8: nothing is known about typing, so it leaves two seconds after the click, as it always did.
        #expect(zooms(PointerTrack(clicks: [sample(2, 0.4, 0.6)]))[0].end == 4)
    }

    @Test func leavesSoonWhenTheMouseGoesElsewhere() {
        let away = zooms(PointerTrack(clicks: [sample(2, 0.4, 0.6)], moves: glide(3.5, 3.9, (0.4, 0.6), (0.95, 0.05))))
        #expect(away.count == 1 && away[0].end > 3.9 && away[0].end < 4.4)
        // Off the recorded screen counts as elsewhere.
        let off = zooms(PointerTrack(clicks: [sample(2, 0.5, 0.9)], moves: glide(3.5, 3.7, (0.5, 0.9), (0.5, 1.1))))
        #expect(off.count == 1 && off[0].end < 4.2)
    }

    @Test func aStrayClickIsSkipped() {
        #expect(zooms(PointerTrack(clicks: [sample(5, 0.5, 0.5)], moves: glide(5.1, 5.4, (0.5, 0.5), (0.95, 0.1)))).isEmpty)
    }

    @Test func nearbyClicksShareAViewAndLastClickIsIgnored() {
        let clicks = [sample(2, 0.5, 0.5), sample(5, 0.55, 0.5), sample(15, 0.5, 0.5), sample(19.5, 0.5, 0.5)]
        let z = zooms(PointerTrack(clicks: clicks))
        #expect(z.count == 2 && z[0].end == 7 && z[1].end == 17)
    }

    @Test func spreadOutClicksZoomInLess() {
        let z = zooms(PointerTrack(clicks: [sample(2, 0.3, 0.5), sample(3, 0.6, 0.5), sample(4, 0.45, 0.6)]))
        #expect(z.count == 1 && abs(z[0].amount - 1 / 0.55) < 0.001)
        let plan = ZoomPlan(track: PointerTrack(clicks: [sample(2, 0.3, 0.5), sample(3, 0.6, 0.5)]), duration: 20, style: ZoomStyle())
        #expect(abs(plan.camera(at: 4).center.x - 0.45) < 0.01)   // the middle of them
    }

    @Test func glidesBetweenSpotsInsteadOfBouncing() {
        let z = zooms(PointerTrack(clicks: [sample(2, 0.2, 0.7), sample(6, 0.8, 0.3)], moves: glide(4.6, 5.2, (0.2, 0.7), (0.8, 0.3))))
        #expect(z.count == 2 && z[0].end == z[1].start)
        #expect(z[1].start < 5.4)   // sets off with the mouse, not just before the click
        let plan = ZoomPlan(zooms: z, track: PointerTrack(clicks: [sample(2, 0.2, 0.7), sample(6, 0.8, 0.3)]), duration: 20, style: ZoomStyle())
        for i in 240...420 { #expect(plan.camera(at: Double(i) / 60).scale > 1.99) }
        // With time to spare it zooms out in between.
        let apart = zooms(PointerTrack(clicks: [sample(2, 0.2, 0.7), sample(9, 0.8, 0.3)]))
        #expect(apart.count == 2 && apart[1].start - apart[0].end > 2)
    }

    @Test func rapidClicksAllOverStayZoomedOut() {
        let spots = [(0.1, 0.9), (0.8, 0.2), (0.2, 0.2), (0.9, 0.8), (0.5, 0.5), (0.15, 0.6), (0.7, 0.4)]
        let z = zooms(PointerTrack(clicks: spots.enumerated().map { sample(2 + Double($0) * 0.6, $1.0, $1.1) }))
        #expect(z.count == 1 && z[0].start > 5)   // only the last one, where the user stopped
    }

    @Test func aQuickDetourIsPassedBy() {
        let z = zooms(PointerTrack(clicks: [sample(2, 0.2, 0.7), sample(5, 0.8, 0.2), sample(5.8, 0.2, 0.7)]))
        #expect(z.count == 2 && z[0].end == z[1].start && z[1].end == 7.8)   // stays on the first spot throughout
    }

    @Test func endsZoomedOut() {
        for speed in ZoomStyle.Speed.allCases {
            let track = PointerTrack(clicks: [sample(7, 0.3, 0.3)], keys: every(0.25, 7, 10))
            let plan = ZoomPlan(track: track, duration: 10, style: ZoomStyle(speed: speed))
            #expect(plan.zooms.count == 1 && plan.camera(at: 8).scale > 1.9)
            #expect(plan.camera(at: 10).scale < 1.03)
        }
        #expect(zooms(PointerTrack(clicks: [sample(8.3, 0.3, 0.3)]), 10).isEmpty)   // too late to show
    }

    @Test func amountOfOneNeverZooms() {
        #expect(zooms(PointerTrack(clicks: [sample(5, 0.4, 0.6)]), 20, ZoomStyle(amount: 1)).isEmpty)
    }

    // MARK: Moving

    @Test func viewStaysInsideAndMovesSmoothly() {
        let corners = [sample(1, 0, 0), sample(3, 1, 1), sample(5, 0, 1), sample(12, 1, 0), sample(17, 0, 0)]
        let track = PointerTrack(clicks: corners, moves: corners)
        let frame = CGRect(x: 0.05, y: 0.08, width: 0.9, height: 0.84)
        let automatic = ZoomPlan(zooms: ZoomPlan.automatic(track: track, duration: 25, style: ZoomStyle(amount: 2.5)), track: track,
                                 duration: 25, style: ZoomStyle(amount: 2.5), frame: frame)
        // Hand-made: back to back, different amounts, fixed and following.
        let manual = ZoomPlan(zooms: [Zoom(start: 1, end: 3, amount: 3, focus: CGPoint(x: 1, y: 1)), Zoom(start: 3, end: 6, amount: 1.5),
                                      Zoom(start: 6.2, end: 9, amount: 2.5, focus: CGPoint(x: 0, y: 0.5))],
                              track: track, duration: 25, style: ZoomStyle(speed: .fast))
        for plan in [automatic, manual] {
            #expect(!plan.zooms.isEmpty)
            var last = plan.camera(at: 0)
            for i in 0...1500 {
                let c = plan.camera(at: Double(i) / 60), half = 0.5 / c.scale
                #expect(c.center.x >= half - 1e-9 && c.center.x <= 1 - half + 1e-9)
                #expect(c.center.y >= half - 1e-9 && c.center.y <= 1 - half + 1e-9)
                #expect(abs(c.center.x - last.center.x) < 0.04 && abs(log(c.scale / last.scale)) < 0.1)
                last = c
            }
            #expect(last.scale < 1.001)
        }
    }

    @Test func followsTheMouseWhileZoomedInButNotFarAway() {
        let click = [sample(2, 0.3, 0.5)]
        let near = PointerTrack(clicks: click, moves: [sample(2, 0.3, 0.5), sample(2.5, 0.6, 0.5)])
        #expect(ZoomPlan(track: near, duration: 10, style: ZoomStyle()).camera(at: 3.9).center.x > 0.4)
        let far = PointerTrack(clicks: click, moves: [sample(2, 0.3, 0.5), sample(2.5, 0.9, 0.5)], keys: every(0.25, 2, 6))
        #expect(abs(ZoomPlan(track: far, duration: 10, style: ZoomStyle()).camera(at: 3.9).center.x - 0.3) < 0.01)
    }

    @Test func withoutFollowingOnlyClicksMoveTheView() {
        let track = PointerTrack(clicks: [sample(2, 0.3, 0.5)], moves: [sample(2, 0.3, 0.5), sample(2.5, 0.6, 0.5)])
        #expect(abs(ZoomPlan(track: track, duration: 10, style: ZoomStyle(followsMouse: false)).camera(at: 3.9).center.x - 0.3) < 0.01)
    }

    @Test func fixedFocusAndPictureFrame() {
        let track = PointerTrack(clicks: [sample(2, 0.3, 0.5)], moves: [sample(2, 0.3, 0.5), sample(2.5, 0.6, 0.5)])
        let fixed = ZoomPlan(zooms: [Zoom(start: 1, end: 5, amount: 2, focus: CGPoint(x: 0.7, y: 0.4))], track: track, duration: 10, style: ZoomStyle())
        #expect(abs(fixed.camera(at: 4).center.x - 0.7) < 0.01 && abs(fixed.camera(at: 4).center.y - 0.4) < 0.01)
        // The screen takes the middle 80% of the picture: 0.3 of the screen is 0.34 of the picture.
        let padded = ZoomPlan(zooms: [Zoom(start: 1, end: 5, amount: 2)], track: PointerTrack(clicks: track.clicks), duration: 10, style: ZoomStyle(),
                              frame: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        #expect(abs(padded.camera(at: 4).center.x - 0.34) < 0.01)
    }

    @Test func fasterSpeedZoomsInSooner() {
        func scale(_ speed: ZoomStyle.Speed, after t: Double) -> CGFloat {
            let plan = ZoomPlan(track: PointerTrack(clicks: [sample(5, 0.5, 0.5)]), duration: 20, style: ZoomStyle(speed: speed))
            return plan.camera(at: plan.zooms[0].start + t).scale
        }
        #expect(scale(.fast, after: 0.3) > scale(.normal, after: 0.3))
        #expect(scale(.normal, after: 0.3) > scale(.slow, after: 0.3))
        for speed in ZoomStyle.Speed.allCases { #expect(scale(speed, after: 1.2) > 1.98 || speed == .slow) }
    }

    // MARK: Saved with the file

    @Test func trackSurvivesTheFileAndRejectsJunk() throws {
        let track = PointerTrack(clicks: [sample(1.5, 0.25, 0.5)], moves: (0..<20_000).map { sample(Double($0), 0.5, 0.75) },
                                 keys: [1, 1.25, 7.5], scrolls: [3])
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

    @Test func recordingsFromBeforeTypingWasNotedStillOpen() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let old = PointerTrack(clicks: [sample(1.5, 0.25, 0.5)], moves: [sample(1, 0.5, 0.75)])
        ExtendedAttribute.write(old.data, "com.cshot.pointer.v1", to: url)   // all that 0.6 wrote
        #expect(PointerTrack.load(from: url) == old)
        // Junk in the newer attribute doesn't cost the clicks.
        ExtendedAttribute.write(Data("nope".utf8), "com.cshot.activity.v1", to: url)
        #expect(PointerTrack.load(from: url) == old)
    }

    @Test func cutPartsDoNotCount() {
        var clips = Clips(duration: 10)
        _ = clips.split(at: 4); _ = clips.split(at: 6); clips.setCut(true, 1)
        let track = PointerTrack(clicks: [sample(3, 0.1, 0.1), sample(5, 0.2, 0.2), sample(7, 0.3, 0.3)], keys: [4.5, 6.5], scrolls: [5.5, 9])
        let edited = clips.edited(track)
        #expect(edited.clicks.map(\.time) == [3, 5] && edited.keys == [4.5] && edited.scrolls == [7])
    }
}
