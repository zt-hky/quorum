import AppKit
import QuorumCore
import SwiftUI

/// The meeting that is being recorded: the user's own notes, what is heard on each side, and the words once they are said.
struct RecordingPage: View {
    let model: AppModel
    let meeting: Meeting
    let notes: NotesDraft

    /// Words are read in a column no wider than this, and the notes beside them in one of their own.
    private static let words: CGFloat = 680, notesWidth: CGFloat = 340

    var body: some View {
        GeometryReader { area in
            // Until something was said, the notes are the page.
            let hasWords = !model.liveTranscript.lines.isEmpty
            let wide = hasWords && area.size.width >= 720
            // Never another view around the notes for another arrangement: the cursor and what is typed stay where they are.
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            VStack(alignment: .leading, spacing: Space.l) {
                head
                if let warning = model.panel.warning { warningRow(warning) }
                VStack(alignment: .leading, spacing: Space.m) {
                    LiveRow(model: model)
                    Divider()
                    layout {
                        if hasWords {
                            LiveWords(lines: model.liveTranscript.lines, names: meeting.speakerNames).padding(.horizontal, -Space.m)
                                .frame(maxWidth: Self.words, maxHeight: .infinity, alignment: .topLeading)
                            Divider().padding(wide ? .horizontal : .vertical, wide ? Space.xl : Space.m)
                        }
                        VStack(alignment: .leading, spacing: Space.s) {
                            if hasWords { Text(tr("My notes")).font(.strong).frame(minHeight: 24).accessibilityAddTraits(.isHeader) }
                            NotesEditor(draft: notes, fills: true, hint: tr("⌘↩ marks this moment"))
                        }
                        .frame(maxWidth: wide ? Self.notesWidth : Self.words, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
            // One width in every state, so that nothing above the words and notes moves when the first words arrive.
            .frame(maxWidth: Self.words + 2 * Space.xl + Self.notesWidth, maxHeight: .infinity, alignment: .topLeading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.xxl).padding(.top, Space.xl).padding(.bottom, Space.l)
        }
    }

    /// One row in every width: the time, the name, both sides as they sound now, and what can be done.
    private var head: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    RecordDot(size: 11)
                    LiveClock(live: model.live).font(.title.weight(.semibold)).fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    EditableText(text: Binding(get: { meeting.title }, set: { title in
                        guard !title.isEmpty else { return }
                        model.update(meeting.id) {
                            $0.title = title
                            $0.titleEdited = true
                        }
                    }), placeholder: tr("Meeting name"))
                    .font(.pageTitle).lineLimit(2).accessibilityAddTraits(.isHeader)
                    if let about { Text(about).font(.small).foregroundStyle(Ink.quiet).lineLimit(1).help(about) }
                }
            }
            // The name takes what it needs, the waveform what is left.
            .layoutPriority(1)
            LiveWave(live: model.live).frame(minWidth: 24, maxWidth: .infinity).frame(height: 28).onTheTitle()
            HStack(spacing: Space.xs) {
                PanelButton(symbol: "star", help: tr("Adds a starred line to your notes. The minutes give that moment priority. ⌘↩")) { notes.mark(at: model.live.elapsed) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel(tr("Mark this moment"))
                ConsentButton(language: model.settings.minutesLanguage.isEmpty ? L10n.language : model.settings.minutesLanguage)
                Button { model.stopRecording() } label: { Label(tr("Stop"), systemImage: "stop.fill") }
                    .buttonStyle(PillButton(role: .record))
                    .help(tr("Stop recording (\(model.settings.shortcut.label))")).accessibilityLabel(tr("Stop recording"))
            }
            .onTheTitle()
        }
    }

    /// Where the call is held, and what this recording goes on from.
    private var about: String? {
        let parts = [meeting.app, model.meeting(meeting.continues).map { tr("Continues “\($0.title)”") }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func warningRow(_ warning: RecordingWarning) -> some View {
        HStack(spacing: Space.m) {
            Label(warning.text, systemImage: "exclamationmark.triangle.fill").font(.detail).foregroundStyle(Ink.warning)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let fix = warning.fix { Button(tr("Fix…"), action: fix).buttonStyle(PillButton()) }
        }
        .padding(.leading, Space.m).padding(.trailing, Space.xs).frame(minHeight: 36)
        .background(Ink.warning.opacity(0.1), in: .rect(cornerRadius: Radius.chip))
    }
}

private extension View {
    /// Centred on the capitals of the name of the meeting, for what has no line of text of its own to sit on.
    func onTheTitle() -> some View { alignmentGuide(.firstTextBaseline) { $0.height / 2 + 7 } }
}

/// Both sides of the call as they sound now, over the width there is: the user above the line, the others below.
private struct LiveWave: View {
    let live: LiveLevels

    var body: some View {
        Canvas { context, size in
            let bar = 3.5, step = 7.0, count = min(Int(size.width / step), live.mic.count), middle = size.height / 2
            // A stump of it says nothing.
            guard count >= 12 else { return }
            let left = size.width - Double(count) * step, levels = (mine: live.mic.suffix(count).map(Double.init), theirs: live.system.suffix(count).map(Double.init))
            // Looked up once, not for each bar.
            let still = context.resolve(.color(.primary.opacity(0.16))), colors = [Speaker.me, Speaker.remote(1)].map { context.resolve(.color(Ink.bars(of: $0))) }
            for i in 0..<count {
                // What is older fades.
                let age = 0.35 + 0.65 * Double(i) / Double(max(count, 1)), x = left + Double(i) * step
                for (level, isUp) in [(min(levels.mine[i], 1), true), (min(levels.theirs[i], 1), false)] {
                    let height = max(level * (middle - 2), bar), box = CGRect(x: x, y: isUp ? middle - 1 - height : middle + 1, width: bar, height: height)
                    context.opacity = level < 0.03 ? 1 : age
                    context.fill(Path(roundedRect: box, cornerRadius: bar / 2), with: level < 0.03 ? still : colors[isUp ? 0 : 1])
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Where the live transcript stands, and its switch. The transcript of the meeting is made after it ends.
private struct LiveRow: View {
    let model: AppModel

    var body: some View {
        let live = model.liveTranscript
        HStack(spacing: Space.s) {
            Group {
                switch live.state {
                case .loading, .on: ThinkingMark(size: 13)
                case .paused: Image(systemName: "pause.circle").foregroundStyle(Ink.warning)
                case .off: Image(systemName: "captions.bubble").foregroundStyle(Ink.quiet)
                }
            }
            .frame(width: 16).accessibilityHidden(true)
            sentence(live).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.m)
            Toggle(tr("Live transcript"), isOn: Bindable(model).showsLive)
                .toggleStyle(.switch).controlSize(.mini).fixedSize().help(tr("Shows the words while they are said. The recording goes on either way."))
        }
        .font(.detail).frame(minHeight: 24)
    }

    private func sentence(_ live: LiveTranscript) -> Text {
        switch live.state {
        case .paused(let why): Text(why).foregroundStyle(Ink.warning)
        case .loading: Text(tr("Getting ready…")).foregroundStyle(Ink.quiet)
        case .on: Text(live.lines.isEmpty ? tr("Words appear here when somebody speaks.") : tr("Draft")).foregroundStyle(Ink.quiet)
        case .off: Text(tr("Everything is recorded, and transcribed after the meeting.")).foregroundStyle(Ink.quiet)
        }
    }
}

/// Copies one line that asks the others whether recording is fine, to paste into the chat of the call.
private struct ConsentButton: View {
    let language: String
    @State private var copied = false

    var body: some View {
        let line = Consent.line(language: language)
        PanelButton(symbol: copied ? "checkmark" : "bubble.left.and.text.bubble.right",
                    help: copied ? tr("Copied") : tr("Copy a line asking for consent") + ": " + line) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(line, forType: .string)
            copied = true
            AccessibilityNotification.Announcement(tr("Copied")).post()
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
