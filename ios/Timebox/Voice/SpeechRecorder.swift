@preconcurrency import AVFoundation
import Foundation
import Observation
@preconcurrency import Speech
import SwiftUI
import TimeboxCore

/// The audio tap is serial and runs off the main actor. Only meter samples and
/// bounded, in-memory PCM chunks cross to the UI.
final class VoiceTap: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let lock = NSLock()
    private var speech: SFSpeechAudioBufferRecognitionRequest?
    private let cloud: Bool
    private let report: @Sendable (Float, Data) -> Void

    init(format: AVAudioFormat, speech: SFSpeechAudioBufferRecognitionRequest?, cloud: Bool,
         report: @escaping @Sendable (Float, Data) -> Void) {
        self.speech = speech
        self.cloud = cloud
        self.report = report
        let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!
        converter = cloud ? AVAudioConverter(from: format, to: target) : nil
    }

    private final class Input: @unchecked Sendable {
        var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        func take(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            status.pointee = buffer == nil ? .noDataNow : .haveData
            defer { buffer = nil }
            return buffer
        }
    }

    func replaceSpeech(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock { speech = request }
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { speech?.append(buffer) }
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        var total: Float = 0
        for i in 0..<count { total += samples[i] * samples[i] }
        let rms = sqrt(total / Float(count))
        var pcm = Data()
        if cloud, let converter {
            let input = Input(buffer)
            let frames = ceil(Double(count) * 16_000 / buffer.format.sampleRate) + 16
            if let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: UInt32(frames)) {
                var error: NSError?
                let status = converter.convert(to: output, error: &error) { _, status in input.take(status) }
                if status != .error, let channel = output.int16ChannelData?[0] {
                    pcm = Data(bytes: channel, count: Int(output.frameLength) * 2)
                }
            }
        }
        report(rms, pcm)
    }

    nonisolated static func install(_ tap: VoiceTap, on input: AVAudioInputNode, format: AVAudioFormat) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in tap.receive(buffer) }
    }
}

@Observable @MainActor
final class SpeechRecorder {
    enum State {
        case ready, permission, listening, finishing

        func interrupted(by phase: ScenePhase, confirmed: Bool = false) -> Bool {
            switch self {
            case .ready: false
            case .permission: phase == .background
            case .listening: phase != .active
            case .finishing: !confirmed && phase != .active
            }
        }
    }

