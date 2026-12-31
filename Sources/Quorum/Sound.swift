import QuorumCore
import SwiftUI

/// The meeting drawn around one line: the user's voice above it, the others below.
struct Waveform: View, Equatable {
    var mic: [UInt8]
    var system: [UInt8]
    /// Played part, 0...1; nil draws everything at full strength.
    var progress: Double?
    var bar: CGFloat = 2
    var gap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let count = max(Int(size.width / (bar + gap)), 1), middle = size.height / 2
            let above = Self.fit(mic, count), below = Self.fit(system, count)
            for i in 0..<count {
                let x = CGFloat(i) * (bar + gap), up = max(above[i] * middle, bar / 2), down = max(below[i] * middle, bar / 2)
                let opacity = progress.map { Double(i) / Double(count) < $0 ? 1 : 0.3 } ?? 1
                // One capsule per moment, split at the middle line into the two voices.
                let capsule = Path(roundedRect: CGRect(x: x, y: middle - up, width: bar, height: up + down), cornerRadius: bar / 2)
                let quiet = above[i] < 0.03 && below[i] < 0.03
                if quiet {
                    context.fill(capsule, with: .color(.primary.opacity(0.18 * opacity + 0.04)))
                } else {
                    var top = context, bottom = context
                    top.clip(to: Path(CGRect(x: x, y: 0, width: bar, height: middle)))
                    top.fill(capsule, with: .color((above[i] < 0.03 ? Ink.theirs : Ink.mine).opacity(opacity)))
                    bottom.clip(to: Path(CGRect(x: x, y: middle, width: bar, height: middle)))
                    bottom.fill(capsule, with: .color((below[i] < 0.03 ? Ink.mine : Ink.theirs).opacity(opacity)))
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

/// One side of the recording as it sounds now, for the place where each side is named in words.
struct LevelBars: View {
    let levels: [Float]
    let color: Color
    var bar: CGFloat = 3
    var gap: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            for (i, level) in levels.enumerated() {
                let height = max(CGFloat(min(level, 1)) * size.height, bar)
                let rect = CGRect(x: CGFloat(i) * (bar + gap), y: (size.height - height) / 2, width: bar, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(level < 0.05 ? .primary.opacity(0.2) : color))
            }
        }
        .frame(width: CGFloat(levels.count) * (bar + gap), height: 22)
        .accessibilityHidden(true)
    }
}

struct LiveClock: View {
    let live: LiveLevels
    var body: some View {
        Text(clock(live.elapsed)).monospacedDigit().contentTransition(Motion.isReduced ? .identity : .numericText())
            .animation(Motion.spring, value: Int(live.elapsed))
    }
}

struct RecordDot: View {
    var size: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Image(systemName: "circle.fill").font(.system(size: size)).foregroundStyle(Ink.record)
            .symbolEffect(.pulse, options: .repeating, isActive: !still).accessibilityLabel(tr("Recording"))
    }
}

/// The face of a meeting: its own sound, so no two look the same.
struct VoicePrint: View {
    let peaks: (mic: [UInt8], system: [UInt8])
    var size: CGFloat = 36

    var body: some View {
        Waveform(mic: peaks.mic, system: peaks.system, bar: size / 15, gap: size / 18)
            .padding(size * 0.17)
            .frame(width: size, height: size)
            .background(.background.opacity(0.85), in: .rect(cornerRadius: size * 0.28))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(.primary.opacity(0.08)))
    }
}
