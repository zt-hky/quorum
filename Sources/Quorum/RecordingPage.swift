import AppKit
import QuorumCore
import SwiftUI

/// The meeting that is being recorded: what is heard on each side, the words as they are said, and the user's own notes.
struct RecordingPage: View {
    let model: AppModel
    let meeting: Meeting
    let notes: NotesDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    RecordDot(size: 12)
                    LiveClock(live: model.live).font(.pageTitle)
                    VStack(alignment: .leading, spacing: 2) {
                        EditableText(text: Binding(get: { meeting.title }, set: { title in
                            guard !title.isEmpty else { return }
                            model.update(meeting.id) {
                                $0.title = title
                                $0.titleEdited = true
                            }
                        }), placeholder: tr("Meeting name")).font(.strong)
                        if let app = meeting.app { Text(app).font(.small).foregroundStyle(Ink.quiet) }
                    }
                    Spacer(minLength: Space.m)
                    Button { model.stopRecording() } label: { Label(tr("Stop"), systemImage: "stop.fill") }.buttonStyle(PillButton(role: .record))
                }
                SidesHeard(model: model)
                HStack(spacing: Space.m) {
                    Button { notes.mark(at: model.live.elapsed) } label: { Label(tr("Mark this moment"), systemImage: "star") }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(tr("Adds a starred line to your notes. The minutes give that moment priority. ⌘↩"))
                    ConsentButton(language: model.settings.minutesLanguage.isEmpty ? L10n.language : model.settings.minutesLanguage)
                }
            }
            .padding(.horizontal, Space.xxl).padding(.top, Space.s).padding(.bottom, Space.l)
            Divider()
            GeometryReader { area in
                // Side by side when there is room for two columns of text.
                let wide = area.size.width >= 720
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    LiveText(model: model, meeting: meeting).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Divider()
                    column(tr("My notes"), hint: tr("⌘↩ marks this moment")) { NotesEditor(draft: notes, fills: true) }
                        .frame(maxWidth: wide ? 420 : .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private func column(_ title: String, hint: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(title).font(.strong).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(hint).font(.small).foregroundStyle(Ink.quiet)
            }
            content()
        }
        .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
    }
}

/// Says in words that both sides of the call arrive. A side counts as heard once it made a sound in this recording.
private struct SidesHeard: View {
    let model: AppModel
    @State private var heard = (mine: false, theirs: false)

    var body: some View {
        let live = model.live
        let mine = side(tr("You"), live.mic, Ink.mine, heard.mine), theirs = side(tr("Others"), live.system, Ink.theirs, heard.theirs)
        // On one line when the window has the room, else the sentence below the two sides, else everything below each other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.xl) {
                mine
                theirs
                Spacer(minLength: 0)
                verdict.lineLimit(1).fixedSize()
            }
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.xl) {
                    mine
                    theirs
                }
                verdict
            }
            VStack(alignment: .leading, spacing: Space.s) {
                mine
                theirs
                verdict
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.detail)
        .onChange(of: live.elapsed, initial: true) {
            if !heard.mine, live.mic.contains(where: { $0 > 0.05 }) { heard.mine = true }
            if !heard.theirs, live.system.contains(where: { $0 > 0.05 }) { heard.theirs = true }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var verdict: some View {
        if let warning = model.recordingWarning {
            HStack(spacing: Space.s) {
                Label(warning.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Ink.warning)
                if let fix = warning.fix { Button(tr("Fix…"), action: fix).controlSize(.small) }
            }
        } else {
            Label(summary.text, systemImage: summary.symbol).foregroundStyle(summary.good ? AnyShapeStyle(Ink.done) : AnyShapeStyle(Ink.quiet))
        }
    }

    private var summary: (text: String, symbol: String, good: Bool) {
        switch heard {
        case (true, true): (tr("Both sides are heard"), "checkmark.circle.fill", true)
        case (true, false): (tr("You are heard. Nothing from the others yet."), "ear", false)
        case (false, true): (tr("The others are heard. Nothing from your microphone yet."), "ear", false)
        case (false, false): (tr("Listening…"), "ear", false)
        }
    }

    private func side(_ name: String, _ levels: [Float], _ color: Color, _ isHeard: Bool) -> some View {
        HStack(spacing: Space.s) {
            Text(name).fontWeight(.medium)
            LevelBars(levels: Array(levels.suffix(24)), color: color)
            Text(isHeard ? tr("heard") : tr("quiet")).foregroundStyle(Ink.quiet)
        }
        .lineLimit(1).fixedSize()
    }
}

/// What is said, as the light live engine hears it. Words that may still change are grey; the transcript of the meeting is
/// made after it ends.
private struct LiveText: View {
    let model: AppModel
    let meeting: Meeting

    var body: some View {
        let live = model.liveTranscript
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(tr("Live")).font(.strong).accessibilityAddTraits(.isHeader)
                Text(tr("draft")).font(.small).foregroundStyle(Ink.quiet)
                Spacer()
                Toggle(tr("Live transcript"), isOn: Bindable(model).showsLive)
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden().help(tr("Shows the words while they are said. The recording goes on either way."))
            }
            switch live.state {
            case .paused(let why): Label(why, systemImage: "pause.circle").font(.detail).foregroundStyle(Ink.warning)
            case .loading: Label(tr("Getting ready…"), systemImage: "hourglass").font(.detail).foregroundStyle(Ink.quiet)
            case .off, .on: EmptyView()
            }
            if live.lines.isEmpty {
                Text(live.state == .off ? tr("The live transcript is off. Everything is recorded, and transcribed after the meeting.") : tr("The words appear here as they are said."))
                    .font(.reading).foregroundStyle(Ink.quiet).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.m) {
                        ForEach(live.lines) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: Space.s) {
                                    Text(LiveTranscript.name(of: line.speaker, in: meeting.speakerNames)).font(.strong).foregroundStyle(Ink.of(line.speaker))
                                    Text(clock(line.t0)).font(.small.monospacedDigit()).foregroundStyle(Ink.quiet)
                                }
                                Text(Self.text(line)).font(.reading).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Stays with the newest line unless the user scrolled up to read; a few lines begin at the top.
                .defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)
            }
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.l)
    }

    private static func text(_ line: LiveTranscript.Line) -> AttributedString {
        var text = AttributedString(line.text)
        let from = text.index(text.startIndex, offsetByCharacters: min(max(line.settled, 0), line.text.count))
        text[from...].foregroundColor = Ink.quiet
        return text
    }
}

/// Copies one line that asks the others whether recording is fine, to paste into the chat of the call.
private struct ConsentButton: View {
    let language: String
    @State private var copied = false

    var body: some View {
        let line = Consent.line(language: language)
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(line, forType: .string)
            copied = true
            AccessibilityNotification.Announcement(tr("Copied")).post()
        } label: {
            Label(copied ? tr("Copied") : tr("Copy a line asking for consent"), systemImage: copied ? "checkmark" : "bubble.left.and.text.bubble.right")
        }
        .help(line)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
