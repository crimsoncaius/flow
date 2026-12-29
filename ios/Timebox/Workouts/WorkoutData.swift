import Foundation
import TimeboxCore

enum WorkoutMode: String, CaseIterable, Identifiable {
    case total, perHand = "per hand", added, assisted, bodyweight, seconds, unilateral
    var id: String { rawValue }
    var usesWeight: Bool { self != .bodyweight && self != .seconds }

    var loadLabel: String {
        switch self {
        case .perHand: "Weight per hand"
        case .added: "Added weight"
        case .assisted: "Assistance"
        default: "Weight"
        }
    }

    func loadDescription(_ value: String, unit: String) -> String {
        switch self {
        case .perHand: "\(value) \(unit) / hand"
        case .added: "+\(value) \(unit)"
        case .assisted: "\(value) \(unit) assist"
        default: "\(value) \(unit)"
        }
    }
}

struct WorkoutSet: Identifiable {
    var fields: JSON
    var id: String { fields["id"].string ?? "" }
    var done: Bool { fields["done"].bool == true }
    var working: Bool { done && fields["kind"] == "working" }
    var countsAsWorking: Bool { done && fields["kind"] != "warm-up" }
    var description: String { measurement(for: .total) }

    func measurement(for mode: WorkoutMode, compact: Bool = false) -> String {
        let unit = fields["unit"].string ?? "kg"
        let weight = fields["weight"].string.map { mode.loadDescription($0, unit: unit) }
        let reps: String?
        if let seconds = fields["seconds"].int {
            reps = "\(seconds) s"
        } else if fields["left_reps"].int != nil || fields["right_reps"].int != nil {
            let left = fields["left_reps"].int.map(String.init) ?? "–"
            let right = fields["right_reps"].int.map(String.init) ?? "–"
            reps = "\(left) L / \(right) R"
        } else {
            reps = fields["reps"].int.map {
                "\($0)" + (mode == .unilateral ? " / side" : compact && weight != nil ? "" : " reps")
            }
        }
        let parts = [weight, reps].compactMap { $0 }
        return parts.isEmpty ? "–" : parts.joined(separator: " × ")
    }

    func normalizedLoad(in unit: String) -> Double? {
        guard let weight = fields["weight"].string.flatMap(Double.init), weight.isFinite else { return nil }
        return fields["unit"].string == unit ? weight : weight * (unit == "kg" ? 0.45359237 : 1 / 0.45359237)
    }

    func totalReps(for mode: WorkoutMode) -> Int {
        let reps = fields["reps"].int ?? 0
        if mode == .unilateral {
            return (fields["left_reps"].int ?? reps) + (fields["right_reps"].int ?? reps)
        }
        return reps
    }

    var workingDraft: WorkoutSet {
        var draft = fields.object
        draft.removeValue(forKey: "id")
        draft.removeValue(forKey: "completed")
        draft["kind"] = "working"
        draft["notes"] = ""
        draft["done"] = true
        return WorkoutSet(fields: .object(draft))
    }

    var input: JSON {
        var value = fields
        value["id"] = .string(UUID().uuidString.lowercased())
        var copy = value.object
        copy.removeValue(forKey: "completed")
        value = .object(copy)
        value["done"] = true
        return value
    }
}

struct WorkoutExercise: Identifiable {
    let fields: JSON
    var id: String { fields["id"].string ?? "" }
    var notes: String { fields["notes"].string ?? "" }
    var sets: [WorkoutSet] { fields["sets"].array.map(WorkoutSet.init) }
    var records: [String] { fields["records"].array.compactMap(\.string) }
    var workingSets: [WorkoutSet] { sets.filter(\.countsAsWorking) }
    var hasRecordedWork: Bool { sets.contains(where: \.countsAsWorking) }

    func topSet(in mode: WorkoutMode, unit: String) -> WorkoutSet? {
        func score(_ set: WorkoutSet) -> (Double, Int) {
            let reps = set.totalReps(for: mode)
            switch mode {
            case .seconds: return (Double(set.fields["seconds"].int ?? 0), 0)
            case .bodyweight: return (Double(reps), 0)
            case .assisted: return (set.normalizedLoad(in: unit).map { -$0 } ?? -.infinity, reps)
            default: return (set.normalizedLoad(in: unit) ?? -.infinity, reps)
            }
        }
        return workingSets.max { score($0) < score($1) }
    }
}

