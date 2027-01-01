import QuorumCore
import SwiftUI
import TipKit

/// One meeting: its minutes, its words and the notes side by side, over a player of the sound.
struct MeetingView: View {
    enum Page: String, CaseIterable {
        case minutes, transcript, notes

        var title: String {
            switch self {
            case .minutes: tr("Minutes")
            case .transcript: tr("Transcript")
            case .notes: tr("Notes")
            }
        }

        var symbol: String {
            switch self {
            case .minutes: "doc.text"
            case .transcript: "quote.bubble"
            case .notes: "pencil.line"
            }
        }
    }

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var page: Page?
    /// The pages only move to one that is new to them, so the first one is named once they are there.
    @State private var isPlaced = false
    @State private var stage = Stage()
    @State private var run: MinutesRun?
    @State private var transcript: Transcript?
    @State private var loaded = false
    /// The colours of who spoke.
    @State private var voices: [Color] = []
    /// Counts what the user changed, and what of it could not be saved.
    @State private var edits = 0
    @State private var misses = 0
    /// What the user asked for last, for "Try again".
    @State private var asked: (again: Bool, write: Bool)?
    @State private var replaces = false
    @State private var renames = false
    @State private var title = ""
    @State private var deletes = false
    @State private var sends = false
    /// How the minutes are to be written is being chosen.
    @State private var writes = false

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
                .sheet(isPresented: $sends) { SendSheet(meeting: meeting) }
                .sheet(isPresented: $writes) { WriteSheet(meeting: meeting) }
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
                } message: { Text(model.goodbye(meeting)) }
                .confirmationDialog(tr("Write down the words again?"), isPresented: $replaces, titleVisibility: .visible) {
                    Button(tr("Write down the words again"), role: .destructive) { work(again: true, write: false) }
                } message: { Text(tr("What you corrected in the transcript is replaced.")) }
                // Again at every step of the work: a new result often has the ID of the one before it.
                .task(id: [meeting.transcriptID, meeting.minutesID, job?.stage, meeting.state.rawValue, "\(model.recording == nil) \(misses) \(model.synced)"]) {
                    // A cut recording is mended first, and a running one needs the microphone.
                    if meeting.state != .recording, model.recording == nil { model.player.open(id, ["mic", "system"].compactMap { model.library.sound(id, $0) }) }
                    await load(meeting)
                }
                .onAppear { SwipeTip.meetingOpened() }
                .onDisappear {
                    model.flush()
                    if model.player.meeting == id { model.player.pause() }
                }
        } else {
            // It was deleted on the Mac.
            Color.clear.onAppear { dismiss() }
        }
    }

    private func content(_ meeting: Meeting, _ job: PhoneModel.Job?) -> some View {
        // A running recording has the microphone, so nothing can be played.
        let hasSound = model.recording == nil && model.library.sound(id, "mic") != nil, here = shown(meeting)
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Page.allCases, id: \.self) { one in
                    Leaf(page: one, isHere: one == here, stage: stage) {
                        VStack(alignment: .leading, spacing: 16) {
                            head(meeting)
                            Pages(page: Binding(get: { here }, set: { page = $0 }))
                            if let job { Working(job: job) { model.cancel(id) } } else { Problems(meeting: meeting, again: offers(meeting) ? nil : retry) }
                        }
                    } content: {
                        switch one {
                        case .minutes: minutes(meeting, job, isHere: one == here)
                        case .transcript: words(meeting, job, isHere: one == here)
                        case .notes: NotesPage(meeting: meeting, isHere: one == here, play: play)
                        }
                    }
                    .containerRelativeFrame(.horizontal).zIndex(one == here ? 1 : 0)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Binding(get: { isPlaced ? here : nil }, set: { if let new = $0, new != here { page = new } })).scrollTargetBehavior(.paging).scrollIndicators(.hidden)
        .onAppear { isPlaced = true }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stage.room = $0 }
        .modifier(Faded())
        // The bar of the app is not here.
        .contentMargins(.bottom, 0, for: .scrollContent)
        .background(alignment: .top) {
            VoiceField(voices: voices).frame(height: 360).mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)).ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasSound { PlayerBar(meeting: meeting, transcript: transcript).padding(.horizontal, 12).padding(.bottom, 4) }
        }
        .onChange(of: transcript?.turns) { voices = transcript.map { SpokenTimes($0.turns).voices } ?? [] }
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

    /// The page below has the button that does it, so it is not said twice.
    private func offers(_ meeting: Meeting) -> Bool {
        switch shown(meeting) {
        case .minutes: loaded && run == nil
        case .transcript: loaded && transcript == nil
        case .notes: false
        }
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
        VStack(alignment: .leading, spacing: 10) {
            Text(meeting.title).font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader).onTapGesture { rename(meeting) }
            Facts {
                Fact("calendar", meeting.startedAt.dayAndTime)
                Fact("hourglass", length(meeting.duration))
            }
            .font(.subheadline).foregroundStyle(.secondary)
            let speakers = Set(transcript?.turns.map(\.speaker) ?? []).sorted()
            HStack(spacing: 12) {
                if speakers.count > 1 { Faces(people: speakers.map { (meeting.name(of: $0), Ink.of($0)) }) }
                if let run {
                    Facts {
                        if let kind = run.minutes.kind { Fact(kind.symbol, kind.name) }
                        Fact("sparkles", run.name).accessibilityLabel(tr("Written by \(run.name)"))
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rename(_ meeting: Meeting) {
        title = meeting.title
        renames = true
    }

    @ViewBuilder private func minutes(_ meeting: Meeting, _ job: PhoneModel.Job?, isHere: Bool) -> some View {
        if let run {
            WrittenPage(minutes: run.minutes, meeting: meeting, hasSound: model.library.sound(id, "mic") != nil, isHere: isHere, play: play) { i in
                var new = run.minutes
                new.body[i].done.toggle()
                save { self.run = try model.library.edit(run, to: new, in: id) }
            }
        } else if job == nil, loaded {
            if transcript == nil, !model.hasModels { ModelCard() } else if model.writer == nil { Text(tr("Choose an AI in Settings, and it writes the minutes here.")).foregroundStyle(Ink.quiet) } else {
                Button(tr("Write minutes"), systemImage: "sparkles") { work(write: true) }.buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private func words(_ meeting: Meeting, _ job: PhoneModel.Job?, isHere: Bool) -> some View {
        if let transcript {
            TranscriptPage(transcript: transcript, meeting: meeting, isHere: isHere, play: play) { shown, turn, text in
                save { self.transcript = try model.library.correct(turn, of: shown, to: text, in: id) }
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
        do {
            try work()
            model.sync.soon()
        } catch {
            misses += 1
            model.alert = error.localizedDescription
        }
    }

    @ToolbarContentBuilder private func tools(_ meeting: Meeting) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(run == nil ? tr("Write minutes") : tr("Write the minutes again"), systemImage: "sparkles") { writes = true }
                .disabled(transcript == nil || model.writer == nil || model.jobs[id] != nil)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(tr("Send"), systemImage: "paperplane") { sends = true }.disabled(meeting.state == .recording)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu(tr("More"), systemImage: "ellipsis") {
                Button(tr("Rename…"), systemImage: "pencil") { rename(meeting) }
                Button(transcript == nil ? tr("Write down the words") : tr("Write down the words again"), systemImage: "waveform") {
                    if transcript?.edited == true { replaces = true } else { work(again: true, write: false) }
                }
                .disabled(!model.hasModels || model.library.sound(id, "mic") == nil || model.jobs[id] != nil)
                Divider()
                Button(tr("Delete"), systemImage: "trash", role: .destructive) { deletes = true }
            }
        }
    }
}

private struct Working: View {
    @Environment(\.dynamicTypeSize) private var size
    let job: PhoneModel.Job
    let cancel: () -> Void

    var body: some View {
        // Beside very large words the button would leave them no room.
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ThinkingMark(size: 20, isOn: !job.waits)
            VStack(alignment: .leading, spacing: 8) {
                Group { if job.waits { Text(job.stage) } else { ThinkingText(text: job.stage) } }.font(.subheadline.weight(.medium))
                if !job.waits { ThinkingBar(fraction: job.fraction) }
            }
            .accessibilityElement(children: .combine).accessibilityValue(job.fraction?.formatted(.percent.precision(.fractionLength(0))) ?? "")
            Button(tr("Stop"), action: cancel).buttonStyle(.bordered).controlSize(.small)
        }
        .padding(14).background(Ink.hover, in: .rect(cornerRadius: 16))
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

private struct WrittenPage: View {
    @Environment(\.dynamicTypeSize) private var size
    let minutes: Minutes, meeting: Meeting, hasSound: Bool, isHere: Bool
    let play: (Double) -> Void
    let tick: (Int) -> Void

    var body: some View {
        let blocks = minutes.body, numbers = Minutes.Block.numbers(blocks)
        VStack(alignment: .leading, spacing: 10) {
            if isHere { TipView(TimeTip()) }
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                row(block, i, numbers[i]).padding(.leading, CGFloat(block.indent) * 18).padding(.top, block.kind.isHeading && i > 0 ? 14 : 0)
            }
        }
        .lineSpacing(3).textSelection(.enabled)
        .onChange(of: isHere, initial: true) { if isHere, hasSound, blocks.contains(where: { $0.t != nil }) { TimeTip.minutesShown() } }
    }

    @ViewBuilder private func row(_ block: Minutes.Block, _ i: Int, _ number: Int) -> some View {
        switch block.kind {
        case .title: text(block).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        case .heading:
            HStack(spacing: 8) {
                if let sign = Self.sign(block.part) { Image(systemName: sign.symbol).foregroundStyle(sign.color).accessibilityHidden(true) }
                text(block)
                if let count = tasks(under: i) {
                    Spacer()
                    Text(count).font(.subheadline).monospacedDigit().foregroundStyle(Ink.quiet)
                }
            }
            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
        case .subheading: text(block).font(.headline).accessibilityAddTraits(.isHeader)
        case .paragraph: line(block) { text(block).font(isLead(i) ? .title3 : .body) }
        case .bullet: line(block) { marked("•", block) }
        case .numbered: line(block) { marked("\(number).", block) }
        case .quote: text(block).foregroundStyle(Ink.quiet).padding(.leading, 12).overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
        case .divider: Divider()
        case .task: line(block) { task(block, i) }
        case .table: table(block.rows)
        }
    }

    /// The first words under "Summary", which many read and nothing else.
    private func isLead(_ i: Int) -> Bool { i > 0 && minutes.body[i - 1].kind == .heading && minutes.body[i - 1].part == .summary }

    /// "1/3": how many of the tasks of this section are done.
    private func tasks(under heading: Int) -> String? {
        let tasks = minutes.body[(heading + 1)...].prefix { !$0.kind.isHeading || $0.kind == .subheading }.filter { $0.kind == .task }
        return tasks.isEmpty ? nil : "\(tasks.count(where: \.done))/\(tasks.count)"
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
            Text(mark).fontWeight(.bold).foregroundStyle(Ink.quiet)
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
                let owner = block.owner ?? "", due = block.action.dayText
                if !owner.isEmpty || !due.isEmpty {
                    let tags = Group {
                        if !owner.isEmpty { Tag(text: owner, symbol: "person.fill", color: meeting.color(of: owner) ?? Ink.mine) }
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

    let transcript: Transcript, meeting: Meeting, isHere: Bool
    let play: (Double) -> Void
    let save: (_ shown: Transcript, _ turn: Turn, _ text: String) -> Void
    @State private var speaker: String?
    @State private var name = ""
    @State private var edit: Edit?
    @State private var corrected: (edit: Edit, text: String)?
    /// The turn that is heard.
    @State private var now: Int?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            if isHere { TipView(NameTip()) }
            ForEach(transcript.turns) { row($0) }
        }
            .onChange(of: isHere, initial: true) { if isHere, Set(transcript.turns.map(\.speaker)).count > 1 { NameTip.speakersShown() } }
            .background { Follower(turns: transcript.turns, now: $now) }
            .alert(tr("Who is this?"), isPresented: .init(get: { speaker != nil }, set: { if !$0 { speaker = nil } }), presenting: speaker) { speaker in
                TextField(tr("Name"), text: $name)
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Save")) { model.update(meeting.id) { $0.speakerNames[speaker] = name.trimmingCharacters(in: .whitespacesAndNewlines) } }
            }
            // Saved once the sheet is gone, which would be in the way of a message that it failed.
            .sheet(item: $edit, onDismiss: {
                if let corrected { save(corrected.edit.transcript, corrected.edit.turn, corrected.text) }
                corrected = nil
            }) { edit in
                TurnEditor(edit.turn.text) { corrected = (edit, $0) }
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
                Text(turn.text).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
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
        Button(tr("Mark this moment"), systemImage: "star") { model.note("", starred: true, at: turn.t0, in: meeting.id) }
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

/// The notes, read with their moments to tap. A tap on the words writes in them.
private struct NotesPage: View {
    @Environment(PhoneModel.self) private var model
    let meeting: Meeting, isHere: Bool
    let play: (Double) -> Void
    @FocusState private var writes: Bool

    var body: some View {
        let lines = meeting.notes.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        ZStack(alignment: .topLeading) {
            TextField(tr("Write here. Your notes go into the minutes."), text: Binding(get: { meeting.notes }, set: { text in model.type(meeting.id) { $0.notes = text } }), axis: .vertical)
                .lineLimit(8...).focused($writes).opacity(reads ? 0 : 1).accessibilityHidden(reads)
            if reads {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                }
                .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading).contentShape(.rect).onTapGesture { writes = true }
                .accessibilityAction(named: tr("Edit")) { writes = true }
            }
        }
        .lineSpacing(3).onChange(of: isHere) { if !isHere { writes = false } }
    }

    private var reads: Bool { !writes && !meeting.notes.isEmpty }

    @ViewBuilder private func row(_ line: String) -> some View {
        if let stamp = Moments.stamp(of: line), let time = seconds(ofClock: stamp.clock) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TimePill(time: time, play: play)
                if stamp.isStarred { Image(systemName: "star.fill").font(.footnote).foregroundStyle(Ink.warning).accessibilityLabel(tr("Marked at \(stamp.clock)")) }
                Text(stamp.words)
            }
        } else { Text(line) }
    }
}

// MARK: Pages and sound

/// How far the pages of a meeting are scrolled. Their head belongs to all of them, so all have it at the same height.
@MainActor @Observable
private final class Stage {
    /// Where the page in front came to rest, no farther than the head is high.
    var rest: CGFloat = 0
    /// The height of the head, and the one of the screen.
    var head: CGFloat = 0
    var room: CGFloat = 0
    @ObservationIgnored var offsets: [MeetingView.Page: CGFloat] = [:]
}

/// What scrolls under the buttons above and the player below fades. iOS does that by itself only for a page that is not inside another one.
private struct Faded: ViewModifier {
    @State private var edges = EdgeInsets()

    func body(content: Content) -> some View {
        content.onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { edges = $0 }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom).frame(height: edges.top)
                    Color.black
                    // Of the player, whose lower half and the keyboard below it have nothing behind them.
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: min(edges.bottom, 56))
                    Color.clear.frame(height: max(edges.bottom - 56, 0))
                }
                .padding(.top, -edges.top).padding(.bottom, -edges.bottom)
            }
    }
}

/// One page of a meeting, which scrolls by itself. A swipe to the side moves the pages and not their head: each draws it at the place where
/// the others have it, and it is seen on the one in front.
private struct Leaf<Head: View, Content: View>: View {
    let page: MeetingView.Page, isHere: Bool, stage: Stage
    @ViewBuilder let head: Head
    @ViewBuilder let content: Content
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                head.padding(.horizontal, 20).opacity(isHere ? 1 : 0)
                    .visualEffect { head, place in head.offset(x: -place.frame(in: .scrollView(axis: .horizontal)).minX) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if isHere { stage.head = $0 } }
                content.padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 24)
            // A short page can be scrolled as far as the ones beside it.
            .frame(minHeight: stage.rest > 0 ? stage.room + stage.rest : 0, alignment: .top)
        }
        .scrollPosition($position).scrollClipDisabled()
        // Return makes a new line in the notes, so nothing else puts the keyboard away.
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, new in stage.offsets[page] = new }
        .onScrollPhaseChange { _, phase in if phase == .idle, isHere { stage.rest = min(max(stage.offsets[page] ?? 0, 0), stage.head) } }
        .onChange(of: stage.rest) {
            // With the head out of sight each page stays where it was read.
            if !isHere, stage.rest < stage.head || stage.offsets[page] ?? 0 < stage.head { position.scrollTo(y: stage.rest) }
        }
        .allowsHitTesting(isHere).accessibilityHidden(!isHere)
    }
}

