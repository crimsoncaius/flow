import SwiftUI
import TimeboxCore

struct DayTaskList: View {
    let model: DayModel
    let date: Date
    let allowClear: Bool
    let choose: (JSON?) -> Void
    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let tasks = model.picker(date, search: query, includePlaced: allowClear)
        List {
            if allowClear { Button("No linked Task") { choose(nil) } }
            if let error = model.taskProblem {
                Section {
                    Button("Retry") { Task { await model.loadTasks(date) } }
                } footer: { Text(error) }
            }
            Section(query.isEmpty ? "Ready to Plan" : "Matching Tasks") {
                if tasks.isEmpty {
                    Text(query.isEmpty ? "Search for a To Do Task or mark a Task Active." : "No matching Tasks")
                        .foregroundStyle(Color.muted)
                }
                ForEach(tasks, id: \.id) { task in
                    let saving = task["readiness_pending"] == true
                    Button { choose(task) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(DayPlanning.taskLabel(task)).foregroundStyle(Color.ink)
                            let parts = [task["project"]["name"].string, task["task_type"]["name"].string,
                                         saving ? "Saving" : nil].compactMap { $0 }
                            if !parts.isEmpty {
                                Text(parts.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.muted)
                            }
                        }
                    }
                    .disabled(saving)
                    .accessibilityIdentifier("day.task.\(task.id)")
                }
            }
        }
        .navigationTitle("Tasks").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search Active and To Do")
        .task(id: model.key(date)) { await model.loadTasks(date) }
    }
}

struct BlockLaneHeading: View {
    let actual: Bool
    var isNew = false

