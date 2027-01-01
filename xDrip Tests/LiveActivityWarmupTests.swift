import XCTest
import AppIntents
import SwiftUI
@testable import xdrip

final class LiveActivityWarmupTests: XCTestCase {
    func testOlderActivityPayloadDecodesWithoutWarmup() throws {
        let state = makeState()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json.removeValue(forKey: "sensorWarmupEndDate")
        json.removeValue(forKey: "sensorWarmupConfirmationUntil")
        let decoded = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.sensorWarmupEndDate)
        XCTAssertNil(decoded.sensorWarmupConfirmationUntil)
        XCTAssertFalse(decoded.showsSensorWarmupStatus)
        XCTAssertFalse(decoded.isSensorWarmingUp)
    }

    func testWarmupSurvivesEncodingWithoutAnyGlucose() throws {
        var state = makeState()
        state.sensorWarmupEndDate = Date().addingTimeInterval(1800)
        let decoded = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertTrue(decoded.bgReadingValues.isEmpty)
        XCTAssertTrue(decoded.bgReadingDates.isEmpty)
        XCTAssertEqual(decoded.sensorWarmupEndDate, state.sensorWarmupEndDate)
        XCTAssertTrue(decoded.isSensorWarmingUp)
    }

    func testExpiredWarmupReturnsToNormalPresentation() {
        var state = makeState()
        state.sensorWarmupEndDate = Date().addingTimeInterval(-1)
        XCTAssertFalse(state.isSensorWarmingUp)
        state.sensorWarmupEndDate = nil
        XCTAssertFalse(state.isSensorWarmingUp)
    }

    func testFreshWarmupReportBridgesElapsedEstimateWithoutGlucose() throws {
        var state = makeState()
        state.sensorWarmupEndDate = Date().addingTimeInterval(-60)
        state.sensorWarmupConfirmationUntil = Date().addingTimeInterval(240)
        let decoded = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(decoded.isSensorWarmingUp)
        XCTAssertTrue(decoded.isWaitingForSensorReading)
        XCTAssertTrue(decoded.showsSensorWarmupStatus)
        XCTAssertTrue(decoded.bgReadingValues.isEmpty)
    }

    func testWaitingDoesNotStartBeforeEstimateOrOutliveFreshReport() {
        var state = makeState()
        state.sensorWarmupEndDate = Date().addingTimeInterval(60)
        state.sensorWarmupConfirmationUntil = Date().addingTimeInterval(300)
        XCTAssertFalse(state.isWaitingForSensorReading)
        XCTAssertTrue(state.isSensorWarmingUp)
        state.sensorWarmupEndDate = Date().addingTimeInterval(-60)
        state.sensorWarmupConfirmationUntil = Date().addingTimeInterval(-1)
        XCTAssertFalse(state.showsSensorWarmupStatus)
    }

    func testClearingConfirmationRemovesWaitingWithoutGlucose() {
        var state = makeState()
        state.sensorWarmupEndDate = Date().addingTimeInterval(-60)
        state.sensorWarmupConfirmationUntil = Date().addingTimeInterval(240)
        XCTAssertTrue(state.isWaitingForSensorReading)
        state.sensorWarmupConfirmationUntil = nil
        XCTAssertFalse(state.showsSensorWarmupStatus)
    }

    func testPayloadTrimmingPreservesWarmupAndLatestReading() throws {
        let now = Date()
        var state = makeState(values: Array(repeating: 120, count: 144), dates: (0..<144).map { now.addingTimeInterval(Double($0) * -300) })
        state.sensorWarmupEndDate = now.addingTimeInterval(-60)
        state.sensorWarmupConfirmationUntil = now.addingTimeInterval(240)
        let limited = state.limitedForActivityPayload(maximumEncodedBytes: 1000)
        XCTAssertLessThan(limited.bgReadingValues.count, state.bgReadingValues.count)
        XCTAssertEqual(limited.bgReadingDate, now)
        XCTAssertEqual(limited.sensorWarmupEndDate, state.sensorWarmupEndDate)
        XCTAssertEqual(limited.sensorWarmupConfirmationUntil, state.sensorWarmupConfirmationUntil)
        XCTAssertTrue(limited.isWaitingForSensorReading)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(limited).count, 1000)
    }

    func testLatestReadingMatchesStoredChartIncludingEmptyAndShortHistories() {
        let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
        for count in [0, 1, 2, 3, 144] {
            let state = makeState(values: (0..<count).map { 118.73 + Double($0) },
                                  dates: (0..<count).map { now.addingTimeInterval(-299.25 * Double($0)) })
            for limit in [1, 1000, 3500] {
                let result = state.limitedForActivityPayload(maximumEncodedBytes: limit)
                XCTAssertEqual(result.bgValueInMgDl, state.bgReadingValues.first)
                XCTAssertEqual(result.bgReadingDate, state.bgReadingDates.first)
                XCTAssertEqual(result.bgReadingValues.count, result.bgReadingDates.count)
                if limit == 1 { XCTAssertEqual(result.bgReadingValues.count, min(2, count)) }
            }
        }
    }

    func testPayloadMatchesLinearTrimmingAtExactAndIntermediateByteLimits() throws {
        let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
        var state = makeState(values: (0..<400).map { 100.25 + Double($0 % 51) },
                              dates: (0..<400).map { now.addingTimeInterval(-120 * Double($0)) })
        state.eventStartDate = now
        state.sensorWarmupEndDate = now.addingTimeInterval(1800)
        state.dataSourceDescription = String(repeating: "ø", count: 100)
        state.followerPatientName = String(repeating: "a", count: 110)

        // Recreate the old one-point-at-a-time trim on the stored arrays. Rebuilding via
        // the initializer would shift the timestamp base and change the encoded size.
        var expected = state
        expected.dataSourceDescription = String(state.dataSourceDescription.prefix(80))
        expected.followerPatientName = state.followerPatientName.map { String($0.prefix(80)) }
        let encoder = JSONEncoder()
        let original = try encoder.encode(expected)
        XCTAssertGreaterThan(original.count, 3500)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var values = try XCTUnwrap(json["bgReadingFloats"] as? [NSNumber])
        var offsets = try XCTUnwrap(json["secondsSinceFirstDate"] as? [NSNumber])
        for limit in [original.count, original.count - 1, 3500, 1000, 1] {
            while values.count > 2 {
                guard try encoder.encode(expected).count > limit else { break }
                values.removeLast()
                offsets.removeLast()
                json["bgReadingFloats"] = values
                json["secondsSinceFirstDate"] = offsets
                expected = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self,
                                                    from: JSONSerialization.data(withJSONObject: json))
            }
            XCTAssertEqual(state.limitedForActivityPayload(maximumEncodedBytes: limit), expected, "Limit \(limit)")
        }
    }

    func testLiveActivityTimestampCannotWrapOrRoundFutureGlucoseIntoThePresent() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for seconds in [65_476.0, 0.125] {
            let future = now.addingTimeInterval(seconds)
            let previous = now.addingTimeInterval(-300)
            var source = makeState(values: [120, 115], dates: [future, previous])
            source.slopeOrdinal = 3
            source.deltaValueInUserUnit = 5
            let data = try JSONEncoder().encode(source)
            let state = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: data)
            XCTAssertEqual(state.bgReadingDate, future)
            XCTAssertEqual(state.bgReadingValues, seconds > 65_000 ? [120] : [120, 115])
            XCTAssertEqual(state.bgReadingValues.count, state.bgReadingDates.count)
            XCTAssertNotEqual(state.bgValueStringInUserChosenUnit(at: now), "120")
            XCTAssertEqual(state.trendArrow(at: now), "")
            XCTAssertEqual(state.deltaChangeStringInUserChosenUnit(at: now), "-")
            XCTAssertNotEqual(state.bgTextColor(at: now), .green)
        }
        let oldest = now.addingTimeInterval(-Double(UInt16.max))
        let exact = makeState(values: [120, 115], dates: [now, oldest])
        XCTAssertEqual(exact.bgReadingDates, [now, oldest])
    }

    func testLegacyLiveActivityDoesNotPresentSingleUnknownDeltaAsZero() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = makeState(values: [120], dates: [now])
        state.deltaValueInUserUnit = 0
        let legacy = try JSONEncoder().encode(state)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        XCTAssertNil(object["hasDelta"])
        let decoded = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: legacy)
        XCTAssertEqual(decoded.deltaChangeStringInUserChosenUnit(at: now), "-")
        state.hasDelta = true
        XCTAssertEqual(state.deltaChangeStringInUserChosenUnit(at: now), "+0")
        state.hasDelta = false
        XCTAssertEqual(state.deltaChangeStringInUserChosenUnit(at: now), "-")
        var pair = makeState(values: [120, 120], dates: [now, now.addingTimeInterval(-300)])
        pair.deltaValueInUserUnit = 0
        XCTAssertEqual(pair.deltaChangeStringInUserChosenUnit(at: now), "+0")
    }

    func testFutureAndStaleLiveActivityNeverShowCurrentTrend() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = makeState(values: [120], dates: [now])
        state.slopeOrdinal = 3
        state.deltaValueInUserUnit = 6
        XCTAssertEqual(state.trendArrow(at: now), "↗")
        XCTAssertEqual(state.trendArrow(isStale: true, at: now), "")
        let early = now.addingTimeInterval(-1)
        XCTAssertNotEqual(state.bgValueStringInUserChosenUnit(at: early), "120")
        XCTAssertNotEqual(state.bgTextColor(at: early), .green)
        for date in [early, now.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes)] {
            XCTAssertEqual(state.trendArrow(at: date), "")
            XCTAssertEqual(state.deltaChangeStringInUserChosenUnit(at: date), "-")
        }
    }

    func testLiveActivityAgeFollowsReadingThroughRefreshAndRenewal() {
        let reading = Date(timeIntervalSinceReferenceDate: 750_000_000)
        let stale = reading.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes)
        let expired = reading.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateVeryStaleInMinutes)
        let state = makeState(values: [120], dates: [reading])
        XCTAssertEqual(state.nextStaleDate(at: reading), stale)
        let before = stale.addingTimeInterval(-1)
        let restarted = LiveActivityRefresh.timed(state, start: before, now: before)
        XCTAssertEqual(restarted.nextStaleDate(at: before), stale)
        XCTAssertEqual(restarted.nextStaleDate(at: stale), expired)
        XCTAssertNil(restarted.nextStaleDate(at: expired))
        XCTAssertNil(makeState().nextStaleDate(at: reading))
        XCTAssertEqual(state.bgTextColor(at: before), .green)
        XCTAssertNotEqual(state.bgTextColor(at: stale), .green)
        XCTAssertEqual(state.bgTextColor(isStale: true, at: before), state.bgTextColor(at: stale))
        XCTAssertEqual(state.deltaChangeTextColor(isStale: true, at: before), state.deltaChangeTextColor(at: stale))
        let fresh = makeState(values: [120], dates: [stale])
        XCTAssertEqual(fresh.bgTextColor(at: stale), .green)
        XCTAssertEqual(fresh.nextStaleDate(at: stale), stale.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes))
    }

    func testShortPenDeadlineDoesNotDimFreshGlucoseOrExtendGlucoseDeadline() {
        let reading = Date(timeIntervalSinceReferenceDate: 750_000_000)
        let stale = reading.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes)
        var state = makeState(values: [120], dates: [reading])
        for offset in [-1.0, 0, 1] {
            let penDeadline = stale.addingTimeInterval(offset)
            state.penAction = LivePenAction(phase: .review, token: UUID(), units: nil, validUntil: penDeadline)
            XCTAssertEqual(state.nextStaleDate(at: reading), min(stale, penDeadline))
            let firstDeadline = min(stale, penDeadline)
            XCTAssertEqual(state.bgTextColor(isStale: true, at: reading), state.bgTextColor(at: firstDeadline))
            XCTAssertEqual(state.deltaChangeTextColor(isStale: true, at: reading), state.deltaChangeTextColor(at: firstDeadline))
            XCTAssertEqual(state.bgTextColor(isStale: true, at: stale), state.bgTextColor(at: stale))
        }
    }

    func testRenewalUsesOriginalAgeThroughUpdatesAndRecovery() throws {
        let start = Date(timeIntervalSinceReferenceDate: 750_000_000)
        let state = LiveActivityRefresh.timed(makeState(), start: start, now: start.addingTimeInterval(3600))
        let recovered = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(recovered.eventStartDate, start)
        XCTAssertFalse(LiveActivityRefresh.needsRenewal(start: recovered.eventStartDate, now: start.addingTimeInterval(14399)))
        XCTAssertTrue(LiveActivityRefresh.needsRenewal(start: recovered.eventStartDate, now: start.addingTimeInterval(14400)))
        XCTAssertFalse(state.warnUserToOpenApp)
        let late = LiveActivityRefresh.timed(state, start: start, now: start.addingTimeInterval(26101))
        XCTAssertTrue(late.warnUserToOpenApp)
    }

    func testBurstRetainsCorrectedHistoryAndStatusTransitions() {
        let now = Date()
        let times = [now, now.addingTimeInterval(-300)]
        let start = now.addingTimeInterval(-900)
        func state(_ oldValue: Double) -> XDripWidgetAttributes.ContentState {
            LiveActivityRefresh.timed(makeState(values: [120, oldValue], dates: times), start: start, now: now)
        }
        let displayed = state(116)
        func duplicate(_ next: XDripWidgetAttributes.ContentState, after: Double = 1) -> Bool {
            LiveActivityRefresh.isDuplicate(next, displayed: displayed, publishedAt: now, now: now.addingTimeInterval(after))
        }
        XCTAssertTrue(duplicate(state(116)))
        XCTAssertFalse(duplicate(state(117)))
        XCTAssertFalse(duplicate(displayed, after: 5))
        XCTAssertFalse(duplicate(displayed, after: -1))
        var changed = displayed
        changed.slopeOrdinal += 1
        XCTAssertFalse(duplicate(changed))
        changed = displayed
        changed.warnUserToOpenApp = true
        XCTAssertFalse(duplicate(changed))
        changed = displayed
        changed.sensorWarmupEndDate = now.addingTimeInterval(1)
        XCTAssertFalse(duplicate(changed))
        XCTAssertFalse(LiveActivityRefresh.isDuplicate(changed, displayed: changed,
                                                        publishedAt: now, now: now.addingTimeInterval(1)))
        let staleAt = now.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes)
        XCTAssertFalse(LiveActivityRefresh.isDuplicate(displayed, displayed: displayed,
                                                        publishedAt: staleAt.addingTimeInterval(-1), now: staleAt))
    }

    func testLocalSnapshotClockDriftDoesNotMaskTherapyChanges() {
        let now = Date()
        var displayed = makeState(values: [120], dates: [now])
        func metrics(at date: Date) -> TherapyMetricsSnapshot {
            let zero = TherapyMetricState(amount: 0, source: .local, referenceDate: date,
                expiresAt: date.addingTimeInterval(TherapyModelSettings.freshnessInterval),
                visibilityDeadline: now.addingTimeInterval(3600))
            return TherapyMetricsSnapshot(iob: zero, cob: zero)
        }
        displayed.therapyMetrics = metrics(at: now)
        let later = now.addingTimeInterval(1)
        var next = displayed
        next.therapyMetrics = metrics(at: later)
        func duplicate() -> Bool {
            LiveActivityRefresh.isDuplicate(next, displayed: displayed, publishedAt: now, now: later)
        }
        XCTAssertTrue(duplicate())
        next.therapyMetrics?.cob.amount = 1
        XCTAssertFalse(duplicate())
        next.therapyMetrics = metrics(at: later)
        next.therapyMetrics?.iob.amount = nil
        next.therapyMetrics?.iob.reason = .readFailed
        XCTAssertFalse(duplicate())
        displayed.therapyMetrics?.iob.expiresAt = later
        next = displayed
        XCTAssertFalse(duplicate())
    }

    func testEnabledHourWithRepeatedRequestsKeepsEveryMinute() {
        // Requests are separate, completed calls. Each reading gets a duplicate a second
        // later and the foreground refresh runs five times. Model decisions, not device energy.
        let start = Date(timeIntervalSinceReferenceDate: 750_000_000)
        var last = LiveActivityRefresh.timed(makeState(), start: start, now: start)
        var publishedAt = start
        var readings = Set<Date>()
        var renewals = 0
        var updates = 0
        var oldStart = start
        var oldRenewals = 0
        var oldUpdates = 0
        for minute in 1...60 {
            let date = start.addingTimeInterval(Double(minute) * 60)
            let history = (0..<144).map { date.addingTimeInterval(-300 * Double($0)) }
            let raw = makeState(values: Array(repeating: 110, count: history.count), dates: history)
            let foreground = minute % 10 == 0 && minute != 60
            for second in 0...(foreground ? 2 : 1) {
                let now = date.addingTimeInterval(Double(second))
                let opening = second == 2
                // 4394 replaced a foreground activity aged at least ten seconds.
                if opening && now.timeIntervalSince(oldStart) >= 10 {
                    oldRenewals += 1
                    oldStart = now
                } else { oldUpdates += 1 }
                let renew = opening && LiveActivityRefresh.needsRenewal(start: last.eventStartDate, now: now)
                let next = LiveActivityRefresh.timed(raw, start: renew ? now : last.eventStartDate, now: now)
                if renew { renewals += 1 }
                else if LiveActivityRefresh.isDuplicate(next, displayed: last, publishedAt: publishedAt, now: now) { continue }
                else { updates += 1 }
                last = next
                publishedAt = now
                if let reading = next.bgReadingDate { readings.insert(reading) }
            }
        }
        XCTAssertEqual(oldRenewals, 5)
        XCTAssertEqual(oldUpdates, 120)
        XCTAssertEqual(renewals, 0)
        XCTAssertEqual(updates, 60)
        XCTAssertEqual(readings.count, 60)
    }

    private func makeState(values: [Double] = [], dates: [Date] = []) -> XDripWidgetAttributes.ContentState {
        XDripWidgetAttributes.ContentState(
            bgReadingValues: values, bgReadingDates: dates, isMgDl: true,
            slopeOrdinal: 0, deltaValueInUserUnit: nil,
            urgentLowLimitInMgDl: 55, lowLimitInMgDl: 70,
            highLimitInMgDl: 180, urgentHighLimitInMgDl: 250,
            liveActivityType: .normal, aidStatus: nil
        )
    }
}

