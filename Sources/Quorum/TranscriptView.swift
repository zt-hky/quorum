import QuorumCore
import SwiftUI

/// The transcript as a conversation. A turn is corrected where it stands, given to another speaker, cut in two or joined with
/// the one above; the places found by ⌘F are marked in it.
struct TranscriptView: View {
    let cast: Cast
    let transcript: Transcript
    var found: [Found] = []
    var current: Found?
    /// Opens the place where voices are named.
    var askWho: () -> Void = {}
    let save: (Transcript) -> Void
    /// What the last correction taught, offered below the line it was made in.
    @State var lesson: (turn: Int, words: [Keyword])?
    @State private var editing: Int?

    private var model: AppModel { cast.model }

    var body: some View {
        let marks = Dictionary(grouping: found, by: \.turn), open = cast.open.count
        LazyVStack(alignment: .leading, spacing: Space.s) {
            if open > 0 {
                // A name the app guessed, or none at all: said once, above the first line, where it is seen without opening anything.
                Button(action: askWho) {
                    Label(open == 1 ? tr("One voice to name or confirm") : tr("\(open) voices to name or confirm"), systemImage: "person.fill.questionmark")
                        .labelIconToTitleSpacing(6).chip()
                }
                .buttonStyle(.plain).foregroundStyle(Ink.quiet).padding(.horizontal, Space.m).padding(.bottom, Space.xs)
            }
            ForEach(transcript.turns) { turn in
                TurnRow(cast: cast, turn: turn, marks: marks[turn.id]?.map(\.range) ?? [], current: current?.turn == turn.id ? current?.range : nil,
                        isEditing: Binding(get: { editing == turn.id }, set: { editing = $0 ? turn.id : nil }),
                        commit: { edit(turn.id, $0) }, split: { split(turn.id, $0, $1) }) {
                    menu(turn)
                } below: {
                    if let lesson, lesson.turn == turn.id { offer(lesson.words) }
                }
                .id(turn.id)
            }
        }
        .padding(.horizontal, -Space.m)
    }

    @ViewBuilder private func menu(_ turn: Turn) -> some View {
        Button(tr("Play from \(clock(turn.t0))"), systemImage: "play") { model.player.play(from: turn.t0) }
        Divider()
        Menu(tr("Said by somebody else")) {
            ForEach(transcript.speakers.filter { $0 != turn.speaker }, id: \.self) { speaker in
                Button(cast.meeting.name(of: speaker)) { change { $0.assign(turn.id, to: speaker) } }
            }
            Divider()
            Button(tr("A new speaker")) { change { $0.assign(turn.id, to: $0.newSpeaker(besides: cast.meeting.speakerNames.keys)) } }
        }
        Button(tr("Split in two…"), systemImage: "scissors") { editing = turn.id }
        Button(tr("Join with the turn above"), systemImage: "arrow.up.to.line") { change { $0.joinWithPrevious(turn.id) } }
            .disabled(turn.id == transcript.turns.first?.id)
    }

    private func change(_ work: (inout Transcript) -> Void) {
        var copy = transcript
        work(&copy)
        if copy != transcript { save(copy) }
    }

    private func offer(_ words: [Keyword]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(words) { word in
                HStack(spacing: 10) {
                    Image(systemName: "character.book.closed.fill").foregroundStyle(Ink.mine).accessibilityHidden(true)
                    Text(tr("Always write “\(word.text)” for “\(word.heard[0])”?")).lineLimit(2)
                    Button(tr("Always")) {
                        model.settings.keywords.remember(word)
                        save(transcript.applying(KeywordFixer(model.settings.keywords)))
                        withMotion { lesson = nil }
                    }
                    Button(tr("No")) {
                        model.dismiss(word.text)
                        withMotion { lesson = nil }
                    }.buttonStyle(.borderless).foregroundStyle(Ink.quiet)
                }
            }
        }
        .font(.detail).controlSize(.small)
        .padding(.horizontal, Space.m).padding(.vertical, Space.s).background(Ink.mine.opacity(0.08), in: .rect(cornerRadius: Radius.chip))
        .transition(.opacity)
    }

    private func edit(_ id: Int, _ text: String) {
        var copy = transcript
        guard let i = copy.turns.firstIndex(where: { $0.id == id }), copy.turns[i].text != text else { return }
        let known = KeywordFixer(model.settings.keywords)
        // Nothing to offer when the keyword would have put it right already.
        let learned = KeywordFixer.learn(from: copy.turns[i].text, to: text).filter { word in
            known.fix(Turns.words(of: word.heard[0], t0: 0, t1: 1)).map(\.text).joined(separator: " ") != word.text
        }
        withMotion { lesson = learned.isEmpty ? nil : (id, learned) }
        // For later, when this offer is passed over.
        model.notice { $0.correct(learned, in: cast.meeting.id, languages: model.settings.languages) }
        copy.turns[i].setText(text)
        copy.edited = true
        save(copy)
    }

    /// Cuts where the cursor stood in the text as it was being edited.
    private func split(_ id: Int, _ text: String, _ offset: Int) {
        var copy = transcript
        guard let i = copy.turns.firstIndex(where: { $0.id == id }) else { return }
        if copy.turns[i].text != text { copy.turns[i].setText(text) }
        copy.split(id, before: copy.turns[i].word(atCharacter: offset))
        if copy != transcript { save(copy) }
    }
}

