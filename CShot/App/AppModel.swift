import AppKit
import Carbon.HIToolbox
import ServiceManagement

@Observable
final class AppModel {
    let store = DrawerStore()
    let recorder = Recorder()
    @ObservationIgnored private lazy var drawer = DrawerPanel(store: store)

    var recordSystemAudio = UserDefaults.standard.bool(forKey: "recordSystemAudio") {
        didSet { UserDefaults.standard.set(recordSystemAudio, forKey: "recordSystemAudio") }
    }
    var recordMicrophone = UserDefaults.standard.bool(forKey: "recordMicrophone") {
        didSet { UserDefaults.standard.set(recordMicrophone, forKey: "recordMicrophone") }
    }
    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { show(error) }
        }
    }

    init() {
        store.onChange = { [weak self] in self?.drawer.refresh() }
        recorder.onFinish = { [weak self] url in self?.added(url, isVideo: true) }
        recorder.onError = { [weak self] in self?.show($0) }

        let hk = HotKeys.shared
        hk.register(kVK_ANSI_3) { [weak self] in self?.captureFullScreen() }
        hk.register(kVK_ANSI_4) { [weak self] in self?.captureArea() }
        hk.register(kVK_ANSI_5) { [weak self] in self?.captureWindow() }
        hk.register(kVK_ANSI_6) { [weak self] in self?.toggleRecording() }
        hk.register(kVK_ANSI_D) { [weak self] in self?.toggleDrawer() }
    }

    // MARK: Actions

    func captureFullScreen() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        Task { await saveArea(screen.frame, on: screen) }
    }

    func captureArea() { Task { await pickAndCapture(.area) } }

    func captureWindow() { Task { await pickAndCapture(.window) } }

    func toggleRecording() {
        Task {
            if recorder.isRecording { return await recorder.stop() }
            guard case .area(let rect, let screen) = await SelectionOverlay.pick(mode: .area, allowWindow: false) else { return }
            do {
                try await recorder.start(rect: rect, on: screen, systemAudio: recordSystemAudio, microphone: recordMicrophone)
            } catch { show(error) }
        }
    }

    func toggleDrawer() { drawer.toggle() }

    func openFolder() { NSWorkspace.shared.open(Library.folder) }

    // MARK: Helpers

    private func pickAndCapture(_ mode: SelectionOverlay.Mode) async {
        switch await SelectionOverlay.pick(mode: mode) {
        case .area(let rect, let screen): await saveArea(rect, on: screen)
        case .window(let window):
            do {
                let (image, scale) = try await Capture.window(window)
                try await save(image, scale: scale)
            } catch { show(error) }
        case nil: break
        }
    }

    private func saveArea(_ rect: CGRect, on screen: NSScreen) async {
        do { try await save(try await Capture.area(rect, on: screen), scale: screen.backingScaleFactor) }
        catch { show(error) }
    }

    private func save(_ image: CGImage, scale: CGFloat) async throws {
        let url = Library.newURL(ext: "png")
        try await Library.writePNG(image, scale: scale, to: url)
        Library.copyToPasteboard(url, isVideo: false)
        added(url, isVideo: false)
    }

    private func added(_ url: URL, isVideo: Bool) {
        store.add(url, isVideo: isVideo)
        drawer.show()
    }

    private func show(_ error: Error) {
        let alert = NSAlert(error: error)
        let denied = (error as NSError).domain == SCStreamErrorDomain
            && (error as NSError).code == SCStreamError.userDeclined.rawValue
        if denied {
            alert.messageText = "CShot needs Screen Recording permission"
            alert.informativeText = "Allow CShot in System Settings › Privacy & Security › Screen & System Audio Recording."
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Cancel")
        }
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn, denied,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

import ScreenCaptureKit
