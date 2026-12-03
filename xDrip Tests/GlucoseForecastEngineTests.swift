import XCTest
@testable import xdrip

final class GlucoseForecastEngineTests: XCTestCase {
    func testMealDurationsAndConditionalPlanDoNotMutateBaseForecast() throws {
        let start = now.addingTimeInterval(-30 * 60)
        let fast = TherapyTreatment(date: start, amount: 15, isIOB: false,
            carbohydrateDurationMinutes: 30)
        let slow = TherapyTreatment(date: start, amount: 15, isIOB: false,
            carbohydrateDurationMinutes: 300)
        let fastResult = GlucoseForecastEngine.predict(input(treatments: [fast]))
        let slowResult = GlucoseForecastEngine.predict(input(treatments: [slow]))
        XCTAssertNil(fastResult.reason)
        XCTAssertNil(slowResult.reason)
        XCTAssertNotEqual(fastResult.value(atMinutes: 30), slowResult.value(atMinutes: 30))

        let base = GlucoseForecastEngine.predict(input())
        let planned = TherapyTreatment(date: now.addingTimeInterval(15 * 60),
            amount: 20, isIOB: false, carbohydrateDurationMinutes: 300)
        let points = try XCTUnwrap(GlucoseForecastEngine.conditionalPlannedCarbohydratePoints(
            base: base, planned: [planned], sensitivityMgdlPerUnit: 40,
            carbohydrateRatioGramsPerUnit: 10, settings: TherapyModelSettings()))
        XCTAssertEqual(points.first?.glucoseMgdl, base.points.first?.glucoseMgdl)
        XCTAssertEqual(points[2].glucoseMgdl, base.points[2].glucoseMgdl)
        XCTAssertGreaterThan(points[9].glucoseMgdl, base.points[9].glucoseMgdl)
        XCTAssertEqual(base.value(atMinutes: 45), 120,
            "the authoritative engine result is not changed by a planned meal")
    }
    private func scenario(_ base: GlucoseForecastResult, _ draft: [TherapyTreatment],
                          sensitivity: Double = 40) -> [GlucoseForecastPoint]? {
        GlucoseForecastEngine.scenarioPoints(base: base, proposed: draft,
            sensitivityMgdlPerUnit: sensitivity, carbohydrateRatioGramsPerUnit: 10,
            settings: TherapyModelSettings())
    }

    func testScenarioAt1203Keeps1200AnchorAndMatchesRecordedInsulinByElapsedTime() throws {
        let noon = Date(timeIntervalSince1970: 12 * 3600)
        let at1203 = noon.addingTimeInterval(3 * 60)
        let history = (-30...0).map { minute in
            GlucoseForecastSample(date: noon.addingTimeInterval(Double(minute * 60)), glucoseMgdl: 120)
        }
        let base = GlucoseForecastEngine.predict(input(history, horizon: 120, at: at1203))
        let dose = TherapyTreatment(date: at1203, amount: 1, isIOB: true)
        let baseline = base.points
        XCTAssertEqual(GlucoseForecastEngine.predict(input(history, treatments: [dose],
            horizon: 120, at: at1203)).points, baseline, "A draft added to history would be silently omitted")

        let points = try XCTUnwrap(scenario(base, [dose]))
        XCTAssertEqual(points.first?.date, noon)
        XCTAssertEqual(points.last?.date, noon.addingTimeInterval(120 * 60))
        XCTAssertEqual(points.first?.glucoseMgdl, 120)
        XCTAssertEqual(points[1], GlucoseForecastPoint(date: at1203, glucoseMgdl: 120))
        XCTAssertLessThan(points[2].glucoseMgdl, 120)
        // The independent recorded engine control has five minutes of insulin action
        // at each +5 grid point; the scenario has only two at 12:05.
        let recorded = GlucoseForecastEngine.predict(input(history, treatments: [
            TherapyTreatment(date: noon, amount: dose.amount, isIOB: true)],
            horizon: 120, at: at1203))
        for point in points.dropFirst(2) {
            let elapsed = point.date.timeIntervalSince(at1203) / 60
            let settings = TherapyModelSettings()
            let absorbed = dose.amount - TherapyCalculations.insulinRemaining(units: dose.amount,
                minutes: elapsed, duration: settings.insulinDuration, peak: settings.insulinPeak)
            XCTAssertEqual(point.glucoseMgdl, 120 - absorbed * 40, accuracy: 1e-10)
            XCTAssertGreaterThan(point.glucoseMgdl, try XCTUnwrap(recorded.points.first {
                $0.date == point.date
            }).glucoseMgdl)
        }
        XCTAssertEqual(base.points, baseline)
    }

