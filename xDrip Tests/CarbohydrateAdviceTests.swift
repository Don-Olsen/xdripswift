import XCTest
@testable import xdrip

final class CarbohydrateAdviceTests: XCTestCase {
    func testJuiceRequiresDeclaredCarbsPer100mlAndAnActualQuantity() throws {
        for invalid in ["", "0", "-1", "101", "1e2", "NaN", "10,,1", "9 g"] {
            XCTAssertNil(JuiceLabel(invalid))
        }
        let label = try XCTUnwrap(JuiceLabel(" 9,6 "))
        XCTAssertEqual(label, JuiceLabel("9.6"))
        XCTAssertEqual(label.millilitres(forGrams: "12"), 125)
        XCTAssertEqual(label.grams(forMillilitres: "125"), 12)
        XCTAssertEqual(label.grams(forMillilitres: "187,5"), 18)
        for invalid in ["", "0", "1001", "-125", "NaN", "inf", "2e2"] {
            XCTAssertNil(label.grams(forMillilitres: invalid))
        }
        XCTAssertNil(label.millilitres(forGrams: "110"))
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func context(values: [Double] = [100, 100, 100, 78, 76, 74, 72],
                         treatments: [TherapyTreatment] = [],
                         glucoseInput: PenDoseGlucoseInput = .currentCGM,
                         sensitivity: Double? = 40, ratio: Double? = 10,
                         glucoseAge: TimeInterval = 0,
                         capturedAt: Date? = nil, computedAt: Date? = nil,
                         source: String = "validated-local-source",
                         sensor: String? = "sensor-a", forecastSensor: String? = "sensor-a",
                         forecastReason: GlucoseForecastUnavailableReason? = nil,
                         forecastReferenceShift: TimeInterval = 0,
                         omitForecastMinute: Int? = nil) throws -> CarbohydrateAdviceContext {
        let reference = now.addingTimeInterval(-glucoseAge)
        let glucose = stride(from: -30, through: 0, by: 5).map {
            GlucoseForecastSample(date: reference.addingTimeInterval(Double($0) * 60),
                glucoseMgdl: values[0], sensorID: sensor)
        }
        let snapshot = try PenDoseInputSnapshot.make(capturedAt: capturedAt ?? now,
            glucose: glucose, treatments: treatments, therapySettings: TherapyModelSettings(),
            treatmentRevision: 1, sourceSignature: source).get()
        let points = stride(from: 0, through: 60, by: 5).compactMap { minute -> GlucoseForecastPoint? in
            guard minute != omitForecastMinute else { return nil }
            return GlucoseForecastPoint(date: reference.addingTimeInterval(Double(minute) * 60),
                glucoseMgdl: values[min(minute / 5, values.count - 1)])
        }
        let forecast = GlucoseForecastResult(points: points,
            referenceDate: reference.addingTimeInterval(forecastReferenceShift),
            reason: forecastReason, referenceSensorID: forecastSensor)
        return CarbohydrateAdviceContext(snapshot: snapshot, forecast: forecast,
            glucoseInput: glucoseInput, sensitivityMgdlPerUnit: sensitivity,
            carbohydrateRatioGramsPerUnit: ratio, computedAt: computedAt ?? now)
    }

    private func fastCarbs(grams: Double = 10, minutesAgo: Double,
                           deleted: Bool = false) -> TherapyTreatment {
        TherapyTreatment(date: now.addingTimeInterval(-minutesAgo * 60), amount: grams,
            isIOB: false, carbohydrateDurationMinutes: TreatmentMealKind.fast.durationMinutes,
            isAppLocal: true, isDeletedCurrentRevision: deleted, stableIdentity: "local.fast.1")
    }

    private func homeReview(glucose: Double = 97, extra: [TherapyTreatment] = [],
                            profile: PenDoseProfile? = nil, current: Bool = true) throws -> HomeCarbohydrateReview? {
        let insulin = TherapyTreatment(date: now.addingTimeInterval(-3600), amount: 3.8, isIOB: true)
        let snapshot = try context(values: [glucose], treatments: [insulin] + extra).snapshot
        let reading = try XCTUnwrap(snapshot.glucose.last)
        let outcome = GlucoseForecastDataAdapter.engineOnlyOutcome(snapshot: snapshot, at: now,
            sensitivityMgdlPerUnit: 40, carbohydrateRatioGramsPerUnit: 10, highAdvisoryProfile: profile)
        return HomeCarbohydrateInput(snapshot: snapshot, sensitivity: 40, ratio: 10, inputsAreCurrent: { current })
            .review(outcome: outcome, reading: reading, at: now)
    }

    func testHomeUsesCalculatorForecastWithOrWithoutHighAdvisoryAndExpires() throws {
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(profile.confirm())
        let help = try XCTUnwrap(homeReview())
        let cached = try XCTUnwrap(homeReview(profile: profile))
        let last = try XCTUnwrap(help.context.snapshot.glucose.last)
        let expected = CarbohydrateAdvice.evaluate(cached.context, at: now)
        XCTAssertEqual(expected.status, .estimated)
        XCTAssertEqual(help.context.forecast.points, cached.context.forecast.points)
        XCTAssertEqual(help.visibleGrams(for: last, at: now), expected.grams)
        XCTAssertNil(help.visibleGrams(for: nil, at: now))
        XCTAssertNil(help.visibleGrams(for: last, at: now.addingTimeInterval(30)))
        for mismatch in [
            GlucoseForecastSample(date: now, glucoseMgdl: 97, sensorID: "different"),
            GlucoseForecastSample(date: now, glucoseMgdl: 96, sensorID: last.sensorID),
            GlucoseForecastSample(date: now.addingTimeInterval(-60), glucoseMgdl: 97, sensorID: last.sensorID)
        ] {
            XCTAssertNil(help.visibleGrams(for: mismatch, at: now))
        }
        let superseded = HomeCarbohydrateReview(context: help.context, grams: help.grams, inputsAreCurrent: { false })
        XCTAssertNil(superseded.visibleGrams(for: last, at: now))
    }

    func testHomeWithholdsEstimateWhenBlockedOrAlreadyHandled() throws {
        XCTAssertNil(try homeReview(current: false))
        XCTAssertNil(try homeReview(glucose: 140))
        XCTAssertNil(try homeReview(glucose: 65))
        // A missing/invalid prediction must still withhold the entire card.
        XCTAssertNil(try homeReview(glucose: 80)?.grams)
        XCTAssertNil(try homeReview(glucose: 93, extra: [fastCarbs(grams: 1, minutesAgo: 1)])?.grams)
    }

    func testRiskWithoutQuantityRequiresAValidatedCurrentCurve() throws {
        let imminent = try context(values: [100, 78, 77, 76, 75, 74, 73])
        let recent = try context(treatments: [fastCarbs(grams: 1, minutesAgo: 1)])
        for input in [imminent, recent] {
            let risk = HomeCarbohydrateReview(context: input, grams: nil, inputsAreCurrent: { true })
            let last = try XCTUnwrap(risk.context.snapshot.glucose.last)
            XCTAssertNil(risk.visibleGrams(for: last, at: now))
            let result = try XCTUnwrap(risk.visibleResult(for: last, at: now))
            XCTAssertTrue([.tooSoon, .recentCarbs].contains(result.status))
            XCTAssertNil(risk.visibleResult(for: nil, at: now))
            XCTAssertNil(risk.visibleResult(for: last, at: now.addingTimeInterval(31)))
        }
        let gap = HomeCarbohydrateReview(context: try context(forecastReason: .historyGap),
                                        grams: nil, inputsAreCurrent: { true })
        XCTAssertNil(gap.visibleResult(for: gap.context.snapshot.glucose.last, at: now))
    }

    func testHomeHintCannotOutliveDelayedSensorReading() throws {
        let input = try context(glucoseAge: GlucoseForecastEngine.maximumGlucoseAge - 5)
        let review = HomeCarbohydrateReview(context: input, grams: 3, inputsAreCurrent: { true })
        XCTAssertEqual(review.expires, now.addingTimeInterval(5))
        XCTAssertNil(review.visibleGrams(for: input.snapshot.glucose.last, at: now.addingTimeInterval(5)))
    }

    func testWholeGramEstimateMeetsEveryPointWithoutChangingBaseForecast() throws {
        let input = try context()
        let before = input.forecast.points
        let result = CarbohydrateAdvice.evaluate(input, at: now)
        XCTAssertEqual(result.status, .estimated)
        XCTAssertEqual(result.grams, 3, "hand calculation: the +15 min point requires about 2.34 g")
        XCTAssertEqual(result.forecastMinimumMgdl, 72)
        XCTAssertEqual(result.forecastMinimumDate, now.addingTimeInterval(30 * 60))
        XCTAssertEqual(input.forecast.points, before)
        let grams = Double(try XCTUnwrap(result.grams))
        for point in before where point.date > now && point.date <= now.addingTimeInterval(30 * 60) {
            let absorbed = grams - TherapyCalculations.carbsRemaining(grams: grams,
                minutes: point.date.timeIntervalSince(now) / 60, duration: 30)
            XCTAssertGreaterThanOrEqual(point.glucoseMgdl + absorbed * 4, CarbohydrateAdvice.bufferMgdl)
        }
        let at15 = try XCTUnwrap(before.first { $0.date == now.addingTimeInterval(15 * 60) })
        let smallerAbsorption = 2 - TherapyCalculations.carbsRemaining(grams: 2, minutes: 15, duration: 30)
        XCTAssertLessThan(at15.glucoseMgdl + smallerAbsorption * 4, CarbohydrateAdvice.bufferMgdl,
            "a whole gram less must fail at the constraining point")
    }

    func testStableBelowWarningMarginDoesNotChasePersonalTarget() throws {
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(values: [76]), at: now).status, .noRisk)
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(values: [100]), at: now).status, .noRisk)
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(values: [76, 77, 78, 79, 80, 81, 82]),
            at: now).status, .noRisk)
    }

    func testCurrentLowWinsOverRecentCarbohydratesAndUnavailableForecast() throws {
        let input = try context(values: [65], treatments: [fastCarbs(minutesAgo: 2)],
            forecastReason: .historyGap)
        let result = CarbohydrateAdvice.evaluate(input, at: now)
        XCTAssertEqual(result.status, .currentLow)
        XCTAssertNil(result.grams)
        XCTAssertEqual(result.latestFastCarbs?.grams, 10)
    }

    func testNoEstimateWhenBufferIsCrossedBeforeModelledFoodEffect() throws {
        for values: [Double] in [[100, 78, 77, 76, 75, 74, 73], [100, 90, 78, 77, 76, 75, 74]] {
            let result = CarbohydrateAdvice.evaluate(try context(values: values), at: now)
            XCTAssertEqual(result.status, .tooSoon)
            XCTAssertNil(result.grams)
        }
    }

    func testFoodIsNotBackdatedToReferenceReading() throws {
        // At +15 from reference the hypothetical food is only ten minutes old.
        let result = CarbohydrateAdvice.evaluate(try context(glucoseAge: 5 * 60), at: now)
        XCTAssertEqual(result.status, .tooSoon)
        XCTAssertNil(result.grams)
    }

    func testTheWindowCoversThirtyMinutesFromNowNotFromOldCGM() throws {
        let input = try context(values: [100, 100, 100, 90, 90, 90, 90, 70], glucoseAge: 60)
        let result = CarbohydrateAdvice.evaluate(input, at: now)
        XCTAssertEqual(result.status, .noRisk, "at now+30 (+31 from reading), interpolation is 86")
        let later = try context(values: [100, 100, 100, 90, 90, 90, 80, 70], glucoseAge: 60)
        let laterResult = CarbohydrateAdvice.evaluate(later, at: now)
        XCTAssertEqual(laterResult.status, .estimated)
        XCTAssertEqual(laterResult.forecastMinimumDate, now.addingTimeInterval(30 * 60))
        XCTAssertEqual(laterResult.forecastMinimumMgdl, 78)
    }

    func testLargerRequirementAbstainsRatherThanClampingToFifteen() throws {
        let result = CarbohydrateAdvice.evaluate(try context(sensitivity: 5), at: now)
        XCTAssertEqual(result.status, .aboveModelLimit)
        XCTAssertNil(result.grams)
    }

    func testWholeGramRoundoffAndEstimatorLimitAreDistinguished() throws {
        let fraction = 1 - TherapyCalculations.carbsRemaining(grams: 1, minutes: 30, duration: 30)
        for grams in [3.0, 15.0] {
            let endpoint = CarbohydrateAdvice.bufferMgdl - grams * 4 * fraction
            let result = CarbohydrateAdvice.evaluate(try context(
                values: [100, 100, 100, 100, 100, 100, endpoint]), at: now)
            XCTAssertEqual(result.status, .estimated)
            XCTAssertEqual(result.grams, Int(grams))
        }
        let endpoint = CarbohydrateAdvice.bufferMgdl - 15.0001 * 4 * fraction
        let larger = CarbohydrateAdvice.evaluate(try context(
            values: [100, 100, 100, 100, 100, 100, endpoint]), at: now)
        XCTAssertEqual(larger.status, .aboveModelLimit)
        XCTAssertNil(larger.grams)
    }

    func testFastCarbohydratesPreventRepeatProposalUntilModelledWindowEnds() throws {
        let input = try context(treatments: [fastCarbs(minutesAgo: 39)])
        let result = CarbohydrateAdvice.evaluate(input, at: now)
        XCTAssertEqual(result.status, .recentCarbs)
        XCTAssertNil(result.grams)
        XCTAssertEqual(result.latestFastCarbs?.stableIdentity, "local.fast.1")
        XCTAssertEqual(result.latestFastCarbs?.date, now.addingTimeInterval(-39 * 60))
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(treatments: [fastCarbs(minutesAgo: 40)]),
            at: now).status, .estimated)
        let worsening = try context(values: [100, 78, 77, 76, 75, 74, 73],
            treatments: [fastCarbs(minutesAgo: 2)])
        XCTAssertEqual(CarbohydrateAdvice.evaluate(worsening, at: now).status, .tooSoon,
            "recent food must not hide that the buffer is crossed before modeled new food can act")
    }

    func testDeletedOrFutureFoodDoesNotCreateRepeatEvidence() throws {
        let result = CarbohydrateAdvice.evaluate(try context(treatments: [
            fastCarbs(minutesAgo: 5, deleted: true), fastCarbs(minutesAgo: -10)]), at: now)
        XCTAssertEqual(result.status, .estimated)
        XCTAssertNil(result.latestFastCarbs)
    }

    func testChangedTreatmentsAfterReferenceRequireNewMeasurement() throws {
        let result = CarbohydrateAdvice.evaluate(try context(treatments: [fastCarbs(minutesAgo: 1)],
            glucoseAge: 120), at: now)
        XCTAssertEqual(result.status, .missingData)
        XCTAssertNil(result.grams)
    }

    func testManualAndExplicitlyUntrendedCGMAreNeverAutomaticallyEstimated() throws {
        let modes: [PenDoseGlucoseInput] = [.manual(valueMgdl: 100, measuredAt: now),
            .confirmedStale(valueMgdl: 100, measuredAt: now, sensorID: "sensor-a")]
        for mode in modes {
            let result = CarbohydrateAdvice.evaluate(try context(glucoseInput: mode), at: now)
            XCTAssertEqual(result.status, .manualGlucose)
            XCTAssertNil(result.grams)
        }
    }

    func testSnapshotAndResultExpireEvenWithSameFreshCGM() throws {
        let input = try context()
        XCTAssertEqual(CarbohydrateAdvice.evaluate(input, at: now.addingTimeInterval(31)).status, .missingData)
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(computedAt: now.addingTimeInterval(-31)),
            at: now).status, .missingData)
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(computedAt: now.addingTimeInterval(1)),
            at: now).status, .missingData)
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(glucoseAge: 331), at: now).status, .missingData)
    }

    func testMismatchedSensorAnchorOrUnavailableForecastCannotEstimate() throws {
        let inputs = [try context(forecastSensor: "sensor-b"), try context(sensor: nil),
            try context(forecastReferenceShift: 1), try context(forecastReason: .historyGap),
            try context(source: ""), try context(omitForecastMinute: 10)]
        for input in inputs {
            let result = CarbohydrateAdvice.evaluate(input, at: now)
            XCTAssertEqual(result.status, .missingData)
            XCTAssertNil(result.grams)
        }
    }

    func testInvalidParametersAndForecastValuesAreNotConvertedToZero() throws {
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(sensitivity: nil), at: now).status, .missingData)
        XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(ratio: nil), at: now).status, .missingData)
        for sensitivity in [Double.nan, .infinity, 0, -1] {
            XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(sensitivity: sensitivity), at: now).status,
                .missingData)
        }
        for ratio in [Double.nan, .infinity, 0, -1] {
            XCTAssertEqual(CarbohydrateAdvice.evaluate(try context(ratio: ratio), at: now).status, .missingData)
        }
        for value in [Double.nan, .infinity, 19, 601] {
            let result = CarbohydrateAdvice.evaluate(try context(values: [100, 100, 100, value]), at: now)
            XCTAssertEqual(result.status, .missingData, "Invalid forecast glucose: \(value)")
            XCTAssertNil(result.grams)
        }
    }

    func testEquivalentGlucoseUnitsGiveIdenticalEstimate() throws {
        let mgdlSensitivity = 40.0
        let mmolSensitivity = mgdlSensitivity * ConstantsBloodGlucose.mgDlToMmoll
        let mgdl = CarbohydrateAdvice.evaluate(try context(sensitivity: mgdlSensitivity), at: now)
        let converted = CarbohydrateAdvice.evaluate(try context(
            sensitivity: mmolSensitivity / ConstantsBloodGlucose.mgDlToMmoll), at: now)
        XCTAssertEqual(mgdl.grams, converted.grams)
        XCTAssertEqual(mgdl.status, converted.status)
    }

    func testRealEngineWithExistingInsulinAndCarbsIsUnmodifiedAndNotCountedTwice() throws {
        let bolus = TherapyTreatment(date: now.addingTimeInterval(-60 * 60), amount: 8, isIOB: true)
        let meal = TherapyTreatment(date: now.addingTimeInterval(-45 * 60), amount: 4, isIOB: false,
            carbohydrateDurationMinutes: 240)
        let basic = try context(values: [110], treatments: [bolus, meal])
        let engineInput = GlucoseForecastInput(glucose: basic.snapshot.glucose,
            treatments: basic.snapshot.treatments, settings: basic.snapshot.therapySettings,
            sensitivityMgdlPerUnit: 40, carbohydrateRatioGramsPerUnit: 10,
            horizonMinutes: 60, now: now)
        let predicted = GlucoseForecastEngine.predict(engineInput)
        XCTAssertNil(predicted.reason)
        let forecast = GlucoseForecastResult(points: predicted.points,
            referenceDate: predicted.referenceDate, reason: predicted.reason, referenceSensorID: "sensor-a")
        let input = CarbohydrateAdviceContext(snapshot: basic.snapshot, forecast: forecast,
            glucoseInput: .currentCGM, sensitivityMgdlPerUnit: 40,
            carbohydrateRatioGramsPerUnit: 10, computedAt: now)
        let result = CarbohydrateAdvice.evaluate(input, at: now)
        XCTAssertEqual(result.status, .estimated)
        let grams = Double(try XCTUnwrap(result.grams))
        let conditional = try XCTUnwrap(GlucoseForecastEngine.conditionalPlannedCarbohydratePoints(
            base: forecast, planned: [TherapyTreatment(date: now, amount: grams, isIOB: false,
                carbohydrateDurationMinutes: 30)], sensitivityMgdlPerUnit: 40,
            carbohydrateRatioGramsPerUnit: 10, settings: basic.snapshot.therapySettings))
        XCTAssertTrue(conditional.filter { $0.date <= now.addingTimeInterval(30 * 60) }
            .allSatisfy { $0.glucoseMgdl >= CarbohydrateAdvice.bufferMgdl })
        XCTAssertEqual(GlucoseForecastEngine.predict(engineInput).points, predicted.points)
        XCTAssertEqual(input.snapshot.iobUnits, basic.snapshot.iobUnits)
        XCTAssertEqual(input.snapshot.cobGrams, basic.snapshot.cobGrams)
    }

    func testResultCanBeRecordedWithoutChangingItsImmutableEvidence() throws {
        let result = CarbohydrateAdvice.evaluate(try context(), at: now)
        let data = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(CarbohydrateAdviceResult.self, from: data)
        XCTAssertEqual(decoded, result)
    }
}

