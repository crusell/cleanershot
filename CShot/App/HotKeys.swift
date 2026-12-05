import Carbon.HIToolbox
import Observation

/// System-wide hotkeys via Carbon. Needs no Accessibility permission and works in the sandbox.
@Observable
final class HotKeys {
    static let shared = HotKeys()
    /// Shortcuts that couldn't be registered because another app (or macOS) already owns them.
    private(set) var unavailable: Set<Shortcut> = []
    @ObservationIgnored private var actions: [UInt32: () -> Void] = [:]
    @ObservationIgnored private var refs: [EventHotKeyRef] = []
    @ObservationIgnored private var installed = false

    @ObservationIgnored private var bindings: [(Shortcut, () -> Void)] = []

    /// Replaces all registered hotkeys.
    func set(_ bindings: [(Shortcut, () -> Void)]) {
        self.bindings = bindings
        resume()
    }

    /// Temporarily releases all hotkeys (e.g. while recording a new shortcut).
    func suspend() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }

    func resume() {
        suspend()
        let failed = Set(bindings.filter { !register($0.0, action: $0.1) }.map(\.0))
        if failed != unavailable { unavailable = failed }
    }

    /// Returns false if the combination is already taken.
    private func register(_ s: Shortcut, action: @escaping () -> Void) -> Bool {
        install()
        let id = UInt32(actions.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(s.keyCode), UInt32(s.modifiers), EventHotKeyID(signature: 0x4353_4854, id: id),
                                         GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        actions[id] = action
        refs.append(ref)
        return true
    }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), hotKeyHandler, 1, &spec, nil, nil)
    }
}

private nonisolated func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = hk.id
    MainActor.assumeIsolated { HotKeys.shared.fire(id) }   // Carbon delivers on the main thread
    return noErr
}
