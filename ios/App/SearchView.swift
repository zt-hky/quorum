import QuorumCore
import SwiftUI

/// Finds meetings by name, people, notes and everything that was said.
struct SearchView: View {
    @Environment(PhoneModel.self) private var model
    @Binding var path: [String]
    @Binding var search: String
    /// The meetings with the words of the search; nil until they are known.
    @State private var found: Set<String>?
    @State private var spoken = SpokenWords()

    private struct Asked: Equatable { var text: String, meetings: [Meeting] }

    var body: some View {
        let shown = found.map { found in model.meetings.filter { found.contains($0.id) } } ?? []
        NavigationStack(path: Binding(get: { path }, set: { new in
            // The keyboard goes before the meeting comes, or iOS brings it back over the others found.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            path = new
        })) {
            List { ForEach(shown) { MeetingLink(meeting: $0) } }
                .listStyle(.plain)
                .overlay {
                    if search.isEmpty { Names(names: names) { search = $0 } } else if found != nil, shown.isEmpty { ContentUnavailableView.search(text: search) }
                }
                .toolbarTitleDisplayMode(.inlineLarge).navigationTitle(tr("Search"))
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("Names and what was said"))
                .navigationDestination(for: String.self) { MeetingView(id: $0) }
                .scrollDismissesKeyboard(.immediately)
                .task(id: Asked(text: search, meetings: model.meetings)) {
                    // Not at every letter of a word being typed.
                    if found != nil { try? await Task.sleep(for: .milliseconds(150)) }
                    guard !Task.isCancelled else { return }
                    // Also without words, so that the transcripts are read before the first one is typed.
                    let result = await spoken.meetings(with: search, in: model.meetings, of: model.library)
                    if !Task.isCancelled { found = search.isEmpty ? nil : result }
                }
        }
    }

    /// Who was in the meetings, the most frequent first.
    private var names: [String] {
        Dictionary(model.meetings.flatMap { Set($0.namedOthers) }.map { ($0, 1) }, uniquingKeysWith: +).sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(12).map(\.key)
    }
}

/// Before anything is typed: the people of the meetings, one tap each.
private struct Names: View {
    let names: [String]
    let choose: (String) -> Void

    var body: some View {
        if names.isEmpty {
            ContentUnavailableView(tr("Find anything that was said"), systemImage: "text.magnifyingglass", description: Text(tr("Type a word, a name or a part of a title.")))
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 22) {
                    ForEach(Array(names.enumerated()), id: \.element) { i, name in
                        Button { choose(name) } label: {
                            VStack(spacing: 8) {
                                let color = Ink.of(Speaker.remote(i % 4 + 1))
                                Text(String(name.split(separator: " ").last?.first ?? "?").uppercased()).font(.system(.title, design: .rounded, weight: .semibold)).foregroundStyle(color)
                                    .frame(width: 72, height: 72).background(color.opacity(0.15), in: .circle).dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityHidden(true)
                                Text(name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
        }
    }
}

/// Searches names, notes and transcripts away from the main thread. What was read of a meeting is kept until its files change.
private actor SpokenWords {
    private var cache: [String: (changed: Date, transcript: String?, words: Query.Index)] = [:]

    func meetings(with text: String, in meetings: [Meeting], of library: Library) -> Set<String> {
        let query = Query(text)
        var found: Set<String> = []
        for meeting in meetings {
            if Task.isCancelled { break }
            let words = words(of: meeting, library)
            if query.matches(([meeting.title, meeting.notes] + meeting.namedOthers).joined(separator: " ")) || words.map({ query.matches($0) }) == true { found.insert(meeting.id) }
        }
        return found
    }

    private func words(of meeting: Meeting, _ library: Library) -> Query.Index? {
        let folder = library.folder(meeting.id).appending(path: "transcripts")
        guard let changed = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        if let known = cache[meeting.id], known.changed == changed, known.transcript == meeting.transcriptID { return known.words }
        guard let transcript = library.chosenTranscript(meeting) else { return nil }
        let words = Query.Index(transcript.turns.flatMap(\.words))
        cache[meeting.id] = (changed, meeting.transcriptID, words)
        return words
    }
}
