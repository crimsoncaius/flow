import SwiftUI
import TimeboxCore

extension TrackingPlan {
    var replacesLaterPlans: Bool {
        affected.contains { row in
            guard let beginning = TrackingTime.parse(row["start_at"]) else { return false }
            return beginning > start
        }
    }

    /// The clock can advance while the confirmation is open. If a new block
    /// enters the interval or a trim becomes a removal, ask for review again.
    func hasSameEffects(as latest: TrackingPlan) -> Bool {
        revision == latest.revision && currentID == latest.currentID &&
            selected == latest.selected && minutes == latest.minutes &&
            matching == latest.matching && affected == latest.affected &&
            replacesLaterPlans == latest.replacesLaterPlans && affected.allSatisfy { row in
                Self.effect(row, start: start, end: end) == Self.effect(row, start: latest.start, end: latest.end)
            }
    }

    func replacementSummary(in zone: TimeZone) -> String {
        let axis = DayAxis(clock: ReportingClock(timeZone: zone))
        return affected.compactMap { plan in
            guard let range = TrackingTime.interval(plan), let overlap = range.intersection(with: DateInterval(start: start, end: end))
            else { return nil }
            return "\(TrackingLabel.title(plan)) · \(axis.spokenRange(overlap, on: start))"
        }.joined(separator: "\n")
    }
}

struct TrackingEditor: View {
    let store: TrackingStore
    let planner: PlannerStore
    private let target: JSON?
    private let sourcePlan: JSON?
    private let plannedStart: DateInterval?
    private let action: TrackingJournal.Action
    @State private var planSnapshot: JSON
    @State private var previewTime: Date
    private let isPlanOnly: Bool
    private let runningEdit: Bool
    private let initialStart: Date
    private let initialEnd: Date

    @Environment(\.dismiss) private var dismiss
    @Environment(\.workoutStore) private var workouts
    @Environment(\.openWorkout) private var openWorkout
    @State private var edit: DayBlockEdit
    private var start: Date {
        get { edit.start }
        nonmutating set { edit.start = newValue }
    }
    private var end: Date {
        get { edit.end }
        nonmutating set { edit.end = newValue }
    }
    private var name: String {
        get { edit.name }
        nonmutating set { edit.name = newValue }
    }
    private var note: String {
        get { edit.note }
        nonmutating set { edit.note = newValue }
    }
    private var typeID: Int? {
        get { edit.typeID }
        nonmutating set { edit.typeID = newValue }
    }
    private var pendingPath: String? {
        get { edit.typePath }
        nonmutating set { edit.typePath = newValue }
    }
    private var typeTouched: Bool {
        get { edit.typeTouched }
        nonmutating set { edit.typeTouched = newValue }
    }
    private var task: JSON? {
        get { edit.task }
        nonmutating set { edit.task = newValue }
    }
    private var choseTask: Bool {
        get { edit.taskTouched }
        nonmutating set { edit.taskTouched = newValue }
    }
    @State private var earlier = false
    @State private var startExpanded = false
    @State private var customDuration = false
    @State private var showExtras = false
    @State private var planning: Bool
    @State private var minutes = 30
    @State private var deleting = false
    @State private var discard = false
    @State private var replacing = false
    @State private var planConfirmation: TrackingPlan?
    @State private var saving = false
    private var problem: String? {
        get { edit.problem }
        nonmutating set { edit.problem = newValue }
    }
    @State private var choosingTask = false

    init(store: TrackingStore, planner: PlannerStore, panel: TrackingPanel, edit: DayBlockEdit? = nil) {
        self.store = store
        self.planner = planner
        _planSnapshot = State(initialValue: store.snapshot)
        _previewTime = State(initialValue: store.now)
        let selected: JSON?
        let task: JSON?
        var start = store.now
        var end = store.now
        switch panel {
        case .editor(let actual, let from, let to):
            action = actual == nil ? .add : .edit
            selected = actual
            task = nil
            target = actual
            sourcePlan = nil
            start = from
            end = to ?? store.now
            runningEdit = to == nil && actual != nil
            isPlanOnly = false
        case .transition(let current, let plan, let linked, let stopping):
            action = stopping ? .stop : current == nil ? .start : .switch
            selected = plan
            target = current
            sourcePlan = plan
            task = linked
            runningEdit = false
            isPlanOnly = false
        case .plan(let state):
            target = state["current"].isNull ? nil : state["current"]
            selected = target
            task = nil
            sourcePlan = nil
            action = target == nil ? .start : .switch
            runningEdit = false
            isPlanOnly = true
        default: preconditionFailure("Tracking editor requires a draft")
        }
        // Keep the same draft and time choices if the clock crosses the end of the plan.
        if action == .start, let selected, let range = TrackingTime.interval(selected),
           range.start <= start, start < range.end {
            plannedStart = range
        } else { plannedStart = nil }
        let captured = task ?? Self.capturedTask(from: selected, planner: planner)
        initialStart = start
        initialEnd = end
        _edit = State(initialValue: edit ?? DayBlockEdit(
            interval: DateInterval(start: start, end: max(start, end)), actual: true,
            row: selected, task: captured, typeID: action == .edit ? nil : captured?["task_type_id"].int))
        _planning = State(initialValue: isPlanOnly)
    }

