import AppKit
import QuorumCore
import SwiftUI

/// Always says whether a recording runs, also when the panel is hidden: then it is a red capsule with the time, in which the bars of
/// the app's sign move with both sides of the call.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        let _ = model.settings.appLanguage
        if model.panel.state.isRecording {
            let time = clock(Double(model.live.seconds)), warning = model.panel.warning
            Image(nsImage: MenuGlyph.recording(time, Motion.isReduced ? nil : model.live.beat, isWarning: warning != nil))
                .accessibilityLabel(tr("Quorum is recording") + ", \(time)" + (warning.map { ". " + $0.text } ?? ""))
        } else if let job = model.currentJob {
            HStack {
                Image(nsImage: MenuGlyph.working(job.fraction))
                if let fraction = job.fraction { Text("\(Int(fraction * 100))%").monospacedDigit() }
            }.accessibilityElement(children: .ignore).accessibilityLabel("Quorum, \(job.stage)")
        } else if let call = model.panel.state.callToRecord {
            Image(nsImage: MenuGlyph.call).accessibilityLabel(tr("Quorum can record \(call.service)"))
        } else {
            Image(nsImage: MenuGlyph.idle).accessibilityLabel("Quorum")
        }
    }
}

/// The sign of the app, small: bars above a line for the user and below it for the others.
@MainActor
enum MenuGlyph {
    private static let bar: CGFloat = 2, gap: CGFloat = 1.5, columns = 5, height: CGFloat = 18
    private static var width: CGFloat { CGFloat(columns) * (bar + gap) - gap }
    private static let shape = LiveLevels.Beat(mine: [2, 5, 7, 3, 5], theirs: [1, 3, 4, 7, 2])

    static let idle = template(width) { draw(shape, at: 0) }

    /// With a dot: there is a call that could be recorded.
    static let call = template(width + 4) {
        draw(shape, at: 0)
        let dot = NSRect(x: width - 2, y: height - 8, width: 6, height: 6)
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSBezierPath(ovalIn: dot).fill()
    }

    /// The bars fill from the left as the work goes on.
    static func working(_ fraction: Double?) -> NSImage {
        template(width) {
            NSColor.black.withAlphaComponent(0.35).setFill()
            draw(shape, at: 0)
            NSColor.black.setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: width * (fraction ?? 0.5), height: height)).addClip()
            draw(shape, at: 0)
        }
    }

    /// The menu bar draws templates in its own colour, so this one is a picture of its own.
    static func recording(_ time: String, _ beat: LiveLevels.Beat?, isWarning: Bool) -> NSImage {
        let text = NSAttributedString(string: time, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
        let size = text.size(), total = 8 + width + 5 + ceil(size.width) + 8
        return NSImage(size: NSSize(width: total, height: height), flipped: false) { rect in
            NSColor(Ink.recordFill).setFill()
            NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
            NSColor.white.setFill()
            if isWarning, let mark = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.systemYellow]))) {
                mark.draw(in: NSRect(x: 8 + (width - mark.size.width) / 2, y: (height - mark.size.height) / 2, width: mark.size.width, height: mark.size.height))
            } else {
                draw(beat ?? shape, at: 8, height: 13)
            }
            text.draw(at: NSPoint(x: 8 + width + 5, y: (height - size.height) / 2))
            return true
        }
    }

    private static func template(_ width: CGFloat, _ draw: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            NSColor.black.setFill()
            draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Never shorter than a dot, so that silence is a line of dots and not nothing.
    private static func draw(_ beat: LiveLevels.Beat, at x: CGFloat, height tall: CGFloat = 16) {
        let middle = height / 2, longest = tall / 2 - 0.5
        for i in 0..<columns {
            let left = x + CGFloat(i) * (bar + gap)
            func length(_ level: UInt8) -> CGFloat { max(CGFloat(level) / CGFloat(LiveLevels.Beat.loudest) * longest, bar) }
            let up = length(beat.mine[i]), down = length(beat.theirs[i])
            NSBezierPath(roundedRect: NSRect(x: left, y: middle + 0.5, width: bar, height: up), xRadius: bar / 2, yRadius: bar / 2).fill()
            NSBezierPath(roundedRect: NSRect(x: left, y: middle - 0.5 - down, width: bar, height: down), xRadius: bar / 2, yRadius: bar / 2).fill()
        }
    }
}

