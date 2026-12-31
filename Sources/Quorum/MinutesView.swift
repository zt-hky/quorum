import QuorumCore
import SwiftUI

/// The minutes as a document that is edited where it stands: lines are added, changed, taken away and moved, tasks are ticked
/// and get an owner and a day, and every line that has a moment plays it.
struct MinutesView: View {
    let player: Player
    @Binding var minutes: Minutes
    /// Who was in the meeting, to choose owners from.
    var people: [String] = []
    /// Off where versions are only read, side by side.
    var editable = true
    /// The line just added, which opens ready to type.
    @State private var fresh: Slot?

    private struct Slot: Equatable { var section: Minutes.Section, index: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            if editable {
                EditableText(text: $minutes.summary, placeholder: tr("Summary")).font(.lead).lineSpacing(6)
            } else {
                Text(minutes.summary).font(.lead).lineSpacing(6)
            }
            if !minutes.decisions.isEmpty { section(tr("Decisions"), "checkmark.seal.fill", Ink.done, .decisions) { points(.decisions, $minutes.decisions) } }
            if !minutes.actions.isEmpty {
                section(tr("To do"), "checklist", Ink.mine, .actions) {
                    ForEach(minutes.actions.indices, id: \.self) { i in
                        TaskRow(player: player, action: $minutes.actions.safe(i, .init(task: "")), people: people, editable: editable, isNew: fresh == Slot(section: .actions, index: i),
                                remove: { remove(i, .actions) }) { menu(.actions, i, minutes.actions[i].t) }
                    }
                }
            }
            if !minutes.questions.isEmpty { section((minutes.kind ?? .general).questions, "questionmark.circle.fill", Ink.theirs, .questions) { points(.questions, $minutes.questions) } }
            ForEach(minutes.topics.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: Space.s) {
                        Image(systemName: "text.bubble.fill").foregroundStyle(Ink.quiet).imageScale(.medium).accessibilityHidden(true)
                        if editable {
                            EditableText(text: Binding(get: { minutes.topics.indices.contains(i) ? minutes.topics[i].title : "" }, set: { rename(i, $0) }), placeholder: tr("Topic"),
                                         isNew: fresh == Slot(section: .topic(i), index: -1))
                        } else {
                            Text(minutes.topics[i].title)
                        }
                        if editable { add(.topic(i)) }
                    }
                    .font(.section).accessibilityAddTraits(.isHeader)
                    points(.topic(i), $minutes.topics.safe(i, .init(title: "", points: [])).points)
                }
            }
            if editable {
                Menu {
                    Button(tr("Decision")) { append(.decisions) }
                    Button(tr("Task")) { append(.actions) }
                    Button(tr("Open question")) { append(.questions) }
                    Button(tr("Topic")) {
                        minutes.topics.append(.init(title: "", points: []))
                        fresh = Slot(section: .topic(minutes.topics.count - 1), index: -1)
                    }
                } label: { Label(tr("Add to the minutes"), systemImage: "plus") }
                    .menuStyle(.button).buttonStyle(.borderless).fixedSize().foregroundStyle(Ink.quiet)
            }
        }
        .font(.reading).lineSpacing(4)
    }

    private func section(_ title: String, _ symbol: String, _ color: Color, _ section: Minutes.Section, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: Space.s) {
                SectionTitle(title, symbol, color)
                if editable { add(section) }
            }
            content()
        }
    }

    /// The small plus after a heading.
    private func add(_ section: Minutes.Section) -> some View {
        Button { append(section) } label: { Image(systemName: "plus").font(.detail.weight(.semibold)).foregroundStyle(Ink.quiet).target() }
            .buttonStyle(.plain).help(tr("Add a line")).accessibilityLabel(tr("Add a line"))
    }

    private func append(_ section: Minutes.Section) {
        withMotion { fresh = Slot(section: section, index: minutes.add(to: section)) }
    }

    private func remove(_ index: Int, _ section: Minutes.Section) {
        fresh = nil
        withMotion { minutes.remove(index, from: section) }
    }

    /// A topic keeps its name unless it is empty altogether, then it goes.
    private func rename(_ topic: Int, _ title: String) {
        fresh = nil
        guard minutes.topics.indices.contains(topic) else { return }
        if !title.isEmpty { minutes.topics[topic].title = title } else if minutes.topics[topic].points.isEmpty { minutes.topics.remove(at: topic) }
    }

    private func points(_ section: Minutes.Section, _ list: Binding<[Minutes.Point]>) -> some View {
        ForEach(list.wrappedValue.indices, id: \.self) { i in
            PointRow(player: player, point: list.safe(i, .init("")), editable: editable, isNew: fresh == Slot(section: section, index: i), remove: { remove(i, section) }) {
                menu(section, i, list.wrappedValue[i].t)
            }
        }
    }

    /// What can be done with a line, for its "…" and its context menu.
    @ViewBuilder private func menu(_ section: Minutes.Section, _ index: Int, _ time: Double?) -> some View {
        if let time { Button(tr("Play from \(clock(time))"), systemImage: "play") { player.play(from: time) } }
        if section != .actions { Button(tr("Make it a task"), systemImage: "checklist") { withMotion { minutes.makeTask(index, from: section) } } }
        Divider()
        Button(tr("Move up"), systemImage: "arrow.up") { withMotion { minutes.move(index, by: -1, in: section) } }.disabled(index == 0)
        Button(tr("Move down"), systemImage: "arrow.down") { withMotion { minutes.move(index, by: 1, in: section) } }.disabled(index >= minutes.count(section) - 1)
        Divider()
        Button(tr("Delete"), systemImage: "trash", role: .destructive) { remove(index, section) }
    }
}

