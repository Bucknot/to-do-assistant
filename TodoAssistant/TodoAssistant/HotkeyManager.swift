import Foundation
import Carbon
import AppKit

final class HotkeyManager: @unchecked Sendable {
    private let flog = FileLogger.shared
    private let onToggle: () -> Void
    private var eventHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var registeredConfig: HotkeyConfig?

    init(onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
    }

    deinit {
        stopListening()
    }

    func start(config: HotkeyConfig) {
        stopListening()
        registerHotkey(config: config)
    }

    func stopListening() {
        if let ref = eventHotKeyRef {
            UnregisterEventHotKey(ref)
            eventHotKeyRef = nil
        }
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
        registeredConfig = nil
    }

    private func registerHotkey(config: HotkeyConfig) {
        registeredConfig = config

        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = OSType(0x544F444F) // 'TODO'
        hotKeyID.id = 1

        var eventType = EventTypeSpec()
        eventType.eventClass = OSType(kEventClassKeyboard)
        eventType.eventKind = OSType(kEventHotKeyPressed)

        let handler: EventHandlerUPP = { (_, _, userData) -> OSStatus in
            guard let userData = userData else { return noErr }
            let mgr = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                mgr.onToggle()
            }
            return noErr
        }

        let selfPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            selfPtr,
            &eventHandler
        )

        let status = RegisterEventHotKey(
            config.keyCode,
            config.modifierFlags,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &eventHotKeyRef
        )

        if status != noErr {
            flog.error("Failed to register global hotkey \(config.displayString): status \(status)", category: "Hotkey")
        } else {
            flog.info("Global hotkey registered: \(config.displayString)", category: "Hotkey")
        }
    }
}
