import QuorumCore
import SwiftUI
import UniformTypeIdentifiers

/// One meeting: its minutes, its words and the notes, over a player of the sound.
struct MeetingView: View {
    enum Page: String, CaseIterable { case minutes, transcript, notes }

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var page: Page?
    @State private var run: MinutesRun?
    @State private var transcript: Transcript?
    @State private var loaded = false
    /// Counts what the user changed, and what of it could not be saved.
    @State private var edits = 0
    @State private var misses = 0
    /// What the user asked for last, for "Try again".
    @State private var asked: (again: Bool, write: Bool)?
    @State private var replaces = false
    @State private var renames = false
    @State private var title = ""
    @State private var deletes = false

    #if DEBUG
        /// The page the pictures begin with.
        static var first: Page?
    #endif

    var body: some View {
        if let meeting = model.meeting(id) {
            let job = model.jobs[id]
            content(meeting, job)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { tools(meeting) }
                .alert(tr("Rename the meeting"), isPresented: $renames) {
                    TextField(tr("Title"), text: $title)
                    Button(tr("Cancel"), role: .cancel) {}
                    Button(tr("Save")) {
                        let new = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !new.isEmpty { model.update(id) { ($0.title, $0.titleEdited) = (new, true) } }
                    }
                }
                .confirmationDialog(tr("Delete this meeting?"), isPresented: $deletes, titleVisibility: .visible) {
                    Button(tr("Delete"), role: .destructive) {
                        dismiss()
                        model.delete(id)
                    }
                } message: { Text(tr("The sound, the transcript and the minutes of “\(meeting.title)” are deleted from this phone for good.")) }
                .confirmationDialog(tr("Write down the words again?"), isPresented: $replaces, titleVisibility: .visible) {
                    Button(tr("Write down the words again"), role: .destructive) { work(again: true, write: false) }
                } message: { Text(tr("What you corrected in the transcript is replaced.")) }
                // Again at every step of the work: a new result often has the ID of the one before it.
                .task(id: [meeting.transcriptID, meeting.minutesID, job?.stage, meeting.state.rawValue, "\(model.recording == nil) \(misses)"]) {
                    // A cut recording is mended first, and a running one needs the microphone.
                    if meeting.state != .recording, model.recording == nil { model.player.open(id, model.library.audio(id, "mic")) }
                    await load(meeting)
                }
                .onDisappear {
                    model.flush()
                    if model.player.meeting == id { model.player.pause() }
                }
        }
    }

