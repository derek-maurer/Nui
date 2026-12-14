#if os(macOS)
import Carbon.HIToolbox
import Foundation

enum QuickChatHotkey: String, CaseIterable, Identifiable {
    case optionSpace
    case controlSpace
    case commandShiftSpace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionSpace: "Option-Space"
        case .controlSpace: "Control-Space"
        case .commandShiftSpace: "Shift-Command-Space"
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optionSpace: UInt32(optionKey)
        case .controlSpace: UInt32(controlKey)
        case .commandShiftSpace: UInt32(cmdKey | shiftKey)
        }
    }

    static let storageKey = "quickChat.hotkey"

    static var saved: QuickChatHotkey {
        QuickChatHotkey(
            rawValue: NuiPreferences.defaults.string(forKey: storageKey) ?? ""
        ) ?? .optionSpace
    }
}

final class GlobalHotkey {
    static let toggleQuickChat = Notification.Name("Nui.toggleQuickChat")

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func register(_ chord: QuickChatHotkey) {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E554948), id: 1)
        let status = RegisterEventHotKey(
            UInt32(kVK_Space),
            chord.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            hotKeyRef = nil
        }
        installHandlerIfNeeded()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ -> OSStatus in
                NotificationCenter.default.post(
                    name: GlobalHotkey.toggleQuickChat,
                    object: nil
                )
                return noErr
            },
            1,
            &eventType,
            nil,
            &handlerRef
        )
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
#endif
