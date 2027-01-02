import SwiftUI
import TimeboxCore

enum TaskProperty: String, CaseIterable {
    case project = "Project", planned = "Planned date", duration = "Duration", urgency = "Urgency"
    case importance = "Importance", type = "Task type", subtasks = "Subtasks", recurring = "Recurring"
    case spent = "Time spent", deadline = "Deadline", blocked = "Blocked"

    static let defaults: Set<TaskProperty> = [.project, .planned, .duration, .blocked, .recurring]
}

enum TaskGrouping: String, CaseIterable {
    case none = "None", project = "Project", type = "Task type", planned = "Planned date"

    func precedes(_ lhs: String, _ rhs: String) -> Bool {
        if self == .project, lhs != rhs {
            if lhs == "General" { return true }
            if rhs == "General" { return false }
        }
        return lhs < rhs
    }

    func label(_ row: JSON, clock: ReportingClock) -> String {
        switch self {
        case .none: ""
        case .project: row["project"]["name"].string ?? "General"
        case .type: row["task_type"]["name"].string ?? "No task type"
        case .planned: TaskDetail.orderedDates(row, clock: clock).first.map { InsightDates(clock).key($0) } ?? "Unplanned"
        }
    }
}

enum BattleViewTab: String {
    case projects = "Projects", filters = "Filters", display = "Display"
}

private struct ProjectButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.timeboxBody(13.5, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
            .background(configuration.isPressed ? Color.selected : .clear)
    }
}

