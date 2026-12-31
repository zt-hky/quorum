import Foundation

/// What of a meeting goes out, as blocks that HTML, plain text, DOCX and PDF each set in their own way.
public struct MeetingDocument: Sendable {
    public struct Task: Sendable, Equatable {
        public var done: Bool
        public var task: RichText
        public var owner: String
        public var due: String
        public var indent = 0
    }

    public enum Block: Sendable, Equatable {
        case title(String), details(String), subheading(RichText), paragraph(RichText, indent: Int = 0), bullet(RichText, indent: Int = 0)
        /// A large heading is one the user made as big as a title.
        case heading(RichText, large: Bool = false)
        case numbered(RichText, number: Int, indent: Int = 0), quote(RichText), divider
        /// The first row is the header.
        case table([[RichText]])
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
            text.split(whereSeparator: \.isNewline).map { .paragraph(RichText(String($0))) }
        }
        func section(_ name: String, _ body: [Block]) {
            if !body.isEmpty { out += [.heading(RichText(name))] + body }
        }

        if let minutes { out += Self.blocks(of: minutes.body) }
        if notes { section(tr("Notes"), lines(meeting.notes)) }
        if let transcript, !transcript.turns.isEmpty {
            if out.count > 2 { out.append(.pageBreak) }
            section(tr("Transcript"), transcript.turns.map {
                .turn(speaker: meeting.name(of: $0.speaker), time: clock($0.t0), text: $0.text)
            })
        }
        blocks = out
    }

    /// The blocks of the minutes as they are printed: times after their lines, neighbouring tasks in one table.
    static func blocks(of body: [Minutes.Block]) -> [Block] {
        var out: [Block] = [], tasks: [Task] = []
        func close() {
            if !tasks.isEmpty { out.append(.tasks(tasks)) }
            tasks = []
        }
        for (block, number) in zip(body, Minutes.Block.numbers(body)) where !block.isBlank {
            let text = block.t.map { block.text + RichText(" (\(clock($0)))") } ?? block.text
            if block.kind == .task {
                tasks.append(Task(done: block.done, task: text, owner: block.owner ?? "", due: block.due ?? "", indent: block.indent))
                continue
            }
            close()
            switch block.kind {
            case .title: out.append(.heading(text, large: true))
            case .heading: out.append(.heading(text))
            case .subheading: out.append(.subheading(text))
            case .paragraph: out.append(.paragraph(text, indent: block.indent))
            case .bullet: out.append(.bullet(text, indent: block.indent))
            case .numbered: out.append(.numbered(text, number: number, indent: block.indent))
            case .quote: out.append(.quote(text))
            case .divider: out.append(.divider)
            case .table:
                let columns = block.rows.map(\.count).max() ?? 0
                if columns > 0 { out.append(.table(block.rows.map { $0 + Array(repeating: RichText(), count: columns - $0.count) })) }
            case .task: break
            }
        }
        close()
        return out
    }

    /// How the columns of a table share a width: by how much is in them, within reason.
    static func widths(_ rows: [[RichText]], in total: Double) -> [Double] {
        let weights = (0..<(rows.first?.count ?? 0)).map { column in
            Double(min(max(rows.map { $0[column].plain.count }.max() ?? 0, 8), 40))
        }
        let sum = weights.reduce(0, +)
        return weights.map { (total * $0 / sum).rounded(.down) }
    }

    /// For chats and plain text fields.
    public var text: String { Self.text(blocks) }

    /// Some blocks of minutes as plain text, for the clipboard.
    public static func text(of body: [Minutes.Block]) -> String { text(blocks(of: body)).trimmingCharacters(in: .newlines) }

    private static func text(_ blocks: [Block]) -> String {
        var out = ""
        func pad(_ level: Int) -> String { String(repeating: "  ", count: level) }
        func line(_ s: RichText, _ indent: String = "") -> String {
            var text = ""
            var runs = s.runs[...]
            while let first = runs.first {
                // Runs of one link are told its address once, after them.
                let link = first.link, group = runs.prefix { $0.link == link }
                let words = group.map(\.text).joined()
                text += link.map { $0 == words ? words : "\(words) (\($0))" } ?? words
                runs = runs.dropFirst(group.count)
            }
            return text.replacingOccurrences(of: "\n", with: "\n" + indent)
        }
        for block in blocks {
            switch block {
            case .title(let s): out += s + "\n"
            case .details(let s): out += s + "\n"
            case .heading(let s, _): out += "\n\(line(s).uppercased(with: L10n.locale))\n"
            case .subheading(let s): out += "\(line(s))\n"
            case .paragraph(let s, let indent): out += pad(indent) + line(s, pad(indent)) + "\n"
            case .bullet(let s, let indent): out += "\(pad(indent))• \(line(s, pad(indent) + "  "))\n"
            case .numbered(let s, let number, let indent): out += "\(pad(indent))\(number). \(line(s, pad(indent) + "   "))\n"
            case .quote(let s): out += "> \(line(s, "> "))\n"
            case .divider: out += "———\n"
            case .table(let rows): out += rows.map { $0.map { line($0.joiningLines(" ")) }.joined(separator: " | ") + "\n" }.joined()
            case .tasks(let tasks):
                for t in tasks {
                    let who = [t.owner, t.due.isEmpty ? "" : tr("due \(t.due)")].filter { !$0.isEmpty }.joined(separator: ", ")
                    out += "\(pad(t.indent))\(Self.box(t.done)) \(line(t.task, pad(t.indent) + "  "))\(who.isEmpty ? "" : " — \(who)")\n"
                }
            case .turn(let speaker, let time, let text): out += "[\(time)] \(speaker): \(text)\n"
            case .pageBreak: break
            }
        }
        return out
    }

    /// With the styles on the elements: Google Docs, Word and Mail drop style sheets when pasting.
    public var html: String {
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(Self.xml(title))</title></head>"
            + "<body style=\"font-family:Arial,Helvetica,sans-serif;font-size:11pt\">\n"
            + Self.html(blocks) + "</body></html>\n"
    }

    static func html(_ blocks: [Block]) -> String {
        let cell = "border:1px solid #b4b4b4;padding:4px 8px;vertical-align:top;text-align:left"
        let shade = "background-color:#f0f0f0"
        var out = "", lists = HTMLLists()
        for block in blocks {
            switch block {
            case .bullet(let s, let indent): lists.item("ul", indent, Self.html(s), into: &out)
            case .numbered(let s, _, let indent): lists.item("ol", indent, Self.html(s), into: &out)
            default: lists.close(into: &out)
            }
            switch block {
            case .title(let s): out += "<h1 style=\"font-size:18pt\">\(Self.xml(s))</h1>\n"
            case .details(let s): out += "<p style=\"color:#666666\">\(Self.xml(s))</p>\n"
            case .heading(let s, let large): out += "<h2 style=\"font-size:\(large ? 16 : 14)pt\">\(Self.html(s))</h2>\n"
            case .subheading(let s): out += "<h3 style=\"font-size:12pt\">\(Self.html(s))</h3>\n"
            case .paragraph(let s, let indent):
                out += "<p\(indent > 0 ? " style=\"margin-left:\(indent * 24)pt\"" : "")>\(Self.html(s))</p>\n"
            case .quote(let s):
                out += "<blockquote style=\"margin:0 0 0 4pt;padding-left:10pt;border-left:3px solid #b4b4b4;color:#555555\"><p>\(Self.html(s))</p></blockquote>\n"
            case .divider: out += "<hr>\n"
            case .table(let rows):
                out += "<table border=\"1\" style=\"border-collapse:collapse;width:100%\">\n"
                for (i, row) in rows.enumerated() {
                    let tag = i == 0 ? "th" : "td", style = i == 0 ? "\(cell);\(shade)" : cell
                    out += "<tr>" + row.map { "<\(tag) style=\"\(style)\">\(Self.html($0))</\(tag)>" }.joined() + "</tr>\n"
                }
                out += "</table>\n"
            case .tasks(let tasks):
                out += "<table border=\"1\" style=\"border-collapse:collapse;width:100%\">\n<tr>"
                out += ([""] + Self.taskColumns).map { "<th style=\"\(cell);\(shade)\">\(Self.xml($0))</th>" }.joined() + "</tr>\n"
                for t in tasks {
                    let task = t.indent > 0 ? "<div style=\"margin-left:\(t.indent * 16)pt\">\(Self.html(t.task))</div>" : Self.html(t.task)
                    out += "<tr>" + [Self.box(t.done), task, Self.xml(t.owner), Self.xml(t.due)].map { "<td style=\"\(cell)\">\($0)</td>" }.joined() + "</tr>\n"
                }
                out += "</table>\n"
            case .turn(let speaker, let time, let text):
                out += "<p><b>\(Self.xml(speaker))</b> <span style=\"color:#666666\">\(time)</span><br>\(Self.xml(text))</p>\n"
            case .bullet, .numbered, .pageBreak: break
            }
        }
        lists.close(into: &out)
        return out
    }

    /// `highlight` off leaves the marking out, for apps that would show its tag.
    static func html(_ text: RichText, highlight: Bool = true) -> String {
        text.runs.map { run in
            var out = Self.xml(run.text).replacingOccurrences(of: "\n", with: "<br>")
            if run.style.contains(.code) { out = "<code style=\"background-color:#eeeeee\">\(out)</code>" }
            if run.style.contains(.bold) { out = "<b>\(out)</b>" }
            if run.style.contains(.italic) { out = "<i>\(out)</i>" }
            if run.style.contains(.underline) { out = "<u>\(out)</u>" }
            if run.style.contains(.strikethrough) { out = "<s>\(out)</s>" }
            if highlight, run.style.contains(.highlight) { out = "<span style=\"background-color:#fff2a8\">\(out)</span>" }
            if let link = run.link { out = "<a href=\"\(Self.xml(link))\">\(out)</a>" }
            return out
        }.joined()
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

/// The lists that are open while HTML is written, one inside another.
struct HTMLLists {
    private var open: [String] = []

    /// An item at `level`; its end tag waits, because a list inside it goes before that.
    mutating func item(_ tag: String, _ level: Int, _ content: String, into out: inout String) {
        while open.count > level + 1 || open.count == level + 1 && open[level] != tag { closeOne(into: &out) }
        if open.count == level + 1 {
            out += "</li>\n"
        } else {
            while open.count <= level {
                open.append(tag)
                out += "<\(tag)>\n"
                if open.count <= level { out += "<li>" }
            }
        }
        out += "<li>\(content)"
    }

    mutating func close(into out: inout String) {
        while !open.isEmpty { closeOne(into: &out) }
    }

    private mutating func closeOne(into out: inout String) {
        out += "</li>\n</\(open.removeLast())>\n"
    }
}
