import Foundation
import Carbon
import SwiftUI

extension Notification.Name {
    static let showPanelHotkeyDidChange = Notification.Name("TodoAssistant.showPanelHotkeyDidChange")
}

/// Carbon virtual key + modifiers (same shape as Keyva’s global hotkey config).
struct HotkeyConfig: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifierFlags: UInt32

    /// ⌘⇧Z — toggles the assistant panel (global).
    static let defaultShowPanel = HotkeyConfig(
        keyCode: UInt32(kVK_ANSI_Z),
        modifierFlags: UInt32(cmdKey | shiftKey)
    )

    /// ⌘K — clear chat when the input field is focused (local).
    static let defaultClearConversation = HotkeyConfig(
        keyCode: UInt32(kVK_ANSI_K),
        modifierFlags: UInt32(cmdKey)
    )

    var displayString: String {
        var parts: [String] = []
        if modifierFlags & UInt32(cmdKey) != 0 { parts.append("⌘") }
        if modifierFlags & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if modifierFlags & UInt32(optionKey) != 0 { parts.append("⌥") }
        if modifierFlags & UInt32(controlKey) != 0 { parts.append("⌃") }
        parts.append(Self.keyCodeToLabel(keyCode))
        return parts.joined()
    }

    /// Modifiers for SwiftUI `keyboardShortcut` / `KeyPress` comparison.
    var swiftUIEventModifiers: SwiftUI.EventModifiers {
        var m: SwiftUI.EventModifiers = []
        if modifierFlags & UInt32(cmdKey) != 0 { m.insert(.command) }
        if modifierFlags & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if modifierFlags & UInt32(optionKey) != 0 { m.insert(.option) }
        if modifierFlags & UInt32(controlKey) != 0 { m.insert(.control) }
        return m
    }

    /// Unshifted US-layout character for keys we can wire to `onKeyPress` / `keyboardShortcut`.
    var swiftUIKeyCharacter: Character? {
        Self.unshiftedCharacter(forKeyCode: keyCode)
    }

    var canUseAsChatLocalShortcut: Bool { swiftUIKeyCharacter != nil }

    private static func keyCodeToLabel(_ keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "⎋"
        case kVK_Tab: return "⇥"
        default:
            if let c = unshiftedCharacter(forKeyCode: keyCode) {
                return String(c).uppercased()
            }
            return "?"
        }
    }

    private static func unshiftedCharacter(forKeyCode keyCode: UInt32) -> Character? {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "a"
        case kVK_ANSI_S: return "s"
        case kVK_ANSI_D: return "d"
        case kVK_ANSI_F: return "f"
        case kVK_ANSI_H: return "h"
        case kVK_ANSI_G: return "g"
        case kVK_ANSI_Z: return "z"
        case kVK_ANSI_X: return "x"
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_V: return "v"
        case kVK_ANSI_B: return "b"
        case kVK_ANSI_Q: return "q"
        case kVK_ANSI_W: return "w"
        case kVK_ANSI_E: return "e"
        case kVK_ANSI_R: return "r"
        case kVK_ANSI_Y: return "y"
        case kVK_ANSI_T: return "t"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_O: return "o"
        case kVK_ANSI_U: return "u"
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_I: return "i"
        case kVK_ANSI_P: return "p"
        case kVK_ANSI_L: return "l"
        case kVK_ANSI_J: return "j"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_K: return "k"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_N: return "n"
        case kVK_ANSI_M: return "m"
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Grave: return "`"
        default:
            return nil
        }
    }
}
