import Foundation
import ServiceManagement
import UserNotifications

/// Starting Converter when you log in, through macOS's login items (System Settings › General ›
/// Login Items), so the wheel is always ready.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Turns starting at login on or off. Returns a message if macOS refused.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// Shows a notification when a conversion started from the wheel fails, because the window
/// that would show the error may not be open.
@MainActor
enum FailureNotifier {
    private static var asked = false

    /// Asks once for permission to show notifications. macOS shows its own prompt the first time.
    static func askPermission() {
        guard !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func notify(file: String, reason: String) {
        let content = UNMutableNotificationContent()
        content.title = "Couldn't convert \(file)"
        content.body = reason
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
