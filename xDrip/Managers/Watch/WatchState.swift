//
//  WatchState.swift
//  xdrip
//
//  Created by Paul Plant on 21/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
import UserNotifications

/// Presentation only. The phone creates periods. Either device can end one.
/// A stop wins a tie and remains stored, including across restart and reconnect.
struct DiscreetAlertPeriod: Codable, Equatable {
    let revision: UInt64
    let started: Date
    let until: Date
    private(set) var stopped = false

    static let durations = [60, 30, 120, 180]
    static let stateKey = "discreetAlertPeriod.v1"
    static let responseKey = "discreetAlertReceipt.v1"
    static let changed = Notification.Name("xdrip.discreetAlerts.changed")
    private static let preferenceKey = "discreetAlertDuration.v1"

    var valid: Bool {
        revision > 0 && started.timeIntervalSince1970.isFinite && until.timeIntervalSince1970.isFinite &&
            Self.durations.contains { abs(until.timeIntervalSince(started) - Double(60 * $0)) < 0.001 }
    }

    func active(at date: Date) -> Bool { valid && !stopped && started <= date && date < until }
    func ending() -> Self {
        var result = self
        result.stopped = true
        return result
    }
    func newer(than previous: Self?) -> Bool {
        guard valid else { return false }
        guard let previous else { return true }
        return revision > previous.revision || (!previous.stopped && self == previous.ending())
    }

    static func decode(_ value: Any?) -> Self? {
        guard let data = value as? Data, let state = try? JSONDecoder().decode(Self.self, from: data),
              state.valid else { return nil }
        return state
    }
    static func load(_ defaults: UserDefaults = .standard) -> Self? { decode(defaults.data(forKey: stateKey)) }
    static func active(at date: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        load(defaults)?.active(at: date) == true
    }

    @discardableResult
    static func receive(_ state: Self, defaults: UserDefaults = .standard) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard state.newer(than: load(defaults)), let data = try? JSONEncoder().encode(state) else { return false }
        defaults.set(data, forKey: stateKey)
        if defaults === UserDefaults.standard { NotificationCenter.default.post(name: changed, object: nil) }
        return true
    }

    @discardableResult
    static func end(_ displayed: Self, defaults: UserDefaults = .standard) -> Bool {
        guard load(defaults) == displayed else { return false }
        return receive(displayed.ending(), defaults: defaults)
    }

    static func choices(_ defaults: UserDefaults = .standard) -> [Int] {
        let last = defaults.integer(forKey: preferenceKey)
        return durations.contains(last) ? [last] + durations.filter { $0 != last } : durations
    }

    @discardableResult
    static func start(minutes: Int, at now: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        let previous = load(defaults)
        let stamp = now.timeIntervalSince1970 * 1000
        guard durations.contains(minutes), previous?.active(at: now) != true,
              previous?.revision != UInt64.max, stamp > 0, stamp < Double(UInt64.max) else { return false }
        let period = Self(revision: max(UInt64(stamp), (previous?.revision ?? 0) + 1),
                          started: now, until: now.addingTimeInterval(Double(60 * minutes)))
        guard receive(period, defaults: defaults) else { return false }
        defaults.set(minutes, forKey: preferenceKey)
        return true
    }

    func confirmed(_ defaults: UserDefaults = .standard) -> Bool {
        Self.decode(defaults.data(forKey: Self.responseKey)) == self
    }

    /// The Watch can acknowledge a period or stop it, never invent a phone start.
    @discardableResult
    static func confirm(_ response: Self, defaults: UserDefaults = .standard) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let local = load(defaults), !response.confirmed(defaults),
              response == local || response == local.ending(),
              let data = try? JSONEncoder().encode(response) else { return false }
        defaults.set(data, forKey: responseKey)
        if response != local { return receive(response, defaults: defaults) }
        if defaults === UserDefaults.standard { NotificationCenter.default.post(name: changed, object: nil) }
        return true
    }
}

/// Acknowledging a handoff grants permission to connect. Only the phone's
/// direct receiver can attest that a new, usable sample actually arrived.
struct LibrePhoneReturnCheck: Codable, Equatable {
    static let prepareKey = "libreReturnPrepare.v1"
    static let supportKey = "libreReturnSupport.v1"
    static func capability(session: UUID, revision: UInt64) -> String {
        session.uuidString + "." + String(revision)
    }

    static func supportsReturn(_ marker: String?, session: UUID?, revision: UInt64) -> Bool {
        guard let session, revision > 0 else { return false }
        return marker == capability(session: session, revision: revision)
    }
    static let proofKey = "libreReturnProof.v1"
    static let refreshKey = "libreReturnRefresh.v1"
    static let requestKey = "libreReturnRequest.v1"
    static let storageKey = "librePhoneReturnCheck.v1"
    static let warningDelay: TimeInterval = 180
    let sessionID: UUID
    let requestID: UUID
    let startedAt: Date
    private(set) var confirmedAt: Date?
    private(set) var notificationsEnabled: Bool?

    init(sessionID: UUID, requestID: UUID, startedAt: Date = Date()) {
        self.sessionID = sessionID
        self.requestID = requestID
        self.startedAt = startedAt
    }

    var warningID: String { "libreReturnWarning." + requestID.uuidString }

    func isCurrentIntent(session: UUID?, at now: Date) -> Bool {
        sessionID == session && confirmedAt == nil && (0..<20).contains(now.timeIntervalSince(startedAt))
    }

    mutating func confirm(session: UUID, frameAt: Date, acceptedAt: Date,
                          notificationsEnabled: Bool, now: Date, requestedRefresh: Bool = false) -> Bool {
        guard sessionID == session,
              confirmedAt == nil || (self.notificationsEnabled == false && notificationsEnabled) || requestedRefresh,
              frameAt > (confirmedAt ?? startedAt),
              frameAt > startedAt, abs(acceptedAt.timeIntervalSince(frameAt)) < 0.001,
              (0..<Self.warningDelay).contains(now.timeIntervalSince(frameAt)) else { return false }
        confirmedAt = frameAt
        self.notificationsEnabled = notificationsEnabled
        return true
    }

    func isFresh(at now: Date) -> Bool {
        guard let date = confirmedAt, date > startedAt else { return false }
        return (0..<Self.warningDelay).contains(now.timeIntervalSince(date))
    }

    func matchesProof(_ proof: Self, currentSession: UUID?, now: Date) -> Bool {
        guard sessionID == currentSession, proof.sessionID == sessionID, proof.requestID == requestID,
              proof.isFresh(at: now), let date = proof.confirmedAt, date > (confirmedAt ?? startedAt),
              confirmedAt == nil || (notificationsEnabled == false && proof.notificationsEnabled == true),
              proof.notificationsEnabled != nil else { return false }
        return true
    }

    static func load(defaults: UserDefaults = .standard) -> Self? {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    static func save(_ value: Self?, defaults: UserDefaults = .standard) {
        guard let value else { defaults.removeObject(forKey: storageKey); return }
        defaults.set(try? JSONEncoder().encode(value), forKey: storageKey)
    }
}

protocol WatchPayload: Codable {
    var asDictionary: [String: Any]? { get }
}

extension WatchPayload {
    var asDictionary: [String: Any]? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data, options: .allowFragments)).flatMap { $0 as? [String: Any] }
    }
}

/// A phone-authorized interval. Dates never move when it is transported or restored.
struct MealQuietPeriod: Codable, Equatable, Sendable {
    let mealID: String
    let startedAt: Date
    let until: Date
    static let maximumDuration: TimeInterval = 90 * 60

    func isActive(at date: Date) -> Bool {
        !mealID.isEmpty && startedAt.timeIntervalSince1970.isFinite &&
            until.timeIntervalSince1970.isFinite && date.timeIntervalSince1970.isFinite &&
            until > startedAt && until.timeIntervalSince(startedAt) <= Self.maximumDuration &&
            startedAt <= date && date < until
    }
}

struct MealQuietSyncState: Codable, Equatable, Sendable {
    let revision: Int
    let period: MealQuietPeriod?
}

/// Independent of alarm ownership and snooze groups; an ended meal cannot restart
/// when an older phone message arrives after a local stop or an app restart.
struct WatchMealQuietState: Codable, Equatable {
    private(set) var received: MealQuietSyncState?
    private(set) var stoppedUntil: [String: Date] = [:]
    private(set) var pendingEndIDs: Set<String> = []

