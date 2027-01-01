@preconcurrency import EventKit
import Foundation
import QuorumCore

enum AppleReminders {
    /// Returns the IDs of the reminders, to update the same ones next time. A finished reminder stays finished.
    @MainActor
    static func save(_ items: [ReminderItem], list: String, previous: [String]) async throws -> [String] {
        guard !items.isEmpty else { throw ServiceError(tr("These minutes have no tasks for Reminders.")) }
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else {
            #if os(macOS)
                throw ServiceError(tr("Quorum may not use Reminders. Turn it on in System Settings → Privacy & Security → Reminders."))
            #else
                throw ServiceError(tr("Quorum may not use Reminders. Allow it in Settings → Apps → Quorum."))
            #endif
        }
        let calendar: EKCalendar
        if let found = store.calendars(for: .reminder).first(where: { $0.title == list && $0.allowsContentModifications }) {
            calendar = found
        } else {
            guard let source = store.defaultCalendarForNewReminders()?.source else { throw ServiceError(tr("Reminders has no account to make a list in.")) }
            calendar = EKCalendar(for: .reminder, eventStore: store)
            calendar.title = list
            calendar.source = source
            try store.saveCalendar(calendar, commit: true)
        }
        let existing = previous.compactMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
        let matches = ReminderItem.match(items, to: existing.map { ($0.calendarItemIdentifier, $0.title ?? "") })
        let saved = try zip(items, matches).map { item, match in
            let reminder = existing.first { $0.calendarItemIdentifier == match } ?? {
                let new = EKReminder(eventStore: store)
                new.calendar = calendar
                return new
            }()
            reminder.title = item.title
            reminder.notes = item.notes
            reminder.dueDateComponents = item.due.map { var day = $0; day.calendar = Calendar(identifier: .gregorian); return day }
            if item.done { reminder.isCompleted = true }
            try store.save(reminder, commit: false)
            return reminder
        }
        try store.commit()
        return saved.map(\.calendarItemIdentifier)
    }
}
