import SwiftUI
import TimeboxCore

struct WorkoutSetTable: View {
    let definition: WorkoutDefinition
    let rows: [WorkoutSetDraft]
    let previous: [WorkoutSet?]
    let unit: String
    let restSeconds: Int?
    let onUpdate: (WorkoutSetDraft) -> Void
    let onConfirm: (WorkoutSetDraft) -> Bool
    let onRemove: (WorkoutSetDraft) -> Void
    let onAppend: () -> Void
    let onUncheck: (WorkoutSet) -> Void
    let onRest: () -> Void
    @State private var lastConfirmation: SetConfirmation?
    @FocusState private var focusedField: Field?

    private struct Field: Hashable {
        let row: String
        let key: String
    }

    private var mode: WorkoutMode { definition.mode }

    // Make each set a direct List row so its swipe action travels with its ID.
    var body: some View {
        Group {
            if !rows.isEmpty { headings }
            ForEach(Array(rows.enumerated()), id: \.element.id) { offset, row in
                VStack(alignment: .leading, spacing: 2) {
                    if let set = row.saved, set.done {
                        recordedRow(set, number: offset + 1, previous: previous[offset])
                    } else {
                        draftRow(row, number: offset + 1, previous: previous[offset])
                    }
                    if !row.input.notes.isEmpty {
                        Text(row.input.notes).font(.caption).foregroundStyle(Color.muted).padding(.leading, 50)
                    }
                }
                .buttonStyle(.borderless)
                .swipeActions(edge: .trailing) {
                    Button("Delete set", systemImage: "trash", role: .destructive) {
                        if focusedField?.row == row.id { focusedField = nil }
                        onRemove(row)
                    }
                }
            }
            if let restSeconds { footer(restSeconds).buttonStyle(.borderless) }
            else if rows.allSatisfy({ $0.saved?.done == true }) { appendButton.buttonStyle(.borderless) }
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
        .listRowSeparator(.hidden)
    }

    private var headings: some View {
        HStack(spacing: 6) {
            Text("Set").frame(width: 44)
            if restSeconds != nil { Text("Previous").frame(maxWidth: .infinity) }
            if mode.usesWeight { Text(loadHeading(unit)).frame(maxWidth: .infinity) }
            Text(repsHeading).frame(maxWidth: .infinity)
            Image(systemName: "checkmark").frame(width: 44)
        }
        .font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
        .lineLimit(2).multilineTextAlignment(.center)
        .accessibilityHidden(true)
    }

    private var repsHeading: String {
        switch mode {
        case .seconds: "Seconds"
        case .unilateral: "Reps / side"
        default: "Reps"
        }
    }

    private func loadHeading(_ unit: String) -> String {
        switch mode {
        case .perHand: "\(unit)/hand"
        case .added: "+\(unit)"
        case .assisted: "Assist (\(unit))"
        default: unit
        }
    }

    private func recordedRow(_ set: WorkoutSet, number: Int, previous: WorkoutSet?) -> some View {
        let input = WorkoutSetInput(set, unit: unit)
        return HStack(spacing: 6) {
            setNumber(number, kind: input.kind)
            if restSeconds != nil { previousValue(previous) }
            if mode.usesWeight {
                recordedValue(input.weight, label: "\(mode.loadLabel) (\(input.unit))", set: set) {
                    if input.unit != unit { Text(input.unit).font(.caption2).foregroundStyle(Color.muted) }
                }
            }
            recordedValue(recordedReps(input), label: repsHeading, set: set) { EmptyView() }
            Button { onUncheck(set) } label: {
                check("checkmark", foreground: Color.onActual, background: Color.actual)
            }
            .accessibilityLabel("Uncheck set \(number)")
            .accessibilityIdentifier("workouts.set.recorded")
        }
    }

    private func recordedReps(_ input: WorkoutSetInput) -> String {
        if mode == .seconds { return input.seconds }
        if input.split {
            return "\(input.left.isEmpty ? "–" : input.left) / \(input.right.isEmpty ? "–" : input.right)"
        }
        return input.reps
    }

    private func recordedValue<Detail: View>(_ value: String, label: String, set: WorkoutSet,
                                             @ViewBuilder detail: () -> Detail) -> some View {
        VStack(spacing: 0) {
            Text(value.isEmpty ? "–" : value).font(.subheadline.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.65)
            detail()
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(set.done ? Color.actualSurface : Color.card, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value.isEmpty ? "Empty" : value)
    }

    private func draftRow(_ row: WorkoutSetDraft, number: Int, previous: WorkoutSet?) -> some View {
        HStack(spacing: 6) {
            setNumber(number, kind: row.input.kind)
            if restSeconds != nil {
                previousValue(previous) { previous in
                    var edited = row
                    edited.input.copyMeasurements(from: previous)
                    onUpdate(edited)
                }
            }
            if mode.usesWeight {
                VStack(spacing: 0) {
                    input("\(mode.loadLabel) (\(row.input.unit))", row: row, key: "weight", value: \.weight, decimal: true)
                    if row.input.unit != unit { Text(row.input.unit).font(.caption2).foregroundStyle(Color.muted) }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 8))
            }
            repInputs(row)
            let valid = row.input.isValid(for: mode)
            Button {
                let tap = SetConfirmation(number: number, id: row.id, time: ProcessInfo.processInfo.systemUptime)
                guard !tap.replacesRecentRow(lastConfirmation), onConfirm(row) else { return }
                lastConfirmation = tap
                if focusedField?.row == row.id { focusedField = nil }
            } label: {
                check("checkmark", foreground: valid ? Color.actual : Color.disabledContent,
                      background: valid ? Color.actualTint : Color.disabledContainer)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(valid ? Color.actual : Color.clear))
            }
            .disabled(!valid)
            .accessibilityLabel("Confirm set \(number)")
            .accessibilityIdentifier("workouts.set.confirm")
        }
    }

