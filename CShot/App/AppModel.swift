import AppKit
import ScreenCaptureKit

@Observable
final class AppModel {
    // Settings first: it opens the save folder's security scope, which the store needs to find its files.
    @ObservationIgnored private let settings = Settings.shared
    let store = DrawerStore()
    let recorder = Recorder()
    let updater = Updater()
    @ObservationIgnored private lazy var drawer = DrawerPanel(store: store, actions: DrawerActions(
        open: { [weak self] in self?.open($0) },
        copy: { [weak self] item in Task { await self?.copy(item) } },
        pin: { PinWindows.shared.pin($0.url) },
        share: { [weak self] in self?.share($0) },
        cancelShare: { [weak self] in self?.uploads[$0.url]?.cancel() },
        unshare: { [weak self] item in Task { await self?.unshare(item) } }))
    @ObservationIgnored private var lastArea: (rect: CGRect, display: CGDirectDisplayID)?
    @ObservationIgnored private var isScrolling = false
    @ObservationIgnored private var isStartingRecording = false
    @ObservationIgnored private var uploads: [URL: Task<Void, Never>] = [:]

    init() {
        recorder.onFinish = { [weak self] url, zoom in
            self?.added(url)
            if zoom, Settings.shared.editZoomRecordings { VideoEditors.shared.open(url) }
        }
        recorder.onError = { [weak self] in self?.show($0) }
        EditorWindows.shared.onSaved = { [weak self] url in self?.editorSaved(url) }
        VideoEditors.shared.onExported = { [weak self] in self?.added($0) }
        Task { [weak self] in
            for await _ in Observations({ Settings.shared.shortcuts }) { self?.registerHotKeys() }
        }
        DispatchQueue.main.async { [self] in
            if OnboardingWindow.shared.shouldShowAtLaunch { showGuide() }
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
        case .captureFullscreen:
            if let screen = NSScreen.underMouse { Task { await saveArea(screen.frame, on: screen) } }
        case .capturePrevious: capturePrevious()
        case .captureText: Task { await captureText() }
        case .scrolling: Task { await scrollingCapture() }
        case .selfTimer: Task { await selfTimer() }
        case .record: Task { await toggleRecording(zoom: false) }
        case .recordZoom: Task { await toggleRecording(zoom: true) }
        case .drawer: drawer.toggle()
        }
    }

    // MARK: Screenshots

    /// The displays as they are when the shortcut is pressed, so what's open under the mouse is still there to select.
    private func freeze() async -> [CGDirectDisplayID: CGImage] { await Capture.displays(hidingDesktopIcons: settings.hideDesktopIcons) }

    /// On the live screen.
    private func pickArea() async -> (rect: CGRect, screen: NSScreen)? {
        guard case .area(let rect, let screen, _) = await SelectionOverlay.pick(mode: .area, allowWindow: false) else { return nil }
        return (rect, screen)
    }

    private func capturePrevious() {
        guard let last = lastArea,
              let screen = NSScreen.screens.first(where: { Capture.displayID(of: $0) == last.display }) else {
            return perform(.captureArea)
        }
        Task { await saveArea(last.rect, on: screen) }
    }

    private func pickAndCapture(_ mode: SelectionOverlay.Mode) async {
        switch await SelectionOverlay.pick(mode: mode, frozen: freeze) {
        case .area(let rect, let screen, let image): await saveArea(rect, on: screen, frozen: image)
        case .window(let window):
            do {
                let (image, scale) = try await Capture.window(window)
                try await save(image, scale: scale)
            } catch { show(error) }
        case nil: break
        }
    }

    private func selfTimer() async {
        // The countdown panel is CleanerShot's own window, so it's excluded from the capture: no settle delay needed.
        guard let (rect, screen) = await pickArea(), await HUD.countdown(settings.selfTimerSeconds, on: screen) else { return }
        await saveArea(rect, on: screen)
    }

    private func captureText() async {
        guard case .area(let rect, let screen, let frozen) = await SelectionOverlay.pick(mode: .area, allowWindow: false, frozen: freeze) else { return }
        do {
            let image = if let frozen { frozen } else { try await Capture.area(rect, on: screen, hidingDesktopIcons: settings.hideDesktopIcons) }
            let text = try await TextRecognizer.recognize(image)
            guard !text.isEmpty else { return HUD.toast("No text found", symbol: "text.magnifyingglass") }
            Library.copyText(text)
            let lines = text.split(separator: "\n").count
            HUD.toast("Copied \(lines) line\(lines == 1 ? "" : "s") of text", symbol: "text.viewfinder")
        } catch { show(error) }
    }

    private func scrollingCapture() async {
        guard !isScrolling, let (rect, screen) = await pickArea() else { return }
        isScrolling = true
        defer { isScrolling = false }
        let capture = ScrollingCapture(rect: rect, screen: screen, hidingDesktopIcons: settings.hideDesktopIcons)
        guard let image = await capture.run() else { return }
        do { try await save(image, scale: screen.backingScaleFactor) } catch { show(error) }
    }

