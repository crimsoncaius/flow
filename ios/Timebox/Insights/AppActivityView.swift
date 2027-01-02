import DeviceActivity
import FamilyControls
import SwiftUI
import TimeboxCore

struct AppActivitySelection {
    enum Tab: String, CaseIterable {
        case overview = "Overview", timeline = "Timeline", apps = "Apps"

        var surface: UsageSurface {
            switch self {
            case .overview: .overview
            case .timeline: .timeline
            case .apps: .apps
            }
        }
    }

    var tab = Tab.overview
    var date: Date?

    mutating func select(_ newDate: Date, clock: ReportingClock) {
        let today = clock.calendar.startOfDay(for: clock.now)
        date = newDate < today ? clock.calendar.startOfDay(for: newDate) : nil
    }
}

extension AuthorizationStatus {
    var allowsAppActivity: Bool {
        if #available(iOS 26.4, *), self == .approvedWithDataAccess { return true }
        return self == .approved
    }
}

/// The host knows only the picker tokens. All reported apps and durations stay in the extension.
struct ScreenTimeReport: View {
    let surface: UsageSurface
    let interval: DateInterval

    var body: some View {
        if let tokens = appExclusions.tokens {
            let context = surface.reportContext(customized: !tokens.isEmpty)
            DeviceActivityReport(.init(context), filter: DeviceActivityFilter(
                segment: .hourly(during: interval), devices: .init([.iPhone])
            ))
            .id(interval)
            .id(surface)
            .id(tokens)
            .privacySensitive()
        } else if surface != .lane && surface != .total {
            Text("Couldn’t load excluded apps. Reopen App Activity and try again.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct AppActivityView: View {
    let clock: ReportingClock
    let tracking: TrackingStore?
    @Binding var selection: AppActivitySelection
    let customize: () -> Void

    @ObservedObject private var authorization = AuthorizationCenter.shared
    @State private var requesting = false
    @State private var failed = false
    @State private var settings = false
    @State private var editingExclusions = false
    @State private var pendingCustomize = false
    private var axis: DayAxis { DayAxis(clock: clock) }
    private var today: Date { axis.day(clock.now) }
    private var date: Date { min(selection.date ?? today, today) }
    private var day: DateInterval { clock.dayInterval(containing: date) }
    private var approved: Bool { authorization.authorizationStatus.allowsAppActivity }

    var body: some View {
        VStack(spacing: 0) {
            TimeboxTopBar("App Activity") {
                Button { settings = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 19, weight: .semibold))
                        .frame(width: 44, height: 44).foregroundStyle(Color.muted).contentShape(Circle())
                }
                .accessibilityLabel("App Activity settings").accessibilityIdentifier("appActivity.settings")
            }
            if approved { activity } else { permission }
        }
        .background(Color.paper)
        .navigationTitle("App Activity").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $settings, onDismiss: {
            if pendingCustomize { pendingCustomize = false; customize() }
        }) {
            NavigationStack {
                Form {
                    Section {
                        AppActivityDayToggle(title: "Show apps in Day")
                    } footer: {
                        Text("See hourly app usage beside Planned and Actual. Only time you log counts as recorded time.")
                    }
                    ExcludedAppsSetting(editing: $editingExclusions)
                    Section {
                        Button("Customize shortcuts") {
                            pendingCustomize = true
                            settings = false
                        }
                        LabeledContent("Screen Time access", value: approved ? "Allowed" : "Off")
                    } footer: {
                        Text("Excludes Flowbox, Settings and system navigation when identifiable. Manage access in Settings → Screen Time. Your iPhone controls how much history is available. Flowbox doesn’t store or sync it.")
                    }
                }
                .navigationTitle("App Activity").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { settings = false } }
            }
            .presentationDetents([.height(520), .large])
            .sheet(isPresented: $editingExclusions) { ExcludedAppsEditor() }
        }
    }

    private var permission: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("See time spent in other apps and your busiest hours. Usage stays on this device and won’t change your recorded time.")
                Text("Allow Screen Time access for Flowbox to view your report.").foregroundStyle(Color.muted)
                if failed || authorization.authorizationStatus == .denied {
                    Text("Couldn’t load activity. Check Screen Time access in Settings and try again.")
                        .foregroundStyle(Color.error)
                }
                Button("View app usage") {
                    requesting = true
                    Task {
                        defer { requesting = false }
                        do {
                            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
                            failed = !approved
                        } catch { failed = true }
                    }
                }
                .buttonStyle(TimeboxPrimaryButton(fullWidth: true)).disabled(requesting)
                .accessibilityIdentifier("appActivity.request")
            }
            .font(.timeboxBody(14)).foregroundStyle(Color.ink)
            .padding(.horizontal, 20).padding(.top, 12)
        }
    }

    @ViewBuilder private var activity: some View {
        Picker("Report", selection: $selection.tab) {
            ForEach(AppActivitySelection.Tab.allCases, id: \.self) { Text($0.rawValue) }
        }
        .pickerStyle(.segmented).padding(.horizontal, 16)
        .accessibilityIdentifier("appActivity.tabs")
        ActivityDateNavigator(clock: clock, selection: $selection)
        ScreenTimeReport(surface: selection.tab.surface, interval: UsageWindow.reportWindow(day: day))
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 20)
        if let tracking, selection.tab == .timeline {
            TrackingStatus(store: tracking).padding(.horizontal, 20)
        }
        HStack {
            if let tracking, selection.tab == .timeline, !tracking.gaps(on: date).isEmpty {
                Menu("Review gaps", systemImage: "clock.badge.plus") {
                    ForEach(tracking.gaps(on: date), id: \.start) { gap in
                        Button(axis.range(gap)) { tracking.showGap(gap, at: gap.start) }
                    }
                }.disabled(!tracking.ready).accessibilityIdentifier("appActivity.gaps")
                Spacer()
            }
            if let tracking {
                NavigationLink {
                    ComparisonScreen(clock: clock, tracking: tracking, selection: $selection)
                } label: {
                    Label("Compare with Actual", systemImage: "rectangle.split.2x1")
                }
                .accessibilityIdentifier("appActivity.compare")
            }
        }
        .font(.timeboxBody(13.5, weight: .medium)).tint(Color.planned)
        .padding(.horizontal, 20).frame(minHeight: 44)
    }

}

