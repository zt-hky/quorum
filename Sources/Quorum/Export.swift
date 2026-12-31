import AppKit
import QuorumCore
import SwiftUI
import UniformTypeIdentifiers

/// Ways to take one meeting out of Quorum: the clipboard, a file, an email draft.
@MainActor
struct Share {
    let model: AppModel
    let meeting: Meeting
    let minutes: Minutes?
    let transcript: Transcript?

    init(model: AppModel, meeting: Meeting, minutes: Minutes?, transcript: Transcript?) {
        self.model = model
        self.meeting = meeting
        self.minutes = minutes
        self.transcript = transcript
    }

    /// With the versions the user settled on, read from disk.
    init(model: AppModel, meeting: Meeting) {
        self.init(model: model, meeting: meeting, minutes: model.library.chosenMinutes(meeting)?.minutes,
                  transcript: model.library.chosenTranscript(meeting))
    }

    /// HTML, RTF and plain text at once; every app takes the richest form it knows.
    func copy(transcript only: Bool) {
        let document = MeetingDocument(meeting, minutes: only ? nil : minutes, transcript: only ? transcript : nil, notes: !only)
        let html = document.html, item = NSPasteboardItem()
        item.setString(html, forType: .html)
        if let rich = Self.rich(html), let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length)) { item.setData(rtf, forType: .rtf) }
        item.setString(document.text, forType: .string)
        clearedPasteboard().writeObjects([item])
    }

    func copyMarkdown() {
        clearedPasteboard().setString(Markdown.document(meeting, minutes: minutes, transcript: transcript), forType: .string)
    }

    /// With "Nothing leaves this Mac" on, Universal Clipboard must not offer the text to the user's other devices.
    private func clearedPasteboard() -> NSPasteboard {
        let board = NSPasteboard.general
        if model.settings.nothingLeaves { board.prepareForNewContents(with: .currentHostOnly) } else { board.clearContents() }
        return board
    }

    private static func rich(_ html: String) -> NSAttributedString? {
        NSAttributedString(html: Data(html.utf8), options: [.characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    }

    func export() {
        let choice = ExportChoice()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ExportFormat.fileName(meeting)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let options = NSHostingView(rootView: ExportOptions(choice: choice, hasTranscript: transcript != nil) {
            panel.allowedContentTypes = [Self.type($0)]
        })
        options.frame.size = options.fittingSize
        panel.accessoryView = options
        panel.allowedContentTypes = [Self.type(choice.format)]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let subtitles = choice.format == .srt
        let minutes = subtitles ? nil : minutes, transcript = subtitles || choice.transcript ? transcript : nil
        do {
            let data = try choice.format.data(meeting, minutes: minutes, transcript: transcript, notes: !subtitles)
            let folder = url.deletingLastPathComponent()
            if Output.isSynced(folder.path) {
                do { try Gate.shared.leave(for: folder.lastPathComponent, Handover(meeting, minutes, transcript).content, bytes: data.count, meeting: meeting.id) } catch {
                    return model.alert = error.localizedDescription
                }
            }
            try data.write(to: url, options: .atomic)
        } catch { model.alert = tr("The file could not be saved: \(error.localizedDescription)") }
    }

    private static func type(_ format: ExportFormat) -> UTType { UTType(filenameExtension: format.rawValue) ?? .data }

    /// A draft in the mail app: the minutes as the text, and everything as a PDF beside it. The user sends it.
    func email() {
        let body = MeetingDocument(meeting, minutes: minutes, transcript: minutes == nil ? transcript : nil, notes: true)
        // Mail apps keep drafts on their server.
        do { try Gate.shared.leave(for: tr("Email"), Handover(meeting, minutes, transcript).content, bytes: body.text.utf8.count, meeting: meeting.id) } catch {
            return model.alert = error.localizedDescription
        }
        do {
            let folder = Library.mailFolder(meeting.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "\(ExportFormat.fileName(meeting)).pdf")
            try ExportFormat.pdf.data(meeting, minutes: minutes, transcript: transcript, notes: true).write(to: file, options: .atomic)
            let items: [Any] = [Self.rich(body.html) ?? NSAttributedString(string: body.text), file]
            guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: items) else {
                model.alert = tr("No mail app is set up on this Mac.")
                return
            }
            service.subject = meeting.title
            service.perform(withItems: items)
        } catch { model.alert = tr("The file could not be saved: \(error.localizedDescription)") }
    }
}