    var body: some View {
        let accent: Color = actual ? .actual : .planned
        HStack(spacing: 7) {
            Circle().fill(accent).frame(width: 7, height: 7)
            let lane = actual ? "ACTUAL BLOCK" : "PLANNED BLOCK"
            Text(isNew ? lane + " · NEW" : lane)
                .tracking(1.6)
                .accessibilityIdentifier("day.blockLane")
        }
        .foregroundStyle(accent).font(.timeboxBody(11.5, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
    }
}

/// A live interval summary shared by the two time editors. Keep the elapsed
/// duration separate from the wall-clock labels across a clock change.
struct BlockTimeSummary: View {
    let axis: DayAxis
    let interval: DateInterval
    let actual: Bool

    static func duration(_ length: TimeInterval, actual: Bool = false) -> String {
        let seconds = Int(length)
        if actual && seconds % 60 != 0 { return TrackingLabel.duration(length) }
        let hours = seconds / 3600, minutes = seconds % 3600 / 60
        if hours == 0 && minutes == 0 { return "<1 min" }
        return [
            hours > 0 ? "\(hours) hour\(hours == 1 ? "" : "s")" : nil,
            minutes > 0 ? "\(minutes) min\(minutes == 1 ? "" : "s")" : nil
        ].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        let duration = Self.duration(interval.duration, actual: actual)
        let accent: Color = actual ? .actual : .planned
        VStack(alignment: .leading, spacing: 5) {
            BlockLaneHeading(actual: actual)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(axis.range(interval)).font(.heading(29)).tracking(-0.87).fixedSize()
                    Spacer(minLength: 8)
                    Text(duration).font(.timeboxBody(13.5)).foregroundStyle(Color.muted).fixedSize()
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(axis.range(interval)).font(.heading(29))
                    Text(duration).foregroundStyle(accent)
                }
            }.monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel("\(actual ? "Actual" : "Planned"), \(axis.spokenRange(interval, on: interval.start))")
        .accessibilityValue(duration)
        .accessibilityIdentifier("day.intervalSummary")
    }
}

/// Related time keeps the color of its own lane inside the other lane's editor.
struct BlockLinkCard<Actions: View>: View {
    let axis: DayAxis
    let interval: DateInterval
    let actual: Bool
    let caption: String
    var showTime = true
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if showTime { LabeledContent(caption, value: BlockTimeSummary.duration(interval.duration)) }
                else { Text(caption) }
            }
            .font(.timeboxBody(12)).foregroundStyle(Color.muted)
            if showTime {
                Text(axis.range(interval)).font(.heading(22)).monospacedDigit()
                    .accessibilityLabel(axis.spokenRange(interval, on: interval.start))
            }
            actions().padding(.top, 6)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.ink)
        .padding(.leading, 17).padding(.trailing, 14).padding(.top, 11).padding(.bottom, 12)
        .background(actual ? Color.actualTint : .planTint)
        .overlay(alignment: .leading) { (actual ? Color.actual : .planned).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct BlockTimeField: View {
    let title: String
    @Binding var date: Date
    let axis: DayAxis
    let id: String
    var showDate = true
    var lane: TimePickerLane = .planned
    /// On an End field: the block's start, for length presets and the duration.
    var startsAt: Date? = nil
    /// On a Start field: the block's end, for the duration.
    var endsAt: Date? = nil
    var rangeLabel: String? = nil
    var beforeOpening: (() -> Void)? = nil
    @State private var picking = false

    var body: some View {
        Button {
            beforeOpening?()
            picking = true
        } label: {
            if let rangeLabel {
                Text(rangeLabel)
                    .frame(minHeight: 44).contentShape(Rectangle())
            } else {
                VStack(alignment: .leading, spacing: showDate ? 8 : 2) {
                    HStack(spacing: 4) {
                        Text(title)
                        if showDate {
                            Text("·")
                            Text(date, format: .dateTime.day().month(.abbreviated))
                        }
                    }.font(.timeboxBody(12)).foregroundStyle(Color.outline)
                    Text(axis.label(date)).font(.heading(23)).monospacedDigit().foregroundStyle(Color.ink)
                }
                .padding(.horizontal, 13).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: showDate ? 72 : 64, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.outlineVariant))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(Text("\(date, format: .dateTime.day().month(.abbreviated)), \(axis.label(date))"))
        .accessibilityIdentifier(id)
        .sheet(isPresented: $picking) {
            DatedTimeDraft(date, clock: axis.clock, actual: lane == .actual) { $selection, now, latest in
                TimeboxTimePicker(
                    kicker: (lane == .planned ? "Planned · " : "Actual · ") + title,
                    minute: $selection.minute,
                    lane: lane, subtitle: subtitle, meta: { _ in selection.isSkipped ? nil : length(selection.instant) },
                    chips: chips($selection.instant),
                    preferredStep: lane == .actual ? 1 : 5, latest: latest,
                    problem: { _ in selection.isSkipped ? TimePicking.skippedTime : nil },
                    onCancel: { picking = false }, onConfirm: { date = selection.instant; picking = false }
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        DatePicker(selection: $selection.day, in: ...(lane == .actual ? now : Date.distantFuture), displayedComponents: .date) {
                            Text(axis.zone.identifier).font(.timeboxBody(12)).foregroundStyle(Color.muted)
                        }
                        .accessibilityLabel("Date, " + axis.zone.identifier)
                        .environment(\.timeZone, axis.zone)
                        TimeOccurrencePicker(title: title, value: $selection.instant, clock: axis.clock)
                    }
                }
            }
        }
    }

    private var subtitle: String? {
        if let startsAt { return "Starts " + axis.label(startsAt) }
        if let endsAt { return "Ends " + axis.label(endsAt) }
        return nil
    }

    /// The block's length with this choice, or how long ago a recorded start was.
    private func length(_ selection: Date) -> String? {
        let minutes: Int
        if let startsAt { minutes = Int(selection.timeIntervalSince(startsAt) / 60) }
        else if let endsAt { minutes = Int(endsAt.timeIntervalSince(selection) / 60) }
        else if lane == .actual { minutes = Int(Date.now.timeIntervalSince(selection) / 60); return minutes > 0 ? "\(TrackingLabel.elapsed(minutes * 60)) ago" : nil }
        else { return nil }
        return minutes > 0 ? TrackingLabel.elapsed(minutes * 60) : nil
    }

    private func chips(_ selection: Binding<Date>) -> [TimeChip] {
        if lane == .actual {
            return axis.day(selection.wrappedValue) == axis.day(.now)
                ? TimeChip.recent(calendar: axis.calendar) { selection.wrappedValue = $0 } : []
        }
        guard let startsAt else { return [] }
        let start = axis.minute(startsAt)
        return TimePicking.plannedLengths(after: start).map { length in
            TimeChip(label: TimePicking.shortDuration(length), minute: (start + length) % 1440) {
                selection.wrappedValue = startsAt.addingTimeInterval(TimeInterval(length * 60))
            }
        }
    }
}

