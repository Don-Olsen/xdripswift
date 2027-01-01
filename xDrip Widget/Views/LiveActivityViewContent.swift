//
//  LiveActivityViewContent.swift
//  xdrip
//
//  Created by Paul Plant on 30/7/25.
//  Copyright © 2025 Johan Degraeve. All rights reserved.
//

import AppIntents
import SwiftUI
import WidgetKit

// Standard Lock Screen Live Activity view.
struct LiveActivityViewContent: View {
    let context: ActivityViewContext<XDripWidgetAttributes>
    @Environment(\.isActivityFullscreen) private var isFullscreen
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        let state = context.state
        let now = Date()
        if !isFullscreen, !context.isStale, !state.warnUserToOpenApp, !state.showsSensorWarmupStatus,
           state.liveActivityType != .disabled, state.needsLowHelp != true,
           let action = state.penAction, now < action.validUntil,
           action.phase != .review || !redactionReasons.contains(.privacy),
           let reading = state.bgReadingDate,
           (0..<ConstantsWidgetExtension.bgReadingDateStaleInMinutes).contains(now.timeIntervalSince(reading)) {
            LiveActivityPenView(state: state, action: action)
                .id(action.token)
        } else {
            LiveActivityViewContentState(state: state, shortcut: isFullscreen ? .hidden : .link, isStale: context.isStale)
        }
    }
}

/// Only the iPhone Lock Screen receives the short-lived action. Settings and the small
/// activity family continue to render the ordinary glucose presentation.
struct LiveActivityPenView: View {
    let state: XDripWidgetAttributes.ContentState
    let action: LivePenAction

    // Keep the offer and edit targets aligned. A second tap in the same place cannot log.
    private let trailingWidth: CGFloat = 110

