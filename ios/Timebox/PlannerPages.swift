import Foundation
import Observation
import TimeboxCore

/// Owned by one signed-in AccountPlanner. Keep navigation choices in memory
/// while reports, editors, pending writes and account data retain their own lifetimes.
@MainActor @Observable
final class PlannerPages {
    struct Battle {
        var project: Int?
        var column = BattleColumn.todo
        var search = ""
        var filter = TaskFilter()

        mutating func reconcile(projects: [JSON], resolve: (Int) -> Int, hideCompleted: Bool) {
            if hideCompleted && column == .completed { column = .todo }
            guard let project, project != 0 else { return }
            let id = resolve(project)
            self.project = projects.contains { $0.id == id } ? id : nil
        }
    }

    struct Trends {
        var period = "week"
        var anchor: Date?
        var start: Date?
        var end: Date?
        var expanded: Set<String> = []
    }

    @MainActor @Observable
    final class History {
        var pending = false
        var source = ""
        var status = ""
        var order = "newest"
        var expanded = Set<Int>()
        var historyExpanded = false
    }

    var selection = Destination.day
    var battle = Battle()
    var day = Date.now
    var linkedDay = Date.now
    var assistantAnchor: Date?
    var calendar = CalendarSelection()
    var trends = Trends()
    var appActivity = AppActivitySelection()
    var habitsWeek: Date?
    var goalsWeek: Date?
    var recurringStatus = "active"
    var recurringSearch = ""
    var typeQuery = ""
    var collapsedTypeIDs: Set<Int> = []
    let history = History()

    private var backgroundDay: String?

    func selectShortcut(_ target: Destination, clock: ReportingClock) {
        guard target != selection else { return }
        if target == .day { day = clock.now }
        selection = target
    }

    func background(clock: ReportingClock) {
        backgroundDay = selection == .day ? clock.today : nil
    }

    func resume(clock: ReportingClock) {
        defer { backgroundDay = nil }
        if selection == .day, let backgroundDay, backgroundDay != clock.today {
            day = clock.now
        }
    }

    private var reportingZone: TimeZone?

    /// A branch may change in Task Types or during sync while Tasks is off screen.
    func updateTaskTypes(from previous: [JSON], to current: [JSON], resolve: (Int) -> Int) {
        if !battle.filter.paths.isEmpty {
            battle.filter.followRenames(from: previous, to: current, resolve: resolve)
        }
        if !collapsedTypeIDs.isEmpty {
            collapsedTypeIDs = Set(collapsedTypeIDs.map(resolve)).intersection(current.map(\.id))
        }
    }

    /// Paging selects civil dates. Keep a selected Monday on Monday if the
    /// account changes its Reporting Time Zone while another page is open.
    func useReportingZone(_ zone: TimeZone) {
        let previous = reportingZone
        reportingZone = zone
        guard let previous, previous != zone else { return }
        let source = ReportingClock(timeZone: previous)
        let target = DayAxis(clock: ReportingClock(timeZone: zone))
        func convert(_ date: Date?) -> Date? {
            date.flatMap { target.calendarDate(source.dateKey(for: $0)) }
        }
        day = convert(day) ?? day
        linkedDay = convert(linkedDay) ?? linkedDay
        assistantAnchor = convert(assistantAnchor)
        calendar.date = convert(calendar.date)
        appActivity.date = convert(appActivity.date)
        trends.anchor = convert(trends.anchor)
        trends.start = convert(trends.start)
        trends.end = convert(trends.end)
        habitsWeek = convert(habitsWeek)
        goalsWeek = convert(goalsWeek)
    }
}
