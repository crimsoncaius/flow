import SwiftUI
import TimeboxCore

/// One elapsed-time axis for three reporting dates keeps overnight cards intact.
/// Recenter only after a scroll settles so a midnight crossing cannot interrupt a pan.
struct DaySchedule: View {
    let model: DayModel?
    let axis: DayAxis
    let scrollMemory: DayScrollRelay
    @Binding var date: Date
    let now: Date
    let items: [DayItem]
    @Binding var scale: Double
    var showApps = false
    var showAppHour: (DateInterval) -> Void = { _ in }
    let listMode: Bool
    var todayRequest = 0
    var edit: DayBlockEdit? = nil
    var actualAwaitingSync = false
    var open: (DayItem) -> Void = { _ in }
    var add: (Date, Bool, JSON?) -> Void = { _, _, _ in }
    var chooseTask: () -> Void = {}
    var setTime: (JSON) -> Void = { _ in }

    @Environment(DayAssistant.self) private var assistant: DayAssistant?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var listID: String?
    @State private var anchor = Anchor()
    @State private var pinch: (scale: Double, instant: Date, y: CGFloat)?
    @State private var drag: Drag?
    @State private var editDrag: EditDrag?
    @GestureState private var adjustingTime = false
    @State private var hint: String?
    @State private var cue: Cue?
    @GestureState private var holding = false

    // The current pixel offset does not change the drawing. Keep it out of observation.
    private final class Anchor {
        var y: CGFloat = 0
        var height: CGFloat = 0
        var nextTop: Date?
        var openingTop: Date?
        var scrolled = false
        var suppressSwipe = false
        var lastPinch: ContinuousClock.Instant?
    }

    // A two-finger release can also deliver a tap to the card or empty lane
    // under the last finger, after MagnifyGesture has already ended.
    private var acceptsTap: Bool { edit == nil && acceptsBlockTap }
    private var acceptsBlockTap: Bool {
        guard (edit == nil || edit?.canSwitch == true), pinch == nil, drag == nil, !holding else { return false }
        guard let lastPinch = anchor.lastPinch else { return true }
        return lastPinch.duration(to: .now) > .milliseconds(180)
    }

    private struct Drag {
        let item: DayItem
        let edge: DayItem.Drag
        let origin: Date
        var interval: DateInterval
        var finger: CGFloat
        var direction = 0
    }

    private struct EditDrag {
        let original: DateInterval
        let origin: Date
        let edge: DayItem.Drag
    }

    private struct Cue: Equatable {
        let date: Date
        let title: String
        let symbol: String
    }

    private var readOnly: Bool { model == nil }
    private var planning: Bool { model?.planning == true }
    private var selected: Date { axis.day(date) }
    private var first: Date { axis.shift(date, by: readOnly ? 0 : -1) }
    private var last: Date { axis.shift(date, by: readOnly ? 1 : 2) }
    private var hour: CGFloat { DayViewport.defaultHour * DayViewport.zoom(scale) }
    private var viewport: DayViewport {
        DayViewport(axis: axis, selected: selected, scale: scale, height: anchor.height)
    }
    private let appWidth: CGFloat = 72
    private let gutter: CGFloat = 44
    private let gap: CGFloat = 6

    private func y(_ instant: Date) -> CGFloat { instant.timeIntervalSince(first) * hour / 3600 }
    private func instant(_ y: CGFloat) -> Date { first.addingTimeInterval(y / hour * 3600) }
    private var focusY: CGFloat { viewport.readingLine }

    private var draft: DayItem? {
        guard let item = assistant?.range?.card(axis), item.interval.start < last,
              item.interval.end > first else { return nil }
        return item
    }