    struct Permissions {
        #if TIMEBOX_DEV && targetEnvironment(simulator)
        var ambientFixture = ProcessInfo.processInfo.arguments.contains("-ambient-voice-fixture")
        #endif
        var phase: @MainActor () -> ScenePhase = {
            let app = UIApplication.shared
            guard app.isProtectedDataAvailable, app.applicationState != .background else { return .background }
            return app.applicationState == .active ? .active : .inactive
        }
        var microphone: @MainActor () async -> Bool = {
            #if TIMEBOX_DEV && targetEnvironment(simulator)
            if QuickTrackingLaunch.deniedMicrophoneTest { return false }
            #endif
            return await AVAudioApplication.requestRecordPermission()
        }
        var speech: @MainActor () async -> SFSpeechRecognizerAuthorizationStatus = {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status) }
            }
        }
    }

    private let permissions: Permissions
    @ObservationIgnored private var activation: CheckedContinuation<Void, Never>?

    init(permissions: Permissions = Permissions()) { self.permissions = permissions }

    private(set) var state: State = .ready
    private(set) var ambient = false
    private(set) var transcript = ""
    private(set) var levels = [Float]()
    private(set) var needsSettings = false
    var message: String?
    var usedFallback = false
    var active: Bool { state != .ready }

    @ObservationIgnored private lazy var engine = AVAudioEngine()
    @ObservationIgnored private var installed = false
    @ObservationIgnored private var audioActive = false
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var input: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var pcm = Data()
    @ObservationIgnored private var tap: VoiceTap?
    @ObservationIgnored private var audioChunks = AmbientAudio()
    @ObservationIgnored private var upload: Task<String?, Never>?
    @ObservationIgnored private var finalized = ""
    @ObservationIgnored private var recognitionID = UUID()
    @ObservationIgnored private var localConflict: String?
    @ObservationIgnored private(set) var began = Date()
    @ObservationIgnored private var lastSound: Date?
    @ObservationIgnored private var lastLevel = Date.distantPast
    @ObservationIgnored private var readings: [VoicePolicy.Reading] = []
    @ObservationIgnored private var onConfirm: (() -> () -> Void)?
    @ObservationIgnored private var endSubmission: (() -> Void)?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    var confirmed: Bool { state == .finishing && endSubmission != nil }
    @ObservationIgnored private var retainAudio: ((Data) -> Bool)?
    @ObservationIgnored private var result: ((Result<String, TrackingError>) -> Void)?
    @ObservationIgnored private var hints = [String]()
    @ObservationIgnored private var cloud = false
    @ObservationIgnored private var account: ActiveAccount?
    @ObservationIgnored private var checkCommand = false

    // iOS may deliver a permission response before its alert has dismissed.
    // Keep the same capture pending only through that inactive transition.
    private func awaitForeground(_ run: UUID) async -> Bool {
        guard run == generation else { return false }
        while permissions.phase() == .inactive {
            await withCheckedContinuation { activation = $0 }
            guard run == generation else { return false }
        }
        return checkForeground(run)
    }

    private func checkForeground(_ run: UUID) -> Bool {
        guard run == generation else { return false }
        guard account?.canCapture == true else {
            cancel()
            return false
        }
        guard UIApplication.shared.isProtectedDataAvailable, confirmed || permissions.phase() == .active else {
            interrupted()
            return false
        }
        return true
    }

    private func wakePermissionCheck() {
        let waiting = activation
        activation = nil
        waiting?.resume()
    }

    func sceneChanged(_ phase: ScenePhase) {
        if phase == .active { wakePermissionCheck() }
        else if state.interrupted(by: phase, confirmed: confirmed) { interrupted() }
    }

    func start(account: ActiveAccount, cloud: Bool, hints: [String], checkCommand: Bool, ambient: Bool = false,
               retainAudio: ((Data) -> Bool)? = nil, onConfirm: (() -> () -> Void)? = nil,
               result: @escaping (Result<String, TrackingError>) -> Void) {
        cancel()
        guard account.canCapture else { return }
        self.ambient = ambient
        self.account = account
        self.cloud = cloud
        self.hints = hints
        self.checkCommand = checkCommand
        self.result = result
        self.retainAudio = retainAudio
        self.onConfirm = onConfirm
        let run = generation
        state = .permission
        work = Task { [self] in
            guard await awaitForeground(run) else { return }
            #if TIMEBOX_DEV && targetEnvironment(simulator)
            // Exercise the real Ambient dock without recording the host microphone.
            if ambient && permissions.ambientFixture {
                began = .now
                state = .listening
                let sample = "Move my project brief to this afternoon and give me an hour to finish it. Keep lunch where it is and leave a little time before my next meeting. Leave the last half hour of the day free so I can review my notes, check the budget and follow up on the questions from this morning. Remind me to send the draft to Sam before five."
                for word in sample.split(separator: " ") {
                    guard run == generation, state == .listening else { return }
                    transcript += (transcript.isEmpty ? "" : " ") + word
                    readings = [.init(text: transcript, confidence: nil)]
                    try? await Task.sleep(for: .milliseconds(word == "meeting." ? 5000 : 120))
                }
                return
            }
            #endif
            let allowed = await permissions.microphone()
            guard await awaitForeground(run) else { return }
            guard allowed else {
                fail("Microphone access is off. Type the request or allow access in Settings.", run: run, settings: true)
                return
            }
            let access = await permissions.speech()
            guard await awaitForeground(run) else { return }
            if access == .authorized, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
               recognizer.isAvailable,
               !cloud || recognizer.supportsOnDeviceRecognition {
                self.recognizer = recognizer
                recognize(recognizer, run: run)
            } else if !cloud {
                fail("Speech recognition is unavailable. Type the request or check Speech Recognition in Settings.",
                     run: run, settings: access == .denied)
                return
            }
            do {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.record, mode: .measurement)
                try audio.setActive(true)
                audioActive = true
                let node = engine.inputNode
                let format = node.outputFormat(forBus: 0)
                guard format.sampleRate > 0 && format.channelCount > 0 else { throw URLError(.cannotOpenFile) }
                let tap = VoiceTap(format: format, speech: input, cloud: cloud) { [weak self] meter, chunk in
                    Task { @MainActor in self?.append(meter, chunk, run: run) }
                }
                self.tap = tap
                VoiceTap.install(tap, on: node, format: format)
                installed = true
                began = .now
                try engine.start()
                state = .listening
                if ambient { return }
                while run == generation, state == .listening {
                    try await Task.sleep(for: .milliseconds(100))
                    let now = Date.now
                    if now.timeIntervalSince(began) >= 30 {
                        fail("Recording reached 30 seconds. Try a shorter request.", run: run)
                    } else if let lastSound, now.timeIntervalSince(lastSound) >= 2 {
                        finish()
                    } else if lastSound == nil && now.timeIntervalSince(began) > 7 {
                        fail("No speech heard. Try again or type the request.", run: run)
                    }
                }
            } catch is CancellationError {
            } catch { fail("The microphone isn’t available. Try again or type the request.", run: run) }
        }
    }

    private func recognize(_ recognizer: SFSpeechRecognizer, run: UUID) {
        let id = UUID()
        recognitionID = id
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = ambient
        request.contextualStrings = hints
        input = request
        tap?.replaceSpeech(request)
        recognition = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let partial = result?.bestTranscription.formattedString
            let alternatives = result?.isFinal == true ? result?.transcriptions.prefix(5).map { text in
                let scores = text.segments.map(\.confidence).filter { $0 > 0 }
                return VoicePolicy.Reading(text: text.formattedString,
                                           confidence: scores.isEmpty ? nil : scores.reduce(0, +) / Float(scores.count))
            } : nil
            let failed = error != nil
            let noSpeech = (error as NSError?)?.code == 1110
            Task { @MainActor in
                guard let self, run == self.generation, id == self.recognitionID else { return }
                if !self.ambient {
                    if let alternatives { self.readings = alternatives }
                    if self.state == .listening, alternatives != nil || (failed && !self.cloud) { self.finish() }
                    return
                }
                if let partial { self.transcript = self.join(partial) }
                guard alternatives != nil || failed else { return }
                if let alternatives, let text = VoicePolicy.preferred(alternatives, hints: self.hints) {
                    self.localConflict = self.localConflict ?? VoicePolicy.conflict(text, alternatives: alternatives, cloud: false)
                    self.finalized = self.join(text)
                    self.transcript = self.finalized
                } else if failed && !noSpeech {
                    self.input = nil
                    self.tap?.replaceSpeech(nil)
                    self.readings = []
                    if !self.cloud { self.fail("Speech recognition was interrupted. Try again.", run: run) }
                    return
                }
                self.input = nil
                if self.state == .listening, let recognizer = self.recognizer {
                    self.recognize(recognizer, run: run)
                } else if !self.finalized.isEmpty {
                    self.readings = [.init(text: self.finalized, confidence: nil)]
                }
            }
        }
    }

    private func join(_ text: String) -> String {
        finalized.isEmpty ? text : finalized + " " + text
    }

    // Serialize requests without stopping the audio tap. A failed chunk
    // invalidates the whole cloud reading, never just part of the command.
    private func enqueue(_ data: Data, run: UUID) {
        let previous = upload
        // A partial segment must never be offered as the entire request.
        pcm = previous == nil ? data : Data()
        upload = Task { [weak self] in
            var prefix = ""
            if let previous {
                guard let earlier = await previous.value else { return nil }
                prefix = earlier + " "
            }
            guard let self, !Task.isCancelled, self.checkForeground(run), let account = self.account,
                  let request = try? VoicePolicy.transcription(pcm: data, hints: self.hints),
                  let bytes = try? await account.data(request), run == self.generation,
                  let text = (try? JSONDecoder().decode(JSON.self, from: bytes))?["text"].string,
                  !text.isEmpty else { return nil }
            let combined = prefix + text
            if self.input == nil { self.transcript = combined }
            return combined
        }
    }

    private func append(_ level: Float, _ chunk: Data, run: UUID) {
        guard run == generation, state == .listening else { return }
        if ambient {
            if cloud, let part = audioChunks.append(chunk, level: level) { enqueue(part, run: run) }
        } else if pcm.count + chunk.count >= VoicePolicy.maximumBytes {
            fail("Recording reached 30 seconds. Try a shorter request.", run: run)
            return
        }
        if !ambient { pcm.append(chunk) }
        if level > 0.008 { lastSound = .now }
        if Date.now.timeIntervalSince(lastLevel) >= 0.06 {
            lastLevel = .now
            levels = Array((levels + [min(1, level * 12)]).suffix(34))
        }
    }

    func finish() {
        guard state == .listening, checkForeground(generation) else { return }
        let run = generation
        if !ambient && Date.now.timeIntervalSince(began) >= 30 {
            fail("Recording reached 30 seconds. Try a shorter request.", run: run)
            return
        }
        state = .finishing
        if installed || audioActive { stopAudio() }
        if ambient, let onConfirm {
            endSubmission = onConfirm()
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish transcription") { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == run else { return }
                    self.interrupted()
                }
            }
        }
        work?.cancel()
        work = Task { [self] in
            guard checkForeground(run) else { return }
            var recording = pcm
            var remote: String?
            if ambient {
                if let part = audioChunks.flush() { enqueue(part, run: run) }
                recording = pcm
                remote = await upload?.value
            } else if cloud, !pcm.isEmpty, let account {
                let request = try? VoicePolicy.transcription(pcm: pcm, hints: hints)
                pcm = Data()
                if let request, let bytes = try? await account.data(request) {
                    remote = (try? JSONDecoder().decode(JSON.self, from: bytes))?["text"].string
                }
            }
            for _ in 0..<30 where run == generation && readings.isEmpty && input != nil {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, checkForeground(run) else { return }
            if remote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { remote = nil }
            let best = remote ?? VoicePolicy.preferred(readings, hints: hints)
            guard let text = best?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.unicodeScalars.count <= 4000 else {
                if cloud, best == nil, !recording.isEmpty, retainAudio?(recording) == true {
                    fail(LocalCommands.recording, run: run)
                } else { fail("No usable speech. Repeat the request or type it.", run: run) }
                return
            }
            if remote == nil, let localConflict {
                fail(localConflict, run: run)
                return
            }
            if checkCommand, let conflict = VoicePolicy.conflict(text, alternatives: readings, cloud: remote != nil) {
                fail(conflict, run: run)
                return
            }
            let output = result
            // Keep the protected marker until the final transcript has been staged.
            let finishSubmission = endSubmission
            endSubmission = nil
            defer { finishSubmission?() }
            cancel()
            usedFallback = cloud && remote == nil
            output?(.success(text))
        }
    }

    func interrupted() {
        if active { fail("Recording interrupted. Repeat the request or type it.", run: generation) }
    }

    private func fail(_ text: String, run: UUID, settings: Bool = false) {
        guard run == generation else { return }
        let output = result
        cancel()
        needsSettings = settings
        message = text
        output?(.failure(TrackingError(text)))
    }

    private func stopAudio() {
        if installed {
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
        engine.stop()
        input?.endAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        audioActive = false
    }

    func cancel() {
        generation = UUID()
        endSubmission?()
        endSubmission = nil
        onConfirm = nil
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        work?.cancel()
        work = nil
        wakePermissionCheck()
        if installed || audioActive { stopAudio() }
        upload?.cancel()
        upload = nil
        tap = nil
        audioChunks = AmbientAudio()
        finalized = ""
        localConflict = nil
        transcript = ""
        ambient = false
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        input = nil
        result = nil
        retainAudio = nil
        lastSound = nil
        levels = []
        pcm = Data()
        readings = []
        hints = []
        account = nil
        needsSettings = false
        message = nil
        usedFallback = false
        state = .ready
    }
}
