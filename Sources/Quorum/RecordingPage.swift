import AppKit
import QuorumCore
import SwiftUI

/// The meeting that is being recorded: what is heard on each side, the words as they are said, and the user's own notes.
struct RecordingPage: View {
    let model: AppModel
    let meeting: Meeting
    let notes: NotesDraft

    var body: some View {
        VStack(spacing: 0) {
            head
            GeometryReader { area in
                // Side by side when there is room for two columns of text.
                let wide = area.size.width >= 720
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    LiveText(model: model, meeting: meeting).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Divider().padding(wide ? .vertical : .horizontal, Space.xl)
                    column(tr("My notes"), hint: tr("⌘↩ marks this moment")) { NotesEditor(draft: notes, fills: true) }
                        .frame(maxWidth: wide ? 340 : .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .padding(.horizontal, Space.xxl - Space.xl).padding(.top, Space.s)
    }

    /// The time, large; beside it both sides as they sound now.
    private var head: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.l) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.s) {
                        RecordDot(size: 11)
                        LiveClock(live: model.live).font(.system(size: 30, weight: .semibold))
                    }
                    EditableText(text: Binding(get: { meeting.title }, set: { title in
                        guard !title.isEmpty else { return }
                        model.update(meeting.id) {
                            $0.title = title
                            $0.titleEdited = true
                        }
                    }), placeholder: tr("Meeting name")).font(.strong)
                    if let app = meeting.app { Text(app).font(.small).foregroundStyle(Ink.quiet) }
                    if let before = model.meeting(meeting.continues) { Text(tr("Continues “\(before.title)”")).font(.small).foregroundStyle(Ink.quiet).lineLimit(1) }
                }
                .frame(minWidth: 150, maxWidth: 280, alignment: .leading)
                LiveWave(live: model.live).frame(height: 48)
                Button { model.stopRecording() } label: { Label(tr("Stop"), systemImage: "stop.fill") }.prominentButton().tint(Ink.recordFill)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.m) {
                    SidesHeard(model: model)
                    Spacer(minLength: Space.m)
                    tools
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    SidesHeard(model: model)
                    tools
                }
            }
        }
        .padding(.horizontal, Space.xl).padding(.bottom, Space.l)
    }

    private var tools: some View {
        HStack(spacing: Space.s) {
            Button { notes.mark(at: model.live.elapsed) } label: { Label(tr("Mark this moment"), systemImage: "star") }
                .keyboardShortcut(.return, modifiers: .command)
                .help(tr("Adds a starred line to your notes. The minutes give that moment priority. ⌘↩"))
            ConsentButton(language: model.settings.minutesLanguage.isEmpty ? L10n.language : model.settings.minutesLanguage)
        }
        .glassButton().fixedSize()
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

/// Both sides of the call as they sound now, over the width there is: the user above the line, the others below.
private struct LiveWave: View {
    let live: LiveLevels

    var body: some View {
        Canvas { context, size in
            let bar = 3.5, step = 7.0, count = min(Int(size.width / step), live.mic.count), middle = size.height / 2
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

/// Says in words that both sides of the call arrive. A side counts as heard once it made a sound in this recording.
private struct SidesHeard: View {
    let model: AppModel
    @State private var heard = (mine: false, theirs: false)

    var body: some View {
        let live = model.live
        let mine = side(tr("You"), Ink.mine, heard.mine), theirs = side(tr("Others"), Ink.theirs, heard.theirs)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.xl) {
                mine
                theirs
            }
            warning
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.detail)
        .onChange(of: live.seconds, initial: true) {
            if !heard.mine, live.mic.contains(where: { $0 > 0.05 }) { heard.mine = true }
            if !heard.theirs, live.system.contains(where: { $0 > 0.05 }) { heard.theirs = true }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var warning: some View {
        if let warning = model.recordingWarning {
            HStack(spacing: Space.s) {
                Label(warning.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Ink.warning)
                if let fix = warning.fix { Button(tr("Fix…"), action: fix).controlSize(.small) }
            }
        }
    }

    private func side(_ name: String, _ color: Color, _ isHeard: Bool) -> some View {
        HStack(spacing: Space.s) {
            Text(name).fontWeight(.medium)
            Circle().fill(isHeard ? color : .primary.opacity(0.2)).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(isHeard ? tr("heard") : tr("quiet")).foregroundStyle(Ink.quiet)
        }
        .lineLimit(1).fixedSize()
    }
}

/// What is said, as the light live engine hears it. The transcript of the meeting is made after it ends.
private struct LiveText: View {
    let model: AppModel
    let meeting: Meeting

    var body: some View {
        let live = model.liveTranscript
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                if live.isShown { ThinkingMark(size: 13, isOn: live.isAtWork) }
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
                LiveWords(lines: live.lines, names: meeting.speakerNames).padding(.horizontal, -Space.m)
            }
        }
        .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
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
