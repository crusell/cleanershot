import SwiftUI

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
    }
}

private struct MenuContent: View {
    @Bindable var model: AppModel

    private let mods: EventModifiers = [.command, .shift, .option]

    var body: some View {
        if model.recorder.isRecording {
            Button("Stop Recording", systemImage: "stop.circle") { model.toggleRecording() }
                .keyboardShortcut("6", modifiers: mods)
            Divider()
        }
        Button("Capture Area", systemImage: "rectangle.dashed") { model.captureArea() }
            .keyboardShortcut("4", modifiers: mods)
        Button("Capture Window", systemImage: "macwindow") { model.captureWindow() }
            .keyboardShortcut("5", modifiers: mods)
        Button("Capture Fullscreen", systemImage: "display") { model.captureFullScreen() }
            .keyboardShortcut("3", modifiers: mods)
        Divider()
        if !model.recorder.isRecording {
            Button("Record Screen", systemImage: "record.circle") { model.toggleRecording() }
                .keyboardShortcut("6", modifiers: mods)
        }
        Toggle("Record System Audio", isOn: $model.recordSystemAudio).disabled(model.recorder.isRecording)
        Toggle("Record Microphone", isOn: $model.recordMicrophone).disabled(model.recorder.isRecording)
        Divider()
        Button("Show/Hide Drawer", systemImage: "square.stack") { model.toggleDrawer() }
            .keyboardShortcut("d", modifiers: mods)
        Button("Open CShot Folder", systemImage: "folder") { model.openFolder() }
        Toggle("Launch at Login", isOn: $model.launchAtLogin)
        Divider()
        Button("Quit CShot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
