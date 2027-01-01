import QuorumCore
import SwiftUI

/// The colours of the Mac app, by what they mean.
enum Ink {
    static let mine = color(Palette.mine), fill = color(Palette.fill), record = color(Palette.record), recordFill = color(Palette.recordFill)
    static let warning = color(Palette.warning), done = color(Palette.done), quiet = color(Palette.quiet), theirBars = color(Palette.theirBars)
    private static let voices = Palette.voices.map(color)

    static func of(_ speaker: String) -> Color {
        speaker == Speaker.me ? mine : voices[max((Int(speaker.dropFirst()) ?? 1) - 1, 0) % voices.count]
    }

    private static func color(_ tone: Palette.Tone) -> Color {
        func part(_ hex: Int, _ shift: Int) -> CGFloat { CGFloat(hex >> shift & 255) / 255 }
        return Color(uiColor: UIColor { look in
            let hex = look.userInterfaceStyle == .dark ? tone.dark : tone.light
            return UIColor(red: part(hex, 16), green: part(hex, 8), blue: part(hex, 0), alpha: 1)
        })
    }
}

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

/// The dot of a running recording.
struct RecordDot: View {
    var body: some View { Circle().fill(Ink.record).frame(width: 10, height: 10).accessibilityHidden(true) }
}

/// The sound of a meeting as its face: loud and quiet, in the two colours of the app.
struct SoundFace: View {
    /// The peaks of the recording, one byte each.
    let file: URL
    @State private var peaks: [UInt8] = []

    var body: some View {
        // Read here: what only the drawing reads does not bring it up again when the file has been read.
        let peaks = peaks
        Canvas { context, size in
            let count = 8, step = size.width / CGFloat(count), middle = size.height / 2
            for i in 0..<count {
                let part = peaks.isEmpty ? 0 : CGFloat(peaks[i * peaks.count / count..<max((i + 1) * peaks.count / count, i * peaks.count / count + 1)].max() ?? 0) / 255
                let height = max(part * middle, 1), x = (CGFloat(i) + 0.5) * step
                func bar(_ y: CGFloat, _ length: CGFloat, _ color: Color) {
                    context.fill(Path(roundedRect: CGRect(x: x - 1, y: y, width: 2, height: length), cornerRadius: 1), with: .color(color))
                }
                bar(middle - height, height, Ink.mine)
                bar(middle, height * (i.isMultiple(of: 2) ? 0.9 : 0.6), Ink.theirBars)
            }
        }
        .padding(7).frame(width: 40, height: 40).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10)).accessibilityHidden(true)
            .task(id: file) { self.peaks = (try? Data(contentsOf: file)).map(Array.init) ?? [] }
    }
}