private struct TurnRow<Items: View, Below: View>: View {
    let cast: Cast
    let turn: Turn
    let marks: [Range<Int>]
    let current: Range<Int>?
    @Binding var isEditing: Bool
    let commit: (String) -> Void
    let split: (String, Int) -> Void
    @ViewBuilder let items: Items
    @ViewBuilder let below: Below
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Avatar(name: cast.meeting.name(of: turn.speaker), color: Ink.of(turn.speaker), size: 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Space.s) {
                    SpeakerName(cast: cast, speaker: turn.speaker)
                    TimeChip(time: turn.t0, player: cast.model.player, lit: hovering)
                    Spacer(minLength: 0)
                    MoreMenu(shown: hovering) { items }
                }
                TurnText(turn: turn, marks: marks, current: current, isEditing: $isEditing, commit: commit, split: split).font(.reading).lineSpacing(5)
                below
            }
        }
        .padding(Space.m)
        .background { NowPlaying(player: cast.model.player, range: turn.t0...max(turn.t0, turn.t1), color: Ink.of(turn.speaker)) }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu { items }
    }
}

/// The words of one turn. Plain text until it is clicked or, with the keyboard, pressed; then a field with the cursor, which
/// also says where to cut.
private struct TurnText: View {
    let turn: Turn
    let marks: [Range<Int>]
    let current: Range<Int>?
    @Binding var isEditing: Bool
    let commit: (String) -> Void
    let split: (String, Int) -> Void
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 6) {
                TextField("", text: $draft, selection: $selection, axis: .vertical)
                    .textFieldStyle(.plain).focused($focused)
                    .onAppear {
                        draft = turn.text
                        focused = true
                    }
                    .onSubmit(finish)
                    .onExitCommand { isEditing = false }
                HStack(spacing: Space.s) {
                    Button(tr("Split here")) {
                        if let cut { split(draft, cut) }
                        isEditing = false
                    }
                    .disabled(cut == nil)
                    Button(tr("Done"), action: finish)
                    Text(tr("To split, put the cursor where the next speaker begins.")).foregroundStyle(Ink.quiet)
                }
                .font(.detail).controlSize(.small)
            }
            .onChange(of: focused) { if !focused, isEditing { finish() } }
        } else {
            Button { isEditing = true } label: {
                Text(Self.marked(turn.text, marks, current))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .background { RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hovering ? 0.05 : 0)).padding(.horizontal, -6).padding(.vertical, -3) }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityHint(tr("Click to edit"))
        }
    }

    /// Where the cursor is, as an offset of characters, when a cut there leaves words on both sides.
    private var cut: Int? {
        guard case .selection(let range)? = selection?.indices, range.lowerBound <= draft.endIndex else { return nil }
        let offset = draft.distance(from: draft.startIndex, to: range.lowerBound)
        var edited = turn
        edited.text = draft
        let word = edited.word(atCharacter: offset)
        return word > 0 && word < edited.words.count ? offset : nil
    }

    private func finish() {
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { commit(draft) }
        isEditing = false
    }

    /// Found places get a background and the one the search is at an underline as well, so it is not told by colour alone.
    private static func marked(_ text: String, _ marks: [Range<Int>], _ current: Range<Int>?) -> AttributedString {
        var out = AttributedString(text)
        for mark in marks where mark.upperBound <= text.count {
            let from = out.index(out.startIndex, offsetByCharacters: mark.lowerBound), to = out.index(out.startIndex, offsetByCharacters: mark.upperBound)
            out[from..<to].backgroundColor = Ink.theirs.opacity(mark == current ? 0.5 : 0.2)
            if mark == current { out[from..<to].underlineStyle = .single }
        }
        return out
    }
}

/// Apart from the row, so playing redraws highlights and not the text of the whole transcript.
private struct NowPlaying: View {
    let player: Player
    let range: ClosedRange<Double>
    let color: Color
    var body: some View {
        let on = player.time > 0 && range.contains(player.time)
        RoundedRectangle(cornerRadius: Radius.card).fill(color.opacity(on ? 0.1 : 0)).animation(Motion.isReduced ? nil : .easeOut(duration: 0.2), value: on)
    }
}

/// Finds as you type, like ⌘F in any document: how many places, the one it is at, next and previous.
struct FindBar: View {
    @Binding var query: String
    let count: Int
    /// Place the search is at, from 0.
    let current: Int
    let step: (Int) -> Void
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.quiet).accessibilityHidden(true)
            TextField(tr("Find in the transcript"), text: $query)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit { step(1) }
                .onExitCommand(perform: close)
            if !query.isEmpty {
                Text(count == 0 ? tr("Not found") : tr("\(current + 1) of \(count)")).font(.detail.monospacedDigit()).foregroundStyle(Ink.quiet)
            }
            Button { step(-1) } label: { Image(systemName: "chevron.up").target() }.disabled(count < 2).help(tr("Previous")).accessibilityLabel(tr("Previous"))
            Button { step(1) } label: { Image(systemName: "chevron.down").target() }.disabled(count < 2).help(tr("Next")).accessibilityLabel(tr("Next"))
            Button(tr("Done"), action: close)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.l).frame(height: 40)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
        .onAppear { focused = true }
    }
}