extension LiveActivityWarmupTests {
    private func liveSession(at now: Date, age: Double = 60, value: Double = 207.03,
                             sensor: String? = "A", advisory: String? = nil) -> LiveHighSession? {
        LiveHighSession(measuredAt: now.addingTimeInterval(-age), glucoseMgdl: value, sensorID: sensor,
                        highLimitMgdl: 180, advisoryID: advisory, inputRevision: 7, now: now)
    }

    func testLivePenRequiresFreshMatchingHighReadingAndSource() throws {
        let now = Date()
        XCTAssertNil(liveSession(at: now, age: 330))
        XCTAssertNil(liveSession(at: now, age: -1))
        XCTAssertNil(liveSession(at: now, sensor: nil))
        XCTAssertNil(liveSession(at: now, value: 160))
        XCTAssertNil(liveSession(at: now, advisory: "advisory"))
        XCTAssertNil(liveSession(at: now, value: 160, advisory: ""))
        XCTAssertNotNil(liveSession(at: now, value: 160, advisory: "advisory"))
        let session = try XCTUnwrap(liveSession(at: now))
        let trigger = session.measuredAt
        let start = now.addingTimeInterval(-60)
        func display(_ values: [Double], _ dates: [Date]) -> XDripWidgetAttributes.ContentState {
            LiveActivityRefresh.timed(makeState(values: values, dates: dates), start: start, now: now)
        }
        var state = display([session.glucoseMgdl, 185], [trigger, trigger.addingTimeInterval(-70.9)])
        XCTAssertTrue(session.matches(state, revision: 7, now: now))
        XCTAssertFalse(session.matches(state, revision: 8, now: now))
        XCTAssertFalse(session.matches(state, revision: 7, now: now.addingTimeInterval(90)))
        XCTAssertFalse(session.matches(display([210], [trigger]), revision: 7, now: now))
        XCTAssertFalse(session.matches(display([session.glucoseMgdl], [now]), revision: 7, now: now))
        state.warnUserToOpenApp = true
        XCTAssertFalse(session.matches(state, revision: 7, now: now))
        state.warnUserToOpenApp = false
        state.sensorWarmupEndDate = now.addingTimeInterval(600)
        XCTAssertFalse(session.matches(state, revision: 7, now: now))
    }