    var body: some View {
        Group {
            if #available(iOS 17.0, *), action.phase == .review, let units = action.units, !units.isEmpty {
                VStack(spacing: 6) {
                    reading
                    HStack {
                        Text("Samlet forslag")
                        Spacer(minLength: 4)
                        Text("\(units) E").bold().monospacedDigit()
                    }
                    .font(.headline)
                    .accessibilityElement(children: .combine)
                    .privacySensitive()
                    HStack(spacing: 8) {
                        Button(intent: LivePenIntent(token: action.token)) {
                            pill("Registrér \(units)\u{00A0}E\u{00A0}taget")
                        }
                        .privacySensitive()
                        Link(destination: XDripWidgetAttributes.penCalculatorURL) {
                            pill("Ret i app", secondary: true)
                        }
                        .frame(width: trailingWidth)
                    }
                }
            } else if state.liveActivityType == .minimal {
                HStack(spacing: 8) {
                    reading
                    status.frame(width: trailingWidth)
                }
            } else {
                VStack(spacing: 6) {
                    reading
                    HStack(spacing: 8) {
                        GeometryReader { geometry in
                            GlucoseChartView(glucoseChartType: .liveActivity,
                                bgReadingValues: state.bgReadingValues, bgReadingDates: state.bgReadingDates,
                                isMgDl: state.isMgDl, urgentLowLimitInMgDl: state.urgentLowLimitInMgDl,
                                lowLimitInMgDl: state.lowLimitInMgDl, highLimitInMgDl: state.highLimitInMgDl,
                                urgentHighLimitInMgDl: state.urgentHighLimitInMgDl, liveActivityType: state.liveActivityType,
                                hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil,
                                overrideChartHeight: geometry.size.height, overrideChartWidth: geometry.size.width, highContrast: nil)
                        }
                        .frame(height: ConstantsGlucoseChartSwiftUI.viewHeightLiveActivityNormal)
                        status.frame(width: trailingWidth)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .activityBackgroundTint(.black)
    }

    private var reading: some View {
        HStack(spacing: 8) {
            Text("\(state.bgValueStringInUserChosenUnit()) \(state.trendArrow())")
                .font(.title.bold())
                .foregroundStyle(state.bgTextColor())
            VStack(alignment: .leading, spacing: 1) {
                Text("\(state.deltaChangeStringInUserChosenUnit()) \(state.bgUnitString)")
                    .font(.footnote.weight(.semibold))
                if let date = state.bgReadingDate {
                    Text(date, style: .time)
                        .font(.caption)
                        .foregroundStyle(Color("colorSecondary"))
                }
            }
            Spacer(minLength: 0)
            if state.liveActivityType == .large, state.showsTherapyMetrics {
                let metrics = state.resolvedTherapyMetrics
                VStack(alignment: .trailing, spacing: 1) {
                    if metrics.iob.isVisible() {
                        Text("IOB \(metrics.iob.number(isIOB: true)) E")
                    }
                    if metrics.cob.isVisible() {
                        Text("COB \(metrics.cob.number(isIOB: false)) g")
                    }
                }
                .font(.footnote)
                .privacySensitive()
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        if #available(iOS 17.0, *), action.phase == .offer {
            Button(intent: LivePenIntent(token: action.token)) {
                pill("Se forslag")
            }
        } else if action.phase == .saved {
            VStack(spacing: 2) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                Text("Registreret")
                if let units = action.units { Text("\(units) E").bold().monospacedDigit() }
            }
            .font(.footnote)
            .accessibilityElement(children: .combine)
            .privacySensitive()
        } else if action.phase == .checkHistory {
            Text("Tjek historikken i appen")
                .font(.footnote.bold())
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .lineLimit(3)
        } else {
            Link(destination: XDripWidgetAttributes.penCalculatorURL) {
                pill("Åbn beregner")
            }
        }
    }

    private func pill(_ title: String, secondary: Bool = false) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(secondary ? Color.white : .black)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(secondary ? Color.white.opacity(0.18) : .cyan, in: Capsule())
            .contentShape(Capsule())
    }
}

/// The production Live Activity layout, separated from `ActivityViewContext` so the main app can
/// show the exact selected presentation in Settings.
struct LiveActivityViewContentState: View {
    let state: XDripWidgetAttributes.ContentState
    enum Shortcut { case hidden, preview, link }
    var shortcut: Shortcut = .hidden
    var isStale = false

    func showsCalculator(at now: Date) -> Bool {
        shortcut != .hidden && state.showPenCalculator == true && state.liveActivityType != .disabled
            && state.followerPatientName == nil && !state.warnUserToOpenApp && !state.showsSensorWarmupStatus
            && (state.penAction?.validUntil ?? .distantPast) <= now
    }

    // The ordinary shortcut never carries a proposal, a dose or an authorization.
    @ViewBuilder private var calculatorShortcut: some View {
        if showsCalculator(at: Date()) {
            let help = state.needsLowHelp == true
            let title = state.lowCheckAt.map { due in
                due <= Date() ? "Mål nu" : "Tjek " + due.formatted(date: .omitted, time: .shortened)
            } ?? (help ? "Tjek" : "Beregn")
            let label = Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(help ? Color.orange : Color.cyan)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 68, height: 34)
                .background((help ? Color.orange : Color.cyan).opacity(0.17), in: Capsule())
                .frame(height: 44)
                .contentShape(Rectangle())
            if shortcut == .link {
                Link(destination: XDripWidgetAttributes.penCalculatorURL) { label }
                    .accessibilityLabel(help ? "Åbn hjælp i xDrip. " + title : "Åbn bolusberegner i xDrip")
                    .buttonStyle(.plain)
            } else {
                label
            }
        }
    }

    var body: some View {
        if state.liveActivityType != .disabled, state.showsSensorWarmupStatus, let endDate = state.sensorWarmupEndDate {
            LiveActivitySensorWarmupView(endDate: endDate, waitingForReading: state.isWaitingForSensorReading)
                .padding(.vertical, 16)
                .activityBackgroundTint(.black)
        } else {
            normalContent
        }
    }

    @ViewBuilder
    private var normalContent: some View {
        switch state.liveActivityType {
        case .minimal:
            // Minimal presentation with no chart.
            ZStack {
                HStack(alignment: .center) {
                    Text("\(state.bgValueStringInUserChosenUnit()) \(state.trendArrow(isStale: isStale))")
                        .font(.largeTitle).bold()
                        .foregroundStyle(state.bgTextColor(isStale: isStale))
                        .lineLimit(1)
                        .minimumScaleFactor(0.2)

                    Spacer()

                    HStack(alignment: .center, spacing: 12) {
                        deltaAndUnitText(font: .title)
                            .lineLimit(1)
                            .minimumScaleFactor(0.2)

                        if let deviceStatusIconImage = state.deviceStatusIconImage(), let deviceStatusColor = state.deviceStatusColor() {
                            deviceStatusIconImage
                                .font(.title2).bold()
                                .foregroundStyle(deviceStatusColor)
                        }
                        calculatorShortcut
                    }
                }

                if state.warnUserToOpenApp {
                    openAppWarning("Open app...")
                }
            }
            .activityBackgroundTint(.black)
            .padding([.leading, .trailing], 20)

        case .normal:
            // Normal presentation with compact chart.
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    Text("\(state.bgValueStringInUserChosenUnit())\(state.trendArrow(isStale: isStale))")
                        .font(.largeTitle).bold()
                        .foregroundStyle(state.bgTextColor(isStale: isStale))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if let deviceStatusIconImage = state.deviceStatusIconImage(), let deviceStatusColor = state.deviceStatusColor() {
                        HStack(alignment: .center, spacing: 12) {
                            deltaText(font: .title2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.2)

                            deviceStatusIconImage
                                .font(.body).bold()
                                .foregroundStyle(deviceStatusColor)
                        }
                    } else {
                        deltaAndUnitText(font: .title2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.2)
                    }
                }
                .layoutPriority(1)

                GeometryReader { chartGeometry in
                    ZStack {
                        GlucoseChartView(glucoseChartType: .liveActivity, bgReadingValues: state.bgReadingValues, bgReadingDates: state.bgReadingDates, isMgDl: state.isMgDl, urgentLowLimitInMgDl: state.urgentLowLimitInMgDl, lowLimitInMgDl: state.lowLimitInMgDl, highLimitInMgDl: state.highLimitInMgDl, urgentHighLimitInMgDl: state.urgentHighLimitInMgDl, liveActivityType: .normal, hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil, overrideChartHeight: nil, overrideChartWidth: max(chartGeometry.size.width, 0), highContrast: nil)

                        if state.warnUserToOpenApp {
                            VStack(alignment: .center) {
                                Spacer()
                                openAppWarning("Open \(ConstantsHomeView.applicationName)")
                                Spacer()
                            }
                            .padding(8)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                calculatorShortcut
            }
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity)
            .activityBackgroundTint(.black)
            .padding(.top, 10)
            .padding(.bottom, 10)

        case .large:
            // Detailed presentation with full chart and metadata.
            ZStack {
                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: 10) {
                        Text("\(state.bgValueStringInUserChosenUnit()) \(state.trendArrow(isStale: isStale))")
                            .font(.largeTitle).fontWeight(.bold)
                            .foregroundStyle(state.bgTextColor(isStale: isStale))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)

                        if let deviceStatusIconImage = state.deviceStatusIconImage(), let deviceStatusColor = state.deviceStatusColor() {
                            deltaText(font: .title)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)

                            Spacer(minLength: 6)

                            if state.showsTherapyMetrics {
                                aidMetrics()
                            }

                            deviceStatusIconImage
                                .font(.title3).bold()
                                .foregroundStyle(deviceStatusColor)
                        } else {
                            Spacer()

                            if state.showsTherapyMetrics {
                                deltaText(font: .title)
                                aidMetrics()
                            } else {
                                deltaAndUnitText(font: .title)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                            }
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                    .padding(.leading, 15)
                    .padding(.trailing, 15)

                    HStack(spacing: 10) {
                        GeometryReader { chartGeometry in
                            GlucoseChartView(glucoseChartType: .liveActivity, bgReadingValues: state.bgReadingValues, bgReadingDates: state.bgReadingDates, isMgDl: state.isMgDl, urgentLowLimitInMgDl: state.urgentLowLimitInMgDl, lowLimitInMgDl: state.lowLimitInMgDl, highLimitInMgDl: state.highLimitInMgDl, urgentHighLimitInMgDl: state.urgentHighLimitInMgDl, liveActivityType: .large, hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil, overrideChartHeight: nil, overrideChartWidth: max(chartGeometry.size.width, 0), highContrast: nil)
                        }
                        calculatorShortcut
                    }
                    .frame(height: ConstantsGlucoseChartSwiftUI.viewHeightLiveActivityLarge)
                    .padding(.horizontal, 15)

                    HStack(alignment: .center, spacing: 8) {
                        if let sensorNoiseIndicatorColor = state.sensorNoiseIndicatorColor() {
                            Circle()
                                .fill(sensorNoiseIndicatorColor)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle()
                                        .stroke(sensorNoiseIndicatorColor.opacity(0.35), lineWidth: 3)
                                }
                        }

                        // Prefer the follower patient name when one is available.
                        Text(state.followerPatientName ?? state.dataSourceDescription)
                            .font(.caption).bold()
                            .foregroundStyle(Color("colorSecondary"))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 8)

                        Text("Last reading at \(state.bgReadingDate?.formatted(date: .omitted, time: .shortened) ?? "--:--")")
                            .font(.caption)
                            .foregroundStyle(Color("colorSecondary"))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if state.warnUserToOpenApp {
                    VStack(alignment: .center) {
                        openAppWarning("Please open \(ConstantsHomeView.applicationName)")
                    }
                }
            }
            .activityBackgroundTint(.black)

        case .disabled:
            EmptyView()
        }
    }

    private func deltaText(font: Font) -> Text {
        Text(state.deltaChangeStringInUserChosenUnit(isStale: isStale))
            .font(font).fontWeight(.semibold)
            .foregroundColor(state.deltaChangeTextColor(isStale: isStale))
    }

    private func deltaAndUnitText(font: Font) -> Text {
        deltaText(font: font)
            + Text(" \(state.bgUnitString)")
            .font(font)
            .foregroundColor(Color("colorTertiary"))
    }

    private func aidMetrics() -> some View {
        // Match the delta size, with room to adapt on narrower screens.
        ViewThatFits(in: .horizontal) {
            aidMetricsRow(font: .title)
            aidMetricsRow(font: .system(size: 26))
            aidMetricsRow(font: .system(size: 24))
        }
    }

    private func aidMetricsRow(font: Font) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let metrics = state.resolvedTherapyMetrics
            HStack(alignment: .center, spacing: 12) {
                if metrics.iob.isVisible(at: context.date) {
                    let iobValue = metrics.iob.value(at: context.date)?.formatted(.number.precision(.fractionLength(1))) ?? "-"
                    aidMetric(value: iobValue, unit: "U", font: font)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(metrics.iob.accessibilityName(isIOB: true))
                        .accessibilityValue("\(iobValue) U")
                }
                if metrics.cob.isVisible(at: context.date) {
                    aidMetric(value: metrics.cob.number(isIOB: false, at: context.date), unit: "g", font: font)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(metrics.cob.accessibilityName(isIOB: false))
                        .accessibilityValue(metrics.cob.formatted(isIOB: false, at: context.date))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .lineLimit(1)
        }
    }

    private func aidMetric(value: String, unit: String, font: Font) -> some View {
        HStack(alignment: .center, spacing: 2) {
            Text(value)
                .fontWeight(.regular)

            Text(unit)
        }
        .font(font)
        .foregroundColor(Color("colorSecondary"))
    }

    private func openAppWarning(_ text: String) -> some View {
        Text(text)
            .font(.footnote).bold()
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
            .background(.cyan).opacity(0.9)
            .cornerRadius(10)
    }
}

