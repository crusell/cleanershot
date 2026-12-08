import AVFoundation

/// A camera the user can prefer for recordings.
nonisolated struct Webcam: Codable, Hashable, Sendable {
    let id: String
    let name: String

    /// Every connected camera, including an iPhone used as one.
    static var connected: [Webcam] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
            .devices.map { Webcam(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// This camera among `webcams`. A USB camera can get a new id in another port, so its name counts too.
    func match(in webcams: [Webcam]) -> Webcam? {
        webcams.first { $0.id == id } ?? webcams.first { $0.name == name }
    }

    /// The preferred camera, or the Mac's default when there is none or it isn't connected.
    static func device(preferring webcam: Webcam?) -> AVCaptureDevice? {
        webcam?.match(in: connected).flatMap { AVCaptureDevice(uniqueID: $0.id) } ?? .default(for: .video)
    }
}
