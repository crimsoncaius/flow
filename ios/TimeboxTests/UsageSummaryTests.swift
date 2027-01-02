import Foundation
import Testing
import TimeboxCore
@testable import Timebox

struct UsageSummaryTests {
    @Test func nowLineBelongsToOnlyOneComparisonDayAtMidnight() {
        let start = Date(timeIntervalSince1970: 0)
        let day = DateInterval(start: start, duration: 86400)
        #expect(DayNowLine.position(at: start, in: day, hour: 96) == 0)
        #expect(DayNowLine.position(at: start.addingTimeInterval(5400), in: day, hour: 96) == 144)
        #expect(DayNowLine.position(at: day.end, in: day, hour: 96) == nil)
        #expect(DayNowLine.position(at: start.addingTimeInterval(-1), in: day, hour: 96) == nil)
    }

    @Test func comparisonScrollsAcrossLocalMidnightsAndStopsAtToday() throws {
        let clock = ReportingClock(timeZone: try #require(TimeZone(identifier: "America/New_York")))
        let axis = DayAxis(clock: clock)
        let date = try #require(axis.calendarDate("2026-03-08"))
        let today = axis.shift(date, by: 1)
        let windows = ActivityComparison.windows(axis: axis, center: date, today: today, continuous: true)
        #expect(windows.map(\.duration) == [86400, 82800, 86400])
        #expect(windows[0].end == date)
        #expect(windows[1].end == today)
        #expect(ActivityComparison.windows(axis: axis, center: today, today: today, continuous: true) == Array(windows.suffix(2)))
        #expect(ActivityComparison.windows(axis: axis, center: date, today: today, continuous: false) == [windows[1]])
    }

    @Test func comparisonClipsRecordingsToSelectedDayAndStopsAtNow() throws {
        let clock = ReportingClock(timeZone: .gmt)
        let axis = DayAxis(clock: clock)
        let date = try #require(axis.calendarDate("2026-12-30"))
        let day = clock.dayInterval(containing: date)
        let rows: [JSON] = [
            ["id": 1, "start_at": "2026-12-29T23:30:00Z", "end_at": "2026-12-30T00:30:00Z"],
            ["id": 2, "start_at": "2026-12-30T09:00:00Z"],
            ["id": 3, "start_at": "2026-12-29T21:00:00Z", "end_at": "2026-12-30T00:00:00Z"]
        ]
        let items = ActivityComparison.recordings(rows, in: day, now: date.addingTimeInterval(36000), axis: axis)
        #expect(items.map(\.interval.duration) == [1800, 3600])
        #expect(items.first?.interval.start == date)
    }

    @Test func timeboxVariantsNeverContributeToReportsOrGapEvidence() {
        let start = Date(timeIntervalSince1970: 0)
        let hour = DateInterval(start: start, duration: 3600)
        var summary = UsageSummary<String>(window: hour, excludedTokens: ["known-token"])
        for id in ["com.caiuschew.flow", "com.timebox.ios", "com.timebox.ios.dev", "com.timebox.ios.review"] {
            summary.record("token-\(id)", bundleID: id, at: start, duration: 120, pickups: 2)
            summary.record("token-\(id)", at: start, duration: 60, pickups: 1)
        }
        summary.record("known-token", at: start, duration: 100, pickups: 1)
        #expect(summary.total == 0)
        #expect(summary.apps.isEmpty && summary.pickups.isEmpty && summary.buckets.isEmpty)
        #expect(summary.history == [[:]])

        // No name or prefix guessing, and opaque third-party apps remain visible.
        summary.record("Timebox", bundleID: "com.timebox.ios.other", at: start, duration: 40, pickups: 1)
        summary.record("unknown", at: start, duration: 20, pickups: 3)
        #expect(summary.apps == ["Timebox": 40, "unknown": 20])
        #expect(summary.total == 60)
        #expect(summary.pickups == ["Timebox": 1, "unknown": 3])
        #expect(summary.buckets[start] == summary.apps)
    }

    @Test func usefulAppleAppsAndSimilarNamesStillCount() {
        let start = Date(timeIntervalSince1970: 0)
        var summary = UsageSummary<String>(window: DateInterval(start: start, duration: 3600))
        let included = [
            "com.apple.camera", "com.apple.Maps", "com.apple.mobilephone", "com.apple.mobileslideshow",
            "com.apple.Preferences.extra", "com.apple.springboard.helper", "org.example.Spotlight"
        ]
        for id in included { summary.record(id, bundleID: id, at: start, duration: 60, pickups: 1) }
        summary.record("Settings", at: start, duration: 60, pickups: 1)
        #expect(Set(summary.apps.keys) == Set(included + ["Settings"]))
        #expect(summary.total == 480)
        #expect(summary.pickups.values.reduce(0, +) == 8)
        #expect(summary.buckets[start] == summary.apps)
    }

    @Test(arguments: [
        "com.caiuschew.flow", "com.timebox.ios", "com.apple.Preferences", "com.apple.springboard", "com.apple.Spotlight",
        "com.apple.SleepLockScreen", "com.apple.UIKit.OverlayUI"
    ])
    func excludedAppsAlsoLoseEarlierAndLaterOpaqueSegments(bundleID: String) {
        let calendar = ReportingClock(timeZone: .gmt).calendar
        let week = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 7 * 86400)
        var summary = UsageSummary<String>(window: week, calendar: calendar)
        let today = summary.interval.start
        summary.record("excluded", at: week.start, duration: 400)
        summary.record("excluded", at: today, duration: 100, pickups: 1)
        summary.record("excluded", at: today.addingTimeInterval(3600), duration: 90)
        summary.record("other", at: today, duration: 300, pickups: 2)
        summary.record("excluded", bundleID: bundleID, at: today.addingTimeInterval(7200), duration: 90)
        summary.record("excluded", at: today.addingTimeInterval(10800), duration: 300, pickups: 3)
        #expect(summary.dailyTotals(for: nil) == [nil, nil, nil, nil, nil, nil, 300])
        #expect(summary.buckets == [today: ["other": 300]])
        #expect(summary.pickups == ["other": 2])
        #expect(summary.apps == ["other": 300])
    }

