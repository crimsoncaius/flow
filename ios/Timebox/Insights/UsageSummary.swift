import Foundation
import ManagedSettings

/// The host chooses a report surface and time window. Usage stays in the extension.
enum UsageSurface: String {
    case overview, timeline, apps, lane, total, evidence

    func reportContext(customized: Bool) -> String {
        customized ? "\(rawValue).excludingApps" : rawValue
    }
}

enum UsageExclusions {
    static let bundleIDs: Set<String> = [
        // The report runs in its own .activity bundle. Match the host apps from Config/*.xcconfig.
        "com.caiuschew.flow", "com.timebox.ios", "com.timebox.ios.review", "com.timebox.ios.dev",
        // Exact IDs from the iOS runtime. Other Apple apps still count.
        "com.apple.Preferences", "com.apple.springboard", "com.apple.Spotlight",
        "com.apple.SleepLockScreen", "com.apple.UIKit.OverlayUI"
    ]

    static var builtInTokens: Set<ApplicationToken> {
        Set(bundleIDs.compactMap { Application(bundleIdentifier: $0).token })
    }
}

/// The report can only read the app's picker preferences. The writer belongs to the host target.
struct AppExclusionFile {
    let directory: URL
    var url: URL { directory.appendingPathComponent("ExcludedApps.plist") }

    static func shared(in bundle: Bundle = .main) -> Self? {
        guard let id = bundle.bundleIdentifier,
              let group = bundle.object(forInfoDictionaryKey: "TimeboxActivityGroup") as? String,
              group == "group." + (id.hasSuffix(".activity") ? id : id + ".activity"),
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return Self(directory: root.appendingPathComponent("ActivityPreferences", isDirectory: true))
    }

    func read<Token: Hashable & Decodable>(_ type: Token.Type) throws -> Set<Token> {
        try PropertyListDecoder().decode(Set<Token>.self, from: Data(contentsOf: url))
    }
}

/// Screen Time returns hourly buckets, not session boundaries. Index by elapsed time so
/// the repeated hour on a 25-hour day has its own place on the Day axis.
struct UsageSummary<App: Hashable> {
    let interval: DateInterval
    let days: [DateInterval]
    private var excludedTokens: Set<App>
    private(set) var buckets: [Date: [App: TimeInterval]] = [:]
    private(set) var apps: [App: TimeInterval] = [:]
    private(set) var pickups: [App: Int] = [:]
    private(set) var history: [[App: TimeInterval]]
    var total: TimeInterval { apps.values.reduce(0, +) }
    func dailyTotals(for app: App?) -> [TimeInterval?] {
        history.map { day in
            // No applications returned for a date can also mean missing Screen Time history.
            guard !day.isEmpty else { return nil }
            if let app { return day[app] ?? 0 }
            return day.values.reduce(0, +)
        }
    }
    var hourStarts: [Date] {
        stride(from: 0.0, to: interval.duration, by: 3600).map { interval.start.addingTimeInterval($0) }
    }

    init(window: DateInterval, calendar: Calendar = .current, excludedTokens: Set<App> = []) {
        self.excludedTokens = excludedTokens
        // Only a full week in the device zone can be split into local days inside the sandbox.
        // Other filters are an exact Reporting Day or the hours surrounding a draft.
        if window.duration > 6 * 86400 {
            days = (0..<7).compactMap { index in
                calendar.date(byAdding: .day, value: index, to: window.start)
                    .flatMap { calendar.dateInterval(of: .day, for: $0) }
            }
        } else {
            days = [window]
        }
        interval = days.last ?? window
        history = Array(repeating: [:], count: days.count)
    }

    mutating func record(_ app: App, bundleID: String? = nil, at date: Date, duration: TimeInterval, pickups: Int = 0) {
        guard !excludedTokens.contains(app) else { return }
        if let bundleID, UsageExclusions.bundleIDs.contains(bundleID) {
            excludedTokens.insert(app)
            // An earlier segment for the same token may have lacked a bundle identifier.
            for index in history.indices { history[index][app] = nil }
            if apps.removeValue(forKey: app) != nil {
                self.pickups[app] = nil
                for hour in buckets.keys {
                    buckets[hour]?[app] = nil
                    if buckets[hour]?.isEmpty == true { buckets[hour] = nil }
                }
            }
            return
        }
        guard duration > 0, let index = days.firstIndex(where: { $0.start <= date && date < $0.end }) else { return }
        history[index][app, default: 0] += duration
        guard index == days.count - 1 else { return }
        let start = UsageWindow.hour(at: date, in: interval).start
        buckets[start, default: [:]][app, default: 0] += duration
        apps[app, default: 0] += duration
        self.pickups[app, default: 0] += pickups
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 60 { return "<1m" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h" + (minutes % 60 == 0 ? "" : " \(minutes % 60)m")
    }
}

struct UsageTimelineLayout<App: Hashable> {
    struct Hour: Identifiable {
        enum Density {
            case marker, compact, standard, detailed
        }

