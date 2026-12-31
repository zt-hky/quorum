import QuorumCore
import SwiftUI

/// A recording: a pill, or the same pill opened into a card. The row with the time and the stop button is the same in both.
struct RecordingFace: View {
    let model: AppModel
    let panel: PanelModel
    let transcript: LiveTranscript
    @Binding var isLive: Bool
    let title: String

    private var isOpen: Bool { panel.state.form == .open }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isOpen, panel.spot.bottom { ResizeHandle(panel: panel, transcript: transcript) }
            header
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    Lanes(model: model, panel: panel)
                    NoteField(model: model, panel: panel)
                    LiveText(panel: panel, transcript: transcript, names: model.meeting(model.recordingID)?.speakerNames ?? [:], isOn: $isLive)
                }
                .padding(.horizontal, 14)
                .transition(.opacity)
                if !panel.spot.bottom { ResizeHandle(panel: panel, transcript: transcript) }
            }
        }
        .padding(.top, isOpen ? 10 : 8).padding(.bottom, isOpen && (panel.spot.bottom || !transcript.isShown) ? 14 : isOpen ? 4 : 8)
        .frame(width: isOpen ? 340 : nil)
        .contextMenu { PanelMenu(model: model, panel: panel) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if panel.state.isConfirming {
                HStack(spacing: 8) {
                    RecordDot()
                    // The card has no room for the time next to two buttons in every language.
                    if isOpen { Spacer(minLength: 0) } else { LiveClock(live: model.live).font(.system(size: 14, weight: .semibold)).fixedSize() }
                    Button(tr("Stop and save")) { panel.send(.stop) }.buttonStyle(PillButton(role: .record))
                    // Where the stop button was, so that a double click keeps the recording.
                    Button(tr("Keep recording")) { panel.send(.cancel) }.buttonStyle(PillButton())
                }.padding(.trailing, 4)
            } else {
                if isOpen { state(title) } else {
                    Button { panel.click(.open) } label: { state(nil) }
                        .buttonStyle(.plain).simultaneousGesture(PanelDrag(panel: panel))
                        .help(tr("Click for notes and the live transcript"))
                        .accessibilityLabel(tr("Recording, \(clock(Double(model.live.seconds)))")).accessibilityHint(tr("Click for notes and the live transcript"))
                }
                HStack(spacing: 2) {
                    PanelButton(symbol: "stop.fill", help: tr("Stop recording (\(model.settings.shortcut.label))"), filled: true) { panel.send(.askStop) }
                    if isOpen { PanelButton(symbol: "arrow.down.right.and.arrow.up.left", help: tr("Make smaller")) { panel.send(.shrink) } }
                    PanelButton(symbol: hideSymbol, help: tr("Hide, keep recording")) { model.hidePanel() }
                }
            }
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 28)
    }

    private var hideSymbol: String {
        guard model.settings.hidesToTab else { return "menubar.arrow.up.rectangle" }
        return panel.spot.right ? "arrow.right.to.line" : "arrow.left.to.line"
    }

    /// The state in one glance. A side without sound takes the place of the waveform, so nothing moves.
    private func state(_ title: String?) -> some View {
        HStack(spacing: 9) {
            RecordDot()
            LiveClock(live: model.live).font(.system(size: 14, weight: .semibold)).fixedSize()
            if let title {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(title)
                Spacer(minLength: 0)
            } else {
                Group {
                    if let warning = panel.warning {
                        Label(Self.short(warning.place), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Ink.warning).labelGap(4)
                            .lineLimit(2).minimumScaleFactor(0.85).help(warning.text)
                    } else {
                        LiveWaveform(live: model.live, bar: 2.5, gap: 2, count: 22).frame(height: 22)
                    }
                }.frame(width: 99, height: 28, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }.contentShape(.rect)
    }

    private static func short(_ place: RecordingWarning.Place) -> String {
        switch place {
        case .mine: tr("No sound from you")
        case .theirs: tr("No sound from others")
        case .disk: tr("Disk almost full")
        }
    }
}

/// What can be done with the panel, for the right mouse button on every form of it.
struct PanelMenu: View {
    let model: AppModel
    let panel: PanelModel

    var body: some View {
        if panel.state.isHidden { Button(tr("Show panel")) { panel.send(.show) } }
        if panel.state.form != .open { Button(tr("Notes and live transcript")) { panel.send(.open) } }
        if panel.state.form == .open { Button(tr("Make smaller")) { panel.send(.shrink) } }
        Divider()
        if panel.state.form != .tab { Button(tr("Hide to the edge of the screen")) { panel.send(.hide(.tab)) } }
        Button(tr("Hide to the menu bar")) { panel.send(.hide(.menuBar)) }
        Divider()
        Button(tr("Stop recording")) { panel.send(.stop) }
    }
}

// MARK: - Sound

/// Each side on a line of its own, with what is wrong in words when it is silent.
private struct Lanes: View {
    let model: AppModel
    let panel: PanelModel

    var body: some View {
        let warning = panel.warning
        VStack(spacing: 7) {
            Lane(name: tr("You"), symbol: "mic.fill", levels: model.live.mic, color: Ink.mine, warning: warning?.place == .mine ? warning?.text : nil,
                 fix: (tr("Settings…"), Permissions.openSoundInput))
            Lane(name: tr("Others"), symbol: "speaker.wave.2.fill", levels: model.live.system, color: Ink.theirs, warning: warning?.place == .theirs ? warning?.text : nil,
                 fix: (tr("Allow"), Permissions.openSystemAudio))
            if let warning, warning.place == .disk {
                Label(warning.text, systemImage: "externaldrive.badge.exclamationmark").font(.system(size: 11.5)).foregroundStyle(Ink.warning)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct Lane: View {
    let name: String, symbol: String
    let levels: [Float]
    let color: Color
    let warning: String?
    let fix: (name: String, action: () -> Void)

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(warning == nil ? color : Ink.warning).frame(width: 16)
            Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(width: 68, alignment: .leading)
            if let warning {
                Text(warning).font(.system(size: 11.5)).foregroundStyle(Ink.warning).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(warning)
                Spacer(minLength: 0)
                Button(fix.name, action: fix.action).buttonStyle(PillButton())
            } else {
                Canvas { context, size in
                    let step = 4.5, count = min(Int(size.width / step), levels.count)
                    for (i, level) in levels.suffix(count).enumerated() {
                        let h = max(CGFloat(min(level, 1)) * size.height, 2.5)
                        context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: 2.5, height: h), cornerRadius: 1.25),
                                     with: .color(level < 0.03 ? .primary.opacity(0.2) : color))
                    }
                }
            }
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: warning == nil ? .ignore : .contain)
        .accessibilityLabel(name).accessibilityValue(warning ?? ((levels.suffix(20).max() ?? 0) < 0.1 ? tr("Quiet") : tr("Sound")))
    }
}