    static func capturedTask(from row: JSON?, planner: PlannerStore) -> JSON? {
        guard let id = row?["task_id"].int else { return nil }
        if let linked = planner.tasks.first(where: { $0.id == id }) { return linked }
        return ["id": .int(id), "title": row?["task"]["title"].string.map(JSON.string) ?? row?["task_title"] ?? .null]
    }

    private var title: String {
        if isPlanOnly { return "Plan Now" }
        switch action {
        case .add: return "Log time"
        case .edit: return runningEdit ? "Current Activity" : "Actual Block"
        case .start: return "Start tracking"
        case .switch: return "Switch activity"
        default: return "Stop tracking"
        }
    }

    private var creating: Bool { action == .add || action == .start || action == .switch }

    static func changed(_ record: JSON, start: Date, end: Date?, name: String, note: String,
                        taskID: Int?, typeID: Int?, path: String?) -> Bool {
        start != TrackingTime.parse(record["start_at"]) || end != TrackingTime.parse(record["end_at"]) ||
            name.trimmingCharacters(in: .whitespacesAndNewlines) != (record["name"].string ?? "") ||
            note != (record["note"].string ?? "") || taskID != record["task_id"].int ||
            typeID != record["task_type_id"].int || path != record["task_type_path"].string
    }

    private var unsavedBlock: Bool {
        if action == .add {
            return start != initialStart || end != initialEnd || !name.isEmpty || !note.isEmpty ||
                task != nil || typeID != nil || pendingPath != nil
        }
        return changedRecording
    }

    private var changedRecording: Bool {
        guard action == .edit, let target else { return false }
        return Self.changed(target, start: start, end: runningEdit ? nil : end, name: name, note: note,
                            taskID: linkedTask?.id, typeID: typeID, path: pendingPath)
    }

    private var linkedTask: JSON? {
        // Plan Now only inherits the running Task until the activity changes.
        if isPlanOnly && !choseTask, let target, pendingPath != nil ||
            typeID != target["task_type_id"].int ||
            name.trimmingCharacters(in: .whitespacesAndNewlines) != (target["name"].string ?? "") { return nil }
        return task
    }

    /// Session Tasks share titles across quotas, so a linked one is named with its quota.
    private func taskLabel(_ task: JSON) -> String {
        DayPlanning.taskLabel(planner.projection.linkedTask(planner.resolved(task.id)) ?? task)
    }

    private var linkedLabel: String? { linkedTask.map(taskLabel) }

    private func activityTitle(_ activity: JSON) -> String {
        let title = TrackingLabel.title(activity)
        guard let id = activity["task_id"].int, let task = planner.projection.linkedTask(planner.resolved(id)),
              title == task["title"].string else { return title }
        return DayPlanning.taskLabel(task)
    }

    private var automatic: Bool {
        !typeTouched && linkedTask == nil && typeID == nil && pendingPath == nil && sourcePlan == nil && creating
    }

    private var selected: JSON {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var fields = TrackingSelection.fields(
            typeID: typeID.map(planner.resolved), draftPath: pendingPath, automatic: automatic,
            unspecifiedID: planner.types.first { $0["name"] == "unspecified" }?.id,
            taskID: linkedTask?.id, plan: sourcePlan, startName: plannedStart == nil ? nil : cleaned)
        if linkedTask == nil && !cleaned.isEmpty { fields["name"] = .string(cleaned) }
        if action == .edit, linkedTask != nil, let old = target?["name"].string { fields["name"] = .string(old) }
        let inheritedNote = plannedStart != nil && fields["planned_block_id"].isNull && note == sourcePlan?["note"].string
        if !inheritedNote && !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { fields["note"] = .string(note) }
        if action == .edit {
            var clear: [JSON] = []
            for key in ["name", "note"] where fields[key].isNull && target?[key].isNull == false {
                clear.append(.string(key))
            }
            if !clear.isEmpty { fields["clear_fields"] = .array(clear) }
            if task == nil && target?["task_id"].int != nil { fields["task_id"] = .null }
        }
        return fields
    }

