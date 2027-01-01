import QuorumCore
import SwiftUI

/// Who spoke when.
struct SpokenTimes: Sendable, Equatable {
    let turns: [Turn]
    let lyrics: Lyrics

    init(_ turns: [Turn]) {
        self.turns = turns
        lyrics = Lyrics(turns)
    }

    func speaker(at time: Double) -> String? {
        guard let place = lyrics.place(at: time) else { return nil }
        return turns[place.turn].speaker
    }

    static func == (a: SpokenTimes, b: SpokenTimes) -> Bool { a.turns == b.turns }
}

/// The two sides of the call from one middle line: the user above it, the others below, each in the colour of who spoke.
struct SpokenWave: View, Equatable {
    let mic, system: [UInt8]
    /// One microphone heard everybody: both halves show it, each stretch in the colour of who spoke.
    var isRoom = false
    let voices: SpokenTimes?
    let duration: Double

    var body: some View {
        Canvas { context, size in
            // Nothing was measured to draw: a plain track.
            if mic.isEmpty, system.isEmpty {
                let track = CGRect(x: 0, y: (size.height - 3) / 2, width: size.width, height: 3)
                return context.fill(Path(roundedRect: track, cornerRadius: 1.5), with: .color(.primary.opacity(0.3)))
            }
            let count = max(Int(size.width / 4), 1)
            let above = Waveform.fit(mic, count), below = isRoom ? above : Waveform.fit(system, count), middle = size.height / 2
            // Looked up once, not for each piece.
            var colors: [String: GraphicsContext.Shading] = [:]
            func color(of speaker: String) -> GraphicsContext.Shading {
                if let known = colors[speaker] { return known }
                let color = context.resolve(.color(Ink.bars(of: speaker)))
                colors[speaker] = color
                return color
            }
            let still = context.resolve(.color(.primary.opacity(0.22)))
            for i in 0..<count {
                let x = CGFloat(i) * 4, isMine = above[i] >= 0.03, isTheirs = below[i] >= 0.03
                guard isMine || isTheirs else {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: middle - 1, width: 2, height: 2)), with: still)
                    continue
                }
                func piece(_ level: CGFloat, up: Bool) -> Path {
                    let height = max(level * (middle - 0.5), 2)
                    return Path(roundedRect: CGRect(x: x, y: up ? middle - 0.5 - height : middle + 0.5, width: 2.5, height: height), cornerRadius: 1.25)
                }
                let speaker = isTheirs ? voices?.speaker(at: duration * (Double(i) + 0.5) / Double(count)) : nil
                if isRoom {
                    // Before there is a transcript nobody is told apart.
                    let color = voices == nil ? color(of: Speaker.me) : speaker.map(color) ?? still
                    context.fill(piece(above[i], up: true), with: color)
                    context.fill(piece(below[i], up: false), with: color)
                    continue
                }
                if isMine { context.fill(piece(above[i], up: true), with: color(of: Speaker.me)) }
                if isTheirs {
                    context.fill(piece(below[i], up: false), with: color(of: speaker.flatMap { $0 == Speaker.me ? nil : $0 } ?? Speaker.remote(1)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