/// The check follows the stored intake, never the prevention estimator or
/// a sensor's predicted time of recovery. No system notifications in tests.
final class LowFollowUpStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor private func fixture() -> (CoreDataManager, LowFollowUpStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName),
                LowFollowUpStore(directory: directory, schedules: false), directory)
    }

    @MainActor @discardableResult
    private func fast(_ data: CoreDataManager, minutesAgo: Double, rescue: Bool = true,
                      watch: Bool = false) -> TreatmentEntry {
        let date = now.addingTimeInterval(-minutesAgo * 60)
        let entry = TreatmentEntry(date: date, value: 14, treatmentType: .Carbs, nightscoutEventType: nil,
            enteredBy: "test", notes: rescue ? TherapyTreatment.rescueMarker : nil,
            nsManagedObjectContext: data.mainManagedObjectContext)
        if watch { entry.watchSourceUUID = UUID().uuidString }
        else { entry.localTreatmentUUID = UUID().uuidString }
        entry.createdAt = watch ? now : date
        entry.modifiedAt = entry.createdAt
        entry.mealKindRaw = TreatmentMealKind.fast.rawValue
        entry.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        return entry
    }

    @MainActor func testClarifyingExistingFastRowStartsOnlyFromDurableIntake() throws {
        let (data, store, _) = fixture()
        let entry = fast(data, minutesAgo: 5, rescue: false)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        let recent = try XCTUnwrap(store.recentFast)
        XCTAssertFalse(store.blocksSuggestion)
        XCTAssertTrue(store.editableFastEntry(for: recent, in: data) === entry)
        entry.notes = TherapyTreatment.rescueMarker
        entry.modifiedAt = now
        store.refresh(data, now: now)
        XCTAssertNil(store.pending)
        XCTAssertNil(store.editableFastEntry(for: recent, in: data))
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        let check = try XCTUnwrap(store.pending)
        XCTAssertEqual(check.grams, 14)
        XCTAssertEqual(check.takenAt, entry.date)
        XCTAssertEqual(check.dueAt, now.addingTimeInterval(600))
        XCTAssertTrue(store.editablePendingEntry(in: data) === entry)
        XCTAssertNil(store.recentFast)
        XCTAssertEqual(TreatmentEntryAccessor(coreDataManager: data).getLatestTreatments(howOld: nil).count, 1)
    }

    @MainActor func testEditorConfirmsTheExistingIntakeWithNoAmountOrIdentityChange() throws {
        let (data, store, folder) = fixture()
        let entry = fast(data, minutesAgo: 4, rescue: false)
        let taken = Date().addingTimeInterval(-240)
        entry.date = taken
        entry.createdAt = taken
        entry.modifiedAt = taken
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data)
        let prior = try XCTUnwrap(store.recentFast)
        let target = try XCTUnwrap(store.editableFastEntry(for: prior, in: data))
        let editor = TreatmentEditorViewModel(coreDataManager: data, treatmentToEdit: target,
                                             localSaveJournal: PenDoseLogJournal(directory: folder),
                                             mealMetadataStore: MealPlanMetadataStore(directory: folder))
        editor.forLowGlucose = true
        XCTAssertTrue(editor.isRescueEntry)
        XCTAssertTrue(editor.saveTreatment())
        store.refresh(data)
        XCTAssertEqual(store.pending?.id, prior.stableIdentity)
        XCTAssertEqual(store.pending?.grams, prior.grams)
        XCTAssertEqual(store.pending?.dueAt, taken.addingTimeInterval(900))
        XCTAssertNil(store.editableFastEntry(for: prior, in: data))
        XCTAssertEqual(try data.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).count, 1)
    }

    @MainActor func testOrdinarySnackDoesNotOwnPauseAndDeletedOrEditedIntakeReconciles() throws {
        let (data, store, folder) = fixture()
        let original = fast(data, minutesAgo: 5)
        let snack = fast(data, minutesAgo: 1, rescue: false)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        let id = try XCTUnwrap(store.pending?.id)
        XCTAssertEqual(store.recentFast?.date, snack.date)
        XCTAssertEqual(store.pending?.takenAt, original.date)
        original.date = now.addingTimeInterval(-120)
        original.modifiedAt = now
        XCTAssertTrue(data.saveChangesSynchronously())
        let restored = LowFollowUpStore(directory: folder, schedules: false)
        restored.refresh(data, now: now)
        XCTAssertEqual(restored.pending?.id, id)
        XCTAssertEqual(restored.pending?.dueAt, now.addingTimeInterval(780))
        original.treatmentdeleted = true
        XCTAssertTrue(data.saveChangesSynchronously())
        restored.refresh(data, now: now)
        XCTAssertNil(restored.pending)
        XCTAssertFalse(restored.blocksSuggestion)
    }

    @MainActor func testLatePhoneEntryUsesIntakeRatherThanDateOfRegistration() throws {
        let (data, store, _) = fixture()
        fast(data, minutesAgo: 600)
        let late = fast(data, minutesAgo: 55)
        late.createdAt = now
        late.modifiedAt = now
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        XCTAssertEqual(store.pending?.dueAt, now.addingTimeInterval(-40 * 60))
        XCTAssertEqual(store.pending?.id, "local:" + (try XCTUnwrap(late.localTreatmentUUID)))
    }

    @MainActor func testWatchSyncRetainsOriginalDeadlineWhileAncientUntrackedRowsStayInHistory() throws {
        let (data, store, directory) = fixture()
        fast(data, minutesAgo: 500)
        let late = fast(data, minutesAgo: 70, watch: true)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        XCTAssertEqual(store.pending?.id, "watch:" + (try XCTUnwrap(late.watchSourceUUID)))
        XCTAssertEqual(store.pending?.dueAt, now.addingTimeInterval(-55 * 60))
        let later = now.addingTimeInterval(3600)
        let restarted = LowFollowUpStore(directory: directory, schedules: false)
        restarted.refresh(data, now: later)
        XCTAssertEqual(restarted.pending, store.pending)
        XCTAssertTrue(restarted.blocksSuggestion)
        XCTAssertFalse(restarted.confirmCheck(measuredAt: now, glucoseMgdl: 100, now: later))
        XCTAssertFalse(restarted.confirmCheck(measuredAt: later.addingTimeInterval(1), glucoseMgdl: 100, now: later))
        XCTAssertFalse(restarted.confirmCheck(measuredAt: later, glucoseMgdl: 65, now: later))
        XCTAssertTrue(restarted.blocksSuggestion)
        let normal = later.addingTimeInterval(60)
        XCTAssertTrue(restarted.confirmCheck(measuredAt: normal, glucoseMgdl: 100, now: normal))
        let reopened = LowFollowUpStore(directory: directory, schedules: false)
        reopened.refresh(data, now: normal)
        XCTAssertFalse(reopened.blocksSuggestion)
    }

    @MainActor func testMultipleIntakesRequirePostDueReadingsAndDoNotResurrect() throws {
        let (data, store, directory) = fixture()
        fast(data, minutesAgo: 15)
        let second = fast(data, minutesAgo: 10)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        let original = try XCTUnwrap(store.pending)
        store.observeReading(measuredAt: now.addingTimeInterval(-1), glucoseMgdl: 100, now: now)
        XCTAssertEqual(store.pending, original)
        store.observeReading(measuredAt: now, glucoseMgdl: 100, now: now)
        XCTAssertEqual(store.pending?.takenAt, second.date)
        let due = now.addingTimeInterval(300)
        store.observeReading(measuredAt: due, glucoseMgdl: 100, now: due)
        XCTAssertFalse(store.blocksSuggestion)
        let restored = LowFollowUpStore(directory: directory, schedules: false)
        restored.refresh(data, now: due)
        XCTAssertNil(restored.pending)
        XCTAssertFalse(restored.unavailable)
    }

    @MainActor func testConflictingFreshSensorLowOnColdStartKeepsManualCheckPending() throws {
        let (data, store, directory) = fixture()
        fast(data, minutesAgo: 18)
        let finger = TreatmentEntry(date: now, value: 97, treatmentType: .BgCheck,
            nightscoutEventType: nil, enteredBy: "test", nsManagedObjectContext: data.mainManagedObjectContext)
        finger.localTreatmentUUID = UUID().uuidString
        finger.createdAt = now
        XCTAssertTrue(data.saveChangesSynchronously())
        store.observeReading(measuredAt: now, glucoseMgdl: 65, now: now)
        store.refresh(data, now: now)
        XCTAssertEqual(store.manualCheck?.valueMgdl, 97)
        XCTAssertNotNil(store.pending)
        let other = LowFollowUpStore(directory: directory, schedules: false)
        other.refresh(data, now: now.addingTimeInterval(1))
        XCTAssertNotNil(other.pending)
        let after = now.addingTimeInterval(360)
        other.refresh(data, now: after)
        XCTAssertNil(other.manualCheck)
        XCTAssertNotNil(other.pending)
        finger.date = after
        finger.modifiedAt = after
        XCTAssertTrue(data.saveChangesSynchronously())
        other.refresh(data, now: after)
        XCTAssertFalse(other.blocksSuggestion)
    }

    @MainActor func testAmbiguousRescueIdentityFailsClosed() throws {
        let (data, store, _) = fixture()
        let first = fast(data, minutesAgo: 15)
        fast(data, minutesAgo: 2).localTreatmentUUID = first.localTreatmentUUID
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        XCTAssertTrue(store.unavailable)
        XCTAssertTrue(store.blocksSuggestion)
    }
}

