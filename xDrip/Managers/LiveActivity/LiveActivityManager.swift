//
//  LiveActivityManager.swift
//  xdrip
//
//  Created by Paul Plant on 31/12/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import ActivityKit
import Foundation
import OSLog
import SwiftUI
import UIKit

/// Automatic refresh policy. The explicit restart intent bypasses renewal throttling.
enum LiveActivityRefresh {
    typealias State = XDripWidgetAttributes.ContentState
    static let duplicateWindow: TimeInterval = 5

    static func needsRenewal(start: Date, now: Date) -> Bool {
        now.timeIntervalSince(start) >= ConstantsLiveActivity.allowLiveActivityRestartAfterSeconds
    }

    static func timed(_ state: State, start: Date, now: Date) -> State {
        var result = state
        result.eventStartDate = start
        result.warnUserToOpenApp = now.timeIntervalSince(start) > ConstantsLiveActivity.warnLiveActivityAfterSeconds
        return result
    }

    /// Ignore only a burst for the same fresh reading. Later callbacks must still redraw
    /// aging values, warm-up transitions and external status even without a new reading.
    static func isDuplicate(_ next: State, displayed: State, publishedAt: Date, now: Date) -> Bool {
        guard (0..<duplicateWindow).contains(now.timeIntervalSince(publishedAt)),
              next.sensorWarmupEndDate == nil, next.aidStatus == nil,
              let reading = next.bgReadingDate,
              (0..<ConstantsWidgetExtension.bgReadingDateStaleInMinutes).contains(now.timeIntervalSince(reading)),
              reading == displayed.bgReadingDate else { return false }

        var comparable = next
        // Every local snapshot is timestamped anew. Never extend the displayed lifetime
        // or mask a change of source, visibility, availability or amount.
        if let old = displayed.therapyMetrics, let new = next.therapyMetrics {
            guard sameMetric(old.iob, new.iob, publishedAt: publishedAt, now: now),
                  sameMetric(old.cob, new.cob, publishedAt: publishedAt, now: now) else { return false }
            comparable.therapyMetrics = old
        }
        return comparable == displayed
    }

    static func sameMetric(_ old: TherapyMetricState, _ new: TherapyMetricState,
                           publishedAt: Date, now: Date) -> Bool {
        guard old.isVisible(at: publishedAt) == new.isVisible(at: now),
              old.value(at: publishedAt) == new.value(at: now) else { return false }
        if old == new { return true }
        guard old.source == .local, new.source == .local,
              old.reason == new.reason, old.amount == new.amount,
              old.visibilityDeadline == new.visibilityDeadline,
              (0..<duplicateWindow).contains(new.referenceDate.timeIntervalSince(old.referenceDate)) else { return false }
        if old.expiresAt == new.expiresAt { return true }
        return old.expiresAt == old.referenceDate.addingTimeInterval(TherapyModelSettings.freshnessInterval)
            && new.expiresAt == new.referenceDate.addingTimeInterval(TherapyModelSettings.freshnessInterval)
            && old.value(at: now) != nil
    }
}

/// manager class to handle the live activity events
public final class LiveActivityManager: ObservableObject {
    // MARK: - Private variables
    
    private var eventAttributes: XDripWidgetAttributes
    private var eventActivity: Activity<XDripWidgetAttributes>?
    
    // ActivityKit updates are serialized so a second request cannot race an update already in progress.
    // If another request arrives while ActivityKit is updating, only the newest content needs to follow it.
    private var pendingUpdate: (contentState: XDripWidgetAttributes.ContentState, forceRestart: Bool)?
    private var isUpdating = false
    private var publicationTask: Task<Void, Never>?
    private weak var penStore: CoreDataManager?
    private var allowsHighReview: ((Double, String?, Date) -> Bool)?
    private var highSession: LiveHighSession?
    private var lastOfferedReading: Date?
    private var savingPenEntry = false
    private var shouldRun = false
    private var commandRevision = 0
    private var backgroundUpdateTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    
    // initialize an "empty" contentState and use this to hold the current context state of the live activity after each start/update
    // this makes it much easier to restart from an App Intent without needing to generate a new context to send
    @Published private var persistentContentState = XDripWidgetAttributes.ContentState(
        bgReadingValues: [0],
        bgReadingDates: [.now],
        isMgDl: true,
        slopeOrdinal: 0,
        deltaValueInUserUnit: 0,
        urgentLowLimitInMgDl: 0,
        lowLimitInMgDl: 0,
        highLimitInMgDl: 0,
        urgentHighLimitInMgDl: 0,
        liveActivityType: .normal,
        dataSourceDescription: "",
        aidStatus: nil
    )
    
