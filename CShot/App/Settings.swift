import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// A global hotkey: Carbon key code + Carbon modifier mask, plus a display label.
struct Shortcut: Codable, Hashable {
    var keyCode: Int
    var modifiers: Int
    var key: String

    /// The one mapping between Carbon masks, AppKit flags, SwiftUI modifiers and glyphs (in display order).
    private static let modifierTable: [(carbon: Int, flag: NSEvent.ModifierFlags, swiftUI: SwiftUI.EventModifiers, glyph: String)] = [
        (controlKey, .control, .control, "⌃"),
        (optionKey, .option, .option, "⌥"),
        (shiftKey, .shift, .shift, "⇧"),
        (cmdKey, .command, .command, "⌘"),
    ]

    var display: String {
        Self.modifierTable.filter { modifiers & $0.carbon != 0 }.map(\.glyph).joined() + key
    }

    var eventModifiers: SwiftUI.EventModifiers {
        Self.modifierTable.filter { modifiers & $0.carbon != 0 }.reduce(into: []) { $0.insert($1.swiftUI) }
    }

    /// From a key event; nil unless it has ⌘, ⌥ or ⌃ (plain or ⇧-only keys would hijack typing).
    init?(event: NSEvent) {
        let mods = Self.modifierTable.filter { event.modifierFlags.contains($0.flag) }.reduce(0) { $0 | $1.carbon }
        guard mods & (cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(keyCode: Int(event.keyCode), modifiers: mods, key: (event.charactersIgnoringModifiers ?? "?").uppercased())
    }

    init(keyCode: Int, modifiers: Int, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    static func hyper(_ keyCode: Int, _ key: String) -> Shortcut {
        Shortcut(keyCode: keyCode, modifiers: cmdKey | shiftKey | optionKey, key: key)
    }
}

enum HotKeyAction: String, CaseIterable, Codable, Identifiable {
    case captureArea, captureWindow, captureFullscreen, capturePrevious, captureText, scrolling, selfTimer, record, recordZoom, drawer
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
        case .recordZoom: "Record with Zoom & Focus"
        case .drawer: "Show/Hide Drawer"
        }
    }

    var isBeta: Bool { [.captureText, .scrolling, .recordZoom].contains(self) }

    var symbol: String {
        switch self {
        case .captureArea: "rectangle.dashed"
        case .captureWindow: "macwindow"
        case .captureFullscreen: "display"
        case .capturePrevious: "arrow.counterclockwise"
        case .captureText: "text.viewfinder"
        case .scrolling: "arrow.up.and.down.text.horizontal"
        case .selfTimer: "timer"
        case .record: "record.circle"
        case .recordZoom: "plus.magnifyingglass"
        case .drawer: "square.stack"
        }
    }

