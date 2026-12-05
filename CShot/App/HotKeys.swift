import Carbon.HIToolbox

/// System-wide hotkeys via Carbon. Needs no Accessibility permission and works in the sandbox.
final class HotKeys {
    static let shared = HotKeys()
    static let modifiers = cmdKey | shiftKey | optionKey

    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func register(_ keyCode: Int, modifiers: Int = HotKeys.modifiers, action: @escaping () -> Void) {
        install()
        let id = UInt32(actions.count + 1)
        actions[id] = action
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x4353_4854, id: id),
                            GetEventDispatcherTarget(), 0, &ref)
        if let ref { refs.append(ref) }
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
