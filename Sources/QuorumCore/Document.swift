import Foundation

/// What of a meeting goes out, as blocks that HTML, plain text, DOCX and PDF each set in their own way.
public struct MeetingDocument: Sendable {
    public struct Task: Sendable, Equatable {
        public var done: Bool
        public var task: String
        public var owner: String
        public var due: String
    }

    public enum Block: Sendable, Equatable {
        case title(String), details(String), heading(String), subheading(String), paragraph(String), bullet(String)
        case tasks([Task])
        case turn(speaker: String, time: String, text: String)
        /// Only paged formats care.
        case pageBreak
    }

    public var title: String
    public var blocks: [Block]

    public static var taskColumns: [String] { [tr("Task"), tr("Owner"), tr("Due")] }
    public static func box(_ done: Bool) -> String { done ? "☑" : "☐" }

    /// `notes` adds what the user typed during the meeting.
    public init(_ meeting: Meeting, minutes: Minutes?, transcript: Transcript?, notes: Bool) {
        title = meeting.title
        var details = "\(meeting.startedAt.long), \(clock(meeting.duration))"
        if let app = meeting.app { details += ", \(app)" }
        var out: [Block] = [.title(meeting.title), .details(details)]

        func lines(_ text: String) -> [Block] {
            text.split(whereSeparator: \.isNewline).map { .paragraph(String($0)) }
        }
        func stamped(_ text: String, _ t: Double?) -> String { t.map { "\(text) (\(clock($0)))" } ?? text }
        func section(_ name: String, _ body: [Block]) {
            if !body.isEmpty { out += [.heading(name)] + body }
        }
        func bullets(_ points: [Minutes.Point]) -> [Block] { points.map { .bullet(stamped($0.text, $0.t)) } }

        if let m = minutes {
            section(tr("Summary"), lines(m.summary))
            section(tr("Decisions"), bullets(m.decisions))
            section(tr("To do"), m.actions.isEmpty ? [] : [.tasks(m.actions.map {
                Task(done: $0.done, task: stamped($0.task, $0.t), owner: $0.owner ?? "", due: $0.due ?? "")
            })])
            section(tr("Topics"), m.topics.flatMap { [.subheading($0.title)] + bullets($0.points) })
            section((m.kind ?? .general).questions, bullets(m.questions))
        }
        if notes { section(tr("Notes"), lines(meeting.notes)) }
        if let transcript, !transcript.turns.isEmpty {
            if out.count > 2 { out.append(.pageBreak) }
            section(tr("Transcript"), transcript.turns.map {
                .turn(speaker: meeting.name(of: $0.speaker), time: clock($0.t0), text: $0.text)
            })
        }
        blocks = out
    }

    /// For chats and plain text fields.
    public var text: String {
        var out = ""
        for block in blocks {
            switch block {
            case .title(let s): out += s + "\n"
            case .details(let s): out += s + "\n"
            case .heading(let s): out += "\n\(s.uppercased(with: L10n.locale))\n"
            case .subheading(let s): out += "\(s)\n"
            case .paragraph(let s): out += s + "\n"
            case .bullet(let s): out += "• \(s)\n"
            case .tasks(let tasks):
                for t in tasks {
                    let who = [t.owner, t.due.isEmpty ? "" : tr("due \(t.due)")].filter { !$0.isEmpty }.joined(separator: ", ")
                    out += "\(Self.box(t.done)) \(t.task)\(who.isEmpty ? "" : " — \(who)")\n"
                }
            case .turn(let speaker, let time, let text): out += "[\(time)] \(speaker): \(text)\n"
            case .pageBreak: break
            }
        }
        return out
    }

    /// With the styles on the elements: Google Docs, Word and Mail drop style sheets when pasting.
    public var html: String {
        let cell = "border:1px solid #b4b4b4;padding:4px 8px;vertical-align:top;text-align:left"
        var out = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(Self.xml(title))</title></head>"
            + "<body style=\"font-family:Arial,Helvetica,sans-serif;font-size:11pt\">\n"
        var list = false
        for block in blocks {
            var bullet = false
            if case .bullet = block { bullet = true }
            if bullet != list { out += bullet ? "<ul>\n" : "</ul>\n" }
            list = bullet
            switch block {
            case .title(let s): out += "<h1 style=\"font-size:18pt\">\(Self.xml(s))</h1>\n"
            case .details(let s): out += "<p style=\"color:#666666\">\(Self.xml(s))</p>\n"
            case .heading(let s): out += "<h2 style=\"font-size:14pt\">\(Self.xml(s))</h2>\n"
            case .subheading(let s): out += "<h3 style=\"font-size:12pt\">\(Self.xml(s))</h3>\n"
            case .paragraph(let s): out += "<p>\(Self.xml(s))</p>\n"
            case .bullet(let s): out += "<li>\(Self.xml(s))</li>\n"
            case .tasks(let tasks):
                out += "<table border=\"1\" style=\"border-collapse:collapse;width:100%\">\n<tr>"
                out += ([""] + Self.taskColumns).map { "<th style=\"\(cell);background-color:#f0f0f0\">\(Self.xml($0))</th>" }.joined() + "</tr>\n"
                for t in tasks {
                    out += "<tr>" + [Self.box(t.done), t.task, t.owner, t.due].map { "<td style=\"\(cell)\">\(Self.xml($0))</td>" }.joined() + "</tr>\n"
                }
                out += "</table>\n"
            case .turn(let speaker, let time, let text):
                out += "<p><b>\(Self.xml(speaker))</b> <span style=\"color:#666666\">\(time)</span><br>\(Self.xml(text))</p>\n"
            case .pageBreak: break
            }
        }
        if list { out += "</ul>\n" }
        return out + "</body></html>\n"
    }

    /// Text for HTML and XML; control characters, U+FFFE and U+FFFF are not allowed in either.
    static func xml(_ s: String) -> String {
        var out = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t", "\n": out.unicodeScalars.append(c)
            default: if c.value >= 32, c.value != 0xFFFE, c.value != 0xFFFF { out.unicodeScalars.append(c) }
            }
        }
        return out
    }
}
