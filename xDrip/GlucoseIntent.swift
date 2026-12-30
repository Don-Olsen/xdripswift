//
//  GlucoseIntent.swift
//  xdrip
//
//  Created by Guy Shaviv on 28/12/2023.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import AppIntents
import Foundation
import SwiftUI

struct GlucoseIntent: AppIntent {
    static var title: LocalizedStringResource = "What's my glucose level"
    static var description = IntentDescription("Ask to read out your blood glucose level.", categoryName: "Information")
    
    static var authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    static func checkedAge(of timestamp: Date, now: Date) throws -> TimeInterval {
        let age = now.timeIntervalSince(timestamp)
        guard (0...1800).contains(age) else {
            throw IntentError.message("Der er ingen aktuelle blodsukkermålinger.")
        }
        return age
    }

    @MainActor
    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog & ShowsSnippetView {
        let coreDataManager = try await CoreDataManager.create(for: ConstantsCoreData.modelName)
        let bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        
        let bgReadings = bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: Date(timeIntervalSinceNow: -14400), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false).sorted { $0.timeStamp < $1.timeStamp }
        
        guard let latestBgReading = bgReadings.last else {
            throw IntentError.message("Der er ingen aktuelle blodsukkermålinger.")
        }
        
        // Throw before creating either the numeric Shortcuts result or the Siri snippet.
        let age = try Self.checkedAge(of: latestBgReading.timeStamp, now: Date())
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        
        let value = latestBgReading.finalValue.mgDlToMmol(mgDl: isMgDl)
        let valueString = value.bgValueToString(mgDl: isMgDl)
        
        let trendDescription: LocalizedStringResource = switch latestBgReading.slopeTrend() {
        case .droppingFast: "dropping fast"
        case .dropping: "dropping"
        case .slowlyDropping: "slowly dropping"
        case .stable: "stable"
        case .slowlyRising: "slowly rising"
        case .rising: "rising"
        case .risingFast: "rising fast"
        }
        
        var bgReadingValues: [Double] = []
        var bgReadingDates: [Date] = []
        
        for bgReading in bgReadings {
            bgReadingValues.append(bgReading.finalValue)
            bgReadingDates.append(bgReading.timeStamp)
        }
        
        var dialogString: IntentDialog = "Your blood glucose is currently \(valueString) and \(trendDescription)"
        if age > 420 {
            let minutesAgoString = Int(age / 60)
            dialogString = "\(minutesAgoString) minutes ago your blood glucose was \(valueString) "
        }
        
        return .result(
            value: value,
            dialog: dialogString,
            view: GlucoseChartView(
                glucoseChartType: .siriGlucoseIntent,
                bgReadingValues: bgReadingValues,
                bgReadingDates: bgReadingDates,
                isMgDl: isMgDl,
                urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                lowLimitInMgDl: UserDefaults.standard.lowMarkValue,
                highLimitInMgDl: UserDefaults.standard.highMarkValue,
                urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue,
                liveActivityType: nil,
                hoursToShowScalingHours: nil,
                glucoseCircleDiameterScalingHours: nil,
                overrideChartHeight: nil,
                overrideChartWidth: nil,
                highContrast: nil
            )
        )
    }
}

/// History is timestamped text, never an input masquerading as a current number.
struct LastKnownGlucoseIntent: AppIntent {
    static var title: LocalizedStringResource = "Sidste kendte blodsukker med tidspunkt"
    static var authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    static func report(value: Double, measuredAt: Date, isMgDl: Bool) -> String {
        let number = value.mgDlToMmolAndToString(mgDl: isMgDl)
        let date = measuredAt.formatted(date: .abbreviated, time: .shortened)
        return "Sidste måling \(date) · \(number) \(isMgDl ? "mg/dL" : "mmol/L")"
    }

    @MainActor
    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let core = try await CoreDataManager.create(for: ConstantsCoreData.modelName)
        guard let reading = BgReadingsAccessor(coreDataManager: core).getLatestBgReadings(
            limit: 1, fromDate: nil, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false
        ).first, reading.timeStamp <= Date() else {
            throw IntentError.message("Ingen blodsukkermålinger.")
        }
        let text = Self.report(value: reading.finalValue, measuredAt: reading.timeStamp,
                               isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        return .result(value: text, dialog: "\(text)")
    }
}

extension CoreDataManager {
    static func create(for modelName: String) async throws -> CoreDataManager {
        do {
            return try await withCheckedThrowingContinuation { continuation in
                CoreDataManager.open(modelName: modelName) { continuation.resume(with: $0) }
            }
        } catch {
            throw IntentError.message("Glucose data is unavailable. Unlock your iPhone and try again.")
        }
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case message(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .message(let message):
            LocalizedStringResource(stringLiteral: message)
        }
    }
}

private enum Trend {
    case droppingFast
    case dropping
    case slowlyDropping
    case stable
    case slowlyRising
    case rising
    case risingFast
}

private extension BgReading {
    func slopeTrend() -> Trend {
        switch calculatedValueSlope * 60000 {
        case ..<(-2):
            .droppingFast
        case -2 ..< -1:
            .dropping
        case -1 ..< -0.5:
            .slowlyDropping
        case -0.5 ..< 0.5:
            .stable
        case 0.5 ..< 1:
            .slowlyRising
        case 1 ..< 2:
            .rising
        default:
            .risingFast
        }
    }
}
