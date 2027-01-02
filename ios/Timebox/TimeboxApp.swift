import FamilyControls
import Network
import TimeboxCore
import SwiftUI

@main
struct TimeboxApp: App {
    @UIApplicationDelegateAdaptor(AssistantAppDelegate.self) private var delegate
    @ObservedObject private var authorization = AuthorizationCenter.shared
    @Environment(\.scenePhase) private var phase
    @State private var session = AccountSession()
    @State private var planner: PlannerStore?
    @State private var tracking: TrackingStore?
    @State private var storageError: String?
    @State private var restoringSignIn = true
    @State private var unlocked = UIApplication.shared.isProtectedDataAvailable
    @State private var savedScroll = DayScrollRelay()
    @State private var previewClock = Date.now
    @State private var confirmStorageDiscard = false
    @AppStorage("appearance") private var appearance = Appearance.system
    #if TIMEBOX_DEV
    @State private var preview = false
    #endif

    var body: some Scene {
        WindowGroup {
            #if TIMEBOX_DEV
            if ProcessInfo.processInfo.arguments.contains("-ui-tests") {
                #if targetEnvironment(simulator)
                if let surface = UserDefaults.standard.string(forKey: "TIMEBOX_TEST_ACTIVITY") {
                    SampleActivity(surface: surface)
                } else {
                    PlannerShell().defaultAppStorage(Self.preferences)
                }
                #else
                PlannerShell().defaultAppStorage(Self.preferences)
                #endif
            } else {
                root.defaultAppStorage(Self.preferences).fullScreenCover(isPresented: $preview) {
                    PlannerShell().overlay(alignment: .topTrailing) {
                        Button("Exit preview") { preview = false }.buttonStyle(.bordered).padding(.trailing)
                    }
                }
            }
            #else
            root
            #endif
        }
        .onChange(of: authorization.authorizationStatus, initial: true) {
            appExclusions.refresh(authorization.authorizationStatus)
        }
        .onChange(of: phase) {
            if phase == .active { appExclusions.refresh(authorization.authorizationStatus) }
        }
    }

