//
//  RootHomeState.swift
//  xdrip
//
//  Created by Paul Plant on 11/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreData
import Foundation
import SwiftUI

// MARK: - Presentation State

/// Cache just the displayed meal. A calculator and its insulin entry never survive here.
struct RootHomeRepeatMeal {
    struct Key: Equatable {
        let halfHour: Int
        let calendar: Calendar
        let treatments: Int
        let metadata: UInt
        let source: String

        init(now: Date, calendar: Calendar, treatments: Int, metadata: UInt, source: String) {
            let day = calendar.startOfDay(for: now)
            halfHour = Int(day.addingTimeInterval(floor(now.timeIntervalSince(day) / 1800) * 1800).timeIntervalSince1970)
            self.calendar = calendar
            self.treatments = treatments
            self.metadata = metadata
            self.source = source
        }
    }

    private(set) var key: Key?
    private(set) var meal: YesterdayMealShortcut?

    mutating func refresh(for next: Key, load: () -> YesterdayMealShortcut?) {
        guard key != next else { return }
        key = next
        meal = load()
    }

    /// Prefer the usual time-of-day choice. Fall back to an eligible named
    /// shortcut if there is no ranked match in the existing meal cache.
    @MainActor static func candidate(in model: PenDoseCalculatorViewModel, at now: Date) -> YesterdayMealShortcut? {
        guard model.storageGateState == .ready else { return nil }
        model.refreshYesterdayMeal(now: now)
        return ([model.rankedHomeMeal(at: now), model.yesterdayMeal].compactMap { $0 } + model.suggestedMeals).first {
            MealPlanMetadata.displayName($0.mealName) != nil && $0.originalMealUUID?.isEmpty == false &&
                !$0.objectID.isTemporaryID && $0.kind != .fast && $0.grams > 0 && $0.grams <= 500
        }
    }

    /// Reopen the exact saved entry via the diary's validation path. This restores
    /// its ingredients, never a linked bolus. A stale selection opens no draft.
    @MainActor static func prepare(_ displayed: YesterdayMealShortcut, in model: PenDoseCalculatorViewModel,
                                   core: CoreDataManager, at now: Date) -> Bool {
        guard !displayed.objectID.isTemporaryID, let entry = TreatmentEntryAccessor(coreDataManager: core)
            .getTreatment(objectID: displayed.objectID) else { return false }
        return model.useHomeMeal(displayed, entry: entry, now: now)
    }
}

/// Home-only formatting. Shared readings and therapy payloads keep their existing representation.
enum RootHomeNumberFormatting {
    static func glucose(_ valueMgdl: Double, isMgDl: Bool, locale: Locale = .current) -> String {
        GlucoseReportFormatting.number(valueMgdl.mgDlToMmol(mgDl: isMgDl),
            decimalPlaces: isMgDl ? 0 : 1, locale: locale)
    }

    /// Localize an already calculated display value without changing HIGH/LOW or error markers.
    static func glucoseText(_ text: String, isMgDl: Bool, locale: Locale = .current) -> String {
        guard let value = Double(text), value.isFinite else { return text }
        let number = GlucoseReportFormatting.number(value, decimalPlaces: isMgDl ? 0 : 1, locale: locale)
        return text.hasPrefix("+") ? "+" + number : number
    }

    static func number(_ value: Double, maximumFractionDigits: Int, locale: Locale = .current) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(0...maximumFractionDigits))
            .grouping(.never))
    }

    static func therapyMetric(_ metric: TherapyMetricState, isIOB: Bool, at date: Date) -> String {
        "\(metric.number(isIOB: isIOB, at: date)) \(isIOB ? Texts_HomeView.insulinUnit : "g")"
    }
}

/// Complete presentation state for the SwiftUI home screen.
///
/// The values are independent of any individual view and can be shared by portrait and landscape.
struct RootHomeState {
    var offersSensorSetup = false

    static func canOfferSensorSetup(local: Bool, hasReadings: Bool, hasSensor: Bool, configured: Bool) -> Bool {
        local && !hasReadings && !hasSensor && !configured
    }


    var glucose = RootHomeGlucoseState()
    var pump = RootHomePumpState()
    var loop = RootHomeLoopState()
    var statistics = RootHomeStatisticsState()
    var sensor = RootHomeSensorState()
    var sensorNoise = RootHomeSensorNoiseState()
    var dataSource = RootHomeDataSourceState()
    var visibility = RootHomeVisibilityState()
    var controls = RootHomeControlsState()
    var isScreenLocked = false
    var usesScreenLockNightLayout = false
    var chartRevision = 0
    var chartResetToNowRevision = 0

}

/// Formatted glucose value, age and delta shown by portrait and landscape Home views.
struct RootHomeGlucoseState {
    var statusMessage: String?
    static var emptyPeriod: Self { Self(statusMessage: "Ingen målinger i perioden", valueText: "") }
    static var invalidTime: Self { Self(statusMessage: "Kontrollér tidspunkt", valueText: "") }

    // One pass over matching pairs, including partially loaded or unsorted windows.
    static func latestVisible(dates: [Date], values: [Double], start: Date, end: Date) -> (date: Date, valueInMgDl: Double)? {
        var latest: (date: Date, valueInMgDl: Double)?
        for (date, value) in zip(dates, values) where value.isFinite && value > 0 && date >= start && date <= end {
            if let current = latest, current.date >= date { continue }
            latest = (date, value)
        }
        return latest
    }

    /// Display only. Home and Devices flag the same last reading as out of date.
    static func isStale(_ reading: Date, now: Date = .now) -> Bool {
        reading > now || reading < now.addingTimeInterval(-60 * 11)
    }

    var currentReading: GlucoseForecastSample?
    var valueText = "---"
    var valueColor = ConstantsAppColors.disabledText
    var valueHasStrikethrough = false
    var minutesText = ""
    var minutesAgoText = ""
    var minutesColor = ConstantsAppColors.primaryText
    var deltaText = ""
    var deltaUnitText = ""
    var deltaColor = ConstantsAppColors.primaryText
}

/// Pump metrics displayed beside the current glucose reading.
struct RootHomePumpState {
    var basal = RootHomeMetricState(title: "Basal", value: "-")
    var reservoir = RootHomeMetricState(title: Texts_HomeView.pumpReservoir, value: "-")
    var battery = RootHomeMetricState(title: Texts_HomeView.pumpBattery, value: "-")
    // A missing site-change date means there is no CAGE row to display.
    var cage: RootHomeMetricState? = nil
    var isHistorical = false
}

/// Loop status and optional uploader-battery presentation.
struct RootHomeLoopState {
    var iob = RootHomeMetricState(title: "IOB", value: "- \(Texts_HomeView.insulinUnit)")
    var cob = RootHomeMetricState(title: "COB", value: "- g")
    var showsCOB = true
    var showsIOB = true
    var showsAIDStatus = true
    var therapyMetrics: TherapyMetricsSnapshot? = nil
    var statusTitle = "-"
    // Carry the shared symbol into the Home strip, landscape and night-lock views without string lookups.
    var statusSymbol: AIDStatusSymbol?
    var statusColor = ConstantsAppColors.secondaryText
    var statusTimeAgo = ""
    var showsStatusTimeAgo = false
    var showsActivityIndicator = false
    var showsUploaderBattery = false
    var uploaderBatterySystemImage = "battery.75"
    var uploaderBatteryColor = ConstantsAppColors.primaryText
    var isHistorical = false
}

// we removed the original easter egg during the SwiftUI migration, but users asked for it back.
// let's bring back the sunglasses and Christmas present, with a few more seasonal surprises.
/// a little surprise when all available readings are in range
enum RootHomeStatisticsEasterEgg: String, CaseIterable {
    case sunglasses = "😎"
    case newYear = "🥳"
    case halloween = "🎃"
    case christmas = "🎁"
}

/// checks when we can show the easter egg and which emoji to use
enum RootHomeStatisticsEasterEggPolicy {
    static func easterEgg(low: Double, inRange: Double, high: Double, days: Int,
                           now: Date, calendar: Calendar,
                           enabled: Bool = ConstantsStatistics.showInRangeEasterEgg,
                           minimumHour: Double = ConstantsStatistics.minimumHoursInDayBeforeShowingEasterEgg) -> RootHomeStatisticsEasterEgg? {
        // use the exact values, as a rounded 100% can still include a few readings outside the range
        guard enabled, low == 0, high == 0, inRange.isFinite, inRange > 0 else { return nil }

        // Today waits until 16:00 local time, even on days when the clocks change. Longer periods don't need to wait.
        let components = calendar.dateComponents([.hour, .minute, .second], from: now)
        let hour = Double(components.hour ?? 0) + Double(components.minute ?? 0) / 60 + Double(components.second ?? 0) / 3600
        guard days > 0 || hour >= minimumHour else { return nil }
        return seasonalEasterEgg(now: now, calendar: calendar)
    }