    var body: some View {
        VStack(spacing: 0) {
            if listMode || typeSize.isAccessibilitySize || voiceOver {
                list
            } else if let model, planning {
                planningWorkspace(model)
            } else {
                HStack(spacing: gap) {
                    Color.clear.frame(width: gutter, height: 1)
                    heading(false)
                    heading(true)
                    if showApps {
                        VStack(spacing: 1) {
                            Text("APPS").font(.timeboxBody(10.5, weight: .medium)).tracking(0.94)
                            ScreenTimeReport(surface: .total, interval: axis.clock.dayInterval(containing: selected))
                                .frame(height: 15)
                        }
                        .frame(width: appWidth)
                        .accessibilityIdentifier("day.appActivity")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .padding(.bottom, showApps ? 0 : -8)
                timeline
            }
        }
        .foregroundStyle(Color.ink)
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: assistant?.answerVisit?.flight?.id) { view, offset in
            view.offset(x: offset).opacity(1 - abs(offset) / 40)
        } keyframes: { _ in
            MoveKeyframe(18 * (assistant?.answerVisit?.flight?.direction ?? 0))
            CubicKeyframe(0, duration: 0.41)
        }
    }

    private func planningWorkspace(_ model: DayModel) -> some View {
        GeometryReader { geometry in
            let remaining = geometry.size.width - 24 - gutter - gap * 2
            let railWidth = min(152, max(112, remaining * 0.38))
            HStack(alignment: .top, spacing: gap) {
                VStack(spacing: 8) {
                    planningHeading("Planned").padding(.leading, gutter + gap)
                    timeline
                }
                VStack(spacing: 8) {
                    Button(action: chooseTask) { planningHeading("Tasks to plan") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("day.tasks")
                        .accessibilityHint("Browse all available tasks.")
                    PlanningTaskRail(model: model, date: date, setTime: setTime) { draft in
                        date = draft.interval.start
                        open(draft)
                    }
                }
                .frame(width: railWidth)
                .disabled(model.saving)
            }
            .padding(.horizontal, 12)
        }
        .onChange(of: model.drafts.map(\.id)) { previous, _ in
            // An occupied slot can move the nearest available time beyond the viewport.
            guard let added = model.drafts.first(where: { !previous.contains($0.id) }),
                  y(added.interval.start) < anchor.y || y(added.interval.end) > anchor.y + anchor.height else { return }
            visit(added.interval.start)
        }
    }

    private func planningHeading(_ title: String) -> some View {
        Text(title.uppercased()).font(.timeboxBody(10.5, weight: .medium)).tracking(0.94)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Color.planned).accessibilityLabel(title).accessibilityAddTraits(.isHeader)
    }

    private func laneItems(_ actual: Bool) -> [DayItem] {
        let day = axis.clock.dayInterval(containing: date)
        return items.filter { $0.actual == actual && $0.interval.start < day.end && $0.interval.end > day.start }
    }

    private func heading(_ actual: Bool) -> some View {
        let day = axis.clock.dayInterval(containing: date)
        let duration = laneItems(actual).reduce(0.0) { sum, item in
            sum + (item.interval.intersection(with: day)?.duration ?? 0)
        }
        let name = actual ? "Actual" : "Planned"
        let length = DayAxis.length(duration)
        let awaiting = actual && actualAwaitingSync
        let title = awaiting ? "Actual · Awaiting sync" : duration > 0 ? "\(name) \(length)" : name
        return Text(title.uppercased())
            .font(.timeboxBody(10.5, weight: .medium)).tracking(0.94)
            .lineLimit(showApps ? 2 : 1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(actual ? Color.actual : Color.planned)
            .accessibilityLabel(awaiting ? title : "\(name), \(length)").accessibilityAddTraits(.isHeader)
    }

    @GestureState private var previewX: CGFloat = 0

    private var timelineContent: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: gap) {
                Color.clear.frame(width: gutter)
                background(false)
                if !planning {
                    background(true)
                    if showApps { Color.card.frame(width: appWidth) }
                }
            }
            grid
            HStack(alignment: .top, spacing: gap) {
                Color.clear.frame(width: gutter)
                lane(false)
                if !planning {
                    lane(true)
                    if showApps { appLane }
                }
            }
        }
        .overlay(alignment: .topLeading) { DayNowLine(now: now, window: DateInterval(start: first, end: last), hour: hour, leading: gutter + gap) }
        .frame(height: y(last)).padding(.horizontal, planning ? 0 : 12)
    }

    private var appLane: some View {
        VStack(spacing: 0) {
            ForEach(axis.neighbors(date), id: \.self) { day in
                let window = axis.clock.dayInterval(containing: day)
                Group {
                    if day <= now {
                        ScreenTimeReport(surface: .lane, interval: window)
                            .allowsHitTesting(false)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: appWidth, height: window.duration * hour / 3600)
                .clipped()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { point in
            let date = instant(point.y)
            guard acceptsTap, date <= now else { return }
            showAppHour(UsageWindow.hour(at: date, in: axis.clock.dayInterval(containing: date)))
        }
    }

    private var timeline: some View {
        ScrollView {
            timelineContent
                .offset(x: previewX)
                .overlay {
                    if previewX != 0 {
                        GeometryReader { proxy in
                            let direction = previewX < 0 ? 1 : -1
                            let center = instant(anchor.y + focusY)
                            let other = viewport.adjacent(from: center, by: direction).instant
                            timelineContent
                                .frame(width: proxy.size.width)
                                .offset(x: previewX + CGFloat(direction) * proxy.size.width,
                                        y: y(center) - y(other))
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
        }
        .scrollPosition($scroll)
        .modifier(ScrollHeaderFade())
        .scrollIndicators(.hidden)
        .coordinateSpace(name: "day.scroll")
        .scrollDisabled(drag != nil || editDrag != nil || pinch != nil)
        .simultaneousGesture(zoom)
        .simultaneousGesture(swipe)
        .onScrollGeometryChange(for: CGSize.self) {
            CGSize(width: $0.contentOffset.y + $0.contentInsets.top, height: $0.containerSize.height)
        } action: { _, size in
            let previousHeight = anchor.height
            anchor.y = size.width
            anchor.height = size.height
            // The launch status and navigation bar can shrink the first layout. Keep
            // Today at one third until a pan, a saved position or a deep link wins.
            if size.height > 0 && size.height != previousHeight {
                if previousHeight == 0 {
                    jump()
                } else if edit == nil, !anchor.scrolled, let opening = anchor.openingTop,
                          axis.day(now) == selected, scrollMemory.memory.top(on: selected, axis: axis) == opening {
                    scrollMemory.memory.clear(on: selected, axis: axis)
                    jump()
                }
            }
            if readOnly && anchor.scrolled && size.height > 0 {
                scrollMemory.memory.remember(top: instant(size.width), on: selected, axis: axis)
            }
            updateCue()
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { anchor.scrolled = true }
            if phase == .idle && anchor.scrolled && drag == nil && pinch == nil && edit == nil { settle() }
        }
        .onChange(of: selected, initial: true) { _, _ in jump() }
        .onChange(of: axis.zone) { _, _ in
            anchor.nextTop = nil
            jump()
        }
        .onChange(of: assistant?.range, initial: true) { _, _ in updateCue() }
        .onChange(of: assistant?.highlights) { _, _ in updateCue() }
        .onChange(of: assistant?.landing, initial: true) { _, landing in
            guard let assistant, let landing else { return }
            let answer = assistant.answerVisit
            if answer?.selected != nil { answer?.originTop = instant(anchor.y) }
            visit(landing.instant, restoring: answer?.selected == nil ? answer?.originTop : nil)
            assistant.consume(landing)
        }
        .onChange(of: (model?.loaded(date) ?? true)) { _, loaded in
            if loaded && !anchor.scrolled { jump() }
        }
        .onChange(of: scale) { old, _ in
            let previous = DayViewport(axis: axis, selected: date, scale: old, height: anchor.height)
            let point = pinch?.y ?? focusY
            let held = pinch?.instant ?? previous.instant(anchor.y + point)
            let top = viewport.top(showing: held, at: point)
            scrollMemory.memory.remember(top: top, on: selected, axis: axis)
            scroll.scrollTo(y: y(top))
        }
        .onChange(of: todayRequest) { _, _ in
            scrollMemory.memory.clear(on: selected, axis: axis)
            anchor.nextTop = nil
            jump()
        }
        .onChange(of: holding) { _, pressed in
            if !pressed { drag = nil }
        }
        .onChange(of: adjustingTime) { _, pressed in
            if !pressed, editDrag != nil { finishEditDrag() }
        }
        .task(id: drag?.direction) { await autoScroll() }
        .overlay(alignment: .top) { readout }
        .overlay(alignment: .bottom) { offscreenCue }
        .task(id: hint) {
            guard hint != nil else { return }
            do { try await Task.sleep(for: .seconds(3)); hint = nil } catch {}
        }
        .onDisappear {
            if anchor.scrolled && anchor.height > 0 {
                scrollMemory.memory.remember(top: instant(anchor.y), on: selected, axis: axis)
            }
        }
        .accessibilityIdentifier("day.timeline")
    }

    private func updateCue() {
        let start: Date
        let end: Date
        let title: String
        if let range = assistant?.range, let item = range.card(axis) {
            start = item.interval.start
            end = item.interval.end
            title = range.name
        } else if let assistant, let target = assistant.arrivals.first(where: { assistant.highlights.contains($0.id) }) {
            start = target.instant
            end = target.end ?? start
            title = target.name
        } else {
            cue = nil
            return
        }
        let symbol: String
        if axis.day(start) != selected { symbol = "calendar" }
        else if y(end) <= anchor.y { symbol = "arrow.up" }
        else if y(start) >= anchor.y + anchor.height { symbol = "arrow.down" }
        else { cue = nil; return }
        let next = Cue(date: start, title: title, symbol: symbol)
        if cue != next { cue = next }
    }

    private func visit(_ instant: Date, restoring savedTop: Date? = nil) {
        let top = savedTop ?? viewport.top(showing: instant)
        scrollMemory.memory.remember(top: top, on: instant, axis: axis)
        if axis.day(instant) == selected {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { scroll.scrollTo(y: y(top)) }
        } else {
            anchor.nextTop = top
            date = instant
        }
    }

    @ViewBuilder private var offscreenCue: some View {
        if let cue, let assistant, drag == nil {
            Button { visit(cue.date) } label: {
                Label("\(cue.title) · \(axis.label(cue.date, relativeTo: selected))", systemImage: cue.symbol)
                    .font(.timeboxBody(13, weight: .semibold)).lineLimit(1)
                    .padding(.vertical, 10).padding(.horizontal, 12)
                    .foregroundStyle(Color.onAccent).background(Color.planned, in: Capsule())
            }
            .buttonStyle(DayArrivalButtonStyle(model: assistant))
            .accessibilityHint("Show on the timeline.")
            .padding(8)
        }
    }

    private func jump() {
        guard anchor.height > 0 else { return }
        anchor.scrolled = false
        let saved = anchor.nextTop ?? scrollMemory.memory.top(on: selected, axis: axis)
        let opening = saved ?? viewport.opening(now: now, items: items)
        let target = readOnly ? instant(min(max(0, y(opening)), max(0, y(last) - anchor.height))) : opening
        if saved == nil { anchor.openingTop = target }
        else if saved != anchor.openingTop { anchor.openingTop = nil }
        if anchor.nextTop != nil || (model?.loaded(date) ?? true) {
            scrollMemory.memory.remember(top: target, on: selected, axis: axis)
        }
        anchor.nextTop = nil
        scroll.scrollTo(y: y(target))
        updateCue()
    }

    private func settle() {
        let top = instant(anchor.y)
        let center = axis.day(instant(anchor.y + focusY))
        scrollMemory.memory.remember(top: top, on: center, axis: axis)
        if !readOnly && center != selected {
            anchor.nextTop = top
            date = center
        }
    }

    private var zoom: some Gesture {
        MagnifyGesture().onChanged { value in
            guard !readOnly, drag == nil, editDrag == nil else { return }
            let point = value.startLocation.y
            if pinch == nil { pinch = (scale, instant(anchor.y + point), point) }
            if let pinch { scale = DayViewport.zoom(pinch.scale * value.magnification) }
        }.onEnded { _ in
            if pinch != nil { anchor.lastPinch = .now }
            pinch = nil
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .updating($previewX) { value, offset, _ in
                let delta = value.translation
                guard !readOnly, edit == nil, !reduceMotion, !anchor.suppressSwipe, drag == nil, !holding, pinch == nil,
                      abs(delta.width) > abs(delta.height) * 1.5 else { return }
                offset = delta.width
            }
            .onChanged { _ in
            if drag != nil || holding || pinch != nil { anchor.suppressSwipe = true }
        }.onEnded { gesture in
            defer { anchor.suppressSwipe = false }
            guard !readOnly else { return }
            let delta = gesture.translation
            guard let days = DayViewport.swipe(horizontal: delta.width, vertical: delta.height,
                editing: edit != nil || anchor.suppressSwipe || drag != nil || holding || pinch != nil) else { return }
            let current = instant(anchor.y + focusY)
            let landing = viewport.adjacent(from: current, by: days)
            hint = landing.hint
            anchor.nextTop = viewport.top(showing: landing.instant)
            date = axis.day(landing.instant)
        }
    }

    private var grid: some View {
        let count = Int(ceil(last.timeIntervalSince(first) / 3600))
        return ZStack(alignment: .topLeading) {
            Color.hairline.frame(width: 0.5).offset(x: gutter - 0.5)
            ForEach(0..<count, id: \.self) { index in
                let tick = first.addingTimeInterval(Double(index) * 3600)
                let midnight = axis.day(tick) == tick
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(midnight ? Color.ink.opacity(0.62) : Color.grid).frame(height: midnight ? 1.5 : 1)
                    Rectangle().fill(Color.gridSoft).frame(height: 0.8).offset(y: hour / 2)
                    Group {
                        if midnight { Text(tick, format: .dateTime.weekday(.abbreviated).day()) }
                        else { Text(gutterLabel(tick)) }
                    }
                    .font(.timeboxBody(10, weight: midnight ? .semibold : .regular))
                    .foregroundStyle(Color.timelineLabel).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: gutter - 6, alignment: .trailing).padding(.top, 2)
                }.offset(y: y(tick))
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }

    private func gutterLabel(_ tick: Date) -> String {
        let minutes = axis.minute(tick)
        let hour = minutes / 60
        let minute = minutes.isMultiple(of: 60) ? "" : String(format: ":%02d", minutes % 60)
        let repeated = axis.label(tick).hasSuffix("²") ? "²" : ""
        return "\(hour % 12 == 0 ? 12 : hour % 12)\(minute) \(hour < 12 ? "AM" : "PM")\(repeated)"
    }

    private func background(_ actual: Bool) -> some View {
        (actual ? Color.actualSurface : Color.planSurface)
            .overlay(alignment: .leading) { (actual ? Color.actualBorder : Color.planBorder).frame(width: 1) }
            .overlay(alignment: .trailing) { (actual ? Color.actualBorder : Color.planBorder).frame(width: 1) }
            .contentShape(Rectangle())
            .onTapGesture { point in
                guard !readOnly, acceptsTap else { return }
                let time = instant(point.y)
                if let item = DayPlanning.item(at: time, actual: actual, in: items) {
                    open(item)
                } else {
                    add(time, actual, nil)
                }
            }
            .dropDestination(for: String.self) { tokens, point in
                guard let model, !actual, planning,
                      let task = model.available(date).first(where: { "timebox.day.\($0.id)" == tokens.first })
                else { return false }
                add(instant(point.y), false, task)
                return true
            }
    }

    private func lane(_ actual: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach((items + [draft].compactMap { $0 }).filter { $0.actual == actual && (edit?.showsPreview != true || $0.id != edit?.item?.id) }) { item in
                let active = item.id == drag?.item.id
                let span = active ? drag?.interval ?? item.interval : item.interval
                let top = max(0, y(span.start))
                let height = max(1, min(y(last), y(span.end)) - top)
                let layout = DayCardLayout(height: height, editable: !readOnly && !item.running && !item.imported,
                                           resizing: active && drag?.edge != .move)
                ZStack {
                    if let drag, active, drag.edge != .move, item.kind != .assistant {
                        ResizeFace(item: item, range: resizeRange(span), interval: span,
                                   change: axis.change(span))
                            .frame(height: height)
                    } else if item.kind == .assistant {
                        AssistantDraftCard(item: item, axis: axis, interval: span, layout: layout,
                                           conflict: assistant?.conflict != nil)
                    } else {
                        DayCard(item: item, axis: axis, interval: span, layout: layout,
                                dragging: active, planning: planning)
                    }
                }
                    .rotationEffect(.degrees(active && drag?.edge == .move && !reduceMotion ? -1 : 0))
                    .shadow(color: .black.opacity(active ? 0.18 : 0), radius: active ? 8 : 0, y: active ? 4 : 0)
                    .overlay {
                        if assistant?.highlights.contains(item.id) == true {
                            if layout.useStartMarker(running: item.running) {
                                Circle().fill(Color.actual).frame(width: 10, height: 10)
                            } else {
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(item.actual ? Color.actual : Color.planned, lineWidth: min(2, height / 2))
                            }
                        }
                    }
                    .modifier(TrackingReveal(started: item.running && assistant?.trackingArrival?.id == item.id
                        && !reduceMotion ? assistant?.trackingArrival?.started : nil))
                    .padding(.horizontal, 3)
                    .answerTarget(item, visit: assistant?.answerVisit)
                    .contentShape(Rectangle())
                    .onTapGesture { if !readOnly && acceptsBlockTap { open(item) } }
                    .simultaneousGesture(hold(item, layout: layout))
                    .offset(y: top).zIndex(active ? 3 : item.kind == .assistant ? 2 : 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.title), \(axis.spokenRange(span, on: selected)), \(DayAxis.length(span.duration))")
                    .modifier(DayCardAction(action: readOnly ? nil : { open(item) }))
                    .accessibilityIdentifier("day.\(item.id)")
            }
            if let edit, edit.showsPreview, edit.actual == actual {
                editCard(edit)
            }
        }
    }

    @ViewBuilder private func editCard(_ edit: DayBlockEdit) -> some View {
        if let interval = edit.interval, interval.start < last, interval.end > first {
            let top = max(0, y(interval.start))
            let height = max(1, min(y(last), y(interval.end)) - top)
            let outline = RoundedRectangle(cornerRadius: 8)
            ZStack {
                outline.fill(edit.actual ? Color.actualTint : Color.planTint)
                outline.strokeBorder(edit.accent, lineWidth: 2)
            }
            .frame(height: height)
            .frame(height: max(22, height))
            .contentShape(Rectangle())
            .highPriorityGesture(editGesture(.move))
            .frame(height: height + 44)
            .overlay(alignment: .topLeading) {
                if interval.start >= first {
                    editHandle(edit.accent, edge: .start)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if interval.end <= last {
                    editHandle(edit.accent, edge: .end)
                }
            }
            .padding(.horizontal, 4)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                edit.previewFrame = $0
            }
            .offset(y: top - 22)
            .zIndex(4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(edit.caption.isEmpty ? edit.lane : edit.caption), \(axis.spokenRange(interval, on: selected))")
            .accessibilityIdentifier("day.timeDraft")
        }
    }

    private func editHandle(_ color: Color, edge: DayItem.Drag) -> some View {
        Circle().fill(color)
            .overlay { Circle().strokeBorder(Color.field, lineWidth: 2) }
            .frame(width: 14, height: 14)
            .frame(width: 44, height: 44, alignment: edge == .start ? .leading : .trailing)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .highPriorityGesture(editGesture(edge))
            .accessibilityHidden(true)
    }

    private func editGesture(_ edge: DayItem.Drag) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("day.scroll"))
            .updating($adjustingTime) { _, state, _ in state = true }
            .onChanged { gesture in
                guard let model, let edit, let interval = edit.interval, !model.saving, pinch == nil else { return }
                if editDrag == nil {
                    editDrag = EditDrag(original: interval, origin: instant(anchor.y + gesture.startLocation.y),
                                        edge: edge)
                    setDraggingTime(true)
                }
                updateEditDrag(gesture.location.y)
            }
            .onEnded { _ in finishEditDrag() }
    }

    private func updateEditDrag(_ finger: CGFloat) {
        guard let current = editDrag, let edit else { return }
        let originalDay = axis.clock.dayInterval(containing: current.original.start)
        let sameDayPlan = !edit.actual && current.original.end <= originalDay.end
        let windowStart = sameDayPlan ? originalDay.start : first
        let windowEnd = sameDayPlan ? originalDay.end : edit.actual ? min(now, last) : last
        guard windowStart < windowEnd else { return }
        let occupied = items.filter { $0.actual == edit.actual && $0.id != edit.item?.id }.map(\.interval)
        let delta = instant(anchor.y + finger).timeIntervalSince(current.origin)
        let interval = DayPlanning.dragInterval(current.original, edge: current.edge, seconds: delta,
                                                 in: DateInterval(start: windowStart, end: windowEnd),
                                                 occupied: occupied)
        edit.start = interval.start
        edit.end = interval.end
    }

    private func finishEditDrag() {
        editDrag = nil
        setDraggingTime(false)
    }

    private func setDraggingTime(_ dragging: Bool) {
        guard let edit, edit.dragging != dragging else { return }
        // Keep the starting height available until the sheet has reached the new one.
        edit.previousDetent = reduceMotion ? nil : edit.detent
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            edit.dragging = dragging
        }
    }

    private func hold(_ item: DayItem, layout: DayCardLayout) -> some Gesture {
        LongPressGesture(minimumDuration: item.kind == .assistant ? 0.10 : 0.32, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("day.scroll")))
            .updating($holding) { sequence, state, _ in
                if case .second(true, _) = sequence { state = true }
            }
            .onChanged { sequence in
                guard let model, edit == nil, !item.running, !item.imported, !model.saving, pinch == nil,
                      case .second(true, let finger?) = sequence else { return }
                if drag == nil {
                    let origin = instant(anchor.y + finger.startLocation.y)
                    let local = y(origin) - y(item.interval.start)
                    let edge = layout.edge(at: local)
                    drag = Drag(item: item, edge: edge, origin: origin, interval: item.interval, finger: finger.location.y)
                }
                updateDrag(finger.location.y)
            }
            .onEnded { _ in
                guard let model, let current = drag else { return }
                drag = nil
                guard current.item.kind != .assistant else { return }
                Task { await model.move(current.item, to: current.interval) }
            }
    }

    private func updateDrag(_ finger: CGFloat) {
        guard var current = drag else { return }
        current.finger = finger
        current.direction = finger < 35 ? -1 : finger > anchor.height - 35 ? 1 : 0
        let delta = instant(anchor.y + finger).timeIntervalSince(current.origin)
        if current.item.kind == .assistant, let original = DayAssistantRange(current.item.record, axis: axis) {
            let next = original.shift(current.edge, by: Int((delta / 300).rounded()) * 5)
            assistant?.change(next)
            current.interval = next.card(axis)?.interval ?? current.interval
        } else { current.interval = current.item.dragged(current.edge, seconds: delta) }
        drag = current
    }

    private func autoScroll() async {
        while let direction = drag?.direction, direction != 0, !Task.isCancelled {
            let next = max(0, min(anchor.y + CGFloat(direction) * 7, y(last) - anchor.height))
            scroll.scrollTo(y: next)
            if let drag { updateDrag(drag.finger) }
            do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
        }
    }

    private func resizeRange(_ interval: DateInterval) -> String {
        axis.label(interval.start, relativeTo: date) + " – " + axis.label(interval.end, relativeTo: date)
    }

    @ViewBuilder private var readout: some View {
        if let drag, drag.edge == .move || drag.item.kind == .assistant {
            let interval = drag.interval
            let range = resizeRange(interval)
            let parts = [range, DayAxis.length(interval.duration), axis.change(interval)].compactMap { $0 }
            Text(parts.joined(separator: " · "))
                .font(.timeboxBody(14, weight: .semibold)).monospacedDigit()
                .padding(10).background(.regularMaterial, in: Capsule()).padding(6)
        } else if drag == nil, let hint {
            Text(hint).font(.footnote).padding(10).background(.regularMaterial, in: Capsule()).padding(6)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                listLane(false)
                listLane(true)
                if showApps && !planning {
                    Text("App Activity").font(.timeboxBody(17, weight: .semibold))
                        .padding(.top, 12).accessibilityAddTraits(.isHeader)
                    ScreenTimeReport(surface: .timeline, interval: axis.clock.dayInterval(containing: selected))
                        .frame(height: 300)
                }
            }
            .padding(.horizontal, 14)
            .scrollTargetLayout()
        }
        .scrollPosition(id: $listID, anchor: .top)
        .onChange(of: selected, initial: true) { _, _ in
            listID = scrollMemory.memory.listID(on: selected, axis: axis) ?? "planned"
        }
        .onChange(of: listID) { _, id in
            if let id, (model?.loaded(selected) ?? true) { scrollMemory.memory.remember(listID: id, on: selected, axis: axis) }
        }
        .onChange(of: todayRequest) { _, _ in
            scrollMemory.memory.clear(on: selected, axis: axis)
            listID = "planned"
        }
        .onChange(of: assistant?.landing, initial: true) { _, arrival in
            guard let assistant, let arrival else { return }
            if let visit = assistant.answerVisit {
                if visit.selected != nil { visit.originListID = listID }
                let target = visit.selected?.id ?? visit.originListID ?? "planned"
                scrollMemory.memory.remember(listID: target, on: arrival.instant, axis: axis)
                listID = target
            } else {
                listID = draft?.id ?? assistant.highlights.first ?? "planned"
            }
            if axis.day(arrival.instant) != selected { date = arrival.instant }
            assistant.consume(arrival)
        }
        .accessibilityIdentifier("day.blockList")
    }

    @ViewBuilder private func listLane(_ actual: Bool) -> some View {
        let id = actual ? "actual" : "planned"
        let day = axis.clock.dayInterval(containing: selected)
        let entries = laneItems(actual)
        let total = entries.reduce(0) { $0 + ($1.interval.intersection(with: day)?.duration ?? 0) }
        let answer = !actual && draft?.interval.intersection(with: day) != nil ? draft : nil
        let rows = (entries + [answer].compactMap { $0 }).sorted { $0.interval.start < $1.interval.start }
        Text(actual && actualAwaitingSync ? "Actual · Awaiting sync" : "\(actual ? "Actual" : "Planned") · \(DayAxis.length(total))")
            .font(.timeboxBody(17, weight: .semibold))
            .foregroundStyle(actual ? Color.actual : Color.planned)
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
            .id(id)
        ForEach(rows) { item in
            let duration = DayAxis.length(item.interval.duration)
            let prefix = item.running ? "Running, " : item.kind == .assistant || item.kind == .draft ? "Draft, " : ""
            let card = VStack(alignment: .leading, spacing: 4) {
                    Text(prefix + item.title).font(.timeboxBody(16, weight: .semibold))
                    Text("\(axis.range(item.interval)) · \(duration)").font(.timeboxBody(14))
                    if let change = axis.change(item.interval) { Text(change) }
                    if let note = item.record["note"].string, !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(Color.muted).lineLimit(3)
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(actual ? Color.actualTint : Color.planTint, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    if assistant?.highlights.contains(item.id) == true {
                        RoundedRectangle(cornerRadius: 10).stroke(actual ? Color.actual : Color.planned, lineWidth: 3)
                    }
                }
            Group {
                if readOnly { card.accessibilityElement(children: .ignore) }
                else {
                    Button { open(item) } label: { card }
                        .buttonStyle(.plain)
                        .accessibilityHint(item.kind == .assistant
                            ? "Edit this draft with the time controls below." : "Open block details and time controls.")
                }
            }
            .answerTarget(item, visit: assistant?.answerVisit)
            .accessibilityLabel("\(prefix)\(item.title), \(axis.spokenRange(item.interval, on: selected)), \(duration)")
            .accessibilityIdentifier("day.\(item.id)")
            .id(item.id)
        }
        if !readOnly {
            Button(actual ? "Add Actual Block" : planning ? "Place Task" : "Add Planned Block") {
                add(selected == axis.day(now) ? now : axis.gridTime(480, on: date), actual, nil)
            }
            .frame(minHeight: 44).id(id + ".add")
            .accessibilityIdentifier("day.\(id).add")
        }
    }
}

private struct DayCardAction: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action { content.accessibilityAddTraits(.isButton).accessibilityAction { action() } }
        else { content }
    }
}