private struct ComparisonScreen: View {
    let clock: ReportingClock
    let tracking: TrackingStore
    @Binding var selection: AppActivitySelection
    @ObservedObject private var authorization = AuthorizationCenter.shared

    @AppStorage("appActivity.continuous") private var continuous = true
    @State private var jump = 0
    @State private var displayOpen = false

    var body: some View {
        VStack(spacing: 0) {
            ActivityDateNavigator(clock: clock, selection: $selection, onJump: { jump += 1 })
            if authorization.authorizationStatus.allowsAppActivity {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    let day = clock.dayInterval(containing: min(selection.date ?? clock.now, clock.now))
                    ActivityComparison(axis: DayAxis(clock: clock), day: day,
                                       records: tracking.records, now: tracking.now, continuous: continuous) {
                        selection.select($0, clock: clock)
                    }
                    .id(jump)
                }
            } else {
                Text("Allow Screen Time access in Settings and try again.")
                Spacer()
            }
        }
        .background(Color.paper)
        .navigationTitle("Compare with Actual")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { displayOpen = true } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Display settings")
                .accessibilityIdentifier("appActivity.display")
            }
        }
        .sheet(isPresented: $displayOpen) {
            DisplaySettingsSheet(height: 240) {
                displayToggle("Continuous scrolling", icon: "arrow.up.arrow.down", value: $continuous)
                    .accessibilityIdentifier("appActivity.continuous")
            }
        }
    }
}