    func activePeriod(at date: Date) -> MealQuietPeriod? {
        guard let period = received?.period, period.isActive(at: date),
              stoppedUntil[period.mealID] == nil else { return nil }
        return period
    }

    mutating func apply(_ candidate: MealQuietSyncState, at date: Date) {
        prune(at: date)
        guard candidate.revision >= 0, candidate.revision > (received?.revision ?? -1) else { return }
        if let prior = received?.period, prior != candidate.period {
            // A period's dates are immutable, even if a later packet claims otherwise.
            if let changed = candidate.period, changed.mealID == prior.mealID {
                stoppedUntil[prior.mealID] = max(prior.until, changed.until)
                pendingEndIDs.insert(prior.mealID)
            } else if prior.until > date {
                stoppedUntil[prior.mealID] = prior.until
            }
        }
        received = candidate
        pendingEndIDs = pendingEndIDs.filter { $0 == candidate.period?.mealID }
        if let period = candidate.period, !period.isActive(at: date) { stop(at: date) }
    }

    mutating func stop(at date: Date) {
        prune(at: date)
        guard let period = received?.period, period.until.timeIntervalSince1970.isFinite,
              period.until > date else { return }
        stoppedUntil[period.mealID] = max(stoppedUntil[period.mealID] ?? period.until, period.until)
        pendingEndIDs.insert(period.mealID)
    }

    mutating func prune(at date: Date) {
        stoppedUntil = stoppedUntil.filter { $0.value > date }
        pendingEndIDs = pendingEndIDs.filter { stoppedUntil[$0] != nil }
    }

    mutating func observeReadingGap(previouslyMeasuredAt: Date?, at date: Date) {
        guard activePeriod(at: date) != nil, let previouslyMeasuredAt,
              !previouslyMeasuredAt.timeIntervalSince1970.isFinite ||
                date.timeIntervalSince(previouslyMeasuredAt) > 180 else { return }
        stop(at: date)
    }

    mutating func refreshLocalBasis(glucose: Double?, measuredAt: Date?,
        settings: LibreWatchAlarmSettings?, at date: Date) {
        prune(at: date)
        if activePeriod(at: date) != nil,
           !Self.localBasisIsSafe(glucose: glucose, measuredAt: measuredAt, settings: settings, at: date) {
            stop(at: date)
        }
    }

    /// Watch has no phone forecast engine. Its own existing measured-low, urgent-high,
    /// rule and direct-reading freshness checks can only stop an authorized period.
    static func localBasisIsSafe(glucose: Double?, measuredAt: Date?,
        settings: LibreWatchAlarmSettings?, at date: Date, calendar: Calendar = .current) -> Bool {
        guard date.timeIntervalSince1970.isFinite,
              let settings, let glucose, glucose.isFinite, glucose > 0,
              let measuredAt, measuredAt.timeIntervalSince1970.isFinite,
              measuredAt <= date.addingTimeInterval(20), date.timeIntervalSince(measuredAt) <= 180,
              let low = settings.rule(for: .low, at: date, calendar: calendar), low.enabled,
              let high = settings.rule(for: .high, at: date, calendar: calendar), high.enabled,
              let urgent = settings.rule(for: .veryHigh, at: date, calendar: calendar), urgent.enabled,
              [low.value, high.value, urgent.value].allSatisfy({ $0.isFinite && (20...600).contains($0) }),
              low.value < high.value, urgent.value > high.value,
              glucose >= 3.9 / ConstantsBloodGlucose.mgDlToMmoll else { return false }
        let value = glucose.bgValueRounded(mgDl: settings.isMgDl)
        return value > low.value.bgValueRounded(mgDl: settings.isMgDl) &&
            value < urgent.value.bgValueRounded(mgDl: settings.isMgDl)
    }

    func suppresses(_ kind: LibreWatchAlarmKind, at date: Date) -> Bool {
        kind == .high && activePeriod(at: date) != nil
    }
}

/// Atomic storage and readback precede enabling suppression. A missing/corrupt file
/// restores no quiet interval; existing alarm and treatment stores remain separate.
enum WatchMealQuietStore {
    private static let storageFaultKey = "watchMealQuietStorageFailed.v1"
    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch-meal-quiet-v1.json")
    }
    static func storageIsHealthy(defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: storageFaultKey)
    }
    static func load(from url: URL = fileURL, defaults: UserDefaults = .standard) -> WatchMealQuietState {
        guard FileManager.default.fileExists(atPath: url.path) else { return WatchMealQuietState() }
        guard let data = try? Data(contentsOf: url),
              var value = try? JSONDecoder().decode(WatchMealQuietState.self, from: data) else {
            defaults.set(true, forKey: storageFaultKey)
            return WatchMealQuietState()
        }
        if !storageIsHealthy(defaults: defaults) { value.stop(at: Date()) }
        return value
    }
    static func save(_ state: WatchMealQuietState, to url: URL = fileURL,
                     defaults: UserDefaults = .standard) throws {
        do {
            // Fence before the write so process termination during a Stop cannot
            // restore the previous active document as suppression permission.
            defaults.set(true, forKey: storageFaultKey)
            guard defaults.synchronize() else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(state)
            try data.write(to: url, options: .atomic)
            let handle = try FileHandle(forWritingTo: url)
            try handle.synchronize()
            try handle.close()
            guard try Data(contentsOf: url) == data else { throw CocoaError(.fileWriteUnknown) }
            defaults.set(false, forKey: storageFaultKey)
            _ = defaults.synchronize()
        } catch {
            // Keep the prior revision on disk, but never restore its permission to
            // suppress after an unsuccessful local stop or other state update.
            defaults.set(true, forKey: storageFaultKey)
            throw error
        }
    }
}

/// current status data used to manage watch views
struct WatchStatus: WatchPayload {
    var generatedAt: Double = Date().timeIntervalSince1970
    var isMgDl: Bool = true
    var urgentLowLimitInMgDl: Double = 60
    var lowLimitInMgDl: Double = 80
    var highLimitInMgDl: Double = 170
    var urgentHighLimitInMgDl: Double = 250
    var activeSensorDescription: String?
    var sensorAgeInMinutes: Double = 0
    /// Absolute origin lets the Watch render age/countdown without polling the phone.
    var sensorStartedAt: Double?
    var sensorMaxAgeInMinutes: Double = 0
    var preferSensorCountdown: Bool = false
    var sensorNoiseStateRawValue: Int?
    var isMaster: Bool = true
    var followerDataSourceTypeRawValue: Int = 0
    var followerBackgroundKeepAliveTypeRawValue: Int = 0
    var followerConnectionStatusRawValue: String?
    var timeStampOfLastFollowerConnection: Double?
    var secondsUntilFollowerDisconnectWarning: Int?
    var timeStampOfLastHeartBeat: Double?
    var secondsUntilHeartBeatDisconnectWarning: Int?
    var keepAliveIsDisabled: Bool = false

    var aidStatus: AIDStatus?
    var libreAlarmSettings: LibreWatchAlarmSettings?
    var mealQuietState: MealQuietSyncState?
    var therapyMetrics: TherapyMetricsSnapshot? = nil
}

/// current BG chart data used to manage watch views
struct WatchBgReadings: WatchPayload {
    var generatedAt: Double = Date().timeIntervalSince1970
    var hoursIncluded: Double = 12
    var bgReadingValues: [Double] = []
    var bgReadingDatesAsDouble: [Double] = []
    var slopeOrdinal: Int = 1
    var deltaValueInUserUnit: Double = 0
}

/// One redraw of the Watch gauge. Never mix bounds from opposite sides of the
/// seven-minute freshness cutoff. Only the marker is limited to the visual scale.
struct WatchGlucoseGauge {
    let range: ClosedRange<Double>
    let marker: Double

    init?(glucose: Double?, measuredAt: Date?, at now: Date,
          urgentLow: Double, low: Double, high: Double, urgentHigh: Double,
          source: ComplicationReadingSource = .phone) {
        guard let glucose, glucose.isFinite, glucose > 0, let measuredAt,
              source.showsColor(measuredAt: measuredAt, at: now),
              urgentLow > 0, urgentLow <= low, low < high, high <= urgentHigh,
              urgentHigh <= ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValueLimit else { return nil }

        var lower = low
        var upper = high
        if glucose <= urgentLow {
            lower = ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue
        } else if glucose <= low {
            lower = urgentLow
        }
        if glucose >= urgentHigh {
            upper = ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue
        } else if glucose >= high {
            upper = urgentHigh
        }
        guard lower < upper else { return nil }
        range = lower...upper
        marker = min(upper, max(lower, glucose))
    }
}

