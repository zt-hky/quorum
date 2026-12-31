import QuorumCore
import SwiftUI

/// The meeting drawn around one line: the user's voice above it, the others below.
struct Waveform: View, Equatable {
    var mic: [UInt8]
    var system: [UInt8]
    var bar: CGFloat = 2
    var gap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let count = max(Int(size.width / (bar + gap)), 1), middle = size.height / 2
            let above = Self.fit(mic, count), below = Self.fit(system, count)
            // Looked up once, not for each bar.
            let mine = context.resolve(.color(Ink.mine)), theirs = context.resolve(.color(Ink.theirs)), still = context.resolve(.color(.primary.opacity(0.22)))
            for i in 0..<count {
                let x = CGFloat(i) * (bar + gap), up = max(above[i] * middle, bar / 2), down = max(below[i] * middle, bar / 2)
                // One capsule per moment, split at the middle line into the two voices.
                let capsule = Path(roundedRect: CGRect(x: x, y: middle - up, width: bar, height: up + down), cornerRadius: bar / 2)
                let quiet = above[i] < 0.03 && below[i] < 0.03
                if quiet {
                    context.fill(capsule, with: still)
                } else {
                    var top = context, bottom = context
                    top.clip(to: Path(CGRect(x: x, y: 0, width: bar, height: middle)))
                    top.fill(capsule, with: above[i] < 0.03 ? theirs : mine)
                    bottom.clip(to: Path(CGRect(x: x, y: middle, width: bar, height: middle)))
                    bottom.fill(capsule, with: below[i] < 0.03 ? mine : theirs)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Loudest value under each bar.
    static func fit(_ peaks: [UInt8], _ count: Int) -> [CGFloat] {
        guard !peaks.isEmpty else { return Array(repeating: 0, count: count) }
        return (0..<count).map { i in
            let from = i * peaks.count / count, to = max(from + 1, (i + 1) * peaks.count / count)
            return CGFloat(peaks[from..<min(to, peaks.count)].max() ?? 0) / 255
        }
    }
}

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

/// The face of a meeting: its own sound, so no two look the same. Each bar is how loud a stretch was on the whole, set against the other
/// stretches; the loudest moment of several minutes is nearly the same everywhere.
struct VoicePrint: View {
    let peaks: (mic: [UInt8], system: [UInt8])
    var size: CGFloat = 36

    var body: some View {
        Waveform(mic: Self.shape(peaks.mic), system: Self.shape(peaks.system), bar: size / 15, gap: size / 18)
            .frame(width: size, height: size)
    }

    private static func shape(_ peaks: [UInt8]) -> [UInt8] {
        let count = 8
        guard peaks.count >= count else { return peaks }
        let loud = (0..<count).map { i in
            let part = peaks[(i * peaks.count / count)..<((i + 1) * peaks.count / count)]
            return part.reduce(0.0) { $0 + Double($1) } / Double(part.count)
        }
        let low = loud.min()!, high = loud.max()!
        // Silence stays silence, and a side that is even all along stays even.
        guard high > 2 else { return Array(repeating: 0, count: count) }
        return loud.map { UInt8(255 * (high - low < 1 ? 0.6 : 0.22 + 0.78 * ($0 - low) / (high - low))) }
    }
}
