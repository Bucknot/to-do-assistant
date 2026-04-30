import SwiftUI
import AppKit

/// Holds a strong reference to the settings NSWindow so it survives its own close animation.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func showSettings(settings: ProviderSettings) {
        if let existing = window, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "Todo Assistant Settings"
        w.center()
        w.contentView = NSHostingView(rootView: SettingsView(settings: settings))
        w.isReleasedWhenClosed = false
        w.level = .floating
        self.window = w

        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
