import Foundation
import TimeboxCore

struct WorkoutSetInput: Equatable {
    var unit: String
    var kind: String
    var weight: String
    var reps: String
    var seconds: String
    var left: String
    var right: String
    var notes: String
    var split: Bool

    init(_ set: WorkoutSet? = nil, unit: String) {
        let row = set?.fields ?? .null
        self.unit = row["unit"].string ?? unit
        kind = row["kind"].string ?? "working"
        weight = row["weight"].string ?? ""
        reps = row["reps"].int.map(String.init) ?? ""
        seconds = row["seconds"].int.map(String.init) ?? ""
        left = row["left_reps"].int.map(String.init) ?? ""
        right = row["right_reps"].int.map(String.init) ?? ""
        notes = row["notes"].string ?? ""
        split = !left.isEmpty || !right.isEmpty
    }

    private var decimalWeight: String { weight.replacingOccurrences(of: ",", with: ".") }
    var hasEntry: Bool {
        [weight, reps, seconds, left, right, notes].contains { !$0.isEmpty } || kind != "working" || split
    }

    mutating func copyMeasurements(from set: WorkoutSet) {
        let copied = WorkoutSetInput(set, unit: unit)
        (unit, weight, reps, seconds, left, right, split) =
            (copied.unit, copied.weight, copied.reps, copied.seconds, copied.left, copied.right, copied.split)
    }

    func isValid(for mode: WorkoutMode) -> Bool {
        if mode.usesWeight {
            let supported = Double(decimalWeight).map { $0.isFinite && (0...999_999.999).contains($0) } ?? false
            let fraction = decimalWeight.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first
            if !supported || (fraction?.count ?? 0) > 3 { return false }
        }
        guard notes.count <= 2_000 else { return false }
        if mode == .seconds { return (1...86_400).contains(Int(seconds) ?? 0) }
        if split {
            return (left.isEmpty || (1...100_000).contains(Int(left) ?? 0)) &&
                (right.isEmpty || (1...100_000).contains(Int(right) ?? 0)) && (!left.isEmpty || !right.isEmpty)
        }
        return (1...100_000).contains(Int(reps) ?? 0)
    }

    func payload(for mode: WorkoutMode) -> JSON {
        [
            "weight": mode.usesWeight ? .string(decimalWeight) : .null,
            "unit": .string(unit), "kind": .string(kind), "done": true, "notes": .string(notes),
            "reps": mode != .seconds && !split ? Int(reps).map(JSON.int) ?? .null : .null,
            "left_reps": split ? Int(left).map(JSON.int) ?? .null : .null,
            "right_reps": split ? Int(right).map(JSON.int) ?? .null : .null,
            "seconds": mode == .seconds ? Int(seconds).map(JSON.int) ?? .null : .null
        ]
    }
}

/// Row identity follows the draft through insertions, confirmations and renumbering.
struct WorkoutSetDraft: Identifiable {
    let id: String
    var input: WorkoutSetInput
    var isAutomatic: Bool = false
    var saved: WorkoutSet?

    var needsFinishReview: Bool { !isAutomatic && input.hasEntry }
}

struct WorkoutSetDrafts {
    // An explicit empty list remembers that the automatic row was removed or confirmed.
    private var byExercise: [String: [WorkoutSetDraft]] = [:]
    private var savedEdits: [String: WorkoutSetDraft] = [:]

    func storedRows(for exercise: WorkoutExercise, unit: String) -> [WorkoutSetDraft] {
        exercise.sets.map { set in
            if !set.done, let edit = savedEdits[set.id] { return edit }
            return WorkoutSetDraft(id: set.id, input: WorkoutSetInput(set, unit: unit), isAutomatic: true, saved: set)
        }
    }

    func hasEditedSets(in session: WorkoutSession) -> Bool {
        session.exercises.contains { exercise in
            exercise.sets.contains { !$0.done && savedEdits[$0.id] != nil }
        }
    }

