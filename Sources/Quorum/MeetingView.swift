import QuorumCore
import SwiftUI

/// The transcripts and minutes of one meeting, read away from the main thread: a two-hour meeting is megabytes of JSON.
@MainActor @Observable
final class MeetingDocs {
    private(set) var transcripts: [Transcript] = []
    private(set) var runs: [MinutesRun] = []
    /// Names the call showed, from the browser extension.
    private(set) var seen: [String] = []
    /// Size of the meeting's folder.
    private(set) var bytes: Int64?
    private(set) var loaded = false
    /// Counts every change, for work that has to be done again after one.
    private(set) var version = 0

    func load(_ id: String, from library: Library) async {
        var before: Int
        var read: ([Transcript], [MinutesRun], [String], Int64)
        // What was edited during a read is on disk but perhaps not in what was read, so it is read again.
        repeat {
            before = version
            read = await Task.detached { () -> ([Transcript], [MinutesRun], [String], Int64) in
                var bytes: Int64 = 0
                let files = FileManager.default.enumerator(at: library.folder(id), includingPropertiesForKeys: [.fileSizeKey])
                while let file = files?.nextObject() as? URL { bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
                return (library.transcripts(id), library.minutes(id), library.voices(id)?.people.sorted() ?? [], bytes)
            }.value
            guard !Task.isCancelled else { return }
        } while before != version
        (transcripts, runs, seen, bytes) = read
        loaded = true
        version += 1
    }

    func put(_ transcript: Transcript) {
        guard let i = transcripts.firstIndex(where: { $0.id == transcript.id }) else { return }
        transcripts[i] = transcript
        version += 1
    }

    func put(_ run: MinutesRun) {
        guard let i = runs.firstIndex(where: { $0.id == run.id }) else { return }
        runs[i] = run
        version += 1
    }
}

/// One meeting: its name, when it was, and below that the minutes, the transcript or the notes.
/// While it is recorded the page shows the live words instead. Depth is in the inspector, sharing in one menu.
struct MeetingView: View {
    enum Page: CaseIterable {
        case minutes, transcript, notes
        var title: String {
            switch self {
            case .minutes: tr("Minutes")
            case .transcript: tr("Transcript")
            case .notes: tr("Notes")
            }
        }
    }

    /// What the snapshots open the page with.
    struct Preview {
        var page: Page?
        var comparing = false
        var inspector = false
        var find = ""
        /// The minutes' editor, so that the pictures can open its menus.
        var editor: DocumentController?
    }

    let model: AppModel
    let meeting: Meeting
    var preview = Preview()
    @State private var page = Page.minutes
    /// Until the user chooses a page, the page shows the furthest thing there is: minutes, else the transcript.
    @State private var pagePicked = false
    /// Pages that were seen stay as they are, each where it was read last: going back and forth loads nothing again.
    @State private var opened: Set<Page> = []
    @State private var comparing = false
    @State private var docs = MeetingDocs()
    @State private var notes = NotesDraft()
    @State private var sampler = VoiceSampler()
    @State private var editor = DocumentController()
    @State private var choosing = false
    @State private var sendError: String?
    @State private var finding = false
    @State private var query = ""
    @State private var found: [Found] = []
    @State private var place = 0
    /// When the step that runs now began, to say how long it will still take.
    @State private var stepBegan: Date?
    @AppStorage("inspector", store: .quorum) private var inspecting = false
    /// Too narrow for a column beside the page: the inspector opens over it, from its button.
    @State private var isNarrow = NarrowWindow.last
    @State private var popped = false
    @Environment(\.openSettings) private var openSettings

