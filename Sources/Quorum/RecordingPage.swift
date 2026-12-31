import AppKit
import QuorumCore
import SwiftUI

/// The meeting that is being recorded: what is heard on each side, the words as they are said, and the user's own notes.
struct RecordingPage: View {
    let model: AppModel
    let meeting: Meeting
    let notes: NotesDraft

    var body: some View {
        VStack(spacing: 10) {
            head
            GeometryReader { area in
                // Side by side when there is room for two columns of text.
                let wide = area.size.width >= 720
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                layout {
                    LiveText(model: model, meeting: meeting).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).paper()
                    column(tr("My notes"), hint: tr("⌘↩ marks this moment")) { NotesEditor(draft: notes, fills: true) }
                        .frame(maxWidth: wide ? 380 : .infinity, maxHeight: .infinity, alignment: .topLeading).paper()
                }
            }
        }
        .padding([.horizontal, .bottom], 10)
        .background(ClearTitlebar())
    }

    /// The time, large; beside it both sides as they sound now.
    private var head: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.l) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.s) {
                        RecordDot(size: 11)
                        LiveClock(live: model.live).font(.system(size: 34, weight: .semibold, design: .rounded))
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
                LiveWave(live: model.live).frame(height: 64)
                Button { model.stopRecording() } label: { Label(tr("Stop"), systemImage: "stop.fill") }.buttonStyle(PillButton(role: .stop))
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
        .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
        .paper()
    }

    private var tools: some View {
        HStack(spacing: Space.s) {
            Button { notes.mark(at: model.live.elapsed) } label: { Label(tr("Mark this moment"), systemImage: "star") }
                .keyboardShortcut(.return, modifiers: .command)
                .help(tr("Adds a starred line to your notes. The minutes give that moment priority. ⌘↩"))
            ConsentButton(language: model.settings.minutesLanguage.isEmpty ? L10n.language : model.settings.minutesLanguage)
        }
        .buttonStyle(PillButton()).fixedSize()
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

/// No page scrolls under the bar here, and then macOS puts a band of its own colour behind it.
private struct ClearTitlebar: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { Marker() }
    func updateNSView(_: NSView, context _: Context) {}

    private final class Marker: NSView {
        override func viewWillMove(toWindow new: NSWindow?) {
            window?.titlebarAppearsTransparent = false
            new?.titlebarAppearsTransparent = true
        }
    }
}

/// Both sides of the call as they sound now, over the width there is: the user above the line, the others below.
private struct LiveWave: View {
    let live: LiveLevels

    var body: some View {
        Canvas { context, size in
            let bar = 3.5, step = 7.0, count = min(Int(size.width / step), live.mic.count), middle = size.height / 2
            let left = size.width - Double(count) * step
            for i in 0..<count {
                let mine = Double(min(live.mic[live.mic.count - count + i], 1)), theirs = Double(min(live.system[live.system.count - count + i], 1))
                // What is older fades.
                let age = 0.35 + 0.65 * Double(i) / Double(max(count, 1)), x = left + Double(i) * step
                for (level, isUp, speaker) in [(mine, true, Speaker.me), (theirs, false, Speaker.remote(1))] {
                    let height = max(level * (middle - 2), bar), box = CGRect(x: x, y: isUp ? middle - 1 - height : middle + 1, width: bar, height: height)
                    context.fill(Path(roundedRect: box, cornerRadius: bar / 2), with: level < 0.03 ? .color(.primary.opacity(0.16)) : .color(Ink.bars(of: speaker).opacity(age)))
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
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.l)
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