/// Compact AGP background data for the Watch main chart.
///
/// AGP is generated on iOS because the phone has Core Data access. The Watch only receives
/// minute-of-day percentile points, then maps them locally onto the current chart window.
/// Keeping the payload independent of chart width avoids stale endpoint redraws when the user
/// changes the visible hours.
struct WatchAGP: WatchPayload {
    var generatedAt: Double = Date().timeIntervalSince1970
    var requestID: Double = 0
    var visibleStartDateAsDouble: Double = 0
    var visibleEndDateAsDouble: Double = 0
    var dayCount: Int = 0
    var minuteOfDayValues: [Int] = []
    var p5Values: [Double] = []
    var p25Values: [Double] = []
    var medianValues: [Double] = []
    var p75Values: [Double] = []
    var p95Values: [Double] = []
}

/// Actual alert schedules from iPhone; chart colours are deliberately not inputs.
enum LibreWatchAlarmKind: Int, Codable, CaseIterable {
    case veryLow = 0, low = 1, high = 2, veryHigh = 3, missed = 4

    /// On iPhone pausing Low never disables Very Low. This direction matters:
    /// repeat throttles and pre-migration receipts still use the full severity group.
    var manualPauseTargets: [Self] {
        self == .low ? [.low] : snoozeGroup
    }

    var snoozeGroup: [Self] {
        switch self {
        case .veryLow, .low: return [.veryLow, .low]
        case .veryHigh, .high: return [.veryHigh, .high]
        case .missed: return [.missed]
        }
    }
}

struct LibreWatchAlarmRule: Codable, Equatable {
    let kind: LibreWatchAlarmKind
    let startMinute: Int
    let value: Double
    let enabled: Bool
    let snoozeMinutes: Int
    let allowsSnooze: Bool
    let soundEnabled: Bool
    let vibrate: Bool
    let title: String

    /// Only the foreground presentation delegate may request an extra tap. A
    /// system sound already has its own haptic. Diskret does not cancel vibration.
    func requestsForegroundTap(active: Bool) -> Bool {
        active && vibrate && !soundEnabled && kind != .missed
    }
}

struct LibreWatchAlarmSnooze: Codable, Equatable {
    let kind: LibreWatchAlarmKind
    let until: Date
}

/// The same scope is shown before a shared pause on either device.
enum AlarmPauseScope {
    // Describe the action in prose. An alarm title on its own means a current
    // extra condition, e.g. a rapid rise that actually accompanies Very High.
    static let group = "Fælles pause omfatter høj, meget høj, højt om lidt, hurtige stigninger og fald, kalibrering, lavt batteri og manglende Loop."
    static let urgentLow = "Pauser både Meget lav og Lav."
    static let low = "Pauser kun Lav. Meget lav fortsætter."
}

/// Elapsed time alone is not delivery evidence. The test ID and its delivery date
/// must both match. Only a separate, explicit user answer can attest to a tap.
enum AlarmProbeDelivery: Equatable {
    case scheduled, unverified, delivered

    static func status(due: Date, now: Date, deliveredAt: Date?) -> Self {
        guard now >= due else { return .scheduled }
        guard let deliveredAt, deliveredAt >= due.addingTimeInterval(-1),
              deliveredAt <= now else { return .unverified }
        return .delivered
    }

    var message: String {
        switch self {
        case .scheduled: return "Prøven er planlagt."
        case .unverified: return "Levering kunne ikke bekræftes."
        case .delivered: return "Prøven blev leveret."
        }
    }

    /// One wake-up after the due time. Recheck when returning to the foreground.
    /// Ignore invalid/stale deadlines after a clock change or an old test.
    static func check(identifier: String, deadline: Double) async -> Self? {
        let due = Date(timeIntervalSince1970: deadline)
        let remaining = due.timeIntervalSinceNow
        guard deadline > 0, (-3600...16).contains(remaining) else { return nil }
        if remaining > -0.5 {
            do {
                try await Task.sleep(nanoseconds: UInt64((remaining + 0.5) * 1e9))
            } catch { return nil }
        }
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
        let latest = delivered.filter { $0.request.identifier == identifier }.map(\.date).max()
        return status(due: due, now: Date(), deliveredAt: latest)
    }
}

/// This request deliberately carries no live alarm identifiers, snooze action,
/// sensor, reading or measurement. It can be exercised before taking over Libre.
enum LibreWatchAlarmTest {
    static let identifier = "libreWatchLocalDeliveryTest.v1"
    static let delay: TimeInterval = 15

    static func request(sound: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Test · Direkte på ur"
        content.body = "Kun en prøve. Mærkede du et prik?"
        if sound { content.sound = .default }
        return UNNotificationRequest(identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
    }
}

struct LibreWatchAlarmAutomaticThrottle: Codable, Equatable {
    let kind: LibreWatchAlarmKind
    let readingID: UUID
    let until: Date

    func blocks(_ next: LibreWatchAlarmKind, at now: Date, presenting: UUID? = nil) -> Bool {
        guard until > now, kind.snoozeGroup.contains(next) else { return false }
        if kind == next && presenting == readingID { return false }
        return !(kind == .low && next == .veryLow || kind == .high && next == .veryHigh)
    }
}

/// Explicit user action, separate from the automatic repeat throttle in `snoozes`.
/// The original identity and deadline travel with the existing persisted alarm state.
struct LibreWatchUserHighSnooze: Codable, Equatable {
    let id: UUID
    let requestedAt: Date
    let until: Date

    var hasValidInterval: Bool {
        requestedAt.timeIntervalSince1970.isFinite && until.timeIntervalSince1970.isFinite &&
            until > requestedAt && until.timeIntervalSince(requestedAt) <= 7 * 24 * 60 * 60
    }
}

struct LibreWatchAlarmSettings: Codable, Equatable {
    let sessionID: UUID
    let sensorIdentity: String
    var revision: UInt64
    var generatedAt: Date
    let isMgDl: Bool
    let rules: [LibreWatchAlarmRule]
    var snoozes: [LibreWatchAlarmSnooze]
    let snoozeAllUntil: Date?
    /// Separate from user snoozes: ending Lydløs must not undo a Watch snooze.
    var selectiveSilenceUntil: Date? = nil
    // Absent in older settings. Never encode a delivery receipt as a user pause.
    var automaticThrottles: [LibreWatchAlarmAutomaticThrottle]? = nil

    // 4423 interprets a .low in the legacy list as a pause of BOTH Low and Very Low.
    // Send an independent Low deadline. An old Watch may repeat Low, but will not
    // inadvertently silence Very Low. A new Watch also accepts the old list format.
    var individualLowUntil: Date? = nil
    var individualHighUntil: Date? = nil
    // A replay receipt is never an active snooze. The previous acknowledgement
    // may have been lost before the user ended this pause on the phone.
    var endedWatchPauses: [LibreWatchAlarmSnooze]? = nil

    mutating func separateIndividualLow() {
        for pause in snoozes where pause.kind == .low {
            individualLowUntil = max(individualLowUntil ?? .distantPast, pause.until)
        }
        snoozes.removeAll { $0.kind == .low }
    }

    mutating func separateIndividualHigh() {
        for pause in snoozes where pause.kind == .high {
            individualHighUntil = max(individualHighUntil ?? .distantPast, pause.until)
        }
        snoozes.removeAll { $0.kind == .high }
    }

    var userPauses: [LibreWatchAlarmSnooze] {
        var result = snoozes
        if let individualLowUntil { result.append(.init(kind: .low, until: individualLowUntil)) }
        if let individualHighUntil { result.append(.init(kind: .high, until: individualHighUntil)) }
        return result
    }

    static let selectivelySilencedKinds: [LibreWatchAlarmKind] = [.high, .veryHigh]

    func selectivelySuppresses(_ kind: LibreWatchAlarmKind, at date: Date) -> Bool {
        Self.selectivelySilencedKinds.contains(kind) &&
            (selectiveSilenceUntil ?? .distantPast) > date
    }

    func matches(_ session: LibreWatchDirectSession) -> Bool {
        sessionID == session.id && sensorIdentity == session.redactedIdentity() &&
            revision > 0 && rules.allSatisfy {
                (0..<1440).contains($0.startMinute) && $0.value.isFinite &&
                    (!$0.enabled || $0.value > 0) && $0.snoozeMinutes >= 0
            }
    }