    /// use today's date for the seasonal surprise, regardless of the selected statistics period
    static func seasonalEasterEgg(now: Date, calendar: Calendar) -> RootHomeStatisticsEasterEgg {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let date = gregorian.dateComponents([.month, .day], from: now)
        if date.month == 1 && date.day == 1 { return .newYear }
        if date.month == 10 && date.day == 31 { return .halloween }
        if date.month == 12, let day = date.day, (23...31).contains(day) { return .christmas }
        return .sunglasses
    }
}

/// keeps track of the settings and local day used when we requested the statistics
struct RootHomeStatisticsContext: Equatable {
    let days: Int
    let range: Int
    let lowLimit: Double
    let highLimit: Double
    let isMgDl: Bool
    let day: Date?
    let timeZone: String

    init(days: Int, range: Int, lowLimit: Double, highLimit: Double, isMgDl: Bool,
         now: Date, calendar: Calendar) {
        self.days = days
        self.range = range
        self.lowLimit = lowLimit
        self.highLimit = highLimit
        self.isMgDl = isMgDl
        // only Today needs a new calculation when we cross midnight
        day = days == 0 ? calendar.startOfDay(for: now) : nil
        timeZone = calendar.timeZone.identifier
    }
}

/// Calculated statistics and their loading state for the selected period.
struct RootHomeStatisticsState {
    var low = RootHomeMetricState(title: Texts_Common.lowStatistics, value: "-")
    var inRange = RootHomeMetricState(title: UserDefaults.standard.timeInRangeType.title, value: "-")
    var high = RootHomeMetricState(title: Texts_Common.highStatistics, value: "-")
    /// Exact values retained for pie geometry. Display text uses the jointly allocated integers.
    var lowPercentage = 0.0
    var inRangePercentage = 0.0
    var highPercentage = 0.0
    var average = RootHomeMetricState(title: Texts_Common.averageStatistics, value: "-")
    var gmi = RootHomeMetricState(title: Texts_Common.statisticsGMI, value: "-")
    var cv = RootHomeMetricState(title: Texts_Common.cvStatistics, value: "-")
    var lowLimitText = ""
    var highLimitText = ""
    var showsActivityIndicator = false
    var easterEgg: RootHomeStatisticsEasterEgg?
}

/// Picker values and labels for the selected statistics calculation period.
enum RootHomeStatisticsPeriod {
    static let options = [0, 1, 7, 30, 90]

    static func title(for days: Int) -> String {
        switch days {
        case 0:
            return Texts_Common.today
        case 1:
            return "1 \(Texts_Common.day)"
        default:
            return "\(days) \(Texts_Common.days)"
        }
    }
}

/// Active sensor lifetime presentation.
struct RootHomeSensorState {
    var title = ""
    var currentAge = ""
    var maxAge = ""
    var currentAgeColor = ConstantsAppColors.primaryText
    var progressColor = ConstantsAppColors.disabledText
    var progress: Double = 0
    var countsDown = false
}

/// Current sensor-noise indicator for fresh master-mode readings.
struct RootHomeSensorNoiseState {
    var showsIndicator = false
    var indicatorColor = ConstantsAppColors.secondaryText
    var indicatorAccessibilityLabel = ""
}

/// Current data-source description and connection indicators.
struct RootHomeDataSourceState {
    var title = ""
    var dexcomConnectionMode: DexcomConnectionMode?
    var detail = ""
    var detailColor = ConstantsAppColors.secondaryText
    var detailSystemImage: String?
    var detailSystemImageColor = ConstantsAppColors.secondaryText
    var detailSystemImageAccessibilityLabel = ""
    var showsConnectionIcon = false
    var connectionColor = ConstantsAppColors.urgent
    var showsKeepAliveIcon = false
    var keepAliveSystemImage = "antenna.radiowaves.left.and.right"
    var keepAliveColor = ConstantsAppColors.secondaryText
}

/// Controls which optional Home sections are included in the current layout.
struct RootHomeVisibilityState {
    var showsPump = false
    var showsLoop = false
    var showsMiniChart = false
    var showsStatistics = false
    var showsSensor = false
    var showsDataSource = false
    var showsClock = false

    mutating func presentSensorSetup() {
        // With no readings, an empty chart overview and "0% in range" imply data we do not have.
        showsStatistics = false
        showsMiniChart = false
        showsDataSource = false
    }
}

/// Values used by Home controls which are not part of the clinical status sections.
struct RootHomeControlsState {
    var statisticsDays = UserDefaults.standard.daysToUseStatistics
    var clockText = ""
    var sensorButtonEnabled = UserDefaults.standard.isMaster
    var postProcessingSystemImage = "dial.medium"
    var postProcessingEnabled = false
    var snoozeSystemImage = "speaker.wave.2"
    var alarmPauses: [RootHomeAlarmPause] = []
}

/// Read-only presentation of the active snooze expiries. Keep underlying individual
/// expiries so Home can reveal them again when a shorter group pause ends.
struct RootHomeAlarmPause: Equatable {
    enum Scope: Equatable {
        case all, selective, individual(AlertKind)
    }
    let scope: Scope
    let until: Date

    static func visible(_ pauses: [Self], at now: Date) -> [Self] {
        let active = pauses.filter { $0.until > now }
        if let all = active.first(where: { $0.scope == .all }) { return [all] }
        let group = active.first { $0.scope == .selective }
        return active.filter { pause in
            guard let group, case .individual(let kind) = pause.scope else { return true }
            return !SelectiveAlarmSilence.kinds.contains(kind) || pause.until > group.until
        }
    }

    /// Include narrower pauses which will continue after an all-alarms pause.
    static func summary(_ pauses: [Self], at now: Date) -> [Self] {
        let active = visible(pauses, at: now)
        guard let all = active.first, all.scope == .all else { return active }
        return [all] + visible(pauses, at: all.until)
    }

    static func read(from alertManager: AlertManager?, now: Date = Date()) -> [Self] {
        guard let alertManager else { return [] }
        var result: [Self] = []
        if let until = UserDefaults.standard.snoozeAllAlertsUntilDate, until > now {
            result.append(Self(scope: .all, until: until))
        }
        let groupUntil = SelectiveAlarmSilence.until()
        for kind in AlertKind.visibleAlertKinds(for: UserDefaults.standard.cgmTransmitterType)
            where kind.supportsSnooze() {
            if let until = alertManager.getSnoozeParameters(alertKind: kind)
                .activeSnoozeUntil(at: now, clearExpired: false), until > now {
                result.append(Self(scope: .individual(kind), until: until))
            }
        }
        if let until = groupUntil, until > now {
            result.append(Self(scope: .selective, until: until))
        }
        return result
    }
}

/// One title, value and color used by the compact Home metric views.
struct RootHomeMetricState: Identifiable {
    var title: String
    var value: String
    var valueColor = ConstantsAppColors.primaryText
    /// Home only: a briefly retained value while its local inputs are being refreshed.
    var lastCalculatedAt: Date? = nil

    var id: String {
        title
    }
}

/// Keeps a recent, explicitly labelled Home value through a short local input refresh.
/// The clinical snapshot remains unavailable and is never reused by alerts or companion views.
struct RootHomeLocalMetricPresentation {
    static let maximumRetainedAge: TimeInterval = 60

    private var confirmed: TherapyMetricState?
    private var sourceSignature: String?

    mutating func reset() {
        confirmed = nil
        sourceSignature = nil
    }

    mutating func display(_ current: TherapyMetricState, in metric: RootHomeMetricState,
                          sourceSignature: String, isIOB: Bool, at date: Date) -> RootHomeMetricState {
        var result = metric
        result.value = RootHomeNumberFormatting.therapyMetric(current, isIOB: isIOB, at: date)
        result.valueColor = ConstantsAppColors.primaryText
        result.lastCalculatedAt = nil

        guard current.source == .local else {
            confirmed = nil
            self.sourceSignature = nil
            return result
        }
        if current.reason == nil, current.value(at: date) != nil {
            confirmed = current
            self.sourceSignature = sourceSignature
            return result
        }
        if current.reason == .readFailed, self.sourceSignature == sourceSignature,
           let confirmed,
           (0..<Self.maximumRetainedAge).contains(date.timeIntervalSince(confirmed.referenceDate)),
           confirmed.value(at: date) != nil {
            result.value = RootHomeNumberFormatting.therapyMetric(confirmed, isIOB: isIOB, at: confirmed.referenceDate)
            result.valueColor = ConstantsAppColors.secondaryText
            result.lastCalculatedAt = confirmed.referenceDate
            return result
        }
        // A changed source, expired value, or definitive unavailable state must not revive an
        // earlier estimate during a later refresh.
        confirmed = nil
        self.sourceSignature = nil
        return result
    }
}