/// Hidden: a slim tab at the edge that still shows both sides. A click brings the panel back.
struct EdgeTab: View {
    let model: AppModel
    let panel: PanelModel
    @State private var hovering = false

    var body: some View {
        let right = panel.spot.right, warning = panel.warning
        Button { panel.click(.show) } label: {
            VStack(spacing: 8) {
                if warning == nil { RecordDot(size: 9) } else {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Ink.warning)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    meter(model.live.mic, Ink.mine)
                    meter(model.live.system, Ink.theirs)
                }
                Image(systemName: right ? "chevron.left" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(hovering ? .primary : .secondary)
            }
            .frame(width: 26, height: 88).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(PanelSurface(shape: UnevenRoundedRectangle(topLeadingRadius: right ? 12 : 0, bottomLeadingRadius: right ? 12 : 0,
                                                             bottomTrailingRadius: right ? 0 : 12, topTrailingRadius: right ? 0 : 12, style: .continuous)))
        .simultaneousGesture(PanelDrag(panel: panel))
        .takesFirstClick()
        .onHover { hovering = $0 }
        .contextMenu { PanelMenu(model: model, panel: panel) }
        .help(warning?.text ?? tr("Recording. Click to show the panel."))
        .accessibilityLabel(tr("Recording, \(clock(Double(model.live.seconds)))")).accessibilityHint(tr("Show panel"))
    }

    private func meter(_ levels: [Float], _ color: Color) -> some View {
        let level = CGFloat(min(levels.suffix(3).max() ?? 0, 1))
        return Capsule().fill(.primary.opacity(0.12)).frame(width: 4, height: 34)
            .overlay(alignment: .bottom) { Capsule().fill(color).frame(width: 4, height: max(level * 34, 4)) }
    }
}

// MARK: - Notes and words

private struct NoteField: View {
    let model: AppModel
    @Bindable var panel: PanelModel
    @State private var saved = 0
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField(tr("Quick note"), text: $panel.note).textFieldStyle(.plain).font(.system(size: 13)).focused($typing).onSubmit(save)
            Image(systemName: panel.note.isEmpty ? "square.and.pencil" : "return").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: saved).accessibilityHidden(true)
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(.primary.opacity(0.07), in: .capsule)
        .onChange(of: panel.wantsNote, initial: true) {
            guard panel.wantsNote else { return }
            panel.wantsNote = false
            typing = true
        }
    }

    private func save() {
        guard !panel.note.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.addNote(panel.note)
        panel.note = ""
        saved += 1
        typing = true
    }
}

