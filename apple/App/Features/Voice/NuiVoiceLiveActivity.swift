import Foundation

/// Platform-neutral call phases used by the app. The iOS Live Activity maps
/// these onto its ActivityKit content state; macOS has no Live Activity.
enum NuiVoicePhase: Sendable {
    case connecting
    case live
    case reconnecting
    case ended
}

/// Platform-neutral command from a Live Activity button.
enum NuiVoiceCommand: Sendable {
    case end
    case toggleMute
}

#if os(iOS)
@preconcurrency import ActivityKit
import UIKit

/// Owns the one voice Live Activity. Requests run in order, so an end never
/// overtakes the update before it. A disabled or rejected Live Activity never
/// interferes with the call.
///
/// The lifecycle follows the OpenCode Mobile call activity
/// (github.com/anomalyco/opencode-mobile, MIT, Copyright (c) 2026 Anomaly):
/// phase + timer + mute/end buttons, a stale date refreshed by a heartbeat,
/// retry when activities become available again, dismissal handling, and a
/// short "Call ended" linger before the activity is dismissed.
@MainActor
final class NuiVoiceLiveActivity {
    static let shared = NuiVoiceLiveActivity()

    typealias Content = NuiVoiceActivityAttributes.ContentState

    /// The activity's `ActivityState`, without importing ActivityKit states into
    /// the rest of the app.
    enum Presentation: String, Sendable {
        case pending
        case active
        case stale
        case ended
        case dismissed

        /// False once it ended or the user dismissed it.
        var isShowing: Bool {
            self == .pending || self == .active || self == .stale
        }
    }

    private enum Request {
        case update(NuiVoicePhase, muted: Bool, mode: String, title: String)
        case end
        case endAll
        /// The heartbeat: what shows now, with a later stale date.
        case refresh
        case finishEnded(activityID: String, content: Content)
        /// Try again to start a call's activity that couldn't start.
        case retry
        case enablementChanged(Bool)
        case stateChanged(activityID: String, Presentation)
        /// A background intent's Connecting activity, before the call exists.
        case prestart(NuiVoiceActivityAttributes)
        /// The call never took the prestarted activity over.
        case prestartExpired
    }

    private struct Queued {
        let request: Request
        let completion: CheckedContinuation<Void, Never>?
    }

    /// The activity reads as ended if the app stops refreshing it this long.
    static let staleInterval: TimeInterval = 15 * 60
    static let heartbeatInterval: Duration = .seconds(5 * 60)
    static let endedLinger: TimeInterval = 3

    /// Mute/End taps forwarded to the active call.
    var onCommand: ((NuiVoiceCommand) -> Void)?

    private var activityID: String?
    /// The live call the activity shows; nil once it ended.
    private var content: Content?
    /// The call's attributes, kept to retry a start that failed, or to take over
    /// a prestarted background activity.
    private var attributes: NuiVoiceActivityAttributes?
    /// The user swiped the activity away; don't bring it back during this call.
    private var dismissedByUser = false
    /// Why this call's activity couldn't start, and whether Settings allowed
    /// activities then. Updates don't ask again until that changes or the app
    /// comes back to the foreground.
    private var failure: (isEnabled: Bool, error: String)?
    private var lastEnablement: Bool?
    private var pendingEnd: Task<Void, Never>?
    private var stateObservation: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var queue: [Queued] = []
    private var isDraining = false
    private var commandTask: Task<Void, Never>?
    private var enablementTask: Task<Void, Never>?
    private var foregroundObserver: NSObjectProtocol?
    /// A prestarted activity is waiting for its call's first update.
    private var awaitsCall = false
    private var prestartStarted = false
    private var callWaiters: [CheckedContinuation<Bool, Never>] = []

    private init() {
        observeEnablement()
        observeForeground()
        commandTask = Task { [weak self] in
            for await command in NuiVoiceActivityCommands.shared.stream() {
                guard let self else { return }
                await self.handle(command)
            }
        }
    }

    // MARK: - App API

    /// Shows the call in the one activity, starting it if needed. The manager
    /// supplies the timer start: the first live/reconnecting update, carried
    /// across reconnects and kept for the ended presentation.
    func update(phase: NuiVoicePhase, muted: Bool, mode: String, title: String) {
        enqueue(.update(phase, muted: muted, mode: mode, title: title))
    }

