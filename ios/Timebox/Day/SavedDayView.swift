import SwiftUI
import TimeboxCore

struct SavedDayView<Status: View>: View {
    let day: SavedDay
    let scroll: DayScrollRelay
    @ViewBuilder var status: () -> Status
    @AppStorage("day.showWeek") private var showWeek = true
    @AppStorage("day.listMode") private var listMode = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let axis = DayAxis(clock: ReportingClock(timeZone: day.zone))
        let format = Date.FormatStyle(timeZone: day.zone)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Day").font(.heading(27, weight: .ultraLight)).tracking(-1.2)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("timebox.title")
                    .frame(minHeight: 48, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(day.date.formatted(format.weekday(.wide)) + " · Today")
                        .font(.timeboxBody(12)).foregroundStyle(Color.planned)
                    Text(day.date.formatted(format.day().month(.wide)))
                        .font(.heading(23, weight: .ultraLight)).tracking(-1.04)
                }
                .frame(minHeight: 48, alignment: .leading)
                .padding(.vertical, textSize.isAccessibilitySize ? 1 : 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, textSize.isAccessibilitySize ? 0 : 10)
            .foregroundStyle(Color.ink)
            if showWeek {
                if textSize.isAccessibilitySize {
                    Text(day.date, format: format.weekday(.abbreviated).month(.abbreviated).day())
                        .font(.headline).frame(minHeight: 44)
                        .accessibilityHidden(true)
                } else {
                    DayWeekStrip(axis: axis, date: day.date).accessibilityHidden(true)
                }
            }
            status()
            TimelineView(.periodic(from: .now, by: 30)) { context in
                DaySchedule(model: nil, axis: axis, scrollMemory: scroll, date: .constant(day.date),
                            now: context.date, items: day.items, scale: .constant(1), listMode: listMode,
                            actualAwaitingSync: day.actualAwaitingSync)
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .environment(\.calendar, axis.calendar)
        .environment(\.timeZone, day.zone)
    }
}
