import Testing
import CoreGraphics
import Foundation

struct VideoCropTests {
    private func sample(_ t: Double, _ x: Double, _ y: Double) -> PointerTrack.Sample { .init(time: t, point: CGPoint(x: x, y: y)) }
    /// The right half, upper three quarters.
    private let crop = VideoCrop(CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.75))!

    @Test func theWholePictureOrNothingMuchIsNoCrop() {
        #expect(VideoCrop(CGRect(x: 0, y: 0, width: 1, height: 1)) == nil)
        #expect(VideoCrop(CGRect(x: -1, y: -1, width: 3, height: 3)) == nil)
        #expect(VideoCrop(CGRect(x: 0.2, y: 0.2, width: 0.01, height: 0.5)) == nil)
        #expect(VideoCrop(CGRect(x: 0.2, y: 0.2, width: .nan, height: 0.5)) == nil)
        #expect(VideoCrop(CGRect(x: 0.5, y: 0.5, width: 2, height: 2))?.rect == CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))   // kept inside
        #expect(VideoCrop(CGRect(x: 0, y: 0, width: 1, height: 0.5)) != nil)
    }

    @Test func pixelsAreWholeEvenAndInside() {
        #expect(crop.pixels(in: CGSize(width: 1920, height: 1080)) == CGRect(x: 960, y: 270, width: 960, height: 810))
        for size in [CGSize(width: 3411, height: 1907), CGSize(width: 801, height: 599), CGSize(width: 64, height: 64)] {
            for rect in [CGRect(x: 0.333, y: 0.111, width: 0.667, height: 0.889), CGRect(x: 0.9, y: 0.9, width: 0.1, height: 0.1), CGRect(x: 0, y: 0, width: 0.07, height: 1)] {
                let p = VideoCrop(rect)!.pixels(in: size)
                #expect(Int(p.width) % 2 == 0 && Int(p.height) % 2 == 0 && p.width >= 2 && p.height >= 2)
                #expect(p == p.integral && p.minX >= 0 && p.minY >= 0 && p.maxX <= size.width && p.maxY <= size.height)
            }
        }
    }

    @Test func pointerPointsMoveIntoTheCrop() {
        var track = PointerTrack(clicks: [sample(1, 0.75, 0.625), sample(2, 0.25, 0.5), sample(3, 0.9, 0.1)],
                                 moves: [sample(1, 0.75, 0.625), sample(2, 0.25, 0.5)], keys: [4], scrolls: [5])
        track.area = CGSize(width: 1000, height: 800)
        let inside = crop.applied(to: track)
        #expect(inside.clicks == [sample(1, 0.5, 0.5)])                            // the two outside are gone
        #expect(inside.moves == [sample(1, 0.5, 0.5), sample(2, -0.5, 1 / 3)])     // the mouse may be outside
        #expect(inside.keys == [4] && inside.scrolls == [5])
        #expect(inside.area == CGSize(width: 500, height: 600))                    // the pointer keeps its size on screen
    }

    @Test func clicksOutsideDoNotZoomAndTheMouseOutsideDoesNotPullTheView() {
        let click = [sample(2, 0.75, 0.625)]
        let outside = PointerTrack(clicks: [sample(2, 0.2, 0.5)])
        #expect(ZoomPlan.automatic(track: crop.applied(to: outside), duration: 20, style: ZoomStyle()).isEmpty)
        // Typing holds the zoom while the mouse goes off to the left, out of the crop: the view stays on the click.
        let wandering = PointerTrack(clicks: click, moves: (0...30).map { sample(2.5 + Double($0) / 30, 0.45 - 0.01 * Double($0), 0.625) },
                                     keys: Array(stride(from: 2.5, to: 8, by: 0.25)))
        let plan = ZoomPlan(track: crop.applied(to: wandering), duration: 20, style: ZoomStyle())
        #expect(plan.zooms.count == 1)
        for t in stride(from: 5.0, to: 9, by: 0.5) {
            let c = plan.camera(at: t), half = 0.5 / c.scale
            #expect(c.scale > 1.99 && c.center.x >= half && abs(c.center.x - 0.5) < 0.01)
        }
    }

    @Test func shapesFitInsideThePicture() {
        // 9:16 out of a 16:9 picture, in the picture's own terms.
        let ratio = (9.0 / 16) / (16.0 / 9)
        let tall = VideoCrop.fitting(ratio, around: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(abs(tall.height - 1) < 1e-9 && abs(tall.width - ratio) < 1e-9 && abs(tall.midX - 0.5) < 1e-9)
        let corner = VideoCrop.fitting(1, around: CGRect(x: 0.8, y: 0.8, width: 0.4, height: 0.1))
        #expect(abs(corner.width - corner.height) < 1e-9 && corner.maxX <= 1 + 1e-9 && corner.maxY <= 1 + 1e-9 && corner.minX >= 0)
    }

    @Test func draggingSidesAndCorners() {
        let r = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        func close(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 1e-9 && abs(a.minY - b.minY) < 1e-9 && abs(a.width - b.width) < 1e-9 && abs(a.height - b.height) < 1e-9 }
        // The right side out, the others stay.
        #expect(close(VideoCrop.resized(r, sides: (1, 0), by: CGSize(width: 0.1, height: 0.3), ratio: nil), CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.4)))
        // The top-left corner in.
        #expect(close(VideoCrop.resized(r, sides: (-1, -1), by: CGSize(width: 0.1, height: 0.05), ratio: nil), CGRect(x: 0.3, y: 0.25, width: 0.3, height: 0.35)))
        // Past the picture's edge stops at the edge; past the opposite side stops at the smallest size.
        #expect(close(VideoCrop.resized(r, sides: (1, 1), by: CGSize(width: 5, height: 5), ratio: nil), CGRect(x: 0.2, y: 0.2, width: 0.8, height: 0.8)))
        #expect(close(VideoCrop.resized(r, sides: (1, 0), by: CGSize(width: -5, height: 0), ratio: nil), CGRect(x: 0.2, y: 0.2, width: VideoCrop.smallest, height: 0.4)))
        // A kept shape: twice as wide as tall, from the fixed top-left corner, and never outside.
        let shaped = VideoCrop.resized(r, sides: (1, 1), by: CGSize(width: 0.2, height: 0), ratio: 2)
        #expect(close(shaped, CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.3)))
        let big = VideoCrop.resized(r, sides: (1, 1), by: CGSize(width: 5, height: 5), ratio: 0.5)
        #expect(abs(big.width / big.height - 0.5) < 1e-9 && big.maxX <= 1 + 1e-9 && abs(big.maxY - 1) < 1e-9 && big.minX == 0.2)
        // One side with a kept shape grows the other way around the middle.
        let side = VideoCrop.resized(r, sides: (1, 0), by: CGSize(width: 0.2, height: 0), ratio: 1)
        #expect(close(side, CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.6)))
    }

    @Test func savedWithTheFileAndRemovedAgain() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(VideoCrop.load(from: url) == nil)
        VideoCrop.save(crop, to: url)
        #expect(VideoCrop.load(from: url) == crop)
        VideoCrop.save(nil, to: url)
        #expect(VideoCrop.load(from: url) == nil)
        ExtendedAttribute.write(Data(#"{"rect":[[0,0],[5,5]]}"#.utf8), "com.cshot.crop.v1", to: url)   // out of range: the whole picture
        #expect(VideoCrop.load(from: url) == nil)
        ExtendedAttribute.write(Data("junk".utf8), "com.cshot.crop.v1", to: url)
        #expect(VideoCrop.load(from: url) == nil)
    }
}