    private func content(_ meeting: Meeting, _ job: PhoneModel.Job?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                head(meeting)
                if let job { Working(job: job) { model.cancel(id) } } else { Problems(meeting: meeting, again: retry) }
                switch shown(meeting) {
                case .minutes: minutes(meeting, job)
                case .transcript: words(meeting, job)
                case .notes: NotesPage(meeting: meeting)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        // Return makes a new line in the notes, so nothing else puts the keyboard away.
        .scrollDismissesKeyboard(.interactively)
        // Bars rather than insets: what scrolls under them fades.
        .safeAreaBar(edge: .top, spacing: 8) {
            Picker(tr("Page"), selection: Binding(get: { shown(meeting) }, set: { page = $0 })) {
                Text(tr("Minutes")).tag(Page.minutes)
                Text(tr("Transcript")).tag(Page.transcript)
                Text(tr("Notes")).tag(Page.notes)
            }
            .pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 6)
        }
        .safeAreaBar(edge: .bottom) {
            Group {
                if model.recording == nil { PlayerBar(meeting: meeting) } else { Text(Self.busy).font(.footnote).foregroundStyle(Ink.quiet).frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 16).padding(.bottom, 6)
        }
        // The soft edge leaves lines readable through the glass of the player.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
    }

    /// Away from the main thread: a long meeting is megabytes of JSON.
    private func load(_ meeting: Meeting) async {
        let library = model.library
        while true {
            let before = edits
            guard let read = try? await offMain({ (library.chosenTranscript(meeting), library.chosenMinutes(meeting)) }), !Task.isCancelled else { return }
            // What was changed during the read may be missing in it.
            guard before == edits else { continue }
            (transcript, run) = read
            loaded = true
            return
        }
    }

    /// Without minutes there is more to read on the next page, and without an AI there never will be any.
    private func shown(_ meeting: Meeting) -> Page {
        #if DEBUG
            if page == nil, let first = Self.first { return first }
        #endif
        let isWritten = loaded ? run != nil : meeting.minutesID != nil, hasWords = loaded ? transcript != nil : meeting.transcriptID != nil
        return page ?? (!isWritten && (hasWords || model.writer == nil) ? .transcript : .minutes)
    }

    private func work(again: Bool = false, write: Bool) {
        asked = (again, write)
        model.process(id, again: again, write: write)
    }

    /// Does again what failed. The words go to an AI only when the user asked for that here or in the settings.
    private var retry: (() -> Void)? {
        if let asked, asked.again || transcript == nil || model.writer != nil { return { work(again: asked.again, write: asked.write) } }
        if transcript == nil { return { model.process(id) } }
        return model.writer != nil && model.settings.autoProcess != .never ? { work(write: true) } : nil
    }

    private func head(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(meeting.title).font(.title.bold()).accessibilityAddTraits(.isHeader).onTapGesture { rename(meeting) }
            Text([meeting.startedAt.long, length(meeting.duration)].joined(separator: " · ")).font(.subheadline).foregroundStyle(Ink.quiet)
            if shown(meeting) == .minutes, let run {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.done).accessibilityHidden(true)
                    Text(tr("Written by \(run.name)")).foregroundStyle(Ink.quiet)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rename(_ meeting: Meeting) {
        title = meeting.title
        renames = true
    }

    @ViewBuilder private func minutes(_ meeting: Meeting, _ job: PhoneModel.Job?) -> some View {
        if let run {
            MinutesPage(minutes: run.minutes, meeting: meeting, play: play) { i in
                var new = run
                new.minutes.body[i].done.toggle()
                save {
                    try model.library.save(new, in: id)
                    self.run = new
                }
            }
        } else if job == nil, loaded {
            if transcript == nil, !model.hasModels { ModelCard() } else if model.writer == nil { Text(tr("Choose an AI in Settings, and it writes the minutes here.")).foregroundStyle(Ink.quiet) } else {
                Button(tr("Write minutes"), systemImage: "sparkles") { work(write: true) }.buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private func words(_ meeting: Meeting, _ job: PhoneModel.Job?) -> some View {
        if let transcript {
            TranscriptPage(transcript: transcript, meeting: meeting, play: play) { new in
                save {
                    try model.library.save(new, in: id)
                    self.transcript = new
                }
            }
        } else if job == nil, loaded {
            if model.hasModels {
                Button(tr("Write down the words"), systemImage: "waveform") { work(write: false) }.buttonStyle(.borderedProminent)
            } else { ModelCard() }
        }
    }

    private static var busy: String { tr("The sound can be played when the recording ends.") }

    private func play(_ time: Double) {
        // Playing takes the microphone away from the recording.
        guard model.recording == nil else { return model.alert = Self.busy }
        model.player.play(from: time)
    }

    /// What could not be saved does not stay on the page either: it is read again.
    private func save(_ work: () throws -> Void) {
        edits += 1
        do { try work() } catch {
            misses += 1
            model.alert = error.localizedDescription
        }
    }

    @ToolbarContentBuilder private func tools(_ meeting: Meeting) -> some ToolbarContent {
        let isBusy = model.jobs[id] != nil
        ToolbarItem(placement: .topBarTrailing) {
            Menu(tr("Share"), systemImage: "square.and.arrow.up") {
                ForEach([ExportFormat.pdf, .docx, .md]) { format in share(meeting, format, format.name) }
                    .disabled(run == nil && transcript == nil && meeting.notes.isEmpty)
                Divider()
                share(meeting, nil, tr("Audio"))
            }
            .disabled(meeting.state == .recording)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu(tr("More"), systemImage: "ellipsis") {
                Button(tr("Rename…"), systemImage: "pencil") { rename(meeting) }
                Group {
                    Picker(run == nil ? tr("Kind of minutes") : tr("Write the minutes again as"), systemImage: "doc.text", selection: kind(meeting)) {
                        Text(tr("Chosen by the AI")).tag(MinutesKind?.none)
                        ForEach(MinutesKind.guessed, id: \.self) { Text($0.name).tag(Optional($0)) }
                    }
                    .pickerStyle(.menu).disabled(run != nil && model.writer == nil)
                    Button(run == nil ? tr("Write minutes") : tr("Write the minutes again"), systemImage: "sparkles") { work(write: true) }.disabled(transcript == nil || model.writer == nil)
                    Button(transcript == nil ? tr("Write down the words") : tr("Write down the words again"), systemImage: "waveform") {
                        if transcript?.edited == true { replaces = true } else { work(again: true, write: false) }
                    }
                    .disabled(!model.hasModels)
                }
                .disabled(isBusy)
                Divider()
                Button(tr("Delete"), systemImage: "trash", role: .destructive) { deletes = true }
            }
        }
    }

    private func share(_ meeting: Meeting, _ format: ExportFormat?, _ name: String) -> some View {
        ShareLink(item: SharedFile(format: format, meeting: meeting, minutes: run?.minutes, transcript: transcript, sound: model.library.audio(id, "mic")),
                  preview: SharePreview(meeting.title)) { Text(name) }
    }

    /// Minutes that are there already are written again as the kind chosen.
    private func kind(_ meeting: Meeting) -> Binding<MinutesKind?> {
        Binding(get: { meeting.kind }, set: { kind in
            guard kind != meeting.kind else { return }
            model.update(id) { $0.kind = kind }
            if run != nil { work(write: true) }
        })
    }
}

/// A file that is made when somebody takes it: a document, or without a `format` the sound.
private struct SharedFile: Transferable {
    let format: ExportFormat?, meeting: Meeting, minutes: Minutes?, transcript: Transcript?, sound: URL

    static var transferRepresentation: some TransferRepresentation {
        made(.pdf)
        made(.docx)
        made(.md)
        made(nil)
    }

    /// Each under its own type: apps offer themselves by it.
    private static func made(_ format: ExportFormat?) -> some TransferRepresentation<SharedFile> {
        let type: UTType = if let format { UTType(filenameExtension: format.rawValue, conformingTo: format == .md ? .text : .data) ?? .data } else { .wav }
        return FileRepresentation<SharedFile>(exportedContentType: type) { try SentTransferredFile($0.file()) }
            .suggestedFileName { $0.name }
            .exportingCondition { $0.format == format }
    }

    private var name: String { "\(ExportFormat.fileName(meeting)).\(format?.rawValue ?? "wav")" }

    /// In the folder that goes together with the meeting.
    private func file() throws -> URL {
        let folder = Library.mailFolder(meeting.id), url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let format {
            try format.data(meeting, minutes: minutes, transcript: transcript, notes: true).write(to: url, options: .atomic)
        } else if !FileManager.default.fileExists(atPath: url.path) {
            // A second name for the same file: an hour of sound is 115 MB.
            try FileManager.default.linkItem(at: sound, to: url)
        }
        return url
    }
}

private struct Working: View {
    let job: PhoneModel.Job
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label(job.stage, systemImage: "sparkles").font(.subheadline.weight(.medium)).foregroundStyle(Ink.mine)
                if let fraction = job.fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
            }
            Button(tr("Stop"), action: cancel).buttonStyle(.bordered).controlSize(.small)
        }
        .padding(14).background(Ink.mine.opacity(0.07), in: .rect(cornerRadius: 16))
    }
}

private struct Problems: View {
    let meeting: Meeting
    let again: (() -> Void)?

    var body: some View {
        if !meeting.problems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(meeting.problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning) }
                if let again { Button(tr("Try again"), action: again).buttonStyle(.bordered).controlSize(.small) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Ink.warning.opacity(0.1), in: .rect(cornerRadius: 16))
        }
        ForEach(meeting.gaps, id: \.self) { Text($0.text).font(.footnote).foregroundStyle(Ink.quiet) }
    }
}

