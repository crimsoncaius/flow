import SwiftUI

struct UsageTimeline<App: Hashable, AppIcon: View, AppName: View>: View {
    let summary: UsageSummary<App>
    let icon: (App) -> AppIcon
    let name: (App) -> AppName
    let openApp: (App) -> Void

    private typealias Layout = UsageTimelineLayout<App>
    private typealias Hour = Layout.Hour

    @State private var zoom = Layout.defaultZoom
    @State private var adjustingZoom = false
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var viewport = Viewport()
    @State private var pinch: Pinch?
    @State private var selectedHour: Date?

    private final class Viewport {
        var offset: CGFloat = 0
        var height: CGFloat = 0
        var lastPinch: ContinuousClock.Instant?
    }

    private struct Pinch {
        let zoom: Double
        let elapsed: TimeInterval
        let point: CGFloat
    }

    private let gutter: CGFloat = 52
    private let endLabelHeight: CGFloat = 24

    var body: some View {
        if let layout = Layout(summary: summary, zoom: zoom) {
            if let selected = layout.hours.first(where: { $0.id == selectedHour }) {
                breakdown(selected)
            } else {
                VStack(spacing: 8) {
                    zoomControls
                    Text("Bars show the share used in each hour. Screen Time reports hourly totals only.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    timeline(layout)
                }
            }
        }
    }

    private var zoomControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    adjustingZoom.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.magnifyingglass")
                        Text("Zoom")
                        Text(zoomLabel).foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: adjustingZoom ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom")
                .accessibilityValue(zoomLabel)
                .accessibilityIdentifier("appActivity.timeline.zoom")
                Spacer(minLength: 8)
                Text("\(UsageSummary<App>.duration(summary.total)) app usage")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary).monospacedDigit()
            }

            if adjustingZoom {
                HStack(spacing: 12) {
                    Slider(value: $zoom, in: Layout.zoomRange) { Text("Zoom") }
                        .accessibilityValue(zoomLabel)
                        .accessibilityIdentifier("appActivity.timeline.zoomSlider")
                    Button("Reset zoom") { zoom = Layout.defaultZoom }
                        .font(.subheadline).frame(minHeight: 44)
                        .disabled(zoom == Layout.defaultZoom)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var zoomLabel: String {
        zoom.formatted(.number.precision(.fractionLength(0...1))) + "×"
    }

    private func timeline(_ layout: Layout) -> some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(layout.hours) { hour in
                    hourCell(hour)
                        .overlay(alignment: .topLeading) { guide(hour.interval.start) }
                        .offset(y: hour.offset)
                }
                guide(layout.interval.end).offset(y: layout.height)
            }
            .frame(height: layout.height + endLabelHeight, alignment: .top)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollPosition($position)
        .scrollDisabled(pinch != nil)
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            if pinch == nil {
                let point = value.startLocation.y
                pinch = Pinch(zoom: zoom, elapsed: layout.elapsedTime(at: viewport.offset + point), point: point)
            }
            if let pinch { zoom = Layout.clamp(pinch.zoom * value.magnification) }
        }.onEnded { _ in
            viewport.lastPinch = .now
            pinch = nil
        })
        .onScrollGeometryChange(for: CGSize.self) {
            CGSize(width: $0.contentOffset.y + $0.contentInsets.top, height: $0.containerSize.height)
        } action: { _, size in
            viewport.offset = size.width
            viewport.height = size.height
        }
        .onChange(of: zoom) { old, _ in
            guard let previous = Layout(summary: summary, zoom: old) else { return }
            let point = pinch?.point ?? viewport.height / 2
            let elapsed = pinch?.elapsed ?? previous.elapsedTime(at: viewport.offset + point)
            position.scrollTo(y: layout.scrollOffset(keeping: elapsed, at: point,
                                                     viewportHeight: max(0, viewport.height - endLabelHeight)))
        }
        .accessibilityIdentifier("appActivity.timeline")
    }

    private func guide(_ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(.secondary.opacity(0.22)).frame(height: 1)
            Text(UsageWindow.hourLabel(date)).font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary).lineLimit(1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func hourCell(_ hour: Hour) -> some View {
        if hour.entries.isEmpty {
            Color.clear
                .overlay(alignment: .leading) {
                    if hour.isGapStart {
                        Text("No reported activity")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.leading, gutter + 19)
                    }
                }
                .frame(height: hour.height)
        } else {
            let height = hour.height
            let select = {
                if pinch != nil { return }
                if let last = viewport.lastPinch, last.duration(to: .now) < .milliseconds(180) { return }
                position.scrollTo(y: viewport.offset)
                selectedHour = hour.id
            }
            Button(action: select) {
                HStack(spacing: 12) {
                    ZStack {
                        Rectangle().fill(.secondary.opacity(0.12))
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.secondary.opacity(0.9))
                            .frame(height: hour.usageHeight)
                    }
                    .frame(width: 7, height: height)
                    hourLabel(hour)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .visualEffect { content, geometry in
                            let visible = geometry.bounds(of: .scrollView(axis: .vertical)) ?? .zero
                            let room = max(0, (height - geometry.size.height) / 2 - 8)
                            let shift = max(visible.minY + 8, min(0, visible.maxY - geometry.size.height - 8))
                            return content.offset(y: max(-room, min(room, shift)))
                        }
                }
                .padding(.leading, gutter)
                .frame(height: height)
                .clipped()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation {
                Button(action: select) {
                    Text("App usage, \(range(hour))")
                    ForEach(hour.entries.prefix(2), id: \.key) { entry in
                        name(entry.key)
                    }
                }
                .accessibilityValue("\(duration(hour.total)) · \(appCount(hour))")
                .accessibilityHint("Show app breakdown")
            }
        }
    }

    private func hourLabel(_ hour: Hour) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                let size: CGFloat = switch hour.density {
                case .marker: 16
                case .compact: 20
                case .standard, .detailed: 24
                }
                HStack(spacing: -4) {
                    ForEach(hour.entries.prefix(2), id: \.key) { entry in
                        appIcon(entry.key, size: size)
                    }
                }
                if hour.density != .marker {
                    if let first = hour.entries.first, hour.entries.count == 1 {
                        name(first.key).lineLimit(1)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) {
                                ForEach(Array(hour.entries.prefix(2).enumerated()), id: \.element.key) { index, entry in
                                    if index > 0 { Text("&") }
                                    name(entry.key)
                                }
                                if hour.entries.count > 2 { Text("+\(hour.entries.count - 2)") }
                            }.fixedSize(horizontal: true, vertical: false)
                            Text(appCount(hour)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(duration(hour.total)).monospacedDigit()
                        .foregroundStyle(hour.density == .compact ? .secondary : .primary)
                }
                if hour.density == .standard || hour.density == .detailed {
                    Image(systemName: "chevron.right").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            if hour.density == .detailed && hour.entries.count > 1 {
                appShares(hour)
            }
        }
        .font(hour.density == .compact ? .caption.weight(.medium) : .subheadline.weight(.medium))
        .padding(.trailing, 3)
    }

    private func appShares(_ hour: Hour) -> some View {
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

    private func breakdown(_ hour: Hour) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Button { selectedHour = nil } label: {
                    Label("Back", systemImage: "chevron.left").frame(minHeight: 44)
                }
                Text(range(hour)).font(.title2).accessibilityAddTraits(.isHeader)
                Text("\(duration(hour.total, precise: true)) of app usage")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(hour.entries, id: \.key) { entry in
                    Button {
                        selectedHour = nil
                        openApp(entry.key)
                    } label: {
                        HStack(spacing: 8) {
                            appIcon(entry.key, size: 24).accessibilityHidden(true)
                            name(entry.key)
                            Spacer(minLength: 0)
                            Text(duration(entry.value, precise: true)).monospacedDigit()
                            Image(systemName: "chevron.right")
                                .font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .accessibilityIdentifier("appActivity.timeline.breakdown")
    }

    private func appIcon(_ app: App, size: CGFloat) -> some View {
        icon(app).frame(width: 24, height: 24)
            .scaleEffect(size / 24)
            .frame(width: size, height: size)
    }

    private func appCount(_ hour: Hour) -> String {
        hour.entries.count == 1 ? "1 app" : "\(hour.entries.count) apps"
    }

    private func duration(_ seconds: TimeInterval, precise: Bool = false) -> String {
        if seconds < 60 { return seconds < 1 ? "<1s" : "\(Int(seconds))s" }
        let minutes = UsageSummary<App>.duration(seconds)
        let remainder = Int(seconds) % 60
        return precise && remainder > 0 ? "\(minutes) \(remainder)s" : minutes
    }

    private func range(_ hour: Hour) -> String {
        "\(UsageWindow.hourLabel(hour.interval.start))–\(UsageWindow.hourLabel(hour.interval.end))"
    }
}
