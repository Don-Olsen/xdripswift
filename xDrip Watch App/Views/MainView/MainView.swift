//
//  MainView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 11/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI

struct MainView: View {
    @EnvironmentObject var watchState: WatchStateModel

    // the AGP page intentionally reuses this exact view. Only the chart background changes so the
    // layout does not move when swiping between the normal and AGP pages
    let showsAGPBackground: Bool
    let isVisible: Bool

    // get the array of different hour ranges from the constants file
    // we'll move through this array as the user swipes left/right on the chart
    let hoursToShow: [Double] = ConstantsAppleWatch.hoursToShow

    @Binding var hoursToShowIndex: Int

    // keep the chart range stable during each render pass so glucose and AGP use the same x-axis
    @State private var chartRangeEndDate = Date()

    private let rowSpacing: CGFloat = 2
    private var showsTherapyRow: Bool {
        watchState.aidStatusIconImage() != nil || watchState.resolvedTherapyMetrics.hasVisibleMetrics
    }

    // Reuse the gap below the watchOS toolbar without moving its buttons.
    private let headerTopPadding: CGFloat = -20

    // GlucoseChartView adds a small trailing x-axis span so the latest point is not clipped
    // map AGP across the same span so the background reaches the chart edge too
    private let chartTrailingAGPExtension: TimeInterval = 5 * 60

    init(showsAGPBackground: Bool = false, isVisible: Bool = true, hoursToShowIndex: Binding<Int> = .constant(ConstantsAppleWatch.hoursToShowDefaultIndex)) {
        self.showsAGPBackground = showsAGPBackground
        self.isVisible = isVisible
        _hoursToShowIndex = hoursToShowIndex
    }

    // MARK: -  Body
    var body: some View {
        let chartStartDate = chartRangeEndDate.addingTimeInterval(-hoursToShow[hoursToShowIndex] * 60 * 60)
        let agpEndDate = chartRangeEndDate.addingTimeInterval(chartTrailingAGPExtension)

        // only the AGP page asks for AGP points. The normal page passes nil so the chart is
        // rendered exactly as a normal glucose chart.
        let agpBackgroundPoints = showsAGPBackground && isVisible ? watchState.agpBackgroundPointsMatching(startDate: chartStartDate, endDate: agpEndDate) : nil

        // The carousel reserves different amounts of space for the toolbar and corners.
        // Keep both footer lines visible and let only the plot fill the remaining height.
        VStack(spacing: rowSpacing) {
            MainViewHeaderView()
                .padding(.horizontal, 5)
                .padding(.top, headerTopPadding)
                // keep the header at its natural height and let the chart take any extra space
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture(count: 2) {
                    watchState.updateMainViewDate = Date()
                    watchState.requestWatchStateUpdate()
                }

            WatchDiscreetEndButton()

            if showsTherapyRow {
                MainViewAIDStatusView()
                    .padding(.trailing, 10)
                    .padding(.top, 2)
                    .padding(.bottom, 3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GeometryReader { plot in
                GlucoseChartView(
                    glucoseChartType: showsTherapyRow ? .watchAppWithAIDStatus : .watchApp,
                    bgReadingValues: watchState.bgReadingValues,
                    bgReadingDates: watchState.bgReadingDates,
                    agpBackgroundPoints: agpBackgroundPoints,
                    agpBackgroundOpacityMultiplier: showsAGPBackground ? ConstantsGlucoseChartSwiftUI.agpOpacityMultiplierWatchApp : nil,
                    explicitVisibleEndDate: chartRangeEndDate,
                    isMgDl: watchState.isMgDl,
                    urgentLowLimitInMgDl: watchState.urgentLowLimitInMgDl,
                    lowLimitInMgDl: watchState.lowLimitInMgDl,
                    highLimitInMgDl: watchState.highLimitInMgDl,
                    urgentHighLimitInMgDl: watchState.urgentHighLimitInMgDl,
                    liveActivityType: nil,
                    hoursToShowScalingHours: hoursToShow[hoursToShowIndex],
                    glucoseCircleDiameterScalingHours: 4,
                    overrideChartHeight: plot.size.height,
                    overrideChartWidth: plot.size.width,
                    highContrast: nil
                )
                    // make the full chart rectangle respond to swipes, not only the visible chart marks
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 80, coordinateSpace: .local)
                            .onEnded({ value in
                                if value.startLocation.x > value.location.x {
                                    if hoursToShow[hoursToShowIndex] != hoursToShow.first {
                                        hoursToShowIndex -= 1
                                        // refresh the chart end date so both glucose and AGP use the new range immediately
                                        chartRangeEndDate = Date()
                                    }
                                } else if hoursToShow[hoursToShowIndex] != hoursToShow.last {
                                    hoursToShowIndex += 1
                                    // refresh the chart end date so both glucose and AGP use the new range immediately
                                    chartRangeEndDate = Date()
                                }
                            })
                    )
            }

            MainViewDataSourceView()
                .fixedSize(horizontal: false, vertical: true)

            MainViewInfoView()
                .padding(.horizontal, 20)
                .fixedSize(horizontal: false, vertical: true)
        }
        // A centered timestamp can use the space below the carousel's full-width
        // safe area. Reserve a margin for the glass and keep it clear of the corners.
        .padding(.bottom, 12)
        .ignoresSafeArea(.container, edges: .bottom)
        .onReceive(watchState.timer) { date in
            guard isVisible else { return }
            // Only local presentation changes here. Keep missing measurements
            // visibly behind the chart edge; remap its range at most once a minute.
            if date.timeIntervalSince(chartRangeEndDate) >= 60 { chartRangeEndDate = date }
            watchState.timerControlDate = date
            watchState.refreshDirectLibreReadingFreshness(at: date)
        }
        .onAppear {
            guard isVisible else { return }
            chartRangeEndDate = Date()
        }
        .onChange(of: isVisible) { visible in
            if visible { chartRangeEndDate = Date() }
        }
        .onChange(of: watchState.bgReadingDates.first) { _ in
            if isVisible { chartRangeEndDate = Date() }
        }
    }
}