/// The one Share menu of a meeting: copy, export, email, then the user's outputs, each with what happened there.
struct ShareMenu: View {
    let share: Share
    let send: (Output) -> Void
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let model = share.model, meeting = share.meeting
        Button(tr("Copy minutes"), systemImage: "doc.richtext") { share.copy(transcript: false) }.disabled(share.minutes == nil)
        Button(tr("Copy transcript"), systemImage: "text.quote") { share.copy(transcript: true) }.disabled(share.transcript == nil)
        Button(tr("Copy Markdown"), systemImage: "doc.on.doc") { share.copyMarkdown() }
        Divider()
        Button(tr("Export…"), systemImage: "arrow.down.doc") { share.export() }
        Button(tr("Email…"), systemImage: "envelope") { share.email() }
        Divider()
        let places = model.places(of: meeting)
        ForEach(model.settings.outputs.filter(\.isOn)) { output in
            let place = places.first { $0.id == output.id }
            Button { send(output) } label: {
                switch place?.state {
                case .sending?: Label(tr("\(output.name): sending…"), systemImage: "arrow.up.circle")
                case .failed?: Label(tr("\(output.name): not sent. Try again"), systemImage: "exclamationmark.triangle")
                case .sent?: Label(tr("\(output.name): sent. Send again"), systemImage: "checkmark.circle")
                case nil: Label(tr("Send to \(output.name)"), systemImage: output.symbol)
                }
            }
            .disabled(place?.state == .sending)
            if let link = place?.link.flatMap(URL.init) {
                Button(tr("Open in \(output.name)"), systemImage: "arrow.up.right") { NSWorkspace.shared.open(link) }
            }
        }
        Button(model.settings.outputs.isEmpty ? tr("Add an output…") : tr("Manage outputs…")) {
            model.settingsPage = .share
            openSettings()
        }
    }
}

/// What the menus can do with the meeting in front.
struct PageActions {
    var page: Binding<MeetingView.Page>
    var inspecting: Binding<Bool>
    var canFind: Bool
    var isFinding: Bool
    var find: () -> Void
    var step: (Int) -> Void
}

extension FocusedValues {
    private struct PageKey: FocusedValueKey { typealias Value = PageActions }
    var page: PageActions? {
        get { self[PageKey.self] }
        set { self[PageKey.self] = newValue }
    }
}

/// The File menu: import, and the selected meeting. Edit and View: find in the transcript, the pages and the inspector.
struct MeetingFileCommands: Commands {
    let model: AppModel
    @FocusedValue(\.page) private var page

    var body: some Commands {
        CommandGroup(after: .newItem) {
            // Read here, so that the menu changes with the language.
            let _ = model.settings.appLanguage
            let meeting = model.meeting(model.selection)
            let ready = meeting?.state == .processed
            Button(tr("Import audio or video…")) { model.chooseImport() }.keyboardShortcut("o")
            Divider()
            if model.picked.count > 1 {
                MergePickedButton(model: model, ids: model.picked)
            } else {
                AddToMeetingItems(model: model, meeting: meeting)
            }
            Divider()
            Button(tr("Export…")) { if let meeting { Share(model: model, meeting: meeting).export() } }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!ready)
            Button(tr("Copy minutes")) { if let meeting { Share(model: model, meeting: meeting).copy(transcript: false) } }
                .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(!ready)
        }
        CommandGroup(after: .textEditing) {
            let _ = model.settings.appLanguage
            Button(tr("Find in the transcript…")) { page?.find() }.keyboardShortcut("f").disabled(page?.canFind != true)
            Button(tr("Find next")) { page?.step(1) }.keyboardShortcut("g").disabled(page?.isFinding != true)
            Button(tr("Find previous")) { page?.step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(page?.isFinding != true)
        }
        CommandGroup(before: .sidebar) {
            let _ = model.settings.appLanguage
            ForEach(Array(MeetingView.Page.allCases.enumerated()), id: \.offset) { n, kind in
                Button(kind.title) { page?.page.wrappedValue = kind }.keyboardShortcut(KeyEquivalent(Character("\(n + 1)"))).disabled(page == nil)
            }
            Button(page?.inspecting.wrappedValue == true ? tr("Hide inspector") : tr("Show inspector")) { page?.inspecting.wrappedValue.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option]).disabled(page == nil)
            Divider()
        }
    }
}

@MainActor @Observable
final class ExportChoice {
    var format = ExportFormat.pdf
    var transcript = true
}

/// Below the file name in the save panel.
struct ExportOptions: View {
    @Bindable var choice: ExportChoice
    let hasTranscript: Bool
    let changed: (ExportFormat) -> Void

    var body: some View {
        Form {
            Picker(tr("Format"), selection: $choice.format) {
                ForEach(ExportFormat.allCases.filter { hasTranscript || $0 != .srt }) { Text($0.name).tag($0) }
            }
            .fixedSize()
            .onChange(of: choice.format) { changed(choice.format) }
            // Subtitles are the transcript.
            if hasTranscript { Toggle(tr("Include the transcript"), isOn: $choice.transcript).disabled(choice.format == .srt) }
        }
        .padding(16).frame(width: 340)
    }
}
