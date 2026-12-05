import SwiftUI
import Carbon.HIToolbox

@main
struct CShotApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            if let elapsed = model.recorder.elapsed {
                HStack(spacing: 4) {
                    Image(systemName: "record.circle.fill")
                    Text(elapsed.formatted(.time(pattern: .minuteSecond)))
                }
            } else {
                Image(systemName: "camera.viewfinder")
            }
        }

        Window("CShot Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

private struct MenuContent: View {
    @Bindable var model: AppModel
    @Bindable private var settings = Settings.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.recorder.isRecording {
            item(.record, "Stop Recording", "stop.circle")
            Divider()
        }
        item(.captureArea, "Capture Area", "rectangle.dashed")
        item(.captureWindow, "Capture Window", "macwindow")
        item(.captureFullscreen, "Capture Fullscreen", "display")
        item(.capturePrevious, "Capture Previous Area", "arrow.counterclockwise")
        item(.scrolling, "Scrolling Capture", "arrow.up.and.down.text.horizontal")
        item(.selfTimer, "Self-Timer", "timer")
        item(.captureText, "Capture Text", "text.viewfinder")
        Divider()
        if !model.recorder.isRecording {
            item(.record, "Record Screen", "record.circle")
        }
        Toggle("Record System Audio", isOn: $settings.recordSystemAudio).disabled(model.recorder.isRecording)
        Toggle("Record Microphone", isOn: $settings.recordMicrophone).disabled(model.recorder.isRecording)
        Toggle("Show Webcam", isOn: $settings.showWebcam).disabled(model.recorder.isRecording)
        Divider()
        item(.drawer, "Show/Hide Drawer", "square.stack")
        Button("Open CShot Folder", systemImage: "folder") { model.openFolder() }
        Button("Settings…", systemImage: "gearshape") {
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Button("Welcome Guide…", systemImage: "sparkles") { model.showGuide() }
        Divider()
        Button("Quit CShot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    @ViewBuilder
    private func item(_ action: HotKeyAction, _ title: String, _ symbol: String) -> some View {
        let b = Button(title, systemImage: symbol) { model.perform(action) }
        if let s = model.settings.shortcuts[action], let key = s.key.lowercased().first {
            b.keyboardShortcut(KeyEquivalent(key), modifiers: s.eventModifiers)
        } else {
            b
        }
    }
}

extension Shortcut {
    var eventModifiers: SwiftUI.EventModifiers {
        var m: SwiftUI.EventModifiers = []
        if modifiers & cmdKey != 0 { m.insert(.command) }
        if modifiers & optionKey != 0 { m.insert(.option) }
        if modifiers & shiftKey != 0 { m.insert(.shift) }
        if modifiers & controlKey != 0 { m.insert(.control) }
        return m
    }
}
