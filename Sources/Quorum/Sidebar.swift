import QuorumCore
import SwiftUI

/// The meetings by day. A search looks at names, notes and what was said, and shows the line it found.
struct Sidebar: View {
    @Bindable var model: AppModel
    @Binding var deleting: Meeting?
    @State var search = ""
    /// Nil without a search.
    @State private var found: SpokenIndex.Result?

    var body: some View {
        let groups = Self.groups(shown)
        List(selection: Binding(get: { model.picked }, set: { model.pick($0) })) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.meetings) { meeting in
                        let isChosen = model.picked.contains(meeting.id)
                        MeetingRow(model: model, meeting: meeting, hit: found?.lines[meeting.id], isChosen: isChosen).chosenRow(isChosen).tag(meeting.id)
                    }
                } header: { DayHeading(title: group.title) }
            }
        }
        // The marked rows when the one clicked is among them, else that one alone.
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count > 1 {
                MergePickedButton(model: model, ids: ids)
                Button(tr("Show in Finder"), systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting(ids.map(model.library.folder)) }
            } else if let meeting = model.meeting(ids.first) {
                AddToMeetingItems(model: model, meeting: meeting)
                Divider()
                Button(tr("Show in Finder"), systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([model.library.folder(meeting.id)]) }
                Button(tr("Delete meeting"), systemImage: "trash", role: .destructive) { deleting = meeting }.disabled(meeting.id == model.recordingID)
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: tr("Search"))
        .background(SearchTip(text: tr("Search names and what was said")))
        .task(id: [search, "\(model.meetings.count)"]) {
            guard !search.isEmpty else { return found = nil }
            // Not at every letter of a word being typed.
            if found != nil { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            let result = await model.spoken.search(search, in: model.meetings, of: model.library)
            if !Task.isCancelled { found = result }
        }
        // One at a time, as the question names it.
        .onDeleteCommand { deleting = model.picked.count > 1 ? nil : model.meeting(model.selection).flatMap { $0.id == model.recordingID ? nil : $0 } }
        .overlay {
            if found != nil, groups.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button(tr("Record meeting"), systemImage: "record.circle") { model.startRecording() }.disabled(model.isRecording)
                    Button(tr("Import audio or video…"), systemImage: "square.and.arrow.down") { model.chooseImport() }
                } label: { Label(tr("New meeting"), systemImage: "plus") }
                    .menuIndicator(.hidden).help(tr("Record, or import a recording"))
            }
        }
        .bottomBar { RecordButton(model: model).padding(.horizontal, Space.m).padding(.vertical, Space.m) }
    }


    struct DayGroup: Identifiable {
        var day: Date, title: String, meetings: [Meeting]
        var id: Date { day }
    }

    private var shown: [Meeting] { found.map { result in model.meetings.filter { result.meetings.contains($0.id) } } ?? model.meetings }

    /// With an empty search this is only a walk over the list: no text is compared and each day is named once.
    static func groups(_ meetings: [Meeting]) -> [DayGroup] {
        var out: [DayGroup] = []
        for m in meetings {
            let day = Calendar.current.startOfDay(for: m.startedAt)
            if out.last?.day == day { out[out.count - 1].meetings.append(m) } else { out.append(DayGroup(day: day, title: name(of: day), meetings: [m])) }
        }
        return out
    }

    private static func name(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return tr("Today") }
        if Calendar.current.isDateInYesterday(day) { return tr("Yesterday") }
        let text = day.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.wide).day().month(.wide))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

struct DayHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.small.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 1.5)
    }
}

/// The search field of the sidebar says what it looks at when the pointer rests on it. SwiftUI's `help` does not reach that field.
private struct SearchTip: NSViewRepresentable {
    let text: String

    func makeNSView(context _: Context) -> TipView { TipView() }
    func updateNSView(_ view: TipView, context _: Context) { view.tip = text }

    final class TipView: NSView {
        var tip = "" { didSet { apply() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            // The field comes into the window after the list does.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                Self.field(in: window?.contentView?.superview)?.toolTip = tip
            }
        }

        private static func field(in view: NSView?) -> NSSearchField? {
            guard let view else { return nil }
            return view as? NSSearchField ?? view.subviews.lazy.compactMap(field).first
        }
    }
}

private extension View {
    /// A chosen row stands on the colour of the app. The system would take the accent colour of macOS.
    func chosenRow(_ isChosen: Bool) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(PlainSelection())
            .environment(\.backgroundProminence, .standard)
            .listRowBackground(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).fill(isChosen ? Ink.fill : .clear).padding(.horizontal, 10))
    }
}

