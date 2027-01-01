import ActivityKit
import AppIntents
import QuorumCore
import SwiftUI
import WidgetKit

@main
struct QuorumWidgets: WidgetBundle {
    var body: some Widget {
        MeetingLiveActivity()
        RecordControl()
        RecordWidget()
    }
}

/// The Dynamic Island, the Lock Screen and StandBy; small on Apple Watch and in CarPlay.
struct MeetingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeetingActivity.self) { context in
            Spoken(context.attributes.language) { Banner(state: context.state, isStale: context.isStale) }.widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            let state = context.state, isStale = context.isStale, language = context.attributes.language
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Spoken(language) { MeetingSign(state: state, isStale: isStale) }.padding(.leading, 6).padding(.top, 4) }
                DynamicIslandExpandedRegion(.trailing) { Spoken(language) { MeetingClock(state: state, isStale: isStale) }.font(.title3.weight(.semibold)).frame(maxWidth: 88, alignment: .trailing).padding(.trailing, 6) }
                DynamicIslandExpandedRegion(.bottom) { Spoken(language) { MeetingBody(state: state, isStale: isStale, isIsland: true) }.padding(.horizontal, 6).dynamicTypeSize(...DynamicTypeSize.large) }
            } compactLeading: {
                HStack(spacing: 5) {
                    MeetingMark(state: state, isStale: isStale, size: 9)
                    if state.phase == .recording, !isStale { MeetingWave(levels: state.levels, count: 5, height: 16).frame(width: 24) }
                }
                .padding(.leading, 3)
            } compactTrailing: {
                // A clock takes all the width it is offered.
                Spoken(language) { MeetingClock(state: state, isStale: isStale) }.font(.footnote.weight(.semibold)).frame(maxWidth: state.isLong ? 58 : 42)
            } minimal: {
                MeetingMark(state: state, isStale: isStale, size: 12)
            }
            .keylineTint(state.phase == .recording ? Ink.record : Ink.mine)
            .widgetURL(context.attributes.url)
        }
        .supplementalActivityFamilies([.small])
    }

    private struct Banner: View {
        @Environment(\.activityFamily) private var family
        let state: MeetingActivity.ContentState, isStale: Bool

        var body: some View {
            if family == .small {
                VStack(alignment: .leading, spacing: 6) {
                    MeetingSign(state: state, isStale: isStale)
                    HStack(spacing: 8) {
                        MeetingClock(state: state, isStale: isStale).font(.title3.weight(.semibold)).frame(maxWidth: state.isLong ? 88 : 62, alignment: .leading)
                        if state.phase == .recording { MeetingWave(levels: state.levels, count: 12, height: 20) }
                    }
                }
                .padding(10)
            } else { LockScreenMeeting(state: state, isStale: isStale) }
        }
    }
}

/// Texts in the language of the app. An extension cannot read the settings of the app, so they are told with the activity.
private struct Spoken<Content: View>: View {
    private let content: Content

    init(_ language: String, @ViewBuilder _ content: () -> Content) {
        L10n.use(language)
        self.content = content()
    }

    var body: some View { content }
}

/// Control Center, the Lock Screen and the Action button.
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "vn.io.kyng.quorum.ios.record") {
            ControlWidgetButton(action: StartRecording()) { Label("Record meeting", systemImage: "waveform.badge.mic") }
        }
        .displayName("Record meeting")
    }
}

/// A button on the Home Screen, in StandBy and beside the clock of the Lock Screen.
struct RecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "vn.io.kyng.quorum.ios.button", provider: Once()) { _ in Face().containerBackground(.background, for: .widget) }
            .configurationDisplayName("Record meeting").description("Put the phone on the table and press the red button.")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }

    private struct Once: TimelineProvider {
        struct Entry: TimelineEntry { let date = Date.now }

        func placeholder(in _: Context) -> Entry { Entry() }
        func getSnapshot(in _: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
        func getTimeline(in _: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Timeline(entries: [Entry()], policy: .never)) }
    }

    private struct Face: View {
        @Environment(\.widgetFamily) private var family

        var body: some View {
            Button(intent: StartRecording()) {
                switch family {
                case .accessoryCircular:
                    ZStack {
                        AccessoryWidgetBackground()
                        Image(systemName: "waveform.badge.mic").font(.title2)
                    }
                case .accessoryRectangular: Label("Record meeting", systemImage: "waveform.badge.mic").font(.headline).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                default:
                    VStack(alignment: .leading) {
                        Image(systemName: "largecircle.fill.circle").font(.system(size: 44)).foregroundStyle(Ink.record)
                        Spacer()
                        Text("Record meeting").font(.headline).foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain).accessibilityLabel("Record meeting")
        }
    }
}