    func sameConfiguration(as other: Self, ignoringDuplicateSnoozes: Bool = false,
                           ignoringHighSnoozes: Bool = false) -> Bool {
        let ownSnoozes = ignoringHighSnoozes ? snoozes.filter { !Self.selectivelySilencedKinds.contains($0.kind) } : snoozes
        let otherSnoozes = ignoringHighSnoozes ? other.snoozes.filter { !Self.selectivelySilencedKinds.contains($0.kind) } : other.snoozes
        return sessionID == other.sessionID && sensorIdentity == other.sensorIdentity &&
            isMgDl == other.isMgDl && rules == other.rules &&
            (ownSnoozes == otherSnoozes || (ignoringDuplicateSnoozes &&
                ownSnoozes.allSatisfy { otherSnoozes.contains($0) } &&
                otherSnoozes.allSatisfy { ownSnoozes.contains($0) })) &&
            (ignoringHighSnoozes || individualHighUntil == other.individualHighUntil) &&
            individualLowUntil == other.individualLowUntil && snoozeAllUntil == other.snoozeAllUntil &&
            selectiveSilenceUntil == other.selectiveSilenceUntil &&
            (automaticThrottles ?? []) == (other.automaticThrottles ?? [])
    }

    /// Lydløs alone must not invalidate an in-flight low. Every other setting,
    /// current authority, rule and reading is still checked by the caller.
    func matchesPendingGlucoseSettings(_ submitted: Self, kind: LibreWatchAlarmKind, at now: Date) -> Bool {
        if self == submitted { return true }
        // Receipt sync may advance the revision during an escalation. Recheck
        // applicable receipts at delivery, with all user settings still in force.
        if (automaticThrottles ?? []) != (submitted.automaticThrottles ?? []) {
            var comparable = self
            comparable.automaticThrottles = submitted.automaticThrottles
            if comparable.sameConfiguration(as: submitted, ignoringDuplicateSnoozes: true) { return true }
            return comparable.matchesPendingGlucoseSettings(submitted, kind: kind, at: now)
        }
        guard kind == .low || kind == .veryLow else { return false }
        // A Low-only change (including the legacy representation) cannot invalidate
        // a queued Very Low. Keep every other check, including the current lease.
        if kind == .veryLow, individualLowUntil != submitted.individualLowUntil ||
            snoozes.filter({ $0.kind == .low }) != submitted.snoozes.filter({ $0.kind == .low }) {
            var current = self
            var previous = submitted
            current.individualLowUntil = nil
            previous.individualLowUntil = nil
            current.snoozes.removeAll { $0.kind == .low }
            previous.snoozes.removeAll { $0.kind == .low }
            return current.sameConfiguration(as: previous, ignoringDuplicateSnoozes: true) ||
                current.matchesPendingGlucoseSettings(previous, kind: kind, at: now)
        }
        // A user high snooze changes both the selective pause and high-group snoozes.
        // Neither changes an in-flight low; low/missed snoozes and all other inputs still match.
        let ignoresHighSnoozes = selectiveSilenceUntil != submitted.selectiveSilenceUntil ||
            (selectiveSilenceUntil ?? .distantPast) > now
        // A pending merge can duplicate unchanged snoozes. Confirming a known
        // Lydløs pause changes its revision, not the effective low-alarm settings.
        if (selectiveSilenceUntil != nil ||
            (revision == submitted.revision && generatedAt == submitted.generatedAt)),
           sameConfiguration(as: submitted, ignoringDuplicateSnoozes: true,
                             ignoringHighSnoozes: ignoresHighSnoozes) { return true }
        guard selectiveSilenceUntil != submitted.selectiveSilenceUntil else { return false }
        var withoutSilenceChange = self
        withoutSilenceChange.selectiveSilenceUntil = submitted.selectiveSilenceUntil
        // Pending configuration combines both arrays. Apart from high-group changes during
        // selective silence, only identical duplicates may be ignored here.
        return withoutSilenceChange.sameConfiguration(as: submitted, ignoringDuplicateSnoozes: true,
                                                      ignoringHighSnoozes: ignoresHighSnoozes)
    }

    func readinessRevision(notificationsAuthorized: Bool) -> UInt64? {
        notificationsAuthorized || !rules.contains(where: \.enabled) ? revision : nil
    }

    func rule(for kind: LibreWatchAlarmKind, at date: Date, calendar: Calendar = .current) -> LibreWatchAlarmRule? {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let schedule = rules.filter { $0.kind == kind }.sorted { $0.startMinute < $1.startMinute }
        return schedule.last(where: { $0.startMinute <= minute }) ?? schedule.last
    }
}

struct LibreWatchAlarmDelegation: Codable, Equatable {
    let sessionID: UUID
    let sensorIdentity: String
    let settingsRevision: UInt64
    var enabledKinds: [LibreWatchAlarmKind]? = nil
    /// Keep the acknowledged configuration with its authority. A newer offered revision
    /// may overtake its reply; the Watch can still install this exact committed pair.
    var confirmedSettings: LibreWatchAlarmSettings? = nil

    static func confirmed(for settings: LibreWatchAlarmSettings) -> Self {
        Self(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity,
            settingsRevision: settings.revision,
            enabledKinds: LibreWatchAlarmKind.allCases.filter { kind in
                settings.rules.contains { $0.kind == kind && $0.enabled }
            }, confirmedSettings: settings)
    }

    func covers(_ kind: LibreWatchAlarmKind) -> Bool {
        enabledKinds?.contains(kind) == true
    }

    func matches(_ settings: LibreWatchAlarmSettings) -> Bool {
        sessionID == settings.sessionID && sensorIdentity == settings.sensorIdentity &&
            settingsRevision == settings.revision && enabledKinds == Self.confirmed(for: settings).enabledKinds
    }
}

/// Watch-only negotiation state. Persist the active pair atomically; a candidate must not
/// remove the last working alarm configuration while its acknowledgement is in flight.
struct LibreWatchAlarmConfiguration: Codable, Equatable {
    private(set) var settings: LibreWatchAlarmSettings?
    private(set) var delegation: LibreWatchAlarmDelegation?
    private(set) var pendingSettings: LibreWatchAlarmSettings?
    private var authorityRevision: UInt64?

    init(settings: LibreWatchAlarmSettings? = nil, delegation: LibreWatchAlarmDelegation? = nil) {
        self.settings = settings
        self.delegation = delegation
        authorityRevision = delegation?.settingsRevision
    }

    var offeredSettings: LibreWatchAlarmSettings? { pendingSettings ?? settings }

    @discardableResult
    mutating func propose(_ candidate: LibreWatchAlarmSettings, session: LibreWatchDirectSession) -> Bool {
        guard candidate.matches(session) else { return false }
        if settings?.sessionID != candidate.sessionID || settings?.sensorIdentity != candidate.sensorIdentity {
            self = Self(settings: candidate)
            return true
        }
        guard candidate.revision >= (offeredSettings?.revision ?? 0) else { return false }
        if candidate.revision == offeredSettings?.revision {
            return candidate == offeredSettings
        }
        if let settings, delegation?.matches(settings) == true {
            pendingSettings = candidate
        } else {
            settings = candidate
            pendingSettings = nil
        }
        return true
    }

    @discardableResult
    mutating func confirm(_ candidate: LibreWatchAlarmDelegation?, session: LibreWatchDirectSession) -> Bool {
        guard offeredSettings?.matches(session) == true else { return false }
        guard let candidate else {
            authorityRevision = max(authorityRevision ?? 0, offeredSettings?.revision ?? 0)
            delegation = nil
            if let pendingSettings { settings = pendingSettings; self.pendingSettings = nil }
            return true
        }
        guard candidate.sessionID == session.id, candidate.sensorIdentity == session.redactedIdentity(),
              candidate.settingsRevision >= (authorityRevision ?? delegation?.settingsRevision ?? 0),
              candidate.confirmedSettings.map({ $0.matches(session) && candidate.matches($0) }) ?? true
        else { return false }
        let matchingSettings = [candidate.confirmedSettings, pendingSettings, settings]
            .compactMap { $0 }.first { $0.matches(session) && candidate.matches($0) }
        guard let matchingSettings else { return false }
        settings = matchingSettings
        delegation = candidate
        authorityRevision = candidate.settingsRevision
        if (pendingSettings?.revision ?? 0) <= matchingSettings.revision { pendingSettings = nil }
        return true
    }