// MARK: Minutes

private struct MinutesPage: View {
    @Environment(\.dynamicTypeSize) private var size
    let minutes: Minutes, meeting: Meeting
    let play: (Double) -> Void
    let tick: (Int) -> Void

    var body: some View {
        let blocks = minutes.body, numbers = Minutes.Block.numbers(blocks)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                row(block, i, numbers[i]).padding(.leading, CGFloat(block.indent) * 18).padding(.top, block.kind.isHeading && i > 0 ? 14 : 0)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func row(_ block: Minutes.Block, _ i: Int, _ number: Int) -> some View {
        switch block.kind {
        case .title: text(block).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        case .heading:
            HStack(spacing: 8) {
                if let sign = Self.sign(block.part) { Image(systemName: sign.symbol).foregroundStyle(sign.color).accessibilityHidden(true) }
                text(block)
            }
            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
        case .subheading: text(block).font(.headline).accessibilityAddTraits(.isHeader)
        case .paragraph: line(block) { text(block) }
        case .bullet: line(block) { marked("•", block) }
        case .numbered: line(block) { marked("\(number).", block) }
        case .quote: text(block).foregroundStyle(Ink.quiet).padding(.leading, 12).overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
        case .divider: Divider()
        case .task: line(block) { task(block, i) }
        case .table: table(block.rows)
        }
    }

    private func line(_ block: Minutes.Block, @ViewBuilder _ content: () -> some View) -> some View {
        // Beside very large words the time would leave them no room.
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            content().frame(maxWidth: .infinity, alignment: .leading)
            if let t = block.t { TimePill(time: t, play: play) }
        }
    }

