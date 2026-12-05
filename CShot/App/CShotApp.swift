import SwiftUI

@main
struct CShotApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra("CShot", systemImage: model.recorder.isRecording ? "record.circle.fill" : "camera.viewfinder") {
            MenuContent(model: model)
        }
    }
}

private struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Button("Capture Area") { model.captureArea() }
            .keyboardShortcut("4", modifiers: [.command, .shift, .option])
        Button("Capture Window") { model.captureWindow() }
            .keyboardShortcut("5", modifiers: [.command, .shift, .option])
        Button("Capture Fullscreen") { model.captureFullScreen() }
            .keyboardShortcut("3", modifiers: [.command, .shift, .option])
        Divider()
        Button(model.recorder.isRecording ? "Stop Recording" : "Record Screen") { model.toggleRecording() }
            .keyboardShortcut("6", modifiers: [.command, .shift, .option])
        Toggle("Record System Audio", isOn: $model.recordSystemAudio)
        Toggle("Record Microphone", isOn: $model.recordMicrophone)
        Divider()
        Button("Show/Hide Drawer") { model.toggleDrawer() }
            .keyboardShortcut("d", modifiers: [.command, .shift, .option])
        Button("Open CShot Folder") { model.openFolder() }
        Toggle("Launch at Login", isOn: $model.launchAtLogin)
        Divider()
        Button("Quit CShot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
