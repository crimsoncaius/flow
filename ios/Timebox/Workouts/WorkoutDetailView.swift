import SwiftUI
import TimeboxCore

struct WorkoutDetailView: View {
    enum Sheet: Identifiable {
        case library, replace(String), template, summary, exercise(String)
        case repeatWorkout, resumeWorkout, compare, sync
        case remove(WorkoutSnapshot, WorkoutSession, WorkoutExercise), discard(WorkoutSnapshot, WorkoutSession)
        var id: String {
            switch self {
            case .library: "library"
            case .replace(let id): "replace-\(id)"
            case .template: "template"
            case .summary: "summary"
            case .exercise(let id): "exercise-\(id)"
            case .repeatWorkout: "repeat"
            case .resumeWorkout: "resume"
            case .compare: "compare"
            case .sync: "sync"
            case .remove(_, _, let exercise): "remove-\(exercise.id)"
            case .discard: "discard"
            }
        }
    }

    let store: WorkoutStore
    let tracking: TrackingStore
    let id: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlannerDay) private var openDay
    @State private var sheet: Sheet?
    @State private var discardDrafts = false
    @State private var pickRest = false
    @State private var drafts = WorkoutSetDrafts()
    @State private var collapsed: Set<String> = []
    @State private var repeatedID: String?
    @State private var progress: String?
    @State private var merging: String?
    @State private var updateTemplate: WorkoutSnapshot?
    private var snapshot: WorkoutSnapshot { store.snapshot }

    var body: some View {
        Group {
            if let session = snapshot.workout(repeatedID ?? id) {
                content(session)
                    .navigationTitle(session.name)
                    .onChange(of: session.id) { drafts = WorkoutSetDrafts() }
                    .onChange(of: session.exercises.map(\.id)) { _, ids in
                        drafts.retainExercises(ids)
                    }
                    .confirmationDialog("Update template?", isPresented: Binding(
                        get: { updateTemplate != nil }, set: { if !$0 { updateTemplate = nil } }),
                        titleVisibility: .visible, presenting: updateTemplate) { seen in
                            if let workout = seen.workout(session.id), let id = workout.templateID,
                               let version = workout.templateVersion {
                                Button("Update template") {
                                    submit("save_template", workout, extra: [
                                        "template_id": .string(id), "template_version": .int(version)
                                    ], seen: seen)
                                }
                            }
                        } message: { _ in
                            Text("Future workouts from this template will use the sets you recorded here.")
                        }
                    .sheet(item: $sheet) { sheetContent($0, session: session) }
                    .navigationDestination(item: $progress) { WorkoutProgressView(store: store, exercise: $0) }
                    .confirmationDialog("Merge workout intervals?", isPresented: Binding(
                        get: { merging != nil }, set: { if !$0 { merging = nil } }), presenting: merging) { other in
                            Button("Merge workouts") { submit("merge", session, extra: ["other": .string(other)]) }
                        } message: { _ in
                            Text("Time and sets from both workouts will appear in this workout.")
                        }
            } else {
                ContentUnavailableView {
                    Label("Workout unavailable", systemImage: "dumbbell")
                } actions: {
                    if !store.pending.isEmpty {
                        NavigationLink("Review saved changes") { WorkoutSyncView(store: store) }
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .tint(Color.planned)
        .refreshable { await store.refresh() }
    }

    private func content(_ session: WorkoutSession) -> some View {
        List {
            if !session.active { summary(session) }
            // Inserting a section for each ordinary save shifts the visible exercises.
            if store.pending.first?.rejection != nil || store.issue != nil {
                Section {
                    Button(store.pending.first?.rejection != nil ? "Review workout changes" : "Workout sync status",
                           systemImage: "arrow.triangle.2.circlepath") { sheet = .sync }
                }
            }
            if session.exercises.isEmpty {
                Section {
                    Text(session.active ? "Add an exercise to log your first set." : "Time-only workout")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(session.exercises) { exercise in
                card(exercise, session: session)
            }
            if !session.active {
                Section {
                    Button("Add exercise", systemImage: "plus") { sheet = .library }
                    Button("Discard workout", role: .destructive) { sheet = .discard(snapshot, session) }
                }
            }
        }
        .listSectionSpacing(session.active ? .custom(12) : .default)
        .safeAreaInset(edge: .top, spacing: 0) {
            if session.active {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    WorkoutSummaryStrip(duration: session.elapsed(at: tick.date), sets: session.sets)
                        .padding(.horizontal, 20).padding(.vertical, 8)
                        .background(.regularMaterial)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if session.active { activeControls(session) }
        }
        .toolbar {
            if session.active {
                ToolbarItem(placement: .topBarTrailing) { finishButton(session) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Workout options", systemImage: "ellipsis.circle") {
                    Button("Edit details", systemImage: "square.and.pencil") { sheet = .summary }
                    if session.active {
                        Button("Discard workout", systemImage: "trash", role: .destructive) { sheet = .discard(snapshot, session) }
                    } else if !session.performedExercises.isEmpty {
                        if let id = session.templateID, let template = snapshot.template(id) {
                            Button("Update template", systemImage: "list.clipboard") { updateTemplate = snapshot }
                                .disabled(template.version != session.templateVersion)
                        }
                        Button(session.templateID == nil ? "Save as template" : "Save as new template",
                               systemImage: "plus.rectangle.on.rectangle") { sheet = .template }
                    }
                }
            }
        }
    }

    @ViewBuilder private func summary(_ session: WorkoutSession) -> some View {
        Section {
            WorkoutRow(session: session, showsTotals: false)
            WorkoutSummaryStrip(duration: session.duration, sets: session.sets)
            if let notes = session.fields["notes"].string, !notes.isEmpty { Text(notes) }
            if !session.detached { Button("Open linked Day", systemImage: "calendar") { openDay(session.date) } }
            if snapshot.active == nil {
                if session.canRepeat {
                    Button("Repeat workout", systemImage: "repeat") { sheet = .repeatWorkout }
                }
                if session.resumable {
                    Button("Resume workout", systemImage: "arrow.clockwise") { sheet = .resumeWorkout }
                }
            } else if let active = snapshot.active, session.resumable, active.id != session.id {
                Button("Merge with \(active.name)", systemImage: "arrow.triangle.merge") {
                    merging = active.id
                }
            }
            if snapshot.workouts.contains(where: { $0.id != session.id && !$0.active && !$0.exercises.isEmpty }) {
                Button("Compare workouts", systemImage: "arrow.left.arrow.right") { sheet = .compare }
            }
        }
        if session.detached {
            Section("Reconnect recorded time") {
                Button("Restore linked Task Type") { submit("relink", session, extra: ["restore_type": true]) }
                Menu("Link to another time entry") {
                    ForEach(snapshot.workouts.filter { !$0.detached && !$0.active && $0.exercises.isEmpty && $0.intervals.count == 1 }) { other in
                        if let block = other.activity {
                            Button("\(other.name) · \(snapshot.recordDate(other.intervals[0]["start"]))") {
                                submit("relink", session, extra: ["attach": .int(block)])
                            }
                        }
                    }
                }
            }
        }
    }

    private func card(_ exercise: WorkoutExercise, session: WorkoutSession) -> some View {
        let definition = snapshot.definition(exercise.id)
        let previous = session.active ? snapshot.previous(exercise.id, before: session)?.workingSets ?? [] : []
        let localRows = drafts.rows(for: exercise, previous: previous, unit: snapshot.unit, active: session.active)
        let rows = drafts.storedRows(for: exercise, unit: snapshot.unit) + localRows
        let position = session.exercises.firstIndex { $0.id == exercise.id } ?? 0
        let isCollapsed = collapsed.contains(exercise.id)
        let startRest = { store.beginRest(workout: session.id, exercise: exercise.id) }
        func append(kind: String? = nil) {
            drafts.append(for: exercise, previous: previous, unit: snapshot.unit, kind: kind, active: session.active)
            collapsed.remove(exercise.id)
        }
        return Section {
            if !isCollapsed {
                if !exercise.notes.isEmpty {
                    Text(exercise.notes).font(.subheadline).foregroundStyle(Color.muted)
                }
                WorkoutSetTable(definition: definition, rows: rows,
                    previous: drafts.previousMatches(rows: rows, previous: previous),
                    unit: snapshot.unit, restSeconds: session.active ? store.restDuration(for: exercise.id) : nil,
                    onUpdate: { row in
                        drafts.update(row, for: exercise.id, displayed: localRows)
                    }, onConfirm: { row in
                        if let original = row.saved {
                            guard isUnchecked(original.id, in: session.id, exercise: exercise.id) else { return false }
                            let payload = row.input.payload(for: definition.mode)
                            let saved = submit("edit", session, exercise: exercise.id, extra: [
                                "set_id": .string(original.id), "expected_set": original.fields, "sets": [payload]
                            ])
                            if saved { drafts.discardEdit(original.id) }
                            return saved
                        }
                        return drafts.confirm(row.id, for: exercise.id, displayed: localRows, mode: definition.mode) { payload in
                            submit("log", session, exercise: exercise.id, extra: ["sets": [payload]])
                        }
                    }, onRemove: { row in
                        if let set = row.saved {
                            guard submit("delete", session, exercise: exercise.id, extra: [
                                "set_id": .string(set.id), "expected_set": set.fields
                            ]) else { return }
                            drafts.discardEdit(set.id)
                        }
                        drafts.remove(row.id, for: exercise.id, displayed: localRows)
                    }, onAppend: { append() }, onUncheck: { set in
                        store.uncheck(set, in: session.id, exercise: exercise.id)
                    }, onRest: startRest)
                let records = exercise.records.filter { !$0.hasPrefix("Volume · ") }
                if !records.isEmpty {
                    Label(records.joined(separator: " · "), systemImage: "medal")
                        .font(.caption).foregroundStyle(Color.actual)
                }
            }
        } header: {
            HStack(spacing: 4) {
                Button {
                    if isCollapsed { collapsed.remove(exercise.id) }
                    else { collapsed.insert(exercise.id) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.semibold))
                        Text(definition.name)
                            .font(session.active ? .title3.weight(.semibold) : .headline)
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(session.active ? Color.planned : Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isCollapsed ? "Expand sets" : "Collapse sets")
                if session.active {
                    Button { progress = exercise.id } label: {
                        Image(systemName: "chart.xyaxis.line").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.planned).frame(width: 44, height: 44)
                            .background(Color.planTint, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Exercise history and charts")
                }
                Menu {
                    if !session.active {
                        Button("Exercise history and charts", systemImage: "chart.xyaxis.line") { progress = exercise.id }
                    }
                    Button("Exercise notes", systemImage: "note.text") { sheet = .exercise(exercise.id) }
                    if session.active {
                        Button("Add warm-up set", systemImage: "plus") { append(kind: "warm-up") }
                        if !exercise.sets.contains(where: \.done) {
                            Button("Replace exercise", systemImage: "arrow.left.arrow.right") { sheet = .replace(exercise.id) }
                        }
                        Button("Start exercise rest", systemImage: "timer", action: startRest)
                    }
                    Button("Move up", systemImage: "arrow.up") {
                        submit("move", session, exercise: exercise.id, extra: ["position": .int(position - 1)])
                    }.disabled(position == 0)
                    Button("Move down", systemImage: "arrow.down") {
                        submit("move", session, exercise: exercise.id, extra: ["position": .int(position + 1)])
                    }.disabled(position >= session.exercises.count - 1)
                    Button("Remove exercise", systemImage: "trash", role: .destructive) {
                        sheet = .remove(snapshot, session, exercise)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.planned).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Exercise options")
            }
            .textCase(nil)
        }
    }

    private func isUnchecked(_ set: String, in workout: String, exercise: String) -> Bool {
        snapshot.workout(workout)?.exercises.first { $0.id == exercise }?
            .sets.contains { $0.id == set && !$0.done } == true
    }

    private func activeControls(_ session: WorkoutSession) -> some View {
        VStack(spacing: 8) {
            if let rest = store.rest, rest.workout == session.id {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let seconds = max(0, Int(ceil(rest.deadline.timeIntervalSince(tick.date))))
                    ViewThatFits(in: .horizontal) {
                        HStack { restStatus(seconds); restButtons }
                        VStack { restStatus(seconds); restButtons }
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack { activeButtons(session) }
                VStack { activeButtons(session) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial)
    }

    private func restStatus(_ seconds: Int) -> some View {
        Text(seconds == 0 ? "Rest complete" : "Rest · \(TrackingLabel.runningTime(seconds))")
            .font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Color.actual)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var restButtons: some View {
        HStack {
            Button("−15 s") { store.changeRest(by: -15) }.accessibilityLabel("Subtract 15 seconds")
            Button("+15 s") { store.changeRest(by: 15) }.accessibilityLabel("Add 15 seconds")
            Button("Skip") { store.setRest(nil) }.accessibilityLabel("Skip rest")
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.medium))
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private func activeButtons(_ session: WorkoutSession) -> some View {
        Button { sheet = .library } label: {
            Label("Add exercise", systemImage: "plus")
                .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color.planned)
        .accessibilityIdentifier("workouts.addExercise")
        if store.rest?.workout != session.id {
            Button("Rest", systemImage: "timer") {
                if session.exercises.count == 1 {
                    store.beginRest(workout: session.id, exercise: session.exercises.first?.id)
                } else { pickRest = true }
            }
            .frame(minHeight: 44)
            .disabled(session.exercises.isEmpty)
            .confirmationDialog("Start rest", isPresented: $pickRest, titleVisibility: .visible) {
                ForEach(session.exercises) { exercise in
                    Button(snapshot.definition(exercise.id).name) {
                        store.beginRest(workout: session.id, exercise: exercise.id)
                    }
                }
            }
        }
    }

    private func finishButton(_ session: WorkoutSession) -> some View {
        Button("Finish") {
            if !drafts.hasUnconfirmedInputs && !drafts.hasEditedSets(in: session) { finish(session) }
            else { discardDrafts = true }
        }
        .buttonStyle(.borderedProminent).tint(Color.actual)
        .accessibilityIdentifier("workouts.finish")
        .confirmationDialog("Finish without unconfirmed sets?", isPresented: $discardDrafts, titleVisibility: .visible) {
            Button("Finish workout", role: .destructive) { finish(session) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only confirmed sets will be saved.") }
    }

    private func finish(_ session: WorkoutSession) {
        if submit("finish", session) { dismiss() }
    }

    private func sheetContent(_ presented: Sheet, session: WorkoutSession) -> some View {
        NavigationStack {
            switch presented {
            case .library:
                WorkoutLibraryView(store: store, workout: session)
            case .replace(let id):
                WorkoutLibraryView(store: store, workout: session, replacing: id)
            case .template:
                WorkoutTemplateNameView(store: store, workout: session)
            case .summary:
                WorkoutNotesView(store: store, session: session)
            case .exercise(let exercise):
                WorkoutNotesView(store: store, session: session, exercise: exercise)
            case .repeatWorkout:
                WorkoutStartView(store: store, tracking: tracking, repeatWorkout: session) { repeatedID = $0 }
            case .resumeWorkout:
                WorkoutStartView(store: store, tracking: tracking, resumeWorkout: session) { repeatedID = $0 }
            case .compare:
                WorkoutComparisonView(store: store, session: session.id)
            case .sync:
                WorkoutSyncView(store: store)
            case .remove(let seen, let session, let exercise):
                WorkoutDeletionView(snapshot: seen, session: session, exercise: exercise) { _ in
                    if submit("remove", session, exercise: exercise.id, seen: seen) { sheet = nil }
                }
            case .discard(let seen, let session):
                WorkoutDeletionView(snapshot: seen, session: session) { discardWorkout(session, deleteTime: $0, seen: seen) }
            }
        }
        .tint(Color.planned)
    }

    private func discardWorkout(_ session: WorkoutSession, deleteTime: Bool, seen: WorkoutSnapshot) {
        if store.submit(["action": "discard", "workout": .string(session.id), "delete_time": .bool(deleteTime)], seen: seen) != nil {
            sheet = nil
            dismiss()
        }
    }

    @discardableResult
    private func submit(_ action: String, _ session: WorkoutSession, exercise: String? = nil, extra: JSON = [:],
                        seen: WorkoutSnapshot? = nil) -> Bool {
        var command = extra
        command["action"] = .string(action)
        command["workout"] = .string(session.id)
        if let exercise { command["exercise"] = .string(exercise) }
        return store.submit(command, seen: seen) != nil
    }
}

private struct WorkoutSummaryStrip: View {
    let duration: Int
    let sets: Int
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            metric("Duration", value: TrackingLabel.runningTime(duration), spoken: TrackingLabel.elapsed(duration))
            metric("Sets", value: sets.formatted())
        }
    }

    private func metric(_ label: String, value: String, spoken: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Color.actual)
            Text(label).font(.caption).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spoken ?? value)
    }
}

private struct WorkoutNotesView: View {
    let store: WorkoutStore
    // Freeze the version being edited. A sync must not turn an untouched field into an overwrite.
    @State private var session: WorkoutSession
    @State private var seen: WorkoutSnapshot
    let exercise: String?
    @State private var notes = ""
    @State private var partial = false
    @Environment(\.dismiss) private var dismiss

    init(store: WorkoutStore, session: WorkoutSession, exercise: String? = nil) {
        self.store = store
        self.exercise = exercise
        _session = State(initialValue: session)
        _seen = State(initialValue: store.snapshot)
    }

    var body: some View {
        Form {
            if exercise == nil {
                Section {
                    Toggle("Partial workout", isOn: $partial)
                }
                Section("Summary") {
                    WorkoutSummaryStrip(duration: session.duration, sets: session.sets)
                }
            }
            Section("Notes") { TextField("Notes", text: $notes, axis: .vertical).lineLimit(4...10) }
            if let issue = store.issue { Text(issue).foregroundStyle(.secondary) }
        }
        .navigationTitle(exercise == nil ? session.active ? "Workout Details" : "Workout Summary" : "Exercise Notes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
        }
        .onAppear {
            partial = session.partial
            notes = exercise.flatMap { id in session.exercises.first { $0.id == id }?.notes } ??
                session.fields["notes"].string ?? ""
        }
    }

    private func save() {
        var command: JSON = ["action": "update", "workout": .string(session.id)]
        if let exercise {
            command["exercise"] = .string(exercise)
            if notes != session.exercises.first(where: { $0.id == exercise })?.notes { command["notes"] = .string(notes) }
        } else {
            if notes != (session.fields["notes"].string ?? "") { command["notes"] = .string(notes) }
            if partial != session.partial { command["partial"] = .bool(partial) }
        }
        let changed = !command["notes"].isNull || !command["partial"].isNull
        if !changed || store.submit(command, seen: seen) != nil { dismiss() }
    }
}

private struct WorkoutTemplateNameView: View {
    let store: WorkoutStore
    let workout: WorkoutSession
    @Environment(\.dismiss) private var dismiss
    @State private var seen: WorkoutSnapshot
    @State private var name = ""

    init(store: WorkoutStore, workout: WorkoutSession) {
        self.store = store
        self.workout = workout
        _seen = State(initialValue: store.snapshot)
    }

    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Form {
            TextField("Template name", text: $name)
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier("workouts.template.name")
            if let issue = store.issue { Text(issue).foregroundStyle(Color.muted) }
        }
        .navigationTitle("New template")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if store.submit(["action": "save_template", "workout": .string(workout.id), "name": .string(title)],
                                    seen: seen) != nil { dismiss() }
                }
                .disabled(title.isEmpty || title.unicodeScalars.count > 100)
                .accessibilityLabel("Save template")
                .accessibilityIdentifier("workouts.template.save")
            }
        }
    }
}
