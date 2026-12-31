import Foundation
import Testing
import TimeboxCore
import UIKit
@testable import Timebox

struct DayTests {
    @MainActor @Test func onlyCompactSavedBlocksCanSwitch() {
        let range = DateInterval(start: .now, duration: 3600)
        for actual in [false, true] {
            let item = DayItem(kind: actual ? .actual : .plan, record: .null, sourceDate: "", interval: range)
            let edit = DayBlockEdit(item: item, interval: range, actual: actual, mode: .details)
            #expect(!edit.showsPreview && !edit.canSwitch)
            edit.showTimeline()
            #expect(edit.showsPreview && edit.canSwitch)
            edit.dragging = true
            #expect(edit.showsPreview && !edit.canSwitch)
            let draft = DayBlockEdit(interval: range, actual: actual, mode: .timeline)
            #expect(draft.showsPreview && !draft.canSwitch)
        }
    }

    @Test func resizeLabelFollowsTheCardAndStaysInTheViewport() {
        let viewport = CGRect(x: 0, y: 0, width: 390, height: 600)
        let size = CGSize(width: 180, height: 34)
        let card = CGRect(x: 89, y: 200, width: 155, height: 25)
        #expect(ResizePlacement(card: card, viewport: viewport).bubble(size) == CGPoint(x: 76.5, y: 146))
        let edge = ResizePlacement(card: card.offsetBy(dx: 145, dy: -210), viewport: viewport)
        #expect(edge.visible.height == 15)
        #expect(edge.bubble(size) == CGPoint(x: 210, y: 35))
    }

    @Test func actualOutlinePreservesShortStripsAndResizeTargets() {
        let card = DayCardLayout(height: 40, editable: true)
        #expect(card.faceInset(actual: true) == 1)
        #expect(card.faceInset(actual: false) == 0)
        #expect(card.edge(at: 39) == .end)
        #expect(DayCardLayout(height: 24, editable: false).faceInset(actual: true) == 1)
        #expect(DayCardLayout(height: 1, editable: false).faceInset(actual: true) == 0)
    }

    @MainActor @Test func draggingUsesCompactTimeSheetAndRestoresMeasuredHeight() {
        for actual in [false, true] {
            let draft = DayBlockEdit(interval: DateInterval(start: .now, duration: 6900), actual: actual, mode: .timeline)
            let normal = draft.dockHeight
            draft.dragging = true
            #expect(draft.dockHeight == 100)
            #expect(draft.dockHeight < normal)
            draft.dragging = false
            #expect(draft.dockHeight == normal)
        }
    }

    @MainActor @Test func timelinePreviewOnlyShowsMeaningfulNames() {
        for actual in [false, true] {
            let draft = DayBlockEdit(interval: DateInterval(start: .now, duration: 1800), actual: actual, mode: .timeline)
            #expect(draft.caption.isEmpty)
            draft.lifted = true
            #expect(!draft.showsDetails)
            draft.name = "Write outline"
            #expect(draft.caption == "Write outline")
            draft.name = "  "
            #expect(draft.caption.isEmpty)
        }
    }

    @MainActor @Test func conversationFadeClearsAtLatestReplyAndDuringOverscroll() {
        #expect(ScrollHeaderFade.footerAlpha(contentHeight: 500, visibleEnd: 450) == 1)
        #expect(ScrollHeaderFade.footerAlpha(contentHeight: 500, visibleEnd: 488) == 0.5)
        #expect(ScrollHeaderFade.footerAlpha(contentHeight: 500, visibleEnd: 500) == 0)
        #expect(ScrollHeaderFade.footerAlpha(contentHeight: 500, visibleEnd: 510) == 0)
    }

    @MainActor @Test func headerFadeTracksScrollAndClearsDuringPullToRefresh() {
        #expect(ScrollHeaderFade.alpha(offset: -10) == 0)
        #expect(ScrollHeaderFade.alpha(offset: 0) == 0)
        #expect(ScrollHeaderFade.alpha(offset: 12) == 0.5)
        #expect(ScrollHeaderFade.alpha(offset: 48) == 1)
    }