struct BlockTimeRow: View {
    @Binding var start: Date
    @Binding var end: Date
    let axis: DayAxis
    let prefix: String
    var showDates = true
    var lane: TimePickerLane = .planned
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            BlockTimeField(title: "Start", date: $start, axis: axis, id: prefix + ".start", showDate: showDates, lane: lane, endsAt: end)
            BlockTimeField(title: "End", date: $end, axis: axis, id: prefix + ".end", showDate: showDates, lane: lane, startsAt: start)
        }
    }
}

struct BlockTextField: View {
    let label: String
    @Binding var text: String
    let lines: Int
    let id: String
    @FocusState private var focused: Bool

    @State private var revealed = false

    init(_ label: String, text: Binding<String>, lines: Int = 1, id: String) {
        self.label = label
        _text = text
        _revealed = State(initialValue: !text.wrappedValue.isEmpty)
        self.lines = lines
        self.id = id
    }

    @ViewBuilder var body: some View {
        if lines > 1 && text.isEmpty && !revealed {
            Button("Add a note") { revealed = true }
                .font(.timeboxBody(13.5, weight: .medium))
                .foregroundStyle(Color.muted)
                .frame(minHeight: 48)
                .accessibilityIdentifier(id + ".add")
        } else {
            field.onAppear {
                if revealed && text.isEmpty { focused = true }
            }
        }
    }

    @ViewBuilder private var field: some View {
        let multiline = lines > 1
        let placeholder = multiline ? "Add a note" : "Add a name"
        VStack(alignment: .leading, spacing: 6) {
            Text(label).fontWeight(.medium).accessibilityHidden(true)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundColor(.outline),
                      axis: multiline ? .vertical : .horizontal)
                .focused($focused)
                .lineLimit(lines...(multiline ? 12 : 1))
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: multiline ? 32 + CGFloat(lines) * 18 : 56,
                       alignment: multiline ? .topLeading : .leading)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? Color.outline : .outlineVariant))
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .accessibilityLabel(label).accessibilityIdentifier(id)
        }
        .font(.timeboxBody(13.5)).foregroundStyle(Color.ink)
    }
}

struct BlockEditorActions: View {
    var actual = false
    let title: String
    let enabled: Bool
    let busy: Bool
    var cancel: (() -> Void)?
    var delete: (() -> Void)?
    var excludeMeeting = false
    let save: () -> Void
    var saveID = "day.saveBlock"
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if let delete {
                Button(action: delete) {
                    Group {
                        if excludeMeeting { Text("Exclude from Day") }
                        else { Label("Delete block", systemImage: "trash") }
                    }
                    .padding(.horizontal, 6).frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(excludeMeeting ? Color.muted : Color.error)
                .disabled(busy)
            } else if let cancel {
                Button(action: cancel) {
                    Text("Cancel").padding(.horizontal, 12).frame(minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Color.muted)
            }
            Button(action: save) {
                if busy { ProgressView() }
                else { Text(title).multilineTextAlignment(.center) }
            }
            .buttonStyle(TimeboxPrimaryButton(fullWidth: true, accent: actual ? .actual : .planned,
                                              onAccent: actual ? .onActual : .onAccent))
            .disabled(!enabled || busy).accessibilityIdentifier(saveID)
        }
        .font(.timeboxBody(14.5, weight: .medium))
        .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 16)
        .background(Color.field)
        .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
    }
}

// SwiftUI can prevent a dismissal but doesn't report the attempted swipe.
// Borrow the presentation delegate only while the draft needs confirmation.
private struct BlockDismissAttempt: UIViewControllerRepresentable {
    let attempt: () -> Void

    final class Observer: UIViewController, UISheetPresentationControllerDelegate {
        var attempt: (() -> Void)?
        weak var sheet: UIPresentationController?
        weak var previous: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        func install() {
            var host = parent
            while let current = host, current.parent != nil { host = current.parent }
            guard let controller = host?.presentationController, controller.delegate !== self else { return }
            sheet = controller
            previous = controller.delegate
            controller.delegate = self
        }