/// One line of a list. The pointer on it lights its moment and shows its menu.
private struct PointRow<Items: View>: View {
    let player: Player
    @Binding var point: Minutes.Point
    let editable: Bool
    let isNew: Bool
    let remove: () -> Void
    @ViewBuilder let items: Items
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Circle().fill(.tertiary).frame(width: 5, height: 5).frame(width: 18).offset(y: -3).accessibilityHidden(true)
            if editable {
                EditableText(text: Binding(get: { point.text }, set: { if $0.isEmpty { remove() } else { point.text = $0 } }), placeholder: tr("New line"), isNew: isNew)
            } else {
                Text(point.text).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let t = point.t { TimeChip(time: t, player: player, lit: hovering) }
        }
        .lineTools(editable, $hovering) { items }
    }
}

private struct TaskRow<Items: View>: View {
    let player: Player
    @Binding var action: Minutes.Action
    let people: [String]
    let editable: Bool
    let isNew: Bool
    let remove: () -> Void
    @ViewBuilder let items: Items
    @State private var hovering = false
    @State private var dating = false
    @State private var naming = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Button { withMotion { action.done.toggle() } } label: {
                Image(systemName: action.done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(action.done ? AnyShapeStyle(Ink.done) : AnyShapeStyle(Ink.quiet))
                    .target()
            }
            .buttonStyle(.plain).disabled(!editable).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 6 }
            .accessibilityLabel(action.done ? tr("Done") : tr("Not done")).accessibilityHint(action.task)
            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if editable {
                        EditableText(text: Binding(get: { action.task }, set: { if $0.isEmpty { remove() } else { action.task = $0 } }), placeholder: tr("New task"), isNew: isNew)
                    } else {
                        Text(action.task).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .strikethrough(action.done).foregroundStyle(action.done ? AnyShapeStyle(Ink.quiet) : AnyShapeStyle(.primary))
                if editable {
                    HStack(spacing: Space.s) {
                        owner
                        due
                    }
                } else if action.owner != nil || action.due != nil {
                    Text([action.owner, action.due].compactMap(\.self).joined(separator: " · ")).font(.detail).foregroundStyle(Ink.quiet)
                }
            }
            Spacer(minLength: 0)
            if let t = action.t { TimeChip(time: t, player: player, lit: hovering) }
        }
        .lineTools(editable, $hovering) { items }
    }

    /// Who does it: somebody from the meeting, or a name typed in.
    private var owner: some View {
        Menu {
            ForEach(people, id: \.self) { name in
                Toggle(name, isOn: Binding(get: { action.owner == name }, set: { action.owner = $0 ? name : nil }))
            }
            Divider()
            Button(tr("Somebody else…")) { naming = true }
            if action.owner != nil { Button(tr("Nobody")) { action.owner = nil } }
        } label: {
            Label(action.owner ?? tr("Owner"), systemImage: "person").labelIconToTitleSpacing(4).chip()
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .foregroundStyle(Ink.quiet).opacity(action.owner != nil || hovering || naming ? 1 : 0)
        .accessibilityLabel(action.owner.map { tr("Owner: \($0)") } ?? tr("Choose an owner"))
        .popover(isPresented: $naming, arrowEdge: .bottom) {
            TextField(tr("Name"), text: Binding(get: { action.owner ?? "" }, set: { action.owner = $0.isEmpty ? nil : $0 }))
                .textFieldStyle(.roundedBorder).onSubmit { naming = false }.frame(width: 200).padding(Space.m)
        }
    }

    /// By when: a day from the calendar, or words such as "before the freeze".
    private var due: some View {
        Button { dating = true } label: {
            Label(action.due ?? tr("Date"), systemImage: "calendar").labelIconToTitleSpacing(4).chip()
        }
        .buttonStyle(.plain).foregroundStyle(Ink.quiet).opacity(action.due != nil || hovering || dating ? 1 : 0)
        .accessibilityLabel(action.due.map { tr("Due: \($0)") } ?? tr("Choose a date"))
        .popover(isPresented: $dating, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: Space.m) {
                DatePicker(tr("Date"), selection: Binding(get: { action.day ?? .now }, set: { action.day = $0 }), displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden()
                TextField(tr("Or in words"), text: Binding(get: { action.due ?? "" }, set: { text in
                    // Words of the user's own say no day a reminder could use.
                    action.due = text.isEmpty ? nil : text
                    action.dueDate = nil
                })).textFieldStyle(.roundedBorder).onSubmit { dating = false }
                HStack {
                    Button(tr("No date")) {
                        action.day = nil
                        dating = false
                    }
                    Spacer()
                    Button(tr("Done")) { dating = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(Space.l).frame(width: 260)
        }
    }
}

private extension View {
    /// The "…" of a line, in the margin beside it so that the times keep their edge, and the same things on a right click.
    /// The pointer counts as on the line while it is on the way to the "…".
    func lineTools(_ editable: Bool, _ hovering: Binding<Bool>, @ViewBuilder items: () -> some View) -> some View {
        let menu = items()
        return overlay(alignment: .topTrailing) { if editable { MoreMenu(shown: hovering.wrappedValue) { menu }.offset(x: 30) } }
            .padding(.trailing, 32).contentShape(.rect).onHover { hovering.wrappedValue = $0 }.padding(.trailing, -32)
            .contextMenu { if editable { menu } }
    }
}
