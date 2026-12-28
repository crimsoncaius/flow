import SwiftUI
import TimeboxCore

struct CalendarView: View {
    let planner: PlannerStore
    @Environment(PlannerPages.self) private var pages
    @Environment(\.assistantAnchor) private var assistantAnchor
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var report = InsightReport()
    @State private var loadedPeriod: CalendarPeriod?
    @State private var directory: CalendarTrackerKind?
    @State private var dayToOpen: Date?
    @State private var showBlocks = false

    private var selection: CalendarSelection { pages.calendar }
    private var mode: CalendarMode { selection.mode }
    private var dates: InsightDates { planner.insightDates }
    private var date: Date { selection.date ?? dates.today }
    private var key: String { dates.key(date) }
    private var bounds: ClosedRange<Date> { mode.bounds(containing: date, dates: dates) }
    private var start: String { dates.key(bounds.lowerBound) }
    private var end: String { dates.key(bounds.upperBound) }
    private var period: CalendarPeriod? {
        guard let loadedPeriod, loadedPeriod.start == start, loadedPeriod.end == end else { return nil }
        return loadedPeriod
    }
    private var today: String { period?.today ?? dates.key(dates.today) }
    private var trackers: [CalendarPeriod.Tracker] { period?.trackers ?? [] }
    private var focus: CalendarPeriod.Tracker? { selection.active(trackers) }
    private var day: CalendarPeriod.Day? { period?.days[key] }
    private var lanes: [CalendarLayer] { selection.lanes }
    private var week: [Date] { (0..<7).map { dates.shifted(bounds.lowerBound, by: $0) } }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 3), count: 7) }
    private var axis: [String] { ["0", "6", "12", "18", "24"] }

    var body: some View {
        VStack(spacing: 0) {
            TimeboxTopBar("Calendar") { modeControl }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    periodControls
                    layers
                    if let focus { focusControl(focus) }
                    if mode == .month {
                        monthGrid.simultaneousGesture(periodSwipe)
                        if let focus { monthSummary(focus) }
                        else if !lanes.isEmpty { Text("Full bar = 12h").font(.timeboxBody(11)).foregroundStyle(Color.muted) }
                    } else {
                        weekGrid.simultaneousGesture(periodSwipe)
                        trackerSection(.habit)
                        trackerSection(.goal)
                    }
                    InsightStatus(report: report, planner: planner, retry: load)
                    preview
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 12).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .id(mode)
            .refreshable { await load() }
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .navigationTitle("Calendar").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $dayToOpen) { ReportDay($0) }
        .sheet(item: $directory) { kind in
            @Bindable var pages = pages
            CalendarChooser(kind: kind, trackers: trackers, selection: $pages.calendar, storage: planner.storage)
        }
        .assistantContext(rows: assistantRows, selected: [key], date: key)
        .onChange(of: assistantAnchor, initial: true) { _, anchor in
            if let anchor { pages.calendar.date = dates.start(anchor, unit: "day") }
        }
        .task(id: mode.rawValue + start + planner.insightRevision) { await load() }
    }

    private func load() async {
        let mode = mode
        await report.load(planner, "days/calendar", query: [
            .init(name: "date", value: start),
            .init(name: "view", value: mode.rawValue)
        ])
        guard !Task.isCancelled, let period = CalendarPeriod(report.value), period.start == start, period.end == end else { return }
        loadedPeriod = period
        pages.calendar.restore(from: planner.storage, period: period)
    }

    private var assistantRows: [JSON] {
        (period?.days ?? [:]).sorted { $0.key < $1.key }.compactMap { date, day in
            let parts = [day.planned.isEmpty ? nil : "\(day.planned.count) planned",
                         day.actual.isEmpty ? nil : "\(day.actual.count) actual",
                         day.completed.isEmpty ? nil : "\(day.completed.count) completed"].compactMap { $0 }
            guard !parts.isEmpty else { return nil }
            return ["id": .string(date), "label": .string(parts.joined(separator: " · "))]
        }
    }

    private var modeControl: some View {
        HStack(spacing: 2) {
            ForEach(CalendarMode.allCases, id: \.self) { option in
                Button { pages.calendar.mode = option } label: {
                    Text(option.rawValue.capitalized)
                        .font(.timeboxBody(12, weight: .medium)).padding(.horizontal, 9)
                        .frame(minWidth: 52, minHeight: 32)
                        .background(option == mode ? Color.field : .clear, in: .rect(cornerRadius: 8))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == mode ? .isSelected : [])
                .accessibilityIdentifier("calendar." + option.rawValue)
            }
        }
        .padding(.horizontal, 3)
        .background(Color.card, in: .rect(cornerRadius: 12))
    }

    private var periodControls: some View {
        let title = mode == .month ? dates.label(date, "MMMM yyyy")
            : dates.label(bounds.lowerBound, "MMM d") + " – " + dates.label(bounds.upperBound, "MMM d")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Text(title).font(.heading(23)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                navigationControls
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.heading(23)).accessibilityAddTraits(.isHeader)
                navigationControls
            }
        }
    }

    private var navigationControls: some View {
        HStack(spacing: 1) {
            Button {
                pages.calendar.date = dates.date(today) ?? dates.today
            } label: {
                Text("Today").font(.timeboxBody(12, weight: .medium))
                    .padding(.horizontal, 10).frame(minHeight: 34)
                    .background(Color.field, in: .rect(cornerRadius: 9))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("calendar.today")
            arrow(-1)
            arrow(1)
        }
        .buttonStyle(.plain)
    }

    private func arrow(_ step: Int) -> some View {
        Button { move(step) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel((step < 0 ? "Previous " : "Next ") + mode.rawValue)
    }

    private func move(_ step: Int) {
        pages.calendar.date = dates.shifted(date, by: step, unit: mode.rawValue)
    }

    private var periodSwipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { drag in
            let dx = drag.translation.width
            if abs(dx) > max(50, abs(drag.translation.height)) { move(dx < 0 ? 1 : -1) }
        }
    }

    private var layers: some View {
        let items = typeSize.isAccessibilitySize
            ? Array(repeating: GridItem(.flexible(), spacing: 5), count: 2)
            : [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5),
               GridItem(.flexible(), spacing: 5), GridItem(.flexible(minimum: 83), spacing: 5)]
        return LazyVGrid(columns: items, spacing: 5) {
            ForEach(CalendarLayer.allCases) { layer in
                let on = selection.visible.contains(layer)
                Button { pages.calendar.toggle(layer) } label: {
                    HStack(spacing: 4) {
                        let shape = RoundedRectangle(cornerRadius: 4)
                        shape.fill(on ? layer.color : .clear)
                            .overlay { shape.strokeBorder(on ? Color.clear : .outlineVariant) }
                            .overlay {
                                if on {
                                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(layer == .actual ? Color.onActual : layer == .planned ? .onAccent : .field)
                                }
                            }
                            .frame(width: 14, height: 14).accessibilityHidden(true)
                        Text(layer.rawValue).font(.timeboxBody(11.5)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(on ? Color.field : .clear, in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.gridSoft) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityValue(on ? "Shown" : "Hidden")
                .accessibilityIdentifier("calendar.layer." + layer.rawValue)
            }
        }
    }

    private func focusControl(_ tracker: CalendarPeriod.Tracker) -> some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(trackers.filter { selection.contains($0) && selection.visible.contains(CalendarLayer($0.kind)) }) { option in
                    Button {
                        pages.calendar.focus = option.id
                    } label: {
                        if tracker.id == option.id { Label(focusTitle(option), systemImage: "checkmark") }
                        else { Text(focusTitle(option)) }
                    }
                }
            } label: {
                HStack {
                    Text(focusTitle(tracker)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Highlight on calendar")
            .accessibilityValue(focusTitle(tracker))
            if selection.focus != nil && (mode == .week || !lanes.isEmpty) {
                Button { pages.calendar.focus = nil } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Clear focus")
            }
        }
        .buttonStyle(.plain).font(.timeboxBody(12)).foregroundStyle(Color.planned)
        .padding(.leading, 10).background(Color.planTint, in: .rect(cornerRadius: 10))
    }

    private func focusTitle(_ tracker: CalendarPeriod.Tracker) -> String {
        tracker.cadence.isEmpty ? tracker.name : tracker.name + " · " + tracker.cadence.lowercased()
    }

    private var monthGrid: some View {
        let month = dates.grid(containing: date)
        let cells = month.prefix { dates.key($0) <= end }
        return LazyVGrid(columns: columns, spacing: 3) {
            ForEach(month.prefix(7), id: \.self) { weekday in
                Text(dates.label(weekday, "EEE")).font(.timeboxBody(11)).foregroundStyle(Color.muted)
                    .padding(.bottom, 4).accessibilityHidden(true)
            }
            ForEach(cells, id: \.self) { date in
                if dates.key(date) < start {
                    Color.clear.frame(minHeight: 51).accessibilityHidden(true)
                } else { monthCell(date) }
            }
        }
    }

    private func monthCell(_ date: Date) -> some View {
        let dayKey = dates.key(date)
        let row = period?.days[dayKey]
        let tracker = focus?.days[dayKey]
        return dateButton(date, value: focus.map { $0.name + ", " + trackerValue(tracker, kind: $0.kind) } ?? totals(row)) {
            VStack(spacing: 3) {
                number(date)
                if let focus { trackerMark(tracker, kind: focus.kind) }
                ForEach(lanes) { lane in
                    let minutes = time(blocks(lane, row))
                    fillBar(minutes / 720, color: lane.color, height: 4).opacity(minutes > 0 ? 1 : 0)
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 51)
            .background(markerSurface(tracker, kind: focus?.kind), in: .rect(cornerRadius: 9))
            .overlay { selectedBorder(dayKey, radius: 9) }
        }
    }

    private var weekGrid: some View {
        HStack(alignment: .top, spacing: 3) {
            if !lanes.isEmpty {
                VStack {
                    ForEach(axis, id: \.self) { label in
                        Text(label).font(.timeboxBody(10)).foregroundStyle(Color.muted)
                        if label != axis.last { Spacer(minLength: 0) }
                    }
                }
                .frame(width: 25, height: 135).padding(.top, 47)
                .accessibilityHidden(true)
            }
            ForEach(week, id: \.self) { date in
                let dayKey = dates.key(date)
                let row = period?.days[dayKey]
                dateButton(date, value: totals(row)) {
                    VStack(spacing: 2) {
                        VStack(spacing: 2) {
                            Text(dates.label(date, "EEE")).font(.timeboxBody(10)).foregroundStyle(Color.muted)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            number(date)
                        }
                        .frame(minHeight: 44)
                        if !lanes.isEmpty {
                            HStack(spacing: 2) {
                                ForEach(lanes) { lane in
                                    timeline(blocks(lane, row), lane: lane, vertical: true)
                                }
                            }
                            .frame(height: 135)
                        }
                    }
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity)
                    .background(dayKey == key ? Color.planTint : .clear, in: .rect(cornerRadius: 8))
                    .overlay { selectedBorder(dayKey, radius: 8) }
                }
            }
        }
    }

    private func dateButton<Label: View>(
        _ date: Date, value: String, tracker: String? = nil, @ViewBuilder label: () -> Label
    ) -> some View {
        let dayKey = dates.key(date)
        return Button {
            pages.calendar.date = date
            if let tracker { pages.calendar.focus = tracker }
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dates.label(date, "EEEE, MMMM d, yyyy"))
        .accessibilityValue([dayKey == today ? "Today" : nil, value.isEmpty ? nil : value].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(dayKey == key ? .isSelected : [])
        .accessibilityIdentifier(tracker.map { "calendar.\($0).\(dayKey)" } ?? dayKey)
    }

    private func number(_ date: Date) -> some View {
        let today = dates.key(date) == self.today
        return Text(dates.label(date, "d"))
            .font(.timeboxBody(12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(today ? Color.onAccent : Color.ink)
            .padding(3).frame(minWidth: 23, minHeight: 23)
            .background(today ? Color.planned : .clear, in: Circle())
    }

    private func selectedBorder(_ dayKey: String, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius).strokeBorder(dayKey == key ? Color.planned : .clear, lineWidth: 1.5)
    }

    private func markerSurface(_ entry: CalendarPeriod.Tracker.Entry?, kind: CalendarTrackerKind?) -> Color {
        guard let entry else { return .field }
        if kind == .habit { return entry.state == .met ? .actualTint : .field }
        return goalShade(entry.minutes)
    }

    private func goalShade(_ minutes: Double) -> Color {
        switch minutes {
        case ...0: .field
        case ...30: .actual.opacity(0.13)
        case ...60: .actual.opacity(0.26)
        case ...120: .actual.opacity(0.40)
        default: .actual.opacity(0.56)
        }
    }

    @ViewBuilder private func trackerMark(_ entry: CalendarPeriod.Tracker.Entry?, kind: CalendarTrackerKind) -> some View {
        Group {
            if let entry, entry.state != .upcoming {
                if kind == .goal {
                    Text(entry.minutes > 0 ? duration(entry.minutes) : "–")
                        .font(.timeboxBody(10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.55)
                } else {
                    HStack(spacing: 1) {
                        habitMark(entry.state, count: entry.count)
                        if entry.count > 0 && entry.state != .met {
                            Text(entry.count, format: .number).font(.timeboxBody(10)).lineLimit(1)
                        }
                    }
                }
            } else {
                Color.clear.frame(height: 16)
            }
        }
        .frame(minHeight: 16)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func habitMark(_ state: CalendarPeriod.Tracker.Entry.State, count: Int = 0) -> some View {
        switch state {
        case .met:
            Group {
                if count > 1 { Text(count, format: .number) }
                else { Image(systemName: "checkmark") }
            }
                .font(.system(size: 9, weight: .bold)).foregroundStyle(Color.onActual)
                .frame(width: 16, height: 16).background(Color.actual, in: Circle())
        case .missed:
            Circle().fill(Color.outline).frame(width: 5, height: 5).frame(width: 16, height: 16)
        case .open:
            Circle().strokeBorder(Color.planned).frame(width: 13, height: 13)
        case .none, .excused:
            Text(state == .excused ? "○" : "–").font(.timeboxBody(11)).foregroundStyle(Color.muted)
        case .upcoming, .recorded:
            EmptyView()
        }
    }

    private func monthSummary(_ tracker: CalendarPeriod.Tracker) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if tracker.kind == .goal {
                HStack {
                    Text("Recorded hours")
                    Spacer()
                    Text("Less")
                    ForEach([15.0, 45, 90, 180], id: \.self) { minutes in
                        RoundedRectangle(cornerRadius: 2).fill(goalShade(minutes)).frame(width: 14, height: 10)
                    }
                    Text("More")
                }
                .font(.timeboxBody(11)).foregroundStyle(Color.muted).accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 12) {
                    habitLegend(.met)
                    habitLegend(.missed)
                    habitLegend(.open)
                }
            }
            if let entry = tracker.days[key] {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tracker.name)
                        Spacer(minLength: 6)
                        Text(summary(entry)).multilineTextAlignment(.trailing).foregroundStyle(Color.actual)
                    }
                    .font(.timeboxBody(12, weight: .medium))
                    if let progress = entry.progress { fillBar(progress, color: .actual, height: 6) }
                }
                .padding(12).background(Color.field, in: .rect(cornerRadius: 12))
            }
        }
    }

    private func habitLegend(_ state: CalendarPeriod.Tracker.Entry.State) -> some View {
        HStack(spacing: 4) {
            habitMark(state).accessibilityHidden(true)
            Text(state.label).font(.timeboxBody(11)).foregroundStyle(Color.muted)
        }
    }
}