struct WorkoutTemplate: Identifiable {
    let fields: JSON
    var id: String { fields["id"].string ?? "" }
    var name: String { fields["name"].string ?? "" }
    var version: Int { fields["version"].int ?? 0 }
    var exercises: [WorkoutExercise] { fields["exercises"].array.map(WorkoutExercise.init) }

    var startFields: JSON {
        let ids = exercises.flatMap { exercise in
            exercise.sets.map { _ in JSON.string(UUID().uuidString.lowercased()) }
        }
        return ["template_id": .string(id), "template_version": .int(version), "planned_ids": .array(ids)]
    }

    func plannedExercises(ids: [JSON]) -> [JSON] {
        guard exercises.reduce(0, { $0 + $1.sets.count }) == ids.count else { return [] }
        var identifiers = ids.makeIterator()
        return exercises.map { exercise in
            var row = exercise.fields
            row["sets"] = .array(exercise.sets.map { set in
                var planned = set.fields
                planned["id"] = identifiers.next() ?? .null
                return planned
            })
            return row
        }
    }
}

struct WorkoutSession: Identifiable {
    let fields: JSON
    var id: String { fields["id"].string ?? "" }
    var name: String { fields["name"].string ?? "Workout" }
    var date: Date { TrackingTime.parse(fields["start"]) ?? .distantPast }
    var end: Date? { TrackingTime.parse(fields["end"]) }
    var active: Bool { fields["status"] == "active" }
    var detached: Bool { fields["status"] == "detached" }
    var partial: Bool { fields["partial"].bool == true }
    var resumable: Bool { fields["resumable"].bool == true }
    var exercises: [WorkoutExercise] { fields["exercises"].array.map(WorkoutExercise.init) }
    var sets: Int { exercises.flatMap(\.sets).filter(\.done).count }
    var setLabel: String { sets == 1 ? "1 set" : "\(sets.formatted()) sets" }
    var performedExercises: [WorkoutExercise] { exercises.filter { $0.sets.contains(where: \.done) } }
    var canRepeat: Bool { !active && !performedExercises.isEmpty }
    enum RepeatGroup: Hashable {
        case template(String), exercises([String])
    }
    var repeatGroup: RepeatGroup {
        templateID.map(RepeatGroup.template) ?? .exercises(performedExercises.map(\.id).sorted())
    }
    var templateID: String? { fields["template_id"].string }
    var templateVersion: Int? { fields["template_version"].int }
    var plannedSetIDs: Set<String> { Set(fields["planned_ids"].array.compactMap(\.string)) }

    var templateExercises: JSON {
        .array(performedExercises.map { exercise in
            let sets = exercise.sets.filter(\.done).map { set in
                var planned = set.fields
                planned["id"] = ""
                planned["done"] = false
                planned["notes"] = ""
                planned["completed"] = .null
                return planned
            }
            return ["id": .string(exercise.id), "notes": "", "sets": .array(sets)]
        })
    }
    var recordCount: Int { exercises.reduce(0) { $0 + $1.records.count } }
    var activity: Int? { fields["activity"].int }
    var taskType: Int? { fields["task_type_id"].int }
    var intervals: [JSON] { fields["intervals"].array }
    var duration: Int { elapsed(at: .now) }
    func elapsed(at now: Date) -> Int {
        guard !intervals.isEmpty else { return fields["duration_seconds"].int ?? 0 }
        return intervals.reduce(0) { seconds, interval in
            guard let start = TrackingTime.parse(interval["start"]) else { return seconds }
            let end = TrackingTime.parse(interval["end"]) ?? now
            return seconds + max(0, Int(end.timeIntervalSince(start)))
        }
    }
}

struct WorkoutDefinition: Identifiable {
    let id: String
    let fields: JSON
    var name: String { fields["name"].string ?? id }
    var mode: WorkoutMode { WorkoutMode(rawValue: fields["mode"].string ?? "") ?? .total }
    var equipment: String { fields["equipment"].string ?? "" }
    var muscle: String { fields["muscle"].string ?? "" }
    var metadata: String { [equipment, muscle].filter { !$0.isEmpty }.joined(separator: " · ") }
    func matches(_ search: String) -> Bool {
        search.isEmpty || ([name] + fields["aliases"].array.compactMap(\.string))
            .contains { $0.localizedStandardContains(search) }
    }
}