    private var transcript: Transcript? { docs.transcripts.first { $0.id == meeting.transcriptID } ?? docs.transcripts.first }
    private var run: MinutesRun? { docs.runs.first { $0.id == meeting.minutesID } ?? docs.runs.first }
    private var isRecording: Bool { model.recordingID == meeting.id }
    private var job: AppModel.Job? { model.jobs[meeting.id] }
    private var hasDocuments: Bool { !(docs.transcripts.isEmpty && docs.runs.isEmpty) }
    /// Known before the files are read, so that the buttons above the page do not come and go.
    private var isWritten: Bool { docs.loaded ? hasDocuments : (meeting.transcriptID ?? meeting.minutesID) != nil }
    private var canCompare: Bool { docs.transcripts.count > 1 || docs.runs.count > 1 }
    private var isComparing: Bool { comparing && canCompare }
    private var status: MeetingStatus { model.status(of: meeting, since: stepBegan) }
    /// The column, and in a window too narrow for one the popover of the same button. While two versions are compared they have the room.
    private var inspectorShown: Binding<Bool> {
        Binding(get: { isNarrow ? popped : inspecting && !isComparing },
                set: { if isNarrow { popped = $0 } else if !isComparing { inspecting = $0 } })
    }
    private var current: Found? { found.indices.contains(place) ? found[place] : nil }
    private var cast: Cast? {
        transcript.map { Cast(model: model, meeting: meeting, transcript: $0, sampler: sampler, seen: docs.seen, merge: merge) }
    }

    /// The page with its columns and buttons; `body` adds what it does. In one piece it is too much for the compiler.
    private var framed: some View {
        sheet
            // What the page needs changes with its width. Asked for its least width, it would send the columns of a narrow window round in
            // circles until AppKit gives up and ends the app.
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .whitePage()
            .inspector(isPresented: Binding(get: { !isNarrow && !isRecording && !isComparing && isWritten && (inspecting || preview.inspector) },
                                            set: { if !isNarrow, !isRecording, !isComparing, isWritten { inspecting = $0 } })) {
                inspector.inspectorColumnWidth(min: 250, ideal: 250, max: 340)
            }
            .background(NarrowWindow(isNarrow: $isNarrow).accessibilityHidden(true))
            .navigationTitle(meeting.title)
            .withoutBarTitle()
            .toolbar { tools }
    }

    private var inspector: some View {
        MeetingInspector(model: model, meeting: meeting, docs: docs, cast: cast, runAgain: { (popped, choosing) = (false, true) }) {
            (popped, finding) = (false, false)
            withMotion { comparing = true }
        }
    }

    /// The page, and the player over its end. A recording has nothing to play yet.
    @ViewBuilder private var sheet: some View {
        if isRecording { content } else {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    let page = Color(nsColor: .textBackgroundColor)
                    // What scrolls under the player is gone before it could show again below it.
                    PlayerBar(model: model, meeting: meeting, transcript: transcript)
                        .background { LinearGradient(colors: [page.opacity(0), page], startPoint: .top, endPoint: .center) }
                }
        }
    }

