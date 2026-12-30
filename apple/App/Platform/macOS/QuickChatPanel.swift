#if os(macOS)
import AppKit
import NuiCore
import SwiftUI

@MainActor
final class NuiAppDelegate: NSObject, NSApplicationDelegate {
    private let quickChat = QuickChatPanelController()
    private let hotkey = GlobalHotkey()
    private let voiceHotkeys = GlobalVoiceHotkeyMonitor()
    private var pushToTalk: PushToTalkController?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = PushToTalkController(model: AppModel.shared)
        pushToTalk = controller
        voiceHotkeys.onPress = { [weak controller] kind in
            controller?.press(kind)
        }
        voiceHotkeys.onRelease = { [weak controller] kind in
            controller?.release(kind)
        }
        voiceHotkeys.onEscape = { [weak controller] in
            controller?.handleEscape()
        }
        voiceHotkeys.isCapturingEscape = { [weak controller] in
            controller?.isOverlayVisible ?? false
        }
        applyHotkeyConfiguration()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(toggleQuickChat),
            name: GlobalHotkey.toggleQuickChat,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(quickChatHotkeyChanged),
            name: .nuiQuickChatHotkeyChanged,
            object: nil
        )
        // Accessibility / Input Monitoring grants take effect without a
        // relaunch; reinstall the global monitors when Nui becomes active.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.voiceHotkeys.reinstallMonitors()
            }
        })
    }

    @objc private func toggleQuickChat() {
        quickChat.toggle()
    }

    @objc private func quickChatHotkeyChanged() {
        applyHotkeyConfiguration()
    }

    private func applyHotkeyConfiguration() {
        let quickChatChord = QuickChatHotkey.saved
        let talk = PushToTalkHotkey.savedTalk
        let speak = PushToTalkHotkey.savedSpeak
        hotkey.register(
            quickChatChord,
            enabled: !quickChatChord.conflicts(with: talk)
        )
        voiceHotkeys.configure(talk: talk, speak: speak)
        pushToTalk?.updateHotkeys(talk: talk, speak: speak)
    }
}

@MainActor
final class QuickChatPanelController {
    private var panel: QuickChatPanel?
    private var resizeObserver: NSObjectProtocol?

    init() {
        resizeObserver = NotificationCenter.default.addObserver(
            forName: .nuiQuickChatResize,
            object: nil,
            queue: .main
        ) { note in
            let height = (note.object as? NSNumber)?.doubleValue
            Task { @MainActor [weak self] in
                self?.resize(to: height)
            }
        }
    }

    deinit {
        // The controller lives for the app lifetime; the observer is released
        // with the process. Accessing a non-Sendable token from deinit is not
        // allowed under Swift 6 strict concurrency.
    }

    func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        } else {
            show()
        }
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        position(panel)
        // This is a non-activating panel: show it and make it key without
        // activating the app, otherwise activation restores the main window's
        // composer as key and the quick-chat field never gets the keyboard.
        panel.orderFrontRegardless()
        panel.makeKey()
        DispatchQueue.main.async { [weak panel] in
            guard let panel else { return }
            if !panel.isKeyWindow {
                panel.makeKey()
            }
            // onAppear only runs the first time the hosting view is mounted;
            // ask the view to restore first responder on every show.
            NotificationCenter.default.post(name: .nuiQuickChatFocus, object: nil)
        }
    }

    private func makePanel() -> QuickChatPanel {
        let panel = QuickChatPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 72),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(
            rootView: QuickChatView(onSubmit: { [weak self] in
                self?.panel?.orderOut(nil)
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { !($0 is QuickChatPanel) }?.makeKeyAndOrderFront(nil)
            })
            .environment(AppModel.shared)
        )
        return panel
    }

    private func resize(to height: Double?) {
        guard let panel, let height, height > 0 else { return }
        let frame = panel.frame
        panel.setContentSize(NSSize(width: 680, height: height))
        panel.setFrameOrigin(
            NSPoint(x: frame.origin.x, y: frame.maxY - height)
        )
    }

    private func position(_ panel: NSPanel) {        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.minY + visible.height * 0.72
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

final class QuickChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }
}
#endif
