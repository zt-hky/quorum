import QuorumCore
import SwiftUI

struct LiveWaveform: View {
    let live: LiveLevels
    var bar: CGFloat = 3
    var gap: CGFloat = 2.5
    /// How many of the latest moments to draw.
    var count = LiveLevels.length

    var body: some View {
        Waveform(mic: live.mic.suffix(count).map { UInt8(min($0, 1) * 255) }, system: live.system.suffix(count).map { UInt8(min($0, 1) * 255) }, bar: bar, gap: gap)
            .frame(width: CGFloat(count) * (bar + gap))
    }
}

struct LiveClock: View {
    let live: LiveLevels
    var body: some View {
        Text(clock(Double(live.seconds))).monospacedDigit()
    }
}

/// The button that records, as on every recorder: red in a ring. While it runs, the square that ends it.
struct RecordMark: View {
    var isOn = false
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            if isOn { RoundedRectangle(cornerRadius: size * 0.2).fill(Ink.recordFill).padding(size * 0.14) } else {
                Circle().strokeBorder(Ink.recordFill, lineWidth: size / 11)
                Circle().fill(Ink.recordFill).padding(size * 0.2)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Breathes while a recording runs. Core Animation moves it: a pulse of SwiftUI lays out the whole window for each frame, all through a call.
struct RecordDot: View {
    var size: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Breath(isStill: still).frame(width: size * 1.2, height: size * 1.2)
            // Stands on the line of the text beside it; the view of AppKit would hang its top there.
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            .accessibilityElement().accessibilityLabel(tr("Recording"))
    }

    private struct Breath: NSViewRepresentable {
        let isStill: Bool

        func makeNSView(context _: Context) -> DotView { DotView() }
        func updateNSView(_ view: DotView, context _: Context) { view.isStill = isStill }
    }

    private final class DotView: NSView {
        var isStill = false { didSet { if isStill != oldValue { breathe() } } }

        override var wantsUpdateLayer: Bool { true }
        override func hitTest(_: NSPoint) -> NSView? { nil }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        required init?(coder _: NSCoder) { fatalError() }

        override func updateLayer() { layer?.backgroundColor = NSColor(Ink.record).cgColor }

        override func layout() {
            super.layout()
            layer?.cornerRadius = bounds.height / 2
        }

        /// A layer loses its animations when it leaves the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { breathe() }
        }

        private func breathe() {
            layer?.removeAnimation(forKey: "breath")
            guard !isStill else { return }
            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 1
            breath.toValue = 0.4
            breath.duration = 1
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = .init(name: .easeInEaseOut)
            layer?.add(breath, forKey: "breath")
        }
    }
}

