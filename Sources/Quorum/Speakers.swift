import QuorumCore
import SwiftUI

/// Plays five seconds of one voice, so that it can be named without hunting through the transcript.
@MainActor @Observable
final class VoiceSampler {
    /// Whose voice plays now.
    private(set) var speaker: String?
    @ObservationIgnored private var stop: Task<Void, Never>?

    func hear(_ speaker: String, at start: Double, with player: Player) {
        stop?.cancel()
        // A second press stops it.
        if self.speaker == speaker {
            player.pause()
            return self.speaker = nil
        }
        self.speaker = speaker
        player.play(from: start)
        stop = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            // Not when the user went on to play something else meanwhile.
            if player.isPlaying, player.time >= start, player.time < start + 8 { player.pause() }
            self.speaker = nil
        }
    }
}

/// The voices of one meeting, for every place that shows a speaker: the transcript, the card that names one, the inspector.
@MainActor
struct Cast {
    let model: AppModel
    let meeting: Meeting
    let transcript: Transcript
    let sampler: VoiceSampler
    /// Names the call itself showed, from the browser extension.
    let seen: [String]
    /// Two voices are one person: the first becomes the second, in every version of the transcript.
    let merge: (String, String) -> Void

    func hear(_ speaker: String) {
        if let start = transcript.sample(of: speaker) { sampler.hear(speaker, at: start, with: model.player) }
    }

    /// Names to offer for a voice: who was seen in the call and has no voice yet, then whom the user asked to remember.
    func suggestions(for speaker: String, matching text: String = "") -> [String] {
        let taken = Set(meeting.speakerNames.filter { $0.key != speaker }.values)
        let names = (seen.sorted() + model.people.map(\.name)).filter { !taken.contains($0) && $0 != meeting.speakerNames[speaker] }
        var unique: [String] = []
        for name in names where !unique.contains(name) && (text.isEmpty || name.localizedCaseInsensitiveContains(text)) { unique.append(name) }
        return unique
    }

    /// Voices without a name, some of them with a guess the app is not sure of: they wait for the user's word.
    var open: [String] { transcript.speakers.filter { $0 != Speaker.me && (meeting.speakerNames[$0] ?? "").isEmpty } }
}

struct HearButton: View {
    let cast: Cast
    let speaker: String

    var body: some View {
        let playing = cast.sampler.speaker == speaker
        Button { cast.hear(speaker) } label: {
            Image(systemName: playing ? "stop.fill" : "play.fill").font(.small).foregroundStyle(Ink.of(speaker)).target()
        }
        .buttonStyle(.plain)
        .help(tr("Hear five seconds of this voice"))
        .accessibilityLabel(playing ? tr("Stop") : tr("Hear five seconds of \(cast.meeting.name(of: speaker))"))
    }
}

struct SpeakerName: View {
    let cast: Cast
    let speaker: String
    @State private var renaming = false

    var body: some View {
        let isGuess = cast.meeting.recognised.contains(speaker)
        Button { renaming = true } label: {
            HStack(spacing: 4) {
                Text(cast.meeting.name(of: speaker)).font(.strong).lineLimit(1)
                if isGuess { Image(systemName: "person.wave.2.fill").font(.small).accessibilityLabel(tr("Recognised by voice")) }
            }
            .foregroundStyle(Ink.of(speaker)).frame(minHeight: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).help(isGuess ? tr("Recognised by voice. Click if this is somebody else.") : tr("Name this speaker"))
        .popover(isPresented: $renaming, arrowEdge: .bottom) { SpeakerCard(cast: cast, speaker: speaker) { renaming = false } }
    }
}

/// Who a voice belongs to: hear it, name it, and say whether to know it next time.
struct SpeakerCard: View {
    let cast: Cast
    let speaker: String
    let close: () -> Void
    @State private var name = ""
    @State private var remember = true
    /// Nil while the voice is being listened to.
    @State private var canRemember: Bool?

