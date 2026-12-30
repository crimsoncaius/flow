import Foundation

public struct RecurringLink: Identifiable, Equatable, Sendable {
    public let id: Int
    public let title: String

    public init(id: Int, title: String) {
        self.id = id
        self.title = title
    }
}

public struct HabitDefinition: Identifiable, Equatable, Sendable {
    public let id: Int
    public let rule: RecurringDraft
    public let task: RecurringLink?

    public init?(_ row: JSON, axis: DayAxis) {
        guard row.id > 0, row["title"].string != nil else { return nil }
        id = row.id
        rule = RecurringDraft(row, axis: axis)
        task = row["linked_template_id"].int.map {
            RecurringLink(id: $0, title: row["linked_task_title"].string ?? "Recurring task")
        }
    }

    public static func body(rule: RecurringDraft, link: RecurringLink?, axis: DayAxis, creationID: UUID? = nil) -> JSON {
        var body = rule.rule(axis)
        body["title"] = .string(rule.title.trimmingCharacters(in: .whitespacesAndNewlines))
        body["linked_template_id"] = link.map { .int($0.id) } ?? .null
        if let creationID { body["creation_id"] = .string(creationID.uuidString) }
        return body
    }
}

public enum HabitAssignment: Equatable, Sendable {
    case off
    case newHabit
    case existing(RecurringLink)

    public var title: String {
        switch self {
        case .off: "Off"
        case .newHabit: "New habit"
        case let .existing(link): link.title
        }
    }

    public var fields: JSON {
        switch self {
        case .off: ["habit_id": .null]
        case .newHabit: ["create_habit": true]
        case let .existing(link): ["habit_id": .int(link.id)]
        }
    }
}

extension RecurringDraft {
    public func cadenceMatches(_ other: RecurringDraft, axis: DayAxis) -> Bool {
        let keys = ["mode", "frequency", "interval", "weekdays", "month_day", "quota_count"]
        return rule(axis).fields(keys) == other.rule(axis).fields(keys)
    }
}
