import Foundation

/// The body of a note in Apple Notes, which is HTML. Notes drops checklists, so tasks are rows with a box to read, and its title is
/// the first heading: setting the name as well would show it twice.
public enum NotesHTML {
    public static func document(_ meeting: Meeting, minutes: Minutes?, transcript: Transcript?) -> String {
        var out = ["<h1>\(escape(meeting.title))</h1>", "<div>\(escape(meeting.startedAt.long)), \(clock(meeting.duration))</div>"]
        func section(_ title: String, _ body: String) {
            if !body.isEmpty { out += ["<div><br></div>", "<h2>\(escape(title))</h2>", body] }
        }
        func list(_ points: [Minutes.Point]) -> String {
            points.isEmpty ? "" : "<ul>" + points.map { "<li>\(escape($0.text))</li>" }.joined() + "</ul>"
        }
        func rows(_ lines: [String]) -> String { lines.map { "<div>\($0.isEmpty ? "<br>" : escape($0))</div>" }.joined() }

        if let m = minutes {
            section(tr("Summary"), m.summary.isEmpty ? "" : rows([m.summary]))
            section(tr("Decisions"), list(m.decisions))
            section(tr("To do"), rows(m.actions.map { a in
                let who = [a.owner, a.due.map { tr("due \($0)") }].compactMap { $0 }.joined(separator: ", ")
                return "\(a.done ? "☑" : "☐") \(a.task)\(who.isEmpty ? "" : " (\(who))")"
            }))
            section(tr("Topics"), m.topics.map { "<h3>\(escape($0.title))</h3>\(list($0.points))" }.joined())
            section((m.kind ?? .general).questions, list(m.questions))
        }
        let notes = meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        section(tr("Notes"), notes.isEmpty ? "" : rows(notes.components(separatedBy: "\n")))
        section(tr("Transcript"), rows(transcript?.turns.map { "\(meeting.name(of: $0.speaker)) (\(clock($0.t0))): \($0.text)" } ?? []))
        return out.joined(separator: "\n")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// What one task of the minutes becomes in Apple Reminders.
public struct ReminderItem: Equatable, Sendable {
    public var title: String
    public var notes: String
    /// A day without a time.
    public var due: DateComponents?
    public var done: Bool

    /// One item per task; with `onlyFor`, only the tasks of that owner.
    public static func from(_ meeting: Meeting, _ minutes: Minutes?, onlyFor owner: String? = nil) -> [ReminderItem] {
        (minutes?.actions ?? []).filter { owner == nil || $0.owner?.compare(owner!, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }.map { a in
            let lines = [a.owner, a.due.map { tr("due \($0)") }, "\(meeting.title), \(meeting.startedAt.long)", "quorum://open?id=\(meeting.id)"]
            return ReminderItem(title: a.task, notes: lines.compactMap { $0 }.joined(separator: "\n"), due: a.dueDate.flatMap(Markdown.day), done: a.done)
        }
    }

    /// Which reminder made last time each item updates: the one with its title, else, for a reworded task, one whose title
    /// no item has. Nil is a new reminder.
    public static func match(_ items: [ReminderItem], to existing: [(id: String, title: String)]) -> [String?] {
        var free = existing
        var out: [String?] = items.map { item in
            guard let i = free.firstIndex(where: { $0.title == item.title }) else { return nil }
            return free.remove(at: i).id
        }
        for i in out.indices where out[i] == nil && !free.isEmpty { out[i] = free.removeFirst().id }
        return out
    }
}