/// shared warm-up view for the Lock Screen, Dynamic Island, CarPlay and Smart Stack
struct LiveActivitySensorWarmupView: View {
    let endDate: Date
    var waitingForReading = false
    var compactWidth: CGFloat? = nil

    var body: some View {
        if let compactWidth {
            compactContent(width: compactWidth)
        } else {
            phoneContent
        }
    }

    private var phoneContent: some View {
        HStack(spacing: 40) {
            Image("AppIconPreview")
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .accessibilityLabel(ConstantsHomeView.applicationName)

            HStack(spacing: 8) {
                Image(systemName: "hourglass")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .fixedSize()
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(waitingForReading ? Texts_Common.sensorWarmupComplete : Texts_Common.sensorWarmingUp)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(waitingForReading ? Texts_Common.sensorWaitingForReading : String(format: Texts_Common.sensorWarmupUntilFormat, endDate.formatted(date: .omitted, time: .shortened)))
                        .font(.subheadline)
                        .foregroundStyle(Color("colorSecondary"))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // keep the horizontal padding here to avoid adding it again in the containing view
        .padding(.leading, 24)
        .padding(.trailing, 8)
        .accessibilityElement(children: .combine)
    }

    private func compactContent(width: CGFloat) -> some View {
        let roomy = width >= 280
        let iconSize: CGFloat = roomy ? 40 : 32

        return HStack(spacing: roomy ? 20 : 12) {
            Image("AppIconPreview")
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: roomy ? 9 : 7))
                .accessibilityLabel(ConstantsHomeView.applicationName)

            HStack(spacing: roomy ? 8 : 6) {
                Image(systemName: "hourglass")
                    .font(.system(size: roomy ? 18 : 16))
                    .foregroundStyle(.orange)
                    .fixedSize()
                    .accessibilityHidden(true)

                // fit both lines together so "Until" doesn't become larger than the title
                ViewThatFits(in: .horizontal) {
                    compactText(titleSize: roomy ? 16 : 14, timeSize: roomy ? 14 : 12)
                    compactText(titleSize: 12, timeSize: 10)
                    compactText(titleSize: 10, timeSize: 9, scalesToFit: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, roomy ? 12 : 10)
        .accessibilityElement(children: .combine)
    }

    private func compactText(titleSize: CGFloat, timeSize: CGFloat, scalesToFit: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(waitingForReading ? Texts_Common.sensorWarmupComplete : Texts_Common.sensorWarmingUp)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
            Text(waitingForReading ? Texts_Common.sensorWaitingForReading : String(format: Texts_Common.sensorWarmupUntilFormat, endDate.formatted(date: .omitted, time: .shortened)))
                .font(.system(size: timeSize))
                .foregroundStyle(Color("colorSecondary"))
        }
        .lineLimit(1)
        .minimumScaleFactor(scalesToFit ? 0.5 : 1)
        .fixedSize(horizontal: !scalesToFit, vertical: false)
    }
}
