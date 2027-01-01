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
    private var missedTask: Task<Void, Never>?
    private var replacingMissedID: String?
    private var missedFailure: String? {
        didSet {
            if oldValue != missedFailure {
                onReadinessWarningChange?(missedFailure ?? lastTakeoverReadiness?.warning)
            }
        }
    }
    private var permissionEvidence = "authorization=unknown:alert=unknown:sound=unknown"
    private var previousReadinessEvidence: [String: String] = [:]
    private var glucoseQueue = WatchGlucoseDeliveryQueue()
    private var mealQuiet = WatchMealQuietStore.load()
    private var mealQuietStorageIsHealthy = WatchMealQuietStore.storageIsHealthy()
    private var mealQuietSuppressionGeneration: UInt64 { state.mealQuietGeneration ?? 0 }
    private var selectiveSilenceGeneration: UInt64 { state.selectiveSilenceGeneration ?? 0 }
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
            var updated = Set(categories.filter { $0.identifier != self.category })
            let action = UNNotificationAction(identifier: self.snoozeAction, title: "Sæt på pause", options: [])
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
            if previous != current {
                state.beganMealQuiet()
                LibreWatchAlarmStore.save(state)
            }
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
        case .reconcileScheduled:
            if let candidate = glucoseQueue.takeAfterPermission(), isCurrent(candidate, now: Date()),
               let next = glucoseQueue.enqueue(candidate) { submit(next) }
            reconcileScheduledMissedAlarm()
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
        // Even while a cold-start permission query is in flight, a newer sample must
        // retire an obsolete episode before a notification action can be handled.
        guard let settings, settings.sessionID == reading.sessionID else { return }
        let prior = state.lastReadingID
        let rule = state.accept(id: reading.id, measuredAt: reading.receivedAt, glucose: glucose,
            settings: settings, delegation: delegation, watchOwnsSensor: watchOwnsSensor, now: now)
        guard state.lastReadingID == reading.id, prior != reading.id else { return }
        updateMealQuietReading(glucose: glucose, measuredAt: reading.receivedAt, at: now)
        LibreWatchAlarmStore.save(state)
        defer { scheduleMissedIfNeeded(at: now) }
        guard let rule, !mealQuietSuppresses(rule.kind, at: now) else {
            glucoseQueue.holdForPermission(nil)
            _ = glucoseQueue.enqueue(nil)
            return
        }
        let candidate = WatchGlucoseDeliveryQueue.Candidate(id: reading.id, glucose: glucose,
            measuredAt: reading.receivedAt, settings: settings, rule: rule,
            quietGeneration: mealQuietSuppressionGeneration, silenceGeneration: selectiveSilenceGeneration)
        guard notificationsAuthorized else {
            glucoseQueue.holdForPermission(permissionIsKnown ? nil : candidate)
            return
        }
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
        content.userInfo["libreWatchAlarmEpisode"] = state.episode?.id.uuidString
        content.userInfo["libreWatchVibrate"] = rule.vibrate
        if rule.kind == .high { content.userInfo["mealQuietGeneration"] = String(reading.quietGeneration) }
        if LibreWatchAlarmSettings.selectivelySilencedKinds.contains(rule.kind) {
            content.userInfo["selectiveSilenceGeneration"] = String(reading.silenceGeneration)
        }
        content.body = "\(reading.glucose.mgDlToMmolAndToString(mgDl: settings.isMgDl)) \(settings.isMgDl ? "mg/dL" : "mmol/L") · Direkte fra Libre · \(reading.measuredAt.formatted(date: .omitted, time: .shortened))"
        if rule.allowsSnooze {
            switch rule.kind {
            case .high, .veryHigh: content.body += "\n" + AlarmPauseScope.group
            case .veryLow: content.body += "\n" + AlarmPauseScope.urgentLow
            case .low, .missed: break
            }
        }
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
                self.onSnooze?()
            }
        }
    }

    private static func pendingEvidence(_ request: UNNotificationRequest) -> LibreWatchAlarmPendingRequest {
        let info = request.content.userInfo
        let trigger = request.trigger as? UNTimeIntervalNotificationTrigger
        return LibreWatchAlarmPendingRequest(identifier: request.identifier,
            kind: (info["libreWatchAlarmKind"] as? Int).flatMap(LibreWatchAlarmKind.init(rawValue:)),
            sessionID: info["libreWatchAlarmSession"] as? String,
            baseline: (info["libreWatchAlarmBaseline"] as? Double).map(Date.init(timeIntervalSince1970:)),
            triggerInterval: trigger?.timeInterval, repeats: trigger?.repeats ?? true)
    }

    private func currentDeadline(at now: Date) -> LibreWatchMissedDeadline? {
        LibreWatchMissedDeadline(state: state, configuration: configuration,
            watchOwnsSensor: watchOwnsSensor, authorized: notificationsAuthorized, now: now)
    }

    private func removeMissed(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func cancelMissedAlarm() {
        missedTask?.cancel()
        missedTask = nil
        removeMissed([replacingMissedID, state.scheduledMissedID].compactMap { $0 })
        replacingMissedID = nil
        missedFailure = nil
        state.clearMissedNotification()
    }

    private func removeObsoleteMissed(_ pending: [UNNotificationRequest]) {
        // Also recover an interrupted swap after app restart. Never touch handoff,
        // low-check or test notifications, or an add that overtook this query.
        let keep = [state.scheduledMissedID, replacingMissedID, currentDeadline(at: Date())?.identifier]
        removeMissed(pending.map(\.identifier).filter {
            $0.hasPrefix("libreWatchAlarm.missed.") && !keep.contains($0)
        })
    }

    private func reconcileScheduledMissedAlarm() {
        let requestedID = state.scheduledMissedID
        let requestedSessionID = state.sessionID
        center.getPendingNotificationRequests { [weak self] pending in
            DispatchQueue.main.async {
                guard let self, self.notificationsAuthorized,
                      self.state.scheduledMissedID == requestedID,
                      self.state.sessionID == requestedSessionID else { return }
                self.removeObsoleteMissed(pending)
                let now = Date()
                var repair = false
                if let deadline = self.currentDeadline(at: now), requestedID == deadline.identifier,
                   self.state.shouldRestoreMissingMissedNotification(at: now) {
                    let evidence = pending.first { $0.identifier == requestedID }.map(Self.pendingEvidence)
                    repair = !deadline.matches(evidence, submittedInterval: self.state.scheduledMissedInterval ?? 0)
                        || self.state.scheduledMissedConfirmed != true
                        || abs((self.state.scheduledMissedAt ?? .distantPast).timeIntervalSince(deadline.date)) > 1
                }
                self.scheduleMissedIfNeeded(at: now, repair: repair)
            }
        }
    }

    private func scheduleMissedIfNeeded(at now: Date = Date(), repair: Bool = false) {
        guard watchOwnsSensor, let settings, delegation?.matches(settings) == true else { return }
        // Only the committed rules are used here. An unconfirmed proposal must
        // never cancel a working watchdog, nor may a disabled time slot alone.
        guard settings.rules.contains(where: { $0.kind == .missed && $0.enabled }) else {
            cancelMissedAlarm()
            LibreWatchAlarmStore.save(state)
            return
        }
        guard notificationsAuthorized else { return }
        guard let requested = currentDeadline(at: now) else {
            missedFailure = "Ingen gyldig frist for manglende måling. Tjek alarmen på uret."
            return
        }
        let identifier = requested.identifier
        guard replacingMissedID != identifier else { return }
        if let replacingMissedID {
            missedTask?.cancel()
            if replacingMissedID != state.scheduledMissedID { removeMissed([replacingMissedID]) }
            self.replacingMissedID = nil
        }
        guard repair || state.scheduledMissedID != identifier || state.scheduledMissedConfirmed != true else { return }
        replacingMissedID = identifier
        missedTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.replacingMissedID = nil
                    self.missedTask = nil
                } else if self.replacingMissedID != identifier && self.state.scheduledMissedID != identifier {
                    // add() may return after cancellation. Do not remove a newer
                    // retry or a restored request with the very same identity.
                    self.removeMissed([identifier])
                }
            }
            for delay in [UInt64(0)] + LibreWatchMissedDeadline.retryDelays {
                if delay > 0 {
                    do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) } catch { return }
                }
                guard !Task.isCancelled, let deadline = self.currentDeadline(at: Date()),
                      deadline.identifier == identifier else { return }
                let content = self.content(for: deadline.rule)
                content.userInfo["libreWatchAlarmBaseline"] = deadline.baseline.timeIntervalSince1970
                let time = deadline.baseline.formatted(date: .omitted, time: .shortened)
                content.body = (self.state.lastReadingAt ?? .distantPast) >= deadline.baseline
                    ? "Ingen ny direkte Libre-måling siden \(time)."
                    : "Ingen direkte Libre-måling efter overtagelsen kl. \(time)."
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: deadline.interval, repeats: false)
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
                do {
                    try await self.center.add(request)
                } catch {
                    WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: deadline.sessionID,
                        outcome: "missedNotificationAddFailed:\(WatchDeliveryEvidenceStore.errorClass(error))",
                        stream: .diagnostic)
                }
                guard !Task.isCancelled else { return }
                let pending = await self.center.pendingNotificationRequests()
                var observed = pending.first { $0.identifier == identifier }
                let alreadyDue = observed == nil && deadline.date <= Date()
                if alreadyDue {
                    let delivered = await self.center.deliveredNotifications()
                    observed = delivered.first { $0.request.identifier == identifier }?.request
                }
                guard !Task.isCancelled else { return }
                let previous = self.state.scheduledMissedID
                if deadline.confirm(observed.map(Self.pendingEvidence), delivered: alreadyDue, state: &self.state,
                    configuration: self.configuration, watchOwnsSensor: self.watchOwnsSensor,
                    authorized: self.notificationsAuthorized, now: Date()) {
                    LibreWatchAlarmStore.save(self.state)
                    if let previous, previous != identifier { self.removeMissed([previous]) }
                    self.removeObsoleteMissed(pending.filter { $0.identifier != previous })
                    self.missedFailure = nil
                    self.publishStatus()
                    return
                }
                self.missedFailure = delay == LibreWatchMissedDeadline.retryDelays.last
                    ? "Frist for manglende måling er ikke bekræftet. Åbn xDrip igen for at prøve på ny."
                    : "Frist for manglende måling er ikke bekræftet. Prøver igen."
                self.publishStatus()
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
            state.beganSelectiveSilence()
            LibreWatchAlarmStore.save(state)
        }
        let identifiers = LibreWatchAlarmSettings.selectivelySilencedKinds.map(identifier(for:))
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func cancelScheduledAlarms() {
        glucoseQueue.cancel()
        state.invalidateEpisode()
        let identifiers = LibreWatchAlarmKind.allCases.map(identifier(for:))
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        cancelMissedAlarm()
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
            onStatusChange?(watchOwnsSensor ? "Uret afventer bekræftet alarmansvar." : "Telefonens varsler følger Apples indstillinger.")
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
                let evidence = request.map(Self.pendingEvidence)
                self.publishTakeoverReadiness(self.takeoverReadiness(pendingQueryCompleted: true, pendingRequest: evidence))
            }
        }
    }

    private func publishTakeoverReadiness(_ readiness: LibreWatchAlarmReadiness) {
        if lastTakeoverReadiness != readiness {
            lastTakeoverReadiness = readiness
            onReadinessWarningChange?(missedFailure ?? readiness.warning)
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

    @MainActor
    private static func presentationOptions(_ request: UNNotificationRequest,
                                            rule: LibreWatchAlarmRule? = nil) -> UNNotificationPresentationOptions {
        let active = WKApplication.shared().applicationState == .active
        let tap = request.identifier == LibreWatchAlarmTest.identifier
            ? active
            : request.content.userInfo["libreWatchVibrate"] as? Bool == true
                && rule?.requestsForegroundTap(active: active) == true
        if tap, request.content.sound == nil {
            WKInterfaceDevice.current().play(.notification)
            return [.banner]
        }
        return [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let info = notification.request.content.userInfo
        if notification.request.identifier == LibreWatchAlarmTest.identifier {
            DispatchQueue.main.async {
                completionHandler(Self.presentationOptions(notification.request))
            }
            return
        }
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
                  let kind = LibreWatchAlarmKind(rawValue: rawKind) else { completionHandler([]); return }
            let baseline = (info["libreWatchAlarmBaseline"] as? Double).map(Date.init(timeIntervalSince1970:))
            let now = Date()
            if kind == .missed, let deadline = self.currentDeadline(at: now),
               deadline.needsReplacement(whenPresenting: notification.request.identifier, baseline: baseline,
                                         state: self.state, at: now) {
                self.scheduleMissedIfNeeded(at: now)
                completionHandler([])
                return
            }
            guard (kind != .high || (info["mealQuietGeneration"] as? String ?? "0") == String(self.mealQuietSuppressionGeneration)),
                  !self.mealQuietSuppresses(kind),
                  (!LibreWatchAlarmSettings.selectivelySilencedKinds.contains(kind) ||
                   (info["selectiveSilenceGeneration"] as? String ?? "0") == String(self.selectiveSilenceGeneration)),
                  self.state.notificationMayBePresented(kind: kind, notificationSessionID: notificationSessionID,
                    notificationReadingID: (info["libreWatchAlarmReading"] as? String).flatMap(UUID.init(uuidString:)),
                    settings: self.settings, delegation: self.delegation,
                    watchOwnsSensor: self.watchOwnsSensor, notificationsAuthorized: self.notificationsAuthorized,
                    at: now, notificationMissedBaseline: baseline)
            else { completionHandler([]); return }
            if kind == .missed {
                guard let deadline = self.currentDeadline(at: Date()),
                      (deadline.identifier == notification.request.identifier ||
                       self.state.scheduledMissedID == notification.request.identifier),
                      deadline.date.timeIntervalSinceNow <= 1 else {
                    completionHandler([])
                    return
                }
                self.endMealQuiet()
            }
            completionHandler(Self.presentationOptions(notification.request, rule: self.settings?.rule(for: kind, at: Date())))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { completionHandler(); return }
            // A notification action can launch the app before the initial
            // permission query completes. Revalidate after the fresh result.
            if response.actionIdentifier == self.snoozeAction, !self.permissionIsKnown {
                self.refreshPermission {
                    self.handleResponse(response)
                    completionHandler()
                }
            } else {
                self.handleResponse(response)
                completionHandler()
            }
        }
    }

    private func handleResponse(_ response: UNNotificationResponse) {
        let now = Date()
        guard let settings = self.settings,
              response.notification.request.content.userInfo["libreWatchAlarmSession"] as? String == settings.sessionID.uuidString,
              let rawKind = response.notification.request.content.userInfo["libreWatchAlarmKind"] as? Int,
              let kind = LibreWatchAlarmKind(rawValue: rawKind)
        else { return }
        WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: settings.sessionID,
            outcome: "alarmUserAcknowledged", stream: .diagnostic)
        let request = response.notification.request
        let info = request.content.userInfo
        guard response.actionIdentifier == self.snoozeAction else { return }
        guard (kind != .high || info["mealQuietGeneration"] as? String == String(self.mealQuietSuppressionGeneration)),
              !self.mealQuietSuppresses(kind, at: now),
              (!LibreWatchAlarmSettings.selectivelySilencedKinds.contains(kind) ||
               info["selectiveSilenceGeneration"] as? String == String(self.selectiveSilenceGeneration)),
              self.state.snoozeNotification(kind: kind, session: settings.sessionID.uuidString,
                reading: (info["libreWatchAlarmReading"] as? String).flatMap(UUID.init(uuidString:)),
                episodeID: (info["libreWatchAlarmEpisode"] as? String).flatMap(UUID.init(uuidString:)),
                identifier: request.identifier,
                baseline: (info["libreWatchAlarmBaseline"] as? Double).map(Date.init(timeIntervalSince1970:)),
                settings: settings, delegation: self.delegation, watchOwnsSensor: self.watchOwnsSensor,
                notificationsAuthorized: self.notificationsAuthorized, at: now) else {
            WatchDeliveryEvidenceStore.shared.record(stage: .alarmReadiness, sessionID: settings.sessionID,
                outcome: "staleSnoozeRejected", stream: .diagnostic)
            self.onStatusChange?("Ingen pause. Alarmen er ikke længere aktuel.")
            return
        }
        LibreWatchAlarmStore.save(self.state)
        self.center.removeDeliveredNotifications(withIdentifiers: [response.notification.request.identifier])
        self.scheduleMissedIfNeeded()
        self.publishStatus()
        self.onSnooze?()
    }
}
