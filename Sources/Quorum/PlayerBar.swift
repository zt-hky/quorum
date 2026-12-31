import QuorumCore
import SwiftUI

/// The recording itself, as a bar floating over the page: who spoke when, with the moments the user marked
/// as stars. The time moves ten times a second, so only the small views that show it read it.
struct PlayerBar: View {
    let model: AppModel
    let meeting: Meeting
    let transcript: Transcript?
    /// When each turn is said, to colour the timeline and name who speaks now.
    @State private var voices: Voices?

    var body: some View {
        let player = model.player, peaks = model.peaks(meeting.id)
        HStack(spacing: Space.m) {
            HStack(spacing: 2) {
                skip(-10, "gobackward.10", tr("Back 10 seconds"))
                PlayButton(player: player)
                skip(10, "goforward.10", tr("Forward 10 seconds"))
            }
            Now(player: player)
            Timeline(player: player, meeting: meeting, mic: peaks.mic, system: peaks.system, voices: voices)
            Text(clock(meeting.duration)).font(.small.monospacedDigit()).foregroundStyle(Ink.quiet).fixedSize().accessibilityHidden(true)
            Menu {
                Picker(tr("Speed"), selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                    ForEach([1, 1.25, 1.5, 2] as [Float], id: \.self) { Text(Self.speed($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { Text(Self.speed(player.rate)).font(.detail.weight(.semibold)).frame(minWidth: 32, minHeight: 24) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help(tr("Change playback speed")).accessibilityLabel(tr("Speed"))
        }
        .padding(.leading, Space.s).padding(.trailing, Space.m).frame(height: 44)
        .glass(in: .rect(cornerRadius: Radius.bar, style: .continuous))
        // A little wider than the words of the page above it, and centred with them.
        .frame(maxWidth: Space.column + 2 * Space.m)
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .frame(maxWidth: .infinity)
        .task(id: transcript?.turns) {
            guard let turns = transcript?.turns else { return voices = nil }
            voices = await Task.detached { Voices(turns) }.value
        }
    }

    private static func speed(_ rate: Float) -> String { Double(rate).formatted(.number.locale(L10n.locale)) + "×" }

    private func skip(_ seconds: Double, _ symbol: String, _ title: String) -> some View {
        Button { model.player.seek(model.player.time + seconds) } label: {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 30, height: 32).contentShape(.rect)
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

private struct PlayButton: View {
    let player: Player

    var body: some View {
        Button { player.toggle() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 13)).foregroundStyle(.white)
                // The triangle has its weight at the left.
                .offset(x: player.isPlaying ? 0 : 1).frame(width: 30, height: 30).background(Ink.fill, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? tr("Pause") : tr("Play")).help(tr("Play or pause: Space"))
    }
}

/// Who spoke when.
private struct Voices: Sendable, Equatable {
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

    static func == (a: Voices, b: Voices) -> Bool { a.turns == b.turns }
}

/// The whole recording from left to right. Drawn once; playing only moves the head and the edge of the strong part.
private struct Timeline: View {
    let player: Player
    let meeting: Meeting
    let mic, system: [UInt8]
    let voices: Voices?
    @State private var pointer: CGFloat?

    var body: some View {
        GeometryReader { area in
            let width = area.size.width, duration = meeting.duration
            ZStack(alignment: .topLeading) {
                Group {
                    Pieces(mic: mic, system: system, voices: voices, duration: duration).equatable().opacity(0.42)
                    Pieces(mic: mic, system: system, voices: voices, duration: duration).equatable()
                        .mask(alignment: .leading) { Played(player: player, duration: duration, width: width) }
                }
                .frame(height: 30).offset(y: 7)
            }
            .frame(width: width, height: 44, alignment: .topLeading)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                player.isScrubbing = true
                player.seek(drag.location.x / width * duration)
                pointer = nil
            }.onEnded { _ in player.isScrubbing = false })
            .onContinuousHover { phase in
                if case .active(let at) = phase { pointer = at.x } else { pointer = nil }
            }
            .overlay(alignment: .topLeading) { marks(width) }
            .overlay(alignment: .topLeading) { Head(player: player, meeting: meeting, width: width) }
            .overlay(alignment: .topLeading) { hover(width) }
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel(tr("Playback position"))
        .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 5 : -5)) }
        .modifier(PositionValue(player: player))
    }

    /// The time under the pointer, above the bar.
    @ViewBuilder private func hover(_ width: CGFloat) -> some View {
        if let pointer, width > 0, meeting.duration > 0 {
            let at = min(max(pointer, 0), width)
            Text(clock(at / width * meeting.duration)).font(.small.weight(.medium).monospacedDigit())
                .padding(.horizontal, 8).frame(height: 22).flag()
                .fixedSize().frame(width: 0).offset(x: at, y: -24)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// A star where the user marked a moment; a click plays from a little before it.
    @ViewBuilder private func marks(_ width: CGFloat) -> some View {
        if meeting.duration > 0 {
            ForEach(Array(Moments.marks(in: meeting.notes).enumerated()), id: \.offset) { _, mark in
                Button { player.play(from: max(mark.t - 3, 0)) } label: {
                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Ink.theirs).frame(width: 24, height: 16).contentShape(.rect)
                }
                .buttonStyle(.plain).offset(x: mark.t / meeting.duration * width - 12)
                .help(mark.text.isEmpty ? tr("Marked at \(clock(mark.t))") : mark.text)
                .accessibilityLabel(tr("Marked at \(clock(mark.t))"))
            }
        }
    }
}

/// The two sides of the call from one middle line: the user above it, the others below, each in the colour of who spoke.
private struct Pieces: View, Equatable {
    let mic, system: [UInt8]
    let voices: Voices?
    let duration: Double

    var body: some View {
        Canvas { context, size in
            // Nothing was measured to draw: a plain track.
            if mic.isEmpty, system.isEmpty {
                let track = CGRect(x: 0, y: (size.height - 3) / 2, width: size.width, height: 3)
                return context.fill(Path(roundedRect: track, cornerRadius: 1.5), with: .color(.primary.opacity(0.3)))
            }
            let count = max(Int(size.width / 4), 1)
            let above = Waveform.fit(mic, count), below = Waveform.fit(system, count), middle = size.height / 2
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
                if isMine { context.fill(piece(above[i], up: true), with: color(of: Speaker.me)) }
                if isTheirs {
                    let speaker = voices?.speaker(at: duration * (Double(i) + 0.5) / Double(count))
                    context.fill(piece(below[i], up: false), with: color(of: speaker.flatMap { $0 == Speaker.me ? nil : $0 } ?? Speaker.remote(1)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Played: View {
    let player: Player
    let duration, width: CGFloat

    var body: some View {
        Rectangle().frame(width: duration > 0 ? min(player.time / duration, 1) * width : 0)
    }
}

/// The time the sound is at.
private struct Now: View {
    let player: Player

    var body: some View {
        Text(clock(player.time)).font(.small.weight(.medium).monospacedDigit()).fixedSize().frame(minWidth: 34, alignment: .trailing).accessibilityHidden(true)
    }
}

/// Where the sound is, as a red line, like the needle of a recorder.
private struct Head: View {
    let player: Player
    let meeting: Meeting
    let width: CGFloat

    var body: some View {
        if meeting.duration > 0, player.meetingID == meeting.id, player.time > 0 || player.isPlaying {
            Capsule().fill(Ink.record).frame(width: 2, height: 28).offset(x: min(player.time / meeting.duration, 1) * width - 1, y: 8)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Read here, so that the timeline is not built again at every tick.
private struct PositionValue: ViewModifier {
    let player: Player
    func body(content: Content) -> some View { content.accessibilityValue(clock(player.time)) }
}

private extension View {
    /// Small words over the timeline, solid so that the bars do not show through.
    func flag() -> some View { background(.background, in: .capsule).overlay { Capsule().strokeBorder(.primary.opacity(0.12)) } }
}
