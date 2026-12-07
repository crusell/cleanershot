import Testing
import CoreGraphics
import Foundation

struct VideoCanvasTests {
    private let screen = CGSize(width: 1920, height: 1080)
    private let style = WebcamStyle()   // a circle, medium, bottom right

    private func inside(_ canvas: VideoCanvas, _ frame: CGRect) -> Bool {
        CGRect(origin: .zero, size: canvas.size).contains(frame)
    }

    @Test func inItsCornerNothingChanges() {
        let plain = VideoCanvas(source: screen, padding: 96)
        let corner = VideoCanvas(source: screen, padding: 96, webcam: style)
        for c in [plain, corner] {
            #expect(c.size == CGSize(width: 2112, height: 1272) && !c.grown)
            #expect(c.base == CGRect(x: 0, y: 0, width: 2112, height: 1272) && c.content == CGRect(x: 96, y: 96, width: 1920, height: 1080))
        }
        #expect(corner.webcamFrame(scale: 1) == style.frame(in: corner.base, height: 1272 * style.fraction, margin: 1272 * 0.035))
        #expect(plain.webcamFrame(scale: 1) == .zero)
        #expect(VideoCanvas(source: screen, padding: 0).size == screen)
    }

    @Test func movedWithinThePictureNothingGrows() {
        let c = VideoCanvas(source: screen, padding: 96, webcam: style, place: CGPoint(x: 0.5, y: 0.5))
        #expect(!c.grown && c.size == CGSize(width: 2112, height: 1272))
        let f = c.webcamFrame(scale: 1)
        #expect(abs(f.midX - 1056) < 0.001 && abs(f.midY - 636) < 0.001)
    }

    @Test func halfOutsideOnTheRightTheCanvasGrowsThere() {
        let c = VideoCanvas(source: screen, padding: 96, webcam: style, place: CGPoint(x: 1, y: 0.5))
        let f = c.webcamFrame(scale: 1)
        #expect(c.grown && c.size.width > 2112 && c.size.height == 1272)
        #expect(c.content.origin == CGPoint(x: 96, y: 96) && c.base.origin == .zero)   // nothing added on the left or below
        #expect(abs(f.midX - c.content.maxX) < 0.001)                                   // half on the screen, half off
        #expect(inside(c, f.insetBy(dx: -20, dy: -20)))                                 // whole, with air around it
        #expect(Int(c.size.width) % 2 == 0)
    }

    @Test func outsideACornerGrowsBothWaysAndStopsJustOffTheScreen() {
        let c = VideoCanvas(source: screen, padding: 0, webcam: style, place: CGPoint(x: -0.1, y: 1.1))
        #expect(c.grown && c.content.minX > 0 && c.content.maxY < c.size.height && c.content.minY == 0)
        #expect(inside(c, c.webcamFrame(scale: 1)))
        // However far it's dragged, it stays next to the screen.
        let far = VideoCanvas(source: screen, padding: 0, webcam: style, place: CGPoint(x: 9, y: 0.5))
        let f = far.webcamFrame(scale: 1)
        #expect(inside(far, f) && f.minX > far.content.maxX && f.minX - far.content.maxX < 60)
        #expect(far.size.width < 1920 + f.width + 120)
    }

    @Test func staysWithin4KAndEven() {
        for place in [CGPoint(x: 1.2, y: 0.5), CGPoint(x: 0.5, y: -0.3), CGPoint(x: -1, y: 2)] {
            let c = VideoCanvas(source: CGSize(width: 3840, height: 2160), padding: 190, webcam: WebcamStyle(shape: .wide, size: .large), place: place)
            #expect(max(c.size.width, c.size.height) <= 3840 && Int(c.size.width) % 2 == 0 && Int(c.size.height) % 2 == 0)
            #expect(inside(c, c.webcamFrame(scale: 1)) && inside(c, c.content))
            #expect(abs(c.content.width / c.content.height - 3840.0 / 2160) < 0.001)
        }
    }

    @Test func shrinksTowardsTheNearestEdges() {
        let right = VideoCanvas(source: screen, padding: 96, webcam: style, place: CGPoint(x: 0.9, y: 0.8))
        let full = right.webcamFrame(scale: 1), small = right.webcamFrame(scale: 0.6)
        #expect(abs(small.maxX - full.maxX) < 0.001 && abs(small.maxY - full.maxY) < 0.001 && abs(small.width - full.width * 0.6) < 0.001)
        let left = VideoCanvas(source: screen, padding: 96, webcam: style, place: CGPoint(x: 0.1, y: 0.2))
        #expect(abs(left.webcamFrame(scale: 0.6).minX - left.webcamFrame(scale: 1).minX) < 0.001)
        #expect(left.webcamFrame(scale: 0).height == 0)
    }

    @Test func snapsToItsCornersAndReportsWhereItIs() {
        let c = VideoCanvas(source: screen, padding: 96, webcam: style)
        let corner = c.webcamFrame(scale: 1)
        // Dropped a few pixels off the corner spot: lands exactly on it.
        let snapped = c.place(at: CGPoint(x: corner.midX - 7, y: corner.midY + 5), snap: 10)
        let moved = VideoCanvas(source: screen, padding: 96, webcam: style, place: snapped)
        #expect(abs(moved.webcamFrame(scale: 1).minX - corner.minX) < 0.001 && abs(moved.webcamFrame(scale: 1).minY - corner.minY) < 0.001)
        #expect(abs(c.webcamPlace.x - snapped.x) < 1e-9 && abs(c.webcamPlace.y - snapped.y) < 1e-9)
        // Further away it goes where it's put.
        let free = c.place(at: CGPoint(x: 700, y: 500), snap: 10)
        #expect(abs(free.x - (700 - 96) / 1920) < 1e-9 && abs(free.y - (500 - 96) / 1080) < 1e-9)
    }

    @Test func theSamePlaceOnACroppedPictureOrWithoutBackground() {
        // Relative to the screen picture: the middle of its right edge, whatever the picture's size or padding.
        for (source, padding) in [(CGSize(width: 800, height: 1400), 0.0), (CGSize(width: 800, height: 1400), 70), (screen, 0)] {
            let c = VideoCanvas(source: source, padding: padding, webcam: style, place: CGPoint(x: 1, y: 0.5))
            let f = c.webcamFrame(scale: 1)
            #expect(abs(f.midX - c.content.maxX) < 0.001 && abs(f.midY - c.content.midY) < 0.001 && c.grown)
        }
    }

    @Test func savedWithTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mov")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(WebcamPlace.load(from: url) == nil)
        WebcamPlace.save(CGPoint(x: 1.05, y: -0.1), to: url)
        #expect(WebcamPlace.load(from: url) == CGPoint(x: 1.05, y: -0.1))
        WebcamPlace.save(nil, to: url)
        #expect(WebcamPlace.load(from: url) == nil)
        ExtendedAttribute.write(Data("junk".utf8), "com.cshot.webcam.v1", to: url)
        #expect(WebcamPlace.load(from: url) == nil)
    }
}
