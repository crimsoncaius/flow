import Foundation
import Testing
@testable import TimeboxCore

@Test func calendarPeriodUsesCivilDaysAndMondayBasedWeeks() throws {
    let dates = InsightDates(ReportingClock(timeZone: try #require(TimeZone(identifier: "America/New_York"))))
    let sunday = try #require(dates.date("2026-03-08"))
    let week = CalendarMode.week.bounds(containing: sunday, dates: dates)
    let month = CalendarMode.month.bounds(containing: sunday, dates: dates)
    #expect(dates.key(week.lowerBound) == "2026-03-02")
    #expect(dates.key(week.upperBound) == "2026-03-08")
    #expect(dates.key(month.lowerBound) == "2026-03-01")
    #expect(dates.key(month.upperBound) == "2026-03-31")
}

@Test func calendarPeriodPreservesPartialHabitsAndMatchingActualBlocks() throws {
    let payload = Data("""
    {
        "today":"2026-12-28","start":"2026-12-28","end":"2027-01-03",
        "days":[{
            "date":"2026-12-28","completed":["Review notes"],
            "planned":[{"id":1,"name":"Planned study","start_minute":0,"end_minute":60,"minutes":60,"goal_ids":[]}],
            "actual":[
                {"id":2,"name":"Read","start_minute":0,"end_minute":28.5,"minutes":28.5,"goal_ids":["goal:8","goal:9"]},
                {"id":3,"name":"Write","start_minute":1410,"end_minute":1440,"minutes":30,"goal_ids":["goal:9"]}
            ]
        }],
        "trackers":[{
            "id":"habit:6","kind":"habit","name":"Stretch","cadence":"weekly",
            "days":{"2026-12-28":{"state":"open","count":1,"minutes":0,"summary":"1 / 3 sessions","progress":0.333}}
        }]
    }
    """.utf8)
    let period = try #require(CalendarPeriod(JSONDecoder().decode(JSON.self, from: payload)))
    let day = try #require(period.days["2026-12-28"])
    let last = try #require(day.actual.last)
    let tracker = try #require(period.trackers.first)
    let entry = try #require(tracker.days["2026-12-28"])
    #expect(day.completed == ["Review notes"])
    #expect(day.planned.first?.startMinute == 0)
    #expect(last.endMinute == 1440)
    #expect(day.contributions(to: "goal:8").map(\.minutes) == [28.5])
    #expect(day.contributions(to: "goal:9").map(\.minutes) == [28.5, 30])
    #expect(entry.state == .open)
    #expect(entry.count == 1)
    #expect(entry.summary == "1 / 3 sessions")
    #expect(tracker.days["2026-12-29"] == nil)
}

@Test func calendarTrackerChoicesInitializeKindsIndependentlyAndPreserveExplicitEmpty() throws {
    func period(_ trackers: [JSON]) throws -> CalendarPeriod {
        try #require(CalendarPeriod(["today": "2026-12-28", "start": "2026-12-01", "end": "2026-12-31",
                                     "days": [], "trackers": .array(trackers)]))
    }
    let habits: [JSON] = [["id": "habit:1", "kind": "habit", "name": "Read"],
                          ["id": "habit:2", "kind": "habit", "name": "Run"],
                          ["id": "habit:3", "kind": "habit", "name": "Stretch"]]
    let goals: [JSON] = [["id": "goal:8", "kind": "goal", "name": "Study"]]
    var choices = CalendarTrackerChoices()
    try #expect(!choices.initialize(from: period([])))
    try #expect(choices.initialize(from: period(habits)))
    #expect(choices.ids(.habit) == ["habit:1", "habit:2"])
    choices.set([], for: .habit)
    let data = try JSONEncoder().encode(choices)
    var restored = try JSONDecoder().decode(CalendarTrackerChoices.self, from: data)
    try #expect(restored.initialize(from: period(habits + goals)))
    #expect(restored.ids(.habit).isEmpty)
    #expect(restored.ids(.goal) == ["goal:8"])
    try #expect(!restored.initialize(from: period(habits + goals)))
}
