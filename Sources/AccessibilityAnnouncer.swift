import AppKit

/// Короткая озвучка результата действия, которое не переносит фокус:
/// проверка ссылки, подтверждение в тосте. Без такого запроса VoiceOver
/// не узнаёт, что текст в окне изменился.
@MainActor
enum AccessibilityAnnouncer {
    static func announce(_ text: String, priority: NSAccessibilityPriorityLevel = .medium) {
        let announcement = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !announcement.isEmpty else { return }
        // Документация NSAccessibility требует публиковать запрос у элемента приложения.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: announcement,
            .priority: priority.rawValue
        ])
    }
}