/// Search and task selection scroll independently of the time axis.
private struct PlanningTaskRail: View {
    let model: DayModel
    let date: Date
    let setTime: (JSON) -> Void
    let editPlacement: (DayItem) -> Void
    @State private var search = ""
    @State private var taskScroll = ScrollPosition(edge: .top)
    @FocusState private var searching: Bool

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = model.picker(date, search: query)
        let shape = RoundedRectangle(cornerRadius: 3)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                searchField
                if let task = model.armed { selection(task) }
                if model.taskProblem != nil {
                    Text("Tasks unavailable").foregroundStyle(Color.nowLine)
                    Button("Retry") { Task { await model.loadTasks(date) } }
                        .frame(minWidth: 44, minHeight: 44)
                }
                if rows.isEmpty && model.taskProblem == nil && model.armed == nil {
                    Text(query.isEmpty ? "No suggestions. Search for a To Do task." : "No matching tasks.")
                        .foregroundStyle(Color.muted).padding(4)
                }
                ForEach(rows, id: \.id) { task in
                    let pending = task["readiness_pending"] == true
                    if pending {
                        card(task, saving: true)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(DayPlanning.taskLabel(task)) is saving and unavailable")
                    } else {
                        Button {
                            searching = false
                            model.armed = task
                        } label: { card(task, saving: false) }
                        .buttonStyle(.plain)
                        .draggable("timebox.day.\(task.id)")
                        .accessibilityIdentifier("day.task.\(task.id)")
                        .accessibilityLabel(DayPlanning.taskLabel(task))
                        .accessibilityAddTraits(model.armed?.id == task.id ? .isSelected : [])
                        .accessibilityHint("Select a time in Planned.")
                    }
                }
                if !model.drafts.isEmpty {
                    Text("Placed").font(.timeboxBody(12, weight: .medium))
                        .foregroundStyle(Color.muted).padding(.top, 6).accessibilityAddTraits(.isHeader)
                    ForEach(model.drafts) { draft in
                        Button {
                            searching = false
                            editPlacement(draft)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(draft.title).lineLimit(2).foregroundStyle(Color.ink)
                                Text(model.axis.label(draft.interval.start, relativeTo: date))
                            }
                            .multilineTextAlignment(.leading)
                            .padding(8).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(Color.planTint, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .accessibilityLabel("Edit placement for \(draft.title)")
                    }
                }
            }
            .padding(7)
        }
        .font(.timeboxBody(12))
        .scrollPosition($taskScroll)
        .onChange(of: model.armed?.id) { _, selected in
            if selected != nil { taskScroll.scrollTo(edge: .top) }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.card, in: shape)
        .overlay { shape.strokeBorder(Color.hairline).allowsHitTesting(false) }
        .accessibilityIdentifier("day.taskRail")
    }

    private var searchField: some View {
        HStack(spacing: 0) {
            TextField("Search", text: $search, prompt: Text("Search").foregroundStyle(Color.muted))
                .focused($searching).submitLabel(.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.leading, 14).accessibilityIdentifier("day.taskSearch")
                .accessibilityLabel("Search Active and To Do")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search")
            }
        }
        .frame(minHeight: 56)
        .overlay {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(searching ? Color.planned : Color.muted.opacity(0.75), lineWidth: searching ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle()).onTapGesture { searching = true }
        .padding(.bottom, 6)
    }

    private func selection(_ task: JSON) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(DayPlanning.taskLabel(task)) selected")
                .font(.timeboxBody(13.5, weight: .medium)).lineLimit(2).foregroundStyle(Color.ink)
            Text("Tap an open time").foregroundStyle(Color.planned)
            Button("Set time") { searching = false; setTime(task) }
                .frame(minWidth: 44, minHeight: 44)
            Button("Cancel") { model.armed = nil }.frame(minWidth: 44, minHeight: 44)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.planSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func card(_ task: JSON, saving: Bool) -> some View {
        let armed = model.armed?.id == task.id
        let type = task["task_type"]["name"].string?.split(separator: "/").last
        let shape = RoundedRectangle(cornerRadius: 14)
        return VStack(alignment: .leading, spacing: 5) {
            Text(DayPlanning.taskLabel(task)).font(.timeboxBody(13)).lineLimit(2).foregroundStyle(Color.ink)
            if saving { Text("Saving").foregroundStyle(Color.muted) }
            Text(String(type ?? "Unset")).lineLimit(1).foregroundStyle(Color.muted)
        }
        .multilineTextAlignment(.leading)
        .padding(EdgeInsets(top: 8, leading: 8, bottom: 7, trailing: 7))
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(armed ? Color.planSurface : Color.field, in: shape)
        .overlay { shape.strokeBorder(armed ? Color.planBorder : Color.hairline) }
        .contentShape(shape)
    }
}