    func testLivePenDoubleTapCannotTurnReviewIntoInjectionOrLogTwice() throws {
        let now = Date()
        var session = try XCTUnwrap(liveSession(at: now))
        let inspect = session.action.token
        XCTAssertNil(session.action.units)
        let proposal = LiveHighSession.Proposal(units: 1.5, signature: "original")
        let when = session.measuredAt
        func assess() -> LiveHighSession.Result {
            session.assess(proposal, measuredAt: when, glucoseMgdl: 207.03, sensorID: "A", calculatedAt: now, now: now)
        }
        XCTAssertEqual(assess(), .reject)
        XCTAssertFalse(session.consume(UUID()))
        XCTAssertTrue(session.consume(inspect))
        XCTAssertFalse(session.consume(inspect))
        XCTAssertEqual(assess(), .display)
        XCTAssertFalse(session.consume(inspect))
        XCTAssertEqual(assess(), .reject)
        XCTAssertEqual(session.action.phase, .review)
        XCTAssertEqual(session.action.units, PenDoseDisplayFormatter.insulin(1.5))
        XCTAssertTrue(session.consume(session.action.token))
        XCTAssertFalse(session.consume(session.action.token))
        XCTAssertEqual(assess(), .log)
        XCTAssertEqual(assess(), .reject)
    }

