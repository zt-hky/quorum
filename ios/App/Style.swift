import QuorumCore
import SwiftUI

/// A moment of the recording; a tap plays from there.
struct TimePill: View {
    let time: Double
    let play: (Double) -> Void

    var body: some View {
        Button { play(time) } label: {
            Text(clock(time)).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Ink.quiet)
                .padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary.opacity(0.6), in: .capsule)
                // As large as a finger.
                .padding(.vertical, 8).contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.vertical, -8)
        .accessibilityLabel(tr("Play from \(clock(time))"))
    }
}

struct Tag: View {
    let text: String, symbol: String, color: Color

    var body: some View {
        Label(text, systemImage: symbol).labelStyle(TagLabel()).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3).background(color.opacity(0.12), in: .capsule)
    }

    private struct TagLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }
}

struct Avatar: View {
    let name: String, color: Color
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 30

    var body: some View {
        // Vietnamese names are told apart by their last word.
        Text(String(name.split(separator: " ").last?.first ?? "?").uppercased()).font(.footnote.weight(.semibold)).foregroundStyle(color)
            .frame(width: size, height: size).background(color.opacity(0.15), in: .circle).accessibilityHidden(true)
    }
}

/// The dot of a running recording. It breathes, as on the Mac.
struct RecordDot: View {
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Image(systemName: "circle.fill").font(.system(size: 11)).foregroundStyle(Ink.record).symbolEffect(.pulse, isActive: !still).accessibilityHidden(true)
    }
}

/// The sound of a meeting as its face. One microphone heard everybody, so both halves are the same.
struct SoundFace: View {
    /// The peaks of the recording, one byte each.
    let file: URL
    @State private var peaks: [UInt8] = []

    var body: some View {
        VoicePrint(peaks: (peaks, peaks), size: 32).task(id: file) { peaks = (try? Data(contentsOf: file)).map(Array.init) ?? [] }
    }
}
