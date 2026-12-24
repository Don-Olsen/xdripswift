//
//  MainViewDataSourceView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 21/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

struct MainViewDataSourceView: View {
    @EnvironmentObject var watchState: WatchStateModel
    
    // A noise indicator and a two-digit day count share this row with the name.
    private let compact = ConstantsAppleWatch.screenWidth() < 200

    var body: some View {
        VStack(spacing: 2) {
            let textSize: CGFloat = compact ? 12 : 14
            
            let hasSource = !watchState.activeSensorDescription.isEmpty || watchState.sensorAgeInMinutes > 0 || !watchState.isMaster
            let sensor = watchState.activeSensorProgress()
            sensorLifetimeProgressView(progress: hasSource ? sensor.progress : 0)

            if hasSource {
                HStack(alignment: .center, spacing: compact ? 6 : 10) {
                    if !watchState.isMaster {
                        HStack(alignment: .center, spacing: compact ? 2 : 4) {
                            Circle()
                                .fill(watchState.followerConnectionIndicatorColor())
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle()
                                        .stroke(watchState.followerConnectionIndicatorColor().opacity(0.35), lineWidth: 3)
                                }
                            
                            watchState.followerBackgroundKeepAliveType.keepAliveImage
                                .font(.system(size: textSize))
                                .foregroundStyle(watchState.getFollowerBackgroundKeepAliveColor())
                            
                            Text(watchState.followerDataSourceType.shortDescription)
                                .accessibilityLabel(watchState.followerDataSourceType.description)
                                .font(.system(size: textSize, weight: .medium))
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                    } else {
                        HStack(alignment: .center, spacing: compact ? 2 : 4) {
                            if let sensorNoiseIndicatorColor = watchState.sensorNoiseIndicatorColor() {
                                Circle()
                                    .fill(sensorNoiseIndicatorColor)
                                    .frame(width: 8, height: 8)
                                    .overlay {
                                        Circle()
                                            .stroke(sensorNoiseIndicatorColor.opacity(0.35), lineWidth: 3)
                                    }
                                    .accessibilityLabel(watchState.sensorNoiseIndicatorAccessibilityLabel())
                            }

                            Text(watchState.activeSensorDescription)
                                .accessibilityLabel(watchState.activeSensorDescription)
                                .font(.system(size: textSize, weight: .medium))
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                    }

                    if watchState.sensorAgeInMinutes > 0 {
                        Text(watchState.activeSensorLifetimeText())
                            .font(.system(size: textSize))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                            .foregroundStyle(sensor.textColor)
                    }
                }
                .padding(.horizontal, compact ? 6 : 8)
            } else {
                Text("⚠️  " + Texts_HomeView.noDataSourceConnectedWatch)
                    .font(.system(size: textSize, weight: .bold))
                    .minimumScaleFactor(0.85)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
            }
        }
    }

    private func sensorLifetimeProgressView(progress: Float) -> some View {
        // use the latest Watch state directly so status and countdown changes
        // update the progress bar without animation
        ProgressView(value: progress)
            .progressViewStyle(.linear)
            .tint(ConstantsHomeView.sensorProgressViewNormalColorSwiftUI)
            .frame(maxWidth: .infinity)
            .frame(height: 5)
            .scaleEffect(x: 1, y: 0.3, anchor: .center)
            .padding(.vertical, 2)
    }
}

struct MainViewDataSourceView_Previews: PreviewProvider {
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
        var bgValueArray: [Double] = Array(repeating: 0, count: 144)
        var currentValue: Double = 120
        var increaseValues = true
        
        for index in bgValueArray.indices {
            let randomValue = Double(Int.random(in: -10 ..< 30))
            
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
        watchState.isMgDl = true
        watchState.slopeOrdinal = 5
        watchState.deltaValueInUserUnit = -2
        watchState.urgentLowLimitInMgDl = 60
        watchState.lowLimitInMgDl = 80
        watchState.highLimitInMgDl = 140
        watchState.urgentHighLimitInMgDl = 180
        watchState.updatedDate = Date().addingTimeInterval(-400)
        watchState.activeSensorDescription = "Data Source"
        watchState.sensorAgeInMinutes = 0
        watchState.sensorMaxAgeInMinutes = 14400
        watchState.isMaster = false
        watchState.followerDataSourceType = .libreLinkUp
        watchState.secondsUntilFollowerDisconnectWarning = 60 * 7
        watchState.timeStampOfLastFollowerConnection = Date().addingTimeInterval(-60 * 6)
        
        return Group {
            MainViewDataSourceView()
        }.environmentObject(watchState)
    }
}