// MARK: -  Preview
struct ContentView_Previews: PreviewProvider {

    static func bgDateArray() -> [Date] {
        let endDate = Date()
        let startDate = endDate.addingTimeInterval(-3600 * 12)
        var currentDate = startDate

        var dateArray: [Date] = []

        while currentDate < endDate {
            dateArray.append(currentDate)
            currentDate = currentDate.addingTimeInterval(60 * 5)
        }

        return dateArray
    }

    static func bgValueArray() -> [Double] {

        var bgValueArray:[Double] = Array(repeating: 0, count: 144)
        var currentValue: Double = 120
        var increaseValues: Bool = true

        for index in bgValueArray.indices {
            let randomValue = Double(Int.random(in: -10..<30))

            if currentValue < 70 {
                increaseValues = true
                bgValueArray[index] = currentValue + abs(randomValue)
            } else if currentValue > 180 {
                increaseValues = false
                bgValueArray[index] = currentValue - abs(randomValue)
            } else {
                bgValueArray[index] = currentValue + (increaseValues ? randomValue : -randomValue)
            }
            currentValue = bgValueArray[index]
        }
        return bgValueArray
    }

    static var previews: some View {
        let watchState = WatchStateModel()

        watchState.bgReadingValues = bgValueArray()
        watchState.bgReadingDates = bgDateArray()
        watchState.isMgDl = false
        watchState.slopeOrdinal = 3
        watchState.deltaValueInUserUnit = 2
        watchState.urgentLowLimitInMgDl = 60
        watchState.lowLimitInMgDl = 80
        watchState.highLimitInMgDl = 140
        watchState.urgentHighLimitInMgDl = 180
        watchState.updatedDate = Date().addingTimeInterval(-120)
        watchState.activeSensorDescription = "Data Source"
        watchState.sensorAgeInMinutes = Double(Int.random(in: 1..<14400))
        watchState.sensorMaxAgeInMinutes = 14400
        watchState.isMaster = false
        watchState.followerDataSourceType = .libreLinkUp
        watchState.followerBackgroundKeepAliveType = .heartbeat
        watchState.aidStatus = AIDStatus(condition: .active, style: .loop, statusUpdatedAt: Date().addingTimeInterval(-180), lastActivityAt: Date().addingTimeInterval(-125), iob: 2.25, cob: 24, statusTitle: "Looping", staleStatusTitle: "No data")

        return Group {
            MainView()
        }.environmentObject(watchState)
    }
}

struct WatchDiscreetEndButton: View {
    @EnvironmentObject private var watchState: WatchStateModel
    var body: some View {
        if let period = watchState.discreetPeriod, period.active(at: Date()) {
            TimelineView(.explicit([Date(), period.until])) { context in
                if period.active(at: max(context.date, Date())) {
                    Button { watchState.endDiscreetPeriod(period) } label: {
                        Text("Diskret til \(period.until.formatted(date: .omitted, time: .shortened)) · Afslut")
                            .font(.caption2.weight(.semibold))
                            .minimumScaleFactor(0.82)
                            .frame(maxWidth: .infinity, minHeight: 26)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.cyan)
                    .accessibilityHint("Afslutter kun Diskret")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
