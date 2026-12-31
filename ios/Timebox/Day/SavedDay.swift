import Foundation
import TimeboxCore

struct SavedDayVerification: Codable, Sendable {
    let date: Date
    let uptime: TimeInterval
    let zone: TimeZone

    static var enabled: Bool {
        #if TIMEBOX_DEV || TIMEBOX_SAVED_DAY_PREVIEW
        true
        #else
        false
        #endif
    }

    static var uptime: TimeInterval {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(mach_continuous_time()) * Double(scale.numer) / Double(scale.denom) / 1e9
    }

    func remaining(now: Date = .now, uptime: TimeInterval = Self.uptime) -> TimeInterval? {
        let wall = now.timeIntervalSince(date)
        let elapsed = uptime - self.uptime
        guard wall >= 0, elapsed >= 0, abs(wall - elapsed) <= 5 else { return nil }
        let remaining = 72 * 3600 - max(wall, elapsed)
        return remaining > 0 ? remaining : nil
    }
}

struct SavedDay: Sendable {
    let date: Date
    let zone: TimeZone
    let items: [DayItem]
    let actualAwaitingSync: Bool

    static func read(origin: URL, owner: UUID, zone: TimeZone, now: Date = .now) throws -> Self? {
        let storage = try AccountStorage(origin: origin, id: owner, readOnly: true)
        let decoder = JSONDecoder()
        guard let bytes = try storage.read("planner") else { return nil }
        let snapshot = try decoder.decode(JSON.self, from: bytes)
        guard let revision = snapshot["revision"].int,
              revision >= 0, snapshot["tasks"]["timezone"].string == zone.identifier else { return nil }
        let journal = try storage.read("outbox").map { try decoder.decode(PlannerJournal.self, from: $0) }
            ?? PlannerJournal()
        let pendingTracking: Bool
        do {
            let tracking = try storage.read("activity-v1").map { try decoder.decode(TrackingJournal.self, from: $0) }
            pendingTracking = tracking.map { $0.origin != origin || $0.account != owner || $0.hasPending } ?? false
        } catch {
            pendingTracking = true
        }
        return project(snapshot: snapshot, journal: journal, pendingTracking: pendingTracking, zone: zone, now: now)
    }

    static func project(snapshot: JSON, journal: PlannerJournal, pendingTracking: Bool,
                        zone: TimeZone, now: Date) -> Self? {
        let axis = DayAxis(clock: ReportingClock(timeZone: zone, now: { now }))
        let today = axis.clock.dayInterval(containing: now)
        let date = axis.clock.dateKey(for: now)
        let projection = PlannerProjection(snapshot: snapshot, journal: journal)
        guard let day = projection.days.first(where: { $0["date"].string == date }),
              case .array = day["time_blocks"] else { return nil }
        let online = Set(snapshot["online_blocks"].array.compactMap(\.int))
        var seen = Set<Int>()
        let planned = axis.neighbors(now).flatMap { neighbor -> [DayItem] in
            let key = axis.clock.dateKey(for: neighbor)
            let day = projection.days.first { $0["date"].string == key }
            return (day?["time_blocks"].array ?? []).compactMap { row in
                guard row["lane"] == "planned",
                      let item = DayItem.planned(row, on: neighbor, axis: axis, grid: !online.contains(row.id)),
                      item.interval.start < today.end, item.interval.end > today.start,
                      seen.insert(row.id).inserted else { return nil }
                return item
            }
        }
        var awaiting = pendingTracking
        let actual = day["actual_blocks"].array.compactMap { entry -> DayItem? in
            let row = entry["actual_block"]
            guard let start = DayAxis.parse(row["start_at"]),
                  let duration = entry["duration_seconds"].double, duration > 0 else {
                awaiting = true
                return nil
            }
            if row["end_at"].isNull {
                awaiting = true
                let confirmedEnd = max(start, today.start).addingTimeInterval(duration)
                guard confirmedEnd <= today.end, confirmedEnd <= now else { return nil }
                return DayItem.recording(row, now: confirmedEnd, axis: axis)
            }
            return DayItem.recording(row, now: now, axis: axis)
        }
        if case .array = day["actual_blocks"] {} else { awaiting = true }
        return Self(date: today.start, zone: zone, items: (planned + actual).sorted {
            $0.interval.start < $1.interval.start
        }, actualAwaitingSync: awaiting)
    }
}