/// Has the list around it draw no selection of its own.
private struct PlainSelection: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context _: Context) { (view as? Finder)?.quiet() }

    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            quiet()
        }

        func quiet() {
            var view = superview
            while let next = view, !(next is NSTableView) { view = next.superview }
            if let table = view as? NSTableView, table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
        }
    }
}

/// Starts a recording. While one runs, it says so and since when, leads to its page, and ends it from the small square at its end.
struct RecordButton: View {
    let model: AppModel

    var body: some View {
        let stop = tr("Stop recording (\(model.settings.shortcut.label))")
        if model.isRecording {
            HStack(spacing: Space.xs) {
                Button { model.selection = model.recordingID } label: {
                    HStack(spacing: Space.s) {
                        RecordDot(size: 9).accessibilityHidden(true)
                        Text(tr("Recording")).lineLimit(1)
                        Spacer(minLength: 0)
                        LiveClock(live: model.live).foregroundStyle(Ink.quiet)
                    }
                    .frame(maxHeight: .infinity).contentShape(.rect)
                }
                .buttonStyle(.plain).help(tr("Follow live"))
                Button { model.stopRecording() } label: {
                    Image(systemName: "stop.fill").font(.small).foregroundStyle(Ink.record)
                        .frame(width: 24, height: 24).background(.primary.opacity(0.07), in: .circle).contentShape(.circle)
                }
                .buttonStyle(.plain).help(stop).accessibilityLabel(tr("Stop recording"))
            }
            .font(.strong)
            .padding(.leading, Space.m).padding(.trailing, Space.xs).frame(height: 32)
            .glassToPress(in: .capsule)
        } else {
            Button { model.startRecording() } label: {
                HStack(spacing: Space.s) {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 14, height: 14).accessibilityHidden(true)
                    Text(tr("Record meeting")).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: model.settings.shortcut.label).font(.small.weight(.medium)).opacity(0.85).accessibilityHidden(true)
                }
            }
            .buttonStyle(PillButton(role: .record, wide: true, height: 34))
            .help(tr("Shortcut from anywhere: \(model.settings.shortcut.label)"))
        }
    }
}

/// The meeting's own sound as its face, its name, then time, length and who was there. What is going on with the meeting stands in place of the
/// names. A chosen row is white on colour, so nothing in it has a colour of its own.
struct MeetingRow: View {
    let model: AppModel
    let meeting: Meeting
    var hit: SpokenIndex.Line?
    var isChosen = false

    private var quiet: Color { isChosen ? .white.opacity(0.85) : Ink.quiet }

    var body: some View {
        let isRecording = meeting.id == model.recordingID, job = model.jobs[meeting.id]
        let state = MeetingStatus.brief(meeting, isRecording: isRecording, stage: job?.stage, fraction: job?.fraction)
        HStack(alignment: .top, spacing: Space.s) {
            Group { if isRecording { RecordDot(size: 11) } else { VoicePrint(peaks: model.peaks(meeting.id), size: 22) } }
                .frame(width: 30, height: 30)
                .background(isChosen ? AnyShapeStyle(Color(nsColor: .textBackgroundColor)) : AnyShapeStyle(.primary.opacity(0.045)), in: .rect(cornerRadius: 8))
                .padding(.top, 1).accessibilityHidden(true)
            words(isRecording, job, state)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .help(meeting.title)
    }

    private func words(_ isRecording: Bool, _ job: AppModel.Job?, _ state: (text: String, tone: MeetingStatus.Tone)?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(meeting.title).font(.reading.weight(.semibold)).foregroundStyle(isChosen ? .white : .primary).lineLimit(2)
            HStack(spacing: 4) {
                Text(facts(meeting, hasMore: state != nil, isRecording)).monospacedDigit().layoutPriority(1)
                if let state {
                    if state.tone == .problem { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(isChosen ? quiet : Ink.warning).accessibilityHidden(true) }
                    if job?.isThinking == true, !isChosen {
                        ThinkingMark(size: 10)
                        ThinkingText(text: state.text)
                    } else {
                        Text(state.text).foregroundStyle(state.tone == .problem && !isChosen ? Ink.warning : quiet)
                        if state.tone == .working { ProgressView(value: job?.fraction).progressViewStyle(.circular).controlSize(.mini).accessibilityHidden(true) }
                    }
                }
            }
            .font(.small).foregroundStyle(quiet).lineLimit(1)
            if let before = model.meeting(meeting.continues) {
                Text(tr("Continues “\(before.title)”")).font(.small).foregroundStyle(quiet).lineLimit(1)
            }
            if let hit { Text(Self.quote(hit, isChosen ? .white : .primary)).font(.small).foregroundStyle(quiet).lineLimit(2).padding(.top, 2) }
        }
    }

