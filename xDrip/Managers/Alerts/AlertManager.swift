import AudioToolbox
import Foundation
import CoreData
import os
import UserNotifications
import SwiftUI

/// has a function to check if an alert needs to be raised, and also raised the alert notification if needed.
///
/// has all the logic but should be not or almost not aware of the kind of alerts that exists. The logic that is different per type of alert is defined in type AlertKind.
public class AlertManager: NSObject {
    // Low Soon keeps its existing snooze/default-tap behavior. Only this explicit
    // foreground action opens a fresh calculator; no values or doses travel in the notification.
    static let lowSoonCalculatorActionIdentifier = "lowSoonOpenCalculator"

    static func opensLowSoonCalculator(notificationIdentifier: String,
                                       actionIdentifier: String) -> Bool {
        notificationIdentifier == AlertKind.lowSoon.notificationIdentifier() &&
            actionIdentifier == lowSoonCalculatorActionIdentifier
    }

    static func lowSoonNotificationCategory(snoozeAction: UNNotificationAction?)
        -> UNNotificationCategory {
        let open = UNNotificationAction(identifier: lowSoonCalculatorActionIdentifier,
            title: "Åbn beregner", options: [.foreground])
        return UNNotificationCategory(
            identifier: snoozeAction == nil ? "lowSoonCalculatorDismiss" : "lowSoonCalculatorSnooze",
            actions: [open] + (snoozeAction.map { [$0] } ?? []), intentIdentifiers: [],
            options: [.customDismissAction])
    }

    static func lowSoonNotificationBody(_ prediction: LowSoonAlertPolicy.ValidatedPrediction,
                                        usesMgDl: Bool) -> String {
        let glucoseText = prediction.minimumMgdl.mgDlToMmolAndToString(mgDl: usesMgDl)
        let unit = usesMgDl ? "mg/dL" : "mmol/L"
        let minutes = max(0, Int(ceil(prediction.minimumDate.timeIntervalSince(prediction.windowStart) / 60)))
        let timeText = minutes == 0 ? "nu" : "om \(minutes) min"
        let insulinText = String(format: "%.1f", locale: Locale.current, prediction.activeInsulinUnits)
        func thresholdText(_ mgdl: Double) -> String {
            usesMgDl ? "\(mgdl.mgDlToMmolAndToString(mgDl: true)) mg/dL"
                     : "\(mgdl.mgDlToMmolAndToString(mgDl: false).replacingOccurrences(of: ".", with: ",")) mmol/L"
        }
        let preventive = LowSoonAlertPolicy.predictedLimitMgdl
        let low = LowSoonAlertPolicy.currentMinimumMgdl
        let atNow = LowSoonAlertPolicy.interpolated(prediction.forecastPoints, at: prediction.windowStart)?.glucoseMgdl
        func expectedBelow(_ limit: Double) -> String? {
            let threshold = thresholdText(limit)
            if let atNow, atNow < limit { return "Prognosen er under \(threshold) nu." }
            guard let date = ForecastAlertCrossing.first(in: prediction.forecastPoints, from: prediction.windowStart,
                    through: prediction.windowEnd, threshold: limit, direction: .low) else { return nil }
            return "Forventes under \(threshold) \(approximateCrossingTime(date, from: prediction.windowStart))."
        }
        let lowText = expectedBelow(low)
        let headline: String
        if prediction.currentMgdl < low {
            headline = "Seneste måling er under \(thresholdText(low))."
        } else if prediction.currentMgdl < preventive {
            let observed = "Seneste måling er under \(thresholdText(preventive))."
            headline = lowText.map { "\($0) \(observed)" } ?? observed
        } else {
            headline = [expectedBelow(preventive), lowText].compactMap { $0 }.joined(separator: " ")
        }
        let details = "Forventet lavpunkt: ca. \(glucoseText) \(unit) \(timeText) · aktiv insulin \(insulinText) E"
        return headline.isEmpty ? details : "\(headline) \(details)"
    }

    private static func approximateCrossingTime(_ crossing: Date, from decision: Date) -> String {
        let seconds = crossing.timeIntervalSince(decision)
        if seconds <= 0 { return "nu" }
        if seconds < 60 { return "inden for et minut" }
        return "om ca. \(Int((seconds / 60).rounded())) min"
    }

    /// The advisory has its own category and default-tap route, independent of alarm snoozing.
    static func opensHighSoonCalculator(notificationIdentifier: String,
                                        actionIdentifier: String) -> Bool {
        notificationIdentifier == HighSoonAdvisoryPolicy.notificationIdentifier &&
            (actionIdentifier == UNNotificationDefaultActionIdentifier ||
             actionIdentifier == HighSoonAdvisoryPolicy.openActionIdentifier)
    }

    static func highSoonNotificationCategory() -> UNNotificationCategory {
        UNNotificationCategory(identifier: HighSoonAdvisoryPolicy.categoryIdentifier,
            actions: [UNNotificationAction(identifier: HighSoonAdvisoryPolicy.openActionIdentifier,
                title: "Åbn beregner", options: [.foreground])],
            intentIdentifiers: [], options: [])
    }

    static func highSoonNotificationBody(_ prediction: HighSoonAdvisoryPolicy.Prediction,
                                         usesMgDl: Bool, isFollowUp: Bool = false) -> String {
        let glucoseText = prediction.peakMgdl.mgDlToMmolAndToString(mgDl: usesMgDl)
        let unit = usesMgDl ? "mg/dL" : "mmol/L"
        let minutes = max(0, Int(ceil(prediction.peakDate.timeIntervalSince(prediction.windowStart) / 60)))
        let timeText = minutes == 0 ? "nu" : "om \(minutes) min"
        let advice = isFollowUp ? "Korrektion kan stadig være relevant." : "Mulig korrektion."
        let headline: String
        if let threshold = prediction.highLimitMgdl,
           let crossing = ForecastAlertCrossing.first(in: prediction.windowPoints, from: prediction.windowStart,
               through: prediction.windowStart.addingTimeInterval(Double(LowSoonAlertPolicy.horizonMinutes) * 60),
               threshold: threshold, direction: .high) {
            headline = "Forventes over din højgrænse \(approximateCrossingTime(crossing, from: prediction.windowStart)). "
        } else if let threshold = prediction.highLimitMgdl,
                  let start = LowSoonAlertPolicy.interpolated(prediction.windowPoints, at: prediction.windowStart),
                  start.glucoseMgdl > threshold {
            headline = "Prognosen er over din højgrænse nu. "
        } else {
            headline = ""
        }
        return "\(headline)\(advice) Forventet top ca. \(glucoseText) \(unit) \(timeText). Åbn beregner for en ny vurdering."
    }

