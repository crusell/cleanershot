import Testing
import CoreGraphics
import Foundation

struct ZoomsTests {
    private let three = [Zoom(start: 1, end: 3, amount: 2), Zoom(start: 3, end: 5, amount: 1.5, focus: CGPoint(x: 0.25, y: 0.75)), Zoom(start: 8, end: 9, amount: 2)]

    @Test func savedWithTheFileAndBackToAutomatic() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(Zooms.load(from: url, duration: 10) == nil)       // automatic
        Zooms.save(three, to: url)
        #expect(Zooms.load(from: url, duration: 10) == three)
        let tiny = [Zoom(start: 1, end: 1.2, amount: 2), Zoom(start: 1.2 - 1e-12, end: 4, amount: 2)]
        Zooms.save(tiny, to: url)
        #expect(Zooms.load(from: url, duration: 10)?.count == 2)
        Zooms.save([], to: url)                                    // the user removed them all: that's not "automatic"
        #expect(Zooms.load(from: url, duration: 10) == [])
        Zooms.save(nil, to: url)
        #expect(Zooms.load(from: url, duration: 10) == nil)
    }

    @Test func junkMeansAutomatic() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        for bad in [[Zoom(start: 1, end: 3, amount: 2), Zoom(start: 2, end: 5, amount: 2)],      // overlapping
                    [Zoom(start: 1, end: 30, amount: 2)],                                         // not this video's
                    [Zoom(start: 1, end: 3, amount: 99)], [Zoom(start: 3, end: 1, amount: 2)],
                    [Zoom(start: 1, end: 3, amount: 2, focus: CGPoint(x: Double.infinity, y: 0))]] {
            Zooms.save(bad, to: url)
            #expect(Zooms.load(from: url, duration: 10) == nil)
        }
        ExtendedAttribute.write(Data("junk".utf8), "com.cshot.zooms.v1", to: url)
        #expect(Zooms.load(from: url, duration: 10) == nil)
    }

    @Test func movingStopsAtNeighboursAndTheEnds() {
        #expect(Zooms.moving(2, in: three, start: 6, end: 7, duration: 10)[2] == Zoom(start: 6, end: 7, amount: 2))
        #expect(Zooms.moving(2, in: three, start: 2, end: 3, duration: 10)[2] == Zoom(start: 5, end: 6, amount: 2))      // not into the one before
        #expect(Zooms.moving(2, in: three, start: 12, end: 13, duration: 10)[2] == Zoom(start: 9, end: 10, amount: 2))   // not past the end
        #expect(Zooms.moving(0, in: three, start: -4, end: -2, duration: 10)[0] == Zoom(start: 0, end: 2, amount: 2))
        // Resizing: longer up to the neighbour, never shorter than the shortest.
        #expect(Zooms.moving(0, in: three, start: 1, end: 8, duration: 10)[0].end == 3)
        #expect(abs(Zooms.moving(2, in: three, start: 8, end: 8.01, duration: 10)[2].end - 8.3) < 1e-9)
        // No room at all: it stays as it is. And a tiny zoom or rounding doesn't cost the user the others on reopening.
        let tight = [Zoom(start: 0, end: 5, amount: 2), Zoom(start: 5, end: 5.2, amount: 2), Zoom(start: 5.2, end: 8, amount: 2)]
        #expect(Zooms.moving(1, in: tight, start: 4, end: 7, duration: 10) == tight)
        #expect(Zooms.moving(1, in: three, start: 3.5, end: 4, duration: 10)[1].focus == CGPoint(x: 0.25, y: 0.75))     // keeps its settings
    }

    @Test func addingAtThePlayhead() throws {
        let added = try #require(Zooms.adding(at: 5.5, length: 3, amount: 2, to: three, duration: 10))
        #expect(added.index == 2 && added.zooms.count == 4 && added.zooms[2] == Zoom(start: 5.5, end: 8, amount: 2))   // up to the next one
        #expect(Zooms.adding(at: 2, length: 3, amount: 2, to: three, duration: 10) == nil)       // inside one
        #expect(Zooms.adding(at: 7.9, length: 3, amount: 2, to: three, duration: 10) == nil)     // no room
        #expect(try #require(Zooms.adding(at: 9.2, length: 3, amount: 2, to: three, duration: 10)).zooms.last?.end == 10)
        #expect(try #require(Zooms.adding(at: 4, length: 3, amount: 2.5, to: [], duration: 10)).zooms == [Zoom(start: 4, end: 7, amount: 2.5)])
    }

    @Test func splitting() throws {
        let split = try #require(Zooms.splitting(at: 4, in: three))
        #expect(split.index == 2 && split.zooms.count == 4 && split.zooms[1].end == 4 && split.zooms[2].start == 4 && split.zooms[2].end == 5)
        #expect(split.zooms[2].amount == 1.5 && split.zooms[2].focus == three[1].focus)
        #expect(Zooms.isSplit(2, in: split.zooms) && !Zooms.isSplit(1, in: split.zooms) && !Zooms.isSplit(0, in: split.zooms) && !Zooms.isSplit(4, in: split.zooms))
        for time in [0.5, 1.1, 3, 4.9, 6] { #expect(Zooms.splitting(at: time, in: three) == nil) }   // none there, or a part too short
        // Moving the split moves both parts' ends, within the two of them.
        let moved = Zooms.movingSplit(2, in: split.zooms, to: 3.5)
        #expect(moved[1].end == 3.5 && moved[2].start == 3.5 && moved[2].end == 5)
        #expect(Zooms.movingSplit(2, in: split.zooms, to: 0)[1].end == 3.3 && Zooms.movingSplit(2, in: split.zooms, to: 9)[2].start == 4.7)
    }

    @Test func aSplitChangesNothingUntilItsAmountDoes() throws {
        // Two clicks apart, and the mouse wandering off between them.
        let clicks = [PointerTrack.Sample(time: 2, point: CGPoint(x: 0.3, y: 0.5)), .init(time: 7, point: CGPoint(x: 0.5, y: 0.6))]
        let track = PointerTrack(clicks: clicks, moves: [clicks[0], .init(time: 3, point: CGPoint(x: 0.6, y: 0.4)), clicks[1]])
        func plan(_ zooms: [Zoom]) -> ZoomPlan { ZoomPlan(zooms: zooms, track: track, duration: 12, style: ZoomStyle()) }
        let whole = [Zoom(start: 1, end: 9, amount: 2)]
        var parts = try #require(Zooms.splitting(at: 4, in: whole)).zooms
        parts = try #require(Zooms.splitting(at: 6, in: parts)).zooms
        let before = plan(whole), split = plan(parts)
        for i in 0...720 { #expect(split.camera(at: Double(i) / 60) == before.camera(at: Double(i) / 60)) }

        parts[1].amount = 3.5
        let changed = plan(parts)
        #expect(changed.camera(at: 3.9) == before.camera(at: 3.9))
        #expect(changed.camera(at: 5.9).scale > 3.4 && abs(changed.camera(at: 8.5).scale - 2) < 0.05)
        for i in 180...530 { #expect(changed.camera(at: Double(i) / 60).scale > 1.95) }   // never out in between
        // What's clicked stays in view at the deeper amount.
        parts[2].amount = 4
        let camera = plan(parts).camera(at: 8)
        #expect(abs(camera.center.x - 0.5) < 0.125 && abs(camera.center.y - 0.6) < 0.125)
    }

    @Test func followCuts() {
        // 0-4 kept, 4-6 cut, 6-10 kept.
        var clips = Clips(duration: 10)
        _ = clips.split(at: 4); _ = clips.split(at: 6); clips.setCut(true, 1)
        let own = [Zoom(start: 1, end: 3, amount: 2), Zoom(start: 3.5, end: 7, amount: 2), Zoom(start: 4.2, end: 5.8, amount: 2), Zoom(start: 8, end: 9, amount: 2)]
        let edited = clips.edited(own)
        // The second loses its cut middle, the third is all cut, the last moves two seconds earlier.
        #expect(edited == [Zoom(start: 1, end: 3, amount: 2), Zoom(start: 3.5, end: 5, amount: 2), Zoom(start: 6, end: 7, amount: 2)])
        // Automatic zooms are made in edited time; on the timeline they sit over the right parts of the original.
        let shown = clips.original([Zoom(start: 1, end: 4, amount: 2), Zoom(start: 4.5, end: 6, amount: 2)])
        #expect(shown[0].start == 1 && abs(shown[0].end - 4) < 0.001 && shown[1].start == 6.5 && abs(shown[1].end - 8) < 0.001)
    }

    @Test func theShortestZoomSurvivesRounding() {
        let start = 12.1
        #expect(Clips(duration: 20).edited([Zoom(start: start, end: start + Zooms.shortest - 1e-9, amount: 2)]).count == 1)
    }

    @Test func handMadeZoomsDriveTheCamera() {
        let track = PointerTrack(clicks: [.init(time: 5, point: CGPoint(x: 0.8, y: 0.2))])
        let plan = ZoomPlan(zooms: [Zoom(start: 1, end: 3, amount: 3, focus: CGPoint(x: 0.25, y: 0.75))], track: track, duration: 10, style: ZoomStyle())
        #expect(plan.camera(at: 2.5).scale > 2.9 && abs(plan.camera(at: 2.5).center.x - 0.25) < 0.01)
        #expect(plan.camera(at: 5.5).scale < 1.01)   // the click doesn't zoom any more: the list is the user's
    }
}