/// What opens below the sign in the menu bar. A recording is there to follow: the time, both sides, the words as they are said, a
/// place for a note. Otherwise it offers the call that is on, or a recording, and leads to the last meetings.
struct MenuBarPanel: View {
    let model: AppModel
    let panel: PanelModel
    /// Only the snapshots set it.
    var preview: PanelPreview?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let _ = model.settings.appLanguage
        let state = panel.state
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if state.isRecording { recording(state) } else if let call = state.callToRecord { offer(call, state) } else { start }
            }
            .padding(14)
            // Words need the room more than old meetings.
            if !state.isRecording {
                Divider()
                meetings.padding(6)
            }
            Divider()
            footer.padding(.horizontal, 8).padding(.vertical, 6)
        }
        .frame(width: 348)
    }

    // MARK: Recording

    private func recording(_ state: PanelState) -> some View {
        let meeting = model.meeting(model.recordingID)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                RecordDot(size: 11)
                VStack(alignment: .leading, spacing: 1) {
                    LiveClock(live: model.live).font(.system(size: 22, weight: .semibold, design: .rounded))
                    Text(preview?.title ?? meeting?.title ?? tr("Recording")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                // Opening this was the first of the two clicks.
                Button { model.stopRecording() } label: { Label(tr("Stop"), systemImage: "stop.fill") }.buttonStyle(PillButton(role: .record))
                    .help(tr("Stop recording (\(model.settings.shortcut.label))")).accessibilityLabel(tr("Stop recording"))
            }
            Lanes(model: model, panel: panel)
            LivePart(transcript: preview?.transcript ?? model.liveTranscript, names: meeting?.speakerNames ?? [:],
                     isOn: preview?.transcript.map { .constant($0.state != .off) } ?? Bindable(model).showsLive, height: 230)
            NoteField(model: model, panel: panel)
            if state.face == .ended {
                HStack {
                    Text(tr("The call has ended")).font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Button(tr("Keep recording")) { panel.send(.cancel) }.buttonStyle(PillButton())
                }
            }
        }
    }

    // MARK: Nothing recorded

    private func offer(_ call: Call, _ state: PanelState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ServiceIcon(bundleID: call.bundleID, size: 34)
                PanelTitle(title: call.title ?? tr("You are in a call"), lines: 2) { Text(call.service) }
                Spacer(minLength: 0)
                if model.settings.callRules[call.service] == nil {
                    Menu {
                        Button(tr("Always record \(call.service)…")) { panel.send(.askAlways) }
                        Button(tr("Never ask for \(call.service)")) { model.neverRecord(call) }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).target() }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("More choices"))
                }
            }
            HStack(spacing: 8) {
                recordButton(tr("Record this call"))
                if case .starting = state.face { Button(tr("Cancel")) { panel.send(.cancel) }.buttonStyle(PillButton()) }
            }
        }
    }

    private var start: some View { recordButton(tr("Record meeting")) }

    private func recordButton(_ title: String) -> some View {
        Button { model.startRecording() } label: {
            HStack(spacing: 8) {
                Image(systemName: "record.circle.fill")
                Text(title)
                Spacer(minLength: 0)
                Text(verbatim: model.settings.shortcut.label).font(.small.weight(.medium)).opacity(0.85).accessibilityHidden(true)
            }
        }
        .buttonStyle(PillButton(role: .record, wide: true))
    }

    // MARK: Meetings

    private var meetings: some View {
        let shown = model.meetings.filter { model.jobs[$0.id] != nil } + model.meetings.filter { model.jobs[$0.id] == nil }
        return VStack(spacing: 0) {
            ForEach(shown.prefix(4)) { meeting in MenuRow(model: model, meeting: meeting, job: model.jobs[meeting.id]) { open(meeting.id) } }
            if shown.isEmpty {
                Text(tr("No meetings yet")).font(.system(size: 12)).foregroundStyle(.secondary).padding(Space.s).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            Button { open(panel.state.isRecording ? model.recordingID : nil) } label: {
                Label(tr("Open Quorum"), systemImage: "macwindow").font(.system(size: 12, weight: .medium)).padding(.horizontal, 6).frame(height: 28).contentShape(.rect)
            }.buttonStyle(.plain)
            Spacer(minLength: 0)
            if panel.state.isRecording {
                let isHidden = panel.state.isHidden
                PanelButton(symbol: isHidden ? "pip.enter" : "pip.exit", help: isHidden ? tr("Show panel") : tr("Hide panel")) { if isHidden { panel.send(.show) } else { model.hidePanel() } }
            }
            PanelButton(symbol: "gearshape.fill", help: tr("Settings…")) {
                openSettings()
                NSApp.activate()
            }
            PanelButton(symbol: "power", help: tr("Quit Quorum")) { NSApp.terminate(nil) }
        }
    }

    /// The window that comes to the front closes this one.
    private func open(_ id: String?) {
        if let id { model.selection = id }
        openWindow(id: "main")
        NSApp.activate()
    }
}

private struct MenuRow: View {
    let model: AppModel
    let meeting: Meeting
    let job: AppModel.Job?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                VoicePrint(peaks: model.peaks(meeting.id), size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(meeting.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(job.map { "\($0.stage)\($0.fraction.map { " \(Int($0 * 100))%" } ?? "")" } ?? "\(meeting.startedAt.time) · \(length(inWords: meeting.duration))")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 0)
                if let job { ProgressView(value: job.fraction).progressViewStyle(.circular).controlSize(.small).accessibilityHidden(true) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).contentShape(.rect)
            .background(.primary.opacity(hovering ? 0.08 : 0), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

private extension AppModel {
    /// One meeting is processed at a time; the others wait without a number.
    var currentJob: Job? { jobs.values.first { $0.fraction != nil } ?? jobs.values.first }
}
