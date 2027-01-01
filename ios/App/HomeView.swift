import QuorumCore
import SwiftUI

/// All meetings, and the button that starts the next one.
struct HomeView: View {
    @Environment(PhoneModel.self) private var model
    @State private var path: [String]
    @State private var search = ""
    @State private var searches = false
    /// The meetings with the words of the search; nil until they are known.
    @State private var found: Set<String>?
    @State private var spoken = SpokenWords()
    @State private var showsSettings = false
    @State private var goner: Meeting?

    init(open: String? = nil) { _path = State(initialValue: open.map { [$0] } ?? []) }

    var body: some View {
        @Bindable var model = model
        let days = days
        NavigationStack(path: $path) {
            List {
                if search.isEmpty {
                    SetupCards { showsSettings = true }
                    StillOpen { path.append($0) }
                }
                ForEach(days, id: \.date) { day in
                    Section(Self.name(day.date)) {
                        ForEach(day.meetings) { meeting in
                            NavigationLink(value: meeting.id) { MeetingRow(meeting: meeting) }
                                .swipeActions { Button(tr("Delete"), systemImage: "trash") { goner = meeting }.tint(Ink.recordFill) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if !search.isEmpty {
                    if days.isEmpty { ContentUnavailableView.search(text: search) }
                } else if model.meetings.isEmpty { Welcome() }
            }
            .navigationTitle("Quorum")
            .navigationDestination(for: String.self) { MeetingView(id: $0) }
            .searchable(text: $search, isPresented: $searches, prompt: tr("Search names and what was said"))
            .task(id: Asked(text: search, isOpen: searches, meetings: model.meetings)) {
                guard searches || !search.isEmpty else { return found = nil }
                // Not at every letter of a word being typed.
                if found != nil { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled else { return }
                // Already when the field opens, so that the transcripts are read before the first word is typed.
                let result = await spoken.meetings(with: search, in: model.meetings, of: model.library)
                if !Task.isCancelled { found = search.isEmpty ? nil : result }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(tr("Settings"), systemImage: "gearshape") { showsSettings = true } } }
            // A bar, unlike an inset, fades the rows that pass under it.
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .safeAreaBar(edge: .bottom) { RecordButton().padding(.horizontal, 20).padding(.bottom, 8) }
        }
        .onChange(of: model.opens, initial: true) {
            guard let meeting = model.opens else { return }
            (path, showsSettings, model.opens) = ([meeting], false, nil)
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .fullScreenCover(isPresented: $model.showsRecording) { RecordingView() }
        .confirmationDialog(tr("Delete this meeting?"), isPresented: .init(get: { goner != nil }, set: { if !$0 { goner = nil } }), titleVisibility: .visible, presenting: goner) { meeting in
            Button(tr("Delete"), role: .destructive) { model.delete(meeting.id) }
        } message: { Text(tr("The sound, the transcript and the minutes of “\($0.title)” are deleted from this phone for good.")) }
        .alert("Quorum", isPresented: .init(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button(tr("OK")) {} } message: { Text(model.alert ?? "") }
    }

    private struct Asked: Equatable { var text: String, isOpen: Bool, meetings: [Meeting] }

    private var days: [(date: Date, meetings: [Meeting])] {
        let found = search.isEmpty ? nil : found
        let shown = model.meetings.filter { $0.id != model.recording?.id && found?.contains($0.id) ?? true }
        return Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.startedAt) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private static func name(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return tr("Today") }
        if Calendar.current.isDateInYesterday(day) { return tr("Yesterday") }
        let text = day.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.wide).day().month(.wide))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// What is still to be done from the last meetings, as on the first page of the Mac app.
private struct StillOpen: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    let open: (String) -> Void
    @State private var tasks = OpenTasks()
    /// A task that was just ticked stays for a moment, so that one sees what happened.
    @State private var ticked: Set<String> = []
    @State private var showsAll = false

    /// The meetings below stay in sight.
    private static let few = 3

    var body: some View {
        Group {
            if !tasks.items.isEmpty {
                Section {
                    ForEach(showsAll ? tasks.items[...] : tasks.items.prefix(Self.few)) { row($0) }
                    if tasks.items.count > Self.few {
                        Button(showsAll ? tr("Show fewer") : tr("Show all \(tasks.items.count)")) { withMotion { showsAll.toggle() } }
                            .font(.subheadline.weight(.medium)).foregroundStyle(Ink.mine)
                    }
                } header: {
                    HStack {
                        Text(tr("Still open"))
                        Spacer()
                        Text("\(tasks.items.count)").monospacedDigit()
                    }
                }
            } else {
                // Something has to be there for the task below to run.
                Color.clear.frame(height: 0).listRowInsets(EdgeInsets()).listRowSeparator(.hidden).accessibilityHidden(true)
            }
        }
        .environment(\.defaultMinListRowHeight, 0)
        .task(id: [model.meetings.map { "\($0.id) \($0.minutesID ?? "") \($0.title)" }.joined(), "\(model.jobs.count)"]) { await tasks.load(model.meetings, from: model.library) }
    }

    private func row(_ item: OpenTasks.Item) -> some View {
        let done = ticked.contains(item.id)
        return HStack(alignment: .top, spacing: 12) {
            Button { finish(item) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(done ? Ink.fill : Ink.mine.opacity(0.7)).frame(minWidth: 32)
                    .padding(.vertical, 10).contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.vertical, -10).accessibilityLabel(tr("Not done")).accessibilityHint(item.action.task).sensoryFeedback(.success, trigger: done)
            Button { open(item.meeting) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.action.task).strikethrough(done).foregroundStyle(done ? AnyShapeStyle(Ink.quiet) : AnyShapeStyle(.primary)).lineLimit(textSize.isAccessibilitySize ? nil : 3)
                    facts(item).font(.subheadline).foregroundStyle(Ink.quiet).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint(tr("Open the meeting"))
        }
        .padding(.vertical, 2).alignmentGuide(.listRowSeparatorLeading) { _ in 44 }
    }

    /// Who, by when and from which meeting; the name in the colour they speak in there.
    private func facts(_ item: OpenTasks.Item) -> Text {
        let rest = [item.action.due, item.title].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        guard let owner = item.action.owner, !owner.isEmpty else { return Text(rest) }
        let color = model.meeting(item.meeting)?.color(of: owner) ?? Ink.quiet
        return Text("\(Text(owner).foregroundStyle(color)) · \(rest)")
    }

    private func finish(_ item: OpenTasks.Item) {
        guard ticked.insert(item.id).inserted else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            withMotion {
                do { try tasks.finish(item, in: model.library) } catch { model.alert = tr("The minutes could not be saved: \(error.localizedDescription)") }
                ticked.remove(item.id)
            }
        }
    }
}

extension Meeting {
    /// An owner has the colour of their voice, or of the first when several voices have their name.
    func color(of owner: String) -> Color? { speakerNames.filter { $0.value == owner }.keys.min().map(Ink.of) }
}

/// Searches names, notes and transcripts away from the main thread. What was read of a meeting is kept until its files change.
private actor SpokenWords {
    private var cache: [String: (changed: Date, transcript: String?, words: Query.Index)] = [:]

    func meetings(with text: String, in meetings: [Meeting], of library: Library) -> Set<String> {
        let query = Query(text)
        var found: Set<String> = []
        for meeting in meetings {
            if Task.isCancelled { break }
            let words = words(of: meeting, library)
            if query.matches(([meeting.title, meeting.notes] + meeting.namedOthers).joined(separator: " ")) || words.map({ query.matches($0) }) == true { found.insert(meeting.id) }
        }
        return found
    }

    private func words(of meeting: Meeting, _ library: Library) -> Query.Index? {
        let folder = library.folder(meeting.id).appending(path: "transcripts")
        guard let changed = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        if let known = cache[meeting.id], known.changed == changed, known.transcript == meeting.transcriptID { return known.words }
        guard let transcript = library.chosenTranscript(meeting) else { return nil }
        let words = Query.Index(transcript.turns.flatMap(\.words))
        cache[meeting.id] = (changed, meeting.transcriptID, words)
        return words
    }
}

private struct MeetingRow: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    let meeting: Meeting

    var body: some View {
        let job = model.jobs[meeting.id], isLarge = textSize.isAccessibilitySize
        HStack(alignment: .top, spacing: 12) {
            // A recording that was cut off gets its length and its peaks together, after it is on the screen.
            SoundFace(file: model.library.peaks(meeting.id, "mic")).id(meeting.duration)
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.body.weight(.semibold)).lineLimit(isLarge ? nil : 2)
                if let job {
                    HStack(spacing: 6) {
                        ThinkingMark(size: 12, isOn: !job.waits)
                        if job.waits { Text(job.stage) } else { ThinkingText(text: job.stage) }
                    }
                    .font(.subheadline).foregroundStyle(Ink.quiet).lineLimit(isLarge ? nil : 1)
                } else {
                    Text(details).font(.subheadline).foregroundStyle(Ink.quiet).lineLimit(isLarge ? nil : 1)
                    if !meeting.problems.isEmpty {
                        // A label of a list would push its words as far in as those of the other rows.
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill").imageScale(.small).accessibilityHidden(true)
                            Text(tr("Needs a look"))
                        }
                        .font(.subheadline).foregroundStyle(Ink.warning)
                    }
                }
            }
        }
        .padding(.vertical, 4).alignmentGuide(.listRowSeparatorLeading) { _ in 44 }
    }

    private var details: String {
        ([meeting.startedAt.time, length(meeting.duration)] + [meeting.namedOthers.joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// "17 min"
func length(_ seconds: Double) -> String { seconds < 60 ? tr("\(Int(seconds)) s") : tr("\(Int((seconds / 60).rounded())) min") }

private struct RecordButton: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        if let recording = model.recording {
            Button { model.showsRecording = true } label: {
                HStack(spacing: 10) {
                    RecordDot()
                    Text(tr("Recording")).fontWeight(.semibold).accessibilityHidden(true)
                    Spacer()
                    Elapsed(meter: recording.meter).fontWeight(.semibold)
                    Image(systemName: "chevron.up").foregroundStyle(Ink.quiet).accessibilityHidden(true)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glass)
        } else {
            Button(action: model.record) {
                Label(tr("Record meeting"), systemImage: "largecircle.fill.circle").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glassProminent).tint(Ink.recordFill)
        }
    }
}

/// What is still missing before a recording becomes minutes, each with the one button that brings it.
private struct SetupCards: View {
    @Environment(PhoneModel.self) private var model
    let openSettings: () -> Void

    var body: some View {
        if !model.hasModels { ModelCard().listRowSeparator(.hidden) }
        if model.writer == nil {
            Card(symbol: "sparkles", title: tr("Choose who writes the minutes"), text: tr("An AI online of yours, such as Gemini, or any address that speaks the API of OpenAI.")) {
                Button(tr("Choose an AI"), action: openSettings).buttonStyle(.bordered)
            }
            .listRowSeparator(.hidden)
        }
        // Under the cards; without them it stands in the middle of the page.
        if model.meetings.isEmpty, !model.isSetUp { NoMeetings().listRowSeparator(.hidden) }
    }
}

private struct Welcome: View {
    @Environment(PhoneModel.self) private var model

    var body: some View { if model.isSetUp { NoMeetings() } }
}

private struct NoMeetings: View {
    var body: some View {
        ContentUnavailableView(tr("No meetings yet"), systemImage: "waveform", description: Text(tr("Put the phone on the table and press the red button.")))
    }
}

extension PhoneModel {
    /// What turns sound into words, and tells speakers apart.
    var wanted: [LocalModel] { ModelJob.all.map(models.wanted) }
    var hasModels: Bool { ModelJob.all.allSatisfy { models.serving($0) != nil || models.status[models.wanted($0).id] == .ready } }
    var isSetUp: Bool { hasModels && writer != nil }
}

/// The speech models: what they cost, how far they are, or why they did not come.
struct ModelCard: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let missing = model.wanted.filter { model.models.status[$0.id] != .ready }, bytes = missing.reduce(0) { $0 + $1.bytes }
        Card(symbol: "waveform", title: tr("Words on this iPhone"), text: failure ?? tr("Two models turn speech into words and tell speakers apart, without the internet. They are fetched once.")) {
            if let fraction {
                HStack {
                    ProgressView(value: fraction)
                    Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.subheadline).monospacedDigit().foregroundStyle(Ink.quiet)
                    Button { missing.forEach(model.models.cancel) } label: { Text(tr("Cancel")).padding(.vertical, 12).contentShape(.rect) }
                        .buttonStyle(.borderless).padding(.vertical, -12)
                }
            } else {
                Button(tr("Download \(bytes.formatted(.byteCount(style: .file).locale(L10n.locale)))")) { missing.forEach { model.models.download($0) } }.buttonStyle(.bordered)
            }
        }
    }

    private var failure: String? {
        model.wanted.lazy.compactMap { if case .failed(let why) = model.models.status[$0.id] { why } else { nil } }.first
    }

    /// Of all of them together; nil while nothing is fetched. One that has come still counts, or the bar would jump back.
    private var fraction: Double? {
        var done = 0.0, all = 0.0, isComing = false
        for one in model.wanted {
            switch model.models.status[one.id] {
            case .downloading(let share): (done, isComing) = (done + share * Double(one.bytes), true)
            case .ready: done += Double(one.bytes)
            default: continue
            }
            all += Double(one.bytes)
        }
        return isComing ? done / all : nil
    }
}

struct Card<Action: View>: View {
    let symbol: String, title: String, text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Ink.mine).frame(minWidth: 28)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Ink.quiet)
                action
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16).background(Ink.hover, in: .rect(cornerRadius: 18))
    }
}