/// What there is of a meeting. A swipe to the side does the same.
private struct Pages: View {
    @Binding var page: MeetingView.Page

    var body: some View {
        HStack(spacing: 0) { ForEach(MeetingView.Page.allCases, id: \.self, content: button) }.padding(3).background(Ink.hover, in: .capsule)
            .dynamicTypeSize(...DynamicTypeSize.xLarge).sensoryFeedback(.selection, trigger: page)
    }

    private func button(_ one: MeetingView.Page) -> some View {
        let isHere = one == page
        return Button { withMotion { page = one } } label: {
            Image(systemName: one.symbol).font(.body.weight(isHere ? .semibold : .regular)).foregroundStyle(isHere ? Ink.mine : .primary)
                .frame(maxWidth: .infinity, minHeight: 40).background(isHere ? AnyShapeStyle(.background) : AnyShapeStyle(.clear), in: .capsule).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(one.title).accessibilityAddTraits(isHere ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(one.title, systemImage: one.symbol) }
    }
}

/// The sound: play beside its time line, and below them the speed, the steps, and what one notes while listening.
private struct PlayerBar: View {
    @Environment(PhoneModel.self) private var model
    let meeting: Meeting, transcript: Transcript?
    @State private var peaks: [UInt8] = []
    /// The other side of a call, from the Mac.
    @State private var others: [UInt8] = []
    /// When each turn is said, to colour the sound.
    @State private var times: SpokenTimes?
    @State private var dragged: Double?
    @State private var note = ""
    /// What was heard when the first letter of the note was typed.
    @State private var moment: Double?
    /// The line for a note is open.
    @State private var notes = false
    @State private var starred = 0