extension LowFollowUpStoreTests {
    @MainActor func testDifferentIDNearDuplicateRetainedAndNeedsReview() throws {
        let (data, store, _) = fixture()
        fast(data, minutesAgo: 3)
        let second = fast(data, minutesAgo: 3, watch: true)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        XCTAssertTrue(store.possibleDuplicate)
        XCTAssertEqual(TreatmentEntryAccessor(coreDataManager: data).getLatestTreatments(howOld: nil).count, 2)
        second.treatmentdeleted = true
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        XCTAssertFalse(store.possibleDuplicate)
        XCTAssertNotNil(store.pending)
    }

    @MainActor func testChangedTimeCommittedBeforeSensorObservationCannotBeSkipped() throws {
        let (data, store, _) = fixture()
        let meal = fast(data, minutesAgo: 16)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        meal.date = now.addingTimeInterval(-120)
        meal.modifiedAt = now
        XCTAssertTrue(data.saveChangesSynchronously())
        store.observeReading(measuredAt: now, glucoseMgdl: 100, now: now)
        XCTAssertEqual(store.pending?.dueAt, now.addingTimeInterval(780))
        XCTAssertTrue(store.blocksSuggestion)
    }
}

extension LowFollowUpStoreTests {
    @MainActor func testManualLowVetoesConflictingCGMThenFreshNewObservationCanResolve() throws {
        let (data, store, _) = fixture()
        fast(data, minutesAgo: 16)
        let finger = TreatmentEntry(date: now, value: 65, treatmentType: .BgCheck,
            nightscoutEventType: nil, enteredBy: "test", nsManagedObjectContext: data.mainManagedObjectContext)
        finger.localTreatmentUUID = UUID().uuidString
        finger.createdAt = now
        XCTAssertTrue(data.saveChangesSynchronously())
        store.observeReading(measuredAt: now, glucoseMgdl: 99, now: now)
        store.refresh(data, now: now)
        XCTAssertNotNil(store.pending)
        let soon = now.addingTimeInterval(60)
        store.observeReading(measuredAt: soon, glucoseMgdl: 100, now: soon)
        XCTAssertTrue(store.blocksSuggestion)
        let later = now.addingTimeInterval(360)
        store.observeReading(measuredAt: later, glucoseMgdl: 100, now: later)
        XCTAssertFalse(store.blocksSuggestion)
    }

