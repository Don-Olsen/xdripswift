import XCTest
import SwiftUI
@testable import xdrip

/// Synthetic calculator/editor flows. No HealthKit access or physical-device claims.
@MainActor final class CarbohydrateAdviceIntegrationTests: XCTestCase {
    @MainActor private final class Fixture {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "CarbohydrateAdviceIntegrationTests." + UUID().uuidString
        let forecastDefaults: UserDefaults
        let evidence: CarbohydrateAdviceJournal
        let penLog: GlucoseForecastLog
        let saveJournal: PenDoseLogJournal
        let metadata: MealPlanMetadataStore
        let profile: PenDoseProfile
        let keys = [TreatmentSourceCutover.defaultsKey, TreatmentSourceCutover.restoreRequiresSourceSetupKey,
                    "therapyDataSourceType", "nightscoutEnabled", "bloodGlucoseUnitIsMgDl",
                    "healthTherapyImport.v1.insulin.enabled", "healthTherapyImport.v1.carbohydrates.enabled",
                    "timeStampLatestNightscoutSyncRequest", "nightscoutSyncRequired"]
        let previous: [Any?]

        init() throws {
            previous = keys.map { UserDefaults.standard.object(forKey: $0) }
            forecastDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            forecastDefaults.glucoseForecastManualSensitivityMgdlPerUnit = 40
            forecastDefaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
            evidence = CarbohydrateAdviceJournal(directory: directory.appendingPathComponent("evidence"))
            penLog = GlucoseForecastLog(directory: directory.appendingPathComponent("forecast"))
            saveJournal = PenDoseLogJournal(directory: directory.appendingPathComponent("journal"))
            metadata = MealPlanMetadataStore(directory: directory.appendingPathComponent("metadata"))
            var confirmed = PenDoseProfile.prefilledUnconfirmed
            XCTAssertTrue(confirmed.confirm()); profile = confirmed
            let defaults = UserDefaults.standard
            defaults.therapyDataSourceType = .none
            defaults.nightscoutEnabled = false
            defaults.bloodGlucoseUnitIsMgDl = true
            defaults.set(false, forKey: "healthTherapyImport.v1.insulin.enabled")
            defaults.set(false, forKey: "healthTherapyImport.v1.carbohydrates.enabled")
            defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
            defaults.removeObject(forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
            XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: Date().addingTimeInterval(-86400),
                insulinSourceBundleID: "synthetic.old.insulin", carbohydrateSourceBundleID: "synthetic.old.carbs")))
        }
        func cleanup() {
            penLog.waitUntilIdle()
            evidence.waitUntilIdle()
            for (key, value) in zip(keys, previous) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
            forecastDefaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func calculator(enabled: Bool = true,
                        provider: ((Date, Bool) async -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason>)? = nil)
            -> PenDoseCalculatorViewModel {
            PenDoseCalculatorViewModel(coreDataManager: core, glucoseStore: ManualDoseGlucoseStore(directory: directory),
                logJournal: saveJournal,
                metadataStore: metadata, profileProvider: { self.profile },
                sourceReadyOverride: { true },
                snapshotProvider: provider ?? { date, _ in Self.snapshot(at: date) },
                automaticallyFillMealDose: true, enablesCarbohydrateAdvice: enabled,
                penObservationLog: penLog,
                carbohydrateAdviceJournal: evidence, forecastDefaults: forecastDefaults)
        }
        static func snapshot(at now: Date, glucose: Double = 97, insulin: Double = 3.8,
                             revision: Int = 1, additionalCarbs: Double = 0) -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason> {
            // Existing deterministic engine yields a modest 30-minute fall while
            // remaining within its bounds for the full two-hour safety forecast.
            let samples = stride(from: -30, through: 0, by: 5).map {
                GlucoseForecastSample(date: now.addingTimeInterval(Double($0) * 60),
                                      glucoseMgdl: glucose, sensorID: "synthetic-sensor")
            }
            var treatments = [TherapyTreatment(date: now.addingTimeInterval(-3600), amount: insulin, isIOB: true)]
            if additionalCarbs > 0 {
                treatments.append(TherapyTreatment(date: now.addingTimeInterval(-60), amount: additionalCarbs,
                    isIOB: false, carbohydrateDurationMinutes: TreatmentMealKind.fast.durationMinutes))
            }
            return PenDoseInputSnapshot.make(capturedAt: now, glucose: samples,
                treatments: treatments,
                therapySettings: TherapyModelSettings(), treatmentRevision: revision,
                sourceSignature: "synthetic-local-source")
        }
        func editor(_ request: CarbohydrateAdviceEditorRequest,
                    saveOverride: (() -> Bool)? = nil) -> TreatmentEditorViewModel {
            TreatmentEditorViewModel(coreDataManager: core, treatmentToEdit: nil, initialType: .Carbs,
                quickCarbohydrateGrams: request.grams, localSaveJournal: saveJournal,
                localSaveOverride: saveOverride, mealMetadataStore: metadata,
                carbohydrateAdviceEvidence: request.evidence, carbohydrateAdviceJournal: evidence)
        }
        var treatments: [TreatmentEntry] {
            TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil)
        }
        func observations() throws -> [PenDoseObservation] {
            penLog.waitUntilIdle()
            let folder = directory.appendingPathComponent("forecast")
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            let decoder = GlucoseForecastLogSnapshot.decoder()
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasSuffix(".pen.jsonl") }
                .flatMap { url in
                    try Data(contentsOf: url).split(separator: 10).map {
                        try decoder.decode(PenDoseObservation.self, from: Data($0))
                    }
                }
        }

        func calculatorWithFreshCGM() -> PenDoseCalculatorViewModel {
            let anchor = Date().addingTimeInterval(-180)
            let samples = stride(from: -35, through: 0, by: 5).map { minute in
                GlucoseForecastSample(date: anchor.addingTimeInterval(Double(minute) * 60),
                    glucoseMgdl: 150, sensorID: "pen-test-sensor")
            }
            return calculator { now, _ in
                PenDoseInputSnapshot.make(capturedAt: now, glucose: samples, treatments: [],
                    therapySettings: TherapyModelSettings(defaults: self.forecastDefaults),
                    treatmentRevision: TherapyMetricsManager.shared.treatmentChangeRevision,
                    sourceSignature: GlucoseForecastDataAdapter.presentationInputSignature(
                        horizonMinutes: 120, defaults: self.forecastDefaults))
            }
        }

        func records() async throws -> [CarbohydrateAdviceEvidence] {
            try await evidence.records(from: Date().addingTimeInterval(-86400),
                                       to: Date().addingTimeInterval(86400))
        }
    }

    private func logPizza(in fixture: Fixture, at date: Date, operation: PenDoseLogOperation) throws {
        _ = try PenDoseTreatmentLogger.log(coreDataManager: fixture.core, insulinUnits: 4,
            carbohydrateGrams: 60, mealKind: .slow, plannedDate: nil, operation: operation, now: date,
            journal: fixture.saveJournal, penSettings: fixture.profile.settings,
            pizzaSettings: .init(isEnabled: true, percentageNow: 70, reminderMinutes: 90),
            metadataStore: fixture.metadata, considerMealQuiet: { _, _, _, _, _ in }).get()
    }

    /// The production snapshot requires the real clock. Replay each phase ending at the
    /// simulator's present, preserving the intervals and the snack actually saved at 18:45.
    func testPizzaSnackDraftAndFreshReminderWithAndWithoutLoggedInsulin() async throws {
        let defaults = UserDefaults.standard
        let keys = ["isMaster", "localInsulinPeak", "localCarbDuration"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.isMaster = true
        defaults.set(75.0, forKey: "localInsulinPeak")
        defaults.set(240.0, forKey: "localCarbDuration")
        var profile = PenDoseProfile(settings: .init(carbohydrateRatios: [.init(startMinute: 0, value: 10)],
            targetsMmol: [.init(startMinute: 0, value: 6.8)], correctionMmolPerUnit: 2,
            penStepUnits: 0.5, maximumSuggestionUnits: 25))
        XCTAssertTrue(profile.confirm(at: Date().addingTimeInterval(-86400)))
        var reminderSuggestions = [Double]()
        for logInsulin in [false, true] {
            let pizza = PenDoseLogOperation()
            defer { PizzaSplitReminder.cancel(uuid: pizza.mealUUID) }
            var snackGrams = 0.0, snackUnits = 0.0
            var snack = PenDoseLogOperation()
            for phase in [45, 90] {
                let anchor = Date().addingTimeInterval(-2)
                let fixture = try Fixture()
                defer { fixture.cleanup() }
                let factor = PenBolusCalculator.mgdlPerMmol
                fixture.forecastDefaults.glucoseForecastManualSensitivityMgdlPerUnit = 2 * factor
                fixture.forecastDefaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
                let mealAt = anchor.addingTimeInterval(-Double(phase) * 60)
                let due = mealAt.addingTimeInterval(90 * 60)
                try logPizza(in: fixture, at: mealAt, operation: pizza)
                let saved = try XCTUnwrap(try fixture.metadata.metadata(for: pizza.mealUUID))
                XCTAssertEqual(saved.pizzaReminderAt, due)
                if phase == 90 {
                    _ = try PenDoseTreatmentLogger.log(coreDataManager: fixture.core, insulinUnits: snackUnits,
                        carbohydrateGrams: snackGrams, mealKind: .normal, plannedDate: nil, operation: snack,
                        now: mealAt.addingTimeInterval(45 * 60), journal: fixture.saveJournal,
                        penSettings: profile.settings, metadataStore: fixture.metadata,
                        considerMealQuiet: { _, _, _, _, _ in }).get()
                }
                let sensor = Sensor(startDate: mealAt.addingTimeInterval(-7200),
                    nsManagedObjectContext: fixture.core.mainManagedObjectContext)
                for minute in stride(from: -60, through: phase, by: 5) {
                    let mmol = 6.8 + Double(max(0, min(minute, 45))) * 0.02 + Double(max(0, minute - 45)) * 0.01
                    let reading = BgReading(timeStamp: mealAt.addingTimeInterval(Double(minute) * 60),
                        sensor: sensor, calibration: nil, rawData: mmol * factor, deviceName: "Synthetic",
                        nsManagedObjectContext: fixture.core.mainManagedObjectContext)
                    reading.calculatedValue = mmol * factor
                }
                XCTAssertTrue(fixture.core.saveChangesSynchronously())
                let manager = TherapyMetricsManager()
                manager.configure(coreDataManager: fixture.core, externalStatus: { nil })
                var reminderUUID: String?
                if phase == 90 {
                    let request = try XCTUnwrap(PizzaSplitReminder.request(uuid: pizza.mealUUID, at: due, now: mealAt))
                    let uuid = try XCTUnwrap(PizzaSplitReminder.tappedUUID(from: request))
                    guard case .pizza(let destination) = MealPlanReminderCoordinator.openDestination(
                        coreDataManager: fixture.core, uuid: uuid, pizza: true) else {
                        return XCTFail("The confirmed pizza must open its calculator")
                    }
                    reminderUUID = destination
                }
                @MainActor func newCalculator() -> PenDoseCalculatorViewModel {
                    PenDoseCalculatorViewModel(coreDataManager: fixture.core,
                        reminderMealUUID: reminderUUID, logJournal: fixture.saveJournal, metadataStore: fixture.metadata,
                        profileProvider: { profile }, sourceReadyOverride: { true },
                        snapshotProvider: { _, _ in await manager.penDoseSnapshot(at: anchor) },
                        automaticallyFillMealDose: true, forecastDefaults: fixture.forecastDefaults)
                }
                let calculator = newCalculator()
                calculator.start()
                defer { calculator.stop() }
                if phase == 45 {
                    await calculator.calculate()
                    XCTAssertTrue(calculator.showsCombinedInsulinSuggestion)
                    XCTAssertEqual(calculator.suggestedUnits, 2)
                    XCTAssertEqual(calculator.insulinToLogText, "")
                    if logInsulin {
                        XCTAssertTrue(calculator.useFavoriteMeal(.init(name: "Snack", grams: 20, kind: .normal)))
                        XCTAssertEqual(calculator.carbohydratesText, "20")
                    }
                    calculator.carbohydratesText = "15"
                    await calculator.calculate()
                    let details = try XCTUnwrap(calculator.calculationDetails)
                    XCTAssertEqual(details.newCarbsGrams, 15)
                    XCTAssertEqual(details.cobGrams, try XCTUnwrap(details.calculation.cobEvidence).usedGrams)
                    XCTAssertLessThan(details.cobGrams, details.curveCOBGrams)
                    XCTAssertEqual(calculator.suggestedUnits, 3.5)
                    XCTAssertEqual(calculator.insulinToLogText, "")
                    XCTAssertEqual(fixture.treatments.count, 2)
                    XCTAssertEqual(try fixture.metadata.allMetadata().count, 1)
                    if logInsulin {
                        let preview = newCalculator()
                        preview.carbohydratesText = "15"
                        try await attachCombinedSuggestion(preview, core: fixture.core)
                        calculator.copySuggestion()
                        XCTAssertEqual(calculator.insulinToLogText, PenDoseDisplayFormatter.insulinInput(3.5))
                    }
                    _ = calculator.requestLog()
                    let draft = try XCTUnwrap(calculator.confirmationDraft)
                    snack = draft.operation
                    let committed = await calculator.confirmLog()
                    XCTAssertTrue(committed)
                    let carbs = fixture.treatments.filter { $0.localTreatmentUUID == snack.mealUUID }
                    let insulin = fixture.treatments.filter { $0.localTreatmentUUID == snack.bolusUUID }
                    XCTAssertEqual(carbs.map(\.value), [15])
                    XCTAssertEqual(insulin.map(\.value), logInsulin ? [3.5] : [])
                    XCTAssertEqual(fixture.treatments.count, logInsulin ? 4 : 3)
                    snackGrams = try XCTUnwrap(carbs.first).value
                    snackUnits = insulin.first?.value ?? 0
                } else {
                    calculator.carbohydratesText = "15" // Even a stale draft cannot become new food on a reminder.
                    await calculator.calculate()
                    let details = try XCTUnwrap(calculator.calculationDetails)
                    XCTAssertEqual(details.newCarbsGrams, 0)
                    XCTAssertEqual(try XCTUnwrap(details.glucoseMgdl) / factor, 8.15, accuracy: 0.001)
                    let expectedIOB = TherapyCalculations.insulinRemaining(units: 4, minutes: 90, duration: 600, peak: 75)
                        + TherapyCalculations.insulinRemaining(units: snackUnits, minutes: 45, duration: 600, peak: 75)
                    XCTAssertEqual(details.iobUnits, expectedIOB, accuracy: 0.00001)
                    let expectedCOB = TherapyCalculations.carbsRemaining(grams: 60, minutes: 90, duration: 300)
                        + TherapyCalculations.carbsRemaining(grams: snackGrams, minutes: 45, duration: 240)
                    XCTAssertEqual(details.curveCOBGrams, expectedCOB, accuracy: 0.00001)
                    XCTAssertEqual(calculator.insulinToLogText, "")
                    XCTAssertEqual(fixture.treatments.count, logInsulin ? 4 : 3)
                    reminderSuggestions.append(try XCTUnwrap(calculator.suggestedUnits))
                }
            }
        }
        XCTAssertEqual(reminderSuggestions.count, 2)
        XCTAssertLessThan(try XCTUnwrap(reminderSuggestions.last), try XCTUnwrap(reminderSuggestions.first))
    }

    func testPendingPizzaChecksPersistedMealAndEndOfInterval() throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let date = Date().addingTimeInterval(-45 * 60)
        let due = date.addingTimeInterval(90 * 60)
        let operation = PenDoseLogOperation()
        defer { PizzaSplitReminder.cancel(uuid: operation.mealUUID) }
        try logPizza(in: fixture, at: date, operation: operation)
        // Simulate reopening the app with a fresh metadata-store instance.
        let store = MealPlanMetadataStore(directory: fixture.directory.appendingPathComponent("metadata"))
        @MainActor func pending(_ now: Date) throws -> Bool {
            try MealPlanReminderCoordinator.pendingPizzaUntil(coreDataManager: fixture.core, store: store, now: now) != nil
        }
        XCTAssertTrue(try pending(due.addingTimeInterval(-1)))
        XCTAssertFalse(try pending(due))
        let meal = try XCTUnwrap(fixture.treatments.first { $0.localTreatmentUUID == operation.mealUUID })
        meal.mealKindRaw = TreatmentMealKind.normal.rawValue
        XCTAssertTrue(fixture.core.saveChangesSynchronously())
        XCTAssertFalse(try pending(Date()))
        meal.mealKindRaw = TreatmentMealKind.slow.rawValue
        meal.plannedMealStateRaw = TreatmentMealState.cancelled.rawValue
        XCTAssertTrue(fixture.core.saveChangesSynchronously())
        XCTAssertFalse(try pending(Date()))
        meal.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        meal.treatmentdeleted = true
        XCTAssertTrue(fixture.core.saveChangesSynchronously())
        XCTAssertFalse(try pending(Date()))
    }

    func testUnreadablePizzaMetadataKeepsInsulinEditableAndEmpty() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let directory = fixture.directory.appendingPathComponent("corrupt-meta")
        let store = MealPlanMetadataStore(directory: directory)
        let plans = directory.appendingPathComponent("PenDose/MealPlans")
        try FileManager.default.createDirectory(at: plans, withIntermediateDirectories: true)
        try Data([0xff]).write(to: plans.appendingPathComponent(UUID().uuidString + ".json"))
        XCTAssertThrowsError(try MealPlanReminderCoordinator.pendingPizzaUntil(
            coreDataManager: fixture.core, store: store, now: Date()))
        let calculator = PenDoseCalculatorViewModel(coreDataManager: fixture.core, logJournal: fixture.saveJournal,
            metadataStore: store, profileProvider: { fixture.profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in Fixture.snapshot(at: date, glucose: 180) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.forecastDefaults)
        calculator.start(); defer { calculator.stop() }
        calculator.carbohydratesText = "15"
        await calculator.calculate()
        XCTAssertNotNil(calculator.suggestedUnits)
        XCTAssertFalse(calculator.showsCombinedInsulinSuggestion)
        XCTAssertEqual(calculator.insulinToLogText, "")
        calculator.insulinToLogText = "1"
        await calculator.calculate()
        XCTAssertEqual(calculator.insulinToLogText, "1")
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testOpenSnackNeverAutoFillsOnRefreshExpiryOrManualEdit() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let operation = PenDoseLogOperation()
        defer { PizzaSplitReminder.cancel(uuid: operation.mealUUID) }
        try logPizza(in: fixture, at: Date().addingTimeInterval(-45 * 60), operation: operation)
        let safeSnapshot = { (date: Date, _: Bool) in Fixture.snapshot(at: date, glucose: 216) }
        let calculator = fixture.calculator(enabled: false, provider: safeSnapshot)
        calculator.start(); defer { calculator.stop() }
        calculator.carbohydratesText = "15"
        await calculator.calculate()
        XCTAssertTrue(calculator.showsCombinedInsulinSuggestion)
        XCTAssertNotNil(calculator.suggestedUnits)
        XCTAssertEqual(calculator.insulinToLogText, "")
        let saved = try XCTUnwrap(try fixture.metadata.metadata(for: operation.mealUUID))
        var expired = saved
        expired.pizzaReminderAt = Date().addingTimeInterval(-1)
        try fixture.metadata.replace(expired)
        calculator.refreshClock(now: Date().addingTimeInterval(60))
        calculator.scenarioReadingsDidChange()
        await calculator.calculate()
        XCTAssertEqual(calculator.insulinToLogText, "")
        calculator.insulinToLogText = "1"
        calculator.carbohydratesText = "16"
        await calculator.calculate()
        XCTAssertEqual(calculator.insulinToLogText, "1")
        let reopened = fixture.calculator(enabled: false, provider: safeSnapshot)
        reopened.start(); defer { reopened.stop() }
        reopened.carbohydratesText = "16"
        await reopened.calculate()
        XCTAssertFalse(reopened.showsCombinedInsulinSuggestion)
        let suggestion = try XCTUnwrap(reopened.suggestedUnits)
        XCTAssertEqual(reopened.insulinToLogText, PenDoseDisplayFormatter.insulinInput(suggestion))
    }

    func testManualSelectionKeepsOriginalMeasurementAndNewMeasurementStartsEmpty() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = fixture.calculator()
        let original = Date().addingTimeInterval(-1200)
        vm.selectManual()
        vm.manualGlucoseText = "140"
        vm.manualGlucoseDate = original
        await vm.calculate()
        let store = ManualDoseGlucoseStore(directory: fixture.directory)
        let saved = await store.load()
        XCTAssertEqual(saved?.measuredAt, original)
        vm.selectCurrentCGM()
        await vm.calculate()
        vm.selectManual()
        await vm.calculate()
        XCTAssertEqual(vm.manualGlucoseText, "140")
        XCTAssertEqual(vm.manualGlucoseDate, original)
        XCTAssertEqual(vm.calculation?.glucoseMeasuredAt, original)
        let reselected = await store.load()
        XCTAssertEqual(reselected, saved)
        vm.selectNewManualMeasurement()
        XCTAssertTrue(vm.manualGlucoseText.isEmpty)
        XCTAssertGreaterThan(vm.manualGlucoseDate, original)
        await vm.calculate()
        XCTAssertNil(vm.suggestedUnits)
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testNewReadingInvalidatesCopiedCorrectionButKeepsTypedDose() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        var glucose = 220.0
        let vm = fixture.calculator { date, _ in Fixture.snapshot(at: date, glucose: glucose, insulin: 0.5) }
        vm.start(); defer { vm.stop() }
        await vm.calculate()
        let old = try XCTUnwrap(vm.suggestedUnits)
        XCTAssertGreaterThan(old, 0)
        vm.copySuggestion()
        XCTAssertEqual(vm.insulinToLogText, PenDoseDisplayFormatter.insulinInput(old))
        glucose = 150
        vm.scenarioReadingsDidChange()
        XCTAssertFalse(vm.isReviewCurrent)
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertFalse(vm.canLog)
        await vm.calculate()
        XCTAssertNotEqual(vm.suggestedUnits, old)
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertFalse(vm.requestLog())
        XCTAssertNil(vm.confirmationDraft)
        vm.copySuggestion()
        XCTAssertFalse(vm.insulinToLogText.isEmpty)
        vm.insulinToLogText = "1,5"
        vm.scenarioReadingsDidChange()
        await vm.calculate()
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testAutomaticEntryCannotBeSavedAfterWalkStartsOrReadingExpires() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        for walking in [false, true] {
            var walk = false
            let vm = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
                logJournal: fixture.saveJournal, metadataStore: fixture.metadata,
                profileProvider: { fixture.profile }, sourceReadyOverride: { true },
                snapshotProvider: { date, _ in Fixture.snapshot(at: date, glucose: 155, insulin: 1) },
                automaticallyFillMealDose: true, forecastDefaults: fixture.forecastDefaults,
                walkStatus: { walk })
            vm.carbohydratesText = "25"
            await vm.calculate()
            XCTAssertFalse(vm.insulinToLogText.isEmpty)
            XCTAssertFalse(vm.requestLog())
            let draft = try XCTUnwrap(vm.confirmationDraft)
            walk = walking
            let saved = await vm.confirmLog(at: draft.loggedAt.addingTimeInterval(walking ? 1 : 90))
            XCTAssertFalse(saved)
            XCTAssertNil(vm.confirmationDraft)
            XCTAssertEqual(vm.carbohydratesText, "25")
            XCTAssertTrue(fixture.treatments.isEmpty)
        }
    }

    func testCopiedCorrectionCannotCommitTwiceOrSurviveProfileDriftDuringRead() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let snapshot = Fixture.snapshot(at: Date(), glucose: 220, insulin: 0.5)
        var profile = fixture.profile
        let entered = expectation(description: "checking the frozen correction")
        var read: CheckedContinuation<Void, Never>?
        var calls = 0
        let vm = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            logJournal: fixture.saveJournal, metadataStore: fixture.metadata,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { _, _ in
                calls += 1
                if calls == 2 {
                    await withCheckedContinuation { read = $0; entered.fulfill() }
                }
                return snapshot
            }, forecastDefaults: fixture.forecastDefaults)
        await vm.calculate()
        vm.copySuggestion()
        XCTAssertFalse(vm.requestLog())
        XCTAssertGreaterThan(try XCTUnwrap(vm.confirmationDraft).insulinUnits, 0)
        let saving = Task { await vm.confirmLog() }
        await fulfillment(of: [entered], timeout: 2)
        XCTAssertTrue(vm.isSaving)
        let duplicate = await vm.confirmLog()
        XCTAssertFalse(duplicate)
        profile.settings.correctionMmolPerUnit += 0.5
        XCTAssertTrue(profile.confirm())
        read?.resume()
        let saved = await saving.value
        XCTAssertFalse(saved)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertTrue(fixture.treatments.isEmpty)
        XCTAssertEqual(calls, 2)
    }

    func testExplicitFoodOnlyChoiceNeverIncludesInsulinEvenAfterRetry() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = fixture.calculator()
        vm.insulinToLogText = "1,5"
        XCTAssertFalse(vm.canChooseFoodOnly)
        vm.carbohydratesText = "22"
        vm.isPlannedMeal = true
        XCTAssertFalse(vm.requestFoodOnlyLog())
        vm.isPlannedMeal = false
        XCTAssertTrue(vm.requestFoodOnlyLog())
        XCTAssertFalse(vm.requestFoodOnlyLog())
        XCTAssertEqual(vm.confirmationDraft?.insulinUnits, 0)
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        vm.cancelLogConfirmation()
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertTrue(fixture.treatments.isEmpty)
        XCTAssertTrue(vm.requestFoodOnlyLog())
        let saved = await vm.confirmLog()
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.treatments.count, 1)
        XCTAssertEqual(fixture.treatments.first?.treatmentType, .Carbs)
        XCTAssertEqual(fixture.treatments.first?.value, 22)
    }

    func testCommitChecksSavedReadingBeforeNotificationAndToleratesOrdinaryDecay() async throws {
        enum Change { case none, newer, corrected, backfilled }
        for change in [Change.none, .newer, .corrected, .backfilled] {
            let fixture = try Fixture(); defer { fixture.cleanup() }
            let anchor = Date().addingTimeInterval(-15)
            let samples = stride(from: -30, through: 0, by: 5).map {
                GlucoseForecastSample(date: anchor.addingTimeInterval(Double($0) * 60),
                    glucoseMgdl: 180, sensorID: "test")
            }
            let insulin = TherapyTreatment(date: anchor.addingTimeInterval(-3600), amount: 1, isIOB: true)
            var reads = 0
            let vm = fixture.calculator { now, _ in
                reads += 1
                var series = samples
                if reads > 1 {
                    switch change {
                    case .none: break
                    case .newer:
                        series.append(.init(date: anchor.addingTimeInterval(10), glucoseMgdl: 175, sensorID: "test"))
                    case .corrected:
                        series[3] = .init(date: series[3].date, glucoseMgdl: 175, sensorID: "test")
                    case .backfilled:
                        series.insert(.init(date: anchor.addingTimeInterval(-120), glucoseMgdl: 175, sensorID: "test"), at: 6)
                    }
                }
                return PenDoseInputSnapshot.make(capturedAt: now, glucose: series,
                    treatments: [insulin], therapySettings: TherapyModelSettings(),
                    treatmentRevision: 1, sourceSignature: "test")
            }
            vm.carbohydratesText = "20"
            await vm.calculate()
            XCTAssertTrue(vm.canCopySuggestion)
            XCTAssertFalse(vm.requestLog())
            let original = try XCTUnwrap(vm.confirmationDraft)
            let saved = await vm.confirmLog(at: original.loggedAt.addingTimeInterval(2))
            XCTAssertEqual(reads, 2)
            XCTAssertEqual(saved, change == .none)
            XCTAssertEqual(fixture.treatments.count, change == .none ? 2 : 0)
            let duplicate = await vm.confirmLog()
            XCTAssertFalse(duplicate)
        }
    }

    func testAbortedFoodOnlySavePreservesChangedHandEntry() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = fixture.calculator()
        vm.carbohydratesText = "30"
        vm.insulinToLogText = "1"
        XCTAssertTrue(vm.requestFoodOnlyLog())
        vm.insulinToLogText = "2"
        let saved = await vm.confirmLog()
        XCTAssertFalse(saved)
        XCTAssertTrue(fixture.treatments.isEmpty)
        XCTAssertEqual(vm.insulinToLogText, "2")
        XCTAssertNil(vm.confirmationDraft)
    }

    func testBlankProfileAllowsFoodButCannotValidateInsulin() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            logJournal: fixture.saveJournal, metadataStore: fixture.metadata,
            profileProvider: { .load(data: nil) }, sourceReadyOverride: { true },
            automaticallyFillMealDose: true)
        vm.carbohydratesText = "25"
        await vm.calculate()
        XCTAssertNil(vm.suggestedUnits)
        XCTAssertTrue(vm.canLog)
        vm.insulinToLogText = "1"
        XCTAssertFalse(vm.canLog)
        vm.insulinToLogText = ""
        XCTAssertTrue(vm.canLog)
        XCTAssertFalse(vm.requestLog())
        let saved = await vm.confirmLog()
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.treatments.count, 1)
        XCTAssertEqual(fixture.treatments.first?.treatmentType, .Carbs)
    }

    func testUnconfirmedProfileNeverHoldsAnOtherwiseValidFoodLog() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            logJournal: fixture.saveJournal, metadataStore: fixture.metadata,
            profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
            automaticallyFillMealDose: true)
        vm.carbohydratesText = "20"
        await vm.calculate()
        XCTAssertFalse(vm.usesAutomaticMealDose)
        XCTAssertFalse(vm.canCopySuggestion)
        XCTAssertTrue(vm.canLog)
        XCTAssertFalse(vm.requestLog())
        XCTAssertEqual(vm.confirmationDraft?.insulinUnits, 0)
    }

    func testCompatibilityLogCannotConfirmPendingManualDose() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = fixture.calculator()
        vm.insulinToLogText = "2"
        XCTAssertTrue(vm.requestLog())
        let saved = await vm.logReviewedTreatment()
        XCTAssertFalse(saved)
        XCTAssertEqual(vm.confirmationDraft?.insulinUnits, 2)
        XCTAssertTrue(vm.requiresLogConfirmation)
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testRecoverableMetadataFailureAllowsExplicitFoodOnlyRetry() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let blocked = fixture.directory.appendingPathComponent("blocked")
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        try Data([0]).write(to: blocked)
        let vm = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            logJournal: fixture.saveJournal, metadataStore: MealPlanMetadataStore(directory: blocked),
            profileProvider: { fixture.profile }, sourceReadyOverride: { true })
        vm.insulinToLogText = "1"
        vm.carbohydratesText = "30"
        XCTAssertTrue(vm.requestFoodOnlyLog())
        let failed = await vm.confirmLog()
        XCTAssertFalse(failed)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertFalse(vm.isSaving)
        XCTAssertEqual(vm.insulinToLogText, "1")
        XCTAssertTrue(fixture.treatments.isEmpty)
        try FileManager.default.moveItem(at: blocked, to: fixture.directory.appendingPathComponent("moved"))
        XCTAssertTrue(vm.requestFoodOnlyLog())
        let saved = await vm.confirmLog()
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.treatments.count, 1)
        XCTAssertEqual(fixture.treatments.first?.treatmentType, .Carbs)
    }

    func testVerifiedPenObservationUsesFrozenDoseAndFoodWithoutLoggingDrafts() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let vm = fixture.calculatorWithFreshCGM()
        vm.start(); defer { vm.stop() }
        vm.carbohydratesText = "10"
        await vm.calculate()
        XCTAssertGreaterThan(try XCTUnwrap(vm.suggestedUnits), 0)
        XCTAssertFalse(vm.requestLog())
        vm.cancelLogConfirmation()
        XCTAssertTrue(try fixture.observations().isEmpty)
        XCTAssertTrue(fixture.treatments.isEmpty)
        XCTAssertFalse(vm.requestLog())
        XCTAssertNotNil(vm.confirmationDraft)
        XCTAssertTrue(try fixture.observations().isEmpty)
        // A new reading cannot replace an automatic dose in a pending operation.
        // The user must review the new result and explicitly log again.
        vm.scenarioReadingsDidChange()
        let staleSave = await vm.confirmLog()
        XCTAssertFalse(staleSave)
        XCTAssertTrue(fixture.treatments.isEmpty)
        XCTAssertTrue(try fixture.observations().isEmpty)
        await vm.calculate()
        let suggested = try XCTUnwrap(vm.suggestedUnits)
        let base = try XCTUnwrap(vm.scenarioForecast?.baseline)
        XCTAssertFalse(vm.requestLog())
        let draft = try XCTUnwrap(vm.confirmationDraft)
        let saved = await vm.confirmLog()
        XCTAssertTrue(saved)
        let rows = try fixture.observations()
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.status, .matched)
        XCTAssertTrue(row.matchesSuggestion)
        XCTAssertEqual(row.bolusUUID, draft.operation.bolusUUID)
        XCTAssertEqual(row.mealUUID, draft.operation.mealUUID)
        XCTAssertEqual(row.suggestedNowUnits, suggested)
        XCTAssertEqual(row.insulinUnits, suggested)
        XCTAssertEqual(row.carbohydrateGrams, 10)
        XCTAssertEqual(row.sensorID, "pen-test-sensor")
        XCTAssertEqual(row.baseline.map(\.glucoseMgdl), base.points.map(\.glucoseMgdl))
        XCTAssertEqual(row.scenario.map(\.offsetMinutes), Array(stride(from: 0, through: 120, by: 5)))
        let expected = try XCTUnwrap(GlucoseForecastEngine.scenarioPoints(base: base,
            proposed: [TherapyTreatment(date: draft.loggedAt, amount: suggested, isIOB: true),
                       TherapyTreatment(date: draft.loggedAt, amount: 10, isIOB: false,
                           carbohydrateDurationMinutes: TreatmentMealKind.normal.durationMinutes)],
            sensitivityMgdlPerUnit: 40, carbohydrateRatioGramsPerUnit: 10,
            settings: TherapyModelSettings(defaults: fixture.forecastDefaults)))
        let grid = Set(base.points.map(\.date))
        XCTAssertEqual(row.scenario.map(\.glucoseMgdl), expected.filter { grid.contains($0.date) }.map(\.glucoseMgdl))
        XCTAssertEqual(fixture.treatments.count, 2)
        let exported = fixture.directory.appendingPathComponent("forecast.csv")
        try fixture.penLog.exportCSVForTesting(to: exported)
        XCTAssertFalse(try String(contentsOf: exported, encoding: .utf8).contains(draft.operation.bolusUUID))
    }

    func testPenObservationSeparatesManualMismatchStaleAndCarbOnlySaves() async throws {
        let cases: [PenDoseObservation.Status?] = [.differentDose, .stale, .manualGlucose, nil]
        for expected in cases {
            let fixture = try Fixture(); defer { fixture.cleanup() }
            let vm = fixture.calculatorWithFreshCGM()
            vm.start(); defer { vm.stop() }
            vm.carbohydratesText = "10"
            if expected == .manualGlucose {
                vm.glucoseChoice = .manual
                vm.manualGlucoseText = "150"
            }
            await vm.calculate()
            vm.insulinToLogText = expected == nil ? "0" : "0,5"
            if expected == .stale { vm.scenarioReadingsDidChange() }
            _ = vm.requestLog()
            let saved = await vm.confirmLog()
            XCTAssertTrue(saved)
            let rows = try fixture.observations()
            XCTAssertEqual(rows.count, expected == nil ? 0 : 1)
            XCTAssertEqual(rows.first?.status, expected)
            XCTAssertTrue(rows.allSatisfy { $0.baseline.isEmpty && $0.scenario.isEmpty })
            XCTAssertEqual(fixture.treatments.count, expected == nil ? 1 : 2)
        }
    }

    /// Renders the real sheet using synthetic readings and the regular calculator input bindings.
    func testRenderCalculatorScenariosWithEditedInputs() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }

        let anchor = Date().addingTimeInterval(-180)
        let samples = stride(from: -35, through: 0, by: 5).map { minute in
            GlucoseForecastSample(date: anchor.addingTimeInterval(Double(minute) * 60),
                                  glucoseMgdl: 145 + Double(minute) / 8, sensorID: "preview-sensor")
        }
        let configurations: [(String, CGSize, ColorScheme, DynamicTypeSize, Bool)] = [
            ("dark-mmol", CGSize(width: 390, height: 844), .dark, .large, false),
            ("light-large-text-mgdl", CGSize(width: 320, height: 680), .light, .accessibility2, true)
        ]
        for (name, size, scheme, typeSize, mgdl) in configurations {
            UserDefaults.standard.bloodGlucoseUnitIsMgDl = mgdl
            let vm = fixture.calculator { now, _ in
                PenDoseInputSnapshot.make(capturedAt: now, glucose: samples, treatments: [],
                    therapySettings: TherapyModelSettings(defaults: fixture.forecastDefaults),
                    treatmentRevision: TherapyMetricsManager.shared.treatmentChangeRevision,
                    sourceSignature: GlucoseForecastDataAdapter.presentationInputSignature(
                        horizonMinutes: 120, defaults: fixture.forecastDefaults))
            }
            window.frame = CGRect(origin: .zero, size: size)
            let appeared = expectation(description: "Mounted scenario calculator")
            let screen = PenDoseCalculatorScreen(coreDataManager: fixture.core, viewModel: vm,
                onSave: { XCTFail("Viewing a scenario must not save a treatment") }, onCancel: {})
                .environment(\.dynamicTypeSize, typeSize)
                .environment(\.locale, Locale(identifier: "da_DK"))
                .environment(\.colorScheme, scheme)
                .onAppear { appeared.fulfill() }
            let host = UIHostingController(rootView: screen)
            host.overrideUserInterfaceStyle = scheme == .light ? .light : .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            await fulfillment(of: [appeared], timeout: 3)
            await vm.calculate()
            let baseline = try XCTUnwrap(vm.scenarioForecast?.baseline)
            XCTAssertNil(vm.scenarioForecast?.scenarioPoints)
            vm.mealKind = .slow
            vm.carbohydratesText = "35"
            vm.insulinToLogText = "1"
            await vm.calculate()
            let originalEnd = try XCTUnwrap(vm.scenarioForecast?.scenarioPoints?.last?.glucoseMgdl)
            vm.insulinToLogText = "2"
            let editedEnd = try XCTUnwrap(vm.scenarioForecast?.scenarioPoints?.last?.glucoseMgdl)
            XCTAssertLessThan(editedEnd, originalEnd)
            XCTAssertEqual(vm.scenarioForecast?.baseline.points, baseline.points)

            try await Task.sleep(nanoseconds: 120_000_000)
            host.view.layoutIfNeeded()
            func findScrollView(in view: UIView) -> UIScrollView? {
                if let scroll = view as? UIScrollView { return scroll }
                return view.subviews.lazy.compactMap { findScrollView(in: $0) }.first
            }
            let scroll = try XCTUnwrap(findScrollView(in: host.view))
            let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            scroll.setContentOffset(CGPoint(x: 0, y: max(0, bottom)), animated: false)
            try await Task.sleep(nanoseconds: 180_000_000)
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Calculator scenario \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.rootViewController = nil
            vm.stop()
        }
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testRenderPreventiveAdviceWithEmptyMealAndInsulinFields() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        UserDefaults.standard.bloodGlucoseUnitIsMgDl = false
        let vm = fixture.calculator { now, _ in
            let samples = stride(from: -30, through: 0, by: 5).map {
                GlucoseForecastSample(date: now.addingTimeInterval(Double($0) * 60),
                                      glucoseMgdl: 97, sensorID: "preview-sensor")
            }
            return PenDoseInputSnapshot.make(capturedAt: now, glucose: samples,
                treatments: [TherapyTreatment(date: now.addingTimeInterval(-3600), amount: 3.8, isIOB: true)],
                therapySettings: TherapyModelSettings(),
                treatmentRevision: TherapyMetricsManager.shared.treatmentChangeRevision,
                sourceSignature: GlucoseForecastDataAdapter.presentationInputSignature(
                    horizonMinutes: 120, defaults: fixture.forecastDefaults))
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; vm.stop(); previous?.makeKey() }
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let appeared = expectation(description: "Mounted preventive advice")
        let screen = PenDoseCalculatorScreen(coreDataManager: fixture.core, viewModel: vm,
            onSave: { XCTFail("Viewing an estimate must not save a treatment") }, onCancel: {})
            .environment(\.dynamicTypeSize, .large)
            .environment(\.locale, Locale(identifier: "da_DK"))
            .environment(\.colorScheme, .dark)
            .onAppear { appeared.fulfill() }
        let host = UIHostingController(rootView: screen)
        host.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        await fulfillment(of: [appeared], timeout: 3)
        await vm.calculate()
        try await Task.sleep(nanoseconds: 180_000_000)
        host.view.layoutIfNeeded()
        XCTAssertEqual(vm.currentCarbohydrateAdvice?.status, .estimated)
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertTrue(vm.carbohydratesText.isEmpty)
        XCTAssertFalse(vm.canLog)
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Calculator prevention dark-mmol"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testCalculatorRequestKeepsManualFieldsAndCreatesNoTreatment() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator()
        calculator.carbohydratesText = "45"
        calculator.insulinToLogText = "2,5"
        await calculator.calculate()
        let advice = try XCTUnwrap(calculator.currentCarbohydrateAdvice)
        XCTAssertEqual(advice.status, .estimated)
        let request = try XCTUnwrap(calculator.carbohydrateAdviceEditorRequest(at: advice.computedAt))
        XCTAssertGreaterThan(request.grams, 0)
        XCTAssertEqual(request.grams, Double(try XCTUnwrap(advice.grams)))
        XCTAssertEqual(calculator.carbohydratesText, "45")
        XCTAssertEqual(calculator.insulinToLogText, "2,5")
        XCTAssertNil(calculator.confirmationDraft)
        XCTAssertTrue(fixture.treatments.isEmpty)
        let records = try await fixture.records()
        XCTAssertEqual(records.map(\.event), [.assessed])
        XCTAssertEqual(records.first?.sensitivityMgdlPerUnit, 40)
        XCTAssertEqual(records.first?.carbohydrateRatioGramsPerUnit, 10)
    }

    func testAutomaticInsulinLabelRequiresActualAutofillEvenForIdenticalText() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let calculator = fixture.calculator { date, _ in
            Fixture.snapshot(at: date, glucose: 145, insulin: 1)
        }
        defer { calculator.stop() }
        calculator.carbohydratesText = "35"
        XCTAssertFalse(PenDoseCalculatorScreen.showsAutomaticDose(calculator))
        await calculator.calculate()
        let units = try XCTUnwrap(calculator.suggestedUnits)
        XCTAssertTrue(PenDoseCalculatorScreen.showsAutomaticDose(calculator))
        calculator.insulinToLogText = PenDoseDisplayFormatter.insulinInput(units)
        XCTAssertFalse(PenDoseCalculatorScreen.showsAutomaticDose(calculator))
        calculator.insulinToLogText = ""
        XCTAssertFalse(PenDoseCalculatorScreen.showsAutomaticDose(calculator))
        calculator.copySuggestion()
        XCTAssertTrue(PenDoseCalculatorScreen.showsAutomaticDose(calculator))
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testOpeningCarbohydrateHelpClearsAutomaticInsulinWhenLaterCOBChanges() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        var afterFood = false
        let calculator = fixture.calculator(provider: { date, _ in
            Fixture.snapshot(at: date, glucose: afterFood ? 140 : 97,
                             revision: afterFood ? 2 : 1, additionalCarbs: afterFood ? 15 : 0)
        })
        calculator.carbohydratesText = "45"
        await calculator.calculate()
        XCTAssertTrue(calculator.usesAutomaticMealDose)
        let beforeCOB = try XCTUnwrap(calculator.calculationDetails?.curveCOBGrams)
        XCTAssertNotNil(calculator.carbohydrateAdviceEditorRequest())
        XCTAssertEqual(calculator.insulinToLogText, "")
        XCTAssertFalse(calculator.usesAutomaticMealDose,
            "Opening rescue-carbohydrate registration takes this draft out of automatic meal-dose filling")
        afterFood = true
        await calculator.calculate()
        XCTAssertGreaterThan(try XCTUnwrap(calculator.calculationDetails?.curveCOBGrams), beforeCOB)
        XCTAssertNotNil(calculator.suggestedUnits)
        XCTAssertEqual(calculator.insulinToLogText, "",
            "Newly registered rescue COB must not silently become automatically entered insulin")
        XCTAssertEqual(calculator.carbohydratesText, "45")
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testRescueHoldsSuggestionsAcrossReopenWhileRegularFastFoodRemainsAvailable() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let editor = TreatmentEditorViewModel(coreDataManager: fixture.core, treatmentToEdit: nil,
            quickCarbohydrateGrams: 12, localSaveJournal: fixture.saveJournal,
            mealMetadataStore: fixture.metadata)
        XCTAssertTrue(editor.isRescueEntry)
        editor.selectedDate = Date().addingTimeInterval(-120)
        XCTAssertTrue(editor.saveTreatment())
        let entry = try XCTUnwrap(fixture.treatments.first)
        XCTAssertTrue(TherapyMetricsManager.isRescueCarbohydrate(entry))
        let reopened = TreatmentEditorViewModel(coreDataManager: fixture.core,
            treatmentToEdit: entry, localSaveJournal: fixture.saveJournal, mealMetadataStore: fixture.metadata)
        XCTAssertTrue(reopened.isRescueEntry)
        XCTAssertFalse(reopened.canSaveTreatment)
        let isProtected = TherapyMetricsManager.isRescueCarbohydrate(entry)
        for (rescue, age) in [(isProtected, 120.0), (false, 120.0), (isProtected, 3600.0)] {
            let model = fixture.calculator { now, _ in
                let samples = stride(from: -30, through: 0, by: 5).map {
                    GlucoseForecastSample(date: now.addingTimeInterval(Double($0) * 60),
                        glucoseMgdl: 145, sensorID: "synthetic")
                }
                let meal = TherapyTreatment(date: now.addingTimeInterval(-age), amount: 12,
                    isIOB: false, carbohydrateDurationMinutes: 30, isAppLocal: true,
                    isRescueCarbohydrate: rescue)
                return PenDoseInputSnapshot.make(capturedAt: now, glucose: samples,
                    treatments: [meal], therapySettings: TherapyModelSettings(),
                    treatmentRevision: 1, sourceSignature: "synthetic-local-source")
            }
            model.carbohydratesText = "25"
            await model.calculate()
            let held = rescue && age == 120
            XCTAssertEqual(model.rescueHold, held)
            XCTAssertEqual(model.suggestedUnits == nil, held)
            XCTAssertEqual(model.watchResponse(requestID: UUID(), profileSignature: "test",
                dataSignature: "test").suggestedUnits == nil, held)
            if held {
                XCTAssertGreaterThan(try XCTUnwrap(model.calculationDetails?.curveCOBGrams), 0)
                model.copySuggestion()
                XCTAssertTrue(model.insulinToLogText.isEmpty)
                model.insulinToLogText = "1"
                XCTAssertTrue(model.requestLog(), "Actual insulin requires explicit confirmation")
                model.cancelLogConfirmation()
            }
        }
        reopened.forLowGlucose = false
        XCTAssertTrue(reopened.saveTreatment())
        XCTAssertEqual(entry.mealKind, .fast)
        XCTAssertFalse(TherapyMetricsManager.isRescueCarbohydrate(entry))
        XCTAssertEqual(fixture.treatments.count, 1)
    }

    func testDefaultDisabledWatchCalculatorKeepsExistingCalculationAndWritesNoAdvice() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            logJournal: fixture.saveJournal, metadataStore: fixture.metadata,
            profileProvider: { fixture.profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in Fixture.snapshot(at: date) },
            carbohydrateAdviceJournal: fixture.evidence, forecastDefaults: fixture.forecastDefaults)
        calculator.carbohydratesText = "20"
        await calculator.calculate()
        XCTAssertNotNil(calculator.calculation)
        XCTAssertNil(calculator.carbohydrateAdvice)
        XCTAssertNil(calculator.currentCarbohydrateAdvice)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest())
        XCTAssertTrue(fixture.treatments.isEmpty)
        let records = try await fixture.records()
        XCTAssertTrue(records.isEmpty)
    }

    func testOpenCalculatorRenewsExpiringHelpWithinSameMinuteAndKeepsDraft() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let refreshed = expectation(description: "Read a fresh snapshot after the advice expired")
        var reads = 0
        let calculator = fixture.calculator { date, _ in
            reads += 1
            if reads == 1 { return Fixture.snapshot(at: date.addingTimeInterval(-28)) }
            refreshed.fulfill()
            return Fixture.snapshot(at: date, revision: 2)
        }
        // Put both clock ticks in the same minute even when the test starts at :59.
        let tick = Date().addingTimeInterval(4)
        calculator.refreshClock(now: tick)
        calculator.carbohydratesText = "12"
        calculator.insulinToLogText = "1,5"
        calculator.start(); defer { calculator.stop() }
        await calculator.calculate()
        XCTAssertEqual(calculator.carbohydrateAdvice?.status, .estimated)
        calculator.refreshClock(now: tick)
        XCTAssertTrue(calculator.isCalculating)
        XCTAssertNil(calculator.carbohydrateAdviceForDisplay(at: tick))
        calculator.refreshClock(now: tick)
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(calculator.currentCarbohydrateAdvice?.status, .estimated)
        let request = try XCTUnwrap(calculator.carbohydrateAdviceEditorRequest(at: tick))
        XCTAssertEqual(request.evidence.treatmentRevision, 2)
        XCTAssertEqual(calculator.carbohydratesText, "12")
        XCTAssertEqual(calculator.insulinToLogText, "1,5")
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testExpiringNoRiskReviewStaysHiddenWithoutExtraSnapshotRead() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        var reads = 0
        let calculator = fixture.calculator { date, _ in
            reads += 1
            return Fixture.snapshot(at: date, glucose: 140)
        }
        let tick = Date().addingTimeInterval(32)
        calculator.refreshClock(now: tick)
        calculator.start(); defer { calculator.stop() }
        await calculator.calculate()
        XCTAssertEqual(calculator.carbohydrateAdvice?.status, .noRisk)
        calculator.refreshClock(now: tick)
        XCTAssertFalse(calculator.isCalculating)
        XCTAssertNil(calculator.carbohydrateAdviceForDisplay(at: tick))
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testVisibleAdviceChecksBeforeNextTickAndDropsEstimateWhenFallResolves() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let refreshed = expectation(description: "New snapshot before expiry")
        var reads = 0
        let calculator = fixture.calculator { date, _ in
            reads += 1
            if reads == 1 { return Fixture.snapshot(at: date.addingTimeInterval(-18)) }
            refreshed.fulfill()
            return Fixture.snapshot(at: date, glucose: 140)
        }
        let tick = Date().addingTimeInterval(2)
        calculator.refreshClock(now: tick)
        calculator.start(); defer { calculator.stop() }
        await calculator.calculate()
        XCTAssertEqual(calculator.carbohydrateAdviceForDisplay(at: tick)?.status, .estimated)
        calculator.refreshClock(now: tick)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest(at: tick))
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(calculator.currentCarbohydrateAdvice?.status, .noRisk)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest(at: tick))
        XCTAssertEqual(reads, 2)
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testLowRiskAdvicePreventsAutomaticInsulinAndWatchCopyWithoutErasingManualLog() async throws {
        for automaticMeal in [true, false] {
            let fixture = try Fixture(); defer { fixture.cleanup() }
            var reads = 0
            let calculator = fixture.calculator { date, _ in
                reads += 1
                // The meal case needs a mild fall with a non-blocked two-hour
                // forecast. In the other case the fall persists despite recent food.
                if automaticMeal { return Fixture.snapshot(at: date, glucose: 83, insulin: 1) }
                return Fixture.snapshot(at: date, glucose: 93, additionalCarbs: 1)
            }
            let tick = Date().addingTimeInterval(20)
            calculator.refreshClock(now: tick)
            if automaticMeal { calculator.carbohydratesText = "45" }
            calculator.start(); defer { calculator.stop() }
            await calculator.calculate()
            XCTAssertEqual(calculator.usesAutomaticMealDose, automaticMeal)
            XCTAssertEqual(calculator.carbohydrateAdvice?.status, automaticMeal ? .estimated : .recentCarbs)
            XCTAssertTrue(calculator.insulinToLogText.isEmpty)
            XCTAssertFalse(calculator.canCopySuggestion)
            XCTAssertNotNil(calculator.suggestionHoldMessage)
            calculator.copySuggestion()
            XCTAssertTrue(calculator.insulinToLogText.isEmpty)
            let response = calculator.watchResponse(requestID: UUID(), profileSignature: "test", dataSignature: "test")
            XCTAssertNil(response.suggestedUnits)
            XCTAssertNotEqual(response.safetyRaw, "checked")
            calculator.refreshClock(now: tick)
            XCTAssertFalse(calculator.isCalculating)
            XCTAssertTrue(calculator.insulinToLogText.isEmpty)
            XCTAssertEqual(reads, 1)
            calculator.insulinToLogText = "1,5"
            XCTAssertTrue(calculator.requestLog())
            XCTAssertEqual(calculator.confirmationDraft?.insulinUnits, 1.5)
            calculator.cancelLogConfirmation()
            XCTAssertEqual(calculator.insulinToLogText, "1,5")
            XCTAssertTrue(fixture.treatments.isEmpty)
        }
    }

    func testAdviceExpiresAndStopDiscardsContextWithoutClearingEnteredAmounts() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator()
        calculator.carbohydratesText = "12"
        calculator.insulinToLogText = "1,5"
        await calculator.calculate()
        let advice = try XCTUnwrap(calculator.currentCarbohydrateAdvice)
        XCTAssertNotNil(calculator.carbohydrateAdviceForDisplay(at: advice.computedAt.addingTimeInterval(29)))
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest(at: advice.computedAt.addingTimeInterval(31)))
        calculator.stop()
        XCTAssertNil(calculator.carbohydrateAdvice)
        XCTAssertNil(calculator.currentCarbohydrateAdvice)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest())
        XCTAssertEqual(calculator.carbohydratesText, "12")
        XCTAssertEqual(calculator.insulinToLogText, "1,5")
    }

    func testHandEntryDuringLowRiskCannotBecomeAMatchedProposal() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator { now, _ in
            Fixture.snapshot(at: now, glucose: 83, insulin: 1)
        }
        calculator.carbohydratesText = "45"
        await calculator.calculate()
        XCTAssertEqual(calculator.carbohydrateAdvice?.status, .estimated)
        let amount = try XCTUnwrap(calculator.calculation?.suggestedUnits)
        XCTAssertGreaterThan(amount, 0)
        calculator.insulinToLogText = PenDoseDisplayFormatter.insulinInput(amount)
        XCTAssertTrue(calculator.requestLog())
        let saved = await calculator.confirmLog()
        XCTAssertTrue(saved)
        let observation = try XCTUnwrap(try fixture.observations().first)
        XCTAssertEqual(observation.status, .blocked)
        XCTAssertNil(observation.suggestedNowUnits)
        XCTAssertFalse(observation.matchesSuggestion)
    }

    func testSourceOrDraftChangeImmediatelyInvalidatesPreviouslyAvailableRequest() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator()
        await calculator.calculate()
        XCTAssertEqual(calculator.currentCarbohydrateAdvice?.status, .estimated)
        calculator.carbohydratesText = "20"
        XCTAssertNil(calculator.currentCarbohydrateAdvice)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest())
        await calculator.calculate()
        XCTAssertNotNil(calculator.currentCarbohydrateAdvice)
        UserDefaults.standard.nightscoutEnabled = true
        UserDefaults.standard.therapyDataSourceType = .nightscout
        XCTAssertNil(calculator.currentCarbohydrateAdvice)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest())
    }

    func testManualGlucoseAndMissingSnapshotNeverOfferAutomaticCarbohydrates() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator()
        calculator.glucoseChoice = .manual
        calculator.manualGlucoseText = "97"
        calculator.manualGlucoseDate = Date().addingTimeInterval(-60)
        await calculator.calculate()
        XCTAssertEqual(calculator.carbohydrateAdvice?.status, .manualGlucose)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest())
        let missing = fixture.calculator(provider: { _, _ in .failure(.missingGlucose) })
        missing.insulinToLogText = "2"
        await missing.calculate()
        XCTAssertNil(missing.carbohydrateAdvice)
        XCTAssertNil(missing.carbohydrateAdviceEditorRequest())
        XCTAssertEqual(missing.insulinToLogText, "2")
        XCTAssertTrue(fixture.treatments.isEmpty)
    }

    func testLateOlderSnapshotCannotRestoreAdviceAfterNewerNoRiskCalculation() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        var firstContinuation: CheckedContinuation<Void, Never>?
        let entered = expectation(description: "first snapshot suspended")
        var requests = 0
        let calculator = fixture.calculator(provider: { date, _ in
            requests += 1
            if requests == 1 {
                await withCheckedContinuation { continuation in
                    firstContinuation = continuation; entered.fulfill()
                }
                return Fixture.snapshot(at: date, glucose: 97, revision: 1)
            }
            return Fixture.snapshot(at: date, glucose: 140, revision: 2)
        })
        let older = Task { await calculator.calculate() }
        await fulfillment(of: [entered], timeout: 2)
        await calculator.calculate()
        XCTAssertEqual(calculator.currentCarbohydrateAdvice?.status, .noRisk)
        firstContinuation?.resume(); firstContinuation = nil
        await older.value
        XCTAssertEqual(calculator.currentCarbohydrateAdvice?.status, .noRisk)
        XCTAssertNil(calculator.carbohydrateAdviceEditorRequest())
        let records = try await fixture.records()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.treatmentRevision, 2)
    }

    func testEditorSavesOnlyActualFastCarbohydratesAndThenRecordsVerifiedEvidence() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator()
        await calculator.calculate()
        let request = try XCTUnwrap(calculator.carbohydrateAdviceEditorRequest())
        let editor = fixture.editor(request)
        XCTAssertTrue(editor.isCarbohydrateAdviceEntry)
        XCTAssertEqual(editor.selectedType, .Carbs)
        XCTAssertEqual(editor.selectedMealKind, .fast)
        XCTAssertFalse(editor.isPlanningNewMeal)
        XCTAssertTrue(fixture.treatments.isEmpty, "Opening the editor never records consumption")
        editor.enteredValue = "11,5"
        editor.selectedDate = Date().addingTimeInterval(-60)
        let actualTime = editor.selectedDate
        XCTAssertTrue(editor.saveTreatment())
        let entry = try XCTUnwrap(fixture.treatments.first)
        XCTAssertEqual(fixture.treatments.count, 1)
        XCTAssertEqual(entry.treatmentType, .Carbs)
        XCTAssertEqual(entry.mealKind, .fast)
        XCTAssertTrue(entry.isConfirmedMeal)
        XCTAssertEqual(entry.value, 11.5)
        XCTAssertTrue(TherapyMetricsManager.isRescueCarbohydrate(entry))
        XCTAssertEqual(entry.date, actualTime)
        let records = try await fixture.records()
        let registered = try XCTUnwrap(records.first { $0.event == .registered })
        XCTAssertEqual(registered.treatmentID, entry.localTreatmentUUID)
        XCTAssertEqual(registered.actualCarbohydrateGrams, 11.5)
        XCTAssertEqual(registered.estimatedGrams, request.evidence.estimatedGrams)
        XCTAssertEqual(try XCTUnwrap(registered.treatmentDate).timeIntervalSince(actualTime), 0, accuracy: 0.001)
        XCTAssertFalse(fixture.treatments.contains { $0.treatmentType == .Insulin })
    }

    func testCancelledOrFailedEditorDoesNotClaimRegisteredCarbohydrates() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator(); await calculator.calculate()
        let request = try XCTUnwrap(calculator.carbohydrateAdviceEditorRequest())
        _ = fixture.editor(request) // Open and discard: no save action.
        XCTAssertTrue(fixture.treatments.isEmpty)
        let failed = fixture.editor(request, saveOverride: { false })
        XCTAssertFalse(failed.saveTreatment())
        let records = try await fixture.records()
        XCTAssertTrue(records.allSatisfy { $0.event == .assessed })
        XCTAssertNotEqual(failed.localSaveGateState, .ready,
                          "An uncertain treatment store remains protected by its existing journal")
    }

    func testAdviceEditorRejectsTypePlanningAndSourceChangesBeforeAnySave() async throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let calculator = fixture.calculator(); await calculator.calculate()
        let request = try XCTUnwrap(calculator.carbohydrateAdviceEditorRequest())
        let editor = fixture.editor(request)
        editor.selectedType = .Insulin
        XCTAssertFalse(editor.canSaveTreatment); XCTAssertFalse(editor.saveTreatment())
        editor.selectedType = .Carbs
        editor.selectedMealKind = .slow
        XCTAssertFalse(editor.canSaveTreatment); XCTAssertFalse(editor.saveTreatment())
        editor.selectedMealKind = .fast
        editor.isPlanningNewMeal = true
        editor.selectedDate = Date().addingTimeInterval(900)
        XCTAssertFalse(editor.canSaveTreatment); XCTAssertFalse(editor.saveTreatment())
        editor.isPlanningNewMeal = false
        editor.selectedDate = Date()
        UserDefaults.standard.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertFalse(editor.canSaveTreatment); XCTAssertFalse(editor.saveTreatment())
        XCTAssertTrue(fixture.treatments.isEmpty)
        let records = try await fixture.records()
        XCTAssertTrue(records.allSatisfy { $0.event == .assessed })
    }
}

extension CarbohydrateAdviceIntegrationTests {
    fileprivate func attachCombinedSuggestion(_ vm: PenDoseCalculatorViewModel, core: CoreDataManager) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let appeared = expectation(description: "Beregneren er synlig")
        let screen = PenDoseCalculatorScreen(coreDataManager: core, viewModel: vm,
            onSave: { XCTFail("Visning må ikke registrere en behandling") }, onCancel: {})
            .environment(\.locale, Locale(identifier: "da_DK"))
            .onAppear { appeared.fulfill() }
        let host = UIHostingController(rootView: screen)
        window.rootViewController = host
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        window.makeKeyAndVisible()
        await fulfillment(of: [appeared], timeout: 3)
        await vm.calculate()
        XCTAssertTrue(vm.showsCombinedInsulinSuggestion)
        XCTAssertNotNil(vm.suggestedUnits)
        XCTAssertEqual(vm.calculationDetails?.newCarbsGrams, 15)
        XCTAssertEqual(vm.insulinToLogText, "")
        host.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Samlet forslag ved mellemmåltid"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