    var body: some View {
        let player = model.player
        VStack(spacing: 8) {
            if notes { NoteLine(text: $note, mark: star, keep: keep) { withMotion { notes = false } } }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    play
                    Track(player: player, meeting: meeting, peaks: (peaks, others), times: times, dragged: $dragged)
                    Now(player: player, length: meeting.duration, dragged: dragged).frame(minWidth: 44, alignment: .trailing)
                }
                // Under the keyboard there is room for one of the two.
                if !notes { deeds }
            }
            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, notes ? 8 : 2).glassEffect(.regular, in: .rect(cornerRadius: 30))
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge).sensoryFeedback(.success, trigger: starred)
        .onChange(of: note) { old, _ in if old.isEmpty { moment = model.player.time } }
        .onDisappear(perform: keep)
        .task(id: meeting.duration) {
            peaks = (try? Data(contentsOf: model.library.peaks(meeting.id, "mic"))).map(Array.init) ?? []
            others = (try? Data(contentsOf: model.library.peaks(meeting.id, "system"))).map(Array.init) ?? []
        }
        .task(id: transcript?.turns) {
            guard let turns = transcript?.turns else { return times = nil }
            times = await Task.detached { SpokenTimes(turns) }.value
        }
    }

    private var play: some View {
        let player = model.player, title = player.isPlaying ? tr("Pause") : tr("Play"), symbol = player.isPlaying ? "pause.fill" : "play.fill"
        return Button(action: player.toggle) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.white).contentTransition(.symbolEffect(.replace)).frame(width: 46, height: 46)
                .background(Ink.fill, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private var deeds: some View {
        HStack(spacing: 0) {
            speed
            deed(tr("Back 10 seconds"), "gobackward.10") { model.player.seek(model.player.time - 10) }
            deed(tr("Forward 10 seconds"), "goforward.10") { model.player.seek(model.player.time + 10) }
            deed(tr("Mark this moment"), "star.fill", Ink.warning, star).symbolEffect(.bounce, value: starred)
            deed(tr("Quick note"), "square.and.pencil", Ink.mine) { withMotion { notes = true } }
        }
    }

    private var speed: some View {
        let player = model.player
        return Menu {
            Picker(tr("Speed"), selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                ForEach([0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { Text(Self.name($0)).tag($0) }
            }
        } label: {
            Text(Self.name(player.rate)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(player.rate == 1 ? Color.primary : Ink.mine)
                .frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect)
        }
        .accessibilityLabel(tr("Speed")).accessibilityValue(Self.name(player.rate))
    }

    private func deed(_ title: String, _ symbol: String, _ color: Color = .primary, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.title3).foregroundStyle(color).frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(title).accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private func star() {
        add(starred: true)
        starred += 1
    }

    /// A note that was typed but not sent is a note too.
    private func keep() { add(starred: false) }

    private func add(starred: Bool) {
        model.note(note, starred: starred, at: note.isEmpty ? model.player.time : moment ?? model.player.time, in: meeting.id)
        note = ""
    }

    private static func name(_ rate: Float) -> String { "\(Double(rate).formatted(.number.locale(L10n.locale)))×" }
}

// What reads the time is a view of its own: it changes five times a second, and the drawing of the sound does not.

private struct Now: View {
    let player: Player, length: Double, dragged: Double?

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(clock(dragged ?? player.time)).font(.footnote.weight(.semibold))
            Text(clock(length)).font(.caption2).foregroundStyle(Ink.quiet)
        }
        .monospacedDigit().lineLimit(1).accessibilityHidden(true)
    }
}

