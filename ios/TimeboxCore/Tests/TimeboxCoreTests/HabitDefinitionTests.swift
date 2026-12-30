import Foundation
import Testing
@testable import TimeboxCore

struct HabitDefinitionTests {
    private let axis = DayAxis(clock: ReportingClock(
        timeZone: TimeZone(identifier: "UTC")!, now: { Date(timeIntervalSince1970: 1_767_225_600) }
    ))

    @Test func creationKeepsTheHabitScheduleIndependentOfTheTask() throws {
        let habit = try #require(HabitDefinition([
            "id": 2, "title": "Run", "mode": "quota", "frequency": "weekly",
            "quota_count": 3, "start_date": "2026-01-01"
        ], axis: axis))
        let task = RecurringLink(id: 17, title: "Jog daily")
        let body = HabitDefinition.body(rule: habit.rule, link: task, axis: axis)
        #expect(body == [
            "title": "Run", "mode": "quota", "frequency": "weekly", "interval": 1,
            "quota_count": 3, "start_date": "2026-01-01", "weekdays": [], "month_day": .null,
            "end_date": .null, "cycle_limit": .null, "linked_template_id": 17
        ])
        #expect(HabitDefinition.body(rule: habit.rule, link: nil, axis: axis).object["linked_template_id"] == JSON.null)
        #expect(HabitAssignment.existing(RecurringLink(id: 2, title: "Run")).fields == ["habit_id": 2])
        #expect(HabitAssignment.newHabit.fields == ["create_habit": true])
        #expect(HabitAssignment.off.fields == ["habit_id": .null])
    }

    @Test func mismatchComparesScheduledWeekdaysAndQuotaRequirements() {
        let monday = RecurringDraft(["frequency": "weekly", "weekdays": [0]], axis: axis)
        var mismatched = monday
        mismatched.weekdays = [2]
        #expect(!monday.cadenceMatches(mismatched, axis: axis))
        mismatched = monday
        mismatched.title = "Another title"
        #expect(monday.cadenceMatches(mismatched, axis: axis))
        let quota = RecurringDraft(["mode": "quota", "frequency": "weekly", "quota_count": 1], axis: axis)
        #expect(!quota.cadenceMatches(monday, axis: axis))
    }

    @Test func independentCheckoffRoutesToSignedHabitKey() throws {
        let row: JSON = ["habit_id": 7, "template_id": -7, "mode": "scheduled"]
        let action = try #require(HabitAction(series: row, day: [
            "date": "2026-01-01", "state": "open", "tickable": true
        ]))
        #expect(action.path == "habits/-7/days/2026-01-01")
        #expect(!action.remove)
    }
}
