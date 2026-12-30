#if os(macOS)
import AppKit
import NuiCore
import Observation
import SwiftUI

enum PushToTalkKind: String, Sendable, Equatable {
    case talk
    case speak
}

/// Drives the two global hold-to-talk hotkeys: capture with `DictationController`,
/// send through `AppModel`, and show the floating listening / reply overlay.
@MainActor
@Observable
final class PushToTalkController {
    struct Reply: Equatable {
        var kind: PushToTalkKind
        var messageID: String
        var userText: String
        var speechStopped: Bool
    }

    enum Phase: Equatable {
        case idle
        case listening(PushToTalkKind)
        case sending
        case reply(Reply)
        case notice(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var talkHotkey: PushToTalkHotkey = .controlSpace
    private(set) var speakHotkey: PushToTalkHotkey = .shiftControlSpace
    let dictation = DictationController()

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private var panel: PushToTalkPanel?
    @ObservationIgnored private var panelHeight: CGFloat =
        PushToTalkLayout.listeningHeight + PushToTalkLayout.panelPadding * 2
    @ObservationIgnored private var activeScreen: NSScreen?
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    private static let bottomInset: CGFloat = 10

    init(model: AppModel) {
        self.model = model
        self.talkHotkey = PushToTalkHotkey.savedTalk
        self.speakHotkey = PushToTalkHotkey.savedSpeak
        dictation.prepare()
        #if DEBUG
        PushToTalkController.sharedInstance = self
        #endif
    }

    var isOverlayVisible: Bool {
        if case .idle = phase { return false }
        return true
    }

    func updateHotkeys(talk: PushToTalkHotkey, speak: PushToTalkHotkey) {
        talkHotkey = talk
        speakHotkey = speak
    }

    // MARK: - Hotkey events

    func press(_ kind: PushToTalkKind) {
        switch phase {
        case .listening, .sending:
            return
        case .reply(let reply):
            if reply.kind == .speak {
                model.stopDictationSpeech()
            }
        case .idle, .notice:
            break
        }

        noticeTask?.cancel()
        noticeTask = nil
        session += 1
        let current = session
        startTask?.cancel()
        setPhase(.listening(kind))
        startTask = Task { [weak self] in
            guard let self else { return }
            if self.dictation.isActive {
                await self.dictation.cancel()
            }
            guard current == self.session else { return }
            await self.dictation.start()
            guard current == self.session, case .listening = self.phase else {
                return
            }
            if case .failed(let message) = self.dictation.state {
                hotkeyLogError(
                    "Dictation failed: \(message)"
                )
                self.showNotice(message)
            } else {
                hotkeyLogMessage(
                    "Dictation listening kind=\(kind.rawValue)"
                )
            }
        }
    }

    func release(_ kind: PushToTalkKind) {
        guard case .listening(let activeKind) = phase else { return }
        let current = session
        setPhase(.sending)
        finishTask?.cancel()
        finishTask = Task { [weak self] in
            guard let self else { return }
            let transcript = await self.dictation.finish()
            guard current == self.session else { return }
            let polished = DictationPolish.apply(transcript ?? "")
            guard !polished.isEmpty else {
                let message = {
                    if case .failed(let message) = self.dictation.state {
                        return message
                    }
                    return "No speech heard"
                }()
                hotkeyLogError(
                    "Dictation produced no text: \(message)"
                )
                self.showNotice(message)
                return
            }
            guard let messageID = self.model.sendQuickChatMessage(
                polished,
                autoSpeakReply: activeKind == .speak
            ) else {
                hotkeyLogError("sendQuickChatMessage returned nil")
                self.showNotice("Couldn't send — check your connection and model")
                return
            }
            hotkeyLogMessage(
                "Sent push-to-talk turn kind=\(activeKind.rawValue) message=\(messageID)"
            )
            guard current == self.session else { return }
            // Dismiss the overlay and bring the main conversation forward so
            // the reply can be watched streaming in the app (speech, for the
            // speak hotkey, continues with the in-app read-aloud controls).
            self.openInChat()
        }
    }

    func handleEscape() {
        switch phase {
        case .listening:
            cancelListening()
        case .reply(let reply):
            if reply.kind == .speak,
               !reply.speechStopped,
               model.readAloud.isActive,
               model.readAloud.activeID == reply.messageID {
                stopSpeech()
            } else {
                dismiss()
            }
        case .notice:
            dismiss()
        case .idle, .sending:
            break
        }
    }

    // MARK: - Overlay actions

    func stopSpeech() {
        guard case .reply(var reply) = phase,
              reply.kind == .speak,
              !reply.speechStopped
        else { return }
        model.stopDictationSpeech()
        reply.speechStopped = true
        phase = .reply(reply)
    }

    func dismiss() {
        session += 1
        startTask?.cancel()
        startTask = nil
        finishTask?.cancel()
        finishTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        if case .listening = phase {
            Task { await dictation.cancel() }
        } else if case .reply(let reply) = phase, reply.kind == .speak {
            model.stopDictationSpeech()
        }
        setPhase(.idle)
    }

    func openInChat() {
        session += 1
        startTask?.cancel()
        startTask = nil
        finishTask?.cancel()
        finishTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        if case .listening = phase {
            Task { await dictation.cancel() }
        }
        setPhase(.idle)
        NSApp.activate(ignoringOtherApps: true)
        let mainWindow = NSApp.windows.first {
            $0 !== panel
                && !($0 is QuickChatPanel)
                && !($0 is PushToTalkPanel)
                && ($0.contentView?.bounds.width ?? 0) > 40
        }
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Phase + panel

    private func setPhase(_ newPhase: Phase) {
        phase = newPhase
        switch newPhase {
        case .idle:
            hidePanel()
        case .listening:
            panelHeight = PushToTalkLayout.listeningHeight
                + PushToTalkLayout.panelPadding * 2
            showPanel()
        case .sending:
            panelHeight = PushToTalkLayout.sendingHeight
                + PushToTalkLayout.panelPadding * 2
            showPanel()
        case .notice:
            panelHeight = PushToTalkLayout.noticeHeight
                + PushToTalkLayout.panelPadding * 2
            showPanel()
        case .reply:
            panelHeight = max(
                panelHeight,
                176 + PushToTalkLayout.panelPadding * 2
            )
            showPanel()
        }
    }

    private func cancelListening() {
        session += 1
        startTask?.cancel()
        startTask = nil
        Task { await dictation.cancel() }
        setPhase(.idle)
    }

    private func showNotice(_ message: String) {
        session += 1
        noticeTask?.cancel()
        setPhase(.notice(message))
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2_200))
            guard let self, !Task.isCancelled else { return }
            if case .notice = self.phase {
                self.setPhase(.idle)
            }
        }
    }

