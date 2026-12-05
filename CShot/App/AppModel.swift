import AppKit
import ScreenCaptureKit
import ServiceManagement

@Observable
final class AppModel {
    let store = DrawerStore()
    let recorder = Recorder()
    let settings = Settings.shared
    @ObservationIgnored private lazy var drawer = DrawerPanel(store: store)
    @ObservationIgnored private var lastArea: (rect: CGRect, display: CGDirectDisplayID)?
    @ObservationIgnored private var clicks: ClickHighlighter?
    @ObservationIgnored private var webcam: WebcamBubble?
    private(set) var isScrolling = false

    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { show(error) }
        }
    }

    init() {
        store.onChange = { [weak self] in self?.drawer.refresh() }
        store.onOpen = { [weak self] in self?.open($0) }
        store.onPin = { PinWindows.shared.pin($0.url) }
        recorder.onFinish = { [weak self] url in self?.closeRecordingOverlays(); self?.added(url, isVideo: true) }
        recorder.onError = { [weak self] in self?.closeRecordingOverlays(); self?.show($0) }
        EditorWindows.shared.onSaved = { [weak self] url in self?.store.refresh(url); HUD.toast("Saved") }
        VideoEditors.shared.onExported = { [weak self] url, isVideo in self?.added(url, isVideo: isVideo) }
        settings.onShortcutsChanged = { [weak self] in self?.registerHotKeys() }
        registerHotKeys()
        DispatchQueue.main.async { [self] in
            if OnboardingWindow.shared.shouldShowAtLaunch { OnboardingWindow.shared.show(model: self) }
        }
    }

    func showGuide() { OnboardingWindow.shared.show(model: self) }

    private func registerHotKeys() {
        HotKeys.shared.set(settings.shortcuts.map { action, shortcut in
            (shortcut, { [weak self] in self?.perform(action) })
        })
    }

    func perform(_ action: HotKeyAction) {
        switch action {
        case .captureArea: Task { await pickAndCapture(.area) }
        case .captureWindow: Task { await pickAndCapture(.window) }
        case .captureFullscreen: captureFullScreen()
        case .capturePrevious: capturePrevious()
        case .captureText: Task { await captureText() }
        case .scrolling: Task { await scrollingCapture() }
        case .selfTimer: Task { await selfTimer() }
        case .record: toggleRecording()
        case .drawer: drawer.toggle()
        }
    }

    // MARK: Screenshots

    private var screenUnderMouse: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    private func captureFullScreen() {
        guard let screen = screenUnderMouse else { return }
        Task { await saveArea(screen.frame, on: screen) }
    }

    private func capturePrevious() {
        guard let last = lastArea,
              let screen = NSScreen.screens.first(where: { Capture.displayID(of: $0) == last.display }) else {
            return perform(.captureArea)
        }
        Task { await saveArea(last.rect, on: screen) }
    }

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

    private func selfTimer() async {
        guard case .area(let rect, let screen) = await SelectionOverlay.pick(mode: .area, allowWindow: false),
              await HUD.countdown(settings.selfTimerSeconds, on: screen) else { return }
        try? await Task.sleep(for: .milliseconds(150))   // let the countdown panel fade
        await saveArea(rect, on: screen)
    }

    private func captureText() async {
        guard case .area(let rect, let screen) = await SelectionOverlay.pick(mode: .area, allowWindow: false) else { return }
        do {
            let text = try await TextRecognizer.recognize(try await Capture.area(rect, on: screen))
            guard !text.isEmpty else { return HUD.toast("No text found", symbol: "text.magnifyingglass") }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let lines = text.split(separator: "\n").count
            HUD.toast("Copied \(lines) line\(lines == 1 ? "" : "s") of text", symbol: "text.viewfinder")
        } catch { show(error) }
    }

    private func scrollingCapture() async {
        guard !isScrolling,
              case .area(let rect, let screen) = await SelectionOverlay.pick(mode: .area, allowWindow: false) else { return }
        isScrolling = true
        defer { isScrolling = false }
        let capture = ScrollingCapture(rect: rect, screen: screen)
        guard let image = await capture.run() else { return }
        do { try await save(image, scale: screen.backingScaleFactor) } catch { show(error) }
    }

    private func saveArea(_ rect: CGRect, on screen: NSScreen) async {
        lastArea = (rect, Capture.displayID(of: screen))
        do { try await save(try await Capture.area(rect, on: screen), scale: screen.backingScaleFactor) }
        catch { show(error) }
    }

    private func save(_ image: CGImage, scale: CGFloat) async throws {
        let url = Library.newURL(ext: "png")
        try await Library.writePNG(image, scale: scale, to: url)
        if settings.autoCopy { Library.copyToPasteboard(url, isVideo: false) }
        added(url, isVideo: false)
        if settings.openEditorAfterCapture { EditorWindows.shared.open(url) }
    }

    // MARK: Recording

    func toggleRecording() {
        Task {
            if recorder.isRecording { return await recorder.stop() }
            guard case .area(let rect, let screen) = await SelectionOverlay.pick(mode: .area, allowWindow: false) else { return }
            if settings.recordCountdown, !(await HUD.countdown(3, on: screen)) { return }

            var including: Set<CGWindowID> = []
            if settings.highlightClicks {
                let c = ClickHighlighter(screen: screen)
                c.start()
                clicks = c
                including.insert(c.windowID)
            }
            if settings.showWebcam, let cam = await WebcamBubble(near: rect) {
                cam.show()
                webcam = cam
                including.insert(cam.windowID)
            }
            if !including.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }  // so they're listed as on-screen
            do {
                try await recorder.start(rect: rect, on: screen, systemAudio: settings.recordSystemAudio,
                                         microphone: settings.recordMicrophone, including: including)
            } catch {
                closeRecordingOverlays()
                show(error)
            }
        }
    }

    private func closeRecordingOverlays() {
        clicks?.stop(); clicks = nil
        webcam?.close(); webcam = nil
    }

    // MARK: Drawer & files

    func toggleDrawer() { drawer.toggle() }

    func openFolder() { NSWorkspace.shared.open(Library.folder) }

    private func open(_ item: DrawerItem) {
        if item.isVideo { VideoEditors.shared.open(item.url) }
        else if item.url.pathExtension.lowercased() == "png" { EditorWindows.shared.open(item.url) }
        else { NSWorkspace.shared.open(item.url) }
    }

    private func added(_ url: URL, isVideo: Bool) {
        store.add(url, isVideo: isVideo)
        if settings.showDrawerAfterCapture { drawer.show() }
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