    // the start date of the event so when know track when to proactively end/restart the activity
    private var eventStartDate: Date
    private var lastStartAttemptDate: Date

    private var lastPublication: (state: LiveActivityRefresh.State, at: Date)?
    private let maximumContentStateEncodedBytes = 3_500
    
    // static shared singleton of LiveActivityManager
    static let shared = LiveActivityManager()
    
    // for trace
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryLiveActivityManager)
    
    // initializer - declared as private to prevent outside initialization (due to singleton useage intent)
    private init() {
        eventAttributes = XDripWidgetAttributes()
        eventStartDate = Date()
        lastStartAttemptDate = .distantPast
    }
}

// MARK: - Helper Extension

extension LiveActivityManager {
    /// Uses the most recent real state for the Settings preview once glucose limits are available.
    var contentStateForPreview: XDripWidgetAttributes.ContentState? {
        persistentContentState.urgentLowLimitInMgDl > 0 ? persistentContentState : nil
    }

    @MainActor
    private func alreadyDisplayed(_ state: LiveActivityRefresh.State, now: Date) -> Bool {
        guard let lastPublication, now.timeIntervalSince(lastPublication.at) < LiveActivityRefresh.duplicateWindow,
              let activity = eventActivity, activity.activityState == .active,
              // ActivityKit may still report A while the last submission B is propagating.
              // In that case a new request for A cannot be dropped.
              activity.content.state == lastPublication.state else { return false }
        return LiveActivityRefresh.isDuplicate(state, displayed: lastPublication.state,
                                               publishedAt: lastPublication.at, now: now)
    }

    /// Public API: serialized update entry point
    @MainActor
    func update(contentState: XDripWidgetAttributes.ContentState, forceRestart: Bool = false) {
        let now = Date()
        var next = LiveActivityRefresh.timed(contentState, start: eventStartDate, now: now)
        // Reuse the current snapshot. The URL handler and Home check ownership again on tap.
        let defaults = UserDefaults.standard
        let metrics = next.therapyMetrics
        next.showPenCalculator = defaults.isMaster && RootHomeCalculatorShortcutPolicy.isVisible(
            policy: defaults.dataFlowPolicy, cutover: TreatmentSourceCutover.current(),
            iobSource: metrics?.iob.source, cobSource: metrics?.cob.source,
            isHistorical: false, localInputsComplete: metrics?.iob.reason != .readFailed && metrics?.cob.reason != .readFailed)
        let help = LowHelpMonitor.shared.facts(now: now)
        next.lowCheckAt = defaults.isMaster ? help.due : nil
        next.needsLowHelp = defaults.isMaster && help.priority ? true : nil
        next.penAction = currentPenAction(for: next, now: now)
        if shouldRun, !isUpdating, !forceRestart, alreadyDisplayed(next, now: now) { return }
        let contentState = next.limitedForActivityPayload(maximumEncodedBytes: maximumContentStateEncodedBytes)

        commandRevision += 1
        shouldRun = true
        persistentContentState = contentState

        // Keep the newest content, but do not lose a pending restart request when updates are coalesced.
        let shouldForceRestart = forceRestart || pendingUpdate?.forceRestart == true
        pendingUpdate = (contentState, shouldForceRestart)

        beginBackgroundUpdateTaskIfNeeded()
        startProcessingIfNeeded()
    }

    @MainActor
    private func startProcessingIfNeeded() {
        guard shouldRun, pendingUpdate != nil, !isUpdating else { return }

        isUpdating = true
        publicationTask = Task { @MainActor [weak self] in
            await self?.processPendingUpdates()
        }
    }

    @MainActor
    private func processPendingUpdates() async {
        defer {
            isUpdating = false
            publicationTask = nil
            endBackgroundUpdateTaskIfNeeded()
        }

        while let update = pendingUpdate {
            pendingUpdate = nil
            await ensureActivity(contentState: update.contentState, forceRestart: update.forceRestart)
        }
    }

    @MainActor
    private func beginBackgroundUpdateTaskIfNeeded() {
        guard backgroundUpdateTaskIdentifier == .invalid else { return }

        // ActivityKit permits background updates, but the app still needs execution time to finish
        // the asynchronous update. Request that time before queuing the processor, as recommended by:
        // https://developer.apple.com/documentation/activitykit/activity/update(_:)
        // https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask(withname:expirationhandler:)
        backgroundUpdateTaskIdentifier = UIApplication.shared.beginBackgroundTask(
            withName: "Live Activity Update",
            expirationHandler: { [weak self] in
                guard let self else { return }

                trace("in LiveActivityManager, background update task expired", log: self.log, category: ConstantsLog.categoryLiveActivityManager, type: .error)
                self.endBackgroundUpdateTaskIfNeeded()
            }
        )

        if backgroundUpdateTaskIdentifier == .invalid {
            trace("in LiveActivityManager, could not begin background update task", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .error)
        }
    }

