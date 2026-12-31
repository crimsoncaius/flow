import Foundation
import Testing
import TimeboxCore
@testable import Timebox

struct SavedDayTests {
    private let zone = TimeZone(identifier: "Asia/Singapore")!
    private let now = Date(timeIntervalSince1970: 1_798_688_000)

    @Test func previewExpiresAt72HoursAndRejectsTimeRollback() {
        let verification = SavedDayVerification(date: now, uptime: 300, zone: zone)
        let limit: TimeInterval = 72 * 3600
        #expect(verification.remaining(now: now.addingTimeInterval(limit - 1), uptime: 300 + limit - 1) == 1)
        #expect(verification.remaining(now: now.addingTimeInterval(limit), uptime: 300 + limit) == nil)
        #expect(verification.remaining(now: now.addingTimeInterval(-10), uptime: 305) == nil)
        #expect(verification.remaining(now: now.addingTimeInterval(10), uptime: 10) == nil)
        #expect(verification.remaining(now: now.addingTimeInterval(10), uptime: 500) == nil)
    }

    @Test func olderCredentialsStillDecodeWithoutAllowingLocalViewing() throws {
        let old = Data(#"{"credential":{"refresh":"pre-preview","id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"}}"#.utf8)
        let decoded = try JSONDecoder().decode(StoredAccount.self, from: old)
        guard case .credential(let refresh, let id, let verified) = decoded else {
            Issue.record("Couldn’t restore the previous credential format")
            return
        }
        #expect(refresh == "pre-preview")
        #expect(id != nil && verified == nil)
    }

    @Test func existingReaderProjectsSavedEditsAndFreezesConfirmedRunningTime() throws {
        let owner = UUID()
        let origin = URL(string: "https://preview-tests.example.test")!
        let clock = ReportingClock(timeZone: zone)
        let today = clock.dayInterval(containing: now)
        let left = today.start.addingTimeInterval(-1800)
        let recorded = today.start.addingTimeInterval(1800)
        let day = clock.dateKey(for: now)
        let yesterday = clock.dateKey(for: left)
        let stop = recorded.addingTimeInterval(600)
        let running = today.start.addingTimeInterval(3600)
        let confirmed: JSON = [
            "revision": 1, "tasks": ["timezone": .string(zone.identifier), "items": []],
            "online_blocks": [1],
            "days": [
                ["date": .string(yesterday), "time_blocks": [
                    ["id": 1, "lane": "planned", "name": "Overnight", "start_at": TrackingTime.stamp(left),
                     "end_at": TrackingTime.stamp(recorded)]
                ]],
                ["date": .string(day), "time_blocks": [
                    ["id": 2, "lane": "planned", "name": "Reading", "start_minute": 540, "end_minute": 600]
                ], "actual_blocks": [
                    ["actual_block": ["id": 3, "name": "Recorded", "start_at": TrackingTime.stamp(recorded),
                                      "end_at": TrackingTime.stamp(stop)], "duration_seconds": 600],
                    ["actual_block": ["id": 4, "name": "Running", "start_at": TrackingTime.stamp(running)],
                     "duration_seconds": 720]
                ]]
            ]
        ]
        var edits = PlannerJournal()
        _ = try edits.append(["kind": "block_edit", "target": 2, "date": .string(day), "values": ["name": "Reading edit"]])
        let encoded = try JSONEncoder().encode(edits)
        let writer = try AccountStorage(origin: origin, id: owner)
        defer { try? AccountStorage.erase(origin: origin, id: owner) }
        defer { writer.close() }
        try writer.transaction {
            try writer.write(JSONEncoder().encode(confirmed), for: "planner")
            try writer.write(encoded, for: "outbox")
        }
        let visibleTime = today.start.addingTimeInterval(7200)
        let preview = try #require(try SavedDay.read(origin: origin, owner: owner, zone: zone, now: visibleTime))
        #expect(preview.date == today.start)
        #expect(preview.items.map(\.title) == ["Overnight", "Recorded", "Running", "Reading edit"])
        #expect(preview.items[0].interval.start == left)
        #expect(preview.items[1].interval.end == stop)
        #expect(preview.items[2].interval.end == running.addingTimeInterval(720))
        #expect(preview.actualAwaitingSync)
        #expect(try writer.read("outbox") == encoded)
        #expect(try SavedDay.read(origin: origin, owner: owner, zone: zone, now: today.end) == nil)
        #expect(try SavedDay.read(origin: origin, owner: owner, zone: .gmt, now: visibleTime) == nil)
        #expect(throws: AccountStorage.Failure.self) {
            try SavedDay.read(origin: origin, owner: UUID(), zone: zone, now: visibleTime)
        }
    }

    @Test func emptySavedDayIsAValidPreview() throws {
        let date = ReportingClock(timeZone: zone).dateKey(for: now)
        let empty: JSON = ["days": [["date": .string(date), "time_blocks": [], "actual_blocks": []]]]
        let frame = try #require(SavedDay.project(snapshot: empty, journal: PlannerJournal(),
                                                  pendingTracking: false, zone: zone, now: now))
        #expect(frame.items.isEmpty && !frame.actualAwaitingSync)
    }
}
