//
//  TherapyMetricsTests.swift
//  xdrip
//
//  Created by Paul Plant on 12/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
import Combine
import SwiftUI
import CoreData
@testable import xdrip

// Synthetic, test-only settings. No patient defaults are shipped in the application.
extension PenDoseProfile {
    static var prefilledUnconfirmed: Self {
        Self(settings: .init(carbohydrateRatios: [
            .init(startMinute: 0, value: 9), .init(startMinute: 270, value: 11),
            .init(startMinute: 570, value: 13)],
            targetsMmol: [.init(startMinute: 0, value: 5.5), .init(startMinute: 1290, value: 6.5)],
            correctionMmolPerUnit: 2, penStepUnits: 0.5, maximumSuggestionUnits: 25))
    }
}

final class TherapyMetricsTests: XCTestCase {
    func testBlankSetupAndRepeatedConfirmationPreserveValidity() throws {
        let settings = PenDoseProfileDraft(profile: .load(data: nil))
        XCTAssertNil(settings.settings)
        XCTAssertTrue([settings.ratioDay, settings.ratioMorning, settings.ratioNight, settings.targetNight,
            settings.targetDay, settings.correction, settings.step, settings.maximum].allSatisfy(\.isEmpty))
        var blank = PenDoseProfile.load(data: Data())
        XCTAssertFalse(blank.confirm())
        let then = Date().addingTimeInterval(-3600)
        let input = PenDoseProfile.prefilledUnconfirmed.settings
        let legacy = PenDoseProfile(settings: input, confirmedSettings: input, confirmedAt: then)
        var profile = PenDoseProfile.load(data: try JSONEncoder().encode(legacy))
        XCTAssertNil(profile.lastReviewedAt)
        XCTAssertTrue(profile.isConfirmed)
        XCTAssertTrue(profile.confirm())
        XCTAssertEqual(profile.confirmedAt, then)
        XCTAssertNotNil(profile.lastReviewedAt)
        profile.settings.penStepUnits = 1
        XCTAssertNil(profile.confirmedAt)
        XCTAssertNil(profile.lastReviewedAt)
        XCTAssertTrue(profile.confirm())
        XCTAssertNotEqual(profile.confirmedAt, then)
    }

    func testSharedPenStepRejectsIncompleteNumbersAndOffStepInput() {
        for input in ["", "2,", "2.", "2.,5", "2e0", "-1", "1 5", "NaN"] {
            XCTAssertNil(PenDoseStep.number(input))
        }
        XCTAssertEqual(PenDoseStep.number(" 2,5 "), PenDoseStep.number("2.5"))
        XCTAssertEqual(PenDoseStep.count(0.1 + 0.2, step: 0.1), 3)
        XCTAssertNil(PenDoseStep.number("0," + String(repeating: "0", count: 360) + "1"))
        XCTAssertEqual(PenDoseStep.number("0,0"), 0)
        XCTAssertFalse(WatchPenProfileSettings(penStepUnits: 0.01, maximumUnits: 5, profileSignature: "test").accepts(1))
        XCTAssertFalse(WatchPenProfileSettings(penStepUnits: 0.5, maximumUnits: 26, profileSignature: "test").accepts(1))
        XCTAssertTrue(PenDoseStep.isValid(0, step: 0.5))
        XCTAssertFalse(PenDoseStep.isValid(.nan, step: 0.5))
        XCTAssertFalse(PenDoseStep.isValid(0.00000000001, step: 0.5))
        for step in [0.1, 0.25, 0.5, 1.0] {
            for ticks in 1...25 {
                XCTAssertTrue(PenDoseStep.isValid(Double(ticks) * step, step: step))
                XCTAssertFalse(PenDoseStep.isValid((Double(ticks) + 1e-5) * step, step: step))
            }
        }
    }

    func testCalculatedTicksReachDecimalCeilingWithoutAcceptingAnythingAboveIt() throws {
        for tenths in 10...250 {
            let maximum = Double(tenths) / 10
            for step in [0.1, 0.25, 0.5, 1.0] {
                let increment = Int((step * 100).rounded())
                let expected = Double((tenths * 10) / increment * increment) / 100
                let proposed = try XCTUnwrap(PenDoseStep.roundedProposal(maximum, step: step, maximum: maximum))
                XCTAssertEqual(proposed, expected)
                let profile = WatchPenProfileSettings(penStepUnits: step, maximumUnits: maximum, profileSignature: "test")
                XCTAssertTrue(profile.accepts(proposed))
                XCTAssertFalse(profile.accepts(maximum.nextUp))
                XCTAssertEqual(PenDoseStep.number(PenDoseDisplayFormatter.insulinInput(proposed)), proposed)
            }
        }
        XCTAssertEqual(PenDoseStep.roundedProposal(1.2, step: 0.1, maximum: 1.2.nextDown), 1.1)
        XCTAssertNil(PenDoseStep.roundedProposal(.nan, step: 0.1, maximum: 1.2))
    }

    func testPenProfileDanishDraftPreservesQuarterStepAndPreciseConfirmedValues() {
        var profile = PenDoseProfile.prefilledUnconfirmed
        profile.settings.penStepUnits = 0.25
        profile.settings.targetsMmol[0].value = 6.123456789012345
        profile.settings.targetsMmol[1].value = 7.750000000000001
        profile.settings.correctionMmolPerUnit = 0.12345678901234568
        profile.settings.carbohydrateRatios[1].value = 5.123456789012345
        XCTAssertTrue(profile.confirm())

        let draft = PenDoseProfileDraft(profile: profile)
        XCTAssertEqual(draft.step, "0,25")
        XCTAssertEqual(draft.targetDay, "6,123456789012345")
        XCTAssertEqual(draft.targetNight, "7,750000000000001")
        XCTAssertEqual(draft.correction, "0,12345678901234568")
        XCTAssertEqual(draft.settings, profile.settings,
                       "Opening and confirming without editing must not alter any profile value")
        XCTAssertEqual(draft.settings, profile.confirmedSettings)
    }

    func testPenDoseDanishDisplayAndCopyKeepQuarterUnitsAndUnknownValuesDistinct() {
        XCTAssertEqual(PenDoseDisplayFormatter.insulinInput(0), "0,0")
        XCTAssertEqual(PenDoseDisplayFormatter.insulinInput(2), "2,0")
        XCTAssertEqual(PenDoseDisplayFormatter.insulinInput(0.25), "0,25")
        XCTAssertEqual(PenDoseDisplayFormatter.insulinInput(2.75), "2,75")
        XCTAssertEqual(PenDoseDisplayFormatter.insulin(0.25), "0,25")
        XCTAssertEqual(PenDoseDisplayFormatter.carbs(32.5), "32,5")
        XCTAssertEqual(PenDoseDisplayFormatter.glucose(
            7.2 * PenBolusCalculator.mgdlPerMmol, mgdl: false), "7,2 mmol/L")
        XCTAssertEqual(PenDoseDisplayFormatter.glucose(100, mgdl: true), "100 mg/dL")
        XCTAssertEqual(PenDoseDisplayFormatter.number(.nan, maxDecimals: 3), "—")
        XCTAssertEqual(PenDoseDisplayFormatter.insulinInput(.infinity), "")
    }

    func testV34TreatmentStoreMigratesToV35WithLegacyMealDefaults() throws {
        let bundle = Bundle(for: TreatmentEntry.self)
        let modelDirectory = try XCTUnwrap(bundle.url(
            forResource: ConstantsCoreData.modelName, withExtension: "momd"))
        let oldModel = try XCTUnwrap(NSManagedObjectModel(contentsOf:
            modelDirectory.appendingPathComponent("xdrip v34.mom")))
        let newModel = try XCTUnwrap(NSManagedObjectModel(contentsOf:
            modelDirectory.appendingPathComponent("xdrip v35.mom")))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("xdrip-v35-migration-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: url.path + suffix)
            }
        }
        let oldCoordinator = NSPersistentStoreCoordinator(managedObjectModel: oldModel)
        let oldStore = try oldCoordinator.addPersistentStore(ofType: NSSQLiteStoreType,
            configurationName: nil, at: url, options: nil)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = oldCoordinator
        let row = NSEntityDescription.insertNewObject(forEntityName: "TreatmentEntry",
            into: oldContext)
        row.setValue(Date(timeIntervalSince1970: 1_800_000_000), forKey: "date")
        row.setValue(20.0, forKey: "value")
        row.setValue(TreatmentType.Carbs.rawValue, forKey: "treatmentType")
        row.setValue(TreatmentEntry.EmptyId, forKey: "id")
        row.setValue(false, forKey: "uploaded")
        try oldContext.save()
        oldContext.reset()
        try oldCoordinator.remove(oldStore)

