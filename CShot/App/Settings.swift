import AppKit
import Carbon.HIToolbox

/// A global hotkey: Carbon key code + Carbon modifier mask, plus a display label.
struct Shortcut: Codable, Hashable {
    var keyCode: Int
    var modifiers: Int
    var key: String

    var display: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + key
    }

    static func hyper(_ keyCode: Int, _ key: String) -> Shortcut {
        Shortcut(keyCode: keyCode, modifiers: cmdKey | shiftKey | optionKey, key: key)
    }
}

enum HotKeyAction: String, CaseIterable, Codable, Identifiable {
    case captureArea, captureWindow, captureFullscreen, capturePrevious, captureText, scrolling, selfTimer, record, drawer
    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureArea: "Capture Area"
        case .captureWindow: "Capture Window"
        case .captureFullscreen: "Capture Fullscreen"
        case .capturePrevious: "Capture Previous Area"
        case .captureText: "Capture Text"
        case .scrolling: "Scrolling Capture"
        case .selfTimer: "Self-Timer"
        case .record: "Record Screen"
        case .drawer: "Show/Hide Drawer"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .captureFullscreen: .hyper(kVK_ANSI_3, "3")
        case .captureArea: .hyper(kVK_ANSI_4, "4")
        case .captureWindow: .hyper(kVK_ANSI_5, "5")
        case .record: .hyper(kVK_ANSI_6, "6")
        case .captureText: .hyper(kVK_ANSI_T, "T")
        case .scrolling: .hyper(kVK_ANSI_S, "S")
        case .capturePrevious: .hyper(kVK_ANSI_R, "R")
        case .drawer: .hyper(kVK_ANSI_D, "D")
        case .selfTimer: nil
        }
    }
}

/// User preferences, persisted in UserDefaults.
@Observable
final class Settings {
    static let shared = Settings()
    @ObservationIgnored private let d = UserDefaults.standard

    var autoCopy: Bool { didSet { d.set(autoCopy, forKey: "autoCopy") } }
    var showDrawerAfterCapture: Bool { didSet { d.set(showDrawerAfterCapture, forKey: "showDrawer") } }
    var openEditorAfterCapture: Bool { didSet { d.set(openEditorAfterCapture, forKey: "openEditor") } }
    var hideDesktopIcons: Bool { didSet { d.set(hideDesktopIcons, forKey: "hideDesktopIcons") } }
    var selfTimerSeconds: Int { didSet { d.set(selfTimerSeconds, forKey: "selfTimerSeconds") } }

    var recordSystemAudio: Bool { didSet { d.set(recordSystemAudio, forKey: "recordSystemAudio") } }
    var recordMicrophone: Bool { didSet { d.set(recordMicrophone, forKey: "recordMicrophone") } }
    var recordCountdown: Bool { didSet { d.set(recordCountdown, forKey: "recordCountdown") } }
    var highlightClicks: Bool { didSet { d.set(highlightClicks, forKey: "highlightClicks") } }
    var showWebcam: Bool { didSet { d.set(showWebcam, forKey: "showWebcam") } }

    var shortcuts: [HotKeyAction: Shortcut] {
        didSet {
            d.set(try? JSONEncoder().encode(shortcuts), forKey: "shortcuts")
            onShortcutsChanged?()
        }
    }
    @ObservationIgnored var onShortcutsChanged: (() -> Void)?

    /// Save folder chosen by the user (security-scoped bookmark), or ~/Pictures/CShot.
    private(set) var saveFolder: URL

    private init() {
        d.register(defaults: ["autoCopy": true, "showDrawer": true, "recordCountdown": true, "selfTimerSeconds": 5])
        autoCopy = d.bool(forKey: "autoCopy")
        showDrawerAfterCapture = d.bool(forKey: "showDrawer")
        openEditorAfterCapture = d.bool(forKey: "openEditor")
        hideDesktopIcons = d.bool(forKey: "hideDesktopIcons")
        selfTimerSeconds = d.integer(forKey: "selfTimerSeconds")
        recordSystemAudio = d.bool(forKey: "recordSystemAudio")
        recordMicrophone = d.bool(forKey: "recordMicrophone")
        recordCountdown = d.bool(forKey: "recordCountdown")
        highlightClicks = d.bool(forKey: "highlightClicks")
        showWebcam = d.bool(forKey: "showWebcam")
        if let data = d.data(forKey: "shortcuts"), let s = try? JSONDecoder().decode([HotKeyAction: Shortcut].self, from: data) {
            shortcuts = s
        } else {
            shortcuts = Dictionary(uniqueKeysWithValues: HotKeyAction.allCases.compactMap { a in a.defaultShortcut.map { (a, $0) } })
        }
        saveFolder = Self.defaultFolder
        if let bookmark = d.data(forKey: "saveFolder") {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale),
               url.startAccessingSecurityScopedResource() {
                saveFolder = url
            }
        }
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
    }

    static let defaultFolder: URL = {
        let home = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir))
        return home.appending(path: "Pictures/CShot", directoryHint: .isDirectory)
    }()

    func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = saveFolder
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url,
              let bookmark = try? url.bookmarkData(options: .withSecurityScope) else { return }
        if saveFolder != Self.defaultFolder { saveFolder.stopAccessingSecurityScopedResource() }
        _ = url.startAccessingSecurityScopedResource()
        d.set(bookmark, forKey: "saveFolder")
        saveFolder = url
    }

    func resetSaveFolder() {
        if saveFolder != Self.defaultFolder { saveFolder.stopAccessingSecurityScopedResource() }
        d.removeObject(forKey: "saveFolder")
        saveFolder = Self.defaultFolder
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
    }
}
