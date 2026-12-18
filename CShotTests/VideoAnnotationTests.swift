import Testing
import CoreGraphics
import Foundation

struct VideoAnnotationTests {
    private let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func file() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        return url
    }

    @Test func madeAtThePlayheadAFadeEarly() throws {
        let text = try #require(VideoAnnotations.make(.text, at: 5, duration: 10, view: whole, number: 1))
        #expect(text.start == 5 - VideoAnnotations.fade && text.end == text.start + VideoAnnotations.length)
        #expect(text.a == CGPoint(x: 0.5, y: 0.5) && text.text == "Text" && text.filled)
        #expect(try #require(VideoAnnotations.make(.arrow, at: 0.1, duration: 10, view: whole, number: 1)).start == 0)   // from the very start
        #expect(try #require(VideoAnnotations.make(.box, at: 9, duration: 10, view: whole, number: 1)).end == 10)        // not past the end
        #expect(VideoAnnotations.make(.box, at: 10, duration: 10, view: whole, number: 1) != nil)
        #expect(VideoAnnotations.make(.box, at: 0, duration: 0.1, view: whole, number: 1) == nil)                         // no room
        // In the middle of what's shown, in the whole screen's terms.
        let cropped = try #require(VideoAnnotations.make(.step, at: 2, duration: 10, view: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5), number: 3))
        #expect(cropped.a == CGPoint(x: 0.75, y: 0.25) && cropped.number == 3)
    }

    @Test func stepsCountOn() throws {
        var steps: [VideoAnnotation] = []
        for t in [1.0, 4, 7] {
            steps.append(try #require(VideoAnnotations.make(.step, at: t, duration: 10, view: whole, number: VideoAnnotations.nextNumber(steps, at: t))))
        }
        #expect(steps.map(\.number) == [1, 2, 3])
        #expect(VideoAnnotations.nextNumber(steps, at: 2) == 2)   // after the one before the playhead
    }

    @Test func movedInTimeWithinTheVideo() {
        let n = VideoAnnotation(kind: .box, start: 2, end: 5, a: .zero, b: CGPoint(x: 0.5, y: 0.5))
        #expect(VideoAnnotations.timed(n, start: 4, end: 7, duration: 10).start == 4)
        let late = VideoAnnotations.timed(n, start: 9, end: 12, duration: 10)
        #expect(late.start == 7 && late.end == 10)                                   // keeps its length at the end
        #expect(VideoAnnotations.timed(n, start: -2, end: 1, duration: 10).start == 0)
        #expect(abs(VideoAnnotations.timed(n, start: 3, end: 3.01, duration: 10).end - 3.2) < 1e-9)   // never shorter than the shortest
        #expect(VideoAnnotations.timed(n, start: 0, end: 30, duration: 10).end == 10)
        #expect(VideoAnnotations.timed(n, start: 3, end: 6, duration: 10).a == n.a)  // keeps its place
    }

    @Test func splitInTwoAlike() throws {
        let n = VideoAnnotation(kind: .text, start: 2, end: 5, a: CGPoint(x: 0.3, y: 0.3), b: .zero, text: "Hi")
        let (first, second) = try #require(VideoAnnotations.split(n, at: 3))
        #expect(first.id == n.id && first.end == 3 && second.start == 3 && second.end == 5 && second.text == "Hi" && second.id != n.id)
        #expect(VideoAnnotations.split(n, at: 2.1) == nil)
        #expect(VideoAnnotations.split(n, at: 4.9) == nil)
    }

    @Test func movedOnThePictureKeepsItsShape() {
        let box = VideoAnnotation(kind: .box, start: 0, end: 1, a: CGPoint(x: 0.6, y: 0.2), b: CGPoint(x: 0.9, y: 0.4))
        let right = VideoAnnotations.moved(box, by: CGVector(dx: 0.5, dy: 0))
        #expect(abs(right.b.x - 1) < 1e-9 && abs(right.a.x - 0.7) < 1e-9)   // stops at the edge, same size
        let down = VideoAnnotations.moved(box, by: CGVector(dx: 0, dy: -0.5))
        #expect(down.a.y == 0 && abs(down.b.y - 0.2) < 1e-9)
        // Text and steps go by their middle only.
        let text = VideoAnnotation(kind: .text, start: 0, end: 1, a: CGPoint(x: 0.5, y: 0.5), b: CGPoint(x: 0.5, y: 0.5))
        #expect(VideoAnnotations.moved(text, by: CGVector(dx: 0.7, dy: 0)).a.x == 1)
    }

    @Test func overlappingOnesGetTheirOwnRows() {
        func n(_ s: Double, _ e: Double) -> VideoAnnotation { VideoAnnotation(kind: .box, start: s, end: e, a: .zero, b: .zero) }
        #expect(VideoAnnotations.rows([n(0, 3), n(1, 4), n(3, 5), n(2, 6), n(5, 7)]) == [0, 1, 0, 2, 0])
        #expect(VideoAnnotations.rows([n(4, 5), n(0, 2)]) == [0, 0])
        #expect(VideoAnnotations.rows([]) == [])
    }

    @Test func throughCuts() throws {
        var clips = Clips(duration: 10)
        _ = clips.split(at: 2)
        _ = clips.split(at: 4)
        clips.setCut(true, 1)   // 2...4 gone
        func n(_ s: Double, _ e: Double) -> VideoAnnotation { VideoAnnotation(kind: .arrow, start: s, end: e, a: .zero, b: CGPoint(x: 1, y: 1)) }
        let edited = clips.edited([n(1, 3), n(2.5, 3.5), n(3, 6), n(7, 9)])
        #expect(edited.count == 3)                                            // the one all in the cut part (2.5...3.5) is gone
        #expect(edited[0].start == 1 && abs(edited[0].end - 2) < 1e-9)        // shorter where it runs into the cut
        #expect(abs(edited[1].start - 2) < 1e-9 && abs(edited[1].end - 4) < 1e-9)   // starts where the video goes on
        #expect(abs(edited[2].start - 5) < 1e-9 && abs(edited[2].end - 7) < 1e-9)
        #expect(edited[2].b == CGPoint(x: 1, y: 1))
    }

    @Test func savedWithTheFile() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(VideoAnnotations.load(from: url, duration: 10).isEmpty)
        let all = [VideoAnnotation(kind: .text, start: 1, end: 3, a: CGPoint(x: 0.2, y: 0.8), b: .zero, text: "Click here", tint: .blue),
                   VideoAnnotation(kind: .blur, start: 0, end: 10, a: CGPoint(x: 0.1, y: 0.1), b: CGPoint(x: 0.3, y: 0.2))]
        VideoAnnotations.save(all, to: url)
        #expect(VideoAnnotations.load(from: url, duration: 10) == all)
        VideoAnnotations.save([], to: url)
        #expect(VideoAnnotations.load(from: url, duration: 10).isEmpty)
        #expect(ExtendedAttribute.read("com.cshot.annotations.v1", from: url) == nil)   // removed, not left empty
    }

    @Test func junkIsIgnored() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        let good = VideoAnnotation(kind: .box, start: 1, end: 3, a: .zero, b: CGPoint(x: 0.5, y: 0.5))
        var later = good; later.end = 30                              // not this video's
        var backwards = good; backwards.end = 0.5
        var nowhere = good; nowhere.a = CGPoint(x: Double.nan, y: 0)
        var far = good; far.b = CGPoint(x: 50, y: 0)
        var huge = good; huge.size = 100
        var zero = good; zero.number = 0
        let twin = good   // the same id twice
        for bad in [[later], [backwards], [nowhere], [far], [huge], [zero], [good, twin]] {
            VideoAnnotations.save(bad, to: url)
            #expect(VideoAnnotations.load(from: url, duration: 10).isEmpty)
        }
        ExtendedAttribute.write(Data("junk".utf8), "com.cshot.annotations.v1", to: url)
        #expect(VideoAnnotations.load(from: url, duration: 10).isEmpty)
    }
}