    /// The optional advice owns only this request; disabling it cannot dismiss measured alarms.
    static func clearHighSoonNotifications(
        defaults: UserDefaults = .standard,
        removePending: ([String]) -> Void = { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: $0) },
        removeDelivered: ([String]) -> Void = { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: $0) }
    ) {
        _ = markHighSoonWithdrawn(defaults: defaults)
        let identifiers = [HighSoonAdvisoryPolicy.notificationIdentifier]
        removePending(identifiers)
        removeDelivered(identifiers)
    }

    static func highSoonSettingDidChange(isEnabled: Bool,
                                        clearNotifications: () -> Void = { AlertManager.clearHighSoonNotifications() }) {
        if !isEnabled { clearNotifications() }
    }

    // MARK: - private properties
  
    /// snoozeActionIdentifier for alert notification
    static let snoozeActionIdentifier = "snoozeActionIdentifier"
    
    /// snoozeCategoryIdentifier for alert notification
    private let snoozeCategoryIdentifier = "snoozeCategoryIdentifier"

    /// Keeps Snooze and dismissal handling without invoking the chart content extension.
    private let textOnlySnoozeCategoryIdentifier = "textOnlySnoozeCategoryIdentifier"

    /// Category used when an alert has no Snooze button but dismissal still needs to be observed.
    private let dismissCategoryIdentifier = "dismissCategoryIdentifier"
    
    /// for logging
    private var log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)
    
    /// BgReadings instance
    private let bgReadingsAccessor: BgReadingsAccessor
    
    /// Calibrations instance
    private let calibrationsAccessor: CalibrationsAccessor
    
    /// Sensors instance
    private let sensorsAccessor: SensorsAccessor

    /// Provides the active saved Dexcom device's hardware start date. Battery-alert settling must
    /// remain tied to that exact device rather than the global cached battery value alone.
    private let blePeripheralAccessor: BLEPeripheralAccessor
    
    /// for getting alertTypes from coredata
    private var alertTypesAccessor: AlertTypesAccessor
    
    /// for getting alertEntries from coredata
    private var alertEntriesAccessor: AlertEntriesAccessor
    
    /// playSound instance
    private var soundPlayer: SoundPlayer?
    private var playingAlarmKind: AlertKind?
    private let silenceDefaults: UserDefaults
    private var silenceObserver: NSObjectProtocol?
    
    /// snooze parameters
    private var snoozeParameters = [SnoozeParameters]()
    
    /// helper array with all alert notification identifiers
    private var alertNotificationIdentifers = [String]()
    /// Identifiers owned by glucose/alarm evaluation. Treatment reminders are deliberately absent.
    static var ownedPendingNotificationIdentifiers: [String] {
        // The prospective low warning is evaluated asynchronously after a durable CGM save.
        // A normal alert pass must never erase a request that it did not rebuild.
        AlertKind.allCases.filter { $0 != .notlooping && $0 != .lowSoon }
            .map { $0.notificationIdentifier() }
    }
    
    /// permanent reference to notificationcenter
    private let uNUserNotificationCenter: UNUserNotificationCenter

    /// Last immediate Not Looping notification created during this app run.
    /// This throttles repeats without marking the alert as user-snoozed.
    private var notLoopingLastNotificationDate: Date?
    
    // coredataManager instance
    private var coreDataManager: CoreDataManager
    
    /// constant for key in ApplicationManager.shared.addClosureToRunWhenAppWillEnterForeground - for closure that will stop playing sound
    private let applicationManagerKeyStopPlayingSound = "AlertManager-stopplayingsound"
    private var watchAlarmDelegationObserver: NSObjectProtocol?
    private var mealQuietObserver: NSObjectProtocol?
    private var mealQuietGenerations: [AlertKind: Int] = [:]
    private var mealQuietRequestIDs: [AlertKind: UUID] = [:]
    private static let highSoonPendingRequestKey = "highSoonPendingRequestID"
    private static let highSoonCurrentRequestKey = "highSoonCurrentRequestID"
    private var highSoonAssessment: (date: Date, sensorID: String?, hasNotice: Bool)?
    private var highSoonRequestRevision: (id: String, revision: Int)?
    
    // MARK: - initializer
    
    init(coreDataManager: CoreDataManager, soundPlayer: SoundPlayer?, silenceDefaults: UserDefaults = .standard) {
        self.silenceDefaults = silenceDefaults
        // initialize properties
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        self.alertTypesAccessor = AlertTypesAccessor(coreDataManager: coreDataManager)
        self.alertEntriesAccessor = AlertEntriesAccessor(coreDataManager: coreDataManager)
        self.calibrationsAccessor = CalibrationsAccessor(coreDataManager: coreDataManager)
        self.sensorsAccessor = SensorsAccessor(coreDataManager: coreDataManager)
        self.blePeripheralAccessor = BLEPeripheralAccessor(coreDataManager: coreDataManager)
        self.soundPlayer = soundPlayer
        self.uNUserNotificationCenter = UNUserNotificationCenter.current()
        self.coreDataManager = coreDataManager
        
        // call super.init
        super.init()
        
        // initialize snoozeparameters
        self.snoozeParameters = SnoozeParametersAccessor(coreDataManager: coreDataManager).getSnoozeParameters()
        
        //  initialize array of alertNotifications
        initAlertNotificationIdentiferArray()
        
        // need to set the alert notification categories, get the existing categories first, call setAlertNotificationCategories in competionhandler
        UNUserNotificationCenter.current().getNotificationCategories(completionHandler: setAlertNotificationCategories(_:))
        
        // alertManager may have raised an alert with a sound played by soundplayer. If user brings the app to the foreground, the soundPlayer needs to stop playing
        ApplicationManager.shared.addClosureToRunWhenAppWillEnterForeground(key: applicationManagerKeyStopPlayingSound, closure: {
            if let soundPlayer = soundPlayer {
                soundPlayer.stopPlaying()
            }
            
        })
        
        // add observer for changes in UserDefaults
        addObservers()
        watchAlarmDelegationObserver = NotificationCenter.default.addObserver(
            forName: .libreWatchAlarmDelegationChanged, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let delegatedKinds = LibreWatchAlarmStore.delegation()?.enabledKinds ?? []
            let identifiers = delegatedKinds.compactMap { AlertKind(rawValue: $0.rawValue)?.notificationIdentifier() }
            self.uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
            self.uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
        silenceObserver = NotificationCenter.default.addObserver(
            forName: SelectiveAlarmSilence.changed, object: silenceDefaults, queue: .main
        ) { [weak self] _ in
            self?.clearSelectiveSilenceNotifications()
        }
        clearSelectiveSilenceNotifications()
        mealQuietObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("xdrip.mealQuiet.changed"), object: nil, queue: .main
        ) { [weak self] _ in
            // The manager posts on main. Record activation synchronously so a quiet
            // period ending before iOS replies cannot revive its older request.
            MainActor.assumeIsolated {
                guard let self else { return }
                for kind in [AlertKind.high, .fastrise] where self.quietPeriodSuppresses(kind) {
                    self.mealQuietGenerations[kind, default: 0] &+= 1
                    _ = self.clearQuietNotificationIfSuppressed(kind)
                }
            }
        }
    }
    
    // MARK: - public functions
    
    /// check all alerts and fire if needed
    /// - parameters:
    ///     - maxAgeOfLastBgReadingInSeconds : for master mode max 1 minute should be ok, but for follower mode it could be interesting to take a higher value
    /// - returns:
    ///     - if true then an immediate notification is created (immediate being not a future planned, like missed reading), which contains the bg reading in the text - so there's no need to create an additional notificationwith the text in it
    @MainActor
    public func checkAlerts(maxAgeOfLastBgReadingInSeconds: Double) -> Bool {
        // Recheck current glucose/rules before any alert group can short-circuit the pass.
        MealQuietManager.shared.refreshMeasuredBasis()
        // Clear only glucose alert requests. Other features (for example a planned meal
        // reminder) own their notifications and must survive a new sensor reading.
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: alertNotificationIdentifers)
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: alertNotificationIdentifers)
        
        // Do not return early for Snooze All. Each enabled alert must still evaluate its condition so
        // the consumer log can explain that a real alarm condition was suppressed by the snooze.
        if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate, snoozeAllAlertsUntilDate > Date() {
            trace("in checkAlerts, skipping as Snooze All is enabled for the next %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, snoozeAllAlertsUntilDate.daysAndHoursRemaining())
        }
        
        /// this is the return value
        var immediateNotificationCreated = false
        
        // get last bgreading, ignore sensor, because it must also work for follower mode
        let latestBgReadings = bgReadingsAccessor.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4.0)
        
        // get latest calibration
        var lastCalibration: Calibration?
        if let latestSensor = sensorsAccessor.fetchActiveSensor() {
            lastCalibration = calibrationsAccessor.lastCalibrationForActiveSensor(withActivesensor: latestSensor)
        }
        
        // get transmitterBatteryInfo
        let transmitterBatteryInfo = UserDefaults.standard.transmitterBatteryInfo
        
        // all alerts will only be created if there's a reading, less than maxAgeOfLastBgReadingInSeconds seconds old
        if latestBgReadings.count > 0 {
            let lastBgReading = latestBgReadings[0]

            if abs(lastBgReading.timeStamp.timeIntervalSinceNow) < maxAgeOfLastBgReadingInSeconds {
                // reading is maxAgeOfLastBgReadingInSeconds seconds old, let's check the alerts
                // need to call checkAlert
                
                // if latestBgReadings[1] exists then assign it to lastButOneBgReading
                var lastButOneBgReading: BgReading?
                if latestBgReadings.count > 1 {
                    lastButOneBgReading = latestBgReadings[1]
                }

                // alerts are checked in order of importance - there should be only one alert raised, except missed reading alert which will always be checked.
                
                // create helper to check and fire alerts
                let checkAlertAndFireHelper = { (_ alertKind: AlertKind) -> Bool in self.checkAlertAndFire(alertKind: alertKind, lastBgReading: lastBgReading, lastButOneBgReading: lastButOneBgReading, lastCalibration: lastCalibration, transmitterBatteryInfo: transmitterBatteryInfo) }
                
                // Specify the order in which alerts should be checked and group those with related snoozes.
                var alertGroupsByPreference: [[AlertKind]] = [[.fastdrop], [.verylow, .low], [.fastrise], [.veryhigh, .high], [.calibration]]

                // Select exactly one persisted battery configuration from the received payload.
                // The firing path therefore reads the G7 value from the G7 AlertEntry, the G5 value
                // from the G5 AlertEntry, and a percentage only from the generic AlertEntry. Do not
                // use the configured transmitter type here: a device change can temporarily leave
                // that selection and the last received battery packet out of sync.
                if let batteryAlertKind = AlertKind.batteryAlertKind(for: transmitterBatteryInfo) {
                    alertGroupsByPreference.append([batteryAlertKind])
                }

                alertGroupsByPreference.append([.phonebatterylow])
                
                // only raise first alert group that's been tripped
                // check the result to see if it's an alert kind that creates an immediate notification that contains the reading value
                if let result = alertGroupsByPreference.first(where: { (alertGroup: [AlertKind]) -> Bool in
                    checkAlertGroupAndFire(alertGroup, checkAlertAndFireHelper)
                }) {
                    // in this check were assuming that if there's one alertKind in a group that creates an immediate notification, then also the other(s) do(es)
                    for alertKind in result {
                        if alertKind.createsImmediateNotificationWithBGReading() {
                            immediateNotificationCreated = true
                        }
                    }
                }
                    
                // the missed reading alert will be a future planned alert
                _ = checkAlertAndFireHelper(.missedreading)
                
            } else {
                trace("in checkAlerts, latestBgReadings is older than %{public}@ seconds", log: log, category: ConstantsLog.categoryAlertManager, type: .info, maxAgeOfLastBgReadingInSeconds.description)
            }
        } else {
            trace("in checkAlerts, latestBgReadings.count == 0", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
        }
        
        return immediateNotificationCreated
    }

    struct ForecastStageObserver {
        let record: @MainActor (ForecastAlertStage, String?, Date, LowSoonSnoozeEvidence?) -> Void

        @MainActor func callAsFunction(_ stage: ForecastAlertStage, _ reason: String?, _ at: Date,
                                       snooze: LowSoonSnoozeEvidence? = nil) {
            record(stage, reason, at, snooze)
        }
    }

    /// The low warning uses the validated minimum within the next 30 minutes. It is
    /// independent of Home's visibility, ML correction, planned meals and the chart horizon.
    /// The caller must first confirm that the reference reading was durably saved and is still
    /// the latest accepted reading. Existing measured-low alarms run on their original path.
    @MainActor
    func checkLowSoon(_ outcome: GlucoseForecastSafetyOutcome,
                      expectedReferenceDate: Date, expectedSensorID: String?,
                      expectedGlucoseMgdl: Double,
                      at now: Date = .now, observe: ForecastStageObserver? = nil) {
        let result = outcome.result
        func record(_ status: LowSoonEvaluationRecord.Status, detail: String? = nil,
                    prediction: LowSoonAlertPolicy.ValidatedPrediction? = nil, snooze: LowSoonSnoozeEvidence? = nil) {
            LowSoonEvaluationJournal.shared.enqueue(.init(
                referenceDate: expectedReferenceDate, computedAt: now,
                currentMgdl: outcome.referenceGlucoseMgdl,
                predicted30Mgdl: prediction?.predicted30Mgdl, iobUnits: outcome.activeInsulinUnits,
                sensorID: expectedSensorID, status: status, detail: detail,
                policyVersion: LowSoonAlertPolicy.version,
                windowStart: prediction?.windowStart, windowEnd: prediction?.windowEnd,
                minimumMgdl: prediction?.minimumMgdl, minimumDate: prediction?.minimumDate, snooze: snooze
            ))
        }

        guard let validated = LowSoonAlertPolicy.validatedPrediction(
            from: outcome, expectedReferenceDate: expectedReferenceDate,
            expectedSensorID: expectedSensorID,
            expectedGlucoseMgdl: expectedGlucoseMgdl, at: now
        ) else {
            observe?(.skipped, outcome.inputUnavailableReason ?? result.reason?.rawValue ?? "invalidSafetyInput", now)
            record(.unavailable, detail: result.reason?.rawValue ?? "invalidSafetyInput")
            return
        }

        let kind = AlertKind.lowSoon
        let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(
            forAlertKind: kind, forWhen: now, alertTypesAccessor: alertTypesAccessor)
        guard !entry.isDisabled, entry.alertType.enabled else {
            observe?(.skipped, "disabled", now)
            record(.suppressed, detail: "disabled", prediction: validated)
            return
        }
        let allUntil = UserDefaults.standard.snoozeAllAlertsUntilDate.flatMap { $0 > now ? $0 : nil }
        let lowSoonUntil = getSnoozeParameters(alertKind: kind).activeSnoozeUntil(at: now, clearExpired: allUntil == nil)
        if allUntil != nil || lowSoonUntil != nil {
            let snooze = LowSoonSnoozeEvidence(allUntil: allUntil, lowSoonUntil: lowSoonUntil)
            observe?(.skipped, "snoozed", now, snooze: snooze)
            record(.suppressed, detail: "snoozed", prediction: validated, snooze: snooze)
            return
        }
        // A disabled or snoozed rule is not an evaluated opportunity, even when this particular
        // prediction would have been above the warning threshold. Keep that distinction in the
        // prospective journal so the 30-day false-warning denominator is not diluted.
        guard LowSoonAlertPolicy.condition(currentMgdl: validated.currentMgdl,
                                           minimumMgdl: validated.minimumMgdl) else {
            observe?(.skipped, validated.currentMgdl < LowSoonAlertPolicy.currentMinimumMgdl ? "alreadyLow" : "noCrossing", now)
            record(.noWarning, prediction: validated)
            return
        }
        observe?(.eligible, nil, now)
        guard LowSoonAlertPolicy.maySchedule(
            lastScheduled: UserDefaults.standard.object(forKey: LowSoonAlertState.lastScheduledDefaultsKey) as? Date,
            at: now
        ) else {
            observe?(.skipped, "repeatLimit", now)
            record(.suppressed, detail: "thirtyMinuteLimit", prediction: validated)
            return
        }

        let content = UNMutableNotificationContent()
        content.title = Texts_Alerts.lowSoonAlertTitle
        content.body = Self.lowSoonNotificationBody(validated,
            usesMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        content.categoryIdentifier = Self.lowSoonNotificationCategory(snoozeAction:
            entry.alertType.snooze ? UNNotificationAction(identifier: Self.snoozeActionIdentifier,
                title: Texts_Alerts.snooze, options: []) : nil).identifier
        applyImmediatePresentation(from: entry.alertType, to: content, kind: kind)
        let request = UNNotificationRequest(identifier: kind.notificationIdentifier(),
                                            content: content, trigger: nil)

        // Reserve the time before the asynchronous system call. A rapid second CGM callback or
        // app restart cannot schedule a second alert while the first request is in flight.
        UserDefaults.standard.set(now, forKey: LowSoonAlertState.lastScheduledDefaultsKey)
        observe?(.requested, nil, Date())
        uNUserNotificationCenter.add(request) { [weak self] error in
            DispatchQueue.main.async { [weak self] in
                observe?(error == nil ? .accepted : .failed, error == nil ? nil : "notificationRequestFailed", Date())
                guard let self else { return }
                if let error {
                    if (UserDefaults.standard.object(forKey: LowSoonAlertState.lastScheduledDefaultsKey) as? Date) == now {
                        UserDefaults.standard.removeObject(forKey: LowSoonAlertState.lastScheduledDefaultsKey)
                    }
                    record(.warningSchedulingFailed, detail: "notificationRequestFailed", prediction: validated)
                    let nsError = error as NSError
                    trace("Low-soon request failed domain=%{public}@ code=%{public}d",
                          log: self.log, category: ConstantsLog.categoryAlertManager,
                          type: .error, nsError.domain, nsError.code)
                } else {
                    record(.warningRequested, prediction: validated)
                    trace("Low-soon warning request accepted", log: self.log,
                          category: ConstantsLog.categoryAlertManager, type: .info,
                          troubleshooting: .standard(.alert(kindRawValue: kind.rawValue, activity: .raised)))
                }
            }
        }
    }

    static func ownsHighSoonNotification(_ content: UNNotificationContent, defaults: UserDefaults = .standard) -> Bool {
        guard let id = content.userInfo[highSoonCurrentRequestKey] as? String, !id.isEmpty else { return false }
        return defaults.string(forKey: highSoonCurrentRequestKey) == id
    }

    static func isCurrentLiveHighAdvisory(_ requestID: String, defaults: UserDefaults = .standard) -> Bool {
        return !requestID.isEmpty && HighSoonAdvisoryPolicy.isEnabled(defaults: defaults) &&
            defaults.string(forKey: highSoonCurrentRequestKey) == requestID &&
            defaults.object(forKey: highSoonPendingRequestKey) == nil
    }

    static func isCurrentHighSoonNotification(_ content: UNNotificationContent,
                                              defaults: UserDefaults = .standard, at now: Date = .now) -> Bool {
        guard let scheduledAt = defaults.object(forKey: HighSoonAdvisoryPolicy.lastScheduledKey) as? Date else { return false }
        return ownsHighSoonNotification(content, defaults: defaults) &&
            (0...GlucoseForecastEngine.configuration.maximumGlucoseAgeSeconds).contains(now.timeIntervalSince(scheduledAt))
    }

    // An empty ID marks a withdrawn notice. A missing ID with an existing reservation can
    // be a pre-upgrade notification; remove it once without resetting the repeat limit.
    private static func markHighSoonWithdrawn(defaults: UserDefaults) -> Bool {
        if let id = defaults.string(forKey: highSoonCurrentRequestKey) {
            guard !id.isEmpty else { return false }
        } else if defaults.object(forKey: HighSoonAdvisoryPolicy.lastScheduledKey) == nil {
            return false
        }
        defaults.set("", forKey: highSoonCurrentRequestKey)
        return true
    }

    @MainActor
    func withdrawHighSoonAdvice(defaults: UserDefaults = .standard,
                                clearNotifications: (@MainActor () -> Void)? = nil) {
        highSoonAssessment = nil
        highSoonRequestRevision = nil
        if Self.markHighSoonWithdrawn(defaults: defaults) {
            (clearNotifications ?? { Self.clearHighSoonNotifications(defaults: defaults) })()
        }
    }

    @MainActor
    func withdrawHighSoonAdvice(afterBolusAtRevision revision: Int, defaults: UserDefaults = .standard,
                                clearNotifications: (@MainActor () -> Void)? = nil) {
        // A newer forecast may already include this commit when its main-queue notice arrives.
        if let current = highSoonRequestRevision, current.id == defaults.string(forKey: Self.highSoonCurrentRequestKey),
           current.revision >= revision { return }
        withdrawHighSoonAdvice(defaults: defaults, clearNotifications: clearNotifications)
    }

    /// If advice exited before consulting its scheduled rule, the study still needs the
    /// threshold. Read the stored schedule without creating or migrating any alarm entries.
    @MainActor func storedHighLimit(at date: Date) -> Double? {
        storedHighEntry(at: date).map { Double($0.value) }
    }

    /// Reading the rule for an interaction must not create entries or start another alarm.
    @MainActor func permitsLiveHighReview(limit: Double, advisoryID: String?, at now: Date) -> Bool {
        guard let entry = storedHighEntry(at: now), !entry.isDisabled, entry.alertType.enabled,
              Double(entry.value) == limit, !SelectiveAlarmSilence.isActive(at: now, defaults: .standard),
              !(UserDefaults.standard.snoozeAllAlertsUntilDate.map { $0 > now } ?? false),
              !MealQuietManager.shared.shouldSuppressHighSoon() else { return false }
        // An accepted measured alarm can already have started its own automatic snooze.
        guard let advisoryID else { return true }
        guard Self.isCurrentLiveHighAdvisory(advisoryID) else { return false }
        let snooze = getSnoozeParameters(alertKind: .high)
        if snooze.snoozePeriodInMinutes > 0, let start = snooze.snoozeTimeStamp,
           start.addingTimeInterval(Double(snooze.snoozePeriodInMinutes) * 60) >= now { return false }
        return true
    }

    @MainActor private func storedHighEntry(at date: Date) -> AlertEntry? {
        let request = AlertEntry.fetchRequest()
        request.predicate = NSPredicate(format: "alertkind = %i", Int32(AlertKind.high.rawValue))
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(AlertEntry.start), ascending: true)]
        guard let entries = try? coreDataManager.mainManagedObjectContext.fetch(request) else { return nil }
        let minutes = Int16(date.minutesSinceMidNightLocalTime())
        return entries.last { $0.start <= minutes } ?? entries.first
    }

    /// Optional forecast advice uses the current ordinary high rule's threshold and schedule.
    /// It does not create an AlertKind, change measured alarms, or carry a calculated dose.
    /// The caller supplies the same durable, latest-reading-checked result used by Low Soon.
    @MainActor
    func checkHighSoon(_ outcome: GlucoseForecastSafetyOutcome,
                       expectedReferenceDate: Date, expectedSensorID: String?,
                       expectedGlucoseMgdl: Double,
                       at now: Date = .now,
                       defaults: UserDefaults = .standard,
                       schedule: ((UNNotificationRequest, @escaping @Sendable (Error?) -> Void) -> Void)? = nil,
                       clearNotifications: (@MainActor () -> Void)? = nil,
                       mealQuietState: (@MainActor () -> (suppressed: Bool, revision: Int))? = nil,
                       observedLimit: ((Double) -> Void)? = nil, observe: ForecastStageObserver? = nil) {
        let quietState: @MainActor () -> (suppressed: Bool, revision: Int) = mealQuietState ?? { [self] in
            let suppressed = MealQuietManager.shared.shouldSuppressHighSoon()
            return (suppressed, mealQuietGenerations[.high, default: 0])
        }
        let clear: @MainActor () -> Void = clearNotifications ?? { Self.clearHighSoonNotifications(defaults: defaults) }
        func withdraw() { withdrawHighSoonAdvice(defaults: defaults, clearNotifications: clear) }
        func skip(_ reason: String) {
            observe?(.skipped, reason, now)
            withdraw()
        }
        let quietAtScheduling = quietState()
        let silenceRevision = SelectiveAlarmSilence.revision(defaults: defaults)
        guard !SelectiveAlarmSilence.isActive(at: now, defaults: defaults) else { skip("silent"); return }
        guard !quietAtScheduling.suppressed else { skip("mealQuiet"); return }
        guard HighSoonAdvisoryPolicy.isEnabled(defaults: defaults) else { skip("disabled"); return }
        let entry = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .high,
            forWhen: now, alertTypesAccessor: alertTypesAccessor).currentAlertEntry
        let highLimitMgdl = Double(entry.value)
        observedLimit?(highLimitMgdl)
        guard !entry.isDisabled, entry.alertType.enabled else { skip("disabled"); return }
        guard !(defaults.snoozeAllAlertsUntilDate.map { $0 > now } ?? false) else { skip("snoozed"); return }
        let snooze = getSnoozeParameters(alertKind: .high)
        if snooze.snoozePeriodInMinutes > 0,
           let until = snooze.snoozeTimeStamp?.addingTimeInterval(Double(snooze.snoozePeriodInMinutes) * 60),
           until >= now { skip("snoozed"); return }
        guard let prediction = HighSoonAdvisoryPolicy.prediction(from: outcome,
            expectedReferenceDate: expectedReferenceDate, expectedSensorID: expectedSensorID,
            expectedGlucoseMgdl: expectedGlucoseMgdl, highLimitMgdl: highLimitMgdl, at: now,
            onSkip: { observe?(.skipped, $0, now) })
        else { withdraw(); return }
        observe?(.eligible, nil, now)
        let previousReservation = defaults.object(forKey: HighSoonAdvisoryPolicy.lastScheduledKey) as? Date
        let isContinuous = highSoonAssessment.map { previous in
            let gap = expectedReferenceDate.timeIntervalSince(previous.date)
            return expectedSensorID != nil && previous.sensorID == expectedSensorID &&
                (0...GlucoseForecastEngine.configuration.maximumHistoryGapSeconds).contains(gap)
        } ?? false
        let isFollowUp = isContinuous && highSoonAssessment?.hasNotice == true &&
            defaults.string(forKey: Self.highSoonCurrentRequestKey)?.isEmpty == false
        if !HighSoonAdvisoryPolicy.maySchedule(lastScheduled: previousReservation, at: now) {
            observe?(.skipped, "repeatLimit", now)
            if !isContinuous { withdraw() }
            highSoonAssessment = (expectedReferenceDate, expectedSensorID, isFollowUp)
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Højt om lidt"
        let requestID = UUID().uuidString
        content.userInfo = [Self.highSoonCurrentRequestKey: requestID]
        content.body = Self.highSoonNotificationBody(prediction, usesMgDl: defaults.bloodGlucoseUnitIsMgDl,
            isFollowUp: isFollowUp && defaults.string(forKey: Self.highSoonPendingRequestKey) == nil)
        content.categoryIdentifier = HighSoonAdvisoryPolicy.categoryIdentifier
        HighSoonAdvisorySound.apply(to: content, defaults: defaults)
        let request = UNNotificationRequest(identifier: HighSoonAdvisoryPolicy.notificationIdentifier,
                                            content: content, trigger: nil)
        let add: (UNNotificationRequest, @escaping @Sendable (Error?) -> Void) -> Void = schedule ?? { [uNUserNotificationCenter] request, completion in
            uNUserNotificationCenter.add(request, withCompletionHandler: completion)
        }
        // The UUID distinguishes overlapping replies, including two attempts using the same
        // timestamp or different AlertManager instances. Only its owner may undo a reservation.
        highSoonAssessment = (expectedReferenceDate, expectedSensorID, true)
        highSoonRequestRevision = outcome.highAdvisory.map { (requestID, $0.treatmentRevision) }
        defaults.set(requestID, forKey: Self.highSoonCurrentRequestKey)
        defaults.set(requestID, forKey: Self.highSoonPendingRequestKey)
        defaults.set(now, forKey: HighSoonAdvisoryPolicy.lastScheduledKey)
        observe?(.requested, nil, Date())
        add(request) { [weak self] error in
            DispatchQueue.main.async { [weak self] in
                guard defaults.string(forKey: Self.highSoonPendingRequestKey) == requestID,
                      (defaults.object(forKey: HighSoonAdvisoryPolicy.lastScheduledKey) as? Date) == now
                else { observe?(.withdrawn, "supersededRequest", Date()); return }
                let currentQuiet = quietState()
                if currentQuiet.suppressed || currentQuiet.revision != quietAtScheduling.revision
                    || SelectiveAlarmSilence.isActive(defaults: defaults)
                    || SelectiveAlarmSilence.revision(defaults: defaults) != silenceRevision {
                    observe?(.withdrawn, currentQuiet.suppressed || currentQuiet.revision != quietAtScheduling.revision
                        ? "mealQuiet" : "silent", Date())
                    if let previousReservation {
                        defaults.set(previousReservation, forKey: HighSoonAdvisoryPolicy.lastScheduledKey)
                    } else {
                        defaults.removeObject(forKey: HighSoonAdvisoryPolicy.lastScheduledKey)
                    }
                    defaults.removeObject(forKey: Self.highSoonPendingRequestKey)
                    _ = Self.markHighSoonWithdrawn(defaults: defaults)
                    clear()
                    return
                }
                defaults.removeObject(forKey: Self.highSoonPendingRequestKey)
                if defaults.string(forKey: Self.highSoonCurrentRequestKey) != requestID {
                    // The system may finish adding an already withdrawn request. A newer
                    // request cannot reach this branch because it owns the pending UUID.
                    observe?(.withdrawn, "withdrawnDuringRequest", Date())
                    if error == nil { clear() }
                    return
                }
                if let error {
                    observe?(.failed, "notificationRequestFailed", Date())
                    _ = Self.markHighSoonWithdrawn(defaults: defaults)
                    clear()
                    if (defaults.object(forKey: HighSoonAdvisoryPolicy.lastScheduledKey) as? Date) == now {
                        defaults.removeObject(forKey: HighSoonAdvisoryPolicy.lastScheduledKey)
                    }
                    if let self {
                        let nsError = error as NSError
                        trace("High-soon advisory request failed domain=%{public}@ code=%{public}d",
                              log: self.log, category: ConstantsLog.categoryAlertManager,
                              type: .error, nsError.domain, nsError.code)
                    }
                } else if !HighSoonAdvisoryPolicy.isEnabled(defaults: defaults) {
                    // A user may disable advice while the system is still accepting the request.
                    observe?(.withdrawn, "disabled", Date())
                    _ = Self.markHighSoonWithdrawn(defaults: defaults)
                    clear()
                } else {
                    observe?(.accepted, nil, Date())
                    LiveActivityManager.shared.offerHighReview(measuredAt: expectedReferenceDate,
                        glucoseMgdl: expectedGlucoseMgdl, sensorID: expectedSensorID,
                        highLimitMgdl: highLimitMgdl, advisoryID: requestID)
                }
            }
        }
    }

    /// Raises the only sensor-health event that belongs in the alarm system.
    ///
    /// A transmitter-reported terminal sensor or transmitter failure needs the user's normal Alerts
    /// screen controls and assigned Alert Type. Calculated noise, flatline and temporary transmitter
    /// issues do not enter this class. They remain sensor-health episodes presented by Home.
    ///
    /// This method creates one notification and applies the configured sound and vibration. It does
    /// not create an alarm cycle, repeat schedule, snooze action or Snooze All state.
    func raiseOneOffSensorFailureAlarm(_ issue: SensorHealthIssue) {
        let alertKind = AlertKind.sensorTransmitterFailure
        let (alertEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(
            forAlertKind: alertKind,
            forWhen: Date(),
            alertTypesAccessor: alertTypesAccessor
        )

        guard !alertEntry.isDisabled, alertEntry.alertType.enabled else {
            trace(
                "sensor/transmitter failure alarm is disabled",
                log: log,
                category: ConstantsLog.categoryAlertManager,
                type: .info,
                // The sensor-health episode is logged separately with its precise transmitter
                // reason. This second row explains why no configured alarm was delivered.
                troubleshooting: .standard(.alert(
                    kindRawValue: alertKind.rawValue,
                    activity: .disabled
                ))
            )
            return
        }

        let content = UNMutableNotificationContent()
        content.title = issue.title
        content.body = issue.guidance
        content.interruptionLevel = .active
        content.threadIdentifier = "sensorHealth"
        content.userInfo = [
            SensorHealthIssueManager.notificationIsTerminalUserInfoKey: true
        ]

        applyImmediatePresentation(from: alertEntry.alertType, to: content, kind: .sensorTransmitterFailure)

        let request = UNNotificationRequest(
            identifier: SensorHealthIssueManager.notificationIdentifierPrefix + issue.id,
            content: content,
            trigger: nil
        )

        uNUserNotificationCenter.add(request) { [weak self] error in
            guard let error else {
                if let self {
                    trace(
                        "raised one-off sensor failure alarm",
                        log: self.log,
                        category: ConstantsLog.categoryAlertManager,
                        type: .info,
                        troubleshooting: .standard(.alert(kindRawValue: AlertKind.sensorTransmitterFailure.rawValue, activity: .raised))
                    )
                }
                return
            }

            guard let self else { return }
            trace(
                "unable to raise one-off sensor failure alarm: %{public}@",
                log: self.log,
                category: ConstantsLog.categoryAlertManager,
                type: .error,
                error.localizedDescription
            )
        }

        if alertEntry.alertType.vibrate {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
    }

    /// Stops and clears a one-off terminal failure alarm when its notification is opened.
    ///
    /// This performs the same immediate sound cleanup as a conventional alarm response without
    /// creating a snooze picker. Removing both notification states also prevents a delivered or
    /// not-yet-delivered copy from remaining after the app opens.
    func clearOneOffSensorFailureAlarm(notificationIdentifier: String) {
        soundPlayer?.stopPlaying()
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [notificationIdentifier])
    }

    /// Applies sound behavior from an Alert Type without adding a snooze notification category.
    /// Terminal failures are episode-deduplicated and never repeat or join Snooze All.
    func applyImmediatePresentation(from alertType: AlertType, to content: UNMutableNotificationContent, kind: AlertKind) {
        let soundFileName = resolvedSoundFileName(for: alertType)

        if alertType.overridemute {
            guard soundFileName != "" else { return }
            playingAlarmKind = kind
            soundPlayer?.playSound(soundFileName: soundFileName ?? "xdripalert.aif")
        } else if let soundFileName {
            guard !soundFileName.isEmpty else { return }
            content.sound = UNNotificationSound(named: UNNotificationSoundName(soundFileName))
        } else {
            content.sound = .default
        }
    }

    /// Resolves the user-facing Alarm Type sound name to its bundled sound file.
    /// Nil means the default iOS sound and an empty string means no sound.
    private func resolvedSoundFileName(for alertType: AlertType) -> String? {
        guard let configuredName = alertType.soundname else { return nil }
        guard !configuredName.isEmpty else { return "" }

        for sound in ConstantsSounds.allCases {
            let components = sound.rawValue.split(separator: "/", maxSplits: 1).map(String.init)
            if components.count == 2, components[0] == configuredName {
                return components[1]
            }
        }

        return "xdripalert.aif"
    }

    /// Check the OS-AID loop-cycle alarm using the latest Nightscout device-status snapshot.
    /// The alarm is only allowed to fire when device-status data itself is fresh.
    func checkNotLoopingAlert(deviceStatus: NotLoopingDeviceStatus?) -> Bool {
        let deviceStatus = deviceStatus?.sanitizingFutureDates()

        guard UserDefaults.standard.dataFlowPolicy.showsAIDData,
              let deviceStatus
        else {
            trace("in checkNotLoopingAlert, skipping because OS-AID status import is disabled or device status is unavailable", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            clearNotLoopingNotifications()
            resetNotLoopingNotificationThrottle()
            return false
        }

        if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate, snoozeAllAlertsUntilDate > Date() {
            trace("in checkNotLoopingAlert, skipping because Snooze All is enabled for the next %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, snoozeAllAlertsUntilDate.daysAndHoursRemaining())
            clearNotLoopingNotifications()
            return false
        }

        let (currentAlertEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .notlooping, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        let alertValue = Int(currentAlertEntry.value)
        let threshold = TimeInterval(Double(alertValue) * 60.0)

        trace("in checkNotLoopingAlert, threshold = %{public}@ minutes, last device status check = %{public}@, last loop date = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertValue.description, deviceStatus.lastCheckedDate.description, deviceStatus.lastLoopDate.description)

        guard !currentAlertEntry.isDisabled,
              currentAlertEntry.alertType.enabled,
              deviceStatus.lastCheckedDate > Date().addingTimeInterval(-threshold),
              deviceStatus.createdAt > Date().addingTimeInterval(-threshold)
        else {
            trace("in checkNotLoopingAlert, skipping because alert is disabled, alert type is disabled, or the downloaded device status is stale", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            clearNotLoopingNotifications()
            resetNotLoopingNotificationThrottle()
            return false
        }

        let loopIsStale = deviceStatus.lastLoopDate == .distantPast || Date().timeIntervalSince(deviceStatus.lastLoopDate) >= threshold
        guard loopIsStale else {
            trace("in checkNotLoopingAlert, skipping because the latest loop date is still inside the threshold", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            clearNotLoopingNotifications()
            resetNotLoopingNotificationThrottle()
            return false
        }

        guard notLoopingNotificationThrottleHasExpired() else {
            trace("in checkNotLoopingAlert, skipping because the in-memory repeat throttle has not expired", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            return false
        }

        clearNotLoopingNotifications()
        let notificationCreated = checkAlertAndFire(alertKind: .notlooping, lastBgReading: nil, lastButOneBgReading: nil, lastCalibration: nil, transmitterBatteryInfo: nil, deviceStatus: deviceStatus)
        if notificationCreated {
            notLoopingLastNotificationDate = Date()
        } else {
            trace("in checkNotLoopingAlert, shared alert path did not create a notification", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
        }

        return notificationCreated
    }
    
    /// Function to be called that receives the notification actions. Will handle the response. - called when user clicks a notification
    ///
    /// this function looks very similar to the function with the same name defined in  UNUserNotificationCenterDelegate, difference is that it returns an optional instance of PickerViewData. This will have the snooze data, ie title, actionHandler, cancelHandler, list of values, etc.  Goal is not to have UI related stuff in AlertManager class. it's the caller that needs to decide how to present the data
    /// - returns:
    ///     - PickerViewData : contains data that user needs to pick from, nil means nothing to pick from
    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) -> PickerViewData? {
        // declare returnValue
        var returnValue: PickerViewData?
        
        // loop through alertKinds to find matching notificationIdentifier
        loop: for alertKind in AlertKind.allCases {
            if response.notification.request.identifier == alertKind.notificationIdentifier() {
                // user clicked an alert notification, time to stop playing if play
                stopSoundForUserAction(alertKind: alertKind)
                
                switch response.actionIdentifier {
                case Self.snoozeActionIdentifier:

                    // get the appicable alertEntry so we can find the alertType and default snooze value
                    let (currentAlertEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
                    
                    trace("in userNotificationCenter, received actionIdentifier : snoozeActionIdentifier, snoozing alert %{public}@ for %{public}@ minutes (3)", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), Int(currentAlertEntry.alertType.snoozeperiod).description)
                    
                    snooze(alertKind: alertKind, snoozePeriodInMinutes: Int(currentAlertEntry.alertType.snoozeperiod), response: response)
                    silenceAfterUserGroupSnooze(alertKind: alertKind)
                    
                    // save changes in coredata
                    coreDataManager.saveChanges()
                    
                case Self.lowSoonCalculatorActionIdentifier:
                    // The coordinator routes the exact Low Soon action to the existing
                    // calculator. Sound has stopped above; this action does not snooze or log.
                    break

                case UNNotificationDefaultActionIdentifier:
                    
                    trace("in userNotificationCenter, received actionIdentifier : UNNotificationDefaultActionIdentifier (user clicked the notification which opens the app, but not the snooze action in this notification)", log: log, category: ConstantsLog.categoryAlertManager, type: .info)

                    // create pickerViewData for the alertKind for which alert went off, and return it to the caller who in turn needs to allow the user to select a snoozeperiod
                    returnValue = createPickerViewData(forAlertKind: alertKind, content: response.notification.request.content, actionHandler: nil, cancelHandler: nil)

                case UNNotificationDismissActionIdentifier:
                    trace(
                        "in userNotificationCenter, received actionIdentifier : UNNotificationDismissActionIdentifier for alert %{public}@",
                        log: log,
                        category: ConstantsLog.categoryAlertManager,
                        type: .info,
                        troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .notificationDismissed)),
                        alertKind.descriptionForLogging()
                    )
                    
                    // user is swiping away the notification without opening the app, and not choosing the snooze option even if there would be an option to snooze
                    // if it's a reading alert (low, high, ...) then it will go off again in 5 minutes
                    // if it's a missed reading alert, let's replan it in 5 minutes
                    if alertKind == .missedreading {
                        snooze(alertKind: .missedreading, snoozePeriodInMinutes: 5, response: response)
                        // save changes in coredata
                        coreDataManager.saveChanges()
                    }

                default:
                    
                    trace("in userNotificationCenter, received actionIdentifier %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, response.actionIdentifier)
                }
                
                break loop
            }
        }
        
        return returnValue
    }
    
    /// get the snoozeParameter for the alertKind
    public func getSnoozeParameters(alertKind: AlertKind) -> SnoozeParameters {
        return snoozeParameters[alertKind.rawValue]
    }
    
    /// check if any alerts are currently snoozed and return the correct status
    public func snoozeStatus() -> AlertSnoozeStatus {
        // set the default value to inactive. We'll then only override it as necessary
        var snoozeStatus: AlertSnoozeStatus = SelectiveAlarmSilence.isActive(defaults: silenceDefaults) ? .urgent : .inactive
        
        if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate, snoozeAllAlertsUntilDate > Date() {
            return .allSnoozed
        }
        
        // loop through the alertKinds so that we can define if an urgent alert is snoozed, if just a non-urgent one, or none at all.
        // this is used to update the root view controller snooze icon
        for alertKind in AlertKind.allCases {
            switch alertKind.alertUrgencyType() {
            case .urgent:
                if snoozeParameters[alertKind.rawValue].getSnoozeValue().isSnoozed {
                    snoozeStatus = .urgent
                }
            default:
                // only overwrite with non-urgent if urgent hasn't already been assigned
                if snoozeStatus != .urgent && snoozeParameters[alertKind.rawValue].getSnoozeValue().isSnoozed {
                    snoozeStatus = .notUrgent
                }
            }
        }
        
        return snoozeStatus
    }

    /// Function to be called that receives the notification actions. Will handle the response. completionHandler will not necessarily be called. Only if the identifier (response.notification.request.identifier) is one of the alert notification identifers, then it will handle the response and also call completionhandler.
    /// called when notification created while app is in foreground
    ///
    /// this function looks very similar to the UNUserNotificationCenterDelegate function, difference is that it returns an optional instance of PickerViewData. This will have the snooze data, ie title, actionHandler, cancelHandler, list of values, etc.  Goal is not to have UI related stuff in AlertManager class. it's the caller that needs to decide how to present the data
    /// - returns:
    ///     - PickerViewData : contains data that user needs to pick from, nil means nothing to pick from
    @MainActor
    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) -> PickerViewData? {
        MealQuietManager.shared.refreshMeasuredBasis()
        // declare returnValue
        var returnValue: PickerViewData?
        
        /// check if it's for one of the alert notification
        loop: for alertKind in AlertKind.allCases {
            if alertKind.notificationIdentifier() == notification.request.identifier {
                if clearQuietNotificationIfSuppressed(alertKind) {
                    completionHandler([])
                    return nil
                }
                // it is possible to play the sound, show the content and/or set the badge counter as explained here https://developer.apple.com/documentation/usernotifications/unnotificationpresentationoptions
                // none of them seems useful here
                completionHandler([])
                
                // create pickerViewData for the alertKind for which alert went off, and return it to the caller who in turn needs to allow the user to select a snoozeperiod
                returnValue = createPickerViewData(forAlertKind: alertKind, content: notification.request.content, actionHandler: nil, cancelHandler: nil)
            }
        }
        return returnValue
    }
    
    /// to unSnooze an already snoozed alert
    @MainActor public func unSnooze(alertKind: AlertKind, includingSelectiveSilence: Bool = false) {
        // unsnooze
        getSnoozeParameters(alertKind: alertKind).unSnooze()
        if includingSelectiveSilence, SelectiveAlarmSilence.kinds.contains(alertKind),
           SelectiveAlarmSilence.isActive(defaults: silenceDefaults) {
            SelectiveAlarmSilence.end(defaults: silenceDefaults)
        }
        
        // save changes in coredata
        coreDataManager.saveChanges()
    }
    
    /// creates PickerViewData which allows user to snooze an alert.
    /// - parameters:
    ///     - alertKind : alertKind for which PickerViewData should be created
    ///     - content : possible this pickerViewData is requested after user clicked an alert notification, in that case content is the content of that notification. It allows to re-use the sound, delay, etc. If nil then this is used for presnooze
    ///     - actionHandler : optional closure to execute after user clicks the ok button, the snooze it'self will be done by the pickerViewData, can be used for example to change the contents of a cell
    ///     - cancelHandler : optional closure to execute after user clicks the cancel button.
    public func createPickerViewData(forAlertKind alertKind: AlertKind, content: UNNotificationContent?, actionHandler: (() -> Void)?, cancelHandler: (() -> Void)?) -> PickerViewData {
        // find the default snooze period, so we can set selectedRow in the pickerviewdata
        let defaultSnoozePeriodInMinutes = Int(alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor).currentAlertEntry.alertType.snoozeperiod)
        
        var defaultRow = 0
        for (index, _) in ConstantsAlerts.snoozeValueMinutes.enumerated() {
            if ConstantsAlerts.snoozeValueMinutes[index] > defaultSnoozePeriodInMinutes {
                break
            } else {
                defaultRow = index
            }
        }
        
        return PickerViewData(withMainTitle: alertKind.configurationTitle(), withSubTitle: Texts_Alerts.selectSnoozeTime, withData: ConstantsAlerts.snoozeValueStrings, selectedRow: defaultRow, withPriority: .high, actionButtonText: Texts_Alerts.snooze, cancelButtonText: Texts_Common.Cancel, isFullScreen: true,
                              onActionClick: {
                                  (snoozeIndex: Int) in
            
                                  // if sound is currently playing then stop it
                                  self.stopSoundForUserAction(alertKind: alertKind)
            
                                  // get snooze period
                                  let snoozePeriod = ConstantsAlerts.snoozeValueMinutes[snoozeIndex]
            
                                  // snooze
                                  let troubleshootingActivity: TroubleshootingAlertActivity = content == nil
                                      ? .preSnoozed(minutes: snoozePeriod)
                                      : .snoozed(minutes: snoozePeriod)
                                  trace(
                                      "    snoozing alert '%{public}@' for %{public}@ minutes (1)",
                                      log: self.log,
                                      category: ConstantsLog.categoryAlertManager,
                                      type: .info,
                                      troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: troubleshootingActivity)),
                                      alertKind.descriptionForLogging(),
                                      snoozePeriod.description
                                  )
                                  self.getSnoozeParameters(alertKind: alertKind).snooze(snoozePeriodInMinutes: snoozePeriod)
            
                                  // save changes in coredata
                                  self.coreDataManager.saveChanges()
                                  self.silenceAfterUserGroupSnooze(alertKind: alertKind)
            
                                  // if it's a missed reading alert, then cancel any planned missed reading alerts and reschedule
                                  // if content is not nil, then it means a missed reading alert went off, the user clicked it, app opens, user clicks snooze, snoozing must be set
                                  // if content is nil, then this is an alert snoozed via presnooze button, missed reading alert needs to recalculated.
                                  if alertKind == .missedreading {
                                      if let content = content {
                                          // schedule missed reading alert with same content
                                          self.scheduleMissedReadingAlert(snoozePeriodInMinutes: snoozePeriod, content: content)
                    
                                      } else if UserDefaults.standard.isMaster || (!UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType != .disabled && UserDefaults.standard.activeSensorStartDate != nil) {
                                          _ = self.checkAlertAndFire(alertKind: .missedreading, lastBgReading: nil, lastButOneBgReading: nil, lastCalibration: nil, transmitterBatteryInfo: nil)
                                      }
                                  }
            
                                  // if actionHandler supplied by caller not nil, then execute it
                                  actionHandler?()
            
                              },
                              onCancelClick: {
                                  () in
            
                                  // if sound is currently playing then stop it
                                  self.stopSoundForUserAction(alertKind: alertKind)
            
                                  // if cancelHandler supplied by caller not nil, then execute it
                                  cancelHandler?()
            
                              }, didSelectRowHandler: nil, largePresentationTitle: alertKind.largeSnoozeTitle())
    }
    
    /// A stale shared-group notification/picker must not stop a newer protected alarm's sound.
    private func stopSoundForUserAction(alertKind: AlertKind) {
        if SelectiveAlarmSilence.kinds.contains(alertKind), let playingAlarmKind,
           !SelectiveAlarmSilence.kinds.contains(playingAlarmKind) { return }
        soundPlayer?.stopPlaying()
    }

    /// The coordinator accepts only explicit High/Very High/Fast Rise snoozes here.
    @MainActor func applyHighNotificationSnooze(_ kind: AlertKind, receivedAt: Date, now: Date) {
        guard SelectiveAlarmSilence.userSnoozeTriggers.contains(kind) else { return }
        let snooze = getSnoozeParameters(alertKind: kind)
        guard receivedAt > (snooze.snoozeTimeStamp ?? .distantPast),
              receivedAt > (SelectiveAlarmSilence.lastChangedAt(defaults: silenceDefaults) ?? .distantPast) else { return }
        let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(
            forAlertKind: kind, forWhen: receivedAt, alertTypesAccessor: alertTypesAccessor)
        let minutes = Int(entry.alertType.snoozeperiod)
        guard receivedAt == now || receivedAt.addingTimeInterval(TimeInterval(minutes) * 60) > now else { return }
        stopSoundForUserAction(alertKind: kind)
        self.snooze(alertKind: kind, snoozePeriodInMinutes: minutes, response: nil, notificationActionAt: receivedAt)
        silenceAfterUserGroupSnooze(alertKind: kind)
    }

    /// Called only from the user's notification action or confirmed Snooze picker.
    /// Generic snooze()/automatic repeat throttling deliberately never enter this path.
    private func silenceAfterUserGroupSnooze(alertKind: AlertKind) {
        guard SelectiveAlarmSilence.userSnoozeTriggers.contains(alertKind) else { return }
        let snooze = getSnoozeParameters(alertKind: alertKind)
        guard let startedAt = snooze.snoozeTimeStamp, snooze.snoozePeriodInMinutes > 0 else { return }
        let expiry = startedAt.addingTimeInterval(Double(snooze.snoozePeriodInMinutes) * 60)
        dispatchPrecondition(condition: .onQueue(.main))
        MainActor.assumeIsolated {
            SelectiveAlarmSilence.start(until: expiry, at: startedAt, defaults: silenceDefaults)
        }
    }

    /// - if it's a missed reading alert, then reschedule with a delay of snoozePeriodInMinutes, also with a repeat every snoozePeriodInMinutes
    /// - other alerts are snoozed normal
    /// - parameters:
    ///     - alertKind
    ///     - snoozePeriodInMinutes
    ///     - response  the UNNotificationResponse received from iOS when user clicks the notification
    public func snooze(alertKind: AlertKind, snoozePeriodInMinutes: Int, response: UNNotificationResponse?,
                       notificationActionAt: Date? = nil) {
        // A response means the user snoozed a notification that had already fired. Calls without a
        // response prepare the alert ahead of a possible condition, such as the short automatic
        // rise/drop suppression after calibration, and must be described as a pre-snooze.
        let troubleshootingActivity: TroubleshootingAlertActivity = response == nil && notificationActionAt == nil
            ? .preSnoozed(minutes: snoozePeriodInMinutes)
            : .snoozed(minutes: snoozePeriodInMinutes)
        trace(
            "Applying alert snooze state for '%{public}@' for %{public}@ minutes",
            log: log,
            category: ConstantsLog.categoryAlertManager,
            type: .info,
            troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: troubleshootingActivity)),
            alertKind.descriptionForLogging(),
            snoozePeriodInMinutes.description
        )

        // if it's a missedreading alert, then reschedule the alert with a delay of snoozePeriodInMinutes, repeating, with same content
        if alertKind == .missedreading {
            if let response = response {
                scheduleMissedReadingAlert(snoozePeriodInMinutes: snoozePeriodInMinutes, content: response.notification.request.content)
            }
            
        } else {
            // any other type of alert, set it to snoozed
            getSnoozeParameters(alertKind: alertKind).snooze(snoozePeriodInMinutes: snoozePeriodInMinutes, at: notificationActionAt ?? Date())
            trace("Snoozing alert '%{public}@' for %{public}@ minutes (2)", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), snoozePeriodInMinutes.description)
            
            // save changes in coredata
            coreDataManager.saveChanges()
        }
    }
    
    /// - gets and returns an array of AlertKinds that are 'not Disabled' and returns them in the correct order for UI use
    /// - returns:
    ///     - array of AlertKind type
    public func enabledAlertKinds() -> [AlertKind] {
        let alertEntriesPerAlertKind: [[AlertEntry]] = alertEntriesAccessor.getAllEntriesPerAlertKind(alertTypesAccessor: alertTypesAccessor)
        var orderedEnabledKinds: [AlertKind] = []
        // Use the same active-family presentation order as Alarm Settings. Hidden battery family
        // configurations must not reappear as duplicate rows in the Snooze screen.
        for alertKind in AlertKind.visibleAlertKinds(for: UserDefaults.standard.cgmTransmitterType) {
            if alertKind.supportsSnooze(),
               alertKind.rawValue < alertEntriesPerAlertKind.count,
               let firstEntry = alertEntriesPerAlertKind[alertKind.rawValue].first,
               !firstEntry.isDisabled {
                orderedEnabledKinds.append(alertKind)
            }
        }
        return orderedEnabledKinds
    }

    // MARK: - overriden functions
    
    override public func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if let keyPath = keyPath {
            if let keyPathEnum = UserDefaults.Key(rawValue: keyPath) {
                switch keyPathEnum {
                case UserDefaults.Key.missedReadingAlertChanged:
                    
                    // if missedReadingAlertChanged didn't change to true then no further processing
                    guard UserDefaults.standard.missedReadingAlertChanged else { return }
                    
                    // user changed a missed reading alert setting, so we're going to call checkAlertAndFire for .missedreading, which will replan or cancel any existing missed reading alert
                    
                    // get last bgreading, ignore sensor, because it must also work for follower mode
                    // to check missed reading alert, we only need one reading
                    let latestBgReadings = bgReadingsAccessor.getLatestBgReadings(limit: 1, howOld: nil, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
                    
                    if latestBgReadings.count > 0 {
                        // first of all remove all existing missedreading notifications
                        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])
                        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])
                        
                        _ = checkAlertAndFire(alertKind: .missedreading, lastBgReading: latestBgReadings[0], lastButOneBgReading: nil, lastCalibration: nil, transmitterBatteryInfo: nil)
                    }
                    
                    UserDefaults.standard.missedReadingAlertChanged = false

                case UserDefaults.Key.notLoopingAlertChanged:
                    guard UserDefaults.standard.notLoopingAlertChanged else { return }

                    clearNotLoopingNotifications()
                    resetNotLoopingNotificationThrottle()

                    UserDefaults.standard.notLoopingAlertChanged = false

                case UserDefaults.Key.nightscoutEnabled, UserDefaults.Key.nightscoutFollowType:
                    clearNotLoopingNotifications()
                    resetNotLoopingNotificationThrottle()
                    
                default:
                    break
                }
            }
        }
    }

    // MARK: - private helper functions
    
    /// Checks group of alerts - Not to be used for alerts with delay (ie missedreading)
    /// - parameters:
    ///     - alertGroup : array of AlertKind, function loops through alerts, as soon as one of them is snoozed, returns false. This is for example to allow that low alert goes off while very low is snoozed. In this case the array will be .verylow, .low  .verylow will be checked first
    ///     - checkAlertAndFireHelper : a function that will check the alert and if necessary fire (or plan it if for example missed reading alert)
    /// - returns:
    ///     - returns false early as soon as it finds a snoozed alert
    ///     - if no alert is snoozed, then returns true if as soon as one of the  alerts in the array is triggered
    private func checkAlertGroupAndFire(_ alertGroup: [AlertKind], _ checkAlertAndFireHelper: (_: AlertKind) -> Bool) -> Bool {
        for alertKind in alertGroup {
            // first check if the alert needs to fire, even if the alert would be snoozed, this will ensure logging.
            if checkAlertAndFireHelper(alertKind) { return true }
            
            if let remainingSeconds = getSnoozeParameters(alertKind: alertKind).getSnoozeValue().remainingSeconds {
                trace("in checkAlertGroupAndFire before calling getSnoozeValue for alert '%{public}@', remaining seconds = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging(), remainingSeconds.description)
            }
            
            // if alertKind is snoozed then we don't want to check the next alert (example if verylow is snoozed then don't check low)
            if getSnoozeParameters(alertKind: alertKind).getSnoozeValue().isSnoozed { return false }
        }
        
        return false
    }
    
    /// will
    /// - remove any pending missed reading alert
    /// - create a new one repeating, repeat time will be equal to delay of first alert (that's what iOS allows us to do)
    private func scheduleMissedReadingAlert(snoozePeriodInMinutes: Int, content: UNNotificationContent) {
        // Missed-reading alerts report missing data, so they do not need a generated trend image.
        // Keep snoozed alerts text-only too, including notifications created by an older build.
        guard let content = content.mutableCopy() as? UNMutableNotificationContent else { return }
        content.attachments = []
        if content.categoryIdentifier == snoozeCategoryIdentifier {
            content.categoryIdentifier = textOnlySnoozeCategoryIdentifier
        }

        // remove any planned missed reading alerts
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])
        
        // replan missed reading alert, repeating with delay of snoozePeriodInMinutes
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(Double(snoozePeriodInMinutes) * 60.0), repeats: true)
        
        // create the notificationrequest
        let notificationRequest = UNNotificationRequest(identifier: AlertKind.missedreading.notificationIdentifier(), content: content, trigger: trigger)
        
        // Add Request to User Notification Center
        uNUserNotificationCenter.add(notificationRequest) { error in
            if let error = error {
                trace("Unable to Add Notification Request %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
            } else {
                trace("Scheduled missed reading alert with delay (and repeat) %{public}@ minutes", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, snoozePeriodInMinutes.description)
            }
        }
    }
    
    /// will check if the alert of type alertKind needs to be fired and also fires it, plays the sound, and if yes returns true, otherwise false
    private func checkAlertAndFire(alertKind: AlertKind, lastBgReading: BgReading?, lastButOneBgReading: BgReading?, lastCalibration: Calibration?, transmitterBatteryInfo: TransmitterBatteryInfo?, deviceStatus: NotLoopingDeviceStatus? = nil) -> Bool {
        /// This is only for missed reading alert. How many minutes between now and the moment the snooze expires (meaning when is it not snoozed anymore)
        ///
        /// will be initialized later
        var minimumDelayInSecondsToUse: Int?
        
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let snoozeValue = getSnoozeParameters(alertKind: alertKind).getSnoozeValue()
        let snoozeAllIsActive = UserDefaults.standard.snoozeAllAlertsUntilDate.map { $0 > Date() } ?? false
        var conditionIsSuppressedBySnooze = snoozeAllIsActive
        
        if let remainingSeconds = getSnoozeParameters(alertKind: alertKind).getSnoozeValue().remainingSeconds {
            // snoozed state is informational, not an actual alert. Moved to .debug
            trace("in checkAlertAndFire before calling getSnoozeValue for alert '%{public}@', remaining seconds = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging(), remainingSeconds.description)
        }

        // check if snoozed
        if snoozeValue.isSnoozed {
            // depending on alertKind, check if the alert is snoozed. For missedreading, behaviour for snoozed alert is different than for the other alerts
            switch alertKind {
            case .missedreading: // any alert type that would be configured with a delay
                if getSnoozeParameters(alertKind: alertKind).snoozePeriodInMinutes > 0, let snoozeTimeStamp = getSnoozeParameters(alertKind: alertKind).snoozeTimeStamp {
                    minimumDelayInSecondsToUse = -Int(Date().timeIntervalSince(Date(timeInterval: TimeInterval(Double(getSnoozeParameters(alertKind: alertKind).snoozePeriodInMinutes) * 60.0), since: snoozeTimeStamp)).rawValue)
                    trace("in checkAlertAndFire, minimumDelayInSecondsToUse = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, minimumDelayInSecondsToUse!.description)
                } // if snoozePeriodInMinutes or snoozeTimeStamp is nil (which shouldn't be the case) continue without taking into account the snooze status
                
            default:
                trace("in checkAlertAndFire, alert '%{public}@' is currently snoozed", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                conditionIsSuppressedBySnooze = true
            }
        }
        
        // get the applicable current and next alertType from core data
        let (currentAlertEntry, nextAlertEntry) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        
        // first we'll check if the user has intentionally disabled the alert kind. If so, then just return without doing any more
        if currentAlertEntry.isDisabled {
            trace("in checkAlertAndFire, alert '%{public}@' is disabled", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
            return false
        }
        
        // check if alert is required
        let (alertNeeded, alertBody, alertTitle, delayInSeconds) = alertKind.alertNeeded(currentAlertEntry: currentAlertEntry, nextAlertEntry: nextAlertEntry, lastBgReading: lastBgReading, lastButOneBgReading, lastCalibration: lastCalibration, transmitterBatteryInfo: transmitterBatteryInfo, deviceStatus: deviceStatus)

        // Suppression is separate from user snooze state and happens before sound,
        // notification scheduling, automatic repeat suppression or vibration.
        if alertNeeded, quietPeriodSuppresses(alertKind) {
            trace("alert '%{public}@' suppressed during an active quiet period",
                  log: log, category: ConstantsLog.categoryAlertManager, type: .info,
                  alertKind.descriptionForLogging())
            return false
        }

        // A low initial Voltage B is not trustworthy during the configured initial period of Dexcom
        // hardware life. G5/G6/ONE use the transmitter start date. G7/ONE+/Stelo use the sensor
        // start date. This gate affects only notification firing. The raw response remains available
        // to device details, Battery History, Loop metadata and Nightscout.
        if alertNeeded,
           let transmitterBatteryInfo = transmitterBatteryInfo,
           case .dexcom(let family, _, _, _, _, _) = transmitterBatteryInfo,
           DexcomBatteryAlertPolicy.shouldSuppress(
               alertKind: alertKind,
               hardwareStartDate: blePeripheralAccessor.activeDexcomBatteryStartDate(for: family)
            ) {
            trace(
                "alert '%{public}@' condition was met but the Dexcom battery is still within its initial %{public}@-hour settling period",
                log: log,
                category: ConstantsLog.categoryAlertManager,
                type: .info,
                alertKind.descriptionForLogging(),
                ConstantsAlerts.dexcomBatteryAlertSuppressionPeriodInHours.description
            )
            return false
        }

        if alertNeeded, conditionIsSuppressedBySnooze {
            trace(
                "alert '%{public}@' condition was met but the alert is snoozed",
                log: log,
                category: ConstantsLog.categoryAlertManager,
                type: .info,
                troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .suppressedBySnooze)),
                alertKind.descriptionForLogging()
            )
            return false
        }
        
        // create a new property for delayInSeconds, if it's nil then set to 0 - because returnvalue might either be nil or 0, to be treated in the same way
        var delayInSecondsToUse = delayInSeconds == nil ? 0 : delayInSeconds!
        
        // if it's a delayed alert and if the alert is snoozed, then delay is either the momoment the alert expires, or the calculated delay, the maximu of the to values
        if let minimumDelayInSecondsToUse = minimumDelayInSecondsToUse {
            if minimumDelayInSecondsToUse > delayInSecondsToUse {
                // internal scheduling detail moved to debug
                trace("    increasing delayInSecondsToUse to %{public}@, because the alert is snoozed", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, minimumDelayInSecondsToUse.description)
                delayInSecondsToUse = minimumDelayInSecondsToUse
            }
        }
        
        let alertMayFire = UserDefaults.standard.isMaster || (!UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType != .disabled)
        if alertNeeded && alertMayFire {
            // alert needs to be raised
            
            // the applicable alertentry
            var applicableAlertType = currentAlertEntry.alertType
            
            // if delayInSecondsToUse > 0, then possibly we need to use another alertType
            if delayInSecondsToUse > 0, let nextAlertEntry = nextAlertEntry {
                // if start of nextAlertEntry < start of currentAlertEntry, then ad 24 hours, because it means the nextAlertEntry is actually the one of the day after
                var nextAlertEntryStartValueToUse = nextAlertEntry.start
                if nextAlertEntry.start < currentAlertEntry.start {
                    nextAlertEntryStartValueToUse += nextAlertEntryStartValueToUse + 24 * 60
                }

                // check if current time + delayInSeconds falls within timezone of nextAlertEntry
                if Date().minutesSinceMidNightLocalTime() + delayInSecondsToUse / 60 > nextAlertEntryStartValueToUse {
                    applicableAlertType = nextAlertEntry.alertType
                }
            }

            if applicableAlertType.enabled && Self.watchOwnsAlarm(alertKind) { return false }

            // create the content for the alert notification, set body and text, category and also attachments and userInfo dict if available
            let content = UNMutableNotificationContent()
            
            // keep not looping minimal. Other alerts keep the shared prefix, title and value format
            if let alertTitle = alertTitle, let alertBody = alertBody {
                if alertKind == .notlooping {
                    content.title = alertTitle
                } else {
                    content.title = alertKind.alertUrgencyType().alertTitlePrefix + " " + alertTitle.uppercased() + " " + alertBody
                }
            }
            
            // Only glucose thresholds and rate-of-change alerts need glucose context.
            // Device, calibration and missing-data warnings remain text-only.
            let includesGlucose: Bool
            switch alertKind {
            case .verylow, .low, .high, .veryhigh, .fastdrop, .fastrise:
                includesGlucose = true
            case .missedreading, .calibration, .batterylow, .phonebatterylow, .notlooping,
                 .sensorTransmitterFailure, .dexcomG5BatteryLow, .dexcomG7BatteryLow,
                 .lowSoon:
                includesGlucose = false
            }

            // now let's start creating the custom content
            var alertNotificationDictionary = AlertNotificationDictionary()
            
            alertNotificationDictionary.alertTitle = alertKind.alertTitle().uppercased()
            alertNotificationDictionary.alertUrgencyTypeRawValue = alertKind.alertUrgencyType().rawValue
            
            // Supply glucose values and timestamps only to alerts that use the expanded chart.
            let hoursOfBgReadingsToSend: Double = ConstantsGlucoseChartSwiftUI.hoursToShowNotificationExpanded
            
            let bgReadings = includesGlucose ? bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: Date().addingTimeInterval(-3600 * hoursOfBgReadingsToSend), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false) : []
            
            if bgReadings.count > 0 {
                alertNotificationDictionary.isMgDl = isMgDl
                alertNotificationDictionary.slopeOrdinal = 0
                alertNotificationDictionary.deltaValueInUserUnit = 0
                alertNotificationDictionary.urgentLowLimitInMgDl = UserDefaults.standard.urgentLowMarkValue
                alertNotificationDictionary.lowLimitInMgDl = UserDefaults.standard.lowMarkValue
                alertNotificationDictionary.urgentHighLimitInMgDl = UserDefaults.standard.urgentHighMarkValue
                alertNotificationDictionary.highLimitInMgDl = UserDefaults.standard.highMarkValue
                
                // add delta and slope if available
                if bgReadings.count > 1 {
                    var previousValueInUserUnit = 0.0
                    var actualValueInUserUnit = 0.0
                    
                    previousValueInUserUnit = bgReadings[1].finalValue.mgDlToMmol(mgDl: isMgDl)
                    actualValueInUserUnit = bgReadings[0].finalValue.mgDlToMmol(mgDl: isMgDl)
                    
                    // if the values are in mmol/L, then round them to the nearest decimal point in order to get the same precision out of the next operation
                    if !isMgDl {
                        previousValueInUserUnit = (previousValueInUserUnit * 10).rounded() / 10
                        actualValueInUserUnit = (actualValueInUserUnit * 10).rounded() / 10
                    }
                    
                    alertNotificationDictionary.deltaValueInUserUnit = actualValueInUserUnit - previousValueInUserUnit
                    
                    alertNotificationDictionary.slopeOrdinal = bgReadings[0].slopeOrdinal()
                }
                
                // create a new array, append all data and then assign that to the dictionary
                var bgReadingValues: [Double] = []
                var bgReadingDatesAsDouble: [Double] = []
                
                for bgReading in bgReadings {
                    bgReadingValues.append(bgReading.finalValue)
                    bgReadingDatesAsDouble.append(bgReading.timeStamp.timeIntervalSince1970)
                }
                
                alertNotificationDictionary.bgReadingValues = bgReadingValues
                alertNotificationDictionary.bgReadingDatesAsDouble = bgReadingDatesAsDouble
            }
            
            // check that we can correctly serialize the dictionary data and if so, add it to the notification content
            if let userInfo = alertNotificationDictionary.asDictionary {
                content.userInfo = userInfo
            }
            
            // Render only for a glucose alert that will actually be submitted. A failed render
            // must omit the thumbnail rather than attach an image from an earlier reading.
            // Rendering is optional: never block a background caller waiting for the UI thread.
            if includesGlucose, !bgReadings.isEmpty, Thread.isMainThread {
                // Reuse the expanded-chart fetch, but retain the thumbnail's shorter history window.
                let thumbnailStart = Date().addingTimeInterval(-3600 * ConstantsGlucoseChartSwiftUI.hoursToShowNotificationThumbnailImage)
                let thumbnailReadings = bgReadings.filter { $0.timeStamp >= thumbnailStart }
                let chart = GlucoseChartView(glucoseChartType: .notificationImageThumbnail,
                    bgReadingValues: thumbnailReadings.map(\.finalValue), bgReadingDates: thumbnailReadings.map(\.timeStamp),
                    isMgDl: isMgDl, urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                    lowLimitInMgDl: UserDefaults.standard.lowMarkValue, highLimitInMgDl: UserDefaults.standard.highMarkValue,
                    urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue, liveActivityType: .normal,
                    hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil, overrideChartHeight: nil,
                    overrideChartWidth: nil, highContrast: nil)
                let imageData = thumbnailReadings.isEmpty ? nil : MainActor.assumeIsolated { ImageRenderer(content: chart).uiImage?.pngData() }
                if let imageData {
                    let thumbnailURL = URL.documentsDirectory.appendingPathComponent("\(ConstantsGlucoseChartSwiftUI.filenameNotificationThumbnailImage).png")
                    do {
                        try imageData.write(to: thumbnailURL)
                        content.attachments = [try UNNotificationAttachment(identifier: "thumbnail", url: thumbnailURL, options: [UNNotificationAttachmentOptionsThumbnailHiddenKey: false])]
                    } catch {
                        trace("in checkAlerts, failed to create notification thumbnail: %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
                    }
                }
            }

            // Every alert category requests dismissal callbacks so an explicit swipe-away can enter
            // the Activity Log. Alerts configured for snooze additionally expose the Snooze action.
            content.categoryIdentifier = applicableAlertType.snooze
                ? (includesGlucose ? snoozeCategoryIdentifier : textOnlySnoozeCategoryIdentifier)
                : dismissCategoryIdentifier

            // The sound
            // depending on mute override off or on, the sound will either be added to the notification content, or will be played by code here respectively - except if delayInSecondsToUse > 0, in which case we must use the sound in the notification
            //
            // soundToSet is the sound that will be played,
            // if soundToSet is nil ==> then default sound must be used,
            // if soundToSet = "" , empty string ==> no sound needs to be played
            // Start with default sound
            var soundToSet: String?
            
            // if applicableAlertType.soundname is nil, then keep soundToSet nil, otherwise find the sound file name
            if let alertTypeSoundName = applicableAlertType.soundname {
                if alertTypeSoundName == "" {
                    // no sound to play
                    soundToSet = ""
                } else {
                    // a sound name has been found in the alertType different from empty string (ie a sound must be played and it's not the default iOS sound)
                    // need to find the corresponding sound file name in ConstantsSounds
                    // start by setting it to to xdripalert, because the soundname found in the alert type might not be found in the list of sounds stored in the resources (although that shouldn't happen)
                    soundToSet = "xdripalert.aif"
                    soundloop: for sound in ConstantsSounds.allCases {
                        // ConstantsSounds defines available sounds. Per case there a string which is the soundname as shown in the UI and the filename of the sound in the Resources folder, seperated by backslash
                        // get array of indexes, of location of "/"
                        let indexOfBackSlash = sound.rawValue.indexes(of: "/")
                        // define range to get the soundname (as shown in UI)
                        let soundNameRange = sound.rawValue.startIndex..<indexOfBackSlash[0]
                        // now get the soundName in a string
                        let soundName = String(sound.rawValue[soundNameRange])
                        // check if it matches the soundname in the alerttype
                        if soundName == alertTypeSoundName {
                            // get indexOfBackSlash[0] + 1 because we don't need to backslash
                            let indexOfBackSlashPlusOne = sound.rawValue.index(after: indexOfBackSlash[0])
                            // get the range of the filename where the sound is stored
                            let soundFileNameRange = indexOfBackSlashPlusOne..<sound.rawValue.endIndex
                            // now get the filename
                            soundToSet = String(sound.rawValue[soundFileNameRange])
                            break soundloop
                        }
                    }
                }
            }
            // now we have the name of the file that has the soundfilename, we'll use it later to assign it to the content
            
            // if soundToSet == nil, it means user selected the default iOS sound in the alert type, however we don't have the mp3, so if override mute is on and delayInSeconds = nil, then we need to be able to play the sound here with the soundplayer, so we set soundToSet to xdrip sound
            if soundToSet == nil && applicableAlertType.overridemute && delayInSecondsToUse == 0 {
                soundToSet = "xdripalert.aif"
            }
            
            // assign the sound to the notification, or play it here, depending on value
            if let soundToSet = soundToSet {
                if soundToSet == "" {
                    // no sound to play
                } else {
                    // if override mute is on, then play the sound via code here
                    // also delayInSeconds must be nil, if delayInSeconds is not nil then we can not play the sound here at now, it must be added to the notification
                    if applicableAlertType.overridemute && delayInSecondsToUse == 0 {
                        // play the sound
                        if let soundPlayer = soundPlayer {
                            playingAlarmKind = alertKind
                            soundPlayer.playSound(soundFileName: soundToSet)
                        }
                    } else {
                        // mute should not be overriden, by adding the sound to the notification, we let iOS decide if the sound will be played or not
                        content.sound = UNNotificationSound(named: UNNotificationSoundName(soundToSet))
                    }
                }
            } else {
                // default sound to be played
                content.sound = UNNotificationSound(named: UNNotificationSoundName(""))
            }
            
            // create the trigger, only for notifications with delay
            var trigger: UNTimeIntervalNotificationTrigger?
            if delayInSecondsToUse > 0 {
                // set repeats to true
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(Double(delayInSecondsToUse)), repeats: true)
            }
            
            // create the notificationrequest
            let notificationRequest = UNNotificationRequest(identifier: alertKind.notificationIdentifier(), content: content, trigger: trigger)
            
            // Capture only quietable requests; unrelated alarm replies remain unchanged.
            let quietRequest = quietRequestContext(for: alertKind)
            let offerHighReview: (@Sendable () -> Void)?
            if alertKind == .high, delayInSecondsToUse == 0, applicableAlertType.enabled,
               quietRequest != nil, let reading = lastBgReading {
                // Snapshot the triggering reading and scheduled threshold before leaving Core Data's queue.
                let measuredAt = reading.timeStamp
                let glucoseMgdl = reading.finalValue
                let sensorID = reading.sensor?.id
                let highLimitMgdl = Double(currentAlertEntry.value)
                offerHighReview = {
                    // A non-nil quiet request is always revalidated on main in handleNotificationReply.
                    MainActor.assumeIsolated {
                        LiveActivityManager.shared.offerHighReview(measuredAt: measuredAt, glucoseMgdl: glucoseMgdl,
                            sensorID: sensorID, highLimitMgdl: highLimitMgdl, advisoryID: nil)
                    }
                }
            } else {
                offerHighReview = nil
            }
            uNUserNotificationCenter.add(notificationRequest) { error in
                self.handleNotificationReply(for: alertKind, context: quietRequest) {
                    if let error = error {
                        trace("Unable to Add Notification Request %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
                        if !content.attachments.isEmpty {
                            content.attachments = []
                            let fallbackNotificationRequest = UNNotificationRequest(identifier: alertKind.notificationIdentifier(), content: content, trigger: trigger)
                            self.uNUserNotificationCenter.add(fallbackNotificationRequest) { fallbackError in
                                self.handleNotificationReply(for: alertKind, context: quietRequest) {
                                    if let fallbackError = fallbackError {
                                        trace("Unable to Add Notification Request without attachment %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error, fallbackError.localizedDescription)
                                    } else {
                                        offerHighReview?()
                                        trace("in checkAlert, added notification request without attachment for alert '%{public}@'", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                                    }
                                }
                            }
                        }
                    } else {
                        offerHighReview?()
                        trace("in checkAlert, added notification request for alert '%{public}@'", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                    }
                }
            }
            
            // snooze default period, to avoid that alert goes off every minute for Libre 2, except if it's a delayed alert (for delayed alerts it looks a bit risky to me)
            if delayInSecondsToUse == 0, alertKind != .notlooping {
                trace("in checkAlert, snoozing alert '%{public}@' for %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes.description)
                
                getSnoozeParameters(alertKind: alertKind).snooze(snoozePeriodInMinutes: ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes)
            }
            
            // if vibrate required , and if delay is nil, then vibrate
            if delayInSecondsToUse == 0, currentAlertEntry.alertType.vibrate {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
            
            // log the result
            if delayInSecondsToUse == 0 {
                trace("in checkAlert, raising alert '%{public}@'", log: log, category: ConstantsLog.categoryAlertManager, type: .info, troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .raised)), alertKind.descriptionForLogging())
            } else {
                let delayInMinutes = Int(round(Double(delayInSecondsToUse) / 60.0))
                trace("in checkAlert, scheduling future alert '%{public}@' with a delay of %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info, troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .scheduled(minutes: delayInMinutes))), alertKind.descriptionForLogging(), (Int(round(Double(delayInSecondsToUse) / 60 * 10)) / 10).description)
            }

            // check if app is allowed to send local notification and if not write info to trace
            UNUserNotificationCenter.current().getNotificationSettings { notificationSettings in
                
                switch notificationSettings.authorizationStatus {
                case .denied:
                    trace("   notificationSettings.authorizationStatus = denied", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .notificationsDenied)))
                case .notDetermined:
                    trace("   notificationSettings.authorizationStatus = notDetermined", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info)
                case .authorized, .ephemeral:
                    break
                case .provisional:
                    trace("   notificationSettings.authorizationStatus = provisional", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info)
                @unknown default:
                    trace("   notificationSettings.authorizationStatus is not recognised by this app version", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error)
                }
            }
            
            return true
            
        } else {
            if !UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType == .disabled {
                trace("in checkAlert, there's no need to raise alert '%{public}@' because we're in follower mode and keep-alive is disabled", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging())
            } else {
                trace("in checkAlert, there's no need to raise alert '%{public}@'", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging())
            }
            return false
        }
    }
    
    // helper method used during intialization of AlertManager
    private func initAlertNotificationIdentiferArray() {
        alertNotificationIdentifers = Self.ownedPendingNotificationIdentifiers
    }
    
    /// adds the alert notification categories to the existing categories
    /// - parameters:
    ///     - existingCategories : notification categories that currently exist
    private func setAlertNotificationCategories(_ existingCategories: Set<UNNotificationCategory>) {
        // create var equal to existingCategories so we can add new categories
        // One writer registers reminder and alarm actions together during startup.
        var mutableExistingCategories = Set(existingCategories.filter {
            $0.identifier != BasalReminderScheduler.categoryIdentifier && $0.identifier != PenCartridgeMonitor.categoryID
        })
        mutableExistingCategories.insert(BasalReminderScheduler.notificationCategory)
        mutableExistingCategories.insert(PenCartridgeMonitor.category)
        
        // create the snooze action
        let action = UNNotificationAction(identifier: Self.snoozeActionIdentifier, title: Texts_Alerts.snooze, options: [])
        
        // create the category - add option customDismissAction, this to make sure userNotificationCenter with didReceive will be called, which in turn will stop the soundPlayer, otherwise the user would dismiss the notification but in case off override mute, the sound keeps on playing
        let generalCategory = UNNotificationCategory(identifier: snoozeCategoryIdentifier, actions: [action], intentIdentifiers: [], options: [.customDismissAction])

        // A category is still required to receive dismiss callbacks when the alert's configured type
        // does not expose a Snooze action. This changes no visible notification controls.
        let dismissCategory = UNNotificationCategory(
            identifier: dismissCategoryIdentifier,
            actions: [],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        
        // add the category to the UNUserNotificationCenter
        mutableExistingCategories.insert(UNNotificationCategory(identifier: textOnlySnoozeCategoryIdentifier, actions: [action], intentIdentifiers: [], options: [.customDismissAction]))
        mutableExistingCategories.insert(generalCategory)
        mutableExistingCategories.insert(dismissCategory)
        mutableExistingCategories.insert(Self.lowSoonNotificationCategory(snoozeAction: action))
        mutableExistingCategories.insert(Self.lowSoonNotificationCategory(snoozeAction: nil))
        mutableExistingCategories.insert(Self.highSoonNotificationCategory())
        
        // get UNUserNotificationCenter and set new list of categories
        UNUserNotificationCenter.current().setNotificationCategories(mutableExistingCategories)
    }

    /// when user changes M5Stack related settings, then the transmitter need to get that info, add observers
    private func addObservers() {
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.missedReadingAlertChanged.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.notLoopingAlertChanged.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nightscoutEnabled.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nightscoutFollowType.rawValue, options: .new, context: nil)
    }

    /// Measured high/rise evaluation enters through main-actor checkAlerts. Legacy
    /// missed-reading callers remain nonisolated and must never acquire quiet suppression.
    func quietPeriodSuppresses(_ kind: AlertKind) -> Bool {
        if SelectiveAlarmSilence.suppresses(kind, defaults: silenceDefaults) { return true }
        guard kind == .high || kind == .fastrise, Thread.isMainThread else { return false }
        return MainActor.assumeIsolated { MealQuietManager.shared.shouldSuppress(kind) }
    }

    func quietRequestContext(for kind: AlertKind) -> (id: UUID, generation: Int, silenceRevision: String?)? {
        guard kind == .high || kind == .fastrise || SelectiveAlarmSilence.kinds.contains(kind),
              Thread.isMainThread else { return nil }
        let id = UUID()
        mealQuietRequestIDs[kind] = id
        return (id, mealQuietGenerations[kind, default: 0], SelectiveAlarmSilence.revision(defaults: silenceDefaults))
    }

    /// Only quietable notifications need a main-actor recheck before an attachment retry.
    /// An activation also cancels an old reply after quiet has ended; request identity prevents
    /// that old callback from removing a newer notification with the same alarm identifier.
    func handleNotificationReply(for kind: AlertKind, context: (id: UUID, generation: Int, silenceRevision: String?)?,
                                         action: @escaping () -> Void) {
        guard let context else { action(); return }
        DispatchQueue.main.async {
            guard self.mealQuietRequestIDs[kind] == context.id else { return }
            if self.quietPeriodSuppresses(kind) || self.mealQuietGenerations[kind, default: 0] != context.generation
                || SelectiveAlarmSilence.revision(defaults: self.silenceDefaults) != context.silenceRevision {
                let identifiers = [kind.notificationIdentifier()]
                self.uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
                self.uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers)
                return
            }
            action()
        }
    }

    @MainActor
    @discardableResult
    private func clearQuietNotificationIfSuppressed(_ kind: AlertKind) -> Bool {
        guard quietPeriodSuppresses(kind) else { return false }
        let identifiers = [kind.notificationIdentifier()]
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers)
        return true
    }

    private func clearSelectiveSilenceNotifications() {
        guard SelectiveAlarmSilence.isActive(defaults: silenceDefaults) else { return }
        _ = Self.markHighSoonWithdrawn(defaults: silenceDefaults)
        let ids = SelectiveAlarmSilence.notificationIdentifiers
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: ids)
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: ids)
        if let playingAlarmKind, SelectiveAlarmSilence.kinds.contains(playingAlarmKind) {
            soundPlayer?.stopPlaying()
            self.playingAlarmKind = nil
        }
    }

    private func clearNotLoopingNotifications() {
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [AlertKind.notlooping.notificationIdentifier()])
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlertKind.notlooping.notificationIdentifier()])
    }

    private func notLoopingNotificationThrottleHasExpired() -> Bool {
        guard let notLoopingLastNotificationDate else { return true }

        return Date().timeIntervalSince(notLoopingLastNotificationDate) >= TimeInterval(ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes * 60)
    }

    private func resetNotLoopingNotificationThrottle() {
        notLoopingLastNotificationDate = nil
    }

    deinit {
        if let silenceObserver { NotificationCenter.default.removeObserver(silenceObserver) }
        if let watchAlarmDelegationObserver { NotificationCenter.default.removeObserver(watchAlarmDelegationObserver) }
        if let mealQuietObserver { NotificationCenter.default.removeObserver(mealQuietObserver) }
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.missedReadingAlertChanged.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.notLoopingAlertChanged.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nightscoutEnabled.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nightscoutFollowType.rawValue)
    }
}

