import AVFoundation
import Speech
import SwiftUI
import TimeboxCore

private struct VoicePermissionButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open iPhone settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }
}

private struct VoiceLifecycle: ViewModifier {
    let recorder: SpeechRecorder
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, value in recorder.sceneChanged(value) }
            // A brief system alert can dismiss between SwiftUI updates.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                recorder.sceneChanged(.active)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                recorder.sceneChanged(.inactive)
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
                if notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                    recorder.sceneChanged(.inactive)
                }
            }
    }
}

private struct VoiceMeter: View {
    let samples: [Float]
    var compact = false

    var body: some View {
        let count = compact ? 6 : 34
        let values = Array((Array(repeating: Float(0), count: count) + samples).suffix(count))
        HStack(spacing: compact ? 2 : 4) {
            ForEach(values.indices, id: \.self) { index in
                Capsule().fill(Color.actual)
                    .frame(width: compact ? 2 : 4, height: 4 + CGFloat(values[index]) * (compact ? 18 : 62))
            }
        }
        .frame(height: compact ? 24 : 72)
        .accessibilityHidden(true)
    }
}

struct VoiceFallback: View {
    var body: some View {
        Text("Cloud transcription unavailable. Used on-device speech.")
            .font(.footnote).foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct VoiceButton: View {
    let voice: VoiceCapture
    var screen: JSON = .null
    var draftOnly = false
    var dockSession: AssistantSession?
    @State private var fromDock = false
    let onText: (String, VoiceSubmission?) -> Void
    @State private var recording = false
    @State private var failure: String?

    var body: some View {
        HStack(spacing: 4) {
            if recording && !draftOnly {
                AmbientRecording(recorder: voice.recorder) {
                    cancel()
                    if fromDock { dockSession?.expanded = false }
                }
            } else {
                if recording { VoiceMeter(samples: voice.recorder.levels, compact: true) }
                Button {
                    if recording {
                        if voice.recorder.state == .listening { voice.recorder.finish() }
                        else { cancel() }
                    } else { start() }
                } label: {
                    Image(systemName: recording ? "stop.circle.fill" : "mic.fill")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(Color.ink)
                        .frame(minWidth: 40, minHeight: 44)
                }
                .accessibilityLabel(recording ? "Finish dictating" : "Dictate message")
                .disabled(!recording && (voice.recorder.active || voice.busy))
                if recording {
                    Button { cancel() } label: { Image(systemName: "xmark.circle") }
                        .accessibilityLabel("Discard recording")
                }
            }
        }
        .onAppear {
            guard let session = dockSession, session.requestedInput == .voice else { return }
            session.requestedInput = nil
            guard !session.working, !session.decisions.pending, !session.decisions.busy,
                  !voice.recorder.active, !voice.busy, session.planner.account.canCapture else { return }
            fromDock = true
            start()
        }
        .onChange(of: voice.recorder.message) { _, message in
            if recording, let message { recording = false; failure = message }
        }
        .onChange(of: voice.recorder.active) { _, active in
            if !active && recording {
                failure = voice.recorder.message
                recording = false
            }
        }
        .modifier(VoiceLifecycle(recorder: voice.recorder))
        .onDisappear { if !voice.recorder.confirmed { cancel() } }
        .alert("Couldn’t transcribe", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            if voice.recorder.needsSettings { VoicePermissionButton() }
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func start() {
        recording = true
        voice.record(automatic: false, ambient: !draftOnly, screen: screen) { value, submission in
            recording = false
            onText(value, submission)
        }
    }

    private func cancel() {
        if recording { voice.recorder.cancel(); recording = false }
    }
}

struct VoiceSettingsView: View {
    @Environment(\.scenePhase) private var phase
    @State private var microphone = ""
    @State private var speech = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Microphone", value: microphone)
                LabeledContent("Speech recognition", value: speech)
                VoicePermissionButton()
            } footer: {
                Text("The microphone starts when you open Quick Tracking. To open it from Control Center, add the Flowbox Quick Tracking control. You can also use Shortcuts or Siri.")
            }
            Section("Speech recognition") {
                Text("Cloud transcription is on by default. If it fails, your iPhone tries on-device speech where supported. Turn it off to use Apple Speech, which may process audio online.")
                Text("Cloud transcription turns on and personal voice hints turn off when you sign out or restart the app.")
            }
        }
        .navigationTitle("Quick Tracking")
        .task(id: phase) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: microphone = "Allowed"
            case .denied: microphone = "Denied"
            default: microphone = "Not requested"
            }
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: speech = "Allowed"
            case .denied: speech = "Denied"
            case .restricted: speech = "Restricted"
            default: speech = "Not requested"
            }
        }
    }
}

struct SpeakAgainButton: View {
    let voice: VoiceCapture
    let failure: JSON