    private func marked(_ mark: String, _ block: Minutes.Block) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark).foregroundStyle(Ink.quiet)
            text(block)
        }
    }

    private func task(_ block: Minutes.Block, _ i: Int) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { tick(i) } label: {
                Image(systemName: block.done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(block.done ? Ink.fill : Ink.quiet)
                    .padding(8).contentShape(.rect)
            }
            .buttonStyle(.plain).padding(-8).accessibilityLabel(block.text.plain).accessibilityAddTraits(block.done ? .isSelected : []).sensoryFeedback(.selection, trigger: block.done)
            VStack(alignment: .leading, spacing: 6) {
                text(block).strikethrough(block.done).foregroundStyle(block.done ? Ink.quiet : .primary)
                let owner = block.owner ?? "", due = due(block)
                if !owner.isEmpty || !due.isEmpty {
                    let tags = Group {
                        if !owner.isEmpty { Tag(text: owner, symbol: "person.fill", color: color(of: owner)) }
                        if !due.isEmpty { Tag(text: due, symbol: "calendar", color: Ink.quiet) }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { tags }
                        VStack(alignment: .leading, spacing: 6) { tags }
                    }
                }
            }
        }
    }

    private func due(_ block: Minutes.Block) -> String {
        block.action.day?.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated).day().month(.abbreviated)) ?? block.due ?? ""
    }

    /// An owner has the colour of their voice, or of the first when several voices have their name.
    private func color(of owner: String) -> Color { meeting.speakerNames.filter { $0.value == owner }.keys.min().map(Ink.of) ?? Ink.mine }

    private func table(_ rows: [[RichText]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(cell.attributed).font(i == 0 ? .subheadline.weight(.semibold) : .subheadline).frame(maxWidth: 220, alignment: .leading).padding(10)
                        }
                    }
                    .background(i == 0 ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear))
                    if i < rows.count - 1 { Divider() }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary)).clipShape(.rect(cornerRadius: 10))
        }
        .scrollIndicators(.hidden)
    }

    private func text(_ block: Minutes.Block) -> Text { Text(block.text.attributed) }

    private static func sign(_ part: Output.Part?) -> (symbol: String, color: Color)? {
        switch part {
        case .summary: ("text.alignleft", Ink.mine)
        case .decisions: ("checkmark.seal.fill", Ink.done)
        case .actions: ("checklist", Ink.mine)
        case .topics: ("bubble.left.fill", Ink.of(Speaker.remote(2)))
        case .questions: ("questionmark.circle.fill", Ink.warning)
        default: nil
        }
    }
}

