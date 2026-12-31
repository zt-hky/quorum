import QuorumCore
import SwiftUI

/// A meeting nothing was written of yet: one button, and in small words what it will use. Whoever wants another engine or
/// several at once finds them behind "Change…".
struct StartBlock: View {
    let model: AppModel
    let meeting: Meeting
    /// Only the minutes are missing.
    var hasTranscript = false
    let choose: () -> Void
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let engines = hasTranscript ? [] : model.readyEngines
        let writers = model.readyWriters
        VStack(alignment: .leading, spacing: Space.m) {
            if !hasTranscript, engines.isEmpty {
                // Nothing can be done before speech can be turned into text.
                Text(tr("Quorum turns speech into text with a model on this Mac. It is downloaded once.")).foregroundStyle(Ink.quiet)
                HStack(spacing: Space.m) {
                    SetupReminder(model: model).controlSize(.large)
                    Button(tr("Other ways…"), action: openSettingsPage).buttonStyle(.link)
                }
            } else if writers.isEmpty {
                Text(tr("No AI is set up to write minutes yet.")).foregroundStyle(Ink.quiet)
                HStack(spacing: Space.m) {
                    Button(action: openSettingsPage) { Text(tr("Set up the AI for minutes…")).padding(.horizontal, Space.s) }
                        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    if !hasTranscript { Button(tr("Only transcribe")) { model.process(meeting.id, engines: engines, writers: []) } .buttonStyle(.link) }
                }
            } else {
                Button { model.process(meeting.id, engines: engines, writers: writers.map(\.id)) } label: {
                    Label(tr("Write minutes"), systemImage: "text.badge.checkmark").font(.strong).padding(.horizontal, Space.m).frame(minHeight: 26)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                let online = engines.filter(model.leaves(engine:)).map(model.engineName) + writers.filter { !$0.isLocal }.map(\.name)
                HStack(spacing: 5) {
                    Text(Self.with(engines.map(model.engineName) + writers.map(\.writerName), onMac: online.isEmpty))
                    Text("·").accessibilityHidden(true)
                    Button(tr("Change…"), action: choose).buttonStyle(.link)
                }
                .font(.detail).foregroundStyle(Ink.quiet)
                if !online.isEmpty {
                    Label(tr("This meeting is sent to \(online.formatted(.list(type: .and).locale(L10n.locale)))."), systemImage: "icloud.and.arrow.up")
                        .font(.detail).foregroundStyle(Ink.warning)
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
struct AIChooser: View {
    let model: AppModel
    let meeting: Meeting
    let transcripts: [Transcript]
    let runs: [MinutesRun]
    var onStart: () -> Void = {}
    @State private var engines: Set<String> = []
    @State private var writers: Set<String> = []
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let local = model.models.offered.filter { $0.role == .transcribe }
        let ready = model.settings.providers.filter(model.isReady(writer:))
        VStack(alignment: .leading, spacing: Space.xl) {
            Text(tr("Run again")).font(.section).accessibilityAddTraits(.isHeader)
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
            }
            if ready.isEmpty { Button(tr("Set up the AI for minutes…"), action: openSettingsPage) }
            HStack(spacing: Space.l) {
                Button(action: start) { Text(tr("Run")).font(.strong).padding(.horizontal, Space.l).frame(minHeight: 24) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(engines.isEmpty && (writers.isEmpty || transcripts.isEmpty))
                Button(tr("Add online AI…"), action: openSettingsPage).buttonStyle(.link).help(tr("Gemini, OpenAI, Groq… need an API key"))
            }
        }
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
        onStart()
    }

    private func group(_ title: String, _ text: String, @ViewBuilder _ cards: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.strong).accessibilityAddTraits(.isHeader)
                Text(text).font(.detail).foregroundStyle(Ink.quiet)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10, content: cards)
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
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? AnyShapeStyle(Ink.mine) : AnyShapeStyle(.tertiary))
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
        HStack(spacing: 10) {
            AITile(id: id)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.strong).lineLimit(1)
                Group {
                    if done == true { Text(tr("Runs again, your edited version is kept")).foregroundStyle(.secondary) }
                    else if done == false { Text(tr("Done before, runs again")).foregroundStyle(Ink.quiet) }
                    else if leaves { Label(tr("Leaves this Mac"), systemImage: "icloud.and.arrow.up").foregroundStyle(Ink.warning) }
                    else { Text(tr("Runs on this Mac")).foregroundStyle(Ink.quiet) }
                }.font(.small).labelIconToTitleSpacing(4).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(11)
        .background(on ? AnyShapeStyle(Ink.mine.opacity(0.09)) : AnyShapeStyle(.primary.opacity(0.035)), in: .rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(on ? AnyShapeStyle(Ink.mine.opacity(0.7)) : AnyShapeStyle(.primary.opacity(0.06)), lineWidth: on ? 1.5 : 1))
        .contentShape(.rect(cornerRadius: Radius.card))
    }
}

struct ChooserSheet: View {
    let model: AppModel
    let meeting: Meeting
    let transcripts: [Transcript]
    let runs: [MinutesRun]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            AIChooser(model: model, meeting: meeting, transcripts: transcripts, runs: runs) { dismiss() }.padding(28)
        }
        .frame(width: 560, height: 600)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 16, height: 20) }
                .buttonStyle(.bordered).buttonBorderShape(.circle).keyboardShortcut(.cancelAction).padding(Space.l).accessibilityLabel(tr("Close"))
        }
    }
}
