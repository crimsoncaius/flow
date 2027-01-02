import AppIntents
import SwiftUI
import WidgetKit

@main
struct TimeboxControls: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.timebox.ios.quick-tracking") {
            ControlWidgetButton(action: QuickTrackingIntent()) {
                Label("Quick Tracking", systemImage: "waveform")
            }
        }
        .displayName("Quick Tracking")
        .description("Open Flowbox to speak or type an activity.")
    }
}
