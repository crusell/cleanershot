import Testing
import Foundation

struct ClipsTests {
    /// 0-4 kept, 4-6 cut, 6-10 kept.
    private func cutMiddle() -> Clips {
        var c = Clips(duration: 10)
        _ = c.split(at: 4)
        _ = c.split(at: 6)
        c.setCut(true, 1)
        return c
    }

    @Test func cuttingShortensAndMapsTime() {
        let c = cutMiddle()
        #expect(c.editedDuration == 8)
        #expect(c.edited(3) == 3)
        #expect(c.edited(5) == nil)
        #expect(c.nearestEdited(5) == 4)
        #expect(c.edited(7) == 5)
        #expect(c.original(5) == 7)
        #expect(c.original(3.5) == 3.5)
        #expect(c.original(99) == 10)
    }

    @Test func restoringBringsItBack() {
        var c = cutMiddle()
        c.setCut(false, 1)
        #expect(c.editedDuration == 10)
    }

    @Test func somethingIsAlwaysLeft() {
        var c = cutMiddle()
        c.setCut(true, 0)
        c.setCut(true, 2)
        #expect(c.kept.count == 1)
        var whole = Clips(duration: 5)
        whole.setCut(true, 0)
        #expect(!whole.hasCuts)
    }

    @Test func noSliversAndNoSplittingCutParts() {
        var c = cutMiddle()
        #expect(c.split(at: 0.01) == nil)
        #expect(c.split(at: 5) == nil)
        #expect(c.split(at: 9.99) == nil)
    }

    @Test func savedWithTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var c = cutMiddle()
        c.setLayout(.split, 2)
        c.save(to: url)
        #expect(Clips.load(from: url, duration: 10) == c)
        #expect(Clips.load(from: url, duration: 12) == Clips(duration: 12))   // not this video's
    }
}
