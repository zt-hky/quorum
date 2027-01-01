import QuorumCore
import SwiftUI
import TipKit

/// All meetings, the newest large and drawn with its own sound.
struct HomeView: View {
    @Environment(PhoneModel.self) private var model
    @Binding var path: [String]
    let openSettings: (SettingsView.Page) -> Void

    var body: some View {
        let meetings = model.meetings.filter { $0.id != model.recording?.id }
        NavigationStack(path: $path) {
            List {
                SetupCards(openSettings: openSettings)
                if let newest = meetings.first {
                    ZStack {
                        // The link of a list would draw its arrow beside the card.
                        NavigationLink(value: newest.id) { EmptyView() }.opacity(0)
                        NewestMeeting(meeting: newest)
                    }
                    .modifier(MeetingDeeds(meeting: newest)).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 8, trailing: 20))
                }
                if meetings.count > 2 { TipView(model.sync.isOn ? AnyTip(PullTip()) : AnyTip(SwipeTip())).listRowSeparator(.hidden) }
                ForEach(Self.days(meetings.dropFirst()), id: \.date) { day in
                    Section(Self.name(day.date)) { ForEach(day.meetings) { MeetingLink(meeting: $0) } }
                }
            }
            .listStyle(.plain)
            .overlay { if model.meetings.isEmpty, model.isSetUp { NoMeetings() } }
            .refreshable {
                PullTip().invalidate(reason: .actionPerformed)
                await model.sync.now()
            }
            .onChange(of: model.sync.lastRun) { PullTip.synced() }
            .navigationTitle(tr("Meetings"))
            .navigationDestination(for: String.self) { MeetingView(id: $0) }
            .toolbar {
                if model.sync.isOn { ToolbarItem(placement: .topBarTrailing) { SyncSign { openSettings(.sync) } } }
                ToolbarItem(placement: .topBarTrailing) { Button(tr("Settings"), systemImage: "gearshape") { openSettings(.all) } }
            }
        }
    }

    private static func days(_ meetings: some Sequence<Meeting>) -> [(date: Date, meetings: [Meeting])] {
        Dictionary(grouping: meetings) { Calendar.current.startOfDay(for: $0.startedAt) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private static func name(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return tr("Today") }
        if Calendar.current.isDateInYesterday(day) { return tr("Yesterday") }
        let text = day.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.wide).day().month(.wide))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

extension Meeting {
    /// An owner has the colour of their voice, or of the first when several voices have their name.
    func color(of owner: String) -> Color? { speakerNames.filter { $0.value == owner }.keys.min().map(Ink.of) }
}

/// Whether the Mac has the same meetings.
private struct SyncSign: View {
    @Environment(PhoneModel.self) private var model
    let open: () -> Void

    var body: some View {
        let sync = model.sync
        Button(action: open) {
            switch sync.state {
            case .working: Image(systemName: "arrow.triangle.2.circlepath.icloud")
            case .problem: Image(systemName: "exclamationmark.icloud").foregroundStyle(Ink.warning)
            default: Image(systemName: sync.waiting > 0 ? "icloud.and.arrow.down" : "checkmark.icloud")
            }
        }
        .accessibilityLabel(tr("Sync with the Mac"))
    }
}

/// What can be done to a meeting without opening it: by a swipe, or a long press.
struct MeetingDeeds: ViewModifier {
    @Environment(PhoneModel.self) private var model
    let meeting: Meeting
    @State private var deletes = false
    @State private var sends = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing) { Button(tr("Delete"), systemImage: "trash") { deletes = true }.tint(Ink.recordFill) }
            .swipeActions(edge: .leading) { if meeting.transcriptID != nil { Button(tr("Send"), systemImage: "paperplane") { sends = true }.tint(Ink.fill) } }
            .contextMenu {
                if meeting.transcriptID != nil { Button(tr("Send…"), systemImage: "paperplane") { sends = true } }
                Button(tr("Delete"), systemImage: "trash", role: .destructive) { deletes = true }
            }
            .sheet(isPresented: $sends) { SendSheet(meeting: meeting) }
            .confirmationDialog(tr("Delete this meeting?"), isPresented: $deletes, titleVisibility: .visible) {
                Button(tr("Delete"), role: .destructive) { withMotion { model.delete(meeting.id) } }
            } message: { Text(model.goodbye(meeting)) }
    }
}

