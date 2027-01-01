import QuorumCore
import SwiftUI
import TipKit

/// The running recording: its time and sound, the words as they are said, and under the thumb what one does meanwhile.
struct RecordingView: View {
    @Environment(PhoneModel.self) private var model
    @State private var note = ""
    @State private var asksToStop = false
    @State private var starred = 0
    /// The line for a note is open, in the place of the buttons.
    @State private var notes = false

    var body: some View {
        if let recording = model.recording {
            LiveWords()
                .safeAreaBar(edge: .top, spacing: 0) {
                    VStack(spacing: 12) {
                        head(recording.meter)
                        Warning(meter: recording.meter)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8).background { Aura(meter: recording.meter).ignoresSafeArea() }
                }
                .safeAreaBar(edge: .bottom, spacing: 0) { Group { if notes { NoteLine(text: $note, mark: star, keep: keep) { withMotion { notes = false } } } else { deeds } }.padding(.horizontal, 20).padding(.vertical, 12) }
                // Large words would be read through the time.
                .scrollEdgeEffectStyle(.hard, for: .all)
                .sensoryFeedback(.success, trigger: starred)
                .onAppear { StarTip.recordingShown() }
        }
    }

    private func head(_ meter: PhoneModel.Meter) -> some View {
        VStack(spacing: 10) {
            HStack {
                Button(tr("Back to the meetings"), systemImage: "chevron.down") {
                    keep()
                    model.showsRecording = false
                }
                .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).popoverTip(IslandTip())
                Spacer()
                RecordDot().padding(.trailing, 14)
            }
            // Read from across the table. Beside the keyboard the words need the room more.
            if !notes { Elapsed(meter: meter).font(.system(.largeTitle, design: .rounded, weight: .bold)).scaleEffect(1.7).padding(.vertical, 14).dynamicTypeSize(...DynamicTypeSize.accessibility1) }
            Levels(meter: meter).frame(height: notes ? 28 : 64)
        }
    }

    /// Mark, stop, note: the largest in the middle, each in reach of either thumb.
    private var deeds: some View {
        HStack(spacing: 18) {
            deed(tr("Mark this moment"), "star.fill", Ink.warning) { star() }.symbolEffect(.bounce, value: starred).popoverTip(StarTip())
            Button { asksToStop = true } label: {
                RoundedRectangle(cornerRadius: 9).fill(.white).frame(width: 30, height: 30).frame(width: 84, height: 84).background(Ink.recordFill, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).accessibilityLabel(tr("Stop")).sensoryFeedback(.impact(weight: .heavy), trigger: asksToStop)
            // On the button itself, because iOS points the question at the view it belongs to.
            .confirmationDialog(tr("End this recording?"), isPresented: $asksToStop, titleVisibility: .visible) {
                Button(tr("Stop and save"), role: .destructive) {
                    keep()
                    model.stop()
                }
                Button(tr("Keep recording"), role: .cancel) {}
            }
            deed(tr("Quick note"), "square.and.pencil", Ink.mine) { withMotion { notes = true } }
        }
        .padding(8).glassEffect(.regular, in: .capsule).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func deed(_ title: String, _ symbol: String, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.title2.weight(.semibold)).foregroundStyle(color).frame(width: 76, height: 84).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(title).accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private func star() {
        model.note(note, starred: true)
        note = ""
        starred += 1
        StarTip().invalidate(reason: .actionPerformed)
    }

    /// A note that was typed but not sent is a note too.
    private func keep() {
        model.note(note)
        note = ""
    }
}

/// A line for a note, with the star and the button that ends the writing. Beside a recording and beside the player.
struct NoteLine: View {
    @Binding var text: String
    let mark: () -> Void, keep: () -> Void, close: () -> Void
    @FocusState private var writes: Bool

    var body: some View {
        HStack(spacing: 10) {
            TextField(tr("Quick note"), text: $text).focused($writes).submitLabel(.send).onSubmit {
                keep()
                // The next note is often not far.
                writes = true
            }
            .padding(.horizontal, 16).frame(minHeight: 46)
            // The field itself is only as high as its text.
            .contentShape(.capsule).onTapGesture { writes = true }
            .glassEffect(.regular.interactive(), in: .capsule)
            Button(tr("Mark this moment"), systemImage: "star.fill", action: mark).labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(Ink.warning)
            Button(tr("Close"), systemImage: "checkmark") {
                keep()
                close()
            }
            .labelStyle(.iconOnly).buttonStyle(.glassProminent).buttonBorderShape(.circle).controlSize(.large).tint(Ink.fill)
        }
        .onAppear { writes = true }
        .onChange(of: writes) { if !writes, text.isEmpty { close() } }
    }
}

// What reads the meter is a view of its own: the meter changes ten times a second, and the words and the notes around it do not.

/// The time of the running recording.
struct Elapsed: View {
    let meter: PhoneModel.Meter

    var body: some View {
        let time = clock(meter.elapsed)
        Text(time).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).accessibilityLabel(tr("Recording, \(time)")).accessibilityAddTraits(.updatesFrequently)
    }
}

