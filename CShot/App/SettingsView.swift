import SwiftUI
import Carbon.HIToolbox

struct SettingsView: View {
    @Bindable var settings = Settings.shared
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { general }
            Tab("Recording", systemImage: "record.circle") { recording }
            Tab("Shortcuts", systemImage: "keyboard") { shortcuts }
        }
        .frame(width: 480, height: 400)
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
                Toggle("Open annotation editor", isOn: $settings.openEditorAfterCapture)
            }
            Section("Capture") {
                Toggle("Hide desktop icons", isOn: $settings.hideDesktopIcons)
                Picker("Self-timer", selection: $settings.selfTimerSeconds) {
                    ForEach([3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }
            Section {
                Toggle("Launch at login", isOn: $model.launchAtLogin)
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
                Toggle("Show webcam", isOn: $settings.showWebcam)
                Toggle("Highlight mouse clicks", isOn: $settings.highlightClicks)
            }
            Section {
                Toggle("3-second countdown before recording", isOn: $settings.recordCountdown)
            }
        }
        .formStyle(.grouped)
        .disabled(model.recorder.isRecording)
    }

    private var shortcuts: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        ShortcutRecorder(shortcut: Binding(
                            get: { settings.shortcuts[action] },
                            set: { settings.shortcuts[action] = $0 }))
                    }
                }
            } footer: {
                Text("Click a shortcut, then press a new key combination. Include ⌘, ⌥ or ⌃.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Restore Defaults") {
                settings.shortcuts = Dictionary(uniqueKeysWithValues: HotKeyAction.allCases.compactMap { a in a.defaultShortcut.map { (a, $0) } })
            }
        }
        .formStyle(.grouped)
    }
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
                let f = event.modifierFlags
                var mods = 0
                if f.contains(.command) { mods |= cmdKey }
                if f.contains(.option) { mods |= optionKey }
                if f.contains(.control) { mods |= controlKey }
                if f.contains(.shift) { mods |= shiftKey }
                guard mods & (cmdKey | optionKey | controlKey) != 0 else { return nil }
                let key = (event.charactersIgnoringModifiers ?? "?").uppercased()
                shortcut = Shortcut(keyCode: Int(event.keyCode), modifiers: mods, key: key)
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
