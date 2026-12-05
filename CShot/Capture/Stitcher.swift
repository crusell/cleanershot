import CoreGraphics

/// Finds how far content scrolled between two frames and assembles a tall image.
nonisolated enum Stitcher {
    /// Grayscale luma rows of a frame, at full height and reduced width (enough to match rows).
    struct Luma {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        init(width: Int, height: Int, pixels: [UInt8]) {
            self.width = width; self.height = height; self.pixels = pixels
        }

        init?(_ image: CGImage, sampleWidth: Int = 128) {
            let w = min(sampleWidth, image.width), h = image.height
            var buf = [UInt8](repeating: 0, count: w * h)
            let ok = buf.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return false }
                ctx.interpolationQuality = .low
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            self.init(width: w, height: h, pixels: buf)
        }
    }

    /// Rows the content moved up from `prev` to `next` (0 = no scroll), or nil when no confident match.
    /// Requires at least `minOverlap` of the frame to overlap.
    static func offset(_ prev: Luma, _ next: Luma, minOverlap: Double = 0.2, threshold: Double = 4) -> Int? {
        guard prev.width == next.width, prev.height == next.height, prev.height > 8 else { return nil }
        let w = prev.width, h = prev.height
        let maxDy = Int(Double(h) * (1 - minOverlap))
        let colStep = max(1, w / 48), rowStep = max(1, h / 300)
        var best = (dy: -1, score: Double.infinity)

        prev.pixels.withUnsafeBufferPointer { p in
            next.pixels.withUnsafeBufferPointer { n in
                for dy in 0...maxDy {
                    let rows = h - dy
                    var sum = 0, count = 0
                    let limit = best.score.isFinite ? Int(best.score * Double((rows / rowStep + 1) * (w / colStep + 1))) : .max
                    var k = 0
                    while k < rows && sum <= limit {
                        let pr = (k + dy) * w, nr = k * w
                        var c = 0
                        while c < w {
                            sum += abs(Int(p[pr + c]) - Int(n[nr + c]))
                            count += 1
                            c += colStep
                        }
                        k += rowStep
                    }
                    guard count > 0, sum <= limit else { continue }
                    let score = Double(sum) / Double(count)
                    if score < best.score { best = (dy, score) }
                    if score == 0 { break }
                }
            }
        }
        return best.score <= threshold ? best.dy : nil
    }

    /// Stacks frames: the first in full, then for each following frame only its bottom `offset` rows.
    static func compose(_ frames: [CGImage], offsets: [Int]) -> CGImage? {
        guard let first = frames.first else { return nil }
        let w = first.width, h = first.height
        let total = h + offsets.dropFirst().reduce(0, +)
        let space = first.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // CG origin is bottom-left; y measured from the top is (total - top - height).
        ctx.draw(first, in: CGRect(x: 0, y: total - h, width: w, height: h))
        var top = h
        for (frame, dy) in zip(frames.dropFirst(), offsets.dropFirst()) where dy > 0 {
            guard let strip = frame.cropping(to: CGRect(x: 0, y: h - dy, width: w, height: dy)) else { continue }
            ctx.draw(strip, in: CGRect(x: 0, y: total - top - dy, width: w, height: dy))
            top += dy
        }
        return ctx.makeImage()
    }
}
