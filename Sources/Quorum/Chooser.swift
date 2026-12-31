import QuorumCore
import SwiftUI

/// The beginning of a page nothing was written for yet: in a line what will be used, and one button. Whoever wants another engine
/// or several at once finds them behind "Change…".
struct StartBlock: View {
    let model: AppModel
    let meeting: Meeting
    /// Only the minutes are missing.
    var hasTranscript = false
    /// The page of the transcript asks for that alone.
    var transcriptOnly = false
    let choose: () -> Void
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let engines = hasTranscript ? [] : model.readyEngines
        let writers = transcriptOnly ? [] : model.readyWriters
        VStack(alignment: .leading, spacing: Space.m) {
            if !hasTranscript, engines.isEmpty {
                // Nothing can be done before speech can be turned into text. While the model comes, its progress says so.
                if !model.setup.isRunning { Text(tr("Quorum turns speech into text with a model on this Mac. It is downloaded once.")).foregroundStyle(Ink.quiet) }
                let layout = model.setup.isRunning ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.m))
                layout {
                    SetupReminder(model: model).buttonStyle(.borderedProminent)
                    Button(tr("Other ways…"), action: openSettingsPage).buttonStyle(TextButton())
                }
            } else if !transcriptOnly, writers.isEmpty {
                Text(tr("No AI is set up to write minutes yet.")).foregroundStyle(Ink.quiet)
                HStack(spacing: Space.m) {
                    Button(action: openSettingsPage) { Text(tr("Set up the AI for minutes…")).padding(.horizontal, Space.s) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    if !hasTranscript { Button(tr("Only transcribe")) { model.process(meeting.id, engines: engines, writers: []) }.buttonStyle(TextButton()) }
                }
            } else {
                let online = engines.filter(model.leaves(engine:)).map(model.engineName) + writers.filter { !$0.isLocal }.map(\.name)
                Text(Self.with(engines.map(model.engineName) + writers.map(\.writerName), onMac: online.isEmpty)).foregroundStyle(Ink.quiet)
                if !online.isEmpty {
                    Label(tr("This meeting is sent to \(online.formatted(.list(type: .and).locale(L10n.locale)))."), systemImage: "icloud.and.arrow.up")
                        .font(.detail).foregroundStyle(Ink.warning)
                }
                HStack(spacing: Space.m) {
                    Button { model.process(meeting.id, engines: engines, writers: writers.map(\.id)) } label: {
                        Label(transcriptOnly ? tr("Transcribe") : tr("Write minutes"), systemImage: transcriptOnly ? "waveform" : "sparkles").padding(.horizontal, Space.xs)
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    Button(tr("Change…"), action: choose).buttonStyle(TextButton())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func with(_ names: [String], onMac: Bool) -> String {
        let list = names.formatted(.list(type: .and).locale(L10n.locale))
        return onMac ? tr("With \(list) on this Mac") : tr("With \(list)")
    }

    private func openSettingsPage() {
        model.settingsPage = .minutes
        openSettings()
    }
}

/// Which engines and writers to run now. Everything that leaves this Mac says so.
struct ChooserSheet: View {
    let model: AppModel
    let meeting: Meeting
    let transcripts: [Transcript]
    let runs: [MinutesRun]
    @State private var engines: Set<String> = []
    @State private var writers: Set<String> = []
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let local = model.models.offered.filter { $0.role == .transcribe }
        let ready = model.settings.providers.filter(model.isReady(writer:))
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if !transcripts.isEmpty || !runs.isEmpty { Text(tr("Run again")).font(.section).accessibilityAddTraits(.isHeader) }
                    group(tr("Transcribe"), tr("Choose two or more to compare them.")) {
                        ForEach(local) { m in
                            card(m.id, m.name, $engines, leaves: false, ready: model.models.isReady(m.id), done: transcripts.first { $0.id == m.id }?.isEdited, local: m)
                        }
                        ForEach(model.settings.cloud.filter { model.isReady(engine: $0.id) }) { c in
                            card(c.id, c.name, $engines, leaves: !c.isLocal, ready: true, done: transcripts.first { $0.id == c.id }?.isEdited)
                        }
                    }
                    group(tr("Write minutes"), transcripts.isEmpty ? tr("Leave empty if you only need the transcript.") : tr("Uses the transcript in use when none is chosen above.")) {
                        ForEach(ready) { p in
                            card(p.id, p.writerName, $writers, leaves: !p.isLocal, ready: true, done: runs.first { $0.id == p.id }?.isEdited)
                        }
                        if ready.isEmpty { Button(tr("Set up the AI for minutes…"), action: openSettingsPage) }
                    }
                }
                .padding(Space.xl)
            }
            Divider()
            HStack(spacing: Space.s) {
                Button(tr("Add online AI…"), action: openSettingsPage).buttonStyle(TextButton()).help(tr("Gemini, OpenAI, Groq… need an API key"))
                Spacer()
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Run"), action: start)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(engines.isEmpty && (writers.isEmpty || transcripts.isEmpty))
            }
            .font(.detail).padding(.horizontal, Space.xl).padding(.vertical, Space.m)
        }
        .frame(width: 480, height: 460)
        .onAppear {
            let done = Set(transcripts.map(\.id))
            engines = Set(model.settings.engines.filter { model.isReady(engine: $0) && !done.contains($0) })
            writers = Set(model.readyWriters.map(\.id))
        }
    }

    private func openSettingsPage() {
        model.settingsPage = .minutes
        openSettings()
    }

    private func start() {
        let order = LocalModel.all.map(\.id) + model.settings.cloud.map(\.id)
        model.process(meeting.id, engines: order.filter(engines.contains), writers: Array(writers))
        dismiss()
    }

    private func group(_ title: String, _ text: String, @ViewBuilder _ cards: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).font(.strong).accessibilityAddTraits(.isHeader)
            Text(text).font(.small).foregroundStyle(Ink.quiet).padding(.bottom, Space.xs)
            cards()
        }
    }

    /// `done` is nil when this AI has not run yet, else whether the user edited its result.
    @ViewBuilder
    private func card(_ id: String, _ name: String, _ set: Binding<Set<String>>, leaves: Bool, ready: Bool, done: Bool?, local: LocalModel? = nil) -> some View {
        let on = set.wrappedValue.contains(id)
        if ready {
            Button {
                withMotion { if on { set.wrappedValue.remove(id) } else { set.wrappedValue.insert(id) } }
            } label: {
                face(id, name, on: on, leaves: leaves, done: done) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.section).foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(name), \(leaves ? tr("Leaves this Mac") : tr("Runs on this Mac"))")
            .accessibilityAddTraits(on ? .isSelected : [])
        } else if let local {
            // Not a button yet: the download inside it is.
            face(id, name, on: false, leaves: leaves, done: done) { ModelButton(store: model.models, model: local).controlSize(.small) }
        }
    }

    private func face(_ id: String, _ name: String, on: Bool, leaves: Bool, done: Bool?, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: Space.s) {
            AITile(id: id, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.detail.weight(.semibold)).lineLimit(1)
                Group {
                    if done == true { Text(tr("Runs again, your edited version is kept")).foregroundStyle(.secondary) }
                    else if done == false { Text(tr("Done before, runs again")).foregroundStyle(Ink.quiet) }
                    else if leaves { Label(tr("Leaves this Mac"), systemImage: "icloud.and.arrow.up").foregroundStyle(Ink.warning) }
                    else { Text(tr("Runs on this Mac")).foregroundStyle(Ink.quiet) }
                }.font(.small).labelGap(4).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .background(on ? Ink.chosen : .primary.opacity(0.035), in: .rect(cornerRadius: Radius.chip))
        .contentShape(.rect(cornerRadius: Radius.chip))
    }
}
