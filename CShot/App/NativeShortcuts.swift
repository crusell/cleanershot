import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Lets CShot take over macOS's own screenshot shortcuts (⇧⌘3, ⇧⌘4, ⇧⌘5).
/// macOS keeps those for itself while they're on, and a sandboxed app can't turn them off, so the user does
/// that in System Settings; CShot watches for it and then switches its shortcuts.
@Observable
final class NativeShortcuts {
    /// What the native combinations do in CShot.
    static let mapping: [(action: HotKeyAction, shortcut: Shortcut, replaces: String)] = [
        (.captureFullscreen, Shortcut(keyCode: kVK_ANSI_3, modifiers: shiftKey | cmdKey, key: "3"), "Save picture of screen"),
        (.captureArea, Shortcut(keyCode: kVK_ANSI_4, modifiers: shiftKey | cmdKey, key: "4"), "Save picture of selected area"),
        (.record, Shortcut(keyCode: kVK_ANSI_5, modifiers: shiftKey | cmdKey, key: "5"), "Screenshot and recording options"),
    ]

    /// Symbolic hotkey IDs for the screenshot shortcuts: ⇧⌘3, ⌃⇧⌘3, ⇧⌘4, ⌃⇧⌘4, ⇧⌘5.
    private static let systemIDs = ["28", "29", "30", "31", "184"]

    /// True while macOS still owns any of its screenshot shortcuts.
    private(set) var systemOwnsThem = NativeShortcuts.readSystem()
    @ObservationIgnored private var timer: Timer?

    var inUse: Bool {
        let s = Settings.shared.shortcuts
        return Self.mapping.allSatisfy { s[$0.action] == $0.shortcut }
    }

    /// Re-reads System Settings every 2 s while a view shows this, so the UI updates as soon as the user unticks them.
    func startWatching() {
        guard timer == nil else { return }
        timer = .onMain(every: 2) { [weak self] in self?.refresh() }
    }

    func stopWatching() { timer?.invalidate(); timer = nil }

    func refresh() {
        let owns = Self.readSystem()
        if owns != systemOwnsThem { systemOwnsThem = owns }
    }

    /// Gives the native combinations to CShot, taking them away from any other CShot action.
    func use() {
        var all = Settings.shared.shortcuts
        for (action, shortcut, _) in Self.mapping {
            for (a, s) in all where s == shortcut && a != action { all[a] = nil }
            all[action] = shortcut
        }
        Settings.shared.shortcuts = all
    }

    /// Back to CShot's own ⌥⇧⌘ shortcuts for the three actions.
    func restore() {
        var all = Settings.shared.shortcuts
        for (action, _, _) in Self.mapping { all[action] = action.defaultShortcut }
        Settings.shared.shortcuts = all
    }

    static func openKeyboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    /// Reads `com.apple.symbolichotkeys` (read-only sandbox exception). A missing entry means the default: on.
    private static func readSystem() -> Bool {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        let hotkeys = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any] ?? [:]
        return systemIDs.contains { id in
            guard let entry = hotkeys[id] as? [String: Any], let enabled = entry["enabled"] else { return true }
            return (enabled as? Bool) ?? ((enabled as? Int) ?? 1 != 0)
        }
    }
}

/// "Use ⇧⌘3, ⇧⌘4 and ⇧⌘5" card, shown in the welcome guide and in Settings › Shortcuts.
struct NativeShortcutsCard: View {
    @State private var native = NativeShortcuts()
    @Bindable private var settings = Settings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "command").font(.title2).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the Mac's own screenshot keys").font(.body.weight(.semibold))
                    Text(native.inUse ? "CShot answers ⇧⌘3, ⇧⌘4 and ⇧⌘5 instead of macOS."
                                      : "Make ⇧⌘3, ⇧⌘4 and ⇧⌘5 open CShot instead of macOS's Screenshot.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                status
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(NativeShortcuts.mapping, id: \.action) { m in
                    GridRow {
                        Text(m.shortcut.display).font(.system(.callout, design: .rounded).weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.quaternary, in: .rect(cornerRadius: 5))
                        Text(m.action.title).font(.callout)
                    }
                }
            }
            .padding(.leading, 40)
            if !native.inUse && native.systemOwnsThem { turnOffSteps }
            actions
        }
        .onAppear { native.refresh(); native.startWatching() }
        .onDisappear { native.stopWatching() }
        .animation(.snappy, value: native.systemOwnsThem)
        .animation(.snappy, value: native.inUse)
    }

    @ViewBuilder private var status: some View {
        if native.inUse && !native.systemOwnsThem {
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                .accessibilityLabel("In use")
        } else if native.inUse {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
                .help("macOS turned its screenshot shortcuts back on, so it handles them first")
        }
    }

    private var turnOffSteps: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("First turn off macOS's versions. CShot notices automatically:").font(.callout.weight(.medium))
            Text("1. Open Keyboard Settings, then click **Keyboard Shortcuts…**\n2. Choose **Screenshots** in the sidebar\n3. Untick all the shortcuts there and click **Done**")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 40)
    }

    @ViewBuilder private var actions: some View {
        HStack {
            Spacer()
            if native.inUse {
                if native.systemOwnsThem {
                    Button("Open Keyboard Settings") { NativeShortcuts.openKeyboardSettings() }.buttonStyle(.glass)
                }
                Button("Use CShot's Own Shortcuts") { native.restore() }.buttonStyle(.glass)
            } else if native.systemOwnsThem {
                Button("Open Keyboard Settings") { NativeShortcuts.openKeyboardSettings() }.buttonStyle(.glassProminent)
            } else {
                Button("Use ⇧⌘3, ⇧⌘4 and ⇧⌘5") { native.use() }.buttonStyle(.glassProminent)
            }
        }
    }
}