    private func facts(_ meeting: Meeting, hasMore: Bool, _ isRecording: Bool) -> String {
        let told = [meeting.startedAt.time] + (isRecording ? [] : [length(inWords: meeting.duration)]) + (hasMore ? [] : meeting.namedOthers)
        return told.joined(separator: ", ") + (hasMore ? "," : "")
    }

    /// Who said it and when, then the line with the words of the search set off by weight, not by colour alone.
    private static func quote(_ hit: SpokenIndex.Line, _ color: Color) -> AttributedString {
        var out = AttributedString("\(hit.speaker) \(clock(hit.time))  ")
        var text = AttributedString(hit.text)
        let from = text.index(text.startIndex, offsetByCharacters: hit.match.lowerBound)
        let to = text.index(text.startIndex, offsetByCharacters: hit.match.upperBound)
        text[from..<to].font = .subheadline.bold()
        text[from..<to].foregroundColor = color
        out.append(text)
        return out
    }
}

struct EmptyLibrary: View {
    let model: AppModel

    var body: some View {
        ContentUnavailableView {
            Label(tr("No meetings yet"), systemImage: "waveform")
        } description: {
            Text(tr("Join a call and a small card offers to record it. For a meeting in a room, press Record."))
        } actions: {
            VStack(spacing: Space.m) {
                Button(tr("Record meeting"), systemImage: "record.circle.fill") { model.startRecording() }.buttonStyle(PillButton(role: .record))
                HStack(spacing: Space.l) {
                    Button(tr("Import audio or video…")) { model.chooseImport() }.buttonStyle(TextButton())
                    if !model.setup.isComplete, !model.setup.isRunning {
                        Button(tr("Finish setting up…")) { model.showsSetup = true }.buttonStyle(TextButton())
                    }
                }
                .foregroundStyle(Ink.quiet)
                if model.setup.isRunning { SetupReminder(model: model).padding(.top, Space.s) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .firstPage()
    }
}

/// Searches names, notes and transcripts away from the main thread. What was read of a meeting is kept until its files change.
actor SpokenIndex {
    /// Where the words were said in a meeting.
    struct Line: Equatable, Sendable {
        var speaker: String, time: Double, text: String, match: Range<Int>
    }

    struct Result: Equatable, Sendable {
        var meetings: Set<String> = []
        var lines: [String: Line] = [:]
    }

    private var cache: [String: (changed: Date, words: Query.Index, transcript: Transcript)] = [:]

    func search(_ text: String, in meetings: [Meeting], of library: Library) -> Result {
        let query = Query(text)
        var result = Result()
        guard !query.isEmpty else { return result }
        for meeting in meetings {
            if Task.isCancelled { return Result() }
            let spoken = spoken(meeting, library)
            if let spoken, query.matches(spoken.words), let line = spoken.transcript.line(for: text) {
                result.meetings.insert(meeting.id)
                result.lines[meeting.id] = Line(speaker: meeting.name(of: line.turn.speaker), time: line.turn.t0, text: line.text, match: line.match)
            } else if query.matches(meeting.title + " " + meeting.notes) || spoken.map({ query.matches($0.words) }) == true {
                result.meetings.insert(meeting.id)
            }
        }
        return result
    }

    /// The transcript in use, with its words ready to be asked.
    private func spoken(_ meeting: Meeting, _ library: Library) -> (words: Query.Index, transcript: Transcript)? {
        let folder = library.folder(meeting.id).appending(path: "transcripts")
        guard let changed = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        if let hit = cache[meeting.id], hit.changed == changed, hit.transcript.id == meeting.transcriptID ?? hit.transcript.id { return (hit.words, hit.transcript) }
        let all = library.transcripts(meeting.id)
        guard let transcript = all.first(where: { $0.id == meeting.transcriptID }) ?? all.first else { return nil }
        let words = Query.Index(transcript.turns.flatMap(\.words))
        cache[meeting.id] = (changed, words, transcript)
        return (words, transcript)
    }
}
