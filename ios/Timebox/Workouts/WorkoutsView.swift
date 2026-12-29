import SwiftUI
import TimeboxCore

struct WorkoutsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case overview = "Overview", history = "History", exercises = "Exercises"
        var id: String { rawValue }
    }
    enum Route: Hashable {
        case workout(String), exercise(String)
    }
    enum Sheet: Identifiable {
        case templates, repeatPrevious, planned, resume(WorkoutSession), history, settings, sync
        var id: String {
            switch self {
            case .templates: "templates"
            case .repeatPrevious: "repeat"
            case .planned: "planned"
            case .resume(let session): "resume-\(session.id)"
            case .history: "history"
            case .settings: "settings"
            case .sync: "sync"
            }
        }
    }

    let store: WorkoutStore
    let tracking: TrackingStore
    @State private var page = Page.overview
    @State private var route: Route?
    @State private var sheet: Sheet?
    @State private var month = Date.now
    @State private var date: Date?
    @State private var entered = false
    @State private var switchCommand: JSON?
    private var snapshot: WorkoutSnapshot { store.snapshot }
    private var dates: WorkoutDates { WorkoutDates(calendar: snapshot.calendar) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Workouts page", selection: $page) {
                ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
            switch page {
            case .overview:
                List { overview }
                    .contentMargins(.top, 12, for: .scrollContent)
                    .refreshable { await store.refresh() }
            case .history:
                List { history }
                    .contentMargins(.top, 12, for: .scrollContent)
                    .refreshable { await store.refresh() }
            case .exercises:
                WorkoutLibraryView(store: store, workout: nil) { route = .exercise($0) }
            }
        }
        .background(Color.paper)
        .environment(\.calendar, snapshot.calendar)
        .environment(\.timeZone, snapshot.calendar.timeZone)
        .tint(Color.planned)
        .navigationTitle("Workouts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Workouts settings", systemImage: "gearshape") { sheet = .settings }
            }
        }
        .navigationDestination(item: $route) { route in
            switch route {
            case .workout(let id): WorkoutDetailView(store: store, tracking: tracking, id: id)
            case .exercise(let id): WorkoutProgressView(store: store, exercise: id)
            }
        }
        .sheet(item: $sheet) { presented in
            NavigationStack {
                switch presented {
                case .templates:
                    WorkoutStartView(store: store, tracking: tracking, choice: .templates) { open($0) }
                case .repeatPrevious:
                    WorkoutStartView(store: store, tracking: tracking, choice: .previous) { open($0) }
                case .planned:
                    WorkoutStartView(store: store, tracking: tracking, choice: .planned) { open($0) }
                case .resume(let session):
                    WorkoutStartView(store: store, tracking: tracking, resumeWorkout: session) { open($0) }
                case .history:
                    WorkoutStartView(store: store, tracking: tracking, historical: true, historicalDate: page == .history ? date : nil) { open($0) }
                case .settings:
                    WorkoutSettingsView(store: store)
                case .sync:
                    WorkoutSyncView(store: store)
                }
            }
            .tint(Color.planned)
        }
        .workoutSwitchConfirmation(command: $switchCommand, tracking: tracking) { saveStart($0) }
        .task {
            guard !entered else { return }
            entered = true
            openInitial()
            await store.refresh()
            if route == nil { openInitial() }
        }
        .onChange(of: store.linkedRequest) { _, request in
            if let request { open(request); store.linkedRequest = nil }
        }
    }

    private func openInitial() {
        if let request = store.linkedRequest {
            open(request)
            store.linkedRequest = nil
        } else if let active = snapshot.active {
            open(active.id)
        }
    }

    private func open(_ id: String) { route = .workout(id) }

    @ViewBuilder private var overview: some View {
        Section {
            workoutAction
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
        if snapshot.active == nil {
            Section {
                if !snapshot.templates.isEmpty {
                    Button("Start from template", systemImage: "list.clipboard") { sheet = .templates }
                }
                if snapshot.workouts.contains(where: \.canRepeat) {
                    Button("Repeat previous workout", systemImage: "repeat") { sheet = .repeatPrevious }
                }
                if !snapshot.plans.isEmpty {
                    Button("Use planned workout", systemImage: "calendar") { sheet = .planned }
                }
            }
        }
        if let resumable = snapshot.workouts.first(where: \.resumable), snapshot.active == nil {
            Section {
                Button("Resume \(resumable.name)", systemImage: "arrow.clockwise") { sheet = .resume(resumable) }
            }
        }
        if !store.pending.isEmpty || store.issue != nil {
            Section {
                Button(store.pending.first?.rejection != nil ? "Review workout changes" :
                       store.pending.isEmpty ? "Workout sync status" : "\(store.pending.count) saved on iPhone",
                       systemImage: "arrow.triangle.2.circlepath") { sheet = .sync }
            }
        }
        let week = snapshot.calendar.dateInterval(of: .weekOfYear, for: .now)
        let sessions = snapshot.workouts.filter { week?.contains($0.date) == true }
        Section {
            WorkoutWeekTotals(sessions: sessions)
            WorkoutCalendar(dates: dates, days: dates.week(containing: .now),
                            recorded: sessions.map(\.date), selected: nil) {
                month = $0
                date = $0
                page = .history
            }
        } header: {
            Text("This week")
        }
        let repeatable = snapshot.quickRepeats()
        if !repeatable.isEmpty {
            Section("Quick repeat") {
                ForEach(repeatable) { workout in
                    Button { start(repeatWorkout: workout) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "repeat").foregroundStyle(Color.planned).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(workout.name.trimmingCharacters(in: .whitespacesAndNewlines))
                                    .font(.timeboxBody(15, weight: .medium)).foregroundStyle(Color.ink)
                                Text(quickRepeatPreview(workout))
                                    .font(.footnote).foregroundStyle(Color.muted).lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            WorkoutDisclosure()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this workout as the starting point for a new session")
                }
            }
        }
        Section("Recent workouts") {
            let workouts = snapshot.history().prefix(5)
            if workouts.isEmpty {
                Text("Finished workouts appear here.").font(.subheadline).foregroundStyle(Color.muted)
                Button("Log past workout", systemImage: "calendar.badge.plus") { sheet = .history }
            }
            ForEach(workouts) { workout in workoutLink(workout) }
        }
        let records = snapshot.exerciseHistory().filter { !$0.exercise.records.isEmpty }.prefix(5)
        if !records.isEmpty {
            Section("Recent records") {
                ForEach(records) { record in
                    Button { open(record.workout.id) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(snapshot.definition(record.exercise.id).name)
                                    .font(.timeboxBody(15, weight: .medium)).foregroundStyle(Color.ink)
                                Text("\(record.workout.name) · \(dates.format(record.workout.date, .dateTime.day().month()))")
                                    .font(.caption).foregroundStyle(Color.muted)
                                Text(record.exercise.records.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(Color.actual)
                            }
                            Spacer(minLength: 6)
                            WorkoutDisclosure()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func quickRepeatPreview(_ workout: WorkoutSession) -> String {
        let names = workout.performedExercises.prefix(2).map { snapshot.definition($0.id).name }
        let remaining = workout.performedExercises.count - names.count
        return (names + (remaining > 0 ? ["+\(remaining)"] : [])).joined(separator: " · ")
    }

    @ViewBuilder private var workoutAction: some View {
        if let active = snapshot.active {
            Button { open(active.id) } label: {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let seconds = active.elapsed(at: tick.date)
                    VStack(spacing: 3) {
                        Label("Open \(active.name)", systemImage: "dumbbell")
                        Text("\(TrackingLabel.runningTime(seconds)) · \(active.setLabel)")
                            .font(.footnote.monospacedDigit())
                            .accessibilityLabel("\(TrackingLabel.elapsed(seconds)), \(active.setLabel)")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .buttonStyle(TimeboxPrimaryButton(fullWidth: true, accent: .actual, onAccent: .onActual))
        } else {
            Button { start() } label: { Label("Start empty workout", systemImage: "play.fill") }
                .buttonStyle(TimeboxPrimaryButton(fullWidth: true))
                .disabled(snapshot.startType(preferred: nil) == nil)
                .accessibilityIdentifier("workouts.start")
        }
    }

    private func start(repeatWorkout: WorkoutSession? = nil) {
        guard let command = snapshot.startCommand(repeating: repeatWorkout) else { return }
        if snapshot.current != nil || snapshot.active != nil || tracking.current != nil { switchCommand = command }
        else { saveStart(command) }
    }

    private func saveStart(_ command: JSON) {
        if let id = store.submit(command) { open(id) }
    }

    @ViewBuilder private var history: some View {
        Section {
            HStack {
                monthButton(-1, name: "Previous month", image: "chevron.left")
                Spacer(minLength: 4)
                Text(dates.format(month, .dateTime.month(.wide).year()))
                    .font(.timeboxBody(16, weight: .medium))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                monthButton(1, name: "Next month", image: "chevron.right")
            }
            WorkoutCalendar(dates: dates, days: dates.month(containing: month),
                            recorded: snapshot.history().map(\.date), selected: date, month: month) { date = $0 }
        }
        let workouts = snapshot.history(on: date)
        Section {
            Button("Log past workout", systemImage: "calendar.badge.plus") { sheet = .history }
            if workouts.isEmpty {
                Text(date == nil ? "No workouts yet." : "No workouts on this date.")
                    .foregroundStyle(Color.muted)
            }
            ForEach(workouts) { workout in workoutLink(workout, showsPreview: true) }
        } header: {
            ViewThatFits(in: .horizontal) {
                HStack { historyTitle(count: workouts.count); Spacer(); clearDate }
                VStack(alignment: .leading, spacing: 3) { historyTitle(count: workouts.count); clearDate }
            }
            .textCase(nil)
        }
    }

    private func historyTitle(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(date.map { dates.format($0, .dateTime.weekday(.abbreviated).day().month()) } ?? "All workouts")
                .font(.timeboxBody(15, weight: .medium)).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            Text(count == 1 ? "1 workout" : "\(count.formatted()) workouts")
                .font(.caption).foregroundStyle(Color.muted)
        }
    }

    @ViewBuilder private var clearDate: some View {
        if date != nil { Button("Show all") { date = nil }.buttonStyle(.borderless).frame(minHeight: 44) }
    }

    private func monthButton(_ offset: Int, name: String, image: String) -> some View {
        Button {
            month = snapshot.calendar.date(byAdding: .month, value: offset, to: month) ?? month
            date = nil
        } label: {
            Label(name, systemImage: image).labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .disabled(offset > 0 && snapshot.calendar.isDate(month, equalTo: .now, toGranularity: .month))
    }

    private func workoutLink(_ workout: WorkoutSession, showsPreview: Bool = false) -> some View {
        Button { open(workout.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                WorkoutRow(session: workout, showsDisclosure: true)
                if showsPreview { WorkoutHistoryPreview(workout: workout, snapshot: snapshot) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct WorkoutHistoryPreview: View {
    let workout: WorkoutSession
    let snapshot: WorkoutSnapshot
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let exercises = workout.exercises.filter(\.hasRecordedWork)
        if !exercises.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                if textSize.isAccessibilitySize {
                    Text("Exercise and top set").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(exercises.prefix(3)) { exercise in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exerciseLabel(exercise))
                                .foregroundStyle(Color.ink)
                            Text(topSetLabel(exercise))
                                .monospacedDigit().foregroundStyle(Color.actual)
                        }
                    }
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            Text("Exercise").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Top set").gridColumnAlignment(.trailing)
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                        ForEach(exercises.prefix(3)) { exercise in
                            GridRow {
                                Text(exerciseLabel(exercise))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .foregroundStyle(Color.ink)
                                Text(topSetLabel(exercise))
                                    .monospacedDigit().foregroundStyle(Color.actual)
                                    .multilineTextAlignment(.trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if exercises.count > 3 {
                    Text("+\(exercises.count - 3) more").foregroundStyle(Color.muted)
                }
                let volume = snapshot.volume(for: workout)
                if volume != nil || workout.recordCount > 0 {
                    HStack(spacing: 12) {
                        if let volume {
                            let load = volume.formatted(.number.precision(.fractionLength(0...2)))
                            Text("\(load) \(snapshot.unit) volume").monospacedDigit()
                        }
                        if workout.recordCount > 0 {
                            Label(workout.recordCount == 1 ? "1 record" : "\(workout.recordCount) records",
                                  systemImage: "trophy")
                                .foregroundStyle(Color.actual)
                        }
                    }
                    .foregroundStyle(Color.muted).padding(.top, 2)
                }
            }
            .font(.footnote)
            .padding(.bottom, 3)
        }
    }

    private func exerciseLabel(_ exercise: WorkoutExercise) -> String {
        "\(exercise.workingSets.count) × \(snapshot.definition(exercise.id).name)"
    }

    private func topSetLabel(_ exercise: WorkoutExercise) -> String {
        let mode = snapshot.definition(exercise.id).mode
        return exercise.topSet(in: mode, unit: snapshot.unit)?.measurement(for: mode, compact: true) ?? "–"
    }
}

private struct WorkoutWeekTotals: View {
    let sessions: [WorkoutSession]
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let seconds = sessions.reduce(0) { $0 + $1.duration }
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            total("Sessions", value: sessions.count.formatted())
            total("Duration", value: TrackingLabel.runningTime(seconds), spoken: TrackingLabel.elapsed(seconds))
            total("Sets", value: sessions.reduce(0) { $0 + $1.sets }.formatted())
        }
        .padding(.vertical, 4)
    }

    private func total(_ label: String, value: String, spoken: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.heading(24)).monospacedDigit().foregroundStyle(Color.ink)
            Text(label).font(.caption).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spoken ?? value)
    }
}

struct WorkoutCalendar: View {
    let dates: WorkoutDates
    let days: [Date]
    let recorded: [Date]
    let selected: Date?
    var month: Date?
    var recordedLabel = "Workout recorded"
    let choose: (Date) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
            ForEach(days.prefix(7).indices, id: \.self) { index in
                Text(dates.format(days[index], .dateTime.weekday(.abbreviated))).font(.caption2)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            ForEach(days, id: \.self) { day in cell(day) }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }

    private func cell(_ day: Date) -> some View {
        let calendar = dates.calendar
        let picked = selected.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let logged = recorded.contains { calendar.isDate($0, inSameDayAs: day) }
        let inMonth = month.map { calendar.isDate(day, equalTo: $0, toGranularity: .month) } ?? true
        let today = inMonth && calendar.isDateInToday(day)
        let shape = RoundedRectangle(cornerRadius: 8)
        return Button { choose(day) } label: {
            VStack(spacing: 3) {
                Text(calendar.component(.day, from: day).formatted())
                    .font(.subheadline.monospacedDigit())
                    .minimumScaleFactor(0.7)
                Circle().fill(logged && inMonth ? Color.actual : Color.clear).frame(width: 4, height: 4)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(picked ? Color.planned : inMonth ? Color.ink : Color.muted)
            .background(picked ? Color.planTint : Color.clear, in: shape)
            .overlay { if today { shape.strokeBorder(Color.planned, lineWidth: 1.5) } }
            .contentShape(shape)
        }
        .disabled(!inMonth || calendar.compare(day, to: .now, toGranularity: .day) == .orderedDescending)
        .accessibilityLabel(dates.format(day, .dateTime.weekday(.wide).day().month().year()))
        .accessibilityValue([today ? "Today" : nil, logged ? recordedLabel : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

struct WorkoutDisclosure: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            .foregroundStyle(Color.muted).accessibilityHidden(true)
    }
}

struct WorkoutRow: View {
    let session: WorkoutSession
    var showsDisclosure = false
    var showsTotals = true
    @Environment(\.calendar) private var calendar

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.name).font(.timeboxBody(16, weight: .medium)).foregroundStyle(Color.ink)
                Text(WorkoutDates(calendar: calendar).format(session.date, .dateTime.day().month().year().hour().minute()))
                    .font(.subheadline).foregroundStyle(Color.muted)
                if showsTotals {
                    Text(status).font(.footnote.monospacedDigit()).foregroundStyle(session.active ? Color.actual : Color.muted)
                } else if session.detached || session.partial {
                    Text([session.detached ? "Disconnected" : nil, session.partial ? "Partial" : nil]
                        .compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsDisclosure { WorkoutDisclosure() }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        let details = session.exercises.isEmpty ? "Time only" : session.setLabel
        return [session.detached ? "Disconnected" : TrackingLabel.elapsed(session.duration),
                details, session.partial ? "Partial" : nil, session.active ? "Active" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct WorkoutStartView: View {
    enum Choice: Equatable {
        case templates, previous, planned

        var title: String {
            switch self {
            case .templates: "Start from template"
            case .previous: "Repeat previous workout"
            case .planned: "Use planned workout"
            }
        }
    }

    let store: WorkoutStore
    let tracking: TrackingStore
    var choice: Choice?
    var historical = false
    var historicalDate: Date?
    var repeatWorkout: WorkoutSession?
    var resumeWorkout: WorkoutSession?
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var planID: Int?
    @State private var start = Date.now.addingTimeInterval(-3600)
    @State private var end = Date.now
    @State private var switchCommand: JSON?
    private var snapshot: WorkoutSnapshot { store.snapshot }
    private var selectedPlan: JSON? { snapshot.plans.first { $0.id == planID } }

    var body: some View {
        Form {
            if !historical && choice != .planned && resumeWorkout == nil && !snapshot.plans.isEmpty {
                Picker("Use planned workout", selection: $planID) {
                    Text("No planned workout").tag(Optional<Int>.none)
                    ForEach(snapshot.plans, id: \.id) { plan in
                        Text(plan["name"].string ?? "Planned workout").tag(Optional(plan.id))
                    }
                }
            }
            if historical {
                DatePicker("Start", selection: $start, in: ...Date.now)
                DatePicker("End", selection: $end, in: ...Date.now)
                Button("Save workout", action: saveHistorical)
                    .disabled(end <= start || snapshot.startType(preferred: nil) == nil)
                    .accessibilityIdentifier("workouts.start.save")
            } else if let choice {
                choices(choice)
            } else if let workout = resumeWorkout ?? repeatWorkout {
                workoutDetails(workout, exercises: resumeWorkout == nil ? workout.performedExercises : workout.exercises)
                Button(resumeWorkout == nil ? "Repeat workout" : "Resume workout") {
                    prepare(snapshot.startCommand(repeating: repeatWorkout, resuming: resumeWorkout, plan: selectedPlan))
                }
                .accessibilityIdentifier("workouts.start.save")
            }
            if let issue = store.issue { Text(issue).foregroundStyle(Color.muted) }
        }
        .navigationTitle(historical ? "Past Workout" : choice?.title ?? (resumeWorkout == nil ? "Repeat Workout" : "Resume Workout"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .environment(\.calendar, snapshot.calendar)
        .environment(\.timeZone, snapshot.calendar.timeZone)
        .onAppear {
            if historical {
                let range = WorkoutDates(calendar: snapshot.calendar).historicalRange(on: historicalDate)
                start = range.start
                end = range.end
            }
        }
        .workoutSwitchConfirmation(command: $switchCommand, tracking: tracking) { save($0) }
    }

    @ViewBuilder private func choices(_ choice: Choice) -> some View {
        switch choice {
        case .templates:
            if snapshot.templates.isEmpty {
                Text("Save a finished workout as a template to use it here.").foregroundStyle(Color.muted)
            }
            ForEach(snapshot.templates) { template in
                Button { prepare(snapshot.startCommand(template: template, plan: selectedPlan)) } label: {
                    details(title: template.name, exercises: template.exercises)
                }
            }
        case .previous:
            let previous = snapshot.workouts.filter(\.canRepeat)
            if previous.isEmpty { Text("Your recorded workouts will appear here.").foregroundStyle(Color.muted) }
            ForEach(previous) { workout in
                Button { prepare(snapshot.startCommand(repeating: workout, plan: selectedPlan)) } label: {
                    workoutDetails(workout, exercises: workout.performedExercises)
                }
            }
        case .planned:
            ForEach(snapshot.plans, id: \.id) { plan in
                Button { prepare(snapshot.startCommand(plan: plan)) } label: {
                    Label(plan["name"].string ?? "Planned workout", systemImage: "calendar")
                }
            }
        }
    }

    private func workoutDetails(_ workout: WorkoutSession, exercises: [WorkoutExercise]) -> some View {
        let date = WorkoutDates(calendar: snapshot.calendar).format(workout.date, .dateTime.day().month().year())
        return details(title: "\(workout.name) · \(date)", exercises: exercises)
    }

    private func details(title: String, exercises: [WorkoutExercise]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(Color.ink)
            if !exercises.isEmpty {
                Text(exercises.map { snapshot.definition($0.id).name }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Color.muted).lineLimit(2)
            }
        }
    }

    private func saveHistorical() {
        guard let type = snapshot.startType(preferred: nil) else { return }
        save(["action": "historical", "task_type_id": .int(type), "start": start.workoutTimestamp, "end": end.workoutTimestamp])
    }

    private func prepare(_ command: JSON?) {
        guard let command else { return }
        if snapshot.current != nil || snapshot.active != nil || tracking.current != nil { switchCommand = command }
        else { save(command) }
    }

    private func save(_ command: JSON) {
        if let id = store.submit(command) {
            dismiss()
            open(command["resume"].string ?? id)
        }
    }
}

private extension View {
    func workoutSwitchConfirmation(command: Binding<JSON?>, tracking: TrackingStore,
                                   save: @escaping (JSON) -> Void) -> some View {
        confirmationDialog("Switch from the current activity?", isPresented: Binding(
            get: { command.wrappedValue != nil }, set: { if !$0 { command.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: command.wrappedValue) { proposed in
                Button("Switch to workout") { save(proposed) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(tracking.current.map(TrackingLabel.title) ?? "Your current timer will stop.")
            }
    }
}