    private var replacingRows: [JSON] {
        guard earlier && !planning && (action == .start || action == .switch) else { return [] }
        return store.records.filter { row in
            guard let range = TrackingTime.interval(row) else { return false }
            return range.end > start && (row.id != target?.id || start <= range.start)
        }
    }

    @State private var expanded = false
    @State private var contentHeight: CGFloat = 584
    @State private var footerHeight: CGFloat = 76
    @Environment(\.dynamicTypeSize) private var textSize

    private var axis: DayAxis { DayAxis(clock: ReportingClock(timeZone: store.timeZone)) }
    private var closedBlock: Bool { action == .add || (action == .edit && !runningEdit) }
    private var transition: Bool { action == .start || action == .switch || action == .stop }
    private var began: Date? { target.flatMap { TrackingTime.parse($0["start_at"]) } }
    private var earliest: Date {
        if action == .start || (action == .switch && store.snapshot["switch_history_ready"] == true) { return .distantPast }
        return began ?? previewTime
    }

    private var blocked: String? {
        guard transition else { return nil }
        if action != .stop && typeID == nil && pendingPath == nil && selected["name"].isNull && linkedTask == nil {
            return "Enter a name or choose a type"
        }
        if planning {
            if !(1...90).contains(minutes) { return "Enter 1–90 minutes" }
            if store.hasPendingChanges || planSnapshot["plan_now_revision"].isNull { return "Connect to change your plan" }
        } else if earlier && (start < earliest || start > previewTime) { return "Choose a time up to now" }
        if !store.ready { return "Not available right now" }
        return nil
    }

    private var allowsCompactSheet: Bool {
        guard edit.mode == .editor, !textSize.isAccessibilitySize else { return false }
        if transition { return action == .stop || planning || (action == .start && !startExpanded) }
        return action == .edit && !runningEdit && target?["task_id"].int == nil && target?["planned_block_id"].int == nil
    }

    // Measure the form and pinned footer separately as text grows.
    private var fittedHeight: PresentationDetent { .height(contentHeight + footerHeight) }

    private var sheetHeight: Binding<PresentationDetent> {
        Binding(get: { allowsCompactSheet && !expanded ? fittedHeight : .large },
                set: { expanded = $0 == .large })
    }

    private var saveTitle: String {
        if let blocked { return blocked }
        if plannedStart != nil {
            return earlier ? "Start tracking from " + axis.label(start, relativeTo: previewTime) : "Start tracking now"
        }
        if isPlanOnly { return "Plan and track" }
        if planning {
            let finish = previewTime.addingTimeInterval(Double(minutes) * 60)
            return (action == .start ? "Start until " : "Switch until ") + axis.label(finish)
        }
        switch action {
        case .edit: return runningEdit ? (changedRecording ? "Save changes" : "No changes") : "Save"
        case .add: return "Create"
        case .start: return earlier ? "Start at \(axis.label(start))" : "Start now"
        case .switch: return earlier ? "Switch at \(axis.label(start))" : "Switch now"
        case .stop: return "Stop at " + axis.label(earlier ? start : previewTime)
        default: return "Save"
        }
    }

    var body: some View {
        detailsBody
            .disabled(saving)
        .modifier(DayBlockSwitch(edit: edit, dirty: unsavedBlock, busy: saving))
        .blockDismissal(edited: !edit.creatingOnTimeline && unsavedBlock, busy: saving, discard: $discard) { dismiss() }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes") { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
    }

