import Carbon.HIToolbox
import Foundation

/// A system-wide shortcut through Carbon's RegisterEventHotKey, which needs no Accessibility
/// or Input Monitoring permission (unlike an event tap).
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    /// keyCode: a kVK_* virtual key; modifiers: cmdKey | optionKey | controlKey | shiftKey.
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
            guard let user = user else { return noErr }
            Unmanaged<HotKey>.fromOpaque(user).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, me, &handler)
        guard status == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x534C_4D50), id: 1)  // 'SLMP'
        guard RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else {
            if let h = handler { RemoveEventHandler(h) }
            handler = nil  // deinit runs after a failed init: do not remove it twice
            return nil
        }
    }

    deinit {
        if let r = ref { UnregisterEventHotKey(r) }
        if let h = handler { RemoveEventHandler(h) }
    }
}
