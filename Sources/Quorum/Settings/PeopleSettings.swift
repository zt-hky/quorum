import QuorumCore
import SwiftUI

/// Whose voices Quorum knows: who they are, how much of each it has heard, and who still waits for a name.
struct PeopleSettings: View {
    @Bindable var model: AppModel
    @State private var forgetting: Person?
    @State private var renaming: Person?
    @State private var newName = ""
    @State private var merging: (gone: Person, kept: Person)?
    @State private var search = ""
    /// From here on a name is easier to type than to scroll to.
    private static let many = 10
    /// Questions shown at once; the others follow as these are answered.
    private static let asked = 5

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.settings.recogniseVoices) {
                    Text(tr("Recognise people by their voice"))
                    Text(tr("Voices stay on this Mac. Ask people before you remember theirs."))
                }
                .help(tr("Named voices are recognised in later meetings."))
            }
            let waiting = model.meetings.flatMap { meeting in meeting.suggested.sorted { $0.key < $1.key }.map { Question(meeting: meeting, speaker: $0.key, person: $0.value) } }
            if model.settings.recogniseVoices, !waiting.isEmpty {
                Section(tr("Waiting to be named")) {
                    ForEach(waiting.prefix(Self.asked)) { question($0) }
                }
            }
            Section(tr("Remembered voices")) {
                if model.people.isEmpty { empty } else {
                    if model.people.count > Self.many {
                        HStack(spacing: Space.s) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField(tr("Search"), text: $search, prompt: Text(tr("Search"))).labelsHidden().textFieldStyle(.plain)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    ForEach(model.people.filter { search.isEmpty || $0.name.localizedStandardContains(search) }) { row($0) }
                }
            }
        }
        .formStyle(.grouped)
        .alert(tr("Rename “\(renaming?.name ?? "")”"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("Name"), text: $newName)
            Button(tr("Rename")) { renaming.map { model.rename($0, to: newName.trimmingCharacters(in: .whitespaces)) } }
            Button(tr("Cancel"), role: .cancel) {}
        } message: { Text(tr("Where you named this voice in a meeting, the new name goes too.")) }
        .confirmationDialog(tr("Forget the voice of “\(forgetting?.name ?? "")”?"), isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button(tr("Forget"), role: .destructive) { forgetting.map(model.forget) }
        } message: { Text(tr("Names already in your meetings stay.")) }
        .confirmationDialog(tr("Are “\(merging?.gone.name ?? "")” and “\(merging?.kept.name ?? "")” one person?"),
                            isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } })) {
            Button(tr("Merge")) { merging.map { model.merge($0.gone, into: $0.kept) } }
        } message: { Text(tr("Their voice is kept as “\(merging?.kept.name ?? "")”, and older meetings get that name too.")) }
    }

    private var empty: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: "person.wave.2").font(.title).foregroundStyle(.secondary).padding(.bottom, Space.xs).accessibilityHidden(true)
            Text(tr("No voices yet")).fontWeight(.medium)
            Text(tr("Open a transcript, click a speaker, type their name and keep “Remember this voice” on."))
                .font(.small).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, Space.m)
    }

    private struct Question: Identifiable {
        let meeting: Meeting, speaker: String, person: Person
        var id: String { "\(meeting.id) \(speaker)" }
    }

    private func question(_ q: Question) -> some View {
        HStack(spacing: Space.m) {
            Avatar(name: q.person.name, color: .gray, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Is this \(q.person.name)?")).fontWeight(.medium)
                Text(verbatim: "\(q.meeting.title) · \(q.meeting.startedAt.formatted(.dateTime.day().month().locale(L10n.locale)))")
                    .font(.small).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            VoiceButton(model: model, label: tr("Hear five seconds of this voice"), voices: [(q.meeting.id, q.speaker)])
            Button(tr("Yes")) { withMotion { model.answer(q.speaker, in: q.meeting.id, isRight: true) } }
            Button(tr("No")) { withMotion { model.answer(q.speaker, in: q.meeting.id, isRight: false) } }
        }
        .padding(.vertical, 2)
    }

    private func row(_ person: Person) -> some View {
        HStack(spacing: Space.m) {
            Avatar(name: person.name, color: .gray, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).fontWeight(.medium)
                let heard = tr("Meetings: \(model.meetings(with: person)) · Speech: \(clock(person.seconds))")
                Text(person.isMe ? "\(tr("You, learned from your microphone in calls")) · \(heard)" : heard).font(.small).foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.s)
            VoiceButton(model: model, label: tr("Hear the voice of \(person.name)"),
                        voices: person.samples.sorted { $0.seconds > $1.seconds }.map { ($0.meeting, $0.speaker) })
            Menu {
                Button(tr("Rename…")) { (newName, renaming) = (person.name, person) }
                let others = model.people.filter { $0.id != person.id }
                if !others.isEmpty {
                    Menu(tr("Same person as…")) {
                        // The one picked keeps the name: the user points from the wrong entry to the right one.
                        ForEach(others) { other in Button(other.name) { merging = (person, other) } }
                    }
                }
                Button(tr("Forget…"), role: .destructive) { forgetting = person }
            } label: { Label(tr("More"), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().target()
        }
        .padding(.vertical, 2)
    }
}

/// Five seconds of somebody, to tell whose voice a name stands for.
private struct VoiceButton: View {
    let model: AppModel
    let label: String
    /// Meetings and speakers it can be heard in, the best first.
    let voices: [(meeting: String, speaker: String)]
    @State private var isPlaying = false

    var body: some View {
        Button(label, systemImage: isPlaying ? "speaker.wave.2.fill" : "play.fill", action: play)
            .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(isPlaying).target().help(label)
    }

    private func play() {
        let library = model.library, player = model.player
        for voice in voices {
            guard let meeting = model.meeting(voice.meeting),
                  let turn = library.chosenTranscript(meeting)?.turns.filter({ $0.speaker == voice.speaker }).max(by: { $0.t1 - $0.t0 < $1.t1 - $1.t0 }) else { continue }
            isPlaying = true
            player.open(meeting, library: library)
            player.play(from: turn.t0)
            Task {
                try? await Task.sleep(for: .seconds(min(5, max(turn.t1 - turn.t0, 1.5))))
                if player.meetingID == meeting.id { player.pause() }
                // Back to the meeting that is on the page.
                if let shown = model.meeting(model.selection) { player.open(shown, library: library) }
                isPlaying = false
            }
            return
        }
        model.alert = tr("The meetings with this voice are gone.")
    }
}
