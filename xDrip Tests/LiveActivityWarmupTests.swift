import XCTest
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
