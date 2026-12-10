import SwiftUI
import AppKit

// MARK: - Dependencies
// PanelController receives storeVM via PanelViewModel init (no .shared access after construction).

@MainActor
final class PanelController: ObservableObject {
    private var panel: FloatingPanel?
    private let viewModel: PanelViewModel

    init() {
        let storeVM = TodoStoreViewModel.shared
        let vm = PanelViewModel(storeVM: storeVM)
        self.viewModel = vm
        vm.isAssistantPanelVisible = { [weak self] in
            guard let self else { return false }
            return self.panel?.isVisible == true
        }
    }

    func togglePanel() {
        if let panel = panel, panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private var clickOutsideMonitor: Any?
    private var panelKeyCommandMonitor: Any?

    func showPanel() {
        NotificationCenter.default.post(name: .panelDidShow, object: nil)

        if panel == nil {
            let contentView = PanelContentView(viewModel: viewModel)
            let hostingView = NSHostingView(rootView: contentView)
            // Round the corners at the layer level (cheap, done by the compositor) rather
            // than with a SwiftUI clipShape over the whole view tree.
            hostingView.wantsLayer = true
            hostingView.layer?.cornerRadius = 16
            hostingView.layer?.cornerCurve = .continuous
            hostingView.layer?.masksToBounds = true

            let screenHeight = NSScreen.main?.visibleFrame.height ?? 900
            let panelHeight = floor(screenHeight * 0.75)

            let p = FloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: FloatingPanel.panelWidth, height: panelHeight),
                backing: .buffered,
                defer: false
            )
            p.contentView = hostingView
            p.positionNearTopCenter()
            p.onClose = { [weak self] in
                self?.hidePanel()
            }
            self.panel = p
        }

        NSApp.activate(ignoringOtherApps: true)
        panel?.alphaValue = 0.0
        panel?.makeKeyAndOrderFront(nil)
        panel?.positionNearTopCenter()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel?.animator().alphaValue = 1.0
        }

        // Default to the chat box, unless the user already asked for something else
        // (e.g. pressed ⌘N) in the moment between the hotkey and this firing.
        let serialAtShow = viewModel.focusSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.panel?.makeKeyAndOrderFront(nil)
            guard self.viewModel.focusSerial == serialAtShow else { return }
            self.viewModel.requestFocus(.chatInput)
        }

        startClickOutsideMonitor()
        startPanelKeyCommandMonitor()
    }

    func clearChat() {
        viewModel.clearConversation()
    }

    /// Opens or focuses the panel (e.g. from a notification action).
    func openPanelFromNotification() {
        if let panel, panel.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            startPanelKeyCommandMonitor()
        } else {
            showPanel()
        }
    }

    func hidePanel() {
        guard let panel = panel, panel.isVisible else { return }
        stopClickOutsideMonitor()
        stopPanelKeyCommandMonitor()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            Task { @MainActor [weak self] in
                self?.panel?.orderOut(nil)
            }
        })
    }

    private func startClickOutsideMonitor() {
        stopClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.hidePanel()
            }
        }
    }

    private func stopClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }

    private func startPanelKeyCommandMonitor() {
        stopPanelKeyCommandMonitor()
        panelKeyCommandMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard self.panel?.isKeyWindow == true else { return event }
            return self.handlePanelKeyCommand(event) ? nil : event
        }
    }

    /// Panel-wide ⌘ shortcuts. They live here, not in `.keyboardShortcut` on buttons, so they
    /// work the same no matter which pane or text field has focus. A SwiftUI shortcut depends
    /// on the button being on screen and on the focused text field not eating the key first.
    private func handlePanelKeyCommand(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "f":
            viewModel.requestFocus(.taskSearch)
            return true
        case "n":
            viewModel.requestFocus(.newTask)
            return true
        default:
            return false
        }
    }

    private func stopPanelKeyCommandMonitor() {
        if let panelKeyCommandMonitor {
            NSEvent.removeMonitor(panelKeyCommandMonitor)
            self.panelKeyCommandMonitor = nil
        }
    }
}