private extension CalendarLayer {
    var color: Color {
        switch self {
        case .planned: .planned
        case .actual: .actual
        case .habits, .goals: .ink
        }
    }
}

private extension CalendarView {
    @ViewBuilder func trackerSection(_ kind: CalendarTrackerKind) -> some View {
        if selection.visible.contains(CalendarLayer(kind)) {
            let members = trackers.filter { $0.kind == kind }
            let chosen = members.filter { selection.contains($0) }
            let shown = selection.shown(trackers, kind: kind)
            let folded = selection.folded.contains(kind)
            let expanded = selection.expanded.contains(kind)
            VStack(alignment: .leading, spacing: 2) {
                Divider()
                HStack(spacing: 4) {
                    Button {
                        if pages.calendar.folded.remove(kind) == nil { pages.calendar.folded.insert(kind) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: folded ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.muted)
                            Text(kind.title).font(.timeboxBody(12, weight: .medium))
                            if mode == .week {
                                Text("\(chosen.count) of \(members.count)").font(.timeboxBody(11))
                                    .foregroundStyle(Color.muted).accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityValue("\(chosen.count) of \(members.count), " + (folded ? "Collapsed" : "Expanded"))
                    Spacer(minLength: 0)
                    Button { directory = kind } label: {
                        Text("Choose").font(.timeboxBody(12)).foregroundStyle(Color.planned)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Choose " + kind.title)
                }
                if !folded {
                    if chosen.isEmpty {
                        Text("None selected").font(.timeboxBody(11)).foregroundStyle(Color.muted)
                    }
                    ForEach(shown) { tracker in
                        if mode == .month { trackerRow(tracker) }
                        else { trackerStrip(tracker) }
                    }
                    if chosen.count > 3 {
                        Button(expanded ? "Show fewer" : "Show \(chosen.count - shown.count) more") {
                            if pages.calendar.expanded.remove(kind) == nil { pages.calendar.expanded.insert(kind) }
                        }
                        .font(.timeboxBody(12)).foregroundStyle(Color.planned)
                        .frame(minHeight: 44)
                        .accessibilityHint(kind.title)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    func trackerRow(_ tracker: CalendarPeriod.Tracker) -> some View {
        let entry = tracker.days[key]
        let isFocused = focus?.id == tracker.id
        return Button { pages.calendar.toggleFocus(tracker.id) } label: {
            HStack(spacing: 4) {
                Text(tracker.name)
                Spacer(minLength: 0)
                if entry?.state == .met {
                    Image(systemName: "checkmark").foregroundStyle(Color.actual).accessibilityHidden(true)
                }
                Text(entry?.state == .met ? "Done" : trackerValue(entry, kind: tracker.kind))
                    .font(.timeboxBody(11)).foregroundStyle(Color.muted).multilineTextAlignment(.trailing)
            }
            .font(.timeboxBody(12))
            .padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
            .background(isFocused ? Color.planTint : .clear, in: .rect(cornerRadius: 8))
        }
        .accessibilityAddTraits(isFocused ? .isSelected : [])
        .accessibilityIdentifier("calendar.tracker." + tracker.id)
    }

    func trackerStrip(_ tracker: CalendarPeriod.Tracker) -> some View {
        let isFocused = focus?.id == tracker.id
        return VStack(spacing: 0) {
            Button { pages.calendar.toggleFocus(tracker.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tracker.name).font(.timeboxBody(12))
                    Spacer(minLength: 0)
                    if let entry = tracker.days[key] {
                        Text(summary(entry)).font(.timeboxBody(11)).foregroundStyle(Color.muted)
                            .multilineTextAlignment(.trailing)
                    }
                }
                .padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityAddTraits(isFocused ? .isSelected : [])
            .accessibilityIdentifier("calendar.tracker." + tracker.id)
            HStack(spacing: 3) {
                if !lanes.isEmpty { Color.clear.frame(width: 25).accessibilityHidden(true) }
                ForEach(week, id: \.self) { date in
                    let dayKey = dates.key(date)
                    let entry = tracker.days[dayKey]
                    dateButton(date, value: tracker.name + ", " + trackerValue(entry, kind: tracker.kind), tracker: tracker.id) {
                        trackerMark(entry, kind: tracker.kind)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(entry == nil ? Color.clear : markerSurface(entry, kind: tracker.kind),
                                        in: .rect(cornerRadius: 7))
                            .overlay { if isFocused { selectedBorder(dayKey, radius: 7) } }
                    }
                }
            }
        }
        .padding(.bottom, 4)
        .background(isFocused ? Color.planTint : .clear, in: .rect(cornerRadius: 9))
    }

    var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(dates.label(date, "EEE, MMM d"))
                    .font(.heading(21)).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("calendar.preview.date")
                Spacer()
                Text(key > today ? "Upcoming" : key == today ? "Today" : "")
                    .font(.timeboxBody(11)).foregroundStyle(Color.muted)
            }
            if !lanes.isEmpty { previewSchedule }
            if mode == .month { previewTrackers }
            previewDetails
            if let completed = day?.completed, !completed.isEmpty {
                Divider()
                Text("Completed tasks").font(.timeboxBody(12, weight: .medium))
                ForEach(Array(completed.enumerated()), id: \.offset) { _, name in
                    Label(name, systemImage: "checkmark").font(.timeboxBody(12)).foregroundStyle(Color.actual)
                }
            }
            Button {
                dayToOpen = date
            } label: {
                HStack(spacing: 10) {
                    Text("Open Day")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .font(.timeboxBody(13, weight: .medium)).foregroundStyle(Color.field)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.ink, in: .rect(cornerRadius: 9)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("calendar.openDay")
        }
        .padding(14).background(Color.field, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .contain).accessibilityLabel("Day preview")
    }

    var previewSchedule: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ForEach(lanes) { lane in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lane.rawValue).font(.timeboxBody(11)).foregroundStyle(Color.muted)
                        let minutes = time(blocks(lane, day))
                        Text(minutes > 0 ? duration(minutes) : "—").font(.timeboxBody(17)).foregroundStyle(lane.color)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            ForEach(lanes) { lane in
                timeline(blocks(lane, day), lane: lane, vertical: false).frame(height: 14)
            }
            HStack(spacing: 0) {
                ForEach(axis, id: \.self) { label in
                    Text(label).font(.timeboxBody(10)).foregroundStyle(Color.muted)
                    if label != axis.last { Spacer(minLength: 0) }
                }
            }
            .accessibilityHidden(true)
        }
    }

    var previewTrackers: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            trackerSection(.habit).frame(maxWidth: .infinity, alignment: .leading)
            trackerSection(.goal).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder var previewDetails: some View {
        if let focus {
            if let entry = focus.days[key] {
                Divider()
                Text(focus.name + " · " + trackerValue(entry, kind: focus.kind))
                    .font(.timeboxBody(12, weight: .medium))
                if focus.kind == .goal, key <= today, lanes.contains(.actual) {
                    blockList(day?.contributions(to: focus.id) ?? [])
                }
            }
        } else if mode == .week, let lane = lanes.contains(.actual) && key <= today ? CalendarLayer.actual : lanes.first(where: { $0 == .planned }) {
            let rows = blocks(lane, day)
            Divider()
            DisclosureGroup(isExpanded: $showBlocks) {
                blockList(rows)
            } label: {
                Text("\(lane.rawValue) blocks · \(rows.count)").font(.timeboxBody(12)).frame(minHeight: 44)
            }
            .tint(.muted)
        }
    }

    @ViewBuilder func blockList(_ blocks: [CalendarPeriod.Block]) -> some View {
        if blocks.isEmpty { Text("No blocks").font(.timeboxBody(12)).foregroundStyle(Color.muted) }
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                let minute = Int(block.startMinute)
                Text(String(format: "%02d:%02d", minute / 60, minute % 60))
                    .font(.timeboxBody(11)).monospacedDigit().foregroundStyle(Color.muted)
                Text(block.name).font(.timeboxBody(12))
            }
            .accessibilityElement(children: .combine)
        }
    }

    func fillBar(_ progress: Double, color: Color, height: CGFloat) -> some View {
        GeometryReader { geometry in
            Capsule().fill(Color.gridSoft).overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: geometry.size.width * max(0, min(progress, 1)))
            }
        }
        .frame(height: height).accessibilityHidden(true)
    }

    func timeline(_ blocks: [CalendarPeriod.Block], lane: CalendarLayer, vertical: Bool) -> some View {
        let focusedGoal = lanes.contains(.actual) && focus?.kind == .goal ? focus?.id : nil
        return Canvas { context, size in
            if vertical {
                for index in 0...4 {
                    let y = min(size.height - 0.5, size.height * CGFloat(index) / 4)
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.grid))
                }
            }
            for block in blocks {
                let start = block.startMinute / 1440
                let length = (block.endMinute - block.startMinute) / 1440
                let rect = vertical
                    ? CGRect(x: 0, y: start * size.height, width: size.width, height: max(1, length * size.height))
                    : CGRect(x: start * size.width, y: 0, width: max(1, length * size.width), height: size.height)
                let faded = focusedGoal.map { lane != .actual || !block.goalIDs.contains($0) } ?? false
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(lane.color.opacity(faded ? 0.16 : 1)))
            }
        }
        .background(vertical ? .clear : Color.card, in: .rect(cornerRadius: 4))
        .clipped().accessibilityHidden(true)
    }

    func blocks(_ lane: CalendarLayer, _ day: CalendarPeriod.Day?) -> [CalendarPeriod.Block] {
        (lane == .actual ? day?.actual : day?.planned) ?? []
    }

    func time(_ blocks: [CalendarPeriod.Block]) -> Double { blocks.reduce(0) { $0 + $1.minutes } }

    func duration(_ minutes: Double) -> String { minutes > 0 ? InsightLabel.duration(minutes * 60) : "0h" }

    func totals(_ day: CalendarPeriod.Day?) -> String {
        guard let day else { return "Activity not loaded" }
        var totals = lanes.map { $0.rawValue + " " + duration(time(blocks($0, day))) }
        if !day.completed.isEmpty { totals.append("\(day.completed.count) completed") }
        return totals.joined(separator: ", ")
    }

    func trackerValue(_ entry: CalendarPeriod.Tracker.Entry?, kind: CalendarTrackerKind) -> String {
        guard let entry else { return "–" }
        if entry.state == .upcoming { return "Upcoming" }
        if kind == .goal { return duration(entry.minutes) }
        if entry.count > 1 || (entry.count > 0 && entry.state != .met) {
            let sessions = entry.count == 1 ? "session" : "sessions"
            return entry.state.label + " · " + "\(entry.count) " + sessions
        }
        return entry.state.label
    }

    func summary(_ entry: CalendarPeriod.Tracker.Entry) -> String {
        entry.summary.isEmpty && entry.state == .upcoming ? "Upcoming" : entry.summary
    }
}
