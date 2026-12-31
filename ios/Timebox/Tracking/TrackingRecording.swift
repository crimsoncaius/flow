import SwiftUI
import TimeboxCore

struct TrackingIntervalRow: View {
    let row: JSON
    var effect: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(TrackingLabel.title(row)).font(.timeboxBody(15, weight: .medium))
                if let start = TrackingTime.parse(row["start_at"]) {
                    HStack(spacing: 4) {
                        Text(start, format: .dateTime.day().month().hour().minute())
                        Text("–")
                        if let end = TrackingTime.parse(row["end_at"]) {
                            Text(end, format: .dateTime.day().month().hour().minute())
                        } else { Text("Running") }
                    }
                    .font(.timeboxBody(13)).foregroundStyle(Color.muted)
                }
                if let note = row["note"].string { Text(note).font(.timeboxBody(14)) }
            }
            Spacer(minLength: 0)
            if let effect { Text(effect).font(.timeboxBody(13, weight: .semibold)) }
        }
    }
}

struct TrackingRecording: View {
    static let actionTitle = "Record Actual as planned"

    let store: TrackingStore
    let plan: JSON
    @Environment(\.dismiss) private var dismiss
    @State private var preview: JSON?
    @State private var selection: DateInterval?
    @State private var saving = false
    @State private var problem: String?

    private var planned: JSON { store.snapshot["plans"].array.first { $0.id == plan.id } ?? plan }

    var body: some View {
        Group {
            if let preview, let bounds = TrackingTime.interval(preview) {
                let draft = RecordingDraft(bounds: bounds, rows: preview["conflicts"].array, selection: selection)
                let replacement = preview["replacement"].merging([
                    "task_title": planned["task_title"], "task": planned["task"], "task_type": planned["task_type"]
                ])
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        if preview["stale"] == true {
                            Text("Records changed. Review this updated preview before confirming again.").foregroundStyle(Color.warningInk)
                        }
                        RecordingComparison(preview: preview, title: TrackingLabel.title(replacement), draft: draft,
                                            zone: store.timeZone, selection: $selection).id(preview["fingerprint"].string)
                    }.padding(20)
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Button("Cancel") { dismiss() }.frame(minWidth: 76, minHeight: 50)
                        let label = draft.affected.isEmpty ? "Record \(RecordingDraft.duration(draft.range.duration))"
                            : "Record and replace \(RecordingDraft.duration(draft.replaced))"
                        Button { save() } label: {
                            Text(saving ? "Recording…" : label).frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(Color.onActual).background(Color.actual, in: Capsule())
                        }.accessibilityIdentifier("tracking.confirmRecording")
                    }.font(.timeboxBody(15, weight: .medium)).padding(.horizontal, 20).padding(.vertical, 8)
                        .background(Color.field)
                }.toolbar(.hidden, for: .navigationBar)
            } else {
                Form {
                    if let problem { Text(problem).foregroundStyle(.red) }
                    Section {
                        TrackingIntervalRow(row: planned).foregroundStyle(Color.planned)
                    } footer: {
                        Text("Records the elapsed part of this plan and keeps the Task open. You can review any overlapping recordings first.")
                    }
                    Button(Self.actionTitle) { save() }.accessibilityIdentifier("tracking.recordAsPlanned")
                    if saving { ProgressView() }
                }
                .navigationTitle(Self.actionTitle).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
    }

    private func save() {
        guard !saving else { return }
        problem = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                let result = try await store.record(planID: plan.id, preview: preview, adjustment: selection)
                if result["status"] == "confirmation_required" { selection = nil; preview = result }
                else { dismiss() }
            } catch { problem = TrackingStore.message(error) }
        }
    }
}
