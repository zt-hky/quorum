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
        let groups = groups
        List(selection: Binding(get: { model.picked.isEmpty ? [Self.home] : model.picked }, set: { model.pick($0.count > 1 ? $0.subtracting([Self.home]) : $0) })) {
            if found == nil { Label(tr("Home"), systemImage: "house").font(.strong).padding(.vertical, 3).tag(Self.home) }
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.meetings) { meeting in
                        MeetingRow(model: model, meeting: meeting, hit: found?.lines[meeting.id]).tag(meeting.id)
                    }
                }
            }
        }
        // The marked rows when the one clicked is among them, else that one alone.
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.contains(Self.home) {} else if ids.count > 1 {
                MergePickedButton(model: model, ids: ids)
                Button(tr("Show in Finder"), systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting(ids.map(model.library.folder)) }
            } else if let meeting = model.meeting(ids.first) {
                AddToMeetingItems(model: model, meeting: meeting)
                Divider()
                Button(tr("Show in Finder"), systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([model.library.folder(meeting.id)]) }
                Button(tr("Delete meeting"), systemImage: "trash", role: .destructive) { deleting = meeting }.disabled(meeting.id == model.recordingID)
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: tr("Search names and what was said"))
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
        .bottomBar { RecordButton(model: model).padding(Space.m) }
    }

    /// The row above the meetings; no meeting has this ID.
    private static let home = "home"

    private struct DayGroup: Identifiable {
        var day: Date, title: String, meetings: [Meeting]
        var id: Date { day }
    }

    /// With an empty search this is only a walk over the list: no text is compared and each day is named once.
    private var groups: [DayGroup] {
        let shown = found.map { result in model.meetings.filter { result.meetings.contains($0.id) } } ?? model.meetings
        var out: [DayGroup] = []
        for m in shown {
            let day = Calendar.current.startOfDay(for: m.startedAt)
            if out.last?.day == day { out[out.count - 1].meetings.append(m) } else { out.append(DayGroup(day: day, title: Self.name(of: day), meetings: [m])) }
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

struct RecordButton: View {
    let model: AppModel

    var body: some View {
        Button { model.toggleRecording() } label: {
            HStack(spacing: Space.s) {
                if model.isRecording {
                    Image(systemName: "stop.fill")
                    Text(tr("Stop recording"))
                    Spacer(minLength: 0)
                    LiveClock(live: model.live)
                } else {
                    Image(systemName: "record.circle.fill")
                    Text(tr("Record meeting"))
                    Spacer(minLength: 0)
                    Text(verbatim: model.settings.shortcut.label).font(.small.weight(.medium)).accessibilityHidden(true)
                }
            }
            .font(.strong).padding(.horizontal, 6).frame(height: 26)
        }
        .prominentButton().buttonBorderShape(.capsule).controlSize(.large).tint(Ink.recordFill)
        .help(tr("Shortcut from anywhere: \(model.settings.shortcut.label)"))
    }
}

/// Name, then time · length · who was there. What is going on with the meeting stands in place of the names.
struct MeetingRow: View {
    let model: AppModel
    let meeting: Meeting
    var hit: SpokenIndex.Line?
    /// Selected rows are drawn on a strong colour, where the app's own would not be readable.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let isRecording = meeting.id == model.recordingID, job = model.jobs[meeting.id]
        let state = MeetingStatus.brief(meeting, isRecording: isRecording, stage: job?.stage, fraction: job?.fraction)
        HStack(alignment: .top, spacing: 10) {
            if isRecording {
                RecordDot(size: 14).frame(width: 36, height: 36).background(Ink.record.opacity(0.14), in: .rect(cornerRadius: 10))
            } else {
                VoicePrint(peaks: model.peaks(meeting.id))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title).font(.strong).lineLimit(2)
                HStack(spacing: 4) {
                    Text(facts(isRecording)).monospacedDigit().layoutPriority(1)
                    if let state {
                        Text("·")
                        if state.tone == .problem {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.warning))
                                .accessibilityHidden(true)
                        }
                        Text(state.text).foregroundStyle(state.tone == .problem && prominence != .increased ? AnyShapeStyle(Ink.warning) : AnyShapeStyle(.secondary))
                        if state.tone == .working { ProgressView(value: job?.fraction).progressViewStyle(.circular).controlSize(.mini).accessibilityHidden(true) }
                    } else if !meeting.namedOthers.isEmpty {
                        Text("·")
                        Text(meeting.namedOthers.joined(separator: ", "))
                    }
                }
                .font(.small).foregroundStyle(.secondary).lineLimit(1)
                if let before = model.meeting(meeting.continues) {
                    Text(tr("Continues “\(before.title)”")).font(.small).foregroundStyle(.secondary).lineLimit(1)
                }
                if let hit { Text(Self.quote(hit)).font(.small).foregroundStyle(.secondary).lineLimit(2).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .help(meeting.title)
    }

    private func facts(_ isRecording: Bool) -> String {
        isRecording ? meeting.startedAt.time : "\(meeting.startedAt.time) · \(length(inWords: meeting.duration))"
    }

    /// Who said it and when, then the line with the words of the search set off by weight, not by colour alone.
    private static func quote(_ hit: SpokenIndex.Line) -> AttributedString {
        var out = AttributedString("\(hit.speaker) \(clock(hit.time))  ")
        var text = AttributedString(hit.text)
        let from = text.index(text.startIndex, offsetByCharacters: hit.match.lowerBound)
        let to = text.index(text.startIndex, offsetByCharacters: hit.match.upperBound)
        text[from..<to].font = .subheadline.bold()
        text[from..<to].foregroundColor = .primary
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
                Button { model.startRecording() } label: { Label(tr("Record meeting"), systemImage: "record.circle.fill").padding(.horizontal, Space.s) }
                    .buttonStyle(.borderedProminent).tint(Ink.recordFill).controlSize(.large)
                Button(tr("Import audio or video…")) { model.chooseImport() }.buttonStyle(.link)
                SetupReminder(model: model).padding(.top, Space.s)
            }
        }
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