extension AlertManager: SensorHealthOneOffAlarmRaising {}

extension AlertManager {
    static func makeLibreWatchAlarmSettings(session: LibreWatchDirectSession, coreDataManager: CoreDataManager) -> LibreWatchAlarmSettings {
        dispatchPrecondition(condition: .onQueue(.main))
        let types = AlertTypesAccessor(coreDataManager: coreDataManager)
        let entries = AlertEntriesAccessor(coreDataManager: coreDataManager)
        let rules = LibreWatchAlarmKind.allCases.flatMap { kind -> [LibreWatchAlarmRule] in
            guard let alertKind = AlertKind(rawValue: kind.rawValue) else { return [] }
            return entries.getAllEntries(forAlertKind: alertKind, alertTypesAccessor: types).map { entry in
                LibreWatchAlarmRule(kind: kind, startMinute: Int(entry.start), value: Double(entry.value),
                    enabled: !entry.isDisabled && entry.alertType.enabled,
                    snoozeMinutes: Int(entry.alertType.snoozeperiod), allowsSnooze: entry.alertType.snooze,
                    soundEnabled: entry.alertType.soundname != "", vibrate: entry.alertType.vibrate,
                    title: alertKind.alertTitle())
            }
        }
        let snoozes = SnoozeParametersAccessor(coreDataManager: coreDataManager).getSnoozeParameters().compactMap { item -> LibreWatchAlarmSnooze? in
            guard let kind = LibreWatchAlarmKind(rawValue: Int(item.alertKind)),
                  let stamp = item.snoozeTimeStamp, item.snoozePeriodInMinutes > 0
            else { return nil }
            return LibreWatchAlarmSnooze(kind: kind, until: stamp.addingTimeInterval(Double(item.snoozePeriodInMinutes) * 60))
        }
        let previous = LibreWatchAlarmStore.settings()
        var settings = LibreWatchAlarmSettings(sessionID: session.id, sensorIdentity: session.redactedIdentity(),
            revision: previous?.revision ?? 1, generatedAt: Date(), isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
            rules: rules, snoozes: snoozes, snoozeAllUntil: UserDefaults.standard.snoozeAllAlertsUntilDate)
        settings.selectiveSilenceUntil = SelectiveAlarmSilence.until()
        if let previous, settings.sameConfiguration(as: previous) { return previous }
        settings.revision = (previous?.revision ?? 0) + 1
        LibreWatchAlarmStore.save(settings)
        return settings
    }

