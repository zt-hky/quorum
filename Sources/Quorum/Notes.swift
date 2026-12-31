import AppKit
import QuorumCore
import SwiftUI

extension Notification.Name {
    /// Posted before the app ends, for what is typed and not saved yet. Sent by `saveNow`, which then writes it to disk.
    static let quorumSaves = Notification.Name("quorumSaves")
}

/// The notes of a meeting while they are typed. The meeting file is written when the typing pauses, not at every letter, and
/// lines that arrive from elsewhere (a note typed into the recording card) are kept.
@MainActor @Observable
final class NotesDraft {
    var text = "" { didSet { if text != saved { schedule() } } }
    /// Counted up to ask the editor to put the cursor at the end.
    private(set) var jumps = 0
    @ObservationIgnored private var saved = ""
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var quit: NSObjectProtocol?
    @ObservationIgnored var save: (String) -> Void = { _ in }

    init() {
        // Delivered at once, in the thread that posts.
        quit = NotificationCenter.default.addObserver(forName: .quorumSaves, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    /// What the meeting file holds now.
    func take(_ stored: String) {
        guard stored != saved else { return }
        if text == saved { text = stored } else if stored.hasPrefix(saved) { text += stored.dropFirst(saved.count) } else { text = stored }
        saved = stored
        if text != saved { schedule() }
    }

    func flush() {
        pending?.cancel()
        guard text != saved else { return }
        saved = text
        save(text)
    }

    /// A line `[12:34] ★ ` at the end, ready for a word about why.
    func mark(at seconds: Double) {
        text = Moments.adding(Moments.line(at: seconds) + " ", to: text)
        flush()
        jumps += 1
    }

    private func schedule() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.flush() }
        }
    }
}

struct NotesEditor: View {
    @Bindable var draft: NotesDraft
    /// Fills the height it is given and scrolls inside; otherwise it grows with the text.
    var fills = false
    /// Said below the placeholder, where the page has more to tell.
    var hint: String?
    @FocusState private var focused: Bool

    var body: some View {
        JumpingEditor(text: $draft.text, jumps: draft.jumps)
            .font(.reading).lineSpacing(4).scrollContentBackground(.hidden).scrollDisabled(!fills)
            .focused($focused)
            .frame(minHeight: 180, maxHeight: fills ? .infinity : nil, alignment: .topLeading).fixedSize(horizontal: false, vertical: !fills).padding(.leading, -5)
            .overlay(alignment: .topLeading) {
                if draft.text.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(tr("Type what matters. The AI gives your notes priority in the minutes.")).font(.reading)
                        if let hint { Text(hint).font(.small) }
                    }
                    .foregroundStyle(.tertiary).allowsHitTesting(false)
                }
            }
            .accessibilityLabel(tr("Notes"))
            .onChange(of: draft.jumps) { focused = true }
            .onDisappear { draft.flush() }
    }
}