    /// Ends the current call, showing "Call ended" briefly first.
    func end() {
        enqueue(.end)
    }

    /// Dismisses activities a previous launch left behind.
    func endAll() {
        enqueue(.endAll)
    }

    /// Shows Connecting for a call a background intent is about to start.
    /// A call already showing counts as started.
    func prestart(_ attributes: NuiVoiceActivityAttributes) async -> Bool {
        await enqueueAndWait(.prestart(attributes))
        return prestartStarted
    }

    /// True once the call's first update reaches the prestarted activity (or
    /// nothing was waiting for one); false, with the activity ended, after
    /// `timeout`.
    func awaitCall(timeout: Duration) async -> Bool {
        guard awaitsCall else { return content != nil }
        let expiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.enqueueAndWait(.prestartExpired)
        }
        defer { expiry.cancel() }
        return await withCheckedContinuation { callWaiters.append($0) }
    }

    // MARK: - Commands

    private func handle(_ command: NuiVoiceActivityCommand) async {
        guard let content, content.phase != .ended else {
            await enqueueAndWait(.endAll)
            return
        }
        switch command {
        case .end:
            guard let onCommand else {
                await enqueueAndWait(.endAll)
                return
            }
            onCommand(.end)
        case .toggleMute:
            guard let onCommand else {
                await enqueueAndWait(.endAll)
                return
            }
            onCommand(.toggleMute)
        }
    }

    // MARK: - Queue

    private func enqueue(_ request: Request) {
        queue.append(Queued(request: request, completion: nil))
        drain()
    }

    private func enqueueAndWait(_ request: Request) async {
        await withCheckedContinuation { continuation in
            queue.append(Queued(request: request, completion: continuation))
            drain()
        }
    }

    private func drain() {
        guard !isDraining else { return }
        isDraining = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while !self.queue.isEmpty {
                let item = self.queue.removeFirst()
                await self.apply(item.request)
                item.completion?.resume()
            }
            self.isDraining = false
        }
    }

    private func apply(_ request: Request) async {
        switch request {
        case let .update(phase, muted, mode, title):
            await showUpdate(phase: phase, muted: muted, mode: mode, title: title)
        case .end:
            await endCurrent()
        case .endAll:
            await endEverything()
        case .refresh:
            await refresh()
        case let .finishEnded(activityID, content):
            await finishEnded(activityID: activityID, content: content)
        case .retry:
            await retry(reason: "foreground")
        case let .enablementChanged(enabled):
            await enablementChanged(enabled)
        case let .stateChanged(activityID, state):
            await stateChanged(activityID: activityID, state: state)
        case let .prestart(attributes):
            await applyPrestart(attributes)
        case .prestartExpired:
            await prestartExpired()
        }
    }

    // MARK: - Update

    private func showUpdate(phase: NuiVoicePhase, muted: Bool, mode: String, title: String) async {
        let phase = Self.phase(phase)
        if phase == .ended, content == nil, pendingEnd != nil {
            return
        }
        let previous = content
        if phase == .connecting, previous?.phase == .ended {
            resetCall()
        }

        let carriedStart = previous?.phase == .ended ? nil : previous?.startedAt
        let startedAt: Date?
        switch phase {
        case .live, .reconnecting:
            startedAt = carriedStart ?? Date()
        case .connecting:
            startedAt = nil
        case .ended:
            startedAt = previous?.startedAt
        }

        let content = Content(
            phase: phase,
            isMuted: muted,
            startedAt: startedAt,
            mode: mode
        )
        let attributes = NuiVoiceActivityAttributes(title: title)
        finishWaiting(callStarted: phase != .ended)
        if phase == .ended {
            await end(showing: content)
        } else {
            await show(content, attributes: attributes)
        }
    }

    private func show(_ content: Content, attributes: NuiVoiceActivityAttributes) async {
        if content == self.content,
           let id = activityID,
           Activity<NuiVoiceActivityAttributes>.state(id: id)?.isShowing == true {
            startHeartbeat()
            return
        }
        cancelPendingEnd()
        let wasShowingCall = self.content != nil
        self.content = content
        self.attributes = attributes

        if let id = activityID, let state = Activity<NuiVoiceActivityAttributes>.state(id: id), state.isShowing {
            await Activity<NuiVoiceActivityAttributes>.update(id: id, content: content, staleDate: Self.staleDate())
            startHeartbeat()
            return
        }

        // Gone while it showed this call: the user swiped it away, or the
        // system took it. A rejoin starts afresh.
        if activityID != nil, wasShowingCall {
            dismissedByUser = true
            activityID = nil
        }
        stopHeartbeat()

        guard !dismissedByUser else { return }
        if let failure, failure.isEnabled == Self.activitiesEnabled { return }
        await start(content)
    }

    private func start(_ content: Content) async {
        guard let attributes else { return }
        let enabled = Self.activitiesEnabled
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: content, staleDate: Self.staleDate()),
                pushType: nil
            )
            activityID = activity.id
            failure = nil
            observeState(of: activity.id)
            startHeartbeat()
            #if DEBUG
            print("[NuiVoice] live activity started id=\(activity.id) phase=\(content.phase.rawValue)")
            #endif
        } catch {
            failure = (enabled, Self.describe(error))
            activityID = nil
            stopHeartbeat()
            #if DEBUG
            print("[NuiVoice] live activity failed: \(Self.describe(error))")
            #endif
        }
    }

    private func endCurrent() async {
        guard let content, content.phase != .ended else { return }
        await end(showing: Content(
            phase: .ended,
            isMuted: content.isMuted,
            startedAt: content.startedAt,
            mode: content.mode
        ))
    }

    /// The Dynamic Island drops an ended activity at once, so "Call ended" is
    /// shown on the running activity, which ends a moment later. It goes stale
    /// then too, in case the app is suspended before it can end it.
    private func end(showing content: Content) async {
        finishWaiting(callStarted: false)
        stopHeartbeat()
        self.content = nil
        resetCall()
        guard let id = activityID, Activity<NuiVoiceActivityAttributes>.state(id: id)?.isShowing == true else {
            activityID = nil
            return
        }
        await Activity<NuiVoiceActivityAttributes>.update(
            id: id,
            content: content,
            staleDate: Date().addingTimeInterval(Self.endedLinger)
        )
        #if DEBUG
        print("[NuiVoice] live activity ended id=\(id)")
        #endif
        cancelPendingEnd()
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Voice call activity") { [weak self] in
                self?.endBackgroundTask()
            }
        }
        pendingEnd = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.endedLinger))
            guard !Task.isCancelled else { return }
            await self?.enqueueAndWait(.finishEnded(activityID: id, content: content))
        }
    }

    private func finishEnded(activityID: String, content: Content) async {
        // A rejoin took the activity back before this ran.
        if self.activityID == activityID, self.content != nil { return }
        if self.activityID == activityID {
            self.activityID = nil
        }
        await Activity<NuiVoiceActivityAttributes>.find(id: activityID)?
            .end(ActivityContent(state: content, staleDate: nil), dismissalPolicy: .immediate)
        endBackgroundTask()
    }

    private func endEverything() async {
        stopHeartbeat()
        cancelPendingEnd()
        stateObservation?.cancel()
        stateObservation = nil
        activityID = nil
        content = nil
        resetCall()
        await NuiVoiceActivityCommands.endAllActivities()
        finishWaiting(callStarted: false)
    }

    // MARK: - Heartbeat

    private func refresh() async {
        guard let content, let id = activityID, Activity<NuiVoiceActivityAttributes>.state(id: id)?.isShowing == true else {
            stopHeartbeat()
            return
        }
        await Activity<NuiVoiceActivityAttributes>.update(id: id, content: content, staleDate: Self.staleDate())
    }

    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        heartbeat = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.heartbeatInterval)
                guard !Task.isCancelled else { return }
                await self?.enqueueAndWait(.refresh)
            }
        }
    }

    private func stopHeartbeat() {
        heartbeat?.cancel()
        heartbeat = nil
    }

    // MARK: - Retry and state

    private func retry(reason: String) async {
        guard let content, content.phase != .ended, !dismissedByUser,
              activityID.map({ Activity<NuiVoiceActivityAttributes>.state(id: $0)?.isShowing != true }) ?? true
        else { return }
        failure = nil
        await start(content)
    }

    private func enablementChanged(_ enabled: Bool) async {
        guard lastEnablement != enabled else { return }
        lastEnablement = enabled
        if enabled, failure != nil {
            await retry(reason: "enabled")
        }
    }

    private func stateChanged(activityID: String, state: Presentation) async {
        // Gone while it showed this call: the user swiped it away, or the
        // system took it.
        guard activityID == self.activityID, content != nil, !state.isShowing else { return }
        dismissedByUser = true
        self.activityID = nil
        stopHeartbeat()
    }

    private func observeState(of id: String) {
        stateObservation?.cancel()
        stateObservation = Task { @MainActor [weak self] in
            guard let activity = Activity<NuiVoiceActivityAttributes>.find(id: id) else { return }
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled else { return }
                await self?.enqueueAndWait(.stateChanged(
                    activityID: id,
                    Self.presentation(state)
                ))
            }
        }
    }

    // MARK: - Prestart

    private func applyPrestart(_ attributes: NuiVoiceActivityAttributes) async {
        prestartStarted = false
        if let id = activityID, content != nil, Activity<NuiVoiceActivityAttributes>.state(id: id)?.isShowing == true {
            prestartStarted = true
            return
        }
        if let id = activityID, content == nil {
            cancelPendingEnd()
            await Activity<NuiVoiceActivityAttributes>.find(id: id)?
                .end(nil, dismissalPolicy: .immediate)
            activityID = nil
        }
        cancelPendingEnd()
        resetCall()
        self.attributes = attributes
        let connecting = Content(
            phase: .connecting,
            isMuted: false,
            startedAt: nil,
            mode: "voice"
        )
        content = connecting
        await start(connecting)
        guard activityID != nil else {
            content = nil
            resetCall()
            return
        }
        prestartStarted = true
        awaitsCall = true
    }

    private func prestartExpired() async {
        guard awaitsCall else { return }
        await endEverything()
        finishWaiting(callStarted: false)
    }

    private func finishWaiting(callStarted: Bool) {
        guard awaitsCall else { return }
        awaitsCall = false
        let waiters = callWaiters
        callWaiters = []
        for waiter in waiters {
            waiter.resume(returning: callStarted)
        }
    }

    /// What one call decided; the next call starts afresh.
    private func resetCall() {
        dismissedByUser = false
        failure = nil
        attributes = nil
        pendingEnd?.cancel()
        pendingEnd = nil
        endBackgroundTask()
    }

    // MARK: - Observation

    private func observeEnablement() {
        lastEnablement = Self.activitiesEnabled
        enablementTask = Task { @MainActor [weak self] in
            let authorization = ActivityAuthorizationInfo()
            for await enabled in authorization.activityEnablementUpdates {
                guard !Task.isCancelled else { return }
                await self?.enqueueAndWait(.enablementChanged(enabled))
            }
        }
    }

    private func observeForeground() {
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.enqueueAndWait(.retry)
            }
        }
    }

    private func cancelPendingEnd() {
        pendingEnd?.cancel()
        pendingEnd = nil
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - Mapping

    private static func phase(_ phase: NuiVoicePhase) -> Content.Phase {
        switch phase {
        case .connecting: .connecting
        case .live: .live
        case .reconnecting: .reconnecting
        case .ended: .ended
        }
    }

    nonisolated fileprivate static func presentation(_ state: ActivityState) -> Presentation {
        switch state {
        case .active: .active
        case .stale: .stale
        case .ended: .ended
        case .dismissed: .dismissed
        default: .active
        }
    }

    private static var activitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private static func staleDate() -> Date {
        Date().addingTimeInterval(staleInterval)
    }

    private static func describe(_ error: any Error) -> String {
        if let error = error as? ActivityAuthorizationError {
            return "ActivityAuthorizationError.\(error)"
        }
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}

private extension Activity where Attributes == NuiVoiceActivityAttributes {
    static func find(id: String) -> Activity<Attributes>? {
        activities.first { $0.id == id }
    }

    static func state(id: String) -> NuiVoiceLiveActivity.Presentation? {
        find(id: id).map { NuiVoiceLiveActivity.presentation($0.activityState) }
    }

    static func update(id: String, content: Attributes.ContentState, staleDate: Date) async {
        await find(id: id)?.update(ActivityContent(state: content, staleDate: staleDate))
    }
}
#else
/// macOS has no Live Activities; the app's voice controllers still call the
/// same API.
@MainActor
final class NuiVoiceLiveActivity {
    static let shared = NuiVoiceLiveActivity()

    var onCommand: ((NuiVoiceCommand) -> Void)?

    private init() {}

    func update(phase: NuiVoicePhase, muted: Bool, mode: String, title: String) {}
    func end() {}
    func endAll() {}
}
#endif