    @Test func reportSeparatesTheSelectedDayFromItsWeeklyHistory() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let clock = ReportingClock(timeZone: zone)
        let start = try #require(DayAxis(clock: clock).calendarDate("2026-11-01"))
        let day = clock.dayInterval(containing: start)
        let week = UsageWindow.reportWindow(day: day, calendar: clock.calendar)
        var summary = UsageSummary<String>(window: week, calendar: clock.calendar)
        #expect(summary.days.count == 7)
        #expect(summary.interval == day)
        #expect(summary.hourStarts.count == 25)
        summary.record("A", at: week.start, duration: 100)
        summary.record("A", at: start.addingTimeInterval(3600), duration: 30, pickups: 1)
        summary.record("A", at: start.addingTimeInterval(7200), duration: 150, pickups: 2)
        summary.record("B", at: start.addingTimeInterval(7200), duration: 45)
        summary.record("C", at: start, duration: 0)
        summary.record("D", at: day.end, duration: 90)
        #expect(summary.apps == ["A": 180, "B": 45])
        #expect(summary.pickups["A"] == 3)
        #expect(summary.history.first == ["A": 100])
        #expect(summary.history.last == summary.apps)
        #expect(summary.dailyTotals(for: nil) == [100, nil, nil, nil, nil, nil, 225])
        #expect(summary.dailyTotals(for: "B") == [0, nil, nil, nil, nil, nil, 45])
        #expect(summary.total == 225)
        #expect(summary.buckets[summary.hourStarts[1]] == ["A": 30])
        #expect(summary.buckets[summary.hourStarts[2]] == ["A": 150, "B": 45])
        let timeline = try #require(UsageTimelineLayout(summary: summary, zoom: 1))
        #expect(timeline.hours.map(\.interval.start) == [summary.hourStarts[1], summary.hourStarts[2]])
        #expect(timeline.hours.map(\.offset) == [0, 240])
        #expect(timeline.hours.map { UsageWindow.hourLabel($0.interval.start, calendar: clock.calendar) } == ["01:00", "01:00²"])
        let secondHour = UsageWindow.hour(at: start.addingTimeInterval(7500), in: day)
        #expect(secondHour.start == summary.hourStarts[2])
        #expect(secondHour.end == summary.hourStarts[3])
        #expect(UsageSummary<String>.duration(30) == "<1m")
        #expect(UsageSummary<String>.duration(3690) == "1h 1m")
    }

    @Test func timelineIncludesOnlyTheElapsedHoursBetweenFirstAndLastUsage() throws {
        let calendar = ReportingClock(timeZone: .gmt).calendar
        let day = Date(timeIntervalSince1970: 0)
        func at(_ hour: Int) -> Date { day.addingTimeInterval(Double(hour) * 3600) }
        var summary = UsageSummary<String>(window: DateInterval(start: day, end: at(24)), calendar: calendar)
        summary.record("Maps", at: at(23).addingTimeInterval(720), duration: 90)
        summary.record("Clock", at: at(23).addingTimeInterval(900), duration: 30)
        summary.record("Photos", at: at(21).addingTimeInterval(300), duration: 1920)
        summary.record("Phone", at: at(10), duration: 120)

        let layout = try #require(UsageTimelineLayout(summary: summary, zoom: 1))
        #expect(layout.interval == DateInterval(start: at(10), end: at(24)))
        #expect(layout.height == 14 * 240)
        #expect(layout.hours.map(\.id) == (10...23).map(at))
        #expect(layout.hours.filter { $0.entries.isEmpty }.count == 11)
        #expect(layout.hours.filter(\.isGapStart).map(\.id) == [at(11), at(22)])
        let mixed = try #require(layout.hours.last)
        #expect(mixed.entries.map(\.key) == ["Maps", "Clock"])
        #expect(mixed.entries.map(\.value) == [90, 30])
        #expect(mixed.height == 240)
        #expect(mixed.usageHeight == 8)
        #expect(mixed.density == .compact)
        let long = try #require(layout.hours.first { $0.id == at(21) })
        #expect(long.offset == 11 * 240)
        #expect(long.usageHeight == 16 * mixed.usageHeight)
        #expect(long.density == .detailed)
        let oldest = try #require(layout.hours.first)
        #expect(oldest.offset == 0)
        #expect(mixed.offset == 13 * 240)
    }

    @Test func shortChecksStayProportionalAndRevealDetailsWithZoom() throws {
        let start = Date(timeIntervalSince1970: 0)
        var summary = UsageSummary<String>(window: DateInterval(start: start, duration: 7200))
        #expect(UsageTimelineLayout(summary: summary, zoom: 1) == nil)
        summary.record("Clock", at: start.addingTimeInterval(3000), duration: 15)
        summary.record("Maps", at: start.addingTimeInterval(3620), duration: 30)

        let standard = try #require(UsageTimelineLayout(summary: summary, zoom: 1))
        #expect(standard.hours.map(\.usageHeight) == [1, 2])
        #expect(standard.hours.allSatisfy { $0.density == .marker })
        let minimum = try #require(UsageTimelineLayout(summary: summary, zoom: 0.25))
        #expect(minimum.hours.map(\.usageHeight) == [0.5, 1])
        #expect(minimum.hours.map(\.height) == [120, 120])
        let maximum = try #require(UsageTimelineLayout(summary: summary, zoom: 15))
        #expect(maximum.hours.map(\.usageHeight) == [12, 24])
        #expect(maximum.hours.allSatisfy { $0.density == .compact })
        #expect(maximum.hours.map(\.height) == [2880, 2880])
    }

    @Test func zoomKeepsTheSameElapsedTimeUnderTheViewportAnchor() throws {
        let start = Date(timeIntervalSince1970: 0)
        var summary = UsageSummary<String>(window: DateInterval(start: start, duration: 10_800))
        summary.record("Clock", at: start, duration: 15)
        summary.record("Maps", at: start.addingTimeInterval(7200), duration: 1200)

        let standard = try #require(UsageTimelineLayout(summary: summary, zoom: 1))
        let focus = standard.elapsedTime(at: 180 + 120)
        #expect(focus == 4500)
        let zoomed = try #require(UsageTimelineLayout(summary: summary, zoom: 2))
        #expect(zoomed.scrollOffset(keeping: focus, at: 120, viewportHeight: 480) == 480)
        #expect(zoomed.scrollOffset(keeping: 0, at: 120, viewportHeight: 480) == 0)
        #expect(zoomed.scrollOffset(keeping: 10_800, at: 120, viewportHeight: 480) == 960)
        #expect(standard.scrollOffset(keeping: focus, at: 120, viewportHeight: 730) == 0)
    }

    @Test func reportingZoneAndClockChangesKeepTheDayAligned() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let clock = ReportingClock(timeZone: zone)
        let start = try #require(DayAxis(clock: clock).calendarDate("2026-03-08"))
        let day = clock.dayInterval(containing: start)
        let other = ReportingClock(timeZone: try #require(TimeZone(identifier: "Asia/Singapore")))
        #expect(UsageWindow.reportWindow(day: day, calendar: other.calendar) == day)
        let summary = UsageSummary<String>(window: day)
        #expect(summary.hourStarts.count == 23)
        #expect(summary.hourStarts.last == day.end.addingTimeInterval(-3600))
    }

    @Test func gapEvidenceUsesTheSurroundingHoursOnly() {
        let start = Date(timeIntervalSince1970: 0)
        let gap = DateInterval(start: start.addingTimeInterval(1800), duration: 1800)
        let utc = ReportingClock(timeZone: .gmt).calendar
        #expect(UsageWindow.surroundingHours(gap, calendar: utc) == DateInterval(start: start, duration: 3600))
        let extended = DateInterval(start: gap.start, duration: 1801)
        #expect(UsageWindow.surroundingHours(extended, calendar: utc) == DateInterval(start: start, duration: 7200))
    }

    @Test func overviewStartsOnTodayAndFutureDatesCannotBeSelected() {
        let clock = ReportingClock(timeZone: .gmt) { Date(timeIntervalSince1970: 86400) }
        var selection = AppActivitySelection()
        #expect(selection.tab == .overview)
        #expect(selection.date == nil)
        selection.select(Date(timeIntervalSince1970: 123), clock: clock)
        #expect(selection.date == Date(timeIntervalSince1970: 0))
        selection.select(Date(timeIntervalSince1970: 172800), clock: clock)
        #expect(selection.date == nil)
    }
}
