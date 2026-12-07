import CoreGraphics

/// How the webcam looks in recordings, and what it does when the picture zooms in.
nonisolated struct WebcamStyle: Codable, Equatable, Sendable {
    enum Shape: String, Codable, CaseIterable { case circle, square, wide }
    enum Size: String, Codable, CaseIterable { case small, medium, large }
    enum Corner: String, Codable, CaseIterable { case bottomRight, bottomLeft, topRight, topLeft }
    enum WhileZoomed: String, Codable, CaseIterable { case same, shrink, hide }

    var shape = Shape.circle
    var size = Size.medium
    var corner = Corner.bottomRight
    var mirrored = true
    var border = true
    var whileZoomed = WhileZoomed.shrink

    /// Height of the bubble on screen, in points.
    var points: CGFloat {
        switch size { case .small: 130; case .medium: 180; case .large: 260 }
    }

    /// Height as a part of the video's shorter side, for zoom recordings.
    var fraction: CGFloat {
        switch size { case .small: 0.16; case .medium: 0.23; case .large: 0.32 }
    }

    var aspect: CGFloat { shape == .wide ? 16 / 9 : 1 }

    func radius(height: CGFloat) -> CGFloat { shape == .circle ? height / 2 : height * 0.14 }

    /// Where it goes inside `area` (origin bottom-left).
    func frame(in area: CGRect, height: CGFloat, margin: CGFloat) -> CGRect {
        let width = height * aspect
        let right = corner == .bottomRight || corner == .topRight, top = corner == .topLeft || corner == .topRight
        return CGRect(x: right ? area.maxX - margin - width : area.minX + margin,
                      y: top ? area.maxY - margin - height : area.minY + margin, width: width, height: height)
    }

    /// Size compared to normal at a zoom `progress` of 0...1.
    func scale(zoomProgress progress: CGFloat) -> CGFloat {
        switch whileZoomed { case .same: 1; case .shrink: 1 - 0.4 * progress; case .hide: 1 - progress }
    }
}