    @Test func trackingWaitsForImpactAndThenFadesIn() {
        #expect(TrackingReveal.opacity(elapsed: 0.89) == 0)
        #expect(TrackingReveal.opacity(elapsed: 0.9) == 0)
        #expect(abs(TrackingReveal.opacity(elapsed: 0.98) - 0.5) < 0.001)
        #expect(TrackingReveal.opacity(elapsed: 1.1) == 1)
    }

    @Test func onlyTinyRunningCardsUseTheStartMarker() {
        let tiny = DayCardLayout(height: 1, editable: false)
        #expect(tiny.useStartMarker(running: true))
        #expect(!tiny.useStartMarker(running: false))
        #expect(!DayCardLayout(height: 12, editable: false).useStartMarker(running: true))
        #expect(!DayCardLayout(height: 24, editable: false).useStartMarker(running: true))
    }

    @Test func blockDetailsRespectSpaceInsideResizeGrips() {
        let halfHour = DayCardLayout(height: 48, editable: true)
        #expect(halfHour.innerHeight == 32)
        #expect(!halfHour.showsSecondary(clockChange: false))
        #expect(!halfHour.showsNote)
        let typed = DayCardLayout(height: 52, editable: true)
        #expect(typed.showsSecondary(clockChange: false))
        #expect(!typed.showsSecondary(clockChange: true))
        #expect(typed.titleLines == 1)
        let longer = DayCardLayout(height: 68, editable: true)
        #expect(longer.showsSecondary(clockChange: true) && longer.showsNote)
        #expect(longer.titleLines == 2)
        #expect(DayCardLayout(height: 82, editable: true).titleLines == 3)
        #expect(DayCardLayout(height: 52, editable: false).showsNote)
    }

    @Test func timelineGroovesAndMoveTargetsStayInSync() {
        let minute = DayCardLayout(height: 1.8, editable: true)
        #expect(minute.strip && !minute.grooves)
        #expect(minute.height == 1.8)
        for height in [22.0, 34.0, 39.9] {
            let short = DayCardLayout(height: height, editable: true)
            #expect(!short.strip && !short.grooves)
            #expect(short.edge(at: 1) == .move)
            #expect(short.edge(at: height - 1) == .move)
        }
        let editable = DayCardLayout(height: 40, editable: true)
        #expect(editable.grooves)
        #expect(editable.edge(at: 1) == .start)
        #expect(editable.edge(at: 20) == .move)
        #expect(editable.edge(at: 39) == .end)
        #expect(!DayCardLayout(height: 108, editable: false).grooves)
        #expect(DayCardLayout(height: 30, editable: true, resizing: true).grooves)
    }

    @Test func dayFollowsReportingZone() {
        let clock = SampleDay.clock
        #expect(clock.today == "2026-12-16")
        let week = SampleDay.week(containing: clock.now)
        #expect(week.count == 7)
        #expect(week.first.map(clock.dateKey) == "2026-12-14")
        #expect(week.last.map(clock.dateKey) == "2026-12-20")
    }

    @Test func blockDurationsUseEachLane() {
        let planned = SampleDay.blocks.filter { $0.lane == .planned }
        #expect(SampleBlock.length(planned.reduce(0) { $0 + $1.duration }) == "5h 45m")
        #expect(SampleBlock.length(60) == "1h")
        #expect(SampleBlock.length(0) == "0m")
    }

    @MainActor @Test func devResources() {
        #expect(Bundle.main.bundleIdentifier == "com.timebox.ios.dev")
        #expect(Bundle.main.object(forInfoDictionaryKey: "TimeboxEnvironment") as? String == "Dev")
        #expect(UIFont(name: "Inter-Regular", size: 16) != nil)
        #expect(UIFont(name: "Manrope-ExtraLight", size: 26) != nil)
    }
}
