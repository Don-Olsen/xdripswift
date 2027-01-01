//
//  RootHomeView.swift
//  xdrip
//
//  Created by Paul Plant on 11/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Combine
import SwiftUI
import OSLog

private let homeCalculatorShortcutLog = OSLog(subsystem: ConstantsLog.subSystem,
    category: ConstantsLog.categoryRootView)

/// Only timer-driven reads are paced. New readings, edits, gap fills, scrolling and
/// activation still go directly through the chart managers.
enum RootHomeChartRefresh {
    static func nextClockTick(after now: Date) -> Date {
        Calendar.autoupdatingCurrent.dateInterval(of: .minute, for: now)?.end ?? now.addingTimeInterval(60)
    }

    static func timerIsActive(isVisible: Bool, phase: ScenePhase) -> Bool {
        isVisible && phase == .active
    }

    static func needsTailLoad(cachedThrough: Date, now: Date) -> Bool {
        // A clock correction must not leave the displayed window stuck in the future.
        let age = now.timeIntervalSince(cachedThrough)
        return age < 0 || age >= 60
    }

    /// Slide the overview with the live clock, keeping its actual cache bounds separate.
    static func overviewWindow(_ state: GlucoseChartState, at now: Date) -> (start: Date, end: Date) {
        let end = max(state.endDate, now)
        return (state.startDate.addingTimeInterval(end.timeIntervalSince(state.endDate)), end)
    }
}

/// Inputs that must still match before a completed forecast can remain on screen.
struct RootHomeForecastContext: Equatable {
    var therapyRevision: Int
    var horizonMinutes: Int
    var manualSensitivityMgdlPerUnit: Double
    var manualCarbRatioGramsPerUnit: Double
    var insulinPeak: Double
    var carbDuration: Double
    var therapySource: Int
    var healthTherapySelectionSignature: String
    var localTherapySourceSignature: String
    var adjustmentEnabled: Bool
    var smoothingEnabled: Bool
    var presentationInputSignature: String = ""

    func matchesDuringRoutineRefresh(_ other: Self) -> Bool {
        var comparable = self
        comparable.therapyRevision = other.therapyRevision
        return comparable == other
    }
}

struct RootHomeCompletedForecast {
    let result: GlucoseForecastResult
    let context: RootHomeForecastContext
    /// Separate what-if presentation; never used as a measured or live forecast input.
    let conditionalPlannedPoints: [GlucoseForecastPoint]?
    let logSnapshot: GlucoseForecastLogSnapshot?

    init(result: GlucoseForecastResult, context: RootHomeForecastContext,
         conditionalPlannedPoints: [GlucoseForecastPoint]? = nil,
         logSnapshot: GlucoseForecastLogSnapshot? = nil) {
        self.result = result
        self.context = context
        self.conditionalPlannedPoints = conditionalPlannedPoints
        self.logSnapshot = logSnapshot
    }
}

enum RootHomePlannedMealPresentation {
    /// Planned state is tied to the exact treatment revision. Unlike a valid base forecast,
    /// it must disappear immediately after an edit, confirmation or cancellation.
    static func mayDisplay(completed: RootHomeCompletedForecast?,
                           currentContext: RootHomeForecastContext,
                           currentResult: GlucoseForecastResult?,
                           hasPendingTreatmentCommit: Bool) -> Bool {
        guard let completed, let currentResult, currentResult.reason == nil,
              !hasPendingTreatmentCommit,
              completed.context == currentContext,
              completed.result.referenceDate == currentResult.referenceDate else { return false }
        return completed.conditionalPlannedPoints?.isEmpty == false
    }
}

/// Retains only a dated, previously valid drawing. The importer and pending-commit gates own
/// the bounded display window; strict forecast calculations still reject incomplete inputs.
struct RootHomeForecastPresentationState {
    private(set) var completed: RootHomeCompletedForecast?

    mutating func accept(_ outcome: GlucoseForecastPresentationOutcome,
                         context: RootHomeForecastContext, requestedAt: Date) {
        completed = RootHomeCompletedForecast(result: outcome.result, context: context,
            conditionalPlannedPoints: outcome.conditionalPlannedPoints, logSnapshot: outcome.logSnapshot)
    }

    /// A completed calculation can be hidden by a newer chart, source change or
    /// scrolling. Only the result currently offered to the chart can be evidence.
    func logSnapshotForDisplay(_ displayedResult: GlucoseForecastResult?,
                               isVisible: Bool, at now: Date) -> GlucoseForecastLogSnapshot? {
        guard isVisible else { return nil }
        return completed?.logSnapshot?.confirmingPresentation(of: displayedResult, at: now)
    }

    func displayableResult(context: RootHomeForecastContext, chartState: GlucoseChartState,
                           currentInputsAvailable: Bool = true,
                           routineRefresh: HealthTherapyRoutineRefreshState? = nil,
                           pendingCommit: HomeTreatmentCommitDisplayState? = nil,
                           nonHealthTreatmentUnchanged: Bool = true,
                           at now: Date) -> GlucoseForecastResult? {
        let mayHoldRoutine = routineRefresh?.allEnabledKindsCommitted == false
            && nonHealthTreatmentUnchanged
        if mayHoldRoutine || pendingCommit != nil,
           let completed,
           completed.result.reason == nil,
           context.matchesDuringRoutineRefresh(completed.context) {
            // The importer owns the fixed 30-second deadline. The chart-tail gate below still
            // rejects an old estimate as soon as live glucose advances to a newer reading.
            let referenceValues = zip(chartState.bgReadingDates, chartState.bgReadingValues)
                .filter { $0.0 == completed.result.referenceDate }.map { $0.1 }
            guard chartState.newestBgReadingDate == completed.result.referenceDate,
                  let forecastReferenceValue = completed.result.points.first?.glucoseMgdl,
                  !referenceValues.isEmpty,
                  referenceValues.allSatisfy({ $0 == forecastReferenceValue }) else { return nil }
            return RootHomeForecastFreshness.displayableResult(completed,
                context: completed.context, chartState: chartState, at: now)
        }
        guard currentInputsAvailable || completed?.result.reason != nil else { return nil }
        return RootHomeForecastFreshness.displayableResult(completed, context: context,
                                                          chartState: chartState, at: now)
    }
}

/// Presentation must invalidate an estimate even if no new CGM event arrives.
enum RootHomeForecastFreshness {
    /// One minute sensor cadence plus delivery tolerance, used only with proven sensor identity.
    private static let matchingSensorTimeTolerance: TimeInterval = 75

    static func isCurrent(referenceDate: Date, at now: Date) -> Bool {
        let age = now.timeIntervalSince(referenceDate)
        return age >= 0 && age <= GlucoseForecastEngine.maximumGlucoseAge
    }

    static func presentationResult(_ result: GlucoseForecastResult, at now: Date) -> GlucoseForecastResult {
        guard result.reason == nil else { return result }
        guard let referenceDate = result.referenceDate else {
            return GlucoseForecastResult(points: [], referenceDate: nil, reason: .missingGlucose)
        }
        guard isCurrent(referenceDate: referenceDate, at: now) else {
            return GlucoseForecastResult(points: [], referenceDate: referenceDate, reason: .staleGlucose)
        }
        return result
    }

    static func displayableResult(_ completed: RootHomeCompletedForecast?,
                                  context: RootHomeForecastContext,
                                  chartState: GlucoseChartState,
                                  at now: Date) -> GlucoseForecastResult? {
        guard let completed, completed.context == context else { return nil }
        let current = presentationResult(completed.result, at: now)
        guard current.reason == nil else { return current }
        guard let referenceDate = current.referenceDate,
              let newestChartDate = chartState.newestBgReadingDate,
              chartState.newestBgReadingIsValidForDownstream else { return nil }

        let chartLead = newestChartDate.timeIntervalSince(referenceDate)
        guard chartLead.isFinite else { return nil }
        if let referenceSensorID = current.referenceSensorID, !referenceSensorID.isEmpty,
           let chartSensorID = chartState.newestBgReadingSensorID, !chartSensorID.isEmpty {
            guard referenceSensorID == chartSensorID else { return nil }
            // Retain an estimate while the chart moves one sensor minute ahead. When a new
            // forecast finishes before the chart refresh, do not draw it against the old tail.
            return chartLead >= -2 && chartLead <= matchingSensorTimeTolerance ? current : nil
        }
        // Legacy readings without both sensor IDs retain the old near-exact date gate.
        return abs(chartLead) < 2 ? current : nil
    }
}

/// One optional shortcut underneath the normal controls. A request to review
/// quick carbohydrates takes precedence over repeating an ordinary meal.
struct RootHomeRepeatMealButton: View {
    let meal: YesterdayMealShortcut
    let currentReading: GlucoseForecastSample?
    let open: () -> Void
    @ObservedObject private var help = HomeCarbohydrateMonitor.shared
    @ObservedObject private var lows = LowHelpMonitor.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let name = MealPlanMetadata.displayName(meal.mealName), !lows.facts().priority,
           help.result(for: currentReading) == nil {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.forward.circle.fill")
                        .font(.title2).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: (meal.food?.estimateLabel == nil ? "Gentag " : "Godkend og gentag ") + name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        if let estimate = meal.food?.estimateLabel {
                            Text(verbatim: estimate).font(.footnote.weight(.medium)).foregroundStyle(.orange)
                        }
                        Text("\(PenDoseDisplayFormatter.carbs(meal.grams)) g kulhydrat")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .privacySensitive()
            .accessibilityHint("Åbner måltidet som en kladde med en ny beregning. Tidligere insulin følger ikke med.")
            .accessibilityIdentifier("home.repeatMeal")
        }
    }
}

/// Native SwiftUI home screen.
///
/// This view owns presentation-level state and chart scrolling state. RootTabView owns its
/// navigation and sheets, while RootApplicationCoordinator owns transmitter delegates,
/// notifications and application service lifecycle work.
struct RootHomeView: View {

    private enum Layout {
        static let sectionSpacing: CGFloat = 14
        static let rowSpacing: CGFloat = 9
        static let bottomRowSpacing: CGFloat = 3
        static let screenHorizontalMargin: CGFloat = 12
        static let glucoseStatusRowHeight: CGFloat = 120
        static let nightLockReadoutHeightWidthRatio: CGFloat = 0.50
        static let ipadPortraitNightLockMaximumReadoutWidth: CGFloat = 545
        static let ipadPortraitNightLockReadoutWidthHeightFraction: CGFloat = 0.44
        static let ipadNightLockReadoutSpacing: CGFloat = 48
        static let ipadNightLockReadoutHeightWidthRatio: CGFloat = 0.48
        static let ipadNightLockMaximumReadoutHeight: CGFloat = 300
        static let ipadGlanceCardMinimumHorizontalPadding: CGFloat = 12
        static let ipadGlanceCardHorizontalPadding: CGFloat = 30
        static let ipadGlanceCardMinimumWidthForPadding: CGFloat = 360
        static let ipadGlanceCardPreferredWidthForPadding: CGFloat = 500
        static let ipadGlanceCardSpacing: CGFloat = 42
        static let ipadGlanceCardVerticalPadding: CGFloat = 10
        static let ipadLoopRowSpacing: CGFloat = 6
        static let ipadLoopRowHeight: CGFloat = 34
        static let ipadCalculatorRowHeight: CGFloat = 44
        static let ipadPumpGlucoseSpacing: CGFloat = 80
        static let ipadMinimumGlucoseReadingWidth: CGFloat = 180
        static let ipadChartExpansionButtonTrailingInset: CGFloat = 52
        static let ipadStatisticsCardVerticalPadding: CGFloat = 30
        static let ipadStatisticsMetricSpacing: CGFloat = 24
        static let ipadStatisticsPieSpacing: CGFloat = 12
        static let ipadStatisticsTextScale: CGFloat = 1.2
        static let ipadPortraitAGPHeight: CGFloat = 280
    }

