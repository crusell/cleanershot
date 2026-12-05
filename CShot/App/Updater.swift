import AppKit
import Sparkle

/// Sparkle updates: checks the GitHub-hosted appcast, verifies the EdDSA signature, installs and relaunches.
@Observable
final class Updater {
    @ObservationIgnored private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var automaticallyChecks: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    init() {
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
    }

    func check() {
        NSApp.activate()   // menu-bar app: bring Sparkle's window to the front
        controller.checkForUpdates(nil)
    }
}
