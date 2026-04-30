import SwiftUI
import Carbon
import AppKit

// MARK: - Row (Keyva-style recorder)

struct HotkeyRecorderRow: View {
    @Binding var config: HotkeyConfig
    @Binding var isRecording: Bool
    let onRecord: (UInt32, UInt32) -> Void
    let onStartRecording: () -> Void
    let onCancelRecording: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isRecording {
                ZStack {
                    HStack(spacing: 8) {
                        ProgressView()
                            .scaleEffect(0.6)
                            .controlSize(.small)
                        Text("Press any key combination…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { onCancelRecording() }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.3), lineWidth: 1)
                    )

                    HotkeyRecorderOverlay(
                        isRecording: $isRecording,
                        onRecord: onRecord,
                        onCancel: onCancelRecording
                    )
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
            } else {
                HStack(spacing: 10) {
                    Text(config.displayString)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(NSColor.textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Button("Change…") { onStartRecording() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Overlay + NSView (captures key while recording)

struct HotkeyRecorderOverlay: NSViewRepresentable {
    @Binding var isRecording: Bool
    let onRecord: (UInt32, UInt32) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = HotkeyRecorderNSView()
        view.onKeyPress = { keyCode, modifierFlags in
            onRecord(keyCode, modifierFlags)
        }
        view.onEscape = { onCancel() }
        view.onRequestFocus = { [weak view] in
            view?.stealKeyboardFocus()
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? HotkeyRecorderNSView else { return }
        if isRecording {
            if !view.isCapturing {
                view.prepareForCapture()
                context.coordinator.scheduleStealFocus(from: view)
            }
        } else {
            context.coordinator.cancelPendingFocusWork()
            view.isCapturing = false
        }
    }

    final class Coordinator {
        private var focusWorkItem: DispatchWorkItem?

        func cancelPendingFocusWork() {
            focusWorkItem?.cancel()
            focusWorkItem = nil
        }

        fileprivate func scheduleStealFocus(from view: HotkeyRecorderNSView) {
            cancelPendingFocusWork()
            let steal = { [weak view] in
                view?.stealKeyboardFocus()
            }
            DispatchQueue.main.async { steal() }
            let item = DispatchWorkItem { steal() }
            focusWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: item)
        }
    }
}

private final class HotkeyRecorderNSView: NSView {
    var onKeyPress: ((UInt32, UInt32) -> Void)?
    var onEscape: (() -> Void)?
    var onRequestFocus: (() -> Void)?

    var isCapturing = false

    override var acceptsFirstResponder: Bool { true }

    func prepareForCapture() {
        isCapturing = true
    }

    func stealKeyboardFocus() {
        guard isCapturing, window != nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        window?.makeFirstResponder(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard isCapturing, window != nil else { return }
        onRequestFocus?()
    }

    override func mouseDown(with event: NSEvent) {
        if isCapturing {
            stealKeyboardFocus()
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }

        let modifierFlags = event.modifierFlags
        var carbonModifiers: UInt32 = 0
        if modifierFlags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
        if modifierFlags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
        if modifierFlags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
        if modifierFlags.contains(.control) { carbonModifiers |= UInt32(controlKey) }

        if carbonModifiers != 0 {
            onKeyPress?(UInt32(event.keyCode), carbonModifiers)
        }
    }
}