    @MainActor
    private func endBackgroundUpdateTaskIfNeeded() {
        guard backgroundUpdateTaskIdentifier != .invalid else { return }

        let identifier = backgroundUpdateTaskIdentifier
        backgroundUpdateTaskIdentifier = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }

    /// Public API: End all activities
    @MainActor
    func endAll() async {
        // Disabled updates can arrive every minute. Avoid resetting @Published state
        // while idle, but still stop any activity left behind by a previous process.
        guard shouldRun || isUpdating || eventActivity != nil || !Activity<XDripWidgetAttributes>.activities.isEmpty else { return }
        commandRevision += 1
        let endRevision = commandRevision
        shouldRun = false
        highSession = nil
        persistentContentState.penAction = nil
        pendingUpdate = nil
        // clear the warm-up state so heartbeats don't keep updating an ended activity
        persistentContentState.sensorWarmupEndDate = nil
        persistentContentState.sensorWarmupConfirmationUntil = nil
        await endActivities()

        // A newer update may arrive while ActivityKit is ending the previous activity. Requeue the
        // latest requested state so that the newer update, rather than the older stop, wins.
        guard shouldRun, commandRevision != endRevision else { return }

        pendingUpdate = (persistentContentState, false)
        startProcessingIfNeeded()
    }

    @MainActor
    private func endActivities() async {
        lastPublication = nil
        for activity in Activity<XDripWidgetAttributes>.activities {
            trace("in endAll, ending live activity: %{public}@", log: self.log, category: ConstantsLog.categoryLiveActivityManager, type: .info, String(describing: activity.id))
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        eventActivity = nil
    }

    /// Public API: Restart from intent/shortcut
    @MainActor
    func restartFromIntent() {
        if (UserDefaults.standard.isMaster || (!UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType == .heartbeat)) && UserDefaults.standard.liveActivityType != .disabled {
            if persistentContentState.urgentLowLimitInMgDl > 0 {
                trace("in restartFromIntent, will try and end/restart current Live Activity", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info)
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.highSession = nil
                    self.persistentContentState.penAction = nil
                    self.pendingUpdate?.contentState.penAction = nil
                    self.commandRevision += 1
                    self.shouldRun = true
                    await self.startActivity(contentState: self.persistentContentState)
                }
            } else {
                trace("in restartFromIntent, cannot restart live activity from Intent because there is no persistentContentState available", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info)
            }
        } else {
            trace("in restartFromIntent, will NOT try and restart Live Activity as not in master or not follower+heartbeat or LAs are not enabled", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info)}
    }

    /// Recover orphaned activities if needed. This likely won't usually be needed often but if we can do it, then we will avoid
    /// leaving an orphaned live activity on the lock screen
    @MainActor
    private func recoverOrphanedActivityIfNeeded() async {
        if shouldRun, eventActivity == nil {
            let existing = Activity<XDripWidgetAttributes>.activities.first
            if let found = existing {
                eventActivity = found
                eventStartDate = found.content.state.eventStartDate
                lastPublication = nil
                trace("in recoverOrphanedActivityIfNeeded, recovered orphaned live activity: %{public}@", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info, String(describing: found.id))
            }
        }
    }

    /// Unifies start/update logic into a single function
    @MainActor
    private func ensureActivity(contentState: XDripWidgetAttributes.ContentState, forceRestart: Bool = false) async {
        guard shouldRun else { return }

        // first let's see if we can recover any orphaned live activities and bring them back into scope
        await recoverOrphanedActivityIfNeeded()
        
        if !ActivityAuthorizationInfo().areActivitiesEnabled {
            trace("in ensureActivity, live activities are disabled in the iPhone Settings or permission has not been given.", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info, troubleshooting: .detailed(.integration(name: .liveActivity, activity: .permissionDenied)))
            return
        }
        
        let activityState = eventActivity?.activityState
        let needsStart = eventActivity == nil || activityState == .dismissed || activityState == .ended
        let renew = forceRestart && LiveActivityRefresh.needsRenewal(start: eventStartDate, now: Date())
        if needsStart || renew {
            // Foreground requests can reach this queue after the app has left the screen.
            // Never end a working activity if we cannot create the replacement.
            guard UIApplication.shared.applicationState == .active else {
                if !needsStart { await updateActivity(to: contentState) }
                return
            }
            if !forceRestart && Date().timeIntervalSince(lastStartAttemptDate) < 2 { return }
            guard await startActivity(contentState: contentState) else { return }
            if activityState == .dismissed || activityState == .ended {
                trace("in ensureActivity, restarted live activity after dismissal/end", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info, troubleshooting: .detailed(.integration(name: .liveActivity, activity: .restarted)))
            }
            return
        }

        await updateActivity(to: contentState)
    }

