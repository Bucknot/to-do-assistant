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

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.panel?.makeKeyAndOrderFront(nil)
            self?.viewModel.focusInput()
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
            guard event.modifierFlags.contains(.command) else { return event }
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
            guard ch == "f" else { return event }
            self.viewModel.focusTaskSearch()
            return nil
        }
    }

    private func stopPanelKeyCommandMonitor() {
        if let panelKeyCommandMonitor {
            NSEvent.removeMonitor(panelKeyCommandMonitor)
            self.panelKeyCommandMonitor = nil
        }
    }
}