/// A Home-only pair of validated local values. The underlying therapy snapshot remains strict;
/// this saved drawing is never supplied to forecasts, Watch, alarms or treatment calculations.
struct RootHomeTherapyRefreshPresentation {
    struct Confirmed {
        let iob: RootHomeMetricState
        let cob: RootHomeMetricState
        let showsIOB: Bool
        let showsCOB: Bool
        let iobIsLocal: Bool
        let cobIsLocal: Bool
        let treatments: [TherapyTreatment]
        let settings: TherapyModelSettings
        let sourceSignature: String
        let nonHealthRevision: Int
        let calculatedAt: Date
    }

    private(set) var confirmed: Confirmed?
    private var heldKey: String?

    mutating func record(iob: RootHomeMetricState, cob: RootHomeMetricState,
                         showsIOB: Bool, showsCOB: Bool, iobIsLocal: Bool, cobIsLocal: Bool,
                         treatments: [TherapyTreatment], settings: TherapyModelSettings,
                         sourceSignature: String, nonHealthRevision: Int, at date: Date) {
        confirmed = Confirmed(iob: iob, cob: cob, showsIOB: showsIOB, showsCOB: showsCOB,
            iobIsLocal: iobIsLocal, cobIsLocal: cobIsLocal, treatments: treatments, settings: settings,
            sourceSignature: sourceSignature, nonHealthRevision: nonHealthRevision, calculatedAt: date)
        heldKey = nil
    }

    mutating func retained(refresh: HealthTherapyRoutineRefreshState?, metricsReady: Bool,
                           pendingCommit: HomeTreatmentCommitDisplayState?,
                           sourceSignature: String, nonHealthRevision: Int, at date: Date) -> Confirmed? {
        let key: String
        if let refresh, !(refresh.allEnabledKindsCommitted && metricsReady),
           confirmed?.nonHealthRevision == nonHealthRevision {
            key = "health:\(refresh.generation)"
        } else if let pendingCommit {
            key = "commit:\(pendingCommit.generation)"
        } else {
            return nil
        }
        guard let confirmed, confirmed.sourceSignature == sourceSignature,
              (heldKey == nil || heldKey == key) else { return nil }
        heldKey = key
        let iobState = confirmed.iobIsLocal
            ? TherapyMetricsManager.localMetric(entries: confirmed.treatments, isIOB: true,
                date: date, settings: confirmed.settings, currentDate: date, recentEntries: []) : nil
        let cobState = confirmed.cobIsLocal
            ? TherapyMetricsManager.localMetric(entries: confirmed.treatments, isIOB: false,
                date: date, settings: confirmed.settings, currentDate: date, recentEntries: []) : nil
        var iob = confirmed.iob
        var cob = confirmed.cob
        if let iobState { iob.value = RootHomeNumberFormatting.therapyMetric(iobState, isIOB: true, at: date) }
        if let cobState { cob.value = RootHomeNumberFormatting.therapyMetric(cobState, isIOB: false, at: date) }
        return Confirmed(iob: iob, cob: cob,
            showsIOB: iobState?.isVisible(at: date) ?? confirmed.showsIOB,
            showsCOB: cobState?.isVisible(at: date) ?? confirmed.showsCOB,
            iobIsLocal: confirmed.iobIsLocal, cobIsLocal: confirmed.cobIsLocal,
            treatments: confirmed.treatments, settings: confirmed.settings,
            sourceSignature: confirmed.sourceSignature,
            nonHealthRevision: confirmed.nonHealthRevision, calculatedAt: confirmed.calculatedAt)
    }

    mutating func clear() {
        confirmed = nil
        heldKey = nil
    }
}

// MARK: - State Model

/// Main state model for the SwiftUI home screen.
///
/// `RootApplicationCoordinator` owns long-lived services and calls `refresh` from application,
/// glucose and follower callbacks. This model calculates presentation values directly from those
/// services and publishes one consistent Home state.
final class RootHomeStateModel: ObservableObject {

    @Published private(set) var state = RootHomeState()

    private var followerURLHiddenUntil: Date?
    private var showsFollowerURLHidingMessage = false
    private var bgReadingsAccessor: BgReadingsAccessor?
    private var treatmentEntryAccessor: TreatmentEntryAccessor?
    private var nightscoutSyncManager: NightscoutSyncManager?
    private var bluetoothPeripheralManager: BluetoothPeripheralManager?
    private var alertManager: AlertManager?
    private var bgPostProcessingManager: BgPostProcessingManager?
    private var localIOBPresentation = RootHomeLocalMetricPresentation()
    private var localCOBPresentation = RootHomeLocalMetricPresentation()
    private var therapyRefreshPresentation = RootHomeTherapyRefreshPresentation()

    // MARK: - Configuration and Refresh

    /// Attaches the existing application services without taking ownership of them.
    func configure(
        bgReadingsAccessor: BgReadingsAccessor,
        treatmentEntryAccessor: TreatmentEntryAccessor,
        nightscoutSyncManager: NightscoutSyncManager,
        bluetoothPeripheralManager: BluetoothPeripheralManager,
        alertManager: AlertManager,
        bgPostProcessingManager: BgPostProcessingManager
    ) {
        self.bgReadingsAccessor = bgReadingsAccessor
        self.treatmentEntryAccessor = treatmentEntryAccessor
        self.nightscoutSyncManager = nightscoutSyncManager
        self.bluetoothPeripheralManager = bluetoothPeripheralManager
        self.alertManager = alertManager
        self.bgPostProcessingManager = bgPostProcessingManager
    }

    private static func sensorSetupAvailable(local: Bool, hasReadings: Bool, hasSensor: Bool,
                                             manager: BluetoothPeripheralManager?, hasTransmitter: Bool) -> Bool {
        guard let manager, !hasReadings else { return false }
        return RootHomeState.canOfferSensorSetup(local: local, hasReadings: hasReadings, hasSensor: hasSensor,
            configured: hasTransmitter || manager.getBluetoothPeripherals().contains { $0.bluetoothPeripheralType().category() == .CGM })
    }

    func refresh(activeSensor: Sensor?, isScreenLocked: Bool, usesScreenLockNightLayout: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.refresh(
                    activeSensor: activeSensor,
                    isScreenLocked: isScreenLocked,
                    usesScreenLockNightLayout: usesScreenLockNightLayout
                )
            }