        let newCoordinator = NSPersistentStoreCoordinator(managedObjectModel: newModel)
        _ = try newCoordinator.addPersistentStore(ofType: NSSQLiteStoreType,
            configurationName: nil, at: url, options: [
                NSMigratePersistentStoresAutomaticallyOption: true,
                NSInferMappingModelAutomaticallyOption: true
            ])
        let newContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        newContext.persistentStoreCoordinator = newCoordinator
        let migrated = try XCTUnwrap(newContext.fetch(TreatmentEntry.fetchRequest()).first)
        XCTAssertEqual(migrated.value, 20)
        XCTAssertNil(migrated.mealKindRaw)
        XCTAssertNil(migrated.carbohydrateDurationMinutes)
        XCTAssertEqual(migrated.effectiveCarbohydrateDurationMinutes, 240)
        XCTAssertTrue(migrated.isConfirmedMeal)
    }
    func testLegacyMealDefaultsToConfirmedNormalAndPlannedMealNeverCounts() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = core.mainManagedObjectContext
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let legacy = TreatmentEntry(date: at.addingTimeInterval(-60), value: 20,
            treatmentType: .Carbs, nightscoutEventType: nil, enteredBy: nil,
            nsManagedObjectContext: context)
        XCTAssertEqual(legacy.mealKind, .normal)
        XCTAssertEqual(legacy.effectiveCarbohydrateDurationMinutes, 240)
        XCTAssertTrue(legacy.isConfirmedMeal)
        let planned = TreatmentEntry(date: at.addingTimeInterval(30 * 60), value: 25,
            treatmentType: .Carbs, nightscoutEventType: nil, enteredBy: nil,
            nsManagedObjectContext: context)
        planned.localTreatmentUUID = UUID().uuidString
        planned.plannedMealStateRaw = TreatmentMealState.planned.rawValue
        planned.mealKindRaw = TreatmentMealKind.slow.rawValue
        planned.carbohydrateDurationMinutes = NSNumber(value: 300)
        let eligible = TherapyMetricsManager.eligibleTreatments([legacy, planned],
            policy: policy(), insulinSource: nil, carbsSource: nil,
            insulinEnabled: false, carbsEnabled: false)
        XCTAssertEqual(eligible.count, 1)
        XCTAssertTrue(eligible[0] === legacy)
        XCTAssertFalse(planned.isConfirmedMeal)
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertFalse(TreatmentEntryAccessor(coreDataManager: core)
            .getLatestTreatmentsForNightscout(limit: 20).contains(planned))
    }

    func testStatisticsCountOnlyConsumedCarbohydrates() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = core.mainManagedObjectContext
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        func carbs(_ state: TreatmentMealState?) -> TreatmentEntry {
            let row = TreatmentEntry(date: at, value: 20, treatmentType: .Carbs,
                nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
            row.plannedMealStateRaw = state?.rawValue
            return row
        }
        XCTAssertTrue(StatisticsManager.isConsumedTreatment(carbs(nil)))
        XCTAssertTrue(StatisticsManager.isConsumedTreatment(carbs(.confirmed)))
        XCTAssertFalse(StatisticsManager.isConsumedTreatment(carbs(.planned)))
        XCTAssertFalse(StatisticsManager.isConsumedTreatment(carbs(.cancelled)))
        let insulin = TreatmentEntry(date: at, value: 2, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
        XCTAssertTrue(StatisticsManager.isConsumedTreatment(insulin))
    }

    func testCutoverUsesImportedBeforeAndAppOriginAfterBoundary() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = core.mainManagedObjectContext
        let boundary = Date(timeIntervalSince1970: 1_800_000_000)
        let cutover = TreatmentSourceCutover(cutoff: boundary,
            insulinSourceBundleID: "com.mysugr", carbohydrateSourceBundleID: "com.mysugr")
        func imported(_ date: Date) -> TreatmentEntry {
            let entry = TreatmentEntry(date: date, value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
            entry.healthKitSampleUUID = UUID().uuidString
            entry.healthKitSourceBundleIdentifier = "com.mysugr"
            return entry
        }
        func local(_ date: Date) -> TreatmentEntry {
            let entry = TreatmentEntry(date: date, value: 3, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
            entry.localTreatmentUUID = UUID().uuidString
            entry.createdAt = boundary
            return entry
        }
        let oldImported = imported(boundary.addingTimeInterval(-60))
        let lateImported = imported(boundary)
        let oldLocal = local(boundary.addingTimeInterval(-60))
        let newLocal = local(boundary)
        let watch = TreatmentEntry(date: boundary, value: 3, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: "xDrip4iOS Watch", nsManagedObjectContext: context)
        watch.watchSourceUUID = UUID().uuidString
        let secondWatch = TreatmentEntry(date: boundary, value: 3, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: "xDrip4iOS Watch", nsManagedObjectContext: context)
        secondWatch.watchSourceUUID = UUID().uuidString
        let watchBasal = TreatmentEntry(date: boundary, value: 12, treatmentType: .BasalInjection,
            nightscoutEventType: nil, enteredBy: "xDrip4iOS Watch", nsManagedObjectContext: context)
        watchBasal.watchSourceUUID = UUID().uuidString
        let selected = TherapyMetricsManager.eligibleTreatments(
            [oldImported, lateImported, oldLocal, newLocal, watch, secondWatch, watchBasal], policy: policy(),
            insulinSource: nil, carbsSource: nil,
            insulinEnabled: false, carbsEnabled: false, cutover: cutover)
        XCTAssertEqual(selected.count, 4)
        XCTAssertTrue(selected.contains { $0 === oldImported })
        XCTAssertTrue(selected.contains { $0 === newLocal })
        XCTAssertTrue(selected.contains { $0 === watch })
        XCTAssertTrue(selected.contains { $0 === secondWatch }, "distinct Watch UUIDs must not deduplicate")
        XCTAssertFalse(selected.contains { $0 === watchBasal })
    }

    func testCutoverRejectsExternalTherapyPolicyInsteadOfMixingLocalAndRemoteMetrics() {
        let cutover = TreatmentSourceCutover(cutoff: Date(timeIntervalSince1970: 1_800_000_000),
            insulinSourceBundleID: "com.mysugr", carbohydrateSourceBundleID: "com.mysugr")
        XCTAssertTrue(TherapyMetricsManager.cutoverPolicyIsConsistent(policy(), cutover: cutover))
        XCTAssertFalse(TherapyMetricsManager.cutoverPolicyIsConsistent(
            policy(therapy: .nightscout), cutover: cutover))
        XCTAssertFalse(TherapyMetricsManager.cutoverPolicyIsConsistent(
            policy(therapy: .careLink), cutover: cutover))
        XCTAssertTrue(TherapyMetricsManager.cutoverPolicyIsConsistent(
            policy(therapy: .nightscout), cutover: nil))
        let suite = "TherapyRestoreGate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        XCTAssertFalse(TherapyMetricsManager.cutoverPolicyIsConsistent(
            policy(), cutover: nil, defaults: defaults))
        XCTAssertFalse(GlucoseForecastDataAdapter.sourceAllowsForecast(
            policy(), defaults: defaults))
        defaults.removeObject(forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        XCTAssertTrue(GlucoseForecastDataAdapter.sourceAllowsForecast(
            policy(), defaults: defaults))
        defaults.set(Data("{invalid json".utf8), forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertFalse(TherapyMetricsManager.cutoverPolicyIsConsistent(
            policy(), cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults))
        XCTAssertFalse(GlucoseForecastDataAdapter.sourceAllowsForecast(
            policy(), defaults: defaults))
        defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertTrue(TherapyMetricsManager.cutoverPolicyIsConsistent(
            policy(), cutover: nil, defaults: defaults))
    }

    func testPerMealDurationChangesCOBWithoutChangingBolus() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let start = at.addingTimeInterval(-60 * 60)
        let fast = TherapyTreatment(date: start, amount: 30, isIOB: false,
            carbohydrateDurationMinutes: 30)
        let slow = TherapyTreatment(date: start, amount: 30, isIOB: false,
            carbohydrateDurationMinutes: 300)
        let quick = TherapyMetricsManager.localMetric(entries: [fast], isIOB: false,
            date: at, settings: TherapyModelSettings()).value(at: at)
        let prolonged = TherapyMetricsManager.localMetric(entries: [slow], isIOB: false,
            date: at, settings: TherapyModelSettings()).value(at: at)
        XCTAssertEqual(quick, 0)
        XCTAssertGreaterThan(prolonged ?? 0, 0)
    }
    func testHomeRoutineRefreshAgesLastCompleteTreatmentsWithoutPartialInputs() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let inputs = [TherapyTreatment(date: at.addingTimeInterval(-3600), amount: 100, isIOB: true),
                      TherapyTreatment(date: at.addingTimeInterval(-3600), amount: 500, isIOB: false)]
        let settings = TherapyModelSettings()
        let startingIOB = TherapyMetricsManager.localMetric(entries: inputs, isIOB: true,
            date: at, settings: settings).formatted(isIOB: true, at: at)
        let startingCOB = TherapyMetricsManager.localMetric(entries: inputs, isIOB: false,
            date: at, settings: settings).formatted(isIOB: false, at: at)
        var presentation = RootHomeTherapyRefreshPresentation()
        presentation.record(iob: RootHomeMetricState(title: "IOB", value: startingIOB),
            cob: RootHomeMetricState(title: "COB", value: startingCOB),
            showsIOB: true, showsCOB: true, iobIsLocal: true, cobIsLocal: true,
            treatments: inputs, settings: settings, sourceSignature: "same-source",
            nonHealthRevision: 4, at: at)
        let refresh = HealthTherapyRoutineRefreshState(generation: 1, startedAt: at,
            allEnabledKindsCommitted: false)
        let advanced = at.addingTimeInterval(20)
        let held = try XCTUnwrap(presentation.retained(refresh: refresh, metricsReady: false,
            pendingCommit: nil, sourceSignature: "same-source", nonHealthRevision: 4, at: advanced))
        let expectedIOB = TherapyMetricsManager.localMetric(entries: inputs, isIOB: true,
            date: advanced, settings: settings)
        XCTAssertEqual(held.iob.value, "\(expectedIOB.number(isIOB: true, at: advanced)) \(Texts_HomeView.insulinUnit)")
        XCTAssertEqual(held.cob.value, TherapyMetricsManager.localMetric(entries: inputs, isIOB: false,
            date: advanced, settings: settings).formatted(isIOB: false, at: advanced))
        XCTAssertNotEqual(held.cob.value, startingCOB, "normal time decay continues from frozen complete inputs")
        XCTAssertEqual(held.calculatedAt, at, "the displayed provenance stays dated to the complete snapshot")
        XCTAssertNil(presentation.retained(refresh: .init(generation: 1, startedAt: at,
            allEnabledKindsCommitted: true), metricsReady: true, pendingCommit: nil,
            sourceSignature: "same-source", nonHealthRevision: 4, at: advanced))
        XCTAssertNil(presentation.retained(refresh: refresh, metricsReady: false,
            pendingCommit: nil, sourceSignature: "changed-source", nonHealthRevision: 4, at: advanced))
    }

    func testManualPendingCommitProofEndsOnWriterFailureAndSuccessfulRetry() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        let entry = TreatmentEntry(date: Date(), value: 2, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        XCTAssertTrue(core.saveChangesSynchronously())
        entry.value = 3
        try core.mainManagedObjectContext.save()
        let pending = try XCTUnwrap(manager.pendingHomeTreatmentCommitState())
        XCTAssertTrue(manager.hasUncommittedForecastInputChanges)
        XCTAssertNil(manager.pendingHomeTreatmentCommitState(at: pending.startedAt.addingTimeInterval(30)))
        NotificationCenter.default.post(name: .coreDataContextSaveFailed,
                                        object: core.privateManagedObjectContext)
        XCTAssertNil(manager.pendingHomeTreatmentCommitState())
        XCTAssertTrue(manager.hasUncommittedForecastInputChanges,
                      "a failed save remains unavailable to strict therapy calculations")
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertNil(manager.pendingHomeTreatmentCommitState())
        XCTAssertFalse(manager.hasUncommittedForecastInputChanges)
    }

    func testTreatmentMasterPreservesSummaryAndCurvePreferences() throws {
        let defaults = UserDefaults.standard
        let previous = (defaults.showTreatmentsOnChart, defaults.showTherapySummary, defaults.showIOBCOB)
        defer {
            defaults.showTreatmentsOnChart = previous.0
            defaults.showTherapySummary = previous.1
            defaults.showIOBCOB = previous.2
        }
        defaults.showTherapySummary = true
        defaults.showIOBCOB = true
        let layout = SettingsViewHomeScreenSettingsViewModel(rowGroup: .layout)
        let treatments = SettingsViewHomeScreenSettingsViewModel(rowGroup: .treatments)
        for enabled in [false, true] {
            defaults.showTreatmentsOnChart = enabled
            let summary = try XCTUnwrap(layout.settingsRows(sectionID: 0).first { $0.id == "homeScreen.showTherapySummary" })
            XCTAssertTrue(summary.isVisible)
            XCTAssertEqual(summary.isEnabled, enabled)
            let rows = treatments.settingsRows(sectionID: 1)
            let chartChildren = rows.filter { ["homeScreen.showIOBCOB", "homeScreen.renderBasalDownwards"].contains($0.id) }
            XCTAssertEqual(chartChildren.count, 2)
            XCTAssertTrue(chartChildren.allSatisfy { $0.isVisible == enabled })
            XCTAssertFalse(rows.contains { $0.id == "homeScreen.quickCarbohydrateGrams" })
            let registration = TreatmentSettingsViewModel(group: .registration).settingsRows(sectionID: 2)
            XCTAssertTrue(registration.contains { $0.id == "homeScreen.quickCarbohydrateGrams" && $0.isVisible },
                          "Quick-carbohydrate setup moved to Treatment and pen and remains independent of chart visibility")
            XCTAssertTrue(defaults.showTherapySummary)
            XCTAssertTrue(defaults.showIOBCOB)
        }
    }


    @MainActor
    func testHomeForecastSectionKeepsActionsVisibilityAndExistingSettings() throws {
        let defaults = UserDefaults.standard
        let oldHorizon = defaults.glucoseForecastHorizonMinutes
        defer { defaults.glucoseForecastHorizonMinutes = oldHorizon }
        let beforeProfile = defaults.data(forKey: PenDoseProfile.storageKey)
        let beforeSensitivity = defaults.glucoseForecastManualSensitivityMgdlPerUnit
        let beforeRatio = defaults.glucoseForecastManualCarbRatioGramsPerUnit
        let presenter = SettingsActionPresenter(router: SettingsRouter())
        let generalRows = SettingsViewGroupedSettingsViewModel.glucoseDisplay().settingsRows(sectionID: 0)
        let home = try XCTUnwrap(generalRows.first { $0.id == "glucoseDisplay.homeScreen" })
        guard case let .settingsScreen(makeHome)? = home.action else {
            return XCTFail("Home must retain the existing Settings navigation")
        }
        let sections = makeHome().makeSections(presenter)
        let forecast = try XCTUnwrap(sections.map { $0.section() }.first {
            $0.rows.contains { $0.id == "homeScreen.glucoseForecastHorizon" }
        })
        XCTAssertEqual(forecast.title, GlucoseForecastTexts.title)
        XCTAssertEqual(forecast.rows.count, 5)
        XCTAssertTrue(forecast.rows.allSatisfy { !$0.id.contains("showSensorNoise") })
        let graph = SettingsViewHomeScreenSettingsViewModel(rowGroup: .mainChart).settingsRows(sectionID: 0)
        XCTAssertFalse(graph.contains { $0.id.contains("Forecast") || $0.id.contains("forecast") })
        let allRows = sections.flatMap { $0.section().rows }
        XCTAssertEqual(Set(allRows.map(\.id)).count, allRows.count)
        for row in forecast.rows where ["homeScreen.glucoseForecastSensitivity", "homeScreen.glucoseForecastCarbRatio"].contains(row.id) {
            guard case .textEntry? = row.action else { return XCTFail("Keep the existing parameter editor") }
        }
        guard case .forecastMLTraining? = forecast.rows.first(where: { $0.id == "homeScreen.forecastMLTraining" })?.action,
              case .forecastLogExport? = forecast.rows.first(where: { $0.id == "homeScreen.forecastLogExport" })?.action,
              case let .menu(options, select)? = forecast.rows.first?.control else {
            return XCTFail("Forecast destinations and horizon picker must remain intact")
        }
        let choose = try XCTUnwrap(select)
        for (index, minutes) in [0, 60, 120].enumerated() {
            choose(index)
            XCTAssertEqual(defaults.glucoseForecastHorizonMinutes, minutes)
            XCTAssertTrue(options()[index].isSelected)
            let fresh = SettingsViewHomeScreenSettingsViewModel(rowGroup: .forecast).settingsRows(sectionID: 0)
            XCTAssertTrue(fresh.filter { ["homeScreen.glucoseForecastSensitivity", "homeScreen.glucoseForecastCarbRatio"].contains($0.id) }
                .allSatisfy { $0.isVisible == (minutes != 0) })
            XCTAssertTrue(fresh.filter { ["homeScreen.forecastMLTraining", "homeScreen.forecastLogExport"].contains($0.id) }
                .allSatisfy(\.isVisible), "Turning off drawing must not hide the existing model/export access")
        }
        XCTAssertEqual(defaults.data(forKey: PenDoseProfile.storageKey), beforeProfile)
        XCTAssertEqual(defaults.glucoseForecastManualSensitivityMgdlPerUnit, beforeSensitivity)
        XCTAssertEqual(defaults.glucoseForecastManualCarbRatioGramsPerUnit, beforeRatio)
    }

    @MainActor
    func testTreatmentHubRetainsModelOwnershipAndOpeningDoesNotWritePreferences() throws {
        let defaults = UserDefaults.standard
        let keys = [PenDoseProfile.storageKey, "localInsulinPeak", "localInsulinDuration", "localCarbDuration",
                    UserDefaults.Key.quickCarbohydrateGrams.rawValue, PizzaSplitSettings.enabledKey,
                    PizzaSplitSettings.percentageKey, PizzaSplitSettings.reminderKey]
        let previous = keys.map { defaults.object(forKey: $0) as? NSObject }
        let presenter = SettingsActionPresenter(router: SettingsRouter())
        let generalRows = SettingsViewGroupedSettingsViewModel.glucoseDisplay().settingsRows(sectionID: 0)
        let entry = try XCTUnwrap(generalRows.first { $0.id == "general.treatmentSettings" })
        XCTAssertEqual(entry.title, TherapyTexts.text("treatmentSettings"))
        guard case let .settingsScreen(makeScreen)? = entry.action else {
            return XCTFail("Keep the existing treatment navigation")
        }
        let sections = makeScreen().makeSections(presenter).map { $0.section() }
        XCTAssertEqual(sections.count, 3)
        XCTAssertTrue(sections.allSatisfy { !($0.title ?? "").isEmpty })
        let profile = try XCTUnwrap(sections[0].rows.first { $0.id == "treatments.penProfile" })
        guard case let .custom(content)? = profile.control else {
            return XCTFail("The profile must reuse the existing screen")
        }
        _ = content()
        XCTAssertNil(profile.action, "Opening the profile must not run a save action")
        XCTAssertEqual(sections[0].rows.map(\.id), ["treatments.penProfile", "homeScreen.quickCarbohydrateGrams"])
        XCTAssertEqual(sections[1].rows.map(\.id), ["treatments.insulinType"])
        XCTAssertEqual(sections[2].rows.map(\.id), ["treatments.carbDuration"])
        XCTAssertEqual(keys.map { defaults.object(forKey: $0) as? NSObject }, previous)
    }

    func testMovedQuickCarbsEditorKeepsValidationAndExactSavedAmount() throws {
        let defaults = UserDefaults.standard
        let oldAmount = defaults.object(forKey: UserDefaults.Key.quickCarbohydrateGrams.rawValue)
        let oldChart = defaults.showTreatmentsOnChart
        defer {
            defaults.set(oldAmount, forKey: UserDefaults.Key.quickCarbohydrateGrams.rawValue)
            defaults.showTreatmentsOnChart = oldChart
        }
        defaults.showTreatmentsOnChart = false
        defaults.quickCarbohydrateGrams = 12.5
        let model = TreatmentSettingsViewModel(group: .registration)
        let row = try XCTUnwrap(model.settingsRows(sectionID: 0).first { $0.id == "homeScreen.quickCarbohydrateGrams" })
        XCTAssertTrue(row.isVisible)
        XCTAssertTrue(row.isEnabled)
        guard case let .textEntry(makeEditor)? = row.action else { return XCTFail("Missing existing editor") }
        let editor = makeEditor()
        let validate = try XCTUnwrap(editor.validator)
        for invalid in ["-1", "NaN", "infinity", "abc"] {
            XCTAssertNotNil(validate(invalid))
        }
        XCTAssertNil(validate("15,25"))
        editor.action("15,25")
        XCTAssertEqual(defaults.quickCarbohydrateGrams, 15.25)
        XCTAssertTrue(try XCTUnwrap(model.settingsRows(sectionID: 0).first { $0.id == row.id }?.detail).contains("15"))
        XCTAssertNil(validate(""))
        editor.action("")
        XCTAssertNil(defaults.quickCarbohydrateGrams)
    }

    func testPumpCageRequiresSiteChangeButNotFreshDeviceStatus() {
        let model = RootHomeStateModel()
        XCTAssertNil(model.pumpState(deviceStatus: nil, latestSiteChangeDate: nil).cage)
        let pump = model.pumpState(deviceStatus: nil, latestSiteChangeDate: now.addingTimeInterval(-3600),
                                   referenceDate: now, usesRelativeCageTime: false)
        XCTAssertNotNil(pump.cage)
        XCTAssertNotEqual(pump.cage?.value, "-")
    }

    func testLiveActivityMetricsPreferenceIsIndependentOfChartPreference() {
        let suite = "LiveActivityMetricsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(defaults.liveActivityShowIOBCOB)
        defaults.showIOBCOB = false
        XCTAssertTrue(defaults.liveActivityShowIOBCOB)
        defaults.liveActivityShowIOBCOB = false
        defaults.showIOBCOB = true
        XCTAssertFalse(defaults.liveActivityShowIOBCOB)
    }

    func testLiveActivityMetricsVisibilityPreservesStatusAndOldPayloads() throws {
        let status = AIDStatus(condition: .active, style: .loop, statusUpdatedAt: .now,
            lastActivityAt: .now, iob: 1.8, cob: 18, statusTitle: "Looping", staleStatusTitle: "No data")
        var state = XDripWidgetAttributes.ContentState(bgReadingValues: [120], bgReadingDates: [.now],
            isMgDl: true, slopeOrdinal: 4, deltaValueInUserUnit: 0,
            urgentLowLimitInMgDl: 55, lowLimitInMgDl: 70, highLimitInMgDl: 180,
            urgentHighLimitInMgDl: 250, liveActivityType: .large, aidStatus: status)
        XCTAssertTrue(state.showsTherapyMetrics)
        state.showIOBCOB = false
        XCTAssertFalse(state.showsTherapyMetrics)
        XCTAssertNotNil(state.deviceStatusIconImage())
        let encoded = try JSONEncoder().encode(state)
        XCTAssertFalse(try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self, from: encoded).showsTherapyMetrics)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "showIOBCOB")
        let decoded = try JSONDecoder().decode(XDripWidgetAttributes.ContentState.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(decoded.showsTherapyMetrics)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var settings: TherapyModelSettings {
        TherapyModelSettings()
    }
    private func policy(therapy: TherapyDataSourceType = .none, follow: NightscoutFollowType = .none) -> DataFlowPolicy {
        DataFlowPolicy(isMaster: therapy != .careLink, followerDataSource: .careLink,
            therapyDataSourceSelection: therapy, nightscoutEnabled: therapy == .nightscout,
            masterUploadsGlucoseToNightscout: false, followerUploadsGlucoseToNightscout: false,
            nightscoutFollowType: follow)
    }
    private func entry(_ amount: Double, minutesAgo: Double = 0, isIOB: Bool = true) -> TherapyTreatment {
        TherapyTreatment(date: now.addingTimeInterval(-minutesAgo * 60), amount: amount, isIOB: isIOB)
    }
    private func metric(_ entries: [TherapyTreatment]?, isIOB: Bool = true, at date: Date? = nil) -> TherapyMetricState {
        TherapyMetricsManager.localMetric(entries: entries, isIOB: isIOB, date: date ?? now, settings: settings)
    }

    // Values generated by executing the pinned oref0 JS with JavaScriptCore, not the Swift port.
    func testOpenAPSReferenceParity() {
        let reference: [(Double, Double)] = [(0, 1), (15, 0.9788245454057859), (30, 0.9249701856314995),
            (60, 0.7640057035577161), (75, 0.6726398904581075), (120, 0.41057994214803406),
            (180, 0.15879641537283806), (240, 0.032924868796628814), (299, 0.00000741451802288573), (300, 0)]
        for (minutes, expected) in reference {
            XCTAssertEqual(TherapyCalculations.insulinRemaining(units: 1, minutes: minutes, duration: 300, peak: 75), expected, accuracy: 1e-12)
        }
    }

    func testInsulinBoundariesAndContinuousTime() {
        XCTAssertEqual(TherapyCalculations.insulinRemaining(units: 3, minutes: -1, duration: 300, peak: 75), 0)
        XCTAssertEqual(TherapyCalculations.insulinRemaining(units: 3, minutes: 0, duration: 300, peak: 75), 3)
        XCTAssertEqual(TherapyCalculations.insulinRemaining(units: 3, minutes: 301, duration: 300, peak: 75), 0)
        XCTAssertNotEqual(TherapyCalculations.insulinRemaining(units: 3, minutes: 60.1, duration: 300, peak: 75),
                          TherapyCalculations.insulinRemaining(units: 3, minutes: 60.2, duration: 300, peak: 75))
    }

    func testEveryAllowedInsulinCombinationIsBoundedAndMonotonic() {
        for duration in stride(from: 180.0, through: 600, by: 30) {
            for peak in stride(from: 35.0, through: 120, by: 5) where peak * 2 < duration {
                var previous = 1.0
                for minute in stride(from: 0.0, through: duration, by: 0.5) {
                    let remaining = TherapyCalculations.insulinRemaining(units: 1, minutes: minute, duration: duration, peak: peak)
                    XCTAssertTrue(remaining.isFinite)
                    XCTAssertGreaterThanOrEqual(remaining, 0)
                    XCTAssertLessThanOrEqual(remaining, previous + 1e-12)
                    previous = remaining
                }
                XCTAssertEqual(previous, 0)
            }
        }
    }

    func testLoopKitAbsorptionBoundaries() {
        // Pinned PiecewiseLinearAbsorption: rise=.15, fall=.5, scale=2/1.35.
        let reference: [(Double, Double)] = [(-1, 0), (0, 60), (10, 60),
            (37, 53.333333333333336), (100, 22.22222222222222), (190, 0), (250, 0)]
        for (minute, grams) in reference {
            XCTAssertEqual(TherapyCalculations.carbsRemaining(grams: 60, minutes: minute, duration: 180), grams, accuracy: 1e-10)
        }
    }

    func testCarbDurationsAreMonotonicAndScaleWithMealSize() {
        for duration in stride(from: 60.0, through: 480, by: 30) {
            var previous = 10.0
            for minute in stride(from: 0.0, through: duration + 10, by: 1) {
                let remaining = TherapyCalculations.carbsRemaining(grams: 10, minutes: minute, duration: duration)
                XCTAssertLessThanOrEqual(remaining, previous + 1e-12)
                XCTAssertGreaterThanOrEqual(remaining, 0)
                XCTAssertEqual(TherapyCalculations.carbsRemaining(grams: 20, minutes: minute, duration: duration), remaining * 2, accuracy: 1e-12)
                previous = remaining
            }
            XCTAssertEqual(previous, 0)
        }
    }

    func testDefaultInsulinRemainsActiveBeyondFiveHoursAndEndsAtTen() throws {
        XCTAssertTrue(settings.validInsulin)
        for preset in TherapyInsulinPreset.allCases {
            var model = settings
            model.insulinPeak = preset.peak
            let tail = TherapyMetricsManager.localMetric(entries: [entry(2, minutesAgo: 301)],
                isIOB: true, date: now, settings: model)
            XCTAssertGreaterThan(try XCTUnwrap(tail.value(at: now)), 0)
            for elapsed in [600.0, 601.0] {
                let finished = TherapyMetricsManager.localMetric(entries: [entry(2, minutesAgo: elapsed)],
                    isIOB: true, date: now, settings: model)
                XCTAssertEqual(finished.value(at: now), 0)
                XCTAssertTrue(finished.isVisible(at: now))
            }
        }
    }

    func testOverlappingTreatmentsAreSummedWithoutAmountTimeDeduplication() throws {
        let treatments = [entry(2), entry(2), entry(30, isIOB: false), entry(20, isIOB: false)]
        XCTAssertEqual(try XCTUnwrap(metric(treatments).value(at: now)), 4)
        XCTAssertEqual(try XCTUnwrap(metric(treatments, isIOB: false).value(at: now)), 50)
    }

    func testVisibilityIsSharedAndExpiresAtExactly24Hours() throws {
        let treatments = [entry(2, minutesAgo: 1439)]
        XCTAssertEqual(try XCTUnwrap(metric(treatments).value(at: now)), 0)
        XCTAssertEqual(try XCTUnwrap(metric(treatments, isIOB: false).value(at: now)), 0)
        XCTAssertTrue(metric(treatments).isVisible(at: now.addingTimeInterval(59)))
        XCTAssertFalse(metric(treatments).isVisible(at: now.addingTimeInterval(60)))
        XCTAssertEqual(metric(treatments, at: now.addingTimeInterval(60)).reason, .noTreatments)
    }

    func testHistoricalVisibilityBeforeAndAfterTreatmentDoesNotCountItEarly() throws {
        let treatment = entry(2, minutesAgo: 3 * 24 * 60)
        let window = TherapyModelSettings.visibilityInterval
        func historical(_ offset: TimeInterval, isIOB: Bool = true) -> TherapyMetricState {
            TherapyMetricsManager.localMetric(entries: [treatment], isIOB: isIOB,
                date: treatment.date.addingTimeInterval(offset), settings: settings, currentDate: now)
        }
        XCTAssertEqual(historical(-window).reason, .noTreatments)
        let before = treatment.date.addingTimeInterval(-window + 1)
        XCTAssertEqual(try XCTUnwrap(historical(-window + 1).value(at: before)), 0)
        XCTAssertEqual(try XCTUnwrap(historical(-window + 1, isIOB: false).value(at: before)), 0)
        XCTAssertEqual(try XCTUnwrap(historical(0).value(at: treatment.date)), 2)
        XCTAssertEqual(try XCTUnwrap(historical(window - 1).value(at: treatment.date.addingTimeInterval(window - 1))), 0)
        XCTAssertEqual(historical(window).reason, .noTreatments)
    }

    func testRecentTreatmentKeepsBothLocalMetricsVisibleThroughoutHistory() throws {
        let date = now.addingTimeInterval(-10 * TherapyModelSettings.visibilityInterval)
        for isIOB in [true, false] {
            let state = TherapyMetricsManager.localMetric(entries: [], isIOB: isIOB, date: date,
                settings: settings, currentDate: now, recentEntries: [entry(20, isIOB: false)])
            XCTAssertEqual(try XCTUnwrap(state.value(at: date)), 0)
        }
        let failed = TherapyMetricsManager.localMetric(entries: [], isIOB: true, date: date,
            settings: settings, currentDate: now, recentEntries: nil)
        XCTAssertEqual(failed.reason, .readFailed)
    }

    func testUnconfirmedLocalHistoryNeverShowsTheRow() {
        for isIOB in [true, false] {
            for entries: [TherapyTreatment]? in [nil, [], nil, []] {
                let state = metric(entries, isIOB: isIOB)
                XCTAssertFalse(state.isVisible(at: now))
                XCTAssertNil(state.value(at: now))
            }
            let missingRecent = TherapyMetricsManager.localMetric(entries: [], isIOB: isIOB,
                date: now, settings: settings, currentDate: now, recentEntries: nil)
            XCTAssertFalse(missingRecent.isVisible(at: now))
            XCTAssertEqual(missingRecent.reason, .readFailed)
        }
    }

    func testConfirmedLocalWindowStaysVisibleDuringIncompleteReads() {
        let historicalDate = now.addingTimeInterval(-10 * TherapyModelSettings.visibilityInterval)
        for isIOB in [true, false] {
            let loading = TherapyMetricsManager.localMetric(entries: nil, isIOB: isIOB,
                date: historicalDate, settings: settings, currentDate: now,
                recentEntries: [entry(20, isIOB: false)])
            XCTAssertTrue(loading.isVisible(at: historicalDate))
            XCTAssertNil(loading.value(at: historicalDate))
            XCTAssertEqual(loading.reason, .readFailed)
            let loaded = TherapyMetricsManager.localMetric(entries: [], isIOB: isIOB,
                date: historicalDate, settings: settings, currentDate: now,
                recentEntries: [entry(20, isIOB: false)])
            XCTAssertTrue(loaded.isVisible(at: historicalDate))
            XCTAssertEqual(loaded.value(at: historicalDate), 0)
            let missingRecent = TherapyMetricsManager.localMetric(entries: [entry(2)], isIOB: isIOB,
                date: now, settings: settings, currentDate: now, recentEntries: nil)
            XCTAssertTrue(missingRecent.isVisible(at: now))
            XCTAssertNil(missingRecent.value(at: now))
        }
    }

    func testHomeKeepsConfirmedTherapyStripDuringCacheMissWithoutReusingAmount() throws {
        let confirmed = metric([entry(2)])
        let deadline = try XCTUnwrap(confirmed.visibilityDeadline)
        let cacheMiss = metric(nil)
        XCTAssertEqual(cacheMiss.reason, .readFailed)
        XCTAssertFalse(cacheMiss.isVisible(at: now))
        XCTAssertEqual(RootHomeStateModel.retainingConfirmedLocalVisibility(cacheMiss, from: nil, at: now), cacheMiss)

        let waiting = RootHomeStateModel.retainingConfirmedLocalVisibility(cacheMiss, from: confirmed, at: now)
        XCTAssertTrue(waiting.isVisible(at: now))
        XCTAssertNil(waiting.value(at: now))
        XCTAssertNil(waiting.amount)
        XCTAssertEqual(waiting.formatted(isIOB: true, at: now), "- U")

        let loaded = metric([entry(1)])
        XCTAssertEqual(RootHomeStateModel.retainingConfirmedLocalVisibility(loaded, from: waiting, at: now), loaded)
        let expired = RootHomeStateModel.retainingConfirmedLocalVisibility(cacheMiss, from: confirmed, at: deadline)
        XCTAssertFalse(expired.isVisible(at: deadline))
        XCTAssertNil(expired.visibilityDeadline)
    }

    func testHomeShowsRecentConfirmedLocalValueAsLastCalculatedDuringShortRefresh() {
        var presentation = RootHomeLocalMetricPresentation()
        let confirmed = metric([entry(2)])
        let input = RootHomeMetricState(title: "IOB", value: "- \(Texts_HomeView.insulinUnit)")
        let initial = presentation.display(confirmed, in: input, sourceSignature: "local-a",
            isIOB: true, at: now)
        XCTAssertEqual(initial.value, "2 \(Texts_HomeView.insulinUnit)")
        XCTAssertNil(initial.lastCalculatedAt)

        let firstRefresh = presentation.display(metric(nil), in: input, sourceSignature: "local-a",
            isIOB: true, at: now.addingTimeInterval(10))
        XCTAssertEqual(firstRefresh.value, "2 \(Texts_HomeView.insulinUnit)")
        XCTAssertEqual(firstRefresh.lastCalculatedAt, now)
        // Repeated foreground publications must not lose the last confirmed Home value.
        let repeatedRefresh = presentation.display(metric(nil), in: input, sourceSignature: "local-a",
            isIOB: true, at: now.addingTimeInterval(30))
        XCTAssertEqual(repeatedRefresh.value, "2 \(Texts_HomeView.insulinUnit)")
        XCTAssertEqual(repeatedRefresh.lastCalculatedAt, now)

        let completed = presentation.display(metric([entry(1)]), in: input,
            sourceSignature: "local-a", isIOB: true, at: now.addingTimeInterval(31))
        XCTAssertNotEqual(completed.value, "- \(Texts_HomeView.insulinUnit)")
        XCTAssertNil(completed.lastCalculatedAt)
        XCTAssertEqual(completed.valueColor, ConstantsAppColors.primaryText)
        XCTAssertNil(metric(nil).value(at: now), "The underlying clinical metric must remain unavailable")
    }

    func testHomeClearsLastCalculatedValuesWhenTreatmentsChangeDuringReadFailure() {
        let model = RootHomeStateModel()
        let initialSignature = model.currentLocalTherapySourceSignature()
        let shared = TherapyMetricsManager.shared
        var iobPresentation = RootHomeLocalMetricPresentation()
        var cobPresentation = RootHomeLocalMetricPresentation()
        let iobInput = RootHomeMetricState(title: "IOB", value: "- \(Texts_HomeView.insulinUnit)")
        let cobInput = RootHomeMetricState(title: "COB", value: "- g")
        _ = iobPresentation.display(metric([entry(2)]), in: iobInput,
            sourceSignature: initialSignature, isIOB: true, at: now)
        _ = cobPresentation.display(metric([entry(20, isIOB: false)], isIOB: false), in: cobInput,
            sourceSignature: initialSignature, isIOB: false, at: now)

        shared.invalidate(treatmentsChanged: false)
        XCTAssertEqual(model.currentLocalTherapySourceSignature(), initialSignature,
            "A status-only refresh must not discard confirmed treatment amounts")
        let waitingIOB = iobPresentation.display(metric(nil), in: iobInput,
            sourceSignature: initialSignature, isIOB: true, at: now.addingTimeInterval(5))
        XCTAssertEqual(waitingIOB.value, "2 \(Texts_HomeView.insulinUnit)")
        XCTAssertEqual(waitingIOB.lastCalculatedAt, now)

        shared.invalidate()
        let changedSignature = model.currentLocalTherapySourceSignature()
        XCTAssertNotEqual(changedSignature, initialSignature)
        let staleIOB = iobPresentation.display(metric(nil), in: iobInput,
            sourceSignature: changedSignature, isIOB: true, at: now.addingTimeInterval(10))
        let staleCOB = cobPresentation.display(metric(nil, isIOB: false), in: cobInput,
            sourceSignature: changedSignature, isIOB: false, at: now.addingTimeInterval(10))
        XCTAssertEqual(staleIOB.value, "- \(Texts_HomeView.insulinUnit)")
        XCTAssertEqual(staleCOB.value, "- g")
        XCTAssertNil(staleIOB.lastCalculatedAt)
        XCTAssertNil(staleCOB.lastCalculatedAt)
        XCTAssertEqual(metric(nil).reason, .readFailed)
    }

    func testHomeDoesNotRetainValueAfterAgeSourceOrDefinitiveInputChange() {
        let input = RootHomeMetricState(title: "COB", value: "- g")
        let confirmed = metric([entry(20, isIOB: false)], isIOB: false)
        let loading = metric(nil, isIOB: false)
        var presentation = RootHomeLocalMetricPresentation()
        _ = presentation.display(confirmed, in: input, sourceSignature: "local-a", isIOB: false, at: now)

        let expired = presentation.display(loading, in: input, sourceSignature: "local-a",
            isIOB: false, at: now.addingTimeInterval(RootHomeLocalMetricPresentation.maximumRetainedAge))
        XCTAssertEqual(expired.value, "- g")
        XCTAssertNil(expired.lastCalculatedAt)

        _ = presentation.display(confirmed, in: input, sourceSignature: "local-a", isIOB: false, at: now)
        let changedSource = presentation.display(loading, in: input, sourceSignature: "local-b",
            isIOB: false, at: now.addingTimeInterval(5))
        XCTAssertEqual(changedSource.value, "- g")

        _ = presentation.display(confirmed, in: input, sourceSignature: "local-a", isIOB: false, at: now)
        let noTreatments = presentation.display(metric([], isIOB: false), in: input,
            sourceSignature: "local-a", isIOB: false, at: now.addingTimeInterval(5))
        XCTAssertEqual(noTreatments.value, "- g")
        let laterReadFailure = presentation.display(loading, in: input,
            sourceSignature: "local-a", isIOB: false, at: now.addingTimeInterval(6))
        XCTAssertNil(laterReadFailure.lastCalculatedAt)
    }

    func testLocalValuesHaveNoApproximationSymbol() {
        XCTAssertEqual(metric([entry(2)]).formatted(isIOB: true, at: now), "2 U")
        XCTAssertEqual(metric([entry(20, isIOB: false)], isIOB: false).formatted(isIOB: false, at: now), "20 g")
        XCTAssertEqual(metric([entry(2, minutesAgo: settings.insulinDuration + 1)]).formatted(isIOB: true, at: now), "0 U")
    }

    func testNoHistoryAndReadFailureAreDifferent() {
        XCTAssertEqual(metric([]).reason, .noTreatments)
        XCTAssertFalse(metric([]).isVisible(at: now))
        XCTAssertEqual(metric(nil).reason, .readFailed)
        XCTAssertNil(metric(nil).value(at: now))
    }

    func testFutureAndInvalidAmountsDoNotEnableVisibility() {
        let treatments = [entry(2, minutesAgo: -1), entry(.nan), entry(.infinity), entry(-2), entry(0)]
        XCTAssertEqual(metric(treatments).reason, .noTreatments)
    }

    func testLocalSnapshotExpiresAt17Minutes() {
        let snapshot = metric([entry(2)])
        XCTAssertNotNil(snapshot.value(at: now.addingTimeInterval(1019)))
        XCTAssertNil(snapshot.value(at: now.addingTimeInterval(1020)))
        XCTAssertTrue(snapshot.isVisible(at: now.addingTimeInterval(1020)))
        XCTAssertNil(snapshot.value(at: now.addingTimeInterval(-61)))
    }

    func testCareLinkIOBAndLocalCOBAreIndependent() throws {
        let external = AIDStatus(condition: .active, style: .careLinkIOB, statusUpdatedAt: now,
            lastActivityAt: now, iob: 1.5, cob: nil, statusTitle: "", staleStatusTitle: "")
        let result = TherapyMetricsManager.resolve(at: now, external: external, policy: policy(therapy: .careLink),
            settings: settings, entries: [entry(10), entry(30, isIOB: false)])
        XCTAssertEqual(result.iob.source, .careLink)
        XCTAssertEqual(try XCTUnwrap(result.iob.value(at: now)), 1.5)
        XCTAssertEqual(result.cob.source, .local)
        XCTAssertEqual(try XCTUnwrap(result.cob.value(at: now)), 30)
    }

    func testExternalOutagesNeverUseLocalFallback() {
        for source in [TherapyDataSourceType.careLink, .nightscout] {
            let result = TherapyMetricsManager.resolve(at: now, external: nil,
                policy: policy(therapy: source, follow: .openAPS), settings: settings,
                entries: [entry(10), entry(30, isIOB: false)])
            XCTAssertNil(result.iob.value(at: now))
            XCTAssertEqual(result.iob.reason, .missingExternalData)
            if source == .nightscout {
                XCTAssertNil(result.cob.value(at: now))
                XCTAssertEqual(result.cob.reason, .missingExternalData)
            }
        }
    }

    func testExternalNegativeAndZeroValuesDoNotRequireTreatments() throws {
        let status = AIDStatus(condition: .active, style: .loop, statusUpdatedAt: now,
            lastActivityAt: now, iob: -0.5, cob: 0, statusTitle: "", staleStatusTitle: "")
        let result = TherapyMetricsManager.resolve(at: now, external: status,
            policy: policy(therapy: .nightscout, follow: .openAPS), settings: settings, entries: [])
        XCTAssertEqual(try XCTUnwrap(result.iob.value(at: now)), -0.5)
        XCTAssertEqual(try XCTUnwrap(result.cob.value(at: now)), 0)
        XCTAssertTrue(result.cob.isVisible(at: now))
        XCTAssertNil(result.iob.value(at: now.addingTimeInterval(1020)))
    }

    func testDefaultSettingsCalculateAutomaticallyAndInvalidCombinationsAreRejected() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let value = TherapyModelSettings(defaults: defaults)
        XCTAssertNotNil(TherapyMetricsManager.localMetric(entries: [entry(2)], isIOB: true, date: now, settings: value).value(at: now))
        XCTAssertEqual(value.insulinDuration, 600)
        XCTAssertEqual(value.insulinPeak, 75)
        XCTAssertEqual(value.carbDuration, 240)
        var invalid = settings
        invalid.insulinDuration = 180
        invalid.insulinPeak = 90
        XCTAssertFalse(invalid.validInsulin)
        XCTAssertEqual(TherapyMetricsManager.localMetric(entries: [entry(2)], isIOB: true, date: now, settings: invalid).reason, .invalidSettings)
    }

    func testLegacyDisabledPreferencesDoNotSuppressAutomaticMetrics() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "calculateLocalIOB")
        defaults.set(false, forKey: "calculateLocalCOB")
        defaults.set(55.0, forKey: "localInsulinPeak")
        defaults.set(300.0, forKey: "localCarbDuration")
        let savedSettings = TherapyModelSettings(defaults: defaults)
        let entries = [entry(2), entry(20, isIOB: false)]
        let local = TherapyMetricsManager.resolve(at: now, external: nil, policy: policy(), settings: savedSettings, entries: entries)
        XCTAssertEqual(local.iob.value(at: now), 2)
        XCTAssertEqual(local.cob.value(at: now), 20)
        XCTAssertEqual(savedSettings.insulinPeak, 55)
        XCTAssertEqual(savedSettings.carbDuration, 300)

        let external = TherapyMetricsManager.resolve(at: now, external: nil,
            policy: policy(therapy: .nightscout, follow: .openAPS), settings: savedSettings, entries: entries)
        XCTAssertEqual(external.iob.reason, .missingExternalData)
        XCTAssertEqual(external.cob.reason, .missingExternalData)
        XCTAssertNil(external.iob.value(at: now))
        XCTAssertNil(external.cob.value(at: now))
        XCTAssertEqual(TherapyModelSettings(defaults: defaults), savedSettings)
    }

    func testSourceSwitchDoesNotMutateLocalPreferences() {
        let result = TherapyMetricsManager.resolve(at: now, external: nil, policy: policy(), settings: settings, entries: [entry(2)])
        XCTAssertEqual(result.iob.source, .local)
        XCTAssertNotNil(result.iob.value(at: now))
        XCTAssertEqual(settings.insulinPeak, 75)
    }

    func testSharedPayloadRoundTripAndLegacyWatchPayload() throws {
        let snapshot = TherapyMetricsSnapshot(iob: metric([entry(2)]), cob: metric([], isIOB: false))
        XCTAssertEqual(try JSONDecoder().decode(TherapyMetricsSnapshot.self, from: JSONEncoder().encode(snapshot)), snapshot)
        var status = WatchStatus()
        status.therapyMetrics = snapshot
        let data = try JSONEncoder().encode(status)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "therapyMetrics")
        let legacy = try JSONDecoder().decode(WatchStatus.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(legacy.therapyMetrics)
    }

    @MainActor func testStoredInputSelectionExcludesBasalAndDeletedEntriesAndPreservesDuplicates() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        for type in [TreatmentType.Insulin, .Insulin, .Carbs, .BasalInjection, .Basal, .AutomaticBasal] {
            _ = TreatmentEntry(date: now, value: 2, treatmentType: type, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        }
        let deleted = TreatmentEntry(date: now, value: 99, treatmentType: .Insulin, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        deleted.treatmentdeleted = true
        XCTAssertTrue(core.saveChangesSynchronously())
        let entries = try await readInputs(manager)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(try XCTUnwrap(metric(entries).value(at: now)), 4)
        deleted.treatmentdeleted = false
        XCTAssertTrue(core.saveChangesSynchronously())
        let changed = try await readInputs(manager)
        XCTAssertEqual(changed.count, 4)
        XCTAssertEqual(try XCTUnwrap(metric(changed).value(at: now)), 103)
    }
    func testChartKeepsZeroHistoryAndJumpsAtTreatmentWithoutBridgingHiddenIntervals() {
        let entries = [entry(2, minutesAgo: 60)]
        let start = now.addingTimeInterval(-7200)
        let end = now.addingTimeInterval(86400)
        let result = TherapyMetricsManager.chartSeries(entries: entries, statuses: [], policy: policy(), settings: settings, start: start, end: end)
        XCTAssertFalse(result.cob.isEmpty)
        XCTAssertTrue(result.cob.allSatisfy { $0.amount == 0 })
        XCTAssertEqual(result.iob.first?.date, start)
        XCTAssertEqual(result.iob.first?.amount, 0)
        XCTAssertEqual(result.iob.filter { $0.date == entries[0].date }.map(\.amount), [0, 2])
        XCTAssertEqual(result.iob.last?.amount, 0)
        XCTAssertLessThan(result.iob.last!.date, entries[0].date.addingTimeInterval(86400))
        let second = entry(1)
        let overlapping = TherapyMetricsManager.chartSeries(entries: entries + [second], statuses: [], policy: policy(), settings: settings, start: start, end: end)
        let before = overlapping.iob.last { $0.date < now }
        let after = overlapping.iob.first { $0.date == now }
        XCTAssertEqual(before?.segment, after?.segment)
        let jump = overlapping.iob.filter { $0.date == now }
        XCTAssertEqual(jump.count, 2)
        XCTAssertEqual(jump[1].amount - jump[0].amount, 1, accuracy: 1e-12)
        XCTAssertGreaterThan(jump[0].amount, 0)
        XCTAssertEqual(Set(overlapping.iob.map(\.id)).count, overlapping.iob.count)
    }

    private func status(_ minute: Double, _ iob: Double?, calculatedMinute: Double? = nil) -> NightscoutDeviceStatusSnapshot {
        let date = now.addingTimeInterval(minute * 60)
        return NightscoutDeviceStatusSnapshot(id: "\(minute)", createdAt: date, updatedDate: date, lastCheckedDate: date, lastLoopDate: date, timestamp: calculatedMinute.map { now.addingTimeInterval($0 * 60) }, device: nil, appVersion: nil, activeProfile: nil, iob: iob, cob: nil, eventualBG: nil, currentTarget: nil, isf: nil, insulinReq: nil, bolusVolume: nil, rate: nil, duration: nil, reason: nil, sensitivityRatio: nil, tdd: nil, error: nil, overrideActive: nil, overrideName: nil, overrideMinValue: nil, overrideMaxValue: nil, overrideMultiplier: nil, pumpBatteryPercent: nil, pumpReservoir: nil, pumpIsBolusing: nil, pumpIsSuspended: nil, pumpStatus: nil, pumpStatusTimestamp: nil, pumpManufacturer: nil, pumpModel: nil, uploaderBatteryPercent: nil, uploaderIsCharging: nil)
    }

    func testExternalChartIgnoresIncompleteRowsAndJoinsShortGaps() {
        let records = [status(40, 1), status(5, nil), status(15, 2), status(10, nil), status(5, 0), status(0, -1)]
        let result = TherapyMetricsManager.chartSeries(entries: [entry(99), entry(99, isIOB: false)], statuses: records,
            policy: policy(therapy: .nightscout, follow: .openAPS), settings: settings,
            start: now, end: now.addingTimeInterval(3600))
        XCTAssertEqual(result.iob.map(\.amount), [-1, 0, 2, 1, 1])
        XCTAssertEqual(result.iob[0].segment, result.iob[2].segment)
        XCTAssertEqual(result.iob[2].segment, result.iob[3].segment)
        XCTAssertLessThan(result.iob.last!.date, now.addingTimeInterval(57 * 60))
        XCTAssertEqual(Set(result.iob.map(\.id)).count, result.iob.count)
        XCTAssertTrue(result.cob.isEmpty)

        let clippedStart = now.addingTimeInterval(2.5 * 60)
        let clipped = TherapyMetricsManager.externalChartPoints(statuses: records, isIOB: true,
            start: clippedStart, end: now.addingTimeInterval(20 * 60))
        XCTAssertEqual(clipped.first?.date, clippedStart)
        XCTAssertEqual(clipped.first?.amount, -0.5)
        XCTAssertEqual(clipped.last?.date, now.addingTimeInterval(20 * 60))
        XCTAssertEqual(clipped.last?.amount, 2)

        let expired = TherapyMetricsManager.externalChartPoints(statuses: [status(0, 2)], isIOB: true,
            start: now.addingTimeInterval(17 * 60), end: now.addingTimeInterval(20 * 60))
        XCTAssertTrue(expired.isEmpty)
        let careLink = TherapyMetricsManager.chartSeries(entries: [entry(99), entry(30, isIOB: false)], statuses: [status(0, 2)],
            policy: policy(therapy: .careLink), settings: settings, start: now, end: now.addingTimeInterval(5 * 60))
        XCTAssertTrue(careLink.iob.allSatisfy { $0.amount == 2 })
        XCTAssertEqual(careLink.cob.last?.amount, 30)
        let repeatedCycles = [status(0, 2, calculatedMinute: 0), status(2, 2, calculatedMinute: 0),
            status(5, 1.8, calculatedMinute: 5), status(7, 1.8, calculatedMinute: 5),
            status(10, 1.9, calculatedMinute: 10)]
        let cycles = TherapyMetricsManager.externalChartPoints(statuses: repeatedCycles, isIOB: true,
            start: now, end: now.addingTimeInterval(10 * 60))
        XCTAssertEqual(cycles.map { $0.date.timeIntervalSince(now) / 60 }, [0, 5, 10])
        // Preserve a real increase in net AID IOB, even without a bolus treatment.
        XCTAssertEqual(cycles.map(\.amount), [2, 1.8, 1.9])
        let staleRepeat = TherapyMetricsManager.externalChartPoints(statuses: [status(20, 2, calculatedMinute: 0)],
            isIOB: true, start: now.addingTimeInterval(18 * 60), end: now.addingTimeInterval(25 * 60))
        XCTAssertTrue(staleRepeat.isEmpty)
    }

    func testCombinedPlotPreferenceDefaultsOnAndPreservesExplicitOff() throws {
        let suite = "TherapyToggle-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(defaults.showIOBCOB)
        defaults.showIOBCOB = false
        XCTAssertFalse(defaults.showIOBCOB)
        defaults.showIOBCOB = true
        XCTAssertTrue(defaults.showIOBCOB)
    }

    func testStatusHistoryCacheOnlyFetchesMissingEdgesAndResetsBySourceOrRevision() {
        var cache = TherapyStatusHistoryCache()
        let records = [0.0, 5, 10, 15, 20, 25, 30].map { status($0, $0) }
        var requests: [(Double, Double)] = []
        func load(_ from: Double, _ to: Double, key: String = "trio-1") -> [NightscoutDeviceStatusSnapshot] {
            cache.load(key: key, from: now.addingTimeInterval(from * 60), to: now.addingTimeInterval(to * 60)) { start, end in
                requests.append((start.timeIntervalSince(now) / 60, end.timeIntervalSince(now) / 60))
                return records.filter { $0.createdAt >= start && $0.createdAt <= end }
            }
        }
        XCTAssertEqual(load(10, 20).count, 3)
        XCTAssertEqual(load(12, 18).count, 1)
        XCTAssertEqual(requests.count, 1)
        let expanded = load(5, 25)
        XCTAssertEqual(requests.map { $0.0 }, [10, 5, 20])
        XCTAssertEqual(requests.map { $0.1 }, [20, 10, 25])
        XCTAssertEqual(expanded.count, 5)
        XCTAssertEqual(Set(expanded.map(\.id)).count, 5)
        _ = load(5, 25, key: "carelink-1")
        XCTAssertEqual(requests.count, 4)
        _ = load(5, 25, key: "carelink-2")
        XCTAssertEqual(requests.count, 5)
        XCTAssertTrue(load(100, 110, key: "carelink-2").isEmpty)
        XCTAssertEqual(requests.count, 6)
    }

    func testBufferedTherapyClippingInterpolatesEdgesWithoutBridgingGaps() {
        let points = [TherapyChartPoint(date: now, amount: 4, segment: 0),
            TherapyChartPoint(date: now.addingTimeInterval(600), amount: 2, segment: 0),
            TherapyChartPoint(date: now.addingTimeInterval(1800), amount: 1, segment: 1)]
        let series = TherapyChartSeries(iob: points)
        let clipped = series.clipped(from: now.addingTimeInterval(300), to: now.addingTimeInterval(450))
        XCTAssertEqual(clipped.iob.map(\.amount), [3, 2.5])
        XCTAssertTrue(series.clipped(from: now.addingTimeInterval(900), to: now.addingTimeInterval(1200)).iob.isEmpty)
    }

    func testTreatmentSettingsDisableOnlyExternallyOwnedOptions() throws {
        for source in [policy(), policy(therapy: .careLink), policy(therapy: .nightscout, follow: .openAPS)] {
            for (group, external) in [(TreatmentSettingsViewModel.Group.insulin, source.externalIOBSource), (.carbs, source.externalCOBSource)] {
                let model = TreatmentSettingsViewModel(group: group, policyProvider: { source })
                let row = try XCTUnwrap(model.settingsRows(sectionID: 0).first)
                XCTAssertFalse(try XCTUnwrap(model.sectionTitle()).isEmpty)
                XCTAssertEqual(row.isEnabled, external == nil)
                if external != nil {
                    XCTAssertEqual(row.detail, TherapyTexts.text("automatic"))
                    XCTAssertNil(row.control)
                    XCTAssertNil(model.sectionFooter())
                } else {
                    XCTAssertNotNil(row.control)
                    XCTAssertNotNil(model.sectionFooter())
                }
            }
        }
    }

    func testNamedInsulinAndSimpleCarbSettingsResolveLegacyPreferences() throws {
        let suite = "TherapyPresetTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for preset in TherapyInsulinPreset.allCases {
            defaults.set(preset.peak, forKey: "localInsulinPeak")
            defaults.set(420, forKey: "localInsulinDuration")
            let model = TherapyModelSettings(defaults: defaults)
            XCTAssertEqual(model.insulinPeak, preset.peak)
            XCTAssertEqual(model.insulinDuration, 600)
            XCTAssertTrue(model.validInsulin)
        }
        XCTAssertEqual(TherapyModelSettings.carbDurationChoices, [120, 180, 240, 300, 360, 420, 480])
        for minutes in TherapyModelSettings.carbDurationChoices {
            defaults.set(minutes, forKey: "localCarbDuration")
            let model = TherapyModelSettings(defaults: defaults)
            XCTAssertEqual(model.carbDuration, minutes)
            XCTAssertTrue(model.validCarbs)
        }
        defaults.set(90, forKey: "localCarbDuration")
        XCTAssertEqual(TherapyModelSettings(defaults: defaults).carbDuration, 120)
        defaults.set(290, forKey: "localCarbDuration")
        XCTAssertEqual(TherapyModelSettings(defaults: defaults).carbDuration, 300)
    }

    func testSharedGridDatesRemainClockAnchoredAcrossScrollAndChartRanges() {
        for hours in [3.0, 6, 12, 24] {
            let end = now.addingTimeInterval(123)
            let start = end.addingTimeInterval(-hours * 3600)
            let interval = hours >= 24 ? 4 : hours >= 8 ? 2 : 1
            let dates = ConstantsGlucoseChartSwiftUI.xAxisDates(from: start, to: end, everyHours: interval)
            XCTAssertFalse(dates.isEmpty)
            XCTAssertTrue(dates.allSatisfy { Calendar.current.component(.minute, from: $0) == 0 && Calendar.current.component(.hour, from: $0) % interval == 0 })
            let shifted = ConstantsGlucoseChartSwiftUI.xAxisDates(from: start.addingTimeInterval(1), to: end.addingTimeInterval(1), everyHours: interval)
            XCTAssertEqual(dates, shifted)
        }
    }

    func testIntegratedTherapyScalePreservesRatioAndReducesBothCurves() {
        func point(_ amount: Double) -> TherapyChartPoint { TherapyChartPoint(date: now, amount: amount, segment: 0) }
        for hours in [3.0, 6, 12, 24] {
            let baseline = ConstantsGlucoseChartSwiftUI.minimumChartValueWithBottomSpace(hours: hours)
            XCTAssertEqual(baseline, hours >= 24 ? 0 : -10)
            let scale = TherapyChartScale(series: TherapyChartSeries(iob: [point(15)], cob: [point(70)]), baseline: baseline)
            XCTAssertEqual(scale.glucoseValue(amount: 0, isIOB: true), baseline)
            let expectedMaximum = hours >= 24 ? 70.0 : 67.0
            XCTAssertEqual(scale.glucoseValue(amount: 15, isIOB: true), expectedMaximum, accuracy: 1e-10)
            XCTAssertLessThan(scale.glucoseValue(amount: 70, isIOB: false), expectedMaximum)
            XCTAssertLessThan(scale.glucoseValue(amount: -2, isIOB: true), baseline)
            for units in [1.0, 2, 4] {
                XCTAssertEqual(scale.glucoseValue(amount: units, isIOB: true), scale.glucoseValue(amount: units * 7, isIOB: false), accuracy: 1e-10)
            }
            for series in [TherapyChartSeries(iob: [point(30)], cob: [point(70)]), TherapyChartSeries(iob: [point(15)], cob: [point(140)])] {
                let reduced = TherapyChartScale(series: series, baseline: baseline)
                XCTAssertEqual(reduced.reduction, 2)
                XCTAssertEqual(reduced.glucoseValue(amount: 2, isIOB: true), reduced.glucoseValue(amount: 14, isIOB: false), accuracy: 1e-10)
                XCTAssertLessThanOrEqual(reduced.glucoseValue(amount: series.iob[0].amount, isIOB: true), expectedMaximum)
                XCTAssertLessThanOrEqual(reduced.glucoseValue(amount: series.cob[0].amount, isIOB: false), expectedMaximum)
            }
        }
    }

    @MainActor func testRenderTherapyInsideGlucoseChartWithAndWithoutBasal() throws {
        let start = now.addingTimeInterval(-3600)
        let end = now.addingTimeInterval(4 * 3600)
        let series = TherapyMetricsManager.chartSeries(entries: [entry(4), entry(30, isIOB: false)], statuses: [], policy: policy(), settings: settings, start: start, end: end)
        for width in [320.0, 768.0] {
            for configuration in [(false, false), (true, false), (false, true), (true, true)] {
                let (withBasal, withTherapy) = configuration
                for downwards in [false, true] {
                    var state = GlucoseChartState.empty(startDate: start, endDate: end)
                    state.bgReadingDates = stride(from: start.timeIntervalSince1970, through: end.timeIntervalSince1970, by: 300).map { Date(timeIntervalSince1970: $0) }
                    state.bgReadingValues = state.bgReadingDates.enumerated().map { 110 + 20 * sin(Double($0.offset) / 8) }
                    if withBasal {
                        state.minimumChartValueInMgDl = ConstantsGlucoseChartSwiftUI.minimumChartValueWithBottomSpace(hours: 5)
                        state.treatmentPoints.basalRates = [GlucoseChartPoint(date: start, value: 10, idPrefix: "basal"), GlucoseChartPoint(date: end, value: 10, idPrefix: "basal")]
                        state.treatmentPoints.basalRateFill = state.treatmentPoints.basalRates
                        state.treatmentPoints.scheduledBasalRates = [GlucoseChartPoint(date: start, value: 20, idPrefix: "scheduled"), GlucoseChartPoint(date: end, value: 20, idPrefix: "scheduled")]
                        state.treatmentPoints.automaticBasalPulses = [GlucoseChartBasalPulse(startDate: start.addingTimeInterval(1800), endDate: start.addingTimeInterval(2400), value: 38)]
                    }
                    let content = GlucoseChartView(glucoseChartType: .widgetSystemLarge, bgReadingValues: nil, bgReadingDates: nil,
                        isMgDl: width == 320, urgentLowLimitInMgDl: 55, lowLimitInMgDl: 70, highLimitInMgDl: 180, urgentHighLimitInMgDl: 230,
                        liveActivityType: nil, hoursToShowScalingHours: 5, glucoseCircleDiameterScalingHours: 5,
                        showsTreatments: withBasal, overrideChartHeight: 300, overrideChartWidth: width,
                        highContrast: nil, chartState: state)
                        .mainChartYAxisContext(renderBasalDownwards: downwards).therapyPlots(withTherapy ? series : TherapyChartSeries())
                        .frame(width: width, height: 300).background(Color.black).environment(\.colorScheme, .dark)
                    let renderer = ImageRenderer(content: content)
                    renderer.scale = 2
                    let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
                    attachment.name = "Integrated therapy \(Int(width))pt basal=\(withBasal) therapy=\(withTherapy) downwards=\(downwards)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }

    /// Keep a visual regression fixture for custom-symbol labels, including zero-size note anchors.
    /// Xcode 27 displaced Charts annotations even though the treatment coordinates were unchanged.
    @MainActor func testRenderTreatmentLabelsAtDifferentChartSizes() throws {
        let start = now.addingTimeInterval(-3 * 3600)
        for width in [320.0, 768.0] {
            var state = GlucoseChartState.empty(startDate: start, endDate: now)
            state.bgReadingDates = [start, now]
            state.bgReadingValues = [100, 100]
            for (index, amount) in [5.0, 30, 70].enumerated() {
                let date = start.addingTimeInterval(Double(index + 1) * 2400)
                state.treatmentPoints.carbs.append(GlucoseChartTreatmentPoint(date: date, yValue: 130, treatmentValue: amount, label: "\(Int(amount))", notes: nil, idPrefix: "carb"))
                state.treatmentPoints.boluses.append(GlucoseChartTreatmentPoint(date: date, yValue: 80, treatmentValue: amount / 10, label: "\(amount / 10)", notes: nil, idPrefix: "bolus"))
            }
            state.treatmentPoints.notes = [GlucoseChartTreatmentPoint(date: now.addingTimeInterval(-1200), yValue: 105, treatmentValue: 0, label: "Note", notes: nil, idPrefix: "note")]
            state.treatmentPoints.basalInjections = [GlucoseChartTreatmentPoint(date: start.addingTimeInterval(1200), yValue: 65, treatmentValue: 12, label: "12", notes: nil, idPrefix: "injection")]
            let content = GlucoseChartView(glucoseChartType: .widgetSystemLarge, bgReadingValues: nil, bgReadingDates: nil,
                isMgDl: width == 320, urgentLowLimitInMgDl: 55, lowLimitInMgDl: 70, highLimitInMgDl: 180, urgentHighLimitInMgDl: 230,
                liveActivityType: nil, hoursToShowScalingHours: 3, glucoseCircleDiameterScalingHours: 3,
                showsTreatments: true, overrideChartHeight: 300, overrideChartWidth: width,
                highContrast: nil, chartState: state)
                .frame(width: width, height: 300).background(Color.black).environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "Treatment label alignment \(Int(width))pt"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor func testImportedSourceSelectionAndLocallyNamedUploadRoundTrip() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        _ = TreatmentEntry(id: "manual-uploaded", date: now, value: 2, treatmentType: .Insulin, uploaded: true, nightscoutEventType: nil, enteredBy: "My name", nsManagedObjectContext: core.mainManagedObjectContext)
        _ = TreatmentEntry(id: "manual-carelink-name", date: now, value: 1, treatmentType: .Insulin, uploaded: true, nightscoutEventType: nil, enteredBy: "CareLink", nsManagedObjectContext: core.mainManagedObjectContext)
        _ = TreatmentEntry(id: "nightscout", date: now, value: 3, treatmentType: .Insulin, uploaded: true, nightscoutEventType: "Bolus", enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        let careLink = TreatmentEntry(id: "carelink", date: now, value: 30, treatmentType: .Carbs, uploaded: true, nightscoutEventType: "Meal Bolus", enteredBy: "CareLink", nsManagedObjectContext: core.mainManagedObjectContext)
        careLink.careLinkSourceIdentifier = "meal-1"
        XCTAssertTrue(core.saveChangesSynchronously())
        let local = try await readInputs(manager, source: .none)
        let nightscout = try await readInputs(manager, source: .nightscout)
        let careLinkInputs = try await readInputs(manager, source: .careLink)
        XCTAssertEqual(local.map(\.amount).sorted(), [1, 2])
        XCTAssertEqual(nightscout.map(\.amount).sorted(), [1, 2, 3])
        XCTAssertEqual(careLinkInputs.map(\.amount).sorted(), [1, 2, 30])
    }

    @MainActor func testPendingWriterChangesAreNotPublishedBeforeStoreSave() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        _ = TreatmentEntry(date: now, value: 2, treatmentType: .Insulin, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        // Saving the child pushes to the writer, but does not commit to the persistent store.
        try core.mainManagedObjectContext.save()
        let pending = try await readInputs(manager)
        XCTAssertTrue(pending.isEmpty)
        XCTAssertTrue(core.saveChangesSynchronously())
        let committed = try await readInputs(manager)
        XCTAssertEqual(committed.count, 1)
    }

    @MainActor func testHomeHidesConfirmedAmountBetweenChildAndStoreTreatmentSaves() async throws {
        let defaults = UserDefaults.standard
        let priorSource = defaults.therapyDataSourceType
        defaults.therapyDataSourceType = .none
        defer { defaults.therapyDataSourceType = priorSource }

        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        let displayedAt = Date()
        let entry = TreatmentEntry(date: displayedAt.addingTimeInterval(-60), value: 2,
            treatmentType: .Insulin, nightscoutEventType: nil, enteredBy: nil,
            nsManagedObjectContext: core.mainManagedObjectContext)
        XCTAssertTrue(core.saveChangesSynchronously())
        let policy = defaults.dataFlowPolicy
        let modelSettings = self.settings
        let start = displayedAt.addingTimeInterval(-TherapyModelSettings.visibilityInterval)
        func storedInputs() async throws -> [TherapyTreatment] {
            let loaded = await Task.detached {
                manager.treatments(from: start, to: Date(), policy: policy, settings: modelSettings)
            }.value
            return try XCTUnwrap(loaded)
        }

        let initialInputs = try await storedInputs()
        XCTAssertEqual(initialInputs.map(\.amount), [2])
        let confirmed = manager.snapshot(at: displayedAt)
        let confirmedAmount = try XCTUnwrap(confirmed.iob.value(at: displayedAt))
        XCTAssertGreaterThan(confirmedAmount, 0)

        let confirmedRevision = manager.treatmentChangeRevision
        entry.value = 3
        try core.mainManagedObjectContext.save()
        XCTAssertGreaterThan(manager.treatmentChangeRevision, confirmedRevision,
            "The Home presentation must lose its confirmed value as soon as the child saves")
        let pending = manager.snapshot(at: displayedAt)
        XCTAssertEqual(pending.iob.reason, .readFailed)
        XCTAssertNil(pending.iob.value(at: displayedAt))
        manager.invalidate(treatmentsChanged: false)
        XCTAssertEqual(manager.snapshot(at: displayedAt).iob.reason, .readFailed,
            "An unrelated status refresh must not clear a pending treatment commit")
        let pendingInputs = try await storedInputs()
        XCTAssertEqual(pendingInputs.map(\.amount), [2],
            "The worker read still reflects only the committed persistent store")

        XCTAssertTrue(core.saveChangesSynchronously())
        let committedInputs = try await storedInputs()
        XCTAssertEqual(committedInputs.map(\.amount), [3])
        let updated = manager.snapshot(at: displayedAt)
        XCTAssertGreaterThan(try XCTUnwrap(updated.iob.value(at: displayedAt)), confirmedAmount)
    }

    private func readInputs(_ manager: TherapyMetricsManager, source: TherapyDataSourceType = .none) async throws -> [TherapyTreatment] {
        let start = now.addingTimeInterval(-86400), end = now
        let policy = policy(therapy: source), settings = settings
        let result = await Task.detached {
            manager.treatments(from: start, to: end, policy: policy, settings: settings)
        }.value
        return try XCTUnwrap(result)
    }

    @MainActor func testMainThreadColdReadReturnsImmediatelyThenPublishesCachedInputs() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        _ = TreatmentEntry(date: now, value: 2, treatmentType: .Insulin, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertNil(manager.treatments(from: now.addingTimeInterval(-86400), to: now, policy: policy(), settings: settings))
        var loaded: [TherapyTreatment]?
        for _ in 0..<100 {
            try await Task.sleep(nanoseconds: 20_000_000)
            loaded = manager.treatments(from: now.addingTimeInterval(-86400), to: now, policy: policy(), settings: settings)
            if loaded != nil { break }
        }
        XCTAssertEqual(loaded?.count, 1)
        manager.invalidate(treatmentsChanged: false)
        let cached = manager.treatments(from: now.addingTimeInterval(-86400), to: now, policy: policy(), settings: settings)
        XCTAssertEqual(cached?.count, 1, "Status-only saves must retain treatment inputs")
        manager.invalidate()
        XCTAssertNil(manager.treatments(from: now.addingTimeInterval(-86400), to: now, policy: policy(), settings: settings))
    }

    func testExternalChartJoinBoundaryAndClippingBeyondFreshness() throws {
        for minutes in [31.999, 32, 33] {
            let points = TherapyMetricsManager.externalChartPoints(statuses: [status(0, -1), status(minutes, 3)],
                isIOB: true, start: now, end: now.addingTimeInterval(minutes * 60))
            XCTAssertEqual(points.first?.segment == points.last?.segment, minutes < 32)
        }
        let clipped = TherapyMetricsManager.externalChartPoints(statuses: [status(0, 1), status(30, 4)],
            isIOB: true, start: now.addingTimeInterval(20 * 60), end: now.addingTimeInterval(30 * 60))
        XCTAssertEqual(try XCTUnwrap(clipped.first?.amount), 3, accuracy: 1e-9)
        XCTAssertEqual(clipped.first?.date, now.addingTimeInterval(20 * 60))
        // No later point: retain the existing freshness expiry, without projecting 32 minutes.
        let isolated = TherapyMetricsManager.externalChartPoints(statuses: [status(0, 1)],
            isIOB: true, start: now.addingTimeInterval(20 * 60), end: now.addingTimeInterval(30 * 60))
        XCTAssertTrue(isolated.isEmpty)
    }

    func testChartCancellationStopsLocalAndExternalSampling() {
        let cancellation = TherapyChartCancellation()
        cancellation.cancel()
        let local = TherapyMetricsManager.chartSeries(entries: [entry(2)], statuses: [], policy: policy(), settings: settings,
            start: now, end: now.addingTimeInterval(86400), isCancelled: { cancellation.isCancelled })
        XCTAssertTrue(local.iob.isEmpty && local.cob.isEmpty)
        let external = TherapyMetricsManager.externalChartPoints(statuses: [status(0, 1), status(5, 2)],
            isIOB: true, start: now, end: now.addingTimeInterval(600), isCancelled: { cancellation.isCancelled })
        XCTAssertTrue(external.isEmpty)
    }

    func testInvalidAmountsCannotBreakCompanionEncoding() throws {
        let huge = Double.greatestFiniteMagnitude
        let local = metric([entry(huge), entry(huge)])
        XCTAssertNil(local.amount)
        XCTAssertEqual(local.reason, .invalidSettings)
        XCTAssertNoThrow(try JSONEncoder().encode(local))
        let status = AIDStatus(condition: .active, style: .loop, statusUpdatedAt: now,
            lastActivityAt: now, iob: .infinity, cob: .nan, statusTitle: "Looping", staleStatusTitle: "No data")
        let external = TherapyMetricsSnapshot.external(status, at: now)
        XCTAssertNil(external.iob.amount)
        XCTAssertNil(external.cob.amount)
        XCTAssertEqual(external.iob.reason, .missingExternalData)
        XCTAssertNoThrow(try JSONEncoder().encode(external))
    }

    func testTreatmentSettingsIgnoreInvalidRowIndices() {
        let model = TreatmentSettingsViewModel(group: .insulin)
        for index in [-1, 1, Int.max] {
            XCTAssertEqual(model.settingsRowText(index: index), "")
            XCTAssertNil(model.detailedText(index: index))
            XCTAssertFalse(model.isEnabled(index: index))
        }
    }

    func testTherapyLocalizationsHaveMatchingKeysAndFormatArguments() throws {
        let languages = ["ar", "da", "de", "el", "en", "es", "fi", "fr", "it", "nl", "pl-PL", "pt", "ru", "sl", "sv", "tr", "uk", "zh"]
        func strings(_ language: String, table: String) throws -> [String: String] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: language))
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, language + ".lproj")
            let values = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
            return values.filter { $0.key.hasPrefix("therapy.") }
        }
        for table in ["SettingsViews", "Common"] {
            let english = try strings("en", table: table)
            XCTAssertFalse(english.isEmpty)
            for language in languages {
                let translated = try strings(language, table: table)
                XCTAssertEqual(Set(translated.keys), Set(english.keys), "\(language) \(table)")
                for (key, value) in translated {
                    XCTAssertFalse(value.isEmpty, "\(language) \(key)")
                    XCTAssertEqual(value.components(separatedBy: "%@").count,
                                   english[key]?.components(separatedBy: "%@").count, "\(language) \(key)")
                }
            }
        }
    }

    func testCollapsedChartRangesAndUnrepresentableJumpsHaveNoDuplicateIDs() {
        let series = TherapyChartSeries(iob: [TherapyChartPoint(date: now.addingTimeInterval(-60), amount: 2, segment: 0),
                                             TherapyChartPoint(date: now.addingTimeInterval(60), amount: 1, segment: 0)])
        XCTAssertTrue(series.clipped(from: now, to: now).iob.isEmpty)
        let points = TherapyMetricsManager.chartSeries(entries: [entry(2, minutesAgo: 10), entry(Double.leastNonzeroMagnitude)],
            statuses: [], policy: policy(), settings: settings, start: now.addingTimeInterval(-600), end: now).iob
        XCTAssertEqual(Set(points.map(\.id)).count, points.count)
    }

}

final class PenBolusCalculatorTests: XCTestCase {
    private var now: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 4,
            hour: 12, minute: 0))!
    }

    private func profile() -> PenDoseProfile {
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(profile.confirm(at: now))
        return profile
    }

    private func glucose(_ value: Double = 126, increase: Double = 18)
        -> [GlucoseForecastSample] {
        stride(from: -30, through: 0, by: 5).map { minute in
            GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                glucoseMgdl: value + increase * Double(minute + 20) / 20,
                sensorID: "sensor-a")
        }
    }

    private func snapshot(glucose: [GlucoseForecastSample]? = nil,
                          treatments: [TherapyTreatment] = [],
                          historicalGlucose: [GlucoseForecastSample]? = nil) throws -> PenDoseInputSnapshot {
        try PenDoseInputSnapshot.make(capturedAt: now,
            glucose: glucose ?? self.glucose(), treatments: treatments,
            therapySettings: TherapyModelSettings(), treatmentRevision: 4,
            historicalGlucose: historicalGlucose, sourceSignature: "source-a").get()
    }

    private func historicalProfile() -> PenDoseProfile {
        var candidate = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(candidate.confirm(at: now.addingTimeInterval(-36 * 60 * 60)))
        return candidate
    }

    private func historicalSamples(_ values: [Double], firstMinute: Int = -35)
        -> [GlucoseForecastSample] {
        values.enumerated().map { offset, value in
            GlucoseForecastSample(date: now.addingTimeInterval(Double(firstMinute + offset * 5) * 60),
                glucoseMgdl: value, sensorID: "sensor-a")
        }
    }

    private func fallbackReason<Value>(_ result: Result<Value, PenCOBFallbackReason>)
        -> PenCOBFallbackReason? {
        if case .failure(let reason) = result { return reason }
        return nil
    }

    func testPrefilledProfileIsUnconfirmedAndEditingInvalidatesConfirmation() throws {
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertFalse(profile.isConfirmed)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        XCTAssertTrue(profile.persist(defaults: defaults))
        XCTAssertFalse(PenDoseProfile.load(defaults: defaults).isConfirmed)
        XCTAssertTrue(profile.confirm(at: now))
        XCTAssertTrue(profile.isConfirmed)
        XCTAssertTrue(profile.persist(defaults: defaults))
        XCTAssertTrue(PenDoseProfile.load(defaults: defaults).isConfirmed)
        profile.settings.correctionMmolPerUnit = 3
        XCTAssertFalse(profile.isConfirmed)
        defaults.set(Data("bad".utf8), forKey: PenDoseProfile.storageKey)
        XCTAssertFalse(PenDoseProfile.load(defaults: defaults).isConfirmed)
    }

    func testLocalScheduleBoundariesAndDSTUseWallClock() {
        let profile = profile()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        func time(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day,
                hour: hour, minute: minute))!
        }
        XCTAssertEqual(profile.values(at: time(2026, 10, 4, 4, 29), calendar: calendar)?.carbohydrateRatio, 9)
        XCTAssertEqual(profile.values(at: time(2026, 10, 4, 4, 30), calendar: calendar)?.carbohydrateRatio, 11)
        XCTAssertEqual(profile.values(at: time(2026, 10, 4, 9, 30), calendar: calendar)?.carbohydrateRatio, 13)
        XCTAssertEqual(profile.values(at: time(2026, 10, 4, 21, 30), calendar: calendar)?.targetMmol, 6.5)
        // Both occurrences of an autumn DST hour resolve to the same wall-clock entry.
        let first = time(2026, 10, 25, 2, 30)
        XCTAssertEqual(profile.values(at: first, calendar: calendar)?.carbohydrateRatio,
            profile.values(at: first.addingTimeInterval(3600), calendar: calendar)?.carbohydrateRatio)
    }

    func testKnownZeroSnapshotAndHandCalculatedFormulaWithTwentyMinuteTrend() throws {
        let snapshot = try snapshot(treatments: [])
        XCTAssertEqual(snapshot.iobUnits, 0)
        XCTAssertEqual(snapshot.cobGrams, 0)
        let calculation = PenBolusCalculator.calculate(snapshot: snapshot,
            profile: profile(), glucose: .currentCGM,
            newCarbs: .unrecorded(grams: 30), safetyForecast: nil, at: now)
        let lines = try XCTUnwrap(calculation.lines)
        XCTAssertEqual(lines.carbohydratesUnits, 30.0 / 13, accuracy: 0.00001)
        let current = try XCTUnwrap(snapshot.glucose.last?.glucoseMgdl)
        let expectedCorrection = (current / PenBolusCalculator.mgdlPerMmol - 5.5) / 2
        XCTAssertEqual(lines.correctionUnits, expectedCorrection, accuracy: 0.00001)
        let expectedTrendUnits = (18 / PenBolusCalculator.mgdlPerMmol) / 2
        XCTAssertEqual(lines.trendUnits, expectedTrendUnits, accuracy: 0.00001)
        let raw = 30.0 / 13 + expectedCorrection + expectedTrendUnits
        XCTAssertEqual(lines.rawUnits, raw, accuracy: 0.00001)
        XCTAssertEqual(calculation.suggestedUnits, floor(raw / 0.5) * 0.5)
        if case .forecastUnchecked = calculation.safety {} else { XCTFail("needs unchecked warning") }
    }

    func testActualTrendLengthAndMaximumAreIndependentOfRounding() throws {
        let recent = Array(glucose().suffix(4))
        let inputs = try snapshot(glucose: recent)
        let regular = PenBolusCalculator.calculate(snapshot: inputs, profile: profile(),
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 13), safetyForecast: nil, at: now)
        XCTAssertEqual(regular.trendMinutes, 15)
        XCTAssertEqual(regular.measuredTrendMgdl, PenBolusCalculator.twentyMinuteChange(recent, at: now))
        XCTAssertFalse(regular.limitReached)
        let limited = PenBolusCalculator.calculate(snapshot: inputs, profile: profile(),
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 500), safetyForecast: nil, at: now)
        XCTAssertTrue(limited.limitReached)
        XCTAssertEqual(limited.suggestedUnits, profile().settings.maximumSuggestionUnits)
    }

    func testNoShortSpanExtrapolationAndSensorGapCannotBecomeZeroTrend() throws {
        let short = glucose().filter { $0.date >= now.addingTimeInterval(-5 * 60) }
        XCTAssertNil(PenBolusCalculator.twentyMinuteChange(short, at: now))
        let calculation = PenBolusCalculator.calculate(snapshot: try snapshot(glucose: short),
            profile: profile(), glucose: .currentCGM,
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(calculation.unavailableReason, .missingTwentyMinuteTrend)
        XCTAssertNil(calculation.suggestedUnits)
        let crossSensor = glucose().map { sample in
            GlucoseForecastSample(date: sample.date, glucoseMgdl: sample.glucoseMgdl,
                sensorID: sample.date < now.addingTimeInterval(-10 * 60) ? "old" : "new")
        }
        XCTAssertNil(PenBolusCalculator.twentyMinuteChange(crossSensor, at: now))
    }

    func testManualOrConfirmedOldReadingUsesExplicitZeroTrendAndUncheckedForecast() throws {
        let snapshot = try snapshot(glucose: [])
        let manual = PenBolusCalculator.calculate(snapshot: snapshot, profile: profile(),
            glucose: .manual(valueMgdl: 110, measuredAt: now),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertTrue(manual.trendWasIntentionallyZero)
        XCTAssertEqual(manual.lines?.trendUnits, 0)
        XCTAssertNotNil(manual.suggestedUnits)
        XCTAssertNil(manual.glucoseSensorID)
        if case .forecastUnchecked = manual.safety {} else { XCTFail("manual requires warning") }
        let old = PenBolusCalculator.calculate(snapshot: snapshot, profile: profile(),
            glucose: .confirmedStale(valueMgdl: 100, measuredAt: now.addingTimeInterval(-3600),
                sensorID: "sensor-a"),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertTrue(old.trendWasIntentionallyZero)
        XCTAssertEqual(old.glucoseSensorID, "sensor-a")
        XCTAssertNotNil(old.suggestedUnits)
        let current = PenBolusCalculator.calculate(snapshot: snapshot, profile: profile(),
            glucose: .currentCGM, newCarbs: .alreadyRecorded,
            safetyForecast: nil, at: now)
        XCTAssertEqual(current.unavailableReason, .missingGlucose)
    }

    func testPinnedCGMDoesNotMoveToNewerReadingWithoutTrend() throws {
        let readings = glucose()
        let pinned = readings[2] // Twenty minutes old; newer readings remain in the snapshot.
        let pinnedSensorID = try XCTUnwrap(pinned.sensorID)
        let newer = try XCTUnwrap(readings.last)
        let incompleteTrend = [pinned, newer]
        XCTAssertNil(PenBolusCalculator.twentyMinuteChange(incompleteTrend, at: now))
        let irrelevantForecast = GlucoseForecastResult(points: [
            GlucoseForecastPoint(date: now, glucoseMgdl: pinned.glucoseMgdl),
            GlucoseForecastPoint(date: now.addingTimeInterval(120 * 60), glucoseMgdl: 50)
        ], referenceDate: now, reason: nil, referenceSensorID: pinnedSensorID)
        let calculated = PenBolusCalculator.calculate(snapshot: try snapshot(glucose: incompleteTrend),
            profile: profile(),
            glucose: .confirmedStale(valueMgdl: pinned.glucoseMgdl, measuredAt: pinned.date,
                sensorID: pinnedSensorID),
            newCarbs: .alreadyRecorded, safetyForecast: irrelevantForecast, at: now)
        XCTAssertEqual(calculated.glucoseMgdl, pinned.glucoseMgdl)
        XCTAssertEqual(calculated.glucoseMeasuredAt, pinned.date)
        XCTAssertEqual(calculated.glucoseSensorID, pinned.sensorID)
        XCTAssertNotEqual(calculated.glucoseMgdl, readings.last?.glucoseMgdl)
        XCTAssertTrue(calculated.trendWasIntentionallyZero)
        XCTAssertEqual(calculated.lines?.trendUnits, 0)
        XCTAssertNotNil(calculated.suggestedUnits)
        if case .forecastUnchecked = calculated.safety {} else {
            XCTFail("pinned CGM must not use a forecast safety result")
        }

        // A limited snapshot may no longer contain the explicitly selected
        // sample; a newer same-sensor reading must not replace it implicitly.
        let outsideWindow = PenBolusCalculator.calculate(snapshot: try snapshot(glucose: [newer]),
            profile: profile(),
            glucose: .confirmedStale(valueMgdl: pinned.glucoseMgdl, measuredAt: pinned.date,
                sensorID: pinnedSensorID),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(outsideWindow.glucoseMgdl, pinned.glucoseMgdl)
        XCTAssertEqual(outsideWindow.glucoseMeasuredAt, pinned.date)
        XCTAssertNotNil(outsideWindow.suggestedUnits)
    }

    func testPinnedCGMRejectsChangedSampleOrSensorWithoutFallback() throws {
        let readings = glucose()
        let pinned = readings[2]
        let input = try snapshot(glucose: readings)
        let changedValue = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .confirmedStale(valueMgdl: pinned.glucoseMgdl + 1,
                measuredAt: pinned.date, sensorID: "sensor-a"),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(changedValue.unavailableReason, .invalidGlucose)
        XCTAssertNil(changedValue.suggestedUnits)

        let differentSensor = readings.map { sample in
            GlucoseForecastSample(date: sample.date, glucoseMgdl: sample.glucoseMgdl,
                sensorID: "sensor-b")
        }
        let switched = PenBolusCalculator.calculate(snapshot: try snapshot(glucose: differentSensor),
            profile: profile(),
            glucose: .confirmedStale(valueMgdl: pinned.glucoseMgdl,
                measuredAt: pinned.date, sensorID: "sensor-a"),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(switched.unavailableReason, .invalidGlucose)
        XCTAssertNil(switched.suggestedUnits)

        let emptyID = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .confirmedStale(valueMgdl: pinned.glucoseMgdl,
                measuredAt: pinned.date, sensorID: ""),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(emptyID.unavailableReason, .invalidGlucose)
    }

    func testPinnedLowGlucoseStillBlocksInsulinWithoutForecast() throws {
        let pinnedLow = PenBolusCalculator.calculate(snapshot: try snapshot(glucose: []),
            profile: profile(),
            glucose: .confirmedStale(valueMgdl: 53,
                measuredAt: now.addingTimeInterval(-20 * 60), sensorID: "sensor-a"),
            newCarbs: .unrecorded(grams: 30), safetyForecast: nil, at: now)
        XCTAssertNil(pinnedLow.suggestedUnits)
        if case .blockedCurrentLow = pinnedLow.safety {} else {
            XCTFail("pinning must not bypass the current severe-low guard")
        }
    }

    func testExistingMealIsNotAddedAgainAndDoseFloorsAtCap() throws {
        let carbs = TherapyTreatment(date: now.addingTimeInterval(-5 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 240)
        let input = try snapshot(treatments: [carbs])
        let already = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .currentCGM, newCarbs: .alreadyRecorded,
            safetyForecast: nil, at: now)
        let extra = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 60),
            safetyForecast: nil, at: now)
        XCTAssertEqual((extra.lines?.carbohydratesUnits ?? 0) - (already.lines?.carbohydratesUnits ?? 0),
            60.0 / 13, accuracy: 0.00001)
        let capped = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 500),
            safetyForecast: nil, at: now)
        XCTAssertEqual(capped.suggestedUnits, 25)
        var fractional = profile()
        fractional.settings.maximumSuggestionUnits = 1.2
        fractional.settings.penStepUnits = 0.1
        XCTAssertTrue(fractional.confirm(at: now))
        let tenthCap = PenBolusCalculator.calculate(snapshot: input, profile: fractional,
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 500), safetyForecast: nil, at: now)
        XCTAssertEqual(tenthCap.suggestedUnits, 1.2)
    }

    func testBolusAndConsumedCarbohydrateContributeOnlyThroughIOBAndCOB() throws {
        let bolus = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 2, isIOB: true)
        let meal = TherapyTreatment(date: now.addingTimeInterval(-20 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 240)
        let input = try snapshot(treatments: [bolus, meal])
        XCTAssertGreaterThan(input.iobUnits, 0)
        XCTAssertGreaterThan(input.cobGrams, 0)
        let calculated = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .currentCGM, newCarbs: .alreadyRecorded,
            safetyForecast: nil, at: now)
        let lines = try XCTUnwrap(calculated.lines)
        XCTAssertEqual(lines.carbohydratesUnits, input.cobGrams / 13, accuracy: 0.00001)
        XCTAssertEqual(lines.insulinOnBoardUnits, input.iobUnits, accuracy: 0.00001)
        XCTAssertEqual(lines.rawUnits, lines.carbohydratesUnits + lines.correctionUnits +
            lines.trendUnits - input.iobUnits, accuracy: 0.00001)
    }

    func testCurrentOrPredictedSevereLowBlocksButMissingForecastDoesNotMasqueradeAsChecked() throws {
        let input = try snapshot()
        let low = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .manual(valueMgdl: 53, measuredAt: now),
            newCarbs: .unrecorded(grams: 30), safetyForecast: nil, at: now)
        XCTAssertNil(low.suggestedUnits)
        if case .blockedCurrentLow = low.safety {} else { XCTFail("current severe low") }
        let points = stride(from: 0, through: 120, by: 5).map { minute in
            GlucoseForecastPoint(date: now.addingTimeInterval(Double(minute) * 60),
                glucoseMgdl: minute == 60 ? 52 : minute == 0 ? 144 : 110)
        }
        let forecast = GlucoseForecastResult(points: points, referenceDate: now,
            reason: nil, referenceSensorID: "sensor-a")
        let predicted = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 30),
            safetyForecast: forecast, at: now)
        XCTAssertNil(predicted.suggestedUnits)
        if case .blockedForecastLow = predicted.safety {} else { XCTFail("predicted severe low") }
        let unchecked = PenBolusCalculator.calculate(snapshot: input, profile: profile(),
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 30),
            safetyForecast: GlucoseForecastResult(points: [], referenceDate: now,
                reason: .insufficientHistory), at: now)
        XCTAssertNotNil(unchecked.suggestedUnits)
        if case .forecastUnchecked(.insufficientHistory) = unchecked.safety {} else {
            XCTFail("must identify unchecked forecast")
        }
    }

    func testMLCapNeverChangesEngineAndRetainsBandWidth() throws {
        let points = [GlucoseForecastPoint(date: now, glucoseMgdl: 80),
                      GlucoseForecastPoint(date: now.addingTimeInterval(300), glucoseMgdl: 75)]
        let engine = GlucoseForecastResult(points: points, referenceDate: now, reason: nil)
        let ml = GlucoseForecastMLForecast(points: [
            .init(date: now, glucoseMgdl: 80),
            .init(date: now.addingTimeInterval(300), glucoseMgdl: 90)], band: [
                .init(date: now, lowerMgdl: 75, upperMgdl: 85),
                .init(date: now.addingTimeInterval(300), lowerMgdl: 80, upperMgdl: 100)],
            modelID: "test")
        let capped = try XCTUnwrap(GlucoseForecastMLPresentation.cappedBelowEngine(ml,
            engine: engine, currentGlucoseMgdl: 80, slope15MgdlPerMinute: -1,
            lowSoonActive: false))
        XCTAssertEqual(capped.points[1].glucoseMgdl, 75)
        XCTAssertEqual(capped.band[1].upperMgdl - capped.band[1].lowerMgdl, 20)
        XCTAssertEqual(engine.points[1].glucoseMgdl, 75)
        let unchanged = try XCTUnwrap(GlucoseForecastMLPresentation.cappedBelowEngine(ml,
            engine: engine, currentGlucoseMgdl: 110, slope15MgdlPerMinute: -1,
            lowSoonActive: false))
        XCTAssertEqual(unchanged.points[1].glucoseMgdl, 90)
    }

    func testDoseSnapshotSourceSignatureChangesWhenCutoverOrSourceChanges() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.therapyDataSourceType = .none
        XCTAssertFalse(TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
            cutover: nil, defaults: defaults),
            "without a completed source switch an empty window is not proven zero")
        let initial = GlucoseForecastDataAdapter.presentationInputSignature(
            horizonMinutes: 120, defaults: defaults)
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: now,
            insulinSourceBundleID: "mysugr.insulin",
            carbohydrateSourceBundleID: "mysugr.carbs"), defaults: defaults))
        XCTAssertTrue(TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
            cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults))
        let afterCutover = GlucoseForecastDataAdapter.presentationInputSignature(
            horizonMinutes: 120, defaults: defaults)
        XCTAssertNotEqual(initial, afterCutover,
            "a boundary appearing during the dose read must invalidate its snapshot")
        defaults.therapyDataSourceType = .nightscout
        defaults.nightscoutEnabled = true
        let external = GlucoseForecastDataAdapter.presentationInputSignature(
            horizonMinutes: 120, defaults: defaults)
        XCTAssertNotEqual(afterCutover, external,
            "an external source becoming effective during the read must invalidate it")
        XCTAssertFalse(TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
            cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults))
    }

    func testEngineOnlySafetyIgnoresHomeVisibilityAndUnconfirmedPlannedMeal() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.glucoseForecastHorizonMinutes = 0
        defaults.glucoseForecastManualSensitivityMgdlPerUnit = 40
        defaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let planned = TreatmentEntry(date: now.addingTimeInterval(15 * 60),
            value: 40, treatmentType: .Carbs, nightscoutEventType: nil,
            enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        planned.localTreatmentUUID = UUID().uuidString
        planned.plannedMealStateRaw = TreatmentMealState.planned.rawValue
        let eligible = TherapyMetricsManager.eligibleTreatments([planned],
            policy: defaults.dataFlowPolicy, insulinSource: nil, carbsSource: nil,
            insulinEnabled: false, carbsEnabled: false)
        XCTAssertTrue(eligible.isEmpty)
        let input = try snapshot(treatments: eligible.map {
            TherapyTreatment(date: $0.date, amount: $0.value, isIOB: false)
        })
        let result = PenBolusCalculator.safetyForecast(snapshot: input, at: now,
            defaults: defaults, horizonMinutes: 120)
        XCTAssertNil(result.reason)
        XCTAssertNotNil(result.value(atMinutes: 30))
        XCTAssertNotNil(result.value(atMinutes: 120))
        XCTAssertEqual(defaults.glucoseForecastHorizonMinutes, 0,
            "Home chart setting must not govern the safety engine")
    }

    func testCGMCOBReducesOnlyDoseCOBAndNeverRaisesRawProposal() throws {
        let samples = historicalSamples([120, 120, 130, 140, 150, 160, 170, 180])
        let meal = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:slow")
        let withHistory = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: samples)
        let withoutHistory = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal])
        let estimated = PenBolusCalculator.calculate(snapshot: withHistory,
            profile: historicalProfile(), glucose: .currentCGM,
            newCarbs: .unrecorded(grams: 20), safetyForecast: nil, at: now)
        let fallback = PenBolusCalculator.calculate(snapshot: withoutHistory,
            profile: historicalProfile(), glucose: .currentCGM,
            newCarbs: .unrecorded(grams: 20), safetyForecast: nil, at: now)
        let evidence = try XCTUnwrap(estimated.cobEvidence)
        XCTAssertNil(evidence.fallbackReason)
        XCTAssertLessThan(try XCTUnwrap(evidence.estimatedGrams), evidence.curveGrams)
        XCTAssertEqual(evidence.usedGrams, try XCTUnwrap(evidence.estimatedGrams), accuracy: 0.001)
        XCTAssertEqual(fallback.cobEvidence?.fallbackReason, .missingHistory)
        XCTAssertEqual(fallback.cobEvidence?.usedGrams, fallback.cobEvidence?.curveGrams)
        let baselineProfile = try XCTUnwrap(historicalProfile().values(at: now))
        let baselineTrend = try XCTUnwrap(PenBolusCalculator.twentyMinuteChange(
            withoutHistory.glucose, at: now))
        let oldRaw = (withoutHistory.cobGrams + 20) / baselineProfile.carbohydrateRatio +
            (180 / PenBolusCalculator.mgdlPerMmol - baselineProfile.targetMmol) /
                baselineProfile.correctionMmolPerUnit +
            (baselineTrend / PenBolusCalculator.mgdlPerMmol) /
                baselineProfile.correctionMmolPerUnit - withoutHistory.iobUnits
        XCTAssertEqual(try XCTUnwrap(fallback.lines?.rawUnits), oldRaw, accuracy: 0.0001,
            "fallback must reproduce the original curve-COB pen formula")
        XCTAssertLessThanOrEqual(try XCTUnwrap(estimated.lines?.rawUnits),
            try XCTUnwrap(fallback.lines?.rawUnits))
        XCTAssertEqual((estimated.lines?.carbohydratesUnits ?? 0) -
            evidence.usedGrams / 13, 20.0 / 13, accuracy: 0.0001,
            "new grams must be added once, after selecting dose COB")
    }

    func testCGMCOBFlatGlucoseCreditsModeledPremealRapidInsulinWithUnitParity() throws {
        let samples = historicalSamples(Array(repeating: 120, count: 8))
        let meal = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:1")
        let bolus = TherapyTreatment(date: now.addingTimeInterval(-35 * 60),
            amount: 10, isIOB: true, stableIdentity: "bolus:before")
        let input = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal, bolus], historicalGlucose: samples)
        let estimate = try PenCGMCOBEstimator.estimate(snapshot: input,
            profile: historicalProfile(), at: now).get()
        let model = TherapyModelSettings()
        let absorbedUnits = TherapyCalculations.insulinRemaining(units: 10,
            minutes: 5, duration: model.insulinDuration, peak: model.insulinPeak) -
            TherapyCalculations.insulinRemaining(units: 10,
                minutes: 35, duration: model.insulinDuration, peak: model.insulinPeak)
        let floorAbsorbed = 60 * 30 / (1.5 * 300)
        XCTAssertEqual(estimate, 60 - max(floorAbsorbed, absorbedUnits * 13), accuracy: 0.001,
            "mg/dL and mmol/L conversion must cancel in the insulin/food residual")
        let noBolus = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: samples)
        XCTAssertLessThan(estimate, try PenCGMCOBEstimator.estimate(snapshot: noBolus,
            profile: historicalProfile(), at: now).get())
    }

    func testCGMCOBHandlesMidIntervalBolusAndOverlappingMealRedistribution() throws {
        let samples = historicalSamples(Array(repeating: 120, count: 8))
        let meal = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:1")
        let before = TherapyTreatment(date: now.addingTimeInterval(-35 * 60),
            amount: 10, isIOB: true, stableIdentity: "bolus:1")
        let midway = TherapyTreatment(date: now.addingTimeInterval(-27 * 60),
            amount: 10, isIOB: true, stableIdentity: "bolus:1")
        let beforeInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal, before], historicalGlucose: samples)
        let midwayInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal, midway], historicalGlucose: samples)
        let beforeRemaining = try PenCGMCOBEstimator.estimate(snapshot: beforeInput,
            profile: historicalProfile(), at: now).get()
        let midwayRemaining = try PenCGMCOBEstimator.estimate(snapshot: midwayInput,
            profile: historicalProfile(), at: now).get()
        XCTAssertLessThan(beforeRemaining, midwayRemaining,
            "a bolus already active at interval start has more modeled effect")

        let small = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 10, isIOB: false, carbohydrateDurationMinutes: 30,
            stableIdentity: "meal:small")
        let large = TherapyTreatment(date: small.date, amount: 100, isIOB: false,
            carbohydrateDurationMinutes: 300, stableIdentity: "meal:large")
        var absorbed = [0.0, 0.0]
        PenCGMCOBEstimator.allocate(effectUnits: 10, from: small.date,
            to: small.date.addingTimeInterval(10 * 60), meals: [small, large],
            carbohydrateRatios: [6, 6], settings: TherapyModelSettings(), absorbed: &absorbed)
        XCTAssertEqual(absorbed[0], 10, accuracy: 0.001)
        XCTAssertEqual(absorbed[1], 50, accuracy: 0.001,
            "surplus is redistributed only to the concurrent active meal")
    }

    func testCGMCOBOscillationCancelsAndFastMealUsesOwnDuration() throws {
        let samples = historicalSamples([120, 120, 140, 120, 140, 120, 140, 120])
        let slow = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:slow")
        let fast = TherapyTreatment(date: slow.date, amount: 60, isIOB: false,
            carbohydrateDurationMinutes: 30, stableIdentity: "meal:fast")
        let slowInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [slow], historicalGlucose: samples)
        let fastInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [fast], historicalGlucose: samples)
        let slowRemaining = try PenCGMCOBEstimator.estimate(snapshot: slowInput,
            profile: historicalProfile(), at: now).get()
        let fastRemaining = try PenCGMCOBEstimator.estimate(snapshot: fastInput,
            profile: historicalProfile(), at: now).get()
        XCTAssertEqual(slowRemaining, 60 - 60 * 30 / (1.5 * 300), accuracy: 0.001,
            "alternating five-minute noise contributes no net absorption")
        XCTAssertEqual(fastRemaining, 60 - 60 * 30 / (1.5 * 30), accuracy: 0.001)
        XCTAssertLessThan(fastRemaining, slowRemaining)
    }

    func testCGMCOBRepeatedTwentyMinuteOscillationFallsBackToCurve() throws {
        let samples = historicalSamples([120, 120, 140, 140, 120, 120, 140, 140, 120],
            firstMinute: -40)
        let meal = TherapyTreatment(date: now.addingTimeInterval(-35 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:oscillation")
        let input = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: samples)
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: input,
            profile: historicalProfile(), at: now)), .oscillatingSignal,
            "two rises fully reversed by falls cannot be counted twice as absorption")
        let dose = PenBolusCalculator.calculate(snapshot: input, profile: historicalProfile(),
            glucose: .currentCGM, newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(dose.cobEvidence?.usedGrams, input.cobGrams)
    }

    func testCGMCOBTransitiveMealOverlapIncludesEarlierCompletedMeal() {
        let settings = TherapyModelSettings()
        let old = TherapyTreatment(date: now.addingTimeInterval(-75 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 30,
            stableIdentity: "meal:old")
        let middle = TherapyTreatment(date: now.addingTimeInterval(-40 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 30,
            stableIdentity: "meal:middle")
        let active = TherapyTreatment(date: now.addingTimeInterval(-10 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 30,
            stableIdentity: "meal:active")
        XCTAssertEqual(PenCGMCOBEstimator.historyStart(treatments: [old, middle, active],
            settings: settings, at: now), old.date)
    }

    func testCGMCOBTreatmentReadCoversOldMealOverlappingTwentyFourHourWindow() throws {
        let settings = TherapyModelSettings()
        let old = TherapyTreatment(date: now.addingTimeInterval(-35 * 60 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 480,
            stableIdentity: "meal:35h")
        let middle = TherapyTreatment(date: now.addingTimeInterval(-23 * 60 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 480,
            stableIdentity: "meal:23h")
        let active = TherapyTreatment(date: now.addingTimeInterval(-11 * 60 * 60),
            amount: 30, isIOB: false, carbohydrateDurationMinutes: 480,
            stableIdentity: "meal:11h")
        let lookback = PenCGMCOBEstimator.requiredTreatmentLookbackMinutes(settings: settings)
        XCTAssertGreaterThan(lookback, 35 * 60)
        XCTAssertEqual(PenCGMCOBEstimator.historyStart(
            treatments: [old, middle, active], settings: settings, at: now), old.date)
        let input = try snapshot(treatments: [old, middle, active])
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: input,
            profile: historicalProfile(), at: now)), .missingHistory,
            "an overlap extending beyond the bounded CGM history must use curve COB")
    }

    func testCGMCOBScopedHistoryRejectsNewerInvalidReadingOnSameSensor() throws {
        let latestValidDate = now.addingTimeInterval(-60)
        let valid = [PenCOBGlucoseRow(date: now.addingTimeInterval(-6 * 60),
                        sensorID: "sensor-a", valueMgdl: 120,
                        isValid: true, isSuppressed: false),
                     PenCOBGlucoseRow(date: latestValidDate,
                        sensorID: "sensor-a", valueMgdl: 121,
                        isValid: true, isSuppressed: false)]
        let newerRejected = PenCOBGlucoseRow(date: now, sensorID: "sensor-a",
            valueMgdl: 0, isValid: false, isSuppressed: false)
        XCTAssertEqual(fallbackReason(TherapyMetricsManager.scopedPenCOBHistory(
            rows: valid + [newerRejected], sensorID: "sensor-a",
            latestDate: latestValidDate)), .invalidHistory,
            "the old valid CGM remains usable for ordinary dosing but cannot justify a COB reduction")
        let newerSuppressed = PenCOBGlucoseRow(date: now, sensorID: "sensor-a",
            valueMgdl: 0, isValid: false, isSuppressed: true)
        let accepted = try TherapyMetricsManager.scopedPenCOBHistory(
            rows: valid + [newerSuppressed], sensorID: "sensor-a",
            latestDate: latestValidDate).get()
        XCTAssertEqual(accepted.last?.date, latestValidDate)
        let newerValid = PenCOBGlucoseRow(date: now, sensorID: "sensor-a",
            valueMgdl: 122, isValid: true, isSuppressed: false)
        XCTAssertEqual(fallbackReason(TherapyMetricsManager.scopedPenCOBHistory(
            rows: valid + [newerValid], sensorID: "sensor-a",
            latestDate: latestValidDate)), .changedInputs)
    }

    func testCGMCOBAllocatesGlucoseEffectWithEachMealsScheduledRatio() throws {
        let calendar = Calendar.current
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10,
            day: 4, hour: 9, minute: 40)))
        let first = day.addingTimeInterval(-15 * 60) // 09:25, 11 g/E
        let second = day.addingTimeInterval(-5 * 60) // 09:35, 13 g/E
        let meals = [TherapyTreatment(date: first, amount: 60, isIOB: false,
                        carbohydrateDurationMinutes: 240, stableIdentity: "meal:early"),
                     TherapyTreatment(date: second, amount: 60, isIOB: false,
                        carbohydrateDurationMinutes: 240, stableIdentity: "meal:late")]
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(profile.confirm(at: day.addingTimeInterval(-36 * 60 * 60)))
        let ratios = try meals.map { meal in
            try XCTUnwrap(profile.values(at: meal.date)?.carbohydrateRatio)
        }
        XCTAssertEqual(ratios, [11, 13])
        var absorbed = [0.0, 0.0]
        PenCGMCOBEstimator.allocate(effectUnits: 2, from: day,
            to: day.addingTimeInterval(10 * 60), meals: meals,
            carbohydrateRatios: ratios, settings: TherapyModelSettings(), absorbed: &absorbed)
        XCTAssertEqual(absorbed[0], 11, accuracy: 0.001)
        XCTAssertEqual(absorbed[1], 13, accuracy: 0.001,
            "equal effect shares use each meal's historical ratio, not one interval ratio")
    }

    @MainActor func testCGMCOBReviewRejectsEditedDeletedOrChangedSourceEvidence() throws {
        let samples = historicalSamples(Array(repeating: 120, count: 8))
        let meal = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:one")
        let original = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: samples)
        let editedMeal = TherapyTreatment(date: meal.date, amount: 40, isIOB: false,
            carbohydrateDurationMinutes: 300, stableIdentity: "meal:one")
        let edited = try PenDoseInputSnapshot.make(capturedAt: now,
            glucose: Array(samples.suffix(7)), treatments: [editedMeal],
            therapySettings: TherapyModelSettings(), treatmentRevision: 5,
            historicalGlucose: samples, sourceSignature: "source-a").get()
        let deleted = try PenDoseInputSnapshot.make(capturedAt: now,
            glucose: Array(samples.suffix(7)), treatments: [],
            therapySettings: TherapyModelSettings(), treatmentRevision: 5,
            historicalGlucose: samples, sourceSignature: "source-a").get()
        let switchedSource = try PenDoseInputSnapshot.make(capturedAt: now,
            glucose: Array(samples.suffix(7)), treatments: [meal],
            therapySettings: TherapyModelSettings(), treatmentRevision: 4,
            historicalGlucose: samples, sourceSignature: "source-b").get()
        XCTAssertFalse(PenDoseCalculatorViewModel.reviewInputsMatch(original, edited))
        XCTAssertFalse(PenDoseCalculatorViewModel.reviewInputsMatch(original, deleted))
        XCTAssertFalse(PenDoseCalculatorViewModel.reviewInputsMatch(original, switchedSource))
        XCTAssertTrue(PenDoseCalculatorViewModel.reviewInputsMatch(original, original))
    }

    @MainActor func testCGMCOBFailsBackForGapsSensorProfileAndUnidentifiedTreatment() throws {
        let samples = historicalSamples(Array(repeating: 120, count: 8))
        let meal = TherapyTreatment(date: now.addingTimeInterval(-30 * 60),
            amount: 60, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "meal:1")
        let gap = samples.filter { $0.date != now.addingTimeInterval(-20 * 60) &&
            $0.date != now.addingTimeInterval(-15 * 60) &&
            $0.date != now.addingTimeInterval(-10 * 60) }
        let gapInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: gap)
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: gapInput,
            profile: historicalProfile(), at: now)), .historyGap)
        let switched = samples.enumerated().map { index, sample in
            GlucoseForecastSample(date: sample.date, glucoseMgdl: sample.glucoseMgdl,
                sensorID: index == 2 ? "sensor-b" : "sensor-a")
        }
        let switchInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: switched)
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: switchInput,
            profile: historicalProfile(), at: now)), .sensorMismatch)
        let oldProfile = profile() // confirmed after the meal and cannot explain historical absorption
        let input = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal], historicalGlucose: samples)
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: input,
            profile: oldProfile, at: now)), .historicalProfileUnknown)
        let unidentified = TherapyTreatment(date: meal.date, amount: meal.amount,
            isIOB: false, carbohydrateDurationMinutes: 300)
        let unidentifiedInput = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [unidentified], historicalGlucose: samples)
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: unidentifiedInput,
            profile: historicalProfile(), at: now)), .missingTreatmentIdentity)

        let manual = PenBolusCalculator.calculate(snapshot: input,
            profile: historicalProfile(), glucose: .manual(valueMgdl: 120, measuredAt: now),
            newCarbs: .alreadyRecorded, safetyForecast: nil, at: now)
        XCTAssertEqual(manual.cobEvidence?.fallbackReason, .manualOrUntrendedGlucose)
        XCTAssertEqual(manual.cobEvidence?.usedGrams, input.cobGrams)
        let changed = try PenDoseInputSnapshot.make(capturedAt: now,
            glucose: Array(samples.suffix(7)), treatments: [meal],
            therapySettings: TherapyModelSettings(), treatmentRevision: 4,
            historicalGlucoseIssue: .changedInputs, sourceSignature: "source-a").get()
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: changed,
            profile: historicalProfile(), at: now)), .changedInputs)
        XCTAssertFalse(PenDoseCalculatorViewModel.reviewInputsMatch(input, changed),
            "a changed historical read must invalidate the reviewed proposal")
        let uncovered = try PenDoseInputSnapshot.make(capturedAt: now,
            glucose: Array(samples.suffix(7)), treatments: [meal],
            therapySettings: TherapyModelSettings(), treatmentRevision: 4,
            historicalGlucose: samples,
            historicalGlucoseIssue: .incompleteTreatmentHistory,
            sourceSignature: "source-a").get()
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: uncovered,
            profile: historicalProfile(), at: now)), .incompleteTreatmentHistory)
        let duplicate = try snapshot(glucose: Array(samples.suffix(7)),
            treatments: [meal, meal], historicalGlucose: samples)
        XCTAssertEqual(fallbackReason(PenCGMCOBEstimator.estimate(snapshot: duplicate,
            profile: historicalProfile(), at: now)), .duplicateTreatmentIdentity)
    }
}

