import QuorumCore
import SwiftUI

/// What the user's accessibility settings ask of the panel. Kept apart from the environment of SwiftUI, so that the snapshots can show it.
struct PanelLook: Equatable {
    /// No glass: Reduce Transparency or Increase Contrast.
    var isSolid = false
    var hasOutline = false
    /// Reduce Motion: things fade, nothing moves or grows.
    var isStill = false
}

private struct PanelLookKey: EnvironmentKey { static let defaultValue = PanelLook() }

extension EnvironmentValues {
    var panelLook: PanelLook {
        get { self[PanelLookKey.self] }
        set { self[PanelLookKey.self] = newValue }
    }
}

/// What a picture of the panel shows instead of the running app.
struct PanelPreview {
    var look = PanelLook()
    var transcript: LiveTranscript?
    var title: String?
    var job: AppModel.Job?
}

/// One card that changes its content, at the corner of its window where it is anchored.
struct PanelRoot: View {
    let model: AppModel
    let panel: PanelModel
    /// Only the snapshots set it.
    var preview: PanelPreview?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = panel.shape
        let look = preview?.look ?? PanelLook(isSolid: reduceTransparency || contrast == .increased, hasOutline: contrast == .increased, isStill: reduceMotion)
        ZStack {
            if let face = shape.face {
                Group {
                    if face == .recording, shape.form == .tab { EdgeTab(model: model, panel: panel) } else { card(face) }
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { panel.measured($0) }
                .opacity(panel.isTucking ? 0.55 : 1)
                .transition(look.isStill ? .opacity : .scale(scale: 0.9, anchor: anchor).combined(with: .opacity))
            }
        }
        .id(model.settings.appLanguage)
        .padding(FloatingPanel.shadow)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: panel.spot.right ? .trailing : .leading, vertical: panel.spot.bottom ? .bottom : .top))
        .environment(\.panelLook, look)
        .animation(look.isStill ? .easeOut(duration: 0.15) : .spring(duration: 0.36, bounce: 0.12), value: shape)
    }

    private var anchor: UnitPoint { UnitPoint(x: panel.spot.right ? 1 : 0, y: panel.spot.bottom ? 1 : 0) }

    private func card(_ face: PanelState.Face) -> some View {
        Group {
            switch face {
            case .offer(let call): OfferFace(model: model, panel: panel, call: call)
            case .explain(let call): ExplainFace(model: model, panel: panel, call: call)
            case .starting(let call): StartingFace(panel: panel, call: call)
            case .recording: RecordingFace(model: model, panel: panel, transcript: preview?.transcript ?? model.liveTranscript,
                                                 isLive: preview?.transcript.map { .constant($0.state != .off) } ?? Bindable(model).showsLive,
                                                 title: preview?.title ?? model.meeting(model.recordingID)?.title ?? tr("Recording"))
            case .ended: EndedFace(model: model, panel: panel)
            case .saved(let id): SavedFace(model: model, panel: panel, id: id, job: preview?.job ?? model.jobs[id])
            case .requested: RequestedFace(panel: panel)
            case .failed(let reason): FailedFace(panel: panel, reason: reason)
            }
        }
        .transition(.opacity)
        .fixedSize()
        .modifier(PanelSurface(shape: RoundedRectangle(cornerRadius: 22, style: .circular)))
        .gesture(PanelDrag(panel: panel))
        // The first click works although the panel is never the active window.
        .takesFirstClick()
    }
}

/// Moves the window. The pointer is read from the screen, because the view moves along with it.
struct PanelDrag: Gesture {
    let panel: PanelModel
    var body: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { panel.drag($0.translation, ended: false) }
            .onEnded { panel.drag($0.translation, ended: true) }
    }
}

/// Glass thick enough to read on anything, because nobody chooses what is behind the panel.
struct PanelSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.panelLook) private var look

    func body(content: Content) -> some View {
        let filled = content.background(Color(nsColor: .windowBackgroundColor).opacity(look.isSolid ? 1 : 0.72), in: shape)
        Group {
            if look.isSolid {
                filled.clipShape(shape).shadow(color: .black.opacity(0.25), radius: 7, y: 2)
            } else {
                filled.clipShape(shape).glass(in: shape)
            }
        }
        .overlay { shape.strokeBorder(.primary.opacity(look.hasOutline ? 0.8 : 0.08), lineWidth: 1) }
        .contentShape(shape)
    }
}

// MARK: - Parts

/// A small round button, large enough to hit.
struct PanelButton: View {
    let symbol: String
    let help: String
    var filled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(filled ? AnyShapeStyle(Ink.record) : AnyShapeStyle(.secondary))
                .frame(width: 28, height: 28)
                .background(filled ? AnyShapeStyle(Ink.record.opacity(hovering ? 0.2 : 0.12)) : AnyShapeStyle(.primary.opacity(hovering ? 0.12 : 0)), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help).accessibilityLabel(help)
    }
}

/// The seconds until something happens by itself.
struct CountdownRing: View {
    let panel: PanelModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let left = panel.secondsLeft, share = left / (panel.state.countdown?.length ?? 1)
            ZStack {
                Circle().stroke(.primary.opacity(0.12), lineWidth: 3)
                Circle().trim(from: 0, to: share).stroke(Ink.record, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(Int(left.rounded(.up)))").font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }
}

extension PanelModel {
    var secondsLeft: Double { state.countdown?.left(at: clock()) ?? 0 }
}

/// Title and one line below it, as every face begins.
struct PanelTitle<Detail: View>: View {
    let title: String
    var lines = 1
    var detailLines = 1
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(lines).help(title)
            detail.font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(detailLines)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
