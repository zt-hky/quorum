import QuorumCore
import SwiftUI

// The look both apps share: colours, movement, and the small drawings that mean something.

/// Pages are white and words are black; colour says something. Violet is the user and what the user chooses, red is recording, amber warns, and a
/// light of several colours is an AI at work. Speakers keep their colour everywhere. The numbers live in `Palette`, where a test holds them to 4.5:1 on the page.
enum Ink {
    static let mine = dynamic(Palette.mine)
    /// The others as a drawing: bars and dots. Their names are written with `of(_:)`.
    static let theirs = dynamic(Palette.theirBars)
    /// Behind white symbols and text.
    static let fill = dynamic(Palette.fill)
    static let record = dynamic(Palette.record)
    static let recordFill = dynamic(Palette.recordFill)
    /// Behind what is chosen, and behind what the pointer is on.
    static let chosen = mine.opacity(0.13), hover = Color.primary.opacity(0.045)
    static let warning = dynamic(Palette.warning)
    static let done = dynamic(Palette.done)
    /// For the smaller words of a page. Rows of the list keep the system's grey, which follows the selection.
    static let quiet = dynamic(Palette.quiet)
    private static let voices = Palette.voices.map(dynamic)
    /// The light of `ThinkingLight`.
    static let thinking = Palette.thinking.map(dynamic)

    /// The colour a speaker's name is written in.
    static func of(_ speaker: String) -> Color {
        guard speaker != Speaker.me else { return mine }
        return voices[(max(Int(speaker.dropFirst()) ?? 1, 1) - 1) % voices.count]
    }

    /// The bars of a speaker's sound, which may be brighter than the name.
    static func bars(of speaker: String) -> Color { speaker == Speaker.remote(1) ? theirs : of(speaker) }

    private static func dynamic(_ tone: Palette.Tone) -> Color {
        #if os(macOS)
            func color(_ hex: Int) -> NSColor {
                NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
            }
            return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(tone.dark) : color(tone.light) })
        #else
            func color(_ hex: Int) -> UIColor {
                UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
            }
            return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(tone.dark) : color(tone.light) })
        #endif
    }
}

@MainActor
enum Motion {
    #if DEBUG
        /// A window nobody sees gets no frames, and what moves there would never arrive.
        static var isStill = false
        static var isReduced: Bool { isStill || asksForLess }
    #else
        static var isReduced: Bool { asksForLess }
    #endif
    #if os(macOS)
        private static var asksForLess: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    #else
        private static var asksForLess: Bool { UIAccessibility.isReduceMotionEnabled }
    #endif
    /// The one spring of the app. With "Reduce motion" things change in place.
    static var spring: Animation? { isReduced ? nil : .snappy(duration: 0.25) }
}

@MainActor
func withMotion(_ change: () -> Void) { withAnimation(Motion.spring, change) }

/// An AI, always with the same symbol.
struct AITile: View {
    let id: String
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(Ink.mine)
            .frame(width: size, height: size)
            .background(Ink.mine.opacity(0.1), in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch id {
        case _ where id.hasPrefix("cohere"): "waveform"
        case _ where id.hasPrefix("whisper"): "ear"
        case _ where id.hasPrefix("tiny"): "paperplane.fill"
        case "nemotron-3", "nemotron-3-ane", "sortformer": "person.2.fill"
        case "ollama": "laptopcomputer"
        case "apple": "apple.intelligence"
        case _ where id.contains("gemini"): "sparkle"
        default: "sparkles"
        }
    }
}

extension MinutesKind {
    var symbol: String {
        switch self {
        case .general: "doc.text"
        case .oneOnOne: "person.2"
        case .standup: "figure.stand"
        case .interview: "questionmark.bubble"
        case .lecture: "graduationcap"
        case .own: "text.quote"
        }
    }
}

extension MinutesChoice {
    var symbol: String {
        switch self {
        case .open: "sparkles"
        case .kind(let kind): kind.symbol
        case .prompt: MinutesKind.own.symbol
        }
    }
}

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