struct BattleOptionGroup<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.timeboxBody(10.5, weight: .semibold)).tracking(1)
                .foregroundStyle(Color.muted).accessibilityLabel(title).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .buttonStyle(ProjectButtonStyle())
                .background(Color.card, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

struct BattleViewOptions<Projects: View>: View {
    let tab: BattleViewTab
    let laneTasks: [JSON]
    let types: [JSON]
    let counts: [String: Int]
    @Binding var filter: TaskFilter
    @Binding var sort: BattleSort
    @Binding var properties: Set<TaskProperty>
    @Binding var grouping: TaskGrouping
    @Binding var lines: Int
    private var resultCount: Int { laneTasks.filter { filter.includes($0) }.count }
    private var total: Int { laneTasks.count }
    @ViewBuilder let projects: () -> Projects

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullHeight = false
    @State private var previousHeight: CGFloat?
    @State private var search = ""
    @State private var expanded: String?

    private var sheetHeight: CGFloat {
        if tab == .projects { return 596 }
        if tab == .display { return 438 }
        if expanded == nil { return 342 }
        return expanded == "Task type" ? 666 : 402
    }

    private var sheetSelection: Binding<PresentationDetent> {
        Binding(get: { typeSize.isAccessibilitySize || fullHeight ? .large : .height(sheetHeight) },
                set: { fullHeight = $0 == .large })
    }

    private var detents: Set<PresentationDetent> {
        if typeSize.isAccessibilitySize { return [.large] }
        return [.large, .height(sheetHeight), .height(previousHeight ?? sheetHeight)]
    }

    private func resize(_ update: () -> Void) {
        guard !reduceMotion else { update(); return }
        let start = sheetHeight
        // The system can only animate between two stops while both are available.
        previousHeight = start
        withAnimation(.easeInOut(duration: 0.24), completionCriteria: .removed) {
            update()
        } completion: {
            if previousHeight == start { previousHeight = nil }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(tab.rawValue).font(.timeboxBody(19, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .frame(minHeight: 44).accessibilityIdentifier("battle.options.done")
            }
            .padding(.top, 24).padding(.bottom, 12)
            ScrollView {
                if tab == .projects {
                    projects()
                } else {
                    VStack(spacing: 0) {
                        if tab == .filters { filters } else { display }
                    }
                    .background(Color.card, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .id(tab)
            .transition(.opacity)
            if tab == .filters {
                HStack {
                    Text("\(resultCount) of \(total) \(total == 1 ? "task" : "tasks")")
                        .font(.timeboxBody(12)).foregroundStyle(Color.muted)
                    Spacer()
                    Button("Clear filters") { filter = TaskFilter() }
                        .disabled(filter.empty).foregroundStyle(filter.empty ? Color.muted : Color.ink)
                }
                .font(.timeboxBody(14, weight: .medium))
                .buttonStyle(.plain)
                .padding(.horizontal, 4).frame(minHeight: 48)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .foregroundStyle(Color.ink)
        .presentationBackground(tab == .projects ? (scheme == .dark ? Color.paper : Color.field) : Color.raised)
        .presentationDetents(detents, selection: sheetSelection)
        .presentationDragIndicator(.visible)
        .tint(Color.planned)
    }

    private var display: some View {
        VStack(spacing: 0) {
            Menu {
                Picker("Group by", selection: $grouping) {
                    ForEach(TaskGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: { option("Group by", "folder", grouping.rawValue) }
            divider
            Menu {
                Picker("Order by", selection: $sort) {
                    ForEach(BattleSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: { option("Order by", "arrow.up.arrow.down", sort.rawValue) }
            divider
            Menu {
                Picker("Title lines", selection: $lines) {
                    ForEach(1...3, id: \.self) { Text(String($0)).tag($0) }
                }
            } label: { option("Title lines", "textformat", String(lines)) }
            HStack {
                Text("Row properties").foregroundStyle(Color.muted)
                Spacer()
                Button("Reset") { properties = TaskProperty.defaults }.foregroundStyle(Color.planned)
            }
            .font(.timeboxBody(13)).padding(.horizontal, 14).frame(minHeight: 48)
            TaskMetadataFlow(gap: 6) {
                ForEach(TaskProperty.allCases, id: \.self) { property in
                    let selected = properties.contains(property)
                    Button {
                        if selected { properties.remove(property) } else { properties.insert(property) }
                    } label: {
                        Text(property.rawValue).font(.timeboxBody(13, weight: .medium))
                            .foregroundStyle(selected ? Color.planned : Color.ink)
                            .padding(.horizontal, 10).frame(minHeight: 40)
                            .background(selected ? Color.planned.opacity(0.14) : .clear, in: Capsule())
                            .overlay(Capsule().stroke(selected ? Color.planned : Color.hairline))
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, 12).padding(.bottom, 12)
        }
        .buttonStyle(.plain)
    }

    private var divider: some View { Color.hairline.frame(height: 1).padding(.leading, 44) }

    private func option(_ label: String, _ icon: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(Color.muted)
            Text(label).font(.timeboxBody(13.5, weight: .medium))
            Spacer(minLength: 0)
            Text(value).font(.timeboxBody(12)).foregroundStyle(Color.muted).lineLimit(2)
            Image(systemName: expanded == label ? "chevron.up" : "chevron.down")
                .font(.system(size: 11)).foregroundStyle(Color.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value)
    }

    @ViewBuilder private var filters: some View {
        filterRow("Urgency", "bolt", summary(filter.urgency, capitalize: true)) { choices($filter.urgency) }
        divider
        filterRow("Importance", "flag", summary(filter.importance, capitalize: true)) { choices($filter.importance) }
        divider
        filterRow("Task type", "tag", summary(filter.paths)) { typeFilter }
        divider
        filterRow("Blocked", "nosign", filter.blocked.rawValue) {
            choices([BlockedFilter.blocked, .unblocked], label: \.rawValue, selected: { filter.blocked == $0 }) {
                filter.blocked = filter.blocked == $0 ? .any : $0
            }
        }
    }

    private func summary(_ values: Set<String>, capitalize: Bool = false) -> String {
        guard let single = values.first else { return "Any" }
        if values.count > 1 { return "\(values.count) selected" }
        return capitalize ? single.capitalized : single
    }

    private func filterRow<Content: View>(_ label: String, _ icon: String, _ summary: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        return VStack(spacing: 0) {
            Button {
                resize { expanded = expanded == label ? nil : label }
            } label: { option(label, icon, summary) }
            .buttonStyle(.plain)
            if expanded == label { content().padding(.horizontal, 12).padding(.bottom, 12) }
        }
    }

    private var typeFilter: some View {
        let paths = TaskTypeRules.choices(types, allowUnset: true).compactMap { $0["name"].string }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = paths.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        let shape = RoundedRectangle(cornerRadius: 12)
        return VStack(alignment: .leading, spacing: 8) {
            if !filter.paths.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(filter.paths.sorted(), id: \.self) { path in
                            Button { filter.togglePath(path) } label: {
                                HStack {
                                    Text(path)
                                    Image(systemName: "xmark").accessibilityHidden(true)
                                }
                                .font(.timeboxBody(12.5)).padding(.horizontal, 12)
                                .frame(minHeight: 34).background(Color.selected, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.outlineVariant))
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Remove \(path)")
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField("Search types", text: $search, prompt: Text("Search types").foregroundColor(.muted))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("battle.filterType")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear search")
                }
            }
            .font(.timeboxBody(13.5)).foregroundStyle(Color.muted)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(Color.paper, in: shape).overlay(shape.strokeBorder(Color.hairline))
            Group {
                if results.isEmpty {
                    Text(paths.isEmpty ? "No task types yet." : "No type matches that path.")
                        .font(.timeboxBody(12.5)).foregroundStyle(Color.muted)
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results, id: \.self) { path in typeResult(path) }
                        }
                    }
                    .frame(height: min(220, CGFloat(results.count) * 48))
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .background(Color.paper, in: shape).clipShape(shape).overlay(shape.strokeBorder(Color.hairline))
        }
    }

    private func typeResult(_ path: String) -> some View {
        let covered = filter.covers(path)
        let checked = filter.paths.contains(path)
        return Button { filter.togglePath(path) } label: {
            HStack {
                Text(path).font(.timeboxBody(13.5)).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text("\(counts[path, default: 0])").font(.timeboxBody(11)).foregroundStyle(Color.muted)
                Image(systemName: covered || checked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(checked ? Color.planned : Color.outline)
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(checked ? Color.planTint : .clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(covered)
        .accessibilityValue(covered ? "Included by parent" : (checked ? "Selected" : ""))
    }

    private func choices(_ selection: Binding<Set<String>>) -> some View {
        choices(["low", "medium", "high"], label: \.capitalized, selected: selection.wrappedValue.contains) { option in
            if !selection.wrappedValue.insert(option).inserted { selection.wrappedValue.remove(option) }
        }
    }

    private func choices<Value: Hashable>(_ options: [Value], label: KeyPath<Value, String>,
                                          selected: @escaping (Value) -> Bool, choose: @escaping (Value) -> Void) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            ForEach(options, id: \.self) { option in
                let isSelected = selected(option)
                Button { choose(option) } label: {
                    Text(option[keyPath: label]).font(.timeboxBody(13, weight: .medium))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(isSelected ? Color.onSelected : Color.ink)
                        .background(isSelected ? Color.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isSelected ? Color.outlineVariant : .hairline))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("battle.filterChoice.\(option[keyPath: label])")
            }
        }
    }
}

extension PlannerStore {
    func projectTaskCount(_ project: Int) async throws -> Int {
        try await flush()
        let id = resolved(project)
        guard id > 0 else { throw PlannerFailure.waiting }
        var count = 0
        for state in ["active", "archived", "trash"] {
            let collection = try await request(.get, "tasks", query: [.init(name: "state", value: state)])
            guard case let .array(tasks) = collection["items"] else { throw PlannerFailure.inconsistent }
            count += tasks.filter { $0["project_id"].int == id }.count
        }
        return count
    }
}

struct ProjectsView: View {
    let planner: PlannerStore
    let selectedID: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive
    @State private var name = ""
    @State private var changing: JSON?
    @State private var editing = false
    @State private var deleting: JSON?
    @State private var message: String?
    @State private var counting = false
    @State private var affected = 0

    var body: some View {
        VStack(spacing: 0) {
            TimeboxTopBar("Projects") {
                if planner.projects.count > 1 { EditButton().frame(minWidth: 44, minHeight: 44) }
                Button("Close") { dismiss() }.frame(minWidth: 44, minHeight: 44)
            }
            List {
                if let message { Text(message).foregroundStyle(Color.nowLine) }
                if counting { ProgressView("Checking Tasks in this Project…") }
                ForEach(planner.projects, id: \.id) { project in
                    projectRow(project)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Delete", role: .destructive) { prepareDeletion(project) }
                        }
                        .contextMenu {
                            Button("Delete Project", systemImage: "trash", role: .destructive) { prepareDeletion(project) }
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 12))
                        .listRowBackground(Color.clear)
                }
                .onMove { from, to in
                    let ids = planner.projects.map { $0["id"] }
                    var next = ids
                    next.move(fromOffsets: from, toOffset: to)
                    submit(["kind": "project_order", "expected": ["ids": .array(ids)], "values": ["ids": .array(next)]])
                }
                Button("New Project", systemImage: "plus") { changing = nil; name = ""; editing = true }
                    .frame(minHeight: 44).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .font(.timeboxBody(13.5))
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .environment(\.editMode, $editMode)
        .background(Color.paper)
        .disabled(counting)
        .navigationTitle("Projects")
        .toolbar(.hidden, for: .navigationBar)
        .presentationDragIndicator(.visible)
        .alert(changing == nil ? "New Project" : "Rename Project", isPresented: $editing) {
            TextField("Name", text: $name)
            Button("Save") {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, clean.count <= 200 else { message = "Use 1–200 characters."; return }
                let values: JSON = ["name": .string(clean)]
                if let changing {
                    submit(["kind": "project_edit", "target": changing["id"], "values": values, "expected": changing.fields(["name"])])
                } else { submit(["kind": "project_create", "values": values]) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this Project and all its Tasks?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { row in
            Button("Delete Project and Tasks", role: .destructive) {
                Task {
                    do {
                        try await planner.flush()
                        let id = planner.resolved(row.id)
                        try await planner.request(.delete, "projects/\(id)", confirming: .deleteProject(id))
                    } catch { message = (error as? HTTPFailure)?.detail ?? error.localizedDescription }
                }
            }
        } message: { row in
            Text("Deleting “\(row["name"].string ?? "Project")” permanently removes \(affected) \(affected == 1 ? "Task" : "Tasks"), including any in Archive and Trash.")
        }
    }
    private func projectRow(_ project: JSON) -> some View {
        let label = project["name"].string ?? ""
        func edit() {
            changing = project
            name = label
            editing = true
        }
        return HStack(spacing: 8) {
            Button(action: edit) {
                HStack(spacing: 8) {
                    if selectedID == project.id {
                        Circle().fill(Color.projectInk).frame(width: 10, height: 10)
                    } else {
                        Image(systemName: "folder").font(.system(size: 16)).foregroundStyle(Color.muted)
                    }
                    Text(label).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selectedID == project.id ? .isSelected : [])
            Menu {
                Button("Edit", systemImage: "pencil", action: edit)
                Button("Delete", systemImage: "trash", role: .destructive) { prepareDeletion(project) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.muted)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More actions for \(label)")
        }
    }
    private func prepareDeletion(_ project: JSON) {
        guard !counting else { return }
        counting = true
        message = nil
        Task {
            defer { counting = false }
            do {
                affected = try await planner.projectTaskCount(project.id)
                deleting = project
            } catch { message = (error as? HTTPFailure)?.detail ?? error.localizedDescription }
        }
    }
    private func submit(_ action: JSON) {
        do { try planner.submit(action); message = nil } catch { message = error.localizedDescription }
    }
}

struct TaskCollection: View {
    let planner: PlannerStore
    let state: String
    let project: Int?
    let filter: TaskFilter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var rows = [JSON]()
    @State private var serverOffset: TimeInterval?
    @State private var message: String?
    @State private var deleting: JSON?
    @State private var loading = true
    @State private var search = ""

    private var visible: [JSON] {
        let id = project.map(planner.resolved)
        return rows.filter { task in
            (id == nil || (task["project_id"].int ?? 0) == id) && filter.includes(task, search: search)
        }
    }

    static func details(_ task: JSON, serverNow: Date?) -> String {
        var parts = [task["project"]["name"].string ?? "No Project"]
        if let parent = task["parent_title"].string { parts.append(parent) }
        if let serverNow, let deleted = TrackingTime.parse(task["deleted_at"]) {
            let elapsed = max(0, Int(serverNow.timeIntervalSince(deleted) / 86_400))
            let remaining = max(0, 30 - elapsed)
            parts.append("\(remaining) \(remaining == 1 ? "day" : "days") remaining")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let tasks = visible
        ScrollView {
            LazyVStack(spacing: 10) {
                if let message { Text(message).foregroundStyle(Color.nowLine) }
                if loading { ProgressView() }
                else if tasks.isEmpty && message == nil { emptyCollection }
                ForEach(tasks, id: \.id) { row in
                    collectionRow(row).padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 16)
        }
        .background(Color.paper)
        .navigationTitle(state == "trash" ? "Trash" : "Archive")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .toolbar { Button("Done") { dismiss() } }
        .presentationDragIndicator(.visible)
        .task { await load() }.refreshable { await load() }
        .confirmationDialog("Permanently delete this Task?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { row in
            Button("Delete permanently", role: .destructive) { change(row, permanently: true) }
        } message: { row in
            Text("\(row["title"].string ?? "Task") · \(Self.details(row, serverNow: nil)). This can’t be undone.")
        }
    }
    @ViewBuilder private var emptyCollection: some View {
        if !search.isEmpty || !filter.empty || project != nil {
            TimeboxEmptyState(icon: "magnifyingglass", title: "No matching Tasks",
                              detail: search.isEmpty ? "Try changing your board filters." : "Try a different title or description.") {
                if !search.isEmpty { Button("Clear search") { search = "" }.frame(minHeight: 44) }
            }
        } else if state == "trash" {
            TimeboxEmptyState(icon: "trash", title: "Trash is empty",
                              detail: "Tasks you delete stay here for 30 days, so you have time to restore them.") {}
        } else {
            TimeboxEmptyState(icon: "archivebox", title: "No archived tasks",
                              detail: "Completed tasks you archive appear here. You can restore them to the board any time.") {}
        }
    }

    private func collectionRow(_ row: JSON) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
            AnyLayout(HStackLayout(spacing: 16))
        return VStack(alignment: .leading, spacing: 4) {
            Text(row["title"].string ?? "").font(.timeboxBody(13.5, weight: .medium)).foregroundStyle(Color.ink)
            Group {
                if let serverOffset, state == "trash" {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(Self.details(row, serverNow: context.date.addingTimeInterval(serverOffset)))
                    }
                } else { Text(Self.details(row, serverNow: nil)) }
            }
            .font(.timeboxBody(12)).foregroundStyle(Color.muted)
            layout {
                Button("Restore") { change(row, permanently: false) }.frame(minHeight: 44)
                if state == "trash" {
                    Button("Delete permanently", role: .destructive) { deleting = row }
                        .frame(minHeight: 44).foregroundStyle(Color.nowLine)
                }
            }.font(.timeboxBody(13.5, weight: .medium))
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 14))
    }
    private func load() async {
        defer { loading = false }
        do {
            try await planner.flush()
            let result = try await planner.request(.get, "tasks", query: [.init(name: "state", value: state)])
            rows = result["items"].array
            serverOffset = TrackingTime.parse(result["server_now_iso"])?.timeIntervalSinceNow
            message = nil
        } catch { message = (error as? HTTPFailure)?.detail ?? error.localizedDescription }
    }
    private func change(_ row: JSON, permanently: Bool) {
        Task {
            do {
                let operation = permanently ? "permanent" : (state == "trash" ? "restore" : "unarchive")
                try await planner.request(permanently ? .delete : .post, "tasks/\(row.id)/\(operation)")
                await load()
            } catch { message = (error as? HTTPFailure)?.detail ?? error.localizedDescription }
        }
    }
}
