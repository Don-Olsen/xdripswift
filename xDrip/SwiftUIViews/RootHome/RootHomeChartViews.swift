//
//  RootHomeChartViews.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import Charts

enum RootHomeTherapyChartPublication {
    static func shouldStage(completedRefresh: Bool, hasPriorSeries: Bool,
                            priorTreatmentRevision: Int, currentTreatmentRevision: Int,
                            forecastReadyRevision: Int?, currentForecastRevision: Int) -> Bool {
        completedRefresh && hasPriorSeries && priorTreatmentRevision != currentTreatmentRevision
            && forecastReadyRevision != currentForecastRevision
    }
}

/// Display strings are frozen when the information sheet opens. A new reading cannot
/// mix newer values into the explanation of the estimate the user selected.
struct RootHomeForecastInformation: Identifiable {
    let id = UUID()
    let kind: String
    let unit: String
    let reference: String
    let source: String
    let values: [String]
    let status: String?
    let isML: Bool
    let hasPlannedMeal: Bool
    let isLongHorizon: Bool
    var referenceDate: Date? = nil
    var sensorID: String? = nil

    func isCurrent(at now: Date) -> Bool {
        guard let referenceDate, status == nil, !values.isEmpty else { return false }
        return (0...GlucoseForecastEngine.maximumGlucoseAge).contains(now.timeIntervalSince(referenceDate))
    }

    /// Only reuse a localized point already accepted for Home. The question
    /// interpreter selects a horizon, never a number, unit or source.
    func answer(minutes: Int, now: Date) -> String? {
        guard isCurrent(at: now), minutes == 30 || minutes == 60 || (minutes == 120 && isLongHorizon),
              let point = values.first(where: { $0.hasPrefix("+\(minutes) ") }) else { return nil }
        let value = String(point.dropFirst("+\(minutes) ".count))
        guard !value.isEmpty, value != "–" else { return nil }
        return "+\(minutes) min · \(value) \(unit)"
    }
}

/// Separate from the plot so text never covers a treatment or intercepts a pan.
struct RootHomeForecastBadge: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let information: RootHomeForecastInformation
    let showInformation: () -> Void

    var body: some View {
        Button(action: showInformation) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    if let status = information.status {
                        heading
                        Text(status).foregroundStyle(ConstantsAppColors.secondaryText)
                    } else if dynamicTypeSize.isAccessibilitySize {
                        // The existing detail sheet has room for every horizon at full size.
                        heading
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                heading.fixedSize()
                                forecastValues
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                heading
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 10) { forecastValues }
                                    VStack(alignment: .leading, spacing: 2) { forecastValues }
                                }
                            }
                        }
                        .monospacedDigit()
                    }
                    if information.hasPlannedMeal {
                        Text("🍽 " + GlucoseForecastTexts.text("forecast.plannedConditional",
                            fallback: "If eaten · conditional engine estimate"))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.body)
                    .accessibilityHidden(true)
            }
            .font(.caption)
            .multilineTextAlignment(.leading)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minHeight: 44, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(ConstantsAppColors.homePanelBackground,
                in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(GlucoseForecastTexts.text("forecast.detailsAction",
            fallback: "Show forecast information"))
        .accessibilityValue(information.reference)
    }

    private var heading: some View {
        let title = information.status == nil
            ? GlucoseForecastTexts.text("forecast.explainCurve", fallback: "Explain curve")
            : GlucoseForecastTexts.text("forecast.shortTitle", fallback: "Forecast")
        // At accessibility sizes there are no inline numbers. Keep the unit
        // with the values in the detail sheet, leaving the chart visible.
        return Text(dynamicTypeSize.isAccessibilitySize ? title : "\(title) · \(information.unit)")
            .fontWeight(.semibold).foregroundStyle(Color(.systemBlue))
    }

    private var forecastValues: some View {
        ForEach(information.values, id: \.self) { Text($0).fixedSize() }
    }
}

struct RootHomeForecastInformationView: View {
    let information: RootHomeForecastInformation
    var coreDataManager: CoreDataManager? = nil
    var matchesLatest = true
    @Environment(\.dismiss) private var dismiss
    @State private var expired = false

