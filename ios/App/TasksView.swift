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
                    Owners(names: owners, chosen: $owner).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                ForEach(When.allCases, id: \.self) { when in
                    if let items = groups[when] {
                        Section { ForEach(items) { row($0, isLate: when == .late) } } header: { Text(when.title).foregroundStyle(when == .late ? Ink.warning : Ink.quiet) }
                    }
                }
            }
            .overlay {
                if tasks.loaded, tasks.items.isEmpty {
                    ContentUnavailableView(tr("Nothing to do"), systemImage: "checkmark.circle", description: Text(tr("Tasks from the minutes of your meetings gather here.")))
                }
            }
            .navigationTitle(tr("Tasks"))
        }
        // The last task of the person is done.
        .onChange(of: owners) { if let owner, !owners.contains(owner) { self.owner = nil } }
    }

    private var owners: [String] { Set(tasks.items.compactMap(\.action.owner).filter { !$0.isEmpty }).sorted() }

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
                    Text(item.title).font(.footnote).foregroundStyle(Ink.quiet)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint(tr("Open the meeting"))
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

/// Everybody, or the tasks of one person.
private struct Owners: View {
    let names: [String]
    @Binding var chosen: String?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(tr("Everybody"), isOn: chosen == nil) { chosen = nil }
                ForEach(names, id: \.self) { name in chip(name, isOn: chosen == name) { chosen = chosen == name ? nil : name } }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden).scrollClipDisabled().sensoryFeedback(.selection, trigger: chosen)
    }

    private func chip(_ name: String, isOn: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withMotion(act) } label: {
            Text(name).font(.subheadline.weight(.medium)).foregroundStyle(isOn ? .white : .primary).padding(.horizontal, 14).padding(.vertical, 8)
                .background(isOn ? AnyShapeStyle(Ink.fill) : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)), in: .capsule).padding(.vertical, 4).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
