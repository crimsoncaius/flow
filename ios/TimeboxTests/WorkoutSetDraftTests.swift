import Testing
import TimeboxCore
@testable import Timebox

struct WorkoutSetDraftTests {
    private let empty = WorkoutExercise(fields: ["id": "bench", "sets": []])
    private let previous = [10, 9, 8].map { reps in
        WorkoutSet(fields: ["weight": "70", "unit": "kg", "reps": .int(reps), "kind": "working", "done": true])
    }

    @Test func confirmsDraftsIndependentlyAndKeepsEditsUntilSaveSucceeds() throws {
        var drafts = WorkoutSetDrafts()
        var snapshot = WorkoutSnapshot(fields: ["workouts": [
            "current": ["id": "current", "status": "active", "exercises": [empty.fields]]
        ]])
        let initial = drafts.rows(for: empty, previous: previous, unit: "kg")
        var first = try #require(initial.first)
        #expect(first.input.reps == "10")
        #expect(!drafts.hasUnconfirmedInputs)

        first.input.weight = "75"
        drafts.update(first, for: empty.id, displayed: initial)
        drafts.append(for: empty, previous: previous, unit: "kg")
        let appended = drafts.rows(for: empty, previous: previous, unit: "kg")
        let second = try #require(appended.last)
        #expect(appended.map(\.input.weight) == ["75", "70"])
        #expect(appended.map(\.input.reps) == ["10", "9"])
        #expect(drafts.hasUnconfirmedInputs)
        #expect(snapshot.active?.sets == 0)

        let failed = drafts.confirm(second.id, for: empty.id, displayed: appended, mode: .total) { _ in false }
        #expect(!failed)
        #expect(drafts.rows(for: empty, previous: previous, unit: "kg").map(\.id) == [first.id, second.id])

        var confirmed: [Int] = []
        func save(_ payload: JSON) -> Bool {
            var set = payload
            confirmed.append(set["reps"].int ?? 0)
            set["id"] = .string("set-\(confirmed.count)")
            snapshot.project(["action": "log", "workout": "current", "exercise": "bench", "sets": [set]])
            return true
        }

        let savedSecond = drafts.confirm(second.id, for: empty.id, displayed: appended, mode: .total, save: save)
        #expect(savedSecond)
        let current = try #require(snapshot.active?.exercises.first)
        let remaining = drafts.rows(for: current, previous: previous, unit: "kg")
        #expect(remaining.map(\.id) == [first.id])
        #expect(remaining.map(\.input.weight) == ["75"])
        #expect(drafts.previousMatches(rows: drafts.storedRows(for: current, unit: "kg") + remaining,
                                       previous: previous).map { $0?.fields["reps"].int } == [10, 9])
        #expect(drafts.hasUnconfirmedInputs)
        let repeated = drafts.confirm(second.id, for: empty.id, displayed: appended, mode: .total, save: save)
        #expect(!repeated)
        let savedFirst = drafts.confirm(first.id, for: empty.id, displayed: remaining, mode: .total, save: save)
        #expect(savedFirst)
        let finished = try #require(snapshot.active?.exercises.first)
        #expect(finished.sets.map { $0.fields["reps"].int } == [9, 10])
        #expect(confirmed == [9, 10])
        #expect(drafts.rows(for: finished, previous: previous, unit: "kg").isEmpty)
        #expect(!drafts.hasUnconfirmedInputs)
    }

    @Test func emptyRowsDoNotWarnAndWarmupsDoNotShiftPreviousMatches() throws {
        var drafts = WorkoutSetDrafts()
        let initial = drafts.rows(for: empty, previous: [], unit: "kg")
        #expect(initial.count == 1)
        drafts.append(for: empty, previous: [], unit: "kg")
        #expect(!drafts.hasUnconfirmedInputs)
        let first = try #require(initial.first)
        let invalid = drafts.confirm(first.id, for: empty.id, displayed: initial, mode: .total) { _ in
            Issue.record("Invalid input must not be submitted")
            return true
        }
        #expect(!invalid)

        drafts.append(for: empty, previous: previous, unit: "kg", kind: "warm-up")
        let rows = drafts.rows(for: empty, previous: previous, unit: "kg")
        let warmup = try #require(rows.last)
        #expect(warmup.input.kind == "warm-up")
        #expect(warmup.input.weight.isEmpty && warmup.input.reps.isEmpty)
        #expect(drafts.previousMatches(rows: rows, previous: previous).map { $0?.fields["reps"].int } == [10, 9, nil])
        #expect(drafts.hasUnconfirmedInputs)
        drafts.remove(warmup.id, for: empty.id, displayed: rows)
        #expect(!drafts.hasUnconfirmedInputs)
    }

    @Test func removingADraftByIDPreservesItsNeighborsAndDoesNotRestoreTheStarter() throws {
        var drafts = WorkoutSetDrafts()
        drafts.append(for: empty, previous: previous, unit: "kg")
        drafts.append(for: empty, previous: previous, unit: "kg")
        let rows = drafts.rows(for: empty, previous: previous, unit: "kg")
        var last = try #require(rows.last)
        last.input.reps = "13"
        drafts.update(last, for: empty.id, displayed: rows)
        drafts.remove(rows[1].id, for: empty.id, displayed: rows)
        let remaining = drafts.rows(for: empty, previous: previous, unit: "kg")
        #expect(remaining.map(\.id) == [rows[0].id, last.id])
        #expect(remaining.map(\.input.reps) == ["10", "13"])
        for row in remaining { drafts.remove(row.id, for: empty.id, displayed: remaining) }
        #expect(drafts.rows(for: empty, previous: previous, unit: "kg").isEmpty)
        #expect(!drafts.hasUnconfirmedInputs)
    }

    @Test func splitAndTimedInputsKeepModeSpecificPayloads() {
        var split = WorkoutSetInput(unit: "lb")
        split.kind = "warm-up"
        split.notes = "Slow"
        split.copyMeasurements(from: WorkoutSet(fields: ["weight": "20", "unit": "kg", "left_reps": 9, "right_reps": 8]))
        #expect(split.isValid(for: .unilateral))
        let result = split.payload(for: .unilateral)
        #expect(result["reps"].isNull)
        #expect(result["left_reps"] == 9)
        #expect(result["right_reps"] == 8)
        #expect(result["unit"] == "kg")
        #expect(result["kind"] == "warm-up")
        #expect(result["notes"] == "Slow")

        var timed = WorkoutSetInput(unit: "kg")
        timed.seconds = "45"
        #expect(timed.isValid(for: .seconds))
        #expect(timed.payload(for: .seconds)["seconds"] == 45)
        #expect(timed.payload(for: .seconds)["weight"].isNull)
    }

    @Test func exerciseMetricsExcludeWarmups() {
        let exercise = WorkoutExercise(fields: ["id": "bench", "sets": [
            ["weight": "20", "unit": "kg", "kind": "warm-up", "done": true, "reps": 5],
            ["weight": "50", "unit": "kg", "kind": "working", "done": true, "reps": 2]
        ]])
        let metrics = WorkoutMetrics(exercise: exercise, mode: .total, unit: "kg")
        #expect(metrics.sets == 1)
        #expect(metrics.reps == 2)
        #expect(metrics.volume == 100)
    }

    @Test func rapidSecondTapCannotConfirmTheRowThatJustMovedIntoPlace() {
        let previous = SetConfirmation(number: 2, id: "b", time: 1)
        #expect(SetConfirmation(number: 2, id: "a", time: 1.15).replacesRecentRow(previous))
        #expect(!SetConfirmation(number: 3, id: "c", time: 1.15).replacesRecentRow(previous))
        #expect(!SetConfirmation(number: 2, id: "a", time: 1.5).replacesRecentRow(previous))
    }
}