    /// Settings that affect which cached chart series are included in the main chart state.
    ///
    /// The stored UserDefaults values are observed with `@AppStorage`, but the chart only needs a
    /// manager refresh when the effective renderable series changes, without listening to every
    /// UserDefaults write.
    private struct ChartSeriesSettings: Equatable {
        let showTreatments: Bool
        let showOriginalBGReadings: Bool
        let automaticBasalRenderingStyleRawValue: Int
    }

    private struct ForecastRequestKey: Equatable {
        let chartRevision: Int
        let refreshRevision: Int
        let context: RootHomeForecastContext
        let sceneIsActive: Bool
    }

    // MARK: - State

    @Environment(\.colorScheme) private var systemAppearance
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var stateModel: RootHomeStateModel
    @ObservedObject private var sensorHealthIssueManager: SensorHealthIssueManager
    @StateObject private var glucoseChartStateManager: GlucoseChartStateManager
    @StateObject private var miniChartStateManager: GlucoseChartStateManager
    @StateObject private var scrollCoordinator: GlucoseChartScrollCoordinator
    @StateObject private var historicalDataCache: RootHomeHistoricalDataCache

    private let coreDataManager: CoreDataManager
    private let nightscoutSyncManager: NightscoutSyncManager
    private let forecastDataAdapter: GlucoseForecastDataAdapter
    private let penCalculatorQuickActionRequest: UUID?
    private let penCalculatorQuickActionDeliveryRevision: Int
    private let allowsCalculatorQuickAction: Bool
    private let consumeCalculatorQuickAction: (UUID) -> Void
    @State private var selectedRange: RootHomeChartRange
    @State private var isLoadingChart = false
    @State private var isBackgroundLoadingChart = false
    @State private var showOriginalBGReadingsOnly = false
    @State private var chartYAxisResetRevision = 0
    @State private var showsExpandedIPadChart = false
    @ObservedObject private var cartridge = PenCartridgeMonitor.shared
    @State private var showsCartridgeDetails = false
    @State private var showsPenCalculator = false
    @State private var opensCalculatorForCartridgeChange = false
    // The sheet can rebuild its content as the review keyboard closes. Keep the
    // accepted draft and the one-shot camera intent at the presentation owner.
    private enum FoodLaunch {
        case library
        case scan(FoodCameraPreparation, PenDoseCalculatorViewModel)
        case reviewed(PenDoseCalculatorViewModel)
    }
    @State private var opensInsulinFirst = false
    @State private var foodLaunch: FoodLaunch?
    @State private var repeatMeal = RootHomeRepeatMeal()
    @State private var repeatMealChanged = false
    @State private var foodSaveNotice: String?
    @State private var bolusReceipt: String?
    @State private var penCalculatorSheetVisible = false
    @State private var calculatorApplicationIsActive = UIApplication.shared.applicationState == .active
    @State private var healthTherapySelectionSignature = ""
    @ObservedObject private var alertAccess = PhoneAlertAccess.shared
    @AppStorage(DiscreetAlertPeriod.stateKey) private var discreetData: Data?
    @State private var forecastPresentation = RootHomeForecastPresentationState()
    @State private var forecastHomeIsVisible = false
    @State private var forecastDataRevision = 0
    @State private var homePresentationTime = Date()
    @State private var confirmedForecastNonHealthRevision = 0
    @State private var forecastReadyTherapyRevision: Int?
    @AppStorage(UserDefaults.Key.glucoseForecastHorizonMinutes.rawValue) private var forecastHorizonMinutes = 60
    @AppStorage(UserDefaults.Key.glucoseForecastManualSensitivityMgdlPerUnit.rawValue) private var forecastManualISF = 0.0
    @AppStorage(UserDefaults.Key.glucoseForecastManualCarbRatioGramsPerUnit.rawValue) private var forecastManualCarbRatio = 0.0
    @AppStorage("localInsulinPeak") private var forecastInsulinPeak = 75.0
    @AppStorage("localCarbDuration") private var forecastCarbDuration = 240.0
    @AppStorage(UserDefaults.Key.therapyDataSourceType.rawValue) private var forecastTherapySource = 0
    @AppStorage(UserDefaults.KeysCharts.chartWidthInHours.rawValue) private var chartWidthInHours = ConstantsGlucoseChart.defaultChartWidthInHours
    @AppStorage("homeExpandedStatistics") private var expandedStatistics = false
    @AppStorage("showTherapySummary") private var showTherapySummary = UserDefaults.standard.showTherapySummary
    @AppStorage(UserDefaults.Key.miniChartHoursToShow.rawValue) private var miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow1
    @AppStorage(UserDefaults.Key.showTreatmentsOnChart.rawValue) private var hideTreatmentsOnChart = false
    @AppStorage(UserDefaults.Key.showOriginalBGReadings.rawValue) private var hideOriginalBGReadings = false
    @AppStorage(UserDefaults.Key.enableAdjustment.rawValue) private var enableAdjustment = false
    @AppStorage(UserDefaults.Key.enableSmoothing.rawValue) private var enableSmoothing = false
    @AppStorage(UserDefaults.Key.automaticBasalRenderingStyle.rawValue) private var automaticBasalRenderingStyleRawValue = AutomaticBasalRenderingStyle.deliveredDoses.rawValue

    private let actions: RootHomeActions
    private let chartRefreshTimer = Timer.publish(every: ConstantsHomeView.updateHomeViewIntervalInSeconds, on: .main, in: .common).autoconnect()
    @State private var clockRevision: UInt = 0

    private var visibleClockRevision: UInt? {
        guard state.visibility.showsClock,
              RootHomeChartRefresh.timerIsActive(isVisible: forecastHomeIsVisible, phase: scenePhase) else { return nil }
        return clockRevision
    }
    private var currentHealthTherapySelectionSignature: String {
        let importer = HealthKitTherapyImportManager.shared
        return "\(importer.isEnabled(.insulin))|\(importer.selectedSource(.insulin)?.bundleIdentifier ?? "")|"
            + "\(importer.isEnabled(.carbohydrates))|\(importer.selectedSource(.carbohydrates)?.bundleIdentifier ?? "")"
    }
    private var effectiveForecastHorizonMinutes: Int {
        forecastHorizonMinutes == 0 || forecastHorizonMinutes == 120 ? forecastHorizonMinutes : 60
    }
    private var forecastContext: RootHomeForecastContext {
        RootHomeForecastContext(
            therapyRevision: TherapyMetricsManager.shared.forecastInputChangeRevision,
            horizonMinutes: effectiveForecastHorizonMinutes,
            manualSensitivityMgdlPerUnit: forecastManualISF,
            manualCarbRatioGramsPerUnit: forecastManualCarbRatio,
            insulinPeak: forecastInsulinPeak,
            carbDuration: forecastCarbDuration,
            therapySource: forecastTherapySource,
            healthTherapySelectionSignature: healthTherapySelectionSignature,
            localTherapySourceSignature: GlucoseForecastDataAdapter.presentationInputSignature(
                horizonMinutes: effectiveForecastHorizonMinutes),
            adjustmentEnabled: enableAdjustment,
            smoothingEnabled: enableSmoothing,
            presentationInputSignature: GlucoseForecastDataAdapter.presentationInputSignature(
                horizonMinutes: effectiveForecastHorizonMinutes)
        )
    }
    /// SwiftUI cancels an older task before publishing a forecast from superseded inputs.
    private var forecastRequestKey: ForecastRequestKey {
        var context = forecastContext
        if let completed = forecastPresentation.completed,
           context.matchesDuringRoutineRefresh(completed.context),
           (HealthKitTherapyImportManager.shared.routineRefreshState()?.allEnabledKindsCommitted == false
                && confirmedForecastNonHealthRevision == TherapyMetricsManager.shared.nonHealthTreatmentChangeRevision
            || TherapyMetricsManager.shared.pendingHomeTreatmentCommitState() != nil) {
            context.therapyRevision = completed.context.therapyRevision
        }
        return ForecastRequestKey(chartRevision: state.chartRevision,
                           refreshRevision: forecastDataRevision,
                           context: context,
                           sceneIsActive: scenePhase == .active)
    }
    private static let pannedReadingDateFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.amSymbol = ConstantsUI.timeFormatAM
        dateFormatter.pmSymbol = ConstantsUI.timeFormatPM
        dateFormatter.setLocalizedDateFormatFromTemplate(ConstantsGlucoseChart.dateFormatLatestChartPointWhenPanning)