    @ViewBuilder private func repInputs(_ row: WorkoutSetDraft) -> some View {
        if mode == .seconds {
            dose("Seconds", row: row, key: "seconds", value: \.seconds)
        } else if row.input.split {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    dose("Left reps", row: row, key: "left", value: \.left).frame(minWidth: 28)
                    dose("Right reps", row: row, key: "right", value: \.right).frame(minWidth: 28)
                }
                VStack(spacing: 4) {
                    dose("Left reps", row: row, key: "left", value: \.left)
                    dose("Right reps", row: row, key: "right", value: \.right)
                }
            }
        } else {
            dose(mode == .unilateral ? "Reps per side" : "Reps", row: row, key: "reps", value: \.reps)
        }
    }

    private func dose(_ label: String, row: WorkoutSetDraft, key: String,
                      value: WritableKeyPath<WorkoutSetInput, String>) -> some View {
        input(label, row: row, key: key, value: value)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 8))
    }

    private func input(_ label: String, row: WorkoutSetDraft, key: String,
                       value: WritableKeyPath<WorkoutSetInput, String>, decimal: Bool = false) -> some View {
        TextField("–", text: binding(row, value))
            .textFieldStyle(.plain).keyboardType(decimal ? .decimalPad : .numberPad)
            .font(.subheadline.weight(.medium).monospacedDigit())
            .multilineTextAlignment(.center).foregroundStyle(Color.ink)
            .padding(.horizontal, 2).frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .focused($focusedField, equals: Field(row: row.id, key: key))
            .accessibilityLabel(label).accessibilityIdentifier("workouts.set.\(key)")
    }

    private func binding<Value>(_ row: WorkoutSetDraft, _ path: WritableKeyPath<WorkoutSetInput, Value>) -> Binding<Value> {
        Binding(get: { row.input[keyPath: path] }, set: { value in
            var edited = row
            edited.input[keyPath: path] = value
            onUpdate(edited)
        })
    }

    private func previousValue(_ value: WorkoutSet?, onCopy: ((WorkoutSet) -> Void)? = nil) -> some View {
        Group {
            if let value, let onCopy {
                Button { onCopy(value) } label: {
                    Text(value.measurement(for: mode, compact: true))
                        .foregroundStyle(Color.planned)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Previous set, \(value.measurement(for: mode))")
                .accessibilityHint("Copy measurements")
            } else {
                Text(value?.measurement(for: mode, compact: true) ?? "–")
                    .foregroundStyle(Color.muted).frame(maxWidth: .infinity)
                    .accessibilityHidden(value == nil)
            }
        }
        .font(.caption.monospacedDigit()).multilineTextAlignment(.center)
        .lineLimit(3).minimumScaleFactor(0.8)
    }

    private func setNumber(_ number: Int, kind: String) -> some View {
        let marker = switch kind {
        case "warm-up": "W"
        case "drop": "D"
        case "failure": "F"
        default: ""
        }
        return VStack(spacing: 0) {
            Text(number.formatted()).font(.subheadline.weight(.semibold).monospacedDigit())
            if !marker.isEmpty { Text(marker).font(.caption2.weight(.semibold)) }
        }
        .foregroundStyle(Color.ink).frame(width: 44, height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind == "working" ? "Set \(number)" : "Set \(number), \(kind)")
    }

    private func check(_ icon: String, foreground: Color, background: Color) -> some View {
        Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(foreground)
            .frame(width: 44, height: 44).background(background, in: RoundedRectangle(cornerRadius: 8))
    }

    private func footer(_ seconds: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { appendButton; restButton(seconds) }
            VStack(alignment: .trailing, spacing: 8) { appendButton; restButton(seconds) }
        }
    }

    private var appendButton: some View {
        Button(action: onAppend) {
            HStack(spacing: 6) { Image(systemName: "plus"); Text("Add set") }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.planned)
                .lineLimit(1).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(Color.planTint, in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityIdentifier("workouts.set.add")
    }

    private func restButton(_ restSeconds: Int) -> some View {
        let duration = String(format: "%d:%02d", restSeconds / 60, restSeconds % 60)
        return Button(action: onRest) {
            HStack(spacing: 6) {
                Image(systemName: "timer")
                Text(duration)
            }
            .font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Color.planned)
            .fixedSize().padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
            .background(Color.planTint, in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("Start exercise rest")
        .accessibilityValue(TrackingLabel.elapsed(restSeconds))
    }
}