    func testLivePenRequiresDisplayToRepresentTheEntireDose() throws {
        let now = Date()
        for (quantity, expected) in [(0.1 * 3, LiveHighSession.Result.display), (0.1234, .reject)] {
            var session = try XCTUnwrap(liveSession(at: now))
            let date = session.measuredAt
            XCTAssertTrue(session.consume(session.action.token))
            XCTAssertEqual(session.assess(.init(units: quantity, signature: "test"), measuredAt: date,
                glucoseMgdl: 207.03, sensorID: "A", calculatedAt: now, now: now), expected)
        }
    }

    func testLivePenRejectsEvenSmallCorrectionsChangedTherapyAndExpiredReviews() throws {
        let now = Date()
        var session = try XCTUnwrap(liveSession(at: now))
        let date = session.measuredAt
        XCTAssertTrue(session.consume(session.action.token))
        XCTAssertEqual(session.assess(.init(units: 1, signature: "same"), measuredAt: date,
            glucoseMgdl: 207.03, sensorID: "A", calculatedAt: now, now: now), .display)
        func attempt(_ delay: Double = 1, units: Double = 1, signature: String = "same", value: Double = 207.03,
                     sensor: String = "A", offset: Double = 0) -> LiveHighSession.Result {
            var next = session
            XCTAssertTrue(next.consume(next.action.token))
            let tap = now.addingTimeInterval(delay)
            return next.assess(.init(units: units, signature: signature), measuredAt: date.addingTimeInterval(offset),
                glucoseMgdl: value, sensorID: sensor, calculatedAt: tap, now: tap)
        }
        XCTAssertEqual(attempt(), .log)
        XCTAssertEqual(attempt(30), .reject)
        XCTAssertEqual(attempt(units: 2), .reject)
        XCTAssertEqual(attempt(signature: "changed"), .reject)
        XCTAssertEqual(attempt(value: 207.031), .reject)
        XCTAssertEqual(attempt(sensor: "B"), .reject)
        XCTAssertEqual(attempt(offset: 0.1), .reject)
    }