private actor PenDoseSnapshotFeed {
    private var samples: [GlucoseForecastSample]
    private let treatments: [TherapyTreatment]
    private let historicalGlucose: [GlucoseForecastSample]?
    private let requestExpectations: [XCTestExpectation]
    private var calls = 0

    init(samples: [GlucoseForecastSample], treatments: [TherapyTreatment] = [],
         historicalGlucose: [GlucoseForecastSample]? = nil,
         requestExpectations: [XCTestExpectation] = []) {
        self.samples = samples
        self.treatments = treatments
        self.historicalGlucose = historicalGlucose
        self.requestExpectations = requestExpectations
    }

    func replace(with samples: [GlucoseForecastSample]) { self.samples = samples }

    func snapshot(at date: Date) -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason> {
        if calls < requestExpectations.count { requestExpectations[calls].fulfill() }
        calls += 1
        return PenDoseInputSnapshot.make(capturedAt: date, glucose: samples,
            treatments: treatments, therapySettings: TherapyModelSettings(),
            treatmentRevision: 1, historicalGlucose: historicalGlucose)
    }
}

private actor DelayedPenDoseSnapshotFeed {
    private var samples: [GlucoseForecastSample]
    private(set) var calls = 0
    private(set) var firstRequestWasCancelled = false
    private let requestExpectations: [XCTestExpectation]
    private let firstRequestReturned: XCTestExpectation?
    private var firstRequest: CheckedContinuation<Void, Never>?
    private var enteredWaiter: CheckedContinuation<Void, Never>?

    init(samples: [GlucoseForecastSample], requestExpectations: [XCTestExpectation] = [],
         firstRequestReturned: XCTestExpectation? = nil) {
        self.samples = samples
        self.requestExpectations = requestExpectations
        self.firstRequestReturned = firstRequestReturned
    }

    func replace(with samples: [GlucoseForecastSample]) { self.samples = samples }

    func snapshot(at date: Date) async -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason> {
        let capturedSamples = samples
        calls += 1
        let request = calls
        if request == 1 {
            await withCheckedContinuation { continuation in
                firstRequest = continuation
                requestExpectations.first?.fulfill()
                enteredWaiter?.resume()
                enteredWaiter = nil
            }
            firstRequestWasCancelled = Task.isCancelled
            firstRequestReturned?.fulfill()
        } else if request <= requestExpectations.count {
            requestExpectations[request - 1].fulfill()
        }
        return PenDoseInputSnapshot.make(capturedAt: date, glucose: capturedSamples, treatments: [],
            therapySettings: TherapyModelSettings(), treatmentRevision: 1)
    }

    func waitForFirstRequest() async {
        if calls > 0 { return }
        await withCheckedContinuation { enteredWaiter = $0 }
    }

    func releaseFirstRequest() {
        firstRequest?.resume()
        firstRequest = nil
    }
}

