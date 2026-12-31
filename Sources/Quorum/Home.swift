import QuorumCore
import SwiftUI

/// What is still to be done from the meetings of the last weeks, read away from the main thread.
@MainActor @Observable
final class OpenTasks {
    struct Item: Identifiable, Equatable, Sendable {
        var meeting: String, title: String, run: String, index: Int, action: Minutes.Action
        var id: String { "\(meeting) \(run) \(index)" }
    }

    private(set) var items: [Item] = []
    /// The first sentence of the minutes, by meeting.
    private(set) var summaries: [String: String] = [:]
    private(set) var loaded = false

    /// Meetings looked at; what is older than that is hardly still open.
    private static let most = 40

    func load(_ meetings: [Meeting], from library: Library) async {
        let recent = Array(meetings.prefix(Self.most))
        let read = await Task.detached { () -> ([Item], [String: String]) in
            var items: [Item] = [], summaries: [String: String] = [:]
            for meeting in recent {
                guard let run = library.chosenMinutes(meeting) else { continue }
                summaries[meeting.id] = run.minutes.summary
                for (i, action) in run.minutes.actions.enumerated() where !action.done && !action.task.isEmpty {
                    items.append(Item(meeting: meeting.id, title: meeting.title, run: run.id, index: i, action: action))
                }
            }
            // Those with a day come first, the earliest on top.
            return (items.enumerated().sorted { ($0.element.action.dueDate ?? "9999", $0.offset) < ($1.element.action.dueDate ?? "9999", $1.offset) }.map(\.element), summaries)
        }.value
        guard !Task.isCancelled else { return }
        (items, summaries, loaded) = (read.0, read.1, true)
    }

    /// Ticks it in the minutes it stands in.
    func finish(_ item: Item, in library: Library) throws {
        guard var run = library.minutes(item.meeting).first(where: { $0.id == item.run }), run.minutes.actions.indices.contains(item.index),
              run.minutes.actions[item.index].task == item.action.task else { return items.removeAll { $0.id == item.id } }
        run.minutes.actions[item.index].done = true
        try library.save(run, in: item.meeting)
        items.removeAll { $0.id == item.id }
    }
}

/// The first page: record, what is still open, and the last meetings.
struct Home: View {
    let model: AppModel
    @State private var tasks = OpenTasks()
    /// A task that was just ticked stays for a moment, so that one sees what happened.
    @State private var ticked: Set<String> = []
    @State private var showsAll = false
    @State private var isWide = true

    private static let few = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                greeting
                RecordCard(model: model)
                SetupReminder(model: model)
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.l)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.l))
                layout {
                    open
                    recent
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
            .frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity)
            .padding(.horizontal, Space.xxl).padding(.top, Space.l).padding(.bottom, Space.xxl)
        }
        .fadingTop()
        .firstPage()
        .task(id: Changes(meetings: model.meetings.map { "\($0.id) \($0.minutesID ?? "")" }, busy: model.jobs.count)) { await tasks.load(model.meetings, from: model.library) }
    }

    private struct Changes: Equatable { var meetings: [String], busy: Int }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(Self.hello(Calendar.current.component(.hour, from: .now))).font(.pageTitle).accessibilityAddTraits(.isHeader)
            Text(week).font(.reading).foregroundStyle(Ink.quiet)
        }
    }

    private static func hello(_ hour: Int) -> String {
        switch hour {
        case 5..<12: tr("Good morning")
        case 12..<18: tr("Good afternoon")
        default: tr("Good evening")
        }
    }

    /// The day, and how much was recorded in the last seven.
    private var week: String {
        let day = Date.now.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.wide).day().month(.wide))
        let last = model.meetings.filter { $0.startedAt > .now.addingTimeInterval(-7 * 86400) && $0.id != model.recordingID }
        let today = day.prefix(1).uppercased() + day.dropFirst()
        guard !last.isEmpty else { return today }
        return today + " · " + tr("\(last.count) meetings in seven days, \(length(inWords: last.reduce(0) { $0 + $1.duration }))")
    }

    // MARK: Tasks

    private var open: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text(tr("Still open")).font(.section).accessibilityAddTraits(.isHeader)
                Spacer()
                if !tasks.items.isEmpty { Text("\(tasks.items.count)").font(.strong.monospacedDigit()).foregroundStyle(Ink.mine).chip(selected: true) }
            }
            if tasks.items.isEmpty {
                Text(tasks.loaded ? tr("Nothing to do from your last meetings.") : " ").font(.reading).foregroundStyle(Ink.quiet).padding(.vertical, Space.s)
            } else {
                VStack(spacing: 0) {
                    let shown = showsAll ? tasks.items[...] : tasks.items.prefix(Self.few)
                    ForEach(shown) { item in
                        row(item)
                        if item.id != shown.last?.id { Divider().padding(.leading, 34) }
                    }
                }
                if tasks.items.count > Self.few {
                    Button(showsAll ? tr("Show fewer") : tr("Show all \(tasks.items.count)")) { withMotion { showsAll.toggle() } }.buttonStyle(.link)
                }
            }
        }
        .padding(Space.xl).frame(maxWidth: .infinity, alignment: .topLeading).paper()
    }

    private func row(_ item: OpenTasks.Item) -> some View {
        let done = ticked.contains(item.id)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { finish(item) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(done ? AnyShapeStyle(Ink.done) : AnyShapeStyle(Ink.quiet)).target()
            }
            .buttonStyle(.plain).accessibilityLabel(tr("Not done")).accessibilityHint(item.action.task)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.action.task).font(.reading).strikethrough(done).foregroundStyle(done ? AnyShapeStyle(Ink.quiet) : AnyShapeStyle(.primary)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Button { model.selection = item.meeting } label: {
                    Text([item.action.owner, item.action.due, item.title].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")).font(.detail).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                .buttonStyle(.plain).help(tr("Open the meeting"))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }

    private func finish(_ item: OpenTasks.Item) {
        guard ticked.insert(item.id).inserted else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            withMotion {
                do { try tasks.finish(item, in: model.library) } catch { model.alert = tr("The minutes could not be saved: \(error.localizedDescription)") }
                ticked.remove(item.id)
            }
        }
    }

    // MARK: Meetings

    private var recent: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(tr("Last meetings")).font(.section).accessibilityAddTraits(.isHeader)
            VStack(spacing: Space.xs) {
                ForEach(model.meetings.filter { $0.id != model.recordingID }.prefix(5)) { RecentRow(model: model, meeting: $0, summary: tasks.summaries[$0.id]) }
            }
            .padding(.horizontal, -Space.s)
        }
        .padding(Space.xl).frame(maxWidth: .infinity, alignment: .topLeading).paper()
    }
}