    var body: some View {
        if voice.canReplace(failure) {
            Button("Speak again") {
                if voice.speakAgain(failure) { QuickTrackingLaunch.shared.pending = true }
            }
            .disabled(voice.busy || voice.recorder.active)
        }
    }
}

private struct QuickTypePicker: View {
    let voice: VoiceCapture
    let offer: VoiceCapture.TypeOffer
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if let failure { Text(failure).foregroundStyle(Color.nowLine) }
                ForEach(voice.tracking.snapshot["task_types"].array, id: \.id) { type in
                    let name = type["name"].string ?? ""
                    let label = name == "unspecified" ? "No Task Type" : name
                    if search.isEmpty || label.localizedCaseInsensitiveContains(search) {
                        Button {
                            saving = true
                            Task {
                                do {
                                    try await voice.changeType(type, offer: offer)
                                    dismiss()
                                } catch {
                                    failure = error.localizedDescription
                                    saving = false
                                }
                            }
                        } label: {
                            HStack {
                                Text(label)
                                Spacer()
                                if type.id == offer.selected.id { Image(systemName: "checkmark") }
                            }
                        }
                        .disabled(saving || type.id == offer.selected.id)
                    }
                }
            }
            .searchable(text: $search, prompt: "Search Task Types")
            .navigationTitle(offer.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                if saving { ToolbarItem(placement: .confirmationAction) { ProgressView() } }
            }
        }
        .interactiveDismissDisabled(saving)
    }
}