        return dateFormatter
    }()

    // MARK: - Initialisation

    init(
        stateModel: RootHomeStateModel,
        sensorHealthIssueManager: SensorHealthIssueManager,
        coreDataManager: CoreDataManager,
        nightscoutSyncManager: NightscoutSyncManager,
        actions: RootHomeActions,
        penCalculatorQuickActionRequest: UUID? = nil,
        penCalculatorQuickActionDeliveryRevision: Int = 0,
        allowsCalculatorQuickAction: Bool = true,
        consumeCalculatorQuickAction: @escaping (UUID) -> Void = { _ in },
        miniChartStateManager: GlucoseChartStateManager? = nil
    ) {
        let initialRange = RootHomeChartRange.closest(to: UserDefaults.standard.chartWidthInHours)

        self.stateModel = stateModel
        self.sensorHealthIssueManager = sensorHealthIssueManager
        self.actions = actions
        self.coreDataManager = coreDataManager
        self.nightscoutSyncManager = nightscoutSyncManager
        self.penCalculatorQuickActionRequest = penCalculatorQuickActionRequest
        self.penCalculatorQuickActionDeliveryRevision = penCalculatorQuickActionDeliveryRevision
        self.allowsCalculatorQuickAction = allowsCalculatorQuickAction
        self.consumeCalculatorQuickAction = consumeCalculatorQuickAction
        self.forecastDataAdapter = GlucoseForecastDataAdapter(coreDataManager: coreDataManager)
        // only the main chart can show sensor noise background bands. The mini-chart keeps the
        // same clean overview behaviour and does not need the extra Core Data fetch.
        _glucoseChartStateManager = StateObject(wrappedValue: GlucoseChartStateManager(coreDataManager: coreDataManager, nightscoutSyncManager: nightscoutSyncManager, showsSensorNoiseBands: true))
        _miniChartStateManager = StateObject(wrappedValue: miniChartStateManager ?? GlucoseChartStateManager(coreDataManager: coreDataManager, nightscoutSyncManager: nightscoutSyncManager, loadMode: .miniChart))
        _scrollCoordinator = StateObject(wrappedValue: GlucoseChartScrollCoordinator(visibleTimeInterval: initialRange.timeInterval))
        _historicalDataCache = StateObject(wrappedValue: RootHomeHistoricalDataCache(coreDataManager: coreDataManager))
        _selectedRange = State(initialValue: initialRange)
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            ConstantsAppColors.background
                .ignoresSafeArea()

            rootContent()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .environment(\.colorScheme, state.usesScreenLockNightLayout ? .dark : systemAppearance)
        .onAppear {
            forecastHomeIsVisible = true
            calculatorApplicationIsActive = UIApplication.shared.applicationState == .active
            homePresentationTime = Date()
            healthTherapySelectionSignature = currentHealthTherapySelectionSignature
            scrollCoordinator.resetToNow()
            if state.usesScreenLockNightLayout {
                applyClockModeState(isEnabled: true)
            } else if UIDevice.current.userInterfaceIdiom != .pad {
                refreshChartRangeFromStoredSettings()
            }
            requestChartState(forceReset: true)
            requestMiniChartState(forceReset: true)
            openPendingCalculatorQuickAction(calculatorQuickActionDelivery)
        }
        .onChange(of: calculatorQuickActionDelivery) { delivery in
            guard delivery.request != nil else { return }
            trace("calculator shortcut Home delivery ready=%{public}d requested=%{public}d visible=%{public}d",
                log: homeCalculatorShortcutLog, category: ConstantsLog.categoryRootView,
                type: .info, delivery.isReady ? 1 : 0,
                delivery.isAlreadyPresented ? 1 : 0, delivery.isVisible ? 1 : 0)
            openPendingCalculatorQuickAction(delivery)
        }
        .onDisappear {
            forecastHomeIsVisible = false
            scrollCoordinator.stopDeceleration()
            glucoseChartStateManager.cleanUpMemory()
            miniChartStateManager.cleanUpMemory()
            historicalDataCache.cleanUpMemory()
        }
        .onReceive(chartRefreshTimer) { _ in
            guard RootHomeChartRefresh.timerIsActive(isVisible: forecastHomeIsVisible, phase: scenePhase) else { return }
            refreshChartsForTimer(at: Date())
        }
        .onReceive(NotificationCenter.default.publisher(for: HealthKitTherapyImportManager.statusDidChange)) { _ in
            homePresentationTime = Date()
            let signature = currentHealthTherapySelectionSignature
            if signature != healthTherapySelectionSignature {
                healthTherapySelectionSignature = signature
                forecastDataRevision &+= 1
                requestChartState(forceReset: true, showsLoading: false)
            } else if HealthKitTherapyImportManager.shared.routineRefreshState() == nil
                        || HealthKitTherapyImportManager.shared.routineRefreshState()?.allEnabledKindsCommitted == true
                           && forecastPresentation.completed?.context.therapyRevision != forecastContext.therapyRevision {
                forecastDataRevision &+= 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { _ in
            let routine = HealthKitTherapyImportManager.shared.routineRefreshState()
            if routine?.allEnabledKindsCommitted != false
                && TherapyMetricsManager.shared.pendingHomeTreatmentCommitState() == nil {
                forecastDataRevision &+= 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: GlucoseForecastMLManager.modelDidChange)) { _ in
            // Reuse the cached authoritative engine result with the newly activated
            // local model; no glucose or treatment state is changed.
            forecastDataRevision &+= 1
        }
        .onChange(of: presentedForecastLog?.deduplicationKey) { key in
            // Recheck visibility/current data at delivery. A chart can catch up after
            // the calculation task finishes; no timer or second inference is needed.
            guard let key, let snapshot = presentedForecastLog,
                  snapshot.deduplicationKey == key else { return }
            GlucoseForecastLog.shared.enqueue(snapshot)
        }
        .task(id: forecastRequestKey) {
            let context = forecastContext
            guard context.horizonMinutes != 0 else {
                GlucoseForecastMLManager.lastHomeScenarioReference = nil
                forecastPresentation = RootHomeForecastPresentationState()
                return
            }
            // Backgrounding cancels forecast work, but must not erase a still-valid result.
            // The presentation gate checks reading age, sensor, chart tail and therapy context.
            guard scenePhase == .active else { return }
            let requestedAt = Date()
            let outcome = await forecastDataAdapter.forecastForPresentation(horizonMinutes: context.horizonMinutes)
            guard !Task.isCancelled else { return }
            let routine = HealthKitTherapyImportManager.shared.routineRefreshState()
            let pendingCommit = TherapyMetricsManager.shared.pendingHomeTreatmentCommitState()
            if (routine?.allEnabledKindsCommitted == false || pendingCommit != nil),
               outcome.result.reason != nil,
               let completed = forecastPresentation.completed, completed.result.reason == nil,
               (pendingCommit != nil || confirmedForecastNonHealthRevision
                    == TherapyMetricsManager.shared.nonHealthTreatmentChangeRevision),
               context.matchesDuringRoutineRefresh(completed.context) {
                return
            }
            forecastPresentation.accept(outcome, context: context, requestedAt: requestedAt)
            GlucoseForecastMLManager.lastHomeScenarioReference = nil
            if context == forecastContext,
               !TherapyMetricsManager.shared.hasUncommittedForecastInputChanges,
               !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.insulin),
               !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.carbohydrates) {
                forecastReadyTherapyRevision = context.therapyRevision
                if let inputs = outcome.mlReferenceInputs {
                    GlucoseForecastMLManager.lastHomeScenarioReference = GlucoseForecastMLScenarioReference(result: outcome.result,
                        inputs: inputs, context: context)
                }
            }
            if outcome.result.reason == nil {
                confirmedForecastNonHealthRevision = TherapyMetricsManager.shared.nonHealthTreatmentChangeRevision
            }
        }
        .task(id: scenePhase == .active ? HealthKitTherapyImportManager.shared.routineRefreshState()?.generation : nil) {
            guard scenePhase == .active,
                  let refresh = HealthKitTherapyImportManager.shared.routineRefreshState() else { return }
            let remaining = refresh.startedAt.addingTimeInterval(30).timeIntervalSinceNow
            if remaining > 0 {
                do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            homePresentationTime = Date()
            TherapyMetricsManager.shared.publishStatusChange()
        }
        .task(id: scenePhase == .active ? TherapyMetricsManager.shared.pendingHomeTreatmentCommitState()?.generation : nil) {
            guard scenePhase == .active,
                  let pending = TherapyMetricsManager.shared.pendingHomeTreatmentCommitState() else { return }
            let remaining = pending.startedAt.addingTimeInterval(30).timeIntervalSinceNow
            if remaining > 0 {
                do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            homePresentationTime = Date()
            TherapyMetricsManager.shared.publishStatusChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            clockRevision &+= 1
        }
        .task(id: visibleClockRevision) {
            guard visibleClockRevision != nil else { return }
            // Only drives the HH:mm label. Chart freshness, alarms and sensor
            // processing keep their independent clocks.
            while !Task.isCancelled {
                let now = Date()
                stateModel.updateClock(now: now)
                let delay = RootHomeChartRefresh.nextClockTick(after: now).timeIntervalSince(now)
                do { try await Task.sleep(nanoseconds: UInt64(max(0.01, delay) * 1_000_000_000)) }
                catch { return }
            }
        }
        .onReceive(scrollCoordinator.$endDate.throttle(for: .milliseconds(120), scheduler: RunLoop.main, latest: true)) { endDate in
            requestChartStateIfNeeded()
            prepareHistoricalDataIfNeeded(at: endDate)
        }
        .onReceive(nightscoutSyncManager.$deviceStatus.receive(on: RunLoop.main)) { _ in
            if scrollCoordinator.isShowingCurrentTimeRange {
                historicalDataCache.reset()
            }
            actions.refreshPumpAndLoopStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .nightscoutFollowerGapFillDidMergeHistory)) { _ in
            historicalDataCache.reset()
            prepareHistoricalDataIfNeeded(at: endDate)

            // Normal live-data invalidation reloads only the recent chart-cache tail. Gap fill can
            // insert readings or treatments anywhere in its 72-hour audit window, so discard both
            // chart caches once after a successful merge to make every recovered point visible.
            requestChartState(forceReset: true, showsLoading: false)
            requestMiniChartState(forceReset: true)
        }
        // Home state already reads the current CareLink snapshot during refresh. Ignore each
        // subscription's replay so rebuilding this view cannot start a publish and rebuild loop.
        .onReceive(
            CareLinkAccountState.shared.$snapshot.map(\.pump).removeDuplicates().dropFirst().receive(on: RunLoop.main)
        ) { _ in
            guard UserDefaults.standard.dataFlowPolicy.importsTherapyFromCareLink else { return }
            actions.refreshPumpAndLoopStatus()
        }
        .onReceive(
            CareLinkAccountState.shared.$snapshot.map(\.metadata).removeDuplicates().dropFirst().receive(on: RunLoop.main)
        ) { _ in
            guard !UserDefaults.standard.isMaster,
                  UserDefaults.standard.followerDataSourceType == .careLink
            else { return }
            actions.refreshPumpAndLoopStatus()
        }
        .onReceive(
            CareLinkAccountState.shared.$snapshot.map(\.status).removeDuplicates().dropFirst().receive(on: RunLoop.main)
        ) { _ in
            guard !UserDefaults.standard.isMaster,
                  UserDefaults.standard.followerDataSourceType == .careLink
            else { return }
            actions.refreshPumpAndLoopStatus()
        }
        .onReceive(
            CareLinkAccountState.shared.$snapshot
                .map(\.lastPumpHistoryImportAt)
                .removeDuplicates()
                .dropFirst()
                .receive(on: RunLoop.main)
        ) { date in
            guard date != nil, UserDefaults.standard.dataFlowPolicy.importsTherapyFromCareLink else { return }
            historicalDataCache.reset()
            prepareHistoricalDataIfNeeded(at: endDate)
        }
        .onChange(of: selectedRange) { newRange in
            // Clock Mode temporarily uses its presentation range without replacing the user's
            // stored range.
            if !state.usesScreenLockNightLayout {
                chartWidthInHours = newRange.rawValue
            }
            scrollCoordinator.setVisibleTimeInterval(newRange.timeInterval)
            requestChartState(forceReset: true)
            prepareHistoricalDataIfNeeded(at: endDate)
        }
        .onChange(of: chartWidthInHours) { _ in
            guard !state.usesScreenLockNightLayout else { return }

            refreshChartRangeFromStoredSettings()
        }
        .onChange(of: state.usesScreenLockNightLayout) { isEnabled in
            applyClockModeState(isEnabled: isEnabled)
        }
        .onChange(of: state.visibility.showsMiniChart) { showsMiniChart in
            // Legacy onChange captures the previous view. Use the callback's new visibility
            // when showing the overview, and discard history that may have changed while hidden.
            requestMiniChartState(forceReset: true, showsMiniChart: showsMiniChart)
        }
        .onChange(of: miniChartHoursToShow) { _ in
            requestMiniChartState(forceReset: true)
        }
        .onChange(of: chartSeriesSettings) { _ in
            requestChartState(forceReset: false)
        }
        .onChange(of: state.chartRevision) { _ in
            refreshChartsForDataChange()
        }
        .onChange(of: state.chartResetToNowRevision) { _ in
            resetChartsToNow()
        }
        .onChange(of: scenePhase) { newPhase in
            guard newPhase == .active else { return }

            homePresentationTime = Date()
            // Opening the calculator already resets Home to now. Avoid doing that twice
            // when a shortcut arrives during the foreground transition.
            if penCalculatorQuickActionRequest == nil || !calculatorQuickActionIsReady {
                resetChartsToNow()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // UIApplication's getter is not observable. Publish the activation so either
            // UIKit/SwiftUI event order produces a new, current delivery snapshot.
            calculatorApplicationIsActive = true
            if penCalculatorQuickActionRequest != nil && showsPenCalculator && !penCalculatorSheetVisible {
                // SwiftUI can drop a sheet request made during foreground transition.
                // Clear the stale binding; its change event requests the same sheet again.
                trace("calculator shortcut retry after activation", log: homeCalculatorShortcutLog,
                    category: ConstantsLog.categoryRootView, type: .info)
                showsPenCalculator = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            calculatorApplicationIsActive = false
        }
        .task(id: cartridgeOpenRequest) { presentCartridgeIfReady() }
        .onReceive(NotificationCenter.default.publisher(for: MealPlanReminderCoordinator.presentationDidDismiss)) { _ in
            presentCartridgeIfReady()
        }
        .sheet(isPresented: $showsCartridgeDetails, onDismiss: MealPlanReminderCoordinator.presentationFinished) {
            NavigationStack {
                PenCartridgeDetailView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Luk") { showsCartridgeDetails = false }
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $showsExpandedIPadChart, onDismiss: MealPlanReminderCoordinator.presentationFinished) {
            expandedIPadChart
        }
        .alert("Måltidet er gemt", isPresented: Binding(
            get: { foodSaveNotice != nil && !penCalculatorSheetVisible },
            set: { if !$0 { foodSaveNotice = nil } }
        )) {
            Button("OK") { foodSaveNotice = nil }
        } message: { Text(foodSaveNotice ?? "") }
        .sheet(isPresented: $showsPenCalculator, onDismiss: {
            opensCalculatorForCartridgeChange = false
            opensInsulinFirst = false
            foodLaunch = nil
            MealPlanReminderCoordinator.presentationFinished()
        }) {
            calculatorSheet
                .onAppear {
                    penCalculatorSheetVisible = true
                    if let request = penCalculatorQuickActionRequest {
                        trace("calculator shortcut sheet appeared", log: homeCalculatorShortcutLog,
                            category: ConstantsLog.categoryRootView, type: .info)
                        consumeCalculatorQuickAction(request)
                    }
                }
                .onDisappear {
                    penCalculatorSheetVisible = false
                }
        }
        .modifier(BolusReceiptBanner(message: $bolusReceipt,
            blocked: state.isScreenLocked || state.usesScreenLockNightLayout || penCalculatorSheetVisible || foodSaveNotice != nil))
    }

    @ViewBuilder
    private func rootContent() -> some View {
        if state.usesScreenLockNightLayout {
            GeometryReader { geometry in
                nightLockContent(size: geometry.size)
                    .onAppear {
                        applyClockModeRange(for: geometry.size)
                    }
                    .onChange(of: geometry.size) { newSize in
                        applyClockModeRange(for: newSize)
                    }
            }
        } else if UIDevice.current.userInterfaceIdiom == .pad {
            GeometryReader { geometry in
                Group {
                    if IPadLayoutClass.resolve(
                        isPad: true,
                        width: geometry.size.width,
                        usesAccessibilityText: dynamicTypeSize.isAccessibilitySize
                    ) == .compact {
                        phoneContent(size: geometry.size)
                    } else {
                        ipadContent(size: geometry.size)
                    }
                }
                .onAppear {
                    applyIPadChartRange(for: geometry.size)
                }
                .onChange(of: geometry.size) { newSize in
                    applyIPadChartRange(for: newSize)
                }
            }
        } else {
            GeometryReader { geometry in phoneContent(size: geometry.size) }
        }
    }

    /// Keeps the established iPhone Clock Mode hierarchy isolated while giving iPad a horizontal,
    /// equal-width pair of large readouts above the chart.
    @ViewBuilder
    private func nightLockContent(size: CGSize) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if size.width > size.height {
                ipadLandscapeNightLockContent(size: size)
            } else {
                ipadPortraitNightLockContent(size: size)
            }
        } else {
            phoneNightLockContent(size: size)
        }
    }

    /// Gives the two iPhone night-time readouts enough height for their oversized fonts to scale to
    /// the complete content width. The chart remains flexible and receives all remaining space.
    private func phoneNightLockContent(size: CGSize) -> some View {
        let contentWidth = max(size.width - (Layout.screenHorizontalMargin * 2), 0)

        return VStack(spacing: Layout.sectionSpacing) {
            homeHeader

            VStack(spacing: Layout.rowSpacing) {
                glucoseStatusRow(
                    spacing: 0,
                    height: contentWidth * Layout.nightLockReadoutHeightWidthRatio
                )

                screenLockMainChart
                    .frame(maxHeight: .infinity)
                    .layoutPriority(1)

                if state.visibility.showsClock {
                    RootHomeClockView(text: state.controls.clockText)
                        .frame(height: contentWidth * Layout.nightLockReadoutHeightWidthRatio)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, Layout.screenHorizontalMargin)
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.easeOut(duration: 0.22), value: sensorHealthIssueManager.visibleIssue?.id)
    }

    /// iPad Clock Mode keeps the same readout components as iPhone, but places glucose and time in
    /// balanced columns that remain readable from a distance. The chart receives all remaining
    /// height and therefore continues to adapt to Stage Manager and split-view resizing.
    private func ipadLandscapeNightLockContent(size: CGSize) -> some View {
        let contentWidth = max(size.width - 40, 0)
        let readoutWidth = max(
            (contentWidth - Layout.ipadNightLockReadoutSpacing) / 2,
            0
        )
        let readoutHeight = min(
            readoutWidth * Layout.ipadNightLockReadoutHeightWidthRatio,
            Layout.ipadNightLockMaximumReadoutHeight
        )

        return VStack(spacing: Layout.sectionSpacing) {
            homeHeader

            VStack(spacing: Layout.rowSpacing) {
                HStack(spacing: Layout.ipadNightLockReadoutSpacing) {
                    RootHomeGlucoseReadingView(
                        state: glucoseDisplayState,
                        isScreenLocked: true,
                        nightLockStatus: nightLockStatus
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if state.visibility.showsClock {
                        RootHomeClockView(text: state.controls.clockText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: readoutHeight)

                screenLockMainChart
                    .frame(maxHeight: .infinity)
                    .layoutPriority(1)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.easeOut(duration: 0.22), value: sensorHealthIssueManager.visibleIssue?.id)
    }

    /// Portrait keeps the iPhone ordering, but caps each oversized readout to preserve a useful
    /// chart height on iPad and in resizable windows.
    private func ipadPortraitNightLockContent(size: CGSize) -> some View {
        let contentWidth = max(size.width - 40, 0)
        let readoutWidth = min(
            contentWidth,
            Layout.ipadPortraitNightLockMaximumReadoutWidth,
            size.height * Layout.ipadPortraitNightLockReadoutWidthHeightFraction
        )
        let readoutHeight = readoutWidth * Layout.nightLockReadoutHeightWidthRatio

        return VStack(spacing: Layout.sectionSpacing) {
            homeHeader

            VStack(spacing: Layout.rowSpacing) {
                RootHomeGlucoseReadingView(
                    state: glucoseDisplayState,
                    isScreenLocked: true,
                    nightLockStatus: nightLockStatus
                )
                .frame(width: readoutWidth, height: readoutHeight)

                screenLockMainChart
                    .frame(maxHeight: .infinity)
                    .layoutPriority(1)

                if state.visibility.showsClock {
                    RootHomeClockView(text: state.controls.clockText)
                        .frame(width: readoutWidth, height: readoutHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.easeOut(duration: 0.22), value: sensorHealthIssueManager.visibleIssue?.id)
    }

    @ViewBuilder private func phoneContent(size: CGSize) -> some View {
        let needsStatusSpace = !state.controls.alarmPauses.isEmpty || sensorHealthIssueManager.visibleIssue != nil
        let discreetVisible = DiscreetAlertPeriod.decode(discreetData).map { $0.until > Date() } == true
        let needsRoom = dynamicTypeSize >= .xxLarge || size.height < 700 || needsStatusSpace
            || alertAccess.actionNeeded || discreetVisible
            || (repeatMeal.meal != nil && size.height < 770)
            || (expandedStatistics && state.visibility.showsStatistics && size.height < 830)
        if needsRoom {
            ScrollView {
                phoneSections(chartHeight: min(300, max(180, size.height * 0.36)))
            }
        } else {
            phoneSections(chartHeight: nil)
        }
    }

    private func phoneSections(chartHeight: CGFloat?) -> some View {
        let loop = loopDisplayState
        return VStack(spacing: 6) {
            homeHeader
            AlertAccessAction()
            DiscreetAlertStatusView(controls: false)
            RootHomeAlarmPauseStatusView(pauses: state.controls.alarmPauses, openSnooze: actions.showSnooze)
            if UIDevice.current.userInterfaceIdiom == .phone {
                RootHomeMealQuietStatusView(openSnooze: actions.showSnooze)
            }
            glucoseStatusRow
            if !state.isScreenLocked, !loop.isHistorical, !state.usesScreenLockNightLayout {
                lowHelp
                WatchMirrorHome()
            }

            mainChart
                .frame(minHeight: chartHeight ?? 144, maxHeight: chartHeight ?? .infinity)

            if state.visibility.showsMiniChart {
                miniChart
            }

            if showsTherapyRow(loop) {
                if loop.showsIOB || loop.showsCOB || loop.showsAIDStatus {
                    RootHomeLoopView(state: loop, actions: actions)
                }
                if showsCalculatorShortcut(loop) {
                    let key = repeatMealKey
                    RootHomeEntryActions(openCalculator: { showsPenCalculator = true },
                                         openFoodCamera: openFoodCamera,
                                         openMeals: openMeals,
                                         openInsulin: { opensInsulinFirst = true; showsPenCalculator = true },
                                         currentReading: state.isScreenLocked || !scrollCoordinator.isShowingCurrentTimeRange
                                            ? nil : state.glucose.currentReading)
                        .task(id: key) {
                            guard !Task.isCancelled, let key, repeatMeal.key != key else { return }
                            repeatMeal.refresh(for: key) {
                                RootHomeRepeatMeal.candidate(in: newMealCalculator(), at: .now)
                            }
                        }
                        .alert("Måltidet er ændret", isPresented: $repeatMealChanged) {
                            Button("OK", role: .cancel) {}
                        } message: { Text("Tjek den aktuelle portion, før du vælger igen.") }
                    if let key, repeatMeal.key == key, let meal = repeatMeal.meal {
                        RootHomeRepeatMealButton(meal: meal, currentReading: state.glucose.currentReading) {
                            openRepeatedMeal(meal, key: key)
                        }
                    }
                }
            }

            cartridgeRow
            lowerStatusContent()
        }
        .padding(.horizontal, Layout.screenHorizontalMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.22), value: sensorHealthIssueManager.visibleIssue?.id)
    }

    /// The iPad Home screen is a vertical clinical dashboard in every orientation. Rotation only
    /// changes section proportions. It never trades chart width for an independent status rail.
    @ViewBuilder
    private func ipadContent(size: CGSize) -> some View {
        if size.width > size.height {
            ipadLandscapeContent(size: size)
        } else {
            ipadPortraitContent(size: size)
        }
    }

    /// Landscape prioritizes the live glucose timeline. The mini-chart keeps its own intrinsic
    /// height and the main chart receives all remaining vertical space.
    private func ipadLandscapeContent(size: CGSize) -> some View {
        VStack(spacing: 12) {
            homeHeader

            ipadGlanceBand(availableWidth: max(size.width - 40, 0))

            VStack(spacing: Layout.bottomRowSpacing) {
                ipadPreChartStatusContent
            }

            expandableMainChart(showsExpansionButton: true)
                .frame(maxHeight: .infinity)
                .layoutPriority(1)

            if state.visibility.showsMiniChart {
                miniChart
            }

            ipadDataSourceContent
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.easeOut(duration: 0.22), value: sensorHealthIssueManager.visibleIssue?.id)
    }

    private func ipadPortraitContent(size: CGSize) -> some View {
        VStack(spacing: 16) {
            homeHeader

            ipadGlanceBand(availableWidth: max(size.width - 40, 0))

            VStack(spacing: Layout.bottomRowSpacing) {
                ipadPreChartStatusContent
            }

            expandableMainChart(showsExpansionButton: false)
                .frame(maxHeight: .infinity)
                .layoutPriority(1)

            if state.visibility.showsMiniChart {
                miniChart
            }

            ipadDataSourceContent

            ipadAGP
                .frame(height: Layout.ipadPortraitAGPHeight)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.easeOut(duration: 0.22), value: sensorHealthIssueManager.visibleIssue?.id)
    }

    private var ipadAGP: some View {
        IPadHomeAGPView(
            coreDataManager: coreDataManager,
            nightscoutSyncManager: nightscoutSyncManager,
            refreshRevision: state.chartRevision
        )
    }

    @ViewBuilder private func ipadGlanceBand(availableWidth: CGFloat) -> some View {
        // Card height, visibility and contents must use the same resolved snapshot.
        let loop = loopDisplayState
        let cardHeight = ipadGlanceCardHeight(loop)
        if availableWidth < 720 || dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                ipadCurrentStatusCard(loop: loop)

                if state.visibility.showsStatistics {
                    ipadStatisticsCard()
                }
            }
        } else {
            let cardWidth = state.visibility.showsStatistics
                ? max((availableWidth - Layout.ipadGlanceCardSpacing) / 2, 0)
                : availableWidth
            let currentStatusHorizontalPadding = ipadGlanceCardHorizontalPadding(for: cardWidth)

            HStack(alignment: .top, spacing: Layout.ipadGlanceCardSpacing) {
                ipadCurrentStatusCard(
                    loop: loop,
                    height: cardHeight,
                    horizontalPadding: currentStatusHorizontalPadding,
                    pumpGlucoseSpacing: ipadPumpGlucoseSpacing(
                        for: cardWidth,
                        horizontalPadding: currentStatusHorizontalPadding
                    )
                )
                    .frame(width: cardWidth)

                if state.visibility.showsStatistics {
                    ipadStatisticsCard(height: cardHeight)
                        .frame(width: cardWidth)
                }
            }
        }
    }

    private func ipadGlanceCardHeight(_ loop: RootHomeLoopState) -> CGFloat {
        let currentStatusHeight = Layout.glucoseStatusRowHeight
            + (Layout.ipadGlanceCardVerticalPadding * 2)
            + (showsTherapyRow(loop) ? Layout.ipadLoopRowSpacing
                + (showsCalculatorShortcut(loop)
                    ? Layout.ipadCalculatorRowHeight : Layout.ipadLoopRowHeight) : 0)

        guard state.visibility.showsStatistics else { return currentStatusHeight }

        let statisticsHeight = RootHomeStatisticsView.preferredHeight(
            for: Layout.ipadStatisticsTextScale,
            metricSpacing: Layout.ipadStatisticsMetricSpacing
        )
            + (Layout.ipadStatisticsCardVerticalPadding * 2)

        return max(currentStatusHeight, statisticsHeight)
    }

    private func ipadGlanceCardHorizontalPadding(for cardWidth: CGFloat) -> CGFloat {
        let widthRange = Layout.ipadGlanceCardPreferredWidthForPadding
            - Layout.ipadGlanceCardMinimumWidthForPadding
        let widthProgress = (cardWidth - Layout.ipadGlanceCardMinimumWidthForPadding) / widthRange
        let clampedProgress = min(max(widthProgress, 0), 1)

        return Layout.ipadGlanceCardMinimumHorizontalPadding
            + ((Layout.ipadGlanceCardHorizontalPadding - Layout.ipadGlanceCardMinimumHorizontalPadding) * clampedProgress)
    }

    private func ipadPumpGlucoseSpacing(
        for cardWidth: CGFloat,
        horizontalPadding: CGFloat
    ) -> CGFloat {
        guard showsPumpPanel else { return 0 }

        let availableSpacing = cardWidth
            - (horizontalPadding * 2)
            - RootHomePumpView.preferredWidth
            - Layout.ipadMinimumGlucoseReadingWidth

        return min(Layout.ipadPumpGlucoseSpacing, max(availableSpacing, 0))
    }

    @ViewBuilder private var lowHelp: some View {
        if UserDefaults.standard.isMaster && !state.isScreenLocked && !state.usesScreenLockNightLayout {
            HomeLowHelp(canOpenCalculator: showsCalculatorShortcut(state.loop)) {
                guard !showsPenCalculator, showsCalculatorShortcut(state.loop) else { return }
                foodLaunch = nil
                opensCalculatorForCartridgeChange = false
                showsPenCalculator = true
            }
        }
    }

    private func ipadCurrentStatusCard(
        loop: RootHomeLoopState,
        height: CGFloat? = nil,
        horizontalPadding: CGFloat = Layout.ipadGlanceCardHorizontalPadding,
        pumpGlucoseSpacing: CGFloat = Layout.ipadPumpGlucoseSpacing
    ) -> some View {
        VStack(spacing: Layout.ipadLoopRowSpacing) {
            glucoseStatusRow(spacing: pumpGlucoseSpacing)
            if !loop.isHistorical { lowHelp }

            if showsTherapyRow(loop) {
                RootHomeLoopView(state: loop, actions: actions,
                    showsCalculatorShortcut: showsCalculatorShortcut(loop),
                    onBolusCalculator: { opensInsulinFirst = true; showsPenCalculator = true },
                    onFoodCamera: openFoodCamera)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, Layout.ipadGlanceCardVerticalPadding)
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .background(ConstantsAppColors.homePanelBackground)
        .clipShape(RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
    }

    private func ipadStatisticsCard(height: CGFloat? = nil) -> some View {
        RootHomeStatisticsView(
            state: state.statistics,
            statisticsDays: state.controls.statisticsDays,
            statisticsDaysChanged: actions.statisticsDaysChanged,
            action: actions.cycleStatisticsType,
            textScale: Layout.ipadStatisticsTextScale,
            metricSpacing: Layout.ipadStatisticsMetricSpacing,
            pieSpacing: Layout.ipadStatisticsPieSpacing
        )
            .padding(.horizontal, 10)
            .padding(.vertical, Layout.ipadStatisticsCardVerticalPadding)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(ConstantsAppColors.homePanelBackground)
            .clipShape(RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
    }

    @ViewBuilder private var homeHeader: some View {
        RootHomeToolbarView(
            state: state,
            actions: actions,
            beginOriginalGlucosePeek: beginOriginalGlucosePeek,
            endOriginalGlucosePeek: endOriginalGlucosePeek
        )

        if let issue = sensorHealthIssueManager.visibleIssue {
            SensorHealthBannerView(
                issue: issue,
                action: {
                    switch issue.destination {
                    case .sensorManagement:
                        actions.showSensorManagement()
                    case .bluetoothPeripheral:
                        actions.showBluetooth()
                    }
                },
                dismiss: sensorHealthIssueManager.dismissVisibleIssue
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var glucoseStatusRow: some View {
        glucoseStatusRow(spacing: 0)
    }

    private func glucoseStatusRow(
        spacing: CGFloat,
        height: CGFloat = Layout.glucoseStatusRowHeight
    ) -> some View {
        HStack(spacing: spacing) {
            if showsPumpPanel {
                RootHomePumpView(state: pumpDisplayState)
                    .frame(maxHeight: .infinity)
            }

            let reading = RootHomeGlucoseReadingView(
                state: glucoseDisplayState,
                isScreenLocked: state.usesScreenLockNightLayout,
                nightLockStatus: nightLockStatus
            )
            .frame(maxWidth: .infinity)
            if state.usesScreenLockNightLayout {
                reading
            } else if state.offersSensorSetup && scrollCoordinator.isShowingCurrentTimeRange && !state.isScreenLocked {
                Button(action: actions.showBluetooth) {
                    Label("Tilslut sensor", systemImage: "sensor.tag.radiowaves.forward")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("home.connectSensor")
            } else if !scrollCoordinator.isShowingCurrentTimeRange && !state.isScreenLocked {
                Button(action: resetChartsToNow) {
                    VStack(spacing: 0) {
                        reading
                        Label(RootHomeText.label("homeReturnToNow", "Back to now"), systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ConstantsAppColors.accent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.returnToNow")
            } else {
                Button(action: actions.showBgReadings) { reading.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint(RootHomeText.label("homeReadings", "Readings"))
                    .accessibilityIdentifier("home.readings")
            }
        }
        .frame(height: height)
    }

    private var mainChart: some View {
        configuredMainChart(
            chartState: visibleChartState,
            showsTreatments: showTreatments
        )
    }

    /// Every full Clock Mode presentation uses the same treatment-free chart. The normal Home chart
    /// remains preference-driven and returns immediately when the screen is unlocked.
    private var screenLockMainChart: some View {
        configuredMainChart(
            chartState: visibleChartState,
            showsTreatments: false
        )
    }

    private func configuredMainChart(
        chartState: GlucoseChartState,
        showsTreatments: Bool
    ) -> some View {
        RootHomeMainChartView(
            selectedRange: $selectedRange,
            forecastCoreData: coreDataManager,
            showsTreatments: showsTreatments,
            allowsTherapyCharts: !state.isScreenLocked,
            chartState: chartState,
            forecastResult: scrollCoordinator.isShowingCurrentTimeRange && !state.usesScreenLockNightLayout ? displayableForecastResult : nil,
            conditionalPlannedForecastPoints: scrollCoordinator.isShowingCurrentTimeRange && !state.usesScreenLockNightLayout ? displayableConditionalPlannedPoints : nil,
            forecastHorizonMinutes: scrollCoordinator.isShowingCurrentTimeRange && !state.usesScreenLockNightLayout ? effectiveForecastHorizonMinutes : 0,
            forecastIsUpdating: TherapyMetricsManager.shared.pendingHomeTreatmentCommitState() != nil
                || (HealthKitTherapyImportManager.shared.routineRefreshState().map {
                    !$0.allEnabledKindsCommitted
                        || forecastPresentation.completed?.context.therapyRevision != forecastContext.therapyRevision
                } ?? false),
            routineTherapyRefresh: HealthKitTherapyImportManager.shared.routineRefreshState(),
            pendingTherapyCommit: TherapyMetricsManager.shared.pendingHomeTreatmentCommitState(),
            forecastReadyTherapyRevision: effectiveForecastHorizonMinutes == 0
                ? TherapyMetricsManager.shared.forecastInputChangeRevision : forecastReadyTherapyRevision,
            therapySourceSignature: stateModel.currentLocalTherapySourceSignature(includeTreatmentRevision: false),
            nonHealthTreatmentRevision: TherapyMetricsManager.shared.nonHealthTreatmentChangeRevision,
            isLoading: isLoadingChart,
            scrollCoordinator: scrollCoordinator,
            yAxisResetRevision: chartYAxisResetRevision,
            updateChartStateIfNeeded: requestChartStateIfNeeded,
            finishChartScroll: { forceReset, showsLoading in
                if forceReset {
                    chartYAxisResetRevision &+= 1
                }
                requestChartState(forceReset: forceReset, showsLoading: showsLoading)
            }
        )
        // Clock Mode is a current-status display. Prevent dragging, pinching and double-tapping
        // the main chart until the user unlocks it.
        .allowsHitTesting(!state.usesScreenLockNightLayout)
    }

    private func expandableMainChart(showsExpansionButton: Bool) -> some View {
        mainChart
            .overlay(alignment: .topTrailing) {
                if showsExpansionButton {
                    Button {
                        showsExpandedIPadChart = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ConstantsAppColors.navigationTint)
                    .padding(.top, 8)
                    .padding(.trailing, Layout.ipadChartExpansionButtonTrailingInset)
                    .accessibilityLabel(Texts_HomeView.expandChart)
                }
            }
    }

    private var miniChart: some View {
        RootHomeMiniChartView(
            miniChartHoursToShow: miniChartHoursToShowForChart,
            chartState: miniChartState,
            scrollCoordinator: scrollCoordinator,
            updateChartStateIfNeeded: requestChartStateIfNeeded,
            finishChartScroll: {
                requestChartState(forceReset: false, showsLoading: false)
            },
            cycleMiniChartHoursToShow: cycleMiniChartHoursToShow
        )
    }

    private var statisticsContent: some View {
        RootHomeStatisticsView(
            state: state.statistics,
            statisticsDays: state.controls.statisticsDays,
            statisticsDaysChanged: actions.statisticsDaysChanged,
            action: actions.cycleStatisticsType
        )
    }

    @ViewBuilder private var ipadPreChartStatusContent: some View {
        cartridgeRow
        if state.visibility.showsClock {
            RootHomeClockView(text: state.controls.clockText)
        }
    }

    @ViewBuilder private var ipadDataSourceContent: some View {
        if state.visibility.showsSensor || state.visibility.showsDataSource {
            VStack(spacing: 0) {
                if state.visibility.showsSensor {
                    RootHomeSensorLifetimeView(state: state.sensor)
                }

                if state.visibility.showsDataSource {
                    RootHomeDataSourceView(
                        state: state.dataSource,
                        sensorState: state.sensor,
                        sensorNoiseState: state.sensorNoise,
                        action: actions.hideFollowerUrl
                    )
                }
            }
        }
    }

    private var expandedIPadChart: some View {
        NavigationStack {
            IPadExpandedLandscapeChartView(
                coreDataManager: coreDataManager,
                nightscoutSyncManager: nightscoutSyncManager,
                refreshRevision: state.chartRevision
            )
                .navigationTitle(Texts_Common.statisticsAmbulatoryGlucoseProfile)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Texts_Common.dismiss) {
                            showsExpandedIPadChart = false
                        }
                        .tint(ConstantsAppColors.toolbarAction)
                    }
                }
        }
        .colorScheme(.dark)
    }

    @ViewBuilder private func lowerStatusContent() -> some View {
        VStack(spacing: Layout.bottomRowSpacing) {
            if state.visibility.showsStatistics {
                if UIDevice.current.userInterfaceIdiom != .phone {
                    statisticsContent
                } else if expandedStatistics {
                    VStack(spacing: 0) {
                        Button { expandedStatistics = false } label: {
                            HStack {
                                Text(RootHomeText.label("homeCollapseStatistics", "Show fewer metrics"))
                                Spacer()
                                Image(systemName: "chevron.up").font(.caption)
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("home.collapseStatistics")
                        statisticsContent
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .background(ConstantsAppColors.homePanelBackground, in: RoundedRectangle(cornerRadius: 14))
                } else {
                    RootHomeStatisticsSummary(state: state.statistics,
                                              statisticsDays: state.controls.statisticsDays,
                                              statisticsDaysChanged: actions.statisticsDaysChanged,
                                              expand: { expandedStatistics = true })
                }
            }

            if state.visibility.showsClock {
                RootHomeClockView(text: state.controls.clockText)
            }

            if state.visibility.showsSensor || state.visibility.showsDataSource {
                VStack(spacing: 0) {
                    if state.visibility.showsSensor {
                        RootHomeSensorLifetimeView(state: state.sensor)
                    }

                    if state.visibility.showsDataSource {
                        RootHomeDataSourceView(
                            state: state.dataSource,
                            sensorState: state.sensor,
                            sensorNoiseState: state.sensorNoise,
                            action: actions.hideFollowerUrl
                        )
                    }
                }
            }
        }
    }

    // MARK: - Derived State

    private var state: RootHomeState {
        stateModel.state
    }

    private var startDate: Date {
        scrollCoordinator.startDate
    }

    private var endDate: Date {
        scrollCoordinator.endDate
    }

    private var visibleChartState: GlucoseChartState {
        var state = glucoseChartStateManager.state
        state.startDate = startDate
        state.endDate = endDate

        return state
    }

    /// The chart manager and forecast adapter load independently. Retain a completed estimate
    /// during ordinary refreshes only while its source, context and reading age remain safe.
    private var displayableForecastResult: GlucoseForecastResult? {
        guard !showOriginalBGReadingsOnly else { return nil }
        return forecastPresentation.displayableResult(
            context: forecastContext,
            chartState: glucoseChartStateManager.state,
            currentInputsAvailable: !TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
                && !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.insulin)
                && !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.carbohydrates),
            routineRefresh: HealthKitTherapyImportManager.shared.routineRefreshState(),
            pendingCommit: TherapyMetricsManager.shared.pendingHomeTreatmentCommitState(),
            nonHealthTreatmentUnchanged: confirmedForecastNonHealthRevision
                == TherapyMetricsManager.shared.nonHealthTreatmentChangeRevision,
            at: max(Date(), homePresentationTime)
        )
    }

    private var presentedForecastLog: GlucoseForecastLogSnapshot? {
        forecastPresentation.logSnapshotForDisplay(displayableForecastResult,
            isVisible: forecastHomeIsVisible && scenePhase == .active
                && scrollCoordinator.isShowingCurrentTimeRange && !state.usesScreenLockNightLayout
                && !showsExpandedIPadChart,
            at: Date())
    }

    private var displayableConditionalPlannedPoints: [GlucoseForecastPoint]? {
        let completed = forecastPresentation.completed
        let pending = TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
            || TherapyMetricsManager.shared.pendingHomeTreatmentCommitState() != nil
        guard RootHomePlannedMealPresentation.mayDisplay(
            completed: completed, currentContext: forecastContext,
            currentResult: displayableForecastResult, hasPendingTreatmentCommit: pending
        ) else { return nil }
        return completed?.conditionalPlannedPoints
    }

    private var glucoseDisplayState: RootHomeGlucoseState {
        guard !scrollCoordinator.isShowingCurrentTimeRange else { return state.glucose }
        guard let pannedReading = latestVisibleReadingAtChartEndDate() else { return .emptyPeriod }

        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let valueInUserUnit = pannedReading.valueInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl)

        // While the chart is scrolled back, the top reading shows the latest visible chart point,
        // uses the point timestamp instead of "minutes ago", clears the delta, and marks the value
        // as historical with strikethrough.
        return RootHomeGlucoseState(
            valueText: valueInUserUnit.bgValueToString(mgDl: isMgDl),
            valueColor: ConstantsAppColors.disabledText,
            valueHasStrikethrough: true,
            minutesText: Self.pannedReadingDateFormatter.string(from: pannedReading.date),
            minutesAgoText: "",
            minutesColor: ConstantsAppColors.urgent,
            deltaText: "",
            deltaUnitText: "",
            deltaColor: ConstantsAppColors.primaryText
        )
    }

    /// Uses the same point on the historical timeline for glucose, pump and loop presentation.
    ///
    /// The chart window includes space after its newest visible glucose point. Selecting pump and
    /// loop data from that padded edge can incorrectly expire an otherwise valid status record.
    /// Anchoring every historical strip to the latest visible reading keeps the display independent
    /// of the service that originally supplied the normalized Core Data entries.
    private var historicalReferenceDate: Date {
        latestVisibleReadingAtChartEndDate()?.date ?? endDate
    }

    private var pumpDisplayState: RootHomePumpState {
        guard !scrollCoordinator.isShowingCurrentTimeRange else {
            return state.pump
        }

        // Establish an explicit SwiftUI dependency on asynchronous cache completion.
        _ = historicalDataCache.revision
        let referenceDate = historicalReferenceDate
        let historicalData = historicalDataCache.selection(at: referenceDate)

        return historicalPumpState(
            stateModel.pumpState(
                deviceStatus: historicalData.deviceStatus,
                latestSiteChangeDate: historicalData.siteChangeDate,
                referenceDate: referenceDate,
                usesRelativeCageTime: false,
                defaultTextColor: ConstantsAppColors.secondaryText
            )
        )
    }

    private var showsPumpPanel: Bool {
        showTreatments && showTherapySummary && state.visibility.showsPump
    }

    @ViewBuilder private var calculatorSheet: some View {
        if case .scan(let preparation, let model) = foodLaunch {
            FoodScanView(preparation: preparation, logFoodOnly: { meal, original in
                guard showsPenCalculator, case .scan(_, let active) = foodLaunch, active === model,
                      model.logFoodFromReview(meal, original: original, photo: true) else { return false }
                foodSaveNotice = model.postSaveReminderWarning
                bolusReceipt = model.lastRegistrationReceipt
                showsPenCalculator = false
                actions.refreshPumpAndLoopStatus()
                return true
            }, allowsQuickDraft: true, cancel: { showsPenCalculator = false }) { meal, original in
                guard showsPenCalculator, case .scan(_, let active) = foodLaunch, active === model else { return }
                if model.useScannedFood(meal, original: original) {
                    model.includeInsulin()
                    foodLaunch = .reviewed(model)
                }
            }
        } else {
            PenDoseCalculatorScreen(coreDataManager: coreDataManager,
                refreshRequestRevision: penCalculatorQuickActionDeliveryRevision,
                startsCartridgeChange: opensCalculatorForCartridgeChange,
                startsWithCorrection: penCalculatorQuickActionRequest != nil,
                startsWithInsulin: opensInsulinFirst && foodLaunch == nil,
                startsInLibrary: startsInLibrary,
                viewModel: reviewedFoodCalculator,
                keepFoodDraft: { foodLaunch = .reviewed($0) },
                onReceipt: { bolusReceipt = $0 },
                onSave: {
                    showsPenCalculator = false
                    actions.refreshPumpAndLoopStatus()
                },
                onCancel: { showsPenCalculator = false })
        }
    }

    private var reviewedFoodCalculator: PenDoseCalculatorViewModel? {
        if case .reviewed(let model) = foodLaunch { return model }
        return nil
    }

    private var startsInLibrary: Bool {
        if case .library = foodLaunch { return true }
        return false
    }

    private var repeatMealKey: RootHomeRepeatMeal.Key? {
        guard forecastHomeIsVisible, scenePhase == .active, calculatorApplicationIsActive,
              UIApplication.shared.isProtectedDataAvailable, !state.isScreenLocked, !state.usesScreenLockNightLayout,
              scrollCoordinator.isShowingCurrentTimeRange, !showsPenCalculator, !penCalculatorSheetVisible,
              !showsCartridgeDetails, penCalculatorQuickActionRequest == nil,
              !TherapyMetricsManager.shared.hasUncommittedTreatmentChanges else { return nil }
        return .init(now: homePresentationTime, calendar: .current,
                     treatments: TherapyMetricsManager.shared.treatmentChangeRevision,
                     metadata: MealPlanMetadataStore.shared.revision, source: healthTherapySelectionSignature)
    }

    private func newMealCalculator() -> PenDoseCalculatorViewModel {
        PenDoseCalculatorViewModel(coreDataManager: coreDataManager,
            offerMealDose: true, enablesCarbohydrateAdvice: true)
    }

    private func openRepeatedMeal(_ meal: YesterdayMealShortcut, key: RootHomeRepeatMeal.Key) {
        guard !LowHelpMonitor.shared.facts().priority, repeatMealKey == key, repeatMeal.meal == meal, showsTherapyRow(state.loop),
              showsCalculatorShortcut(state.loop), foodLaunch == nil, !opensCalculatorForCartridgeChange,
              HomeCarbohydrateMonitor.shared.result(for: state.glucose.currentReading) == nil else { return }
        let model = newMealCalculator()
        guard RootHomeRepeatMeal.prepare(meal, in: model, core: coreDataManager, at: .now) else {
            repeatMeal = RootHomeRepeatMeal()
            repeatMealChanged = true
            return
        }
        foodLaunch = .reviewed(model)
        showsPenCalculator = true
    }

    private func openMeals() {
        guard !showsPenCalculator, !state.isScreenLocked, !state.usesScreenLockNightLayout,
              penCalculatorQuickActionRequest == nil else { return }
        foodLaunch = .library
        showsPenCalculator = true
    }

    private func openFoodCamera() {
        guard !showsPenCalculator, !state.isScreenLocked, !state.usesScreenLockNightLayout,
              penCalculatorQuickActionRequest == nil else { return }
        foodLaunch = .scan(FoodCameraPreparation(), PenDoseCalculatorViewModel(coreDataManager: coreDataManager,
            offerMealDose: true, enablesCarbohydrateAdvice: true, foodOnly: true))
        showsPenCalculator = true
    }

    private func showsCalculatorShortcut(_ loop: RootHomeLoopState) -> Bool {
        RootHomeCalculatorShortcutPolicy.isVisible(
            policy: UserDefaults.standard.dataFlowPolicy,
            cutover: TreatmentSourceCutover.current(),
            iobSource: loop.therapyMetrics?.iob.source,
            cobSource: loop.therapyMetrics?.cob.source,
            isHistorical: loop.isHistorical,
            localInputsComplete: !TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
                && !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.insulin)
                && !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.carbohydrates))
    }

    @ViewBuilder private var cartridgeRow: some View {
        if cartridge.isEnabled && !state.isScreenLocked {
            PenCartridgeHomeRow(remaining: cartridge.snapshot.remainingUnits,
                isLow: cartridge.isLow,
                isNearEmpty: cartridge.isNearEmpty, isHistorical: !scrollCoordinator.isShowingCurrentTimeRange,
                baselineID: cartridge.snapshot.baselineID, openDetails: { showsCartridgeDetails = true },
                replace: { expectedBaseline in
                    guard cartridge.isEnabled, cartridge.snapshot.baselineID == expectedBaseline else { return false }
                    return cartridge.newCartridge()
                }, splitDuringDose: calculatorQuickActionIsReady ? { expectedBaseline in
                    RootHomeCalculatorQuickActionPresentation.openCartridgeAllocation(
                        expectedBaseline: expectedBaseline, currentBaseline: cartridge.snapshot.baselineID,
                        isEnabled: cartridge.isEnabled,
                        isReady: calculatorQuickActionIsReady && !state.isScreenLocked,
                        isAlreadyPresented: showsPenCalculator) {
                            opensCalculatorForCartridgeChange = true
                            showsPenCalculator = true
                        }
                } : nil)
        }
    }

    private var cartridgeOpenRequest: UUID? {
        guard cartridge.isEnabled, forecastHomeIsVisible, allowsCalculatorQuickAction,
              scenePhase == .active, calculatorApplicationIsActive, !state.isScreenLocked,
              !state.usesScreenLockNightLayout, !showsPenCalculator, !showsExpandedIPadChart, !showsCartridgeDetails,
              penCalculatorQuickActionRequest == nil else { return nil }
        return cartridge.pendingOpenID
    }

    private func presentCartridgeIfReady() {
        // The dismissal observer retries when UIKit finishes removing the blocking controller.
        guard cartridgeOpenRequest != nil, !MealPlanReminderCoordinator.hasPresentedController else { return }
        showsCartridgeDetails = true
    }

    private var calculatorQuickActionIsReady: Bool {
        RootHomeCalculatorQuickActionPresentation.isReady(
            policy: UserDefaults.standard.dataFlowPolicy,
            cutover: TreatmentSourceCutover.current(),
            sceneIsActive: scenePhase == .active && calculatorApplicationIsActive,
            allowsPresentation: allowsCalculatorQuickAction && !showsCartridgeDetails,
            showsExpandedChart: showsExpandedIPadChart,
            usesNightLayout: state.usesScreenLockNightLayout)
    }

    private var calculatorQuickActionDelivery: RootHomeCalculatorQuickActionPresentation.Delivery {
        .init(request: penCalculatorQuickActionRequest,
              revision: penCalculatorQuickActionDeliveryRevision,
              isReady: calculatorQuickActionIsReady,
              isAlreadyPresented: showsPenCalculator,
              isVisible: penCalculatorSheetVisible)
    }

    private func openPendingCalculatorQuickAction(_ delivery: RootHomeCalculatorQuickActionPresentation.Delivery) {
        RootHomeCalculatorQuickActionPresentation.open(
            request: delivery.request,
            isReady: delivery.isReady,
            isAlreadyPresented: delivery.isAlreadyPresented,
            isVisible: delivery.isVisible,
            present: {
                trace("calculator shortcut sheet requested", log: homeCalculatorShortcutLog,
                    category: ConstantsLog.categoryRootView, type: .info)
                resetChartsToNow()
                showsPenCalculator = true
            },
            consume: consumeCalculatorQuickAction)
    }

    private func showsTherapyRow(_ loop: RootHomeLoopState) -> Bool {
        showTreatments && showTherapySummary && !state.usesScreenLockNightLayout
            && (loop.showsIOB || loop.showsCOB || loop.showsAIDStatus
                || showsCalculatorShortcut(loop))
    }

    private var loopDisplayState: RootHomeLoopState {
        guard !scrollCoordinator.isShowingCurrentTimeRange else {
            return state.loop
        }

        // Pump and loop must refresh together when the shared historical cache finishes loading.
        _ = historicalDataCache.revision
        let referenceDate = historicalReferenceDate
        guard let snapshot = historicalDataCache.selection(at: referenceDate).deviceStatus else {
            let loopStatusState = LoopStatusState(deviceStatusCreatedAt: nil, lastLoopDate: nil, referenceDate: referenceDate)
            return historicalLoopState(RootHomeLoopState(
                iob: RootHomeMetricState(title: "IOB", value: "- U", valueColor: ConstantsAppColors.secondaryText),
                cob: RootHomeMetricState(title: "COB", value: "- g", valueColor: ConstantsAppColors.secondaryText),
                statusTitle: loopStatusState.title,
                statusSymbol: loopStatusState.symbol,
                statusColor: ConstantsAppColors.secondaryText
            ), at: referenceDate, external: nil)
        }

        return historicalLoopState(
            stateModel.loopState(
                deviceStatus: snapshot,
                referenceDate: referenceDate,
                usesRelativeStatusTime: false,
                defaultTextColor: ConstantsAppColors.secondaryText
            ), at: referenceDate, external: snapshot.aidStatus
        )
    }

    private func historicalPumpState(_ pumpState: RootHomePumpState) -> RootHomePumpState {
        var pumpState = pumpState
        pumpState.isHistorical = true

        return pumpState
    }

    private func historicalLoopState(_ loopState: RootHomeLoopState, at date: Date, external: AIDStatus?) -> RootHomeLoopState {
        var result = stateModel.historicalLoopState(loopState, aidAnalyticsSource: UserDefaults.standard.dataFlowPolicy.aidAnalyticsSource)
        stateModel.applyTherapyMetrics(to: &result, at: date, external: external, historical: true)
        return result
    }

    private var miniChartState: GlucoseChartState {
        let state = miniChartStateManager.state
        let window = RootHomeChartRefresh.overviewWindow(state, at: homePresentationTime)

        return GlucoseChartState(
            startDate: window.start,
            endDate: window.end,
            dataStartDate: state.dataStartDate,
            dataEndDate: state.dataEndDate,
            bgReadingValues: state.bgReadingValues,
            bgReadingDates: state.bgReadingDates,
            additionalBgReadingDataSets: [],
            calibrationPoints: [],
            treatmentPoints: GlucoseChartTreatmentPoints(),
            minimumChartValueInMgDl: ConstantsGlucoseChart.absoluteMinimumChartValueInMgdl,
            backgroundBands: nil,
            overlayWindowStartDate: startDate,
            overlayWindowEndDate: endDate
        )
    }

    private var showTreatments: Bool {
        !hideTreatmentsOnChart
    }

    private var showOriginalBGReadings: Bool {
        !hideOriginalBGReadings && postProcessingEnabled
    }

    private var postProcessingEnabled: Bool {
        enableAdjustment || enableSmoothing
    }

    private var chartSeriesSettings: ChartSeriesSettings {
        ChartSeriesSettings(
            showTreatments: showTreatments,
            showOriginalBGReadings: showOriginalBGReadings,
            automaticBasalRenderingStyleRawValue: automaticBasalRenderingStyleRawValue
        )
    }

    private var miniChartHoursToShowForChart: Double {
        miniChartHoursToShow == 0 ? ConstantsGlucoseChart.miniChartHoursToShow1 : miniChartHoursToShow
    }

    private func latestVisibleReadingAtChartEndDate() -> (date: Date, valueInMgDl: Double)? {
        RootHomeGlucoseState.latestVisible(dates: glucoseChartStateManager.state.bgReadingDates,
            values: glucoseChartStateManager.state.bgReadingValues, start: startDate, end: endDate)
    }

    // MARK: - Actions

    /// Applies every main-chart transition for Clock Mode in one place.
    ///
    /// When enabled:
    /// 1. Select the established temporary three-hour range without changing UserDefaults. The
    ///    active iPad landscape geometry overrides this with five hours.
    /// 2. Return the chart to `now()` and cancel any active scrolling or deceleration.
    /// 3. Chart gestures are disabled declaratively by `mainChart` while the same mode is active.
    ///
    /// When disabled, the user's stored range and normal chart interaction are restored.
    private func applyClockModeState(isEnabled: Bool) {
        if isEnabled {
            if selectedRange != .threeHours {
                selectedRange = .threeHours
            }

            resetMainChartToNow()
        } else {
            refreshChartRangeFromStoredSettings()
        }
    }

    /// Rotation and Stage Manager resizing can change Clock Mode presentation without toggling the
    /// lock itself, so the temporary range follows the live iPad geometry.
    private func applyClockModeRange(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }

        let range: RootHomeChartRange = UIDevice.current.userInterfaceIdiom == .pad && size.width > size.height
            ? .fiveHours
            : .threeHours

        if selectedRange != range {
            selectedRange = range
        }
    }

    private func refreshChartRangeFromStoredSettings() {
        let range = RootHomeChartRange.closest(to: chartWidthInHours == 0 ? ConstantsGlucoseChart.defaultChartWidthInHours : chartWidthInHours)

        if chartWidthInHours != range.rawValue {
            chartWidthInHours = range.rawValue
        }

        if range != selectedRange {
            selectedRange = range
        }
    }

    private var nightLockStatus: RootHomeLoopState? {
        guard state.usesScreenLockNightLayout,
              state.loop.statusSymbol != nil || state.loop.showsActivityIndicator
        else { return nil }

        return state.loop
    }

    private func applyIPadChartRange(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }

        let orientationRange: RootHomeChartRange = size.width > size.height ? .twentyFourHours : .twelveHours
        guard selectedRange != orientationRange else { return }

        selectedRange = orientationRange
    }

    private func refreshChartsForTimer(at now: Date) {
        // Advance the live viewport and expire stale forecasts on every visible tick,
        // even if a recent event already brought one or both caches up to date.
        homePresentationTime = now
        if scrollCoordinator.refreshCurrentTimeRangeIfNeeded(at: now),
           RootHomeChartRefresh.needsTailLoad(cachedThrough: glucoseChartStateManager.state.dataEndDate, now: now) {
            requestChartState(forceReset: false, showsLoading: false)
        }
        if state.visibility.showsMiniChart,
           RootHomeChartRefresh.needsTailLoad(cachedThrough: miniChartStateManager.state.dataEndDate, now: now) {
            requestMiniChartState(forceReset: false)
        }
    }

    private func requestChartStateIfNeeded() {
        guard !isBackgroundLoadingChart else { return }

        let state = glucoseChartStateManager.state
        let preloadInterval = min(max(abs(selectedRange.timeInterval) * 0.4, .hours(1)), .hours(3))
        let needsLeadingData = startDate < state.dataStartDate.addingTimeInterval(preloadInterval)
        let canLoadTrailingData = state.dataEndDate < Date().addingTimeInterval(-60)
        let needsTrailingData = canLoadTrailingData && endDate > state.dataEndDate.addingTimeInterval(-preloadInterval)

        guard needsLeadingData || needsTrailingData else { return }

        requestChartState(forceReset: false, showsLoading: false)
    }

    private func prepareHistoricalDataIfNeeded(at referenceDate: Date) {
        guard !scrollCoordinator.isShowingCurrentTimeRange else { return }

        historicalDataCache.prepare(
            around: referenceDate,
            visibleTimeInterval: selectedRange.timeInterval
        )
    }

    private func requestChartState(forceReset: Bool, showsLoading: Bool = true, refreshCachedData: Bool = false) {
        if showsLoading {
            isLoadingChart = true
            isBackgroundLoadingChart = false
        } else {
            guard !isBackgroundLoadingChart || refreshCachedData else { return }

            isBackgroundLoadingChart = true
        }

        glucoseChartStateManager.updateState(endDate: endDate, startDate: startDate, forceReset: forceReset, refreshCachedData: refreshCachedData, showTreatments: showTreatments, showOriginalReadingsOnly: showOriginalBGReadingsOnly) { _ in
            isLoadingChart = false
            isBackgroundLoadingChart = false
        }
    }

    private func requestMiniChartState(forceReset: Bool, refreshCachedData: Bool = false,
                                       showsMiniChart: Bool? = nil) {
        guard showsMiniChart ?? state.visibility.showsMiniChart else { return }
        let endDate = Date()
        let startDate = endDate.addingTimeInterval(.hours(-miniChartHoursToShowForChart))

        miniChartStateManager.updateState(endDate: endDate, startDate: startDate, forceReset: forceReset, refreshCachedData: refreshCachedData, showTreatments: false)
    }

    private func refreshChartsForDataChange() {
        refreshMainChartForDataChange()
        requestMiniChartState(forceReset: false, refreshCachedData: true)
    }

    private func resetChartsToNow() {
        resetMainChartToNow()
        requestMiniChartState(forceReset: false, refreshCachedData: true)
    }

    private func resetMainChartToNow() {
        scrollCoordinator.resetToNow()
        // Foregrounding Home can precede its asynchronous chart refresh. Preserve the displayed
        // vertical scale until fresh data arrives instead of briefly resetting it from stale data.
        // An explicit chart double tap still resets the scale via finishChartScroll.
        requestChartState(forceReset: false, showsLoading: false, refreshCachedData: true)
    }

    private func refreshMainChartForDataChange() {
        guard scrollCoordinator.isShowingCurrentTimeRange else { return }

        // Move the live window to the current time before loading the new tail. A chart deliberately
        // scrolled back by the user remains fixed.
        _ = scrollCoordinator.refreshCurrentTimeRangeIfNeeded()

        requestChartState(forceReset: false, showsLoading: false, refreshCachedData: true)
    }

    private func cycleMiniChartHoursToShow() {
        switch miniChartHoursToShowForChart {
        case ConstantsGlucoseChart.miniChartHoursToShow1:
            miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow2
        case ConstantsGlucoseChart.miniChartHoursToShow2:
            miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow3
        case ConstantsGlucoseChart.miniChartHoursToShow3:
            miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow4
        default:
            miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow1
        }
    }

    private func beginOriginalGlucosePeek() {
        guard postProcessingEnabled, !showOriginalBGReadingsOnly else { return }

        showOriginalBGReadingsOnly = true
        requestChartState(forceReset: false, showsLoading: false)
    }

    private func endOriginalGlucosePeek() {
        guard showOriginalBGReadingsOnly else { return }

        showOriginalBGReadingsOnly = false
        requestChartState(forceReset: false, showsLoading: false)
    }
}

/// Owns the landscape analytics state for one expanded iPad chart presentation.
private struct IPadExpandedLandscapeChartView: View {
    @StateObject private var stateModel: LandscapeChartStateModel
    let refreshRevision: Int

    init(coreDataManager: CoreDataManager, nightscoutSyncManager: NightscoutSyncManager, refreshRevision: Int) {
        _stateModel = StateObject(wrappedValue: LandscapeChartStateModel(
            coreDataManager: coreDataManager,
            nightscoutSyncManager: nightscoutSyncManager
        ))
        self.refreshRevision = refreshRevision
    }

    var body: some View {
        LandscapeChartView(stateModel: stateModel, presentation: .expandedIPad)
            .onChange(of: refreshRevision) { _ in
                // Keep an expanded iPad chart open safely while new glucose is being persisted.
                stateModel.refresh()
            }
    }
}

// MARK: - Historical Pump and Loop Cache

/// Keeps the historical values used by the pump and loop strips away from SwiftUI's render path.
///
/// Dragging publishes a new chart end date for almost every point moved. Core Data work in a derived
/// view property would therefore run repeatedly while SwiftUI evaluates the same body. This cache
/// loads a buffered range on a serial background queue, then resolves each timestamp from immutable
/// value snapshots already held in memory.
final class RootHomeHistoricalDataCache: ObservableObject {

    struct Selection {
        let deviceStatus: NightscoutDeviceStatus?
        let siteChangeDate: Date?
    }

    private struct RequestedRange {
        let startDate: Date
        let endDate: Date
    }

    private struct Load {
        let startDate: Date
        let endDate: Date
        let siteChangeStartDate: Date?
        let loadsSiteChanges: Bool
        let resetsCache: Bool
        let generation: Int
    }

    @Published private(set) var revision = 0

    private let deviceStatusAccessor: NightscoutDeviceStatusAccessor
    private let treatmentEntryAccessor: TreatmentEntryAccessor
    private let operationQueue: OperationQueue
    private let now: () -> Date
    private let scheduleLoad: (@escaping () -> Void) -> Void

    private var deviceStatuses = [NightscoutDeviceStatusSnapshot]()
    private var siteChangeDates = [Date]()
    private var cacheStartDate: Date?
    private var cacheEndDate: Date?
    private var requestedRange: RequestedRange?
    private var isLoading = false
    private var generation = 0

    private static let minimumBufferTimeInterval: TimeInterval = .hours(1)
    private static let maximumBufferTimeInterval: TimeInterval = .hours(6)

    init(
        coreDataManager: CoreDataManager,
        now: @escaping () -> Date = Date.init,
        scheduleLoad: ((@escaping () -> Void) -> Void)? = nil
    ) {
        deviceStatusAccessor = NightscoutDeviceStatusAccessor(coreDataManager: coreDataManager)
        treatmentEntryAccessor = TreatmentEntryAccessor(coreDataManager: coreDataManager)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "RootHomeHistoricalDataCache"
        operationQueue = queue
        self.now = now
        // Tests control execution order while exercising the same accessors and completion path.
        self.scheduleLoad = scheduleLoad ?? { queue.addOperation($0) }
    }

    /// Extends the cache only when the requested timestamp approaches an unloaded edge.
    ///
    /// Site changes are initially loaded through the requested range because CAGE may depend on an
    /// entry many days earlier. Later forward extensions fetch only newly possible site changes.
    func prepare(around date: Date, visibleTimeInterval: TimeInterval) {
        let buffer = min(
            max(abs(visibleTimeInterval) * 0.5, Self.minimumBufferTimeInterval),
            Self.maximumBufferTimeInterval
        )
        // Capture "now" once per external request, including requests received during a load.
        // A completion may fill remaining edges, but must not chase a continuously moving end.
        requestedRange = RequestedRange(
            startDate: date.addingTimeInterval(-buffer),
            endDate: min(date.addingTimeInterval(buffer), now())
        )
        loadRequestedRange()
    }

    private func loadRequestedRange() {
        guard !isLoading, let requestedRange else { return }
        let desiredStartDate = requestedRange.startDate
        let desiredEndDate = requestedRange.endDate

        let load: Load?

        if let cacheStartDate, let cacheEndDate {
            if desiredEndDate < cacheStartDate || desiredStartDate > cacheEndDate {
                load = Load(startDate: desiredStartDate, endDate: desiredEndDate, siteChangeStartDate: nil, loadsSiteChanges: true, resetsCache: true, generation: generation)
            } else if desiredStartDate < cacheStartDate {
                // The initial site-change fetch already includes every older retained entry.
                load = Load(startDate: desiredStartDate, endDate: cacheStartDate, siteChangeStartDate: nil, loadsSiteChanges: false, resetsCache: false, generation: generation)
            } else if desiredEndDate > cacheEndDate {
                load = Load(startDate: cacheEndDate, endDate: desiredEndDate, siteChangeStartDate: cacheEndDate, loadsSiteChanges: true, resetsCache: false, generation: generation)
            } else {
                load = nil
            }
        } else {
            load = Load(startDate: desiredStartDate, endDate: desiredEndDate, siteChangeStartDate: nil, loadsSiteChanges: true, resetsCache: true, generation: generation)
        }

        guard let load, load.startDate < load.endDate else { return }

        isLoading = true
        let statusStartDate = load.startDate.addingTimeInterval(-ConstantsHomeView.loopShowNoDataAfterMinutes)

        scheduleLoad { [weak self] in
            guard let self else { return }

            let statuses = self.deviceStatusAccessor.fetch(fromDate: statusStartDate, toDate: load.endDate)
            let siteChanges = load.loadsSiteChanges
                ? self.treatmentEntryAccessor.siteChangeDates(
                    fromDate: load.siteChangeStartDate,
                    toDate: load.endDate
                )
                : []

            DispatchQueue.main.async {
                guard self.generation == load.generation else { return }

                if load.resetsCache {
                    self.deviceStatuses = statuses
                    self.siteChangeDates = siteChanges
                    self.cacheStartDate = load.startDate
                    self.cacheEndDate = load.endDate
                } else {
                    self.merge(statuses)
                    self.siteChangeDates = Array(Set(self.siteChangeDates).union(siteChanges)).sorted()
                    self.cacheStartDate = min(self.cacheStartDate ?? load.startDate, load.startDate)
                    self.cacheEndDate = max(self.cacheEndDate ?? load.endDate, load.endDate)
                }

                self.isLoading = false
                self.revision &+= 1

                self.loadRequestedRange()
            }
        }
    }

    /// Resolves both strips from the same cached status snapshot for one selected timestamp.
    func selection(at date: Date) -> Selection {
        let oldestAllowedDate = date.addingTimeInterval(-ConstantsHomeView.loopShowNoDataAfterMinutes)
        var statusIndex = deviceStatuses.lastIndexAtOrBefore(date, date: \.createdAt)

        // The buffered range is loaded asynchronously. Resolve its first requested point directly
        // so the strips do not remain blank until another chart movement causes a redraw.
        let dateIsOutsideCache = cacheStartDate.map { date < $0 } ?? true
            || cacheEndDate.map { date > $0 } ?? true
        if statusIndex == nil, dateIsOutsideCache || isLoading {
            merge(deviceStatusAccessor.fetch(fromDate: oldestAllowedDate, toDate: date))
            statusIndex = deviceStatuses.lastIndexAtOrBefore(date, date: \.createdAt)
        }

        let status: NightscoutDeviceStatus?
        if let statusIndex, deviceStatuses[statusIndex].createdAt >= oldestAllowedDate {
            let firstRelevantIndex = deviceStatuses.firstIndexAtOrAfter(oldestAllowedDate, date: \.createdAt)
                ?? statusIndex
            let newestFirst = deviceStatuses[firstRelevantIndex ... statusIndex]
                .reversed()
                .map { $0.deviceStatus() }
            status = NightscoutDeviceStatus.composingDisplayValues(fromNewestFirst: newestFirst)
        } else {
            status = nil
        }
        let siteChangeIndex = siteChangeDates.lastIndexBefore(date)

        return Selection(
            deviceStatus: status,
            siteChangeDate: siteChangeIndex.map { siteChangeDates[$0] }
        )
    }

    func reset() {
        generation &+= 1
        operationQueue.cancelAllOperations()
        deviceStatuses.removeAll()
        siteChangeDates.removeAll()
        cacheStartDate = nil
        cacheEndDate = nil
        requestedRange = nil
        isLoading = false
        revision &+= 1
    }

    func cleanUpMemory() {
        reset()
    }

    private func merge(_ snapshots: [NightscoutDeviceStatusSnapshot]) {
        var snapshotsByID = [String: NightscoutDeviceStatusSnapshot]()

        for snapshot in deviceStatuses + snapshots {
            snapshotsByID[snapshot.id] = snapshot
        }

        deviceStatuses = snapshotsByID.values.sorted { $0.createdAt < $1.createdAt }
    }
}

private extension Array {
    /// Binary-searches an ascending value-snapshot array for its first value at or after a date.
    func firstIndexAtOrAfter(_ targetDate: Date, date: (Element) -> Date) -> Index? {
        var lowerBound = startIndex
        var upperBound = endIndex

        while lowerBound < upperBound {
            let distance = self.distance(from: lowerBound, to: upperBound)
            let middle = index(lowerBound, offsetBy: distance / 2)

            if date(self[middle]) < targetDate {
                lowerBound = index(after: middle)
            } else {
                upperBound = middle
            }
        }

        return lowerBound == endIndex ? nil : lowerBound
    }

    /// Binary-searches an ascending value-snapshot array without rebuilding filtered copies per frame.
    func lastIndexAtOrBefore(_ targetDate: Date, date: (Element) -> Date) -> Index? {
        var lowerBound = startIndex
        var upperBound = endIndex

        while lowerBound < upperBound {
            let distance = self.distance(from: lowerBound, to: upperBound)
            let middle = index(lowerBound, offsetBy: distance / 2)

            if date(self[middle]) <= targetDate {
                lowerBound = index(after: middle)
            } else {
                upperBound = middle
            }
        }

        return lowerBound == startIndex ? nil : index(before: lowerBound)
    }
}

private extension Array where Element == Date {
    func lastIndexBefore(_ targetDate: Date) -> Index? {
        var lowerBound = startIndex
        var upperBound = endIndex

        while lowerBound < upperBound {
            let distance = self.distance(from: lowerBound, to: upperBound)
            let middle = index(lowerBound, offsetBy: distance / 2)

            if self[middle] < targetDate {
                lowerBound = index(after: middle)
            } else {
                upperBound = middle
            }
        }

        return lowerBound == startIndex ? nil : index(before: lowerBound)
    }
}