struct WorkoutMetrics {
    var sets = 0
    var reps = 0
    var seconds = 0
    var load: Double?
    var volume: Double?
    var oneRepMax: Double?
    var best: [Double: Int] = [:]

    init(exercise: WorkoutExercise, mode: WorkoutMode, unit: String) {
        for set in exercise.workingSets {
            let row = set.fields
            let perSide = row["reps"].int ?? 0
            let count = set.totalReps(for: mode)
            sets += 1
            reps += count
            seconds += row["seconds"].int ?? 0
            let bestSide = mode == .unilateral ? max(row["left_reps"].int ?? perSide, row["right_reps"].int ?? perSide) : perSide
            guard mode.usesWeight, bestSide > 0, let weight = set.normalizedLoad(in: unit) else { continue }
            let normalized = (weight * 1000).rounded() / 1000
            best[normalized] = max(best[normalized] ?? 0, bestSide)
            guard mode != .assisted else { continue }
            load = max(load ?? weight, weight)
            if mode == .total || mode == .perHand || mode == .unilateral {
                volume = (volume ?? 0) + weight * Double(count) * (mode == .perHand ? 2 : 1)
                if (1...10).contains(bestSide) {
                    let estimate = bestSide == 1 ? weight : weight * (1 + Double(bestSide) / 30)
                    oneRepMax = max(oneRepMax ?? estimate, estimate)
                }
            }
        }
    }
}

struct WorkoutExerciseOccurrence: Identifiable {
    let workout: WorkoutSession
    let exercise: WorkoutExercise
    var id: String { "\(workout.id)/\(exercise.id)" }
}

enum WorkoutChartMetric: String, CaseIterable, Identifiable {
    case load = "Max load", estimate = "Estimated 1RM", weightReps = "Reps at weight",
         volume = "Volume", duration = "Duration", reps = "Reps", sets = "Sets", frequency = "Frequency"

    var id: String { rawValue }
    var isLine: Bool { self == .load || self == .estimate || self == .weightReps }

    static func available(for mode: WorkoutMode) -> [Self] {
        switch mode {
        case .seconds: [.duration, .sets, .frequency]
        case .bodyweight: [.reps, .sets, .frequency]
        case .assisted: [.weightReps, .reps, .sets, .frequency]
        case .added: [.load, .weightReps, .reps, .sets, .frequency]
        default: [.load, .estimate, .weightReps, .volume, .reps, .sets, .frequency]
        }
    }

    static func numberLabel(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)))
    }

    func valueLabel(_ value: Double, weightUnit: String) -> String {
        let singular = abs(value) == 1
        let unit = switch self {
        case .load, .estimate, .volume: weightUnit
        case .duration: "s"
        case .weightReps, .reps: singular ? "rep" : "reps"
        case .sets: singular ? "set" : "sets"
        case .frequency: singular ? "workout" : "workouts"
        }
        return "\(Self.numberLabel(value)) \(unit)"
    }

    func change(from previous: Double?, to value: Double, weightUnit: String) -> String? {
        guard let previous else { return nil }
        let change = ((value - previous) * 1000).rounded() / 1000
        if change == 0 { return "No change" }
        return "\(change > 0 ? "+" : "")\(valueLabel(change, weightUnit: weightUnit)) vs previous"
    }
}

struct WorkoutChartPoint: Identifiable {
    let id: String
    let date: Date
    let value: Double

    func category(for metric: WorkoutChartMetric) -> String {
        metric == .frequency ? String(date.timeIntervalSinceReferenceDate) : id
    }
}

struct WorkoutDates {
    let calendar: Calendar