struct TrackingReveal: ViewModifier {
    let started: Date?

    static func opacity(elapsed: TimeInterval) -> Double {
        min(1, max(0, (elapsed - 0.9) / 0.16))
    }

    func body(content: Content) -> some View {
        if let started {
            TimelineView(.animation) { clock in
                let elapsed = clock.date.timeIntervalSince(started)
                content.opacity(Self.opacity(elapsed: elapsed))
                    .overlay {
                        if elapsed < 0.9 {
                            GeometryReader { proxy in
                                let frame = proxy.frame(in: .named("day.scroll"))
                                let height = proxy.bounds(of: .named("day.scroll"))?.height ?? 0
                                let remaining = CGFloat(1 - max(0, elapsed) / 0.9)
                                if frame.midY >= 0 && frame.midY < height {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 16)).foregroundStyle(Color.onActual)
                                        .frame(width: 28, height: 28).background(Color.actual, in: Circle())
                                        .position(x: proxy.size.width * (0.5 + 0.3 * remaining * remaining),
                                                  y: proxy.size.height / 2 + (height - frame.midY - 14) * remaining)
                                }
                            }.allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
        } else {
            content
        }
    }
}

/// The rendered grooves and gesture hit areas must agree at every zoom.
struct DayCardLayout {
    let height: CGFloat
    let grooves: Bool
    var strip: Bool { height < 22 }
    // Only inset the painted face. The full interval remains interactive.
    func faceInset(actual: Bool) -> CGFloat { actual && !strip ? 1 : 0 }
    func useStartMarker(running: Bool) -> Bool { running && height < 12 }
    var padding: CGFloat { grooves ? 8 : 2 }

