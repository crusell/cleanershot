import Testing

struct WebcamTests {
    private let builtIn = Webcam(id: "1", name: "FaceTime HD Camera")
    private let desk = Webcam(id: "2", name: "USB Camera")
    private let side = Webcam(id: "3", name: "USB Camera")

    @Test func sameIdWinsOverSameName() {
        #expect(side.match(in: [builtIn, desk, side]) == side)
    }

    @Test func findsCameraInAnotherPortByName() {
        #expect(Webcam(id: "9", name: "USB Camera").match(in: [builtIn, desk]) == desk)
    }

    @Test func unpluggedCameraHasNoMatch() {
        #expect(desk.match(in: [builtIn]) == nil)
    }
}