private struct ActivityDateNavigator: View {
    let clock: ReportingClock
    @Binding var selection: AppActivitySelection
    var onJump: () -> Void = {}
    @State private var choosingDay = false
    private var axis: DayAxis { DayAxis(clock: clock) }
    private var today: Date { axis.day(clock.now) }
    private var date: Date { min(selection.date ?? today, today) }
    private var day: DateInterval { clock.dayInterval(containing: date) }

    var body: some View {
        HStack(spacing: 4) {
            shift(-1)
            Button { choosingDay = true } label: {
                HStack(spacing: 6) {
                    Text(dayTitle).font(.timeboxBody(13.5, weight: .medium))
                    Image(systemName: "chevron.down").font(.caption2)
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("appActivity.date")
            shift(1).disabled(date == today)
        }
        .buttonStyle(.plain).padding(.vertical, 4)
        .sheet(isPresented: $choosingDay) {
            TimeboxDatePickerSheet(kicker: "App Activity", initial: date, clock: clock,
                                   maxDay: CalendarDay(today, clock: clock),
                                   picks: DatePickerCalendar.recentPicks(today: CalendarDay(today, clock: clock))) {
                selection.select($0.start(in: clock), clock: clock)
                onJump()
            }
        }
        if Calendar.current.dateInterval(of: .day, for: date) != day {
            Text("Reporting day in \(axis.zone.identifier). Hours shown in iPhone time.")
                .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 16)
        }
    }

    private var dayTitle: String {
        let dates = InsightDates(clock)
        if date == today { return "Today, " + dates.label(date, "d MMM") }
        if date == axis.shift(today, by: -1) { return "Yesterday, " + dates.label(date, "d MMM") }
        return dates.rangeTitle(date, date, period: "day")
    }

    private func shift(_ days: Int) -> some View {
        Button {
            selection.select(axis.shift(date, by: days), clock: clock)
            onJump()
        } label: {
            Image(systemName: days < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(days < 0 ? "Previous day" : "Next day")
    }
}

struct AppActivityDayToggle: View {
    let title: String
    @AppStorage("day.showAppActivity") private var enabled = false
    @ObservedObject private var authorization = AuthorizationCenter.shared
    @State private var requesting = false
    @State private var failed = false

    init(title: String = "App Activity") {
        self.title = title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { enabled && authorization.authorizationStatus.allowsAppActivity },
                set: { on in
                    if !on || authorization.authorizationStatus.allowsAppActivity { enabled = on; return }
                    requesting = true
                    Task {
                        defer { requesting = false }
                        try? await AuthorizationCenter.shared.requestAuthorization(for: .individual)
                        enabled = authorization.authorizationStatus.allowsAppActivity
                        failed = !enabled
                    }
                }
            )) {
                HStack(spacing: 14) {
                    TimeboxIcon(.appActivity, size: 21).foregroundStyle(Color.muted)
                    Text(title)
                }
            }
            .tint(Color.planned).disabled(requesting)
            .accessibilityIdentifier("day.showAppActivity")
            if failed && !authorization.authorizationStatus.allowsAppActivity {
                Text("Allow Screen Time access in Settings and try again.")
                    .font(.footnote).foregroundStyle(Color.error)
            }
        }
    }
}

struct AppActivityEvidence: View {
    let interval: DateInterval
    let axis: DayAxis
    @ObservedObject private var authorization = AuthorizationCenter.shared

