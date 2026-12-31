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
    var showsPreview: Bool { creatingOnTimeline || (mode == .timeline && !showsDetails) || dragging }
    var canSwitch: Bool { item != nil && showsPreview && !dragging }
    var pendingSwitch: DayItem?
    var previousDetent: PresentationDetent?
    var previewFrame = CGRect.zero
    var problem: String?
    var measuredDockHeight: CGFloat = 114
    // UIKit can lift the sheet for the keyboard without selecting a new detent.
    var lifted = false
    var creatingOnTimeline: Bool { item == nil && mode != .editor }
    var showsDetails: Bool { !creatingOnTimeline && (mode != .timeline || (lifted && !dragging)) }
    var detailHeight: CGFloat = 356
    var actionHeight: CGFloat = 68

    var expandedDetent: PresentationDetent {
        .height(max(dockHeight + 48, detailHeight + actionHeight))
    }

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
        return item?.record["task_type"]["name"].string ?? ""
    }

    var dockHeight: CGFloat {
        if dragging { return 100 }
        return measuredDockHeight + actionHeight
    }

    var detent: PresentationDetent {
        mode == .timeline ? .height(dockHeight) : expandedDetent
    }

    func showTimeline() {
        mode = .timeline
    }
}


extension EnvironmentValues {
    @Entry var switchDayBlock: (DayItem) -> Void = { _ in }
}

struct DayBlockSwitch: ViewModifier {
    let edit: DayBlockEdit
    let dirty: Bool
    let busy: Bool
    @Environment(\.switchDayBlock) private var open
    @State private var target: DayItem?

    func body(content: Content) -> some View {
        content.onChange(of: edit.pendingSwitch) { _, item in
            edit.pendingSwitch = nil
            guard let item, !busy else { return }
            if dirty { target = item } else { open(item) }
        }
        .alert("Discard your changes?", isPresented: Binding(
            get: { target != nil }, set: { if !$0 { target = nil } }
        ), presenting: target) { item in
            Button("Discard changes", role: .destructive) { open(item) }
            Button("Keep editing", role: .cancel) {}
        }
    }
}

// Keep the same header mounted while the system sheet moves between detents.
struct DayBlockHeader: View {
    @Bindable var edit: DayBlockEdit
    let axis: DayAxis
    @FocusState private var naming: Bool
    @Environment(\.horizontalSizeClass) private var widthClass

    // The short floating sheet scales its contents to 90%. Compensate in
    // the fonts so the time and duration still respect the layout margins.
    private var typeScale: CGFloat {
        if #available(iOS 26, *), widthClass == .compact, edit.dragging { return 1 / 0.9 }
        return 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !edit.dragging {
                Group {
                    if edit.task == nil {
                        TextField("Add a name", text: $edit.name)
                            .focused($naming)
                            .submitLabel(.done).onSubmit { naming = false }
                            .textFieldStyle(.plain)
                            .accessibilityIdentifier(edit.actual ? "tracking.name" : "day.name")
                    } else {
                        Text(edit.caption).lineLimit(2)
                    }
                }
                .font(.heading(24, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            }
            HStack(spacing: 0) {
                timeButton(start: true)
                Text(" – ")
                timeButton(start: false)
                Spacer(minLength: 8)
                if let interval = edit.interval {
                    Text(BlockTimeSummary.duration(interval.duration, actual: edit.actual))
                        .font(.timeboxBody(13.5 * typeScale)).foregroundStyle(Color.muted)
                }
            }
            .contentTransition(.identity)
            .allowsHitTesting(!edit.dragging)
            .font(.heading(29 * typeScale)).tracking(-0.87 * typeScale).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.65)
            .frame(minHeight: 44)
            .padding(.top, edit.dragging ? 4 : 0)
            if !edit.showsDetails && !edit.dragging, let problem = edit.problem {
                Text(problem).font(.timeboxBody(13.5)).foregroundStyle(Color.nowLine)
            }
        }
        .foregroundStyle(Color.ink)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
            if !edit.showsDetails && !edit.dragging { edit.measuredDockHeight = $0 + 16 }
        }
        .onChange(of: edit.dragging) { _, dragging in if dragging { naming = false } }
    }

    private func timeButton(start: Bool) -> some View {
        let prefix = edit.mode == .timeline ? "day.compact" : "day.detail"
        return BlockTimeField(
            title: start ? "Start" : "End", date: start ? $edit.start : $edit.end, axis: axis,
            id: prefix + (start ? ".start" : ".end"), lane: edit.actual ? .actual : .planned,
            startsAt: start ? nil : edit.start, endsAt: start ? edit.end : nil,
            rangeLabel: start ? axis.label(edit.start) : axis.label(edit.end, relativeTo: edit.start),
            beforeOpening: { naming = false }
        )
    }
}

struct DaySheetDetents: ViewModifier {
    let edit: DayBlockEdit?
    let fallback: Set<PresentationDetent>

    func body(content: Content) -> some View {
        sheet(content).task(id: edit?.dragging) {
            guard let edit, edit.previousDetent != nil else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            edit.previousDetent = nil
        }
    }

    @ViewBuilder private func sheet(_ content: Content) -> some View {
        let retained: Set<PresentationDetent> = edit?.previousDetent.map { [$0] } ?? []
        if let edit, edit.creatingOnTimeline {
            content.presentationDetents(retained.union([edit.detent]), selection: .constant(edit.detent))
                .presentationBackgroundInteraction(.enabled)
                .presentationContentInteraction(.resizes)
        } else if let edit {
            let small = PresentationDetent.height(edit.dockHeight)
            let expanded = edit.expandedDetent
            content.presentationDetents(retained.union([small, expanded]), selection: Binding(
                get: { edit.detent },
                set: { value in
                    if value == expanded && edit.mode == .timeline {
                        edit.mode = .details
                    } else if value == small && edit.mode == .details {
                        edit.showTimeline()
                    }
                }))
                .presentationBackgroundInteraction(.enabled(upThrough: small))
                .presentationContentInteraction(.resizes)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.size.height > edit.dockHeight + 100
                } action: { edit.lifted = $0 }
        } else {
            content.presentationDetents(fallback)
                .presentationBackgroundInteraction(.disabled)
        }
    }
}

struct TimelineEditorActions: View {
    let edit: DayBlockEdit
    let title: String
    let enabled: Bool
    let busy: Bool
    let close: () -> Void
    let save: () -> Void

    private var primaryAction: some View {
        Button(action: save) {
            if busy { ProgressView() }
            else { Text(title).multilineTextAlignment(.center) }
        }
        .buttonStyle(TimeboxPrimaryButton(height: 44, accent: edit.accent,
                                          onAccent: edit.actual ? .onActual : .onAccent))
        .disabled(!enabled || busy)
        .accessibilityIdentifier(edit.actual ? "tracking.save" : "day.saveBlock")
        .padding(.trailing, 20)
    }

    var body: some View {
        HStack(spacing: 4) {
            BlockLaneHeading(actual: edit.actual, isNew: edit.item == nil)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 22)
            primaryAction
        }
        .accessibilityAction(.escape) { if !busy { close() } }
        .padding(.top, 16).padding(.bottom, 8)
        .background(Color.field)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
            edit.actionHeight = $0
        }
    }
}

struct TimelineDeleteButton: View {
    let delete: () -> Void

    var body: some View {
        Button(action: delete) {
            Label("Delete block", systemImage: "trash").frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.error)
    }
}
