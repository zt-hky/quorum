import AppKit
import QuorumCore
import SwiftUI

/// The depth of a meeting, closed until asked for (⌥⌘I): its people, the keywords said, every version with the way to run
/// again and to compare, and its files. A part with nothing in it is not there.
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
    @FocusState private var adding: Bool

    private struct Mention: Equatable { var text: String, times: [Double] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let cast {
                    section(tr("People")) { people(cast) }
                    section(tr("Keywords")) { words }
                }
                if !docs.transcripts.isEmpty { section(tr("Transcript")) { transcripts } }
                if !docs.runs.isEmpty { section(tr("Minutes")) { minutes } }
                actions
                files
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
            Text(title).font(.small.weight(.semibold)).foregroundStyle(Ink.quiet).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: People

    private func people(_ cast: Cast) -> some View {
        let open = Set(cast.open)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(cast.transcript.shares, id: \.speaker) { share in
                HStack(spacing: Space.s) {
                    Avatar(name: cast.meeting.name(of: share.speaker), color: Ink.of(share.speaker), size: 20)
                    SpeakerName(cast: cast, speaker: share.speaker)
                    Spacer(minLength: Space.xs)
                    HearButton(cast: cast, speaker: share.speaker)
                    // How much each one talked is a fact about the recording, kept small on purpose.
                    Text(share.part.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale))).font(.small.monospacedDigit()).foregroundStyle(Ink.quiet)
                        .frame(width: 32, alignment: .trailing).accessibilityLabel(tr("\(Int((share.part * 100).rounded()))% of the talking"))
                }
                .frame(minHeight: 26)
                if open.contains(share.speaker) { WhoIsThis(cast: cast, speaker: share.speaker).padding(.leading, 20 + Space.s).padding(.bottom, Space.s) }
            }
        }
    }

    // MARK: Words

    @ViewBuilder private var words: some View {
        if !mentions.isEmpty {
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
            .textFieldStyle(.plain)
            .focused($adding)
            .padding(.horizontal, 10).frame(height: 26)
            .background(.primary.opacity(0.055), in: .capsule)
            .contentShape(.capsule).onTapGesture { adding = true }
            .help(tr("Names and terms you add are written right, and listed here when somebody says them."))
            .onSubmit {
                model.add(keyword: newWord)
                newWord = ""
            }
    }

    // MARK: Versions

    private var transcripts: some View {
        VStack(spacing: 2) {
            ForEach(docs.transcripts) { t in
                version(t.title, onMac: LocalModel.all.contains { $0.id == VersionID.maker(of: t.id) }, edited: t.isEdited,
                        inUse: t.id == (meeting.transcriptID ?? docs.transcripts.first?.id)) {
                    model.pick(transcript: t.id, in: meeting.id)
                }
            }
        }
    }

    private var minutes: some View {
        VStack(spacing: 2) {
            ForEach(docs.runs) { run in
                version(run.title, onMac: model.settings.providers.first { $0.id == run.providerID }?.isLocal ?? true, edited: run.isEdited,
                        inUse: run.id == (meeting.minutesID ?? docs.runs.first?.id)) {
                    model.update(meeting.id) {
                        $0.minutesID = run.id
                        $0.minutesPicked = true
                    }
                }
            }
        }
    }

    /// One line: where it ran as a symbol, which leaves the width to the name.
    private func version(_ name: String, onMac: Bool, edited: Bool, inUse: Bool, use: @escaping () -> Void) -> some View {
        let about = [onMac ? tr("on this Mac") : tr("online"), edited ? tr("edited by you") : nil].compactMap(\.self).joined(separator: ", ")
        return Button(action: use) {
            HStack(spacing: Space.s) {
                Image(systemName: onMac ? "laptopcomputer" : "cloud").font(.small).foregroundStyle(Ink.quiet).frame(width: 20)
                Text(name).lineLimit(1).truncationMode(.middle)
                if edited { Image(systemName: "pencil").font(.small).foregroundStyle(Ink.quiet) }
                Spacer(minLength: 0)
                Image(systemName: "checkmark").fontWeight(.semibold).opacity(inUse ? 1 : 0).frame(width: 16, alignment: .trailing)
            }
            .frame(minHeight: 26).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(name), \(about). \(inUse ? tr("This version is in use") : tr("Use this version"))")
        .accessibilityLabel("\(name), \(about)")
        .accessibilityAddTraits(inUse ? .isSelected : [])
        .accessibilityHint(inUse ? "" : tr("Use this version"))
    }

    @ViewBuilder private var actions: some View {
        let ran = !docs.transcripts.isEmpty || !docs.runs.isEmpty
        let canRun = docs.loaded && model.jobs[meeting.id] == nil && model.recordingID != meeting.id
        let canCompare = docs.transcripts.count > 1 || docs.runs.count > 1
        if canRun || canCompare {
            Flow(spacing: 6) {
                if canRun {
                    Button(action: runAgain) { Text(ran ? tr("Run again…") : tr("Transcribe…")).chip() }
                        .help(tr("Choose AIs to transcribe and write minutes"))
                }
                if canCompare {
                    Button(action: compare) { Text(tr("Compare versions")).chip() }
                        .help(tr("Side by side, without the names of the AIs until you choose"))
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Files

    @ViewBuilder private var files: some View {
        if let bytes = docs.bytes, bytes > 0 {
            HStack(spacing: Space.s) {
                Text(tr("Audio and text, \(size(bytes))")).foregroundStyle(Ink.quiet).lineLimit(1)
                Spacer(minLength: 0)
                Button { NSWorkspace.shared.activateFileViewerSelecting([model.library.folder(meeting.id)]) } label: {
                    Image(systemName: "folder").foregroundStyle(Ink.quiet).target()
                }
                .buttonStyle(.plain).help(tr("Show in Finder")).accessibilityLabel(tr("Show in Finder"))
            }
        }
    }
}
