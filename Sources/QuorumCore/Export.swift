import Foundation

public enum Paper: Sendable {
    case a4, letter
    /// In points.
    var size: CGSize { self == .a4 ? CGSize(width: 595, height: 842) : CGSize(width: 612, height: 792) }
    public static var local: Paper { Locale.current.measurementSystem == .us ? .letter : .a4 }
}

public enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case pdf, docx, md, txt, srt
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .pdf: "PDF"
        case .docx: "Word (DOCX)"
        case .md: "Markdown"
        case .txt: tr("Plain text")
        case .srt: tr("Subtitles (SRT)")
        }
    }
    /// `minutes` and `transcript` are what to include; `notes` adds what the user typed.
    public func data(_ meeting: Meeting, minutes: Minutes?, transcript: Transcript?, notes: Bool, paper: Paper = .local) -> Data {
        var document: MeetingDocument { MeetingDocument(meeting, minutes: minutes, transcript: transcript, notes: notes) }
        switch self {
        case .pdf: return Pdf.data(document, paper: paper)
        case .docx: return Docx.data(document, paper: paper)
        case .md:
            var meeting = meeting
            if !notes { meeting.notes = "" }
            return Data(Markdown.document(meeting, minutes: minutes, transcript: transcript).utf8)
        case .txt: return Data(document.text.utf8)
        case .srt: return Data((transcript.map { Subtitles.srt($0, meeting) } ?? "").utf8)
        }
    }

    /// "2026-12-31 Weekly sync", without the extension.
    public static func fileName(_ meeting: Meeting) -> String {
        let day = meeting.startedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash).timeZone(separator: .omitted).locale(Locale(identifier: "en_US_POSIX")))
        var name = String("\(day.prefix(10)) \(meeting.title)".map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }.prefix(120))
        // A file name holds 255 bytes with its extension, and a Vietnamese letter takes up to three.
        while name.utf8.count > 240 { name.removeLast() }
        return name
    }
}

extension Library {
    /// The transcript the user settled on, else the first one.
    public func chosenTranscript(_ meeting: Meeting) -> Transcript? {
        let all = transcripts(meeting.id)
        return all.first { $0.id == meeting.transcriptID } ?? all.first
    }

    public func chosenMinutes(_ meeting: Meeting) -> MinutesRun? {
        let all = minutes(meeting.id)
        return all.first { $0.id == meeting.minutesID } ?? all.first
    }
}
