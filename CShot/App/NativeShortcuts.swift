import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Lets CleanerShot take over macOS's own screenshot shortcuts (⇧⌘3, ⇧⌘4, ⇧⌘5).
/// macOS keeps those for itself while they're on, and a sandboxed app can't turn them off, so the user does
/// that in System Settings; CleanerShot watches for it and then switches its shortcuts.
@Observable
final class NativeShortcuts {
    /// What the native combinations do in CleanerShot.
    static let mapping: [(action: HotKeyAction, shortcut: Shortcut)] = [
        (.captureFullscreen, Shortcut(keyCode: kVK_ANSI_3, modifiers: shiftKey | cmdKey, key: "3")),
        (.captureArea, Shortcut(keyCode: kVK_ANSI_4, modifiers: shiftKey | cmdKey, key: "4")),
        (.record, Shortcut(keyCode: kVK_ANSI_5, modifiers: shiftKey | cmdKey, key: "5")),
    ]

    /// Symbolic hotkey IDs for the screenshot shortcuts: ⇧⌘3, ⌃⇧⌘3, ⇧⌘4, ⌃⇧⌘4, ⇧⌘5.
    private static let systemIDs = ["28", "29", "30", "31", "184"]

    /// True while macOS still owns any of its screenshot shortcuts.
    private(set) var systemOwnsThem = NativeShortcuts.readSystem()

    var inUse: Bool {
        let s = Settings.shared.shortcuts
        return Self.mapping.allSatisfy { s[$0.action] == $0.shortcut }
    }

    func refresh() {
        let owns = Self.readSystem()
        if owns != systemOwnsThem { systemOwnsThem = owns }
    }

    /// Gives the native combinations to CleanerShot, taking them away from any other CleanerShot action.
    func use() { Settings.shared.assign(Self.mapping.map { ($0.action, $0.shortcut) }) }

    /// Back to CleanerShot's own ⌥⇧⌘ shortcuts for the three actions.
    func restore() { Settings.shared.assign(Self.mapping.map { ($0.action, $0.action.defaultShortcut) }) }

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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "command").font(.title3).foregroundStyle(.tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the Mac's own screenshot keys").font(.body.weight(.semibold))
                    Text(native.inUse ? "CleanerShot answers ⇧⌘3, ⇧⌘4 and ⇧⌘5 instead of macOS."
                                      : "Make ⇧⌘3, ⇧⌘4 and ⇧⌘5 open CleanerShot instead of macOS's Screenshot.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                status
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(NativeShortcuts.mapping, id: \.action) { m in
                    GridRow {
                        KeyCap(m.shortcut.display)
                        Text(m.action.title).font(.callout)
                    }
                }
            }
            .padding(.leading, 34)
            if !native.inUse && native.systemOwnsThem { turnOffSteps }
            actions
        }
        // The user unticks macOS's shortcuts in System Settings, then comes back: re-read on return.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in native.refresh() }
        .animation(.snappy, value: native.systemOwnsThem)
        .animation(.snappy, value: native.inUse)
    }

    @ViewBuilder private var status: some View {
        if native.inUse && !native.systemOwnsThem {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
                .accessibilityLabel("In use")
        } else if native.inUse {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange)
                .help("macOS turned its screenshot shortcuts back on, so it handles them first")
        }
    }

    private var turnOffSteps: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("First turn off macOS's versions. CleanerShot notices automatically:").font(.callout.weight(.medium))
            Text("1. Open Keyboard Settings, then click **Keyboard Shortcuts…**\n2. Choose **Screenshots** in the sidebar\n3. Untick all the shortcuts there and click **Done**")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 34)
    }

    @ViewBuilder private var actions: some View {
        HStack {
            Spacer()
            if native.inUse {
                if native.systemOwnsThem {
                    Button("Open Keyboard Settings") { SystemSettings.open(.keyboard) }.buttonStyle(.glass)
                }
                Button("Use CleanerShot's Own Shortcuts") { native.restore() }.buttonStyle(.glass)
            } else if native.systemOwnsThem {
                Button("Open Keyboard Settings") { SystemSettings.open(.keyboard) }.buttonStyle(.glassProminent)
            } else {
                Button("Use ⇧⌘3, ⇧⌘4 and ⇧⌘5") { native.use() }.buttonStyle(.glassProminent)
            }
        }
    }
}

/// A key combination drawn as a small key cap, e.g. ⇧⌘4.
struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(.callout, design: .rounded).weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(.quaternary, in: .rect(cornerRadius: 5))
    }
}