private struct RecentRow: View {
    let model: AppModel
    let meeting: Meeting
    let summary: String?
    @State private var hovering = false

    var body: some View {
        Button { model.selection = meeting.id } label: {
            HStack(alignment: .top, spacing: Space.m) {
                VoicePrint(peaks: model.peaks(meeting.id), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meeting.title).font(.strong).lineLimit(1)
                    Text("\(meeting.startedAt.formatted(Date.FormatStyle(locale: L10n.locale).day().month(.abbreviated))), \(meeting.startedAt.time) · \(length(inWords: meeting.duration))")
                        .font(.detail).foregroundStyle(Ink.quiet).monospacedDigit().lineLimit(1)
                    if let summary, !summary.isEmpty { Text(summary).font(.detail).foregroundStyle(Ink.quiet).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(Space.s).contentShape(.rect)
            .background(.primary.opacity(hovering ? 0.05 : 0), in: .rect(cornerRadius: Radius.chip))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

/// The one thing this app is for, as a card in its two colours. While a recording runs it shows that and leads there.
private struct RecordCard: View {
    let model: AppModel

    var body: some View {
        let call = model.panel.state.callToRecord
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                if model.isRecording {
                    LiveClock(live: model.live).font(.pageTitle)
                    Text(model.meeting(model.recordingID)?.title ?? tr("Recording")).font(.reading).lineLimit(1).opacity(0.85)
                } else if let call {
                    Text(call.title ?? tr("You are in a call")).font(.section).lineLimit(2)
                    Text(call.service).font(.reading).opacity(0.85)
                } else {
                    Text(tr("Ready when you are")).font(.section)
                    Text(tr("Join a call and a small card offers to record it. For a meeting in a room, press Record.")).font(.detail).opacity(0.85)
                        .frame(maxWidth: 420, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.m)
            if model.isRecording {
                button(tr("Follow live"), "waveform") { model.selection = model.recordingID }
            } else {
                button(tr("Record"), "record.circle.fill") { model.startRecording() }.help(tr("Shortcut from anywhere: \(model.settings.shortcut.label)"))
            }
        }
        .foregroundStyle(.white)
        .padding(Space.xl)
        .background { Bars().opacity(0.3).mask(LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black, location: 0.7), .init(color: .black, location: 0.76), .init(color: .clear, location: 0.85)], startPoint: .leading, endPoint: .trailing)).accessibilityHidden(true) }
        .background(Ink.bar.gradient, in: .rect(cornerRadius: Radius.paper))
        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.strong).padding(.horizontal, Space.s).frame(height: 34) }
            .buttonStyle(PillButton(role: model.isRecording ? .primary : .record))
    }

    /// The sign of the app, wide.
    private struct Bars: View {
        var body: some View {
            Canvas { context, size in
                let step = 14.0, middle = size.height / 2
                for i in 0..<Int(size.width / step) {
                    let x = Double(i) * step, wave = abs(sin(Double(i) * 0.9) * cos(Double(i) * 0.37))
                    let up = 4 + wave * middle * 0.8, down = 4 + abs(cos(Double(i) * 0.7) * sin(Double(i) * 0.23 + 1)) * middle * 0.8
                    context.fill(Path(roundedRect: CGRect(x: x, y: middle - 1.5 - up, width: 6, height: up), cornerRadius: 3), with: .color(Ink.onBar(Speaker.me)))
                    context.fill(Path(roundedRect: CGRect(x: x, y: middle + 1.5, width: 6, height: down), cornerRadius: 3), with: .color(Ink.onBar(Speaker.remote(1))))
                }
            }
            .clipShape(.rect(cornerRadius: Radius.paper))
        }
    }
}

extension View {
    /// What the window shows while no meeting is open.
    func firstPage() -> some View {
        background { Backdrop() }
            .navigationTitle(tr("Home")).withoutBarTitle()
            .toolbar {
                // Without it macOS puts the button at the left.
                if #available(macOS 26, *) { ToolbarSpacer(.flexible, placement: .primaryAction) } else { ToolbarItem(placement: .primaryAction) { Spacer() } }
                ToolbarItem(placement: .primaryAction) { SettingsLink { Label(tr("Settings…"), systemImage: "gearshape") }.help(tr("Settings…")) }
            }
    }
}