    /// Snooze is conservative during negotiation: receiving a later suppression takes
    /// effect immediately; removing it requires confirmation of the new configuration.
    var effectiveSettings: LibreWatchAlarmSettings? {
        guard let settings, let pendingSettings else { return settings }
        return LibreWatchAlarmSettings(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity,
            revision: settings.revision, generatedAt: settings.generatedAt, isMgDl: settings.isMgDl,
            rules: settings.rules, snoozes: settings.snoozes + pendingSettings.snoozes,
            snoozeAllUntil: [settings.snoozeAllUntil, pendingSettings.snoozeAllUntil].compactMap { $0 }.max(),
            selectiveSilenceUntil: [settings.selectiveSilenceUntil, pendingSettings.selectiveSilenceUntil]
                .compactMap { $0 }.max(),
            automaticThrottles: settings.automaticThrottles == nil ? pendingSettings.automaticThrottles :
                (settings.automaticThrottles ?? []) + (pendingSettings.automaticThrottles ?? []),
            individualLowUntil: [settings.individualLowUntil, pendingSettings.individualLowUntil].compactMap { $0 }.max(),
            individualHighUntil: [settings.individualHighUntil, pendingSettings.individualHighUntil].compactMap { $0 }.max(),
            endedWatchPauses: settings.endedWatchPauses)
    }
}

struct LibreWatchAlarmState: Codable, Equatable {
    var sessionID: UUID?
    var sensorIdentity: String?
    var lastReadingID: UUID?
    var lastReadingAt: Date?
    // Keep an episode across fresh, consecutive samples, even when the automatic
    // repeat throttle suppresses a second notification. No glucose value is stored.
    struct Episode: Codable, Equatable {
        let id: UUID
        let rule: LibreWatchAlarmRule
    }
    private(set) var episode: Episode?
    // Notification actions can relaunch the Watch app. Persist the pause generations
    // alongside the episode, retaining zero as the default for older saved states.
    private(set) var mealQuietGeneration: UInt64?
    private(set) var selectiveSilenceGeneration: UInt64?
    var snoozes: [LibreWatchAlarmSnooze] = []
    var scheduledMissedID: String?
    var scheduledMissedAt: Date?
    /// The immutable interval submitted to UNUserNotificationCenter. Unlike
    /// nextTriggerDate(), it does not move when the pending request is inspected later.
    var scheduledMissedInterval: TimeInterval?
    var scheduledMissedConfirmed: Bool?
    var automaticThrottle: LibreWatchAlarmAutomaticThrottle?
    private(set) var otherThrottles: [LibreWatchAlarmAutomaticThrottle]?

    var automaticThrottles: [LibreWatchAlarmAutomaticThrottle] {
        [automaticThrottle].compactMap { $0 } + (otherThrottles ?? [])
    }

    // 4423 emitted identical pairs for both Low and Very Low actions. Without
    // an explicit scope those are indistinguishable. Keep Low, never infer an
    // urgent pause. A standalone urgent pause or distinct deadline is unambiguous.
    private(set) var hasIndependentLowPauses: Bool?

    var userSnoozes: [LibreWatchAlarmSnooze] {
        var manual = snoozes
        // Migrate old automatic receipts before resolving any ambiguous manual pair.
        if otherThrottles == nil, let receipt = automaticThrottle, receipt.kind != .missed,
           receipt.kind.snoozeGroup.allSatisfy({ kind in
               snoozes.contains { $0.kind == kind && $0.until == receipt.until }
           }) {
            manual.removeAll { receipt.kind.snoozeGroup.contains($0.kind) && $0.until == receipt.until }
        }
        if hasIndependentLowPauses != true, let ordinary = manual.first(where: { $0.kind == .low }) {
            manual.removeAll { $0.kind == .veryLow && $0.until == ordinary.until }
        }
        return manual
    }
    /// Optional for legacy states. Replay must not be mistaken for a new user action.
    var userHighSnooze: LibreWatchUserHighSnooze?
    var ownershipStartedAt: Date?
    /// Persist before requesting feedback so wrist wakes and process restarts cannot repeat it.
    var readinessFeedbackOwnershipStartedAt: Date?

    /// An alarm baseline is not a glucose reading. It survives restart/wrist wakes and
    /// covers a takeover that never produces its first packet without fabricating an ID/value.
    mutating func beginWatchOwnership(at date: Date) {
        if ownershipStartedAt == nil { ownershipStartedAt = date }
    }

    mutating func endWatchOwnership() {
        ownershipStartedAt = nil
        invalidateEpisode()
    }

    mutating func invalidateEpisode() { episode = nil }

    mutating func beganMealQuiet() {
        mealQuietGeneration = (mealQuietGeneration ?? 0) &+ 1
        if episode?.rule.kind == .high { invalidateEpisode() }
    }

    mutating func beganSelectiveSilence() {
        selectiveSilenceGeneration = (selectiveSilenceGeneration ?? 0) &+ 1
        if let episode, LibreWatchAlarmSettings.selectivelySilencedKinds.contains(episode.rule.kind) {
            invalidateEpisode()
        }
    }

    mutating func claimTakeoverReadinessFeedback(_ readiness: LibreWatchAlarmReadiness) -> Bool {
        guard readiness.status == .readyScheduled, let ownershipStartedAt,
              readinessFeedbackOwnershipStartedAt != ownershipStartedAt else { return false }
        readinessFeedbackOwnershipStartedAt = ownershipStartedAt
        return true
    }

    var missedReadingBaseline: Date? {
        [lastReadingAt, ownershipStartedAt].compactMap { $0 }.max()
    }

    func missedNotificationIdentifier(settings: LibreWatchAlarmSettings) -> String? {
        guard let baseline = missedReadingBaseline else { return nil }
        let snoozedUntil = snoozedUntil(.missed, settings: settings).timeIntervalSince1970
        let snoozeAllUntil = settings.snoozeAllUntil?.timeIntervalSince1970 ?? 0
        return "libreWatchAlarm.missed.\(settings.sessionID.uuidString).\(baseline.timeIntervalSince1970).\(settings.revision).\(snoozedUntil).\(snoozeAllUntil)"
    }

    mutating func clearMissedNotification() {
        scheduledMissedID = nil
        scheduledMissedAt = nil
        scheduledMissedInterval = nil
        scheduledMissedConfirmed = nil
    }

    mutating func use(_ settings: LibreWatchAlarmSettings) {
        guard sessionID != settings.sessionID || sensorIdentity != settings.sensorIdentity else { return }
        self = Self(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity)
    }

    func snoozedUntil(_ kind: LibreWatchAlarmKind, settings: LibreWatchAlarmSettings) -> Date {
        // The Watch's explicit high action stores both thresholds. A phone
        // High on its own must not suppress Very High after the shared pause ends.
        (userSnoozes + settings.userPauses).filter {
            $0.kind == kind || ($0.kind == .veryLow && kind == .low) || ($0.kind == .veryHigh && kind == .high)
        }.map(\.until).max() ?? .distantPast
    }

    private func throttled(_ kind: LibreWatchAlarmKind, settings: LibreWatchAlarmSettings,
                           at date: Date, presenting: UUID? = nil) -> Bool {
        (automaticThrottles + (settings.automaticThrottles ?? [])).contains {
            $0.blocks(kind, at: date, presenting: presenting)
        }
    }

    mutating func snooze(_ kind: LibreWatchAlarmKind, until: Date) {
        if let episode, kind.manualPauseTargets.contains(episode.rule.kind) { invalidateEpisode() }
        // Explicit snooze must invalidate even an equal/shorter automatic expiry.
        snoozes = userSnoozes
        let remaining = automaticThrottles.filter { !kind.manualPauseTargets.contains($0.kind) }
        automaticThrottle = remaining.first
        otherThrottles = Array(remaining.dropFirst())
        // Store only the selected low threshold. Very Low covers Low at
        // evaluation time without creating an extra independent Low deadline.
        if kind == .low || kind == .veryLow { hasIndependentLowPauses = true }
        for item in kind == .veryLow ? [kind] : kind.manualPauseTargets {
            let previous = snoozes.first(where: { $0.kind == item })?.until ?? .distantPast
            snoozes.removeAll { $0.kind == item }
            snoozes.append(LibreWatchAlarmSnooze(kind: item, until: max(previous, until)))
        }
    }