    private var model: AppModel { cast.model }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                HearButton(cast: cast, speaker: speaker)
                Text(tr("Hear five seconds of this voice")).font(.detail).foregroundStyle(Ink.quiet)
            }
            if cast.meeting.suggested[speaker] != nil { SuggestedPerson(cast: cast, speaker: speaker, answered: { if $0 { close() } }) }
            TextField(tr("Speaker's name"), text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            let offered = cast.suggestions(for: speaker, matching: name == cast.meeting.speakerNames[speaker] ? "" : name).prefix(6)
            if !offered.isEmpty {
                Flow(spacing: 6) {
                    ForEach(offered, id: \.self) { person in
                        Button { name = person } label: { Text(person).chip() }.buttonStyle(.plain)
                    }
                }
            }
            if model.settings.recogniseVoices {
                Toggle(tr("Remember this voice"), isOn: $remember).disabled(canRemember != true)
                Group {
                    switch canRemember {
                    case nil: Label(tr("Listening to the voice…"), systemImage: "waveform")
                    case true?: Text(tr("Quorum names this person by itself in other meetings."))
                    case false?: Text(tr("Too little clear speech here, or more than one person in it, to know this voice again."))
                    }
                }.font(.small).foregroundStyle(Ink.quiet).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                let others = cast.transcript.speakers.filter { $0 != speaker }
                if !others.isEmpty {
                    Menu(tr("Same person as…")) {
                        ForEach(others, id: \.self) { other in
                            Button(cast.meeting.name(of: other)) {
                                cast.merge(speaker, other)
                                close()
                            }
                        }
                    }
                    .fixedSize().help(tr("Two voices that are one person become one speaker."))
                }
                Spacer()
                Button(tr("Save"), action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.l).frame(width: 300)
        .onAppear { name = cast.meeting.speakerNames[speaker] ?? "" }
        .task {
            guard model.settings.recogniseVoices else { return canRemember = false }
            canRemember = await model.canRemember(speaker, in: cast.meeting.id)
        }
    }

    private func save() {
        model.name(speaker, name.trimmingCharacters(in: .whitespaces), in: cast.meeting.id, remember: remember && canRemember == true)
        close()
    }
}

/// "Is this Lan?" about a voice that sounds like somebody remembered, though not enough to name it unasked.
private struct SuggestedPerson: View {
    let cast: Cast
    let speaker: String
    var answered: (Bool) -> Void = { _ in }

    var body: some View {
        if let person = cast.meeting.suggested[speaker] {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Is this \(person.name)?")).font(.detail.weight(.medium))
                HStack(spacing: 6) {
                    Button { answer(true) } label: { Label(tr("Yes"), systemImage: "checkmark").chip(selected: true) }
                    Button { answer(false) } label: { Text(tr("No")).chip() }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func answer(_ isRight: Bool) {
        withMotion { cast.model.answer(speaker, in: cast.meeting.id, isRight: isRight) }
        answered(isRight)
    }
}

/// A voice that waits for the user's word: with a guess to confirm, or with names to choose from.
struct WhoIsThis: View {
    let cast: Cast
    let speaker: String
    @State private var naming = false

    var body: some View {
        let meeting = cast.meeting
        HStack(alignment: .top, spacing: 6) {
            HearButton(cast: cast, speaker: speaker)
            VStack(alignment: .leading, spacing: 6) {
                if meeting.suggested[speaker] != nil { SuggestedPerson(cast: cast, speaker: speaker).padding(.top, 4) } else {
                    Text(tr("Who is this?")).font(.detail.weight(.medium)).padding(.top, 4)
                    Flow(spacing: 6) {
                        ForEach(cast.suggestions(for: speaker).prefix(4), id: \.self) { name in
                            Button { cast.model.name(speaker, name, in: meeting.id, remember: false) } label: { Text(name).chip() }
                        }
                        Button { naming = true } label: { Text(tr("Somebody else…")).chip() }
                            .popover(isPresented: $naming, arrowEdge: .bottom) { SpeakerCard(cast: cast, speaker: speaker) { naming = false } }
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.s)
        .background(Ink.of(speaker).opacity(0.08), in: .rect(cornerRadius: Radius.chip))
    }
}