    func testEmptyAndDraftTreatmentsMatchTheRegisteredEngineForIdenticalTiming() throws {
        let registered = treatment(0.3, minutesAgo: 12, insulin: true)
        let base = GlucoseForecastEngine.predict(input(treatments: [registered], horizon: 120))
        XCTAssertEqual(scenario(base, []), base.points)
        let dose = treatment(1, insulin: true)
        let meal = TherapyTreatment(date: now, amount: 15, isIOB: false, carbohydrateDurationMinutes: 30)
        for draft in [[dose], [meal], [dose, meal]] {
            let projected = try XCTUnwrap(scenario(base, draft))
            let real = GlucoseForecastEngine.predict(input(treatments: [registered] + draft, horizon: 120))
            for point in real.points {
                let displayed = try XCTUnwrap(projected.first { $0.date == point.date })
                XCTAssertEqual(displayed.glucoseMgdl, point.glucoseMgdl, accuracy: 1e-8)
            }
        }
        XCTAssertNil(GlucoseForecastEngine.conditionalPlannedCarbohydratePoints(base: base,
            planned: [dose], sensitivityMgdlPerUnit: 40, carbohydrateRatioGramsPerUnit: 10,
            settings: TherapyModelSettings()), "The Home planned-food curve remains carbohydrate-only")
    }

    func testScenarioRespectsFutureMealTimeAndSelectedAbsorptionDuration() throws {
        let base = GlucoseForecastEngine.predict(input(horizon: 120))
        let mealTime = now.addingTimeInterval(23 * 60)
        func meal(at date: Date, duration: Double) -> TherapyTreatment {
            TherapyTreatment(date: date, amount: 15, isIOB: false, carbohydrateDurationMinutes: duration)
        }
        let fast = try XCTUnwrap(scenario(base, [meal(at: mealTime, duration: 30)]))
        let slow = try XCTUnwrap(scenario(base, [meal(at: mealTime, duration: 300)]))
        let onset = mealTime.addingTimeInterval(TherapyModelSettings.carbDelay * 60)
        XCTAssertTrue(fast.contains(GlucoseForecastPoint(date: onset, glucoseMgdl: 120)))
        XCTAssertTrue(fast.filter { $0.date <= onset }.allSatisfy { $0.glucoseMgdl == 120 })
        let at60 = now.addingTimeInterval(60 * 60)
        XCTAssertGreaterThan(try XCTUnwrap(fast.first { $0.date == at60 }).glucoseMgdl,
                             try XCTUnwrap(slow.first { $0.date == at60 }).glucoseMgdl)
        XCTAssertEqual(scenario(base, [meal(at: now.addingTimeInterval(121 * 60), duration: 30)]),
                       base.points)
    }

    func testScenarioRejectsUnusableBasisInvalidDraftAndOutOfRangeOutput() throws {
        let base = GlucoseForecastEngine.predict(input(horizon: 120))
        let dose = treatment(1, insulin: true)
        XCTAssertNil(scenario(GlucoseForecastResult(points: base.points, referenceDate: now,
            reason: .awaitingNextReading), [dose]))
        XCTAssertNil(scenario(GlucoseForecastEngine.predict(input(horizon: 60)), [dose]))
        XCTAssertNil(scenario(base, [treatment(1, minutesAgo: 1, insulin: true)]))
        XCTAssertNil(scenario(base, [treatment(.infinity, insulin: true)]))
        XCTAssertNil(scenario(base, [treatment(1000, insulin: true)]))
        XCTAssertNil(scenario(base, [dose], sensitivity: .nan))
        XCTAssertNil(scenario(base, [TherapyTreatment(date: now, amount: 10, isIOB: false,
                                                      carbohydrateDurationMinutes: -1)]))
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func glucose(_ value: Double = 120, spacingMinutes: Int = 1,
                         omit: Set<Int> = []) -> [GlucoseForecastSample] {
        stride(from: -30, through: 0, by: spacingMinutes).compactMap { minute in
            guard !omit.contains(minute) else { return nil }
            return GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                                         glucoseMgdl: value)
        }
    }