    // Match the space inside Android's block face. At normal zoom a half hour
    // leaves 32 points between its two grips, enough for just the title.
    var innerHeight: CGFloat { height - (grooves ? 16 : 0) }
    var titleLines: Int { innerHeight >= 66 ? 3 : innerHeight >= 44 ? 2 : 1 }
    var showsNote: Bool { innerHeight >= 52 }
    func showsSecondary(clockChange: Bool) -> Bool { innerHeight >= (clockChange ? 52 : 36) }

    init(height: CGFloat, editable: Bool, resizing: Bool = false) {
        self.height = height
        grooves = editable && (height >= 40 || resizing)
    }

    func edge(at position: CGFloat) -> DayItem.Drag {
        guard grooves else { return .move }
        let grab = min(14, height / 3)
        if position < grab { return .start }
        if position > height - grab { return .end }
        return .move
    }
}

/// An unsaved Assistant range. Its handles and dashes set it apart from saved plans.
private struct AssistantDraftCard: View {
    let item: DayItem
    let axis: DayAxis
    let interval: DateInterval
    let layout: DayCardLayout
    let conflict: Bool

    private var tint: Color { conflict ? .error : .planned }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        shape.fill(tint.opacity(0.14))
            .overlay { shape.strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])) }
            .overlay { if layout.height >= 17 { label } }
            .overlay(alignment: .top) { if layout.grooves { handle.offset(y: -3) } }
            .overlay(alignment: .bottom) { if layout.grooves { handle.offset(y: 3) } }
            .frame(height: layout.height)
    }

    private var label: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").font(.system(size: 13))
                Text(item.title).font(.timeboxBody(13.5, weight: .medium)).lineLimit(1)
                Text(DayAxis.length(interval.duration)).font(.timeboxBody(12)).lineLimit(1).fixedSize()
            }
            if layout.innerHeight >= 36, let change = axis.change(interval) {
                Text(change).font(.timeboxBody(11)).lineLimit(1)
            }
        }
        .foregroundStyle(tint).padding(.horizontal, 6)
        .frame(maxHeight: layout.height).clipped()
    }

    private var handle: some View {
        Capsule().fill(Color.raised).overlay { Capsule().strokeBorder(tint) }
            .frame(width: 34, height: 7).accessibilityHidden(true)
    }
}