/// The whole recording from left to right, each stretch in the colour of who spoke. A finger on it chooses the moment.
private struct Track: View {
    let player: Player, meeting: Meeting, peaks: (mic: [UInt8], system: [UInt8]), times: SpokenTimes?
    @Binding var dragged: Double?

    var body: some View {
        GeometryReader { area in
            let width = area.size.width, wave = SpokenWave(mic: peaks.mic, system: peaks.system, isRoom: !peaks.system.contains { $0 > 2 }, voices: times, duration: meeting.duration).equatable()
            ZStack(alignment: .leading) {
                wave.opacity(0.42)
                wave.mask(alignment: .leading) { Played(share: share, width: width) }
                ForEach(Array(meeting.notes.split(whereSeparator: \.isNewline).enumerated()), id: \.offset) { _, line in
                    if let note = Moments.stamp(of: String(line)), let t = seconds(ofClock: note.clock) {
                        Image(systemName: note.isStarred ? "star.fill" : "circle.fill").font(.system(size: note.isStarred ? 9 : 5)).foregroundStyle(note.isStarred ? Ink.theirs : Ink.mine)
                            .frame(width: 12).offset(x: min(t / max(meeting.duration, 1), 1) * width - 6, y: -17)
                    }
                }
                Needle(share: share, width: width)
            }
            .frame(height: 30).padding(.vertical, 7).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { dragged = min(max($0.location.x / width, 0), 1) * meeting.duration }.onEnded { _ in
                if let dragged { player.seek(dragged) }
                dragged = nil
            })
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel(tr("Playback position")).modifier(Position(player: player))
        .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 15 : -15)) }
    }

    private func share() -> Double { meeting.duration > 0 ? min((dragged ?? player.time) / meeting.duration, 1) : 0 }

    private struct Played: View {
        let share: () -> Double, width: CGFloat
        var body: some View { Rectangle().frame(width: share() * width) }
    }

    /// Where the sound is, as a red line, like the needle of a recorder.
    private struct Needle: View {
        let share: () -> Double, width: CGFloat
        var body: some View { Capsule().fill(Ink.record).frame(width: 2, height: 28).offset(x: share() * width - 1) }
    }

    private struct Position: ViewModifier {
        let player: Player
        func body(content: Content) -> some View { content.accessibilityValue(clock(player.time)) }
    }
}