    private func input(_ samples: [GlucoseForecastSample]? = nil,
                       treatments: [TherapyTreatment] = [], horizon: Int = 60,
                       sensitivity: Double? = 40, ratio: Double? = 10,
                       at date: Date? = nil) -> GlucoseForecastInput {
        GlucoseForecastInput(glucose: samples ?? glucose(), treatments: treatments,
                             settings: TherapyModelSettings(),
                             sensitivityMgdlPerUnit: sensitivity,
                             carbohydrateRatioGramsPerUnit: ratio,
                             horizonMinutes: horizon, now: date ?? now)
    }

    private func treatment(_ amount: Double, minutesAgo: Double = 0,
                           insulin: Bool) -> TherapyTreatment {
        TherapyTreatment(date: now.addingTimeInterval(-minutesAgo * 60),
                         amount: amount, isIOB: insulin)
    }

    func testNewestOutOfRangeSampleCannotForecastFromPriorReading() {
        let samples = glucose() + [GlucoseForecastSample(date: now.addingTimeInterval(60),
                                                          glucoseMgdl: 601)]
        XCTAssertEqual(GlucoseForecastEngine.predict(input(samples, at: now.addingTimeInterval(60))).reason,
                       .missingGlucose)
        let conflictingPeer = glucose() + [GlucoseForecastSample(date: now, glucoseMgdl: 19)]
        XCTAssertEqual(GlucoseForecastEngine.predict(input(conflictingPeer)).reason, .missingGlucose)
    }

    func testFlatHistoryWithoutTreatmentsStaysFlatAtBothHorizons() {
        for horizon in [60, 120] {
            let result = GlucoseForecastEngine.predict(input(horizon: horizon))
            XCTAssertNil(result.reason)
            XCTAssertEqual(result.points.count, horizon / 5 + 1)
            XCTAssertEqual(result.referenceDate, now)
            XCTAssertEqual(result.value(atMinutes: 30), 120)
            XCTAssertEqual(result.value(atMinutes: horizon), 120)
            XCTAssertNil(result.value(atMinutes: 35 + horizon))
            XCTAssertEqual(result.points.map(\.date), stride(from: 0, through: horizon, by: 5)
                .map { now.addingTimeInterval(Double($0 * 60)) })
        }
    }

    func testInsulinAndCarbohydratesUseRemainingCurvesNotCurrentAmounts() throws {
        let dose = treatment(1, insulin: true)
        let meal = treatment(10, insulin: false)
        let insulin = GlucoseForecastEngine.predict(input(treatments: [dose]))
        let carbs = GlucoseForecastEngine.predict(input(treatments: [meal]))
        let both = GlucoseForecastEngine.predict(input(treatments: [dose, meal]))
        for minute in [5, 30, 60] {
            let i = try XCTUnwrap(insulin.value(atMinutes: minute))
            let c = try XCTUnwrap(carbs.value(atMinutes: minute))
            let b = try XCTUnwrap(both.value(atMinutes: minute))
            let insulinAbsorbed = 1 - TherapyCalculations.insulinRemaining(units: 1,
                minutes: Double(minute), duration: TherapyModelSettings.defaultInsulinDuration,
                peak: TherapyModelSettings().insulinPeak)
            let carbsAbsorbed = 10 - TherapyCalculations.carbsRemaining(grams: 10,
                minutes: Double(minute), duration: TherapyModelSettings().carbDuration)
            XCTAssertEqual(i, 120 - 40 * insulinAbsorbed, accuracy: 1e-8)
            XCTAssertEqual(c, 120 + 4 * carbsAbsorbed, accuracy: 1e-8)
            XCTAssertEqual(b, i + c - 120, accuracy: 1e-8)
        }
        XCTAssertLessThan(try XCTUnwrap(insulin.value(atMinutes: 5)), 120)
        // xDrip's selected carbohydrate curve includes its existing 10-min delay.
        XCTAssertEqual(try XCTUnwrap(carbs.value(atMinutes: 5)), 120, accuracy: 1e-8)
        XCTAssertGreaterThan(try XCTUnwrap(carbs.value(atMinutes: 30)), 120)
    }

