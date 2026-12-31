import QuorumCore
import SwiftUI

/// The recording itself, as a solid bar below the page: nothing is read through it. The moments the user marked stand on it
/// as stars.
struct PlayerBar: View {
    let model: AppModel
    let meeting: Meeting

    var body: some View {
        let player = model.player, peaks = model.peaks(meeting.id)
        HStack(spacing: Space.m) {
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(Ink.fill, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? tr("Pause") : tr("Play")).help(tr("Play or pause: Space"))
            Text(clock(player.time)).font(.detail.weight(.medium).monospacedDigit()).frame(minWidth: 40, alignment: .trailing)
            GeometryReader { area in
                Waveform(mic: peaks.mic, system: peaks.system, progress: meeting.duration > 0 ? player.time / meeting.duration : 0, bar: 2.5, gap: 2)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek($0.location.x / area.size.width * meeting.duration) })
                    .overlay(alignment: .topLeading) { marks(area.size.width) }
            }
            .frame(height: 34)
            .accessibilityElement().accessibilityLabel(tr("Playback position")).accessibilityValue(clock(player.time))
            .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 5 : -5)) }
            Text(clock(meeting.duration)).font(.detail.monospacedDigit()).foregroundStyle(Ink.quiet)
            Menu {
                Picker(tr("Speed"), selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                    ForEach([1, 1.25, 1.5, 2] as [Float], id: \.self) { Text(Self.speed($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { Text(Self.speed(player.rate)).font(.detail.weight(.semibold)).frame(minWidth: 32, minHeight: 24) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help(tr("Change playback speed")).accessibilityLabel(tr("Speed"))
        }
        .padding(.horizontal, Space.xl).frame(height: 56)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) { Divider() }
    }

    private static func speed(_ rate: Float) -> String { Double(rate).formatted(.number.locale(L10n.locale)) + "×" }

    /// A star where the user marked a moment; a click plays from a little before it.
    @ViewBuilder private func marks(_ width: CGFloat) -> some View {
        if meeting.duration > 0 {
            ForEach(Array(Moments.marks(in: meeting.notes).enumerated()), id: \.offset) { _, mark in
                Button { model.player.play(from: max(mark.t - 3, 0)) } label: {
                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Ink.theirs).frame(width: 24, height: 24, alignment: .top).contentShape(.rect)
                }
                .buttonStyle(.plain).offset(x: mark.t / meeting.duration * width - 12, y: -8)
                .help(mark.text.isEmpty ? tr("Marked at \(clock(mark.t))") : mark.text)
                .accessibilityLabel(tr("Marked at \(clock(mark.t))"))
            }
        }
    }
}
