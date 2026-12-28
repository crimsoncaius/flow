import Foundation
import TimeboxCore

enum CalendarLayer: String, CaseIterable, Identifiable {
    case planned = "Planned"
    case actual = "Actual"
    case habits = "Habits"
    case goals = "Time Goals"

    var id: Self { self }

    var kind: CalendarTrackerKind? {
        switch self {
        case .habits: .habit
        case .goals: .goal
        case .planned, .actual: nil
        }
    }

    init(_ kind: CalendarTrackerKind) {
        self = kind == .habit ? .habits : .goals
    }
}

struct CalendarSelection {
    private static let slot = "calendar-trackers.v1"

    var mode = CalendarMode.month
    var date: Date?
    var visible = Set(CalendarLayer.allCases)
    private var choices: CalendarTrackerChoices?
    var focus: String?
    var folded: Set<CalendarTrackerKind> = []
    var expanded: Set<CalendarTrackerKind> = []

    var lanes: [CalendarLayer] { [CalendarLayer.planned, .actual].filter(visible.contains) }

    mutating func toggle(_ layer: CalendarLayer) {
        if visible.remove(layer) == nil {
            visible.insert(layer)
            if let kind = layer.kind { folded.remove(kind) }
        } else if let kind = layer.kind, let focus, choices?.ids(kind).contains(focus) == true {
            self.focus = nil
        }
    }

    mutating func toggleFocus(_ id: String) {
        focus = focus == id ? nil : id
    }

    func active(_ trackers: [CalendarPeriod.Tracker]) -> CalendarPeriod.Tracker? {
        let available = trackers.filter { visible.contains(CalendarLayer($0.kind)) && contains($0) }
        if let focus, let selected = available.first(where: { $0.id == focus }) { return selected }
        return mode == .month && lanes.isEmpty ? available.first : nil
    }

    func contains(_ tracker: CalendarPeriod.Tracker) -> Bool { choices?.ids(tracker.kind).contains(tracker.id) == true }

    func shown(_ trackers: [CalendarPeriod.Tracker], kind: CalendarTrackerKind) -> [CalendarPeriod.Tracker] {
        let chosen = trackers.filter { $0.kind == kind && contains($0) }
        guard !expanded.contains(kind), chosen.count > 3 else { return chosen }
        let recent = (choices?.ids(kind) ?? []).filter { id in chosen.contains { $0.id == id } }
        var ids = Set(recent.prefix(3))
        if let focus, recent.contains(focus), !ids.contains(focus) {
            ids.remove(recent[2])
            ids.insert(focus)
        }
        return chosen.filter { ids.contains($0.id) }
    }

    @MainActor mutating func restore(from storage: AccountStorage, period: CalendarPeriod) {
        if choices == nil {
            choices = (try? storage.read(Self.slot)).flatMap { try? JSONDecoder().decode(CalendarTrackerChoices.self, from: $0) }
                ?? CalendarTrackerChoices()
        }
        if choices?.initialize(from: period) == true { save(to: storage) }
    }

    @MainActor mutating func set(_ ids: [String], visible: Bool, kind: CalendarTrackerKind, storage: AccountStorage) {
        var current = choices ?? CalendarTrackerChoices()
        let changed = Set(ids)
        let remaining = current.ids(kind).filter { !changed.contains($0) }
        current.set(visible ? ids + remaining : remaining, for: kind)
        choices = current
        if visible { folded.remove(kind) }
        if current.ids(kind).count <= 3 { expanded.remove(kind) }
        if let focus, !visible && changed.contains(focus) { self.focus = nil }
        save(to: storage)
    }

    @MainActor private func save(to storage: AccountStorage) {
        guard let choices, let data = try? JSONEncoder().encode(choices) else { return }
        try? storage.write(data, for: Self.slot)
    }
}
