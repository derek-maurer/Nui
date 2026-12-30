#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import NuiCore
import OSLog

func hotkeyLogMessage(_ message: String) {
    Logger(subsystem: "com.morphdev.nui", category: "hotkeys")
        .info("\(message, privacy: .public)")
}

func hotkeyLogError(_ message: String) {
    Logger(subsystem: "com.morphdev.nui", category: "hotkeys")
        .error("\(message, privacy: .public)")
}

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

    /// Whether this toggle chord would fire for the same key press as a hold
    /// hotkey. Only plain Control-Space overlaps "Push to talk".
    func conflicts(with hold: PushToTalkHotkey) -> Bool {
        self == .controlSpace && hold == .controlSpace
    }

    static let storageKey = "quickChat.hotkey"

    static var saved: QuickChatHotkey {
        QuickChatHotkey(
            rawValue: NuiPreferences.defaults.string(forKey: storageKey) ?? ""
        ) ?? .optionSpace
    }
}

extension PushToTalkHotkey {
    static let talkStorageKey = "quickChat.pushToTalkHotkey"
    static let speakStorageKey = "quickChat.pushToTalkSpeakHotkey"

    static var savedTalk: PushToTalkHotkey {
        let raw = NuiPreferences.defaults.string(forKey: talkStorageKey) ?? ""
        guard let stored = PushToTalkHotkey(rawValue: raw),
              talkOptions.contains(stored)
        else { return .controlSpace }
        return stored
    }

    static var savedSpeak: PushToTalkHotkey {
        let raw = NuiPreferences.defaults.string(forKey: speakStorageKey) ?? ""
        guard let stored = PushToTalkHotkey(rawValue: raw),
              speakOptions.contains(stored)
        else { return .shiftControlSpace }
        return stored
    }
}