    /// Only the explicit notification action calls this; alarm delivery uses the throttle below.
    mutating func snoozeFromUser(_ kind: LibreWatchAlarmKind, until: Date, at date: Date) {
        guard date.timeIntervalSince1970.isFinite, until.timeIntervalSince1970.isFinite,
              until >= date, until.timeIntervalSince(date) <= 7 * 24 * 60 * 60 else { return }
        snooze(kind, until: until)
        guard (kind == .high || kind == .veryHigh), until > date else { return }
        let effectiveExpiry = snoozes.filter { kind.snoozeGroup.contains($0.kind) }.map(\.until).max() ?? until
        userHighSnooze = LibreWatchUserHighSnooze(id: UUID(), requestedAt: date, until: effectiveExpiry)
    }

    mutating func recordAutomaticThrottle(_ kind: LibreWatchAlarmKind, readingID: UUID, until: Date) {
        snoozes = userSnoozes
        otherThrottles = automaticThrottles.filter { !kind.snoozeGroup.contains($0.kind) }
        automaticThrottle = LibreWatchAlarmAutomaticThrottle(kind: kind, readingID: readingID, until: until)
    }

    mutating func acknowledgePhoneSnoozes(_ settings: LibreWatchAlarmSettings) {
        guard sessionID == settings.sessionID, sensorIdentity == settings.sensorIdentity else { return }
        // Once the phone has stored an equal/later expiry it becomes authoritative again.
        // A subsequent explicit phone Unsnooze must not be hidden by an old local overlay.
        snoozes = userSnoozes
        snoozes.removeAll { local in
            settings.endedWatchPauses?.contains(local) == true ||
                settings.userPauses.contains { $0.kind == local.kind && $0.until >= local.until }
        }
    }

    func glucoseNotificationIsCurrent(
        readingID: UUID, rule: LibreWatchAlarmRule, submittedSettings: LibreWatchAlarmSettings,
        currentSettings: LibreWatchAlarmSettings?, delegation: LibreWatchAlarmDelegation?,
        watchOwnsSensor: Bool, notificationsAuthorized: Bool, now: Date
    ) -> Bool {
        guard watchOwnsSensor, notificationsAuthorized,
              let currentSettings, currentSettings.matchesPendingGlucoseSettings(submittedSettings, kind: rule.kind, at: now),
              delegation?.matches(currentSettings) == true,
              sessionID == currentSettings.sessionID, sensorIdentity == currentSettings.sensorIdentity,
              lastReadingID == readingID, let lastReadingAt, now.timeIntervalSince(lastReadingAt) <= 180,
              (currentSettings.snoozeAllUntil ?? .distantPast) <= now,
              !currentSettings.selectivelySuppresses(rule.kind, at: now),
              snoozedUntil(rule.kind, settings: currentSettings) <= now,
              !throttled(rule.kind, settings: currentSettings, at: now),
              currentSettings.rule(for: rule.kind, at: now) == rule
        else { return false }
        return rule.enabled
    }

    /// Do not re-alert a confirmed, already-due notification simply because the user dismissed
    /// it. Recover a crash between persisting intent and OS acceptance, or a missing future item.
    func shouldRestoreMissingMissedNotification(at now: Date) -> Bool {
        scheduledMissedID != nil &&
            (scheduledMissedConfirmed != true || (scheduledMissedAt ?? .distantPast) > now)
    }

    /// Match the representation written to notification userInfo. Converting between
    /// Date's reference epoch and Unix seconds can round a fractional timestamp.
    /// Compare finite Unix seconds on both sides, without accepting a stale baseline.
    func matchesMissedNotificationBaseline(_ baseline: Date?) -> Bool {
        guard let baseline, let expected = missedReadingBaseline else { return false }
        let receivedSeconds = baseline.timeIntervalSince1970
        let expectedSeconds = expected.timeIntervalSince1970
        return receivedSeconds.isFinite && expectedSeconds.isFinite && receivedSeconds == expectedSeconds
    }

    func notificationMayBePresented(
        kind: LibreWatchAlarmKind, notificationSessionID: String, notificationReadingID: UUID?,
        settings: LibreWatchAlarmSettings?, delegation: LibreWatchAlarmDelegation?,
        watchOwnsSensor: Bool, notificationsAuthorized: Bool, at date: Date,
        notificationMissedBaseline: Date? = nil, snoozingEpisode: UUID? = nil
    ) -> Bool {
        guard watchOwnsSensor, notificationsAuthorized, let settings,
              notificationSessionID == settings.sessionID.uuidString,
              sessionID == settings.sessionID, sensorIdentity == settings.sensorIdentity,
              delegation?.matches(settings) == true,
              (settings.snoozeAllUntil ?? .distantPast) <= date,
              !settings.selectivelySuppresses(kind, at: date),
              settings.rule(for: kind, at: date)?.enabled == true
        else { return false }
        if kind == .missed {
            // New first-packet watchdogs carry a baseline, never a fabricated reading ID.
            if let notificationMissedBaseline {
                guard matchesMissedNotificationBaseline(notificationMissedBaseline) else { return false }
            } else {
                guard let notificationReadingID, notificationReadingID == lastReadingID else { return false }
            }
        } else if let snoozingEpisode {
            guard let episode, episode.id == snoozingEpisode, episode.rule.kind == kind,
                  settings.rule(for: kind, at: date) == episode.rule,
                  let notificationReadingID,
                  notificationReadingID == lastReadingID || automaticThrottles.contains(where: {
                      $0.kind == kind && $0.readingID == notificationReadingID
                  }) else { return false }
        } else {
            guard let notificationReadingID, notificationReadingID == lastReadingID else { return false }
        }
        if kind != .missed {
            guard let lastReadingAt, date.timeIntervalSince(lastReadingAt) <= 180 else { return false }
        }
        guard snoozedUntil(kind, settings: settings) <= date,
              !throttled(kind, settings: settings, at: date, presenting: notificationReadingID) else { return false }
        // Missing-reading alarms deliberately retain the old measurement timestamp.
        // Only this exact glucose notification may pass its own automatic throttle.
        return true
    }

    /// Use the same directional pause scope as iPhone. Reject stale actions
    /// before touching any snoozes, including notifications from an older app.
    mutating func snoozeNotification(
        kind: LibreWatchAlarmKind, session: String, reading: UUID?, episodeID: UUID?,
        identifier: String, baseline: Date?, settings: LibreWatchAlarmSettings,
        delegation: LibreWatchAlarmDelegation?, watchOwnsSensor: Bool,
        notificationsAuthorized: Bool, at now: Date
    ) -> Bool {
        if kind == .missed {
            guard baseline != nil, identifier == missedNotificationIdentifier(settings: settings),
                  identifier == scheduledMissedID, scheduledMissedConfirmed == true,
                  let scheduledMissedAt, scheduledMissedAt <= now else { return false }
        } else {
            guard episodeID != nil, let lastReadingAt, lastReadingAt <= now.addingTimeInterval(20) else { return false }
        }
        guard notificationMayBePresented(kind: kind, notificationSessionID: session, notificationReadingID: reading,
                  settings: settings, delegation: delegation, watchOwnsSensor: watchOwnsSensor,
                  notificationsAuthorized: notificationsAuthorized, at: now,
                  notificationMissedBaseline: baseline, snoozingEpisode: episodeID),
              let rule = settings.rule(for: kind, at: now), rule.allowsSnooze,
              (1...10080).contains(rule.snoozeMinutes) else { return false }
        snoozeFromUser(kind, until: now.addingTimeInterval(Double(rule.snoozeMinutes) * 60), at: now)
        return true
    }

    /// Called only for an accepted *new direct* reading, never for graph/backfill updates.
    mutating func accept(
        id: UUID, measuredAt: Date, glucose: Double,
        settings: LibreWatchAlarmSettings, delegation: LibreWatchAlarmDelegation?,
        watchOwnsSensor: Bool, now: Date, calendar: Calendar = .current
    ) -> LibreWatchAlarmRule? {
        guard watchOwnsSensor, delegation?.matches(settings) == true,
              sessionID == settings.sessionID, sensorIdentity == settings.sensorIdentity,
              glucose.isFinite, glucose > 0,
              measuredAt <= now.addingTimeInterval(20), now.timeIntervalSince(measuredAt) <= 180,
              lastReadingID != id, measuredAt > (lastReadingAt ?? .distantPast)
        else { return nil }
        let active = candidate(glucose: glucose, settings: settings, now: now, calendar: calendar,
                               ignoringAutomaticThrottle: true)
        if let active {
            if episode?.rule != active || now.timeIntervalSince(lastReadingAt ?? .distantPast) > 180 {
                episode = Episode(id: id, rule: active)
            }
        } else {
            invalidateEpisode()
        }
        lastReadingID = id
        lastReadingAt = measuredAt
        return candidate(glucose: glucose, settings: settings, now: now, calendar: calendar)
    }