    func testLivePenActionSurvivesChartTrimmingButCarriesNoRegistrationDetails() throws {
        let now = Date()
        let session = try XCTUnwrap(liveSession(at: now))
        var state = makeState(values: Array(repeating: session.glucoseMgdl, count: 600),
            dates: (0..<600).map { session.measuredAt.addingTimeInterval(-Double($0) * 60) })
        state = LiveActivityRefresh.timed(state, start: now.addingTimeInterval(-90), now: now)
        state.penAction = session.action
        let trimmed = state.limitedForActivityPayload(maximumEncodedBytes: 3500)
        let encoded = try JSONEncoder().encode(trimmed)
        XCTAssertLessThanOrEqual(encoded.count, 3500)
        let decoded = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: encoded)
        XCTAssertEqual(decoded.penAction, session.action)
        XCTAssertNil(decoded.penAction?.units)
        XCTAssertTrue(session.matches(decoded, revision: 7, now: now))
        if #available(iOS 17.0, *) {
            XCTAssertFalse(LivePenIntent.isDiscoverable)
            guard case .requiresLocalDeviceAuthentication = LivePenIntent.authenticationPolicy else {
                return XCTFail("Lock Screen registration requires local authentication")
            }
        }
    }
}

extension LiveActivityWarmupTests {
    @MainActor
    func testRoutineLiveCalculatorLinkDoesNotOfferOrLogInsulin() throws {
        let now = Date()
        var state = makeState(values: [120], dates: [now])
        state.warnUserToOpenApp = false
        let legacy = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertNil(legacy.showPenCalculator)
        func visible() -> Bool {
            LiveActivityViewContentState(state: state, shortcut: .link).showsCalculator(at: now)
        }
        XCTAssertFalse(visible())
        state.showPenCalculator = true
        XCTAssertTrue(visible())
        XCTAssertNil(state.penAction)
        XCTAssertFalse(LiveActivityViewContentState(state: state).showsCalculator(at: now))
        XCTAssertTrue(LiveActivityViewContentState(state: state, shortcut: .preview).showsCalculator(at: now))
        XCTAssertFalse(LiveActivityRefresh.isDuplicate(state, displayed: legacy, publishedAt: now, now: now))
        let restored = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertTrue(LiveActivityRefresh.isDuplicate(state, displayed: restored, publishedAt: now, now: now))
        for phase in [LivePenAction.Phase.offer, .review, .checkHistory, .saved, .unavailable] {
            state.penAction = LivePenAction(phase: phase, token: UUID(), units: nil, validUntil: now.addingTimeInterval(30))
            let view = LiveActivityViewContentState(state: state, shortcut: .link)
            XCTAssertFalse(view.showsCalculator(at: now))
            XCTAssertTrue(view.showsCalculator(at: now.addingTimeInterval(30)))
        }
        state.penAction = nil
        state.followerPatientName = "Test"
        XCTAssertFalse(visible())
        state.followerPatientName = nil
        state.warnUserToOpenApp = true
        XCTAssertFalse(visible())
        state.warnUserToOpenApp = false
        state.sensorWarmupEndDate = now.addingTimeInterval(300)
        XCTAssertFalse(visible())
        state.sensorWarmupEndDate = nil
        state.liveActivityType = .disabled
        XCTAssertFalse(visible())
    }

