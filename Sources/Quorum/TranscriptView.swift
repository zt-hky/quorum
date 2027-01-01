import QuorumCore
import SwiftUI

/// The transcript as a conversation that follows the sound, like the words of a song. A turn is corrected where it stands, given to
/// another speaker, cut in two or joined with the one above; the places found by ⌘F are marked in it. It scrolls by itself: the
/// rows are drawn by `TurnsView`, as a long meeting is far too much for one SwiftUI view per line.
struct TranscriptView<Header: View>: View {
    let cast: Cast
    let transcript: Transcript
    /// Behind another page it rests.
    var isSeen = true
    var found: [Found] = []
    var current: Found?
    /// Opens the place where voices are named.
    var askWho: () -> Void = {}
    /// A change to the transcript on screen, made to the one on disk.
    let save: ((inout Transcript) throws -> Void) -> Void
    /// What the last correction taught, offered below the line it was made in.
    @State var lesson: (turn: Int, words: [Keyword])?
    /// What stands above the first line and scrolls away with it.
    @ViewBuilder var header: () -> Header

    private var model: AppModel { cast.model }

    var body: some View {
        GeometryReader { area in
            TranscriptPage(content: TranscriptContent(
                cast: cast, transcript: transcript, isSeen: isSeen, found: found, current: current, inset: area.safeAreaInsets.top, bottom: area.safeAreaInsets.bottom,
                header: AnyView(top),
                lesson: lesson.map { ($0.turn, AnyView(offer($0.words))) }, save: save, edit: edit, split: split))
                // Under the buttons of the window and the player, where the words fade out.
                .ignoresSafeArea(.container, edges: [.top, .bottom])
        }
    }

    private var top: some View {
        let open = cast.open.count
        return VStack(alignment: .leading, spacing: Space.l) {
            header()
            if open > 0 {
                // A name the app guessed, or none at all: said once, above the first line, where it is seen without opening anything.
                Button(action: askWho) {
                    Label(open == 1 ? tr("One voice to name or confirm") : tr("\(open) voices to name or confirm"), systemImage: "person.fill.questionmark")
                        .labelGap(6)
                }
                .buttonStyle(TextButton()).font(.detail).padding(.bottom, -Space.s)
            }
        }
    }

    private func offer(_ words: [Keyword]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(words) { word in
                HStack(spacing: 10) {
                    Image(systemName: "character.book.closed.fill").foregroundStyle(Ink.quiet).accessibilityHidden(true)
                    Text(tr("Always write “\(word.text)” for “\(word.heard[0])”?")).lineLimit(2)
                    Button(tr("Always")) {
                        model.settings.keywords.remember(word)
                        let fixer = KeywordFixer(model.settings.keywords)
                        save { $0 = $0.applying(fixer) }
                        lesson = nil
                    }
                    Button(tr("No")) {
                        model.dismiss(word.text)
                        lesson = nil
                    }.buttonStyle(.borderless).foregroundStyle(Ink.quiet)
                }
            }
        }
        .font(.detail).controlSize(.small)
        .padding(.horizontal, Space.m).padding(.vertical, Space.s).background(Ink.hover, in: .rect(cornerRadius: Radius.chip))
    }

    private func edit(_ id: Int, _ text: String) {
        guard let turn = transcript.turns.first(where: { $0.id == id }), turn.text != text else { return }
        let known = KeywordFixer(model.settings.keywords)
        // Nothing to offer when the keyword would have put it right already.
        let learned = KeywordFixer.learn(from: turn.text, to: text).filter { word in
            known.fix(Turns.words(of: word.heard[0], t0: 0, t1: 1)).map(\.text).joined(separator: " ") != word.text
        }
        // Putting back what a keyword was written over teaches only that it was wrong there.
        let offered = learned.filter { !model.suggestions.takesBack($0) }
        lesson = offered.isEmpty ? nil : (id, offered)
        // For later, when this offer is passed over.
        model.notice { $0.correct(learned, in: cast.meeting.id, languages: model.settings.languages) }
        save {
            let i = try $0.place(of: turn)
            $0.turns[i].setText(text)
            $0.edited = true
        }
    }

    /// Cuts where the cursor stood in the text as it was being edited.
    private func split(_ id: Int, _ text: String, _ offset: Int) {
        guard let turn = transcript.turns.first(where: { $0.id == id }) else { return }
        var cut = turn
        if cut.text != text { cut.setText(text) }
        let word = cut.word(atCharacter: offset)
        // A cursor at either end cuts nothing and changes nothing.
        guard word > 0, word < cut.words.count || cut.text != turn.text else { return }
        save {
            let i = try $0.place(of: turn), id = $0.turns[i].id
            if $0.turns[i].text != text {
                $0.turns[i].setText(text)
                $0.edited = true
            }
            $0.split(id, before: word)
        }
    }
}

extension TranscriptView where Header == EmptyView {
    init(cast: Cast, transcript: Transcript, save: @escaping ((inout Transcript) throws -> Void) -> Void, lesson: (turn: Int, words: [Keyword])? = nil) {
        self.init(cast: cast, transcript: transcript, save: save, lesson: lesson) { EmptyView() }
    }
}

/// The words of one turn as a field with the cursor, which also says where to cut.
struct TurnEditor: View {
    let turn: Turn
    let commit: (String) -> Void
    let split: (String, Int) -> Void
    let close: () -> Void
    @State private var draft = ""
    @State private var cursor: Range<String.Index>?
    /// The field loses the keyboard again while it is taken away.
    @State private var isDone = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CursorText(kind: .field, text: $draft, cursor: $cursor)
                .textFieldStyle(.plain).focused($focused).font(.spoken).lineSpacing(TranscriptPane.lineSpacing)
                .onAppear {
                    draft = turn.text
                    focused = true
                }
                .onSubmit(finish)
                .onExitCommand { end() }
            HStack(spacing: Space.s) {
                Button(tr("Split here")) {
                    if let cut { split(draft, cut) }
                    end()
                }
                .disabled(cut == nil)
                Button(tr("Done"), action: finish)
                Text(tr("To split, put the cursor where the next speaker begins.")).foregroundStyle(Ink.quiet).lineLimit(2)
            }
            .font(.detail).controlSize(.small)
        }
        .onChange(of: focused) { if !focused { finish() } }
    }

    /// Where the cursor is, as an offset of characters, when a cut there leaves words on both sides.
    private var cut: Int? {
        guard let cursor, cursor.lowerBound <= draft.endIndex else { return nil }
        let offset = draft.distance(from: draft.startIndex, to: cursor.lowerBound)
        var edited = turn
        edited.text = draft
        let word = edited.word(atCharacter: offset)
        return word > 0 && word < edited.words.count ? offset : nil
    }

    private func finish() {
        guard !isDone else { return }
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { commit(draft) }
        end()
    }

    private func end() {
        guard !isDone else { return }
        isDone = true
        close()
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
        .padding(.horizontal, Space.m).frame(height: 34)
        .glass(in: .capsule)
        .frame(maxWidth: 460).padding(.horizontal, Space.l).padding(.vertical, 6)
        .onAppear { focused = true }
    }
}