    func testEarlierDoseOnlyCountsEffectStillPendingAtReferenceTime() throws {
        // The model's future drop begins from remaining insulin at now, not
        // from its original amount. A completely spent treatment has no effect.
        let recent = treatment(2, minutesAgo: 120, insulin: true)
        // Fully spent throughout the 30-minute history window, so it cannot
        // affect either future modeled therapy or observed residual momentum.
        let spent = treatment(4, minutesAgo: 631, insulin: true)
        let reference = GlucoseForecastEngine.predict(input(treatments: [recent]))
        let withSpent = GlucoseForecastEngine.predict(input(treatments: [recent, spent]))
        XCTAssertEqual(try XCTUnwrap(reference.value(atMinutes: 60)),
                       try XCTUnwrap(withSpent.value(atMinutes: 60)), accuracy: 1e-10)
        XCTAssertNotEqual(try XCTUnwrap(reference.value(atMinutes: 5)),
                          try XCTUnwrap(reference.value(atMinutes: 60)))
    }

    func testTreatmentsPastModelDurationDoNotCreateFutureEffect() {
        let spentInsulin = treatment(3, minutesAgo: 631, insulin: true)
        // Carb model also has its existing ten-minute delay.
        let spentCarbs = treatment(30, minutesAgo: 281, insulin: false)
        let result = GlucoseForecastEngine.predict(input(treatments: [spentInsulin, spentCarbs],
                                                         horizon: 120))
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.value(atMinutes: 0), 120)
        XCTAssertEqual(result.value(atMinutes: 60), 120)
        XCTAssertEqual(result.value(atMinutes: 120), 120)
    }

    func testModeledRecentMealIsRemovedFromObservedMomentum() throws {
        let meal = treatment(20, minutesAgo: 30, insulin: false)
        let settings = TherapyModelSettings()
        let samples = stride(from: -30, through: 0, by: 1).map { minute -> GlucoseForecastSample in
            let elapsed = Double(minute + 30)
            let absorbed = 20 - TherapyCalculations.carbsRemaining(grams: 20,
                minutes: elapsed, duration: settings.carbDuration)
            return GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                glucoseMgdl: 120 + absorbed * 4)
        }
        let result = GlucoseForecastEngine.predict(input(samples, treatments: [meal]))
        XCTAssertNil(result.reason)
        let current = try XCTUnwrap(samples.last).glucoseMgdl
        let futureAbsorbed = 20 - TherapyCalculations.carbsRemaining(grams: 20,
            minutes: 60 + 30, duration: settings.carbDuration)
        let currentAbsorbed = 20 - TherapyCalculations.carbsRemaining(grams: 20,
            minutes: 30, duration: settings.carbDuration)
        XCTAssertEqual(try XCTUnwrap(result.value(atMinutes: 60)),
            current + (futureAbsorbed - currentAbsorbed) * 4, accuracy: 1e-7)
    }

    func testResidualMomentumDecaysInsteadOfExtrapolatingForTwoHours() throws {
        let samples = stride(from: -30, through: 0, by: 1).map { minute in
            GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                                  glucoseMgdl: 120 + Double(minute))
        }
        let result = GlucoseForecastEngine.predict(input(samples, horizon: 120))
        XCTAssertNil(result.reason)
        XCTAssertGreaterThan(try XCTUnwrap(result.value(atMinutes: 30)), 120)
        XCTAssertLessThan(try XCTUnwrap(result.value(atMinutes: 120)), 120 + 120)
        XCTAssertEqual(try XCTUnwrap(result.value(atMinutes: 120)),
                       try XCTUnwrap(result.value(atMinutes: 60)), accuracy: 1e-7)
    }

    func testStaleMissingAndInterruptedGlucoseAreUnavailable() {
        XCTAssertEqual(GlucoseForecastEngine.predict(input([])).reason, .missingGlucose)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(at: now.addingTimeInterval(331))).reason,
                       .staleGlucose)
        let gap = glucose(omit: Set(-24 ... -16))
        XCTAssertEqual(GlucoseForecastEngine.predict(input(gap)).reason, .historyGap)
        let short = glucose().filter { $0.date >= now.addingTimeInterval(-20 * 60) }
        XCTAssertEqual(GlucoseForecastEngine.predict(input(short)).reason, .insufficientHistory)
    }

    func testMissingOrInvalidProfileIsNotTreatedAsZero() {
        XCTAssertEqual(GlucoseForecastEngine.predict(input(sensitivity: nil)).reason, .missingProfile)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(ratio: nil)).reason, .missingProfile)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(sensitivity: 0)).reason, .invalidProfile)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(ratio: .nan)).reason, .invalidProfile)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(horizon: 35)).reason, .invalidHorizon)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(treatments: [treatment(.nan, insulin: true)])).reason,
                       .invalidTreatment)
    }

    func testActualSampleTimesDriveTrend() throws {
        let minutes = [-30, -27, -24, -21, -18, -15, -12, -10, -8, -6, -4, -2, 0]
        let samples = minutes.map { minute in
            GlucoseForecastSample(date: now.addingTimeInterval(Double(minute * 60)),
                                  glucoseMgdl: 120 + Double(minute) / 2)
        }
        let result = GlucoseForecastEngine.predict(input(samples))
        XCTAssertNil(result.reason)
        XCTAssertGreaterThan(try XCTUnwrap(result.value(atMinutes: 5)), 120)
        XCTAssertLessThan(try XCTUnwrap(result.value(atMinutes: 60)), 150)
    }

    func testContinuousFiveMinuteSensorHistoryIsSufficient() {
        let result = GlucoseForecastEngine.predict(input(glucose(spacingMinutes: 5)))
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.value(atMinutes: 60), 120)

        let jittered = glucose(spacingMinutes: 5).map { sample in
            GlucoseForecastSample(date: sample.date == now ? sample.date : sample.date.addingTimeInterval(-2),
                                  glucoseMgdl: sample.glucoseMgdl)
        }
        let jitteredResult = GlucoseForecastEngine.predict(input(jittered))
        XCTAssertNil(jitteredResult.reason)
        XCTAssertEqual(jitteredResult.value(atMinutes: 60), 120)
    }

    func testMomentumUsesTenMinuteDecayAndRetainsItsIntegratedEffect() throws {
        // A slope of ±2 mg/dL/min, integrated in 5-minute midpoint steps,
        // contributes ±(2 * 0.75 * 5 + 2 * 0.25 * 5) = ±10 mg/dL.
        for slope in [-2.0, 2.0] {
            for spacing in [1, 5] {
                let samples = stride(from: -30, through: 0, by: spacing).map { minute in
                    GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                                          glucoseMgdl: 120 + Double(minute) * slope)
                }
                let result = GlucoseForecastEngine.predict(input(samples, horizon: 120))
                XCTAssertNil(result.reason)
                XCTAssertEqual(try XCTUnwrap(result.value(atMinutes: 5)), 120 + 3.75 * slope,
                               accuracy: 1e-10)
                for minute in [10, 15, 30, 60, 120] {
                    XCTAssertEqual(try XCTUnwrap(result.value(atMinutes: minute)), 120 + 5 * slope,
                                   accuracy: 1e-10)
                }
            }
        }
    }

    func testLongerResidualTrendHasNoHiddenCorrectionWhenMomentumWindowIsFlat() throws {
        for slope in [-2.0, 2.0] {
            let samples = (-30...0).map { minute in
                GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                                      glucoseMgdl: 120 + Double(min(0, minute + 16)) * slope)
            }
            let result = GlucoseForecastEngine.predict(input(samples, horizon: 120))
            XCTAssertNil(result.reason)
            for point in result.points {
                XCTAssertEqual(point.glucoseMgdl, 120, accuracy: 1e-10)
            }
        }
    }

    func testSixFiveMinuteSamplesOverTwentyFiveMinutesRemainSufficient() {
        let samples = glucose(spacingMinutes: 5).filter { $0.date >= now.addingTimeInterval(-25 * 60) }
        XCTAssertEqual(samples.count, 6)
        XCTAssertNil(GlucoseForecastEngine.predict(input(samples)).reason)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(Array(samples.dropFirst()))).reason,
                       .insufficientHistory)
        // Preserve the 30-second cadence tolerance with the existing 30-minute lookback.
        let jittered = glucose(spacingMinutes: 5).map { sample in
            GlucoseForecastSample(date: sample.date == now ? now : sample.date.addingTimeInterval(-30),
                                  glucoseMgdl: sample.glucoseMgdl)
        }
        XCTAssertNil(GlucoseForecastEngine.predict(input(jittered)).reason)
        XCTAssertNil(GlucoseForecastEngine.predict(input(glucose())).reason)
    }

    func testTherapyEffectsContinueAfterMomentumEnds() throws {
        let insulin = GlucoseForecastEngine.predict(input(treatments: [treatment(1, insulin: true)], horizon: 120))
        let carbs = GlucoseForecastEngine.predict(input(treatments: [treatment(10, insulin: false)], horizon: 120))
        XCTAssertNil(insulin.reason)
        XCTAssertNil(carbs.reason)
        XCTAssertLessThan(try XCTUnwrap(insulin.value(atMinutes: 60)),
                          try XCTUnwrap(insulin.value(atMinutes: 10)))
        XCTAssertLessThan(try XCTUnwrap(insulin.value(atMinutes: 120)),
                          try XCTUnwrap(insulin.value(atMinutes: 60)))
        XCTAssertGreaterThan(try XCTUnwrap(carbs.value(atMinutes: 60)),
                             try XCTUnwrap(carbs.value(atMinutes: 10)))
        XCTAssertGreaterThan(try XCTUnwrap(carbs.value(atMinutes: 120)),
                             try XCTUnwrap(carbs.value(atMinutes: 60)))
    }

    func testFirstHourIsIdenticalForBothForecastHorizons() {
        let samples = (-30...0).map { minute in
            GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                                  glucoseMgdl: 120 + Double(minute) / 3)
        }
        let treatments = [treatment(1, minutesAgo: 20, insulin: true),
                          treatment(15, minutesAgo: 15, insulin: false)]
        let hour = GlucoseForecastEngine.predict(input(samples, treatments: treatments, horizon: 60))
        let twoHours = GlucoseForecastEngine.predict(input(samples, treatments: treatments, horizon: 120))
        XCTAssertNil(hour.reason)
        XCTAssertNil(twoHours.reason)
        XCTAssertEqual(hour.points, Array(twoHours.points.prefix(hour.points.count)))
    }

    func testSafetyBoundsRejectRatherThanClipPredictedValues() {
        for (reference, slope) in [(599.0, 10.0), (21.0, -10.0)] {
            let samples = (-30...0).map { minute in
                GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                                      glucoseMgdl: reference + Double(minute) * slope)
            }
            let result = GlucoseForecastEngine.predict(input(samples, horizon: 120))
            XCTAssertEqual(result.reason, .outOfRange)
            XCTAssertTrue(result.points.isEmpty)
        }
        XCTAssertNil(GlucoseForecastEngine.predict(input(at: now.addingTimeInterval(330))).reason)
        XCTAssertEqual(GlucoseForecastEngine.predict(input(at: now.addingTimeInterval(330.01))).reason,
                       .staleGlucose)
        for bad in [Double.nan, .infinity, -.infinity] {
            let samples = glucose() + [GlucoseForecastSample(date: now, glucoseMgdl: bad)]
            XCTAssertEqual(GlucoseForecastEngine.predict(input(samples)).reason, .missingGlucose)
        }
        for bad in [-1.0, Double.infinity, Double.nan] {
            XCTAssertEqual(GlucoseForecastEngine.predict(input(treatments: [treatment(bad, insulin: true)])).reason,
                           .invalidTreatment)
        }
        var settings = TherapyModelSettings()
        settings.insulinPeak = .nan
        let invalid = GlucoseForecastInput(glucose: glucose(), treatments: [], settings: settings,
            sensitivityMgdlPerUnit: 40, carbohydrateRatioGramsPerUnit: 10, now: now)
        XCTAssertEqual(GlucoseForecastEngine.predict(invalid).reason, .invalidSettings)
    }

    func testLoggedConstantsAreTheActualImmutableEngineConfiguration() throws {
        let constants = GlucoseForecastEngine.configuration
        XCTAssertFalse(constants.correctionContributionEnabled)
        XCTAssertEqual(constants.correctionWeight, 0)
        XCTAssertEqual(constants.momentumDecayMinutes, 10)
        XCTAssertEqual(constants.momentumRegressionMinutes, 15)
        XCTAssertEqual(constants.momentumMinimumSamples, 4)
        XCTAssertEqual(constants.momentumMinimumSpanMinutes, 10)
        XCTAssertEqual(constants.historyWindowMinutes, 30)
        XCTAssertEqual(constants.historyMinimumSamples, 6)
        XCTAssertEqual(constants.historyMinimumSpanMinutes, 25)
        XCTAssertEqual(constants.integrationStepMinutes, 5)
        XCTAssertEqual(constants.supportedHorizonMinutes, [60, 120])
        XCTAssertEqual(constants.maximumGlucoseAgeSeconds, GlucoseForecastEngine.maximumGlucoseAge)
        XCTAssertEqual(try JSONDecoder().decode(GlucoseForecastEngineConfiguration.self,
            from: JSONEncoder().encode(constants)), constants)
        XCTAssertFalse(GlucoseForecastEngine.engineVersion.isEmpty)
    }

}
