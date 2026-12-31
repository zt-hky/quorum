import AppKit
import QuorumCore
import SwiftUI

/// The two sides of a call keep their colour everywhere: violet is the user, amber everybody else. Told-apart speakers of the
/// other side get their own. The numbers live in `Palette`, where a test holds them to 4.5:1 against the page.
enum Ink {
    static let mine = dynamic(Palette.mine)
    /// The others as a drawing: bars and dots. Their names are written with `of(_:)`.
    static let theirs = dynamic(Palette.theirBars)
    /// Behind white symbols and text.
    static let fill = dynamic(Palette.fill)
    static let record = dynamic(Palette.record)
    static let warning = dynamic(Palette.warning)
    static let done = dynamic(Palette.done)
    /// For the smaller words of a page. Rows of the list keep the system's grey, which follows the selection.
    static let quiet = dynamic(Palette.quiet)
    private static let voices = Palette.voices.map(dynamic)
    /// What floats over the page, such as the player.
    static let bar = dynamic(Palette.bar)
    static let glowMine = dynamic(Palette.glowMine), glowTheirs = dynamic(Palette.glowTheirs)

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

/// The type scale. Every role is a text style, so the app follows the text size set in macOS.
extension Font {
    /// The name of a meeting.
    static let pageTitle = Font.largeTitle.weight(.bold)
    /// The summary: what somebody reads who reads nothing else.
    static let lead = Font.title2
    static let section = Font.title2.weight(.semibold)
    /// Minutes, transcript and notes.
    static let reading = Font.title3
    /// What was said, large enough to follow from a distance while it is played.
    static let spoken = Font.title2
    /// Names of things in lists and on buttons.
    static let strong = Font.headline
    static let detail = Font.callout
    /// Times, counts and hints. Nothing in the app is smaller.
    static let small = Font.subheadline
}

/// Steps of space and of rounding; nothing in between.
enum Space {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
}

enum Radius {
    static let chip: CGFloat = 10, card: CGFloat = 14, bar: CGFloat = 18, paper: CGFloat = 20, floating: CGFloat = 26
}

enum Motion {
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// The one spring of the app. With "Reduce motion" things change in place.
    static var spring: Animation? { isReduced ? nil : .snappy(duration: 0.25) }
}

func withMotion(_ change: () -> Void) { withAnimation(Motion.spring, change) }

/// The buttons on glass. System glass buttons would put glass on glass.
struct PillButton: ButtonStyle {
    /// `stop` is easy to find without being loud.
    enum Role { case primary, quiet, stop }
    var role = Role.quiet
    /// Takes the width its container offers.
    var wide = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.strong)
            .lineLimit(1).fixedSize(horizontal: !wide, vertical: true)
            .padding(.horizontal, 14).frame(height: 32)
            .foregroundStyle(ink)
            .background(fill, in: .capsule)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .animation(Motion.spring, value: configuration.isPressed)
    }

    private var ink: AnyShapeStyle {
        switch role {
        case .primary: AnyShapeStyle(.white)
        case .stop: AnyShapeStyle(Ink.mine)
        case .quiet: AnyShapeStyle(.primary)
        }
    }

    private var fill: AnyShapeStyle {
        switch role {
        case .primary: AnyShapeStyle(Ink.fill)
        case .stop: AnyShapeStyle(Ink.mine.opacity(0.14))
        case .quiet: AnyShapeStyle(.primary.opacity(0.09))
        }
    }
}

/// What the window stands on: a breath of the two colours of a call, the user's from above and the others' from the far corner.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { area in
            let reach = max(area.size.width, area.size.height), strength = scheme == .dark ? 0.75 : 0.8
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                RadialGradient(colors: [Ink.glowMine.opacity(strength), .clear], center: .topLeading, startRadius: 0, endRadius: reach * 0.75)
                RadialGradient(colors: [Ink.glowTheirs.opacity(strength), .clear], center: .bottomTrailing, startRadius: 0, endRadius: reach * 0.7)
            }
        }
        .ignoresSafeArea().accessibilityHidden(true)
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
    func page() -> some View { frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity) }

    /// A sheet that lies on the backdrop, with everything to read on it.
    func paper() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.paper, style: .continuous)
        return background(Color(nsColor: .textBackgroundColor), in: shape).clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.07)) }
            .shadow(color: .black.opacity(0.07), radius: 14, y: 4)
    }

    /// The one place on a page that is about recording: paper with a wash of the two colours of a call.
    func washed() -> some View {
        background { LinearGradient(colors: [Ink.glowMine.opacity(0.5), Ink.glowTheirs.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing) }.paper()
    }

    /// Floats over the page.
    func floating(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Ink.bar, in: shape).overlay { shape.strokeBorder(.primary.opacity(0.08)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    /// Small things to click are at least 24 points each way.
    func target() -> some View { frame(minWidth: 24, minHeight: 24).contentShape(.rect) }

    /// A quiet chip: a word with a count, a name to pick, an owner.
    func chip(selected: Bool = false) -> some View {
        font(.detail).lineLimit(1).padding(.horizontal, 10).frame(minHeight: 24)
            .background(selected ? AnyShapeStyle(Ink.mine.opacity(0.16)) : AnyShapeStyle(.primary.opacity(0.06)), in: .capsule)
            .contentShape(.capsule)
    }
}