@MainActor final class PenDoseCalculatorViewModelTests: XCTestCase {
    private func confirmedProfile() -> PenDoseProfile {
        var result = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(result.confirm())
        return result
    }

    private func sample(_ minutesAgo: Double, value: Double,
                        sensorID: String = "sensor-a", at now: Date) -> GlucoseForecastSample {
        GlucoseForecastSample(date: now.addingTimeInterval(-minutesAgo * 60),
            glucoseMgdl: value, sensorID: sensorID)
    }

    @MainActor private final class ScenarioFixture {
        let suite = UUID().uuidString
        let defaults: UserDefaults
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let journal: CarbohydrateAdviceJournal
        let now = Date()
        var samples: [GlucoseForecastSample] = []
        var treatments: [TherapyTreatment] = []
        var revisionOffset = 0
        var reads = 0

        init() {
            defaults = UserDefaults(suiteName: suite)!
            journal = CarbohydrateAdviceJournal(directory: directory.appendingPathComponent("evidence"))
            defaults.glucoseForecastManualSensitivityMgdlPerUnit = 40
            defaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
            samples = [31.0, 26, 21, 16, 11, 6, 1].map {
                GlucoseForecastSample(date: now.addingTimeInterval(-$0 * 60),
                                      glucoseMgdl: 140, sensorID: "scenario-fixture")
            }
        }

        func model(profile: PenDoseProfile, reminder: String? = nil, forLiveActivity: Bool = false, offerMealDose: Bool = false,
                   beforeReturn: (() async -> Void)? = nil) -> PenDoseCalculatorViewModel {
            PenDoseCalculatorViewModel(coreDataManager: core, reminderMealUUID: reminder,
                logJournal: PenDoseLogJournal(directory: directory.appendingPathComponent("log")),
                metadataStore: forLiveActivity || offerMealDose ? MealPlanMetadataStore(directory: directory) : nil,
                profileProvider: { profile }, sourceReadyOverride: { true },
                snapshotProvider: { [self] date, _ in
                    reads += 1
                    let result = PenDoseInputSnapshot.make(capturedAt: date, glucose: samples,
                        treatments: treatments, therapySettings: TherapyModelSettings(defaults: defaults),
                        treatmentRevision: TherapyMetricsManager.shared.treatmentChangeRevision + revisionOffset,
                        sourceSignature: GlucoseForecastDataAdapter.presentationInputSignature(
                            horizonMinutes: 120, defaults: defaults))
                    await beforeReturn?()
                    return result
                }, automaticallyFillMealDose: !forLiveActivity, offerMealDose: offerMealDose,
                enablesCarbohydrateAdvice: !forLiveActivity,
                carbohydrateAdviceJournal: journal, forecastDefaults: defaults, mealShortcutDefaults: defaults,
                cartridgeMonitor: forLiveActivity || offerMealDose ? PenCartridgeMonitor(defaults: defaults) : .shared)
        }

