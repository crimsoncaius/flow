import Foundation

public enum CalendarMode: String, CaseIterable, Sendable {
    case month, week

    public func bounds(containing date: Date, dates: InsightDates) -> ClosedRange<Date> {
        dates.start(date, unit: rawValue)...dates.periodEnd(from: date, every: 1, unit: rawValue)
    }
}

public enum CalendarTrackerKind: String, CaseIterable, Identifiable, Sendable {
    case habit, goal

    public var id: Self { self }
    public var title: String { self == .habit ? "Habits" : "Time Goals" }
}

public struct CalendarPeriod: Sendable {
    public struct Block: Identifiable, Sendable {
        public let id: Int
        public let name: String
        public let startMinute: Double
        public let endMinute: Double
        public let minutes: Double
        public let goalIDs: Set<String>

        init?(_ row: JSON) {
            guard let id = row["id"].int, let name = row["name"].string,
                  let start = row["start_minute"].double, let end = row["end_minute"].double,
                  let minutes = row["minutes"].double else { return nil }
            self.id = id
            self.name = name
            startMinute = max(0, min(start, 1440))
            endMinute = max(startMinute, min(end, 1440))
            self.minutes = max(0, minutes)
            goalIDs = Set(row["goal_ids"].array.compactMap(\.string))
        }
    }

    public struct Day: Sendable {
        public let planned: [Block]
        public let actual: [Block]
        public let completed: [String]

        init(_ row: JSON) {
            planned = row["planned"].array.compactMap(Block.init)
            actual = row["actual"].array.compactMap(Block.init)
            completed = row["completed"].array.compactMap(\.string)
        }

        public func contributions(to goalID: String) -> [Block] {
            actual.filter { $0.goalIDs.contains(goalID) }
        }
    }

    public struct Tracker: Identifiable, Sendable {
        public struct Entry: Sendable {
            public enum State: String, Sendable {
                case met, missed, open, excused, upcoming, none, recorded

                public var label: String {
                    switch self {
                    case .met: "Completed"
                    case .none: "No session"
                    default: rawValue.capitalized
                    }
                }
            }

            public let state: State
            public let minutes: Double
            public let count: Int
            public let summary: String
            public let progress: Double?

            init?(_ row: JSON) {
                guard let value = row["state"].string, let state = State(rawValue: value) else { return nil }
                self.state = state
                minutes = row["minutes"].double ?? 0
                count = row["count"].int ?? 0
                summary = row["summary"].string ?? ""
                progress = row["progress"].double.map { max(0, min($0, 1)) }
            }
        }

        public let id: String
        public let kind: CalendarTrackerKind
        public let name: String
        public let cadence: String
        public let days: [String: Entry]

        init?(_ row: JSON) {
            guard let id = row["id"].string, let name = row["name"].string,
                  let value = row["kind"].string, let kind = CalendarTrackerKind(rawValue: value) else { return nil }
            self.id = id
            self.kind = kind
            self.name = name
            cadence = row["cadence"].string ?? ""
            days = row["days"].object.compactMapValues(Entry.init)
        }
    }

    public let today: String
    public let start: String
    public let end: String
    public let days: [String: Day]
    public let trackers: [Tracker]

    public init?(_ row: JSON) {
        guard let today = row["today"].string, let start = row["start"].string,
              let end = row["end"].string else { return nil }
        self.today = today
        self.start = start
        self.end = end
        let mappedDays = row["days"].array.compactMap { day in
            day["date"].string.map { ($0, Day(day)) }
        }
        days = Dictionary(mappedDays, uniquingKeysWith: { first, _ in first })
        trackers = row["trackers"].array.compactMap(Tracker.init)
    }
}

public struct CalendarTrackerChoices: Codable, Sendable {
    private var idsByKind: [String: [String]] = [:]

    public init() {}

    public func ids(_ kind: CalendarTrackerKind) -> [String] { idsByKind[kind.rawValue] ?? [] }

    public mutating func set(_ ids: [String], for kind: CalendarTrackerKind) {
        idsByKind[kind.rawValue] = ids
    }

    @discardableResult
    public mutating func initialize(from period: CalendarPeriod) -> Bool {
        var changed = false
        for kind in CalendarTrackerKind.allCases where idsByKind[kind.rawValue] == nil {
            let defaults = period.trackers.lazy.filter { $0.kind == kind }.prefix(2).map(\.id)
            guard !defaults.isEmpty else { continue }
            set(Array(defaults), for: kind)
            changed = true
        }
        return changed
    }
}
