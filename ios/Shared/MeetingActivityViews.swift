import AppIntents
import QuorumCore
import SwiftUI

// The pieces of the Live Activity. In the app too, whose debug builds put them on a page to look at.

/// The Lock Screen, and the banner of phones without a Dynamic Island.
struct LockScreenMeeting: View {
    let state: MeetingActivity.ContentState
    /// Nothing was heard of the app for a minute.
    var isStale = false

    var body: some View {
        // iOS cuts off what is higher than 160 points.
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if state.phase == .recording, !isStale {
                    MeetingMark(state: state).accessibilityElement().accessibilityLabel(tr("Recording"))
                    MeetingWave(levels: state.levels, height: 22)
                } else {
                    MeetingSign(state: state, isStale: isStale)
                    Spacer(minLength: 0)
                }
                MeetingClock(state: state, isStale: isStale).font(.title3.weight(.semibold)).frame(maxWidth: state.isLong ? 88 : 62, alignment: .trailing)
            }
            MeetingBody(state: state, isStale: isStale)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        // The height cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// What goes on, in a word or two.
struct MeetingSign: View {
    let state: MeetingActivity.ContentState
    var isStale = false

    var body: some View {
        HStack(spacing: 7) {
            MeetingMark(state: state, isStale: isStale)
            Text(words).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
    }

    private var words: String {
        switch state.phase {
        case .recording: isStale ? tr("Recording interrupted") : tr("Recording")
        case .working: state.stage
        case .waiting: tr("Recording saved")
        }
    }
}

struct MeetingMark: View {
    let state: MeetingActivity.ContentState
    var isStale = false
    var size: CGFloat = 11

    var body: some View {
        switch state.phase {
        case .recording where isStale || state.warning != nil: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size + 2)).foregroundStyle(Ink.warning)
        case .recording: Circle().fill(Ink.record).frame(width: size, height: size)
        // The light of an AI at work. Here nothing may move by itself.
        case .working: Circle().fill(AngularGradient(colors: Ink.thinking + Ink.thinking.prefix(1), center: .center)).frame(width: size + 3, height: size + 3)
        case .waiting: Image(systemName: "checkmark.circle.fill").font(.system(size: size + 3)).foregroundStyle(Ink.done)
        }
    }
}

struct MeetingClock: View {
    let state: MeetingActivity.ContentState
    var isStale = false

    var body: some View {
        switch state.phase {
        // Nobody knows when it ended.
        case .recording where isStale: EmptyView()
        // iOS counts, also while the app is silent.
        case .recording: Text(timerInterval: state.start...state.start.addingTimeInterval(86400), countsDown: false).monospacedDigit().multilineTextAlignment(.trailing)
        case .working, .waiting: if let fraction = state.fraction { Text(fraction.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale))).monospacedDigit() }
        }
    }
}

/// Everything under the first line.
struct MeetingBody: View {
    let state: MeetingActivity.ContentState
    var isStale = false
    /// In the Dynamic Island the camera stands where the Lock Screen has the sound.
    var isIsland = false

    var body: some View {
        switch state.phase {
        case .recording where isStale: note(tr("Open Quorum to go on. What was recorded is kept."))
        case .recording:
            VStack(alignment: .leading, spacing: isIsland ? 7 : 9) {
                if isIsland { MeetingWave(levels: state.levels, height: 15) }
                // The newest words stand at the end.
                if let warning = state.warning { Text(warning).font(.footnote).foregroundStyle(Ink.warning).lineLimit(2) } else if !state.words.isEmpty {
                    Text(state.words).font(.footnote).foregroundStyle(.secondary).lineLimit(2).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading).contentTransition(.opacity)
                }
                buttons
            }
        case .working: ProgressView(value: state.fraction ?? 0).tint(Ink.mine)
        case .waiting: note(tr("Open Quorum to write down the words and the minutes."))
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }

    private var buttons: some View {
        HStack(spacing: 10) {
            if state.asks {
                Button(intent: AskToStop(false)) { face(tr("Keep recording")) }.tint(.gray)
                Button(intent: StopRecording()) { face(tr("Stop and save")) }.tint(Ink.recordFill).buttonStyle(.borderedProminent)
            } else {
                Button(intent: MarkMoment()) {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                        if state.stars > 0 { Text("\(state.stars)").monospacedDigit().contentTransition(.numericText()) } else { Text(tr("Mark")) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 20)
                }
                .tint(Ink.warning).accessibilityLabel(tr("Mark this moment"))
                Button(intent: AskToStop(true)) { Label(tr("Stop"), systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 20) }.tint(Ink.record)
            }
        }
        .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule).lineLimit(1)
    }

    private func face(_ text: String) -> some View { Text(text).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 20) }
}

/// The loudness of the last seconds. Bars of their own, which iOS moves from one state to the next.
struct MeetingWave: View {
    let levels: [UInt8]
    /// How many of the newest.
    var count = MeetingWave.most
    let height: CGFloat

    static let most = 40

    var body: some View {
        let shown = levels.suffix(count), bars = Array(repeating: UInt8(0), count: count - shown.count) + shown
        HStack(spacing: 2.5) {
            ForEach(bars.indices, id: \.self) { i in Capsule().fill(Ink.mine).frame(maxWidth: .infinity).frame(height: max(CGFloat(bars[i]) / 100 * height, 3)) }
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

extension MeetingActivity.ContentState {
    /// A clock that counts by itself is as wide as it is allowed to be, and without a limit the extension crashes.
    var isLong: Bool { phase == .recording && start < .now.addingTimeInterval(-3570) }
}