    var body: some View {
        framed
            .focusedSceneValue(\.page, PageActions(page: pageChoice, inspecting: inspectorShown, canFind: transcript != nil && !isRecording, isFinding: finding && !found.isEmpty,
                                                   find: openFind, step: step))
            // Again at every step of the work, so that the transcript is there to read while the minutes are written.
            .task(id: [job?.stage ?? "", "\(job == nil)", "\(model.synced)"]) { await load() }
            .task(id: [finding ? query : "", "\(docs.version)", transcript?.id ?? ""]) { await find() }
            .onChange(of: query) { place = 0 }
            .onChange(of: job?.stage, initial: true) { stepBegan = job == nil ? nil : .now }
            .onChange(of: meeting.notes) { notes.take(meeting.notes) }
            // The end of the work and a failure are said aloud; the steps in between would be chatter.
            .onChange(of: status.tone) {
                guard status.tone == .done || status.tone == .problem else { return }
                AccessibilityNotification.Announcement(status.text.isEmpty ? tr("Minutes written") : status.text).post()
            }
            .onAppear {
                if meeting.minutesID == nil, meeting.transcriptID != nil { page = .transcript }
                notes.save = { [model, id = meeting.id] text in model.update(id) { $0.notes = text } }
                notes.typed = { [model, id = meeting.id] in model.typed(id) }
                notes.take(meeting.notes)
                if let page = preview.page { (self.page, pagePicked) = (page, true) }
                comparing = preview.comparing
                if !preview.find.isEmpty { (query, finding) = (preview.find, true) }
                if !isRecording { model.player.open(meeting, library: model.library) }
            }
            .onChange(of: isRecording) { if !isRecording { model.player.open(meeting, library: model.library) } }
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "quorum-seek", let t = Double(url.path().dropFirst()) else { return .systemAction }
                model.player.play(from: t)
                return .handled
            })
            .sheet(isPresented: $choosing) { ChooserSheet(model: model, meeting: meeting, transcripts: docs.transcripts, runs: docs.runs) }
            .alert(tr("Not sent"), isPresented: Binding(get: { sendError != nil }, set: { if !$0 { sendError = nil } })) {
                Button(tr("Close")) {}
            } message: { Text(sendError ?? "") }
    }

    private func load() async {
        await docs.load(meeting.id, from: model.library)
        if !pagePicked { page = docs.runs.isEmpty && !docs.transcripts.isEmpty ? .transcript : .minutes }
    }

    /// The page as the user chooses it.
    private var pageChoice: Binding<Page> {
        Binding(get: { page }, set: { new in
            pagePicked = true
            guard new != page else { return }
            // What is typed on a page is saved when it leaves, and keys go to the one that is seen.
            NSApp.keyWindow?.makeFirstResponder(nil)
            opened.formUnion([page, new])
            page = new
            if new != .transcript { finding = false }
            // There is one set of notes, so nothing to compare them with.
            if new == .notes { comparing = false }
        })
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if isRecording {
            RecordingPage(model: model, meeting: meeting, notes: notes)
        } else if isComparing {
            if docs.runs.count > 1, page != .transcript || docs.transcripts.count < 2 {
                MinutesComparison(model: model, meeting: meeting, runs: docs.runs) { withMotion { comparing = false } }
            } else {
                TranscriptComparison(model: model, meeting: meeting, transcripts: docs.transcripts) { withMotion { comparing = false } }
            }
        } else {
            ZStack {
                if isOpen(.minutes) { scrolling(.minutes) { minutesPage }.seen(page == .minutes) }
                if isOpen(.transcript) { transcriptPage.seen(page == .transcript) }
                if isOpen(.notes) { scrolling(.notes) { NotesEditor(draft: notes) { model.player.play(from: $0) } }.seen(page == .notes) }
            }
        }
    }

    private func isOpen(_ one: Page) -> Bool { page == one || opened.contains(one) }

    private func scrolling(_ shown: Page, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header(shown)
                content()
            }
            .page().padding(.horizontal, Space.xxl).padding(.top, Space.xl).padding(.bottom, 36)
            .background(AwayScroll(isSeen: page == shown))
        }
        .fadingTop()
    }

    @ViewBuilder private var transcriptPage: some View {
        if let transcript, let cast {
            // It scrolls by itself, the header along with it.
            TranscriptView(cast: cast, transcript: transcript, isSeen: page == .transcript, found: found, current: current, askWho: { inspectorShown.wrappedValue = true },
                           save: { save(transcript, $0) }) { header(.transcript) }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if finding { FindBar(query: $query, count: found.count, current: place, step: step) { finding = false } }
                }
        } else {
            scrolling(.transcript) {
                if !docs.loaded {} else if job == nil {
                    StartBlock(model: model, meeting: meeting, transcriptOnly: true) { choosing = true }
                } else if job?.isThinking == true {
                    ThinkingPage()
                }
            }
        }
    }

    private func header(_ shown: Page) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            EditableText(text: Binding(get: { meeting.title }, set: { title in
                model.update(meeting.id) {
                    $0.title = title.isEmpty ? $0.title : title
                    $0.titleEdited = true
                }
            }), placeholder: tr("Meeting name"))
            .font(.pageTitle).accessibilityAddTraits(.isHeader)
            facts
            if shown == .minutes, let run { KindMenu(model: model, meeting: meeting, run: run) }
            // A page with nothing on it yet has the button itself.
            StatusLine(status: status, isThinking: job?.isThinking ?? false,
                       pageOffers: docs.loaded && job == nil && (shown == .minutes && run == nil || shown == .transcript && transcript == nil), act: act)
        }
    }

    /// When, how long and where, in one quiet line.
    private var facts: some View {
        let people = transcript.map { Set($0.turns.map(\.speaker)).count } ?? 0
        return Text([meeting.startedAt.long, length(inWords: meeting.duration), meeting.app, people > 1 ? tr("\(people) people") : nil].compactMap(\.self).joined(separator: " · "))
            .font(.detail).foregroundStyle(Ink.quiet)
    }

    @ViewBuilder private var minutesPage: some View {
        if let run {
            MinutesView(player: model.player, minutes: Binding(get: { run.minutes }, set: { save($0, in: run) }), people: attendees,
                        version: "\(meeting.id) \(run.id) \(run.createdAt.timeIntervalSince1970)", editor: minutesEditor)
        } else if !docs.loaded {} else if job == nil {
            StartBlock(model: model, meeting: meeting, hasTranscript: transcript != nil) { choosing = true }
        } else if transcript != nil, job?.isThinking == true {
            ThinkingPage()
        } else {
            Text(tr("The minutes are written after the transcript.")).font(.reading).foregroundStyle(Ink.quiet)
        }
    }

    private var minutesEditor: DocumentController { preview.editor ?? editor }

    /// Who can be given a task: everybody heard or named, each with their speaker's colour.
    private var attendees: [Attendee] {
        let speakers = transcript.map { Set($0.turns.map(\.speaker)) } ?? Set(meeting.speakerNames.keys)
        return speakers.sorted().map { Attendee(name: meeting.name(of: $0), speaker: $0) }
    }

    // MARK: Controls

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        if !isRecording {
            // The same items on every page and in every state: buttons that come and go make macOS build the whole bar anew, over all three columns.
            ToolbarItem(placement: .principal) {
                Picker(tr("Page"), selection: pageChoice) { ForEach(Page.allCases, id: \.self) { Text($0.title) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            // Without it macOS puts what follows beside the picker.
            if #available(macOS 26, *) { ToolbarSpacer(.flexible, placement: .primaryAction) } else { ToolbarItem(placement: .primaryAction) { Spacer() } }
            ToolbarItem(placement: .primaryAction) { AddToMeetingMenu(model: model, meeting: meeting).menuIndicator(.hidden) }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ShareMenu(share: Share(model: model, meeting: meeting, minutes: run?.minutes, transcript: transcript), send: send)
                } label: {
                    Label(tr("Share"), systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
                }
                .menuIndicator(.hidden)
                .help(tr("Copy, export, email or send the minutes")).disabled(!isWritten)
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                Button { inspectorShown.wrappedValue.toggle() } label: { Label(tr("Inspector"), systemImage: "sidebar.trailing") }
                    .accessibilityAddTraits(inspectorShown.wrappedValue ? [.isToggle, .isSelected] : .isToggle)
                    .help(tr("People, words, versions and files (⌥⌘I)"))
                    .disabled(!isWritten || isComparing && !isNarrow)
                    .popover(isPresented: Binding(get: { popped && isNarrow }, set: { popped = $0 }), arrowEdge: .bottom) {
                        inspector.frame(width: 280, height: 440)
                    }
            }
        }
    }

    private func act(_ action: MeetingStatus.Action) {
        switch action {
        case .stop: model.cancelProcessing(meeting.id)
        case .writeMinutes, .tryAgain:
            // With a transcript in hand only the minutes are missing.
            if meeting.transcriptID == nil { model.processWithDefaults(meeting.id) } else { model.process(meeting.id, engines: [], writers: model.readyWriters.map(\.id)) }
        case .setUpSpeech, .setUpWriter:
            model.settingsPage = .minutes
            openSettings()
        case .retry(let id):
            if let output = model.settings.outputs.first(where: { $0.id == id }) { send(output) }
        }
    }

    private func send(_ output: Output) {
        Task {
            do { try await model.send(meeting.id, to: output.id) } catch { sendError = "\(output.name): \(error.localizedDescription)" }
        }
    }

    // MARK: Find

    private func openFind() {
        guard transcript != nil else { return }
        comparing = false
        pageChoice.wrappedValue = .transcript
        finding = true
    }

    private func step(_ by: Int) {
        guard !found.isEmpty else { return }
        place = (place + by + found.count) % found.count
    }

    private func find() async {
        guard finding, !query.isEmpty, let transcript else { return found = [] }
        // Not at every letter of a word being typed.
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let finder = Finder(query)
        let places = await Task.detached { transcript.find(finder) }.value
        guard !Task.isCancelled else { return }
        found = places
        place = min(place, max(places.count - 1, 0))
    }

    // MARK: Saving

    private func save(_ minutes: Minutes, in run: MinutesRun) {
        var shown = run
        shown.minutes = minutes
        docs.put(shown)
        model.typed(meeting.id)
        do {
            let saved = try model.library.edit(run, to: minutes, in: meeting.id)
            docs.put(saved)
        } catch {
            model.alert = tr("The minutes could not be saved: \(error.localizedDescription)")
            Task { await load() }
        }
    }

    private func save(_ shown: Transcript, _ change: (inout Transcript) throws -> Void) {
        do { docs.put(try model.library.edit(shown, in: meeting.id, change)) } catch {
            model.alert = tr("The transcript could not be saved: \(error.localizedDescription)")
            Task { await load() }
        }
    }

    /// Two voices are one person, in every version: the engines were given the same speakers.
    private func merge(_ speaker: String, into other: String) {
        // The user on their own microphone stays themselves, whichever of the two was clicked.
        let (gone, kept) = speaker == Speaker.me ? (other, speaker) : (speaker, other)
        model.merge(gone, into: kept, in: meeting.id)
        Task { await load() }
    }
}

