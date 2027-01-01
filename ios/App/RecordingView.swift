import QuorumCore
import SwiftUI

/// The running recording: its time and sound, the words as they are said, and a line for notes.
struct RecordingView: View {
    @Environment(PhoneModel.self) private var model
    @State private var note = ""
    @State private var asksToStop = false
    @State private var starred = 0
    @FocusState private var writes: Bool

    var body: some View {
        if let recording = model.recording {
            VStack(spacing: 0) {
                head(recording)
                if let warning = recording.meter.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Ink.warning.opacity(0.1), in: .rect(cornerRadius: 12)).padding(.horizontal, 20)
                }
                LiveWords()
                foot
            }
            .confirmationDialog(tr("End this recording?"), isPresented: $asksToStop, titleVisibility: .visible) {
                Button(tr("Stop and save"), role: .destructive, action: model.stop)
                Button(tr("Keep recording"), role: .cancel) {}
            }
            .sensoryFeedback(.success, trigger: starred)
        }
    }

    private func head(_ recording: PhoneModel.Recording) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button(tr("Back to the meetings"), systemImage: "chevron.down") { model.showsRecording = false }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                Spacer()
                HStack(spacing: 10) {
                    RecordDot()
                    Text(clock(recording.meter.elapsed)).font(.title2.weight(.semibold)).monospacedDigit().accessibilityLabel(tr("Recording"))
                        .accessibilityValue(clock(recording.meter.elapsed))
                }
                Spacer()
                Button(tr("Stop"), systemImage: "stop.fill") { asksToStop = true }.labelStyle(.iconOnly).buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(Ink.recordFill)
            }
            .controlSize(.large)
            Levels(levels: recording.meter.levels).frame(height: 44)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private var foot: some View {
        HStack(spacing: 10) {
            TextField(tr("Quick note"), text: $note).focused($writes).submitLabel(.send).onSubmit {
                model.note(note)
                note = ""
                // The next note is often not far.
                writes = true
            }
            .padding(.horizontal, 16).frame(minHeight: 46).glassEffect(.regular.interactive(), in: .capsule)
            Button(tr("Mark this moment"), systemImage: "star.fill") {
                model.note(note, starred: true)
                note = ""
                starred += 1
            }
            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(Ink.warning)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}

/// The loudness of the last nine seconds.
private struct Levels: View {
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(levels.count), middle = size.height / 2
            for (i, level) in levels.enumerated() {
                // Quiet speech must be seen too.
                let height = max(CGFloat(level.squareRoot()) * size.height, 2)
                context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step + 0.5, y: middle - height / 2, width: max(step - 1.5, 1), height: height), cornerRadius: 1), with: .color(Ink.mine))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The words as they are said, and the notes between them by their time. The newest stay in view until somebody scrolls up.
private struct LiveWords: View {
    @Environment(PhoneModel.self) private var model

    private struct Row: Identifiable {
        var id: String, t: Double, line: LiveLine? = nil, note: Moments.Stamp? = nil
    }

    var body: some View {
        let rows = rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if rows.isEmpty { Text(hint).foregroundStyle(Ink.quiet).frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).padding(.top, 60) }
                ForEach(rows) { row in
                    if let line = row.line {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(clock(line.t0)).font(.caption).monospacedDigit().foregroundStyle(Ink.quiet)
                            words(line).font(.title3)
                        }
                    } else if let note = row.note {
                        Label(note.words.isEmpty ? tr("Marked at \(note.clock)") : note.words, systemImage: note.isStarred ? "star.fill" : "pencil").font(.callout)
                            .foregroundStyle(note.isStarred ? Ink.warning : Ink.mine).padding(.horizontal, 12).padding(.vertical, 8)
                            .background((note.isStarred ? Ink.warning : Ink.mine).opacity(0.1), in: .rect(cornerRadius: 12))
                    }
                }
                if !rows.isEmpty, case .paused(let why) = model.live.state { Text(why).font(.footnote).foregroundStyle(Ink.quiet) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
    }

    private var hint: String {
        switch model.live.state {
        case .paused(let why): why
        case .loading: tr("Getting ready to listen…")
        case .on: tr("The words appear here as they are said.")
        case .off: tr("The phone may be locked. The recording goes on.")
        }
    }

    private var rows: [Row] {
        let notes = model.recording.flatMap { model.meeting($0.id)?.notes } ?? ""
        let marks = notes.split(whereSeparator: \.isNewline).enumerated().compactMap { i, line in
            Moments.stamp(of: String(line)).map { Row(id: "n\(i)", t: seconds(ofClock: $0.clock) ?? 0, note: $0) }
        }
        return (model.live.lines.map { Row(id: "l\($0.id)", t: $0.t0, line: $0) } + marks).sorted { $0.t < $1.t }
    }

    /// What may still change steps back.
    private func words(_ line: LiveLine) -> Text {
        let settled = min(max(line.settled, 0), line.text.count), cut = line.text.index(line.text.startIndex, offsetBy: settled)
        var text = AttributedString(line.text[..<cut]), open = AttributedString(line.text[cut...])
        open.foregroundColor = .secondary
        text.append(open)
        return Text(text)
    }
}
