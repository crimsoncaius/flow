import SwiftUI
import TimeboxCore

@MainActor @Observable
final class DayBlockEdit: Identifiable {
    enum Mode { case editor, details, timeline }

    let id = UUID()
    let item: DayItem?
    let original: DateInterval
    let actual: Bool
    var mode: Mode
    var start: Date
    var end: Date
    var name: String
    var note: String
    var task: JSON?
    var typeID: Int?
    var typeTouched = false
    var taskTouched = false
    var typePath: String?
    var dragging = false
    var exactTimes = false
    var problem: String?
    var measuredDockHeight: CGFloat = 158

    init(item: DayItem? = nil, interval: DateInterval, actual: Bool, mode: Mode = .editor,
         row: JSON? = nil, task: JSON? = nil, typeID: Int? = nil) {
        let row = row ?? item?.record ?? .null
        self.item = item
        original = interval
        self.actual = actual
        self.mode = mode
        start = interval.start
        end = interval.end
        name = row["name"].string ?? ""
        note = row["note"].string ?? ""
        self.task = task
        typePath = actual ? row["task_type_path"].string : nil
        self.typeID = typePath == nil ? row["task_type_id"].int ?? typeID : nil
    }

    var interval: DateInterval? { start < end ? DateInterval(start: start, end: end) : nil }
    var accent: Color { actual ? .actual : .planned }
    var lane: String { actual ? "Actual" : "Planned" }
    var caption: String {
        if let task { return DayPlanning.taskLabel(task) }
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return item?.record["task_type"]["name"].string ?? "\(lane) Block"
    }

    var dockHeight: CGFloat {
        if dragging { return 52 }
        return measuredDockHeight
    }

    var detent: PresentationDetent {
        mode == .timeline ? .height(dockHeight) : .large
    }

    func showTimeline() {
        exactTimes = false
        mode = .timeline
    }
}

struct DayTimeDock: View {
    @Bindable var edit: DayBlockEdit
    let axis: DayAxis
    let saveID: String
    let enabled: Bool
    let cancel: () -> Void
    let save: () -> Void
    @FocusState private var naming: Bool

    var body: some View {
        Group {
            if edit.dragging {
                range
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("day.dragTime")
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                ScrollView {
                    form
                        .padding(.horizontal, 20).padding(.vertical, 8)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                            if !naming { edit.measuredDockHeight = max(52, $0) }
                        }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .font(.timeboxBody(14))
        .tint(edit.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .toolbar(.hidden, for: .navigationBar)
        .background(Color.field)
        .onChange(of: edit.dragging) { _, dragging in if dragging { naming = false } }
    }

    private var form: some View {
        VStack(spacing: 4) {
            HStack {
                Button("Cancel") {
                    naming = false
                    cancel()
                }
                .frame(minHeight: 44)
                .layoutPriority(1)
                Spacer(minLength: 8)
                Text(edit.lane).foregroundStyle(edit.accent).fontWeight(.semibold)
                Spacer(minLength: 8)
                Button("Save") {
                    naming = false
                    save()
                }
                .fontWeight(.semibold)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!enabled)
                .accessibilityIdentifier(saveID)
            }
            if edit.task == nil {
                TextField("Add a name", text: $edit.name)
                    .focused($naming)
                    .submitLabel(.done)
                    .onSubmit { naming = false }
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier(edit.actual ? "tracking.name" : "day.name")
            } else {
                Text(edit.caption).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button {
                    naming = false
                    edit.exactTimes.toggle()
                } label: {
                    range.frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityHint("Set exact times")
                .accessibilityIdentifier("day.exactTimes")
                Spacer(minLength: 0)
                Button("Details") {
                    naming = false
                    edit.exactTimes = false
                    edit.mode = .details
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("day.blockDetails")
            }
            if edit.exactTimes {
                BlockTimeRow(start: $edit.start, end: $edit.end, axis: axis,
                             prefix: edit.actual ? "tracking" : "day", showDates: false,
                             lane: edit.actual ? .actual : .planned)
            }
            if let problem = edit.problem {
                Text(problem).foregroundStyle(Color.nowLine).font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var range: some View {
        let interval = edit.interval
        let label = interval.map(axis.range) ?? "Choose an end after the start"
        let duration = interval.map { BlockTimeSummary.duration($0.duration, actual: edit.actual) }
        return Text([label, duration].compactMap { $0 }.joined(separator: " · "))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.74)
    }
}

struct DayTimelineTimeButton<Label: View>: View {
    let edit: DayBlockEdit
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button(action: edit.showTimeline) {
            HStack(alignment: .center, spacing: 10) {
                label()
                Image(systemName: "calendar.badge.clock")
                    .font(.body)
                    .foregroundStyle(edit.accent)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit time on timeline")
        .accessibilityIdentifier("day.editTimeOnTimeline")
    }
}
