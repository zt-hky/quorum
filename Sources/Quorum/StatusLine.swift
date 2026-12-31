import QuorumCore
import SwiftUI

/// The one line under the title: what happened to this meeting, what is going on, what failed and the one button that fixes it,
/// and where the minutes went. `MeetingStatus` in the core chooses the words.
struct StatusLine: View {
    let status: MeetingStatus
    /// An AI is at it now.
    var isThinking = false
    /// Left out where the page itself shows the button.
    var showsAction = true
    let act: (MeetingStatus.Action) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            if status.tone == .working || status.tone == .problem { mark.frame(width: 18, height: 18).padding(.top, 3) }
            VStack(alignment: .leading, spacing: Space.xs) {
                // Each place carries its own mark, so the line can break between any two of them.
                Flow(spacing: Space.l, lineSpacing: 2) {
                    words.foregroundStyle(status.tone == .problem ? Ink.warning : status.tone == .working ? .primary : Ink.quiet)
                        .fontWeight(status.tone == .problem ? .semibold : .regular)
                        .contentTransition(.opacity).frame(minHeight: 24)
                    ForEach(status.places) { PlaceLabel(place: $0).frame(minHeight: 24) }
                }
                if isThinking { ThinkingBar(fraction: status.fraction).frame(maxWidth: 320).padding(.bottom, Space.xs) }
                if let detail = status.detail {
                    Text(detail).font(.small).foregroundStyle(Ink.quiet).lineLimit(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsAction, let action = status.action {
                Button(action.title) { act(action) }.buttonStyle(.bordered).fixedSize()
                    .accessibilityHint(status.text)
            }
        }
        .font(.detail)
        .padding(.horizontal, status.tone == .problem ? Space.m : 0).padding(.vertical, status.tone == .problem ? Space.s : 0)
        .background(Ink.warning.opacity(status.tone == .problem ? 0.1 : 0), in: .rect(cornerRadius: Radius.chip))
        .animation(Motion.spring, value: status.tone)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Status"))
        // The end of the work and a failure are said aloud; the steps in between would be chatter.
        .onChange(of: status.tone) {
            if status.tone == .done || status.tone == .problem { AccessibilityNotification.Announcement(status.text).post() }
        }
    }

    @ViewBuilder private var words: some View {
        if isThinking { ThinkingText(text: status.text) } else { Text(status.text) }
    }

    @ViewBuilder private var mark: some View {
        switch status.tone {
        case .working where isThinking: ThinkingMark(size: 15)
        case .working: ProgressView(value: status.fraction).progressViewStyle(.circular).controlSize(.small).accessibilityHidden(true)
        default: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.warning).accessibilityHidden(true)
        }
    }
}

private struct PlaceLabel: View {
    let place: MeetingStatus.Place

    var body: some View {
        switch place.state {
        case .sending:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(place.text)
            }.foregroundStyle(Ink.quiet)
        case .sent:
            if let url = place.link.flatMap(URL.init) {
                Link(destination: url) { Label(place.text, systemImage: "arrow.up.right").labelStyle(.titleAndIcon).labelGap(3) }.foregroundStyle(.primary)
            } else {
                Label(place.text, systemImage: "paperplane").labelGap(4).foregroundStyle(Ink.quiet)
            }
        case .failed:
            Label(place.detail.map { "\(place.text) (\($0))" } ?? place.text, systemImage: "exclamationmark.triangle.fill")
                .labelGap(4).foregroundStyle(Ink.warning).lineLimit(2)
        }
    }
}

extension AppModel {
    /// The facts of a meeting as the status line needs them. `since` is when the step that runs now began.
    func status(of meeting: Meeting, transcript: Transcript?, run: MinutesRun?, since: Date? = nil) -> MeetingStatus {
        var facts = MeetingStatus.Facts(meeting)
        if let job = jobs[meeting.id] {
            facts.stage = job.stage
            facts.fraction = job.fraction
            if let since, let fraction = job.fraction { facts.secondsLeft = MeetingStatus.secondsLeft(elapsed: -since.timeIntervalSinceNow, fraction: fraction) }
        }
        if let transcript {
            facts.transcriptBy = transcript.engineName
            facts.transcriptOnMac = LocalModel.all.contains { $0.id == transcript.engineID } ? true : settings.cloud.first { $0.id == transcript.engineID }?.isLocal
        }
        if let run {
            facts.minutesBy = run.name
            facts.minutesOnMac = settings.providers.first { $0.id == run.providerID }?.isLocal
        }
        facts.engines = LocalModel.all.map(\.name) + settings.cloud.map(\.name)
        facts.writers = settings.providers.map(\.name)
        facts.speechReady = !readyEngines.isEmpty
        facts.writerReady = readyWriters.isEmpty == false
        facts.waitsFor = waitsFor(meeting.id)
        facts.places = places(of: meeting)
        return MeetingStatus(facts)
    }

    /// The writers that are switched on and can run now.
    var readyWriters: [LLMProvider] { settings.providers.filter { settings.writers.contains($0.id) && isReady(writer: $0) } }

    /// Where this meeting went, is going, or did not get to.
    func places(of meeting: Meeting) -> [MeetingStatus.Place] {
        settings.outputs.compactMap { output in
            if isSending(meeting.id, to: output.id) { return .init(id: output.id, name: output.name, state: .sending) }
            if let failure = deliveries.last(output.id, meeting.id)?.error {
                let again = deliveries.pending(output.id, meeting.id)?.due.map { tr("trying again at \($0.time)") }
                return .init(id: output.id, name: output.name, state: .failed, detail: again ?? failure)
            }
            guard let sent = meeting.sent.first(where: { $0.destination == output.id }) else { return nil }
            return .init(id: output.id, name: output.name, state: .sent, link: sent.link)
        }
    }
}