/// Keep the readout in the visible part of the card during edge scrolling.
struct ResizePlacement {
    let card: CGRect
    let viewport: CGRect
    var visible: CGRect { card.intersection(viewport) }

    func bubble(_ size: CGSize) -> CGPoint {
        let above = card.minY - 20 - size.height
        let y = above >= viewport.minY ? above : card.maxY + 20
        return CGPoint(x: max(viewport.minX, min(card.midX - size.width / 2, viewport.maxX - size.width)),
                       y: max(viewport.minY, min(y, viewport.maxY - size.height)))
    }
}

private struct ResizeFace: View {
    let item: DayItem
    let range: String
    let interval: DateInterval
    let change: String?

    private var accent: Color { item.actual ? .actual : .planned }
    private var ink: Color { item.actual ? .actualResizeInk : .planResizeInk }
    private var duration: String { [DayAxis.length(interval.duration), change].compactMap { $0 }.joined(separator: " · ") }
    private var title: some View {
        Text(item.title).font(.timeboxBody(13, weight: .bold)).lineLimit(1)
    }
    private var handle: some View {
        Capsule().fill(accent).frame(width: 38, height: 7)
            .overlay(Capsule().strokeBorder(Color.raised, lineWidth: 1))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        shape.fill(item.actual ? Color.actualResizeFill : Color.planResizeFill)
            .overlay(shape.strokeBorder(accent))
            .overlay {
                GeometryReader { proxy in
                    let placement = ResizePlacement(card: CGRect(origin: .zero, size: proxy.size),
                        viewport: proxy.bounds(of: .named("day.scroll")) ?? CGRect(origin: .zero, size: proxy.size))
                    let visible = placement.visible
                    if !visible.isNull {
                        ViewThatFits {
                            VStack(alignment: .leading, spacing: 7) {
                                title
                                Text(range).font(.timeboxBody(13, weight: .semibold))
                                Text(duration).font(.timeboxBody(12, weight: .medium))
                            }
                            .fixedSize().padding(9)
                            Color.clear
                                .overlay(alignment: .leading) { title.padding(.horizontal, 9).clipped() }
                                .clipped()
                                .overlay(alignment: .topLeading) {
                                    Text(range + " · " + duration)
                                        .font(.timeboxBody(13, weight: .bold)).multilineTextAlignment(.center)
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .frame(width: min(change == nil && range.count <= 13 ? 180 : 280,
                                                          placement.viewport.width))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 10))
                                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                                        .visualEffect { content, label in
                                            let point = placement.bubble(label.size)
                                            return content.offset(x: point.x, y: point.y - visible.minY)
                                        }
                                }
                        }
                        .frame(width: visible.width, height: visible.height, alignment: .topLeading)
                        .offset(y: visible.minY)
                    }
                }
            }
            .foregroundStyle(ink)
            .overlay(alignment: .top) { handle.offset(y: -3.5) }
            .overlay(alignment: .bottom) { handle.offset(y: 3.5) }
    }
}