private extension RichText {
    var attributed: AttributedString {
        runs.reduce(into: AttributedString()) { all, run in
            var piece = AttributedString(run.text), intent = InlinePresentationIntent()
            if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.style.contains(.italic) { intent.insert(.emphasized) }
            if run.style.contains(.code) { intent.insert(.code) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if run.style.contains(.underline) { piece.underlineStyle = .single }
            if run.style.contains(.strikethrough) { piece.strikethroughStyle = .single }
            if run.style.contains(.highlight) { piece.backgroundColor = Ink.warning.opacity(0.25) }
            if let link = run.link.flatMap(URL.init(string:)) { piece.link = link }
            all.append(piece)
        }
    }
}

// MARK: Words

private struct TranscriptPage: View {
    @Environment(PhoneModel.self) private var model

    /// A turn being corrected, with the transcript it is from: a new one may arrive meanwhile, whose turns are others.
    private struct Edit: Identifiable {
        let transcript: Transcript, turn: Turn
        var id: Int { turn.id }
    }

    let transcript: Transcript, meeting: Meeting
    let play: (Double) -> Void
    let save: (Transcript) -> Void
    @State private var speaker: String?
    @State private var name = ""
    @State private var edit: Edit?
    @State private var corrected: Transcript?
    /// The turn that is heard.
    @State private var now: Int?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) { ForEach(transcript.turns) { row($0) } }
            .background { Follower(turns: transcript.turns, now: $now) }
            .alert(tr("Who is this?"), isPresented: .init(get: { speaker != nil }, set: { if !$0 { speaker = nil } }), presenting: speaker) { speaker in
                TextField(tr("Name"), text: $name)
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Save")) { model.update(meeting.id) { $0.speakerNames[speaker] = name.trimmingCharacters(in: .whitespacesAndNewlines) } }
            }
            // Saved once the sheet is gone, which would be in the way of a message that it failed.
            .sheet(item: $edit, onDismiss: {
                if let corrected { save(corrected) }
                corrected = nil
            }) { edit in
                TurnEditor(edit.turn.text) { text in
                    var new = edit.transcript
                    guard let i = new.turns.firstIndex(where: { $0.id == edit.turn.id }) else { return }
                    new.turns[i].setText(text)
                    new.edited = true
                    corrected = new
                }
            }
    }

    private func row(_ turn: Turn) -> some View {
        let color = Ink.of(turn.speaker), name = meeting.name(of: turn.speaker)
        return HStack(alignment: .top, spacing: 12) {
            // Its circle does not grow with the letter.
            Avatar(name: name, color: color).dynamicTypeSize(...DynamicTypeSize.xxLarge)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Button { ask(turn.speaker) } label: {
                        // As large as a finger: beside it a tap plays.
                        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(color).padding(.vertical, 10).padding(.trailing, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.vertical, -10).padding(.trailing, -8)
                    Text(clock(turn.t0)).font(.caption).monospacedDigit().foregroundStyle(Ink.quiet)
                }
                Text(turn.text).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 6).background(now == turn.id ? color.opacity(0.1) : .clear, in: .rect(cornerRadius: 12).inset(by: -4))
        .contentShape(.rect).onTapGesture { play(turn.t0) }
        .contextMenu {
            Button(tr("Play from here"), systemImage: "play") { play(turn.t0) }
            deeds(turn)
        }
        // One stop for VoiceOver instead of three in each of a thousand turns.
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(clock(turn.t0)). \(turn.text)").accessibilityHint(tr("Play from here"))
        .accessibilityAddTraits(now == turn.id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { play(turn.t0) }
        .accessibilityActions { deeds(turn) }
    }

    @ViewBuilder private func deeds(_ turn: Turn) -> some View {
        Button(tr("Correct the text…"), systemImage: "pencil") { edit = Edit(transcript: transcript, turn: turn) }
        Button(tr("Name this speaker…"), systemImage: "person") { ask(turn.speaker) }
        Button(tr("Copy"), systemImage: "doc.on.doc") { UIPasteboard.general.string = turn.text }
    }

    private func ask(_ speaker: String) {
        name = meeting.speakerNames[speaker] ?? ""
        self.speaker = speaker
    }
}