    private func showPanel() {
        let panel: PushToTalkPanel
        if let existing = self.panel {
            panel = existing
        } else {
            panel = makePanel()
            self.panel = panel
        }
        if activeScreen == nil {
            activeScreen = currentScreen()
        }
        resizePanel(panel)
        panel.orderFrontRegardless()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        activeScreen = nil
    }

    private func makePanel() -> PushToTalkPanel {
        let panel = PushToTalkPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: PushToTalkLayout.panelWidth,
                height: panelHeight
            ),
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
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle
        ]
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        let hosting = PushToTalkHostingView(
            rootView: AnyView(
                PushToTalkOverlayView(
                    controller: self,
                    onHeightChange: { [weak self] height in
                        self?.contentHeightChanged(height)
                    }
                )
                .environment(model)
            )
        )
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        return panel
    }

    private func contentHeightChanged(_ height: CGFloat) {
        if case .idle = phase { return }
        let clamped = min(max(height, 1), 640)
        guard abs(clamped - panelHeight) > 0.5 else { return }
        panelHeight = clamped
        if let panel {
            resizePanel(panel)
        }
    }

    private func resizePanel(_ panel: NSPanel) {
        guard let screen = activeScreen ?? currentScreen() else { return }
        let width = PushToTalkLayout.panelWidth
        let height = max(1, panelHeight)
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.midX - width / 2,
            y: visible.minY + Self.bottomInset
        )
        panel.setFrame(
            NSRect(origin: origin, size: NSSize(width: width, height: height)),
            display: true
        )
    }

    private func currentScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first {
            NSMouseInRect(mouse, $0.frame, false)
        } ?? NSScreen.main ?? NSScreen.screens.first
    }

    // MARK: - Debug snapshots

    #if DEBUG
    static weak var sharedInstance: PushToTalkController?

    var debugPanelWindow: NSWindow? { panel }

    func debugShowListening(kind: PushToTalkKind) {
        press(kind)
    }

    func debugShowNotice(_ message: String) {
        showNotice(message)
    }

    func debugShowReply(
        kind: PushToTalkKind,
        messageID: String,
        userText: String
    ) {
        setPhase(.reply(Reply(
            kind: kind,
            messageID: messageID,
            userText: userText,
            speechStopped: false
        )))
    }
    #endif
}

final class PushToTalkPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Lets Stop / Open / Dismiss respond to the first click while another app is
/// active; the panel itself does not become key, so focus never leaves the
/// user's app.
private final class PushToTalkHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
#endif