private extension View {
    /// One of several pages that lie on each other; the others keep their place and are out of reach.
    func seen(_ isSeen: Bool) -> some View { opacity(isSeen ? 1 : 0).allowsHitTesting(isSeen).disabled(!isSeen).accessibilityHidden(!isSeen) }
}

/// Tells when the window is too narrow for a column beside the page. The window's own width is read, which no column inside it changes:
/// a width of the page fed back into the columns would send them round in circles.
private struct NarrowWindow: NSViewRepresentable {
    /// What the window of the meeting before was, so that the column does not come and go when another meeting is chosen.
    @MainActor static var last = false
    @Binding var isNarrow: Bool

    func makeNSView(context _: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context _: Context) {
        view.changed = { if isNarrow != $0 { isNarrow = $0 } }
    }

    final class Probe: NSView {
        var changed: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: window)
            resized()
        }

        @objc private func resized() {
            // A window not sized yet says one point, and the column would go and come back.
            guard let window, window.frame.width > 1 else { return }
            let narrow = window.frame.width < 940
            NarrowWindow.last = narrow
            // Not while SwiftUI is putting this view in.
            Task { @MainActor [weak self] in self?.changed?(narrow) }
        }
    }
}

/// Takes the scroll view of a page that lies behind another one off the screen: invisible alone it would still set the pointer and be drawn.
private struct AwayScroll: NSViewRepresentable {
    let isSeen: Bool

    func makeNSView(context _: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context _: Context) {
        if view.enclosingScrollView?.isHidden == isSeen { view.enclosingScrollView?.isHidden = !isSeen }
    }
}