    /// end all live activities that are spawned from the app
    @MainActor
    func endAllActivities() async {
        await endAll()
    }
    
    /// will start a new live activity event based upon the content state passed to the function
    /// - Parameter contentState: the content state of the new activity
    @MainActor
    @discardableResult
    private func startActivity(contentState: XDripWidgetAttributes.ContentState) async -> Bool {
        guard shouldRun else { return false }

        let now = Date()
        lastStartAttemptDate = now
        
        let updatedContentState = LiveActivityRefresh.timed(contentState, start: now, now: now)
        
        let content = ActivityContent(state: updatedContentState, staleDate: updatedContentState.nextStaleDate(at: now), relevanceScore: 1.0)
        
        do {
            // Capture only existing activities. A later request may arrive while end() suspends.
            var previous = Activity<XDripWidgetAttributes>.activities
            if let eventActivity, !previous.contains(where: { $0.id == eventActivity.id }) {
                previous.append(eventActivity)
            }
            let replacement = try Activity.request(
                attributes: eventAttributes,
                content: content,
                pushType: nil
            )
            eventActivity = replacement
            eventStartDate = now
            lastPublication = (updatedContentState, now)
            
            // update the persistent content state with the new/updated content state
            persistentContentState = updatedContentState
            
            trace("in startActivity, new live activity started: %{public}@", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .info, troubleshooting: .detailed(.integration(name: .liveActivity, activity: .succeeded(itemCount: nil))), String(describing: eventActivity?.id))
            for activity in previous where activity.id != replacement.id {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return true
        } catch {
            // A rejected renewal must not reset the clock or lose the last working activity.
            if let activity = eventActivity, activity.activityState == .active || activity.activityState == .stale {
                await updateActivity(to: contentState)
            }
            trace("in startActivity, error: %{public}@", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .error, troubleshooting: .detailed(.integration(name: .liveActivity, activity: .failed)), error.localizedDescription)
            return false
        }
    }
    
    /// update the current live activity
    /// - Parameter contentState: the updated context state of the activity
    @MainActor
    private func updateActivity(to contentState: XDripWidgetAttributes.ContentState) async {
        guard shouldRun, let activity = eventActivity else { return }
        let now = Date()
        let next = LiveActivityRefresh.timed(contentState, start: eventStartDate, now: now)
        // Recheck after queued updates and after payload trimming.
        guard !alreadyDisplayed(next, now: now) else { return }
        if persistentContentState != next { persistentContentState = next }
        lastPublication = (next, now)
        await activity.update(ActivityContent(state: next, staleDate: next.nextStaleDate(at: now)))
        trace("in updateActivity, live activity updated", log: log, category: ConstantsLog.categoryLiveActivityManager, type: .debug, troubleshooting: .detailed(.integration(name: .liveActivity, activity: .succeeded(itemCount: nil))))
    }
}

// MARK: - Authenticated pen review, only for an accepted high notification

@MainActor extension LiveActivityManager {
    func configurePenReview(coreDataManager: CoreDataManager,
                            allows: @escaping (Double, String?, Date) -> Bool) {
        penStore = coreDataManager
        allowsHighReview = allows
        if #available(iOS 17.0, *) {
            LivePenIntent.handle = { [weak self] token in
                guard let self else { return }
                await self.handlePenAction(token)
                // Keep the intent alive while the existing serialized publisher drains.
                await self.publicationTask?.value
            }
        }
    }