        func cleanup() {
            journal.waitUntilIdle()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testLivePenReviewDoesNotLogUntilConfirmationAndLogsOnlyOnce() async throws {
        let fixture = ScenarioFixture()
        defer { fixture.cleanup() }
        fixture.samples = [31.0, 26, 21, 16, 11, 6, 1].map { sample($0, value: 225, at: fixture.now) }
        let profile = confirmedProfile()
        let model = fixture.model(profile: profile, forLiveActivity: true)
        let initial = await LivePenCalculation.review(model: model)
        let review = try XCTUnwrap(initial)
        let entries = TreatmentEntryAccessor(coreDataManager: fixture.core)
        XCTAssertEqual(model.suggestedUnits, review.units)
        XCTAssertEqual(review.measuredAt, fixture.samples.last?.date)
        XCTAssertEqual(review.sensorID, "sensor-a")
        XCTAssertFalse(review.stillPredictsHigh(limitMgdl: 230, at: .now), "A flat line is not a rising advisory")
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        XCTAssertTrue(entries.getLatestTreatments(howOld: nil).isEmpty)
        let refreshed = await LivePenCalculation.review(model: fixture.model(profile: profile, forLiveActivity: true))
        let current = try XCTUnwrap(refreshed)
        XCTAssertEqual(review.signature, current.signature)
        XCTAssertEqual(review.units, current.units)
        let saved = await current.logTaken()
        let repeated = await current.logTaken()
        XCTAssertTrue(saved)
        XCTAssertFalse(repeated)
        let logged = entries.getLatestTreatments(howOld: nil)
        XCTAssertEqual(logged.count, 1)
        XCTAssertEqual(logged.first?.treatmentType, .Insulin)
        XCTAssertEqual(logged.first?.value, current.units)
    }

    func testLivePenHighSoonUsesFreshRisingCurveOnceAndRequiresActualCrossing() async throws {
        let fixture = ScenarioFixture()
        defer { fixture.cleanup() }
        fixture.samples = [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 177 - ($0 - 1) * 2, at: fixture.now)
        }
        let model = fixture.model(profile: confirmedProfile(), forLiveActivity: true)
        let result = await LivePenCalculation.review(model: model)
        let review = try XCTUnwrap(result)
        XCTAssertTrue(review.stillPredictsHigh(limitMgdl: 180, at: .now))
        XCTAssertFalse(review.stillPredictsHigh(limitMgdl: 170, at: .now), "Already high")
        XCTAssertFalse(review.stillPredictsHigh(limitMgdl: 200, at: .now), "No forecast crossing")
        XCTAssertFalse(review.stillPredictsHigh(limitMgdl: 180, at: review.calculatedAt.addingTimeInterval(31)))
        XCTAssertEqual(fixture.reads, 1)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: fixture.core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testLivePenDefersToAppWhenCheckedCalculationIsBelowPreventiveLimit() async {
        let fixture = ScenarioFixture()
        defer { fixture.cleanup() }
        fixture.samples = [31.0, 26, 21, 16, 11, 6, 1].map { sample($0, value: 76, at: fixture.now) }
        var profile = PenDoseProfile.prefilledUnconfirmed
        profile.settings.targetsMmol = [.init(startMinute: 0, value: 3)]
        XCTAssertTrue(profile.confirm())
        let model = fixture.model(profile: profile, forLiveActivity: true)
        let result = await LivePenCalculation.review(model: model)
        guard case .checked? = model.calculation?.safety else { return XCTFail("Expected regular checked result") }
        XCTAssertGreaterThan(model.suggestedUnits ?? 0, 0)
        XCTAssertNil(result)
    }

    func testLivePenRejectsFallingStaleIncompleteOrChangedInputsAndPostReadingTreatment() async throws {
        let fixture = ScenarioFixture()
        defer { fixture.cleanup() }
        let profile = confirmedProfile()
        func review() async -> LivePenReview? {
            await LivePenCalculation.review(model: fixture.model(profile: profile, forLiveActivity: true))
        }
        let ages = [31.0, 26, 21, 16, 11, 6, 1]
        fixture.samples = ages.map { sample($0, value: 220 + $0, at: fixture.now) }
        let falling = await review()
        XCTAssertNil(falling)
        fixture.samples = ages.map { sample($0 + 6, value: 220, at: fixture.now) }
        let stale = await review()
        XCTAssertNil(stale)
        fixture.samples = ages.suffix(5).map { sample($0, value: 220, at: fixture.now) }
        let incomplete = await review()
        XCTAssertNil(incomplete)
        fixture.samples = ages.map { sample($0, value: 220, at: fixture.now) }
        fixture.revisionOffset = 1
        let changed = await review()
        XCTAssertNil(changed)
        fixture.revisionOffset = 0
        for insulin in [true, false] {
            fixture.treatments = [.init(date: fixture.now.addingTimeInterval(-15), amount: 1, isIOB: insulin)]
            let postReading = await review()
            XCTAssertNil(postReading)
        }
        fixture.treatments = []
        let original = await review()
        let checked = try XCTUnwrap(original)
        checked.model.carbohydratesText = "15"
        let edited = await checked.logTaken()
        XCTAssertFalse(edited)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: fixture.core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testLivePenDefersToCalculatorWhileConfirmedPizzaIsPending() async throws {
        let fixture = ScenarioFixture()
        defer { fixture.cleanup() }
        fixture.samples = [31.0, 26, 21, 16, 11, 6, 1].map { sample($0, value: 220, at: fixture.now) }
        let loggedAt = fixture.now.addingTimeInterval(-45 * 60)
        let mealID = UUID().uuidString
        let meal = TreatmentEntry(date: loggedAt, value: 80, treatmentType: .Carbs,
            nightscoutEventType: nil, enteredBy: "Synthetic test",
            nsManagedObjectContext: fixture.core.mainManagedObjectContext)
        meal.localTreatmentUUID = mealID
        meal.mealKindRaw = TreatmentMealKind.slow.rawValue
        meal.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.slow.durationMinutes)
        meal.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        XCTAssertTrue(fixture.core.saveChangesSynchronously())
        let plans = MealPlanMetadataStore(directory: fixture.directory)
        try plans.stage(.init(mealUUID: mealID, bolusUUID: nil, loggedAt: loggedAt,
            plannedAt: nil, grams: 80, pizzaSettings: .init(isEnabled: true, percentageNow: 50,
                reminderMinutes: 90), mealKind: .slow))
        let model = fixture.model(profile: confirmedProfile(), forLiveActivity: true)
        let review = await LivePenCalculation.review(model: model)
        XCTAssertNil(review)
        XCTAssertEqual(fixture.reads, 0)
        XCTAssertEqual(TreatmentEntryAccessor(coreDataManager: fixture.core).getLatestTreatments(howOld: nil).count, 1)
    }

    func testScenarioManualInsulinEditsOnlyChangeTheOverlayAndClosingDiscardsIt() async throws {
        let fixture = ScenarioFixture()
        let model = fixture.model(profile: confirmedProfile())
        defer { model.stop(); fixture.cleanup() }
        model.start()
        await waitForCalculation(model)
        let initial = try XCTUnwrap(model.scenarioForecast)
        XCTAssertNil(initial.scenarioPoints)
        let suggestion = model.calculation?.suggestedUnits
        let observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextDidSave,
            object: fixture.core.mainManagedObjectContext, queue: nil) { _ in
            XCTFail("Editing an unsaved scenario issued a treatment-store save")
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        // The journal rounds dates to milliseconds and excludes its upper bound.
        // Compare the same interval on both sides of the edit, including the first assessment.
        let start = fixture.now.addingTimeInterval(-1)
        let end = fixture.now.addingTimeInterval(60)
        let evidence = try await fixture.journal.records(from: start, to: end)
        XCTAssertEqual(evidence.count, 1)
        XCTAssertEqual(fixture.reads, 1)
        model.insulinToLogText = "1"
        let one = try XCTUnwrap(model.scenarioForecast?.scenarioPoints?.last)
        model.insulinToLogText = "2"
        let edited = try XCTUnwrap(model.scenarioForecast)
        XCTAssertLessThan(try XCTUnwrap(edited.scenarioPoints?.last).glucoseMgdl, one.glucoseMgdl)
        XCTAssertEqual(edited.baseline.points, initial.baseline.points)
        XCTAssertNil(edited.mlReference)
        XCTAssertEqual(model.calculation?.suggestedUnits, suggestion)
        model.insulinToLogText = "0.1"
        XCTAssertTrue(model.scenarioForecast?.scenarioUnavailable == true)
        XCTAssertNil(model.scenarioForecast?.scenarioPoints)
        model.insulinToLogText = "0"
        XCTAssertFalse(try XCTUnwrap(model.scenarioForecast).scenarioUnavailable)
        XCTAssertNil(model.scenarioForecast?.scenarioPoints)
        model.stop()
        XCTAssertNil(model.scenarioForecast)
        XCTAssertEqual(fixture.reads, 1)
        let after = try await fixture.journal.records(from: start, to: end)
        XCTAssertEqual(after, evidence)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: fixture.core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testScenarioPlannedPizzaUsesOnlyVisibleSplitNowAndFoodAtItsPlannedTime() async throws {
        let keys = [PizzaSplitSettings.enabledKey, PizzaSplitSettings.percentageKey, PizzaSplitSettings.reminderKey]
        let previous = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        XCTAssertTrue(PizzaSplitSettings(isEnabled: true, percentageNow: 50, reminderMinutes: 90).persist())
        let fixture = ScenarioFixture()
        let model = fixture.model(profile: confirmedProfile())
        defer { model.stop(); fixture.cleanup() }
        model.carbohydratesText = "45"
        model.mealKind = .slow
        model.chooseMealSplit(true)
        model.isPlannedMeal = true
        model.plannedDate = fixture.now.addingTimeInterval(23 * 60)
        model.start()
        await waitForCalculation(model)
        let displayed = try XCTUnwrap(model.scenarioForecast)
        let points = try XCTUnwrap(displayed.scenarioPoints)
        let units = try XCTUnwrap(model.calculationDetails?.suggestedNowUnits)
        XCTAssertGreaterThan(units, 0)
        XCTAssertLessThan(units, try XCTUnwrap(model.calculation?.suggestedUnits))
        XCTAssertEqual(model.insulinToLogText, PenDoseDisplayFormatter.insulinInput(units))
        let baseTimes = Set(displayed.baseline.points.map(\.date))
        let injection = try XCTUnwrap(points.first { !baseTimes.contains($0.date) }?.date)
        XCTAssertLessThan(injection, model.plannedDate)
        let expected = GlucoseForecastEngine.scenarioPoints(base: displayed.baseline, proposed: [
            .init(date: injection, amount: units, isIOB: true),
            .init(date: model.plannedDate, amount: 45, isIOB: false,
                  carbohydrateDurationMinutes: TreatmentMealKind.slow.durationMinutes)
        ], sensitivityMgdlPerUnit: 40, carbohydrateRatioGramsPerUnit: 10,
            settings: TherapyModelSettings(defaults: fixture.defaults))
        XCTAssertEqual(points, expected)
        let end = try XCTUnwrap(displayed.baseline.points.last?.date)
        let remaining = TherapyCalculations.carbsRemaining(grams: 45,
            minutes: end.timeIntervalSince(model.plannedDate) / 60, duration: TreatmentMealKind.slow.durationMinutes)
        XCTAssertEqual(displayed.slowMealPercentBeyondChart, Int((100 * remaining / 45).rounded()))
        XCTAssertNil(displayed.reminderGlucoseChangeMgdl)
        model.insulinToLogText = "0.1"
        XCTAssertNil(model.scenarioForecast?.slowMealPercentBeyondChart)
        model.insulinToLogText = "1"
        model.mealKind = .normal
        await model.calculate()
        XCTAssertNil(model.scenarioForecast?.slowMealPercentBeyondChart)
    }

    func testPizzaReminderScenarioLeavesAlreadyRegisteredFoodInBaselineOnly() async throws {
        let fixture = ScenarioFixture()
        fixture.treatments = [.init(date: fixture.now.addingTimeInterval(-35 * 60), amount: 15,
                                    isIOB: false, carbohydrateDurationMinutes: TreatmentMealKind.slow.durationMinutes,
                                    stableIdentity: "local:registered-pizza")]
        let model = fixture.model(profile: confirmedProfile(), reminder: "registered-pizza")
        defer { model.stop(); fixture.cleanup() }
        model.carbohydratesText = "15"
        model.start()
        await waitForCalculation(model)
        XCTAssertNil(try XCTUnwrap(model.scenarioForecast).scenarioPoints)
        model.insulinToLogText = "1"
        let displayed = try XCTUnwrap(model.scenarioForecast)
        let points = try XCTUnwrap(displayed.scenarioPoints)
        let grid = Set(displayed.baseline.points.map(\.date))
        let injection = try XCTUnwrap(points.first { !grid.contains($0.date) }?.date)
        XCTAssertEqual(points, GlucoseForecastEngine.scenarioPoints(base: displayed.baseline,
            proposed: [.init(date: injection, amount: 1, isIOB: true)], sensitivityMgdlPerUnit: 40,
            carbohydrateRatioGramsPerUnit: 10, settings: TherapyModelSettings(defaults: fixture.defaults)))
    }

    func testPizzaReassessmentUsesOnlyItsMealAndObservedCGMFromCurrentSnapshot() async throws {
        let fixture = ScenarioFixture()
        let meal = TherapyTreatment(date: fixture.now.addingTimeInterval(-90 * 60), amount: 20,
            isIOB: false, carbohydrateDurationMinutes: 360, stableIdentity: "local:meal")
        let otherMeal = TherapyTreatment(date: fixture.now.addingTimeInterval(-30 * 60), amount: 25,
            isIOB: false, carbohydrateDurationMinutes: 300, stableIdentity: "local:other")
        fixture.treatments = [otherMeal, meal]
        fixture.samples = fixture.samples.enumerated().map { index, sample in
            .init(date: sample.date, glucoseMgdl: 140 + Double(index), sensorID: sample.sensorID)
        }
        let model = fixture.model(profile: confirmedProfile(), reminder: "meal")
        defer { model.stop(); fixture.cleanup() }
        model.start()
        await waitForCalculation(model)
        let forecast = try XCTUnwrap(model.scenarioForecast)
        let end = try XCTUnwrap(forecast.baseline.points.last?.date)
        let remaining = TherapyCalculations.carbsRemaining(grams: 20,
            minutes: end.timeIntervalSince(meal.date) / 60, duration: 360)
        XCTAssertEqual(forecast.slowMealPercentBeyondChart, Int((100 * remaining / meal.amount).rounded()))
        XCTAssertEqual(forecast.reminderGlucoseChangeMgdl, 4)
        XCTAssertNil(forecast.scenarioPoints)
        let reads = fixture.reads
        model.insulinToLogText = "1"
        XCTAssertEqual(model.scenarioForecast?.slowMealPercentBeyondChart, forecast.slowMealPercentBeyondChart)
        XCTAssertEqual(fixture.reads, reads)
        model.scenarioReadingsDidChange()
        XCTAssertNil(model.scenarioForecast)
        fixture.treatments = [otherMeal]
        await model.calculate()
        XCTAssertNil(try XCTUnwrap(model.scenarioForecast).slowMealPercentBeyondChart)
        XCTAssertNil(model.scenarioForecast?.reminderGlucoseChangeMgdl)
        // A clock-skewed edit can be excluded by the baseline even when the meal date is in the past.
        fixture.treatments = [.init(date: meal.date, amount: meal.amount, isIOB: false,
            carbohydrateDurationMinutes: 360, knownAt: fixture.now.addingTimeInterval(3600),
            stableIdentity: "local:meal")]
        await model.calculate()
        XCTAssertNil(try XCTUnwrap(model.scenarioForecast).slowMealPercentBeyondChart)
        fixture.treatments = [meal, meal]
        await model.calculate()
        XCTAssertNil(try XCTUnwrap(model.scenarioForecast).slowMealPercentBeyondChart)
        fixture.treatments = [.init(date: fixture.now.addingTimeInterval(-240 * 60), amount: 20,
            isIOB: false, carbohydrateDurationMinutes: 300, stableIdentity: "local:meal")]
        await model.calculate()
        XCTAssertNil(try XCTUnwrap(model.scenarioForecast).slowMealPercentBeyondChart)
        XCTAssertEqual(model.scenarioForecast?.reminderGlucoseChangeMgdl, 4)
        model.refreshClock(now: fixture.now.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1))
        XCTAssertNil(model.scenarioForecast)
    }

    func testScenarioRequiresMatchingSettingsRevisionFreshReadingAndNoLaterSavedDose() async throws {
        let fixture = ScenarioFixture()
        let model = fixture.model(profile: confirmedProfile())
        defer { model.stop(); fixture.cleanup() }
        model.start()
        await waitForCalculation(model)
        XCTAssertNotNil(model.scenarioForecast)
        let readCount = fixture.reads
        model.scenarioReadingsDidChange()
        XCTAssertNil(model.scenarioForecast)
        XCTAssertEqual(fixture.reads, readCount)
        await model.calculate()
        XCTAssertNotNil(model.scenarioForecast)
        fixture.defaults.glucoseForecastManualSensitivityMgdlPerUnit = 45
        XCTAssertNil(model.scenarioForecast)
        fixture.revisionOffset = -1
        await model.calculate()
        XCTAssertNil(model.scenarioForecast)
        fixture.revisionOffset = 0
        fixture.treatments = [.init(date: fixture.now.addingTimeInterval(-30), amount: 1, isIOB: true)]
        await model.calculate()
        XCTAssertNil(model.scenarioForecast)
        fixture.samples.append(.init(date: fixture.now, glucoseMgdl: 141, sensorID: "scenario-fixture"))
        await model.calculate()
        XCTAssertEqual(model.scenarioForecast?.baseline.referenceDate, fixture.now)
        model.refreshClock(now: fixture.now.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1))
        XCTAssertNil(model.scenarioForecast)
        model.refreshClock(now: fixture.now)
        fixture.samples = fixture.samples.map {
            GlucoseForecastSample(date: $0.date, glucoseMgdl: $0.glucoseMgdl, sensorID: nil)
        }
        await model.calculate()
        XCTAssertNil(model.scenarioForecast)
    }

    func testDelayedSnapshotCannotRestoreScenarioAfterNewInputOrClosing() async throws {
        let fixture = ScenarioFixture()
        let returned = expectation(description: "Old snapshot returns")
        let feed = DelayedPenDoseSnapshotFeed(samples: [], firstRequestReturned: returned)
        let model = fixture.model(profile: confirmedProfile(), beforeReturn: { _ = await feed.snapshot(at: Date()) })
        defer { model.stop(); fixture.cleanup() }
        model.start()
        await feed.waitForFirstRequest()
        fixture.samples.append(.init(date: fixture.now, glucoseMgdl: 141, sensorID: "scenario-fixture"))
        model.insulinToLogText = "1"
        await model.calculate()
        XCTAssertEqual(try XCTUnwrap(model.scenarioForecast).baseline.referenceDate, fixture.now)
        XCTAssertNotNil(model.scenarioForecast?.scenarioPoints)
        model.stop()
        await feed.releaseFirstRequest()
        await fulfillment(of: [returned], timeout: 2)
        XCTAssertNil(model.scenarioForecast)
    }

    func testExplicitCGMPinSurvivesNewReadingWithoutTrendAndResetsAfterValidTrend() async throws {
        let now = Date()
        let initial = sample(5, value: 120, at: now)
        let feed = PenDoseSnapshotFeed(samples: [initial])
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        await viewModel.calculate()
        XCTAssertEqual(viewModel.calculation?.unavailableReason, .missingTwentyMinuteTrend)

        viewModel.selectDisplayedCGMWithoutTrend()
        await viewModel.calculate()
        XCTAssertEqual(viewModel.glucoseChoice, .confirmStaleCGM)
        XCTAssertEqual(viewModel.calculation?.glucoseMgdl, initial.glucoseMgdl)
        XCTAssertEqual(viewModel.calculation?.glucoseMeasuredAt, initial.date)
        XCTAssertEqual(viewModel.calculation?.glucoseSensorID, initial.sensorID)
        XCTAssertTrue(viewModel.calculation?.trendWasIntentionallyZero == true)

        let newWithoutTrend = sample(1, value: 145, at: now)
        await feed.replace(with: [initial, newWithoutTrend])
        await viewModel.calculate()
        XCTAssertEqual(viewModel.glucoseChoice, .confirmStaleCGM)
        XCTAssertEqual(viewModel.displayedGlucoseValueMgdl, initial.glucoseMgdl)
        XCTAssertEqual(viewModel.displayedGlucoseDate, initial.date)
        XCTAssertEqual(viewModel.calculation?.glucoseMgdl, initial.glucoseMgdl)

        let continuous = [21.0, 16, 11, 6, 1].map { minutes in
            sample(minutes, value: 145 - minutes, at: now)
        }
        await feed.replace(with: continuous)
        await viewModel.calculate()
        XCTAssertEqual(viewModel.glucoseChoice, .currentCGM)
        await viewModel.calculate()
        XCTAssertEqual(viewModel.calculation?.glucoseMgdl, continuous.last?.glucoseMgdl)
        XCTAssertFalse(viewModel.calculation?.trendWasIntentionallyZero ?? true)
    }

