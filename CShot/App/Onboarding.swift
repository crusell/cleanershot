import AppKit
import AVFoundation
import SwiftUI

/// Live permission state for the guide. Screen Recording is polled because macOS gives no callback.
@Observable
final class Permissions {
    enum State { case granted, denied, notAsked }

    private(set) var screen = CGPreflightScreenCaptureAccess()
    private(set) var microphone = Permissions.state(.audio)
    private(set) var camera = Permissions.state(.video)
    /// True once the user has been sent to grant Screen Recording; macOS often needs a relaunch to apply it.
    private(set) var screenRequested = false
    @ObservationIgnored private var timer: Timer?

    func startPolling() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopPolling() { timer?.invalidate(); timer = nil }

    /// Assigns only on change, so polling doesn't re-render the guide every second.
    func refresh() {
        let s = CGPreflightScreenCaptureAccess(), m = Self.state(.audio), c = Self.state(.video)
        if s != screen { screen = s }
        if m != microphone { microphone = m }
        if c != camera { camera = c }
    }

    func requestScreen() {
        screenRequested = true
        // Adds CleanerShot to the list and shows the system prompt the first time; afterwards opens Settings.
        if !CGRequestScreenCaptureAccess() { SystemSettings.open(.screenRecording) }
    }

    func request(_ media: AVMediaType) {
        if Self.state(media) == .denied { return SystemSettings.open(media == .audio ? .microphone : .camera) }
        Task {
            _ = await AVCaptureDevice.requestAccess(for: media)
            refresh()
        }
    }

    private static func state(_ media: AVMediaType) -> State {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

final class OnboardingWindow: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindow()
    private var window: NSWindow?
    private let permissions = Permissions()
    private static let seenKey = "onboardingSeen"

    /// Checked at every launch: first launch, Screen Recording missing, or the microphone / camera turned on
    /// in Settings but not allowed.
    var shouldShowAtLaunch: Bool {
        let settings = Settings.shared
        return !UserDefaults.standard.bool(forKey: Self.seenKey) || !CGPreflightScreenCaptureAccess()
            || (settings.recordMicrophone && AVCaptureDevice.authorizationStatus(for: .audio) != .authorized)
            || (settings.showWebcam && AVCaptureDevice.authorizationStatus(for: .video) != .authorized)
    }

    func show(model: AppModel) {
        NSApp.activate()
        permissions.refresh()
        permissions.startPolling()
        if let window { return window.present() }
        // performClose goes through windowShouldClose, so Done / Later / Try a Capture count as finishing the guide.
        let view = OnboardingView(permissions: permissions, model: model) { [weak self] in self?.window?.performClose(nil) }
        let w = NSWindow.guide(view, size: CGSize(width: 500, height: 560), delegate: self)
        (w.contentView as? NSHostingView<OnboardingView>)?.sizingOptions = [.preferredContentSize]   // follows the guide's height
        w.center()   // again, at the fitted height
        w.level = .floating   // stays above System Settings while the user grants permissions
        w.present()
        window = w
    }

    /// Only a close by the user marks the guide as seen; quitting to apply a permission must bring it back.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        return true
    }

    func windowWillClose(_ notification: Notification) {
        permissions.stopPolling()
        window = nil
    }
}

private struct OnboardingView: View {
    let permissions: Permissions
    let model: AppModel
    let close: () -> Void
    @Bindable private var settings = Settings.shared


    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.automatic)
        }
        .frame(width: 500)
        .frame(maxHeight: NSWindow.guideMaxHeight)
    }

    private var content: some View {
        VStack(spacing: 14) {
            header
            GlassEffectContainer(spacing: 10) {
                VStack(spacing: 10) {
                    screenRow
                    PermissionRow(symbol: "mic", title: "Microphone", detail: "Optional · narrate recordings",
                                  state: permissions.microphone, optional: true) { permissions.request(.audio) }
                    PermissionRow(symbol: "web.camera", title: "Camera", detail: "Optional · webcam bubble in recordings",
                                  state: permissions.camera, optional: true) { permissions.request(.video) }
                }
            }
            shortcuts
            Toggle("Launch CleanerShot at login", isOn: $settings.launchAtLogin)
                .toggleStyle(.switch)
            footer
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 18)
        .frame(width: 500)
        .animation(.snappy, value: permissions.screen)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image("Logo").resizable().interpolation(.high).frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Welcome to CleanerShot").font(.title.bold())
            Text(permissions.screen
                 ? "You're all set. CleanerShot lives in your menu bar."
                 : "One permission and you're ready to capture.")
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
    }

    @ViewBuilder
    private var screenRow: some View {
        PermissionRow(symbol: "rectangle.dashed.badge.record", title: "Screen & System Audio Recording",
                      detail: permissions.screen ? "Granted" : "Required for screenshots and recordings",
                      state: permissions.screen ? .granted : (permissions.screenRequested ? .denied : .notAsked),
                      optional: false, highlight: !permissions.screen) { permissions.requestScreen() }
        if permissions.screenRequested && !permissions.screen {
            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text("Turned it on in System Settings? macOS applies it after CleanerShot restarts.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Relaunch CleanerShot") { Permissions.relaunch() }.buttonStyle(.glassProminent)
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var shortcuts: some View {
        let actions: [HotKeyAction] = [.captureArea, .captureWindow, .captureFullscreen, .record, .scrolling, .captureText]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Shortcuts").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(0..<3) { row in
                    GridRow {
                        ForEach(0..<2) { col in
                            let a = actions[row * 2 + col]
                            HStack {
                                Text(a.title)
                                Spacer()
                                KeyCap(settings.shortcuts[a]?.display ?? "—")
                            }
                        }
                    }
                }
            }
            .font(.callout)
            Text("Change them anytime in Settings. While selecting: Space switches area/window, Esc cancels.")
                .font(.caption).foregroundStyle(.secondary)
            NativeShortcutsCard()
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Try a Capture") {
                close()
                model.perform(.captureArea)
            }
            .buttonStyle(.glass)
            .disabled(!permissions.screen)
            Button(permissions.screen ? "Done" : "Later") { close() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let detail: String
    let state: Permissions.State
    let optional: Bool
    var highlight = false
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 28)
                .foregroundStyle(state == .granted ? .green : (highlight ? Color.accentColor : .secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            switch state {
            case .granted:
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly).font(.title3).foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("\(title) granted")
            case .notAsked:
                if highlight {
                    Button("Grant Access", action: action).buttonStyle(.glassProminent)
                } else {
                    Button(optional ? "Allow" : "Grant Access", action: action).buttonStyle(.glass)
                }
            case .denied:
                Button("Open Settings", action: action).buttonStyle(.glass)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .glassEffect(highlight ? .regular.tint(.accentColor.opacity(0.12)) : .regular, in: .rect(cornerRadius: 16))
    }
}