/// A light behind the time that grows with the voices in the room.
private struct Aura: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let meter: PhoneModel.Meter

    var body: some View {
        // Of the last half second, so that it breathes and does not flicker.
        let loud = still ? 0.3 : CGFloat(meter.levels.suffix(5).reduce(0, +) / 5).squareRoot()
        ZStack {
            Ellipse().fill(Ink.mine.opacity(0.30)).frame(width: 300, height: 170).scaleEffect(0.75 + loud * 0.7).offset(x: -50)
            Ellipse().fill(Ink.theirs.opacity(0.26)).frame(width: 240, height: 140).scaleEffect(0.7 + loud * 0.8).offset(x: 80, y: 30)
        }
        .blur(radius: 50).animation(.smooth(duration: 0.4), value: loud).accessibilityHidden(true)
    }
}

private struct Warning: View {
    let meter: PhoneModel.Meter

    var body: some View {
        if let warning = meter.warning {
            Label(warning, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Ink.warning.opacity(0.1), in: .rect(cornerRadius: 12))
        }
    }
}

/// The loudness of the last nine seconds, or of fewer.
struct Levels: View {
    let meter: PhoneModel.Meter
    var last = 90
    var color = Ink.mine

    var body: some View {
        let levels = meter.levels.suffix(last)
        Canvas { context, size in
            let step = size.width / CGFloat(levels.count), middle = size.height / 2
            for (i, level) in levels.enumerated() {
                // Quiet speech must be seen too.
                let height = max(CGFloat(level.squareRoot()) * size.height, 2)
                context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step + 0.5, y: middle - height / 2, width: max(step - 1.5, 1), height: height), cornerRadius: step / 2), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The words as they are said, and the notes between them by their time. The newest stay in view until somebody scrolls up.
private struct LiveWords: View {
    @Environment(PhoneModel.self) private var model
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var follows = true
    @State private var isMoved = false

    private struct Row: Identifiable {
        var id: String, t: Double, line: LiveLine? = nil, note: Moments.Stamp? = nil
    }

    var body: some View {
        let rows = rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if rows.isEmpty {
                    VStack(spacing: 14) {
                        if listens { ThinkingMark(size: 24) }
                        Text(hint).foregroundStyle(Ink.quiet).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 60)
                }
                ForEach(rows) { row in
                    if let line = row.line {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(clock(line.t0)).font(.caption).monospacedDigit().foregroundStyle(Ink.quiet)
                            words(line).font(.title3)
                        }
                        .accessibilityElement(children: .combine)
                    } else if let note = row.note {
                        Label(note.words.isEmpty ? tr("Marked at \(note.clock)") : note.words, systemImage: note.isStarred ? "star.fill" : "pencil").font(.callout)
                            .foregroundStyle(note.isStarred ? Ink.warning : Ink.mine).padding(.horizontal, 12).padding(.vertical, 8)
                            .background((note.isStarred ? Ink.warning : Ink.mine).opacity(0.1), in: .rect(cornerRadius: 12))
                    }
                }
                if !rows.isEmpty, listens { ThinkingMark(size: 13) }
                if !rows.isEmpty, case .paused(let why) = model.live.state { Text(why).font(.footnote).foregroundStyle(Ink.quiet) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollPosition($position)
        // New words and the keyboard both move the end.
        .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentSize.height, $0.containerSize.height] } action: { _, _ in
            if follows, !isMoved { position.scrollTo(edge: .bottom) }
        }
        .onScrollPhaseChange { _, phase, context in
            let wasMoved = isMoved
            // The page also scrolls by itself, which is nobody's wish to stay there.
            isMoved = phase != .idle && phase != .animating
            // Two lines may have come while the finger was down.
            if phase == .idle, wasMoved { follows = context.geometry.visibleRect.maxY > context.geometry.contentSize.height - 80 }
        }
        // Who writes a note or marks a moment wants to see it arrive.
        .onChange(of: rows.count { $0.note != nil }) { showLatest() }
        .overlay(alignment: .bottom) {
            if !follows { Button(tr("Latest"), systemImage: "arrow.down", action: showLatest).buttonStyle(.glass).controlSize(.large).padding(.bottom, 8) }
        }
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
    }

    private func showLatest() {
        follows = true
        position.scrollTo(edge: .bottom)
    }

    private var listens: Bool { model.live.state == .on || model.live.state == .loading }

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
