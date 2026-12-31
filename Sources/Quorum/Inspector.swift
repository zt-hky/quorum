import AppKit
import QuorumCore
import SwiftUI

/// The depth of a meeting, closed until asked for (⌥⌘I): its people, the keywords said, every version with the way to run
/// again and to compare, and its files.
struct MeetingInspector: View {
    let model: AppModel
    let meeting: Meeting
    let docs: MeetingDocs
    let cast: Cast?
    let runAgain: () -> Void
    let compare: () -> Void
    /// Keywords said in the transcript in use, counted away from the main thread.
    @State private var mentions: [Mention] = []
    @State private var playing: (text: String, index: Int)?
    @State private var newWord = ""

    private struct Mention: Equatable { var text: String, times: [Double] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let cast {
                    section(tr("People")) { people(cast) }
                    section(tr("Keywords")) { words(cast.transcript) }
                }
                section(tr("Versions")) { versions }
                section(tr("Files")) { files }
            }
            .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.detail)
        .task(id: WordsKey(transcript: cast?.transcript, keywords: model.settings.keywords)) {
            guard let transcript = cast?.transcript else { return mentions = [] }
            let keywords = model.settings.keywords
            let found = await Task.detached { keywords.mentions(in: transcript).map { Mention(text: $0.text, times: $0.times) } }.value
            if !Task.isCancelled { mentions = found }
        }
    }

    private struct WordsKey: Equatable { var transcript: Transcript?, keywords: [Keyword] }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).font(.small.weight(.semibold)).foregroundStyle(Ink.quiet).textCase(.uppercase).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: People

    @ViewBuilder private func people(_ cast: Cast) -> some View {
        let open = cast.open
        ForEach(cast.transcript.shares, id: \.speaker) { share in
            HStack(spacing: 6) {
                Circle().fill(Ink.of(share.speaker)).frame(width: 8, height: 8).accessibilityHidden(true)
                SpeakerName(cast: cast, speaker: share.speaker)
                Spacer(minLength: Space.xs)
                HearButton(cast: cast, speaker: share.speaker)
                // How much each one talked is a fact about the recording, kept small on purpose.
                Text(share.part.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale))).font(.small.monospacedDigit()).foregroundStyle(Ink.quiet)
                    .frame(minWidth: 30, alignment: .trailing).accessibilityLabel(tr("\(Int((share.part * 100).rounded()))% of the talking"))
            }
        }
        ForEach(open, id: \.self) { WhoIsThis(cast: cast, speaker: $0) }
    }

    // MARK: Words

    @ViewBuilder private func words(_ transcript: Transcript) -> some View {
        if mentions.isEmpty {
            Text(model.settings.keywords.isEmpty ? tr("Names and terms you add are written right, and listed here when somebody says them.")
                : tr("None of your keywords was said.")).foregroundStyle(Ink.quiet).fixedSize(horizontal: false, vertical: true)
        } else {
            Flow(spacing: 6) {
                ForEach(mentions, id: \.text) { word in
                    Button {
                        let next = playing?.text == word.text ? (playing!.index + 1) % word.times.count : 0
                        playing = (word.text, next)
                        model.player.play(from: max(word.times[next] - 1, 0))
                    } label: {
                        HStack(spacing: 5) {
                            Text(word.text).fontWeight(.medium)
                            Text("\(word.times.count)").foregroundStyle(playing?.text == word.text ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.quiet)).monospacedDigit()
                        }
                        .chip(selected: playing?.text == word.text)
                    }
                    .buttonStyle(.plain).help(tr("Play the next mention"))
                    .accessibilityLabel(tr("\(word.text), said \(word.times.count) times. Plays the next one."))
                }
            }
        }
        SuggestedWords(model: model, meeting: meeting.id)
        TextField(tr("Add a keyword"), text: $newWord)
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                model.add(keyword: newWord)
                newWord = ""
            }
    }

    // MARK: Versions

    @ViewBuilder private var versions: some View {
        ForEach(docs.transcripts) { t in
            version(t.id, t.title, tr("Transcript"), onMac: LocalModel.all.contains { $0.id == VersionID.maker(of: t.id) }, at: t.createdAt, edited: t.isEdited,
                    inUse: t.id == (meeting.transcriptID ?? docs.transcripts.first?.id)) {
                model.pick(transcript: t.id, in: meeting.id)
            }
        }
        ForEach(docs.runs) { run in
            version(run.id, run.title, tr("Minutes"), onMac: model.settings.providers.first { $0.id == run.providerID }?.isLocal ?? true, at: run.createdAt, edited: run.isEdited,
                    inUse: run.id == (meeting.minutesID ?? docs.runs.first?.id)) {
                model.update(meeting.id) {
                    $0.minutesID = run.id
                    $0.minutesPicked = true
                }
            }
        }
        if docs.transcripts.isEmpty, docs.runs.isEmpty { Text(tr("Nothing written yet.")).foregroundStyle(Ink.quiet) }
        HStack(spacing: Space.s) {
            Button(tr("Run again…"), action: runAgain).disabled(model.jobs[meeting.id] != nil || model.recordingID == meeting.id)
                .help(tr("Choose AIs to transcribe and write minutes"))
            Button(tr("Compare versions"), action: compare).disabled(docs.transcripts.count < 2 && docs.runs.count < 2)
                .help(tr("Side by side, without the names of the AIs until you choose"))
        }
        .padding(.top, Space.xs)
    }

    private func version(_ id: String, _ name: String, _ kind: String, onMac: Bool, at date: Date, edited: Bool, inUse: Bool, use: @escaping () -> Void) -> some View {
        Button(action: use) {
            HStack(spacing: Space.s) {
                AITile(id: VersionID.maker(of: id), size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).fontWeight(.medium).lineLimit(1)
                    Text([kind, onMac ? tr("on this Mac") : tr("online"), edited ? tr("edited by you") : nil].compactMap(\.self).joined(separator: " · "))
                        .font(.small).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                Spacer(minLength: 0)
                if inUse { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Ink.mine).accessibilityLabel(tr("In use")) }
            }
            .frame(minHeight: 30).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(inUse ? tr("This version is in use") : tr("Use this version"))
        .accessibilityHint(inUse ? "" : tr("Use this version"))
    }

    // MARK: Files

    @ViewBuilder private var files: some View {
        HStack {
            Text(docs.bytes.map { tr("Audio and text, \(size($0))") } ?? tr("Audio and text"))
            Spacer(minLength: 0)
        }
        Button(tr("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([model.library.folder(meeting.id)]) }
    }
}