    private var root: some View {
        Group {
            if let account = session.active, session.phase == .active || session.canShowSuspendedAccount {
                if let planner, let tracking, planner.account === account {
                    AccountPlanner(session: session, planner: planner, tracking: tracking,
                                   scrollRelay: savedScroll)
                        .id(ObjectIdentifier(account))
                        .disabled(session.phase != .active)
                } else if let storageError {
                    ContentUnavailableView {
                        Label("Planner unavailable", systemImage: "lock")
                    } description: { Text(storageError) } actions: {
                        Button("Retry") { open(account) }
                        Button("Sign out", role: .destructive) { confirmStorageDiscard = true }
                    }
                } else if let day = displaySavedDay {
                    saved(day)
                } else { ProgressView("Opening planner…") }
            } else if let day = displaySavedDay {
                saved(day)
            } else if restoringSignIn && (session.phase == .initial || session.phase == .checking) {
                Color.paper.ignoresSafeArea()
            } else {
                VStack {
                    AccountSignInView(session: session)
                    #if TIMEBOX_DEV
                    if session.canPreview { Button("Open sample day") { preview = true }.padding() }
                    #endif
                }
            }
        }
        .background {
            SessionPrivacyCover(protectedDataUnavailable: !unlocked).frame(width: 0, height: 0)
        }
        .preferredColorScheme(appearance.scheme)
        .tint(.planned)
        .task {
            configureErase()
            #if TIMEBOX_DEV && targetEnvironment(simulator)
            if session.phase == .initial, QuickTrackingLaunch.deniedMicrophoneTest {
                _ = try? await QuickTrackingIntent().perform()
            }
            #endif
            await session.restore()
            restoringSignIn = false
            #if TIMEBOX_DEV && !targetEnvironment(simulator)
            if session.phase == .signedOut, ProcessInfo.processInfo.arguments.contains("-TimeboxUSBStartAlice") {
                await session.signIn(.alice)
            }
            #endif
        }
        .onChange(of: session.active.map(ObjectIdentifier.init), initial: true) { before, _ in
            if before != nil && session.active == nil { savedScroll = DayScrollRelay() }
            open(session.active)
        }
        .onChange(of: session.phase) {
            if [.signedOut, .eraseFailed, .recovering].contains(session.phase) { savedScroll = DayScrollRelay() }
        }
        .onChange(of: phase, initial: true) {
            if phase == .active { recheckSavedDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            unlocked = false
            session.clearSavedDay()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            unlocked = true
            recheckSavedDay()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            recheckSavedDay()
        }
        .task(id: previewDeadline) {
            guard let deadline = previewDeadline else { return }
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            recheckSavedDay()
        }
        .task(id: session.retryAvailability) {
            guard let deadline = session.retryAvailability, deadline > .now else { return }
            do { try await Task.sleep(for: .seconds(deadline.timeIntervalSinceNow)) }
            catch { return }
            session.updateRetryAvailability()
        }
        .task(id: automaticRetry) {
            guard let deadline = automaticRetry else { return }
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            if automaticRetry == deadline { Task { await session.retry() } }
        }
        .task(id: phase == .active && unlocked) {
            guard phase == .active, unlocked else { return }
            let monitor = NWPathMonitor()
            let network = AsyncStream<Bool> { stream in
                monitor.pathUpdateHandler = { stream.yield($0.status == .satisfied) }
                stream.onTermination = { _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue(label: "Timebox.network"))
            }
            var previous: Bool?
            for await connected in network {
                if connected, previous == false, automaticRetry != nil, session.canRetryAfterReconnect {
                    Task { await session.retry() }
                }
                previous = connected
            }
        }
        .alert("Waiting for connection", isPresented: Binding(
            get: { session.active != nil && session.phase == .retry && !confirmStorageDiscard },
            set: { _ in }
        )) {
            Button("Retry") { Task { await session.retry() } }
                .disabled(!session.retryReady)
            Button("Sign out", role: .destructive) { confirmStorageDiscard = true }
        }
        .confirmationDialog("Discard local changes and sign out?", isPresented: $confirmStorageDiscard,
                            titleVisibility: .visible) {
            Button("Discard and sign out", role: .destructive) {
                savedScroll = DayScrollRelay()
                session.signOut()
            }
        } message: {
            Text("Stay signed in to let changes sync, or discard the changes saved on this device.")
        }
        .onOpenURL { receive($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { receive(url) }
        }
    }

    private var displaySavedDay: SavedDay? {
        guard unlocked, phase == .active, let day = session.savedDay,
              session.savedDayIsCurrent(day) else { return nil }
        return day
    }

    private var previewDeadline: Date? {
        guard phase == .active, unlocked, session.active == nil || session.phase != .active,
              let verified = session.verified, let remaining = verified.remaining() else { return nil }
        let clock = ReportingClock(timeZone: verified.zone)
        return min(clock.dayInterval(containing: previewClock).end, .now.addingTimeInterval(remaining))
    }

    private var automaticRetry: Date? {
        guard phase == .active, unlocked, session.phase == .retry,
              displaySavedDay != nil || session.active != nil && session.canShowSuspendedAccount else { return nil }
        return session.retryAt
    }

    private func recheckSavedDay() {
        previewClock = .now
        guard unlocked, phase == .active else { return }
        if let day = session.savedDay, !session.savedDayIsCurrent(day) { session.clearSavedDay() }
        session.expireSuspendedAccount()
        session.loadSavedDay()
    }

    private func saved(_ day: SavedDay) -> some View {
        SavedDayView(day: day, scroll: savedScroll) { savedStatus }
    }

    private var savedStatus: some View {
        ViewThatFits(in: .horizontal) {
            HStack { savedLabel; Spacer(minLength: 12); savedActions }
            VStack(alignment: .leading, spacing: 0) { savedLabel; savedActions }
        }
        .font(.timeboxBody(13, weight: .medium))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(Color.planSurface, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var savedLabel: some View {
        Text("Saved Day · Read only")
            .foregroundStyle(Color.ink)
            .accessibilityIdentifier("account.savedDay")
    }

    private var savedActions: some View {
        HStack(spacing: 16) {
            if session.phase == .retry {
                Button("Retry") { Task { await session.retry() } }
                    .disabled(!session.retryReady)
                    .frame(minHeight: 44)
            }
            Button("Sign out", role: .destructive) { confirmStorageDiscard = true }
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private func receive(_ url: URL) {
        configureErase()
        Task { await session.receive(url) }
    }

    private func configureErase() {
        let current = $planner
        session.onErase = { origin, id in
            current.wrappedValue?.close()
            try AccountStorage.erase(origin: origin, id: id)
        }
    }

    private func open(_ account: ActiveAccount?) {
        planner?.close()
        planner = nil
        tracking = nil
        storageError = nil
        confirmStorageDiscard = false
        guard let account else { return }
        do {
            let storage = try AccountStorage(origin: account.origin, id: account.id)
            let planner = try PlannerStore(account: account, storage: storage)
            let tracking = TrackingStore(account: account, storage: storage)
            planner.tracking = tracking
            tracking.planner = planner
            self.tracking = tracking
            self.planner = planner
            session.clearSavedDay()
        } catch { storageError = error.localizedDescription }
    }

    #if TIMEBOX_DEV
    // UI tests must never clear a developer's own shortcuts or appearance.
    private static let preferences: UserDefaults = {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-account-ui-tests"),
           let run = ProcessInfo.processInfo.environment["TIMEBOX_TEST_RUN"], UUID(uuidString: run) != nil {
            return UserDefaults(suiteName: "com.timebox.ios.dev.fixture." + run)!
        }
        guard arguments.contains("-ui-tests") else { return .standard }
        let suite = "com.timebox.ios.dev.uitests"
        let defaults = UserDefaults(suiteName: suite)!
        if arguments.contains("-reset-test-state") { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }()
    #endif
}

#if TIMEBOX_DEV && targetEnvironment(simulator)
extension QuickTrackingLaunch {
    // Exercise the app side of a cold control launch in an isolated UI test.
    // Never ask the Mac for microphone access in this mode.
    static var deniedMicrophoneTest: Bool {
        let process = ProcessInfo.processInfo
        return process.arguments.contains("-account-ui-tests") &&
            process.arguments.contains("-quick-tracking-denied") &&
            UUID(uuidString: process.environment["TIMEBOX_TEST_RUN"] ?? "") != nil
    }
}
#endif
