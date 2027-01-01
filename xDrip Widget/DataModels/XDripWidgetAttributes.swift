//
//  XDripWidgetAttributes.swift
//  xDripWidgetExtension
//
//  Created by Paul Plant on 30/12/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import Foundation
import ActivityKit
import WidgetKit
import SwiftUI
import AppIntents

/// Display only. The phone owns the current one-use token and the actual calculation.
struct LivePenAction: Codable, Hashable {
    enum Phase: String, Codable { case offer, review, saved, unavailable, checkHistory }
    let phase: Phase
    let token: UUID
    let units: String?
    let validUntil: Date
}

@available(iOS 17.0, *)
struct LivePenIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Vurdér eller registrér taget insulin"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Handling") var token: String
    init() {}
    init(token: UUID) { self.token = token.uuidString }

    // The widget extension has no database access or handler. A cold start cannot
    // restore an old grant from the activity, URL, defaults or a shortcut.
    @MainActor static var handle: ((UUID) async -> Void)?

    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: token) { await Self.handle?(id) }
        return .result()
    }
}

struct XDripWidgetAttributes: ActivityAttributes {
    static let penCalculatorURL = URL(string: "xdripswift://pen-calculator")!
    
    public struct ContentState: Codable, Hashable {

        // Store values with a 16 bit precision to save payload bytes
        private var bgReadingFloats: [Float16]
        // Expose those conveniently as Doubles
        var bgReadingValues: [Double] {
            bgReadingFloats.map(Double.init)
        }

        // To save those precious payload bytes, store only the earliest date as Date
        private var firstDate: Date
        // ...and all other as seconds from that moment.
        // No need for floating points, a second is precise enough for the graph
        // UInt16 maximum value is 65535 so that means 18.2 hours.
        // This would need to be changed if wishing to present a 24 hour chart.
        private var secondsSinceFirstDate: [UInt16]
        // Expose the dates conveniently
        var bgReadingDates: [Date] {
            secondsSinceFirstDate.map { Date(timeInterval: Double($0), since: firstDate) }
        }
        
        // For some reason, ActivityAttributes can't see the main target Assets folder
        // so we'll just duplicate the colors here for now
        // We have to store just the float value instead of the whole Color object to
        // keep the struct conforming to Codable
        private var colorPrimaryWhiteValue: Double = 0.9
        private var colorSecondaryWhiteValue: Double = 0.65
        private var colorTertiaryWhiteValue: Double = 0.45

        var isMgDl: Bool
        var slopeOrdinal: Int
        var deltaValueInUserUnit: Double?
        // The downsampled chart can contain one point even when the phone has
        // a real comparison. Legacy single-reading zeroes were placeholders.
        var hasDelta: Bool?
        var urgentLowLimitInMgDl: Double
        var lowLimitInMgDl: Double
        var highLimitInMgDl: Double
        var urgentHighLimitInMgDl: Double
        var eventStartDate: Date = Date()
        var warnUserToOpenApp: Bool = true
        var liveActivityType: LiveActivityType
        // Keep this optional so an activity started before the preference existed still decodes.
        var carPlayLiveActivityType: CarPlayLiveActivityType?
        var dataSourceDescription: String
        var followerPatientName: String?
        var sensorNoiseStateRawValue: Int?
        // optional so existing activities without warm-up information still decode
        var sensorWarmupEndDate: Date?
        var sensorWarmupConfirmationUntil: Date?

        var isWaitingForSensorReading: Bool {
            guard let endDate = sensorWarmupEndDate, let validUntil = sensorWarmupConfirmationUntil else { return false }
            let now = Date()
            return endDate <= now && now < validUntil
        }

        var showsSensorWarmupStatus: Bool {
            isSensorWarmingUp || isWaitingForSensorReading
        }

        var isSensorWarmingUp: Bool {
            sensorWarmupEndDate.map { $0 > Date() } ?? false
        }
        
        // Navigation only. Older activities have no source eligibility flag.
        var showPenCalculator: Bool?
        var penAction: LivePenAction?
        // Optional for activities begun on earlier versions. No treatment ID or amount.
        var lowCheckAt: Date?
        var needsLowHelp: Bool?
        var aidStatus: AIDStatus?
        var therapyMetrics: TherapyMetricsSnapshot? = nil
        // Optional so activities created before this preference still decode with metrics enabled.
        var showIOBCOB: Bool? = nil
        var resolvedTherapyMetrics: TherapyMetricsSnapshot { therapyMetrics ?? .external(aidStatus) }
        var showsTherapyMetrics: Bool { showIOBCOB != false && resolvedTherapyMetrics.hasVisibleMetrics }

        var bgUnitString: String {
            isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        }
        /// the latest bg reading
        var bgValueInMgDl: Double? {
            bgReadingFloats.first.map(Double.init)
        }
        /// the latest bg reading date
        var bgReadingDate: Date? {
            secondsSinceFirstDate.first.map { Date(timeInterval: Double($0), since: firstDate) }
        }

