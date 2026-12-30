import SwiftUI
import TimeboxCore

struct HabitEditor: View {
    let planner: PlannerStore
    let id: Int?

    @State private var draft: RecurringDraft
    @State private var link: RecurringLink?
    @State private var original: HabitDefinition?
    @State private var field: Field?
    @State private var problem: String?
    @State private var creatingID = UUID()
    @State private var busy = false
    @State private var archiving = false
    @State private var discarding = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var sizeClass
    @FocusState private var naming: Bool

    private enum Field: String, Identifiable {
        case cadence, date, link
        var id: Self { self }
    }

    init(planner: PlannerStore, id: Int? = nil) {
        self.planner = planner
        self.id = id
        _draft = State(initialValue: RecurringDraft(axis: DayAxis(clock: planner.clock)))
    }

    private var axis: DayAxis { DayAxis(clock: planner.clock) }
    private var path: String { "habits/definitions" + (id.map { "/\($0)" } ?? "") }
    private var ready: Bool { id == nil || original != nil }
    private var valid: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ((try? draft.validateRule()) != nil)
    }
    private var dirty: Bool {
        if let original { return original.rule != draft || original.task != link }
        return draft != RecurringDraft(axis: axis) || link != nil
    }
    private var compact: Bool { id == nil && !typeSize.isAccessibilitySize && sizeClass != .compact }

    var body: some View {
        let today = axis.day(axis.clock.now)
        let start = draft.start
        RoutineSheet(title: id == nil ? "New habit" : "Edit habit", action: id == nil ? "Create habit" : "Save",
                     enabled: ready && valid && dirty && !busy, busy: busy, saveIdentifier: "habits.save",
                     cancel: { if dirty { discarding = true } else { dismiss() } },
                     save: { Task { await write(archive: false) } }) {
            if let problem {
                Text(problem).foregroundStyle(Color.nowLine)
                if !ready { Button("Retry") { Task { await load() } } }
            }
            if ready {
                Text("I want to").foregroundStyle(Color.muted)
                TextField("Read before bed", text: $draft.title)
                    .font(.heading(27, weight: .ultraLight)).tracking(-1.2)
                    .textFieldStyle(.plain).focused($naming).submitLabel(.done)
                    .accessibilityLabel("Habit name").accessibilityIdentifier("habits.title")
                    .frame(minHeight: 56).overlay(alignment: .bottom) { Color.grid.frame(height: 1) }
                Button { open(.cadence) } label: { GoalSentenceValue { Text(draft.habitSentence) } }
                    .buttonStyle(.plain).accessibilityHint("Change how often").accessibilityIdentifier("habits.repeat")
                Text("starting").foregroundStyle(Color.muted)
                Button { open(.date) } label: {
                    GoalSentenceValue {
                        Text(start == today ? "Today" : axis.routineDate(start) + " " + String(axis.calendar.component(.year, from: start)))
                    }
                }.buttonStyle(.plain).accessibilityHint("Change start date").accessibilityIdentifier("habits.start")
                HStack {
                    Button { open(.link) } label: {
                        Label(link?.title ?? "Link a task", systemImage: link == nil ? "plus" : "link")
                            .multilineTextAlignment(.leading).frame(minHeight: 44)
                    }.accessibilityLabel(link == nil ? "Link a task" : "Linked task")
                        .accessibilityValue(link?.title ?? "")
                    Spacer(minLength: 8)
                    if link != nil {
                        Button { link = nil } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("Unlink task")
                    }
                }.buttonStyle(.plain).font(.timeboxBody(14, weight: .medium)).foregroundStyle(Color.muted)
                if id != nil {
                    Button("Archive habit", role: .destructive) { archiving = true }.frame(minHeight: 44)
                }
            }
        }
        .frame(maxHeight: compact ? 480 : nil)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.field.ignoresSafeArea())
        .presentationDetents(compact ? [.height(480)] : [.large])
        .interactiveDismissDisabled(busy || dirty)
        .task { if id != nil { await load() } }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discarding, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .confirmationDialog("Archive habit?", isPresented: $archiving, titleVisibility: .visible) {
            Button("Archive habit", role: .destructive) { Task { await write(archive: true) } }
        } message: {
            Text("Your history and linked task are kept.")
        }
        .sheet(item: $field) { choice in
            switch choice {
            case .cadence: RecurringRuleEditor(draft: $draft, creating: true, axis: axis, habitSchedule: true)
            case .date:
                TimeboxWheelDatePicker(kicker: "Start date", initial: CalendarDay(start, clock: axis.clock),
                    today: CalendarDay(today, clock: axis.clock), onCancel: { field = nil },
                    onConfirm: { draft.start = $0.start(in: axis.clock); field = nil })
            case .link:
                HabitLinkPicker(planner: planner, direction: .task, rule: draft, allowsNewHabit: false,
                                selection: link.map(HabitAssignment.existing) ?? .off) { value in
                    if case let .existing(candidate) = value { link = candidate }
                    else { link = nil }
                }
            }
        }
    }

    private func open(_ choice: Field) { naming = false; field = choice }

    private func load() async {
        guard !busy else { return }
        problem = nil
        busy = true
        defer { busy = false }
        do {
            let row = try await planner.request(.get, path)
            guard let habit = HabitDefinition(row, axis: axis) else { throw PlannerFailure.inconsistent }
            original = habit
            draft = habit.rule
            link = habit.task
        } catch { problem = DayIssue.explain(error) }
    }

    private func write(archive: Bool) async {
        guard !busy else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            if archive { try await planner.request(.delete, path) }
            else {
                let command = HabitDefinition.body(rule: draft, link: link, axis: axis, creationID: id == nil ? creatingID : nil)
                if let original {
                    let previous = HabitDefinition.body(rule: original.rule, link: original.task, axis: axis)
                    var patch = JSON.object(command.object.filter { previous[$0.key] != $0.value })
                    if original.rule.rule(axis) != draft.rule(axis) {
                        patch = draft.rule(axis).merging(patch)
                    }
                    if !patch.object.isEmpty { try await planner.request(.patch, path, body: patch) }
                } else {
                    try await planner.request(.post, path, body: command)
                }
            }
            dismiss()
        } catch { problem = DayIssue.explain(error) }
    }
}

