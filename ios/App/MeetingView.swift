import QuorumCore
import SwiftUI

/// One meeting: its minutes, its words and the notes, over a player of the sound.
struct MeetingView: View {
    enum Page: String, CaseIterable { case minutes, transcript, notes }

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var page: Page?
    @State private var run: MinutesRun?
    @State private var transcript: Transcript?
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
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    head(meeting)
                    if let job { Working(job: job) { model.cancel(id) } } else { Problems(meeting: meeting) { model.process(id, write: true) } }
                    switch shown {
                    case .minutes: minutes(meeting, job)
                    case .transcript: words(meeting, job)
                    case .notes: NotesPage(meeting: meeting)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
            }
            .safeAreaInset(edge: .top, spacing: 8) {
                Picker(tr("Page"), selection: Binding(get: { shown }, set: { page = $0 })) {
                    Text(tr("Minutes")).tag(Page.minutes)
                    Text(tr("Transcript")).tag(Page.transcript)
                    Text(tr("Notes")).tag(Page.notes)
                }
                .pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 6)
            }
            .safeAreaInset(edge: .bottom) { PlayerBar(meeting: meeting).padding(.horizontal, 16).padding(.bottom, 6) }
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
            .task(id: [meeting.transcriptID, meeting.minutesID, "\(job == nil)"]) {
                transcript = model.library.chosenTranscript(meeting)
                run = model.library.chosenMinutes(meeting)
                model.player.open(id, model.library.audio(id, "mic"))
            }
            .onDisappear {
                model.flush()
                if model.player.meeting == id { model.player.pause() }
            }
        }
    }

    /// Without minutes there is more to read on the next page.
    private var shown: Page {
        #if DEBUG
            if page == nil, let first = Self.first { return first }
        #endif
        return page ?? (run == nil && transcript != nil ? .transcript : .minutes)
    }

    private func head(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(meeting.title).font(.title.bold()).onTapGesture { rename(meeting) }
            Text([meeting.startedAt.long, length(meeting.duration)].joined(separator: " · ")).font(.subheadline).foregroundStyle(Ink.quiet)
            if shown == .minutes, let run {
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
                save { try model.library.save(new, in: id) }
                self.run = new
            }
        } else if job == nil {
            if model.writer == nil { Text(tr("Choose an AI in Settings, and it writes the minutes here.")).foregroundStyle(Ink.quiet) } else {
                Button(tr("Write minutes"), systemImage: "sparkles") { model.process(id, write: true) }.buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private func words(_ meeting: Meeting, _ job: PhoneModel.Job?) -> some View {
        if let transcript {
            TranscriptPage(transcript: transcript, meeting: meeting, play: play) { new in
                save { try model.library.save(new, in: id) }
                self.transcript = new
            }
        } else if job == nil {
            if model.hasModels {
                Button(tr("Write down the words"), systemImage: "waveform") { model.process(id, write: false) }.buttonStyle(.borderedProminent)
            } else { ModelCard() }
        }
    }

    private func play(_ time: Double) { model.player.play(from: time) }

    private func save(_ work: () throws -> Void) { do { try work() } catch { model.alert = error.localizedDescription } }

    @ToolbarContentBuilder private func tools(_ meeting: Meeting) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu(tr("Share"), systemImage: "square.and.arrow.up") {
                ForEach([ExportFormat.pdf, .docx, .md]) { format in
                    ShareLink(item: SharedFile(format: format, meeting: meeting, minutes: run?.minutes, transcript: transcript), preview: SharePreview(meeting.title)) { Text(format.name) }
                }
                Divider()
                ShareLink(tr("Sound"), item: model.library.audio(id, "mic"))
            }
            .disabled(run == nil && transcript == nil)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu(tr("More"), systemImage: "ellipsis") {
                Button(tr("Rename…"), systemImage: "pencil") { rename(meeting) }
                Picker(tr("Kind of minutes"), systemImage: "doc.text", selection: Binding(get: { meeting.kind }, set: { kind in model.update(id) { $0.kind = kind } })) {
                    Text(tr("Chosen by the AI")).tag(MinutesKind?.none)
                    ForEach(MinutesKind.guessed, id: \.self) { Text($0.name).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
                Button(tr("Write the minutes again"), systemImage: "sparkles") { model.process(id, write: true) }.disabled(transcript == nil || model.writer == nil)
                Button(tr("Write down the words again"), systemImage: "waveform") { model.process(id, again: true, write: false) }.disabled(!model.hasModels)
                Divider()
                Button(tr("Delete"), systemImage: "trash", role: .destructive) { deletes = true }
            }
            .disabled(model.jobs[id] != nil)
        }
    }
}

/// A file that is made when somebody takes it.
private struct SharedFile: Transferable {
    let format: ExportFormat, meeting: Meeting, minutes: Minutes?, transcript: Transcript?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { file in
            let url = URL.temporaryDirectory.appending(path: "\(ExportFormat.fileName(file.meeting)).\(file.format.rawValue)")
            try file.format.data(file.meeting, minutes: file.minutes, transcript: file.transcript, notes: true).write(to: url)
            return SentTransferredFile(url)
        }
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
    let again: () -> Void

    var body: some View {
        if !meeting.problems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(meeting.problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning) }
                Button(tr("Try again"), action: again).buttonStyle(.bordered).controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Ink.warning.opacity(0.1), in: .rect(cornerRadius: 16))
        }
        ForEach(meeting.gaps, id: \.self) { Text($0.text).font(.footnote).foregroundStyle(Ink.quiet) }
    }
}

