import Foundation
import Testing
import TimeboxCore
@testable import Timebox

struct WorkoutTemplateTests {
    private let performed: JSON = [
        "id": "performed", "weight": "60", "reps": 5, "unit": "kg", "kind": "warm-up", "done": true,
        "notes": "Private note", "completed": "2026-12-20T04:00:00Z"
    ]
    private let unconfirmed: JSON = ["id": "independent", "weight": "70", "reps": 8, "unit": "kg", "done": false]
    private let at: JSON = "2026-12-21T04:00:00Z"

    private var startingSnapshot: WorkoutSnapshot {
        WorkoutSnapshot(fields: ["enabled": true, "timezone": "Asia/Singapore",
            "settings": ["task_type_ids": [12]], "types": [["id": 12]],
            "workouts": ["old": ["id": "old", "name": "Original title", "status": "finished",
                "start": "2026-12-20T01:00:00Z", "exercises": [
                    ["id": "bench", "notes": "Old session note", "sets": [performed, unconfirmed]],
                    ["id": "plank", "sets": [unconfirmed]]
                ]
            ]]
        ])
    }

    private func createTemplate(in snapshot: inout WorkoutSnapshot) {
        snapshot.project(["action": "save_template", "workout": "old", "name": "Strength", "operation_id": "template"])
    }

    @Test func templatesCaptureOnlyPerformedSetsAndKeepSessionTitle() throws {
        var snapshot = startingSnapshot
        createTemplate(in: &snapshot)
        let template = try #require(snapshot.template("template"))
        #expect(template.version == 1)
        #expect(template.exercises.map(\.id) == ["bench"])
        #expect(template.exercises.first?.notes == "")
        let planned = try #require(template.exercises.first?.sets.first)
        #expect(planned.id.isEmpty)
        #expect(!planned.done)
        #expect(planned.fields["completed"].isNull)
        #expect(planned.fields["notes"] == "")
        #expect(planned.fields["kind"] == "warm-up")
        #expect(snapshot.workout("old")?.name == "Original title")
        #expect(snapshot.workout("old")?.templateID == template.id)
        #expect(snapshot.workout("old")?.templateVersion == template.version)
    }

    @Test func startsWithStablePlanIDsAndPrunesOnlyThoseUnconfirmedAfterFinish() throws {
        var snapshot = startingSnapshot
        createTemplate(in: &snapshot)
        let template = try #require(snapshot.template("template"))
        var start = try #require(snapshot.startCommand(template: template, plan: ["id": 123, "task_type_id": 42]))
        let stableIDs = start["planned_ids"].array.compactMap(\.string)
        let planID = try #require(stableIDs.first)
        #expect(stableIDs.count == 1)
        #expect(planID == UUID(uuidString: planID)?.uuidString.lowercased())
        #expect(start["planned_block_id"] == 123)
        #expect(start["task_type_id"] == 42)
        start["operation_id"] = "live"
        start["at"] = at

        snapshot.project(start)
        let live = try #require(snapshot.workout("live"))
        #expect(live.name == "Strength")
        #expect(live.sets == 0)
        #expect(live.exercises.first?.sets.map(\.id) == stableIDs)
        #expect(live.plannedSetIDs == Set(stableIDs))
        snapshot.project(["action": "log", "workout": "live", "exercise": "bench", "sets": [unconfirmed], "at": at])
        snapshot.project(["action": "finish", "workout": "live", "at": at])
        #expect(snapshot.workout("live")?.exercises.first?.sets.map(\.id) == ["independent"])
        #expect(snapshot.workout("live")?.plannedSetIDs.isEmpty == true)
    }

    @Test func replaceAndRepeatProjectWithoutModifyingTemplate() throws {
        var snapshot = startingSnapshot
        createTemplate(in: &snapshot)
        let template = try #require(snapshot.template("template"))
        var start = try #require(snapshot.startCommand(template: template))
        start["operation_id"] = "live"
        start["at"] = at
        snapshot.project(start)
        snapshot.project(["action": "replace", "workout": "live", "exercise": "bench", "replacement": "press"])
        snapshot.project(["action": "finish", "workout": "live", "at": at])
        #expect(snapshot.workout("live")?.exercises.map(\.id) == ["press"])
        #expect(snapshot.workout("live")?.exercises.first?.sets.isEmpty == true)
        #expect(snapshot.template("template")?.exercises.map(\.id) == ["bench"])

        let old = try #require(snapshot.workout("old"))
        var repeatStart = try #require(snapshot.startCommand(repeating: old))
        repeatStart["operation_id"] = "repeat"
        repeatStart["at"] = at
        snapshot.project(repeatStart)
        let repeated = try #require(snapshot.workout("repeat"))
        #expect(repeated.name == "Strength")
        #expect(repeated.templateID == template.id)
        #expect(repeated.exercises.map(\.id) == ["bench"])
        #expect(repeated.exercises.first?.sets.isEmpty == true)

        let update: JSON = ["action": "save_template", "workout": "old", "template_id": "template", "template_version": 1]
        #expect(snapshot.acceptsTemplateVersion(update))
        snapshot.project(update)
        #expect(snapshot.template("template")?.version == 2)
        #expect(!snapshot.acceptsTemplateVersion(update))
        #expect(!snapshot.acceptsTemplateVersion(start))
        #expect(snapshot.workout("repeat")?.templateVersion == 1)
    }

    @Test func workoutNamesUseReportingZoneAndLegacyQueuedNamesStillProject() {
        var snapshot = startingSnapshot
        #expect(snapshot.defaultName(at: "2026-12-21T03:59:00Z") == "Morning Workout")
        #expect(snapshot.defaultName(at: at) == "Afternoon Workout")
        #expect(snapshot.defaultName(at: "2026-12-21T10:00:00Z") == "Evening Workout")
        snapshot.project(["action": "start", "operation_id": "auto", "at": at])
        snapshot.project(["action": "historical", "operation_id": "manual", "name": "Original workout",
                          "start": "2026-12-21T02:00:00Z", "end": "2026-12-21T03:00:00Z"])
        #expect(snapshot.workout("auto")?.name == "Afternoon Workout")
        #expect(snapshot.workout("manual")?.name == "Original workout")
    }
}
