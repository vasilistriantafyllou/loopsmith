import Carbon.HIToolbox

/// System-wide ⇧⌘7. Carbon hot keys need no Accessibility permission.
@MainActor
final class HotKey {
    static let label = "⇧⌘7"
    private static var action: (() -> Void)?
    private var reference: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        Self.action = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.action?() } }
            return noErr
        }, 1, &event, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_7), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: 0x4C4F4F50, id: 1),
                            GetApplicationEventTarget(), 0, &reference)
    }
}