    func testOlderAsyncCalculationCannotOverwriteNewerChangedDraft() async throws {
        let now = Date()
        let readings = [21.0, 16, 11, 6, 1].map { minutes in
            sample(minutes, value: 140 - minutes, at: now)
        }
        let feed = DelayedPenDoseSnapshotFeed(samples: readings)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        viewModel.carbohydratesText = "10"
        let older = Task { await viewModel.calculate() }
        await feed.waitForFirstRequest()
        viewModel.carbohydratesText = "20"
        await viewModel.calculate()
        XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 20)
        await feed.releaseFirstRequest()
        await older.value
        XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 20)
        XCTAssertFalse(viewModel.isCalculating)
    }

    func testClockMinuteBoundaryInvalidatesSuggestionWithoutNewSensorEvent() async throws {
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [sample(5, value: 120, at: now)])
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        viewModel.start()
        await viewModel.calculate()
        viewModel.selectDisplayedCGMWithoutTrend()
        await viewModel.calculate()
        XCTAssertTrue(viewModel.isReviewCurrent)
        viewModel.refreshClock(now: now.addingTimeInterval(65))
        XCTAssertTrue(viewModel.isCalculating,
            "The existing 15-second clock must invalidate a dose at the next minute boundary")
        XCTAssertFalse(viewModel.isReviewCurrent)
        viewModel.stop()
    }

    func testReopeningDoseScreenInvalidatesPreviousSuggestionBeforeRefresh() async throws {
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [sample(5, value: 120, at: now)])
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        viewModel.start()
        await viewModel.calculate()
        viewModel.selectDisplayedCGMWithoutTrend()
        await viewModel.calculate()
        XCTAssertTrue(viewModel.isReviewCurrent)
        viewModel.stop()
        viewModel.start()
        XCTAssertFalse(viewModel.isReviewCurrent,
            "reopening must not leave the previous copyable dose on screen")
        viewModel.stop()
    }

    private func waitForCalculation(_ viewModel: PenDoseCalculatorViewModel) async {
        guard viewModel.isCalculating else { return }
        let finished = expectation(description: "The current calculation finished")
        let observation = viewModel.$isCalculating.dropFirst().filter { !$0 }.sink { _ in
            finished.fulfill()
        }
        defer { observation.cancel() }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertFalse(viewModel.isCalculating)
    }

    func testOpeningAndReopeningStartsWithoutInputDebounceAndPreservesEnteredFields() async throws {
        let now = Date()
        let opened = expectation(description: "Opening requests its snapshot without input debounce")
        let reopened = expectation(description: "Reopening requests a fresh snapshot without input debounce")
        let readings = [21.0, 16, 11, 6, 1].map { sample($0, value: 140 - $0, at: now) }
        let feed = PenDoseSnapshotFeed(samples: readings, requestExpectations: [opened, reopened])
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        defer { viewModel.stop() }
        let plannedDate = now.addingTimeInterval(20 * 60)
        let manualDate = now.addingTimeInterval(-3 * 60)
        viewModel.carbohydratesText = "23,5"
        viewModel.mealKind = .slow
        viewModel.isPlannedMeal = true
        viewModel.plannedDate = plannedDate
        viewModel.manualGlucoseText = "6,4"
        viewModel.manualGlucoseDate = manualDate
        viewModel.insulinToLogText = "2,75"
        for request in [opened, reopened] {
            viewModel.start()
            XCTAssertTrue(viewModel.isCalculating)
            XCTAssertFalse(viewModel.isReviewCurrent,
                "Opening must invalidate the previous copyable suggestion synchronously")
            await fulfillment(of: [request], timeout: 0.3)
            await waitForCalculation(viewModel)
            XCTAssertTrue(viewModel.isReviewCurrent)
            XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 23.5)
            XCTAssertEqual(viewModel.carbohydratesText, "23,5")
            XCTAssertEqual(viewModel.mealKind, .slow)
            XCTAssertTrue(viewModel.isPlannedMeal)
            XCTAssertEqual(viewModel.plannedDate, plannedDate)
            XCTAssertEqual(viewModel.manualGlucoseText, "6,4")
            XCTAssertEqual(viewModel.manualGlucoseDate, manualDate)
            XCTAssertEqual(viewModel.insulinToLogText, "2,75", "Calculating must never copy a dose automatically")
            viewModel.stop()
        }
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testRestartCancelsStartupAndOlderSnapshotCannotOverwriteSameDraft() async throws {
        let now = Date()
        let opened = expectation(description: "The first startup snapshot is held")
        let restarted = expectation(description: "Restart requests a new snapshot immediately")
        let returned = expectation(description: "The cancelled startup snapshot returned")
        let feed = DelayedPenDoseSnapshotFeed(
            samples: [21.0, 16, 11, 6, 1].map { sample($0, value: 140 - $0, at: now) },
            requestExpectations: [opened, restarted], firstRequestReturned: returned)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        defer { viewModel.stop(); Task { await feed.releaseFirstRequest() } }
        viewModel.carbohydratesText = "10"
        viewModel.start()
        await fulfillment(of: [opened], timeout: 0.3)
        await feed.replace(with: [21.0, 16, 11, 6, 1].map { sample($0, value: 180, at: now) })
        viewModel.start()
        XCTAssertTrue(viewModel.isCalculating)
        XCTAssertFalse(viewModel.isReviewCurrent)
        await fulfillment(of: [restarted], timeout: 0.3)
        await waitForCalculation(viewModel)
        XCTAssertEqual(viewModel.calculation?.glucoseMgdl, 180)
        let stalePublication = expectation(description: "An old generation must never publish after restart")
        stalePublication.isInverted = true
        let observation = viewModel.$calculation.dropFirst().sink { _ in stalePublication.fulfill() }
        defer { observation.cancel() }
        await feed.releaseFirstRequest()
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [stalePublication], timeout: 0.3)
        let cancelled = await feed.firstRequestWasCancelled
        XCTAssertTrue(cancelled, "Restart must cancel the same task that owns the startup calculation")
        XCTAssertEqual(viewModel.calculation?.glucoseMgdl, 180)
        XCTAssertTrue(viewModel.isReviewCurrent)
    }

    func testQuickInputCancelsStartupAndOnlyCalculatesLatestDebouncedDraft() async throws {
        let now = Date()
        let opened = expectation(description: "The startup snapshot is held")
        let edited = expectation(description: "The final input draft requests one snapshot")
        let returned = expectation(description: "The cancelled startup snapshot returned")
        let feed = DelayedPenDoseSnapshotFeed(
            samples: [21.0, 16, 11, 6, 1].map { sample($0, value: 140 - $0, at: now) },
            requestExpectations: [opened, edited], firstRequestReturned: returned)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        defer { viewModel.stop(); Task { await feed.releaseFirstRequest() } }
        viewModel.carbohydratesText = "10"
        viewModel.insulinToLogText = "2,75"
        viewModel.start()
        await fulfillment(of: [opened], timeout: 0.3)
        viewModel.carbohydratesText = "20"
        try await Task.sleep(for: .milliseconds(100))
        let changedAt = Date()
        viewModel.carbohydratesText = "30"
        XCTAssertFalse(viewModel.isReviewCurrent)
        XCTAssertTrue(viewModel.isCalculating)
        await fulfillment(of: [edited], timeout: 2)
        await waitForCalculation(viewModel)
        let calculatedAt = try XCTUnwrap(viewModel.calculationDetails?.calculatedAt)
        XCTAssertGreaterThanOrEqual(calculatedAt.timeIntervalSince(changedAt), 0.4)
        XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 30)
        let stalePublication = expectation(description: "The cancelled startup must not replace the latest draft")
        stalePublication.isInverted = true
        let observation = viewModel.$calculation.dropFirst().sink { _ in stalePublication.fulfill() }
        defer { observation.cancel() }
        await feed.releaseFirstRequest()
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [stalePublication], timeout: 0.3)
        let calls = await feed.calls
        let cancelled = await feed.firstRequestWasCancelled
        XCTAssertEqual(calls, 2, "Intermediate edits must not request snapshots")
        XCTAssertTrue(cancelled)
        XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 30)
        XCTAssertEqual(viewModel.insulinToLogText, "2,75")
        XCTAssertFalse(viewModel.isCalculating)
    }

    func testClosingCancelsStartupAndPreventsLateSnapshotPublication() async throws {
        let now = Date()
        let opened = expectation(description: "The startup snapshot is held")
        let returned = expectation(description: "The cancelled startup snapshot returned")
        let feed = DelayedPenDoseSnapshotFeed(
            samples: [21.0, 16, 11, 6, 1].map { sample($0, value: 140 - $0, at: now) },
            requestExpectations: [opened], firstRequestReturned: returned)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        defer { viewModel.stop(); Task { await feed.releaseFirstRequest() } }
        viewModel.start()
        await fulfillment(of: [opened], timeout: 0.3)
        viewModel.stop()
        XCTAssertFalse(viewModel.isCalculating)
        XCTAssertFalse(viewModel.isReviewCurrent)
        let stalePublication = expectation(description: "Closing must reject the late startup result")
        stalePublication.isInverted = true
        let observation = viewModel.$calculation.dropFirst().sink { _ in stalePublication.fulfill() }
        defer { observation.cancel() }
        await feed.releaseFirstRequest()
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [stalePublication], timeout: 0.3)
        let cancelled = await feed.firstRequestWasCancelled
        XCTAssertTrue(cancelled)
        XCTAssertNil(viewModel.calculation)
        XCTAssertNil(viewModel.latestGlucoseDate)
        XCTAssertNil(viewModel.latestGlucoseValueMgdl)
        XCTAssertFalse(viewModel.isCalculating)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testMealDoseAutofillUsesCurrentSuggestionAndFollowsCarbohydrateChanges() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
        defer { viewModel.stop() }
        viewModel.carbohydratesText = "20"
        viewModel.start()
        await viewModel.calculate()
        let firstSuggestion = try XCTUnwrap(viewModel.suggestedUnits)
        XCTAssertEqual(viewModel.insulinToLogText,
            PenDoseDisplayFormatter.insulinInput(firstSuggestion))
        XCTAssertTrue(viewModel.usesAutomaticMealDose)
        XCTAssertTrue(viewModel.canLog)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: core)
            .getLatestTreatments(howOld: nil).isEmpty, "Filling a dose must never register a treatment")

        viewModel.carbohydratesText = "60"
        XCTAssertTrue(viewModel.isCalculating)
        XCTAssertEqual(viewModel.insulinToLogText, "", "An obsolete automatic dose must not remain loggable")
        XCTAssertFalse(viewModel.canLog)
        await viewModel.calculate()
        let newSuggestion = try XCTUnwrap(viewModel.suggestedUnits)
        XCTAssertGreaterThan(newSuggestion, firstSuggestion)
        XCTAssertEqual(viewModel.insulinToLogText,
            PenDoseDisplayFormatter.insulinInput(newSuggestion))
        XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 60)
    }

    func testProfileDifferencesUseCapturedForecastAndPenValues() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let model = fixture.model(profile: confirmedProfile())
        await model.calculate()
        let details = try XCTUnwrap(model.calculationDetails)
        let displayed = details.profileDifferences(mgdl: true)
        XCTAssertTrue(displayed.ratio?.contains("Prognose 10 g/E") == true)
        XCTAssertTrue(displayed.correction?.contains("Prognose 40 mg/dL pr. E") == true)
        XCTAssertTrue(details.profileDifferences(mgdl: false).correction?.contains("mmol/L pr. E") == true)
        fixture.defaults.glucoseForecastManualSensitivityMgdlPerUnit =
            details.correctionMmolPerUnit * PenBolusCalculator.mgdlPerMmol
        fixture.defaults.glucoseForecastManualCarbRatioGramsPerUnit = details.carbohydrateRatio
        await model.calculate()
        let fresh = try XCTUnwrap(model.calculationDetails)
        XCTAssertNil(fresh.profileDifferences(mgdl: true).ratio)
        XCTAssertNil(fresh.profileDifferences(mgdl: false).correction)
        XCTAssertEqual(details.profileDifferences(mgdl: true).correction, displayed.correction)
    }

    func testWalkInvalidatesAutomaticMealDoseAndManualLoggingStillWorks() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        var walking = false
        let feed = PenDoseSnapshotFeed(samples: fixture.samples)
        let profile = confirmedProfile()
        let model = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults,
            walkStatus: { walking })
        model.carbohydratesText = "25"
        await model.calculate()
        XCTAssertFalse(model.insulinToLogText.isEmpty)
        walking = true
        XCTAssertFalse(model.isReviewCurrent)
        XCTAssertFalse(model.canLog)
        await model.calculate()
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        XCTAssertTrue(model.hasOpenWalk)
        XCTAssertNil(model.suggestedUnits)
        XCTAssertNil(model.calculationDetails?.suggestedNowUnits)
        model.copySuggestion()
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        let response = model.watchResponse(requestID: UUID(), profileSignature: "test", dataSignature: "test")
        XCTAssertNil(response.suggestedUnits)
        XCTAssertNil(response.safetyRaw)
        XCTAssertEqual(response.unavailableReason, PenDoseCalculatorViewModel.walkNotice)
        model.insulinToLogText = "1"
        XCTAssertTrue(model.requestLog())
        model.cancelLogConfirmation()
        walking = false
        await model.calculate()
        XCTAssertEqual(model.insulinToLogText, "1")
    }

    func testLogLabelDistinguishesMealsInsulinAndBothWithoutLogging() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let model = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true })
        model.start()
        defer { model.stop() }
        model.insulinToLogText = "0"
        model.carbohydratesText = "20"
        XCTAssertEqual(model.logButtonTitle, "Registrér 20 g kulhydrat uden insulin")
        XCTAssertEqual(model.registration(allowDose: true)?.title, model.logButtonTitle)
        model.insulinToLogText = "2,5"
        XCTAssertEqual(model.logButtonTitle, "Registrér 20 g kulhydrat\nog 2,5 E insulin")
        XCTAssertEqual(model.registration(allowDose: true)?.title, model.logButtonTitle)
        model.carbohydratesText = ""
        XCTAssertEqual(model.logButtonTitle, "Registrér 2,5 E insulin")
        XCTAssertEqual(model.registration(allowDose: false)?.title, model.logButtonTitle)
        XCTAssertNil(model.confirmationDraft)
        model.insulinToLogText = "?"
        XCTAssertFalse(model.canLog)
        XCTAssertEqual(model.logButtonTitle, model.logValidationMessage)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testPlannedPizzaAutofillCopiesTheAlreadySplitPenSuggestion() async throws {
        let defaults = UserDefaults.standard
        let keys = [PizzaSplitSettings.enabledKey, PizzaSplitSettings.percentageKey,
            PizzaSplitSettings.reminderKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        XCTAssertTrue(PizzaSplitSettings(isEnabled: true, percentageNow: 70,
            reminderMinutes: 90).persist())
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let now = Date()
        let planned = now.addingTimeInterval(15 * 60)
        let feed = PenDoseSnapshotFeed(samples: [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
        viewModel.carbohydratesText = "45"
        viewModel.mealKind = .slow
        await viewModel.calculate()
        XCTAssertNil(viewModel.calculationDetails?.pizzaPercentageNow)
        XCTAssertEqual(viewModel.suggestedUnits, viewModel.calculation?.suggestedUnits)
        XCTAssertEqual(viewModel.insulinToLogText, "", "The full unsplit suggestion needs explicit selection")
        viewModel.chooseMealSplit(true)
        viewModel.isPlannedMeal = true
        viewModel.plannedDate = planned
        await viewModel.calculate()
        let details = try XCTUnwrap(viewModel.calculationDetails)
        let suggestion = try XCTUnwrap(viewModel.suggestedUnits)
        XCTAssertEqual(details.pizzaPercentageNow, 70)
        XCTAssertEqual(details.pizzaReminderMinutes, 90)
        XCTAssertEqual(viewModel.insulinToLogText, PenDoseDisplayFormatter.insulinInput(suggestion))
        XCTAssertEqual(suggestion, details.suggestedNowUnits)
        XCTAssertEqual(viewModel.plannedDate, planned)
        XCTAssertTrue(viewModel.canLog)
        let time = planned.formatted(date: .omitted, time: .shortened)
        let plan = "Planlæg 45 g kulhydrat kl. \(time)"
        XCTAssertEqual(viewModel.logButtonTitle, "Registrér \(PenDoseDisplayFormatter.insulinInput(suggestion)) E insulin\n\(plan)")
        XCTAssertEqual(viewModel.registration(allowDose: true)?.title, viewModel.logButtonTitle)
        XCTAssertEqual(PenDoseCalculatorViewModel.Registration.actionTitle(carbs: 45, units: 0, date: planned), plan)
        viewModel.insulinToLogText = "1"
        viewModel.chooseMealSplit(false)
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, "1")
        XCTAssertNil(viewModel.calculationDetails?.pizzaReminderMinutes)
        XCTAssertTrue(TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil).isEmpty)
    }

    func testManualDoseIncludingZeroAndClearingAlwaysWinsOverAutofill() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        var profile = PenDoseProfile.prefilledUnconfirmed
        profile.settings.penStepUnits = 0.25
        XCTAssertTrue(profile.confirm())
        for manualText in ["2,75", "0", ""] {
            let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
                profileProvider: { profile }, sourceReadyOverride: { true },
                snapshotProvider: { date, _ in await feed.snapshot(at: date) },
                automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
            viewModel.carbohydratesText = "45"
            viewModel.start()
            await viewModel.calculate()
            XCTAssertFalse(viewModel.insulinToLogText.isEmpty)
            viewModel.insulinToLogText = manualText
            viewModel.carbohydratesText = "60"
            XCTAssertEqual(viewModel.insulinToLogText, manualText)
            XCTAssertTrue(viewModel.canLog, "An explicit manual dose or zero may be logged during calculation")
            XCTAssertFalse(viewModel.usesAutomaticMealDose)
            await viewModel.calculate()
            XCTAssertEqual(viewModel.insulinToLogText, manualText)
            viewModel.stop()
        }
    }

    func testPendingAutofillCannotLogCarbohydratesAndLateResultCannotRestoreOldDose() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let now = Date()
        let feed = DelayedPenDoseSnapshotFeed(samples: [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
        defer { viewModel.stop(); Task { await feed.releaseFirstRequest() } }
        viewModel.carbohydratesText = "10"
        let old = Task { await viewModel.calculate() }
        await feed.waitForFirstRequest()
        XCTAssertTrue(viewModel.isCalculating)
        XCTAssertFalse(viewModel.canLog)
        XCTAssertFalse(viewModel.requestLog())
        XCTAssertNil(viewModel.confirmationDraft,
            "A fast Log tap must not freeze an accidental carbohydrate-only operation")
        viewModel.carbohydratesText = "30"
        await viewModel.calculate()
        let latestSuggestion = try XCTUnwrap(viewModel.suggestedUnits)
        let expectedText = PenDoseDisplayFormatter.insulinInput(latestSuggestion)
        XCTAssertEqual(viewModel.insulinToLogText, expectedText)
        await feed.releaseFirstRequest()
        await old.value
        XCTAssertEqual(viewModel.calculationDetails?.newCarbsGrams, 30)
        XCTAssertEqual(viewModel.insulinToLogText, expectedText)
        XCTAssertTrue(viewModel.isReviewCurrent)
        XCTAssertTrue(viewModel.canLog)
    }

    func testBlockedOrFailedCalculationNeverAutofillsAValidZeroDose() async throws {
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [21.0, 16, 11, 6, 1].map {
            sample($0, value: 45, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        var readFails = false
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in
                if readFails { return .failure(.missingGlucose) }
                return await feed.snapshot(at: date)
            }, automaticallyFillMealDose: true)
        viewModel.carbohydratesText = "45"
        await viewModel.calculate()
        guard case .blockedCurrentLow = viewModel.calculation?.safety else {
            return XCTFail("Synthetic low glucose must keep the existing safety block")
        }
        XCTAssertNil(viewModel.suggestedUnits)
        XCTAssertEqual(viewModel.insulinToLogText, "")
        XCTAssertTrue(viewModel.isReviewCurrent)
        XCTAssertTrue(viewModel.canLog, "A blocked dose must not prevent logging carbohydrate alone")
        XCTAssertFalse(viewModel.requestLog())
        XCTAssertEqual(viewModel.confirmationDraft?.insulinUnits, 0)
        viewModel.cancelLogConfirmation()

        readFails = true
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, "")
        XCTAssertNil(viewModel.suggestedUnits)
        XCTAssertFalse(viewModel.canLog, "Unknown automatic dose must require an explicit manual choice")
        viewModel.insulinToLogText = "0"
        XCTAssertTrue(viewModel.canLog)
        viewModel.insulinToLogText = "2,0"
        XCTAssertTrue(viewModel.requestLog(), "Manual insulin without calculation still requires confirmation")
        XCTAssertEqual(viewModel.confirmationDraft?.insulinUnits, 2)
        viewModel.cancelLogConfirmation()
    }

    func testUncheckedForecastBlocksCopyAndFreezesManuallyRecordedDoseAndFoodUntilSave() async throws {
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [21.0, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            logJournal: PenDoseLogJournal(directory: directory),
            metadataStore: MealPlanMetadataStore(directory: directory),
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true)
        viewModel.carbohydratesText = "45"
        await viewModel.calculate()
        guard case .forecastUnchecked = viewModel.calculation?.safety else {
            return XCTFail("The short synthetic history must preserve the forecast warning")
        }
        let units = try XCTUnwrap(viewModel.suggestedUnits)
        XCTAssertTrue(viewModel.insulinToLogText.isEmpty, "An unchecked proposal is never filled automatically")
        viewModel.copySuggestion()
        XCTAssertFalse(viewModel.canCopySuggestion)
        XCTAssertTrue(viewModel.insulinToLogText.isEmpty)
        viewModel.insulinToLogText = PenDoseDisplayFormatter.insulinInput(units)
        let doseText = viewModel.insulinToLogText
        XCTAssertFalse(viewModel.usesAutomaticMealDose)
        XCTAssertGreaterThan(units, 0)
        XCTAssertTrue(viewModel.requestLog(), "Orange warning must still require the existing confirmation")
        let draft = try XCTUnwrap(viewModel.confirmationDraft)
        XCTAssertEqual(draft.insulinUnits, units)
        XCTAssertEqual(draft.carbohydrateGrams, 45)
        XCTAssertFalse(viewModel.canLog)

        viewModel.carbohydratesText = "60"
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, doseText, "New suggestions cannot change a frozen operation")
        XCTAssertFalse(viewModel.requestLog())
        XCTAssertEqual(viewModel.confirmationDraft?.operation.bolusUUID, draft.operation.bolusUUID)
        XCTAssertEqual(viewModel.confirmationDraft?.operation.mealUUID, draft.operation.mealUUID)
        XCTAssertEqual(viewModel.confirmationDraft?.insulinUnits, units)
        XCTAssertEqual(viewModel.confirmationDraft?.carbohydrateGrams, 45)
        let saved = await viewModel.confirmLog()
        XCTAssertTrue(saved)
        let entries = TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first { $0.treatmentType == .Insulin }?.value, units)
        XCTAssertEqual(entries.first { $0.treatmentType == .Carbs }?.value, 45)
        XCTAssertEqual(entries.first { $0.treatmentType == .Insulin }?.localTreatmentUUID, draft.operation.bolusUUID)
        XCTAssertEqual(viewModel.insulinToLogText, "")
    }

    func testZeroOrInvalidCarbohydratesClearOnlyAutomaticDose() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
        viewModel.start()
        defer { viewModel.stop() }
        viewModel.carbohydratesText = "45"
        await viewModel.calculate()
        XCTAssertFalse(viewModel.insulinToLogText.isEmpty)
        viewModel.carbohydratesText = "0"
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, "", "Removing food must not leave its automatic insulin")
        XCTAssertFalse(viewModel.canLog)
        viewModel.carbohydratesText = "45"
        await viewModel.calculate()
        XCTAssertFalse(viewModel.insulinToLogText.isEmpty)
        viewModel.carbohydratesText = "invalid"
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, "")
        XCTAssertFalse(viewModel.canLog)
        viewModel.insulinToLogText = "2,0"
        viewModel.carbohydratesText = ""
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, "2,0", "No-food calculations must preserve actual manual insulin")
        XCTAssertTrue(viewModel.canLog)
    }

    func testExplicitMealChoiceSurvivesOnlyAnUnchangedSuggestionAfterManualOverride() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [31.0, 26, 21, 16, 11, 6, 1].map {
            sample($0, value: 140, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
        viewModel.carbohydratesText = "20"
        await viewModel.calculate()
        viewModel.insulinToLogText = "2,0"
        XCTAssertFalse(viewModel.usesAutomaticMealDose)
        XCTAssertTrue(viewModel.isLoggingOwnDose)
        viewModel.copySuggestion()
        XCTAssertTrue(viewModel.usesAutomaticMealDose)
        XCTAssertFalse(viewModel.isLoggingOwnDose)
        XCTAssertEqual(viewModel.insulinToLogText,
            PenDoseDisplayFormatter.insulinInput(try XCTUnwrap(viewModel.suggestedUnits)))
        let chosen = viewModel.insulinToLogText
        await viewModel.calculate()
        XCTAssertEqual(viewModel.insulinToLogText, chosen)
        XCTAssertTrue(viewModel.canLog)
        viewModel.carbohydratesText = "60"
        await viewModel.calculate()
        XCTAssertTrue(viewModel.insulinToLogText.isEmpty)
        XCTAssertTrue(viewModel.statusMessage?.contains("ændret") == true)
        XCTAssertFalse(viewModel.canLog)
        XCTAssertFalse(viewModel.requestLog())
        XCTAssertNil(viewModel.confirmationDraft)
        await viewModel.calculate()
        XCTAssertTrue(viewModel.insulinToLogText.isEmpty)
        viewModel.copySuggestion()
        XCTAssertTrue(viewModel.canLog)
        XCTAssertNotEqual(chosen, viewModel.insulinToLogText)
        XCTAssertEqual(viewModel.insulinToLogText,
            PenDoseDisplayFormatter.insulinInput(try XCTUnwrap(viewModel.suggestedUnits)))
    }

    func testManualLowAppearsWithoutDoseSnapshotAndReflectsCurrentText() {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let model = fixture.model(profile: .prefilledUnconfirmed)
        model.glucoseChoice = .manual
        model.manualGlucoseDate = Date().addingTimeInterval(-61)
        model.manualGlucoseText = model.glucoseUnitIsMgdl ? "62" : "3,4"
        XCTAssertTrue(model.lowHelp.low)
        XCTAssertEqual(model.lowHelp.reading?.manual, true)
        XCTAssertFalse(model.canCopySuggestion)
        model.manualGlucoseText = model.glucoseUnitIsMgdl ? "120" : "6,7"
        XCTAssertFalse(model.lowHelp.low)
        model.manualGlucoseText = ""
        XCTAssertNil(model.lowHelp.reading)
    }

    func testMealOfferKeepsInsulinBlankAndRequiresTheDisplayedCalculation() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let model = fixture.model(profile: confirmedProfile(), offerMealDose: true)
        model.carbohydratesText = "30"
        await model.calculate()
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        let first = try XCTUnwrap(model.registration(allowDose: true))
        XCTAssertTrue(first.isProposal)
        XCTAssertGreaterThan(first.units, 0)
        XCTAssertNil(model.confirmationDraft)
        model.carbohydratesText = "45"
        await model.calculate()
        XCTAssertEqual(model.requestRegistration(first, allowDose: true), .rejected)
        model.copySuggestion(displayedUnits: first.units, generation: first.generation, replacing: "")
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        XCTAssertNil(model.confirmationDraft)
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        let shown = try XCTUnwrap(model.registration(allowDose: true))
        XCTAssertTrue(shown.isProposal)
        XCTAssertEqual(shown.title, "Registrér 45 g kulhydrat\nog \(PenDoseDisplayFormatter.insulinInput(shown.units)) E insulin")
        XCTAssertEqual(model.requestRegistration(shown, allowDose: true), .save)
        XCTAssertEqual(model.confirmationDraft?.insulinUnits, shown.units)
        XCTAssertEqual(model.confirmationDraft?.carbohydrateGrams, 45)
        XCTAssertEqual(model.requestRegistration(shown, allowDose: true), .rejected)
        model.cancelLogConfirmation()
    }

    func testFoodOnlySkipsOfferedInsulinButWarnsWhenOmittingEnteredInsulin() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let model = fixture.model(profile: confirmedProfile(), offerMealDose: true)
        model.carbohydratesText = "30"
        await model.calculate()
        let food = try XCTUnwrap(model.registration(allowDose: false, onlyFood: true))
        XCTAssertEqual(model.requestRegistration(food, allowDose: false, onlyFood: true), .save)
        XCTAssertEqual(model.confirmationDraft?.insulinUnits, 0)
        XCTAssertEqual(model.confirmationDraft?.carbohydrateGrams, 30)
        model.cancelLogConfirmation()
        model.insulinToLogText = "1"
        let omit = try XCTUnwrap(model.registration(allowDose: false, onlyFood: true))
        XCTAssertEqual(omit.title, "Registrér 30 g kulhydrat uden insulin")
        XCTAssertEqual(model.requestRegistration(omit, allowDose: false, onlyFood: true), .confirm)
        XCTAssertEqual(model.confirmationDraft?.insulinUnits, 0)
        XCTAssertEqual(model.insulinToLogText, "1")
        model.cancelLogConfirmation()
        let entered = try XCTUnwrap(model.registration(allowDose: true))
        XCTAssertFalse(entered.isProposal)
        XCTAssertEqual(entered.title, "Registrér 30 g kulhydrat\nog 1,0 E insulin")
        XCTAssertEqual(model.requestRegistration(entered, allowDose: true), .confirm)
        XCTAssertEqual(model.confirmationDraft?.insulinUnits, 1)
        model.cancelLogConfirmation()
    }

    func testMealOfferWithoutSensorPermitsOnlyFoodUntilExplicitDoseEntry() async throws {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let profile = confirmedProfile()
        let model = PenDoseCalculatorViewModel(coreDataManager: fixture.core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { _, _ in .failure(.missingGlucose) },
            offerMealDose: true, forecastDefaults: fixture.defaults)
        model.carbohydratesText = "30"
        await model.calculate()
        let action = try XCTUnwrap(model.registration(allowDose: true))
        XCTAssertFalse(action.isProposal)
        XCTAssertEqual(action.units, 0)
        XCTAssertEqual(action.title, "Registrér 30 g kulhydrat uden insulin")
        XCTAssertEqual(model.requestRegistration(action, allowDose: true), .save)
        XCTAssertEqual(model.confirmationDraft?.insulinUnits, 0)
        model.cancelLogConfirmation()
    }

    func testMissingSensorAllowsExplicitFoodOnlyWithoutCommittingBlankAutomaticInsulin() async {
        let fixture = ScenarioFixture(); defer { fixture.cleanup() }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let model = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { _, _ in .failure(.missingGlucose) },
            automaticallyFillMealDose: true, forecastDefaults: fixture.defaults)
        model.carbohydratesText = "30"
        await model.calculate()
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        XCTAssertFalse(model.canLog)
        XCTAssertFalse(model.requestLog())
        XCTAssertNil(model.confirmationDraft)
        model.isPlannedMeal = true
        XCTAssertFalse(model.canChooseFoodOnly)
        model.isPlannedMeal = false
        XCTAssertTrue(model.requestFoodOnlyLog())
        XCTAssertEqual(model.confirmationDraft?.carbohydrateGrams, 30)
        XCTAssertEqual(model.confirmationDraft?.insulinUnits, 0)
        XCTAssertFalse(model.requestFoodOnlyLog())
    }

    func testDefaultWatchAndEmptyOrReassessmentPhoneDoNotAutofill() async throws {
        let now = Date()
        let feed = PenDoseSnapshotFeed(samples: [21.0, 16, 11, 6, 1].map {
            sample($0, value: 180, at: now)
        })
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let profile = confirmedProfile()
        let watch = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) })
        watch.carbohydratesText = "45"
        await watch.calculate()
        XCTAssertNotNil(watch.suggestedUnits)
        XCTAssertEqual(watch.insulinToLogText, "", "The shared Watch service keeps explicit-copy behavior")
        let emptyPhone = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true)
        await emptyPhone.calculate()
        XCTAssertNotNil(emptyPhone.suggestedUnits)
        XCTAssertEqual(emptyPhone.insulinToLogText, "", "Opening an empty calculator must not auto-copy correction insulin")
        let reassessment = PenDoseCalculatorViewModel(coreDataManager: core,
            reminderMealUUID: "already-recorded-meal",
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            automaticallyFillMealDose: true)
        reassessment.carbohydratesText = "45"
        await reassessment.calculate()
        XCTAssertEqual(reassessment.calculationDetails?.newCarbsGrams, 0)
        XCTAssertEqual(reassessment.insulinToLogText, "", "Pizza reassessment must not auto-copy or add food again")
    }

    func testWatchProjectionUsesSamePhoneCalculationSnapshotIncludingPizzaAndCOB() async throws {
        let now = Date()
        let readings = [31.0, 26, 21, 16, 11, 6, 1].enumerated().map { index, minutes in
            sample(minutes, value: 115 + Double(index) * 5, at: now)
        }
        let existingMeal = TherapyTreatment(date: now.addingTimeInterval(-25 * 60),
            amount: 40, isIOB: false, carbohydrateDurationMinutes: 300,
            stableIdentity: "watch-parity-meal")
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.glucoseForecastManualSensitivityMgdlPerUnit = 40
        defaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
        let feed = PenDoseSnapshotFeed(samples: readings,
            treatments: [existingMeal], historicalGlucose: readings)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(profile.confirm(at: now.addingTimeInterval(-3600)))
        let profileID = WatchPenPhoneService.profileSignature(profile)
        XCTAssertEqual(profileID, WatchPenPhoneService.profileSignature(profile),
            "Profile identity must be stable across independently encoded Watch requests")
        let request = WatchPenCalculationRequest(requestID: UUID(), carbohydrateGrams: 30,
            mealKindRaw: "slow", pendingTreatmentIDs: [], pendingReadingIDs: [],
            latestWatchReadingAt: readings.last?.date, profileSignature: profileID, splitRequested: true)
        let phoneResult = await WatchPenPhoneService.calculate(request,
            coreDataManager: core, profileProvider: { profile },
            sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) },
            dataSignatureProvider: { "synthetic-snapshot" }, forecastDefaults: defaults)
        guard case .success(let phoneResponse) = phoneResult else {
            if case .failure(let error) = phoneResult { XCTFail(error.message) }
            return
        }
        let viewModel = PenDoseCalculatorViewModel(coreDataManager: core,
            profileProvider: { profile }, sourceReadyOverride: { true },
            snapshotProvider: { date, _ in await feed.snapshot(at: date) }, forecastDefaults: defaults)
        viewModel.carbohydratesText = "30"
        viewModel.mealKind = .slow
        viewModel.chooseMealSplit(true)
        await viewModel.calculate()
        XCTAssertTrue(viewModel.canCopySuggestion)
        let details = try XCTUnwrap(viewModel.calculationDetails)
        let response = viewModel.watchResponse(requestID: request.requestID,
            profileSignature: profileID, dataSignature: "synthetic-snapshot")
        XCTAssertEqual(phoneResponse.suggestedUnits, response.suggestedUnits)
        XCTAssertEqual(phoneResponse.cobGrams, response.cobGrams, accuracy: 0.1)
        XCTAssertEqual(phoneResponse.safetyRaw, response.safetyRaw)
        XCTAssertEqual(phoneResponse.safetyReason, response.safetyReason)
        XCTAssertEqual(phoneResponse.pizzaReminderMinutes, response.pizzaReminderMinutes)
        XCTAssertEqual(phoneResponse.glucoseTrendMgdl, response.glucoseTrendMgdl)
        XCTAssertEqual(response.suggestedUnits, details.suggestedNowUnits)
        XCTAssertEqual(response.glucoseMgdl, details.glucoseMgdl)
        XCTAssertEqual(response.glucoseMeasuredAt, details.glucoseMeasuredAt)
        XCTAssertEqual(response.iobUnits, details.iobUnits)
        XCTAssertEqual(response.cobGrams, details.cobGrams)
        XCTAssertEqual(response.pizzaNowUnits, details.suggestedNowUnits)
        XCTAssertEqual(response.pizzaReminderMinutes, details.pizzaReminderMinutes)
        XCTAssertEqual(response.safetyReason,
            viewModel.calculation?.safety.map(PenDoseCalculatorViewModel.safetyMessage))
    }
}

