#if os(macOS)
import AppKit
import Foundation
import NuiCore
import SwiftUI

/// Captures the app's real window to a PNG and exits. Used for visual
/// verification when screen-recording permission is unavailable: drawing the
/// window's own view hierarchy into a bitmap does not require that permission.
///
/// Usage: `Nui --snapshot /tmp/out.png [--snapshot-screen onboarding|connection|workspace|links]
/// [--snapshot-appearance light|dark]`
enum MacSnapshot {
    private static let logURL = URL(fileURLWithPath: "/tmp/nui-snapshot.log")
    private static var editorWindow: NSWindow? {
        get { MainActor.assumeIsolated { _editorWindow } }
        set { MainActor.assumeIsolated { _editorWindow = newValue } }
    }
    @MainActor private static var _editorWindow: NSWindow?

    @MainActor
    static func runIfRequested(model: AppModel) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--snapshot"),
              index + 1 < arguments.count
        else { return }
        let path = arguments[index + 1]
        let screen = value(after: "--snapshot-screen", in: arguments) ?? "onboarding"
        let captureDelay = value(after: "--snapshot-delay", in: arguments)
            .flatMap(Double.init) ?? 1.2

        if let appearance = value(after: "--snapshot-appearance", in: arguments) {
            NuiPreferences.defaults.set(appearance, forKey: "nui.appearance")
        }
        #if DEBUG
        if screen == "workspace" || screen == "workspace-collapsed" || screen == "workspace-search" || screen == "folder-detail" {
            model.applySnapshotDemo()
        }
        if screen == "thinking" {
            model.applyThinkingSnapshotDemo()
        }
        if screen == "links" {
            model.applyLinkSnapshotDemo()
        }
        if screen == "read-aloud" {
            model.applySnapshotDemo()
            model.readAloud.applySnapshotState()
        }
        if screen == "voice" {
            model.applySnapshotDemo()
            model.startVoiceDemo("standard_speaking")
        }
        if screen == "realtime-voice" {
            model.applySnapshotDemo()
            model.startVoiceDemo("realtime_speaking")
        }
        if screen == "hold" {
            model.applySnapshotDemo()
            model.startNewChat()
        }
        if screen == "status" {
            model.applyStatusSnapshotDemo()
        }
        if screen == "empty" {
            model.applySnapshotDemo()
            model.startNewChat()
        }
        if screen == "composer-paste" {
            model.applySnapshotDemo()
            model.startNewChat()
            model.composerText = "Here's the file I mentioned."
            model.addAttachment(demoPastedImage())
            model.addAttachment(
                ChatAttachment(
                    name: "pasted-note.txt",
                    mimeType: "text/plain",
                    data: Data("Pasted note".utf8)
                )
            )
        }
        if screen == "attachments" {
            model.applySnapshotDemo()
            model.applyAttachmentSnapshotDemo()
        }
        if screen == "error" {
            model.applySnapshotDemo()
            model.applyErrorSnapshotDemo()
        }
        if screen == "notes" || screen == "automations" || screen == "automation-editor" {
            model.applySnapshotDemo()
        }
        #endif
        if screen == "connection" {
            showConnectionEditor(model: model)
        }
        if screen == "model-picker" {
            #if DEBUG
            model.applySnapshotDemo()
            model.togglePinnedModel("gpt-4o")
            model.togglePinnedModel("claude-sonnet")
            #endif
            showModelPicker(
                model: model,
                appearance: value(after: "--snapshot-appearance", in: arguments)
            )
        }
        #if DEBUG
        if screen == "settings" {
            model.applySnapshotDemo()
            showSettings(
                model: model,
                appearance: value(after: "--snapshot-appearance", in: arguments)
            )
        }
        if screen == "settings-sheet" {
            model.applySnapshotDemo()
        }
        #endif