/// What is being said, while it is said. It follows the end until the user scrolls up.
private struct LiveText: View {
    let panel: PanelModel
    let transcript: LiveTranscript
    let names: [String: String]
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                HStack(spacing: 6) {
                    Text(tr("Live transcript")).font(.system(size: 12, weight: .medium))
                    if transcript.state == .loading { ProgressView().controlSize(.mini) }
                    Spacer(minLength: 0)
                }
            }.toggleStyle(.switch).controlSize(.mini)
            if transcript.isShown {
                if case .paused(let why) = transcript.state {
                    Label(why, systemImage: "pause.circle.fill").font(.system(size: 11.5)).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
                }
                if transcript.lines.isEmpty { hint.frame(maxWidth: .infinity).frame(height: panel.transcriptHeight) } else { text }
            }
        }
    }

    @ViewBuilder private var hint: some View {
        Text(transcript.state == .loading ? tr("Getting ready…") : tr("Words appear here when somebody speaks."))
            .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private var text: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(Array(transcript.lines.enumerated()), id: \.element.id) { i, line in
                    VStack(alignment: .leading, spacing: 1) {
                        if i == 0 || transcript.lines[i - 1].speaker != line.speaker {
                            HStack(spacing: 5) {
                                Text(LiveTranscript.name(of: line.speaker, in: names)).fontWeight(.semibold).foregroundStyle(Ink.of(line.speaker))
                                Text(clock(line.t0)).monospacedDigit().foregroundStyle(.secondary)
                            }.font(.system(size: 10.5))
                        }
                        Text(Self.styled(line)).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityElement(children: .combine)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 2)
        }
        .defaultScrollAnchor(.bottom)
        .modifier(FollowsWords(lines: transcript.lines))
        .frame(height: panel.transcriptHeight)
    }

    /// The part that may still change is lighter.
    private static func styled(_ line: LiveTranscript.Line) -> AttributedString {
        var solid = AttributedString(line.text.prefix(line.settled)), open = AttributedString(line.text.dropFirst(line.settled))
        solid.foregroundColor = .primary
        open.foregroundColor = .secondary
        return solid + open
    }
}

/// Keeps the newest words in view until the user scrolls up, and then offers the way back. macOS 14 does not tell who scrolled; there the
/// text only stays at its end by itself.
private struct FollowsWords: ViewModifier {
    let lines: [LiveTranscript.Line]

    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.modifier(Following(lines: lines)) } else { content }
    }

    @available(macOS 15, *)
    private struct Following: ViewModifier {
        let lines: [LiveTranscript.Line]
        @State private var position = ScrollPosition(edge: .bottom)
        @State private var follows = true

        func body(content: Content) -> some View {
            content
                .scrollPosition($position)
                .onScrollPhaseChange { _, phase, context in
                    // Only the user's own scrolling decides; new words move the end as well.
                    let g = context.geometry
                    if phase == .idle || phase == .interacting { follows = g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 24 }
                }
                .onChange(of: lines) { if follows { position.scrollTo(edge: .bottom) } }
                .overlay(alignment: .bottomTrailing) {
                    if !follows {
                        Button {
                            follows = true
                            position.scrollTo(edge: .bottom)
                        } label: { Label(tr("Latest"), systemImage: "arrow.down").font(.system(size: 11, weight: .semibold)) }
                            .buttonStyle(PillButton(role: .primary)).padding(4)
                    }
                }
        }
    }
}

extension LiveTranscript {
    var isShown: Bool { state != .off }
}

/// Changes the height of the live transcript, with the mouse or with VoiceOver.
private struct ResizeHandle: View {
    let panel: PanelModel
    let transcript: LiveTranscript
    @State private var start: (y: Double, height: Double)?

    var body: some View {
        if transcript.isShown {
            Capsule().fill(.primary.opacity(0.22)).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity).frame(height: 12).contentShape(.rect)
                .resizePointer(top: panel.spot.bottom)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                    let y = panel.pointer().y, from = start ?? (y + drag.translation.height, panel.transcriptHeight)
                    start = from
                    set(from.height + (panel.spot.bottom ? y - from.y : from.y - y))
                }.onEnded { _ in start = nil })
                .accessibilityElement().accessibilityLabel(tr("Height of the live transcript"))
                .accessibilityAdjustableAction { set(panel.transcriptHeight + ($0 == .increment ? 60 : -60)) }
        }
    }

    private func set(_ height: Double) { panel.transcriptHeight = min(max(height, 80), 480) }
}