struct QuickTrackingView: View {
    let voice: VoiceCapture
    let activation: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft = ""
    @State private var changingType = false
    @State private var typing = false
    @State private var started = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if voice.recorder.usedFallback { VoiceFallback() }
                    if let progress = voice.progress {
                        ProgressView(progress).accessibilityAddTraits(.updatesFrequently)
                    } else if let review = voice.preview {
                        preview(review)
                    } else if voice.recorder.active {
                        capture
                    } else {
                        if let message = voice.recorder.message ?? voice.status {
                            Text(message).font(.timeboxBody(18)).foregroundStyle(Color.ink)
                        }
                        if voice.recorder.needsSettings { VoicePermissionButton() }
                        HStack(spacing: 20) {
                            if let offer = voice.typeOffer {
                                Button(offer.label) { changingType = true }
                            }
                            if voice.canUndo {
                                Button(voice.undoLabel) { Task { await voice.undo() } }
                            }
                        }
                        if !voice.steps.isEmpty {
                            DisclosureGroup("Show steps") {
                                ForEach(voice.steps, id: \.self) { step in
                                    Label(step, systemImage: "checkmark").frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        if let failure = voice.currentFailure, voice.canRetry(failure) {
                            Button("Retry command") { voice.retry(failure: failure) }
                        }
                        if typing {
                            typedEntry
                        } else {
                            Button { listen() } label: {
                                Label(voice.recorder.message == nil ? "Speak activity" : "Retry microphone", systemImage: "mic")
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Type activity") { typeInstead() }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 500, alignment: .leading)
            }
            .background(Color.paper)
            .navigationTitle("Quick Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { voice.cancel(); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .environment(\.timeZone, voice.tracking.timeZone)
        .modifier(VoiceLifecycle(recorder: voice.recorder))
        .onChange(of: phase, initial: true) { _, phase in
            guard !started, phase == .active else { return }
            started = true
            if !voice.showingRetry && !voice.busy && !voice.recorder.active && voice.status == nil { listen() }
        }
        .sheet(isPresented: $changingType) {
            if let offer = voice.typeOffer {
                QuickTypePicker(voice: voice, offer: offer)
            }
        }
        .onChange(of: voice.typeOffer?.requestID) { _, _ in changingType = false }
        .task { _ = await PhoneQuickOwner.shared.warm() }
        .onChange(of: activation) {
            // A second Control Center request can return to the open sheet.
            // Leave an existing recording, typed draft or preview untouched.
            guard !typing, draft.isEmpty, !voice.recorder.active, !voice.busy, voice.preview == nil else { return }
            voice.cancel()
            listen()
        }
        .onDisappear { voice.cancel() }
    }

    @ViewBuilder private var capture: some View {
        switch voice.recorder.state {
        case .permission: ProgressView("Checking microphone access…")
        case .listening:
            Text("Listening…").font(.heading())
            VoiceMeter(samples: voice.recorder.levels)
            Button("Finish recording") { voice.recorder.finish() }.buttonStyle(.borderedProminent)
        case .finishing: ProgressView("Transcribing…")
        case .ready: EmptyView()
        }
        Button("Type activity") { typeInstead() }
        Button("Cancel") { voice.cancel(); dismiss() }
    }

    private var typedEntry: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Describe an activity or ask Flowbox", text: $draft, axis: .vertical)
                .lineLimit(2...6).textFieldStyle(.roundedBorder).focused($focused)
                .accessibilityIdentifier("quick.command")
            if draft.unicodeScalars.count > 4000 {
                Text("Shorten your message to 4,000 characters.").foregroundStyle(Color.nowLine)
            }
            Button("Submit") {
                let command = draft
                draft = ""
                typing = false
                focused = false
                voice.submit(command)
            }
            .buttonStyle(.borderedProminent)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.unicodeScalars.count > 4000)
            Button("Use microphone") { listen() }
        }
    }

    private func preview(_ proposal: QuickPreview) -> some View {
        let value = proposal.result
        let type = voice.tracking.snapshot["task_types"].array.first { $0["id"] == value["task_type_id"] }?["name"].string
        let name = value["block_name"].string ?? value["task"]["title"].string ?? type ?? "activity"
        let action = value["action"] == "stop" ? stopTitle(proposal) : proposal.decision.end != nil ? "Record \(name)" : "Track \(name)"
        return VStack(alignment: .leading, spacing: 12) {
            Text(action).font(.heading(26))
            if let type, type != name { Text(type) }
            if let question = value["question"].string { Text("“\(question)”").foregroundStyle(Color.muted) }
            Text(proposal.decision.at, format: .dateTime.month().day().hour().minute().second().timeZone())
            if let end = proposal.decision.end {
                Text("Until \(end, format: .dateTime.month().day().hour().minute().second().timeZone())")
            }
            if proposal.decision.requiresReview && proposal.decision.end == nil {
                Text("This change can replace recorded time after the selected start.").font(.footnote)
            }
            Button("Confirm change") { voice.confirm() }.buttonStyle(.borderedProminent)
            Button("Cancel", role: .cancel) { voice.cancelConfirmation(); dismiss() }
        }
    }

    private func stopTitle(_ proposal: QuickPreview) -> String {
        let at = proposal.decision.at
        let target = proposal.records.first { row in
            guard let start = TrackingTime.parse(row["start_at"]) else { return false }
            return start < at && (TrackingTime.parse(row["end_at"]) ?? .distantFuture) >= at
        } ?? voice.tracking.current
        return target.map { "Stop tracking \(TrackingLabel.title($0))" } ?? "Stop tracking"
    }

    private func typeInstead() {
        voice.recorder.cancel()
        typing = true
        focused = true
    }

    private func listen() {
        guard phase == .active, UIApplication.shared.isProtectedDataAvailable else { return }
        focused = false
        typing = false
        if let failure = voice.currentFailure, voice.canReplace(failure) {
            guard voice.speakAgain(failure) else { return }
        }
        voice.record(automatic: true) { text, _ in voice.submit(text, spoken: true) }
    }
}

private struct AmbientRecording: View {
    let recorder: SpeechRecorder
    let cancel: () -> Void
    @State private var expanded = false
    @State private var textHeight: CGFloat = 60
    @State private var compactHeight: CGFloat = 60
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                VoiceMeter(samples: recorder.levels, compact: true)
                Text(recorder.state == .permission ? "Checking access…" :
                     recorder.state == .finishing ? "Finishing…" : "Listening…")
                Spacer(minLength: 0)
                Button(expanded ? "Collapse" : "Full message") { expanded.toggle() }
                    .frame(minHeight: 44)
                Button("Cancel voice input", systemImage: "xmark", action: cancel)
                    .labelStyle(.iconOnly).frame(width: 44, height: 44).tint(Color.muted)
            }
            .font(.timeboxBody(14, weight: .semibold))
            .foregroundStyle(Color.planned)
            ScrollView {
                Text(recorder.transcript.isEmpty ? "Voice input" : recorder.transcript)
                    .font(.timeboxBody(16))
                    .foregroundStyle(recorder.transcript.isEmpty ? Color.muted : Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
            }
            .defaultScrollAnchor(expanded ? .top : .bottom)
            .id(expanded)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(textHeight, expanded ? (verticalSize == .compact ? 144 : 320) : compactHeight))
            .background {
                // Measure three complete lines at the current Dynamic Type size.
                Text("A\nA\nA").font(.timeboxBody(16)).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { compactHeight = $0 }
            }
            HStack {
                if recorder.state == .listening {
                    Text(recorder.began, style: .timer).monospacedDigit().fixedSize()
                    Text("·  Tap Go to send")
                }
                Spacer()
                Button("Go") { recorder.finish() }
                    .foregroundStyle(Color.onAccent)
                    .font(.timeboxBody(16, weight: .semibold))
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .controlSize(.large).disabled(recorder.state != .listening)
            }
            .font(.footnote).foregroundStyle(Color.muted)
        }
        .tint(Color.planned)
        .padding(.trailing, 10)
    }
}