struct DayCard: View {
    let item: DayItem
    let axis: DayAxis
    let interval: DateInterval
    let layout: DayCardLayout
    let dragging: Bool
    let planning: Bool
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 15

    private var accent: Color { item.actual ? .actual : .planned }
    private var fill: Color {
        if dragging { return item.actual ? .actualRaised : .planRaised }
        return item.actual ? .actualDayFill : .planDayFill
    }
    private var draft: Bool { item.kind == .draft }

    var body: some View {
        let inset = layout.faceInset(actual: item.actual)
        let shape = RoundedRectangle(cornerRadius: item.actual ? 7 : 6, style: .circular)
        if layout.strip {
            Capsule().fill(accent.opacity(draft ? 0.55 : 0.65))
                .frame(height: max(1, layout.height - 1))
                .frame(height: layout.height)
        } else {
            fill.frame(height: layout.height - 2 * inset)
                .overlay(alignment: .topLeading) { details }
                .overlay {
                    if layout.grooves && (!planning || dragging) {
                        VStack(spacing: 0) { grip; Spacer(minLength: 0); grip }
                    }
                }
                .overlay(alignment: .leading) { accent.frame(width: 3) }
                .clipShape(shape)
                .overlay {
                    if dragging || draft {
                        shape.strokeBorder(accent, style: StrokeStyle(lineWidth: dragging ? 2 : 1,
                                                                      dash: draft ? [4, 3] : []))
                    } else if item.actual {
                        shape.strokeBorder(Color.actualBlockOutline, lineWidth: 1)
                    }
                }
                .padding(.vertical, inset)
        }
    }

