import QuorumCore
import SwiftUI

/// All meetings, and the button that starts the next one.
struct HomeView: View {
    @Environment(PhoneModel.self) private var model
    @State private var path: [String]
    @State private var search = ""
    @State private var showsSettings = false
    @State private var goner: Meeting?

    init(open: String? = nil) { _path = State(initialValue: open.map { [$0] } ?? []) }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            List {
                if search.isEmpty { SetupCards { showsSettings = true } }
                ForEach(days, id: \.day) { day in
                    Section(day.day) {
                        ForEach(day.meetings) { meeting in
                            NavigationLink(value: meeting.id) { MeetingRow(meeting: meeting) }
                                .swipeActions { Button(tr("Delete"), systemImage: "trash") { goner = meeting }.tint(Ink.recordFill) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if model.meetings.isEmpty {
                    ContentUnavailableView(tr("No meetings yet"), systemImage: "waveform", description: Text(tr("Put the phone on the table and press the red button.")))
                } else if days.isEmpty { ContentUnavailableView.search(text: search) }
            }
            .navigationTitle("Quorum")
            .navigationDestination(for: String.self) { MeetingView(id: $0) }
            .searchable(text: $search, prompt: tr("Search names and what was said"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(tr("Settings"), systemImage: "gearshape") { showsSettings = true } } }
            .safeAreaInset(edge: .bottom) { RecordButton().padding(.horizontal, 20).padding(.bottom, 8) }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .fullScreenCover(isPresented: $model.showsRecording) { RecordingView() }
        .confirmationDialog(tr("Delete this meeting?"), isPresented: .init(get: { goner != nil }, set: { if !$0 { goner = nil } }), titleVisibility: .visible, presenting: goner) { meeting in
            Button(tr("Delete"), role: .destructive) { model.delete(meeting.id) }
        } message: { Text(tr("The sound, the transcript and the minutes of “\($0.title)” are deleted from this phone for good.")) }
        .alert("Quorum", isPresented: .init(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button(tr("OK")) {} } message: { Text(model.alert ?? "") }
    }

    private var days: [(day: String, meetings: [Meeting])] {
        let query = Query(search), library = model.library
        let shown = model.meetings.filter { m in
            m.id != model.recording?.id && (query.isEmpty || query.matches(m.title) || library.chosenTranscript(m)?.turns.contains { query.matches($0.text) } ?? false)
        }
        return Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.startedAt) }.sorted { $0.key > $1.key }.map { (Self.name($0.key), $0.value) }
    }

    private static func name(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return tr("Today") }
        if Calendar.current.isDateInYesterday(day) { return tr("Yesterday") }
        let text = day.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.wide).day().month(.wide))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

private struct MeetingRow: View {
    @Environment(PhoneModel.self) private var model
    let meeting: Meeting

    var body: some View {
        let job = model.jobs[meeting.id]
        HStack(alignment: .top, spacing: 12) {
            SoundFace(file: model.library.peaks(meeting.id, "mic"))
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.body.weight(.semibold)).lineLimit(2)
                if let job {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(job.stage).lineLimit(1)
                    }
                    .font(.subheadline).foregroundStyle(Ink.mine)
                } else {
                    Text(details).font(.subheadline).foregroundStyle(Ink.quiet).lineLimit(1)
                    if !meeting.problems.isEmpty { Label(tr("Needs a look"), systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning) }
                }
            }
        }
        .padding(.vertical, 4)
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
                    Text(tr("Recording")).fontWeight(.semibold)
                    Spacer()
                    Text(clock(recording.meter.elapsed)).monospacedDigit().fontWeight(.semibold)
                    Image(systemName: "chevron.up").foregroundStyle(Ink.quiet)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glass)
        } else {
            Button(action: model.record) {
                Label(tr("Record meeting"), systemImage: "record.circle").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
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
    }
}

extension PhoneModel {
    /// What turns sound into words, and tells speakers apart.
    var wanted: [LocalModel] { ModelJob.all.map(models.wanted) }
    var hasModels: Bool { ModelJob.all.allSatisfy { models.serving($0) != nil || models.status[models.wanted($0).id] == .ready } }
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
                    Button(tr("Cancel")) { missing.forEach(model.models.cancel) }.buttonStyle(.borderless)
                }
            } else {
                Button(tr("Download \(bytes.formatted(.byteCount(style: .file).locale(L10n.locale)))")) { missing.forEach { model.models.download($0) } }.buttonStyle(.bordered)
            }
        }
    }

    private var failure: String? {
        model.wanted.lazy.compactMap { if case .failed(let why) = model.models.status[$0.id] { why } else { nil } }.first
    }

    /// Of both together; nil while nothing is fetched.
    private var fraction: Double? {
        let parts = model.wanted.map { one -> (share: Double?, bytes: Double) in
            switch model.models.status[one.id] {
            case .downloading(let done): (done, Double(one.bytes))
            default: (nil, Double(one.bytes))
            }
        }
        guard parts.contains(where: { $0.share != nil }) else { return nil }
        let coming = parts.filter { $0.share != nil }
        return coming.reduce(0) { $0 + $1.share! * $1.bytes } / coming.reduce(0) { $0 + $1.bytes }
    }
}

struct Card<Action: View>: View {
    let symbol: String, title: String, text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Ink.mine).frame(width: 28)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Ink.quiet)
                action
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16).background(Ink.mine.opacity(0.07), in: .rect(cornerRadius: 18))
    }
}
