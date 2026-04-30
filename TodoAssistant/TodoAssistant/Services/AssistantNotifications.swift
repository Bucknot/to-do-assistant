import Foundation
import UserNotifications

enum AssistantNotifications {
    static let categoryId = "assistant.reply"
    static let openActionIdentifier = "open"

    static func registerOnLaunch() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            FileLogger.shared.info("Notifications: alert authorization \(granted ? "granted" : "denied")", category: "App")
        }

        let open = UNNotificationAction(
            identifier: openActionIdentifier,
            title: "Show Assistant",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: categoryId,
            actions: [open],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    /// Delivers when the chat panel is not visible so the user still sees the outcome.
    @MainActor
    static func deliverIfPanelHidden(fullText: String, isError: Bool, isPanelVisible: () -> Bool) {
        guard !isPanelVisible() else { return }

        let collapsed = fullText
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let maxLen = 320
        let body: String
        if collapsed.count <= maxLen {
            body = collapsed.isEmpty ? (isError ? "Something went wrong." : "Done.") : collapsed
        } else {
            body = String(collapsed.prefix(maxLen)) + "…"
        }

        let content = UNMutableNotificationContent()
        content.title = isError ? "Todo Assistant — error" : "Todo Assistant"
        content.body = body
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.threadIdentifier = "assistant-chat"

        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                FileLogger.shared.error("Notification delivery failed: \(error)", category: "App")
            }
        }
    }
}
