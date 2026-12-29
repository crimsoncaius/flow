import Foundation
import Testing
import TimeboxCore
@testable import Timebox

struct PerformedExerciseHistoryTests {
    @Test func usesOnlyConfirmedSetsForTheExactExerciseAcrossWorkouts() {
        let working: JSON = ["id": "working", "kind": "working", "done": true, "weight": "70", "reps": 10]
        let warmUp: JSON = ["id": "warm-up", "kind": "warm-up", "done": true, "weight": "40", "reps": 10]
        let planned: JSON = ["id": "planned", "kind": "working", "done": false, "weight": "100", "reps": 10]
        var active = workout("active", day: 4, sets: [working])
        active["status"] = "active"
        let snapshot = WorkoutSnapshot(fields: ["timezone": "Asia/Singapore", "workouts": [
            "push": workout("push", day: 2, sets: [planned]),
            "hotel": workout("hotel", day: 1, sets: [warmUp]),
            "improvised": workout("improvised", day: 3, sets: [working, planned]),
            "alternate": workout("alternate", day: 4, exercise: "incline-bench", sets: [working]),
            "active": active
        ]])

        let entries = snapshot.performedExerciseDays("bench")

        #expect(entries.map(\.workout.id) == ["active", "improvised", "hotel"])
        #expect(entries.map { $0.exercise.sets.map(\.id) } == [["working"], ["working"], ["warm-up"]])
        #expect(entries.last?.exercise.workingSets.isEmpty == true)
        #expect(snapshot.performedExerciseDays("missing").isEmpty)
    }

    @Test func usesReportingZoneAndFallsBackToWorkoutDateForBackfilledSets() {
        let sets: [JSON] = [
            ["id": "first", "done": true, "completed": "2026-12-01T15:55:00Z"],
            ["id": "second", "done": true, "completed": "2026-12-01T16:05:00Z"],
            ["id": "backfilled", "done": true, "completed": "2026-12-03T10:00:00Z"]
        ]
        var session = workout("late", day: 1, sets: sets)
        session["intervals"] = [["start": "2026-12-01T15:45:00Z", "end": "2026-12-01T16:15:00Z"]]
        let snapshot = WorkoutSnapshot(fields: ["timezone": "Asia/Singapore", "workouts": ["late": session]])

        let entries = snapshot.performedExerciseDays("bench")

        #expect(entries.map { snapshot.calendar.component(.day, from: $0.date) } == [2, 1])
        #expect(entries.map { $0.exercise.sets.map(\.id) } == [["second"], ["first", "backfilled"]])
    }

    private func workout(_ id: String, day: Int, exercise: String = "bench", sets: [JSON]) -> JSON {
        ["id": .string(id), "name": .string(id), "status": "finished", "start": .string("2026-12-0\(day)T10:00:00Z"),
         "exercises": [["id": .string(exercise), "sets": .array(sets)]]]
    }
}
