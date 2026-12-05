import Testing
import CoreGraphics
import Foundation

struct StitcherTests {
    /// A tall deterministic "page": random-ish rows so every offset is unambiguous.
    private func page(width: Int, height: Int) -> [UInt8] {
        var rng: UInt64 = 42
        return (0..<(width * height)).map { _ in
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: rng >> 56)
        }
    }

    private func frame(_ page: [UInt8], width: Int, at top: Int, height: Int) -> Stitcher.Luma {
        Stitcher.Luma(width: width, height: height, pixels: Array(page[(top * width)..<((top + height) * width)]))
    }

    private func image(_ page: [UInt8], width: Int, at top: Int, height: Int) -> CGImage {
        let bytes = Array(page[(top * width)..<((top + height) * width)])
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    @Test func findsScrollOffset() {
        let p = page(width: 64, height: 1000)
        let a = frame(p, width: 64, at: 0, height: 300)
        #expect(Stitcher.offset(a, frame(p, width: 64, at: 0, height: 300)) == 0)
        #expect(Stitcher.offset(a, frame(p, width: 64, at: 37, height: 300)) == 37)
        #expect(Stitcher.offset(a, frame(p, width: 64, at: 200, height: 300)) == 200)
    }

    @Test func rejectsUnrelatedFrames() {
        let p = page(width: 64, height: 1000)
        // No overlap at all (moved further than the frame height).
        #expect(Stitcher.offset(frame(p, width: 64, at: 0, height: 300), frame(p, width: 64, at: 600, height: 300)) == nil)
    }

    @Test func composesTallImage() throws {
        let p = page(width: 32, height: 600)
        let frames = [0, 90, 170].map { image(p, width: 32, at: $0, height: 200) }
        let strips = [frames[0], try #require(Stitcher.bottomStrip(of: frames[1], rows: 90)),
                      try #require(Stitcher.bottomStrip(of: frames[2], rows: 80))]
        let out = try #require(Stitcher.stack(strips))
        #expect(out.width == 32 && out.height == 370)
        // Re-read through Luma at full width and compare to the original page.
        let luma = try #require(Stitcher.Luma(out, sampleWidth: 32))
        let expected = Array(p[0..<(32 * 370)])
        let diff = zip(luma.pixels, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0
        #expect(diff <= 2)
    }
}
