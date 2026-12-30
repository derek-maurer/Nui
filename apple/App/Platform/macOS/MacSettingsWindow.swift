#if os(macOS)
import AppKit
import SwiftUI

/// Presents Settings as a standard macOS window (title bar with the native
/// close control and a trailing toolbar close button) instead of a sheet,
/// whose chrome hid the close control.
@MainActor
final class MacSettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = MacSettingsWindowController()

    private var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let size = NSSize(width: 600, height: 720)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 420)
        window.tabbingMode = .disallowed
        window.delegate = self

        let hosting = NSHostingView(
            rootView: SettingsView(onClose: { [weak window] in
                window?.close()
            })
            .environment(AppModel.shared)
        )
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting

        if !window.setFrameUsingName("NuiSettingsWindow") {
            window.center()
        }
        window.setFrameAutosaveName("NuiSettingsWindow")
        return window
    }

    #if DEBUG
    var debugWindow: NSWindow? { window }
    #endif
}
#endif