final class TreatmentListRefreshTests: XCTestCase {
    @MainActor private func withListDefaults(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let flags = ["showSmallBolusTreatmentsInList", "showBolusTreatmentsInList",
            "showCarbsTreatmentsInList", "showBasalTreatmentsInList", "showBgCheckTreatmentsInList",
            "showBasalInjectionTreatmentsInList", "showNoteTreatmentsInList"]
        let keys = flags + ["smallBolusTreatmentThreshold", "bloodGlucoseUnitIsMgDl",
            "quickCarbohydrateGrams", TreatmentSourceCutover.defaultsKey,
            "healthTherapyImport.v1.insulin.enabled", "healthTherapyImport.v1.insulin.sourceBundleID",
            "healthTherapyImport.v1.carbohydrates.enabled", "healthTherapyImport.v1.carbohydrates.sourceBundleID",
            "timeStampLatestNightscoutSyncRequest", "therapyDataSourceType", "nightscoutEnabled"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.showSmallBolusTreatmentsInList = true
        defaults.showBolusTreatmentsInList = true
        defaults.showCarbsTreatmentsInList = true
        defaults.showBasalTreatmentsInList = true
        defaults.showBgCheckTreatmentsInList = true
        defaults.showBasalInjectionTreatmentsInList = true
        defaults.showNoteTreatmentsInList = true
        defaults.quickCarbohydrateGrams = nil
        defaults.therapyDataSourceType = .none
        defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        try body()
    }

    private func dayCalendar(_ zone: String = "Europe/Copenhagen") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func dayDate(_ day: Int, month: Int = 9, hour: Int = 12, minute: Int = 0,
                         calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day,
            hour: hour, minute: minute))!
    }

    @MainActor func testDayFetchIncludesMidnightOpenPlansAndOnlyLinkedExternalOriginsAcrossDST() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
                let start = dayDate(day, month: month, hour: 0, calendar: calendar)
                let end = start.addingTimeInterval(Double(hours * 3600))
                let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
                let accessor = TreatmentEntryAccessor(coreDataManager: core)
                func row(_ time: Date) -> TreatmentEntry {
                    TreatmentEntry(date: time, value: 10, treatmentType: .Carbs, nightscoutEventType: nil,
                                   enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
                }
                let midnight = row(start), last = row(end.addingTimeInterval(-1))
                let origin = row(start.addingTimeInterval(-1))
                origin.id = "prior-day-carbs"
                let imported = row(start.addingTimeInterval(10))
                imported.healthKitSampleUUID = UUID().uuidString
                imported.healthKitExternalUUID = "prior-day"
                imported.healthKitSourceBundleIdentifier = "synthetic"
                let future = row(end.addingTimeInterval(60))
                future.plannedMealStateRaw = TreatmentMealState.planned.rawValue
                future.localTreatmentUUID = UUID().uuidString
                _ = row(end)
                _ = row(start.addingTimeInterval(-2))
                let deleted = row(start)
                deleted.treatmentdeleted = true
                XCTAssertTrue(core.saveChangesSynchronously())
                let fetched = try accessor.diaryTreatments(day: start, calendar: calendar)
                XCTAssertEqual(fetched.map(\.objectID), [future, last, imported, midnight, origin].map(\.objectID))
                let visible = TherapyMetricsManager.eligibleTreatments(fetched, policy: UserDefaults.standard.dataFlowPolicy,
                    insulinSource: nil, carbsSource: "synthetic", insulinEnabled: false, carbsEnabled: true)
                XCTAssertFalse(visible.contains(where: { $0 === imported }))
                let vm = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: TherapyMetricsManager(),
                    clock: { end.addingTimeInterval(-1) }, calendarProvider: { calendar }, reconcileReminders: {})
                vm.initializeViewIfNeeded()
                XCTAssertEqual(vm.filteredTreatments.map(\.objectID), [future, last, midnight].map(\.objectID))
                vm.showMealDiary(true)
                XCTAssertEqual(vm.mealDiary?.carbs, 20)
                vm.selectedDateChanged(start.addingTimeInterval(-60))
                XCTAssertEqual(vm.mealDiary?.carbs, 20)
                XCTAssertNotNil(vm.plannedMealSnapshot(uuid: try XCTUnwrap(future.localTreatmentUUID)))
            }
        }
    }

    @MainActor func testSyntheticLargeDayMatchesFullHistorySnapshots() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            let now = dayDate(7, calendar: calendar)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
                persistentStoreURL: folder.appendingPathComponent("Synthetic.sqlite"))
            defer { try? core.disconnectPersistentStoresForTesting() }
            for index in 0..<10_000 {
                _ = TreatmentEntry(date: now.addingTimeInterval(Double(-index * 3600)), value: 1, treatmentType: .Insulin,
                    nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            }
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            @MainActor func run(_ full: Bool) -> [NSManagedObjectID] {
                autoreleasepool {
                    core.mainManagedObjectContext.reset()
                    core.privateManagedObjectContext.performAndWait { core.privateManagedObjectContext.reset() }
                    let before = ProcessInfo.processInfo.systemUptime
                    let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: TherapyMetricsManager(),
                        clock: { now }, calendarProvider: { calendar },
                        loadTreatments: full ? { accessor.getLatestTreatmentsIfAvailable()?.sorted { $0.date > $1.date } } : nil,
                        reconcileReminders: {})
                    list.initializeViewIfNeeded()
                    print("Synthetic diary full=\(full) mainMs=\((ProcessInfo.processInfo.systemUptime - before) * 1000)")
                    return list.filteredTreatments.map(\.objectID)
                }
            }
            let old = run(true), scoped = run(false)
            XCTAssertEqual(old, scoped)
            XCTAssertEqual(scoped.count, 13)
            XCTAssertEqual(try accessor.diaryTreatments(day: now, calendar: calendar).count, 13)
        }
    }

    @MainActor func testReturningToTreatmentsAfterMidnightAdvancesDateAndRows() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(7, hour: 23, minute: 59, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            for (day, value) in [(7, 1.0), (8, 2.0)] {
                _ = TreatmentEntry(date: dayDate(day, calendar: calendar), value: value,
                    treatmentType: .BasalInjection, nightscoutEventType: nil, enteredBy: "Test",
                    nsManagedObjectContext: core.mainManagedObjectContext)
            }
            XCTAssertTrue(core.saveChangesSynchronously())
            let list = TreatmentsViewModel(coreDataManager: core, clock: { now },
                calendarProvider: { calendar })
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [1])
            let oldName = list.selectedDateDayName
            let oldPicker = list.datePickerReset

            // The same tab model survives suspension; onAppear must catch the missed midnight.
            now = dayDate(8, hour: 13, calendar: calendar)
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            XCTAssertNotEqual(list.selectedDateDayName, oldName)
            XCTAssertNotEqual(list.datePickerReset, oldPicker)
            XCTAssertEqual(TreatmentEntryAccessor(coreDataManager: core)
                .getLatestTreatments(howOld: nil).count, 2, "Only the displayed day changes")
        }
    }

    @MainActor func testDayAndForegroundEventsAdvanceOnceWithoutSameDayReloads() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(7, hour: 23, minute: 59, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let list = TreatmentsViewModel(coreDataManager: core, clock: { now },
                calendarProvider: { calendar })
            list.initializeViewIfNeeded()
            var publications = 0
            let subscription = list.$filteredTreatments.dropFirst().sink { _ in publications += 1 }
            defer { subscription.cancel() }
            list.handleCurrentDayChanged()
            XCTAssertEqual(publications, 0)
            now = now.addingTimeInterval(120)
            list.handleCurrentDayChanged()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertEqual(publications, 1)
            let picker = list.datePickerReset
            // A significant-time-change notification and foreground may follow the day event.
            list.handleCurrentDayChanged()
            list.handleCurrentDayChanged()
            XCTAssertEqual(publications, 1)
            XCTAssertEqual(list.datePickerReset, picker)
        }
    }

    @MainActor func testHistoricalSelectionIsPreservedAndTodayResumesFollowing() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(8, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let list = TreatmentsViewModel(coreDataManager: core, clock: { now },
                calendarProvider: { calendar })
            list.initializeViewIfNeeded()
            let historical = calendar.startOfDay(for: dayDate(7, calendar: calendar))
            list.selectedDateChanged(historical)
            now = dayDate(9, calendar: calendar)
            list.handleCurrentDayChanged()
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.selectedDate, historical)
            list.selectedDateChanged(now)
            now = dayDate(10, calendar: calendar)
            list.handleCurrentDayChanged()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
        }
    }

    @MainActor func testFollowingTodayUsesCalendarDaysAcrossBothDSTChanges() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            for (month, day, hours) in [(3, 29, 23.0), (10, 25, 25.0)] {
                var now = dayDate(day, month: month, hour: 0, minute: 5, calendar: calendar)
                let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
                let list = TreatmentsViewModel(coreDataManager: core, clock: { now },
                    calendarProvider: { calendar })
                list.initializeViewIfNeeded()
                let previousMidnight = list.selectedDate
                now = dayDate(day + 1, month: month, hour: 0, minute: 5, calendar: calendar)
                list.handleCurrentDayChanged()
                XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
                XCTAssertEqual(list.selectedDate.timeIntervalSince(previousMidnight), hours * 3600,
                    "A local day must not be assumed to be 24 hours")
            }
        }
    }

    @MainActor func testFollowingTodayReevaluatesLocalDateAfterTimeZoneChange() throws {
        try withListDefaults {
            var calendar = dayCalendar()
            let now = dayDate(10, month: 10, hour: 2, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let list = TreatmentsViewModel(coreDataManager: core, clock: { now },
                calendarProvider: { calendar })
            list.initializeViewIfNeeded()
            XCTAssertEqual(calendar.component(.day, from: list.selectedDate), 10)
            calendar = dayCalendar("America/Los_Angeles")
            list.handleCurrentDayChanged()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertEqual(calendar.component(.day, from: list.selectedDate), 9)
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "EEEE"
            XCTAssertEqual(list.selectedDateDayName, formatter.string(from: now).capitalized)
        }
    }

    @MainActor func testUnchangedTabReopeningReusesRowsButKeepsReminderRecovery() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            _ = TreatmentEntry(date: Date(), value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0, reconciliations = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                loadTreatments: { loads += 1; return accessor.getLatestTreatmentsIfAvailable() },
                reconcileReminders: { reconciliations += 1 })
            list.initializeViewIfNeeded()
            let rows = list.filteredTreatments
            var publications = 0
            let observer = list.$filteredTreatments.dropFirst().sink { _ in publications += 1 }
            defer { observer.cancel() }
            for _ in 0..<10 { list.initializeViewIfNeeded() }
            XCTAssertEqual(loads, 1)
            XCTAssertEqual(reconciliations, 11, "Tab reopening must keep reminder/protected-data retry")
            XCTAssertEqual(publications, 0)
            XCTAssertEqual(list.filteredTreatments, rows)

            // Display changes missed while hidden use the snapshots, including current units.
            UserDefaults.standard.showBolusTreatmentsInList = false
            list.initializeViewIfNeeded()
            XCTAssertTrue(list.filteredTreatments.isEmpty)
            XCTAssertEqual(loads, 1)
            XCTAssertEqual(reconciliations, 12)
        }
    }

    @MainActor func testHiddenCommittedInsertEditAndDeletionRequireFreshRowsOnReopening() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                loadTreatments: { loads += 1; return accessor.getLatestTreatmentsIfAvailable() },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            let row = TreatmentEntry(date: Date(), value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            row.value = 3
            XCTAssertTrue(core.saveChangesSynchronously())
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [3])
            row.treatmentdeleted = true
            XCTAssertTrue(core.saveChangesSynchronously())
            list.initializeViewIfNeeded()
            XCTAssertTrue(list.filteredTreatments.isEmpty)
            XCTAssertEqual(loads, 4)
        }
    }

    @MainActor func testReopeningDuringPendingCommitRetainsPreviousSnapshotsUntilDurableSave() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            let row = TreatmentEntry(date: Date(), value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                loadTreatments: { loads += 1; return accessor.getLatestTreatmentsIfAvailable() },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            row.value = 4
            try core.mainManagedObjectContext.save()
            XCTAssertTrue(metrics.hasUncommittedTreatmentChanges)
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 1)
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            let changed = expectation(description: "Durable commit publishes edited rows")
            let observer = list.$filteredTreatments.first(where: { $0.first?.rawValue == 4 })
                .sink { _ in changed.fulfill() }
            let notifications = NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)
                .receive(on: RunLoop.main).sink { _ in list.handleTherapyMetricsChanged() }
            defer { observer.cancel(); notifications.cancel() }
            XCTAssertTrue(core.saveChangesSynchronously())
            wait(for: [changed], timeout: 3)
            XCTAssertEqual(loads, 2)
        }
    }

    @MainActor func testMidnightDuringPendingCommitFiltersOnlyDurableSnapshots() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(7, hour: 23, minute: 59, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            _ = TreatmentEntry(date: now, value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                clock: { now }, calendarProvider: { calendar },
                loadTreatments: { loads += 1; return accessor.getLatestTreatmentsIfAvailable() },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            now = now.addingTimeInterval(120)
            _ = TreatmentEntry(date: now, value: 4, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            try core.mainManagedObjectContext.save()
            XCTAssertTrue(metrics.hasUncommittedTreatmentChanges)
            list.handleCurrentDayChanged()
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertTrue(list.filteredTreatments.isEmpty,
                "Today's header must not retain yesterday's rows or publish the pending insert")
            XCTAssertEqual(loads, 1)
            XCTAssertTrue(core.saveChangesSynchronously())
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [4])
            XCTAssertEqual(loads, 2)
        }
    }

    @MainActor func testFirstPresentationDuringPendingCommitLoadsOnCommitNotification() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            _ = TreatmentEntry(date: Date(), value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            try core.mainManagedObjectContext.save()
            XCTAssertTrue(metrics.hasUncommittedTreatmentChanges)
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                loadTreatments: { loads += 1; return accessor.getLatestTreatmentsIfAvailable() },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 0)
            XCTAssertTrue(list.filteredTreatments.isEmpty)
            let changed = expectation(description: "First pending presentation completes after durable commit")
            let observer = list.$filteredTreatments.first(where: { $0.count == 1 })
                .sink { _ in changed.fulfill() }
            let notifications = NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)
                .receive(on: RunLoop.main).sink { _ in list.handleTherapyMetricsChanged() }
            defer { observer.cancel(); notifications.cancel() }
            XCTAssertTrue(core.saveChangesSynchronously())
            wait(for: [changed], timeout: 3)
            XCTAssertEqual(loads, 1)
        }
    }

    @MainActor func testFailedHistoryReadNeverBecomesAReusableEmptyList() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            let row = TreatmentEntry(date: Date(), value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            var readable = false, loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                loadTreatments: { loads += 1; return readable ? [row] : nil },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 2, "A failed read must be retried")
            readable = true
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 3)
            let rows = list.filteredTreatments
            readable = false
            list.reloadTreatments()
            XCTAssertEqual(list.filteredTreatments, rows, "Failure must retain the prior valid snapshots")
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 5)
            readable = true
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 6)
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 6, "Only a successful read becomes reusable")
        }
    }

    @MainActor func testDiaryFailedReadNeverReportsZeroOrAnOutdatedTotalAndRetryRestoresIt() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(7, hour: 23, minute: 59, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let meal = TreatmentEntry(date: now.addingTimeInterval(-120), value: 24, treatmentType: .Carbs,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            meal.localTreatmentUUID = UUID().uuidString
            XCTAssertTrue(core.saveChangesSynchronously())
            var readable = false
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: TherapyMetricsManager(),
                clock: { now }, calendarProvider: { calendar },
                loadTreatments: { readable ? [meal] : nil }, reconcileReminders: {})
            list.initializeViewIfNeeded()
            list.showMealDiary(true)
            XCTAssertEqual(list.dayReadStatus, .failed)
            XCTAssertNil(list.mealDiary?.carbs)
            readable = true
            list.reloadTreatments()
            XCTAssertEqual(list.dayReadStatus, .loaded)
            XCTAssertEqual(list.mealDiary?.carbs, 24)
            let previous = try XCTUnwrap(list.mealDiary?.groups.first?.items.first)
            readable = false
            list.reloadTreatments()
            XCTAssertEqual(list.dayReadStatus, .failed)
            XCTAssertNil(list.mealDiary?.carbs)
            XCTAssertNil(list.diaryEntryForReuse(previous))
            now = now.addingTimeInterval(120)
            list.reloadTreatments()
            XCTAssertEqual(list.dayReadStatus, .failed)
            XCTAssertNil(list.mealDiary?.carbs)
            XCTAssertTrue(list.mealDiary?.groups.isEmpty == true)
            readable = true
            list.reloadTreatments()
            XCTAssertEqual(list.dayReadStatus, .loaded)
            XCTAssertEqual(list.mealDiary?.carbs, 0)
            try core.disconnectPersistentStoresForTesting()
            let disconnected = TreatmentsViewModel(coreDataManager: core,
                therapyMetricsManager: TherapyMetricsManager(), reconcileReminders: {})
            disconnected.initializeViewIfNeeded()
            disconnected.showMealDiary(true)
            XCTAssertEqual(disconnected.dayReadStatus, .failed)
            XCTAssertNil(disconnected.mealDiary?.carbs)
        }
    }

    @MainActor func testMidnightReadFailureKeepsDayFilterAndRetriesTheLoad() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(7, hour: 23, minute: 59, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            let yesterday = TreatmentEntry(date: now, value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            var readable = true, loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                clock: { now }, calendarProvider: { calendar },
                loadTreatments: { loads += 1; return readable ? [yesterday] : nil },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            now = now.addingTimeInterval(120)
            readable = false
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertTrue(list.filteredTreatments.isEmpty)
            XCTAssertEqual(loads, 2)
            // Failed reads retain the snapshots, not yesterday's displayed day.
            list.selectedDateChanged(yesterday.date)
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            XCTAssertEqual(loads, 3, "A failed load must immediately retry when selecting a cached day")
            XCTAssertEqual(list.dayReadStatus, .failed)
            readable = true
            list.initializeViewIfNeeded()
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 4)
            XCTAssertEqual(list.dayReadStatus, .loaded)
        }
    }

    @MainActor func testHiddenSourceChangesAndTimeZoneChangesInvalidateReopeningCache() throws {
        try withListDefaults {
            let defaults = UserDefaults.standard
            defaults.set(true, forKey: "healthTherapyImport.v1.insulin.enabled")
            defaults.set("test.source.a", forKey: "healthTherapyImport.v1.insulin.sourceBundleID")
            var calendar = dayCalendar()
            let now = dayDate(10, month: 10, hour: 2, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            for (source, units) in [("test.source.a", 1.0), ("test.source.b", 2.0)] {
                let row = TreatmentEntry(date: now, value: units, treatmentType: .Insulin,
                    nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
                row.healthKitSampleUUID = UUID().uuidString
                row.healthKitSourceBundleIdentifier = source
            }
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics,
                clock: { now }, calendarProvider: { calendar },
                loadTreatments: { loads += 1; return accessor.getLatestTreatmentsIfAvailable() },
                reconcileReminders: {})
            list.initializeViewIfNeeded()
            defaults.set("test.source.b", forKey: "healthTherapyImport.v1.insulin.sourceBundleID")
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            XCTAssertEqual(loads, 2)
            calendar = dayCalendar("America/Los_Angeles")
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            XCTAssertEqual(loads, 3)
        }
    }

    @MainActor func testUnrelatedDefaultsAndStatusNeverReloadOrPublishTheList() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics)
            list.initializeViewIfNeeded()
            var publications = 0
            let subscription = list.$filteredTreatments.dropFirst().sink { _ in publications += 1 }
            defer { subscription.cancel() }
            for index in 0..<20 {
                UserDefaults.standard.timeStampLatestNightscoutSyncRequest = Date(timeIntervalSince1970: Double(index))
                list.handleUserDefaultsDidChange()
                metrics.invalidate(treatmentsChanged: false)
                list.handleTherapyMetricsChanged()
            }
            XCTAssertEqual(publications, 0, "No history fetch/reconciliation/publication for unrelated defaults or glucose/status changes")

            // A committed treatment revision while hidden still requires fresh rows on return.
            _ = TreatmentEntry(date: Date(), value: 1, treatmentType: .BasalInjection,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            list.initializeViewIfNeeded()
            XCTAssertEqual(list.filteredTreatments.count, 1)
            XCTAssertGreaterThan(publications, 0)
        }
    }

    @MainActor func testDisplaySettingsReuseLoadedRowsAndDynamicUnitsWithoutHistoryOrReminderWork() throws {
        try withListDefaults {
            let defaults = UserDefaults.standard
            defaults.bloodGlucoseUnitIsMgDl = true
            defaults.smallBolusTreatmentThreshold = 0.5
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let at = Date()
            let glucose = TreatmentEntry(date: at, value: 180, treatmentType: .BgCheck,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            _ = TreatmentEntry(date: at.addingTimeInterval(-1), value: 0.3, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            _ = TreatmentEntry(date: at.addingTimeInterval(-2), value: 1, treatmentType: .BasalInjection,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            var reconciliations = 0
            let list = TreatmentsViewModel(coreDataManager: core,
                loadTreatments: { loads += 1; return accessor.getLatestTreatments(howOld: nil) },
                reconcileReminders: { reconciliations += 1 })
            list.reloadTreatments()
            let loadedRows = list.filteredTreatments
            XCTAssertEqual(loadedRows.count, 3)
            let originalGlucose = try XCTUnwrap(loadedRows.first { $0.treatmentType == .BgCheck })
            XCTAssertEqual(originalGlucose.valueText, "180")
            XCTAssertEqual(originalGlucose.unitText, Texts_Common.mgdl)

            // Changes not yet committed must not enter immutable rows through a display preference.
            glucose.value = 250
            _ = TreatmentEntry(date: at, value: 0, treatmentType: .Note,
                nightscoutEventType: nil, enteredBy: "Uncommitted", nsManagedObjectContext: core.mainManagedObjectContext)
            defaults.showBgCheckTreatmentsInList = false
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments, loadedRows.filter { $0.treatmentType != .BgCheck })
            defaults.showBgCheckTreatmentsInList = true
            defaults.showSmallBolusTreatmentsInList = false
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments, loadedRows.filter { $0.treatmentType != .Insulin })
            defaults.smallBolusTreatmentThreshold = 0.2
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments, loadedRows)

            defaults.bloodGlucoseUnitIsMgDl = false
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments, loadedRows)
            let displayedGlucose = try XCTUnwrap(list.filteredTreatments.first { $0.objectID == originalGlucose.objectID })
            XCTAssertEqual(displayedGlucose.rawValue, 180)
            XCTAssertEqual(displayedGlucose.valueText, 180.0.mgDlToMmolAndToString(mgDl: false))
            XCTAssertEqual(displayedGlucose.unitText, Texts_Common.mmol)

            var publications = 0
            let observer = list.$filteredTreatments.dropFirst().sink { _ in publications += 1 }
            defer { observer.cancel() }
            defaults.quickCarbohydrateGrams = 17
            list.handleUserDefaultsDidChange()
            XCTAssertGreaterThan(publications, 0, "The quick-carbs control must redraw")
            XCTAssertEqual(list.filteredTreatments, loadedRows)
            XCTAssertEqual(loads, 1)
            XCTAssertEqual(reconciliations, 1)
        }
    }

    @MainActor func testDirectFilterTogglesDoNotRepeatWorkOnDefaultsNotification() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            var reconciliations = 0
            let list = TreatmentsViewModel(coreDataManager: core,
                loadTreatments: { loads += 1; return accessor.getLatestTreatments(howOld: nil) },
                reconcileReminders: { reconciliations += 1 })
            list.reloadTreatments()
            var publications = 0
            let observer = list.$filteredTreatments.dropFirst().sink { _ in publications += 1 }
            defer { observer.cancel() }
            let toggles = [list.toggleSmallBolusFilter, list.toggleBolusFilter, list.toggleCarbsFilter,
                list.toggleBasalFilter, list.toggleBgCheckFilter, list.toggleBasalInjectionFilter, list.toggleNoteFilter]
            for toggle in toggles {
                let before = publications
                toggle()
                XCTAssertGreaterThan(publications, before)
                let afterToggle = publications
                list.handleUserDefaultsDidChange()
                XCTAssertEqual(publications, afterToggle)
            }
            XCTAssertEqual(loads, 1)
            XCTAssertEqual(reconciliations, 1)
        }
    }

    @MainActor func testFilterToggleStillProcessesPendingHealthSourceAndSourcePolicyChanges() throws {
        try withListDefaults {
            let defaults = UserDefaults.standard
            defaults.set(true, forKey: "healthTherapyImport.v1.insulin.enabled")
            defaults.set("test.source.a", forKey: "healthTherapyImport.v1.insulin.sourceBundleID")
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let at = Date()
            for (source, value) in [("test.source.a", 1.0), ("test.source.b", 2.0)] {
                let row = TreatmentEntry(date: at, value: value, treatmentType: .Insulin,
                    nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
                row.healthKitSampleUUID = UUID().uuidString
                row.healthKitSourceBundleIdentifier = source
            }
            _ = TreatmentEntry(id: "test-remote", date: at, value: 3, treatmentType: .Insulin,
                uploaded: true, nightscoutEventType: "Bolus", enteredBy: "Test",
                nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            var reconciliations = 0
            let list = TreatmentsViewModel(coreDataManager: core,
                loadTreatments: { loads += 1; return accessor.getLatestTreatments(howOld: nil) },
                reconcileReminders: { reconciliations += 1 })
            list.reloadTreatments()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [1])
            defaults.set("test.source.b", forKey: "healthTherapyImport.v1.insulin.sourceBundleID")
            list.toggleNoteFilter()
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            XCTAssertEqual(loads, 2)
            XCTAssertEqual(reconciliations, 2)

            defaults.nightscoutEnabled = true
            defaults.therapyDataSourceType = .nightscout
            list.toggleCarbsFilter()
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue).sorted(), [2, 3])
            XCTAssertEqual(loads, 3)
            XCTAssertEqual(reconciliations, 3)
        }
    }

    @MainActor func testDisplayDefaultsBeforeFirstLoadAndAfterMidnightStillLoadCurrentRows() throws {
        try withListDefaults {
            let calendar = dayCalendar()
            var now = dayDate(7, hour: 23, minute: 59, calendar: calendar)
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            for (day, value) in [(7, 1.0), (8, 2.0)] {
                _ = TreatmentEntry(date: dayDate(day, calendar: calendar), value: value,
                    treatmentType: .BasalInjection, nightscoutEventType: nil, enteredBy: "Test",
                    nsManagedObjectContext: core.mainManagedObjectContext)
            }
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            var reconciliations = 0
            let list = TreatmentsViewModel(coreDataManager: core, clock: { now },
                calendarProvider: { calendar },
                loadTreatments: { loads += 1; return accessor.getLatestTreatments(howOld: nil) },
                reconcileReminders: { reconciliations += 1 })
            UserDefaults.standard.quickCarbohydrateGrams = 17
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [1])
            XCTAssertEqual(loads, 1)
            list.initializeViewIfNeeded()
            XCTAssertEqual(loads, 2, "A defaults event must not suppress explicit tab initialization")

            now = dayDate(8, hour: 13, calendar: calendar)
            UserDefaults.standard.quickCarbohydrateGrams = 18
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            XCTAssertEqual(list.selectedDate, calendar.startOfDay(for: now))
            XCTAssertEqual(loads, 3)
            XCTAssertEqual(reconciliations, 3)
            list.handleCurrentDayChanged()
            XCTAssertEqual(loads, 3)
        }
    }

    @MainActor func testRelevantFiltersUnitsAndQuickCarbsStillRefresh() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            _ = TreatmentEntry(date: Date(), value: 1, treatmentType: .BasalInjection,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            XCTAssertTrue(core.saveChangesSynchronously())
            let list = TreatmentsViewModel(coreDataManager: core)
            list.reloadTreatments()
            XCTAssertEqual(list.filteredTreatments.count, 1)
            UserDefaults.standard.showBasalInjectionTreatmentsInList = false
            list.handleUserDefaultsDidChange()
            XCTAssertTrue(list.filteredTreatments.isEmpty)
            UserDefaults.standard.showBasalInjectionTreatmentsInList = true
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.count, 1)
            var publications = 0
            let subscription = list.$filteredTreatments.dropFirst().sink { _ in publications += 1 }
            defer { subscription.cancel() }
            UserDefaults.standard.bloodGlucoseUnitIsMgDl.toggle()
            list.handleUserDefaultsDidChange()
            XCTAssertGreaterThan(publications, 0)
            let beforeQuickCarbs = publications
            UserDefaults.standard.quickCarbohydrateGrams = 17
            list.handleUserDefaultsDidChange()
            XCTAssertGreaterThan(publications, beforeQuickCarbs)
            let afterChanges = publications
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(publications, afterChanges)
        }
    }

    @MainActor func testHealthSourceSelectionAndCutoverStillChangeEligibleRows() throws {
        try withListDefaults {
            let defaults = UserDefaults.standard
            defaults.set(true, forKey: "healthTherapyImport.v1.insulin.enabled")
            defaults.set("test.source.a", forKey: "healthTherapyImport.v1.insulin.sourceBundleID")
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let at = Date().addingTimeInterval(-30)
            let first = TreatmentEntry(date: at, value: 1, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            first.healthKitSampleUUID = UUID().uuidString
            first.healthKitSourceBundleIdentifier = "test.source.a"
            let second = TreatmentEntry(date: at, value: 2, treatmentType: .Insulin,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            second.healthKitSampleUUID = UUID().uuidString
            second.healthKitSourceBundleIdentifier = "test.source.b"
            XCTAssertTrue(core.saveChangesSynchronously())
            let accessor = TreatmentEntryAccessor(coreDataManager: core)
            var loads = 0
            var reconciliations = 0
            let list = TreatmentsViewModel(coreDataManager: core,
                loadTreatments: { loads += 1; return accessor.getLatestTreatments(howOld: nil) },
                reconcileReminders: { reconciliations += 1 })
            list.reloadTreatments()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [1])
            defaults.set("test.source.b", forKey: "healthTherapyImport.v1.insulin.sourceBundleID")
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
            defaults.set(false, forKey: "healthTherapyImport.v1.insulin.enabled")
            list.handleUserDefaultsDidChange()
            XCTAssertTrue(list.filteredTreatments.isEmpty)
            XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: Date(),
                insulinSourceBundleID: "test.source.a", carbohydrateSourceBundleID: "test.carbs")))
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [1], "Stored pre-cutover history remains visible with ongoing import off")
            XCTAssertEqual(loads, 4)
            XCTAssertEqual(reconciliations, 4, "Each source/import/cutover change retains reminder reconciliation")
            defaults.set(Data("invalid".utf8), forKey: TreatmentSourceCutover.defaultsKey)
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(loads, 5)
            defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
            list.handleUserDefaultsDidChange()
            XCTAssertEqual(loads, 6, "Invalid-to-missing cutover also changes eligibility state")
            XCTAssertEqual(reconciliations, 6)
        }
    }

    @MainActor func testRealTreatmentCommitsRefreshWithoutAnyDefaultsWrite() throws {
        try withListDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let metrics = TherapyMetricsManager()
            metrics.configure(coreDataManager: core, externalStatus: { nil })
            let list = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: metrics)
            list.reloadTreatments()
            let notifications = NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)
                .receive(on: RunLoop.main).sink { _ in list.handleTherapyMetricsChanged() }
            defer { notifications.cancel() }
            let entry = TreatmentEntry(date: Date(), value: 1, treatmentType: .BasalInjection,
                nightscoutEventType: nil, enteredBy: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
            try core.mainManagedObjectContext.save()
            XCTAssertTrue(metrics.hasUncommittedTreatmentChanges)
            list.handleTherapyMetricsChanged()
            XCTAssertTrue(list.filteredTreatments.isEmpty, "An unfinished parent commit must not publish")
            UserDefaults.standard.quickCarbohydrateGrams = 17
            list.handleUserDefaultsDidChange()
            XCTAssertTrue(list.filteredTreatments.isEmpty, "Display settings must reuse rows while the parent commit is unfinished")
            let inserted = expectation(description: "inserted treatment reaches list")
            let insertObserver = list.$filteredTreatments.first(where: { $0.count == 1 }).sink { _ in inserted.fulfill() }
            XCTAssertTrue(core.saveChangesSynchronously())
            wait(for: [inserted], timeout: 3)
            insertObserver.cancel()
            XCTAssertFalse(metrics.hasUncommittedTreatmentChanges)

            let edited = expectation(description: "edited treatment reaches list")
            let editObserver = list.$filteredTreatments.first(where: { $0.first?.rawValue == 2 }).sink { _ in edited.fulfill() }
            entry.value = 2
            XCTAssertTrue(core.saveChangesSynchronously())
            wait(for: [edited], timeout: 3)
            editObserver.cancel()

            let deleted = expectation(description: "deleted treatment leaves list")
            let deleteObserver = list.$filteredTreatments.first(where: { $0.isEmpty }).sink { _ in deleted.fulfill() }
            entry.treatmentdeleted = true
            XCTAssertTrue(core.saveChangesSynchronously())
            wait(for: [deleted], timeout: 3)
            deleteObserver.cancel()
            XCTAssertTrue(list.filteredTreatments.isEmpty)
        }
    }
}

/// Exercises the actual adapter fetch and serial pen-snapshot path. A database failure
/// is not an empty CGM history that the person can replace with a manual value.
@MainActor final class PenDoseGlucoseReadTests: XCTestCase {
    private func withLocalSource(_ body: () async throws -> Void) async rethrows {
        let defaults = UserDefaults.standard
        let keys = ["isMaster", "therapyDataSourceType", "nightscoutEnabled",
            TreatmentSourceCutover.defaultsKey, TreatmentSourceCutover.restoreRequiresSourceSetupKey,
            "healthTherapyImport.v1.insulin.enabled", "healthTherapyImport.v1.carbohydrates.enabled"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.isMaster = true
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        defaults.removeObject(forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        defaults.set(false, forKey: "healthTherapyImport.v1.insulin.enabled")
        defaults.set(false, forKey: "healthTherapyImport.v1.carbohydrates.enabled")
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(
            cutoff: Date().addingTimeInterval(-7 * 86400),
            insulinSourceBundleID: "synthetic.insulin",
            carbohydrateSourceBundleID: "synthetic.carbs"), defaults: defaults))
        try await body()
    }

    private func assertManualCalculation(_ snapshot: PenDoseInputSnapshot, at now: Date,
                                         file: StaticString = #filePath, line: UInt = #line) {
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(profile.confirm(at: now), file: file, line: line)
        let manual = PenBolusCalculator.calculate(snapshot: snapshot, profile: profile,
            glucose: .manual(valueMgdl: 120, measuredAt: now),
            newCarbs: .unrecorded(grams: 30), safetyForecast: nil, at: now)
        XCTAssertNil(manual.unavailableReason, file: file, line: line)
        XCTAssertNotNil(manual.suggestedUnits, file: file, line: line)
        XCTAssertTrue(manual.trendWasIntentionallyZero, file: file, line: line)
        let automatic = PenBolusCalculator.calculate(snapshot: snapshot, profile: profile,
            glucose: .currentCGM, newCarbs: .unrecorded(grams: 30),
            safetyForecast: nil, at: now)
        XCTAssertEqual(automatic.unavailableReason, .missingGlucose, file: file, line: line)
        XCTAssertNil(automatic.suggestedUnits, file: file, line: line)
    }

    func testAdapterDistinguishesSuccessfulEmptyFetchFromThrownReadFailure() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let adapter = GlucoseForecastDataAdapter(coreDataManager: core)
        XCTAssertEqual(adapter.recentGlucose(at: Date()), [])
        let failed = adapter.recentGlucose(at: Date()) { _, _ in
            throw NSError(domain: "SyntheticCGMRead", code: 1)
        }
        XCTAssertNil(failed)
    }

    func testFirstFetchFailureBlocksBothNormalAndManualSnapshotWithoutASecondRead() async throws {
        try await withLocalSource {
            for allowMissing in [false, true] {
                let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
                var reads = 0
                let manager = TherapyMetricsManager(doseGlucoseFetch: { _, request in
                    XCTAssertEqual(request.entityName, "BgReading")
                    reads += 1
                    throw NSError(domain: "SyntheticCGMRead", code: 2)
                })
                manager.configure(coreDataManager: core, externalStatus: { nil })
                let result = await manager.penDoseSnapshot(allowMissingGlucose: allowMissing)
                guard case .failure(let reason) = result else {
                    XCTFail("A failed CGM read must not become a manual-dose snapshot"); continue
                }
                XCTAssertEqual(reason, .glucoseReadFailed)
                XCTAssertEqual(reads, 1)
            }
        }
    }

    func testFinalFetchFailureIsAReadErrorAfterSuccessfulFirstRead() async throws {
        try await withLocalSource {
            for allowMissing in [false, true] {
                let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
                var reads = 0
                let manager = TherapyMetricsManager(doseGlucoseFetch: { context, request in
                    reads += 1
                    if reads == 2 { throw NSError(domain: "SyntheticCGMRead", code: 3) }
                    return try context.fetch(request)
                })
                manager.configure(coreDataManager: core, externalStatus: { nil })
                let result = await manager.penDoseSnapshot(allowMissingGlucose: allowMissing)
                guard case .failure(let reason) = result else {
                    XCTFail("Failure of the final consistency read must invalidate the snapshot"); continue
                }
                XCTAssertEqual(reason, .glucoseReadFailed)
                XCTAssertEqual(reads, 2)
            }
        }
    }

    func testSuccessfulEmptyCGMStillAllowsExplicitManualCalculationWithKnownTherapy() async throws {
        try await withLocalSource {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let manager = TherapyMetricsManager()
            manager.configure(coreDataManager: core, externalStatus: { nil })
            let now = Date()
            let result = await manager.penDoseSnapshot(at: now, allowMissingGlucose: true)
            let snapshot = try result.get()
            XCTAssertTrue(snapshot.glucose.isEmpty)
            XCTAssertEqual(snapshot.iobUnits, 0)
            XCTAssertEqual(snapshot.cobGrams, 0)
            assertManualCalculation(snapshot, at: now)
        }
    }

    func testSuccessfullyReadRejectedCGMStillAllowsManualWithoutInventingCGM() async throws {
        try await withLocalSource {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let now = Date()
            let sensor = Sensor(startDate: now.addingTimeInterval(-3600),
                nsManagedObjectContext: core.mainManagedObjectContext)
            let invalid = BgReading(timeStamp: now.addingTimeInterval(-60), sensor: sensor,
                calibration: nil, rawData: 0, deviceName: "Synthetic",
                nsManagedObjectContext: core.mainManagedObjectContext)
            invalid.calculatedValue = 0
            XCTAssertTrue(core.saveChangesSynchronously())
            let manager = TherapyMetricsManager()
            manager.configure(coreDataManager: core, externalStatus: { nil })
            let result = await manager.penDoseSnapshot(at: now, allowMissingGlucose: true)
            let snapshot = try result.get()
            XCTAssertTrue(snapshot.glucose.isEmpty)
            assertManualCalculation(snapshot, at: now)
            XCTAssertEqual(invalid.calculatedValue, 0)
        }
    }

    func testChangedCGMBetweenSuccessfulReadsStillRejectsMixedSnapshot() async throws {
        try await withLocalSource {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let now = Date()
            let sensor = Sensor(startDate: now.addingTimeInterval(-3600),
                nsManagedObjectContext: core.mainManagedObjectContext)
            let valid = BgReading(timeStamp: now.addingTimeInterval(-60), sensor: sensor,
                calibration: nil, rawData: 120, deviceName: "Synthetic",
                nsManagedObjectContext: core.mainManagedObjectContext)
            valid.calculatedValue = 120
            XCTAssertTrue(core.saveChangesSynchronously())
            var reads = 0
            let manager = TherapyMetricsManager(doseGlucoseFetch: { context, request in
                reads += 1
                let fetched = try context.fetch(request)
                return reads == 1 ? fetched : []
            })
            manager.configure(coreDataManager: core, externalStatus: { nil })
            let result = await manager.penDoseSnapshot(at: now, allowMissingGlucose: true)
            guard case .failure(let reason) = result else {
                return XCTFail("Two different successful reads must not form one snapshot")
            }
            XCTAssertEqual(reason, .treatmentChangedDuringRead)
            XCTAssertEqual(reads, 2)
        }
    }

    func testCGMReadFailureHasConcreteDanishReasonDistinctFromMissingCGM() {
        XCTAssertEqual(PenDoseCalculatorViewModel.unavailableText(.glucoseReadFailed),
            "CGM-data kunne ikke læses. Prøv igen.")
        XCTAssertNotEqual(PenDoseCalculatorViewModel.unavailableText(.glucoseReadFailed),
            PenDoseCalculatorViewModel.unavailableText(.missingGlucose))
    }
}