    /// Re-evaluate the *already accepted* newest reading when an earlier add finishes.
    func candidate(glucose: Double, settings: LibreWatchAlarmSettings, now: Date,
                   calendar: Calendar = .current, ignoringAutomaticThrottle: Bool = false) -> LibreWatchAlarmRule? {
        guard (settings.snoozeAllUntil ?? .distantPast) <= now else { return nil }

        for kind: LibreWatchAlarmKind in [.veryLow, .low, .veryHigh, .high] {
            guard !settings.selectivelySuppresses(kind, at: now),
                  snoozedUntil(kind, settings: settings) <= now,
                  ignoringAutomaticThrottle || !throttled(kind, settings: settings, at: now),
                  let rule = settings.rule(for: kind, at: now, calendar: calendar), rule.enabled
            else { continue }
            let value = glucose.bgValueRounded(mgDl: settings.isMgDl)
            let threshold = rule.value.bgValueRounded(mgDl: settings.isMgDl)
            let needed = kind == .veryLow || kind == .low ? value < threshold : value > threshold
            if needed { return rule }
        }
        return nil
    }

    /// One system-scheduled deadline; no background timer is needed to detect missing readings.
    func nextMissedAlarm(
        settings: LibreWatchAlarmSettings, delegation: LibreWatchAlarmDelegation?,
        watchOwnsSensor: Bool, now: Date, calendar: Calendar = .current
    ) -> (date: Date, rule: LibreWatchAlarmRule)? {
        guard watchOwnsSensor, delegation?.matches(settings) == true,
              sessionID == settings.sessionID, sensorIdentity == settings.sensorIdentity,
              let baseline = missedReadingBaseline
        else { return nil }
        let rules = settings.rules.filter { $0.kind == .missed }.sorted { $0.startMinute < $1.startMinute }
        guard !rules.isEmpty else { return nil }
        // A multi-day pause may outlast both today and tomorrow.
        let earliest = max(now, snoozedUntil(.missed, settings: settings), settings.snoozeAllUntil ?? .distantPast)
        let startOfDay = calendar.startOfDay(for: earliest)
        for day in 0...1 {
            guard let dayStart = calendar.date(byAdding: .day, value: day, to: startOfDay),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart)
            else { continue }
            for (index, rule) in rules.enumerated() where rule.enabled {
                let start = calendar.date(byAdding: .minute, value: rule.startMinute, to: dayStart)!
                let end = index + 1 < rules.count
                    ? calendar.date(byAdding: .minute, value: rules[index + 1].startMinute, to: dayStart)!
                    : nextDay
                let due = [now, start, baseline.addingTimeInterval(rule.value * 60),
                           snoozedUntil(.missed, settings: settings), settings.snoozeAllUntil ?? .distantPast].max()!
                if due < end { return (due, rule) }
            }
        }
        return nil
    }
}

/// Serialize adds to the system. Only an accepted newer reading can replace
/// the waiting slot. A normal reading clears it without reusing the old ID.
struct WatchGlucoseDeliveryQueue {
    struct Candidate {
        let id: UUID
        let glucose: Double
        let measuredAt: Date
        let settings: LibreWatchAlarmSettings
        let rule: LibreWatchAlarmRule
        let quietGeneration: UInt64
        let silenceGeneration: UInt64
    }

    private(set) var submitting: UUID?
    private(set) var waiting: Candidate?
    private var awaitingPermission: Candidate?

    // A cold launch can receive a new direct reading before the permission reply.
    // Keep only the newest candidate in memory. A normal reading clears it.
    mutating func holdForPermission(_ candidate: Candidate?) {
        awaitingPermission = candidate
    }

    mutating func takeAfterPermission() -> Candidate? {
        defer { awaitingPermission = nil }
        return awaitingPermission
    }

    mutating func enqueue(_ candidate: Candidate?) -> Candidate? {
        guard submitting == nil else {
            if candidate?.id != submitting { waiting = candidate }
            return nil
        }
        submitting = candidate?.id
        return candidate
    }

    mutating func finished(_ id: UUID) -> Candidate? {
        guard submitting == id else { return nil }
        submitting = nil
        defer { waiting = nil }
        return waiting
    }

    mutating func cancel() { self = Self() }
}

/// Read-only evidence from the notification center. A pending request is not delivery evidence.
struct LibreWatchAlarmPendingRequest: Equatable {
    let identifier: String
    let kind: LibreWatchAlarmKind?
    let sessionID: String?
    let baseline: Date?
    let triggerInterval: TimeInterval?
    let repeats: Bool
}

/// One candidate replacement. Keep the last confirmed deadline in the persisted
/// state until the notification center returns this exact request. Never treat a
/// successful add as proof of delivery.
struct LibreWatchMissedDeadline {
    static let retryDelays: [UInt64] = [1, 4]
    let identifier: String
    let sessionID: UUID
    let baseline: Date
    let date: Date
    let interval: TimeInterval
    let rule: LibreWatchAlarmRule

    /// An older fallback can fire in the foreground after a rejected replacement.
    /// It is a chance to retry the current deadline, never evidence of a current gap.
    func needsReplacement(whenPresenting requestID: String, baseline previous: Date?,
                          state: LibreWatchAlarmState, at now: Date) -> Bool {
        requestID == state.scheduledMissedID && requestID != identifier &&
            (!state.matchesMissedNotificationBaseline(previous) || date.timeIntervalSince(now) > 1)
    }

    init?(state: LibreWatchAlarmState, configuration: LibreWatchAlarmConfiguration,
          watchOwnsSensor: Bool, authorized: Bool, now: Date) {
        guard authorized, let settings = configuration.effectiveSettings,
              let missed = state.nextMissedAlarm(settings: settings, delegation: configuration.delegation,
                  watchOwnsSensor: watchOwnsSensor, now: now),
              let identifier = state.missedNotificationIdentifier(settings: settings),
              let baseline = state.missedReadingBaseline else { return nil }
        self.identifier = identifier
        self.sessionID = settings.sessionID
        self.baseline = baseline
        self.date = missed.date
        self.interval = max(1, missed.date.timeIntervalSince(now))
        self.rule = missed.rule
    }

    func matches(_ request: LibreWatchAlarmPendingRequest?, submittedInterval: TimeInterval) -> Bool {
        guard let request, request.identifier == identifier, request.kind == .missed,
              request.sessionID == sessionID.uuidString,
              request.baseline?.timeIntervalSince1970 == baseline.timeIntervalSince1970,
              !request.repeats, let triggerInterval = request.triggerInterval else { return false }
        return triggerInterval > 0 && submittedInterval > 0 && abs(triggerInterval - submittedInterval) <= 0.001
    }

    /// Also used when recovering an add after a late callback. A request that
    /// already fired is never reissued merely because it left the pending queue.
    func confirm(_ request: LibreWatchAlarmPendingRequest?, delivered: Bool,
                 state: inout LibreWatchAlarmState, configuration: LibreWatchAlarmConfiguration,
                 watchOwnsSensor: Bool, authorized: Bool, now: Date) -> Bool {
        guard let current = Self(state: state, configuration: configuration,
                  watchOwnsSensor: watchOwnsSensor, authorized: authorized, now: now),
              current.identifier == identifier, current.rule == rule,
              abs(current.date.timeIntervalSince(max(date, now))) <= 1,
              !delivered || date <= now, matches(request, submittedInterval: interval) else { return false }
        state.scheduledMissedID = identifier
        state.scheduledMissedAt = date
        state.scheduledMissedInterval = interval
        state.scheduledMissedConfirmed = true
        return true
    }
}

/// An asynchronous observation cannot authorize feedback for a changed takeover or deadline.
struct LibreWatchAlarmReadinessQuery {
    let generation: UInt64
    let state: LibreWatchAlarmState
    let configuration: LibreWatchAlarmConfiguration

