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

/// A value behind the symbol that says what it is.
struct Fact: View {
    let symbol: String, text: String

    init(_ symbol: String, _ text: String) { (self.symbol, self.text) = (symbol, text) }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
            Text(text).monospacedDigit()
        }
        .lineLimit(1)
    }
}

/// Facts beside each other, or below each other when the words are large.
struct Facts<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
    }
}

/// A soft field in the colours of those who spoke, the most talkative first. So each meeting has a light of its own.
struct VoiceField: View {
    let voices: [Color]

    var body: some View {
        let c = (0..<4).map { voices.isEmpty ? Ink.mine : voices[$0 % voices.count] }
        MeshGradient(width: 3, height: 3, points: [[0, 0], [0.55, 0], [1, 0], [0, 0.45], [0.62, 0.4], [1, 0.6], [0, 1], [0.4, 1], [1, 1]],
                     colors: [c[0].opacity(0.34), c[0].opacity(0.22), c[1].opacity(0.3), c[0].opacity(0.16), c[2].opacity(0.14), c[1].opacity(0.2), c[3].opacity(0.16), c[0].opacity(0.08), c[2].opacity(0.18)])
            .accessibilityHidden(true)
    }
}

extension SpokenTimes {
    /// The colours of the voices, who spoke longest first.
    var voices: [Color] {
        Dictionary(turns.map { ($0.speaker, $0.t1 - $0.t0) }, uniquingKeysWith: +).sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { Ink.bars(of: $0.key) }
    }
}

/// The circles of several people, one partly over the other.
struct Faces: View {
    /// Name and colour.
    let people: [(name: String, color: Color)]

    var body: some View {
        HStack(spacing: -7) {
            ForEach(Array(people.prefix(5).enumerated()), id: \.offset) { _, one in
                Avatar(name: one.name, color: one.color).background(.background, in: .circle).overlay { Circle().strokeBorder(.background, lineWidth: 1.5) }
            }
            if people.count > 5 { Text("+\(people.count - 5)").font(.footnote.weight(.semibold)).foregroundStyle(Ink.quiet).padding(.leading, 12) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityElement().accessibilityLabel(people.map(\.name).joined(separator: ", "))
    }
}

/// A large symbol with a short name below, as the share sheet has them.
struct Tile<Badge: View>: View {
    let symbol: String, name: String
    var color = Ink.mine
    var isChosen = false
    @ViewBuilder var badge: Badge

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(isChosen ? .white : color).frame(width: 64, height: 64)
                .background(isChosen ? AnyShapeStyle(Ink.fill) : AnyShapeStyle(color.opacity(0.13)), in: .rect(cornerRadius: 20))
                .overlay(alignment: .topTrailing) { badge.font(.body.weight(.semibold)).offset(x: 7, y: -7) }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            Text(name).font(.footnote.weight(.medium)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .top).contentShape(.rect).accessibilityElement(children: .combine)
    }
}

extension Tile where Badge == EmptyView {
    init(symbol: String, name: String, color: Color = Ink.mine, isChosen: Bool = false) { self.init(symbol: symbol, name: name, color: color, isChosen: isChosen) { EmptyView() } }
}