extension RecurringDraft {
    var habitSentence: String {
        let text = scheduleDescription.replacingOccurrences(of: " per ", with: " every ")
        return text.prefix(1).lowercased() + text.dropFirst()
    }
}

struct HabitLinkPicker: View {
    enum Direction { case task, habit }

    let planner: PlannerStore
    let direction: Direction
    let rule: RecurringDraft
    let allowsNewHabit: Bool
    let selection: HabitAssignment
    let select: (HabitAssignment) -> Void

    @State private var read = RoutineRead()
    @State private var pending: Candidate?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Candidate: Identifiable {
        let link: RecurringLink
        let rule: RecurringDraft
        var id: Int { link.id }
    }

    private var axis: DayAxis { DayAxis(clock: planner.clock) }
    private var candidates: [Candidate] {
        switch direction {
        case .habit:
            read.value.array.compactMap { row in
                guard let habit = HabitDefinition(row, axis: axis), habit.task == nil else { return nil }
                return Candidate(link: RecurringLink(id: habit.id, title: habit.rule.title), rule: habit.rule)
            }
        case .task:
            read.value.array.compactMap { row in
                guard row.id > 0, row["status"] != "ended", row["habit_id"].isNull,
                      row["track_as_habit"] != true, let title = row["title"].string else { return nil }
                return Candidate(link: RecurringLink(id: row.id, title: title), rule: RecurringDraft(row, axis: axis))
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(direction == .task ? "Link a task" : "Track as habit").font(.heading(27, weight: .ultraLight)).tracking(-1.2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.muted).frame(minHeight: 44)
                }
                if let pending {
                    Text("Different schedules").font(.timeboxBody(16, weight: .medium))
                    comparison("Task", direction == .task ? pending.rule : rule)
                    comparison("Habit", direction == .habit ? pending.rule : rule)
                    Text("Both schedules stay the same. Completing the task counts toward the habit. A habit checkoff completes a task only when one is due.")
                        .foregroundStyle(Color.muted)
                    Button("Link anyway") { choose(.existing(pending.link)) }.buttonStyle(TimeboxPrimaryButton(fullWidth: true))
                    Button(direction == .task ? "Back to tasks" : "Back to habits") { self.pending = nil }
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    if allowsNewHabit {
                        option("Create a new habit", rule.title.isEmpty ? "Use the task name · " + rule.scheduleDescription :
                               rule.title + " · " + rule.scheduleDescription, icon: "plus") { choose(.newHabit) }
                    }
                    if direction == .habit {
                        Text("Link an existing habit").font(.timeboxBody(13, weight: .medium)).foregroundStyle(Color.muted)
                    }
                    RoutineReadStatus(read: read, retry: load)
                    if !read.value.isNull && candidates.isEmpty && !read.loading && read.problem == nil {
                        Text(direction == .task ? "No recurring tasks available to link" : "No habits available to link")
                            .foregroundStyle(Color.muted)
                    }
                    ForEach(candidates) { candidate in
                        option(candidate.link.title, candidate.rule.scheduleDescription, icon: "link") {
                            if candidate.rule.cadenceMatches(rule, axis: axis) { choose(.existing(candidate.link)) }
                            else { pending = candidate }
                        }
                    }
                    if selection != .off {
                        Button("Remove link") { choose(.off) }.foregroundStyle(Color.muted).frame(minHeight: 44)
                    }
                }
            }.font(.timeboxBody(14)).foregroundStyle(Color.ink).padding(20)
        }.background(Color.field.ignoresSafeArea()).presentationDragIndicator(.visible)
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(465), .large])
            .task { await load() }
    }

    private func load() async {
        let path = direction == .task ? "recurring-templates" : "habits/definitions"
        await read.load(planner, path)
    }

    private func choose(_ value: HabitAssignment) {
        select(value)
        dismiss()
    }

    private func comparison(_ label: String, _ rule: RecurringDraft) -> some View {
        HStack {
            Text(label).foregroundStyle(Color.muted)
            Spacer()
            Text(rule.scheduleDescription).multilineTextAlignment(.trailing)
        }.padding(14).background(Color.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func option(_ title: String, _ detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Color.muted).frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.timeboxBody(15, weight: .medium))
                    Text(detail).font(.timeboxBody(12)).foregroundStyle(Color.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.muted).accessibilityHidden(true)
            }.padding(14).background(Color.card, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
}

struct HabitDirectory: View {
    let planner: PlannerStore
    @State private var read = RoutineRead()
    @State private var editing: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let axis = DayAxis(clock: planner.clock)
        let habits = read.value.array.compactMap { HabitDefinition($0, axis: axis) }
        RoutineSheet(title: "Manage habits", action: nil, enabled: true, cancel: { dismiss() }, save: {}) {
            RoutineReadStatus(read: read, retry: load)
            if !read.value.isNull && habits.isEmpty && !read.loading && read.problem == nil {
                Text("No independent habits yet.").foregroundStyle(Color.muted)
            }
            ForEach(habits) { habit in
                Button { editing = habit.id } label: {
                    HStack {
                        Text(habit.rule.title)
                        Spacer()
                        Text(habit.rule.scheduleDescription).foregroundStyle(Color.muted)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        }
        .task { await load() }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
               onDismiss: { Task { await load() } }) {
            if let editing { HabitEditor(planner: planner, id: editing) }
        }
    }

    private func load() async { await read.load(planner, "habits/definitions") }
}
