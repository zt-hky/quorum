import QuorumCore
import SwiftUI
import UniformTypeIdentifiers

/// Everything one can do with a finished meeting: send it to the user's outputs, make a note of it, or hand a file on.
struct SendSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let meeting: Meeting
    @State private var minutes: Minutes?
    @State private var transcript: Transcript?
    @State private var successes = 0
    @State private var manages = false
    /// The output that was just added, whose page is shown.
    @State private var added: String?

    var body: some View {
        // As it is now: sending changes it.
        let meeting = model.meeting(self.meeting.id) ?? self.meeting
        let hasText = minutes != nil || transcript != nil || !meeting.notes.isEmpty
        let tracks = ["mic", "system"].compactMap { model.library.sound(meeting.id, $0) }
        NavigationStack {
            List {
                if model.settings.outputs.isEmpty {
                    Section {
                        Text(tr("Send the minutes where your team reads them.")).foregroundStyle(Ink.quiet)
                        Button { added = model.add(.notion) } label: {
                            SendRow(symbol: Output.notion.symbol, name: tr("Connect Notion"), state: tr("Sign in once, then one tap sends."))
                        }
                        .buttonStyle(.plain)
                        note(meeting, hasText)
                    }
                } else {
                    Section {
                        // Apple Notes has its own row below.
                        ForEach(model.settings.outputs.filter { $0.isOn && $0.kind != "notes" }) { row($0, meeting) }
                        note(meeting, hasText)
                    }
                }
                Section(tr("Share a file")) {
                    ForEach([ExportFormat.pdf, .docx, .md]) { format in
                        file(SharedFile(format: format, meeting: meeting, minutes: minutes, transcript: transcript, tracks: tracks), format.name, "doc")
                    }
                    .disabled(!hasText)
                    if !tracks.isEmpty {
                        file(SharedFile(format: nil, meeting: meeting, minutes: nil, transcript: nil, tracks: tracks), tr("Audio"), "waveform")
                    }
                }
                .disabled(meeting.state == .recording)
                Section {
                    Button(tr("Add a place to send to"), systemImage: "plus") { manages = true }.frame(minHeight: 44)
                }
            }
            .navigationTitle(tr("Send")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done")) { dismiss() } } }
            .navigationDestination(isPresented: $manages) { OutputsPage() }
            .navigationDestination(item: $added) { OutputPage(id: $0) }
        }
        .sensoryFeedback(.success, trigger: successes)
        .task(id: [meeting.minutesID, meeting.transcriptID]) {
            let library = model.library
            guard let read = try? await offMain({ (library.chosenMinutes(meeting)?.minutes, library.chosenTranscript(meeting)) }), !Task.isCancelled else { return }
            (minutes, transcript) = read
        }
    }

    @ViewBuilder private func row(_ output: Output, _ meeting: Meeting) -> some View {
        let isSending = model.isSending(meeting.id, to: output.id)
        let failure = model.deliveries.last(output.id, meeting.id)?.error
        let sent = meeting.sent.first { $0.destination == output.id }
        let again = model.deliveries.pending(output.id, meeting.id)?.due.map { tr("trying again at \($0.time)") }
        let state: String = isSending ? tr("Sending…")
            : failure.map { [$0, again].compactMap(\.self).joined(separator: " · ") } ?? sent.map { tr("Sent \($0.at.long)") } ?? tr("Not sent yet")
        Button { send(meeting.id, output.id) } label: {
            SendRow(symbol: output.symbol, name: output.name, state: state, isWrong: !isSending && failure != nil) {
                if isSending { ProgressView() } else {
                    Image(systemName: failure != nil ? "arrow.clockwise" : sent != nil ? "checkmark.circle.fill" : "paperplane")
                        .foregroundStyle(failure != nil ? Ink.warning : sent != nil ? Ink.done : Ink.mine).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain).disabled(isSending || meeting.state == .recording)
        .accessibilityHint(sent == nil ? tr("Sends the meeting") : tr("Sends it again and updates what was made"))
        // A file in a folder has no page to open.
        if let link = sent?.link.flatMap(URL.init), !link.isFileURL {
            Link(destination: link) { Label(tr("Open in \(output.name)"), systemImage: "arrow.up.right").frame(minHeight: 44) }
        }
    }

    private func send(_ id: String, _ output: String) {
        Task {
            do {
                try await model.send(id, to: output)
                successes += 1
            } catch {
                // The row says why, from the delivery log.
            }
        }
    }

    private func note(_ meeting: Meeting, _ hasText: Bool) -> some View {
        Button {
            // What to send is as the user set it for Apple Notes.
            let output = model.settings.outputs.first { $0.kind == "notes" } ?? .appleNotes
            let (picked, chosen, words) = output.pick(meeting, minutes, transcript)
            NoteText(picked, chosen, words).share { successes += 1 }
        } label: {
            SendRow(symbol: Output.appleNotes.symbol, name: tr("Apple Notes"), state: tr("Choose Notes in the list that opens."))
        }
        .buttonStyle(.plain).disabled(!hasText || meeting.state == .recording)
    }

    private func file(_ item: SharedFile, _ name: String, _ symbol: String) -> some View {
        ShareLink(item: item, preview: SharePreview(item.meeting.title)) { Label(name, systemImage: symbol).frame(minHeight: 44) }
    }
}

/// A large row: where it goes, and how that stands.
private struct SendRow<Trailing: View>: View {
    let symbol: String, name: String, state: String
    var isWrong = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Ink.mine).frame(minWidth: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.medium))
                Text(state).font(.subheadline).foregroundStyle(isWrong ? Ink.warning : Ink.quiet)
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 52).contentShape(.rect)
    }
}