    @discardableResult
    static func setLibreWatchAlarmDelegation(readyRevision: UInt64?, settings: LibreWatchAlarmSettings) -> LibreWatchAlarmDelegation? {
        dispatchPrecondition(condition: .onQueue(.main))
        let delegation = readyRevision == settings.revision
            ? LibreWatchAlarmDelegation.confirmed(for: settings)
            : nil
        if LibreWatchAlarmStore.delegation() != delegation {
            LibreWatchAlarmStore.save(delegation)
            NotificationCenter.default.post(name: .libreWatchAlarmDelegationChanged, object: nil)
        }
        return delegation
    }

    static func applyLibreWatchAlarmState(_ state: LibreWatchAlarmState, session: LibreWatchDirectSession,
                                         coreDataManager: CoreDataManager, silenceDefaults: UserDefaults = .standard,
                                         now: Date = Date()) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard state.sessionID == session.id, state.sensorIdentity == session.redactedIdentity() else { return }
        if let request = state.userHighSnooze {
            MainActor.assumeIsolated {
                SelectiveAlarmSilence.applyWatchSnooze(request, at: now, defaults: silenceDefaults)
            }
        }
        let stored = SnoozeParametersAccessor(coreDataManager: coreDataManager).getSnoozeParameters()
        for snooze in state.snoozes where snooze.until > now && snooze.until <= now.addingTimeInterval(7 * 24 * 60 * 60) {
            guard let item = stored.first(where: { Int($0.alertKind) == snooze.kind.rawValue }) else { continue }
            let previous = item.snoozeTimeStamp?.addingTimeInterval(Double(item.snoozePeriodInMinutes) * 60) ?? .distantPast
            guard snooze.until > previous else { continue }
            let minutes = Int16(ceil(snooze.until.timeIntervalSince(now) / 60))
            item.snoozePeriodInMinutes = minutes
            item.snoozeTimeStamp = snooze.until.addingTimeInterval(-Double(minutes) * 60)
        }
        coreDataManager.saveChanges()
    }

    private static func watchOwnsAlarm(_ kind: AlertKind) -> Bool {
        guard let watchKind = LibreWatchAlarmKind(rawValue: kind.rawValue),
              [.watch, .releasingToPhone].contains(LibreWatchSessionStore.loadOwnership()),
              let session = LibreWatchSessionStore.loadSession(),
              UserDefaults.standard.libreSensorUID == session.sensorUID,
              UserDefaults.standard.librePatchInfo == session.patchInfo,
              let delegation = LibreWatchAlarmStore.delegation(),
              delegation.covers(watchKind),
              delegation.sessionID == session.id,
              delegation.sensorIdentity == session.redactedIdentity()
        else { return false }
        // A newer phone configuration cannot silently reclaim alarm authority while its
        // previous, explicitly acknowledged Watch delegation is still in use offline.
        return true
    }
}