    static var defaultShortcuts: [HotKeyAction: Shortcut] {
        Dictionary(uniqueKeysWithValues: allCases.compactMap { a in a.defaultShortcut.map { (a, $0) } })
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .captureFullscreen: .hyper(kVK_ANSI_3, "3")
        case .captureArea: .hyper(kVK_ANSI_4, "4")
        case .captureWindow: .hyper(kVK_ANSI_5, "5")
        case .record: .hyper(kVK_ANSI_6, "6")
        case .recordZoom: .hyper(kVK_ANSI_7, "7")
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
    var shutterSound: Bool { didSet { d.set(shutterSound, forKey: "shutterSound") } }
    var showDrawerAfterCapture: Bool { didSet { d.set(showDrawerAfterCapture, forKey: "showDrawer") } }
    /// Hide the drawer this long after a capture shows it; 0 = keep it open.
    var drawerHideSeconds: Int { didSet { d.set(drawerHideSeconds, forKey: "drawerHideSeconds") } }
    var openEditorAfterCapture: Bool { didSet { d.set(openEditorAfterCapture, forKey: "openEditor") } }
    var hideDesktopIcons: Bool { didSet { d.set(hideDesktopIcons, forKey: "hideDesktopIcons") } }
    var selfTimerSeconds: Int { didSet { d.set(selfTimerSeconds, forKey: "selfTimerSeconds") } }
    var removeAfterCopy: Bool { didSet { d.set(removeAfterCopy, forKey: "removeAfterCopy") } }
    var removeAfterShare: Bool { didSet { d.set(removeAfterShare, forKey: "removeAfterShare") } }

    var recordSystemAudio: Bool { didSet { d.set(recordSystemAudio, forKey: "recordSystemAudio") } }
    var recordMicrophone: Bool { didSet { d.set(recordMicrophone, forKey: "recordMicrophone") } }
    var recordCountdown: Bool { didSet { d.set(recordCountdown, forKey: "recordCountdown") } }
    var highlightClicks: Bool { didSet { d.set(highlightClicks, forKey: "highlightClicks") } }
    var showWebcam: Bool { didSet { d.set(showWebcam, forKey: "showWebcam") } }
    /// nil uses the Mac's default camera.
    var preferredWebcam: Webcam? { didSet { d.set(preferredWebcam.flatMap { try? JSONEncoder().encode($0) }, forKey: "preferredWebcam") } }

    /// Zoom, background and webcam look. The video editor starts with these and remembers changes here.
    var videoEffects: VideoEffects { didSet { d.set(try? JSONEncoder().encode(videoEffects), forKey: "videoEffects") } }
    var exportQuality: ExportQuality { didSet { d.set(exportQuality.rawValue, forKey: "exportQuality") } }
    var editZoomRecordings: Bool { didSet { d.set(editZoomRecordings, forKey: "editZoomRecordings") } }

    var subtitleEngine: SubtitleEngine { didSet { d.set(subtitleEngine.rawValue, forKey: "subtitleEngine") } }
    /// Spoken language, e.g. "sv-SE"; empty until subtitles are first used.
    var subtitleLanguage: String { didSet { d.set(subtitleLanguage, forKey: "subtitleLanguage") } }
    /// Eave only; empty = don't translate.
    var subtitleTranslation: String { didSet { d.set(subtitleTranslation, forKey: "subtitleTranslation") } }

    /// Days until shared links expire; 0 = never.
    var shareExpiryDays: Int { didSet { d.set(shareExpiryDays, forKey: "shareExpiryDays") } }

    var shortcuts: [HotKeyAction: Shortcut] {
        didSet {
            d.set(try? JSONEncoder().encode(shortcuts), forKey: "shortcuts")
            onShortcutsChanged?()
        }
    }
    @ObservationIgnored var onShortcutsChanged: (() -> Void)?

    /// Gives `shortcut` to `action`, taking it away from any other action (a shortcut belongs to one action).
    func assign(_ pairs: [(HotKeyAction, Shortcut?)]) {
        var all = shortcuts
        for (action, shortcut) in pairs {
            if let shortcut { for (a, s) in all where s == shortcut && a != action { all[a] = nil } }
            all[action] = shortcut
        }
        shortcuts = all
    }

    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    /// Save folder chosen by the user (security-scoped bookmark), or ~/Pictures/CleanerShot.
    private(set) var saveFolder: URL

    private init() {
        d.register(defaults: ["autoCopy": true, "showDrawer": true, "recordCountdown": true, "selfTimerSeconds": 5, "editZoomRecordings": true])
        autoCopy = d.bool(forKey: "autoCopy")
        shutterSound = d.bool(forKey: "shutterSound")
        showDrawerAfterCapture = d.bool(forKey: "showDrawer")
        drawerHideSeconds = d.integer(forKey: "drawerHideSeconds")
        openEditorAfterCapture = d.bool(forKey: "openEditor")
        hideDesktopIcons = d.bool(forKey: "hideDesktopIcons")
        selfTimerSeconds = d.integer(forKey: "selfTimerSeconds")
        removeAfterCopy = d.bool(forKey: "removeAfterCopy")
        removeAfterShare = d.bool(forKey: "removeAfterShare")
        recordSystemAudio = d.bool(forKey: "recordSystemAudio")
        recordMicrophone = d.bool(forKey: "recordMicrophone")
        recordCountdown = d.bool(forKey: "recordCountdown")
        highlightClicks = d.bool(forKey: "highlightClicks")
        showWebcam = d.bool(forKey: "showWebcam")
        preferredWebcam = d.data(forKey: "preferredWebcam").flatMap { try? JSONDecoder().decode(Webcam.self, from: $0) }
        videoEffects = d.data(forKey: "videoEffects").flatMap { try? JSONDecoder().decode(VideoEffects.self, from: $0) } ?? VideoEffects()
        exportQuality = d.string(forKey: "exportQuality").flatMap(ExportQuality.init) ?? .medium
        editZoomRecordings = d.bool(forKey: "editZoomRecordings")
        subtitleEngine = d.string(forKey: "subtitleEngine").flatMap(SubtitleEngine.init) ?? .mac
        subtitleLanguage = d.string(forKey: "subtitleLanguage") ?? ""
        subtitleTranslation = d.string(forKey: "subtitleTranslation") ?? ""
        shareExpiryDays = d.integer(forKey: "shareExpiryDays")
        if let data = d.data(forKey: "shortcuts"), let s = try? JSONDecoder().decode([HotKeyAction: Shortcut].self, from: data) {
            // Saved before Record with Zoom & Focus existed: give it its shortcut once, if that's free.
            var all = s
            if !d.bool(forKey: "addedZoomShortcut"), let new = HotKeyAction.recordZoom.defaultShortcut, !s.values.contains(new) {
                all[.recordZoom] = new
            }
            shortcuts = all
        } else {
            shortcuts = HotKeyAction.defaultShortcuts
        }
        saveFolder = Self.defaultFolder
        if !d.bool(forKey: "addedZoomShortcut") {
            d.set(try? JSONEncoder().encode(shortcuts), forKey: "shortcuts")   // didSet doesn't run in init
            d.set(true, forKey: "addedZoomShortcut")
        }
        if let bookmark = d.data(forKey: "saveFolder") {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale),
               url.startAccessingSecurityScopedResource() {
                saveFolder = url
                // The folder moved or was renamed: refresh the bookmark so it keeps resolving.
                if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) { d.set(fresh, forKey: "saveFolder") }
            }
        }
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
    }

    static let defaultFolder: URL = {
        let home = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir))
        // Before the rename the app was called CShot: keep using that folder if it's there.
        let old = home.appending(path: "Pictures/CShot", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: old.path) { return old }
        return home.appending(path: "Pictures/CleanerShot", directoryHint: .isDirectory)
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
        // The old folder's access stays open so its drawer items keep working this session.
        _ = url.startAccessingSecurityScopedResource()
        d.set(bookmark, forKey: "saveFolder")
        saveFolder = url
    }

    func resetSaveFolder() {
        d.removeObject(forKey: "saveFolder")
        saveFolder = Self.defaultFolder
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
    }
}
