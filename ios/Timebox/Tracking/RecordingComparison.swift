import SwiftUI
import TimeboxCore

struct RecordingComparison: View {
    let preview: JSON
    let title: String
    let draft: RecordingDraft
    let zone: TimeZone
    @Binding var selection: DateInterval?
    @State private var dragging: Bool?
    @State private var origin: DateInterval?
    @State private var details = false

    private let height: CGFloat = 220
    private var range: DateInterval { draft.range }
    private func y(_ at: Date) -> CGFloat {
        height * min(at, draft.axis.end).timeIntervalSince(draft.axis.start) / draft.axis.duration
    }
    private func clock(_ at: Date) -> String {
        var calendar = Calendar.current
        calendar.timeZone = zone
        let format = DateFormatter()
        format.timeZone = zone
        format.dateFormat = calendar.isDate(at, inSameDayAs: draft.bounds.start) ? "HH:mm" : "d MMM HH:mm"
        return format.string(from: at)
    }
    private func times(_ span: DateInterval) -> String {
        "\(clock(span.start)) – " + (span.end == .distantFuture ? "Running" : clock(span.end))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("RECORD FROM PLAN").font(.timeboxBody(12, weight: .semibold)).foregroundStyle(Color.actual)
            Text(title).font(.heading())
            Text("Planned \(times(draft.bounds))").foregroundStyle(Color.planned)
            HStack {
                Text(dragging.map { $0 ? "Adjusting start time" : "Adjusting end time" }
                     ?? "Drag either edge of \(title) to adjust its time.")
                Spacer()
                Button("Reset") { selection = nil }.frame(minHeight: 44).opacity(range == draft.bounds ? 0 : 1)
            }
            timeline
            Text("\(times(range)) · \(RecordingDraft.duration(range.duration))")
                .foregroundStyle(Color.actual).fontWeight(.semibold)
            if draft.affected.isEmpty {
                Text(draft.before.count == 1 ? "\(TrackingLabel.title(draft.before[0])) stays unchanged." : "No recorded time changes.")
                    .fontWeight(.semibold)
                Text("\(title) will be recorded from \(clock(range.start)) to \(clock(range.end)).")
            } else {
                warnings
            }
            if let trim = draft.suggestion {
                let edge = trim.start != range.start ? "Start at \(clock(trim.start))" : "End at \(clock(trim.end))"
                Button { selection = trim } label: {
                    Text("\(edge) and keep \(TrackingLabel.title(draft.before[0]))")
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(Capsule().stroke(Color.actualBorder))
                }
            }
            Text("Your plan and task completion stay unchanged.").font(.timeboxBody(13)).foregroundStyle(Color.muted)
        }
        .font(.timeboxBody(14))
    }

    @ViewBuilder private var warnings: some View {
        ForEach(draft.affected, id: \.id) { row in
            if let part = draft.overlap(row) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Replace \(RecordingDraft.duration(part.duration)) of \(TrackingLabel.title(row))")
                        .fontWeight(.semibold).foregroundStyle(Color.warningInk)
                    Text("\(times(part)) becomes \(title).")
                    ForEach(draft.retained(row), id: \.self) { kept in
                        Text(kept.end == .distantFuture ? "Tracking stays on from \(clock(kept.start))." : "Keeps \(times(kept)).")
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.warningSurface, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        let changes = draft.affected.filter { TrackingLabel.title($0) != title || $0["note"] != preview["replacement"]["note"] }
        if !changes.isEmpty {
            Button(details ? "Hide details" : "Review name and note changes ›") { details.toggle() }.frame(minHeight: 44)
            if details {
                ForEach(changes, id: \.id) { row in
                    Text("Existing: \(TrackingLabel.title(row))").fontWeight(.medium)
                    if let span = TrackingTime.interval(row) { Text(times(span)).foregroundStyle(Color.muted) }
                    Text(row["note"].string ?? "No note")
                }
                Text("After: \(title)").fontWeight(.medium)
                Text(preview["replacement"]["note"].string ?? "No note")
                Text("Kept time retains its original details.").foregroundStyle(Color.muted)
            }
        }
    }

    private var ticks: [Date] {
        var dates = [draft.axis.start, draft.axis.end, draft.bounds.start, draft.bounds.end]
        for span in draft.before.compactMap(TrackingTime.interval) {
            dates += [span.start, min(span.end, draft.axis.end)]
        }
        return dates.sorted().reduce(into: []) { result, date in
            if let last = result.last, y(date) - y(last) < 20 { return }
            result.append(date)
        }
    }

    private var timeline: some View {
        GeometryReader { proxy in
            let lane = (proxy.size.width - 55) / 2
            ZStack(alignment: .topLeading) {
                ForEach(ticks, id: \.self) { at in
                    HStack {
                        Text(clock(at).suffix(5)).font(.timeboxBody(11)).foregroundStyle(Color.muted)
                        Rectangle().fill(Color.hairline).frame(height: 1)
                    }.offset(y: y(at) - 7)
                }
                ForEach(draft.before, id: \.id) { row in
                    if let span = TrackingTime.interval(row) {
                        piece(TrackingLabel.title(row), span, lane).offset(x: 47)
                    }
                    if let part = draft.overlap(row) {
                        let h = y(part.end) - y(part.start)
                        RoundedRectangle(cornerRadius: 7).fill(Color.warningSurface)
                            .frame(width: lane, height: h)
                            .overlay(alignment: .leading) {
                                if h > 26 {
                                    Text("\(RecordingDraft.duration(part.duration)) overlap").font(.timeboxBody(12))
                                        .foregroundStyle(Color.warningInk).padding(.leading, 6).lineLimit(1)
                                }
                            }.offset(x: 47, y: y(part.start))
                    }
                    ForEach(draft.retained(row), id: \.self) { kept in
                        piece(TrackingLabel.title(row), kept, lane).offset(x: 55 + lane)
                    }
                }
                piece(title, range, lane, fresh: true).offset(x: 55 + lane)
                handle(true, lane: lane)
                handle(false, lane: lane)
            }
            .offset(y: 22)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) {
                    Text("BEFORE").frame(width: lane, alignment: .leading)
                    Text("AFTER").foregroundStyle(Color.actual)
                }.font(.timeboxBody(11, weight: .semibold)).padding(.leading, 47).offset(y: -10)
            }
        }.frame(height: height + 44).padding(.top, 8)
    }

    private func piece(_ name: String, _ span: DateInterval, _ lane: CGFloat, fresh: Bool = false) -> some View {
        let h = y(span.end) - y(span.start)
        return VStack(alignment: .leading, spacing: 3) {
            if h > 24 { Text(name).font(.timeboxBody(14, weight: .semibold)).lineLimit(1) }
            if h > 47 { Text(span.end == .distantFuture ? "Tracking →" : RecordingDraft.duration(span.duration)) }
            if fresh && h > 68 { Text(times(span)).lineLimit(1) }
        }
        .font(.timeboxBody(12)).foregroundStyle(fresh ? Color.actual : Color.ink)
        .padding(6).frame(width: lane, height: h, alignment: .topLeading).clipped()
        .background(fresh ? Color.actualRaised : Color.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if fresh { RoundedRectangle(cornerRadius: 8).stroke(Color.actual) } }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(times(span))")
        .offset(y: y(span.start))
    }

    private func handle(_ top: Bool, lane: CGFloat) -> some View {
        let edge = top ? range.start : range.end
        let close = y(range.end) - y(range.start) < 44
        let x = 55 + lane + lane * (close ? (top ? 0.25 : 0.75) : 0.5)
        return Capsule().fill(Color.actual).frame(width: 38, height: 5)
            .padding(2).background(Color.field, in: Capsule()).frame(width: 44, height: 44)
            .background(Color.actual.opacity(dragging == top ? 0.16 : 0), in: Circle())
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if origin == nil { origin = range }
                    dragging = top
                    selection = draft.resize(origin ?? range, top: top, seconds: value.translation.height / height * draft.axis.duration)
                }.onEnded { _ in dragging = nil; origin = nil })
            .accessibilityElement().accessibilityLabel(top ? "Start" : "End").accessibilityValue(clock(edge))
            .accessibilityAdjustableAction { direction in
                selection = draft.resize(range, top: top, seconds: direction == .increment ? 300 : -300)
            }
            .offset(x: x - 22, y: y(edge) - 22)
    }
}
