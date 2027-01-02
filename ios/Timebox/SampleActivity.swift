#if TIMEBOX_DEV && targetEnvironment(simulator)
import SwiftUI
import TimeboxCore

/// Exercise the report views with synthetic data without asking for Screen Time access.
struct SampleActivity: View {
    let surface: String

    var body: some View {
        let clock = SampleDay.clock
        let day = clock.dayInterval(containing: clock.now)
        if surface == "timeline" {
            UsageTimeline(summary: summary(day), icon: { _ in Image(systemName: "app") },
                          name: { Text($0) }, openApp: { _ in })
        } else {
            ActivityComparison(axis: DayAxis(clock: clock), day: day,
                               records: [["id": 1, "name": "Walk", "start_at": "2026-12-16T03:00:00Z",
                                          "end_at": "2026-12-16T03:30:00Z"]],
                               now: clock.now, continuous: false, onReadingDate: { _ in })
        }
    }

    private func summary(_ day: DateInterval) -> UsageSummary<String> {
        var summary = UsageSummary<String>(window: day)
        summary.record("Clock", at: day.start, duration: 1200)
        summary.record("Maps", at: day.start.addingTimeInterval(6 * 3600), duration: 1800)
        return summary
    }
}
#endif
