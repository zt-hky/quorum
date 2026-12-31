import QuorumCore
import SwiftUI

/// Everything around a recording: before it, when the call is over, and once it is saved.
struct OfferFace: View {
    let model: AppModel
    let panel: PanelModel
    let call: Call

    var body: some View {
        HStack(spacing: 10) {
            ServiceIcon(bundleID: call.bundleID, size: 32)
            PanelTitle(title: call.title ?? tr("You are in a call"), lines: 2) { Text(call.service) }
            Spacer(minLength: 0)
            Button { panel.send(.record) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "record.circle.fill")
                    Text(tr("Record"))
                }
            }.buttonStyle(PillButton(role: .record)).help(tr("Record this call (\(model.settings.shortcut.label))"))
            HStack(spacing: 0) {
                Menu {
                    Button(tr("Always record \(call.service)…")) { panel.send(.askAlways) }
                    Button(tr("Never ask for \(call.service)")) { model.neverRecord(call) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).frame(width: 26, height: 28).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help(tr("More choices")).accessibilityLabel(tr("More choices"))
                PanelButton(symbol: "xmark", help: tr("Not now")) { panel.send(.cancel) }
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10).frame(width: 380)
    }
}

struct ExplainFace: View {
    let model: AppModel
    let panel: PanelModel
    let call: Call

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Always record \(call.service)?")).font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 7) {
                row("timer", tr("Recording begins by itself 5 seconds after you join. You can cancel it each time."))
                row("person.2.wave.2", tr("The others do not see this. Tell them that you record."))
                row("gearshape", tr("Settings → General turns it off again."))
            }.font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button { model.alwaysRecord(call) } label: { Text(tr("Record now and always")).frame(maxWidth: .infinity) }.buttonStyle(PillButton(role: .record, wide: true))
                Button(tr("Back")) { panel.send(.cancel) }.buttonStyle(PillButton())
            }.padding(.top, 2)
        }
        .padding(16).frame(width: 340)
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).frame(width: 18).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StartingFace: View {
    let panel: PanelModel
    let call: Call

    var body: some View {
        HStack(spacing: 10) {
            CountdownRing(panel: panel)
            PanelTitle(title: tr("Recording starts now")) { Text(call.title ?? call.service) }
            Spacer(minLength: 0)
            Button(tr("Cancel")) { panel.send(.cancel) }.buttonStyle(PillButton())
        }
        .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 10).frame(width: 340)
    }
}

/// `quorum://record` asks here: nothing starts the microphone by itself.
struct RequestedFace: View {
    let panel: PanelModel

    var body: some View {
        HStack(spacing: 10) {
            CountdownRing(panel: panel)
            PanelTitle(title: tr("A link wants to record"), lines: 2, detailLines: 3) { Text(tr("Shortcuts, scripts and web pages can open such links.")) }
            Spacer(minLength: 0)
            Button(tr("Record")) { panel.send(.record) }.buttonStyle(PillButton(role: .record))
            PanelButton(symbol: "xmark", help: tr("Not now")) { panel.send(.cancel) }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10).frame(width: 380)
    }
}

struct FailedFace: View {
    let panel: PanelModel
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundStyle(Ink.warning).frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                PanelTitle(title: tr("Not recording"), detailLines: 8) { Text(reason).textSelection(.enabled) }
                Spacer(minLength: 0)
                PanelButton(symbol: "xmark", help: tr("Close")) { panel.send(.cancel) }
            }
            Button { panel.send(.record) } label: { Text(tr("Record again")).frame(maxWidth: .infinity) }.buttonStyle(PillButton(role: .record, wide: true))
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10).frame(width: 340)
    }
}

struct EndedFace: View {
    let model: AppModel
    let panel: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if panel.state.countdown == nil { RecordDot().frame(width: 32, height: 32) } else { CountdownRing(panel: panel) }
                PanelTitle(title: tr("The call has ended")) {
                    if panel.state.countdown == nil {
                        HStack(spacing: 4) {
                            Text(tr("Still recording"))
                            LiveClock(live: model.live)
                        }
                    } else {
                        TimelineView(.periodic(from: .now, by: 0.2)) { _ in Text(tr("Stops and saves in \(Int(panel.secondsLeft.rounded(.up))) s")).monospacedDigit() }
                    }
                }
            }
            HStack(spacing: 8) {
                Button { panel.send(.stop) } label: { Text(tr("Stop and save")).frame(maxWidth: .infinity) }.buttonStyle(PillButton(role: .record, wide: true))
                Button(tr("Keep recording")) { panel.send(.cancel) }.buttonStyle(PillButton())
            }
        }
        .padding(14).frame(width: 300)
    }
}

struct SavedFace: View {
    let model: AppModel
    let panel: PanelModel
    let id: String
    let job: AppModel.Job?

    var body: some View {
        let meeting = model.meeting(id), problem = job == nil ? meeting?.problems.first : nil, waits = model.waitsFor(id)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if job?.isThinking == true { ThinkingMark(size: 20).frame(width: 32, height: 32) } else { VoicePrint(peaks: model.peaks(id), size: 32) }
                PanelTitle(title: meeting?.title ?? "", lines: 2, detailLines: 3) {
                    if let problem {
                        Text(problem).foregroundStyle(Ink.warning).help(problem)
                    } else {
                        Text(job?.stage ?? waits?.text ?? (meeting?.state == .processed ? tr("Minutes are ready") : tr("Saved, \(length(inWords: meeting?.duration ?? 0))"))).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                if job == nil, problem == nil, meeting?.state == .recorded, waits != .models {
                    Button(tr("Write minutes")) { model.processWithDefaults(id) }.buttonStyle(PillButton(role: .primary))
                } else {
                    Button(tr("Open")) {
                        model.selection = id
                        model.showMainWindow()
                        panel.send(.cancel)
                    }.buttonStyle(PillButton())
                }
                PanelButton(symbol: "xmark", help: tr("Close")) { panel.send(.cancel) }
            }
            if let job {
                Group {
                    if job.isThinking { ThinkingBar(fraction: job.fraction) } else if let fraction = job.fraction { ProgressView(value: fraction) } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
                .tint(Ink.fill).padding(.trailing, 6).accessibilityLabel(job.stage)
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 10).frame(width: 380)
        .overlay { if job?.isThinking == true { ThinkingLight(form: .ring(22)).allowsHitTesting(false).accessibilityHidden(true) } }
    }
}
