//
//  LiveActivityIntent.swift
//  xdrip
//
//  Created by Marian Dugaesescu on 13/10/2024 / Edited by Paul Plant on 06/02/2025.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import AppIntents
import Foundation

// https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities#Start-and-stop-Live-Activities-from-App-Intents
// https://developer.apple.com/documentation/appintents/liveactivityintent

/// App Intent used to restart the live activities via Apple Shortcuts automation
/// The user needs to add this as an Automation (for somebody who never opens the app, one automation set every 6 hours is needed,
/// although just one set at 03hrs could be enough for most people to ensure the live activity isn't cancelled during the night)
struct RestartLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Restart Live Activity"
    static var description = IntentDescription("Restarts the glucose monitoring live activity.", categoryName: "Live Activity")

    @MainActor
    func perform() async throws -> some IntentResult {
        // restart the live activity via the LiveActivityManager singleton
        LiveActivityManager.shared.restartFromIntent()
        return .result()
    }
}

/// One accepted notification, one reading, at most one registration. Only this
/// in-memory state can turn a button into a log request. The UUID is rotated
/// between actions and consumed before each suspension.
struct LiveHighSession {
    struct Proposal: Equatable {
        let units: Double
        let signature: String
    }

    let measuredAt: Date
    let glucoseMgdl: Double
    let sensorID: String
    let highLimitMgdl: Double
    let advisoryID: String?
    let inputRevision: Int
    let started: Date
    private(set) var action: LivePenAction
    private(set) var proposal: Proposal?
    private var consumed = false
    private var finished = false

    init?(measuredAt: Date, glucoseMgdl: Double, sensorID: String?, highLimitMgdl: Double,
          advisoryID: String?, inputRevision: Int, now: Date) {
        guard let sensorID, !sensorID.isEmpty, glucoseMgdl.isFinite, highLimitMgdl.isFinite,
              highLimitMgdl > LowSoonAlertPolicy.predictedLimitMgdl,
              glucoseMgdl >= LowSoonAlertPolicy.currentMinimumMgdl,
              glucoseMgdl <= GlucoseForecastEngine.configuration.maximumGlucoseMgdl,
              advisoryID?.isEmpty != true, (advisoryID == nil ? glucoseMgdl >= highLimitMgdl : glucoseMgdl < highLimitMgdl),
              (0..<330).contains(now.timeIntervalSince(measuredAt)) else { return nil }
        self.measuredAt = measuredAt
        self.glucoseMgdl = glucoseMgdl
        self.sensorID = sensorID
        self.highLimitMgdl = highLimitMgdl
        self.advisoryID = advisoryID
        self.inputRevision = inputRevision
        started = now
        action = LivePenAction(phase: .offer, token: UUID(), units: nil,
            validUntil: min(now.addingTimeInterval(90), measuredAt.addingTimeInterval(330)))
    }

    func matches(_ state: XDripWidgetAttributes.ContentState, revision: Int, now: Date) -> Bool {
        guard let date = state.bgReadingDate, !state.showsSensorWarmupStatus, !state.warnUserToOpenApp,
              state.liveActivityType != .disabled, state.followerPatientName == nil,
              now >= started, now < action.validUntil, revision == inputRevision else { return false }
        // ActivityKit carries only whole seconds and Float16. The calculator
        // must independently match the full-precision values below.
        return abs(date.timeIntervalSince(measuredAt)) < 1 &&
            state.bgValueInMgDl == Double(Float16(glucoseMgdl))
    }

    mutating func consume(_ token: UUID) -> Bool {
        guard !consumed, token == action.token else { return false }
        consumed = true
        return true
    }

    enum Result: Equatable { case reject, display, log }

    mutating func assess(_ checked: Proposal, measuredAt: Date, glucoseMgdl: Double, sensorID: String,
                         calculatedAt: Date, now: Date) -> Result {
        guard consumed, !finished else { return .reject }
        finished = true
        guard now >= started, now < action.validUntil,
              (0..<30).contains(now.timeIntervalSince(calculatedAt)),
              self.measuredAt == measuredAt, self.glucoseMgdl == glucoseMgdl, self.sensorID == sensorID,
              checked.units.isFinite, checked.units > 0, !checked.signature.isEmpty else { return .reject }
        if let proposal {
            return action.phase == .review && proposal == checked ? .log : .reject
        }
        // An unusual custom pen step may not fit the normal three-decimal display.
        // Never offer registration of a quantity different from the one shown.
        let display = PenDoseDisplayFormatter.insulin(checked.units)
        guard let visible = Double(display.replacingOccurrences(of: ",", with: ".")),
              abs(visible - checked.units) <= checked.units.ulp * 2 else { return .reject }
        proposal = checked
        action = LivePenAction(phase: .review, token: UUID(), units: display,
            validUntil: min(action.validUntil, calculatedAt.addingTimeInterval(30)))
        consumed = false
        finished = false
        return .display
    }
}
