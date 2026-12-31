import Foundation
import TimeboxCore

struct RecordingDraft {
    let bounds: DateInterval
    let range: DateInterval
    let before: [JSON]
    let axis: DateInterval

    init(bounds: DateInterval, rows: [JSON], selection: DateInterval?) {
        self.bounds = bounds
        range = selection ?? bounds
        before = rows
        let spans = rows.compactMap(TrackingTime.interval)
        let first = min(bounds.start, spans.map(\.start).min() ?? bounds.start)
        let last = max(bounds.end, spans.map(\.end).filter { $0 != .distantFuture }.max() ?? bounds.end)
        axis = DateInterval(start: first, end: spans.contains { $0.end == .distantFuture } ? last.addingTimeInterval(900) : last)
    }

    var affected: [JSON] {
        before.filter { TrackingTime.overlaps($0, start: range.start, end: range.end) }
    }

    func overlap(_ row: JSON) -> DateInterval? {
        guard let span = TrackingTime.interval(row), span.start < range.end, span.end > range.start else { return nil }
        return DateInterval(start: max(span.start, range.start), end: min(span.end, range.end))
    }

    var replaced: TimeInterval { affected.compactMap(overlap).reduce(0) { $0 + $1.duration } }

    func retained(_ row: JSON) -> [DateInterval] {
        guard let span = TrackingTime.interval(row) else { return [] }
        guard let part = overlap(row) else { return [span] }
        var pieces: [DateInterval] = []
        if span.start < part.start { pieces.append(DateInterval(start: span.start, end: part.start)) }
        if span.end > part.end { pieces.append(DateInterval(start: part.end, end: span.end)) }
        return pieces
    }

    var suggestion: DateInterval? {
        guard before.count == 1, let span = TrackingTime.interval(before[0]), span.end != .distantFuture,
              let part = overlap(before[0]) else { return nil }
        if part.start == range.start && part.end < range.end { return DateInterval(start: part.end, end: range.end) }
        if part.end == range.end && part.start > range.start { return DateInterval(start: range.start, end: part.start) }
        return nil
    }

    func resize(_ origin: DateInterval, top: Bool, seconds: Double) -> DateInterval {
        let delta = (seconds / 300).rounded() * 300
        let minimum = min(300, origin.duration)
        if top {
            let start = max(bounds.start, min(origin.start.addingTimeInterval(delta), origin.end.addingTimeInterval(-minimum)))
            return DateInterval(start: start, end: origin.end)
        }
        let end = min(bounds.end, max(origin.end.addingTimeInterval(delta), origin.start.addingTimeInterval(minimum)))
        return DateInterval(start: origin.start, end: end)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "<1 min" }
        return Int(seconds) == 3600 ? "1 hour" : "\(Int(seconds) / 60) min"
    }
}