// MARK: Minutes

private struct MinutesPage: View {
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
        case .title: text(block).font(.title2.bold())
        case .heading:
            HStack(spacing: 8) {
                if let sign = Self.sign(block.part) { Image(systemName: sign.symbol).foregroundStyle(sign.color).accessibilityHidden(true) }
                text(block)
            }
            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
        case .subheading: text(block).font(.headline)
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
        HStack(alignment: .top, spacing: 10) {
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
                    HStack(spacing: 6) {
                        if !owner.isEmpty { Tag(text: owner, symbol: "person.fill", color: color(of: owner)) }
                        if !due.isEmpty { Tag(text: due, symbol: "calendar", color: Ink.quiet) }
                    }
                }
            }
        }
    }

    private func due(_ block: Minutes.Block) -> String {
        block.action.day?.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated).day().month(.abbreviated)) ?? block.due ?? ""
    }

    /// An owner has the colour of their voice.
    private func color(of owner: String) -> Color { meeting.speakerNames.first { $0.value == owner }.map { Ink.of($0.key) } ?? Ink.mine }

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
    let transcript: Transcript, meeting: Meeting
    let play: (Double) -> Void
    let save: (Transcript) -> Void
    @State private var speaker: String?
    @State private var name = ""
    @State private var edited: Turn?

    var body: some View {
        let now = model.player.isPlaying ? transcript.turns.last { $0.t0 <= model.player.time }?.id : nil
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(transcript.turns) { turn in
                let color = Ink.of(turn.speaker), name = meeting.name(of: turn.speaker)
                HStack(alignment: .top, spacing: 12) {
                    Avatar(name: name, color: color)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Button(name) { ask(turn.speaker) }.buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                                .accessibilityHint(tr("Names this speaker"))
                            Text(clock(turn.t0)).font(.caption).monospacedDigit().foregroundStyle(Ink.quiet)
                        }
                        Text(turn.text).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 6).background(now == turn.id ? color.opacity(0.1) : .clear, in: .rect(cornerRadius: 12).inset(by: -4))
                .contentShape(.rect).onTapGesture { play(turn.t0) }
                .contextMenu {
                    Button(tr("Play from here"), systemImage: "play") { play(turn.t0) }
                    Button(tr("Correct the text…"), systemImage: "pencil") { edited = turn }
                    Button(tr("Name this speaker…"), systemImage: "person") { ask(turn.speaker) }
                    Button(tr("Copy"), systemImage: "doc.on.doc") { UIPasteboard.general.string = turn.text }
                }
            }
        }
        .alert(tr("Who is this?"), isPresented: .init(get: { speaker != nil }, set: { if !$0 { speaker = nil } }), presenting: speaker) { speaker in
            TextField(tr("Name"), text: $name)
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Save")) { model.update(meeting.id) { $0.speakerNames[speaker] = name.trimmingCharacters(in: .whitespacesAndNewlines) } }
        }
        .sheet(item: $edited) { turn in
            TurnEditor(text: turn.text) { text in
                var new = transcript
                guard let i = new.turns.firstIndex(where: { $0.id == turn.id }), !text.isEmpty, text != turn.text else { return }
                new.turns[i].setText(text)
                new.edited = true
                save(new)
            }
        }
    }

    private func ask(_ speaker: String) {
        name = meeting.speakerNames[speaker] ?? ""
        self.speaker = speaker
    }
}

private struct TurnEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    let save: (String) -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).padding(.horizontal, 16)
                .navigationTitle(tr("Correct the text")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Save")) {
                            save(text.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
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
            Text(clock(time)).font(.footnote).monospacedDigit()
            Slider(value: Binding(get: { time }, set: { dragged = $0 }), in: 0...max(meeting.duration, 1)) { begins in
                if !begins, let to = dragged {
                    player.seek(to)
                    dragged = nil
                }
            }
            .accessibilityLabel(tr("Position"))
            Menu {
                ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { rate in Button(Self.name(rate)) { player.rate = rate } }
            } label: { Text(Self.name(player.rate)).font(.footnote.weight(.semibold)).monospacedDigit().frame(minWidth: 36, minHeight: 44) }
                .accessibilityLabel(tr("Speed"))
        }
        .padding(.horizontal, 10).padding(.vertical, 6).glassEffect(.regular, in: .capsule)
    }

    private static func name(_ rate: Float) -> String { "\(Double(rate).formatted(.number.locale(L10n.locale)))×" }
}