        // SwiftUI still owns the selected detent while we guard an unsaved draft.
        func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ sheet: UISheetPresentationController) {
            (previous as? UISheetPresentationControllerDelegate)?
                .sheetPresentationControllerDidChangeSelectedDetentIdentifier?(sheet)
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool { false }
        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            attempt?()
        }
    }

    func makeUIViewController(context: Context) -> Observer { Observer() }
    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.attempt = attempt
        // SwiftUI finishes configuring its presentation delegate during this update.
        DispatchQueue.main.async { [weak observer] in
            guard let observer, observer.viewIfLoaded?.window != nil else { return }
            observer.install()
        }
    }
    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) {
        if observer.sheet?.delegate === observer { observer.sheet?.delegate = observer.previous }
    }
}

extension View {
    func blockDismissal(edited: Bool, busy: Bool, discard: Binding<Bool>, close: @escaping () -> Void) -> some View {
        interactiveDismissDisabled(busy || edited)
            .background {
                if edited && !busy {
                    BlockDismissAttempt { discard.wrappedValue = true }.frame(width: 0, height: 0)
                }
            }
            .accessibilityAction(named: "Close") {
                guard !busy else { return }
                if edited { discard.wrappedValue = true } else { close() }
            }
    }
}

// Style the label inside the button so the entire row, including its chevron,
// opens the picker. The picker's own list buttons keep their regular style.
private struct BlockChoiceStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content.foregroundStyle(Color.muted)
        } label: {
            configuration.label.foregroundStyle(Color.ink)
        }
        .labeledContentStyle(.automatic)
        .padding(.horizontal, 14).padding(.trailing, 18)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.right").font(.system(size: 11))
                .foregroundStyle(Color.outline).padding(.trailing, 14)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

extension View {
    func blockChoice() -> some View {
        buttonStyle(.plain).labeledContentStyle(BlockChoiceStyle())
    }
}

struct DayEditor: View {
    let model: DayModel
    @State private var edit: DayBlockEdit
    private var item: DayItem? { edit.item }
    private var initialInterval: DateInterval { edit.original }
    let onTrack: (@escaping () -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlannerDay) private var openDay
    private var start: Date {
        get { edit.start }
        nonmutating set { edit.start = newValue }
    }
    private var end: Date {
        get { edit.end }
        nonmutating set { edit.end = newValue }
    }
    private var task: JSON? {
        get { edit.task }
        nonmutating set { edit.task = newValue }
    }
    private var taskChanged: Bool {
        get { edit.taskTouched }
        nonmutating set { edit.taskTouched = newValue }
    }
    private var typeID: Int? {
        get { edit.typeID }
        nonmutating set { edit.typeID = newValue }
    }
    private var explicitType: Bool {
        get { edit.typeTouched }
        nonmutating set { edit.typeTouched = newValue }
    }
    private var pendingPath: String? {
        get { edit.typePath }
        nonmutating set { edit.typePath = newValue }
    }
    private var name: String {
        get { edit.name }
        nonmutating set { edit.name = newValue }
    }
    private var note: String {
        get { edit.note }
        nonmutating set { edit.note = newValue }
    }
    @State private var choosingTask = false
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var completing: JSON?
    private var problem: String? {
        get { edit.problem }
        nonmutating set { edit.problem = newValue }
    }

    init(model: DayModel, item: DayItem?, interval: DateInterval,
         edit: DayBlockEdit? = nil, onTrack: @escaping (@escaping () -> Void) -> Void) {
        self.model = model
        let row = item?.record ?? .null
        _edit = State(initialValue: edit ?? DayBlockEdit(item: item, interval: interval, actual: false,
                                                       task: row["task"].isNull ? nil : row["task"]))
        self.onTrack = onTrack
    }

    private var axis: DayAxis { model.axis }
    private var draft: Bool { item?.kind == .draft }
    private var imported: Bool { item?.imported == true }
    private var excludeMeeting: Bool { imported && item?.record["google_calendar"]["frozen"] != true }
    private var edited: Bool {
        let original = item?.record ?? .null
        return taskChanged || typeID != original["task_type_id"].int || pendingPath != nil ||
            name != (original["name"].string ?? "") || note != (original["note"].string ?? "") ||
            start != initialInterval.start || end != initialInterval.end
    }
    private var changed: Bool { item == nil || draft || edited }
    private func googleBlock(_ item: DayItem) -> JSON {
        var row = item.record
        row["date"] = .string(item.sourceDate)
        return row
    }