    private func saveArea(_ rect: CGRect, on screen: NSScreen, frozen: CGImage? = nil) async {
        lastArea = (rect, Capture.displayID(of: screen))
        do {
            let image = if let frozen { frozen } else { try await Capture.area(rect, on: screen, hidingDesktopIcons: settings.hideDesktopIcons) }
            try await save(image, scale: screen.backingScaleFactor)
        } catch { show(error) }
    }

    private func save(_ image: CGImage, scale: CGFloat) async throws {
        if settings.shutterSound { Shutter.play() }
        let url = Library.newURL(ext: "png")
        let png = try await Library.writePNG(image, scale: scale, to: url)
        if settings.autoCopy { Library.copyToPasteboard(url, data: png) }
        added(url)
        if settings.openEditorAfterCapture { EditorWindows.shared.open(url) }
    }

    // MARK: Recording

    private func toggleRecording(zoom: Bool) async {
        if recorder.isRecording { return await recorder.stop() }
        guard !isStartingRecording else { return }
        isStartingRecording = true
        defer { isStartingRecording = false }
        guard let (rect, screen) = await pickArea() else { return }
        if settings.recordCountdown, !(await HUD.countdown(3, on: screen)) { return }

        var overlays: [RecordingOverlay] = []
        if settings.highlightClicks {
            let clicks = ClickHighlighter(screen: screen)
            clicks.show()
            overlays.append(clicks)
        }
        if settings.showWebcam, let cam = await WebcamBubble(near: rect, webcam: settings.preferredWebcam,
                                                             style: settings.videoEffects.webcam, separate: zoom) {
            cam.show()
            overlays.append(cam)
        }
        do {
            try await recorder.start(rect: rect, on: screen, systemAudio: settings.recordSystemAudio,
                                     microphone: settings.recordMicrophone, hidingDesktopIcons: settings.hideDesktopIcons,
                                     zoom: zoom, overlays: overlays)
        } catch { show(error) }
    }

    // MARK: Drawer & files

    func openFolder() { NSWorkspace.shared.open(Library.folder) }

    private func copy(_ item: DrawerItem) async {
        await Library.copy(item.url, isVideo: item.isVideo)
        if settings.removeAfterCopy { store.remove(item) }
    }

    // MARK: Sharing

    /// Copies the capture's link, uploading it first if needed. Opens the setup guide when sharing isn't set up.
    private func share(_ item: DrawerItem) {
        let account = ShareAccount.shared
        guard account.isConfigured else { return SharingSetupWindow.shared.show() }
        if let link = item.link, (item.linkExpires ?? .distantFuture) > .now { return copyLink(link, of: item) }
        guard uploads[item.url] == nil else { return }   // already uploading
        HUD.toast("Uploading…", symbol: "icloud.and.arrow.up")
        let url = item.url, store = store, days = settings.shareExpiryDays
        store.uploads[url] = 0
        uploads[url] = Task {
            do {
                let link = try await account.upload(url, expiresInDays: days) { done in
                    // Late news from a finished upload must not bring its bar back.
                    Task { @MainActor in if store.uploads[url] != nil { store.uploads[url] = done } }
                }
                store.setLink(link, expires: days > 0 ? .now.addingTimeInterval(Double(days) * 86_400) : nil, for: url)
                copyLink(link, of: item)
            } catch { if !Task.isCancelled { show(error) } }
            store.uploads[url] = nil
            uploads[url] = nil
        }
    }

    private func unshare(_ item: DrawerItem) async {
        guard let link = item.link else { return }
        do {
            try await ShareAccount.shared.delete(link)
            store.setLink(nil, for: item.url)
            HUD.toast("Shared link deleted", symbol: "link.badge.plus")
        } catch { show(error) }
    }

    private func copyLink(_ link: URL, of item: DrawerItem) {
        Library.copyText(link.absoluteString)
        HUD.toast("Link copied", symbol: "link")
        if settings.removeAfterShare { store.remove(item) }
    }

    private func open(_ item: DrawerItem) {
        switch item.openKind {
        case .trim: VideoEditors.shared.open(item.url)
        case .annotate: EditorWindows.shared.open(item.url)
        case .external: NSWorkspace.shared.open(item.url)
        }
    }

    /// After saving in the editor: refresh the card, show the drawer and shrink the editor into it.
    private func editorSaved(_ url: URL) {
        store.add(url)
        drawer.show(hidingAfter: settings.drawerHideSeconds)
        EditorWindows.shared.close(url, into: drawer.isVisible ? drawer.frame : nil)
    }

    private func added(_ url: URL) {
        store.add(url)
        if settings.showDrawerAfterCapture { drawer.show(hidingAfter: settings.drawerHideSeconds) }
    }

    private func show(_ error: Error) {
        let alert = NSAlert(error: error)
        let denied = (error as NSError).domain == SCStreamErrorDomain
            && (error as NSError).code == SCStreamError.userDeclined.rawValue
        if denied {
            alert.messageText = "CleanerShot needs Screen Recording permission"
            alert.informativeText = "Allow CleanerShot in System Settings › Privacy & Security › Screen & System Audio Recording."
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Cancel")
        }
        let micDenied = error as? CaptureError == .microphoneDenied
        if micDenied {
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Cancel")
        }
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if denied { SystemSettings.open(.screenRecording) } else if micDenied { SystemSettings.open(.microphone) }
    }
}
