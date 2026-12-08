import CoreGraphics

/// Coordinate helpers. Cocoa global space has its origin at the bottom-left of the
/// primary screen; CoreGraphics / ScreenCaptureKit use the top-left.
nonisolated enum Geometry {
    /// Cocoa global rect -> display-local rect (top-left origin, points), as SCStreamConfiguration.sourceRect expects.
    static func displayLocalRect(_ rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX, y: screenFrame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    /// Cocoa global rect -> pixels (top-left origin) in a picture `pixelWidth` wide of the whole screen.
    static func pixelRect(_ rect: CGRect, screenFrame: CGRect, pixelWidth: Int) -> CGRect {
        let scale = CGFloat(pixelWidth) / screenFrame.width
        return displayLocalRect(rect, screenFrame: screenFrame).applying(CGAffineTransform(scaleX: scale, y: scale)).integral
    }

    /// CoreGraphics global rect -> Cocoa global rect.
    static func cocoaRect(fromCG r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// Normalized rect spanning two points, snapped to whole points.
    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).integral
    }

    /// Pixel size rounded down to an even number (required by HEVC).
    static func evenPixels(_ points: CGFloat, scale: CGFloat) -> Int {
        max(2, Int((points * scale).rounded()) & ~1)
    }
}
