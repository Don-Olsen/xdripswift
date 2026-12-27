//
//  NotificationController.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 24/5/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UserNotifications

#if canImport(WatchKit)
import WatchKit

class NotificationController: WKUserNotificationHostingController<NotificationView> {
    var alertTitle: String?
    var bgReadingValues: [Double]?
    var bgReadingDates: [Date]?
    var isMgDl: Bool?
    var slopeOrdinal: Int?
    var deltaValueInUserUnit: Double?
    var urgentLowLimitInMgDl: Double?
    var lowLimitInMgDl: Double?
    var highLimitInMgDl: Double?
    var urgentHighLimitInMgDl: Double?
    var alertUrgencyType: AlertUrgencyType?
    
    var bgUnitString: String?
    var bgValueInMgDl: Double?
    var bgReadingDate: Date?
    var bgValueStringInUserChosenUnit: String?
    
    override var body: NotificationView {
        NotificationView(
            alertTitle: alertTitle,
            bgReadingValues: bgReadingValues,
            bgReadingDates: bgReadingDates,
            isMgDl: isMgDl,
            slopeOrdinal: slopeOrdinal,
            deltaValueInUserUnit: deltaValueInUserUnit,
            urgentLowLimitInMgDl: urgentLowLimitInMgDl,
            lowLimitInMgDl: lowLimitInMgDl,
            highLimitInMgDl: highLimitInMgDl,
            urgentHighLimitInMgDl: urgentHighLimitInMgDl,
            alertUrgencyType: alertUrgencyType,
            bgUnitString: bgUnitString,
            bgValueInMgDl: bgValueInMgDl,
            bgReadingDate: bgReadingDate,
            bgValueStringInUserChosenUnit: bgValueStringInUserChosenUnit
        )
    }
    
    override func didReceive(_ notification: UNNotification) {
        // pull the userInfo dictionary from the received notification
        let userInfo = notification.request.content.userInfo
        
        // set the title label. This is common for all notifications
        alertTitle = userInfo["alertTitle"] as? String ?? ""
        
        // set the image and colours based upon the alertUrgencyType
        alertUrgencyType = AlertUrgencyType(rawValue: userInfo["alertUrgencyTypeRawValue"] as? Int ?? 0)
        
        bgReadingValues = userInfo["bgReadingValues"] as? [Double] ?? [0]
        isMgDl = userInfo["isMgDl"] as? Bool ?? true
        slopeOrdinal = userInfo["slopeOrdinal"] as? Int ?? 0
        urgentLowLimitInMgDl = userInfo["urgentLowLimitInMgDl"] as? Double ?? 0
        lowLimitInMgDl = userInfo["lowLimitInMgDl"] as? Double ?? 0
        highLimitInMgDl = userInfo["highLimitInMgDl"] as? Double ?? 0
        urgentHighLimitInMgDl = userInfo["urgentHighLimitInMgDl"] as? Double ?? 0
        
        let bgReadingDatesFromDictionary: [Double] = userInfo["bgReadingDatesAsDouble"] as? [Double] ?? [0]
        deltaValueInUserUnit = WatchGlucoseDelta.fromPhone(userInfo["deltaValueInUserUnit"] as? Double,
            valuesMgDl: bgReadingValues ?? [], dates: bgReadingDatesFromDictionary)
        bgReadingDates = bgReadingDatesFromDictionary.map { (bgReadingDateAsDouble) -> Date in
            return Date(timeIntervalSince1970: bgReadingDateAsDouble)
        }
        
        bgUnitString = isMgDl ?? true ? Texts_Common.mgdl : Texts_Common.mmol
        bgValueInMgDl = (bgReadingValues?.count ?? 0) > 0 ? bgReadingValues?[0] : nil
        bgReadingDate = (bgReadingDates?.count ?? 0) > 0 ? bgReadingDates?[0] : nil
        
        bgValueStringInUserChosenUnit = (bgReadingValues?.count ?? 0) > 0 ? bgReadingValues?[0].mgDlToMmolAndToString(mgDl: isMgDl ?? true) ?? "" : ""
        
    }
}
#endif

