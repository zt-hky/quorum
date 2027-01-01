import QuorumCore
import UserNotifications

/// Says that the minutes are there, or why not, when the app is not in front.
@MainActor
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    /// A notice of this meeting was tapped.
    var open: (String) -> Void = { _ in }

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asked when the first work begins, which is what the notices are about.
    func ask() { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }

    func post(_ meeting: String, _ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound, content.threadIdentifier) = (title, body, .default, "meetings")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: meeting, content: content, trigger: nil))
    }

    func forget(_ meeting: String) { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [meeting]) }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let meeting = response.notification.request.identifier
        await MainActor.run { open(meeting) }
    }
}