    var body: some View {
        if authorization.authorizationStatus.allowsAppActivity {
            let hours = UsageWindow.surroundingHours(interval)
            VStack(alignment: .leading, spacing: 6) {
                Text("App Activity").font(.timeboxBody(13.5, weight: .medium))
                Text("Hourly totals for \(axis.range(hours)). Usage can include time outside this block.")
                    .font(.timeboxBody(12)).foregroundStyle(Color.muted)
                ScreenTimeReport(surface: .evidence, interval: hours).frame(height: 92)
            }
            .padding(12).background(Color.card, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// Screen Time draws the right column in its own process. The host supplies only the time axis.
struct ActivityComparison: View {
    let axis: DayAxis
    let day: DateInterval
    let records: [JSON]
    let now: Date
    let continuous: Bool
    let onReadingDate: (Date) -> Void
    @State private var center: Date?
    @State private var scroll = ScrollPosition(edge: .top)
    // Keep the clock position across window changes without redrawing the reports on every pixel.
    private final class Offset {
        var top: Date?
        var height: CGFloat = 0
        var lastPinch: ContinuousClock.Instant?
    }
    @State private var scale = 1.0
    @State private var pinch: (scale: Double, instant: Date)?
    @State private var offset = Offset()
    @State private var interacting = false
    @State private var selectedHour: Date?

    nonisolated static func windows(axis: DayAxis, center: Date, today: Date, continuous: Bool) -> [DateInterval] {
        let dates = continuous ? axis.neighbors(center) : [center]
        return dates.filter { $0 <= today }.map { axis.clock.dayInterval(containing: $0) }
    }
    private var hour: CGFloat { DayViewport.defaultHour * scale }
    private let gutter: CGFloat = 46

    nonisolated static func recordings(_ records: [JSON], in day: DateInterval, now: Date, axis: DayAxis) -> [DayItem] {
        records.compactMap { row -> DayItem? in
            guard let item = DayItem.recording(row, now: now, axis: axis),
                  let span = item.interval.intersection(with: day), span.duration > 0 else { return nil }
            return DayItem(kind: .actual, record: row, sourceDate: item.sourceDate, interval: span)
        }.sorted { $0.interval.start < $1.interval.start }
    }

    var body: some View {
        let items = Self.recordings(records, in: day, now: now, axis: axis)
        let total = items.reduce(0.0) { $0 + $1.interval.duration }
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Color.clear.frame(width: gutter, height: 1)
                VStack(spacing: 2) {
                    Text("ACTUAL")
                    Text(DayAxis.length(total)).font(.timeboxBody(13, weight: .medium))
                }.foregroundStyle(Color.actual).frame(maxWidth: .infinity)
                VStack(spacing: 2) {
                    Text("APPS")
                    ScreenTimeReport(surface: .total, interval: day).frame(height: 16)
                }.foregroundStyle(Color.muted).frame(maxWidth: .infinity)
            }
            .font(.timeboxBody(10.5, weight: .medium)).tracking(0.94)
            timeline(items)
        }
        .padding(.horizontal, 12)
        .sheet(isPresented: Binding(get: { selectedHour != nil }, set: { if !$0 { selectedHour = nil } })) {
            if let selectedHour {
                let interval = UsageWindow.hour(at: selectedHour, in: axis.clock.dayInterval(containing: selectedHour))
                VStack(spacing: 16) {
                    Text(axis.range(interval)).font(.timeboxBody(14, weight: .medium))
                    ScreenTimeReport(surface: .evidence, interval: interval)
                }.padding(20).presentationDetents([.medium, .large])
            }
        }
    }

    private func timeline(_ items: [DayItem]) -> some View {
        let today = axis.day(now)
        let anchor = continuous ? center ?? day.start : day.start
        let windows = Self.windows(axis: axis, center: anchor, today: today, continuous: continuous)
        let first = windows.first?.start ?? day.start
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(windows, id: \.start) { window in
                    page(window)
                }
            }
        }
        .scrollPosition($scroll)
        .accessibilityIdentifier("appActivity.comparison")
        .scrollDisabled(pinch != nil)
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            guard let top = offset.top else { return }
            // Hold the clock at the reading line even if the pinch straddles midnight.
            if pinch == nil {
                pinch = (scale, top.addingTimeInterval(offset.height / 3 * 3600 / hour))
            }
            guard let pinch else { return }
            scale = DayViewport.zoom(pinch.scale * value.magnification)
            let viewport = DayViewport(axis: axis, selected: day.start, scale: scale, height: offset.height)
            let target = viewport.top(showing: pinch.instant)
            scroll.scrollTo(y: max(0, target.timeIntervalSince(first) * viewport.hour / 3600))
        }.onEnded { _ in
            offset.lastPinch = .now
            pinch = nil
        })
        .onChange(of: first) { _, origin in
            guard let top = offset.top else { return }
            scroll.scrollTo(y: max(0, top.timeIntervalSince(origin) * hour / 3600))
        }
        .onChange(of: continuous) { _, _ in center = day.start }
        .onScrollGeometryChange(for: CGSize.self) {
            CGSize(width: $0.contentOffset.y + $0.contentInsets.top, height: $0.containerSize.height)
        } action: { _, size in
            guard size.height > 0 else { return }
            offset.height = size.height
            if offset.top == nil {
                let opening = items.first?.interval.start ?? min(now, axis.gridTime(480, on: day.start))
                let target = day.start == today
                    ? DayViewport(axis: axis, selected: today, scale: scale, height: size.height).top(showing: now)
                    : max(day.start, opening.addingTimeInterval(-3600))
                offset.top = target
                scroll.scrollTo(y: target.timeIntervalSince(first) * hour / 3600)
                return
            }
            let visible = first.addingTimeInterval(size.width * 3600 / hour)
            offset.top = visible
            guard continuous, interacting, pinch == nil else { return }
            let reading = axis.day(visible.addingTimeInterval(size.height / 3 * 3600 / hour))
            if reading >= first, reading <= today, reading != day.start {
                onReadingDate(reading)
            }
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting {
                if center == nil { center = day.start }
                interacting = true
            } else if phase == .idle {
                interacting = false
                center = day.start
            }
        }
    }

    private func page(_ day: DateInterval) -> some View {
        let items = Self.recordings(records, in: day, now: now, axis: axis)
        return HStack(alignment: .top, spacing: 6) {
            Color.clear.frame(width: gutter)
            Color.actualSurface
            Color.card
        }
        .frame(height: day.duration * hour / 3600)
        .overlay(alignment: .topLeading) { rules(day) }
        .overlay {
            HStack(alignment: .top, spacing: 6) {
                Color.clear.frame(width: gutter)
                // Give each lane the same width as its background, even while the report is empty.
                Color.clear.overlay(alignment: .topLeading) {
                    ForEach(items) { item in
                        let height = item.interval.duration * hour / 3600
                        DayCard(item: item, axis: axis, interval: item.interval,
                                layout: DayCardLayout(height: height, editable: false),
                                dragging: false, planning: false)
                            .padding(.horizontal, 3)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(item.title), \(axis.spokenRange(item.interval, on: day.start))")
                            .offset(y: item.interval.start.timeIntervalSince(day.start) * hour / 3600)
                    }
                }
                Color.clear
                    .overlay { ScreenTimeReport(surface: .lane, interval: day).allowsHitTesting(false) }
                    .overlay {
                        Color.clear.contentShape(Rectangle()).onTapGesture { point in
                            guard pinch == nil else { return }
                            if let last = offset.lastPinch, last.duration(to: .now) < .milliseconds(180) { return }
                            let time = day.start.addingTimeInterval(point.y * 3600 / hour)
                            if time <= now { selectedHour = time }
                        }
                    }
            }
        }
        .overlay(alignment: .top) { if continuous { Color.muted.frame(height: 2) } }
        .overlay(alignment: .topLeading) {
            DayNowLine(now: now, window: day, hour: hour, leading: gutter + 6)
        }
    }

    private func rules(_ day: DateInterval) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<Int(ceil(day.duration / 3600)), id: \.self) { index in
                let tick = day.start.addingTimeInterval(Double(index) * 3600)
                Color.clear
                    .frame(height: min(hour, day.end.timeIntervalSince(tick) * hour / 3600))
                    .overlay(alignment: .top) { Color.grid.frame(height: 1) }
                    .overlay(alignment: .topLeading) {
                        Text(axis.label(tick)).font(.timeboxBody(11)).foregroundStyle(Color.muted).padding(.top, 3)
                    }
                    .id(index)
            }
        }
    }
}