/// Local Watch alarms use only accepted direct readings and an explicitly delegated,
/// persisted copy of the user's real phone alert settings.
final class LibreWatchAlarmController: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var configuration = LibreWatchAlarmStore.configuration()
    var settings: LibreWatchAlarmSettings? { configuration.effectiveSettings }
    var offeredSettings: LibreWatchAlarmSettings? { configuration.offeredSettings }
    var hasPendingConfiguration: Bool { configuration.pendingSettings != nil }
    private(set) var state = LibreWatchAlarmStore.state()
    private var delegation: LibreWatchAlarmDelegation? { configuration.delegation }
    private var watchOwnsSensor = false
    private var permissionRefresh = LibreWatchAlarmPermissionRefresh()
    private var notificationsAuthorized: Bool { permissionRefresh.notificationsAuthorized }
    private var notificationAuthorizationStatus: UNAuthorizationStatus?
    private var readinessPermissionsKnown: Bool { permissionRefresh.readinessKnown }
    private var notificationsFullyAuthorized = false
    private var notificationAlertsEnabled = false
    private var notificationSoundsEnabled = false
    private var readinessQueryGeneration: UInt64 = 0
    private var lastTakeoverReadiness: LibreWatchAlarmReadiness?
    private var permissionEvidence = "authorization=unknown:alert=unknown:sound=unknown"
    private var previousReadinessEvidence: [String: String] = [:]
    private var glucoseQueue = WatchGlucoseDeliveryQueue()
    private var mealQuiet = WatchMealQuietStore.load()
    private var mealQuietStorageIsHealthy = WatchMealQuietStore.storageIsHealthy()
    private var mealQuietSuppressionGeneration: UInt64 = 0
    private var selectiveSilenceGeneration: UInt64 = 0
    private var mealQuietGlucose: Double?
    private var mealQuietMeasuredAt: Date?
    var onMealQuietChange: (() -> Void)?
    var mealQuietPeriod: MealQuietPeriod? {
        mealQuietStorageIsHealthy ? mealQuiet.activePeriod(at: Date()) : nil
    }
    var pendingMealQuietEndIDs: Set<String> { mealQuiet.pendingEndIDs }
    var onStatusChange: ((String) -> Void)?
    var onReadinessWarningChange: ((String?) -> Void)?
    var onReadinessChange: (() -> Void)?
    var onSnooze: (() -> Void)?
    private let category = "libreWatchLocalAlarmSnooze"
    private let snoozeAction = "libreWatchLocalSnooze"

    var notificationsAreAuthorized: Bool { notificationsAuthorized }
    var permissionIsKnown: Bool { readinessPermissionsKnown }
    private var permissionRequestRunning = false
    var allowedToTakeOver: Bool {
        LibreWatchAlarmPermissionRefresh.canTakeOver(known: readinessPermissionsKnown,
            fullyAuthorized: notificationsFullyAuthorized, alertsEnabled: notificationAlertsEnabled)
    }
    var canRequestNotificationPermission: Bool { notificationAuthorizationStatus == .notDetermined }
    var alarmsAreDelegatedToWatch: Bool {
        watchOwnsSensor && settings.map { delegation?.matches($0) == true } == true
    }

    var readinessRevision: UInt64? {
        offeredSettings?.readinessRevision(notificationsAuthorized: allowedToTakeOver)
    }

    override init() {
        super.init()
        center.delegate = self
        center.getNotificationCategories { [weak self] categories in
            guard let self else { return }
            var updated = categories
            let action = UNNotificationAction(identifier: self.snoozeAction, title: "Snooze", options: [])
            updated.insert(UNNotificationCategory(identifier: self.category, actions: [action], intentIdentifiers: [], options: []))
            self.center.setNotificationCategories(updated)
        }
        refreshSelectiveSilence(previous: nil)
        refreshPermission()
    }

    func apply(mealQuiet candidate: MealQuietSyncState, at date: Date = Date()) {
        let previous = mealQuietPeriod
        var updated = mealQuiet
        updated.apply(candidate, at: date)
        if !mealQuietStorageIsHealthy { updated.stop(at: date) }
        reconcileMealQuiet(&updated, at: date)
        persistMealQuiet(updated)
        if let current = mealQuietPeriod {
            if previous != current { mealQuietSuppressionGeneration &+= 1 }
            // Only an ordinary high belongs to this pause. An already played sound
            // cannot be recalled; pending and delivered presentation is best effort.
            let highID = identifier(for: .high)
            center.removePendingNotificationRequests(withIdentifiers: [highID])
            center.removeDeliveredNotifications(withIdentifiers: [highID])
        }
    }

    func endMealQuiet(at date: Date = Date()) {
        var updated = mealQuiet
        updated.stop(at: date)
        persistMealQuiet(updated)
    }

    func updateMealQuietReading(glucose: Double?, measuredAt: Date?, at date: Date = Date()) {
        if watchOwnsSensor {
            var updated = mealQuiet
            // Background delivery of a missed-reading notification need not execute
            // willPresent. A later fresh sample cannot erase the intervening gap.
            updated.observeReadingGap(previouslyMeasuredAt: mealQuietMeasuredAt ?? state.lastReadingAt, at: date)
            persistMealQuiet(updated)
        }
        mealQuietGlucose = glucose
        mealQuietMeasuredAt = measuredAt
        refreshMealQuiet(at: date)
    }

    func refreshMealQuiet(at date: Date = Date()) {
        var updated = mealQuiet
        reconcileMealQuiet(&updated, at: date)
        persistMealQuiet(updated)
        // Expiry changes presentation even when no persisted field changes.
        onMealQuietChange?()
    }

    private func reconcileMealQuiet(_ value: inout WatchMealQuietState, at date: Date) {
        value.prune(at: date)
        if watchOwnsSensor {
            value.refreshLocalBasis(glucose: mealQuietGlucose,
                measuredAt: mealQuietMeasuredAt, settings: settings, at: date)
        }
    }

    private func persistMealQuiet(_ value: WatchMealQuietState) {
        guard value != mealQuiet else { return }
        mealQuiet = value
        do {
            try WatchMealQuietStore.save(value)
            mealQuietStorageIsHealthy = true
        } catch {
            mealQuietStorageIsHealthy = false
            // The store's persistent fault marker also disables restoration. Retain
            // the meal identity so a later successful sync cannot revive this meal.
            mealQuiet.stop(at: Date())
        }
        onMealQuietChange?()
    }

    private func mealQuietSuppresses(_ kind: LibreWatchAlarmKind, at date: Date = Date()) -> Bool {
        refreshMealQuiet(at: date)
        return mealQuietStorageIsHealthy && mealQuiet.suppresses(kind, at: date)
    }

    func apply(settings candidate: LibreWatchAlarmSettings, session: LibreWatchDirectSession) {
        let previousSettings = settings
        let previousRevision = readinessRevision
        guard configuration.propose(candidate, session: session), let committed = configuration.settings else { return }
        if state.sessionID != committed.sessionID || state.sensorIdentity != committed.sensorIdentity {
            cancelScheduledAlarms()
            mealQuietGlucose = nil
            mealQuietMeasuredAt = nil
        }
        state.use(committed)
        state.acknowledgePhoneSnoozes(committed)
        LibreWatchAlarmStore.save(configuration)
        LibreWatchAlarmStore.save(state)
        refreshSelectiveSilence(previous: previousSettings)
        refreshMealQuiet()
        // Unconfirmed revisions do not delete the previous missed-reading deadline.
        // Only a confirmed change (or an explicit later snooze) changes its identity.
        scheduleMissedIfNeeded()
        publishStatus()
        if previousRevision != readinessRevision { onReadinessChange?() }
    }

    func validate(session: LibreWatchDirectSession?) {
        guard let session, settings?.matches(session) == true else {
            cancelScheduledAlarms()
            configuration = LibreWatchAlarmConfiguration()
            state = LibreWatchAlarmState()
            LibreWatchAlarmStore.clearSession()
            mealQuietGlucose = nil
            mealQuietMeasuredAt = nil
            if watchOwnsSensor { endMealQuiet() }
            publishStatus()
            return
        }
    }

    func apply(delegation: LibreWatchAlarmDelegation?, session: LibreWatchDirectSession) {
        let previousSettings = settings
        guard configuration.confirm(delegation, session: session) else { return }
        if let committed = configuration.settings {
            state.use(committed)
            state.acknowledgePhoneSnoozes(committed)
        }
        LibreWatchAlarmStore.save(configuration)
        LibreWatchAlarmStore.save(state)
        if delegation == nil { cancelScheduledAlarms() }
        refreshSelectiveSilence(previous: previousSettings)
        scheduleMissedIfNeeded()
        publishStatus()
    }

    /// The phone's prepared offer explicitly permits this exact cached alarm revision
    /// during an offline takeover. Observe Watch permission again before granting local
    /// authority; missing permission remains visible through the existing readiness warning.
    func prepareOfflineDelegation(settings candidate: LibreWatchAlarmSettings,
                                  session: LibreWatchDirectSession,
                                  completion: @escaping (Bool) -> Void) {
        guard candidate.matches(session) else { completion(false); return }
        let generation = permissionRefresh.begin(takeover: true)
        center.getNotificationSettings { [weak self] permissions in
            DispatchQueue.main.async {
                guard let self else { completion(false); return }
                self.applyPermissionResponse(permissions, generation: generation)
                guard self.offeredSettings?.matches(session) == true,
                      self.offeredSettings?.revision == candidate.revision else { completion(false); return }
                guard self.readinessPermissionsKnown, self.readinessRevision == candidate.revision else {
                    completion(false)
                    return
                }
                self.apply(settings: candidate, session: session)
                let authority: LibreWatchAlarmDelegation? =
                    self.readinessPermissionsKnown && self.readinessRevision == candidate.revision
                        ? .confirmed(for: candidate) : nil
                self.apply(delegation: authority, session: session)
                completion(self.readinessPermissionsKnown && self.delegation?.matches(candidate) == true)
            }
        }
    }

    // Independent of glucose alarms. Their normal cancellation on release must
    // never remove the last warning about a missing handoff confirmation.
    func armPhoneReturnWarning(_ check: LibrePhoneReturnCheck, completion: @escaping (Bool) -> Void) {
        center.getNotificationSettings { [weak self] settings in
            guard let self, settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Tjek sensoren på iPhone"
            content.body = "Skiftet er ikke fuldt bekræftet. Åbn xDrip på iPhone og tjek målinger og alarmer."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: LibrePhoneReturnCheck.warningDelay, repeats: false)
            self.center.add(UNNotificationRequest(identifier: check.warningID, content: content, trigger: trigger)) { error in
                DispatchQueue.main.async { completion(error == nil) }
            }
        }
    }

    func cancelPhoneReturnWarning(_ check: LibrePhoneReturnCheck) {
        center.removePendingNotificationRequests(withIdentifiers: [check.warningID])
        center.removeDeliveredNotifications(withIdentifiers: [check.warningID])
    }

    /// Hand off only after successful phone scheduling. Never touch Libre alarms.
    var onLowReminderIssue: ((String?) -> Void)?
    private var lowReminderTask: Task<Void, Never>?
    private var desiredLowChecks: [WatchLowCheck]?

    func updatePendingLowChecks(_ checks: [WatchLowCheck]) {
        desiredLowChecks = checks
        let previous = lowReminderTask
        previous?.cancel()
        lowReminderTask = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self, !Task.isCancelled else { return }
            for attempt in 0...1 {
                let pending = await self.center.pendingNotificationRequests()
                guard !Task.isCancelled else { return }
                let deadlines = Dictionary(pending.map {
                    ($0.identifier, $0.content.userInfo["due"] as? Double ?? -.infinity)
                }, uniquingKeysWith: max)
                let ok = await WatchLowCheck.reconcile(checks, pending: deadlines, now: Date.init) { check, remaining in
                    let content = UNMutableNotificationContent()
                    content.title = "Mål blodsukkeret nu"
                    content.sound = .default
                    content.userInfo = ["due": check.token]
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)
                    try await self.center.add(UNNotificationRequest(identifier: check.notificationID,
                                                                    content: content, trigger: trigger))
                } remove: { obsolete in
                    self.center.removePendingNotificationRequests(withIdentifiers: obsolete)
                }
                guard !Task.isCancelled else { return }
                self.onLowReminderIssue?(ok ? nil : "Kontrol kunne ikke planlægges på uret. Hold øje med tiden.")
                guard !ok, attempt == 0 else { return }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }

    func ownershipDidChange(_ ownership: LibreWatchOwnership) {
        let becameWatchOwner = !watchOwnsSensor && ownership == .watch
        watchOwnsSensor = ownership == .watch
        if !watchOwnsSensor {
            state.endWatchOwnership()
            cancelScheduledAlarms()
        } else {
            state.beginWatchOwnership(at: Date())
            LibreWatchAlarmStore.save(state)
            scheduleMissedIfNeeded()
        }
        if becameWatchOwner { refreshTakeoverPermissions() }
        publishStatus()
    }

    func requestPermission() {
        guard canRequestNotificationPermission, !permissionRequestRunning else { return }
        permissionRequestRunning = true
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.permissionRequestRunning = false
                self?.refreshPermission()
            }
        }
    }

    func refreshPermission(askIfNeeded: Bool = false, completion: (() -> Void)? = nil) {
        let permissionGeneration = permissionRefresh.begin()
        center.getNotificationSettings { [weak self] permissions in
            DispatchQueue.main.async {
                guard let self else { return }
                self.applyPermissionResponse(permissions, generation: permissionGeneration)
                if askIfNeeded && self.canRequestNotificationPermission { self.requestPermission() }
                completion?()
            }
        }
    }

    private func applyPermissionResponse(_ permissions: UNNotificationSettings, generation: UInt64) {
        let previous = readinessRevision
        let wasKnown = readinessPermissionsKnown
        let authorized = permissions.authorizationStatus == .authorized || permissions.authorizationStatus == .provisional
        let effect = permissionRefresh.accept(generation: generation, authorized: authorized)
        guard effect != .ignored else { return }
        updateReadinessPermissionEvidence(permissions)
        switch effect {
        case .ignored: break
        case .cancelScheduled: cancelScheduledAlarms()
        case .reconcileScheduled: reconcileScheduledMissedAlarm()
        }
        publishStatus()
        if !wasKnown || previous != readinessRevision { onReadinessChange?() }
    }

    private func updateReadinessPermissionEvidence(_ permissions: UNNotificationSettings) {
        notificationAuthorizationStatus = permissions.authorizationStatus
        permissionEvidence = "authorization=\(permissions.authorizationStatus.rawValue):alert=\(permissions.alertSetting.rawValue):sound=\(permissions.soundSetting.rawValue)"
        notificationsFullyAuthorized = permissions.authorizationStatus == .authorized
        notificationAlertsEnabled = permissions.alertSetting == .enabled
        notificationSoundsEnabled = permissions.soundSetting == .enabled
    }

    /// Takeover gets a fresh observation of permissions for both alarms and readiness.
    private func refreshTakeoverPermissions() {
        let generation = permissionRefresh.begin(takeover: true)
        let ownershipStartedAt = state.ownershipStartedAt
        let sessionID = state.sessionID
        center.getNotificationSettings { [weak self] permissions in
            DispatchQueue.main.async {
                guard let self, self.watchOwnsSensor,
                      self.state.ownershipStartedAt == ownershipStartedAt,
                      self.state.sessionID == sessionID else { return }
                self.applyPermissionResponse(permissions, generation: generation)
            }
        }
    }

    func acceptedDirectReading(_ reading: LibreWatchDirectReadingPayload, glucose: Double, at now: Date = Date()) {
        guard let settings, settings.sessionID == reading.sessionID, notificationsAuthorized else { return }
        let prior = state.lastReadingID
        let rule = state.accept(id: reading.id, measuredAt: reading.receivedAt, glucose: glucose,
            settings: settings, delegation: delegation, watchOwnsSensor: watchOwnsSensor, now: now)
        guard state.lastReadingID == reading.id, prior != reading.id else { return }
        updateMealQuietReading(glucose: glucose, measuredAt: reading.receivedAt, at: now)
        LibreWatchAlarmStore.save(state)
        defer { scheduleMissedIfNeeded(at: now) }
        guard let rule, !mealQuietSuppresses(rule.kind, at: now) else {
            _ = glucoseQueue.enqueue(nil)
            return
        }
        let candidate = WatchGlucoseDeliveryQueue.Candidate(id: reading.id, glucose: glucose,
            measuredAt: reading.receivedAt, settings: settings, rule: rule,
            quietGeneration: mealQuietSuppressionGeneration, silenceGeneration: selectiveSilenceGeneration)
        if let next = glucoseQueue.enqueue(candidate) { submit(next) }
    }

    private func isCurrent(_ reading: WatchGlucoseDeliveryQueue.Candidate, now: Date) -> Bool {
        guard let settings, (reading.rule.kind != .high || reading.quietGeneration == mealQuietSuppressionGeneration),
              (!LibreWatchAlarmSettings.selectivelySilencedKinds.contains(reading.rule.kind) ||
               reading.silenceGeneration == selectiveSilenceGeneration),
              !mealQuietSuppresses(reading.rule.kind, at: now),
              state.glucoseNotificationIsCurrent(readingID: reading.id, rule: reading.rule,
                 submittedSettings: reading.settings, currentSettings: settings, delegation: delegation,
                 watchOwnsSensor: watchOwnsSensor, notificationsAuthorized: notificationsAuthorized, now: now)
        else { return false }
        return state.candidate(glucose: reading.glucose, settings: settings, now: now) == reading.rule
    }

    private func submit(_ reading: WatchGlucoseDeliveryQueue.Candidate) {
        let rule = reading.rule
        let settings = reading.settings
        let now = Date()
        let content = content(for: rule)
        if rule.kind == .high { content.userInfo["mealQuietGeneration"] = String(reading.quietGeneration) }
        if LibreWatchAlarmSettings.selectivelySilencedKinds.contains(rule.kind) {
            content.userInfo["selectiveSilenceGeneration"] = String(reading.silenceGeneration)
        }
        content.body = "\(reading.glucose.mgDlToMmolAndToString(mgDl: settings.isMgDl)) \(settings.isMgDl ? "mg/dL" : "mmol/L") · Direkte fra Libre · \(reading.measuredAt.formatted(date: .omitted, time: .shortened))"
        let request = UNNotificationRequest(identifier: identifier(for: rule.kind), content: content, trigger: nil)
        WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, payloadID: reading.id,
            sessionID: settings.sessionID, outcome: "glucoseNotificationRequested", stream: .diagnostic)
        center.add(request) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.glucoseQueue.submitting == reading.id else { return }
                let waiting = self.glucoseQueue.finished(reading.id)
                defer {
                    if let waiting, self.isCurrent(waiting, now: Date()),
                       let next = self.glucoseQueue.enqueue(waiting) { self.submit(next) }
                }
                if error == nil {
                    WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, payloadID: reading.id,
                        sessionID: settings.sessionID, outcome: "glucoseNotificationAccepted", stream: .diagnostic)
                }
                guard self.isCurrent(reading, now: Date()) else {
                    self.center.removeDeliveredNotifications(withIdentifiers: [request.identifier])
                    self.center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                    return
                }
                if let error {
                    WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, payloadID: reading.id,
                        sessionID: settings.sessionID, outcome: "glucoseNotificationAddFailed:\(WatchDeliveryEvidenceStore.errorClass(error))", stream: .diagnostic)
                    self.onStatusChange?("Watch-alarm kunne ikke oprettes: \((error as NSError).domain) \((error as NSError).code)")
                    return
                }
                self.state.recordAutomaticThrottle(rule.kind, readingID: reading.id,
                    until: now.addingTimeInterval(Double(ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes) * 60))
                LibreWatchAlarmStore.save(self.state)
                self.refreshTakeoverReadiness()
                #if canImport(WatchKit)
                if rule.vibrate && !rule.soundEnabled &&
                    (rule.kind == .veryLow || rule.kind == .missed || !DiscreetAlertPeriod.active()) {
                    WKInterfaceDevice.current().play(.notification)
                }
                #endif
                self.onSnooze?()
            }
        }
    }

    private func reconcileScheduledMissedAlarm() {
        let requestedID = state.scheduledMissedID
        let requestedSessionID = state.sessionID
        center.getPendingNotificationRequests { [weak self] pending in
            guard let self else { return }
            self.center.getDeliveredNotifications { [weak self] delivered in
                DispatchQueue.main.async {
                    guard let self, self.notificationsAuthorized,
                          self.state.scheduledMissedID == requestedID,
                          self.state.sessionID == requestedSessionID
                    else { return }
                    let knownIDs = Set(pending.map(\.identifier) + delivered.map { $0.request.identifier })
                    if let identifier = self.state.scheduledMissedID, !knownIDs.contains(identifier),
                       self.state.shouldRestoreMissingMissedNotification(at: Date()) {
                        self.state.scheduledMissedID = nil
                        self.state.scheduledMissedInterval = nil
                        LibreWatchAlarmStore.save(self.state)
                    }
                    self.scheduleMissedIfNeeded()
                }
            }
        }
    }

    private func scheduleMissedIfNeeded(at now: Date = Date()) {
        guard notificationsAuthorized, let settings,
              let missed = state.nextMissedAlarm(settings: settings, delegation: delegation,
                watchOwnsSensor: watchOwnsSensor, now: now),
              let baseline = state.missedReadingBaseline
        else { return }
        guard let identifier = state.missedNotificationIdentifier(settings: settings) else { return }
        guard state.scheduledMissedID != identifier else { return }
        if let previous = state.scheduledMissedID { center.removePendingNotificationRequests(withIdentifiers: [previous]) }
        let content = content(for: missed.rule)
        content.userInfo["libreWatchAlarmBaseline"] = baseline.timeIntervalSince1970
        if let readingAt = state.lastReadingAt, readingAt >= baseline {
            content.body = "Ingen ny direkte Libre-måling siden \(readingAt.formatted(date: .omitted, time: .shortened))."
        } else {
            content.body = "Ingen direkte Libre-måling efter overtagelsen kl. \(baseline.formatted(date: .omitted, time: .shortened))."
        }
        let interval = max(1, missed.date.timeIntervalSince(now))
        let request = UNNotificationRequest(identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        state.scheduledMissedID = identifier
        state.scheduledMissedAt = missed.date
        state.scheduledMissedInterval = interval
        state.scheduledMissedConfirmed = false
        LibreWatchAlarmStore.save(state)
        center.add(request) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if !self.watchOwnsSensor || self.state.scheduledMissedID != identifier {
                    self.center.removePendingNotificationRequests(withIdentifiers: [identifier])
                } else if let error {
                    WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: self.settings?.sessionID,
                        outcome: "missedNotificationAddFailed:\(WatchDeliveryEvidenceStore.errorClass(error))", stream: .diagnostic)
                    self.state.scheduledMissedID = nil
                    self.state.scheduledMissedInterval = nil
                    LibreWatchAlarmStore.save(self.state)
                    self.publishStatus()
                    self.onStatusChange?("Watch-alarm kunne ikke planlægges: \((error as NSError).domain) \((error as NSError).code)")
                } else {
                    self.state.scheduledMissedConfirmed = true
                    LibreWatchAlarmStore.save(self.state)
                    self.publishStatus()
                }
            }
        }
    }

    private func content(for rule: LibreWatchAlarmRule) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = rule.title
        content.threadIdentifier = "libreWatchLocalAlarms"
        content.userInfo = ["libreWatchAlarmKind": rule.kind.rawValue, "libreWatchAlarmSession": settings?.sessionID.uuidString ?? ""]
        content.userInfo["libreWatchAlarmReading"] = state.lastReadingID?.uuidString
        if rule.allowsSnooze { content.categoryIdentifier = category }
        // watchOS controls mute/haptics; no critical-alert entitlement or override is claimed.
        if rule.soundEnabled { content.sound = .default }
        return content
    }

    private func identifier(for kind: LibreWatchAlarmKind) -> String { "libreWatchAlarm.\(kind.rawValue)" }

    /// Cancel only high requests. Low and missing-reading deadlines retain their identity.
    /// The generation also rejects replies that arrive after an early end of this pause.
    private func refreshSelectiveSilence(previous: LibreWatchAlarmSettings?, at date: Date = Date()) {
        guard let settings, settings.selectivelySuppresses(.high, at: date) else { return }
        if settings.selectiveSilenceUntil != previous?.selectiveSilenceUntil {
            selectiveSilenceGeneration &+= 1
        }
        let identifiers = LibreWatchAlarmSettings.selectivelySilencedKinds.map(identifier(for:))
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func cancelScheduledAlarms() {
        glucoseQueue.cancel()
        var identifiers = LibreWatchAlarmKind.allCases.map(identifier(for:))
        if let missed = state.scheduledMissedID { identifiers.append(missed) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        state.scheduledMissedID = nil
        state.scheduledMissedAt = nil
        state.scheduledMissedInterval = nil
        state.scheduledMissedConfirmed = nil
        LibreWatchAlarmStore.save(state)
    }

    private func publishStatus() {
        recordReadinessEvidence()
        refreshTakeoverReadiness()
        if readinessPermissionsKnown, !allowedToTakeOver, !canRequestNotificationPermission {
            onStatusChange?("Advarsler er begrænset. Åbn Watch på iPhone → Notifikationer → xDrip, og slå advarsler til.")
            return
        }
        guard let settings else { onStatusChange?("Watch-alarmer: venter på iPhone-indstillinger"); return }
        if !settings.rules.contains(where: \.enabled) {
            onStatusChange?("Watch-alarmer er slået fra i dine indstillinger")
        } else if let until = settings.snoozeAllUntil, until > Date() {
            onStatusChange?("Snooze All indtil \(until.formatted(date: .omitted, time: .shortened))")
        } else if !notificationsAuthorized {
            onStatusChange?("Watch-notifikationer er ikke tilladt. iPhone skal bekræfte alarmansvaret.")
        } else if watchOwnsSensor, delegation?.matches(settings) == true {
            onStatusChange?(configuration.pendingSettings == nil
                ? "Lokale Watch-alarmer er aktive; watchOS styrer lyd og baggrundslevering"
                : "Watch-alarmer bruger bekræftede indstillinger; afventer opdatering fra iPhone")
        } else {
            onStatusChange?("Alarmansvaret er hos iPhone")
        }
    }

    private func takeoverReadiness(
        pendingQueryCompleted: Bool = false, pendingRequest: LibreWatchAlarmPendingRequest? = nil
    ) -> LibreWatchAlarmReadiness {
        LibreWatchAlarmReadiness.evaluate(state: state, configuration: configuration,
            watchOwnsSensor: watchOwnsSensor, permissionsKnown: readinessPermissionsKnown,
            notificationsFullyAuthorized: notificationsFullyAuthorized,
            alertsEnabled: notificationAlertsEnabled, soundsEnabled: notificationSoundsEnabled,
            pendingQueryCompleted: pendingQueryCompleted, pendingRequest: pendingRequest, at: Date())
    }

    /// Read the actual pending queue; successful submission and delivered notifications are
    /// deliberately insufficient. No timer, notification, handoff or permission prompt is added.
    private func refreshTakeoverReadiness() {
        readinessQueryGeneration &+= 1
        let generation = readinessQueryGeneration
        let preliminary = takeoverReadiness()
        guard preliminary.status == .checkingSchedule, state.scheduledMissedConfirmed == true else {
            publishTakeoverReadiness(preliminary)
            return
        }
        // A fresh reading replaces the deadline every minute. Keep the last verified status
        // while this short query runs instead of flashing a checking warning on every reading.
        if lastTakeoverReadiness?.status != .readyScheduled { publishTakeoverReadiness(preliminary) }
        let query = LibreWatchAlarmReadinessQuery(generation: generation, state: state, configuration: configuration)
        center.getPendingNotificationRequests { [weak self] pending in
            DispatchQueue.main.async {
                guard let self, query.isCurrent(generation: self.readinessQueryGeneration,
                    state: self.state, configuration: self.configuration, watchOwnsSensor: self.watchOwnsSensor)
                else { return }
                let request = pending.first { $0.identifier == query.state.scheduledMissedID }
                let evidence = request.map { request in
                    let info = request.content.userInfo
                    let trigger = request.trigger as? UNTimeIntervalNotificationTrigger
                    return LibreWatchAlarmPendingRequest(identifier: request.identifier,
                        kind: (info["libreWatchAlarmKind"] as? Int).flatMap(LibreWatchAlarmKind.init(rawValue:)),
                        sessionID: info["libreWatchAlarmSession"] as? String,
                        baseline: (info["libreWatchAlarmBaseline"] as? Double).map(Date.init(timeIntervalSince1970:)),
                        triggerInterval: trigger?.timeInterval, repeats: trigger?.repeats ?? true)
                }
                self.publishTakeoverReadiness(self.takeoverReadiness(pendingQueryCompleted: true, pendingRequest: evidence))
            }
        }
    }

    private func publishTakeoverReadiness(_ readiness: LibreWatchAlarmReadiness) {
        if lastTakeoverReadiness != readiness {
            lastTakeoverReadiness = readiness
            onReadinessWarningChange?(readiness.warning)
            WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: settings?.sessionID,
                outcome: "takeoverReadiness:\(readiness.status.rawValue):missedMinutes=\(readiness.missedMinutes.map { String($0) } ?? "none")",
                stream: .diagnostic)
        }
        guard state.claimTakeoverReadinessFeedback(readiness) else { return }
        LibreWatchAlarmStore.save(state)
        #if canImport(WatchKit)
        WKInterfaceDevice.current().play(.click)
        WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: settings?.sessionID,
            outcome: "takeoverFeedback:clickRequested", stream: .diagnostic)
        #endif
    }

    /// Permissions and delegated responsibility are evidence, not proof that sound was heard.
    /// Record only semantic changes; presentation ticks do not create journal writes.
    private func recordReadinessEvidence() {
        var evidence = ["permissions": permissionEvidence,
            "authority": "ownerWatch=\(watchOwnsSensor):delegated=\(alarmsAreDelegatedToWatch):readiness=\(readinessRevision.map { String($0) } ?? "none")",
            "snoozeAll": "until=\(settings?.snoozeAllUntil.map { String($0.timeIntervalSince1970) } ?? "none")"]
        if let settings {
            let missed = settings.rule(for: .missed, at: Date())
            evidence["missedSettings"] = "active=\(settings.revision):offered=\(offeredSettings?.revision ?? 0):enabled=\(missed?.enabled == true):minutes=\(missed.map { String($0.value) } ?? "none")"
            evidence["snoozes"] = LibreWatchAlarmKind.allCases.map {
                "\($0.rawValue)=\(state.snoozedUntil($0, settings: settings).timeIntervalSince1970)"
            }.joined(separator: ":")
        }
        for key in evidence.keys.sorted() where previousReadinessEvidence[key] != evidence[key] {
            WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: settings?.sessionID,
                outcome: "\(key):\(evidence[key] ?? "unknown")", stream: .diagnostic)
        }
        previousReadinessEvidence = evidence
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let info = notification.request.content.userInfo
        if notification.request.identifier.hasPrefix(WatchLowCheck.legacyID + ".") {
            DispatchQueue.main.async { [weak self] in
                let current = self?.desiredLowChecks?.contains {
                    $0.notificationID == notification.request.identifier && $0.token == info["due"] as? Double
                }
                completionHandler(current == false ? [] : [.banner, .sound])
            }
            return
        }
        guard let notificationSessionID = info["libreWatchAlarmSession"] as? String else {
            completionHandler([.banner, .sound])
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let rawKind = info["libreWatchAlarmKind"] as? Int,
                  let kind = LibreWatchAlarmKind(rawValue: rawKind),
                  (kind != .high || (info["mealQuietGeneration"] as? String ?? "0") == String(self.mealQuietSuppressionGeneration)),
                  !self.mealQuietSuppresses(kind),
                  (!LibreWatchAlarmSettings.selectivelySilencedKinds.contains(kind) ||
                   (info["selectiveSilenceGeneration"] as? String ?? "0") == String(self.selectiveSilenceGeneration)),
                  self.state.notificationMayBePresented(kind: kind, notificationSessionID: notificationSessionID,
                    notificationReadingID: (info["libreWatchAlarmReading"] as? String).flatMap(UUID.init(uuidString:)),
                    settings: self.settings, delegation: self.delegation,
                    watchOwnsSensor: self.watchOwnsSensor, notificationsAuthorized: self.notificationsAuthorized,
                    at: Date(), notificationMissedBaseline: (info["libreWatchAlarmBaseline"] as? Double)
                        .map { Date(timeIntervalSince1970: $0) })
            else { completionHandler([]); return }
            if kind == .missed { self.endMealQuiet() }
            completionHandler([.banner, .sound])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            defer { completionHandler() }
            let now = Date()
            guard let self, let settings = self.settings,
                  response.notification.request.content.userInfo["libreWatchAlarmSession"] as? String == settings.sessionID.uuidString,
                  let rawKind = response.notification.request.content.userInfo["libreWatchAlarmKind"] as? Int,
                  let kind = LibreWatchAlarmKind(rawValue: rawKind)
            else { return }
            WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: settings.sessionID,
                outcome: "alarmUserAcknowledged", stream: .diagnostic)
            guard response.actionIdentifier == self.snoozeAction,
                  let rule = settings.rule(for: kind, at: now), rule.allowsSnooze
            else { return }
            self.state.snoozeFromUser(kind, until: now.addingTimeInterval(Double(rule.snoozeMinutes) * 60), at: now)
            LibreWatchAlarmStore.save(self.state)
            self.center.removeDeliveredNotifications(withIdentifiers: [response.notification.request.identifier])
            self.scheduleMissedIfNeeded()
            self.publishStatus()
            self.onSnooze?()
        }
    }
}