    private var penAvailable: Bool {
        let defaults = UserDefaults.standard
        return shouldRun && defaults.isMaster && defaults.liveActivityType != .disabled &&
            !LowHelpMonitor.shared.facts().priority &&
            TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy, cutover: TreatmentSourceCutover.current()) &&
            !TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
    }

    func offerHighReview(measuredAt: Date, glucoseMgdl: Double, sensorID: String?,
                         highLimitMgdl: Double, advisoryID: String?) {
        let now = Date()
        let revision = TherapyMetricsManager.shared.forecastInputChangeRevision
        guard penStore != nil, penAvailable, !savingPenEntry,
              lastOfferedReading.map({ $0 < measuredAt }) ?? true,
              let session = LiveHighSession(measuredAt: measuredAt, glucoseMgdl: glucoseMgdl,
                  sensorID: sensorID, highLimitMgdl: highLimitMgdl, advisoryID: advisoryID,
                  inputRevision: revision, now: now),
              session.matches(persistentContentState, revision: revision, now: now) else { return }
        lastOfferedReading = measuredAt
        highSession = session
        update(contentState: persistentContentState)
    }

    private func currentPenAction(for state: LiveActivityRefresh.State, now: Date) -> LivePenAction? {
        if state.needsLowHelp == true || LowHelpMonitor.shared.facts(now: now).priority {
            highSession = nil
            return nil
        }
        if let session = highSession {
            if penAvailable, session.matches(state, revision: TherapyMetricsManager.shared.forecastInputChangeRevision, now: now) {
                return session.action
            }
            highSession = nil
            return nil
        }
        // Never restore an interactive token from ActivityKit or from an old snapshot.
        guard let feedback = state.penAction ?? persistentContentState.penAction,
              feedback.phase != .offer, feedback.phase != .review, now < feedback.validUntil,
              state.bgReadingDate == persistentContentState.bgReadingDate else { return nil }
        return feedback
    }

    func lowHelpChanged() {
        if LowHelpMonitor.shared.facts().priority { highSession = nil }
        guard shouldRun, UserDefaults.standard.liveActivityType != .disabled else { return }
        update(contentState: persistentContentState)
    }

    func invalidateChangedPenReview() {
        guard highSession != nil, currentPenAction(for: persistentContentState, now: .now) == nil,
              shouldRun else { return }
        update(contentState: persistentContentState)
    }

    func dismissPenReview() {
        guard highSession != nil else { return }
        highSession = nil
        if shouldRun { update(contentState: persistentContentState) }
    }

    // A calculator draft remains open even when its scene is behind the Lock Screen.
    private var hasOpenSheet: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.contains { scene in
            scene.windows.contains { $0.rootViewController?.presentedViewController != nil }
        }
    }

    private func canReview(_ session: LiveHighSession, at now: Date) -> Bool {
        guard !Task.isCancelled, penAvailable, UIApplication.shared.isProtectedDataAvailable,
              !hasOpenSheet,
              let activity = eventActivity, activity.activityState == .active,
              activity.content.state.penAction?.token == session.action.token,
              session.matches(persistentContentState, revision: TherapyMetricsManager.shared.forecastInputChangeRevision, now: now),
              allowsHighReview?(session.highLimitMgdl, session.advisoryID, now) == true else { return false }
        return true
    }

    private func finishPenReview(_ phase: LivePenAction.Phase, units: String? = nil) {
        highSession = nil
        guard shouldRun, UserDefaults.standard.liveActivityType != .disabled else { return }
        var state = persistentContentState
        state.penAction = LivePenAction(phase: phase, token: UUID(), units: units, validUntil: Date().addingTimeInterval(30))
        update(contentState: state)
    }

    private func handlePenAction(_ token: UUID) async {
        guard let store = penStore, !savingPenEntry, highSession?.consume(token) == true,
              var session = highSession else { return }
        guard canReview(session, at: .now) else { finishPenReview(.unavailable); return }
        let fresh = await LivePenCalculation.review(coreDataManager: store)
        // A refresh, a newer alert, opening the calculator or ending the activity wins over slow work.
        guard highSession?.action.token == token else { return }
        let now = Date()
        guard let fresh, canReview(session, at: now),
              session.advisoryID == nil || fresh.stillPredictsHigh(limitMgdl: session.highLimitMgdl, at: now)
        else { finishPenReview(.unavailable); return }
        switch session.assess(.init(units: fresh.units, signature: fresh.signature), measuredAt: fresh.measuredAt,
                              glucoseMgdl: fresh.glucoseMgdl, sensorID: fresh.sensorID, calculatedAt: fresh.calculatedAt, now: now) {
        case .reject:
            finishPenReview(.unavailable)
        case .display:
            highSession = session
            update(contentState: persistentContentState)
        case .log:
            highSession = nil
            savingPenEntry = true
            defer { savingPenEntry = false }
            let saved = await fresh.logTaken()
            finishPenReview(saved ? .saved : .checkHistory, units: saved ? session.action.units : nil)
        }
    }
}
