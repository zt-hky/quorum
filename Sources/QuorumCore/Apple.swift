import Foundation

/// The body of a note in Apple Notes, which is HTML. Notes drops checklists, so tasks are rows with a box to read, and its title is
/// the first heading: setting the name as well would show it twice.
public enum NotesHTML {
    public static func document(_ meeting: Meeting, minutes: Minutes?, transcript: Transcript?) -> String {
        var out = ["<h1>\(escape(meeting.title))</h1>", "<div>\(escape(meeting.startedAt.long)), \(clock(meeting.duration))</div>"]
        func heading(_ level: Int, _ html: String) {
            if level < 3 { out.append("<div><br></div>") }
            out.append("<h\(level)>\(html)</h\(level)>")
        }
        func rows(_ lines: [String]) -> String { lines.map { "<div>\($0.isEmpty ? "<br>" : escape($0))</div>" }.joined() }
        func section(_ title: String, _ body: String) {
            guard !body.isEmpty else { return }
            heading(2, escape(title))
            out.append(body)
        }

        if let minutes { out += body(minutes.body, times: minutes.blocks != nil) }
        let notes = meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        section(tr("Notes"), notes.isEmpty ? "" : rows(notes.components(separatedBy: "\n")))
        section(tr("Transcript"), rows(transcript?.turns.map { "\(meeting.name(of: $0.speaker)) (\(clock($0.t0))): \($0.text)" } ?? []))
        return out.joined(separator: "\n")
    }

    /// Some blocks of minutes for the clipboard, which Notes, mail and documents take as they are.
    public static func fragment(_ blocks: [Minutes.Block]) -> String { body(blocks, times: true).joined(separator: "\n") }

    /// The minutes in the elements Notes keeps. Times are said for a document the user edited.
    private static func body(_ blocks: [Minutes.Block], times: Bool) -> [String] {
        var out: [String] = [], lists = HTMLLists(), list = "", tasks: [String] = []
        func close() {
            lists.close(into: &list)
            if !list.isEmpty { out.append(list.replacingOccurrences(of: "\n", with: "")) }
            list = ""
        }
        func closeTasks() {
            if !tasks.isEmpty { out.append(tasks.joined()) }
            tasks = []
        }
        func heading(_ level: Int, _ html: String) {
            if level < 3 { out.append("<div><br></div>") }
            out.append("<h\(level)>\(html)</h\(level)>")
        }
        for block in blocks where !block.isBlank {
            let stamp = times ? block.t.map { RichText(" (\(clock($0)))") } : nil
            let text = stamp.map { block.text + $0 } ?? block.text
            let html = MeetingDocument.html(text, highlight: false)
            if block.kind != .bullet, block.kind != .numbered { close() }
            if block.kind != .task { closeTasks() }
            switch block.kind {
            case .title: heading(1, html)
            case .heading: heading(2, html)
            case .subheading: heading(3, html)
            case .paragraph: out.append("<div>\(html)</div>")
            case .bullet: lists.item("ul", block.indent, html, into: &list)
            case .numbered: lists.item("ol", block.indent, html, into: &list)
            case .task:
                let who = [block.owner, block.due.map { tr("due \($0)") }].compactMap { $0 }.joined(separator: ", ")
                let indent = String(repeating: "&nbsp;&nbsp;&nbsp;&nbsp;", count: block.indent)
                tasks.append("<div>\(indent)\(MeetingDocument.box(block.done)) \(MeetingDocument.html(block.text, highlight: false))\(who.isEmpty ? "" : " (\(escape(who)))")\(stamp.map { escape($0.plain) } ?? "")</div>")
            case .quote: out.append("<blockquote><div><i>\(html)</i></div></blockquote>")
            case .divider: out.append("<div>———</div>")
            case .table:
                let rows = block.rows.enumerated().map { i, row in
                    "<tr>" + row.map { cell in
                        let html = MeetingDocument.html(cell, highlight: false)
                        return "<td><div>\(i == 0 && !html.isEmpty ? "<b>\(html)</b>" : html.isEmpty ? "<br>" : html)</div></td>"
                    }.joined() + "</tr>"
                }
                out.append("<table><tbody>\(rows.joined())</tbody></table>")
            }
        }
        close()
        closeTasks()
        return out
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
