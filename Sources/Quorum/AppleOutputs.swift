@preconcurrency import EventKit
import Foundation
import QuorumCore

/// Apple Notes through AppleScript: it has no API. macOS asks once whether Quorum may control Notes.
enum AppleNotes {
    /// Replaces the note made last time only while it is in our folder and nobody touched it since; a note the user edited is kept.
    static let script = """
        on run argv
            set {folderName, noteID, oldStamp, htmlFile} to argv
            set theHTML to read (POSIX file htmlFile) as «class utf8»
            tell application "Notes"
                if not (exists folder folderName) then make new folder with properties {name:folderName}
                set theNote to missing value
                if noteID is not "" and (exists note id noteID of folder folderName) then
                    set found to note id noteID of folder folderName
                    if ((modification date of found) as string) is oldStamp then set theNote to found
                end if
                if theNote is missing value then
                    set theNote to make new note at folder folderName with properties {body:theHTML}
                else
                    set body of theNote to theHTML
                end if
                return (id of theNote) & linefeed & ((modification date of theNote) as string)
            end tell
        end run
        """

    static func save(_ html: String, folder: String, note: String?, revision: String?) async throws -> (id: String, revision: String) {
        try await offMain {
            let file = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString).html")
            try Data(html.utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let process = Process(), output = Pipe(), errors = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/osascript")
            process.arguments = ["-e", script, folder, note ?? "", revision ?? "", file.path]
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            // Both are short, so reading them in turn cannot fill a pipe.
            let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            let lines = out.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
            guard process.terminationStatus == 0, lines.count == 2 else {
                if problem.contains("-1743") {
                    throw ServiceError(tr("Quorum may not use Notes. Turn it on in System Settings → Privacy & Security → Automation."))
                }
                throw ServiceError(tr("Notes did not save the note. \(problem.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300))"))
            }
            return (lines[0], lines[1])
        }
    }
}

enum AppleReminders {
    /// Returns the IDs of the reminders, to update the same ones next time. A finished reminder stays finished.
    @MainActor
    static func save(_ items: [ReminderItem], list: String, previous: [String]) async throws -> [String] {
        guard !items.isEmpty else { throw ServiceError(tr("These minutes have no tasks for Reminders.")) }
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else {
            throw ServiceError(tr("Quorum may not use Reminders. Turn it on in System Settings → Privacy & Security → Reminders."))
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