    func isCurrent(generation: UInt64, state: LibreWatchAlarmState,
                   configuration: LibreWatchAlarmConfiguration, watchOwnsSensor: Bool) -> Bool {
        watchOwnsSensor && self.generation == generation && self.state == state && self.configuration == configuration
    }
}

/// The latest notification-settings request is the only one allowed to change
/// alarm authorization or the pending missed-reading notification.
struct LibreWatchAlarmPermissionRefresh {
    /// Full authorization is required to hand off. Provisional permission can
    /// still carry an existing best-effort alert while the phone takes over.
    static func canTakeOver(known: Bool, fullyAuthorized: Bool, alertsEnabled: Bool) -> Bool {
        known && fullyAuthorized && alertsEnabled
    }

    enum Effect: Equatable {
        case ignored, cancelScheduled, reconcileScheduled
    }

    private(set) var generation: UInt64 = 0
    private(set) var notificationsAuthorized = false
    private(set) var readinessKnown = false

    mutating func begin(takeover: Bool = false) -> UInt64 {
        generation &+= 1
        if takeover { readinessKnown = false }
        return generation
    }

    mutating func accept(generation: UInt64, authorized: Bool) -> Effect {
        guard self.generation == generation else { return .ignored }
        notificationsAuthorized = authorized
        readinessKnown = true
        return authorized ? .reconcileScheduled : .cancelScheduled
    }
}

struct LibreWatchAlarmReadiness: Equatable {
    enum Status: String {
        case inactive, settingsMissing, settingsPending, authorityMissing, missedRuleDisabled, snoozed
        case checkingPermissions, notificationsDenied, alertsDisabled, soundsDisabled
        case checkingSchedule, notScheduled, readyScheduled
    }

    let status: Status
    let missedMinutes: Double?

    var warning: String? {
        switch status {
        case .inactive, .readyScheduled: return nil
        case .settingsMissing: return "Watch-alarm: mangler aktuelle iPhone-indstillinger."
        case .settingsPending: return "Watch-alarm: afventer bekræftede indstillinger."
        case .authorityMissing: return "Watch-alarm: alarmansvaret på uret er ikke bekræftet."
        case .missedRuleDisabled: return "Alarm for manglende måling er slået fra."
        case .snoozed: return "Alarm for manglende måling er snoozet."
        case .checkingPermissions: return "Watch-alarm: kontrollerer notifikationstilladelser."
        case .notificationsDenied: return "Watch-alarm: notifikationer er ikke fuldt tilladt."
        case .alertsDisabled: return "Watch-alarm: visning af notifikationer er slået fra."
        case .soundsDisabled: return "Watch-alarm: lydtilladelse mangler."
        case .checkingSchedule: return "Watch-alarm: kontrollerer planlægningen."
        case .notScheduled: return "Alarm for manglende måling er ikke bekræftet planlagt."
        }
    }

    static func evaluate(
        state: LibreWatchAlarmState, configuration: LibreWatchAlarmConfiguration,
        watchOwnsSensor: Bool, permissionsKnown: Bool, notificationsFullyAuthorized: Bool,
        alertsEnabled: Bool, soundsEnabled: Bool, pendingQueryCompleted: Bool,
        pendingRequest: LibreWatchAlarmPendingRequest?, at now: Date
    ) -> Self {
        let settings = configuration.effectiveSettings
        let rule = settings?.rule(for: .missed, at: now)
        func result(_ status: Status) -> Self { Self(status: status, missedMinutes: rule?.value) }
        guard watchOwnsSensor else { return result(.inactive) }
        guard let settings, state.sessionID == settings.sessionID,
              state.sensorIdentity == settings.sensorIdentity else { return result(.settingsMissing) }
        guard configuration.pendingSettings == nil else { return result(.settingsPending) }
        guard let rule, rule.enabled else { return result(.missedRuleDisabled) }
        guard configuration.delegation?.matches(settings) == true,
              configuration.delegation?.covers(.missed) == true else { return result(.authorityMissing) }
        guard (settings.snoozeAllUntil ?? .distantPast) <= now,
              state.snoozedUntil(.missed, settings: settings) <= now else { return result(.snoozed) }
        guard permissionsKnown else { return result(.checkingPermissions) }
        guard notificationsFullyAuthorized else { return result(.notificationsDenied) }
        guard alertsEnabled else { return result(.alertsDisabled) }
        guard !rule.soundEnabled || soundsEnabled else { return result(.soundsDisabled) }
        guard let identifier = state.scheduledMissedID,
              identifier == state.missedNotificationIdentifier(settings: settings),
              let scheduledAt = state.scheduledMissedAt else { return result(.notScheduled) }
        guard state.scheduledMissedConfirmed == true, pendingQueryCompleted else { return result(.checkingSchedule) }
        guard let pendingRequest, pendingRequest.identifier == identifier,
              pendingRequest.kind == .missed, pendingRequest.sessionID == settings.sessionID.uuidString,
              state.matchesMissedNotificationBaseline(pendingRequest.baseline), !pendingRequest.repeats,
              scheduledAt > now,
              let expected = state.nextMissedAlarm(settings: settings, delegation: configuration.delegation,
                  watchOwnsSensor: true, now: now),
              abs(expected.date.timeIntervalSince(scheduledAt)) <= 1
        else { return result(.notScheduled) }
        // Old persisted state does not contain the submitted interval. Its queued
        // request may still fire, but cannot be verified until the next reading
        // creates a request with complete evidence.
        guard let submittedInterval = state.scheduledMissedInterval else { return result(.checkingSchedule) }
        guard let triggerInterval = pendingRequest.triggerInterval,
              submittedInterval.isFinite, triggerInterval.isFinite,
              submittedInterval > 0, triggerInterval > 0,
              abs(triggerInterval - submittedInterval) <= 0.001
        else { return result(.notScheduled) }
        return result(.readyScheduled)
    }
}

enum LibreWatchAlarmStore {
    private static let settingsKey = "libreWatchAlarmSettings.v1"
    private static let stateKey = "libreWatchAlarmState.v1"
    private static let delegationKey = "libreWatchAlarmDelegation.v1"
    private static let configurationKey = "libreWatchAlarmConfiguration.v1"

    static func configuration(defaults: UserDefaults = .standard) -> LibreWatchAlarmConfiguration {
        decode(LibreWatchAlarmConfiguration.self, key: configurationKey, defaults: defaults) ??
            LibreWatchAlarmConfiguration(settings: settings(defaults: defaults), delegation: delegation(defaults: defaults))
    }

    static func save(_ configuration: LibreWatchAlarmConfiguration, defaults: UserDefaults = .standard) {
        encode(configuration, key: configurationKey, defaults: defaults)
    }

    static func settings(defaults: UserDefaults = .standard) -> LibreWatchAlarmSettings? {
        decode(LibreWatchAlarmSettings.self, key: settingsKey, defaults: defaults)
    }
    static func state(defaults: UserDefaults = .standard) -> LibreWatchAlarmState {
        decode(LibreWatchAlarmState.self, key: stateKey, defaults: defaults) ?? LibreWatchAlarmState()
    }
    static func delegation(defaults: UserDefaults = .standard) -> LibreWatchAlarmDelegation? {
        decode(LibreWatchAlarmDelegation.self, key: delegationKey, defaults: defaults)
    }
    static func save(_ settings: LibreWatchAlarmSettings, defaults: UserDefaults = .standard) {
        encode(settings, key: settingsKey, defaults: defaults)
    }
    static func save(_ state: LibreWatchAlarmState, defaults: UserDefaults = .standard) {
        encode(state, key: stateKey, defaults: defaults)
    }
    static func save(_ delegation: LibreWatchAlarmDelegation?, defaults: UserDefaults = .standard) {
        if let delegation { encode(delegation, key: delegationKey, defaults: defaults) }
        else { defaults.removeObject(forKey: delegationKey) }
    }
    static func clearSession(defaults: UserDefaults = .standard) {
        [settingsKey, stateKey, delegationKey, configurationKey].forEach { defaults.removeObject(forKey: $0) }
    }
    private static func decode<T: Decodable>(_ type: T.Type, key: String, defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    private static func encode<T: Encodable>(_ value: T, key: String, defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

extension Notification.Name {
    static let libreWatchAlarmDelegationChanged = Notification.Name("libreWatchAlarmDelegationChanged")
}