/// Finds the turn that is heard. The time changes five times a second, and only this empty view is drawn again for it.
private struct Follower: View {
    @Environment(PhoneModel.self) private var model
    let turns: [Turn]
    @Binding var now: Int?

    var body: some View {
        let player = model.player, heard = player.isPlaying ? turns.last { $0.t0 <= player.time }?.id : nil
        Color.clear.onChange(of: heard, initial: true) { now = heard }
    }
}

private struct TurnEditor: View {
    @Environment(\.dismiss) private var dismiss
    private let original: String
    private let save: (String) -> Void
    @State private var text: String

    init(_ original: String, save: @escaping (String) -> Void) {
        self.original = original
        self.save = save
        _text = State(initialValue: original)
    }

    var body: some View {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            TextEditor(text: $text).padding(.horizontal, 16)
                .navigationTitle(tr("Correct the text")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Save")) {
                            save(new)
                            dismiss()
                        }
                        .disabled(new.isEmpty || new == original)
                    }
                }
        }
        .presentationDetents([.medium, .large])
        // A swipe would throw the correction away unasked.
        .interactiveDismissDisabled(text != original)
    }
}

// MARK: Notes

private struct NotesPage: View {
    @Environment(PhoneModel.self) private var model
    let meeting: Meeting

    var body: some View {
        TextField(tr("Write here. Your notes go into the minutes."), text: Binding(get: { meeting.notes }, set: { text in model.type(meeting.id) { $0.notes = text } }), axis: .vertical)
            .lineLimit(8...)
    }
}

// MARK: Sound

private struct PlayerBar: View {
    @Environment(PhoneModel.self) private var model
    let meeting: Meeting
    @State private var dragged: Double?

    var body: some View {
        let player = model.player, time = dragged ?? player.time
        HStack(spacing: 12) {
            Button(player.isPlaying ? tr("Pause") : tr("Play"), systemImage: player.isPlaying ? "pause.fill" : "play.fill", action: player.toggle)
                .labelStyle(.iconOnly).font(.title3).foregroundStyle(.white).frame(width: 44, height: 44).background(Ink.fill, in: .circle)
            Text(clock(time)).font(.footnote).monospacedDigit().lineLimit(1).fixedSize().accessibilityHidden(true)
            Slider(value: Binding(get: { time }, set: { dragged = $0 }), in: 0...max(meeting.duration, 1)) { begins in
                if !begins, let to = dragged {
                    player.seek(to)
                    dragged = nil
                }
            }
            .accessibilityLabel(tr("Position")).accessibilityValue(clock(time))
            .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 15 : -15)) }
            Menu {
                Picker(tr("Speed"), selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                    ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { Text(Self.name($0)).tag($0) }
                }
            } label: { Text(Self.name(player.rate)).font(.footnote.weight(.semibold)).monospacedDigit().frame(minWidth: 36, minHeight: 44) }
                .accessibilityLabel(tr("Speed")).accessibilityValue(Self.name(player.rate))
        }
        .padding(.horizontal, 10).padding(.vertical, 6).glassEffect(.regular, in: .capsule)
        // One row: larger digits would leave the slider no room.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private static func name(_ rate: Float) -> String { "\(Double(rate).formatted(.number.locale(L10n.locale)))×" }
}