    private var detailsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if edit.mode != .editor { DayBlockHeader(edit: edit, axis: axis) }
                if edit.showsDetails {
                    if (action == .start || action == .switch) && plannedStart == nil {
                        HStack(alignment: .top, spacing: 8) {
                            header
                            Spacer(minLength: 0)
                            Button { showExtras.toggle() } label: {
                                Image(systemName: showExtras ? "chevron.up" : "link")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(showExtras ? Color.actual : Color.muted)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel(planning ? "Task" : "Task and note")
                            .accessibilityValue(showExtras ? "Expanded" : "Collapsed")
                            .accessibilityIdentifier("tracking.extras")
                        }
                    } else if edit.mode == .editor { header }
                    if action == .add, end > start, end.timeIntervalSince(start) <= 25 * 3600 {
                        AppActivityEvidence(interval: DateInterval(start: start, end: end), axis: axis)
                    }
                    if closedBlock {
                        if edit.mode == .editor {
                            BlockTimeRow(start: $edit.start, end: $edit.end, axis: axis, prefix: "tracking", lane: .actual)
                        }
                        if end <= start {
                            Text("End must be after start.").font(.timeboxBody(12)).foregroundStyle(Color.nowLine)
                        } else if let change = axis.change(DateInterval(start: start, end: end)) {
                            Text(change).font(.timeboxBody(12)).foregroundStyle(Color.muted)
                        }
                    } else if runningEdit {
                        BlockTimeField(title: "Start", date: $edit.start, axis: axis, id: "tracking.startTime", lane: .actual)
                    }
                    if action == .edit, let target { planLink(target) }
                    if transition { transitionForm }
                    else { details }
                    if action == .edit, let target {
                        taskLinks(target)
                        if let workout = workouts?.snapshot.linked(target.id) {
                            Button("Open workout", systemImage: "dumbbell") { openWorkout(workout.id) }
                        }
                    }
                    if edit.mode != .editor {
                        if let problem { Text(problem).font(.timeboxBody(12)).foregroundStyle(Color.nowLine) }
                        if action == .edit && !runningEdit { TimelineDeleteButton { deleting = true } }
                    }
                }
            }
            .font(.timeboxBody(13.5)).foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, edit.mode != .editor && !edit.dragging ? 4 : 26).padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                if edit.mode == .details { edit.detailHeight = $0 }
                else if allowsCompactSheet { contentHeight = $0 }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: edit.mode == .editor ? .bottom : .top, spacing: 0) {
            if edit.mode != .editor && !edit.dragging {
                TimelineEditorActions(edit: edit, title: saveTitle,
                                      enabled: store.ready && blocked == nil && (action != .edit || changedRecording),
                                      busy: saving,
                                      close: { if !edit.creatingOnTimeline && unsavedBlock { discard = true } else { dismiss() } },
                                      save: { if replacingRows.isEmpty { save() } else { replacing = true } })
            } else if edit.mode == .editor {
                VStack(alignment: .leading, spacing: 0) {
                    if let problem {
                        Text(problem).font(.timeboxBody(12)).foregroundStyle(Color.nowLine)
                            .padding(.horizontal, 22).padding(.vertical, 6)
                    }
                    BlockEditorActions(actual: true, title: saveTitle,
                                       enabled: store.ready && blocked == nil && (action != .edit || changedRecording), busy: saving,
                                       cancel: closedBlock ? nil : { if changedRecording { discard = true } else { dismiss() } },
                                       delete: action == .edit && !runningEdit ? { deleting = true } : nil,
                                       save: { if replacingRows.isEmpty { save() } else { replacing = true } },
                                       saveID: "tracking.save")
                }
                .background(Color.field)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                    if allowsCompactSheet { footerHeight = $0 }
                }
            }
        }
        .background(Color.field)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .modifier(TrackingEditorDetents(active: edit.mode == .editor,
                                       detents: allowsCompactSheet ? [fittedHeight, .large] : [.large],
                                       selection: sheetHeight))
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            expanded = true
        }
        .onChange(of: choosingTask) { _, choosing in if choosing { expanded = true } }
        .onChange(of: problem) { _, issue in if issue != nil { expanded = true } }
        .task {
            guard transition else { return }
            while !Task.isCancelled {
                previewTime = store.now
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
        .navigationDestination(isPresented: $choosingTask) {
            TrackingTaskList(planner: planner, historicalEnd: action == .add ? end : nil) { item in
                task = item
                choseTask = true
                if !usesPlannedType, let id = item?["task_type_id"].int { typeID = id; pendingPath = nil }
                choosingTask = false
            }
            .toolbar(.visible, for: .navigationBar)
        }
        .confirmationDialog("Replace recorded time from the selected start?", isPresented: $replacing,
                            titleVisibility: .visible) {
            Button("Replace and track", role: .destructive) { save() }
        }
        .confirmationDialog("Replace planned time?", isPresented: Binding(
            get: { planConfirmation != nil }, set: { if !$0 { planConfirmation = nil } }
        ), titleVisibility: .visible, presenting: planConfirmation) { preview in
            Button("Replace and track", role: .destructive) { save(confirmed: preview) }
                .accessibilityIdentifier("tracking.confirmPlanNow")
            Button("Back", role: .cancel) {}
        } message: { preview in
            Text("This replaces the following planned time. The rest of your plan stays in place.\n\(preview.replacementSummary(in: store.timeZone))")
        }
        .confirmationDialog("Delete this Actual Block?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do {
                    guard let target else { return }
                    try store.submit(.delete, target: target, start: TrackingTime.parse(target["start_at"]),
                                     end: TrackingTime.parse(target["end_at"]))
                    dismiss()
                } catch { problem = TrackingStore.message(error) }
            }
        } message: { Text("This time will be unrecorded. Adjacent activities stay unchanged.") }
    }

    @ViewBuilder private var header: some View {
        if action == .edit && !runningEdit && end > start {
            BlockTimeSummary(axis: axis, interval: DateInterval(start: start, end: end), actual: true)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Circle().fill(Color.actual).frame(width: 7, height: 7)
                    Text(action == .add ? "ACTUAL BLOCK · NEW" : action == .edit ? "ACTUAL BLOCK" : "ACTIVITY TRACKING")
                        .font(.timeboxBody(11.5, weight: .semibold)).tracking(1.6).foregroundStyle(Color.actual)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.heading(29)).tracking(-0.87)
                        .accessibilityAddTraits(.isHeader)
                    if action == .add, end > start {
                        Spacer()
                        Text(DayAxis.length(end.timeIntervalSince(start))).font(.timeboxBody(13.5)).foregroundStyle(Color.muted)
                    }
                }
                if let target, action != .edit {
                    let activity = activityTitle(target)
                    let elapsed = began.map { max(0, previewTime.timeIntervalSince($0)) } ?? 0
                    let duration = elapsed < 60 ? "0 mins" : BlockTimeSummary.duration(elapsed)
                    let timestamp = began.map { " · started " + axis.label($0) } ?? ""
                    Text(action == .switch && !isPlanOnly ? "From \(activity) · running \(duration)" : activity + timestamp)
                        .font(.timeboxBody(12)).foregroundStyle(Color.muted)
                }
                if action == .add {
                    HStack(spacing: 4) {
                        Text(start, format: .dateTime.weekday().day().month())
                        Text("· \(store.timeZone.identifier)")
                    }.font(.timeboxBody(12)).foregroundStyle(Color.muted)
                }
            }
        }
    }

    @ViewBuilder private func planLink(_ activity: JSON) -> some View {
        if let plan = store.snapshot["plans"].array.first(where: { $0.id == activity["planned_block_id"].int }) {
            let openPlan = NavigationLink {
                TrackingPlanLink(planner: planner, store: store, plan: plan)
                    .toolbar(.visible, for: .navigationBar)
            } label: {
                Text("Open Planned Block").foregroundStyle(Color.planned)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .disabled(changedRecording)
            .accessibilityIdentifier("tracking.openPlan")
            if let range = TrackingTime.interval(plan), range.end != .distantFuture {
                let matches = !runningEdit && range.start == start && range.end == end
                BlockLinkCard(axis: axis, interval: range, actual: false,
                              caption: matches ? "From this plan · already recorded" : "From this plan · times differ", showTime: !matches) {
                    VStack(alignment: .leading, spacing: 4) {
                        if axis.day(start) != axis.day(range.start) {
                            Text(range.start, format: .dateTime.day().month(.abbreviated).year())
                        }
                        Text(TrackingLabel.title(plan))
                        if let note = plan["note"].string { Text(note).foregroundStyle(Color.muted) }
                        openPlan
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("From this plan").font(.timeboxBody(12, weight: .medium))
                    TrackingIntervalRow(row: plan)
                    openPlan
                }
                .padding(14).background(Color.planTint, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    @ViewBuilder private func taskLinks(_ activity: JSON) -> some View {
        if activity["task_id"].int != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("Task").font(.timeboxBody(13.5, weight: .medium))
                NavigationLink("Open Task") {
                    TrackingTaskLink(planner: planner, store: store, activity: activity)
                        .toolbar(.visible, for: .navigationBar)
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("tracking.openTask")
                if runningEdit {
                    NavigationLink("Task Description") {
                        TrackingTaskLink(planner: planner, store: store, activity: activity, editingDescription: true)
                            .toolbar(.visible, for: .navigationBar)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("tracking.taskDescription")
                }
            }
            .disabled(changedRecording)
        }
    }

    @ViewBuilder private var details: some View {
        if closedBlock {
            if edit.mode == .editor && linkedTask == nil { BlockTextField("Name", text: $edit.name, id: "tracking.name") }
            typeField.blockChoice()
        } else { activityFields }
        extras
    }

    private var activityFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let linkedLabel {
                Button { choosingTask = true } label: {
                    LabeledContent("Linked task") {
                        Text(linkedLabel).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.right").font(.footnote)
                    }
                    .frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Linked task")
                .accessibilityValue(linkedLabel)
                .accessibilityIdentifier("tracking.linkedTask")
            } else {
                let layout = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text("Name").fontWeight(.medium)
                    TextField("Add a name", text: $edit.name, prompt: Text("Add a name").foregroundColor(.muted))
                        .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                        .frame(minHeight: 44).accessibilityLabel("Activity name")
                        .accessibilityIdentifier("tracking.name")
                }
                .frame(minHeight: 50)
            }
            if let plannedStart {
                let linked = !selected["planned_block_id"].isNull
                Text(linked ? "Planned · " + axis.range(plannedStart) : "Separate activity · Plan unchanged")
                    .font(.timeboxBody(12)).foregroundStyle(linked ? Color.planned : Color.muted)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("tracking.plannedRange")
            }
            Color.hairline.frame(height: 1)
            if usesPlannedType {
                let typeName = plannedTypeName
                LabeledContent("Task type", value: typeName)
                    .labeledContentStyle(TrackingTypeStyle(unset: false, editable: false))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Task type")
                    .accessibilityValue(typeName)
                    .accessibilityIdentifier("tracking.plannedType")
            } else {
                typeField.buttonStyle(.plain)
                    .labeledContentStyle(TrackingTypeStyle(unset: typeID == nil && pendingPath == nil && (!automatic || name.isEmpty)))
            }
            Color.hairline.frame(height: 1)
        }
    }

    @ViewBuilder private var extras: some View {
        if !planning {
            BlockTextField("Note", text: $edit.note, lines: 2, id: "tracking.note")
        }
        if plannedStart == nil {
            recordingDetails
        } else if sourcePlan?["task_id"].int != nil && linkedTask == nil {
            // Allow reselecting a task after clearing a previously linked plan.
            taskButton.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var recordingDetails: some View {
        HStack(spacing: 8) {
            if !selected["planned_block_id"].isNull && !planning {
                Text("Counts toward the selected Planned Block.")
                    .font(.timeboxBody(12)).foregroundStyle(Color.muted)
            } else if task != nil {
                Text("Recording time leaves Task Completion unchanged.")
                    .font(.timeboxBody(12)).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
            if linkedTask == nil || closedBlock { taskButton }
        }
    }

    private var taskButton: some View {
        Button { choosingTask = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "link")
                if let linkedLabel { Text(linkedLabel) }
                else if !closedBlock { Text("Choose a Task") }
            }
            .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(Color.muted)
        .accessibilityLabel("Choose a Task")
        .accessibilityValue(linkedLabel ?? "No linked Task")
    }

    private var usesPlannedType: Bool { action == .start && sourcePlan != nil }

    private var plannedTypeName: String {
        if let pendingPath { return pendingPath }
        let id = typeID.map(planner.resolved)
        if let name = planner.types.first(where: { $0.id == id })?["name"].string { return name }
        return sourcePlan?["task_type"]["name"].string
            ?? store.snapshot["task_types"].array.first { $0.id == id }?["name"].string
            ?? TaskDetail.unavailable
    }

    private var typeField: some View {
        TaskTypeField(planner: planner, selection: Binding(get: { typeID }, set: { value in
            typeTouched = true
            typeID = value
            pendingPath = nil
        }), suggestionFor: linkedLabel ?? name, automatic: automatic, draftPath: creating ? $edit.typePath : nil)
    }

    private var nextTitle: String {
        if let title = linkedLabel ?? selected["name"].string ?? pendingPath { return title }
        return planner.types.first { $0.id == typeID }?["name"].string ?? "Unnamed activity"
    }

    @ViewBuilder private var transitionForm: some View {
        if action != .stop {
            activityFields
            if showExtras || plannedStart != nil {
                VStack(alignment: .leading, spacing: 8) { extras }
            } else if !planning && !note.isEmpty {
                Button { showExtras = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        if !planning && !note.isEmpty { Text(note).lineLimit(2) }
                    }
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Show tracking details")
            }
            if plannedStart == nil && (isPlanOnly || !planSnapshot["plan_now_revision"].isNull) {
                TrackingDurationOptions(planOnly: isPlanOnly, available: !store.hasPendingChanges,
                                        planning: $planning, minutes: $minutes, custom: $customDuration)
            }
        }
        if let plannedStart {
            startChoices(plannedStart)
            startSummary
        } else if planning {
            if (1...90).contains(minutes) { planningSection }
        } else {
            transitionTiming
        }
    }

    @ViewBuilder private var startSummary: some View {
        if startExpanded || !replacingRows.isEmpty {
            transitionTiming
        } else if earlier {
            Text(String(Int(previewTime.timeIntervalSince(start) / 60)) + " min will be recorded.")
                .font(.timeboxBody(13)).foregroundStyle(Color.muted)
        }
    }

    private func startChoices(_ range: DateInterval) -> some View {
        VStack(spacing: 0) {
            startChoice("Now", axis.label(previewTime), selected: !earlier && !startExpanded) {
                startExpanded = false; earlier = false
            }
            if store.snapshot["start_history_ready"] == true {
                let elapsed = Int(previewTime.timeIntervalSince(range.start) / 60)
                if elapsed > 0 {
                    startChoice("Planned start", axis.label(range.start, relativeTo: previewTime) + " · " + String(elapsed) + " min ago",
                                selected: earlier && !startExpanded) {
                        startExpanded = false; start = range.start; earlier = true
                    }
                }
                startChoice("Choose a time", startExpanded && earlier ? axis.label(start) : "", selected: startExpanded) {
                    startExpanded = true
                }
            }
        }
    }

    @ViewBuilder private func startChoice(_ title: String, _ detail: String, selected: Bool,
                                           action: @escaping () -> Void) -> some View {
        Divider()
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "circle.inset.filled" : "circle").font(.system(size: 19))
                Text(title).font(.timeboxBody(15, weight: .medium))
                Spacer()
                Text(detail).font(.timeboxBody(13)).foregroundStyle(Color.muted)
            }
            .foregroundStyle(selected ? Color.actual : Color.ink)
            .frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var transitionTiming: some View {
        let instant = earlier ? start : previewTime
        let label = axis.label(instant)
        if action == .start && !startExpanded && plannedStart == nil {
            HStack(spacing: 12) {
                Text("Starts").foregroundStyle(Color.muted)
                Spacer(minLength: 0)
                Text("Now · " + label)
                if store.snapshot["start_history_ready"] == true {
                    Button { startExpanded = true } label: {
                        Text("Started earlier?").foregroundStyle(Color.actual)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("tracking.startedEarlier")
                }
            }
        } else if plannedStart == nil || startExpanded {
            TrackingTransitionTimeline(store: store, action: action, now: previewTime, earliest: earliest,
                                       next: nextTitle, time: Binding(get: { earlier ? start : nil },
                                       set: { selection in
                                           earlier = selection != nil
                                           start = selection ?? previewTime
                                           // The picker can offer a minute the preview has not reached yet.
                                           if start > previewTime { previewTime = store.now }
                                       }))
        }
        if action == .stop, let target, let began, began <= instant {
            let dates = axis.day(began) != axis.day(instant) || axis.day(instant) != axis.day(previewTime)
            let style = Date.FormatStyle(timeZone: store.timeZone).day().month(.abbreviated).year()
            let caption = dates ? "Recorded · " + began.formatted(style) : "Recorded"
            BlockLinkCard(axis: axis, interval: DateInterval(start: began, end: instant), actual: true, caption: caption) {
                Text(activityTitle(target)).font(.timeboxBody(12)).foregroundStyle(Color.muted)
            }
        } else if action == .switch || (action == .start && earlier) {
            VStack(alignment: .leading, spacing: 6) {
                Text("AFTER THIS CHANGE · " + label).font(.timeboxBody(11, weight: .medium))
                let previous = target.map(activityTitle)
                Text((previous.map { $0 + " → " } ?? "") + nextTitle)
                    .font(.heading(15)).foregroundStyle(Color.ink)
                if action == .start {
                    Text("Starts at " + label + ".")
                } else if let began, instant < began {
                    Text("Recorded time from \(axis.label(instant, relativeTo: previewTime)) through now will be replaced.")
                } else {
                    Text("Previous ends and next starts at " + label + ".")
                }
                Text("You can Undo.")
            }
            .font(.timeboxBody(12)).foregroundStyle(Color.muted)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 18))
        }
        if !replacingRows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recorded time to replace").font(.timeboxBody(13.5, weight: .medium))
                ForEach(replacingRows, id: \.id) { row in
                    let removed = (TrackingTime.parse(row["start_at"]) ?? instant) >= instant
                    TrackingIntervalRow(row: row, effect: removed ? "Replace" : "End at " + label)
                }
            }
            .padding(14).background(Color.warningSurface, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var planningSection: some View {
        let preview = TrackingPlan(snapshot: planSnapshot, selected: selected, start: previewTime, minutes: minutes)
        return VStack(alignment: .leading, spacing: 12) {
            Text(action == .start ? "Starts when you press Start." : "Switches now, at " + axis.label(preview.start) + ".")
                .font(.timeboxBody(12)).foregroundStyle(Color.muted)
            VStack(alignment: .leading, spacing: 6) {
                Text("AFTER THIS CHANGE · " + axis.label(preview.start))
                    .font(.heading(11, weight: .medium)).tracking(1.6).foregroundStyle(Color.muted)
                Text(nextTitle + " until " + axis.label(preview.end, relativeTo: preview.start)).font(.heading(15))
                if preview.matching != nil {
                    Text("Your plan now ends here. Earlier planned time stays as it is.").foregroundStyle(Color.muted)
                } else {
                    Text("\(minutes) minutes added to your plan from now.").foregroundStyle(Color.muted)
                }
                ForEach(preview.affected, id: \.id) { row in
                    if let finish = TrackingTime.parse(row["end_at"]) {
                        let name = TrackingLabel.planTitle(row, types: planner.types)
                        let until = axis.label(finish, relativeTo: preview.start)
                        if finish > preview.end {
                            Text("\(name) resumes at \(axis.label(preview.end, relativeTo: preview.start)), until \(until).")
                        } else {
                            Text("\(name) is replaced until \(until).")
                        }
                    } else {
                        TrackingIntervalRow(row: row, effect: TrackingPlan.effect(row, start: preview.start, end: preview.end))
                    }
                }
                Text("Tracking continues when planned time ends.").foregroundStyle(Color.muted)
                if !note.isEmpty && sourcePlan?["note"].string != note && !isPlanOnly {
                    Text("Choose Open to include your note.").foregroundStyle(Color.warningInk)
                }
            }
            .font(.timeboxBody(12))
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private func save(confirmed: TrackingPlan? = nil) {
        guard !saving else { return }
        if action != .stop, typeID == nil, pendingPath == nil, selected["name"].isNull, linkedTask == nil {
            problem = edit.creatingOnTimeline ? "Enter an activity name." : "Enter an activity name or choose a Task Type."
            return
        }
        if let task = linkedTask, planner.pending(task.id) {
            problem = "Sync the selected Task first."
            return
        }
        if planning {
            let previous = confirmed ?? TrackingPlan(snapshot: planSnapshot, selected: selected, start: previewTime, minutes: minutes)
            let preview = TrackingPlan(snapshot: store.snapshot, selected: selected, start: store.now, minutes: minutes)
            guard previous.hasSameEffects(as: preview) else {
                planSnapshot = store.snapshot
                previewTime = store.now
                problem = "The affected plans changed. Review the updated preview before saving."
                return
            }
            if confirmed == nil && preview.replacesLaterPlans {
                planConfirmation = preview
                return
            }
            saving = true
            Task {
                defer { saving = false }
                do { try await store.planNow(preview); dismiss() }
                catch { problem = TrackingStore.message(error) }
            }
            return
        }
        do {
            let correction = action == .edit || action == .add
            let at = earlier || correction ? start : nil
            try store.submit(action, target: target, start: at, end: correction && !runningEdit ? end : nil,
                             fields: selected, task: linkedTask)
            dismiss()
        } catch { problem = TrackingStore.message(error) }
    }
}

private struct TrackingEditorDetents: ViewModifier {
    let active: Bool
    let detents: Set<PresentationDetent>
    @Binding var selection: PresentationDetent

    func body(content: Content) -> some View {
        if active { content.presentationDetents(detents, selection: $selection) }
        else { content }
    }
}

struct TrackingDatePicker: View {
    let title: String
    @Binding var value: Date
    let zone: TimeZone

    var body: some View {
        TimeboxDateTimeField(title: title, value: $value, zone: zone, actual: true)
        let clock = ReportingClock(timeZone: zone)
        let hour = clock.calendar.component(.hour, from: value)
        let minute = clock.calendar.component(.minute, from: value)
        let choices = clock.candidates(on: value, hour: hour, minute: minute)
        if choices.count == 2 {
            Picker("Occurrence", selection: Binding(get: { zone.secondsFromGMT(for: value) }, set: { offset in
                if let choice = choices.first(where: { zone.secondsFromGMT(for: $0) == offset }) { value = choice }
            })) {
                ForEach(choices, id: \.self) { date in
                    Text(date, format: .dateTime.timeZone(.iso8601(.long)))
                        .tag(zone.secondsFromGMT(for: date))
                }
            }
        }
    }
}

private struct TrackingTaskList: View {
    let planner: PlannerStore
    let historicalEnd: Date?
    let choose: (JSON?) -> Void
    @State private var query = ""

    private var available: [JSON] {
        DayPlanning.trackable(planner.tasks, search: query, historicalEnd: historicalEnd, pending: planner.pending)
    }

    var body: some View {
        List {
            Button("No linked Task") { choose(nil) }
            ForEach(available, id: \.id) { item in
                Button(DayPlanning.taskLabel(item)) { choose(item) }
            }
        }
        .navigationTitle("Choose a Task").searchable(text: $query)
    }
}
