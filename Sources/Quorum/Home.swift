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
        run.minutes.finish(item.index)
        try library.save(run, in: item.meeting)
        items.removeAll { $0.id == item.id }
    }
}

/// The first page: what is still open and the last meetings, after a slim row for whatever needs doing now.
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
                Notices(model: model)
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.xxl)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxl))
                layout {
                    open
                    recent
                }
            }
            .frame(maxWidth: 880, alignment: .leading)
            .onGeometryChange(for: Bool.self) { $0.size.width >= 640 } action: { isWide = $0 }
            .frame(maxWidth: .infinity)
            // The margins of the page of a meeting, so that the titles of both stand in one place.
            .padding(.horizontal, Space.xxl).padding(.top, Space.xl).padding(.bottom, Space.xxl)
        }
        .fadingTop()
        .firstPage()
        .task(id: Changes(meetings: model.meetings.map { "\($0.id) \($0.minutesID ?? "")" }, busy: model.jobs.count)) { await tasks.load(model.meetings, from: model.library) }
    }

    private struct Changes: Equatable { var meetings: [String], busy: Int }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(Self.hello(Calendar.current.component(.hour, from: .now))).font(.pageTitle).accessibilityAddTraits(.isHeader)
            Text(week).font(.detail).foregroundStyle(Ink.quiet)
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
        let time = length(inWords: last.reduce(0) { $0 + $1.duration })
        return today + ", " + (last.count == 1 ? tr("1 meeting in seven days, \(time)") : tr("\(last.count) meetings in seven days, \(time)"))
    }

    // MARK: Tasks

    private var open: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text(tr("Still open")).font(.section).accessibilityAddTraits(.isHeader)
                Spacer()
                if !tasks.items.isEmpty { Text("\(tasks.items.count)").font(.detail.monospacedDigit()).foregroundStyle(Ink.quiet) }
            }
            if tasks.items.isEmpty {
                Text(nothingOpen).font(.reading).foregroundStyle(Ink.quiet).padding(.vertical, Space.xs)
            } else {
                VStack(spacing: 0) {
                    let shown = showsAll ? tasks.items[...] : tasks.items.prefix(Self.few)
                    ForEach(shown) { item in
                        row(item)
                        if item.id != shown.last?.id { Divider().padding(.leading, 28) }
                    }
                }
                if tasks.items.count > Self.few {
                    Button(showsAll ? tr("Show fewer") : tr("Show all \(tasks.items.count)")) { withMotion { showsAll.toggle() } }.buttonStyle(TextButton())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var nothingOpen: String {
        guard tasks.loaded else { return " " }
        return tasks.summaries.isEmpty ? tr("Tasks from your minutes appear here.") : tr("Nothing to do from your last meetings.")
    }

    private func row(_ item: OpenTasks.Item) -> some View {
        let done = ticked.contains(item.id)
        return HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Button { finish(item) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.lead).foregroundStyle(done ? AnyShapeStyle(Ink.fill) : AnyShapeStyle(Ink.mine.opacity(0.7))).target()
            }
            // The circle itself stands at the edge of the page, not the space to hit it.
            .padding(.leading, -4)
            .buttonStyle(.plain).accessibilityLabel(tr("Not done")).accessibilityHint(item.action.task)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.action.task).font(.reading).strikethrough(done).foregroundStyle(done ? AnyShapeStyle(Ink.quiet) : AnyShapeStyle(.primary)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Button { model.selection = item.meeting } label: {
                    facts(item).font(.detail).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                .buttonStyle(.plain).help(tr("Open the meeting"))
            }
            Spacer(minLength: 0)
        }
        // The first line stands as high as that of the meetings beside it: the circle is taller than the words.
        .padding(.top, Space.xs).padding(.bottom, Space.s)
    }

    /// Who, by when and from which meeting; the name in the colour they speak in there.
    private func facts(_ item: OpenTasks.Item) -> Text {
        let rest = [item.action.due, item.title].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        guard let owner = item.action.owner, !owner.isEmpty else { return Text(rest) }
        let meeting = model.meeting(item.meeting)
        let speaker = ([Speaker.me] + (meeting?.speakerNames.keys.sorted() ?? [])).first { meeting?.name(of: $0) == owner }
        return Text(owner).foregroundStyle(speaker.map(Ink.of) ?? Ink.quiet) + Text(rest.isEmpty ? "" : " · " + rest)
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

    @ViewBuilder private var recent: some View {
        let meetings = model.meetings.filter { $0.id != model.recordingID }.prefix(5)
        if !meetings.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(tr("Last meetings")).font(.section).accessibilityAddTraits(.isHeader)
                VStack(spacing: Space.xs) {
                    ForEach(meetings) { RecentRow(model: model, meeting: $0, summary: tasks.summaries[$0.id]) }
                }
                .padding(.horizontal, -Space.s)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(meeting.title).font(.strong).lineLimit(1)
                    Text("\(meeting.startedAt.formatted(Date.FormatStyle(locale: L10n.locale).day().month(.abbreviated))), \(meeting.startedAt.time), \(length(inWords: meeting.duration))")
                        .font(.small).foregroundStyle(Ink.quiet).monospacedDigit().lineLimit(1)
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

/// What needs doing now, a row each: a recording that runs, a call that could be recorded, a set-up that is not finished.
/// A view of its own, so that the panel and the download change no more of the page than these rows.
private struct Notices: View {
    let model: AppModel

    var body: some View {
        let call = model.panel.state.callToRecord
        let setup = model.setup
        let missing = setup.parts.filter { $0.state != .ready }
        if model.isRecording || call != nil || !missing.isEmpty {
            VStack(spacing: Space.s) {
                if model.isRecording {
                    Notice(action: tr("Follow live")) { model.selection = model.recordingID } words: {
                        RecordDot(size: 8).accessibilityHidden(true)
                        Text(tr("Recording"))
                        LiveClock(live: model.live)
                        Text(model.meeting(model.recordingID)?.title ?? "").foregroundStyle(Ink.quiet).lineLimit(1)
                    }
                } else if let call {
                    Notice(action: tr("Record")) { model.startRecording() } words: {
                        Image(systemName: "video").foregroundStyle(Ink.quiet).accessibilityHidden(true)
                        Text(call.title ?? tr("You are in a call")).lineLimit(1)
                        Text(call.service).foregroundStyle(Ink.quiet).lineLimit(1).layoutPriority(1)
                    }
                    .help(tr("Shortcut from anywhere: \(model.settings.shortcut.label)"))
                }
                if !missing.isEmpty {
                    Notice(action: tr("Finish setting up…")) { model.showsSetup = true } words: {
                        if setup.isRunning {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                            Text(setup.secondsLeft.map { tr("Downloading the models, about \(length(inWords: max($0, 60))) left") } ?? tr("Downloading the models"))
                        } else {
                            Image(systemName: "arrow.down.circle").foregroundStyle(Ink.warning).accessibilityHidden(true)
                            Text(tr("Still to download: \(missing.map(\.title).joined(separator: " · "))")).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

/// A slim row with one button.
private struct Notice<Words: View>: View {
    let action: String
    let run: () -> Void
    @ViewBuilder var words: Words

    var body: some View {
        HStack(spacing: Space.m) {
            HStack(spacing: Space.s) { words }
                .font(.detail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: run).buttonStyle(PillButton())
        }
        .padding(.leading, Space.m).padding(.trailing, Space.s).padding(.vertical, Space.s)
        .background(Ink.hover, in: .rect(cornerRadius: Radius.chip))
    }
}

extension View {
    /// What the window shows while no meeting is open.
    func firstPage() -> some View {
        whitePage().navigationTitle(tr("Home")).withoutBarTitle()
    }
}
