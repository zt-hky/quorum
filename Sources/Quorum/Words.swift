import QuorumCore
import SwiftUI

// Words Quorum found by itself. They become keywords when the user says so, or by themselves when that is switched on.

extension AppModel {
    /// Something was learned about the words of the user's work.
    func notice(_ work: (inout Suggestions) -> Void) {
        var new = suggestions
        work(&new)
        guard new != suggestions else { return }
        suggestions = new
        do { try library.save(new) } catch { alert = tr("The suggested words could not be saved: \(error.localizedDescription)") }
        addWordsIfAsked()
        var keywords = settings.keywords
        keywords.forget(new.refusals)
        if keywords != settings.keywords { settings.keywords = keywords }
    }

    /// The keywords, and the names of the people whose voice is remembered.
    var listenedFor: [Keyword] {
        var known = Set(settings.keywords.map { $0.text.lowercased() })
        return settings.keywords + people.map(\.name).filter { !suggestions.isDismissed($0) && known.insert($0.lowercased()).inserted }.map { Keyword($0) }
    }

    /// What a transcript had of the keywords. A form found by sound often enough stays beside its keyword.
    func noticeKeywords(said: [String], found: [KeywordFixer.Sounded], in meeting: String) {
        var sure: [KeywordFixer.Sounded] = []
        notice {
            $0.said(said, in: meeting)
            sure = $0.hear(found, in: meeting)
        }
        var keywords = settings.keywords
        for form in sure {
            if let i = keywords.firstIndex(where: { $0.text == form.keyword }), !keywords[i].heard.contains(form.heard) { keywords[i].heard.append(form.heard) }
        }
        if keywords != settings.keywords { settings.keywords = keywords }
    }

    /// What the user knows a keyword is taken for.
    func add(heard: String, to keyword: Keyword) {
        notice { $0.allow(heard, as: keyword.text) }
        if let i = settings.keywords.firstIndex(where: { $0.id == keyword.id }), !settings.keywords[i].heard.contains(heard) { settings.keywords[i].heard.append(heard) }
    }

    /// The user says that a keyword was never heard like this.
    func remove(heard: String, from keyword: Keyword) {
        notice { $0.refuse(heard, as: keyword.text) }
        if let i = settings.keywords.firstIndex(where: { $0.id == keyword.id }) { settings.keywords[i].heard.removeAll { $0 == heard } }
    }

    func addWordsIfAsked() {
        if settings.addsWords { accept(suggestions.ready(besides: settings.keywords)) }
    }

    func accept(_ words: [Suggestions.Word]) {
        guard !words.isEmpty else { return }
        var keywords = settings.keywords
        for word in words { keywords.remember(word.keyword) }
        settings.keywords = keywords
        notice { s in words.forEach { s.drop($0.keyword.text, forEver: false) } }
    }

    func dismiss(_ text: String) { notice { $0.drop(text, forEver: true) } }

    /// A keyword the user writes. They may have dismissed it before.
    func add(keyword text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        settings.keywords.remember(Keyword(text))
        notice {
            $0.want(text)
            $0.drop(text, forEver: false)
        }
    }

    func delete(_ keyword: Keyword) {
        settings.keywords.removeAll { $0.id == keyword.id }
        dismiss(keyword.text)
    }

    /// The user settles on one of several transcripts. Where the others heard something else, this one was right.
    func pick(transcript id: String, in meeting: String) {
        update(meeting) {
            $0.transcriptID = id
            $0.transcriptPicked = true
        }
        let library = library, languages = settings.languages
        Task {
            let found = try? await offMain { () -> (Transcript, [Keyword])? in
                let all = library.transcripts(meeting)
                guard let chosen = all.first(where: { $0.id == id }) else { return nil }
                // An earlier version of the same AI differs by what the user corrected, and that is known already.
                return (chosen, Suggestions.differences(chosen, from: all.filter { $0.engineID != chosen.engineID }))
            }
            if let (chosen, words) = found ?? nil { notice { $0.read(words, in: chosen, of: meeting, languages: languages) } }
        }
    }
}

/// Words to accept or to drop, of one meeting or of all. Nothing at all while there are none.
struct SuggestedWords: View {
    let model: AppModel
    var meeting: String?

    var body: some View {
        let words = model.suggestions.ready(besides: model.settings.keywords, in: meeting)
        if !words.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text(tr("Suggested")).fontWeight(.medium)
                    Spacer(minLength: Space.s)
                    if words.count > 1 { Button(tr("Accept all")) { withMotion { model.accept(words) } }.controlSize(.small) }
                }
                Flow(spacing: 6) { ForEach(words) { chip($0) } }
                Text(tr("Accept a word, and the AI will listen for it from the next meeting on. A dismissed one does not come back."))
                    .font(.small).foregroundStyle(Ink.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chip(_ word: Suggestions.Word) -> some View {
        let text = word.keyword.text
        return HStack(spacing: 0) {
            Button { withMotion { model.accept([word]) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.small.weight(.semibold)).foregroundStyle(Ink.quiet)
                    Text(text).fontWeight(.medium)
                }
                .padding(.leading, 10).padding(.trailing, 6).frame(minHeight: 24).contentShape(.rect)
            }
            .help("\(tr("The AI will listen for this word.")) \(reason(word))")
            .accessibilityLabel(tr("Accept \(text)")).accessibilityHint(reason(word))
            Button { withMotion { model.dismiss(text) } } label: {
                Image(systemName: "xmark").font(.small).foregroundStyle(Ink.quiet).frame(width: 24, height: 24).contentShape(.rect)
            }
            .help(tr("Never suggest this word again")).accessibilityLabel(tr("Dismiss \(text)"))
        }
        .buttonStyle(.plain).font(.detail).lineLimit(1)
        .background(.primary.opacity(0.06), in: .capsule)
    }

    private func reason(_ word: Suggestions.Word) -> String {
        let heard = word.keyword.heard.first.map { " " + tr("It was heard as “\($0)”.") } ?? ""
        return switch word.source {
        case .corrected: tr("You corrected it.") + heard
        case .person: tr("Somebody in your meetings is called that.")
        case .seen: tr("Said in \(word.meetings.count) meetings.") + heard
        }
    }
}