            return
        }

        let latestReadings = bgReadingsAccessor?.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4) ?? []
        let latestSiteChangeDate = treatmentEntryAccessor?.latestSiteChangeDate()
        let dataFlowPolicy = UserDefaults.standard.dataFlowPolicy
        let careLinkSnapshot = CareLinkAccountState.shared.snapshot
        let deviceStatus = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.pump.homeDeviceStatus(metadata: careLinkSnapshot.metadata, checkedAt: careLinkSnapshot.lastCheckAt)
            : nightscoutSyncManager?.deviceStatus as? NightscoutDeviceStatus
        let cgmTransmitter = bluetoothPeripheralManager?.getCGMTransmitter()
        let cgmConnectionStatus: BluetoothPeripheralDisplayStatus?
        if let cgmTransmitter = cgmTransmitter as? BluetoothTransmitter,
           let cgmPeripheral = bluetoothPeripheralManager?.getBluetoothPeripheral(for: cgmTransmitter) {
            cgmConnectionStatus = BluetoothPeripheralDisplayStatus(
                bluetoothTransmitter: cgmTransmitter,
                bluetoothPeripheral: cgmPeripheral
            )
        } else {
            cgmConnectionStatus = nil
        }

        var newState = state
        newState.glucose = glucoseState(from: latestReadings)
        // The manager already has the peripherals in memory. Include disabled devices.
        newState.offersSensorSetup = Self.sensorSetupAvailable(
            local: dataFlowPolicy.isMaster, hasReadings: !latestReadings.isEmpty,
            hasSensor: activeSensor != nil, manager: bluetoothPeripheralManager,
            hasTransmitter: cgmTransmitter != nil)
        newState.pump = pumpState(deviceStatus: deviceStatus, latestSiteChangeDate: latestSiteChangeDate)
        if dataFlowPolicy.importsTherapyFromCareLink {
            newState.loop = careLinkLoopState(snapshot: careLinkSnapshot)
        } else if dataFlowPolicy.importsStatusFromNightscout {
            newState.loop = loopState(deviceStatus: deviceStatus)
        } else {
            newState.loop = RootHomeLoopState()
        }
        newState.sensor = sensorState(activeSensor: activeSensor, cgmTransmitter: cgmTransmitter)
        newState.sensorNoise = sensorNoiseState(activeSensor: activeSensor)
        newState.dataSource = dataSourceState(
            sensorState: newState.sensor,
            activeSensor: activeSensor,
            cgmTransmitter: cgmTransmitter,
            connectionStatus: cgmConnectionStatus
        )
        newState.visibility = visibilityState(
            sensorState: newState.sensor,
            careLinkSnapshot: careLinkSnapshot,
            usesScreenLockNightLayout: usesScreenLockNightLayout
        )
        if newState.offersSensorSetup && !isScreenLocked {
            newState.visibility.presentSensorSetup()
        }
        newState.controls = controlsState(alertManager: alertManager, bgPostProcessingManager: bgPostProcessingManager)
        newState.isScreenLocked = isScreenLocked
        newState.usesScreenLockNightLayout = usesScreenLockNightLayout

        applyTherapyMetrics(to: &newState.loop, previous: state.loop.therapyMetrics)
        newState.visibility.showsLoop = !usesScreenLockNightLayout && (newState.loop.showsIOB || newState.loop.showsCOB || newState.visibility.showsLoop)
        publish(newState)
    }

    /// Refreshes cloud pump presentation without recalculating unrelated Home controls.
    ///
    /// Pump followers can publish several state changes during one request. Keeping this update
    /// focused avoids repeatedly evaluating alert snooze state for pump-only changes.
    func refreshPumpAndLoopStatus() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.refreshPumpAndLoopStatus()
            }

            return
        }

        let dataFlowPolicy = UserDefaults.standard.dataFlowPolicy
        let careLinkSnapshot = CareLinkAccountState.shared.snapshot
        let deviceStatus = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.pump.homeDeviceStatus(metadata: careLinkSnapshot.metadata, checkedAt: careLinkSnapshot.lastCheckAt)
            : nightscoutSyncManager?.deviceStatus as? NightscoutDeviceStatus
        let latestSiteChangeDate = treatmentEntryAccessor?.latestSiteChangeDate()

        updateState { state in
            let previousTherapyMetrics = state.loop.therapyMetrics
            state.pump = self.pumpState(
                deviceStatus: deviceStatus,
                latestSiteChangeDate: latestSiteChangeDate
            )
            if dataFlowPolicy.importsTherapyFromCareLink {
                state.loop = self.careLinkLoopState(snapshot: careLinkSnapshot)
                // A CareLink poll can change from unknown to pump, IOB-only or glucose-only without
                // rebuilding the rest of Home, so update both dependent visibility flags here too.
                state.visibility.showsPump = careLinkSnapshot.pump.isReported && !state.usesScreenLockNightLayout
                state.visibility.showsLoop = careLinkSnapshot.aidStatus != nil && !state.usesScreenLockNightLayout
            } else if dataFlowPolicy.importsStatusFromNightscout {
                state.loop = self.loopState(deviceStatus: deviceStatus)
            } else {
                state.loop = RootHomeLoopState()
            }
            self.applyTherapyMetrics(to: &state.loop, previous: previousTherapyMetrics)
            state.visibility.showsLoop = !state.usesScreenLockNightLayout && (state.loop.showsIOB || state.loop.showsCOB || state.loop.showsAIDStatus)
        }
    }

    func applyTherapyMetrics(to loop: inout RootHomeLoopState, at date: Date = .now, external: AIDStatus? = nil,
                             historical: Bool = false, previous: TherapyMetricsSnapshot? = nil) {
        // Capture the source identity before reading inputs. If a treatment save races with this
        // snapshot, its later notification will use a new signature and clear any old amount.
        let sourceSignature = historical ? "" : currentLocalTherapySourceSignature()
        let configurationSignature = historical ? "" : currentLocalTherapySourceSignature(includeTreatmentRevision: false)
        let nonHealthRevision = TherapyMetricsManager.shared.nonHealthTreatmentChangeRevision
        let health = HealthKitTherapyImportManager.shared
        let importerIncomplete = !historical && (health.localInputIsIncomplete(.insulin)
            || health.localInputIsIncomplete(.carbohydrates))
        let refresh = historical ? nil : health.routineRefreshState(at: date)
        let pendingCommit = historical ? nil : TherapyMetricsManager.shared.pendingHomeTreatmentCommitState(at: date)
        let uncommitted = !historical && TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
        var metrics = TherapyMetricsManager.shared.snapshot(at: date, external: external, historical: historical)
        let pairReady = !importerIncomplete && !uncommitted
            && metrics.iob.reason != .readFailed && metrics.cob.reason != .readFailed
        if !historical && !importerIncomplete && !uncommitted {
            metrics.iob = Self.retainingConfirmedLocalVisibility(metrics.iob, from: previous?.iob, at: date)
            metrics.cob = Self.retainingConfirmedLocalVisibility(metrics.cob, from: previous?.cob, at: date)
        }
        loop.therapyMetrics = metrics
        loop.showsIOB = metrics.iob.isVisible(at: date)
        loop.showsCOB = metrics.cob.isVisible(at: date)
        loop.showsAIDStatus = UserDefaults.standard.dataFlowPolicy.showsTherapyStatus
        if historical {
            loop.iob.value = RootHomeNumberFormatting.therapyMetric(metrics.iob, isIOB: true, at: date)
            loop.cob.value = RootHomeNumberFormatting.therapyMetric(metrics.cob, isIOB: false, at: date)
            loop.iob.lastCalculatedAt = nil
            loop.cob.lastCalculatedAt = nil
        } else {
            if let held = therapyRefreshPresentation.retained(refresh: refresh, metricsReady: pairReady,
                    pendingCommit: pendingCommit, sourceSignature: configurationSignature,
                    nonHealthRevision: nonHealthRevision, at: date) {
                if held.iobIsLocal {
                    loop.iob = held.iob
                    loop.iob.valueColor = ConstantsAppColors.secondaryText
                    loop.iob.lastCalculatedAt = held.calculatedAt
                    loop.showsIOB = held.showsIOB
                }
                if held.cobIsLocal {
                    loop.cob = held.cob
                    loop.cob.valueColor = ConstantsAppColors.secondaryText
                    loop.cob.lastCalculatedAt = held.calculatedAt
                    loop.showsCOB = held.showsCOB
                }
                return
            }
            if importerIncomplete || uncommitted {
                therapyRefreshPresentation.clear()
                localIOBPresentation.reset()
                localCOBPresentation.reset()
            }
            loop.iob = localIOBPresentation.display(metrics.iob, in: loop.iob,
                sourceSignature: sourceSignature, isIOB: true, at: date)
            loop.cob = localCOBPresentation.display(metrics.cob, in: loop.cob,
                sourceSignature: sourceSignature, isIOB: false, at: date)
            if pairReady,
               let treatments = TherapyMetricsManager.shared.completeLocalTreatmentsForHome(at: date) {
                therapyRefreshPresentation.record(iob: loop.iob, cob: loop.cob,
                    showsIOB: loop.showsIOB, showsCOB: loop.showsCOB,
                    iobIsLocal: metrics.iob.source == .local,
                    cobIsLocal: metrics.cob.source == .local,
                    treatments: treatments, settings: TherapyModelSettings(defaults: .standard),
                    sourceSignature: configurationSignature, nonHealthRevision: nonHealthRevision,
                    at: date)
            }
        }
    }

    func currentLocalTherapySourceSignature(includeTreatmentRevision: Bool = true) -> String {
        let policy = UserDefaults.standard.dataFlowPolicy
        let health = HealthKitTherapyImportManager.shared
        var components = [
            String(describing: policy.isMaster),
            String(describing: policy.therapyDataSourceSelection.rawValue),
            String(describing: policy.therapyDataSource.rawValue),
            String(describing: policy.nightscoutFollowType.rawValue),
            String(describing: TherapyModelSettings(defaults: .standard)),
            String(describing: health.isEnabled(.insulin)),
            health.selectedSource(.insulin)?.bundleIdentifier ?? "",
            String(describing: health.isEnabled(.carbohydrates)),
            health.selectedSource(.carbohydrates)?.bundleIdentifier ?? ""
        ]
        if includeTreatmentRevision {
            components.append(String(TherapyMetricsManager.shared.treatmentChangeRevision))
        }
        return components.joined(separator: "|")
    }

    /// A transient local cache miss must not collapse an already visible Home strip. Retain only
    /// the prior confirmed visibility window; the fresh unavailable metric still displays "-".
    static func retainingConfirmedLocalVisibility(_ metric: TherapyMetricState,
                                                    from previous: TherapyMetricState?, at date: Date) -> TherapyMetricState {
        guard metric.source == .local, metric.reason == .readFailed, metric.visibilityDeadline == nil,
              let previous, previous.source == .local,
              let deadline = previous.visibilityDeadline, deadline > date else { return metric }
        var result = metric
        result.visibilityDeadline = deadline
        return result
    }

    func setStatisticsLoading() {
        updateState { state in
            state.statistics.easterEgg = nil
            state.statistics.showsActivityIndicator = state.statistics.average.value != "-"
            state.statistics.low.value = "-"
            state.statistics.inRange.value = "-"
            state.statistics.high.value = "-"
            state.statistics.lowPercentage = 0
            state.statistics.inRangePercentage = 0
            state.statistics.highPercentage = 0
            state.statistics.average.value = "-"
            state.statistics.gmi.value = "-"
            state.statistics.cv.value = "-"
        }
    }

    func updateStatistics(_ statistics: StatisticsManager.Statistics) {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let hasData = statistics.averageStatisticValue.value > 0
        let glucoseUnit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        let averageValue = hasData
            ? GlucoseReportFormatting.number(statistics.averageStatisticValue, decimalPlaces: isMgDl ? 0 : 1) + " " + glucoseUnit
            : "-"
        let gmiValue = GlucoseReportFormatting.gmi(statistics.gmiPercentage,
            usesIFCC: UserDefaults.standard.useIFCCA1C, compactUnit: true)
        let rangeDistribution = GlucoseRangeDistribution(
            below: statistics.lowStatisticValue,
            inRange: statistics.inRangeStatisticValue,
            above: statistics.highStatisticValue
        )
        let wholePercentages = rangeDistribution.wholePercentages

        updateState { state in
            state.statistics = RootHomeStatisticsState(
                low: RootHomeMetricState(title: Texts_Common.lowStatistics, value: "\(wholePercentages[0])%", valueColor: ConstantsAppColors.statisticsLow),
                inRange: RootHomeMetricState(title: UserDefaults.standard.timeInRangeType.title, value: "\(wholePercentages[1])%", valueColor: ConstantsAppColors.statisticsInRange),
                high: RootHomeMetricState(title: Texts_Common.highStatistics, value: "\(wholePercentages[2])%", valueColor: ConstantsAppColors.statisticsHigh),
                lowPercentage: rangeDistribution.belowPercentage,
                inRangePercentage: rangeDistribution.inRangePercentage,
                highPercentage: rangeDistribution.abovePercentage,
                average: RootHomeMetricState(title: Texts_Common.averageStatistics, value: averageValue),
                gmi: RootHomeMetricState(title: Texts_Common.statisticsGMI, value: gmiValue),
                cv: RootHomeMetricState(title: Texts_Common.cvStatistics, value: statistics.cVStatisticValue.value > 0 ? "\(Int(statistics.cVStatisticValue.round(toDecimalPlaces: 0)))%" : "-"),
                lowLimitText: "(<\(self.formattedLimit(statistics.lowLimitForTIR, isMgDl: isMgDl)))",
                highLimitText: "(>\(self.formattedLimit(statistics.highLimitForTIR, isMgDl: isMgDl)))",
                showsActivityIndicator: false
            )
        }
    }

    /// recheck the easter egg when the time changes, without recalculating the statistics
    func updateStatisticsEasterEgg(days: Int, now: Date, calendar: Calendar) {
        updateState { state in
            let statistics = state.statistics
            state.statistics.easterEgg = statistics.showsActivityIndicator ? nil : RootHomeStatisticsEasterEggPolicy.easterEgg(
                low: statistics.lowPercentage, inRange: statistics.inRangePercentage,
                high: statistics.highPercentage, days: days, now: now, calendar: calendar
            )
        }
    }

    func updateClock(now: Date? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.updateClock(now: now) }
            return
        }
        let clockText = (now ?? .now).formatted(date: .omitted, time: .shortened)
        guard state.controls.clockText != clockText else { return }
        updateState { state in
            state.controls.clockText = clockText
        }
    }

    func invalidateCharts() {
        updateState { state in
            state.chartRevision &+= 1
        }
    }

    func resetChartsToNow() {
        updateState { state in
            state.chartResetToNowRevision &+= 1
        }
    }

    func hideFollowerURL() {
        guard !UserDefaults.standard.isMaster,
              UserDefaults.standard.nightscoutEnabled,
              UserDefaults.standard.followerDataSourceType == .nightscout,
              UserDefaults.standard.nightscoutUrl != nil,
              UserDefaults.standard.followerPatientName == nil
        else {
            return
        }

        updateState { state in
            state.dataSource.detail = Texts_HomeView.hidingUrlForXSeconds
            state.dataSource.detailColor = ConstantsAppColors.urgent
        }
        showsFollowerURLHidingMessage = true
        followerURLHiddenUntil = Date().addingTimeInterval(1 + Double(ConstantsHomeView.hideUrlDuringTimeInSeconds))

        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.showsFollowerURLHidingMessage = false
            self.updateState { state in
                state.dataSource.detail = ""
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(ConstantsHomeView.hideUrlDuringTimeInSeconds)) {
            self.followerURLHiddenUntil = nil
            let url = UserDefaults.standard.nightscoutUrl ?? ""
            self.updateState { state in
                state.dataSource.detail = url.count > 36 ? String(url.prefix(33)) + "..." : url
                state.dataSource.detailColor = ConstantsAppColors.dataSourceText
            }
        }
    }

    func landscapeGlucoseState() -> RootHomeGlucoseState {
        let latestReadings = bgReadingsAccessor?.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4) ?? []

        return glucoseState(from: latestReadings)
    }

    // MARK: - Glucose

    private func glucoseState(from latestReadings: [BgReading]) -> RootHomeGlucoseState {
        guard let latestReading = latestReadings.first else { return RootHomeGlucoseState() }

        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        guard latestReading.timeStamp <= Date() else { return .invalidTime }
        let isStale = RootHomeGlucoseState.isStale(latestReading.timeStamp)
        var valueText = RootHomeNumberFormatting.glucoseText(latestReading.unitizedString(unitIsMgDl: isMgDl), isMgDl: isMgDl)

        if !isStale && !latestReading.hideSlope {
            valueText += " \(latestReading.slopeArrow())"
        }

        let valueColor: Color
        if isStale {
            valueColor = ConstantsAppColors.disabledText
        } else {
            // Keep range classification in one place so the reading and thresholds are always
            // compared in the same unit before the Home view maps the result to presentation colors.
            switch latestReading.bgRangeDescription() {
            case .urgent:
                valueColor = ConstantsAppColors.urgent
            case .notUrgent:
                valueColor = ConstantsAppColors.warning
            case .inRange:
                valueColor = ConstantsAppColors.normal
            }
        }

        let minutesAgo = max(0, -Int(latestReading.timeStamp.timeIntervalSinceNow) / 60)
        let previousReading = latestReadings.count > 1 ? latestReadings[1] : nil
        let ageUnit = minutesAgo == 1 ? Texts_Common.minute : Texts_Common.minutes

        return RootHomeGlucoseState(
            currentReading: GlucoseForecastSample(date: latestReading.timeStamp,
                glucoseMgdl: latestReading.finalValue, sensorID: latestReading.sensor?.id),
            valueText: valueText,
            valueColor: valueColor,
            valueHasStrikethrough: isStale,
            minutesText: isStale ? String(format: Texts_HomeView.lastReadingAgeFormat, minutesAgo) : String(minutesAgo),
            minutesAgoText: isStale ? "" : "\(ageUnit) \(Texts_HomeView.ago)",
            minutesColor: ConstantsAppColors.primaryText,
            deltaText: isStale ? "" : RootHomeNumberFormatting.glucoseText(latestReading.unitizedDeltaString(previousBgReading: previousReading, showUnit: false, highGranularity: true, mgDl: isMgDl), isMgDl: isMgDl),
            deltaUnitText: isStale ? "" : (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol),
            deltaColor: ConstantsAppColors.primaryText
        )
    }

    // MARK: - Pump and Loop

    func pumpState(
        deviceStatus: NightscoutDeviceStatus?,
        latestSiteChangeDate: Date?,
        referenceDate: Date = .now,
        usesRelativeCageTime: Bool = true,
        defaultTextColor: Color = ConstantsAppColors.primaryText
    ) -> RootHomePumpState {
        let hasRecentData = deviceStatus?.lastCheckedDate != .distantPast
            && (deviceStatus?.createdAt ?? .distantPast) <= referenceDate.addingTimeInterval(60)
            && (deviceStatus?.createdAt ?? .distantPast) > referenceDate.addingTimeInterval(-ConstantsHomeView.loopShowNoDataAfterMinutes)
        let basal = hasRecentData ? deviceStatus?.rate?.round(toDecimalPlaces: 1) : nil
        let reservoirText: String

        if hasRecentData, deviceStatus?.pumpReservoir == ConstantsNightscout.omniPodReservoirFlagNumber {
            reservoirText = "50+ \(Texts_HomeView.insulinUnit)"
        } else if hasRecentData, let reservoir = deviceStatus?.pumpReservoir {
            reservoirText = "\(RootHomeNumberFormatting.number(reservoir.round(toDecimalPlaces: reservoir < ConstantsHomeView.pumpReservoirUrgent ? 1 : 0), maximumFractionDigits: 1)) \(Texts_HomeView.insulinUnit)"
        } else {
            reservoirText = "- \(Texts_HomeView.insulinUnit)"
        }

        let batteryText = hasRecentData ? deviceStatus?.pumpBatteryPercent.map { "\($0) %" } ?? "- %" : "- %"

        return RootHomePumpState(
            basal: RootHomeMetricState(title: "Basal", value: basal.map { "\(GlucoseReportFormatting.number($0, decimalPlaces: 1)) \(Texts_HomeView.insulinRateUnit)" } ?? "? \(Texts_HomeView.insulinRateUnit)", valueColor: defaultTextColor),
            reservoir: RootHomeMetricState(title: Texts_HomeView.pumpReservoir, value: reservoirText, valueColor: hasRecentData ? deviceStatus?.pumpReservoirColor() ?? defaultTextColor : defaultTextColor),
            battery: RootHomeMetricState(title: Texts_HomeView.pumpBattery, value: batteryText, valueColor: hasRecentData ? deviceStatus?.pumpBatteryPercentColor() ?? defaultTextColor : defaultTextColor),
            cage: latestSiteChangeDate.map { siteChangeDate in
                RootHomeMetricState(
                    title: "CAGE",
                    value: cageText(siteChangeDate, referenceDate: referenceDate, usesRelativeCageTime: usesRelativeCageTime),
                    valueColor: cageColor(siteChangeDate, referenceDate: referenceDate, defaultColor: defaultTextColor)
                )
            }
        )
    }

    func loopState(
        deviceStatus: NightscoutDeviceStatus?,
        referenceDate: Date = .now,
        usesRelativeStatusTime: Bool = true,
        defaultTextColor: Color = ConstantsAppColors.primaryText
    ) -> RootHomeLoopState {
        guard let deviceStatus else { return RootHomeLoopState() }

        let aidStatus = deviceStatus.aidStatus
        let presentation = aidStatus.presentation(referenceDate: referenceDate)
        let uploaderBattery = presentation.hasFreshData && !UserDefaults.standard.isMaster
            ? deviceStatus.uploaderBatteryStatusStyle()
            : nil

        return rootHomeLoopState(
            aidStatus: aidStatus,
            referenceDate: referenceDate,
            usesRelativeStatusTime: usesRelativeStatusTime,
            defaultTextColor: defaultTextColor,
            uploaderBattery: uploaderBattery
        )
    }

    /// Presents CareLink pump activity without pretending it is a Nightscout OS-AID loop record.
    func careLinkLoopState(snapshot: CareLinkStatusSnapshot, referenceDate: Date = .now) -> RootHomeLoopState {
        guard let aidStatus = snapshot.aidStatus else { return RootHomeLoopState() }
        return rootHomeLoopState(aidStatus: aidStatus, referenceDate: referenceDate)
    }

    /// Applies source capabilities after a status has been selected for the historical strip.
    ///
    /// Historical CareLink pump activity is stored in the shared Nightscout-shaped device-status
    /// model. That normalized model presents itself as a Loop status and would otherwise restore
    /// the COB field. The resolved analytics source remains authoritative because it describes
    /// whether the provider supplies calculated active carbohydrates. Applying the capability to
    /// the completed view state also covers historical ranges where no device-status record exists.
    func historicalLoopState(
        _ loopState: RootHomeLoopState,
        aidAnalyticsSource: AIDAnalyticsSource?
    ) -> RootHomeLoopState {
        var loopState = loopState
        loopState.isHistorical = true

        if let aidAnalyticsSource {
            loopState.showsCOB = loopState.showsCOB && aidAnalyticsSource.supportsCOB
        }

        return loopState
    }

    private func rootHomeLoopState(
        aidStatus: AIDStatus,
        referenceDate: Date,
        usesRelativeStatusTime: Bool = true,
        defaultTextColor: Color = ConstantsAppColors.primaryText,
        uploaderBattery: (systemImage: String, color: Color)? = nil
    ) -> RootHomeLoopState {
        let presentation = aidStatus.presentation(referenceDate: referenceDate)
        let statusTimeAgo: String

        if presentation.showsActivityAge, let lastActivityAt = aidStatus.lastActivityAt {
            statusTimeAgo = usesRelativeStatusTime
                ? lastActivityAt.daysAndHoursAgo()
                : lastActivityAt.formatted(date: .omitted, time: .shortened)
        } else if presentation.showsActivityAge {
            statusTimeAgo = "-m"
        } else {
            statusTimeAgo = ""
        }

        return RootHomeLoopState(
            iob: RootHomeMetricState(
                title: "IOB",
                value: presentation.hasFreshData ? aidStatus.iob.map { "\(RootHomeNumberFormatting.number($0.round(toDecimalPlaces: 2), maximumFractionDigits: 2)) \(Texts_HomeView.insulinUnit)" } ?? "- \(Texts_HomeView.insulinUnit)" : "- \(Texts_HomeView.insulinUnit)",
                valueColor: defaultTextColor
            ),
            cob: RootHomeMetricState(
                title: "COB",
                value: presentation.hasFreshData ? "\(aidStatus.cob.map { RootHomeNumberFormatting.number($0.round(toDecimalPlaces: 0), maximumFractionDigits: 0) } ?? "-") g" : "- g",
                valueColor: defaultTextColor
            ),
            // CareLink exposes entered meal grams, not a decaying active-carb value. Keep the
            // metric for Nightscout loops, whose device status contains algorithm-calculated COB.
            showsCOB: aidStatus.supportsCOB,
            statusTitle: presentation.title,
            statusSymbol: presentation.symbol,
            statusColor: presentation.color,
            statusTimeAgo: statusTimeAgo,
            showsStatusTimeAgo: !statusTimeAgo.isEmpty,
            showsActivityIndicator: presentation.showsActivityIndicator,
            showsUploaderBattery: uploaderBattery != nil,
            uploaderBatterySystemImage: uploaderBattery?.systemImage ?? "battery.75",
            uploaderBatteryColor: uploaderBattery?.color ?? defaultTextColor
        )
    }

    private func cageText(_ siteChangeDate: Date?, referenceDate: Date, usesRelativeCageTime: Bool) -> String {
        guard let siteChangeDate else { return "-" }
        guard !usesRelativeCageTime else { return siteChangeDate.daysAndHoursAgo() }

        return max(0, referenceDate.timeIntervalSince(siteChangeDate).minutes).minutesToDaysAndHours()
    }

    private func cageColor(_ siteChangeDate: Date?, referenceDate: Date = .now, defaultColor: Color = ConstantsAppColors.primaryText) -> Color {
        guard let siteChangeDate else { return defaultColor }

        let maximumAge = TimeInterval(UserDefaults.standard.CAGEMaxHours * 60 * 60)
        let currentAge = referenceDate.timeIntervalSince(siteChangeDate)

        if currentAge > maximumAge {
            return ConstantsAppColors.urgent
        } else if currentAge > maximumAge - ConstantsHomeView.CAGEUrgentTimeIntervalBeforeMaxHours {
            return ConstantsAppColors.caution
        } else if currentAge > maximumAge - ConstantsHomeView.CAGEWarningTimeIntervalBeforeMaxHours {
            return ConstantsAppColors.warning
        }

        return defaultColor
    }

    // MARK: - Sensor and Data Source

    private func sensorState(activeSensor: Sensor?, cgmTransmitter: CGMTransmitter?) -> RootHomeSensorState {
        let sensorStartDate = activeSensor?.startDate ?? UserDefaults.standard.activeSensorStartDate
        let maximumAgeInDays = cgmTransmitter?.maxSensorAgeInDays() ?? UserDefaults.standard.activeSensorMaxSensorAgeInDays ?? 0
        let maximumAgeInMinutes = maximumAgeInDays * 24 * 60

        guard let sensorStartDate, maximumAgeInMinutes > 0 else { return RootHomeSensorState() }

        let sensorAgeInMinutes = Double(Calendar.current.dateComponents([.minute], from: sensorStartDate, to: Date()).minute ?? 0)
        let timeLeftInMinutes = maximumAgeInMinutes - sensorAgeInMinutes
        let description = UserDefaults.standard.activeSensorDescription ?? cgmTransmitter?.cgmTransmitterType().detailedDescription() ?? ""
        let sensorType = cgmTransmitter?.cgmTransmitterType().sensorType()
        let warmUpMinutes: Double?

        if !UserDefaults.standard.isMaster,
           UserDefaults.standard.followerDataSourceType == .libreLinkUp,
           sensorAgeInMinutes < ConstantsLibreLinkUp.sensorWarmUpRequiredInMinutesForLibre {
            warmUpMinutes = ConstantsLibreLinkUp.sensorWarmUpRequiredInMinutesForLibre
        } else if UserDefaults.standard.isMaster,
                  sensorType == .Libre,
                  sensorAgeInMinutes < ConstantsMaster.minimumSensorWarmUpRequiredInMinutes {
            warmUpMinutes = ConstantsMaster.minimumSensorWarmUpRequiredInMinutes
        } else if UserDefaults.standard.isMaster,
                  cgmTransmitter?.cgmTransmitterType() == .dexcomG7 {
            let requiredMinutes = ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG7
            warmUpMinutes = sensorAgeInMinutes < requiredMinutes ? requiredMinutes : nil
        } else if UserDefaults.standard.isMaster, sensorType == .Dexcom {
            let requiredMinutes = cgmTransmitter?.isAnubisG6() == true
                ? ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG6Anubis
                : ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG5G6
            warmUpMinutes = sensorAgeInMinutes < requiredMinutes ? requiredMinutes : nil
        } else {
            warmUpMinutes = nil
        }

        let currentAge: String
        let maximumAge: String
        let countsDown = UserDefaults.standard.preferSensorCountdown
        if let warmUpMinutes {
            currentAge = ""
            let readyDate = sensorStartDate.addingTimeInterval(warmUpMinutes * 60)
            maximumAge = "\(Texts_BluetoothPeripheralView.warmingUpUntil) \(readyDate.toStringInUserLocale(timeStyle: .short, dateStyle: .none))"
        } else if UserDefaults.standard.isMaster,
                  let transmitter = cgmTransmitter as? CGMG5Transmitter,
                  transmitter.sensorWarmupConfirmationUntil(for: sensorStartDate) != nil {
            currentAge = ""
            maximumAge = Texts_Common.sensorWaitingForReading
        } else {
            currentAge = countsDown
                ? Texts_HomeView.sensorLifetimeRemaining(max(timeLeftInMinutes, 0).minutesToDaysAndHours())
                : sensorStartDate.daysAndHoursAgo()
            maximumAge = " / \(maximumAgeInMinutes.minutesToDaysAndHours())"
        }

        return RootHomeSensorState(
            title: cgmTransmitter?.isAnubisG6() == true ? DexcomProductNameResolver.anubisTitle : description,
            currentAge: currentAge,
            maxAge: maximumAge,
            currentAgeColor: sensorAgeColor(timeLeftInMinutes: timeLeftInMinutes),
            progressColor: ConstantsAppColors.sensorProgress,
            progress: min(max(countsDown ? timeLeftInMinutes / maximumAgeInMinutes : 1 - (timeLeftInMinutes / maximumAgeInMinutes), 0), 1),
            countsDown: countsDown
        )
    }

    private func dataSourceState(
        sensorState: RootHomeSensorState,
        activeSensor: Sensor?,
        cgmTransmitter: CGMTransmitter?,
        connectionStatus: BluetoothPeripheralDisplayStatus?
    ) -> RootHomeDataSourceState {
        let isMaster = UserDefaults.standard.isMaster
        var title = sensorState.title
        var detail = sensorState.maxAge
        var detailColor = ConstantsAppColors.dataSourceText
        var detailSystemImage: String?
        var detailSystemImageColor = ConstantsAppColors.secondaryText
        var detailSystemImageAccessibilityLabel = ""
        let dexcomConnectionMode: DexcomConnectionMode?

        if activeSensor == nil {
            dexcomConnectionMode = nil
        } else if let transmitter = cgmTransmitter as? CGMG5Transmitter {
            dexcomConnectionMode = DexcomConnectionMode(useOtherApp: transmitter.useOtherApp)
        } else if let transmitter = cgmTransmitter as? CGMG7Transmitter {
            dexcomConnectionMode = DexcomConnectionMode(useOtherApp: transmitter.useOtherApp)
        } else {
            dexcomConnectionMode = nil
        }

        if isMaster, sensorState.title.isEmpty {
            if cgmTransmitter?.cgmTransmitterType().sensorType() == .Libre, activeSensor?.startDate != nil {
                title = " ⚠️  " + Texts_HomeView.reconnectLibreDataSource
            } else if cgmTransmitter != nil {
                switch connectionStatus {
                case .some(.connected):
                    title = " ⏳  " + Texts_HomeView.waitingForDataSource
                case .some(.waitingForNextReading):
                    title = " ⏳  " + Texts_BluetoothPeripheralView.waiting
                case .some(.reconnecting):
                    title = " ⏳  " + Texts_HomeView.reconnectingToCGM
                case .some(.discovering), .some(.connecting), .some(.notScanning), .none:
                    title = " ⏳  " + Texts_HomeView.connectingToCGM
                }
            } else {
                title = " ⚠️  " + Texts_HomeView.noDataSourceConnected
            }
        } else if !isMaster {
            title = UserDefaults.standard.followerDataSourceType.description

            switch UserDefaults.standard.followerDataSourceType {
            case .nightscout:
                if let hiddenUntil = followerURLHiddenUntil, hiddenUntil > Date() {
                    detail = showsFollowerURLHidingMessage ? Texts_HomeView.hidingUrlForXSeconds : ""
                    detailColor = showsFollowerURLHidingMessage ? ConstantsAppColors.urgent : ConstantsAppColors.dataSourceText
                } else if !UserDefaults.standard.nightscoutEnabled {
                    detail = Texts_HomeView.nightscoutNotEnabled
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.nightscoutUrl == nil {
                    detail = Texts_HomeView.nightscoutURLMissing
                    detailColor = ConstantsAppColors.urgent
                } else if let patientName = UserDefaults.standard.followerPatientName {
                    detail = patientName
                } else {
                    let url = UserDefaults.standard.nightscoutUrl ?? ""
                    detail = url.count > 36 ? String(url.prefix(33)) + "..." : url
                }
            case .libreLinkUp, .libreLinkUpRussia:
                if UserDefaults.standard.libreLinkUpEmail == nil || UserDefaults.standard.libreLinkUpPassword == nil {
                    detail = Texts_HomeView.followerAccountCredentialsMissing
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.libreLinkUpPreventLogin {
                    detail = Texts_HomeView.followerAccountCredentialsInvalid
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? ""
                }
            case .medtrumEasyView:
                if UserDefaults.standard.medtrumEasyViewEmail == nil || UserDefaults.standard.medtrumEasyViewPassword == nil {
                    detail = Texts_HomeView.followerAccountCredentialsMissing
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.medtrumEasyViewPreventLogin {
                    detail = Texts_HomeView.followerAccountCredentialsInvalid
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? ""
                }
            case .dexcomShare:
                if UserDefaults.standard.dexcomShareAccountName == nil || UserDefaults.standard.dexcomSharePassword == nil {
                    detail = Texts_HomeView.followerAccountCredentialsMissing
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.dexcomShareRegion == .none {
                    detail = Texts_HomeView.followerAccountCredentialsInvalid
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? ""
                }
            case .calendar:
                if UserDefaults.standard.calendarFollowCalendarId == nil {
                    detail = Texts_SettingsView.valueIsRequired
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? UserDefaults.standard.calendarFollowCalendarId ?? ""
                }
            case .careLink:
                // CareLink exposes a native observable state instead of a public status-page API.
                let snapshot = CareLinkAccountState.shared.snapshot
                let patientName = snapshot.selectedPatient?.displayName ?? snapshot.metadata.patientName
                let showsPatient = snapshot.status == .active || snapshot.status == .connecting && patientName != nil
                if showsPatient {
                    detail = patientName ?? ""
                    if let remainingMinutes = snapshot.metadata.sensorRemainingMinutes {
                        let indicator = ConstantsHomeView.careLinkSensorIndicator(remainingMinutes: remainingMinutes)
                        detailSystemImage = indicator.systemImage
                        detailSystemImageColor = indicator.color
                        detailSystemImageAccessibilityLabel = Texts_HomeView.sensorLifetimeRemaining(Double(remainingMinutes).minutesToDaysAndHours())
                    }
                } else {
                    detail = snapshot.status.title
                    if snapshot.status != .connecting {
                        detailColor = snapshot.status.indicatorColor
                    }
                }
            }
        }

        return RootHomeDataSourceState(
            title: title,
            dexcomConnectionMode: isMaster ? dexcomConnectionMode : nil,
            detail: detail,
            detailColor: detailColor,
            detailSystemImage: detailSystemImage,
            detailSystemImageColor: detailSystemImageColor,
            detailSystemImageAccessibilityLabel: detailSystemImageAccessibilityLabel,
            showsConnectionIcon: !isMaster,
            connectionColor: followerConnectionColor,
            showsKeepAliveIcon: !isMaster,
            keepAliveSystemImage: UserDefaults.standard.followerBackgroundKeepAliveType.keepAliveImageString,
            keepAliveColor: followerKeepAliveColor
        )
    }

    private func sensorAgeColor(timeLeftInMinutes: Double) -> Color {
        if timeLeftInMinutes < 0 {
            return ConstantsAppColors.sensorExpired
        } else if timeLeftInMinutes <= ConstantsHomeView.sensorProgressViewUrgentInMinutes {
            return ConstantsAppColors.sensorUrgent
        } else if timeLeftInMinutes <= ConstantsHomeView.sensorProgressViewWarningInMinutes {
            return ConstantsAppColors.sensorWarning
        }

        return ConstantsAppColors.sensorText
    }

    private func sensorNoiseState(activeSensor: Sensor?) -> RootHomeSensorNoiseState {
        guard UserDefaults.standard.isMaster,
              UserDefaults.standard.showSensorNoise,
              let activeSensor,
              activeSensor.noiseAlgorithmVersion == ConstantsSensorNoise.algorithmVersion,
              let latestReadingAt = activeSensor.noiseLatestReadingAt
        else {
            return RootHomeSensorNoiseState()
        }

        let readingAge = Date().timeIntervalSince(latestReadingAt)
        guard readingAge >= -TimeInterval(minutes: 5),
              readingAge <= ConstantsSensorNoise.rootWarningFreshness else {
            return RootHomeSensorNoiseState()
        }

        let rawState = SensorNoiseState(rawValue: activeSensor.noiseStateRaw) ?? .collecting
        let sensitivity = UserDefaults.standard.sensorNoiseSensitivity
        let persistedState = ConstantsSensorNoise.displayState(
            rawState: rawState,
            shortTermNoise: activeSensor.shortTermNoise?.doubleValue,
            longTermNoise: activeSensor.longTermNoise?.doubleValue,
            sensitivity: sensitivity
        )
        return RootHomeSensorNoiseState(
            showsIndicator: true,
            indicatorColor: persistedState.displayColor,
            indicatorAccessibilityLabel: Texts_HomeView.sensorManagementNoiseTitle + ": " + persistedState.localizedTitle
        )
    }

    private var followerConnectionIsRecent: Bool {
        if UserDefaults.standard.followerDataSourceType == .nightscout,
           NightscoutConnectionStatus.lastAttemptFailed() { return false }
        guard let lastConnection = UserDefaults.standard.timeStampOfLastFollowerConnection else { return false }

        return lastConnection > Date().addingTimeInterval(-Double(UserDefaults.standard.followerDataSourceType.secondsUntilFollowerDisconnectWarning))
    }

    private var followerConnectionColor: Color {
        // CareLink publishes account and connection state directly. A previous successful reading
        // must not keep Home green after the retained browser session requires a new login.
        if UserDefaults.standard.followerDataSourceType == .careLink {
            return CareLinkAccountState.shared.snapshot.status.indicatorColor
        }

        // Calendar Follow has its own payload status. Use this instead of the
        // generic follower connection timestamp so the Home dot matches Settings.
        if UserDefaults.standard.followerDataSourceType == .calendar {
            switch CalendarShareStatus(rawValue: UserDefaults.standard.calendarFollowStatus) ?? .notConfigured {
            case .active:
                return ConstantsAppColors.normal
            case .waiting:
                return .yellow
            case .noData, .notConfigured:
                return .gray
            case .stale:
                return .orange
            case .error:
                return ConstantsAppColors.urgent
            }
        }

        return followerConnectionIsRecent ? ConstantsAppColors.normal : ConstantsAppColors.urgent
    }

    private var followerKeepAliveColor: Color {
        guard UserDefaults.standard.followerBackgroundKeepAliveType == .heartbeat,
              let lastHeartbeat = UserDefaults.standard.timeStampOfLastHeartBeat,
              let warningInterval = UserDefaults.standard.secondsUntilHeartBeatDisconnectWarning
        else {
            return ConstantsAppColors.secondaryText
        }

        return lastHeartbeat > Date().addingTimeInterval(-warningInterval) ? ConstantsAppColors.normal : ConstantsAppColors.urgent
    }

    // MARK: - Visibility and Controls

    private func visibilityState(
        sensorState: RootHomeSensorState,
        careLinkSnapshot: CareLinkStatusSnapshot,
        usesScreenLockNightLayout: Bool
    ) -> RootHomeVisibilityState {
        let dataFlowPolicy = UserDefaults.standard.dataFlowPolicy
        // CareLink capabilities come from each response: pump, IOB-only and glucose-only accounts
        // share one follower selection but must not reserve the same Home rows.
        let showsPump = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.pump.isReported
            : dataFlowPolicy.showsPumpData
        let showsTherapyStatus = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.aidStatus != nil
            : dataFlowPolicy.showsTherapyStatus

        return RootHomeVisibilityState(
            showsPump: showsPump && !usesScreenLockNightLayout,
            showsLoop: showsTherapyStatus && !usesScreenLockNightLayout,
            showsMiniChart: UserDefaults.standard.showMiniChart && !usesScreenLockNightLayout,
            showsStatistics: UserDefaults.standard.showStatistics && !usesScreenLockNightLayout,
            showsSensor: !sensorState.maxAge.isEmpty && !usesScreenLockNightLayout,
            showsDataSource: !usesScreenLockNightLayout,
            showsClock: usesScreenLockNightLayout && UserDefaults.standard.showClockWhenScreenIsLocked
        )
    }

    private func controlsState(alertManager: AlertManager?, bgPostProcessingManager: BgPostProcessingManager?) -> RootHomeControlsState {
        let snoozeImage = snoozeSystemImage(alertManager: alertManager)
        return RootHomeControlsState(
            statisticsDays: UserDefaults.standard.daysToUseStatistics,
            clockText: state.controls.clockText,
            sensorButtonEnabled: UserDefaults.standard.isMaster,
            postProcessingSystemImage: postProcessingSystemImage(bgPostProcessingManager: bgPostProcessingManager),
            postProcessingEnabled: UserDefaults.standard.enableAdjustment || UserDefaults.standard.enableSmoothing,
            snoozeSystemImage: snoozeImage,
            alarmPauses: snoozeImage == "speaker.wave.2" ? [] : RootHomeAlarmPause.read(from: alertManager)
        )
    }

    private func postProcessingSystemImage(bgPostProcessingManager: BgPostProcessingManager?) -> String {
        let symbolBaseName: String

        if !UserDefaults.standard.enableAdjustment {
            symbolBaseName = "dial.low"
        } else if let adjustment = bgPostProcessingManager?.latestActiveBgAdjustment(), adjustment.slope.round(toDecimalPlaces: 2) != 1 {
            symbolBaseName = "dial.high"
        } else {
            symbolBaseName = "dial.medium"
        }

        return UserDefaults.standard.enableSmoothing ? symbolBaseName + ".fill" : symbolBaseName
    }

    private func snoozeSystemImage(alertManager: AlertManager?) -> String {
        switch alertManager?.snoozeStatus() {
        case .allSnoozed:
            return "speaker.slash.fill"
        case .urgent, .notUrgent:
            return "speaker.slash"
        default:
            return "speaker.wave.2"
        }
    }

    // MARK: - Publishing

    private func updateState(_ update: @escaping (inout RootHomeState) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.updateState(update)
            }

            return
        }

        var newState = state
        update(&newState)
        publish(newState)
    }

    private func publish(_ state: RootHomeState) {
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            self.state = state
        }
    }

    private func formattedLimit(_ value: Double, isMgDl: Bool) -> String {
        GlucoseReportFormatting.number(value, decimalPlaces: isMgDl ? 0 : 1)
    }

}

// MARK: - View Actions

/// Commands emitted by controls in the SwiftUI home screen.
///
/// RootTabView supplies navigation and presentation commands. The remaining service commands are
/// supplied by RootApplicationCoordinator while its presentation responsibilities are extracted.
struct RootHomeActions {
    var showSnooze: () -> Void = {}
    var queueSensorHealthTest: (SensorHealthTestKind) -> Void = { _ in }
    var showBgReadings: () -> Void = {}
    var showSensorManagement: () -> Void = {}
    var showCalibration: () -> Void = {}
    var showBgAdjustments: () -> Void = {}
    var toolbarLongPressActivated: () -> Void = {}
    var showHideItems: () -> Void = {}
    var toggleScreenLock: () -> Void = {}
    var keepScreenAwake: () -> Void = {}
    var refreshPumpAndLoopStatus: () -> Void = {}
    var statisticsDaysChanged: (Int) -> Void = { _ in }
    var cycleStatisticsType: () -> Void = {}
    var hideFollowerUrl: () -> Void = {}
    var showAIDStatus: () -> Void = {}
    var showBluetooth: () -> Void = {}
}