    mutating func discardEdit(_ id: String) { savedEdits.removeValue(forKey: id) }

    var hasUnconfirmedInputs: Bool {
        byExercise.values.contains { $0.contains(where: \.needsFinishReview) }
    }

    mutating func retainExercises(_ ids: [String]) {
        byExercise = byExercise.filter { ids.contains($0.key) }
    }

    func rows(for exercise: WorkoutExercise, previous: [WorkoutSet], unit: String, active: Bool = true) -> [WorkoutSetDraft] {
        if let rows = byExercise[exercise.id] { return rows }
        guard active && exercise.sets.isEmpty else { return [] }
        let input = WorkoutSetInput(suggestion(for: exercise, previous: previous), unit: unit)
        return [WorkoutSetDraft(id: exercise.id, input: input, isAutomatic: true)]
    }

    mutating func update(_ row: WorkoutSetDraft, for exercise: String, displayed: [WorkoutSetDraft]) {
        if let original = row.saved {
            let base = WorkoutSetInput(original, unit: row.input.unit)
            if row.input == base { savedEdits.removeValue(forKey: row.id) }
            else { savedEdits[row.id] = row }
            return
        }
        var rows = byExercise[exercise] ?? displayed
        guard let index = rows.firstIndex(where: { $0.id == row.id }), rows[index].input != row.input else { return }
        rows[index] = row
        rows[index].isAutomatic = false
        byExercise[exercise] = rows
    }

    mutating func remove(_ id: String, for exercise: String, displayed: [WorkoutSetDraft]) {
        byExercise[exercise] = (byExercise[exercise] ?? displayed).filter { $0.id != id }
    }

    mutating func confirm(_ id: String, for exercise: String, displayed: [WorkoutSetDraft], mode: WorkoutMode,
                          save: (JSON) -> Bool) -> Bool {
        let rows = byExercise[exercise] ?? displayed
        guard let row = rows.first(where: { $0.id == id }), row.input.isValid(for: mode),
              save(row.input.payload(for: mode)) else { return false }
        byExercise[exercise] = rows.filter { $0.id != id }
        return true
    }

    func previousMatches(rows: [WorkoutSetDraft], previous: [WorkoutSet]) -> [WorkoutSet?] {
        // Checking a row must not change any row’s Previous value.
        var ordinal = 0
        return rows.map { row in
            guard row.input.kind != "warm-up" else { return nil }
            defer { ordinal += 1 }
            return previous.indices.contains(ordinal) ? previous[ordinal] : nil
        }
    }

    mutating func append(for exercise: WorkoutExercise, previous: [WorkoutSet],
                         unit: String, kind: String? = nil, active: Bool = true) {
        var rows = rows(for: exercise, previous: previous, unit: unit, active: active)
        let ordinal = exercise.sets.filter { $0.fields["kind"] != "warm-up" }.count + rows.filter { $0.input.kind != "warm-up" }.count
        let next = previous.indices.contains(ordinal) ? previous[ordinal].workingDraft : nil
        let template = active ? next ?? suggestion(for: exercise, previous: previous) : nil
        var input = WorkoutSetInput(kind == "warm-up" ? nil : template, unit: unit)
        if let kind { input.kind = kind }
        rows.append(WorkoutSetDraft(id: UUID().uuidString.lowercased(), input: input))
        byExercise[exercise.id] = rows
    }

    private func suggestion(for exercise: WorkoutExercise, previous: [WorkoutSet]) -> WorkoutSet? {
        (exercise.sets.last(where: \.working) ?? previous.first(where: \.working))?.workingDraft
    }
}

// A confirmation can move a different draft under the same fingertip.
struct SetConfirmation {
    let number: Int
    let id: String
    let time: TimeInterval

    func replacesRecentRow(_ previous: SetConfirmation?) -> Bool {
        guard let previous else { return false }
        return previous.number == number && previous.id != id && time - previous.time < 0.4
    }
}