    @MainActor func testCorruptLedgerDoesNotSilentlyReleaseFollowup() throws {
        let (data, store, directory) = fixture()
        fast(data, minutesAgo: 7)
        XCTAssertTrue(data.saveChangesSynchronously())
        store.refresh(data, now: now)
        XCTAssertNotNil(store.pending)
        let file = directory.appendingPathComponent("PenDose/low-checks.json")
        try Data([0, 7]).write(to: file)
        let restored = LowFollowUpStore(directory: directory, schedules: false)
        restored.refresh(data, now: now)
        XCTAssertTrue(restored.unavailable)
        XCTAssertTrue(restored.blocksSuggestion)
        XCTAssertEqual(try Data(contentsOf: file), Data([0, 7]))
    }
}

final class LowEpisodeHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(_ minute: Int, sensor: String = "one") -> LowEpisodeHistory.Point {
        let value: Double
        switch minute {
        case -5: value = 75
        case 0, 5, 10, 35: value = 62
        case 15: value = CarbohydrateAdvice.currentLowMgdl
        default: value = 91
        }
        return .init(date: start.addingTimeInterval(Double(minute) * 60), mgdl: value, sensor: sensor)
    }

    private func course(points: [LowEpisodeHistory.Point]? = nil, carbs: Bool = false,
                        insulin: Bool = false, minutes: Int = 60) -> LowEpisodeHistory {
        LowEpisodeHistory.evaluate(date: start, grams: 12, now: start.addingTimeInterval(Double(minutes) * 60),
            points: points ?? stride(from: -5, through: 60, by: 5).map { sample($0) },
            iob: nil, walks: [], extraCarbs: carbs, extraInsulin: insulin)
    }

    func testCountsOnlyObservedCrossingsAndRetainsHistoricalDirection() {
        let result = course()
        XCTAssertTrue(result.usable)
        XCTAssertEqual(result.startMgdl, 62)
        XCTAssertEqual(result.trend, .lower)
        XCTAssertEqual(result.firstAbove, start.addingTimeInterval(15 * 60))
        XCTAssertEqual(result.renewedLow, start.addingTimeInterval(35 * 60))
        XCTAssertNil(result.iob)
    }

    func testMissingAndMixedSensorReadingsCannotBecomeRecoveryEvidence() {
        let full = stride(from: -5, through: 60, by: 5).map { sample($0) }
        let incomplete = course(points: full.filter { $0.date != start.addingTimeInterval(600) })
        XCTAssertTrue(incomplete.gap)
        XCTAssertNil(incomplete.firstAbove)
        XCTAssertFalse(incomplete.usable)
        XCTAssertTrue(course(points: full + [sample(25, sensor: "other")]).gap)
        XCTAssertFalse(course(points: []).usable)
        XCTAssertFalse(course(points: Array(full.dropFirst())).usable)
    }

    func testExcludesExtraTreatmentsAndUnfinishedWindowsFromComparisons() {
        XCTAssertFalse(course(carbs: true).usable)
        XCTAssertFalse(course(insulin: true).usable)
        let ongoing = course(minutes: 9)
        XCTAssertFalse(ongoing.usable)
        XCTAssertTrue(ongoing.ongoing)
        XCTAssertNil(ongoing.firstAbove)
    }

    func testGroupsAdditionalRescuesInsideTheSameWindowAndCapsRecentHistory() {
        let later = start.addingTimeInterval(3601)
        XCTAssertEqual(LowEpisodeHistory.anchors([later, start.addingTimeInterval(3600), start, start]),
                       [later, start])
        let many = (0..<18).map { start.addingTimeInterval(Double($0) * 7200) }
        XCTAssertEqual(LowEpisodeHistory.anchors(many), Array(many.suffix(12).reversed()))
    }

    @MainActor func testReadsOnlySavedLocalMarkedIntakesAndKeepsWalkAndBolusContext() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let now = start.addingTimeInterval(7200)
        let walk = DateInterval(start: start.addingTimeInterval(-1200), duration: 900)
        let rows: [(TreatmentType, Double, Bool)] = [
            (.Insulin, -1500, false), (.Carbs, 0, true), (.Carbs, 800, true), (.Insulin, 1300, false),
            (.Carbs, 4700, false)
        ]
        for (type, offset, marked) in rows {
            let when = start.addingTimeInterval(offset)
            let row = TreatmentEntry(date: when, value: 2, treatmentType: type, nightscoutEventType: nil,
                enteredBy: "test", notes: marked ? TherapyTreatment.rescueMarker : nil,
                nsManagedObjectContext: core.mainManagedObjectContext)
            row.localTreatmentUUID = UUID().uuidString
            row.createdAt = when
            if type == .Carbs {
                row.mealKindRaw = TreatmentMealKind.fast.rawValue
                row.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
            }
        }
        let unsaved = try await LowEpisodeHistory.load(core: core, now: now, walks: [walk])
        XCTAssertTrue(unsaved.isEmpty)
        XCTAssertTrue(core.saveChangesSynchronously())
        let result = try await LowEpisodeHistory.load(core: core, now: now, walks: [walk])
        XCTAssertEqual(result.count, 1)
        let first = try XCTUnwrap(result.first)
        XCTAssertEqual(first.date, start)
        XCTAssertTrue(first.walking)
        XCTAssertTrue(first.extraCarbs)
        XCTAssertTrue(first.extraInsulin)
        XCTAssertTrue(first.gap)
        XCTAssertGreaterThan(try XCTUnwrap(first.iob), 0)
        XCTAssertFalse(core.mainManagedObjectContext.hasChanges)
    }
}

extension LowEpisodeHistoryTests {
    func testResemblanceUsesOnlyEarlierComparableCasesAndNeverAssumesMissingIOBIsZero() {
        let baseline = course()
        let date = start.addingTimeInterval(7200)
        let samples = stride(from: -5, through: 60, by: 5).map { offset -> LowEpisodeHistory.Point in
            let original = sample(offset)
            return .init(date: original.date.addingTimeInterval(7200), mgdl: original.mgdl, sensor: "next")
        }
        func recent(_ iob: Double?, grams: Double = 12) -> LowEpisodeHistory {
            LowEpisodeHistory.evaluate(date: date, grams: grams, now: date.addingTimeInterval(3600),
                points: samples, iob: iob, walks: [], extraCarbs: false, extraInsulin: false)
        }
        XCTAssertTrue(baseline.resembles(recent(nil)))
        XCTAssertFalse(baseline.resembles(baseline))
        XCTAssertFalse(baseline.resembles(recent(0)))
        XCTAssertFalse(baseline.resembles(recent(nil, grams: 40)))
        XCTAssertFalse(course(carbs: true).resembles(recent(nil)))
    }
}