        /// ActivityKit has one stale date per publication. Anchor it to the reading, not
        /// the app refresh, and let an earlier pen action expire on its own schedule.
        func nextStaleDate(at now: Date) -> Date? {
            let penDeadline = penAction?.validUntil
            guard let reading = bgReadingDate else { return penDeadline }
            let stale = reading.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes)
            let expired = reading.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateVeryStaleInMinutes)
            let deadline = now < stale ? stale : expired
            guard now < deadline else { return penDeadline }
            return min(deadline, penDeadline ?? deadline)
        }

        /// The system may render the stale presentation in advance. A short-lived
        /// pen action expiring before the glucose deadline does not age the reading.
        private func freshGlucose(at now: Date, isStale: Bool) -> Bool {
            guard let reading = bgReadingDate, reading <= now else { return false }
            let deadline = reading.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes)
            return now < deadline && (!isStale || (penAction?.validUntil ?? .distantFuture) < deadline)
        }

        init(bgReadingValues: [Double], bgReadingDates: [Date], isMgDl: Bool, slopeOrdinal: Int, deltaValueInUserUnit: Double?, urgentLowLimitInMgDl: Double, lowLimitInMgDl: Double, highLimitInMgDl: Double, urgentHighLimitInMgDl: Double, liveActivityType: LiveActivityType, carPlayLiveActivityType: CarPlayLiveActivityType? = nil, dataSourceDescription: String? = "", followerPatientName: String? = nil, sensorNoiseStateRawValue: Int? = nil, aidStatus: AIDStatus?, therapyMetrics: TherapyMetricsSnapshot? = nil) {
            // Keep the newest timestamp exact, including fractional seconds.
            // A wrapped offset could make a far-future value appear fresh.
            let newest = bgReadingDates.first ?? .now
            let readings = Array(zip(bgReadingValues, bgReadingDates).prefix {
                (0...Double(UInt16.max)).contains(newest.timeIntervalSince($0.1))
            })
            self.bgReadingFloats = readings.map { Float16($0.0) }

            let span = readings.reduce(0.0) { max($0, newest.timeIntervalSince($1.1)) }
            let firstDate = readings.isEmpty ? Date() : newest.addingTimeInterval(-span.rounded(.up))
            self.firstDate = firstDate
            self.secondsSinceFirstDate = readings.map { UInt16($0.1.timeIntervalSince(firstDate).rounded()) }
            
            self.isMgDl = isMgDl
            self.slopeOrdinal = slopeOrdinal
            self.deltaValueInUserUnit = deltaValueInUserUnit
            self.urgentLowLimitInMgDl = urgentLowLimitInMgDl
            self.lowLimitInMgDl = lowLimitInMgDl
            self.highLimitInMgDl = highLimitInMgDl
            self.urgentHighLimitInMgDl = urgentHighLimitInMgDl            
            self.liveActivityType = liveActivityType
            self.carPlayLiveActivityType = carPlayLiveActivityType
            self.dataSourceDescription = dataSourceDescription ?? ""
            self.followerPatientName = followerPatientName
            self.sensorNoiseStateRawValue = sensorNoiseStateRawValue
            
            self.aidStatus = aidStatus
            self.therapyMetrics = therapyMetrics
        }

        /// Reduces chart history until the encoded state fits safely below ActivityKit's payload limit.
        func limitedForActivityPayload(maximumEncodedBytes: Int) -> ContentState {
            var limitedState = self
            let maximumDescriptionCharacters = 80

            limitedState.dataSourceDescription = String(limitedState.dataSourceDescription.prefix(maximumDescriptionCharacters))
            if let followerPatientName = limitedState.followerPatientName {
                limitedState.followerPatientName = String(followerPatientName.prefix(maximumDescriptionCharacters))
            }

            guard bgReadingFloats.count > 2 else { return limitedState }
            let encoder = JSONEncoder()
            func fits(_ state: ContentState) -> Bool {
                ((try? encoder.encode(state).count) ?? Int.max) <= maximumEncodedBytes
            }

            guard !fits(limitedState) else { return limitedState }

            // Each extra point adds bytes to both arrays. Keep the longest fitting prefix
            // (at least two points), preserving the original base date for all offsets.
            func newest(_ count: Int) -> ContentState {
                var result = limitedState
                result.bgReadingFloats = Array(bgReadingFloats.prefix(count))
                result.secondsSinceFirstDate = Array(secondsSinceFirstDate.prefix(count))
                return result
            }

            var keep = 2
            var tooLarge = bgReadingFloats.count
            while tooLarge - keep > 1 {
                let count = (keep + tooLarge) / 2
                if fits(newest(count)) {
                    keep = count
                } else {
                    tooLarge = count
                }
            }
            return newest(keep)
        }
        
        /// returns blood glucose value as a string in the user-defined measurement unit. Will check and display also high, low and error texts as required.
        /// - Returns: a String with the formatted value/unit or error text
        func bgValueStringInUserChosenUnit(at now: Date = .now) -> String {
            if let bgReadingDate, bgReadingDate <= now, bgReadingDate > now.addingTimeInterval(-ConstantsWidgetExtension.bgReadingDateVeryStaleInMinutes), let bgValueInMgDl = bgValueInMgDl {
                var returnValue: String
                
                if bgValueInMgDl >= 400 {
                    returnValue = Texts_Common.HIGH
                } else if bgValueInMgDl >= 40 {
                    returnValue = bgValueInMgDl.mgDlToMmolAndToString(mgDl: isMgDl)
                } else if bgValueInMgDl > 12 {
                    returnValue = Texts_Common.LOW
                } else {
                    switch bgValueInMgDl {
                    case 0:
                        returnValue = "??0"
                    case 1:
                        returnValue = "?SN"
                    case 2:
                        returnValue = "??2"
                    case 3:
                        returnValue = "?NA"
                    case 5:
                        returnValue = "?NC"
                    case 6:
                        returnValue = "?CD"
                    case 9:
                        returnValue = "?AD"
                    case 12:
                        returnValue = "?RF"
                    default:
                        returnValue = "???"
                    }
                }
                return returnValue
            } else {
                return isMgDl ? "---" : "-.-"
            }
        }
        
        /// Blood glucose color dependant on the user defined limit values and based upon the time since the last reading
        /// - Returns: a Color object either red, yellow or green
        func bgTextColor(isStale: Bool = false, at now: Date = .now) -> Color {
            guard let bgValueInMgDl, freshGlucose(at: now, isStale: isStale) else {
                return Color(white: colorTertiaryWhiteValue)
            }
            if bgValueInMgDl >= urgentHighLimitInMgDl || bgValueInMgDl <= urgentLowLimitInMgDl {
                return .red
            } else if bgValueInMgDl >= highLimitInMgDl || bgValueInMgDl <= lowLimitInMgDl {
                return .yellow
            }
            return .green
        }
        
        /// Delta text color dependant on the time since the last reading
        /// - Returns: a Color either white(ish) or gray
        func deltaChangeTextColor(isStale: Bool = false, at now: Date = .now) -> Color {
            if freshGlucose(at: now, isStale: isStale) {
                return Color(white: colorPrimaryWhiteValue)
            } else {
                return Color(white: colorTertiaryWhiteValue)
            }
        }
        
        /// convert the optional delta change int (in mg/dL) to a formatted change value in the user chosen unit making sure all zero values are shown as a positive change to follow Nightscout convention
        /// - Returns: a string holding the formatted delta change value (i.e. +0.4 or -6)
        func deltaChangeStringInUserChosenUnit(isStale: Bool = false, at now: Date = .now) -> String {
            if let deltaValueInUserUnit, deltaValueInUserUnit.isFinite,
               hasDelta ?? (deltaValueInUserUnit != 0 || secondsSinceFirstDate.count > 1),
               freshGlucose(at: now, isStale: isStale) {
                let deltaSign: String = deltaValueInUserUnit > 0 ? "+" : ""
                let deltaValueAsString = isMgDl ? deltaValueInUserUnit.mgDlToMmolAndToString(mgDl: isMgDl) : deltaValueInUserUnit.mmolToString()
                
                // quickly check "value" and prevent "-0mg/dl" or "-0.0mmol/l" being displayed
                // show unitized zero deltas as +0 or +0.0 as per Nightscout format
                return deltaValueInUserUnit == 0.0 ? (isMgDl ? "+0" : "+0.0") : (deltaSign + deltaValueAsString)
            } else {
                return isMgDl ? "-" : "-.-"
            }
        }
        
        ///  returns a string holding the trend arrow
        /// - Returns: trend arrow string (i.e.  "↑")
        func trendArrow(isStale: Bool = false, at now: Date = .now) -> String {
            if freshGlucose(at: now, isStale: isStale) {
                switch slopeOrdinal {
                case 7:
                    return "\u{2193}\u{2193}" // ↓↓
                case 6:
                    return "\u{2193}" // ↓
                case 5:
                    return "\u{2198}" // ↘
                case 4:
                    return "\u{2192}" // →
                case 3:
                    return "\u{2197}" // ↗
                case 2:
                    return "\u{2191}" // ↑
                case 1:
                    return "\u{2191}\u{2191}" // ↑↑
                default:
                    return ""
                }
            } else {
                return ""
            }
        }

        func sensorNoiseIndicatorColor() -> Color? {
            switch sensorNoiseStateRawValue {
            case 0:
                return Color(.systemGray)
            case 1:
                return .green
            case 2:
                return .yellow
            case 3:
                return .orange
            case 4, 5:
                return .red
            default:
                return nil
            }
        }
                
        func deviceStatusColor() -> Color? {
            aidStatus?.presentation().color
        }
        
        /// Use the common AID renderer so this surface inherits the same symbol weight as the app.
        /// Keep a missing symbol absent so checking states do not imply an active loop.
        func deviceStatusIconImage() -> AIDStatusSymbolImage? {
            guard let symbol = aidStatus?.presentation().symbol else { return nil }
            return AIDStatusSymbolImage(symbol: symbol)
        }
    }
}