/// Production calculator/accessor integration with synthetic local meals only.
@MainActor final class YesterdayMealShortcutTests: XCTestCase {
    @MainActor private final class Fixture {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        let suite = "YesterdayMealShortcutTests." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults: UserDefaults
        var calendar: Calendar
        let now: Date

        init(now: String = "2026-10-21T12:00:00+02:00", zone: String = "Europe/Copenhagen") throws {
            defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defaults.glucoseForecastManualSensitivityMgdlPerUnit = 40
            defaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
            calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            self.now = try XCTUnwrap(ISO8601DateFormatter().date(from: now))
            defaults.therapyDataSourceType = .none
            defaults.nightscoutEnabled = false
            XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: self.now.addingTimeInterval(-7 * 86400),
                insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
                defaults: defaults))
            manager.configure(coreDataManager: core, externalStatus: { nil })
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

        @discardableResult func meal(_ grams: Double, at date: Date? = nil,
                                     kind: TreatmentMealKind = .normal) -> TreatmentEntry {
            let row = TreatmentEntry(date: date ?? calendar.date(byAdding: .day, value: -1, to: now)!,
                value: grams, treatmentType: .Carbs, nightscoutEventType: nil, enteredBy: "Synthetic test",
                nsManagedObjectContext: core.mainManagedObjectContext)
            row.localTreatmentUUID = UUID().uuidString
            row.mealKindRaw = kind.rawValue
            row.carbohydrateDurationMinutes = NSNumber(value: kind.durationMinutes)
            row.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
            return row
        }

        func save() { XCTAssertTrue(core.saveChangesSynchronously()) }

        func calculator(reminder: String? = nil) -> PenDoseCalculatorViewModel {
            var profile = PenDoseProfile.prefilledUnconfirmed
            XCTAssertTrue(profile.confirm())
            let confirmed = profile
            return PenDoseCalculatorViewModel(coreDataManager: core, reminderMealUUID: reminder,
                logJournal: PenDoseLogJournal(directory: directory), metadataStore: .init(directory: directory),
                profileProvider: { confirmed },
                sourceReadyOverride: { true }, snapshotProvider: { now, _ in
                    let samples = stride(from: -30, through: 0, by: 5).map {
                        GlucoseForecastSample(date: now.addingTimeInterval(Double($0) * 60),
                            glucoseMgdl: 140, sensorID: "synthetic-sensor")
                    }
                    return PenDoseInputSnapshot.make(capturedAt: now, glucose: samples, treatments: [],
                        therapySettings: TherapyModelSettings(), treatmentRevision: 1,
                        sourceSignature: "synthetic-local-source")
                }, automaticallyFillMealDose: true, forecastDefaults: defaults, mealShortcutDefaults: defaults,
                mealShortcutTherapyManager: manager, mealShortcutCalendar: { self.calendar })
        }

        var count: Int { TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil).count }
    }

    func testFoodOnlyDiaryReuseAfterEditingCarbsUsesNewTotalAndNeverTheLinkedDose() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let meal = f.meal(22)
        let bolus = TreatmentEntry(date: meal.date, value: 3, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: "Synthetic test",
            nsManagedObjectContext: f.core.mainManagedObjectContext)
        let id = try XCTUnwrap(meal.localTreatmentUUID)
        let bolusID = UUID().uuidString
        bolus.localTreatmentUUID = bolusID
        try f.core.mainManagedObjectContext.obtainPermanentIDs(for: [meal, bolus])
        f.save()
        let store = MealPlanMetadataStore(directory: f.directory)
        let food = FoodPortion(parts: [
            .init(name: "Havregryn", basis: .init(carbs: 55, amount: 100, unit: .g), quantity: 40)
        ])
        try store.stage(.init(mealUUID: id, bolusUUID: bolusID, loggedAt: meal.date,
            plannedAt: nil, grams: 22, pizzaSettings: nil, mealKind: .normal,
            diary: .init(food: food, proteinGrams: 6, fatGrams: 3)))
        meal.value = 25
        f.save()
        XCTAssertNil(MealPlanReminderCoordinator.refresh(coreDataManager: f.core, mealUUID: id, store: store))
        let vm = PenDoseCalculatorViewModel(coreDataManager: f.core,
            logJournal: PenDoseLogJournal(directory: f.directory), metadataStore: store,
            automaticallyFillMealDose: true, enablesCarbohydrateAdvice: true, foodOnly: true,
            mealShortcutDefaults: f.defaults, mealShortcutTherapyManager: f.manager)
        defer { vm.stop() }
        XCTAssertTrue(vm.useDiaryMeal(meal, now: f.now))
        XCTAssertEqual(vm.carbohydratesText, "25")
        XCTAssertEqual(vm.currentMealName, "Havregryn")
        XCTAssertEqual(vm.editableMeal?.food?.parts, food.parts)
        XCTAssertEqual(vm.ingredientReview()?.previousGrams, 25)
        XCTAssertTrue(vm.proteinText.isEmpty && vm.fatText.isEmpty)
        XCTAssertTrue(vm.foodOnly)
        XCTAssertFalse(vm.usesAutomaticMealDose)
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertEqual(f.count, 2)
    }

    func testDiaryKeepsWeighedIngredientsAndAllowsIndependentReuseWithoutInsulin() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let meal = f.meal(10.1)
        try f.core.mainManagedObjectContext.obtainPermanentIDs(for: [meal])
        f.save()
        let uuid = try XCTUnwrap(meal.localTreatmentUUID)
        let food = FoodPortion(barcode: "12345670", packageAmount: 1000, parts: [
            .init(name: "Skyr", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 200),
            .init(name: "Blåbær", basis: .init(carbs: 10, amount: 100, unit: .g), quantity: 21)
        ], photoCorrections: ["synthetic": 1])
        let store = MealPlanMetadataStore(directory: f.directory)
        try store.replace(.init(mealUUID: uuid, bolusUUID: UUID().uuidString, loggedAt: meal.date,
            plannedAt: nil, grams: meal.value, pizzaSettings: nil, mealKind: .normal,
            favoriteID: UUID(), mealName: "Skyr med blåbær",
            diary: .init(food: food, proteinGrams: 17.2, fatGrams: 0.4, category: .breakfast)))
        let vm = f.calculator(); defer { vm.stop() }
        XCTAssertTrue(vm.useDiaryMeal(meal, now: f.now))
        XCTAssertEqual(vm.currentMealName, "Skyr med blåbær")
        XCTAssertEqual(vm.proteinText, "17,2")
        XCTAssertEqual(vm.fatText, "0,4")
        XCTAssertEqual(vm.mealCategory, .breakfast)
        XCTAssertEqual(vm.insulinToLogText, "")
        XCTAssertNil(vm.confirmationDraft)
        var review = try XCTUnwrap(vm.ingredientReview())
        XCTAssertEqual(review.lines.count, 2)
        XCTAssertNil(review.original)
        review.lines[1].quantity = "35"
        let edited = try XCTUnwrap(review.reviewedMeal(forCalculator: true))
        XCTAssertTrue(vm.updateIngredients(edited, original: nil))
        XCTAssertEqual(vm.carbohydratesText, "11,5")
        XCTAssertTrue(vm.fatText.isEmpty && vm.proteinText.isEmpty)
        let stored = try XCTUnwrap(store.metadata(for: uuid)?.validFood(for: 10.1))
        XCTAssertEqual(stored.parts.map(\.quantity), [200, 21])
        XCTAssertNil(stored.barcode)
        XCTAssertNil(stored.photoCorrections)
        XCTAssertEqual(meal.value, 10.1)
        XCTAssertEqual(f.count, 1)
        vm.clearMealSelection()
        XCTAssertNil(vm.mealCategory)
        XCTAssertTrue(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.editableMeal?.food, stored)
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
    }

    func testDiaryMacrosAreOptionalAndFrozenOnlyForConfirmedFood() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let vm = f.calculator(); defer { vm.stop() }
        vm.insulinToLogText = "0"
        vm.carbohydratesText = "12"
        vm.manualMealName = "Frokost"
        XCTAssertTrue(vm.mealDetailsValid)
        for invalid in ["4,88,9", "2e2", "-1", "501", "1.235", "nan"] {
            vm.proteinText = invalid
            XCTAssertFalse(vm.mealDetailsValid)
            XCTAssertFalse(vm.requestLog())
            XCTAssertNil(vm.confirmationDraft)
        }
        vm.proteinText = "15,25"
        vm.fatText = "0.5"
        vm.mealCategory = .lunch
        XCTAssertTrue(vm.mealDetailsValid)
        vm.requestLog()
        let id = try XCTUnwrap(vm.confirmationDraft?.operation.mealUUID)
        vm.proteinText = "32"
        let saved = await vm.confirmLog()
        XCTAssertTrue(saved)
        let store = MealPlanMetadataStore(directory: f.directory)
        let metadata = try XCTUnwrap(store.metadata(for: id))
        XCTAssertEqual(metadata.category, .lunch)
        XCTAssertEqual(metadata.proteinGrams, 15.25)
        XCTAssertEqual(metadata.fatGrams, 0.5)
        XCTAssertEqual(metadata.lastStoredMealGrams, 12)
        XCTAssertNil(metadata.bolusUUID)
        XCTAssertEqual(f.count, 1)
        XCTAssertTrue(vm.proteinText.isEmpty && vm.fatText.isEmpty)
    }

    func testDiaryDoesNotInferMissingIngredientsOrReplaceAManuallyCorrectedTotal() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let regular = f.meal(12)
        let fast = f.meal(12, kind: .fast)
        try f.core.mainManagedObjectContext.obtainPermanentIDs(for: [regular, fast])
        f.save()
        let vm = f.calculator(); defer { vm.stop() }
        XCTAssertFalse(vm.useDiaryMeal(fast, now: f.now))
        XCTAssertTrue(vm.useDiaryMeal(regular, now: f.now))
        XCTAssertNil(vm.ingredientReview())
        vm.clearMealSelection()
        let id = try XCTUnwrap(regular.localTreatmentUUID)
        let store = MealPlanMetadataStore(directory: f.directory)
        let food = FoodPortion(parts: [
            .init(name: "Test", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 200)
        ])
        try store.replace(.init(mealUUID: id, bolusUUID: nil, loggedAt: regular.date, plannedAt: nil,
            grams: 12, pizzaSettings: nil, mealKind: .normal, mealName: "Test", diary: .init(food: food)))
        XCTAssertTrue(vm.useDiaryMeal(regular, now: f.now))
        XCTAssertEqual(vm.carbohydratesText, "12")
        XCTAssertEqual(vm.editableMeal?.food?.calculatedGrams, 8)
        XCTAssertEqual(vm.editableMeal?.food?.correctedGrams, 12)
        var review = try XCTUnwrap(vm.ingredientReview())
        review.title = "Nyt navn"
        XCTAssertEqual(review.previousGrams, 12)
        XCTAssertNil(review.reviewedMeal(forCalculator: true))
        review.useCorrection = true
        XCTAssertTrue(vm.updateIngredients(try XCTUnwrap(review.reviewedMeal(forCalculator: true)), original: nil))
        XCTAssertEqual(vm.carbohydratesText, "12")
        XCTAssertEqual(vm.editableMeal?.food?.correctedGrams, 12)
        review = try XCTUnwrap(vm.ingredientReview())
        review.useCorrection = false
        XCTAssertTrue(vm.updateIngredients(try XCTUnwrap(review.reviewedMeal(forCalculator: true)), original: nil))
        XCTAssertEqual(vm.carbohydratesText, "8")
        XCTAssertNil(vm.editableMeal?.food?.correctedGrams)
        vm.carbohydratesText = "14"
        review = try XCTUnwrap(vm.ingredientReview())
        XCTAssertEqual(review.previousGrams, 14)
        review.lines[0].quantity = "250"
        XCTAssertNil(review.previousGrams)
        XCTAssertEqual(review.reviewedMeal(forCalculator: true)?.grams, 10)
        vm.clearMealSelection()
        regular.value = 22
        XCTAssertFalse(vm.useDiaryMeal(regular, now: f.now))
        f.save()
        XCTAssertTrue(vm.useDiaryMeal(regular, now: f.now))
        XCTAssertNil(vm.ingredientReview())
    }

    func testNearestYesterdayMealUsesEarlierTieAndLeavesOpeningFieldsEmpty() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let earlier = f.meal(45, at: f.date("2026-10-20T11:45:00+02:00"))
        f.meal(60, at: f.date("2026-10-20T12:15:00+02:00"), kind: .slow)
        f.meal(20, at: f.date("2026-10-20T13:01:00+02:00"))
        f.meal(30, at: f.now)
        f.save()
        let vm = f.calculator(); defer { vm.stop() }
        vm.start(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, earlier.objectID)
        XCTAssertEqual(vm.yesterdayMeal?.title, "I går: 🌮 45 g")
        XCTAssertEqual(vm.carbohydratesText, "")
        XCTAssertEqual(vm.insulinToLogText, "")
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertEqual(f.count, 4)
    }

    func testNearestFastCarbsDoNotReplaceAnOrdinaryYesterdayMeal() throws {
        for kind: TreatmentMealKind in [.normal, .slow] {
            let f = try Fixture(); defer { f.cleanup() }
            let ordinary = f.meal(10, at: f.date("2026-10-20T11:45:00+02:00"), kind: kind)
            let fast = f.meal(45, kind: .fast)
            f.save()
            let vm = f.calculator()
            vm.refreshYesterdayMeal(now: f.now)
            XCTAssertEqual(vm.yesterdayMeal?.objectID, ordinary.objectID,
                "Meal selection uses absorption kind, not an arbitrary carbohydrate amount")
            XCTAssertTrue(vm.useYesterdayMeal(now: f.now))
            XCTAssertEqual(vm.carbohydratesText, "10")
            XCTAssertEqual(vm.mealKind, kind)
            XCTAssertTrue(fast.isConfirmedMeal)
            XCTAssertEqual(fast.value, 45)
            XCTAssertEqual(fast.effectiveCarbohydrateDurationMinutes, TreatmentMealKind.fast.durationMinutes)
            XCTAssertFalse(fast.hasChanges, "Excluding the shortcut must not alter treatment/COB input")
            XCTAssertEqual(f.count, 2)
            XCTAssertNil(vm.confirmationDraft)
        }
    }

    func testFastOnlyHistoryNeverOffersOrAppliesShortcutOnReopening() throws {
        let f = try Fixture(); defer { f.cleanup() }
        for duration: Double? in [nil, TreatmentMealKind.fast.durationMinutes, 120] {
            let fast = f.meal(45, kind: .fast)
            fast.carbohydrateDurationMinutes = duration.map { NSNumber(value: $0) }
        }
        for kind: TreatmentMealKind in [.normal, .slow] {
            f.meal(45, kind: kind).carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.fast.durationMinutes)
        }
        let legacyFast = f.meal(45)
        legacyFast.mealKindRaw = nil
        legacyFast.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.fast.durationMinutes)
        f.save()
        let vm = f.calculator(); defer { vm.stop() }
        vm.carbohydratesText = "12"
        vm.insulinToLogText = "2,5"
        for _ in 0..<2 {
            vm.start(now: f.now)
            XCTAssertNil(vm.yesterdayMeal)
            XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
            XCTAssertEqual(vm.carbohydratesText, "12")
            XCTAssertEqual(vm.insulinToLogText, "2,5")
            XCTAssertEqual(vm.mealKind, .normal)
            XCTAssertNil(vm.confirmationDraft)
            XCTAssertEqual(f.count, 6)
            vm.stop()
        }
    }

    func testLegacyNormalMealRemainsEligibleWithoutChangingMetadata() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let legacy = f.meal(35)
        legacy.mealKindRaw = nil
        legacy.carbohydrateDurationMinutes = nil
        legacy.plannedMealStateRaw = nil
        f.meal(45, kind: .fast)
        f.save()
        let vm = f.calculator()
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, legacy.objectID)
        XCTAssertTrue(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.carbohydratesText, "35")
        XCTAssertEqual(vm.mealKind, .normal)
        XCTAssertNil(legacy.mealKindRaw)
        XCTAssertNil(legacy.carbohydrateDurationMinutes)
        XCTAssertNil(legacy.plannedMealStateRaw)
        XCTAssertFalse(legacy.hasChanges)
        XCTAssertEqual(f.count, 2)
    }

    func testTapRejectsMealChangedToFastWithoutReplacingCurrentInputs() throws {
        for changeDurationOnly in [false, true] {
            let f = try Fixture(); defer { f.cleanup() }
            let selected = f.meal(45)
            let fallback = f.meal(30, at: f.date("2026-10-20T11:45:00+02:00"), kind: .slow)
            f.save()
            let vm = f.calculator()
            vm.carbohydratesText = "12"
            vm.insulinToLogText = "2,5"
            vm.refreshYesterdayMeal(now: f.now)
            XCTAssertEqual(vm.yesterdayMeal?.objectID, selected.objectID)
            if changeDurationOnly {
                selected.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.fast.durationMinutes)
            } else {
                selected.mealKindRaw = TreatmentMealKind.fast.rawValue
            }
            f.save()
            XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
            XCTAssertEqual(vm.yesterdayMeal?.objectID, fallback.objectID)
            XCTAssertEqual(vm.carbohydratesText, "12")
            XCTAssertEqual(vm.insulinToLogText, "2,5")
            XCTAssertEqual(vm.mealKind, .normal)
            XCTAssertNil(vm.confirmationDraft)
            XCTAssertEqual(f.count, 2)
        }
    }

    func testNoMatchPlannedDeletedInvalidAndUncommittedMealsProduceNoShortcut() throws {
        let f = try Fixture(); defer { f.cleanup() }
        f.meal(10).plannedMealStateRaw = TreatmentMealState.planned.rawValue
        f.meal(11).plannedMealStateRaw = TreatmentMealState.cancelled.rawValue
        f.meal(12).treatmentdeleted = true
        f.meal(13).mealKindRaw = "invalid"
        f.meal(14).carbohydrateDurationMinutes = NSNumber(value: 0)
        f.meal(0); f.meal(-1); f.meal(501)
        f.meal(18, at: f.date("2026-10-20T13:00:01+02:00"))
        f.meal(19, at: f.date("2026-10-19T12:00:00+02:00"))
        for type: TreatmentType in [.Insulin, .BasalInjection, .Basal] {
            let row = TreatmentEntry(date: f.date("2026-10-20T12:00:00+02:00"), value: 2,
                treatmentType: type, nightscoutEventType: nil, enteredBy: "Synthetic test",
                nsManagedObjectContext: f.core.mainManagedObjectContext)
            row.localTreatmentUUID = UUID().uuidString
        }
        f.save()
        let vm = f.calculator()
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertNil(vm.yesterdayMeal)
        f.meal(45) // A not-yet-saved row cannot become a reusable historical meal.
        vm.refreshYesterdayMeal(now: f.now, force: true)
        XCTAssertNil(vm.yesterdayMeal)
        XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.carbohydratesText, "")
    }

    func testSourceCutoverAndSourceChangesUseExistingEligibility() throws {
        let f = try Fixture(); defer { f.cleanup() }
        f.defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: f.date("2026-10-20T12:30:00+02:00"),
            insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
            defaults: f.defaults))
        let imported = f.meal(45)
        imported.localTreatmentUUID = nil
        imported.healthKitSampleUUID = UUID().uuidString
        imported.healthKitSourceBundleIdentifier = "synthetic.carbs"
        let wrongImport = f.meal(80)
        wrongImport.healthKitSampleUUID = UUID().uuidString
        wrongImport.healthKitSourceBundleIdentifier = "wrong.source"
        f.meal(90) // Local meal from before the local-source cutover is ineligible.
        let remote = f.meal(100)
        remote.localTreatmentUUID = nil
        remote.id = "synthetic-remote"
        remote.nightscoutEventType = "Carb Correction"
        f.save()
        let vm = f.calculator()
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, imported.objectID,
            "The frozen pre-cutover Health source remains eligible after import has stopped")
        f.defaults.set(Data("invalid".utf8), forKey: TreatmentSourceCutover.defaultsKey)
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertNil(vm.yesterdayMeal, "An invalid source boundary is not an empty/default source")
        XCTAssertEqual(f.count, 4)
    }

    func testTapRecalculatesCurrentInsulinCopiesOnlyFoodAndNeverLogsTreatment() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let meal = f.meal(45.25, kind: .slow)
        meal.carbohydrateDurationMinutes = NSNumber(value: 360)
        _ = TreatmentEntry(date: meal.date, value: 19, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: "Synthetic test",
            nsManagedObjectContext: f.core.mainManagedObjectContext)
        f.save()
        let vm = f.calculator(); defer { vm.stop() }
        vm.start(now: f.now)
        let planned = vm.plannedDate
        XCTAssertTrue(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.carbohydratesText, "45,25")
        XCTAssertEqual(vm.mealKind, .slow)
        XCTAssertEqual(vm.mealKind.durationMinutes, 300,
            "The current kind selects duration; the custom historical 360 minutes is not copied")
        XCTAssertEqual(vm.plannedDate, planned)
        XCTAssertFalse(vm.isPlannedMeal)
        XCTAssertEqual(vm.insulinToLogText, "", "An old recorded dose is never inserted")
        await vm.calculate()
        let suggestion = try XCTUnwrap(vm.suggestedUnits)
        XCTAssertEqual(vm.insulinToLogText, PenDoseDisplayFormatter.insulinInput(suggestion))
        XCTAssertNotEqual(suggestion, 19)
        XCTAssertEqual(vm.calculationDetails?.newCarbsGrams, 45.25)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertEqual(f.count, 2)
    }

    func testYesterdaySlowMealKeepsItsRecordedUnsplitChoice() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let meal = f.meal(45, kind: .slow)
        f.save()
        let uuid = try XCTUnwrap(meal.localTreatmentUUID)
        let store = MealPlanMetadataStore(directory: f.directory)
        try store.stage(.init(mealUUID: uuid, bolusUUID: nil, loggedAt: meal.date,
            plannedAt: nil, grams: meal.value,
            pizzaSettings: .init(isEnabled: false), mealKind: .slow))
        let master = UserDefaults.standard.object(forKey: PizzaSplitSettings.enabledKey)
        UserDefaults.standard.set(true, forKey: PizzaSplitSettings.enabledKey)
        defer { UserDefaults.standard.set(master, forKey: PizzaSplitSettings.enabledKey) }
        let vm = f.calculator(); defer { vm.stop() }
        vm.start(now: f.now)
        XCTAssertTrue(vm.useYesterdayMeal(now: f.now))
        await vm.calculate()
        XCTAssertFalse(vm.splitRequested)
        XCTAssertEqual(vm.mealKind, .slow)
        XCTAssertEqual(vm.insulinToLogText, "")
        XCTAssertNotNil(vm.suggestedUnits)
        XCTAssertNil(vm.calculationDetails?.pizzaReminderMinutes)
        XCTAssertEqual(f.count, 1)
    }

    func testTapPreservesManualInsulinIncludingZeroOrClearingAndCurrentPlannedTime() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        f.meal(45, kind: .slow); f.save()
        for manual in ["2,5", "0", ""] {
            let vm = f.calculator(); defer { vm.stop() }
            vm.start(now: f.now)
            vm.insulinToLogText = manual
            vm.carbohydratesText = "22"
            vm.isPlannedMeal = true
            let planned = Date().addingTimeInterval(20 * 60)
            vm.plannedDate = planned
            XCTAssertTrue(vm.useYesterdayMeal(now: f.now))
            await vm.calculate()
            XCTAssertEqual(vm.insulinToLogText, manual)
            XCTAssertFalse(vm.usesAutomaticMealDose)
            XCTAssertEqual(vm.carbohydratesText, "45")
            XCTAssertEqual(vm.mealKind, .slow)
            XCTAssertEqual(vm.plannedDate, planned)
            XCTAssertTrue(vm.isPlannedMeal)
            XCTAssertNil(vm.confirmationDraft)
            XCTAssertEqual(f.count, 1)
        }
    }

    func testTapRechecksEditedDeletedAndNewNearestCandidatesWithoutSubstituting() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let row = f.meal(45); f.save()
        let vm = f.calculator()
        vm.refreshYesterdayMeal(now: f.now)
        row.value = 50; f.save()
        XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.yesterdayMeal?.grams, 50)
        XCTAssertEqual(vm.carbohydratesText, "")
        row.treatmentdeleted = true; f.save()
        XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
        XCTAssertNil(vm.yesterdayMeal)
        XCTAssertEqual(vm.carbohydratesText, "")
        let old = f.meal(60, at: f.date("2026-10-20T11:30:00+02:00")); f.save()
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, old.objectID)
        let closer = f.meal(30); f.save()
        XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.yesterdayMeal?.objectID, closer.objectID)
        XCTAssertEqual(vm.carbohydratesText, "")
    }

    func testClockAndReopeningRefreshCandidateWhileUnchangedRefreshDoesNotPublish() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let old = f.meal(45, at: f.date("2026-10-20T11:00:00+02:00")); f.save()
        let vm = f.calculator(); defer { vm.stop() }
        vm.start(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, old.objectID)
        var publications = 0
        let observation = vm.$yesterdayMeal.dropFirst().sink { _ in publications += 1 }
        defer { observation.cancel() }
        vm.refreshYesterdayMeal(now: f.now.addingTimeInterval(15))
        vm.refreshYesterdayMeal(now: f.now.addingTimeInterval(30))
        XCTAssertEqual(publications, 0, "CGM/15-second ticks reuse the minute's bounded read")
        vm.refreshClock(now: f.now.addingTimeInterval(60))
        XCTAssertNil(vm.yesterdayMeal)
        let recent = f.meal(30); f.save()
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, recent.objectID)
        vm.stop()
        recent.treatmentdeleted = true; f.save()
        vm.start(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, old.objectID,
            "Reopening drops the deleted meal and selects the remaining eligible earlier meal")
    }

    func testFreshReadsPublishOnlyChangedYesterdayMeal() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let row = f.meal(45); f.save()
        let vm = f.calculator()
        vm.refreshYesterdayMeal(now: f.now)
        var publications: [YesterdayMealShortcut?] = []
        let observation = vm.$yesterdayMeal.dropFirst().sink { publications.append($0) }
        defer { observation.cancel() }

        vm.refreshYesterdayMeal(now: f.now, force: true)
        vm.refreshYesterdayMeal(now: f.now.addingTimeInterval(60))
        XCTAssertTrue(publications.isEmpty, "Fresh forced/minute reads keep equal display state")
        row.value = 50; f.save()
        vm.refreshYesterdayMeal(now: f.now, force: true)
        XCTAssertEqual(publications.count, 1)
        XCTAssertEqual(vm.yesterdayMeal?.grams, 50, "The database is still re-read")
        row.mealKindRaw = TreatmentMealKind.slow.rawValue; f.save()
        vm.refreshYesterdayMeal(now: f.now, force: true)
        XCTAssertEqual(publications.count, 2)
        XCTAssertEqual(vm.yesterdayMeal?.kind, .slow)
        row.treatmentdeleted = true; f.save()
        vm.refreshYesterdayMeal(now: f.now, force: true)
        XCTAssertEqual(publications.count, 3)
        XCTAssertNil(vm.yesterdayMeal)
        vm.refreshYesterdayMeal(now: f.now, force: true)
        vm.refreshYesterdayMeal(now: f.now.addingTimeInterval(120))
        XCTAssertEqual(publications.count, 3, "Repeated empty reads also avoid publication")
        XCTAssertEqual(vm.carbohydratesText, "")
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertEqual(f.count, 1, "Refresh does not create a treatment")
    }

    func testYesterdayBoundsDoNotWrapIntoTodayOrPreviousEvening() throws {
        let f = try Fixture(now: "2026-10-21T00:20:00+02:00"); defer { f.cleanup() }
        f.meal(10, at: f.date("2026-10-19T23:50:00+02:00"))
        f.meal(20, at: f.date("2026-10-21T00:20:00+02:00"))
        let match = f.meal(30, at: f.date("2026-10-20T00:50:00+02:00"))
        f.save()
        let vm = f.calculator()
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertEqual(vm.yesterdayMeal?.objectID, match.objectID)
        XCTAssertEqual(YesterdayMealShortcut.window(at: f.now, calendar: f.calendar)?.start,
            f.date("2026-10-20T00:00:00+02:00"))
    }

    func testCalendarDSTUsesWallClockDistanceAndEarlierRepeatedHour() throws {
        let spring = try Fixture(now: "2026-03-30T02:30:00+02:00"); defer { spring.cleanup() }
        let beforeGap = spring.meal(30, at: spring.date("2026-03-29T01:45:00+01:00"))
        let afterGap = spring.meal(45, at: spring.date("2026-03-29T03:00:00+02:00"))
        spring.save()
        let springVM = spring.calculator()
        springVM.refreshYesterdayMeal(now: spring.now)
        XCTAssertEqual(springVM.yesterdayMeal?.objectID, afterGap.objectID,
            "03:00 is 30 clock-minutes away; 01:45 is 45, despite the missing hour")
        XCTAssertNotEqual(springVM.yesterdayMeal?.objectID, beforeGap.objectID)
        let autumn = try Fixture(now: "2026-10-26T02:30:00+01:00"); defer { autumn.cleanup() }
        let first = autumn.meal(40, at: autumn.date("2026-10-25T02:30:00+02:00"))
        autumn.meal(50, at: autumn.date("2026-10-25T02:30:00+01:00"))
        autumn.save()
        let autumnVM = autumn.calculator()
        autumnVM.refreshYesterdayMeal(now: autumn.now)
        XCTAssertEqual(autumnVM.yesterdayMeal?.objectID, first.objectID)
        first.treatmentdeleted = true; autumn.save()
        autumnVM.refreshYesterdayMeal(now: autumn.now)
        XCTAssertEqual(autumnVM.yesterdayMeal?.grams, 50,
            "The second occurrence of the same local hour must also be inside the fetch window")
    }

    func testPizzaReassessmentNeverOffersOrAppliesYesterdayMeal() throws {
        let f = try Fixture(); defer { f.cleanup() }
        f.meal(45); f.save()
        let vm = f.calculator(reminder: "synthetic-pizza")
        vm.refreshYesterdayMeal(now: f.now)
        XCTAssertNil(vm.yesterdayMeal)
        XCTAssertFalse(vm.useYesterdayMeal(now: f.now))
        XCTAssertEqual(vm.carbohydratesText, "")
        XCTAssertEqual(vm.insulinToLogText, "")
        XCTAssertEqual(f.count, 1)
    }
}
