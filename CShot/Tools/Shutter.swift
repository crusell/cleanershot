import AppKit

/// The Mac's own screenshot sound.
enum Shutter {
    private static let sound = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
                                       byReference: true)

    static func play() {
        sound?.stop()   // restart it when captures come quickly
        sound?.play()
    }
}