extension SendRow where Trailing == EmptyView {
    init(symbol: String, name: String, state: String) { self.init(symbol: symbol, name: name, state: state) { EmptyView() } }
}

/// The minutes for the share sheet: formatted for who keeps that, such as Notes, and plain text for the rest. iOS lets no app
/// write into Apple Notes by itself.
private final class NoteText: NSObject, UIActivityItemSource {
    private let title: String, plain: String, formatted: NSAttributedString

    init(_ meeting: Meeting, _ minutes: Minutes?, _ transcript: Transcript?) {
        title = meeting.title
        plain = String(decoding: ExportFormat.txt.data(meeting, minutes: minutes, transcript: transcript, notes: true), as: UTF8.self)
        let html = "<meta charset=\"utf-8\"><style>body { font: -apple-system-body; }</style>" + NotesHTML.document(meeting, minutes: minutes, transcript: transcript)
        let rich = try? NSMutableAttributedString(data: Data(html.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                                                  documentAttributes: nil)
        // Black words written into the note could not be read in a dark one.
        rich?.removeAttribute(.foregroundColor, range: NSRange(location: 0, length: rich?.length ?? 0))
        formatted = rich ?? NSAttributedString(string: plain)
    }

    /// Opens the share sheet over what is shown; `done` is called when something took the text.
    @MainActor func share(done: @escaping @MainActor () -> Void) {
        guard var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [self], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            if completed { Task { @MainActor in done() } }
        }
        top.present(sheet, animated: true)
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { formatted }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        let takesFormatted: [UIActivity.ActivityType] = [.init("com.apple.mobilenotes.SharingExtension"), .mail, .copyToPasteboard, .print]
        return type.map(takesFormatted.contains) == true ? formatted : plain
    }

    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?) -> String { title }
}

/// A file that is made when somebody takes it: a document, or without a `format` the sound.
private struct SharedFile: Transferable {
    let format: ExportFormat?, meeting: Meeting, minutes: Minutes?, transcript: Transcript?, tracks: [URL]

    static var transferRepresentation: some TransferRepresentation {
        made("pdf")
        made("docx")
        made("md")
        made("wav")
        made("m4a")
    }

    /// Each under its own type: apps offer themselves by it.
    private static func made(_ kind: String) -> some TransferRepresentation<SharedFile> {
        let type = UTType(filenameExtension: kind, conformingTo: kind == "md" ? .text : .data) ?? .data
        return FileRepresentation<SharedFile>(exportedContentType: type) { try SentTransferredFile($0.file()) }
            .suggestedFileName { $0.name }
            .exportingCondition { $0.kind == kind }
    }

    /// One track goes as it is; the two sides of a meeting from the Mac are mixed into one.
    private var kind: String { format?.rawValue ?? (tracks.count == 1 ? tracks[0].pathExtension : "m4a") }

    private var name: String { "\(ExportFormat.fileName(meeting)).\(kind)" }

    /// In the folder that goes together with the meeting.
    private func file() throws -> URL {
        let folder = Library.mailFolder(meeting.id), url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let format {
            try format.data(meeting, minutes: minutes, transcript: transcript, notes: true).write(to: url, options: .atomic)
        } else if tracks.count > 1 {
            try Mixdown.m4a(tracks).write(to: url, options: .atomic)
        } else if !FileManager.default.fileExists(atPath: url.path) {
            // A second name for the same file: an hour of sound is 115 MB.
            try FileManager.default.linkItem(at: tracks[0], to: url)
        }
        return url
    }
}