    private var grip: some View {
        VStack(spacing: 1.5) {
            Rectangle().frame(width: 30, height: 1)
            Rectangle().frame(width: 30, height: 1)
        }
        .foregroundStyle(Color.grooveRule)
        .frame(maxWidth: .infinity, minHeight: 8).background(Color.groove)
        .accessibilityHidden(true)
    }

    private var details: some View {
        // Saved plans in the planning workspace have no visible grip bands.
        let face = planning && !dragging ? DayCardLayout(height: layout.height, editable: false) : layout
        let available = max(1, Int(face.innerHeight / lineHeight))
        let type = item.record["task_type"]["name"].string
        let note = item.record["note"].string
        let change = axis.change(interval)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.title).lineLimit(min(face.titleLines, available))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.running { Image(systemName: "record.circle").foregroundStyle(accent) }
                if item.imported { Image(systemName: "calendar").foregroundStyle(accent) }
                if item.record["task"]["status"] == "completed" {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                }
                Text(DayAxis.length(interval.duration))
                    .font(.timeboxBody(11)).foregroundStyle(accent).fixedSize()
            }
            .font(.timeboxBody(dragging ? 13 : 12.5, weight: dragging ? .semibold : .medium))
            .layoutPriority(2)
            if face.innerHeight >= 36, available >= 2, let change {
                Text(change).font(.timeboxBody(11)).lineLimit(1).foregroundStyle(accent)
                    .layoutPriority(1)
            }
            if face.showsSecondary(clockChange: change != nil), available >= (change == nil ? 2 : 3),
               let type, type != item.title, type.lowercased() != "unspecified" {
                Text(type).font(.timeboxBody(11)).lineLimit(1).foregroundStyle(Color.muted)
            }
            if face.showsNote, available >= (change == nil ? 2 : 3), let note, !note.isEmpty {
                Text("“\(note)”").font(.timeboxBody(11)).lineLimit(1).minimumScaleFactor(0.9)
                    .foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: face.innerHeight < 30 ? .leading : .topLeading)
        .clipped()
        .padding(.leading, 9).padding(.trailing, 6)
        .padding(.top, face.grooves ? 8 : 3).padding(.bottom, face.grooves ? 8 : 0)
    }
}

/// The end belongs to the next reporting day, including at exactly midnight.
struct DayNowLine: View {
    let now: Date
    let window: DateInterval
    let hour: CGFloat
    let leading: CGFloat

    nonisolated static func position(at now: Date, in window: DateInterval, hour: CGFloat) -> CGFloat? {
        guard now >= window.start && now < window.end else { return nil }
        return now.timeIntervalSince(window.start) * hour / 3600
    }

    var body: some View {
        if let y = Self.position(at: now, in: window, hour: hour) {
            Rectangle().fill(Color.nowLine).frame(height: 1)
                .overlay(alignment: .leading) { Circle().fill(Color.nowLine).frame(width: 7, height: 7).offset(x: -3.5) }
                .padding(.leading, leading)
                .offset(y: y)
                .accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}