        log("requested \(path) screen=\(screen)")
        if screen == "workspace-collapsed" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NotificationCenter.default.post(
                    name: .nuiToggleSidebar,
                    object: nil
                )
            }
        }
        if screen == "notes" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                NotificationCenter.default.post(name: .nuiShowNotes, object: nil)
            }
        }
        if screen == "automations" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                NotificationCenter.default.post(name: .nuiShowAutomations, object: nil)
            }
        }
        if screen == "automation-editor" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                NotificationCenter.default.post(name: .nuiShowAutomations, object: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                NotificationCenter.default.post(name: .nuiNewAutomation, object: nil)
            }
        }
        if screen == "settings-sheet" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                NotificationCenter.default.post(
                    name: .nuiOpenSettings,
                    object: nil
                )
            }
        }
        #if DEBUG
        if screen.hasPrefix("ptt-") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                let controller = PushToTalkController.sharedInstance
                switch screen {
                case "ptt-listening":
                    controller?.debugShowListening(kind: .talk)
                case "ptt-listening-speak":
                    controller?.debugShowListening(kind: .speak)
                case "ptt-reply":
                    let id = model.applyPushToTalkSnapshotDemo(speaking: false)
                    controller?.debugShowReply(
                        kind: .talk,
                        messageID: id,
                        userText: "How does streaming speech know when to start"
                    )
                case "ptt-speaking":
                    let id = model.applyPushToTalkSnapshotDemo(speaking: true)
                    controller?.debugShowReply(
                        kind: .speak,
                        messageID: id,
                        userText: "How does streaming speech know when to start"
                    )
                case "ptt-notice":
                    controller?.debugShowNotice("No speech heard")
                default:
                    break
                }
            }
        }
        #endif
        if screen == "workspace-search" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NotificationCenter.default.post(
                    name: .nuiFocusSearch,
                    object: nil
                )
            }
        }
        #if DEBUG
        if screen == "folder-detail" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NotificationCenter.default.post(
                    name: .nuiOpenFolderDemo,
                    object: nil
                )
            }
        }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            if screen == "notes" || screen == "automations" || screen == "automation-editor" {
                NSApp.windows.first {
                    $0.isVisible && ($0.contentView?.bounds.width ?? 0) > 40
                }?.setContentSize(NSSize(width: 1280, height: 820))
            }
            poll(
                attempt: 0,
                path: path,
                screen: screen,
                model: model,
                captureDelay: captureDelay
            )
        }
    }

    @MainActor
    private static func demoPastedImage() -> ChatAttachment {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 16, height: 16)).fill()
        image.unlockFocus()
        let representation = image.tiffRepresentation.flatMap {
            NSBitmapImageRep(data: $0)
        }
        let png = representation?.representation(using: .png, properties: [:])
            ?? Data()
        return ChatAttachment(
            name: "Pasted Image.png",
            mimeType: "image/png",
            data: png
        )
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    @MainActor
    private static func showFallbackWindow(model: AppModel) {
        let hosting = NSHostingView(
            rootView: RootView()
                .environment(model)
                .frame(width: 1200, height: 800)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Nui"
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        _fallbackWindow = window
        log("created fallback window")
    }

    @MainActor private static var _pickerWindow: NSWindow?

    @MainActor
    private static func showModelPicker(model: AppModel, appearance: String?) {
        let hosting = NSHostingView(
            rootView: ModelPickerView(mode: .chat)
                .environment(model)
                .frame(width: 460, height: 640)
                .background(NuiColors.background)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Select Model"
        window.appearance = NSAppearance(
            named: appearance == "dark" ? .darkAqua : .aqua
        )
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        _pickerWindow = window
        log("created model picker window")
    }

    @MainActor private static var _fallbackWindow: NSWindow?

    @MainActor private static var _settingsWindow: NSWindow?

    #if DEBUG
    @MainActor
    private static func showSettings(model: AppModel, appearance: String?) {
        // Tall enough that the whole settings scroll fits without clipping.
        let hosting = NSHostingView(
            rootView: SettingsView()
                .environment(model)
                .frame(width: 520, height: 2_000)
                .background(NuiColors.background)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 2_000),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.appearance = NSAppearance(
            named: appearance == "dark" ? .darkAqua : .aqua
        )
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        _settingsWindow = window
        log("created settings window")
    }
    #endif

    @MainActor
    private static func showConnectionEditor(model: AppModel) {
        let hosting = NSHostingView(
            rootView: ConnectionEditorView()
                .environment(model)
                .frame(width: 620, height: 700)
                .background(NuiColors.background)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 700),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "New Connection"
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        editorWindow = window
    }

    @MainActor
    private static func poll(
        attempt: Int,
        path: String,
        screen: String,
        model: AppModel,
        captureDelay: Double
    ) {
        if attempt % 20 == 0 {
            log("poll \(attempt) windows=\(NSApp.windows.count) active=\(NSApp.isActive)")
        }
        if screen != "connection", attempt == 30, !NSApp.windows.contains(where: { $0.isVisible }) {
            showFallbackWindow(model: model)
        }
        #if DEBUG
        let pttTarget: NSWindow? = screen.hasPrefix("ptt-")
            ? PushToTalkController.sharedInstance?.debugPanelWindow
            : nil
        #else
        let pttTarget: NSWindow? = nil
        #endif
        let target: NSWindow? = if screen == "connection" {
            editorWindow
        } else if screen == "model-picker" {
            _pickerWindow
        } else if screen == "settings" {
            _settingsWindow
        } else if screen.hasPrefix("ptt-") {
            pttTarget
        } else if screen == "settings-sheet" {
            #if DEBUG
            MacSettingsWindowController.shared.debugWindow
            #else
            nil
            #endif
        } else if screen == "folder-detail" {
            // Sheets are separate windows; the main window is only dimmed.
            NSApp.windows.first {
                $0.sheetParent != nil
                    && $0.isVisible
                    && ($0.contentView?.bounds.width ?? 0) > 40
            }
        } else {
            NSApp.windows.first {
                $0.contentView != nil && $0.isVisible && ($0.contentView?.bounds.width ?? 0) > 40
            }
        }
        guard let window = target, let view = window.contentView else {
            if attempt >= 200 {
                log("gave up windows=\(NSApp.windows.map { ($0.title, $0.isVisible, $0.frame) })")
                NSApplication.shared.terminate(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                poll(
                    attempt: attempt + 1,
                    path: path,
                    screen: screen,
                    model: model,
                    captureDelay: captureDelay
                )
            }
            return
        }

        log("state composer=\(model.composerText.debugDescription) phase=\(model.phase) attachments=\(model.pendingAttachments.count) streaming=\(model.isStreaming) canSend=\(model.canSend)")

        // Let SwiftUI finish its first layout/async work before drawing.
        DispatchQueue.main.asyncAfter(deadline: .now() + captureDelay) {
            capture(window: window, view: window.contentView?.superview ?? view, path: path)
        }
    }

    @MainActor
    private static func capture(window: NSWindow, view: NSView, path: String) {
        let bounds = view.bounds
        guard bounds.width > 40, bounds.height > 40,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds)
        else {
            log("could not allocate bitmap \(bounds)")
            NSApplication.shared.terminate(nil)
            return
        }
        view.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            log("encode failed")
            NSApplication.shared.terminate(nil)
            return
        }
        try? data.write(to: URL(fileURLWithPath: path))
        log("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        NSApplication.shared.terminate(nil)
        // A presented sheet can keep the modal session alive after terminate.
        exit(0)
    }

    private static func log(_ message: String) {
        let line = "\(Date()) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }
}
#endif
