//
//  SystemSmallView.swift
//  xDrip Widget Extension
//
//  Created by Paul Plant on 4/3/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

extension XDripWidget.EntryView {
    var systemSmallView: some View {
        VStack(spacing: 0) {
            if isNotBeingUsedInStandByMode {
                // this is the standard widget view
                HStack(alignment: .center) {
                    Text("\(entry.widgetState.bgValueStringInUserChosenUnit(at: entry.date))\(entry.widgetState.trendArrow(at: entry.date))")
                        .font(.title).fontWeight(.bold)
                        .foregroundStyle(entry.widgetState.bgTextColor(at: entry.date))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    
                    Spacer()
                    
                    if let deviceStatusIconImage = entry.widgetState.deviceStatusIconImage(), let deviceStatusColor = entry.widgetState.deviceStatusColor() {
                        deviceStatusIconImage
                            .font(.body).bold()
                            .foregroundStyle(deviceStatusColor)
                    } else {
                        Text(entry.widgetState.deltaChangeStringInUserChosenUnit(at: entry.date))
                            .font(.title2).fontWeight(.semibold)
                            .foregroundStyle(entry.widgetState.deltaChangeTextColor(at: entry.date))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                }
                .padding(.top, -6)
                .padding(.bottom, 6)
                
                GlucoseChartView(glucoseChartType: .widgetSystemSmall, bgReadingValues: entry.widgetState.bgReadingValues, bgReadingDates: entry.widgetState.bgReadingDates, explicitVisibleEndDate: entry.date, isMgDl: entry.widgetState.isMgDl, urgentLowLimitInMgDl: entry.widgetState.urgentLowLimitInMgDl, lowLimitInMgDl: entry.widgetState.lowLimitInMgDl, highLimitInMgDl: entry.widgetState.highLimitInMgDl, urgentHighLimitInMgDl: entry.widgetState.urgentHighLimitInMgDl, liveActivityType: nil, hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil, overrideChartHeight: nil, overrideChartWidth: nil, highContrast: nil)
                
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(entry.widgetState.dataSourceDescription)
                        .font(.caption).bold()
                        .foregroundStyle(.colorSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .accessibilityLabel(entry.widgetState.dataSourceDescription)

                    Spacer(minLength: 0)
                    
                    Text("\(entry.widgetState.bgReadingDate?.formatted(date: .omitted, time: .shortened) ?? "--:--")")
                        .font(.caption.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.colorSecondary)
                        .layoutPriority(1)
                }
                .padding(.top, 6)
                
            } else {
                let state = entry.widgetState.standBy(at: entry.date)
                if !entry.widgetState.forceStandByBigNumbers {
                    // this is the standard standby view
                    HStack(alignment: .center) {
                        Text("\(entry.widgetState.bgValueStringInUserChosenUnit(at: entry.date))\(entry.widgetState.trendArrow(at: entry.date))")
                            .font(.largeTitle).fontWeight(.bold)
                            .foregroundStyle(state.highlight ? .white : entry.widgetState.bgTextColor(at: entry.date))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        
                        Spacer()
                        
                        if let deviceStatusIconImage = entry.widgetState.deviceStatusIconImage(), let deviceStatusColor = entry.widgetState.deviceStatusColor() {
                            deviceStatusIconImage
                                .font(.title3).bold()
                                .foregroundStyle(state.night ? .white : deviceStatusColor)
                        } else {
                            Text(entry.widgetState.deltaChangeStringInUserChosenUnit(at: entry.date))
                                .font(.title2).fontWeight(.bold)
                                .foregroundStyle(state.highlight ? .white : entry.widgetState.deltaChangeTextColor(at: entry.date))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                    }
                    .padding(.top, 0)
                    .padding(.bottom, 2)
                    
                    GlucoseChartView(glucoseChartType: .widgetSystemSmallStandBy, bgReadingValues: entry.widgetState.bgReadingValues, bgReadingDates: entry.widgetState.bgReadingDates, explicitVisibleEndDate: entry.date, isMgDl: entry.widgetState.isMgDl, urgentLowLimitInMgDl: entry.widgetState.urgentLowLimitInMgDl, lowLimitInMgDl: entry.widgetState.lowLimitInMgDl, highLimitInMgDl: entry.widgetState.highLimitInMgDl, urgentHighLimitInMgDl: entry.widgetState.urgentHighLimitInMgDl, liveActivityType: nil, hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil, overrideChartHeight: nil, overrideChartWidth: nil, highContrast: state.night)
                    
                } else {
                    // this is the "big number" standby view
                    VStack(alignment: .center, spacing: -10) {
                        Text(entry.widgetState.bgValueStringInUserChosenUnit(at: entry.date))
                            .font(.system(size: 200)).fontWeight(.bold)
                            .foregroundStyle(state.highlight ? .white : entry.widgetState.bgTextColor(at: entry.date))
                            .lineLimit(1)
                            .minimumScaleFactor(0.2)
                        
                        HStack(alignment: .center) {
                            Text(entry.widgetState.trendArrow(at: entry.date))
                                .font(.largeTitle).fontWeight(.bold)
                                .foregroundStyle(state.highlight ? .white : entry.widgetState.bgTextColor(at: entry.date))
                            
                            Spacer()
                            
                            Text(entry.widgetState.deltaChangeStringInUserChosenUnit(at: entry.date))
                                .font(.largeTitle).fontWeight(.bold)
                                .foregroundStyle(state.highlight ? .white : entry.widgetState.deltaChangeTextColor(at: entry.date))
                            
                            if let deviceStatusIconImage = entry.widgetState.deviceStatusIconImage(), let deviceStatusColor = entry.widgetState.deviceStatusColor() {
                                Spacer()
                                
                                deviceStatusIconImage
                                    .font(.title2).bold()
                                    .foregroundStyle(state.night ? .white : deviceStatusColor)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.2)
                    }
                }
                if let reading = state.readingDate {
                    HStack(spacing: 4) {
                        Image(systemName: state.fresh ? "clock" : "clock.badge.exclamationmark")
                            .accessibilityHidden(true)
                        if !state.fresh { Text("Forældet").bold() }
                        Text(reading, style: .relative)
                            .accessibilityLabel("Målingens alder")
                            .accessibilityValue(Text(reading, style: .relative))
                    }
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(state.night ? Color.white : .colorSecondary)
                    .layoutPriority(1)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .widgetBackground(backgroundView: Color.black)
    }
}
