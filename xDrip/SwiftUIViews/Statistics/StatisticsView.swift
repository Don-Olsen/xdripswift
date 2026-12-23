//
//  StatisticsView.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import SwiftUI

/// Presents CGM, AGP and trend statistics for the selected period.
struct StatisticsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var viewModel: StatisticsViewModel
    @State private var isShowingReportGenerator = false
    @State private var selectedPage: StatisticsPage = .cgmData
    private let statisticsManager: StatisticsManager
    private let refreshRevision: Int

    init(statisticsManager: StatisticsManager, refreshRevision: Int = 0) {
        self.statisticsManager = statisticsManager
        self.refreshRevision = refreshRevision
        _viewModel = StateObject(wrappedValue: StatisticsViewModel(statisticsManager: statisticsManager))
    }

    var body: some View {
        VStack(spacing: 0) {
            contentArea
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Texts_Common.statisticsTitle)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                OnlineHelpButton(topic: .statistics)

                Button {
                    isShowingReportGenerator = true
                } label: {
                    Label(Texts_Common.reportGenerateTitle, systemImage: StatisticsReportButton.systemImage)
                        .labelStyle(.iconOnly)
                }
                .tint(ConstantsAppColors.toolbarAction)
            }
        }
        .sheet(isPresented: $isShowingReportGenerator) {
            GenerateReportView(statisticsManager: statisticsManager)
                .ipadLargeSheet(width: 980, height: 840)
        }
        .task(id: refreshRevision) {
            // The manager invalidates cached calculations after Core Data changes. Re-run the view
            // request as well so a Statistics tab that remains open cannot retain the old result.
            viewModel.load()
        }
    }

    @ViewBuilder private var contentArea: some View {
        if viewModel.isLoading && viewModel.analytics == nil {
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let analytics = viewModel.analytics, analytics.hasData {
            if UIDevice.current.userInterfaceIdiom == .pad {
                GeometryReader { geometry in
                    if IPadLayoutClass.resolve(
                        isPad: true,
                        width: geometry.size.width,
                        usesAccessibilityText: dynamicTypeSize.isAccessibilitySize
                    ) == .compact {
                        phoneContent(analytics: analytics)
                    } else {
                        ipadContent(analytics: analytics, width: geometry.size.width)
                    }
                }
            } else {
                phoneContent(analytics: analytics)
            }
        } else {
            periodPicker
            StatisticsEmptyStateView()
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func phoneContent(analytics: GlucoseReportAnalytics) -> some View {
        TabView(selection: $selectedPage) {
            ForEach(StatisticsPage.allCases) { page in
                StatisticsPageScrollView {
                    statisticsControls
                    pageContent(page, analytics: analytics)
                }
                .tag(page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func ipadContent(analytics: GlucoseReportAnalytics, width: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                statisticsControls
                    .frame(maxWidth: 520)

                if selectedPage == .cgmData {
                    StatisticsWeekCard(analytics: analytics)
                    HStack(alignment: .top, spacing: 14) {
                        StatisticsSection(title: Texts_Common.statisticsTimeInRange, detail: "TIR") {
                            StatisticsRangeCard(usesMgDl: analytics.usesMgDl, buckets: analytics.rangeDistribution.timeInRangeBuckets(usesMgDl: analytics.usesMgDl))
                        }
                        .frame(maxWidth: .infinity)

                        StatisticsSection(title: Texts_Common.statisticsTimeInTightRange, detail: "TITR") {
                            StatisticsRangeCard(usesMgDl: analytics.usesMgDl, buckets: analytics.tightRangeDistribution.tightRangeBuckets(usesMgDl: analytics.usesMgDl))
                        }
                        .frame(maxWidth: .infinity)
                    }

                    StatisticsSummaryView(analytics: analytics, columnCount: width >= 980 ? 4 : 2)
                    if let lowSoon = viewModel.lowSoonStatistics {
                        StatisticsLowSoonCard(summary: lowSoon)
                    }
                } else {
                    StatisticsAGPCard(analytics: analytics)

                    HStack(alignment: .top, spacing: 14) {
                        StatisticsTrendCard(trendPoints: analytics.trendPoints)
                            .frame(maxWidth: .infinity)
                        StatisticsDailyPatternCard(analytics: analytics, period: viewModel.selectedPeriod)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxWidth: 1240)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func pageContent(_ page: StatisticsPage, analytics: GlucoseReportAnalytics) -> some View {
        switch page {
        case .cgmData:
            StatisticsCGMDataPage(analytics: analytics)
            if let lowSoon = viewModel.lowSoonStatistics {
                StatisticsLowSoonCard(summary: lowSoon)
            }
        case .cgmStatistics:
            StatisticsCGMStatisticsPage(analytics: analytics, period: viewModel.selectedPeriod)
        }
    }

    private var statisticsControls: some View {
        let layout = dynamicTypeSize >= .xLarge
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            pagePicker
            periodPicker
                .font(.subheadline.weight(.semibold))
                .layoutPriority(1)
        }
    }

    @ViewBuilder private var pagePicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            let layout = dynamicTypeSize >= .accessibility3
                ? AnyLayout(VStackLayout(spacing: 4))
                : AnyLayout(HStackLayout(spacing: 4))
            layout {
                ForEach(StatisticsPage.allCases) { page in
                    Button { selectedPage = page } label: {
                        Text(page.title)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(page == selectedPage ? Color(.systemGray4) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == selectedPage ? .isSelected : [])
                }
            }
            .padding(4)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        } else {
            Picker(Texts_Common.statisticsSection, selection: $selectedPage) {
                ForEach(StatisticsPage.allCases) { page in
                    Text(page.title).tag(page)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var periodPicker: some View {
        let periods = viewModel.selectablePeriods
        let title = viewModel.selectedPeriod.optionTitle
        if periods.count > 1 {
            Menu {
                Picker(Texts_Common.statisticsPeriod, selection: $viewModel.selectedPeriod) {
                    ForEach(periods) { period in
                        Text(period.optionTitle).tag(period)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").accessibilityHidden(true)
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Texts_Common.statisticsPeriod)
            .accessibilityValue(title)
        } else if !periods.isEmpty || viewModel.analytics?.hasData == true {
            Text(title)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Texts_Common.statisticsPeriod)
                .accessibilityValue(title)
        }
    }

}

/// Requests in the local journal are shown as planned warnings, never as
/// proof that an iPhone or Apple Watch delivered a notification.
private struct StatisticsLowSoonCard: View {
    let summary: LowSoonStatisticsSummary
    @State private var showsEvaluation = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func formatted(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return String(format: "%.1f", value)
    }

    var body: some View {
        StatisticsSection(title: "Lavt om lidt · seneste 30 dage", detail: "Lokal evaluering") {
            VStack(alignment: .leading, spacing: 8) {
                row("Lave episoder (mindst 15 min)", "\(summary.lowEpisodes)")
                row("Planlagt varsel før lav",
                    "\(summary.episodesWithPlannedWarning)/\(summary.evaluableEpisodes) vurderbare")
                DisclosureGroup(isExpanded: $showsEvaluation) {
                    VStack(alignment: .leading, spacing: 8) {
                        row("Gennemsnitligt varsel", summary.meanPlannedLeadMinutes.map {
                            "\(formatted($0)) min"
                        } ?? "–")
                        row("Planlagte varsler uden målt lav pr. vurderbar dag",
                            formatted(summary.plannedWarningsWithoutLowPerEvaluableDay))
                        row("Vurderbare dage", "\(summary.evaluableDays)")
                        row("Heraf fulgt af registrerede kulhydrater",
                            "\(summary.thoseWithRecordedCarbs)")
                        row("Heraf under 4,4 mmol/L", "\(summary.thoseReachingBelow4Point4)")
                        if summary.unevaluableWarnings > 0 {
                            row("Varsler uden nok efterfølgende målinger",
                                "\(summary.unevaluableWarnings)")
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Flere tal om varsler")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                Text("En planlagt notifikation er ikke dokumentation for, at den blev vist, hørt eller mærket. Huller i målinger eller evaluering tæller ikke som normale dage.")
                    .font(.caption)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(title)
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private enum StatisticsPage: String, CaseIterable, Identifiable {
    case cgmData
    case cgmStatistics

    var id: Self { self }

    var title: String {
        switch self {
        case .cgmData:
            return Texts_Common.statisticsSummary
        case .cgmStatistics:
            return Texts_Common.statisticsTrends
        }
    }
}

private enum StatisticsReportButton {
    static let systemImage = "chart.line.text.clipboard"
}

private struct StatisticsPageScrollView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                content
            }
            .padding(.bottom, 12)
        }
    }
}

/// Reuse the report's local-day buckets. Empty days are never scored as 0%.
private struct StatisticsWeekCard: View {
    let analytics: GlucoseReportAnalytics
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let days = Array(analytics.dailySummaries.suffix(7))
        if let first = days.first, let last = days.last {
            let start = first.date.formatted(.dateTime.day().month(.abbreviated))
            let end = last.date.formatted(.dateTime.day().month(.abbreviated))
            StatisticsSection(title: GlucoseForecastTexts.text("forecast.weekTitle", fallback: "Your week"),
                              detail: "\(start) – \(end)") {
                VStack(alignment: .leading, spacing: 12) {
                    let limits = GlucoseReportClinicalConstants.self
                    let lower = RootHomeNumberFormatting.glucose(limits.timeInRangeLowMgDl, isMgDl: analytics.usesMgDl)
                    let upper = RootHomeNumberFormatting.glucose(limits.timeInRangeHighMgDl, isMgDl: analytics.usesMgDl)
                    let unit = analytics.usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
                    let caption = GlucoseForecastTexts.text("forecast.weekCaption", fallback: "Readings in range")
                    Text("\(caption) · \(lower)–\(upper) \(unit)")
                        .font(.footnote).foregroundStyle(.secondary)
                    let vertical = size >= .xxLarge
                    let layout = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
                    layout {
                        ForEach(days) { day in
                            let value = day.sampleCount > 0 ? "\(Int(day.targetPercentage.rounded())) %" : "–"
                            let label = day.date.formatted(.dateTime.weekday(.short))
                            if vertical {
                                LabeledContent(label, value: day.sampleCount > 0 ? value :
                                    GlucoseForecastTexts.text("forecast.weekMissing", fallback: "No readings"))
                            } else {
                                VStack(spacing: 5) {
                                    Text(value).font(.caption2.weight(.semibold)).monospacedDigit()
                                    GeometryReader { proxy in
                                        ZStack(alignment: .bottom) {
                                            Capsule().fill(Color.secondary.opacity(0.12))
                                            Capsule().fill(Color(.systemTeal))
                                                .frame(height: proxy.size.height * CGFloat(day.targetPercentage / 100))
                                        }
                                    }
                                    .frame(width: 14, height: 45)
                                    Text(label).font(.caption)
                                }
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).day().month()))
                                .accessibilityValue(day.sampleCount > 0 ? value :
                                    GlucoseForecastTexts.text("forecast.weekMissing", fallback: "No readings"))
                            }
                        }
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }
}

private struct StatisticsCGMDataPage: View {
    let analytics: GlucoseReportAnalytics
    @State private var showsDetails = false

    var body: some View {
        StatisticsSection(title: Texts_Common.statisticsTimeInRange, detail: "TIR") {
            StatisticsRangeCard(usesMgDl: analytics.usesMgDl, buckets: analytics.rangeDistribution.timeInRangeBuckets(usesMgDl: analytics.usesMgDl))
        }
        StatisticsSummaryView(analytics: analytics, metrics: .overview)
        StatisticsWeekCard(analytics: analytics)
        DisclosureGroup(isExpanded: $showsDetails) {
            VStack(spacing: 12) {
                StatisticsSummaryView(analytics: analytics, metrics: .additional)
                StatisticsSection(title: Texts_Common.statisticsTimeInTightRange, detail: "TITR") {
                    StatisticsRangeCard(usesMgDl: analytics.usesMgDl, buckets: analytics.tightRangeDistribution.tightRangeBuckets(usesMgDl: analytics.usesMgDl))
                }
            }
        } label: {
            Label(RootHomeText.label("statisticsMoreMetrics", "More metrics · CV, GMI, TITR"),
                  systemImage: "chart.bar")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .padding(.horizontal, 12)
        .padding(.bottom, showsDetails ? 12 : 0)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct StatisticsCGMStatisticsPage: View {
    let analytics: GlucoseReportAnalytics
    let period: GlucoseReportPeriod

    var body: some View {
        StatisticsAGPCard(analytics: analytics)
        StatisticsTrendCard(trendPoints: analytics.trendPoints)
        StatisticsDailyPatternCard(analytics: analytics, period: period)
    }
}

private struct StatisticsSummaryView: View {
    enum Metrics { case all, overview, additional }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("useIFCCA1C") private var usesIFCC = false
    let analytics: GlucoseReportAnalytics
    var columnCount = 2
    var metrics: Metrics = .all

    private let tileSpacing: CGFloat = 10
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: tileSpacing), count: dynamicTypeSize >= .xxLarge ? 1 : columnCount)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: tileSpacing) {
            if metrics != .additional {
                tile(
                    Texts_Common.statisticsDataCapture,
                    GlucoseReportFormatting.percentage(analytics.dataCapturePercentage),
                    String(format: Texts_Common.statisticsTargetGreaterThanOrEqual, GlucoseReportFormatting.percentage(GlucoseReportClinicalConstants.minimumDataCapturePercentage)),
                    gauge: StatisticsGauge(
                        value: analytics.dataCapturePercentage,
                        target: GlucoseReportClinicalConstants.minimumDataCapturePercentage,
                        upperBound: 100,
                        isLowerBetter: false
                    )
                )
                tile(Texts_Common.averageStatistics, GlucoseReportFormatting.glucose(analytics.averageMgDl, usesMgDl: analytics.usesMgDl), Texts_Common.statisticsAverageGlucose)
            }
            if metrics != .overview {
                tile(
                    Texts_Common.cvStatistics,
                    GlucoseReportFormatting.percentage(analytics.coefficientOfVariation),
                    String(format: Texts_Common.statisticsTargetLessThanOrEqual, GlucoseReportFormatting.percentage(GlucoseReportClinicalConstants.coefficientOfVariationTargetPercentage)),
                    gauge: StatisticsGauge(
                        value: analytics.coefficientOfVariation,
                        target: GlucoseReportClinicalConstants.coefficientOfVariationTargetPercentage,
                        upperBound: 50,
                        isLowerBetter: true
                    )
                )
                tile(Texts_Common.statisticsGMI, GlucoseReportFormatting.gmi(analytics.gmiPercentage, usesIFCC: usesIFCC), Texts_Common.statisticsCGMEstimate)
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ detail: String, gauge: StatisticsGauge? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ConstantsAppColors.secondaryText)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(ConstantsAppColors.primaryText)
            Text(detail)
                .font(.caption)
                .foregroundStyle(ConstantsAppColors.secondaryText)
            if let gauge {
                StatisticsTargetGauge(gauge: gauge)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct StatisticsGauge {
    let value: Double
    let target: Double
    let upperBound: Double
    let isLowerBetter: Bool

    var valueFraction: CGFloat {
        fraction(for: value)
    }

    var targetFraction: CGFloat {
        fraction(for: target)
    }

    var color: Color {
        isOnTarget ? ConstantsAppColors.statisticsInRange : ConstantsAppColors.warning
    }

    private var isOnTarget: Bool {
        isLowerBetter ? value <= target : value >= target
    }

    private func fraction(for value: Double) -> CGFloat {
        guard upperBound > 0 else { return 0 }
        return min(max(CGFloat(value / upperBound), 0), 1)
    }
}

private struct StatisticsTargetGauge: View {
    let gauge: StatisticsGauge

    var body: some View {
        GeometryReader { geometry in
            let barHeight: CGFloat = 5
            let targetX = geometry.size.width * gauge.targetFraction
            let markerSize = CGSize(width: 9, height: 11)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: barHeight)

                Capsule()
                    .fill(gauge.color)
                    .frame(width: max(barHeight, geometry.size.width * gauge.valueFraction), height: barHeight)

                Image(systemName: gauge.isLowerBetter ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill")
                    .font(.system(size: markerSize.height, weight: .bold))
                    .foregroundStyle(ConstantsAppColors.primaryText)
                    .scaleEffect(x: 0.72, y: 1)
                    .frame(width: markerSize.width, height: markerSize.height)
                    .offset(
                        x: min(max(targetX - markerSize.width / 2, 0), geometry.size.width - markerSize.width)
                    )
            }
        }
        .frame(height: 11)
        .padding(.top, 5)
    }
}

private struct StatisticsRangeCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let usesMgDl: Bool
    let buckets: [GlucoseReportRangeBucket]

    var body: some View {
        StatisticsCard {
            if let primary = buckets.first(where: { $0.key == .inRange || $0.key == .tightRange }) {
                let primaryLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                primaryLayout {
                    Text(GlucoseReportFormatting.percentage(primary.wholePercentage))
                        .font(.largeTitle.weight(.semibold))
                        .monospacedDigit()
                    Text("\(primary.detail) \(usesMgDl ? "mg/dL" : "mmol/L")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(title(for: primary))
                .accessibilityValue(GlucoseReportFormatting.percentage(primary.wholePercentage) + ", " + primary.detail + (usesMgDl ? " mg/dL" : " mmol/L"))
            }
            GeometryReader { geometry in
                // Exact normalized widths already fill the complete bar. Adding inter-segment
                // spacing would make the rendered distribution wider than 100%.
                HStack(spacing: 0) {
                    ForEach(buckets) { bucket in
                        Rectangle()
                            .fill(bucket.color)
                            .frame(width: segmentWidth(for: bucket, totalWidth: geometry.size.width))
                    }
                }
            }
            .frame(height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                ForEach(buckets.filter { $0.key != .inRange && $0.key != .tightRange }) { bucket in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Circle().fill(bucket.color).frame(width: 7, height: 7)
                            Text(title(for: bucket)).font(.subheadline)
                            Text(GlucoseReportFormatting.percentage(bucket.wholePercentage))
                                .font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        if shouldShowRangeDetail(for: bucket) {
                            Text(bucket.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func segmentWidth(for bucket: GlucoseReportRangeBucket, totalWidth: CGFloat) -> CGFloat {
        totalWidth * CGFloat(max(0, min(100, bucket.percentage)) / 100)
    }

    private func shouldShowRangeDetail(for bucket: GlucoseReportRangeBucket) -> Bool {
        bucket.key == .low || bucket.key == .high
    }

    private func title(for bucket: GlucoseReportRangeBucket) -> String {
        switch bucket.key {
        case .low:
            return Texts_Common.lowStatistics
        case .inRange:
            return Texts_Common.inRangeStatistics
        case .tightRange:
            return Texts_Common.inTightRangeStatistics
        case .high:
            return Texts_Common.highStatistics
        default:
            return bucket.title(language: .english)
        }
    }
}

private struct StatisticsAGPCard: View {
    let analytics: GlucoseReportAnalytics

    var body: some View {
        StatisticsSection(title: Texts_Common.statisticsAmbulatoryGlucoseProfile) {
            StatisticsCard {
                StatisticsAGPChart(points: analytics.agpPoints, usesMgDl: analytics.usesMgDl)
            }
        }
    }
}

private struct StatisticsAGPChart: View {
    let points: [GlucoseReportAGPPoint]
    let usesMgDl: Bool

    var body: some View {
        GeometryReader { geometry in
            AGPChartView(
                points: points,
                usesMgDl: usesMgDl,
                presentation: .statistics,
                emptyMessage: Texts_Common.statisticsInsufficientAGPData,
                fixedPlotWidth: plotWidth(for: geometry.size.width)
            )
        }
        .frame(height: 165)
    }

    private func plotWidth(for availableWidth: CGFloat) -> CGFloat {
        max(0, availableWidth - ConstantsStatistics.chartTrailingAxisWidth)
    }
}

private struct StatisticsTrendCard: View {
    @AppStorage("useIFCCA1C") private var usesIFCC = false
    let trendPoints: [GlucoseReportTrendPoint]

    var body: some View {
        VStack(spacing: 10) {
            StatisticsSection(title: Texts_Common.statisticsGMITrend, detail: trendIntervalTitle) {
                StatisticsCard {
                    trendChart(
                        title: Texts_Common.statisticsGMITrend,
                        yDomain: gmiDomain,
                        decimalPlaces: usesIFCC ? 0 : 1,
                        value: { GlucoseReportClinicalMath.gmiValue($0.gmiPercentage, usesIFCC: usesIFCC) },
                        labelText: { GlucoseReportFormatting.number($0, decimalPlaces: usesIFCC ? 0 : 1) + (usesIFCC ? " mmol/mol" : "%") }
                    )
                }
            }

            StatisticsSection(title: Texts_Common.statisticsCVTrend) {
                StatisticsCard {
                    trendChart(
                        title: Texts_Common.statisticsCVTrend,
                        yDomain: 0 ... 60,
                        decimalPlaces: 0,
                        value: { $0.coefficientOfVariation },
                        labelText: { "\(GlucoseReportFormatting.number($0, decimalPlaces: 0))%" }
                    )
                }
            }

            if hasTDDTrendData {
                StatisticsSection(title: Texts_Common.statisticsAverageTDD) {
                    StatisticsCard {
                        trendChart(
                            title: Texts_Common.statisticsAverageTDD,
                            yDomain: upperDomain(values: trendPoints.compactMap(\.averageTDDPerDay), minimum: 20),
                            decimalPlaces: 0,
                            value: { $0.averageTDDPerDay },
                            labelText: { "\(GlucoseReportFormatting.number($0, decimalPlaces: 1)) U" }
                        )
                    }
                }
            }

            if hasCarbTrendData {
                StatisticsSection(title: Texts_Common.statisticsAverageCarbs) {
                    StatisticsCard {
                        trendChart(
                            title: Texts_Common.statisticsAverageCarbs,
                            yDomain: upperDomain(values: trendPoints.compactMap(\.averageCarbsPerDay), minimum: 100),
                            decimalPlaces: 0,
                            value: { $0.averageCarbsPerDay },
                            labelText: { "\(GlucoseReportFormatting.number($0, decimalPlaces: 0)) g" }
                        )
                    }
                }
            }
        }
    }

    private func trendChart(
        title: String,
        yDomain: ClosedRange<Double>,
        decimalPlaces: Int,
        value: @escaping (GlucoseReportTrendPoint) -> Double?,
        labelText: @escaping (Double) -> String
    ) -> some View {
        GeometryReader { geometry in
            Chart {
                ForEach(trendPoints) { point in
                    if let valueForPoint = value(point) {
                        LineMark(
                            x: .value("Date", point.date),
                            y: .value(title, valueForPoint)
                        )
                        .lineStyle(StrokeStyle(lineWidth: 2.0))
                        .foregroundStyle(Color.cyan)
                        .interpolationMethod(.catmullRom)

                        PointMark(
                            x: .value("Date", point.date),
                            y: .value(title, valueForPoint)
                        )
                        .symbolSize(10)
                        .foregroundStyle(Color.cyan)
                        .annotation(position: .top, alignment: annotationAlignment(for: point)) {
                            if isTerminalTrendPoint(point) {
                                Text(labelText(valueForPoint))
                                    .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1, weight: .semibold))
                                    .foregroundStyle(ConstantsAppColors.warning)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .chartXScale(domain: xDomain)
            .chartYScale(domain: yDomain)
            .chartYAxis {
                AxisMarks(position: .trailing, values: yAxisValues(for: yDomain)) { value in
                    AxisGridLine()
                        .foregroundStyle(ConstantsAppColors.secondaryText.opacity(0.55))
                    AxisValueLabel {
                        if let axisValue = value.as(Double.self) {
                            Text(GlucoseReportFormatting.number(axisValue, decimalPlaces: decimalPlaces))
                                .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1))
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                                .monospacedDigit()
                                .frame(width: ConstantsStatistics.chartYAxisLabelWidth, alignment: .leading)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: xGridDates) { _ in
                    AxisGridLine()
                        .foregroundStyle(ConstantsAppColors.secondaryText.opacity(0.55))
                }
            }
            // Fix the plot width itself so differing axis values cannot move the final time point.
            .chartPlotStyle { plotArea in
                plotArea.frame(width: max(0, geometry.size.width - ConstantsStatistics.chartTrailingAxisWidth))
            }
            .overlay {
                if trendPoints.isEmpty {
                    Text(Texts_Common.statisticsInsufficientData)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
            }
        }
        .frame(height: 76)
    }

    private var hasTDDTrendData: Bool {
        trendPoints.contains { $0.averageTDDPerDay != nil }
    }

    private var hasCarbTrendData: Bool {
        trendPoints.contains { $0.averageCarbsPerDay != nil }
    }

    private var trendIntervalTitle: String {
        switch trendPoints.first?.interval {
        case .daily: return Texts_Common.statisticsDaily
        case .threeDay: return Texts_Common.statisticsThreeDay
        case .weekly: return Texts_Common.statisticsWeekly
        case .none: return ""
        }
    }

    private var gmiDomain: ClosedRange<Double> {
        GlucoseReportClinicalMath.gmiDomain(percentages: trendPoints.map(\.gmiPercentage), usesIFCC: usesIFCC)
    }

    private func upperDomain(values: [Double], minimum: Double) -> ClosedRange<Double> {
        guard let maximum = values.max(), maximum > 0 else { return 0 ... minimum }
        return 0 ... max(minimum, ceil(maximum * 1.15 / 10) * 10)
    }

    private var orderedTrendPoints: [GlucoseReportTrendPoint] {
        trendPoints.sorted { $0.date < $1.date }
    }

    private var xDomain: ClosedRange<Date> {
        guard let firstDate = orderedTrendPoints.first?.date,
              let lastDate = orderedTrendPoints.last?.date,
              firstDate < lastDate else {
            let now = Date()
            return now.addingTimeInterval(-24 * 60 * 60) ... now
        }

        return firstDate ... lastDate
    }

    private var xGridDates: [Date] {
        let duration = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound)
        return (0 ... 4).map { index in
            xDomain.lowerBound.addingTimeInterval(duration * Double(index) / 4)
        }
    }

    private func isTerminalTrendPoint(_ point: GlucoseReportTrendPoint) -> Bool {
        point.date == orderedTrendPoints.first?.date || point.date == orderedTrendPoints.last?.date
    }

    private func annotationAlignment(for point: GlucoseReportTrendPoint) -> Alignment {
        guard let firstDate = orderedTrendPoints.first?.date,
              let lastDate = orderedTrendPoints.last?.date else {
            return .center
        }

        if point.date == firstDate {
            return .leading
        }

        if point.date == lastDate {
            return .trailing
        }

        return .center
    }

    private func yAxisValues(for domain: ClosedRange<Double>) -> [Double] {
        let midpoint = (domain.lowerBound + domain.upperBound) / 2
        return [domain.lowerBound, midpoint, domain.upperBound]
    }

}

private struct StatisticsDailyPatternCard: View {
    let analytics: GlucoseReportAnalytics
    let period: GlucoseReportPeriod

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StatisticsSection(title: Texts_Common.statisticsDailyPattern, detail: String(format: Texts_Common.statisticsAverageFormat, GlucoseReportFormatting.percentage(overallInRangePercentage))) {
                StatisticsCard {
                    Chart {
                    ForEach(analytics.dailySummaries) { summary in
                        if summary.sampleCount > 0 {
                            BarMark(
                                x: .value("Date", summary.date, unit: .day),
                                y: .value("In Range", summary.targetPercentage)
                            )
                            .foregroundStyle(ConstantsAppColors.statisticsInRange)
                        }
                    }

                    RuleMark(y: .value("Target", GlucoseReportClinicalConstants.dailyTimeInRangeTargetPercentage))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [3, 4]))
                        .foregroundStyle(Color.primary.opacity(0.9))
                }
                .chartYScale(domain: 0 ... 100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0.0, 25.0, 50.0, 75.0, 100.0]) { value in
                        AxisGridLine()
                            .foregroundStyle(Color(.separator).opacity(0.45))
                        AxisValueLabel {
                            if let axisValue = value.as(Double.self) {
                                Text(axisValue.round(toDecimalPlaces: 0).stringWithoutTrailingZeroes)
                                    .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1))
                                    .foregroundStyle(ConstantsAppColors.secondaryText)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: xAxisDates) { value in
                        AxisTick()
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                        AxisGridLine()
                            .foregroundStyle(Color(.separator).opacity(0.45))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(axisLabel(for: date))
                                    .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1))
                                    .foregroundStyle(ConstantsAppColors.secondaryText)
                            }
                        }
                    }
                }
                .frame(height: 175)
                }
            }

            Text(dailyPatternFooter)
                .font(.caption2)
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .padding(.horizontal, 12)
        }
    }

    /// Format the fixed clinical range in the same units as the rest of this report.
    private var dailyPatternFooter: String {
        let low = GlucoseReportClinicalConstants.timeInRangeLowMgDl.mgDlToMmolAndToString(mgDl: analytics.usesMgDl)
        let high = GlucoseReportClinicalConstants.timeInRangeHighMgDl.mgDlToMmolAndToString(mgDl: analytics.usesMgDl)
        let unit = analytics.usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        return Texts_Common.statisticsDailyPatternFooter(range: "\(low)-\(high) \(unit)")
    }

    private var overallInRangePercentage: Double {
        // Weight the summary with every sample in the selected report period, exactly like the TIR
        // card above. Averaging daily percentages equally produces a different answer whenever one
        // day has less CGM coverage than another.
        analytics.rangeDistribution.target
    }

    private var xAxisDates: [Date] {
        let calendar = Calendar.current
        let dates = analytics.dailySummaries.map(\.date)

        switch period {
        case .ninety:
            return dates.filter { calendar.component(.day, from: $0) == 1 }
        case .oneEighty:
            return dates.filter {
                calendar.component(.day, from: $0) == 1 && calendar.component(.month, from: $0).isMultiple(of: 2)
            }
        case .oneYear:
            return dates.filter {
                calendar.component(.day, from: $0) == 1 && (calendar.component(.month, from: $0) - 1).isMultiple(of: 4)
            }
        case .sixty:
            return dates.enumerated().compactMap { index, date in index.isMultiple(of: 14) ? date : nil }
        default:
            return dates.enumerated().compactMap { index, date in index.isMultiple(of: 7) ? date : nil }
        }
    }

    private func axisLabel(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(period == .seven || period == .thirty || period == .sixty ? "d MMM" : "MMM")
        return formatter.string(from: date)
    }
}

private struct StatisticsSection<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let detail: String?
    @ViewBuilder let content: Content

    init(title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(ConstantsAppColors.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)

                if let detail {
                    Text(detail)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)

            content
        }
    }
}

private struct StatisticsCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ConstantsAppColors.primaryText)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct StatisticsEmptyStateView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(ConstantsAppColors.tertiaryText)
            Text(Texts_Common.statisticsNoDataTitle)
                .font(.headline)
                .foregroundStyle(ConstantsAppColors.primaryText)
            Text(Texts_Common.statisticsNoDataMessage)
                .font(.subheadline)
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 220)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}