    @MainActor
    func testRoutineLiveCalculatorLayoutsAtTwoWidths() throws {
        let now = Date()
        var state = makeState(values: (0..<90).map { 135 - Double($0) / 2 },
                              dates: (0..<90).map { now.addingTimeInterval(-Double($0) * 60) })
        state.isMgDl = false
        state.slopeOrdinal = 3
        state.deltaValueInUserUnit = 0.3
        state.warnUserToOpenApp = false
        state.showPenCalculator = true
        state.dataSourceDescription = "Libre 2+ EU"
        for style in [LiveActivityType.minimal, .normal, .large] {
            state.liveActivityType = style
            let view = LiveActivityViewContentState(state: state, shortcut: .link)
            XCTAssertTrue(view.showsCalculator(at: now))
            for width in [CGFloat(320), 390] {
                let content = view.frame(width: width)
                    .background(Color.black).environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, .large)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.uiImage)
                XCTAssertLessThanOrEqual(image.size.height, 160)
                XCTAssertGreaterThanOrEqual(image.size.height, 44)
                let attachment = XCTAttachment(image: image)
                attachment.name = "LiveCalculator-\(style.rawValue)-\(Int(width))"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testLivePenLockScreenFitsSmallAndLargePhones() throws {
        guard #available(iOS 17.0, *) else { return }
        let now = Date()
        let examples: [(CGFloat, DynamicTypeSize, LiveActivityType, LivePenAction.Phase)] = [
            (320, .xxLarge, .normal, .offer), (320, .xxLarge, .minimal, .review),
            (390, .large, .normal, .review), (390, .large, .large, .saved),
            (320, .xxLarge, .minimal, .unavailable), (320, .xxLarge, .normal, .checkHistory)
        ]
        for (width, size, style, phase) in examples {
            var state = makeState(values: (0..<90).map { 201.0 - Double($0) },
                dates: (0..<90).map { now.addingTimeInterval(-Double($0) * 60) })
            state.liveActivityType = style
            state.isMgDl = false
            state.slopeOrdinal = 3
            state.deltaValueInUserUnit = 0.3
            state.warnUserToOpenApp = false
            let action = LivePenAction(phase: phase, token: UUID(),
                units: phase == .review || phase == .saved ? "1,5" : nil, validUntil: now.addingTimeInterval(30))
            let content = LiveActivityPenView(state: state, action: action).frame(width: width)
                .background(Color.black).environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertLessThanOrEqual(image.size.height, 160, phase.rawValue)
            XCTAssertGreaterThanOrEqual(image.size.height, 44, phase.rawValue)
            let attachment = XCTAttachment(image: image)
            attachment.name = "LivePen-\(phase.rawValue)-\(Int(width))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
