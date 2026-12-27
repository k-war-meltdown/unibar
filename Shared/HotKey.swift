import Carbon.HIToolbox

/// One global keyboard shortcut. It works in every app and needs no permission.
@MainActor final class HotKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let id: UInt32
    private let action: @MainActor () -> Void

    init(id: UInt32, action: @escaping @MainActor () -> Void) {
        self.id = id
        self.action = action
    }

    /// Returns false when macOS refuses the combination. Offer the user another one.
    func register(keyCode: Int, modifiers: Int) -> Bool {
        remove()
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, info in
            guard let event, let info else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let pressedID = pressed.id
            return MainActor.assumeIsolated {
                let me = Unmanaged<HotKey>.fromOpaque(info).takeUnretainedValue()
                guard me.id == pressedID else { return OSStatus(eventNotHandledErr) }
                me.action()
                return noErr
            }
        }
        InstallEventHandler(GetEventDispatcherTarget(), callback, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let name = EventHotKeyID(signature: OSType(0x554E_4942), id: id)      // "UNIB"
        return RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), name, GetEventDispatcherTarget(), 0, &key) == noErr
    }

    func remove() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
    }
}
