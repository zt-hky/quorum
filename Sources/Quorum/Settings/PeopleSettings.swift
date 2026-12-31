import QuorumCore
import SwiftUI

/// Whose voices and which words Quorum knows.
struct PeopleSettings: View {
    @Bindable var model: AppModel
    @State private var forgetting: Person?
    @State private var text = ""
    @FocusState private var adding: Bool

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.settings.recogniseVoices) {
                    Text(tr("Recognise people by their voice"))
                    Text(tr("Name a speaker once in a transcript and keep “Remember this voice” on. From then on Quorum names them by itself."))
                }
                ForEach(model.people) { row($0) }
                if model.people.isEmpty { Text(tr("Nobody yet")).foregroundStyle(.secondary) }
            } header: { Text(tr("People")) } footer: {
                Text(tr("Voices are kept on this Mac only and never sent anywhere. Ask people before you remember theirs."))
            }
            Section {
                LabeledContent {
                    HStack {
                        TextField(tr("Name or term"), text: $text, prompt: Text(tr("e.g. Airflow, dbt, Nguyễn Minh Khoa"))).labelsHidden().focused($adding).onSubmit(add)
                        Button(tr("Add"), action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: { Text(tr("Name or term")) }
                SuggestedWords(model: model)
                ForEach($model.settings.keywords) { $k in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        TextField(tr("Name or term"), text: $k.text).labelsHidden().textFieldStyle(.plain).fontWeight(.medium).frame(width: 190)
                        HeardField(heard: $k.heard)
                        Button(tr("Delete"), systemImage: "trash") { model.delete(k) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Toggle(isOn: $model.settings.addsWords) {
                    Text(tr("Add suggested words by itself"))
                    Text(tr("Without asking you. Each one stands in this list, and one you delete does not come back."))
                }
            } header: { Text(tr("Keywords")) } footer: {
                Text(tr("Names, products and jargon from your work, spelled right in every transcript and in the minutes. Beside each one: what the AI tends to write instead. Quorum suggests the ones it finds: people in your calls, words you correct, terms that come up in two meetings."))
            }
        }
        .formStyle(.grouped)
        // Not in the name of the first person, where the next key pressed would replace it.
        .onAppear { adding = true }
        .confirmationDialog(tr("Forget the voice of “\(forgetting?.name ?? "")”?"), isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button(tr("Forget"), role: .destructive) { forgetting.map(model.forget) }
        } message: { Text(tr("Names already in your meetings stay.")) }
    }

    private func row(_ person: Person) -> some View {
        HStack(spacing: 11) {
            Avatar(name: person.name, color: Ink.mine, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                PersonName(model: model, person: person)
                let heard = tr("Meetings: \(Set(person.samples.map(\.meeting)).count) · Speech: \(clock(person.seconds))")
                Text(person.isMe ? "\(tr("You, learned from your microphone in calls")) · \(heard)" : heard).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VoiceButton(model: model, person: person)
            Button(tr("Forget")) { forgetting = person }
        }.padding(.vertical, 2)
    }

    private func add() {
        text.split(whereSeparator: { ",\n".contains($0) }).forEach { model.add(keyword: String($0)) }
        text = ""
    }
}

/// Five seconds of somebody, to tell whose voice a name stands for.
private struct VoiceButton: View {
    let model: AppModel
    let person: Person
    @State private var isPlaying = false

    var body: some View {
        Button(tr("Hear the voice of \(person.name)"), systemImage: isPlaying ? "speaker.wave.2.fill" : "play.fill", action: play)
            .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(isPlaying)
            .help(tr("Hear the voice of \(person.name)"))
    }

    private func play() {
        let library = model.library, player = model.player
        for sample in person.samples.sorted(by: { $0.seconds > $1.seconds }) {
            guard let meeting = model.meeting(sample.meeting),
                  let turn = library.chosenTranscript(meeting)?.turns.filter({ $0.speaker == sample.speaker }).max(by: { $0.t1 - $0.t0 < $1.t1 - $1.t0 }) else { continue }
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

private struct PersonName: View {
    let model: AppModel
    let person: Person
    @State private var name = ""
    var body: some View {
        TextField(tr("Name"), text: $name).labelsHidden().textFieldStyle(.plain)
            .onAppear { name = person.name }
            .onSubmit { model.rename(person, to: name.trimmingCharacters(in: .whitespaces)) }
    }
}

private struct HeardField: View {
    @Binding var heard: [String]
    @State private var text = ""
    var body: some View {
        TextField(tr("Often misheard as"), text: $text, prompt: Text(tr("Often misheard as"))).labelsHidden().textFieldStyle(.plain).foregroundStyle(.secondary)
            .onAppear { text = heard.joined(separator: ", ") }
            .onChange(of: text) { heard = words }
            .onChange(of: heard) { if heard != words { text = heard.joined(separator: ", ") } }
    }

    private var words: [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}