    var body: some View {
        detailsBody
            .disabled(model.saving)
        .modifier(DayBlockSwitch(edit: edit, dirty: edited, busy: model.saving))
        .blockDismissal(edited: !edit.creatingOnTimeline && edited, busy: model.saving, discard: $confirmDiscard) { dismiss() }
        .alert("Discard your changes?", isPresented: $confirmDiscard) {
            Button("Discard changes") { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
    }

    private var detailsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if edit.mode != .editor { DayBlockHeader(edit: edit, axis: axis) }
                if edit.showsDetails {
                    if let problem { Text(problem).foregroundStyle(Color.nowLine) }
                    if imported, let item {
                        Text(item.title).font(.heading(20)).foregroundStyle(Color.ink)
                    }
                    timeSection
                    if imported, let item {
                        if let raw = item.record["google_calendar"]["url"].string,
                           let url = URL(string: raw), url.scheme == "https",
                           ["calendar.google.com", "www.google.com"].contains(url.host),
                           url.user == nil, url.password == nil {
                            Link("Open in Google Calendar", destination: url)
                        }
                    }
                    if let item, !draft { tracking(item) }
                    if draft {
                        Text(item?.title ?? "").font(.timeboxBody(16, weight: .medium))
                    } else {
                        details
                        if let item, !taskChanged, let linked = model.linkedTask(item) {
                            linkedTask(linked, item: item)
                        }
                        BlockTextField("Note", text: $edit.note, lines: 3, id: "day.note")
                    }
                    if let item, !draft || model.drafts.contains(where: { $0.id == item.id }) {
                        if imported {
                            if item.interval.end <= axis.clock.now {
                                MeetTimesReview(planner: model.planner, tracking: model.tracking, blockID: item.record.id)
                                    .disabled(edited)
                            } else {
                                GooglePlanMoveButton(planner: model.planner, block: googleBlock(item))
                            }
                        }
                        if draft {
                            Button("Return Task to list") { model.remove(item); dismiss() }
                                .foregroundStyle(Color.muted).frame(minHeight: 44)
                        }
                    }
                    if edit.mode != .editor && item != nil && !draft {
                        TimelineDeleteButton { confirmDelete = true }
                    }
                }
            }
            .font(.timeboxBody(13.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, edit.mode != .editor && !edit.dragging ? 4 : 26).padding(.bottom, 10)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                if edit.mode == .details { edit.detailHeight = $0 }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.field)
        .navigationTitle(draft ? "Placement" : item == nil ? "New Planned Block" : "Planned Block")
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: edit.mode == .editor ? .bottom : .top, spacing: 0) {
            if edit.mode != .editor && !edit.dragging {
                TimelineEditorActions(edit: edit, title: saveTitle, enabled: changed && end > start,
                                      busy: model.saving,
                                      close: { if !edit.creatingOnTimeline && edited { confirmDiscard = true } else { dismiss() } },
                                      save: { Task { await save() } })
            } else if edit.mode == .editor {
                BlockEditorActions(title: saveTitle,
                                   enabled: changed && end > start, busy: model.saving,
                                   cancel: draft ? { if edited { confirmDiscard = true } else { dismiss() } } : nil,
                                   delete: item != nil && !draft ? { confirmDelete = true } : nil,
                                   excludeMeeting: excludeMeeting,
                                   save: { Task { await save() } })
            }
        }
        .navigationDestination(isPresented: $choosingTask) {
            DayTaskList(model: model, date: start, allowClear: true) { chosen in
                task = chosen
                taskChanged = item?.record["task_id"].int != chosen?.id
                pendingPath = nil
                explicitType = false
                typeID = taskChanged && chosen != nil ? chosen?["task_type_id"].int : item?.record["task_type_id"].int
                choosingTask = false
            }
        }
        .confirmationDialog("Complete this Task?", isPresented: Binding(get: { completing != nil },
                            set: { if !$0 { completing = nil } }), titleVisibility: .visible,
                            presenting: completing) { linked in
            Button("Complete Task") { if let item { transition(linked, item: item) } }
        } message: { _ in
            Text("This ends any current recording for the Task and removes its future plans. Recorded time stays in your history.")
        }
        .confirmationDialog(excludeMeeting ? "Exclude this meeting from Flowbox? It will remain in Google Calendar." :
                                "Delete this Planned Block?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(excludeMeeting ? "Exclude" : "Delete", role: .destructive) {
                guard let item else { return }
                Task {
                    do { try await model.delete(item); dismiss() }
                    catch { problem = DayIssue.explain(error) }
                }
            }
        }
    }

    private var saveTitle: String {
        if end <= start { return "Fix the times to save" }
        if draft { return "Done" }
        if item == nil { return "Create" }
        return "Save"
    }

    @ViewBuilder private var timeSection: some View {
        if edit.mode == .editor { timeSummary }
        let showDates = axis.day(start) != axis.day(end) || axis.day(start) != axis.day(initialInterval.start)
            || axis.day(start) != axis.day(axis.clock.now)
        if !imported && edit.mode == .editor {
            BlockTimeRow(start: $edit.start, end: $edit.end, axis: axis, prefix: "day", showDates: showDates)
        }
        if end > start {
            let interval = DateInterval(start: start, end: end)
            if let change = axis.change(interval) { Text("\(change). The duration is elapsed time.") }
        } else { Text("Choose an end time after the start.").foregroundStyle(Color.nowLine) }
        if imported { Text("Change meeting names and times in Google Calendar.") }
        else if let item, item.kind == .plan, model.online(item) || axis.day(start) != axis.day(item.interval.start)
                    || end > axis.shift(start, by: 1) {
            Text("This change needs a connection. An overnight block is saved as one interval.")
        } else if draft { Text("Save the Plan to schedule all placements together.") }
    }

    @ViewBuilder private var timeSummary: some View {
        if let interval = edit.interval, item != nil || edit.mode == .details {
            BlockTimeSummary(axis: axis, interval: interval, actual: false)
        } else if item == nil {
            HStack {
                Text("PLANNED BLOCK · NEW").tracking(1.6)
                    .font(.timeboxBody(11.5, weight: .semibold)).foregroundStyle(Color.planned)
                Spacer()
                if let interval = edit.interval {
                    Text(BlockTimeSummary.duration(interval.duration))
                        .font(.timeboxBody(13.5)).foregroundStyle(Color.muted)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("day.intervalSummary")
        }
    }

    private func linkedTask(_ linked: JSON, item: DayItem) -> some View {
        let inactive = !linked["archived_at"].isNull || !linked["deleted_at"].isNull
        let completed = linked["status"] == "completed"
        return VStack(alignment: .leading, spacing: 10) {
            if !inactive && !linked["recurring_template_id"].isNull {
                NavigationLink("Edit on task") {
                    RecurringOccurrenceView(planner: model.planner, task: linked)
                }
            } else if !inactive && model.planner.tasks.contains(where: { $0.id == linked.id }) {
                NavigationLink("Edit on task") {
                    TaskEditor(planner: model.planner, original: linked, project: linked["project_id"].int,
                               column: BattleColumn.of(linked))
                }
            } else if linked.id > 0 {
                NavigationLink("Task history") {
                    HistoryView(planner: model.planner, tracking: model.tracking, taskID: linked.id) { date in
                        openDay(date)
                        dismiss()
                    }
                }
            }
            if !inactive {
                Button(completed ? "Reopen Task" : "Complete Task") {
                    if completed { transition(linked, item: item) }
                    else { completing = linked }
                }
                .disabled(changed)
                .accessibilityIdentifier("day.taskCompletion")
            }
            if inactive { Text("Inactive Tasks are read-only.") }
            else if changed { Text("Save your block changes before completing or reopening the Task.") }
        }
    }

    private func transition(_ linked: JSON, item: DayItem) {
        Task {
            do { try await model.transition(linked, on: item); dismiss() }
            catch { problem = DayIssue.explain(error) }
        }
    }

    @ViewBuilder private var details: some View {
        if edit.mode == .editor && !imported && task == nil { BlockTextField("Name", text: $edit.name, id: "day.blockName") }
        if let task {
            // The sheet can stay open during a Task edit. Read the refreshed block
            // so a future plan updates while a started plan keeps its snapshot.
            let saved = taskChanged ? nil : item.flatMap { plan in
                model.planner.days.first { $0["date"].string == plan.sourceDate }?["time_blocks"].array
                    .first { $0.id == plan.record.id && $0["task_id"].int == task.id } ?? plan.record
            }
            let selectedID = saved?["task_type_id"].int ?? typeID
            let path = model.planner.types.first { $0.id == selectedID }?["name"].string
            LabeledContent("Task Type", value: path ?? saved?["task_type"]["name"].string ?? task["task_type"]["name"].string ?? "unspecified")
                .accessibilityIdentifier("day.plannedType")
        } else {
            TaskTypeField(planner: model.planner, selection: Binding(
                get: { typeID }, set: { typeID = $0; explicitType = true }
            ), suggestionFor: name, automatic: item == nil && !explicitType,
                          draftPath: item == nil ? $edit.typePath : nil,
                          savedPath: typeID == nil && !explicitType ? item?.record["task_type"]["name"].string : nil)
                .blockChoice()
        }
        if item == nil || imported || item?.record["task_id"].int != nil {
            Button { choosingTask = true } label: {
                LabeledContent("Task", value: task.map(DayPlanning.taskLabel) ?? "Choose a Task")
            }
            .blockChoice().accessibilityIdentifier("day.chooseTask")
        }
    }

    private func recordingRow(_ title: String, checked: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: checked ? "checkmark" : "clock").frame(width: 20)
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13))
            }
            .font(.timeboxBody(15, weight: .semibold))
            .foregroundStyle(Color.actual)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 52)
            .background(Color.actualTint, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(changed)
    }

    @ViewBuilder private func tracking(_ item: DayItem) -> some View {
        let records = model.tracking.records.filter { $0["planned_block_id"].int == item.record.id }
            .compactMap { DayItem.recording($0, now: axis.clock.now, axis: axis) }
        let recorded = records.contains { !$0.running && $0.interval == item.interval }
        if records.count > 1 {
            LabeledContent("Recorded", value: DayAxis.length(records.reduce(0) { $0 + $1.interval.duration }))
        }
        ForEach(records) { actual in
            let exact = !actual.running && actual.interval == item.interval
            let checked = exact && start == item.interval.start && end == item.interval.end
            let prefix = actual.running ? "Running" : "Actual"
            let title = checked ? "Recorded as planned" : "\(prefix) \(axis.range(actual.interval)) · \(DayAxis.length(actual.interval.duration))"
            recordingRow(title, checked: checked) {
                onTrack { model.tracking.showEditor(actual.record) }
            }
            .accessibilityHint("Open Actual")
        }
        if item.record.id > 0 && !recorded && (!imported || item.interval.start < axis.clock.now) {
            let available = item.interval.start < axis.clock.now
            let underway = available && item.interval.end > axis.clock.now
            let replace = records.contains {
                $0.interval.start < min(item.interval.end, axis.clock.now) && $0.interval.end > item.interval.start
            }
            let record = { onTrack { model.tracking.showRecord(plan: item.record) } }
            if !available { Text("Available after this block starts.").foregroundStyle(Color.muted) }
            if available && replace {
                Button("Replace with plan times…", action: record)
                    .buttonStyle(.plain)
                    .font(.timeboxBody(14, weight: .semibold)).foregroundStyle(Color.actual)
                    .padding(.horizontal, 20).frame(minHeight: 45)
                    .overlay(Capsule().strokeBorder(Color.actualBorder))
                    .disabled(changed)
            } else {
                recordingRow(underway ? "Record Actual until now" : TrackingRecording.actionTitle, action: record)
                    .disabled(!available)
            }
        }
    }

    private func save() async {
        guard start < end else { return }
        let interval = DateInterval(start: start, end: end)
        do {
            if draft, let item { try model.place(item.record, interval) }
            else {
                let old = item?.record ?? .null
                var values = DayPlanning.typeSelection(typeID, explicit: explicitType, editing: item,
                                                       linked: task != nil,
                                                       draftPath: pendingPath)
                if taskChanged { values["task_id"] = task.map { .int($0.id) } ?? .null }
                for (key, text) in [("name", name), ("note", note)] where text != old[key].string ?? "" {
                    if key == "name" && task != nil { continue }
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    values[key] = trimmed.isEmpty ? .null : .string(trimmed)
                }
                try await model.save(item, interval: interval, changes: values, task: taskChanged ? task : nil)
            }
            dismiss()
        } catch { problem = DayIssue.explain(error) }
    }
}