    func week(containing date: Date) -> [Date] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func month(containing date: Date) -> [Date] {
        guard let range = calendar.dateInterval(of: .month, for: date),
              let first = week(containing: range.start).first,
              let last = week(containing: range.end.addingTimeInterval(-1)).last,
              let days = calendar.dateComponents([.day], from: first, to: last).day else { return [] }
        return (0...days).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    func weeklyFrequency(_ points: [WorkoutChartPoint]) -> [WorkoutChartPoint] {
        Dictionary(grouping: points) { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
            .compactMap { start, week in
                week.max { ($0.date, $0.id) < ($1.date, $1.id) }
                    .map { WorkoutChartPoint(id: $0.id, date: start, value: Double(week.count)) }
            }
            .sorted { $0.date < $1.date }
    }

    func progressStart(months: Int, now: Date = .now) -> Date {
        guard months > 0, let first = calendar.date(byAdding: .month, value: -months, to: now) else {
            return .distantPast
        }
        return calendar.startOfDay(for: first)
    }

    func historicalRange(on selected: Date?, now: Date = .now) -> DateInterval {
        guard let selected, calendar.startOfDay(for: selected) < calendar.startOfDay(for: now) else {
            return DateInterval(start: now.addingTimeInterval(-3600), end: now)
        }
        let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: selected) ?? selected
        return DateInterval(start: start, duration: 3600)
    }

    func format(_ date: Date, _ style: Date.FormatStyle) -> String {
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

struct WorkoutSnapshot {
    var fields: JSON
    var revision: Int { fields["revision"].int ?? 0 }
    var enabled: Bool { fields["enabled"].bool == true }
    var settings: JSON { fields["settings"] }
    var unit: String { settings["unit"].string ?? "kg" }
    var types: [JSON] { fields["types"].array }
    var linkedWorkoutTypes: [JSON] {
        settings["task_type_ids"].array.compactMap { id in types.first { $0["id"] == id } }
    }
    func startType(preferred: Int?) -> Int? {
        let linked = linkedWorkoutTypes
        return linked.first { $0.id == preferred }?.id ?? linked.first?.id
    }
    func startCommand(repeating previous: WorkoutSession? = nil, resuming interrupted: WorkoutSession? = nil,
                      template: WorkoutTemplate? = nil, plan: JSON? = nil) -> JSON? {
        let preferred = interrupted?.taskType ?? previous?.taskType
        guard let type = plan?["task_type_id"].int ?? startType(preferred: preferred) else { return nil }
        var command: JSON = ["action": "start", "task_type_id": .int(type), "expected_current": fields["current"]]
        if let previous {
            command["repeat"] = .string(previous.id)
            command["performed_only"] = true
        }
        if let interrupted { command["resume"] = .string(interrupted.id) }
        if let plan { command["planned_block_id"] = .int(plan.id) }
        if let template {
            for (key, value) in template.startFields.object { command[key] = value }
        }
        return command
    }

    var plans: [JSON] { fields["plans"].array }
    var current: Int? { fields["current"].int }
    var workouts: [WorkoutSession] {
        fields["workouts"].object.values.map(WorkoutSession.init).sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }
    var library: [WorkoutDefinition] {
        fields["library"].object.map { WorkoutDefinition(id: $0.key, fields: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var active: WorkoutSession? { workouts.first(where: \.active) }
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = fields["timezone"].string.flatMap(TimeZone.init(identifier:)) ?? .current
        return calendar
    }
    func history(on date: Date? = nil) -> [WorkoutSession] {
        workouts.filter { workout in
            !workout.active && (date.map { calendar.isDate($0, inSameDayAs: workout.date) } ?? true)
        }
    }

    var templates: [WorkoutTemplate] {
        fields["templates"].object.values.map(WorkoutTemplate.init)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func template(_ id: String) -> WorkoutTemplate? {
        fields["templates"].object[id].map(WorkoutTemplate.init)
    }

    func defaultName(at timestamp: JSON) -> String {
        guard let date = TrackingTime.parse(timestamp) else { return "Workout" }
        return switch calendar.component(.hour, from: date) {
        case ..<12: "Morning Workout"
        case ..<18: "Afternoon Workout"
        default: "Evening Workout"
        }
    }

    func quickRepeats() -> [WorkoutSession] {
        guard active == nil else { return [] }
        var seen = Set<WorkoutSession.RepeatGroup>()
        return Array(workouts.filter { $0.canRepeat && seen.insert($0.repeatGroup).inserted }.prefix(3))
    }

    func volume(for workout: WorkoutSession) -> Double? {
        let values = workout.exercises.compactMap { exercise in
            WorkoutMetrics(exercise: exercise, mode: definition(exercise.id).mode, unit: unit).volume
        }
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    func exerciseHistory(_ exercise: String? = nil, since limit: Date = .distantPast) -> [WorkoutExerciseOccurrence] {
        history().filter { $0.date >= limit }.flatMap { workout in
            workout.exercises.compactMap { entry in
                guard (exercise == nil || entry.id == exercise) && entry.hasRecordedWork else { return nil }
                return WorkoutExerciseOccurrence(workout: workout, exercise: entry)
            }
        }
    }

    func workout(_ id: String) -> WorkoutSession? {
        fields["workouts"].object[id].map(WorkoutSession.init)
    }
    func linked(_ id: Int) -> WorkoutSession? {
        guard enabled else { return nil }
        return workouts.first { $0.activity == id || $0.intervals.contains { $0.id == id } }
    }
    func linkedType(_ id: Int) -> Bool {
        enabled && settings["task_type_ids"].array.contains(.int(id))
    }
    func definition(_ id: String) -> WorkoutDefinition {
        WorkoutDefinition(id: id, fields: fields["library"][id])
    }
    func previous(_ id: String, before workout: WorkoutSession) -> WorkoutExercise? {
        workouts.lazy.filter { $0.id != workout.id && !$0.active && $0.date < workout.date }
            .compactMap { session in
                session.exercises.first { $0.id == id && $0.hasRecordedWork }
            }.first
    }

    func acceptsTemplateVersion(_ command: JSON) -> Bool {
        guard let id = command["template_id"].string else { return true }
        guard let template = template(id), template.version == command["template_version"].int else { return false }
        if command["action"] == "save_template", let workoutID = command["workout"].string {
            let session = workout(workoutID)
            return session?.templateID == id && session?.templateVersion == template.version
        }
        return true
    }

    func guardFor(_ command: JSON) -> JSON {
        let session = workout(command["workout"].string ?? "")
        let exercise = session?.exercises.first { $0.id == command["exercise"].string }
        switch command["action"].string {
        case "configure":
            return .object(command["settings"].object.mapValues { _ in .null }.merging(
                settings.object.filter { command["settings"].object[$0.key] != nil }
                    .merging(["enabled": .bool(enabled)], uniquingKeysWith: { _, value in value }),
                uniquingKeysWith: { _, actual in actual }
            ))
        case "start":
            var result: JSON = ["current": fields["current"], "active": active.map { .string($0.id) } ?? .null]
            if let id = command["template_id"].string { result["template_version"] = template(id)?.fields["version"] ?? .null }
            if command["performed_only"] == true, let id = command["repeat"].string {
                let prior = workout(id)
                result["repeat"] = [
                    "exercises": .array((prior?.performedExercises ?? []).map { .string($0.id) }),
                    "template_id": prior?.fields["template_id"] ?? .null,
                    "template_version": prior?.fields["template_version"] ?? .null
                ]
            }
            return result
        case "save_template":
            return ["workout": session?.templateExercises ?? .null, "status": session?.fields["status"] ?? .null,
                    "template_id": session?.fields["template_id"] ?? .null,
                    "template_version": command["template_id"].string.flatMap { template($0)?.fields["version"] } ?? .null]
        case "replace":
            return ["exercise": exercise.map(exerciseScope) ?? .null,
                    "available": .bool(!(session?.exercises.contains { $0.id == command["replacement"].string } ?? true))]
        case "update":
            if !command["exercise"].isNull { return exercise?.fields["notes"] ?? .null }
            let keys = ["name", "notes", "partial"].filter { !command[$0].isNull }
            return .object(Dictionary(uniqueKeysWithValues: keys.map { ($0, session?.fields[$0] ?? .null) }))
        case "move":
            return .array((session?.exercises ?? []).map { .string($0.id) })
        case "edit", "delete":
            return exercise?.sets.first { $0.id == command["set_id"].string }?.fields ?? .null
        case "finish", "relink":
            return session?.fields["status"] ?? .null
        case "merge":
            let other = workout(command["other"].string ?? "")
            return ["workout": removalScope(session), "other": removalScope(other)]
        case "discard":
            return removalScope(session)
        case "remove":
            return .array(exercise.map { [exerciseScope($0)] } ?? [])
        default:
            return ["workout": .bool(session != nil), "exercise": .bool(exercise != nil)]
        }
    }

    private func removalScope(_ session: WorkoutSession?) -> JSON {
        guard let session else { return .null }
        return [
            "status": session.fields["status"], "name": .string(session.name),
            "notes": session.fields["notes"], "partial": .bool(session.partial),
            "intervals": .array(session.intervals.map { ["start": $0["start"], "end": $0["end"]] }),
            "exercises": .array(session.exercises.map(exerciseScope))
        ]
    }

    private func exerciseScope(_ exercise: WorkoutExercise) -> JSON {
        ["id": .string(exercise.id), "sets": exercise.fields["sets"], "notes": exercise.fields["notes"]]
    }

    mutating func project(_ command: JSON) {
        let action = command["action"].string ?? ""
        let operation = command["operation_id"].string ?? ""
        let id = command["workout"].string ?? command["resume"].string ?? operation
        let at = command["at"]
        var sessions = fields["workouts"].object
        var session = sessions[id] ?? .null
        if action == "configure" {
            let changes = command["settings"].object
            if let enabled = changes["enabled"] { fields["enabled"] = enabled }
            fields["settings"] = .object(settings.object.merging(changes, uniquingKeysWith: { _, value in value }))
            return
        }
        if action == "create" {
            fields["library"][operation] = command["custom"]
            return
        }
        if action == "save_template" {
            let workout = WorkoutSession(fields: session)
            let source = command["template_id"].string.flatMap(template)
            guard !session.isNull, !workout.active, !workout.performedExercises.isEmpty else { return }
            if let requested = command["template_id"].string {
                guard let source, requested == workout.templateID, source.version == command["template_version"].int else { return }
            }
            let templateID = source?.id ?? operation
            let version = (source?.version ?? 0) + 1
            fields["templates"][templateID] = [
                "id": .string(templateID), "name": .string(source?.name ?? command["name"].string ?? ""),
                "version": .int(version), "exercises": workout.templateExercises
            ]
            session["template_id"] = .string(templateID)
            session["template_version"] = .int(version)
            fields["workouts"][id] = session
            return
        }
        if action == "discard" {
            if session["status"] == "active" { fields["current"] = .null }
            sessions.removeValue(forKey: id)
            fields["workouts"] = .object(sessions)
            return
        }
        if action == "start" || action == "historical" {
            let live = action == "start"
            let start = live ? at : command["start"]
            if !session.isNull && command["resume"].isNull { return }
            if let time = TrackingTime.parse(start),
               session["intervals"].array.contains(where: { TrackingTime.parse($0["start"]) == time }) { return }
            let end = live ? .null : command["end"]
            if session.isNull {
                let prior = command["repeat"].string.flatMap(workout)
                let selected = command["template_id"].string.flatMap(template)
                if !command["template_id"].isNull && selected?.version != command["template_version"].int { return }
                let inheritsTemplate = command["performed_only"] == true
                let linked = inheritsTemplate ? prior?.templateID.flatMap(template) : nil
                let copied = (inheritsTemplate ? prior?.performedExercises : prior?.exercises) ?? []
                let exercises = selected?.plannedExercises(ids: command["planned_ids"].array) ??
                    copied.map { ["id": .string($0.id), "notes": "", "sets": []] }
                session = [
                    "id": .string(id),
                    "name": .string(selected?.name ?? linked?.name ?? command["name"].string ?? defaultName(at: start)),
                    "notes": "", "partial": false, "start": start, "task_type_id": command["task_type_id"],
                    "exercises": .array(exercises)
                ]
                if selected != nil { session["planned_ids"] = command["planned_ids"] }
                session["template_id"] = (selected?.id ?? (inheritsTemplate ? prior?.templateID : nil)).map(JSON.string) ?? .null
                session["template_version"] = (selected?.version ?? (inheritsTemplate ? prior?.templateVersion : nil)).map(JSON.int) ?? .null
            }
            session["status"] = live ? "active" : "finished"
            session["end"] = end
            session["resumable"] = false
            session["intervals"] = .array(session["intervals"].array + [["start": start, "end": end]])
            if live { fields["current"] = .null }
        }
        guard !session.isNull else { return }
        var exercises = session["exercises"].array
        let index = exercises.firstIndex { $0["id"] == command["exercise"] }
        switch action {
        case "merge":
            let otherID = command["other"].string ?? ""
            guard let other = sessions.removeValue(forKey: otherID), id != otherID else { return }
            let intervals = (session["intervals"].array + other["intervals"].array)
                .sorted { (TrackingTime.parse($0["start"]) ?? .distantPast) < (TrackingTime.parse($1["start"]) ?? .distantPast) }
            session["intervals"] = .array(intervals)
            if let first = intervals.first { session["start"] = first["start"] }
            session["notes"] = combinedNotes(session["notes"], other["notes"])
            session["partial"] = .bool(session["partial"] == true || other["partial"] == true)
            for key in ["activity", "activity_name", "end", "status", "task_type_id", "resumable"] { session[key] = other[key] }
            for row in other["exercises"].array {
                if let index = exercises.firstIndex(where: { $0["id"] == row["id"] }) {
                    exercises[index]["sets"] = .array(exercises[index]["sets"].array + row["sets"].array)
                    exercises[index]["notes"] = combinedNotes(exercises[index]["notes"], row["notes"])
                } else { exercises.append(row) }
            }
        case "relink":
            guard let block = command["attach"].int, let other = linked(block) else { return }
            for key in ["activity", "activity_name", "start", "end", "status", "task_type_id", "intervals", "resumable"] {
                session[key] = other.fields[key]
            }
            sessions.removeValue(forKey: other.id)
        case "finish":
            guard session["status"] == "active" else { return }
            session["status"] = "finished"
            session["end"] = at
            var intervals = session["intervals"].array
            if let last = intervals.indices.last { intervals[last]["end"] = at }
            session["intervals"] = .array(intervals)
            fields["current"] = .null
            let planned = WorkoutSession(fields: session).plannedSetIDs
            if !planned.isEmpty {
                exercises = exercises.map { exercise in
                    var pruned = exercise
                    pruned["sets"] = .array(exercise["sets"].array.filter { set in
                        set["done"] == true || !planned.contains(set["id"].string ?? "")
                    })
                    return pruned
                }
                session["planned_ids"] = .null
            }
        case "update":
            if let index { exercises[index]["notes"] = command["notes"] }
            else {
                for key in ["name", "notes", "partial"] where !command[key].isNull { session[key] = command[key] }
            }
        case "add":
            let ids = command["exercises"].array.isEmpty ? [command["exercise"]] : command["exercises"].array
            for added in ids where !added.isNull && !exercises.contains(where: { $0["id"] == added }) {
                exercises.append(["id": added, "notes": "", "sets": []])
            }
        case "remove":
            if let index { exercises.remove(at: index) }
        case "replace":
            if session["status"] == "active", let index, let replacement = command["replacement"].string,
               !exercises[index]["sets"].array.contains(where: { $0["done"] == true }),
               !exercises.contains(where: { $0["id"].string == replacement }) {
                exercises[index] = ["id": .string(replacement), "notes": "", "sets": []]
            }
        case "move":
            if let index, let position = command["position"].int {
                let row = exercises.remove(at: index)
                exercises.insert(row, at: min(max(position, 0), exercises.count))
            }
        case "log", "edit", "delete":
            if let index {
                var sets = exercises[index]["sets"].array
                let incoming = command["sets"].array.map { proposed in
                    var row = proposed
                    if action == "edit" { row["id"] = command["set_id"] }
                    let previous = sets.first { $0["id"] == command["set_id"] }?["completed"]
                    row["completed"] = proposed["done"].bool == false ? .null : (previous.flatMap { $0.isNull ? nil : $0 } ?? at)
                    return row
                }
                if action == "log" {
                    sets += incoming.filter { item in !sets.contains { $0["id"] == item["id"] } }
                }
                else if let target = sets.firstIndex(where: { $0["id"] == command["set_id"] }) {
                    if let replacement = incoming.first { sets[target] = replacement }
                    else { sets.remove(at: target) }
                }
                exercises[index]["sets"] = .array(sets)
            }
        default: break
        }
        session["exercises"] = .array(exercises)
        sessions[id] = session
        fields["workouts"] = .object(sessions)
    }

    private func combinedNotes(_ first: JSON, _ second: JSON) -> JSON {
        .string([first.string, second.string].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

struct WorkoutChange: Codable, Identifiable {
    var command: JSON
    var baseline: JSON
    var rejection: String?
    var id: String { command["operation_id"].string ?? "" }
    var action: String { command["action"].string ?? "change" }
    var enablesWorkouts: Bool { action == "configure" && command["settings"]["enabled"] == true }
    var label: String {
        switch action {
        case "log": "Log set"
        case "edit": "Edit set"
        case "delete": "Delete set"
        case "start": "Start workout"
        case "finish": "Finish workout"
        case "historical": "Log past workout"
        case "configure": "Change Workouts settings"
        case "save_template": command["template_id"].isNull ? "Save workout template" : "Update workout template"
        case "replace": "Replace exercise"
        default: "\(action.capitalized) workout data"
        }
    }
}

extension WorkoutChange {
    func matches(_ latest: JSON) -> Bool {
        switch action {
        case "edit", "delete":
            return Self.sameSet(latest, baseline)
        case "remove":
            return Self.sameExercises(latest, baseline)
        case "replace":
            return latest["available"] == baseline["available"] &&
                Self.sameExercises([latest["exercise"]], [baseline["exercise"]])
        case "save_template":
            return latest["template_id"] == baseline["template_id"] &&
                latest["status"] == baseline["status"] &&
                latest["template_version"] == baseline["template_version"] &&
                Self.sameExercises(latest["workout"], baseline["workout"])
        case "discard":
            if case .array = baseline {
                return !latest.isNull && Self.sameExercises(latest["exercises"], baseline)
            }
            return Self.sameSession(latest, baseline)
        case "merge":
            return Self.sameSession(latest["workout"], baseline["workout"]) &&
                Self.sameSession(latest["other"], baseline["other"])
        default:
            return latest == baseline
        }
    }

    private static func sameSession(_ latest: JSON, _ baseline: JSON) -> Bool {
        if latest.isNull || baseline.isNull { return latest == baseline }
        return ["status", "name", "partial"].allSatisfy { latest[$0] == baseline[$0] } &&
            sameNotes(latest["notes"], baseline["notes"]) && sameIntervals(latest, baseline) &&
            sameExercises(latest["exercises"], baseline["exercises"])
    }

    static func sameIntervals(_ latest: JSON, _ baseline: JSON) -> Bool {
        let current = latest["intervals"].array
        let previous = baseline["intervals"].array
        return current.count == previous.count && zip(current, previous).allSatisfy { lhs, rhs in
            sameTime(lhs["start"], rhs["start"]) && sameTime(lhs["end"], rhs["end"])
        }
    }

    private static func sameExercises(_ latest: JSON, _ baseline: JSON) -> Bool {
        let current = latest.array
        let previous = baseline.array
        return current.count == previous.count && zip(current, previous).allSatisfy { lhs, rhs in
            let sets = lhs["sets"].array
            let originals = rhs["sets"].array
            return lhs["id"] == rhs["id"] && sameNotes(lhs["notes"], rhs["notes"]) &&
                sets.count == originals.count && zip(sets, originals).allSatisfy { sameSet($0, $1) }
        }
    }

    static func sameSet(_ latest: JSON, _ baseline: JSON) -> Bool {
        if latest.isNull || baseline.isNull { return latest == baseline }
        if let lhs = latest["id"].string, let rhs = baseline["id"].string,
           lhs.caseInsensitiveCompare(rhs) != .orderedSame { return false }
        func weight(_ row: JSON) -> Decimal? {
            row["weight"].string.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        }
        return ["reps", "seconds", "left_reps", "right_reps"].allSatisfy { latest[$0] == baseline[$0] } &&
            (latest["unit"].string ?? "kg") == (baseline["unit"].string ?? "kg") &&
            (latest["kind"].string ?? "working") == (baseline["kind"].string ?? "working") &&
            (latest["done"].bool ?? true) == (baseline["done"].bool ?? true) &&
            weight(latest) == weight(baseline) && sameNotes(latest["notes"], baseline["notes"]) &&
            sameTime(latest["completed"], baseline["completed"])
    }

    private static func sameTime(_ latest: JSON, _ baseline: JSON) -> Bool {
        if latest == baseline { return true }
        guard let lhs = TrackingTime.parse(latest), let rhs = TrackingTime.parse(baseline) else { return false }
        return lhs == rhs
    }

    static func sameNotes(_ latest: JSON, _ baseline: JSON) -> Bool {
        (latest.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) ==
            (baseline.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Date {
    var workoutTimestamp: JSON { .string(formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) }
}