        let interval: DateInterval
        let entries: [(key: App, value: TimeInterval)]
        let offset: Double
        let height: Double
        let isGapStart: Bool

        var id: Date { interval.start }
        var total: TimeInterval { entries.reduce(0) { $0 + $1.value } }
        var usageHeight: Double { height * min(1, total / interval.duration) }
        var density: Density {
            if total < 60 && usageHeight < 10 { return .marker }
            if usageHeight < 28 { return .compact }
            if usageHeight < 64 { return .standard }
            return .detailed
        }
    }

    static var zoomRange: ClosedRange<Double> { 0.5...12 }
    static var defaultZoom: Double { 1 }

    let interval: DateInterval
    let hours: [Hour]
    private let zoom: Double

    var height: Double { interval.duration * Self.pointsPerSecond(zoom) }

    init?(summary: UsageSummary<App>, zoom: Double) {
        let reported = summary.buckets.keys.sorted()
        guard let first = reported.first, let last = reported.last else { return nil }
        self.zoom = Self.clamp(zoom)
        let end = UsageWindow.hour(at: last, in: summary.interval).end
        interval = DateInterval(start: first, end: end)
        let scale = Self.pointsPerSecond(zoom)
        hours = summary.hourStarts.lazy.filter { first <= $0 && $0 <= last }.map { start in
            let hour = UsageWindow.hour(at: start, in: summary.interval)
            let entries = summary.buckets[start, default: [:]].sorted { $0.value > $1.value }
            return Hour(interval: hour, entries: entries, offset: hour.start.timeIntervalSince(first) * scale,
                        height: hour.duration * scale,
                        isGapStart: entries.isEmpty && summary.buckets[start.addingTimeInterval(-3600)] != nil)
        }
    }

    static func clamp(_ zoom: Double) -> Double {
        min(zoomRange.upperBound, max(zoomRange.lowerBound, zoom))
    }

    func elapsedTime(at offset: Double) -> TimeInterval {
        min(interval.duration, max(0, offset / Self.pointsPerSecond(zoom)))
    }

    func scrollOffset(keeping elapsed: TimeInterval, at point: Double, viewportHeight: Double) -> Double {
        let target = elapsed * Self.pointsPerSecond(zoom) - point
        return min(max(0, height - viewportHeight), max(0, target))
    }

    private static func pointsPerSecond(_ zoom: Double) -> Double { 4 * clamp(zoom) / 60 }
}

enum UsageWindow {
    static func hourLabel(_ start: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: start)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let first = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)
        let repeated = first.map { start.timeIntervalSince($0) > 60 } ?? false
        return String(format: "%02d:%02d", hour, minute) + (repeated ? "²" : "")
    }

    static func hour(at date: Date, in interval: DateInterval) -> DateInterval {
        let index = floor(date.timeIntervalSince(interval.start) / 3600)
        let start = interval.start.addingTimeInterval(index * 3600)
        return DateInterval(start: start, end: min(interval.end, start.addingTimeInterval(3600)))
    }

    static func reportWindow(day: DateInterval, calendar: Calendar = .current) -> DateInterval {
        guard calendar.dateInterval(of: .day, for: day.start) == day,
              let week = calendar.date(byAdding: .day, value: -6, to: day.start) else { return day }
        return DateInterval(start: week, end: day.end)
    }

    static func surroundingHours(_ range: DateInterval, calendar: Calendar = .current) -> DateInterval {
        guard let first = calendar.dateInterval(of: .hour, for: range.start),
              let last = calendar.dateInterval(of: .hour, for: range.end) else { return range }
        return DateInterval(start: first.start, end: range.end == last.start ? range.end : last.end)
    }
}
