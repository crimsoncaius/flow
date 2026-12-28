import SwiftUI
import TimeboxCore

struct CalendarChooser: View {
    @State var kind: CalendarTrackerKind
    let trackers: [CalendarPeriod.Tracker]
    @Binding var selection: CalendarSelection
    let storage: AccountStorage
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var members: [CalendarPeriod.Tracker] { trackers.filter { $0.kind == kind } }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [CalendarPeriod.Tracker] {
        members.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Show on Calendar").font(.heading(23)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .font(.timeboxBody(14, weight: .medium)).foregroundStyle(Color.planned)
                    .frame(minWidth: 44, minHeight: 44)
            }
            categoryControl
            if !selection.visible.contains(CalendarLayer(kind)) {
                HStack {
                    Text(kind.title + " hidden on Calendar")
                    Spacer()
                    Button("Show") { selection.toggle(CalendarLayer(kind)) }
                        .frame(minWidth: 44, minHeight: 44)
                }
                .font(.timeboxBody(12)).foregroundStyle(Color.planned)
                .padding(.horizontal, 10).background(Color.planTint, in: .rect(cornerRadius: 10))
            }
            TextField("Search " + kind.title.lowercased(), text: $search)
                .font(.timeboxBody(13)).padding(.horizontal, 11)
                .frame(minHeight: 44).background(Color.field, in: .rect(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.gridSoft) }
                .accessibilityIdentifier("calendar.chooser.search")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    countLabel
                    Spacer(minLength: 0)
                    bulkButtons
                }
                VStack(alignment: .leading, spacing: 0) {
                    countLabel
                    bulkButtons
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matches.isEmpty {
                        Text("No matches. Try a different name.")
                            .font(.timeboxBody(13)).foregroundStyle(Color.muted).padding(12)
                    }
                    ForEach(matches) { tracker in
                        if tracker.id != matches.first?.id { Divider() }
                        row(tracker)
                    }
                }
                .padding(.horizontal, 12).background(Color.field, in: .rect(cornerRadius: 14))
            }
            .defaultScrollAnchor(.top)
            .id(kind)
            .scrollDismissesKeyboard(.interactively)
            Text("These choices apply to Month and Week. Tracking continues for hidden items.")
                .font(.timeboxBody(12)).foregroundStyle(Color.muted)
        }
        .foregroundStyle(Color.ink).buttonStyle(.plain).tint(.planned)
        .padding(16).background(Color.paper)
        .presentationDragIndicator(.visible)
    }

    private var categoryControl: some View {
        HStack(spacing: 3) {
            ForEach(CalendarTrackerKind.allCases) { category in
                Button {
                    kind = category
                    search = ""
                } label: {
                    Text(category.title + "  \(selectedCount(category))")
                        .font(.timeboxBody(13, weight: kind == category ? .medium : .regular))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(kind == category ? Color.field : .clear, in: .rect(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(category.title)
                .accessibilityValue("\(selectedCount(category)) selected")
                .accessibilityAddTraits(kind == category ? .isSelected : [])
            }
        }
        .padding(3).background(Color.card, in: .rect(cornerRadius: 11))
    }

    private var countLabel: some View {
        Text("\(selectedCount(kind)) of \(members.count) selected").foregroundStyle(Color.muted)
            .font(.timeboxBody(12)).accessibilityIdentifier("calendar.chooser.count")
    }

    @ViewBuilder private var bulkButtons: some View {
        if !matches.isEmpty {
            HStack(spacing: 9) {
                bulkButton(query.isEmpty ? "Select all" : "Select matches", visible: true)
                bulkButton(query.isEmpty ? "Clear" : "Clear matches", visible: false)
            }
        }
    }

    private func bulkButton(_ title: String, visible: Bool) -> some View {
        let disabled = matches.allSatisfy { selection.contains($0) == visible }
        return Button(title) {
            selection.set(matches.map(\.id), visible: visible, kind: kind, storage: storage)
        }
        .font(.timeboxBody(12)).foregroundStyle(disabled ? Color.muted : Color.planned)
        .frame(minWidth: 44, minHeight: 44).disabled(disabled)
    }

    private func row(_ tracker: CalendarPeriod.Tracker) -> some View {
        Toggle(isOn: Binding(get: { selection.contains(tracker) }, set: {
            selection.set([tracker.id], visible: $0, kind: kind, storage: storage)
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tracker.name).font(.timeboxBody(14))
                Text(tracker.cadence).font(.timeboxBody(12)).foregroundStyle(Color.muted)
            }
        }
        .toggleStyle(.switch).frame(minHeight: 58)
        .accessibilityLabel(tracker.name)
        .accessibilityHint(tracker.cadence)
        .accessibilityIdentifier("calendar.chooser." + tracker.id)
    }

    private func selectedCount(_ category: CalendarTrackerKind) -> Int {
        trackers.filter { $0.kind == category && selection.contains($0) }.count
    }
}
