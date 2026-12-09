import SwiftUI
import AVFoundation
import Carbon.HIToolbox

struct SettingsView: View {
    @Bindable var settings = Settings.shared
    @Bindable var model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var pane = Pane.general

    private enum Pane: String, CaseIterable {
        case general = "General", shortcuts = "Shortcuts", recording = "Recording", zoom = "Zoom", webcam = "Webcam", subtitles = "Subtitles", sharing = "Sharing"

        var icon: (symbol: String, color: Color) {
            switch self {
            case .general: ("gearshape.fill", .gray)
            case .shortcuts: ("keyboard.fill", .indigo)
            case .recording: ("record.circle", .red)
            case .zoom: ("plus.magnifyingglass", .blue)
            case .webcam: ("web.camera.fill", .green)
            case .subtitles: ("captions.bubble.fill", .orange)
            case .sharing: ("link", .teal)
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, id: \.self, selection: Binding(get: { pane }, set: { pane = $0 ?? pane })) { pane in
                Label {
                    Text(pane.rawValue)
                } icon: {
                    Image(systemName: pane.icon.symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(pane.icon.color.gradient, in: .rect(cornerRadius: 5))
                }
            }
            .navigationSplitViewColumnWidth(180)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch pane {
                case .general: general
                case .shortcuts: shortcuts
                case .recording: recording
                case .zoom: zoom
                case .webcam: webcam
                case .subtitles: SubtitleSettings()
                case .sharing: sharing
                }
            }
            .navigationTitle(pane.rawValue)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismissWindow(id: "settings") }.keyboardShortcut(.cancelAction)   // Esc; Return belongs to the text fields
                }
            }
        }
        .frame(width: 720, height: 520)
        .background(FloatingWindow())   // like a dialog: in front until it's closed
    }

    private var general: some View {
        Form {
            Section("Save captures to") {
                HStack {
                    Image(systemName: "folder")
                    Text(settings.saveFolder.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Change…") { settings.chooseSaveFolder() }
                    if settings.saveFolder != Settings.defaultFolder {
                        Button("Reset") { settings.resetSaveFolder() }
                    }
                }
            }
            Section("After capture") {
                Toggle("Copy screenshot to clipboard", isOn: $settings.autoCopy)
                Toggle("Show in drawer", isOn: $settings.showDrawerAfterCapture)
                Picker("Hide drawer", selection: $settings.drawerHideSeconds) {
                    Text("Never").tag(0)
                    ForEach([5, 10, 30], id: \.self) { Text("After \($0) seconds").tag($0) }
                }
                Toggle("Open annotation editor", isOn: $settings.openEditorAfterCapture)
            }
            Section("Remove from drawer after") {
                Toggle("Copying the capture", isOn: $settings.removeAfterCopy)
                Toggle("Copying its share link", isOn: $settings.removeAfterShare)
            }
            Section("Capture") {
                Toggle("Play camera shutter sound", isOn: $settings.shutterSound)
                    .onChange(of: settings.shutterSound) { if settings.shutterSound { Shutter.play() } }
                Toggle("Hide desktop icons", isOn: $settings.hideDesktopIcons)
                Picker("Self-timer", selection: $settings.selfTimerSeconds) {
                    ForEach([3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }
            Section {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                @Bindable var updater = model.updater
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
            }
        }
        .formStyle(.grouped)
    }

    private var recording: some View {
        Form {
            Section("Audio") {
                Toggle("Record system audio", isOn: $settings.recordSystemAudio)
                Toggle("Record microphone", isOn: $settings.recordMicrophone)
            }
            Section("Overlays") {
                Toggle("Highlight mouse clicks", isOn: $settings.highlightClicks)
            }
            Section {
                Toggle("3-second countdown before recording", isOn: $settings.recordCountdown)
            }
        }
        .formStyle(.grouped)
        .disabled(model.recorder.isRecording)
    }

    private var zoom: some View {
        Form {
            Section {
                ZoomOptions(effects: $settings.videoEffects)
            } header: {
                Text("Record with Zoom & Focus")
            } footer: {
                Text("You can change all of this for a recording afterwards, in the video editor.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                PointerOptions(style: $settings.videoEffects.cursor)
            } footer: {
                Text("The editor draws the pointer itself: smooth, and sharp when zoomed in. The recording keeps its normal pointer for copying and sharing as it is.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section { VideoBackgroundOptions(effects: $settings.videoEffects) }
            Section { Toggle("Open the video editor when a recording ends", isOn: $settings.editZoomRecordings) }
        }
        .formStyle(.grouped)
    }

    private var webcam: some View {
        Form {
            Section {
                Toggle("Show webcam in recordings", isOn: $settings.showWebcam)
                WebcamPicker(preferred: $settings.preferredWebcam)
            }
            Section("Look") { WebcamOptions(style: $settings.videoEffects.webcam) }
            Section {
                WebcamZoomPicker(style: $settings.videoEffects.webcam)
            } header: {
                Text("Record with Zoom & Focus")
            } footer: {
                Text("Here the webcam is saved as its own file next to the recording, so it stays in its corner while the screen zooms. In a normal recording, drag the webcam anywhere you like.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .disabled(model.recorder.isRecording)
    }

    private var sharing: some View {
        let account = ShareAccount.shared
        return Form {
            Section {
                if account.needsReconnect, let endpoint = account.endpoint {
                    Label("This Mac can't read its upload secret for \(endpoint.host() ?? "your Worker"), so it needs to reconnect. Your links keep working.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    HStack {
                        Button("Reconnect…") { SharingSetupWindow.shared.show() }
                        Spacer()
                        Button("Disconnect", role: .destructive) { account.disconnect() }
                    }
                } else if let endpoint = account.endpoint {
                    LabeledContent("Links open on") {
                        Text(endpoint.host() ?? endpoint.absoluteString).textSelection(.enabled)
                    }
                    ShareLiveStatusView(host: endpoint.host() ?? endpoint.absoluteString)
                    LabeledContent("Other Macs") {
                        Button("Copy Setup Code") {
                            if let code = account.setupCode {
                                Library.copyText(code, secret: true)
                                HUD.toast("Setup code copied", symbol: "key")
                            }
                        }
                    }
                    HStack {
                        Button("Set Up Again…") { SharingSetupWindow.shared.show() }
                        Spacer()
                        Button("Disconnect", role: .destructive) { account.disconnect() }
                    }
                } else {
                    LabeledContent("Not set up") {
                        Button("Set Up Sharing…") { SharingSetupWindow.shared.show() }
                    }
                }
            } footer: {
                Text("Links are served by a Worker and R2 bucket in your own Cloudflare account, on your own domain. To use it on another Mac, paste the setup code into that Mac's sharing setup. The code contains your upload secret, so treat it like a password.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("New links expire", selection: $settings.shareExpiryDays) {
                    Text("Never").tag(0)
                    Text("After 1 day").tag(1)
                    Text("After 7 days").tag(7)
                    Text("After 30 days").tag(30)
                }
            } footer: {
                Text("Expired links stop working right away and are deleted from your bucket within a day. Delete a link any time from the drawer card's menu.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var shortcuts: some View {
        Form {
            Section { NativeShortcutsCard() }
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        if let s = settings.shortcuts[action], HotKeys.shared.unavailable.contains(s) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .help("Another app is using this shortcut")
                                .accessibilityLabel("Another app is using this shortcut")
                        }
                        ShortcutRecorder(shortcut: Binding(
                            get: { settings.shortcuts[action] },
                            set: { settings.assign([(action, $0)]) }))
                    }
                }
            } footer: {
                Text("Click a shortcut, then press a new key combination. Include ⌘, ⌥ or ⌃.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Restore Defaults") {
                settings.shortcuts = HotKeyAction.defaultShortcuts
            }
        }
        .formStyle(.grouped)
    }
}

/// Keeps its window above others. SwiftUI's own `.windowLevel(.floating)` is so high that file panels open behind it.
private struct FloatingWindow: NSViewRepresentable {
    final class View: NSView {
        override func viewDidMoveToWindow() { window?.level = .floating }
    }
    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) {}
}

/// Click to record a new key combination; Delete clears it, Esc cancels.
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Type shortcut…" : (shortcut?.display ?? "None")) {
            recording ? stop() : start()
        }
        .buttonStyle(.bordered)
        .frame(minWidth: 110)
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        HotKeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Escape: stop()
            case kVK_Delete, kVK_ForwardDelete: shortcut = nil; stop()
            default:
                guard let s = Shortcut(event: event) else { return nil }
                shortcut = s
                stop()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { HotKeys.shared.resume() }
        recording = false
    }
}

/// Which camera to record with. Follows cameras being plugged in and out.
private struct WebcamPicker: View {
    @Binding var preferred: Webcam?
    @State private var connected = Webcam.connected

    var body: some View {
        let match = preferred?.match(in: connected)
        Picker("Preferred camera", selection: Binding { match ?? preferred } set: { preferred = $0 }) {
            Text("Automatic").tag(Webcam?.none)
            ForEach(connected, id: \.id) { Text($0.name).tag(Optional($0)) }
            if let preferred, match == nil { Text("\(preferred.name) (not connected)").tag(Optional(preferred)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
            .merge(with: NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification))
            .receive(on: DispatchQueue.main)) { _ in connected = Webcam.connected }
    }
}