final class GlobalHotkey {
    static let toggleQuickChat = Notification.Name("Nui.toggleQuickChat")

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Registers the toggle Quick Chat chord. Pass `enabled: false` when the
    /// chord collides with a hold-to-talk hotkey; the hold binding wins.
    func register(_ chord: QuickChatHotkey, enabled: Bool = true) {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        hotkeyLogMessage(
            "QuickChat hotkey=\(chord.rawValue) enabled=\(enabled)"
        )
        guard enabled else { return }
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
            hotkeyLogError("RegisterEventHotKey failed status=\(status)")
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

// MARK: - Global permission

enum GlobalHotkeyPermission {
    /// Global key monitoring needs Accessibility (key events) or Input
    /// Monitoring (listen-only event access), depending on the macOS release.
    static var hasAccess: Bool {
        AXIsProcessTrusted() || CGPreflightListenEventAccess()
    }

    static func requestAccess() {
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(
                ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            )
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    static func openListenEventSettings() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        ) {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Hold-to-talk monitor

/// Watches global key-down / key-up / flags-changed events for the two
/// hold-to-talk voice hotkeys. Global monitors see events from other apps;
/// local monitors cover the same keys while Nui itself is active.
@MainActor
final class GlobalVoiceHotkeyMonitor {
    var onPress: ((PushToTalkKind) -> Void)?
    var onRelease: ((PushToTalkKind) -> Void)?
    var onEscape: (() -> Void)?
    /// Asked before consuming Escape; true while the voice overlay is visible.
    var isCapturingEscape: (() -> Bool)?

    private(set) var talkHotkey: PushToTalkHotkey = .controlSpace
    private(set) var speakHotkey: PushToTalkHotkey = .shiftControlSpace

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var activeChord: PushToTalkHotkey?
    private var activeModifier: PushToTalkHotkey?
    private var rightOptionDown = false

    func configure(talk: PushToTalkHotkey, speak: PushToTalkHotkey) {
        talkHotkey = talk
        speakHotkey = speak
        hotkeyLogMessage(
            "Voice hotkeys talk=\(talk.rawValue) speak=\(speak.rawValue) ax=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess())"
        )
        installMonitorsIfNeeded()
    }

    /// Re-installs the monitors after the user grants Accessibility / Input
    /// Monitoring access in System Settings and returns to Nui.
    func reinstallMonitors() {
        removeMonitors()
        activeChord = nil
        activeModifier = nil
        rightOptionDown = false
        hotkeyLogMessage(
            "Reinstalling voice hotkey monitors ax=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess())"
        )
        installMonitorsIfNeeded()
    }

    /// Sendable snapshot of the parts of an NSEvent the hotkey matcher needs.
    private struct KeyEventInfo: Sendable {
        enum Kind: Sendable {
            case keyDown
            case keyUp
            case flagsChanged
        }

        let kind: Kind
        let keyCode: UInt16
        let modifiers: HotkeyModifierSet
        let isRepeat: Bool
        let shiftDown: Bool
        let optionDown: Bool
    }

    private static func info(for event: NSEvent) -> KeyEventInfo {
        let kind: KeyEventInfo.Kind
        switch event.type {
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        default: kind = .flagsChanged
        }
        // `isARepeat` is only valid on keyDown/keyUp events; reading it on a
        // flagsChanged modifier event raises an AppKit exception.
        let isRepeat = kind == .flagsChanged ? false : event.isARepeat
        return KeyEventInfo(
            kind: kind,
            keyCode: event.keyCode,
            modifiers: modifiers(from: event.modifierFlags),
            isRepeat: isRepeat,
            shiftDown: event.modifierFlags.contains(.shift),
            optionDown: event.modifierFlags.contains(.option)
        )
    }

    private func installMonitorsIfNeeded() {
        guard globalMonitor == nil, localMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged]
        ) { [weak self] event in
            // NSEvent delivers monitor callbacks on the main thread.
            let info = Self.info(for: event)
            MainActor.assumeIsolated {
                _ = self?.handle(info)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged]
        ) { [weak self] event in
            let info = Self.info(for: event)
            let consumed = MainActor.assumeIsolated {
                self?.handle(info) ?? false
            }
            return consumed ? nil : event
        }
        hotkeyLogMessage(
            "Monitors installed global=\(self.globalMonitor != nil) local=\(self.localMonitor != nil)"
        )
    }

    private func removeMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    /// Returns true when the event was consumed (so a local monitor can
    /// swallow it instead of letting it beep or trigger another shortcut).
    private func handle(_ info: KeyEventInfo) -> Bool {
        switch info.kind {
        case .keyDown:
            if info.keyCode == 53 {
                guard isCapturingEscape?() == true else { return false }
                onEscape?()
                return true
            }
            if let active = activeChord,
               !active.isModifierOnly,
               info.keyCode == PushToTalkHotkey.spaceKeyCode {
                // Swallow auto-repeats while the chord is held.
                return true
            }
            guard let kind = pressedKind(for: info) else { return false }
            if activeChord == nil, activeModifier == nil {
                activeChord = kind == .talk ? talkHotkey : speakHotkey
                hotkeyLogMessage(
                    "Press chord kind=\(kind.rawValue)"
                )
                onPress?(kind)
            }
            return true

        case .keyUp:
            guard let active = activeChord,
                  active.matchesKeyUp(keyCode: info.keyCode)
            else { return false }
            activeChord = nil
            let releasedKind = active == talkHotkey ? "talk" : "speak"
            hotkeyLogMessage("Release chord kind=\(releasedKind)")
            onRelease?(active == talkHotkey ? .talk : .speak)
            return true

        case .flagsChanged:
            if info.keyCode == PushToTalkHotkey.rightOptionKeyCode {
                rightOptionDown = info.optionDown
                hotkeyLogMessage(
                    "RightOption down=\(info.optionDown) shift=\(info.shiftDown) talk=\(self.talkHotkey.rawValue) speak=\(self.speakHotkey.rawValue)"
                )
            }
            let held = PushToTalkHotkey.heldModifierHotkey(
                rightOptionDown: rightOptionDown,
                shiftDown: info.shiftDown
            )
            if let active = activeModifier {
                if held == nil {
                    activeModifier = nil
                    let releasedKind = active == talkHotkey ? "talk" : "speak"
                    hotkeyLogMessage(
                        "Release modifier kind=\(releasedKind)"
                    )
                    onRelease?(active == talkHotkey ? .talk : .speak)
                }
                return false
            }
            guard activeChord == nil, let held else { return false }
            if held == talkHotkey {
                activeModifier = held
                hotkeyLogMessage("Press modifier kind=talk")
                onPress?(.talk)
            } else if held == speakHotkey {
                activeModifier = held
                hotkeyLogMessage("Press modifier kind=speak")
                onPress?(.speak)
            }
            return false
        }
    }

    private func pressedKind(for info: KeyEventInfo) -> PushToTalkKind? {
        if talkHotkey.matchesKeyDown(
            keyCode: info.keyCode,
            modifiers: info.modifiers,
            isRepeat: info.isRepeat
        ) {
            return .talk
        }
        if speakHotkey.matchesKeyDown(
            keyCode: info.keyCode,
            modifiers: info.modifiers,
            isRepeat: info.isRepeat
        ) {
            return .speak
        }
        return nil
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> HotkeyModifierSet {
        var set: HotkeyModifierSet = []
        if flags.contains(.control) { set.insert(.control) }
        if flags.contains(.shift) { set.insert(.shift) }
        if flags.contains(.option) { set.insert(.option) }
        if flags.contains(.command) { set.insert(.command) }
        return set
    }

    // The monitor lives for the app lifetime alongside the app delegate, so
    // its event monitors are released with the process.
}
#endif
