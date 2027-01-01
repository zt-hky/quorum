import QuorumCore
import SwiftUI

/// What is still to be done from the last meetings, the nearest day first.
struct TasksView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(OpenTasks.self) private var tasks
    let open: (String) -> Void
    /// Only the tasks of this person.
    @State private var owner: String?
    /// A task that was just ticked stays for a moment, so that one sees what happened.
    @State private var ticked: Set<String> = []

    private enum When: CaseIterable {
        case late, today, soon, later, open

        init(_ action: Minutes.Action) {
            guard let day = action.day else { self = .open; return }
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: day).day ?? 0
            self = days < 0 ? .late : days == 0 ? .today : days <= 7 ? .soon : .later
        }

        var symbol: String {
            switch self {
            case .late: "flame.fill"
            case .today: "sun.max.fill"
            case .soon: "calendar"
            case .later: "hourglass"
            case .open: "tray"
            }
        }

        var title: String {
            switch self {
            case .late: tr("Overdue")
            case .today: tr("Today")
            case .soon: tr("Next 7 days")
            case .later: tr("Later")
            case .open: tr("No fixed day")
            }
        }
    }

    var body: some View {
        let owners = owners, items = tasks.items.filter { owner == nil || $0.action.owner == owner }, groups = Dictionary(grouping: items) { When($0.action) }
        NavigationStack {
            List {
                if owners.count > 1 {
                    Owners(people: owners.map { ($0, color(of: $0)) }, chosen: $owner).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                ForEach(When.allCases, id: \.self) { when in
                    if let items = groups[when] {
                        Section { ForEach(items) { row($0, isLate: when == .late) } } header: { Label(when.title, systemImage: when.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(when == .late ? Ink.warning : Ink.quiet) }
                    }
                }
            }
            .overlay {
                if tasks.loaded, tasks.items.isEmpty {
                    ContentUnavailableView(tr("Nothing to do"), systemImage: "checkmark.circle", description: Text(tr("Tasks from the minutes of your meetings gather here.")))
                }
            }
            .contentMargins(.top, 4, for: .scrollContent).toolbarTitleDisplayMode(.inlineLarge).navigationTitle(tr("Tasks"))
        }
        // The last task of the person is done.
        .onChange(of: owners) { if let owner, !owners.contains(owner) { self.owner = nil } }
    }

    private var owners: [String] { Set(tasks.items.compactMap(\.action.owner).filter { !$0.isEmpty }).sorted() }

    /// Of the voice in the newest meeting with a task of this person.
    private func color(of owner: String) -> Color { tasks.items.lazy.filter { $0.action.owner == owner }.compactMap { model.meeting($0.meeting)?.color(of: owner) }.first ?? Ink.mine }

    private func row(_ item: OpenTasks.Item, isLate: Bool) -> some View {
        let done = ticked.contains(item.id), color = item.action.owner.flatMap { model.meeting(item.meeting)?.color(of: $0) } ?? Ink.quiet
        return HStack(alignment: .top, spacing: 12) {
            Button { finish(item) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(done ? Ink.fill : Ink.mine.opacity(0.7))
                    .contentTransition(.symbolEffect(.replace)).frame(minWidth: 30).padding(.vertical, 10).contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.vertical, -10).accessibilityLabel(tr("Not done")).accessibilityHint(item.action.task).sensoryFeedback(.success, trigger: done)
            Button { open(item.meeting) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.action.task).strikethrough(done).foregroundStyle(done ? Ink.quiet : .primary)
                    let owner = item.action.owner ?? "", due = item.action.dayText
                    if !owner.isEmpty || !due.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { tags(owner, color, due, isLate) }
                            VStack(alignment: .leading, spacing: 6) { tags(owner, color, due, isLate) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint(tr("Open the meeting")).accessibilityValue(item.title)
        }
        .padding(.vertical, 4).alignmentGuide(.listRowSeparatorLeading) { _ in 42 }
    }

    @ViewBuilder private func tags(_ owner: String, _ color: Color, _ due: String, _ isLate: Bool) -> some View {
        if !owner.isEmpty { Tag(text: owner, symbol: "person.fill", color: color) }
        if !due.isEmpty { Tag(text: due, symbol: "calendar", color: isLate ? Ink.warning : Ink.quiet) }
    }

    private func finish(_ item: OpenTasks.Item) {
        guard ticked.insert(item.id).inserted else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            withMotion {
                do {
                    try tasks.finish(item, in: model.library)
                    model.sync.soon()
                } catch { model.alert = tr("The minutes could not be saved: \(error.localizedDescription)") }
                ticked.remove(item.id)
            }
        }
    }
}

extension Minutes.Action {
    /// "Fri, 8 Jan", or the words of the meeting when they name no day.
    var dayText: String { day?.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated).day().month(.abbreviated)) ?? due ?? "" }
}

/// Everybody, or the tasks of one person: a row of faces, of which the chosen one says its name.
private struct Owners: View {
    let people: [(name: String, color: Color)]
    @Binding var chosen: String?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                face(tr("Everybody"), isOn: chosen == nil, Ink.mine) { chosen = nil } label: { Image(systemName: "person.2.fill").font(.footnote.weight(.semibold)).frame(width: 30, height: 30) }
                ForEach(people, id: \.name) { one in
                    face(one.name, isOn: chosen == one.name, one.color) { chosen = chosen == one.name ? nil : one.name } label: { Avatar(name: one.name, color: one.color) }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden).scrollClipDisabled().dynamicTypeSize(...DynamicTypeSize.xxLarge).sensoryFeedback(.selection, trigger: chosen)
    }

    private func face(_ name: String, isOn: Bool, _ color: Color, _ act: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button { withMotion(act) } label: {
            HStack(spacing: 8) {
                label()
                if isOn { Text(name).font(.subheadline.weight(.semibold)).padding(.trailing, 8) }
            }
            .foregroundStyle(color).padding(7).background(isOn ? color.opacity(0.16) : Color(uiColor: .secondarySystemGroupedBackground), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