extension PhoneModel {
    /// What deleting a meeting means.
    func goodbye(_ meeting: Meeting) -> String {
        sync.isOn ? tr("“\(meeting.title)” is deleted from this iPhone and from the Mac that syncs with it.")
            : tr("The sound, the transcript and the minutes of “\(meeting.title)” are deleted from this phone for good.")
    }
}

/// A meeting of a list.
struct MeetingLink: View {
    let meeting: Meeting

    var body: some View {
        NavigationLink(value: meeting.id) { MeetingRow(meeting: meeting) }.modifier(MeetingDeeds(meeting: meeting))
            .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
    }
}

/// The newest meeting: who spoke when, and what it was about.
private struct NewestMeeting: View {
    @Environment(PhoneModel.self) private var model
    @Environment(OpenTasks.self) private var tasks
    @Environment(\.dynamicTypeSize) private var textSize
    let meeting: Meeting
    @State private var peaks: [UInt8] = []
    @State private var times: SpokenTimes?

    var body: some View {
        let open = tasks.items.count { $0.meeting == meeting.id }, people = meeting.namedOthers
        VStack(alignment: .leading, spacing: 12) {
            SpokenWave(mic: peaks, system: [], isRoom: true, voices: times, duration: meeting.duration).equatable().frame(height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(meeting.title).font(.title2.bold()).lineLimit(textSize.isAccessibilitySize ? nil : 3)
                Text(tr("\(meeting.startedAt.dayAndTime), \(length(meeting.duration))")).font(.subheadline).foregroundStyle(Ink.quiet)
            }
            if model.jobs[meeting.id] != nil || !meeting.problems.isEmpty { MeetingState(meeting: meeting) } else if let summary = tasks.summaries[meeting.id], !summary.isEmpty {
                Text(summary).foregroundStyle(.primary).lineSpacing(2).lineLimit(textSize.isAccessibilitySize ? nil : 3)
            }
            if open > 0 || !people.isEmpty {
                HStack(spacing: 8) {
                    People(meeting: meeting)
                    Spacer(minLength: 0)
                    if open > 0 { Tag(text: tr("\(open) to do"), symbol: "checklist", color: Ink.mine) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18).background(Ink.mine.opacity(0.07), in: .rect(cornerRadius: 26)).contentShape(.rect(cornerRadius: 26))
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .task(id: [meeting.id, meeting.transcriptID ?? "", "\(meeting.duration)"]) {
            let file = model.library.peaks(meeting.id, "mic"), library = model.library, meeting = meeting
            let read = await Task.detached { ((try? Data(contentsOf: file)).map(Array.init) ?? [], library.chosenTranscript(meeting).map { SpokenTimes($0.turns) }) }.value
            if !Task.isCancelled { (peaks, times) = read }
        }
    }
}

/// Those with a name, as circles in the colours of their voices.
private struct People: View {
    let meeting: Meeting

    var body: some View {
        let named = meeting.speakerNames.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
        HStack(spacing: -6) {
            ForEach(named.prefix(5), id: \.key) { speaker, name in
                Avatar(name: name, color: Ink.of(speaker)).background(.background, in: .circle).overlay { Circle().strokeBorder(.background, lineWidth: 1.5) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityElement().accessibilityLabel(named.map(\.value).joined(separator: ", "))
    }
}

private struct MeetingRow: View {
    @Environment(PhoneModel.self) private var model
    @Environment(OpenTasks.self) private var tasks
    @Environment(\.dynamicTypeSize) private var textSize
    let meeting: Meeting

    var body: some View {
        let isLarge = textSize.isAccessibilitySize, open = tasks.items.count { $0.meeting == meeting.id }
        HStack(alignment: .top, spacing: 14) {
            // A recording that was cut off gets its length and its peaks together, after it is on the screen.
            SoundFace(file: model.library.peaks(meeting.id, "mic")).id(meeting.duration).frame(width: 48, height: 48).background(Ink.hover, in: .rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.body.weight(.semibold)).lineLimit(isLarge ? nil : 2)
                if model.jobs[meeting.id] != nil || !meeting.problems.isEmpty { MeetingState(meeting: meeting) } else if let summary = tasks.summaries[meeting.id], !summary.isEmpty {
                    Text(summary).font(.subheadline).foregroundStyle(Ink.quiet).lineLimit(isLarge ? nil : 2)
                }
                HStack(spacing: 10) {
                    Text(tr("\(meeting.startedAt.time), \(length(meeting.duration))"))
                    if open > 0 { Label("\(open)", systemImage: "checklist").labelStyle(Counted()).foregroundStyle(Ink.mine).accessibilityLabel(tr("\(open) to do")) }
                }
                .font(.footnote).foregroundStyle(Ink.quiet).monospacedDigit()
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 62 }
    }

    private struct Counted: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 3) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }
}

/// What is being done with a meeting, or that something went wrong.
private struct MeetingState: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    let meeting: Meeting

    var body: some View {
        if let job = model.jobs[meeting.id] {
            HStack(spacing: 6) {
                ThinkingMark(size: 12, isOn: !job.waits)
                if job.waits { Text(job.stage) } else { ThinkingText(text: job.stage) }
            }
            .font(.subheadline).foregroundStyle(Ink.quiet).lineLimit(textSize.isAccessibilitySize ? nil : 1)
        } else {
            // A label of a list would push its words as far in as those of the other rows.
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").imageScale(.small).accessibilityHidden(true)
                Text(tr("Needs a look"))
            }
            .font(.subheadline).foregroundStyle(Ink.warning)
        }
    }
}

extension Date {
    /// "Today 11:05", "Fri, 8 Jan, 11:05"
    var dayAndTime: String {
        if Calendar.current.isDateInToday(self) { return tr("Today at \(time)") }
        if Calendar.current.isDateInYesterday(self) { return tr("Yesterday at \(time)") }
        return formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
}

/// "17 min"
func length(_ seconds: Double) -> String { seconds < 60 ? tr("\(Int(seconds)) s") : tr("\(Int((seconds / 60).rounded())) min") }

/// What is still missing before a recording becomes minutes, each with the one button that brings it.
private struct SetupCards: View {
    @Environment(PhoneModel.self) private var model
    let openSettings: (SettingsView.Page) -> Void

    var body: some View {
        if !model.hasModels { ModelCard().listRowSeparator(.hidden) }
        if model.writer == nil {
            let hasApple = AppleWriter.problem(language: model.settings.minutesLanguage) == nil
            Card(symbol: "sparkles", title: tr("Choose who writes the minutes"), text: hasApple ? tr("Apple Intelligence writes on this iPhone, free and without the internet. An AI online writes better.")
                : tr("An AI online of yours, such as Gemini, or any address that speaks the API of OpenAI.")) {
                HStack {
                    if hasApple { Button(tr("Use Apple Intelligence")) { withMotion { model.useApple(true) } }.buttonStyle(.borderedProminent).tint(Ink.fill) }
                    Button(tr("Choose an AI")) { openSettings(.writers) }.buttonStyle(.bordered)
                }
            }
            .listRowSeparator(.hidden)
        }
        // Under the cards; without them it stands in the middle of the page.
        if model.meetings.isEmpty, !model.isSetUp { NoMeetings().listRowSeparator(.hidden) }
    }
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
