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

        Window("About CleanerShot", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)

        Window("CleanerShot Settings", id: "settings") {
            SettingsView(model: model)
                .windowMinimizeBehavior(.disabled)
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
            item(.record, title: "Stop Recording", symbol: "stop.circle")
            Divider()
        }
        ForEach([HotKeyAction.captureArea, .captureWindow, .captureFullscreen, .capturePrevious, .scrolling, .selfTimer, .captureText]) {
            item($0)
        }
        Divider()
        if !model.recorder.isRecording {
            item(.record)
            item(.recordZoom)
        }
        Toggle("Record System Audio", isOn: $settings.recordSystemAudio).disabled(model.recorder.isRecording)
        Toggle("Record Microphone", isOn: $settings.recordMicrophone).disabled(model.recorder.isRecording)
        Toggle("Show Webcam", isOn: $settings.showWebcam).disabled(model.recorder.isRecording)
        Divider()
        item(.drawer)
        Button("Open CleanerShot Folder", systemImage: "folder") { model.openFolder() }
        Button("Settings…", systemImage: "gearshape") {
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Button("Welcome Guide…", systemImage: "sparkles") { model.showGuide() }
        Button("Check for Updates…", systemImage: "arrow.down.circle") { model.updater.check() }
        Button("About CleanerShot", systemImage: "info.circle") {
            openWindow(id: "about")
            NSApp.activate()
        }
        Divider()
        Button("Quit CleanerShot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    @ViewBuilder
    private func item(_ action: HotKeyAction, title: String? = nil, symbol: String? = nil) -> some View {
        let b = Button(title ?? action.title, systemImage: symbol ?? action.symbol) { model.perform(action) }
            .badge(action.isBeta ? Text("Beta") : nil)
        if let s = settings.shortcuts[action], let key = s.key.lowercased().first {
            b.keyboardShortcut(KeyEquivalent(key), modifiers: s.eventModifiers)
        } else {
            b
        }
    }
}