    private var isCurrent: Bool { matchesLatest && !expired }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(information.kind, systemImage: "chart.xyaxis.line")
                            .font(.headline).foregroundStyle(Color(.systemBlue))
                        if !information.reference.isEmpty {
                            Text(information.reference).foregroundStyle(.secondary)
                        }
                    }
                    if let status = information.status {
                        Text(status)
                    }
                    if information.status == nil && !isCurrent {
                        Text(GlucoseForecastTexts.text("forecast.snapshotExpired",
                            fallback: "The reading has changed or expired. Close and reopen the forecast."))
                            .font(.callout)
                    }
                    if isCurrent && !information.values.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(GlucoseForecastTexts.text("forecast.futureValues",
                                fallback: "Estimated values")).font(.headline)
                            ForEach(information.values, id: \.self) { point in
                                let parts = point.split(separator: " ", maxSplits: 1)
                                if parts.count == 2 {
                                    LabeledContent("\(parts[0]) min", value: "\(parts[1]) \(information.unit)")
                                        .monospacedDigit()
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        Text(GlucoseForecastTexts.text(information.isML ? "forecast.modelExplanation" : "forecast.baseExplanation",
                            fallback: information.isML ? "The personal model adjusts the estimate using past readings."
                                : "The estimate uses the recent glucose trend and recorded insulin and meals."))
                            .font(.callout)
                    }
                    if isCurrent && information.status == nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(GlucoseForecastTexts.text("forecast.parametersLabel",
                                fallback: "Calculation inputs")).font(.headline)
                            Text(information.source)
                            Text(GlucoseForecastTexts.text("forecast.noNewTreatments",
                                fallback: "The estimate assumes no new meals or treatments."))
                        }
                        if information.isML {
                            Text(GlucoseForecastTexts.text("forecast.pointwise80Explanation",
                                fallback: "The band targets 80% coverage at +30, +60 and +120 min. This applies at each time, not to the whole curve, and does not guarantee protection from low glucose."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if information.isLongHorizon {
                            Text("+120 min · " + GlucoseForecastTexts.uncertain)
                                .foregroundStyle(.secondary)
                        }
                        if information.hasPlannedMeal {
                            Text("🍽 " + GlucoseForecastTexts.text("forecast.plannedConditional",
                                fallback: "If eaten · conditional engine estimate"))
                                .foregroundStyle(.orange)
                        }
                    }
                    if let coreDataManager {
                        HomeForecastAccuracyPanel(manager: coreDataManager, unit: information.unit)
                    }
                    HealthDayLink()
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    if isCurrent && information.isCurrent(at: Date()) {
                        ForecastQuestionView(answer: { minutes in
                            guard isCurrent else { return nil }
                            return information.answer(minutes: minutes, now: Date())
                        })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(GlucoseForecastTexts.text("forecast.detailsTitle",
                fallback: "About the forecast"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.dismiss) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: information.id) {
            // A one-shot expiry while this sheet remains visible, even without
            // a new sensor sample. Closing the sheet cancels it.
            guard let date = information.referenceDate, matchesLatest else { return }
            let remaining = date.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge).timeIntervalSinceNow
            if remaining > 0, remaining <= GlucoseForecastEngine.maximumGlucoseAge {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            if !Task.isCancelled { expired = true }
        }
    }
}

/// The journal and readings are accessed only after expanding this panel.
private struct HomeForecastAccuracyPanel: View {
    let manager: CoreDataManager
    let unit: String
    @State private var expanded = false
    @State private var summary: HomeForecastAccuracy?
    @State private var failed = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text(GlucoseForecastTexts.text("forecast.sevenDayDetail",
                    fallback: "Last 7 days · Mean absolute error against later readings from the same sensor."))
                    .font(.footnote).foregroundStyle(.secondary)
                if let summary {
                    HomeForecastReview(summary: summary, unit: unit)
                    Text(GlucoseForecastTexts.text("forecast.accuracyLimit",
                        fallback: "Only logged presentations are evaluated. Several can overlap."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if failed {
                    Text(GlucoseForecastTexts.text("forecast.accuracyFailed", fallback: "Comparison unavailable."))
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        } label: {
            Label(GlucoseForecastTexts.text("forecast.sevenDayAccuracy", fallback: "How accurate was the forecast?"),
                  systemImage: "scope")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .task(id: expanded) {
            guard expanded, summary == nil else { return }
            failed = false
            do {
                await WalkHealthHistory.refreshWalksIfEnabled()
                try Task.checkCancellation()
                let result = try await GlucoseForecastLog.shared.homeAccuracy(
                    parent: manager.privateManagedObjectContext, now: Date())
                guard !Task.isCancelled else { return }
                summary = result
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}

/// Retrospective only. Changing the filter never changes the chart, alarms or therapy.
private struct HomeForecastReview: View {
    let summary: HomeForecastAccuracy
    let unit: String
    private enum Period { case all, walking, other }
    @State private var period = Period.all
    private var review: HomeForecastAccuracy.Review {
        switch period {
        case .all: return summary.all
        case .walking: return summary.walking
        case .other: return summary.other
        }
    }

    private func glucose(_ value: Double) -> String {
        RootHomeNumberFormatting.glucose(value, isMgDl: unit == Texts_Common.mgdl) + " " + unit
    }

    private func copy(_ key: String, _ fallback: String) -> String {
        GlucoseForecastTexts.text("forecast.review." + key, fallback: fallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if summary.completedWalkCount > 0 {
                Picker(copy("filter", "Forecast periods"), selection: $period) {
                    Text(copy("all", "All")).tag(Period.all)
                    Text(copy("walks", "With walking")).tag(Period.walking)
                    Text(copy("other", "Other")).tag(Period.other)
                }
                .pickerStyle(.segmented)
                if period == .walking {
                    Text(copy("walkDetail", "Only periods overlapping a completed walk. Walks are used here for comparison after the event."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if period == .other {
                    Text(copy("otherDetail", "No recorded walk during these periods. You may still have been active."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(review.rows) { row in
                LabeledContent {
                    if let error = row.maeMgdl {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(glucose(error)).font(.body.weight(.semibold))
                            Text(String(format: GlucoseForecastTexts.text("forecast.comparisons",
                                fallback: "%d comparisons"), row.count))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(GlucoseForecastTexts.text("forecast.noMatch", fallback: "No matched readings"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } label: { Text("+\(row.minutes) min") }
                .monospacedDigit()
                .accessibilityElement(children: .combine)
            }
            if review.hasPairs {
                DisclosureGroup(copy("models", "Compare models")) {
                    modelComparison
                }
            } else if review.rows.contains(where: { $0.count > 0 }) {
                Text(copy("noPairs", "No paired personal and standard estimates for these readings."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if review.lows.eligible > 0 {
                DisclosureGroup(copy("falls", "Did the curve show lows?")) {
                    lowReview
                }
            }
        }
        .font(.subheadline)
    }

    private var modelComparison: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(copy("paired", "Average errors for the same readings. Smaller is closer. A few days or overlapping forecasts cannot establish which model works better."))
                .foregroundStyle(.secondary)
            ForEach(review.rows) { row in
                if let personal = row.personalMAE, let standard = row.standardMAE, let unchanged = row.unchangedMAE {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("+\(row.minutes) min · " + String(format: copy("pairs", "%d pairs · Days %d"), row.pairCount, row.pairDays))
                            .fontWeight(.semibold)
                        LabeledContent(copy("personal", "Personal"), value: glucose(personal))
                        LabeledContent(copy("standard", "Standard"), value: glucose(standard))
                        LabeledContent(copy("unchanged", "Unchanged starting value"), value: glucose(unchanged))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 6)
        .font(.footnote)
        .monospacedDigit()
    }

    private var lowReview: some View {
        let lows = review.lows
        return VStack(alignment: .leading, spacing: 8) {
            Text(String(format: copy("coverage", "Sensor coverage in %d of %d periods up to +30 min."), lows.covered, lows.eligible))
            if lows.covered > 0 {
                Text(String(format: copy("limit", "First drop below %@ in each period. A repeated drop at the same time is counted once."),
                            glucose(LowSoonAlertPolicy.currentMinimumMgdl)))
                    .foregroundStyle(.secondary)
                if lows.pairedCount > 0 {
                    Text(String(format: copy("lowPairs", "Comparing %d periods with both models."), lows.pairedCount))
                    lowScore(lows.personal, title: copy("personal", "Personal"))
                    lowScore(lows.standard, title: copy("standard", "Standard"))
                } else {
                    lowScore(lows.displayed, title: copy("shown", "Displayed curve"))
                }
                Text(copy("caution", "Only forecasts are assessed here. Food or insulin after the forecast can change the outcome."))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 6)
        .font(.footnote)
        .monospacedDigit()
    }

    private func lowScore(_ score: HomeForecastAccuracy.LowScore, title: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.semibold)
            if score.falls > 0 {
                Text(String(format: copy("missed", "%d of %d drops missed"), score.missed, score.falls))
                if let minutes = score.medianLeadMinutes {
                    Text(String(format: copy("lead", "Median time from first forecast of a low to the drop %d min"), minutes))
                }
            } else {
                Text(copy("noFalls", "No measured drops to assess."))
            }
            Text(String(format: copy("unconfirmed", "%d forecasts of a low without a measured drop"), score.unconfirmed))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Main interactive chart with loading state and the reading shown at the panned end date.
struct RootHomeMainChartView: View {
    @AppStorage(UserDefaults.Key.targetMarkValue.rawValue) private var targetValueInMgDl = 0.0
    @Binding var selectedRange: RootHomeChartRange
    var forecastCoreData: CoreDataManager? = nil
    let showsTreatments: Bool
    var allowsTherapyCharts = true
    let chartState: GlucoseChartState
    let forecastResult: GlucoseForecastResult?
    /// Display-only hypothetical meal curve, independent of the real/ML forecast.
    let conditionalPlannedForecastPoints: [GlucoseForecastPoint]?
    let forecastHorizonMinutes: Int
    var forecastIsUpdating = false
    let routineTherapyRefresh: HealthTherapyRoutineRefreshState?
    let pendingTherapyCommit: HomeTreatmentCommitDisplayState?
    let forecastReadyTherapyRevision: Int?
    let therapySourceSignature: String
    let nonHealthTreatmentRevision: Int
    let isLoading: Bool
    let scrollCoordinator: GlucoseChartScrollCoordinator
    let yAxisResetRevision: Int
    let updateChartStateIfNeeded: () -> Void
    let finishChartScroll: (_ forceReset: Bool, _ showsLoading: Bool) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var rangeOverlay = ChartDelayedState(false)
    @State private var hasUpdatedRangeDuringPinch = false
    @AppStorage("showIOBCOB") private var showIOBCOB = UserDefaults.standard.showIOBCOB
    @AppStorage(UserDefaults.Key.renderBasalDownwards.rawValue) private var renderBasalDownwards = true
    @State private var therapySeries = TherapyChartSeries()
    @State private var therapyRevision = 0
    @State private var completeTherapySeries: TherapyChartSeries?
    @State private var completeTherapySourceSignature = ""
    @State private var completeTherapyRangeSignature = ""
    @State private var completeNonHealthTreatmentRevision = 0
    @State private var completeTreatmentRevision = 0
    @State private var heldRefreshGeneration: Int?
    @State private var stagedTherapySeries: TherapyChartSeries?
    @State private var stagedForecastRevision: Int?
    @State private var stagedTreatmentRevision: Int?
    @State private var forecastInformation: RootHomeForecastInformation?
    // Hide curves immediately and cancel pending chart work when Treatments is off.
    private var displayedTherapySeries: TherapyChartSeries {
        guard completeTherapySourceSignature == therapySourceSignature,
              completeTherapyRangeSignature == therapyRangeSignature else {
            return TherapyChartSeries()
        }
        if pendingTherapyCommit != nil, let completeTherapySeries { return completeTherapySeries }
        guard completeNonHealthTreatmentRevision == nonHealthTreatmentRevision else {
            return TherapyChartSeries()
        }
        if routineTherapyRefresh == nil,
           (TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
            || HealthKitTherapyImportManager.shared.localInputIsIncomplete(.insulin)
            || HealthKitTherapyImportManager.shared.localInputIsIncomplete(.carbohydrates)
            || completeTreatmentRevision != TherapyMetricsManager.shared.treatmentChangeRevision) {
            return TherapyChartSeries()
        }
        guard routineTherapyRefresh != nil,
              heldRefreshGeneration == nil || heldRefreshGeneration == routineTherapyRefresh?.generation,
              let completeTherapySeries else { return therapySeries }
        return completeTherapySeries
    }
    private var hasIOB: Bool { showsTreatments && allowsTherapyCharts && showIOBCOB && !displayedTherapySeries.iob.isEmpty }
    private var hasCOB: Bool { showsTreatments && allowsTherapyCharts && showIOBCOB && !displayedTherapySeries.cob.isEmpty }
    private var displayedForecastPoints: [GlucoseForecastPoint] {
        forecastResult.map { GlucoseForecastMLPresentation.points(in: $0) } ?? []
    }
    private var displayedForecastBand: [GlucoseForecastMLBandPoint] {
        forecastResult.map { GlucoseForecastMLPresentation.band(in: $0) } ?? []
    }
    private var isMLForecast: Bool {
        forecastResult.map(GlucoseForecastMLPresentation.isML) ?? false
    }
    // Reuse the glucose cache's buffered coverage, rounded outward so tiny pans do
    // not dispatch another fetch and rebuild for each visible-range change.
    private var therapyStart: Date { Date(timeIntervalSince1970: floor(chartState.dataStartDate.timeIntervalSince1970 / 3600) * 3600) }
    private var therapyEnd: Date { Date(timeIntervalSince1970: ceil(chartState.dataEndDate.timeIntervalSince1970 / 3600) * 3600) }
    private var therapyRangeSignature: String { "\(therapyStart.timeIntervalSince1970)|\(therapyEnd.timeIntervalSince1970)" }
    private var seriesKey: String { scenePhase != .active ? "inactive" : "\(therapyStart)-\(therapyEnd)-\(showIOBCOB)-\(showsTreatments)-\(allowsTherapyCharts)-\(therapyRevision)-\(floor(Date().timeIntervalSince1970 / 60))" }

    private enum Layout {
        static let rangeOverlayTopInset: CGFloat = 8
        static let rangeOverlayHorizontalPadding: CGFloat = 10
        static let rangeOverlayVerticalPadding: CGFloat = 5
        static let rangeOverlayFontSize: CGFloat = 16
        static let rangeOverlayMinimumWidth: CGFloat = 70
    }

    private var interactivePlot: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                GlucoseChartView(
                    glucoseChartType: .widgetSystemLarge,
                    bgReadingValues: nil,
                    bgReadingDates: nil,
                    isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
                    urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                    lowLimitInMgDl: UserDefaults.standard.lowMarkValue,
                    highLimitInMgDl: UserDefaults.standard.highMarkValue,
                    urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue,
                    targetValueInMgDl: targetValueInMgDl,
                    liveActivityType: nil,
                    hoursToShowScalingHours: selectedRange.rawValue,
                    glucoseCircleDiameterScalingHours: selectedRange.glucoseCircleDiameterScalingHours,
                    showsTreatments: showsTreatments,
                    overrideChartHeight: geometry.size.height,
                    overrideChartWidth: geometry.size.width,
                    highContrast: nil,
                    chartState: chartState
                )
                .mainChartYAxisContext(
                    resetRevision: yAxisResetRevision, renderBasalDownwards: renderBasalDownwards,
                    isLiveViewport: scrollCoordinator.isShowingCurrentTimeRange
                )
                .therapyPlots(
                    TherapyChartSeries(iob: hasIOB ? displayedTherapySeries.iob : [],
                                       cob: hasCOB ? displayedTherapySeries.cob : []),
                    reservesDomainWhileLoading: showsTreatments && allowsTherapyCharts && showIOBCOB
                )
                .forecastPlot(
                    displayedForecastPoints.map {
                        GlucoseChartForecastPoint(date: $0.date, glucoseMgdl: $0.glucoseMgdl)
                    },
                    bandPoints: displayedForecastBand.map {
                        GlucoseChartForecastBandPoint(date: $0.date, lowerMgdl: $0.lowerMgdl,
                                                      upperMgdl: $0.upperMgdl)
                    },
                    isML: isMLForecast,
                    from: forecastResult?.reason == nil ? forecastResult?.referenceDate : nil,
                    horizonMinutes: forecastHorizonMinutes
                )
                .conditionalPlannedMealPlot(
                    conditionalPlannedForecastPoints?.map {
                        GlucoseChartForecastPoint(date: $0.date, glucoseMgdl: $0.glucoseMgdl)
                    } ?? []
                )
                .transaction { transaction in
                    transaction.animation = nil
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrollCoordinator.updateVisibleRange(value: value, chartWidth: geometry.size.width)
                            updateChartStateIfNeeded()
                        }
                        .onEnded { value in
                            scrollCoordinator.finishUpdatingVisibleRange(value: value, chartWidth: geometry.size.width)
                            finishChartScroll(false, false)
                        }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    scrollCoordinator.resetToNow()
                    finishChartScroll(true, true)
                })
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged(updateRange)
                        .onEnded { _ in
                            hasUpdatedRangeDuringPinch = false
                        }
                )
                .clipped()

                if rangeOverlay.value {
                    HStack(spacing: 4) {
                        Text("\(Int(selectedRange.rawValue))")
                            .fontWeight(.semibold)
                            .monospacedDigit()
                        Text(Texts_Common.hours)
                    }
                    .font(.system(size: Layout.rangeOverlayFontSize))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                    .frame(minWidth: Layout.rangeOverlayMinimumWidth)
                    .padding(.horizontal, Layout.rangeOverlayHorizontalPadding)
                    .padding(.vertical, Layout.rangeOverlayVerticalPadding)
                    .background(
                        ConstantsAppColors.homePanelBackground,
                        in: RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous)
                    )
                    .padding(.top, Layout.rangeOverlayTopInset)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                }

                if isLoading {
                    ProgressView()
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            interactivePlot.frame(minHeight: 140)
            if forecastHorizonMinutes != 0 { forecastBadge }
        }
        .task(id: seriesKey) {
            guard scenePhase == .active else { return }
            guard showsTreatments && allowsTherapyCharts && showIOBCOB else {
                therapySeries = TherapyChartSeries()
                completeTherapySeries = nil
                return
            }
            if let refresh = routineTherapyRefresh, !refresh.allEnabledKindsCommitted,
               completeTherapySeries != nil,
               completeTherapySourceSignature == therapySourceSignature,
               completeTherapyRangeSignature == therapyRangeSignature,
               completeNonHealthTreatmentRevision == nonHealthTreatmentRevision {
                return
            }
            if pendingTherapyCommit != nil, completeTherapySeries != nil,
               completeTherapySourceSignature == therapySourceSignature,
               completeTherapyRangeSignature == therapyRangeSignature { return }
            let result = await TherapyMetricsManager.shared.chartForHome(from: therapyStart, to: therapyEnd)
            guard !Task.isCancelled else { return }
            guard result.inputsComplete else {
                if HealthKitTherapyImportManager.shared.routineRefreshState() == nil {
                    therapySeries = TherapyChartSeries()
                    completeTherapySeries = nil
                }
                return
            }
            guard HealthKitTherapyImportManager.shared.routineRefreshState()?.allEnabledKindsCommitted != false else { return }
            let currentForecastRevision = TherapyMetricsManager.shared.forecastInputChangeRevision
            let currentTreatmentRevision = TherapyMetricsManager.shared.treatmentChangeRevision
            if RootHomeTherapyChartPublication.shouldStage(
                completedRefresh: HealthKitTherapyImportManager.shared.routineRefreshState()?.allEnabledKindsCommitted == true,
                hasPriorSeries: completeTherapySeries != nil,
                priorTreatmentRevision: completeTreatmentRevision,
                currentTreatmentRevision: currentTreatmentRevision,
                forecastReadyRevision: forecastReadyTherapyRevision,
                currentForecastRevision: currentForecastRevision) {
                stagedTherapySeries = result.series
                stagedForecastRevision = currentForecastRevision
                stagedTreatmentRevision = currentTreatmentRevision
                return
            }
            therapySeries = result.series
            completeTherapySeries = result.series
            completeTherapySourceSignature = therapySourceSignature
            completeTherapyRangeSignature = therapyRangeSignature
            completeNonHealthTreatmentRevision = nonHealthTreatmentRevision
            completeTreatmentRevision = TherapyMetricsManager.shared.treatmentChangeRevision
            heldRefreshGeneration = nil
            stagedTherapySeries = nil
            stagedForecastRevision = nil
            stagedTreatmentRevision = nil
        }
        .onChange(of: forecastReadyTherapyRevision) { readyRevision in
            guard let readyRevision,
                  readyRevision == stagedForecastRevision,
                  stagedTreatmentRevision == TherapyMetricsManager.shared.treatmentChangeRevision,
                  let stagedTherapySeries else { return }
            guard HealthKitTherapyImportManager.shared.routineRefreshState() != nil else {
                self.stagedTherapySeries = nil
                stagedForecastRevision = nil
                stagedTreatmentRevision = nil
                therapyRevision &+= 1
                return
            }
            therapySeries = stagedTherapySeries
            completeTherapySeries = stagedTherapySeries
            completeTherapySourceSignature = therapySourceSignature
            completeTherapyRangeSignature = therapyRangeSignature
            completeNonHealthTreatmentRevision = nonHealthTreatmentRevision
            completeTreatmentRevision = TherapyMetricsManager.shared.treatmentChangeRevision
            heldRefreshGeneration = nil
            self.stagedTherapySeries = nil
            stagedForecastRevision = nil
            stagedTreatmentRevision = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { notification in
            if scenePhase == .active && (notification.userInfo?["statusOnly"] as? Bool != true
                || TherapyMetricsManager.shared.hasUncommittedForecastInputChanges
                    && TherapyMetricsManager.shared.pendingHomeTreatmentCommitState() == nil
                    && HealthKitTherapyImportManager.shared.routineRefreshState() == nil) {
                therapyRevision &+= 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: HealthKitTherapyImportManager.statusDidChange)) { _ in
            guard scenePhase == .active else { return }
            if let refresh = HealthKitTherapyImportManager.shared.routineRefreshState() {
                if let heldRefreshGeneration, heldRefreshGeneration != refresh.generation {
                    completeTherapySeries = nil
                } else if heldRefreshGeneration == nil {
                    heldRefreshGeneration = refresh.generation
                }
                if refresh.allEnabledKindsCommitted,
                   completeTreatmentRevision != TherapyMetricsManager.shared.treatmentChangeRevision {
                    therapyRevision &+= 1
                }
            } else if HealthKitTherapyImportManager.shared.localInputIsIncomplete(.insulin)
                        || HealthKitTherapyImportManager.shared.localInputIsIncomplete(.carbohydrates) {
                therapySeries = TherapyChartSeries()
                completeTherapySeries = nil
                heldRefreshGeneration = nil
            }
        }
        .onDisappear {
            rangeOverlay.cancel()
        }
        .sheet(item: $forecastInformation) { information in
            let latest = currentForecastInformation
            RootHomeForecastInformationView(information: information, coreDataManager: forecastCoreData,
                matchesLatest: information.isCurrent(at: Date()) && latest.status == nil &&
                    information.referenceDate == latest.referenceDate && information.sensorID == latest.sensorID &&
                    information.values == latest.values && information.unit == latest.unit &&
                    information.isML == latest.isML && information.source == latest.source &&
                    information.hasPlannedMeal == latest.hasPlannedMeal)
        }
    }

    private var forecastBadge: some View {
        let information = currentForecastInformation
        return RootHomeForecastBadge(information: information) {
            forecastInformation = information
        }
    }

    private var currentForecastInformation: RootHomeForecastInformation {
        let result = forecastResult
        let available = result?.reason == nil && result != nil
        let status: String? = !available
            ? result?.reason.map(GlucoseForecastTexts.unavailable) ?? GlucoseForecastTexts.calculating
            : forecastIsUpdating
                ? GlucoseForecastTexts.text("forecast.updating", fallback: "Updating…") : nil
        let horizons = forecastHorizonMinutes == 120 ? [30, 60, 120] : [30, 60]
        return RootHomeForecastInformation(
            kind: available ? forecastKind : GlucoseForecastTexts.estimate,
            unit: forecastUnit,
            reference: result?.referenceDate.map(GlucoseForecastTexts.basedOnReading) ?? "",
            source: forecastSource(result?.parameterSource),
            values: available && !forecastIsUpdating ? result.map { result in
                horizons.map { "+\($0) \(forecastValue(at: $0, from: result))" }
            } ?? [] : [],
            status: status, isML: isMLForecast,
            hasPlannedMeal: conditionalPlannedForecastPoints?.isEmpty == false,
            isLongHorizon: forecastHorizonMinutes == 120, referenceDate: result?.referenceDate,
            sensorID: result?.referenceSensorID)
    }

    private var forecastKind: String {
        isMLForecast
            ? GlucoseForecastTexts.text("forecast.mlEstimate", fallback: "ML estimate")
            : GlucoseForecastTexts.text("forecast.engineEstimate", fallback: "Engine estimate")
    }

    private var forecastUnit: String {
        UserDefaults.standard.bloodGlucoseUnitIsMgDl ? Texts_Common.mgdl : Texts_Common.mmol
    }

    private func forecastValue(at minutes: Int, from result: GlucoseForecastResult) -> String {
        guard let value = GlucoseForecastMLPresentation.value(atMinutes: minutes, in: result),
              value.isFinite else { return "–" }
        return RootHomeNumberFormatting.glucose(value, isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
    }

    private func forecastSource(_ source: GlucoseForecastParameterSource?) -> String {
        switch source {
        case .manual:
            return GlucoseForecastTexts.manualSourceShort
        case .nightscoutProfile:
            return GlucoseForecastTexts.profileSourceShort
        case nil:
            return GlucoseForecastTexts.text("forecast.sourceUnknown", fallback: "Source unavailable")
        }
    }

    private func updateRange(magnification: CGFloat) {
        guard !hasUpdatedRangeDuringPinch else { return }

        let threshold = ConstantsHomeView.mainChartZoomMagnificationThreshold
        let newRange: RootHomeChartRange?

        // One pinch changes one range step as soon as it crosses the deliberate threshold.
        if magnification >= 1 + threshold {
            newRange = selectedRange.nextShorterRange
        } else if magnification <= 1 - threshold {
            newRange = selectedRange.nextLongerRange
        } else {
            newRange = nil
        }

        guard let newRange else { return }

        hasUpdatedRangeDuringPinch = true
        selectedRange = newRange
        showRangeOverlay()
    }

    private func showRangeOverlay() {
        rangeOverlay.cancel()

        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            rangeOverlay.value = true
        }

        // The owner schedules a value change without retaining this view and its old work item.
        rangeOverlay.schedule(
            false,
            after: ConstantsHomeView.mainChartZoomOverlayVisibleDuration,
            animation: .easeOut(duration: ConstantsHomeView.mainChartZoomOverlayFadeDuration)
        )
    }
}

/// Historical overview chart and the active main-chart window.
struct RootHomeMiniChartView: View {
    @AppStorage(UserDefaults.Key.targetMarkValue.rawValue) private var targetValueInMgDl = 0.0
    let miniChartHoursToShow: Double
    let chartState: GlucoseChartState
    let scrollCoordinator: GlucoseChartScrollCoordinator
    let updateChartStateIfNeeded: () -> Void
    let finishChartScroll: () -> Void
    let cycleMiniChartHoursToShow: () -> Void

    /// `nil` until a new drag is classified. The result is then held for the whole gesture because
    /// the active window moves away from its original touch point during a valid drag.
    @State private var activeWindowDragIsEnabled: Bool?

    private enum Layout {
        static let chartHeight: CGFloat = 60
    }

    var body: some View {
        GeometryReader { geometry in
            let overviewStartDate = chartState.startDate
            let edgeInsetTimeInterval = overviewEdgeInsetTimeInterval(chartWidth: geometry.size.width)
            let renderedOverviewEndDate = chartState.endDate.addingTimeInterval(edgeInsetTimeInterval)

            ZStack(alignment: .leading) {
                GlucoseChartView(
                    glucoseChartType: .miniChart,
                    bgReadingValues: nil,
                    bgReadingDates: nil,
                    isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
                    urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                    lowLimitInMgDl: UserDefaults.standard.lowMarkValue,
                    highLimitInMgDl: UserDefaults.standard.highMarkValue,
                    urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue,
                    targetValueInMgDl: targetValueInMgDl,
                    liveActivityType: nil,
                    hoursToShowScalingHours: miniChartHoursToShow,
                    glucoseCircleDiameterScalingHours: miniChartHoursToShow,
                    overrideChartHeight: geometry.size.height,
                    overrideChartWidth: geometry.size.width,
                    highContrast: nil,
                    chartState: chartState
                )
                .transaction { transaction in
                    transaction.animation = nil
                }
                .contentShape(Rectangle())
                // Treat the fixed mini-chart as a scrubber: moving its active window updates the shared
                // coordinator and therefore the main chart, while the overview data stays stationary.
                .gesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { value in
                            if activeWindowDragIsEnabled == nil {
                                activeWindowDragIsEnabled = activeWindowContains(
                                    xPosition: value.startLocation.x,
                                    chartWidth: geometry.size.width,
                                    overviewStartDate: overviewStartDate,
                                    overviewEndDate: renderedOverviewEndDate
                                )
                            }

                            guard activeWindowDragIsEnabled == true else { return }

                            scrollCoordinator.updateVisibleRangeFromOverview(
                                value: value,
                                overviewStartDate: overviewStartDate,
                                overviewEndDate: renderedOverviewEndDate,
                                leadingEdgeInsetTimeInterval: edgeInsetTimeInterval,
                                chartWidth: geometry.size.width
                            )
                            updateChartStateIfNeeded()
                        }
                        .onEnded { value in
                            let shouldFinishDrag = activeWindowDragIsEnabled ?? activeWindowContains(
                                xPosition: value.startLocation.x,
                                chartWidth: geometry.size.width,
                                overviewStartDate: overviewStartDate,
                                overviewEndDate: renderedOverviewEndDate
                            )
                            activeWindowDragIsEnabled = nil

                            guard shouldFinishDrag else { return }

                            scrollCoordinator.finishUpdatingVisibleRangeFromOverview(
                                value: value,
                                overviewStartDate: overviewStartDate,
                                overviewEndDate: renderedOverviewEndDate,
                                leadingEdgeInsetTimeInterval: edgeInsetTimeInterval,
                                chartWidth: geometry.size.width
                            )
                            finishChartScroll()
                        }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded(cycleMiniChartHoursToShow))
                .clipped()
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
        }
        .frame(height: Layout.chartHeight)
    }

    /// Converts the active window's dates into the same extended coordinate space used to render
    /// the mini-chart, so only touches that begin within the visible window can move it.
    private func activeWindowContains(
        xPosition: CGFloat,
        chartWidth: CGFloat,
        overviewStartDate: Date,
        overviewEndDate: Date
    ) -> Bool {
        guard chartWidth > 0,
              let activeWindowStartDate = chartState.overlayWindowStartDate,
              let activeWindowEndDate = chartState.overlayWindowEndDate,
              activeWindowStartDate < activeWindowEndDate else {
            return false
        }

        let overviewTimeInterval = overviewEndDate.timeIntervalSince(overviewStartDate)
        let visibleActiveStartDate = max(activeWindowStartDate, overviewStartDate)
        let visibleActiveEndDate = min(activeWindowEndDate, overviewEndDate)

        guard overviewTimeInterval > 0, visibleActiveStartDate < visibleActiveEndDate else { return false }

        let activeStartX = CGFloat(visibleActiveStartDate.timeIntervalSince(overviewStartDate) / overviewTimeInterval) * chartWidth
        let activeEndX = CGFloat(visibleActiveEndDate.timeIntervalSince(overviewStartDate) / overviewTimeInterval) * chartWidth

        return xPosition >= activeStartX && xPosition <= activeEndX
    }

    /// Uses one time-equivalent inset for both rounded corners without changing chart data. The
    /// trailing span protects the `now` edge. The overview-only clamp protects the leading edge.
    private func overviewEdgeInsetTimeInterval(chartWidth: CGFloat) -> TimeInterval {
        let visibleTimeInterval = chartState.endDate.timeIntervalSince(chartState.startDate)
        return ConstantsGlucoseChartSwiftUI.miniChartEdgeInsetTimeInterval(
            visibleTimeInterval: visibleTimeInterval,
            chartWidth: chartWidth
        )
    }
}
