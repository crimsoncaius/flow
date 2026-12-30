import SwiftUI

struct UsageTimeline<App: Hashable, AppIcon: View, AppName: View>: View {
    let summary: UsageSummary<App>
    @Binding var expanded: Set<Date>
    let icon: (App) -> AppIcon
    let name: (App) -> AppName
    let openApp: (App) -> Void

    var body: some View {
        Text("Screen Time reports hourly totals. Individual sessions aren’t available.")
            .font(.footnote).foregroundStyle(.secondary)
        ForEach(summary.timeline()) { section in
            HStack {
                Text(section.period.rawValue).font(.system(.headline, weight: .regular))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(UsageSummary<App>.duration(section.total)).font(.footnote).monospacedDigit()
            }
            .foregroundStyle(.secondary)
            VStack(spacing: 4) {
                ForEach(section.hours) { hour in
                    card(hour).padding(.leading, 54)
                        .overlay(alignment: .leading) { axis(hour.interval) }
                    if let gap = hour.gapAfter { gapRow(gap) }
                }
            }
        }
    }

    private func axis(_ interval: DateInterval) -> some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                Text(UsageWindow.hourLabel(interval.end))
                Spacer(minLength: 0)
                Text(UsageWindow.hourLabel(interval.start))
            }
            Text(UsageWindow.hourLabel(interval.start))
        }
        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        .frame(width: 46, alignment: .leading)
        .padding(.vertical, 5)
        .accessibilityHidden(true)
    }

    private func card(_ hour: UsageHourBlock<App>) -> some View {
        let isExpanded = expanded.contains(hour.id)
        let mixed = hour.entries.count > 1
        let minHeight = max(mixed ? 84 : 50, 50 + 82 * min(1, hour.total / (35 * 60)))
        let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4,
                                          bottomTrailingRadius: 14, topTrailingRadius: 14)
        return VStack(spacing: 0) {
            Button {
                if isExpanded { expanded.remove(hour.id) } else { expanded.insert(hour.id) }
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        HStack(spacing: -6) {
                            ForEach(hour.entries.prefix(2), id: \.key) { entry in
                                icon(entry.key).frame(width: 29, height: 29)
                            }
                        }.accessibilityHidden(true)
                        if mixed {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 4) {
                                    ForEach(Array(hour.entries.prefix(2).enumerated()), id: \.element.key) { index, entry in
                                        if index > 0 { Text("&") }
                                        name(entry.key)
                                    }
                                    if hour.entries.count > 2 { Text("+\(hour.entries.count - 2)") }
                                }.fixedSize(horizontal: true, vertical: false)
                                Text("\(hour.entries.count) apps")
                            }
                        } else if let app = hour.entries.first {
                            name(app.key)
                        }
                        Spacer(minLength: 0)
                        Text(UsageSummary<App>.duration(hour.total)).monospacedDigit()
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if mixed { appShares(hour) }
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: minHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue("\(UsageWindow.hourLabel(hour.interval.start))–\(UsageWindow.hourLabel(hour.interval.end))")
            .accessibilityHint(isExpanded ? "Collapse app breakdown" : "Expand app breakdown")
            if isExpanded {
                Divider().padding(.horizontal, 12)
                ForEach(hour.entries, id: \.key) { entry in
                    Button { openApp(entry.key) } label: {
                        HStack(spacing: 8) {
                            icon(entry.key).frame(width: 24, height: 24).accessibilityHidden(true)
                            name(entry.key)
                            Spacer(minLength: 0)
                            Text(UsageSummary<App>.duration(entry.value)).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .background(.secondary.opacity(0.11))
        .overlay(alignment: .leading) {
            Rectangle().fill(.secondary.opacity(0.65)).frame(width: 3)
        }
        .clipShape(shape)
    }

    private func appShares(_ hour: UsageHourBlock<App>) -> some View {
        GeometryReader { geometry in
            let gap = min(2, geometry.size.width / CGFloat(2 * hour.entries.count))
            let available = geometry.size.width - gap * CGFloat(hour.entries.count - 1)
            HStack(spacing: gap) {
                ForEach(Array(hour.entries.enumerated()), id: \.element.key) { index, entry in
                    Rectangle().fill(.secondary.opacity(index.isMultiple(of: 2) ? 0.85 : 0.5))
                        .frame(width: available * (entry.value / hour.total))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 5).accessibilityHidden(true)
    }

    private func gapRow(_ gap: DateInterval) -> some View {
        Text("\(UsageSummary<App>.duration(gap.duration)) · No reported activity")
            .font(.caption2).foregroundStyle(.secondary)
            .padding(.leading, 13).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: 0, y: geometry.size.height))
                    }.stroke(.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .accessibilityHidden(true)
            }
            .padding(.leading, 55)
    }
}
