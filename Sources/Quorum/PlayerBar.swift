import QuorumCore
import SwiftUI

/// The recording itself, as a dark bar floating over the page: a timeline of who spoke when, with the moments the user marked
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
            Timeline(player: player, meeting: meeting, mic: peaks.mic, system: peaks.system, voices: voices)
            HStack(spacing: 6) {
                skip(-10, "gobackward.10", tr("Back 10 seconds"))
                PlayButton(player: player)
                skip(10, "goforward.10", tr("Forward 10 seconds"))
            }
            Menu {
                Picker(tr("Speed"), selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                    ForEach([1, 1.25, 1.5, 2] as [Float], id: \.self) { Text(Self.speed($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { Text(Self.speed(player.rate)).font(.detail.weight(.semibold)).foregroundStyle(.white).frame(minWidth: 32, minHeight: 24) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help(tr("Change playback speed")).accessibilityLabel(tr("Speed"))
        }
        .padding(.leading, Space.l).padding(.trailing, Space.m).frame(height: 64)
        .background(Ink.bar, in: .rect(cornerRadius: Radius.bar, style: .continuous))
        // Its colours are those of the dark appearance, by day too.
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .padding(Space.m)
        .task(id: transcript?.turns) {
            guard let turns = transcript?.turns else { return voices = nil }
            voices = await Task.detached { Voices(turns) }.value
        }
    }

    private static func speed(_ rate: Float) -> String { Double(rate).formatted(.number.locale(L10n.locale)) + "×" }

    private func skip(_ seconds: Double, _ symbol: String, _ title: String) -> some View {
        Button { model.player.seek(model.player.time + seconds) } label: {
            Image(systemName: symbol).font(.title3).foregroundStyle(.white).frame(width: 40, height: 40)
                .background(.white.opacity(0.09), in: .rect(cornerRadius: Radius.chip)).contentShape(.rect)
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

private struct PlayButton: View {
    let player: Player

    var body: some View {
        Button { player.toggle() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).foregroundStyle(.white).frame(width: 46, height: 40)
                .background(.white.opacity(0.16), in: .rect(cornerRadius: Radius.chip)).contentShape(.rect)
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
                Shown(player: player, meeting: meeting, width: width)
                Group {
                    Pieces(mic: mic, system: system, voices: voices, duration: duration).equatable().opacity(0.42)
                    Pieces(mic: mic, system: system, voices: voices, duration: duration).equatable()
                        .mask(alignment: .leading) { Played(player: player, duration: duration, width: width) }
                }
                .frame(height: 28).offset(y: 12)
                Ruler(duration: duration).equatable().frame(height: 14).offset(y: 44)
            }
            .frame(width: width, height: 64, alignment: .topLeading)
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
            .overlay(alignment: .topLeading) { Head(player: player, meeting: meeting, voices: voices, width: width) }
            .overlay(alignment: .topLeading) { hover(width) }
        }
        .frame(height: 64)
        .accessibilityElement().accessibilityLabel(tr("Playback position"))
        .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 5 : -5)) }
        .modifier(PositionValue(player: player))
    }

    /// The time under the pointer, above the bar.
    @ViewBuilder private func hover(_ width: CGFloat) -> some View {
        if let pointer, width > 0, meeting.duration > 0 {
            let at = min(max(pointer, 0), width)
            Text(clock(at / width * meeting.duration)).font(.small.weight(.medium).monospacedDigit()).foregroundStyle(.white)
                .padding(.horizontal, 8).frame(height: 22).background(Ink.bar, in: .capsule)
                .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                .fixedSize().frame(width: 0).offset(x: at, y: -28)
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

/// The waveform in the colours of who spoke, a rounded piece for every moment.
private struct Pieces: View, Equatable {
    let mic, system: [UInt8]
    let voices: Voices?
    let duration: Double

    var body: some View {
        Canvas { context, size in
            let count = max(Int(size.width / 4), 1)
            let above = Waveform.fit(mic, count), below = Waveform.fit(system, count)
            var colors: [String: Color] = [:]
            for i in 0..<count {
                let time = duration * (Double(i) + 0.5) / Double(count)
                let level = max(above[i], below[i])
                let speaker = voices.map { $0.speaker(at: time) } ?? (above[i] > below[i] ? Speaker.me : Speaker.remote(1))
                var color = Color.white.opacity(0.28)
                if let speaker, level >= 0.03 {
                    if colors[speaker] == nil { colors[speaker] = Ink.onBar(speaker) }
                    color = colors[speaker]!
                }
                let height = max(level * size.height, 2.5)
                let piece = CGRect(x: CGFloat(i) * 4, y: (size.height - height) / 2, width: 2.5, height: height)
                context.fill(Path(roundedRect: piece, cornerRadius: 1.25), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Fine ticks with a time every so often.
private struct Ruler: View, Equatable {
    let duration: Double

    var body: some View {
        Canvas { context, size in
            guard duration > 0, size.width > 0 else { return }
            let steps: [Double] = [5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]
            let step = steps.first { $0 / duration * size.width >= 84 } ?? 7200
            let fine = step / 5
            for i in 0...Int(duration / fine) {
                let x = Double(i) * fine / duration * size.width
                if i % 5 == 0, x < size.width - 80 {
                    context.draw(label(Double(i) * fine), at: CGPoint(x: x, y: size.height / 2), anchor: .leading)
                } else if i % 5 != 0, x < size.width - 48 {
                    context.fill(Path(CGRect(x: x, y: size.height / 2 - 2.5, width: 1, height: 5)), with: .color(.white.opacity(0.22)))
                }
            }
            context.draw(label(duration), at: CGPoint(x: size.width, y: size.height / 2), anchor: .trailing)
        }
        .accessibilityHidden(true)
    }

    private func label(_ time: Double) -> Text {
        Text(clock(time)).font(.small.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
    }
}

/// The part of the meeting the transcript page shows, as a lighter window on the timeline.
private struct Shown: View {
    let player: Player
    let meeting: Meeting
    let width: CGFloat

    var body: some View {
        if player.meetingID == meeting.id, let shown = player.shown, meeting.duration > 0 {
            let from = min(max(shown.lowerBound / meeting.duration, 0), 1) * width
            let to = min(max(shown.upperBound / meeting.duration, 0), 1) * width
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.11))
                .strokeBorder(.white.opacity(0.2))
                .frame(width: max(to - from, 10), height: 52).offset(x: from, y: 6)
                .accessibilityHidden(true)
        }
    }
}

private struct Played: View {
    let player: Player
    let duration, width: CGFloat

    var body: some View {
        Rectangle().frame(width: duration > 0 ? min(player.time / duration, 1) * width : 0)
    }
}

/// Where the sound is: a line, and above the bar the time and who speaks then.
private struct Head: View {
    let player: Player
    let meeting: Meeting
    let voices: Voices?
    let width: CGFloat

    var body: some View {
        if meeting.duration > 0, player.meetingID == meeting.id, player.time > 0 || player.isPlaying {
            let x = min(player.time / meeting.duration, 1) * width
            let speaker = voices?.speaker(at: player.time)
            ZStack(alignment: .topLeading) {
                Capsule().fill(.white).frame(width: 2, height: 52).offset(x: x - 1, y: 6)
                HStack(spacing: 4) {
                    Text(clock(player.time)).font(.small.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 22).background(Ink.fill, in: .capsule)
                    if let speaker {
                        Text(meeting.name(of: speaker)).font(.small.weight(.semibold)).foregroundStyle(Ink.onBar(speaker)).lineLimit(1)
                            .padding(.horizontal, 8).frame(height: 22).background(Ink.bar, in: .capsule)
                    }
                }
                .fixedSize()
                // Centred on the line, and kept on the bar at its ends; the name hangs to the side of the time.
                .offset(x: min(max(x - 24, 0), max(width - 160, 0)), y: -14)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Read here, so that the timeline is not built again at every tick.
private struct PositionValue: ViewModifier {
    let player: Player
    func body(content: Content) -> some View { content.accessibilityValue(clock(player.time)) }
}
