import AppKit
import QuorumCore
import SwiftUI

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
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(tone.dark) : color(tone.light) })
    }
}

/// The type scale, that of a Mac app: 13 points to read. Every role is a text style, so the app follows the text size set in macOS.
extension Font {
    /// The name of a meeting.
    static let pageTitle = Font.title.weight(.bold)
    /// The summary: what somebody reads who reads nothing else.
    static let lead = Font.title3
    static let section = Font.title3.weight(.semibold)
    /// Minutes, transcript and notes.
    static let reading = Font.body
    /// What was said.
    static let spoken = Font.body
    /// Names of things in lists and on buttons.
    static let strong = Font.headline
    static let detail = Font.callout
    /// Times, counts and hints. Nothing in the app is smaller.
    static let small = Font.subheadline
}

/// Steps of space and of rounding; nothing in between.
enum Space {
    /// The width of a readable column of text.
    static let column: CGFloat = 680
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 20, xxl: CGFloat = 28
}

enum Radius {
    static let chip: CGFloat = 10, card: CGFloat = 14, bar: CGFloat = 18, floating: CGFloat = 26
}

enum Motion {
    #if DEBUG
        /// A window nobody sees gets no frames, and what moves there would never arrive.
        static var isStill = false
        static var isReduced: Bool { isStill || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    #else
        static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    #endif
    /// The one spring of the app. With "Reduce motion" things change in place.
    static var spring: Animation? { isReduced ? nil : .snappy(duration: 0.25) }
}

func withMotion(_ change: () -> Void) { withAnimation(Motion.spring, change) }

/// The buttons on glass. System glass buttons would put glass on glass.
struct PillButton: ButtonStyle {
    /// `record` starts a recording or ends it, `primary` is what goes on from here.
    enum Role { case record, primary, quiet }
    var role = Role.quiet
    /// Takes the width its container offers.
    var wide = false
    var height: CGFloat = 28
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.strong)
            .lineLimit(1).fixedSize(horizontal: !wide, vertical: true)
            .padding(.horizontal, 12).frame(height: height)
            .foregroundStyle(ink)
            .background(fill, in: .capsule)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .animation(Motion.spring, value: configuration.isPressed)
    }

    private var ink: AnyShapeStyle {
        switch role {
        case .record, .primary: AnyShapeStyle(.white)
        case .quiet: AnyShapeStyle(.primary)
        }
    }

    private var fill: AnyShapeStyle {
        switch role {
        case .record: AnyShapeStyle(Ink.recordFill)
        case .primary: AnyShapeStyle(Ink.fill)
        case .quiet: AnyShapeStyle(.primary.opacity(0.07))
        }
    }
}

/// A word or two to click in the middle of a page. The system would draw it blue.
struct TextButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.medium).foregroundStyle(Ink.mine)
            .underline(hovering).opacity(configuration.isPressed ? 0.6 : 1).contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// Lays its children out like words: side by side, and on the next line when the width is used up.
struct Flow: Layout {
    var spacing: CGFloat = Space.s
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2), proposal: .init(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = [], width: CGFloat = 0, height: CGFloat = 0, y: CGFloat = 0 }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.init(width: width, height: nil))
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row(y: rows[rows.count - 1].y + rows[rows.count - 1].height + lineSpacing))
            }
            let last = rows.count - 1
            rows[last].width += (rows[last].items.isEmpty ? 0 : spacing) + size.width
            rows[last].height = max(rows[last].height, size.height)
            rows[last].items.append(i)
        }
        return rows
    }
}

extension View {
    /// Column width of a readable document.
    func page() -> some View { frame(maxWidth: Space.column, alignment: .leading).frame(maxWidth: .infinity) }

    /// White up to the edges of the window, like a page of Notes.
    func whitePage() -> some View { background { Color(nsColor: .textBackgroundColor).ignoresSafeArea().accessibilityHidden(true) } }

    /// Small things to click are at least 24 points each way.
    func target() -> some View { frame(minWidth: 24, minHeight: 24).contentShape(.rect) }

    /// A quiet chip: a word with a count, a name to pick, an owner.
    func chip(selected: Bool = false) -> some View {
        font(.detail).lineLimit(1).padding(.horizontal, 10).frame(minHeight: 24)
            .background(Color.primary.opacity(selected ? 0.12 : 0.055), in: .capsule)
            .contentShape(.capsule)
    }
}
