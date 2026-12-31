import QuorumCore
import SwiftUI

// Several versions of one meeting side by side. Which AI wrote what stays hidden until the user picks, so the name does not decide.

/// The order is fixed for a meeting but unrelated to the order in Settings.
private func shuffled<T: Identifiable>(_ items: [T], _ meeting: Meeting) -> [T] where T.ID == String {
    func rank(_ id: String) -> UInt64 {
        (meeting.id + id).utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
    return items.sorted { rank($0.id) < rank($1.id) }
}

private struct ColumnHeader: View {
    let letter: Int
    let id: String
    let name: String
    let detail: String
    let hidden: Bool
    let chosen: Bool
    let pick: () -> Void

    var body: some View {
        let mark = ["A", "B", "C", "D", "E", "F", "G", "H"][min(letter, 7)]
        HStack(spacing: 10) {
            if hidden {
                Text(mark).font(.title3.weight(.bold)).frame(width: 32, height: 32).background(.primary.opacity(0.08), in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
            } else {
                AITile(id: VersionID.maker(of: id))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(hidden ? tr("Version \(mark)") : name).font(.strong).lineLimit(1)
                Text(hidden ? tr("Choose to see which AI") : detail).font(.small.monospacedDigit()).foregroundStyle(Ink.quiet).lineLimit(2)
            }
            Spacer(minLength: 4)
            if chosen, !hidden {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Ink.mine).help(tr("This version is in use")).accessibilityLabel(tr("In use"))
            } else {
                Button(tr("Choose"), action: pick).help(tr("Use this version"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The row above the columns: what this is, and the way back to the document.
private struct ComparisonBar<Controls: View>: View {
    let hint: String
    let hidden: Bool
    let reveal: () -> Void
    let done: () -> Void
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: Space.l) {
            controls
            Text(hint).foregroundStyle(Ink.quiet).lineLimit(2)
            Spacer()
            if hidden { Button(tr("Show AI names"), action: reveal) }
            Button(tr("Done"), action: done).keyboardShortcut(.cancelAction)
        }
        .font(.detail).padding(.horizontal, Space.xxl).padding(.top, Space.s).padding(.bottom, Space.l)
    }
}

struct TranscriptComparison: View {
    let model: AppModel
    let meeting: Meeting
    let transcripts: [Transcript]
    let done: () -> Void
    @State private var onlyDifferences = true
    @State private var revealed = false
    @State private var rows: [Comparison.Row]?
    /// Share of words that differ from the version the user corrected, by transcript. Minutes of work on a long meeting, so not in `body`.
    @State private var errors: [String: Double] = [:]

    var body: some View {
        let columns = shuffled(transcripts, meeting), hidden = !meeting.transcriptPicked && !revealed
        VStack(spacing: 0) {
            ComparisonBar(hint: tr("Click a word to hear that moment again."), hidden: hidden, reveal: { revealed = true }, done: done) {
                Toggle(tr("Only show differences"), isOn: $onlyDifferences).toggleStyle(.switch).controlSize(.small)
            }
            HStack(alignment: .top, spacing: Space.xl) {
                Color.clear.frame(width: 96, height: 1)
                ForEach(Array(columns.enumerated()), id: \.element.id) { i, t in
                    ColumnHeader(letter: i, id: t.id, name: t.title, detail: detail(t), hidden: hidden, chosen: t.id == meeting.transcriptID) {
                        model.pick(transcript: t.id, in: meeting.id)
                    }
                }
            }
            .padding(.horizontal, Space.xxl).padding(.bottom, Space.m)
            Divider()
            if let rows {
                let shown = onlyDifferences ? rows.filter(\.differs) : rows
                if shown.isEmpty {
                    ContentUnavailableView(tr("All versions are the same"), systemImage: "equal.circle")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(shown) { row in
                                HStack(alignment: .top, spacing: Space.xl) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(meeting.name(of: row.speaker)).font(.detail.weight(.semibold)).foregroundStyle(Ink.of(row.speaker)).lineLimit(2)
                                        TimeChip(time: row.t0, player: model.player)
                                    }.frame(width: 96, alignment: .leading)
                                    ForEach(row.cells.indices, id: \.self) { i in
                                        // One thing to read for VoiceOver, not a link per word.
                                        Text(Self.text(row.cells[i])).font(.reading).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
                                            .accessibilityElement(children: .ignore)
                                            .accessibilityLabel(row.cells[i].isEmpty ? tr("Nothing heard") : row.cells[i].map(\.text).joined(separator: " "))
                                    }
                                }
                                .padding(.vertical, Space.l)
                                Divider()
                            }
                        }.padding(.horizontal, Space.xxl)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: transcripts) {
            let input = shuffled(transcripts, meeting), all = transcripts
            rows = await Task.detached { Comparison(input).rows }.value
            guard let reference = all.first(where: \.edited) else { return errors = [:] }
            errors = await Task.detached {
                Dictionary(uniqueKeysWithValues: all.filter { $0.id != reference.id }.compactMap { t in Align.wordErrorRate(t, reference: reference).map { (t.id, $0) } })
            }.value
        }
    }

    private func detail(_ t: Transcript) -> String {
        let speed = t.seconds > 0 ? meeting.duration / t.seconds : 0
        var text = tr("\(t.wordCount) words, \(Int(speed.rounded())) times real time")
        if let rate = errors[t.id] {
            text += tr(", \((rate * 100).formatted(.number.precision(.fractionLength(1)).locale(L10n.locale)))% wrong against your edited version")
        }
        return text
    }

    /// Words that differ carry an underline besides the tint: colour alone would not tell everybody.
    private static func text(_ tokens: [Comparison.Token]) -> AttributedString {
        guard !tokens.isEmpty else {
            var none = AttributedString(tr("Nothing heard"))
            none.foregroundColor = Ink.quiet
            return none
        }
        var out = AttributedString()
        for token in tokens {
            var word = AttributedString(token.text)
            word.link = URL(string: "quorum-seek:///\(token.t)")
            word.foregroundColor = .primary
            if token.differs {
                word.backgroundColor = Ink.theirs.opacity(0.22)
                word.underlineStyle = .single
            }
            out += word + AttributedString(" ")
        }
        return out
    }
}

struct MinutesComparison: View {
    let model: AppModel
    let meeting: Meeting
    let runs: [MinutesRun]
    let done: () -> Void
    @State private var revealed = false

    var body: some View {
        let columns = shuffled(runs, meeting), hidden = !meeting.minutesPicked && !revealed
        VStack(spacing: 0) {
            ComparisonBar(hint: hidden ? tr("Read, then choose the best one. The AI names appear after you choose.") : "", hidden: hidden,
                          reveal: { revealed = true }, done: done) {}
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(columns.enumerated()), id: \.element.id) { i, run in
                        VStack(alignment: .leading, spacing: 0) {
                            ColumnHeader(letter: i, id: run.id, name: run.title, detail: detail(run), hidden: hidden, chosen: run.id == meeting.minutesID) {
                                model.update(meeting.id) {
                                    $0.minutesID = run.id
                                    $0.minutesPicked = true
                                }
                            }.padding(.vertical, Space.m)
                            ScrollView {
                                MinutesView(player: model.player, minutes: .constant(run.minutes), editable: false).padding(.bottom, Space.xxl)
                            }
                        }
                        .padding(.horizontal, 20)
                        .containerRelativeFrame(.horizontal) { width, _ in max(width / CGFloat(min(columns.count, 3)), 320) }
                        .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(.separator).frame(width: 1) } }
                    }
                }
            }
        }
    }

    private func detail(_ run: MinutesRun) -> String {
        var text = tr("\(Int(run.seconds.rounded())) s")
        if let a = run.inputTokens, let b = run.outputTokens { text += ", " + tr("\((a + b).formatted(.number.locale(L10n.locale))) tokens") }
        return text
    }
}
