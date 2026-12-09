import Foundation
import Carbon

/// Registers global macOS hotkeys using Carbon RegisterEventHotKey (no Accessibility permissions required).
final class HotkeyManager {
    static let shared = HotkeyManager()

    enum Action: UInt32 {
        case toggleBuiltinDisplay = 1  // ⌃⌥⌘D
        case restoreAllDisplays   = 2  // ⌃⌥⌘R
        case cycleMainDisplay     = 3  // ⌃⌥⌘M
        case toggleXDRBoost       = 4  // ⌃⌥⌘X
    }

    var onAction: ((Action) -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private let signature: OSType = 0x444C4954 // 'DLIT'

    private init() {}

    func start() {
        stop()
        guard AppSettings.shared.enableGlobalHotkeys else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if err == noErr, let action = HotkeyManager.Action(rawValue: hotKeyID.id) {
                DispatchQueue.main.async {
                    HotkeyManager.shared.onAction?(action)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        let mods = UInt32(cmdKey | optionKey | controlKey)
        register(keyCode: UInt32(kVK_ANSI_D), modifiers: mods, action: .toggleBuiltinDisplay)
        register(keyCode: UInt32(kVK_ANSI_R), modifiers: mods, action: .restoreAllDisplays)
        register(keyCode: UInt32(kVK_ANSI_M), modifiers: mods, action: .cycleMainDisplay)
        register(keyCode: UInt32(kVK_ANSI_X), modifiers: mods, action: .toggleXDRBoost)
    }

    func stop() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: Action) {
        let hotKeyID = EventHotKeyID(signature: signature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }
}
