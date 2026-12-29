import XCTest
import SwiftUI
@testable import xdrip

@MainActor final class PenFavoriteMealTests: XCTestCase {
    func testMealSuggestionsUseHabitTimeAndWeekendsAndKeepOneActualPortionPerDish() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        calendar.locale = Locale(identifier: "da_DK")
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z")) // Tuesday
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        func meal(_ name: String, daysAgo: Int, hours: Int = 0, grams: Double = 25) -> YesterdayMealShortcut {
            let date = now.addingTimeInterval(Double(-daysAgo * 86400 + hours * 3600))
            let row = TreatmentEntry(date: date, value: grams, treatmentType: .Carbs, nightscoutEventType: nil,
                enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
            return YesterdayMealShortcut(objectID: row.objectID, originalMealUUID: nil, date: date,
                grams: grams, kind: .normal, originalDurationMinutes: 240, mealName: name)
        }
        let inputs = [
            meal("Skyr", daysAgo: 7, grams: 18), meal("SKYR", daysAgo: 14, grams: 12),
            meal("Rugbrød", daysAgo: 6), meal("Æble", daysAgo: 7), meal("Weekend", daysAgo: 2),
            meal("Senere", daysAgo: 1, hours: 3), meal("I dag", daysAgo: 0),
            meal("For gammel", daysAgo: 91), meal("Morgenmad", daysAgo: 1, hours: -4)
        ]
        let result = MealSuggestionRanking.suggestions(from: inputs, at: now, calendar: calendar, excluding: nil)
        XCTAssertEqual(result.compactMap(\.mealName), ["Skyr", "Rugbrød", "Æble"])
        XCTAssertEqual(result.map(\.grams), [18, 25, 25])
        let excluded = meal(" skyr ", daysAgo: 1)
        let remaining = MealSuggestionRanking.suggestions(from: inputs, at: now, calendar: calendar, excluding: excluded)
        XCTAssertEqual(remaining.compactMap(\.mealName), ["Rugbrød", "Æble", "Weekend"])
        XCTAssertEqual(MealSuggestionRanking.clockDistance(now.addingTimeInterval(11 * 3600 + 3300),
            from: now.addingTimeInterval(12 * 3600 + 300), calendar: calendar), 600)
        let limits = [meal("Boundary", daysAgo: 90), meal("Older", daysAgo: 91), meal("Future", daysAgo: -1)]
        XCTAssertEqual(MealSuggestionRanking.suggestions(from: limits, at: now, calendar: calendar,
            excluding: nil).compactMap(\.mealName), ["Boundary"])
    }

    func testRestoreLegacyFavoriteBackupPreservesLocalEditsAndNewRows() throws {
        let suite = "FavoriteRestore." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let destination = PenFavoriteMealStore(defaults: defaults)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let service = BackupService(coreDataManager: core)
        let old = PenFavoriteMeal(name: "Tidligere", grams: 12, kind: .normal)
        let fromBackup = PenFavoriteMeal(name: "Anden", grams: 9, kind: .normal)
        let newer = PenFavoriteMeal(name: "Ny", grams: 11, kind: .normal)
        var edited = old
        edited.name = "Nyere"
        edited.grams = 20
        try destination.save(edited)
        try destination.save(newer)
        let key = "penDose.favoriteMeals.v1"
        let incoming = [key: try BackupPropertyListValue(JSONEncoder().encode([old, fromBackup]))]
        for _ in 0..<2 {
            _ = try service.restoreStoredValues(incoming, into: defaults)
            XCTAssertEqual(Set(try destination.meals()), Set([edited, newer, fromBackup]))
        }
        let corrupted = [key: try BackupPropertyListValue(Data([1, 2]))]
        XCTAssertThrowsError(try service.restoreStoredValues(corrupted, into: defaults))
        XCTAssertEqual(Set(try destination.meals()), Set([edited, newer, fromBackup]))
    }

    func testHomeRanksARepeatAheadOfASingleMealYesterday() throws {
        let suite = "MealSuggestions." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let manager = TherapyMetricsManager()
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: now.addingTimeInterval(-30 * 86400),
            insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
            defaults: defaults))
        manager.configure(coreDataManager: core, externalStatus: { nil })
        @discardableResult func add(_ name: String?, _ daysAgo: Int) throws -> TreatmentEntry {
            let date = now.addingTimeInterval(-Double(daysAgo) * 86400)
            let row = TreatmentEntry(date: date, value: 20, treatmentType: .Carbs, nightscoutEventType: nil,
                enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
            let uuid = UUID().uuidString
            row.localTreatmentUUID = uuid
            try store.stage(.init(mealUUID: uuid, bolusUUID: nil, loggedAt: date, plannedAt: nil,
                grams: 20, pizzaSettings: nil, mealKind: .normal, mealName: name,
                diary: MealDiaryDetails(proteinGrams: 12)))
            return row
        }
        try add("Enkeltmåltid", 1)
        let latest = try add("Frokost", 7)
        try add("Frokost", 14)
        try add("Frokost", 21)
        let context = core.mainManagedObjectContext
        try context.obtainPermanentIDs(for: Array(context.insertedObjects))
        XCTAssertTrue(core.saveChangesSynchronously())
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, mealShortcutDefaults: defaults, mealShortcutTherapyManager: manager,
            mealShortcutCalendar: { calendar })
        defer { vm.stop() }
        let shown = try XCTUnwrap(RootHomeRepeatMeal.candidate(in: vm, at: now))
        XCTAssertEqual(vm.yesterdayMeal?.mealName, "Enkeltmåltid")
        XCTAssertEqual(shown.objectID, latest.objectID)
        XCTAssertEqual(shown.mealName, "Frokost")
        XCTAssertEqual(shown.proteinGrams, 12)
        XCTAssertTrue(RootHomeRepeatMeal.prepare(shown, in: vm, core: core, at: now))
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
    }

    func testMealSuggestionRefreshHonoursCommittedSourceNamesAndForcedRevalidation() throws {
        let suite = "MealSuggestions." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let manager = TherapyMetricsManager()
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: now.addingTimeInterval(-30 * 86400),
            insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
            defaults: defaults))
        manager.configure(coreDataManager: core, externalStatus: { nil })
        @discardableResult func add(_ name: String?, _ daysAgo: Int) throws -> TreatmentEntry {
            let date = now.addingTimeInterval(-Double(daysAgo) * 86400)
            let row = TreatmentEntry(date: date, value: 20, treatmentType: .Carbs, nightscoutEventType: nil,
                enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
            let uuid = UUID().uuidString
            row.localTreatmentUUID = uuid
            try store.stage(.init(mealUUID: uuid, bolusUUID: nil, loggedAt: date, plannedAt: nil,
                grams: 20, pizzaSettings: nil, mealKind: .normal, mealName: name,
                diary: MealDiaryDetails(proteinGrams: 12)))
            return row
        }
        try add("Æble", 1)
        try add("Æble", 2)
        let allowed = try add("Skyr", 7)
        try add("Before cutover", 31)
        try add(nil, 3)
        try add("Fast", 4).mealKindRaw = TreatmentMealKind.fast.rawValue
        try add("Planned", 5).plannedMealStateRaw = TreatmentMealState.planned.rawValue
        try add("Removed", 6).treatmentdeleted = true
        try add("Invalid", 8).carbohydrateDurationMinutes = 900
        // Suggestions carry permanent IDs for subsequent lookups. A child context
        // may otherwise keep temporary IDs after its parent has committed the rows.
        let context = core.mainManagedObjectContext
        try context.obtainPermanentIDs(for: Array(context.insertedObjects))
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertFalse(allowed.objectID.isTemporaryID)
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, mealShortcutDefaults: defaults, mealShortcutTherapyManager: manager,
            mealShortcutCalendar: { calendar })
        defer { vm.stop() }
        vm.refreshYesterdayMeal(now: now)
        XCTAssertEqual(vm.yesterdayMeal?.mealName, "Æble")
        XCTAssertEqual(vm.suggestedMeals.compactMap(\.mealName), ["Skyr"])
        XCTAssertEqual(vm.suggestedMeals.first?.proteinGrams, 12)
        XCTAssertTrue(vm.carbohydratesText.isEmpty)
        var changes = 0
        let token = vm.$suggestedMeals.dropFirst().sink { _ in changes += 1 }
        defer { token.cancel() }
        vm.refreshYesterdayMeal(now: now.addingTimeInterval(60))
        XCTAssertEqual(changes, 0)
        let displayed = try XCTUnwrap(vm.suggestedMeals.first)
        var info = try XCTUnwrap(store.metadata(for: try XCTUnwrap(allowed.localTreatmentUUID)))
        info.mealName = "Skyr med blåbær"
        try store.replace(info)
        XCTAssertFalse(vm.useSuggestedMeal(displayed, now: now))
        XCTAssertTrue(vm.carbohydratesText.isEmpty)
        XCTAssertEqual(vm.suggestedMeals.first?.mealName, "Skyr med blåbær")
        let updated = try XCTUnwrap(vm.suggestedMeals.first)
        XCTAssertTrue(vm.useSuggestedMeal(updated, now: now))
        XCTAssertEqual(vm.currentMealName, "Skyr med blåbær")
        XCTAssertEqual(vm.carbohydratesText, "20")
        XCTAssertEqual(vm.repeatedMeal?.proteinGrams, 12)
        vm.clearMealSelection()
        allowed.value = 19
        vm.refreshYesterdayMeal(now: now, force: true)
        XCTAssertTrue(vm.suggestedMeals.isEmpty, "A pending correction must not be suggested")
    }

    func testUnnamedReviewedPortionsRemainDistinctAndReusableWithoutSavingFavorites() throws {
        let suite = "ReviewedPortions." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let manager = TherapyMetricsManager()
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: now.addingTimeInterval(-30 * 86400),
            insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
            defaults: defaults))
        manager.configure(coreDataManager: core, externalStatus: { nil })
        let context = core.mainManagedObjectContext
        func add(_ quantity: Double, daysAgo: Int, storedGrams: Double? = nil) throws {
            let date = now.addingTimeInterval(-Double(daysAgo) * 86400)
            let food = FoodPortion(parts: [
                .init(name: "Vare A", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: quantity),
                .init(name: "Vare B", basis: .init(carbs: 10, amount: 100, unit: .g), quantity: 50)
            ])
            let grams = try XCTUnwrap(food.calculatedGrams)
            let row = TreatmentEntry(date: date, value: grams, treatmentType: .Carbs, nightscoutEventType: nil,
                                     enteredBy: "Synthetic", nsManagedObjectContext: context)
            let id = UUID().uuidString
            row.localTreatmentUUID = id
            try store.stage(.init(mealUUID: id, bolusUUID: UUID().uuidString, loggedAt: date, plannedAt: nil,
                grams: storedGrams ?? grams, pizzaSettings: nil, mealKind: .normal, diary: .init(food: food)))
        }
        try add(100, daysAgo: 1)
        try add(50, daysAgo: 2)
        try add(50, daysAgo: 3)
        try add(80, daysAgo: 4, storedGrams: 12) // Corrected in history without matching metadata.
        try context.obtainPermanentIDs(for: Array(context.insertedObjects))
        XCTAssertTrue(core.saveChangesSynchronously())
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, mealShortcutDefaults: defaults, mealShortcutTherapyManager: manager,
            mealShortcutCalendar: { calendar })
        defer { vm.stop() }
        let recent = vm.recentLibraryMeals(now: now)
        XCTAssertEqual(recent.map(\.grams), [25, 15])
        XCTAssertEqual(vm.yesterdayMeal?.mealName, "Vare A + Vare B")
        let smaller = try XCTUnwrap(recent.last)
        vm.carbohydratesText = "30"
        let repeatChoice = try XCTUnwrap(vm.prepareRepeatTransfer(smaller, isYesterday: false))
        XCTAssertTrue(vm.applyMealTransfer(repeatChoice, choice: .add, now: now))
        XCTAssertEqual(vm.carbohydratesText, "45")
        XCTAssertEqual(vm.ingredientReview()?.portion?.parts.map(\.quantity), [1, 50, 50])
        XCTAssertTrue(vm.undoMealTransfer())
        XCTAssertEqual(vm.carbohydratesText, "30")
        var staleMeal = smaller
        staleMeal.mealName = "Tidligere navn"
        let staleChoice = try XCTUnwrap(vm.prepareRepeatTransfer(staleMeal, isYesterday: false))
        XCTAssertFalse(vm.applyMealTransfer(staleChoice, choice: .replace, now: now))
        XCTAssertEqual(vm.carbohydratesText, "30")
        XCTAssertTrue(vm.useRecentLibraryMeal(smaller, now: now))
        XCTAssertEqual(vm.ingredientReview()?.portion?.parts.map(\.quantity), [50, 50])
        XCTAssertEqual(vm.carbohydratesText, "15")
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertNil(vm.currentFavoriteID)
        XCTAssertNil(vm.confirmationDraft)
        let library = PenFavoriteMealStore(defaults: defaults)
        XCTAssertTrue(try library.meals().isEmpty)
        var review = try XCTUnwrap(vm.ingredientReview())
        try review.saveRecipe(named: "Gem til senere", in: library)
        let saved = try XCTUnwrap(review.original)
        XCTAssertTrue(vm.updateIngredients(try XCTUnwrap(review.reviewedMeal(forCalculator: true)), original: saved))
        XCTAssertEqual(vm.currentFavoriteID, saved.id)
        XCTAssertEqual(vm.carbohydratesText, "15")
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertFalse(context.hasChanges)
    }

    func testMealTransferOffersReplaceOrAddAndUndoKeepsManualDoseAndPlan() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, profileProvider: { .prefilledUnconfirmed })
        vm.carbohydratesText = "15"
        vm.manualMealName = "Frokost"
        vm.mealKind = .slow
        vm.mealCategory = .lunch
        vm.proteinText = "3"
        vm.fatText = "2"
        vm.insulinToLogText = "1,5"
        vm.isPlannedMeal = true
        let time = vm.plannedDate
        let part = FoodPortion.Part(name: "Vare", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: 150)
        let meal = PenFavoriteMeal(name: "Tilbehør", grams: 30, kind: .normal, food: .init(parts: [part]))
        let transfer = try XCTUnwrap(vm.prepareMealTransfer(meal, original: nil, photo: true))
        // Dismissing the choice needs no rollback, as nothing is applied yet.
        XCTAssertEqual(transfer.incoming.grams, 30)
        XCTAssertEqual(transfer.combined?.grams, 45)
        XCTAssertEqual(vm.carbohydratesText, "15")
        XCTAssertNil(vm.selectedFavorite)
        XCTAssertFalse(vm.canUndoMealTransfer)
        XCTAssertTrue(vm.applyMealTransfer(transfer, choice: .add))
        XCTAssertFalse(vm.applyMealTransfer(transfer, choice: .add))
        XCTAssertEqual(vm.carbohydratesText, "45")
        XCTAssertNil(vm.currentFavoriteID)
        let parts = try XCTUnwrap(vm.ingredientReview()?.portion?.parts)
        XCTAssertEqual(parts.map(\.name), ["Frokost", "Vare"])
        XCTAssertEqual(parts.first?.basis, FoodBasis(carbs: 15, amount: 1, unit: .portion))
        XCTAssertEqual(parts.last, part)
        XCTAssertEqual(vm.mealKind, .slow)
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertTrue(vm.undoMealTransfer())
        XCTAssertFalse(vm.applyMealTransfer(transfer, choice: .replace))
        let library = try XCTUnwrap(vm.prepareMealTransfer(meal, original: meal, photo: false))
        XCTAssertTrue(vm.applyMealTransfer(library, choice: .replace))
        XCTAssertEqual(vm.carbohydratesText, "30")
        XCTAssertEqual(vm.currentFavoriteID, meal.id)
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertTrue(vm.undoMealTransfer())
        XCTAssertFalse(vm.undoMealTransfer())
        XCTAssertEqual(vm.carbohydratesText, "15")
        XCTAssertEqual(vm.currentMealName, "Frokost")
        XCTAssertEqual(vm.mealCategory, .lunch)
        XCTAssertEqual(vm.proteinText, "3")
        XCTAssertEqual(vm.fatText, "2")
        XCTAssertEqual(vm.mealKind, .slow)
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertTrue(vm.isPlannedMeal)
        XCTAssertEqual(vm.plannedDate, time)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertFalse(core.mainManagedObjectContext.hasChanges)
    }

    func testMealTransferRejectsDuplicatesInvalidSumsAndStaleOrFrozenChanges() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: .init(directory: directory), profileProvider: { .prefilledUnconfirmed },
            sourceReadyOverride: { true }, foodOnly: true)
        let part = FoodPortion.Part(name: "Vare", basis: .init(carbs: 30, amount: 100, unit: .g), quantity: 100)
        let meal = PenFavoriteMeal(name: "Vare", grams: 30, kind: .normal, food: .init(parts: [part]))
        vm.carbohydratesText = "480"
        let excessive = try XCTUnwrap(vm.prepareMealTransfer(meal, original: nil, photo: true))
        XCTAssertNil(excessive.combined)
        XCTAssertFalse(vm.applyMealTransfer(excessive, choice: .add))
        vm.carbohydratesText = "15"
        XCTAssertFalse(vm.applyMealTransfer(excessive, choice: .replace))
        XCTAssertFalse(vm.logFoodFromReview(meal, original: nil, photo: true))
        let choice = try XCTUnwrap(vm.prepareMealTransfer(meal, original: nil, photo: true))
        XCTAssertTrue(vm.applyMealTransfer(choice, choice: .add))
        let duplicate = try XCTUnwrap(vm.prepareMealTransfer(meal, original: nil, photo: true))
        XCTAssertNil(duplicate.combined)
        XCTAssertFalse(vm.applyMealTransfer(duplicate, choice: .add))
        vm.requestLog()
        XCTAssertEqual(vm.confirmationDraft?.carbohydrateGrams, 45)
        XCTAssertEqual(vm.confirmationDraft?.insulinUnits, 0)
        XCTAssertFalse(vm.undoMealTransfer())
        XCTAssertFalse(vm.applyMealTransfer(duplicate, choice: .replace))
        vm.cancelLogConfirmation()
        vm.carbohydratesText = "44"
        XCTAssertFalse(vm.undoMealTransfer())
        XCTAssertEqual(vm.carbohydratesText, "44")
    }

    func testMealTransferAddsCorrectedTotalsOnceAndLogsOneIndependentMeal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "MealTransfer." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let favorites = PenFavoriteMealStore(defaults: defaults)
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
            foodOnly: true, mealShortcutDefaults: defaults)
        let first = FoodPortion.Part(name: "Første", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: 100)
        let second = FoodPortion.Part(name: "Anden", basis: .init(carbs: 30, amount: 100, unit: .g), quantity: 100)
        let favorite = PenFavoriteMeal(name: first.name, grams: 20, kind: .normal, food: .init(parts: [first]))
        let incoming = PenFavoriteMeal(name: second.name, grams: 29, kind: .normal, food: .init(parts: [second]))
        try favorites.save(favorite)
        XCTAssertTrue(vm.useLibraryPortion(favorite, original: favorite))
        vm.carbohydratesText = "15"
        let transfer = try XCTUnwrap(vm.prepareMealTransfer(incoming, original: nil, photo: true))
        XCTAssertTrue(vm.applyMealTransfer(transfer, choice: .add))
        XCTAssertEqual(vm.carbohydratesText, "44")
        XCTAssertEqual(vm.ingredientReview()?.previousGrams, 44)
        vm.requestLog()
        let committed = await vm.confirmLog()
        XCTAssertTrue(committed)
        XCTAssertFalse(vm.canUndoMealTransfer)
        XCTAssertFalse(vm.applyMealTransfer(transfer, choice: .add))
        let records = try store.allMetadata()
        XCTAssertEqual(records.count, 1)
        XCTAssertNil(records.first?.bolusUUID)
        XCTAssertNil(records.first?.favoriteID)
        XCTAssertEqual(records.first?.lastStoredMealGrams, 44)
        XCTAssertEqual(records.first?.food?.parts, [first, second])
        XCTAssertEqual(records.first?.food?.correctedGrams, 44)
        XCTAssertEqual(try favorites.meals(), [favorite])
    }

    func testOneTapFoodReviewCommitsOnceWithoutInsulinOrChangingFavorite() throws {
        for photo in [false, true] {
            let suite = "FoodOnly." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: directory)
            }
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let store = MealPlanMetadataStore(directory: directory)
            let favorites = PenFavoriteMealStore(defaults: defaults)
            let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
                metadataStore: store, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
                automaticallyFillMealDose: true, enablesCarbohydrateAdvice: true, foodOnly: true,
                mealShortcutDefaults: defaults)
            defer { vm.stop() }
            let part = FoodPortion.Part(name: "Vare", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: 75)
            let standard = PenFavoriteMeal(name: "Frokost", grams: 15, kind: .normal,
                                           food: FoodPortion(parts: [part]), pinned: true)
            try favorites.save(standard)
            var portion = try XCTUnwrap(FoodReview(libraryMeal: standard))
            portion.lines[0].quantity = "125"
            let meal = try XCTUnwrap(portion.reviewedMeal(forCalculator: true))
            XCTAssertTrue(vm.canLogFromReview)
            XCTAssertTrue(vm.logFoodFromReview(meal, original: standard, photo: photo))
            XCTAssertFalse(vm.logFoodFromReview(meal, original: standard, photo: photo))
            XCTAssertFalse(vm.canLogFromReview)
            let records = try store.allMetadata()
            XCTAssertEqual(records.count, 1)
            let record = try XCTUnwrap(records.first)
            XCTAssertNil(record.bolusUUID)
            XCTAssertEqual(record.lastStoredMealGrams, 25)
            XCTAssertEqual(record.food?.parts.first?.quantity, 125)
            XCTAssertEqual(try favorites.meals().first?.food?.parts.first?.quantity, 75)
            XCTAssertEqual(try favorites.meals().first?.lastScan?.parts.first?.quantity, photo ? 125 : nil)
        }
    }

    func testFoodOnlyNeverReplacesInputOrAutomaticallyChoosesInsulin() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let food = FoodPortion(parts: [
            .init(name: "Vare", basis: .init(carbs: 12, amount: 100, unit: .g), quantity: 100)
        ])
        let meal = PenFavoriteMeal(name: "Frokost", grams: 12, kind: .normal, food: food)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MealPlanMetadataStore(directory: directory)
        func model(profile: PenDoseProfile = .prefilledUnconfirmed) -> PenDoseCalculatorViewModel {
            PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
                metadataStore: store, profileProvider: { profile }, sourceReadyOverride: { true },
                automaticallyFillMealDose: true, foodOnly: true)
        }
        let plan = model()
        plan.isPlannedMeal = true
        XCTAssertFalse(plan.logFoodFromReview(meal, original: nil, photo: true))
        let typed = model()
        typed.insulinToLogText = "1,5"
        XCTAssertFalse(typed.logFoodFromReview(meal, original: nil, photo: false))
        XCTAssertEqual(typed.insulinToLogText, "1,5")
        XCTAssertFalse(typed.canLog)
        typed.includeInsulin()
        XCTAssertEqual(typed.insulinToLogText, "1,5")
        XCTAssertFalse(typed.foodOnly)
        let pending = model()
        XCTAssertTrue(pending.useScannedFood(meal, original: nil))
        pending.includeInsulin()
        XCTAssertFalse(pending.usesAutomaticMealDose)
        XCTAssertTrue(pending.insulinToLogText.isEmpty)
        XCTAssertTrue(pending.canLog)
        var profile = PenDoseProfile.prefilledUnconfirmed
        XCTAssertTrue(profile.confirm())
        let vm = model(profile: profile)
        XCTAssertTrue(vm.useScannedFood(meal, original: nil))
        XCTAssertFalse(vm.logFoodFromReview(meal, original: nil, photo: true))
        XCTAssertEqual(vm.carbohydratesText, "12")
        XCTAssertFalse(vm.usesAutomaticMealDose)
        XCTAssertTrue(vm.canLog)
        XCTAssertEqual(vm.logButtonTitle, "Registrér 12 g kulhydrat uden insulin")
        vm.includeInsulin()
        XCTAssertTrue(vm.usesAutomaticMealDose)
        XCTAssertFalse(vm.canLogFromReview)
        XCTAssertNil(vm.confirmationDraft)
        XCTAssertTrue(try store.allMetadata().isEmpty)
    }

    func testDirectIngredientSearchProtectsCurrentDraftAndLogsReusablePortionWithoutFavorite() async throws {
        let suite = "IngredientDraft." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: Date().addingTimeInterval(-86400),
            insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
            defaults: defaults))
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
            mealShortcutDefaults: defaults, mealShortcutTherapyManager: manager)
        defer { vm.stop() }
        let food = FoodPortion(parts: [
            .init(name: "Vare A", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: 75)
        ])
        let meal = PenFavoriteMeal(name: "Vare A", grams: 15, kind: .normal, food: food)
        vm.insulinToLogText = "1,5"
        XCTAssertTrue(vm.canStartIngredientMeal)
        vm.carbohydratesText = "21"
        XCTAssertFalse(vm.startIngredientMeal(meal, original: nil))
        XCTAssertEqual(vm.carbohydratesText, "21")
        vm.clearMealSelection()
        XCTAssertTrue(vm.startIngredientMeal(meal, original: nil))
        XCTAssertFalse(vm.canStartIngredientMeal)
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertTrue(try store.allMetadata().isEmpty)
        vm.insulinToLogText = "0"
        XCTAssertFalse(vm.requestLog())
        let logged = await vm.confirmLog()
        XCTAssertTrue(logged)
        let recent = try XCTUnwrap(vm.recentLibraryMeals().first)
        XCTAssertEqual(recent.food?.parts, food.parts)
        XCTAssertNil(recent.thumbnail)
        XCTAssertNil(recent.favoriteID)
        XCTAssertTrue(vm.useRecentLibraryMeal(recent))
        XCTAssertEqual(vm.carbohydratesText, "15")
        XCTAssertTrue(vm.insulinToLogText.isEmpty)
        XCTAssertTrue(try PenFavoriteMealStore(defaults: defaults).meals().isEmpty)
    }

    func testMealNamesAndPicturesAreLocalToReviewedMeals() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "MealPicture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
            mealShortcutDefaults: defaults)
        defer { vm.stop() }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 210, height: 360)).image { painter in
            UIColor.systemOrange.setFill()
            painter.fill(CGRect(x: 0, y: 0, width: 210, height: 360))
        }
        let thumbnail = try XCTUnwrap(FoodReviewView.thumbnail(image))
        XCTAssertLessThanOrEqual(try XCTUnwrap(UIImage(data: thumbnail)).size.height, 160)
        let part = FoodPortion.Part(name: "Test", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: 150)
        let food = FoodPortion(barcode: nil, packageAmount: nil, parts: [part], correctedGrams: nil)
        let favorite = PenFavoriteMeal(name: "  Min  frokost ", grams: 30, kind: .normal,
                                       food: food, draftThumbnail: thumbnail)
        XCTAssertTrue(vm.useScannedFood(favorite, original: nil))
        vm.insulinToLogText = "0"
        vm.requestLog()
        let cancelled = try XCTUnwrap(vm.confirmationDraft?.operation.mealUUID)
        vm.cancelLogConfirmation()
        XCTAssertNil(store.thumbnail(for: cancelled))
        XCTAssertTrue(try store.allMetadata().isEmpty)
        vm.carbohydratesText = "32"
        vm.requestLog()
        let logged = try XCTUnwrap(vm.confirmationDraft?.operation.mealUUID)
        let result = await vm.confirmLog()
        XCTAssertTrue(result)
        let reopened = MealPlanMetadataStore(directory: directory)
        let metadata = try XCTUnwrap(reopened.metadata(for: logged))
        XCTAssertEqual(metadata.mealName, "Min frokost")
        XCTAssertEqual(metadata.lastStoredMealGrams, 32)
        XCTAssertEqual(reopened.thumbnail(for: logged), thumbnail)
        XCTAssertNil(metadata.bolusUUID)
        let library = PenFavoriteMealStore(defaults: defaults)
        let saved = try XCTUnwrap(library.meals().first)
        XCTAssertNil(saved.draftThumbnail)
        try library.delete(id: saved.id)
        XCTAssertEqual(metadata.resolvedName(in: try library.meals()), "Min frokost")
        try reopened.remove(uuid: logged)
        XCTAssertNil(reopened.thumbnail(for: logged))
    }

    func testRepeatPreservesIdentityActualPortionAndManualInsulinWithoutLoggingPriorDose() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "MealRepeat." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        let now = Date()
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: now.addingTimeInterval(-8 * 86400),
            insulinSourceBundleID: "synthetic.insulin", carbohydrateSourceBundleID: "synthetic.carbs"),
            defaults: defaults))
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: now))
        let store = MealPlanMetadataStore(directory: directory)
        let original = TreatmentEntry(date: yesterday, value: 40, treatmentType: .Carbs, nightscoutEventType: nil,
            enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
        let uuid = UUID().uuidString
        original.localTreatmentUUID = uuid
        original.mealKindRaw = TreatmentMealKind.slow.rawValue
        original.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.slow.durationMinutes)
        original.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        XCTAssertTrue(core.saveChangesSynchronously())
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: store, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
            mealShortcutDefaults: defaults, mealShortcutTherapyManager: manager)
        defer { vm.stop() }
        vm.refreshYesterdayMeal(now: now)
        XCTAssertTrue(vm.useYesterdayMeal(now: now))
        XCTAssertTrue(vm.splitRequested)
        vm.isPlannedMeal = true
        vm.insulinToLogText = "1,5"
        vm.clearMealSelection()
        XCTAssertFalse(vm.isPlannedMeal)
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        let history = TreatmentsViewModel(coreDataManager: core, therapyMetricsManager: manager, reconcileReminders: {})
        let row = TreatmentSnapshot(treatmentEntry: original)
        XCTAssertTrue(history.nameMeal(row, name: "Rugbrød med ost", store: store))
        XCTAssertFalse(original.hasChanges)
        XCTAssertNil(try store.metadata(for: uuid)?.pizzaReminderAt)
        XCTAssertFalse(vm.useYesterdayMeal(now: now), "Do not replace an outdated suggestion on tap")
        XCTAssertTrue(vm.useYesterdayMeal(now: now))
        XCTAssertEqual(vm.currentMealName, "Rugbrød med ost")
        XCTAssertTrue(vm.splitRequested, "Giving an older meal a name must not change its split default")
        vm.clearMealSelection()
        let favorite = PenFavoriteMeal(name: "Min aftensmad", grams: 72, kind: .slow)
        let other = PenFavoriteMeal(name: "Samme gram", grams: 40, kind: .slow)
        let library = PenFavoriteMealStore(defaults: defaults)
        try library.save(other)
        try library.save(favorite)
        try store.replace(.init(mealUUID: uuid, bolusUUID: UUID().uuidString,
            loggedAt: yesterday, plannedAt: nil, grams: 40, pizzaSettings: nil,
            mealKind: .slow, favoriteID: favorite.id))
        vm.refreshYesterdayMeal(now: now, force: true)
        XCTAssertEqual(vm.yesterdayMeal?.mealName, favorite.name)
        let recent = try XCTUnwrap(vm.recentLibraryMeals(now: now).first)
        XCTAssertEqual(recent.favoriteID, favorite.id)
        XCTAssertEqual(recent.date, yesterday)
        XCTAssertEqual(recent.grams, 40)
        XCTAssertTrue(vm.useRecentLibraryMeal(recent, now: now))
        XCTAssertEqual(vm.carbohydratesText, "40")
        vm.clearMealSelection()
        var stale = recent
        stale.mealName = "Et tidligere navn"
        XCTAssertFalse(vm.useRecentLibraryMeal(stale, now: now))
        XCTAssertEqual(vm.carbohydratesText, "")
        vm.insulinToLogText = "1,5"
        XCTAssertTrue(vm.useYesterdayMeal(now: now))
        XCTAssertEqual(vm.insulinToLogText, "1,5")
        XCTAssertEqual(vm.carbohydratesText, "40")
        XCTAssertFalse(vm.splitRequested)
        XCTAssertEqual(vm.currentFavoriteID, favorite.id)
        vm.insulinToLogText = "0"
        vm.carbohydratesText = "32"
        vm.requestLog()
        let id = try XCTUnwrap(vm.confirmationDraft?.operation.mealUUID)
        XCTAssertNotEqual(id, uuid)
        let success = await vm.confirmLog()
        XCTAssertTrue(success)
        let plan = try XCTUnwrap(store.metadata(for: id))
        XCTAssertEqual(plan.favoriteID, favorite.id)
        XCTAssertEqual(plan.mealName, favorite.name)
        XCTAssertEqual(plan.lastStoredMealGrams, 32)
        XCTAssertNil(plan.bolusUUID)
        XCTAssertNil(vm.currentMealName)
        XCTAssertEqual(try store.metadata(for: uuid)?.lastStoredMealGrams, 40)
        XCTAssertEqual(try library.meals().last?.grams, 72)
    }

    func testReadyPortionOnlySkipsSecondReviewForExactStandardAndEmptyMeal() throws {
        let food = FoodPortion(parts: [
            .init(name: "Vare", basis: .init(carbs: 20, amount: 100, unit: .g), quantity: 75)
        ])
        var meal = PenFavoriteMeal(name: "Frokost", grams: 15, kind: .slow, food: food, splitPreference: false)
        let draft = try XCTUnwrap(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
        XCTAssertEqual(draft.id, meal.id)
        XCTAssertEqual(draft.grams, meal.grams)
        XCTAssertEqual(draft.kind, .slow)
        XCTAssertEqual(draft.splitPreference, false)
        XCTAssertEqual(draft.food?.parts, food.parts)
        XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: "30"))
        meal.grams = 17
        XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
        meal.food?.correctedGrams = 17
        XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
        meal.food = nil
        XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
    }

    func testLibraryListsEachSavedPortionOnceAndKeepsPinnedAndOlderFavoritesAvailable() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let saved = (1...7).map { PenFavoriteMeal(name: "Ret \($0)", grams: Double($0), kind: .normal) }
        let pinned = PenFavoriteMeal(name: "Fastgjort", grams: 12, kind: .normal, pinned: true)
        let hidden = PenFavoriteMeal(name: "Fjernet fra overblik", grams: 9, kind: .normal, pinned: false)
        func serving(_ meal: PenFavoriteMeal) -> YesterdayMealShortcut {
            let entry = TreatmentEntry(date: .now, value: 18, treatmentType: .Carbs, nightscoutEventType: nil,
                enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
            return YesterdayMealShortcut(objectID: entry.objectID, originalMealUUID: nil, date: .now, grams: 18,
                kind: .normal, originalDurationMinutes: 240, mealName: meal.name, favoriteID: meal.id)
        }
        let library = FoodLibrary(meals: saved + [pinned, hidden],
            recent: [serving(saved[1]), serving(pinned), serving(saved[1]), serving(hidden), serving(saved[3])])
        let overview = library.favorites(in: .frequent, query: "")
        XCTAssertEqual(Array(overview.prefix(3)), [pinned, saved[1], saved[3]])
        XCTAssertEqual(overview.count, saved.count + 1)
        XCTAssertEqual(Set(overview), Set(saved + [pinned]))
        XCTAssertEqual(library.favorites(in: .frequent, query: "fjernet"), [hidden])
    }

    func testLibrarySearchSeparatesHistoryFromSavedPortionsAndDoesNotRepeatYesterday() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        func serving(_ uuid: String?, _ name: String?) -> YesterdayMealShortcut {
            let entry = TreatmentEntry(date: .now, value: 8, treatmentType: .Carbs, nightscoutEventType: nil,
                enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
            return YesterdayMealShortcut(objectID: entry.objectID, originalMealUUID: uuid, date: .now,
                grams: 8, kind: .normal, originalDurationMinutes: 240, mealName: name)
        }
        let id = UUID().uuidString
        let yesterday = serving(id, "Skyr")
        let unnamed = serving(nil, nil)
        var breakfast = serving(nil, "Morgenmad")
        breakfast.food = FoodPortion(parts: [
            .init(name: "Blåbær", basis: .init(carbs: 8, amount: 100, unit: .g), quantity: 100)
        ])
        let library = FoodLibrary(meals: [], recent: [yesterday, serving(id, "Skyr"), unnamed, breakfast, breakfast])
        XCTAssertEqual(library.recentPortions(in: .frequent, query: "", excluding: yesterday), [unnamed, breakfast])
        XCTAssertEqual(library.recentPortions(in: .products, query: "blaabaer", excluding: nil), [breakfast])
        XCTAssertEqual(library.recentPortions(in: .recipes, query: "skyr", excluding: nil), [yesterday])
        XCTAssertTrue(library.recentPortions(in: .products, query: "", excluding: nil).isEmpty)
    }

    func testNewFoodFromSearchUsesOnlyNameUntilQuantityAndCarbsAreEntered() throws {
        let draft = FoodLibraryDraft.manual("  Min   vaniljeskyr ")
        var review = try XCTUnwrap(draft.review)
        XCTAssertEqual(review.lines.count, 1)
        XCTAssertEqual(review.lines[0].name, "Min vaniljeskyr")
        XCTAssertEqual(review.lines[0].per, "100")
        XCTAssertEqual(review.lines[0].unit, .g)
        XCTAssertTrue(review.lines[0].quantity.isEmpty)
        XCTAssertTrue(review.lines[0].carbs.isEmpty)
        XCTAssertNil(review.reviewedMeal())
        review.lines[0].carbs = "4,0"
        XCTAssertNil(review.reviewedMeal())
        review.lines[0].quantity = "200"
        XCTAssertEqual(review.reviewedMeal()?.grams, 8)
        let berries = try XCTUnwrap(FoodReference.lookup("blåbær"))
        let ingredient = FoodLibraryDraft.ingredient(FoodLine(ingredient: berries))
        XCTAssertNil(ingredient.review?.reviewedMeal())
        XCTAssertEqual(ingredient.review?.lines.first?.quantity, "")
        review.addIngredient(try XCTUnwrap(ingredient.review?.lines.first))
        XCTAssertNil(review.reviewedMeal())
        review.lines[1].quantity = "21"
        let meal = try XCTUnwrap(review.reviewedMeal())
        XCTAssertEqual(meal.food?.parts.map(\.quantity), [200, 21])
        XCTAssertEqual(meal.grams, ((800 + 21 * berries.carbsPer100g).rounded()) / 100)
    }

    func testFavoriteOnlyShowsRetainedPhotoForSameProductAndServing() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entry = TreatmentEntry(date: .now, value: 8, treatmentType: .Carbs, nightscoutEventType: nil,
            enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
        let food = FoodPortion(barcode: "4006381333931", parts: [
            .init(name: "Skyr", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 200)
        ])
        let favorite = PenFavoriteMeal(name: "Skyr", grams: 8, kind: .normal, food: food)
        let photo = Data([1, 2, 3])
        var meal = YesterdayMealShortcut(objectID: entry.objectID, originalMealUUID: nil,
            date: .now, grams: 8, kind: .normal, originalDurationMinutes: 240,
            mealName: favorite.name, favoriteID: favorite.id, thumbnail: photo, food: food)
        let library = FoodLibrary(meals: [favorite], recent: [])
        XCTAssertEqual(library.thumbnail(for: favorite, yesterday: meal), photo)
        XCTAssertEqual(FoodLibrary(meals: [favorite], recent: [meal]).thumbnail(for: favorite), photo)
        meal.thumbnail = nil
        XCTAssertNil(library.thumbnail(for: favorite, yesterday: meal))
        meal.thumbnail = photo
        meal.favoriteID = UUID()
        XCTAssertNil(library.thumbnail(for: favorite, yesterday: meal))
        meal.favoriteID = favorite.id
        meal.food?.barcode = nil
        XCTAssertNil(library.thumbnail(for: favorite, yesterday: meal))
        meal.food = food
        meal.food?.parts[0].quantity = 120
        XCTAssertNil(library.thumbnail(for: favorite, yesterday: meal))
        XCTAssertNil(favorite.draftThumbnail)
    }

    func testSavedMealLabelFitsCompactWidthsWithAccessibleType() throws {
        let food = FoodPortion(parts: [
            .init(name: "Vaniljeskyr", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 200),
            .init(name: "Blåbær", basis: .init(carbs: 9, amount: 100, unit: .g), quantity: 21)
        ])
        let meal = PenFavoriteMeal(name: "Vaniljeskyr med blåbær", grams: try XCTUnwrap(food.calculatedGrams),
                                   kind: .normal, food: food)
        XCTAssertEqual(meal.portionSummary, "200 g Vaniljeskyr · 21 g Blåbær")
        for size in [DynamicTypeSize.large, .accessibility2] {
            let width: CGFloat = size.isAccessibilitySize ? 248 : 188
            let view = SavedMealLabel(meal: meal, thumbnail: nil, splitEnabled: false).frame(width: width)
                .background(Color(.secondarySystemGroupedBackground))
                .environment(\.dynamicTypeSize, size).environment(\.colorScheme, size.isAccessibilitySize ? .dark : .light)
            let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
            XCTAssertGreaterThanOrEqual(image.size.height, 48)
            XCTAssertLessThanOrEqual(image.size.width, width + 1)
            let attachment = XCTAttachment(image: image)
            attachment.name = "SavedMeal-\(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testRepeatRowAdaptsToNarrowAndAccessibleSizes() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entry = TreatmentEntry(date: .now, value: 40, treatmentType: .Carbs, nightscoutEventType: nil,
            enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
        let meal = YesterdayMealShortcut(objectID: entry.objectID, originalMealUUID: nil,
            date: .now, grams: 40, kind: .normal, originalDurationMinutes: 240,
            mealName: "Rugbrød med ost og agurk")
        for width in [CGFloat(254), 346] {
            for size in [DynamicTypeSize.large, .accessibility2] {
                let view = MealRepeatRow(meal: meal).frame(width: width).padding(16)
                    .background(Color(.secondarySystemGroupedBackground))
                    .environment(\.dynamicTypeSize, size).environment(\.colorScheme, width < 300 ? .light : .dark)
                let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
                XCTAssertGreaterThanOrEqual(image.size.height, 76)
                XCTAssertLessThanOrEqual(image.size.width, width + 33)
                let attachment = XCTAttachment(image: image)
                attachment.name = "RepeatMeal-\(Int(width))-\(size)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func testFavoriteSplitMigratesByMealTypeAndPersistsOnlyWhenLogged() async throws {
        let suite = "MealSplit.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let master = UserDefaults.standard.object(forKey: PizzaSplitSettings.enabledKey)
        UserDefaults.standard.set(true, forKey: PizzaSplitSettings.enabledKey)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            UserDefaults.standard.set(master, forKey: PizzaSplitSettings.enabledKey)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let metadata = MealPlanMetadataStore(directory: directory)
        let store = PenFavoriteMealStore(defaults: defaults)
        let id = UUID()
        let legacy = [["id": id.uuidString, "name": "Pizza", "grams": 45, "kind": "slow"]] as [[String: Any]]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "penDose.favoriteMeals.v1")
        let favorite = try XCTUnwrap(store.meals().first)
        let vm = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: .init(directory: directory),
            metadataStore: metadata, sourceReadyOverride: { true }, mealShortcutDefaults: defaults)
        defer { vm.stop() }
        XCTAssertFalse(vm.showsSplitChoice)
        vm.mealKind = .slow
        XCTAssertTrue(vm.showsSplitChoice)
        XCTAssertFalse(vm.splitRequested, "A new slow meal does not implicitly opt into the pizza flow")
        XCTAssertTrue(vm.useFavoriteMeal(favorite))
        XCTAssertTrue(vm.splitRequested, "The old favorite keeps its prior pizza choice")
        vm.insulinToLogText = "0"
        vm.chooseMealSplit(false)
        XCTAssertEqual(vm.insulinToLogText, "0")
        XCTAssertFalse(vm.requestLog())
        let draft = try XCTUnwrap(vm.confirmationDraft)
        XCTAssertFalse(draft.pizzaSettings.isEnabled)
        XCTAssertEqual(draft.mealKind.durationMinutes, 300)
        vm.cancelLogConfirmation()
        XCTAssertTrue(try XCTUnwrap(store.meals().first).prefersMealSplit)
        XCTAssertTrue(try metadata.allMetadata().isEmpty)

        XCTAssertFalse(vm.requestLog())
        let mealID = try XCTUnwrap(vm.confirmationDraft?.operation.mealUUID)
        let saved = await vm.confirmLog()
        XCTAssertTrue(saved)
        let reopened = PenFavoriteMealStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let edited = try XCTUnwrap(reopened.meals().first)
        XCTAssertEqual(edited.id, id)
        XCTAssertEqual(edited.kind, .slow)
        XCTAssertEqual(edited.splitPreference, false)
        XCTAssertTrue(vm.useFavoriteMeal(edited))
        XCTAssertFalse(vm.splitRequested)
        let logged = try XCTUnwrap(metadata.metadata(for: mealID))
        XCTAssertEqual(logged.pizzaReminderEligible, false)
        XCTAssertNil(logged.pizzaReminderAt)
        XCTAssertNil(logged.bolusUUID)
        XCTAssertEqual(logged.lastStoredMealGrams, 45)
        vm.chooseMealSplit(true)
        vm.insulinToLogText = "0"
        XCTAssertFalse(vm.requestLog())
        XCTAssertTrue(try XCTUnwrap(vm.confirmationDraft).pizzaSettings.isEnabled)
        vm.cancelLogConfirmation()
        UserDefaults.standard.set(false, forKey: PizzaSplitSettings.enabledKey)
        XCTAssertFalse(vm.showsSplitChoice)
        XCTAssertFalse(vm.requestLog())
        XCTAssertFalse(try XCTUnwrap(vm.confirmationDraft).pizzaSettings.isEnabled)
    }

    func testPhotoReviewGuidesFirstMissingIngredientThenPeeledWeight() throws {
        var fruit = FoodPlateItem(name: "Mandarin")
        fruit.applyPhotoPortion(grams: 120, partialFruit: true)
        var draft = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Rugbrød med frø og kerner", estimatedGrams: 65),
            .init(name: "Vælg madvare", alternativeNames: ["Appelsin, rå", "Æble, råt"]),
            fruit
        ])
        let first = try XCTUnwrap(draft.pendingPhotoInput)
        XCTAssertEqual(first.id, draft.lines[1].id)
        XCTAssertEqual(first.photoInputTitle, "Vælg madvare")
        XCTAssertNil(draft.reviewedMeal())
        draft.replaceFood(lineID: first.id, with: try XCTUnwrap(FoodReference.lookup("Æble, råt")))
        draft.lines[1].quantity = "130"
        XCTAssertEqual(draft.pendingPhotoInput?.id, draft.lines[2].id)
        XCTAssertEqual(draft.pendingPhotoInput?.photoInputTitle, "Angiv vægt uden skræl")
        XCTAssertNil(draft.reviewedMeal())
        draft.lines[2].quantity = "27"
        XCTAssertNil(draft.pendingPhotoInput)
        XCTAssertEqual(draft.reviewedMeal()?.food?.parts.map(\.quantity), [65, 130, 27])

        let packaged = FoodReview(label: .init(basis: .init(carbs: 10, amount: 100, unit: .g)), meals: [])
        XCTAssertNil(packaged.pendingPhotoInput)
        XCTAssertNil(packaged.reviewedMeal())
    }

    func testFavoriteMealPersistsEditsAndDeletionAcrossStoreInstances() throws {
        let suite = "PenFavoriteMealTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var meal = PenFavoriteMeal(name: "Morgenmad", grams: 32.5, kind: .normal)
        let other = PenFavoriteMeal(name: "Pizza", grams: 60, kind: .slow)
        try store.save(meal)
        try store.save(other)

        let reopened = PenFavoriteMealStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(try reopened.meals(), [meal, other])
        meal.name = "Lille morgenmad"
        meal.grams = 20
        meal.kind = .fast
        try reopened.save(meal)
        XCTAssertEqual(try store.meals(), [meal, other])
        let data = try JSONEncoder().encode(meal)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["id", "name", "grams", "kind"])
        try store.delete(id: meal.id)
        XCTAssertEqual(try reopened.meals(), [other])
    }

    func testFavoritePreservesPortionPrecisionWhenReopeningOrApplying() {
        for grams in [0.00000000000000000001, 0.125, 17.5, 499.1234567890123, 500] {
            let meal = PenFavoriteMeal(name: "Portion", grams: grams, kind: .normal)
            XCTAssertTrue(meal.isValid)
            XCTAssertEqual(Double(meal.gramsInput.replacingOccurrences(of: ",", with: ".")), grams)
        }
    }

    func testInvalidFavoriteDoesNotReplaceFoodOrPersist() throws {
        let suite = "PenFavoriteMealTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let model = PenDoseCalculatorViewModel(coreDataManager: CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName))
        defer { model.stop() }
        let valid = PenFavoriteMeal(name: "Frugt", grams: 17.5, kind: .fast)
        try store.save(valid)
        model.insulinToLogText = "1,5"
        XCTAssertTrue(model.useFavoriteMeal(valid))
        XCTAssertEqual(model.carbohydratesText, "17,5")
        XCTAssertEqual(model.mealKind, .fast)
        XCTAssertEqual(model.insulinToLogText, "1,5")
        model.carbohydratesText = "15"
        XCTAssertEqual(try store.meals().first?.grams, 17.5)
        for grams in [0, -1, 501, Double.nan] {
            var invalid = valid
            invalid.grams = grams
            XCTAssertFalse(model.useFavoriteMeal(invalid))
            XCTAssertThrowsError(try store.save(invalid))
        }
        let unnamed = PenFavoriteMeal(name: " \n ", grams: 10, kind: .normal)
        XCTAssertThrowsError(try store.save(unnamed))
        XCTAssertEqual(try store.meals(), [valid])
        XCTAssertEqual(model.carbohydratesText, "15")
    }

    func testRenamingOrDeletingSelectedFavoritePreservesReviewedDraft() {
        let model = PenDoseCalculatorViewModel(coreDataManager: CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName))
        defer { model.stop() }
        var pizza = PenFavoriteMeal(name: "Pizza", grams: 60, kind: .slow)
        let bread = PenFavoriteMeal(name: "Brød", grams: 30, kind: .normal)
        XCTAssertTrue(model.useFavoriteMeal(pizza))
        model.carbohydratesText = "45"
        model.insulinToLogText = "1"

        pizza.name = "Min pizza"
        pizza.kind = .normal
        pizza.grams = 90
        model.favoritesDidChange([bread, pizza])
        XCTAssertEqual(model.selectedFavorite?.name, "Min pizza")
        XCTAssertEqual(model.selectedFavorite?.id, pizza.id)
        XCTAssertEqual(model.carbohydratesText, "45")
        XCTAssertEqual(model.mealKind, .slow)
        XCTAssertEqual(model.insulinToLogText, "1")

        model.favoritesDidChange([bread])
        XCTAssertNil(model.selectedFavorite)
        XCTAssertEqual(model.carbohydratesText, "45")
        XCTAssertEqual(model.insulinToLogText, "1")
    }

    func testFavoriteSelectionIsOnlyRecordedAtLogWithTheReviewedPortion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let journal = PenDoseLogJournal(directory: directory)
        let favorite = PenFavoriteMeal(name: "Pizza", grams: 60, kind: .slow)
        let other = PenFavoriteMeal(name: "Brød", grams: 45, kind: .normal)
        let model = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: journal,
            metadataStore: store, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true })
        defer { model.stop() }
        func latest(_ id: UUID) throws -> String? {
            try MealPlanReminderCoordinator.latestFavoriteMeal(favoriteID: id, coreDataManager: core, store: store)
        }

        XCTAssertNil(model.selectedFavorite)
        XCTAssertTrue(model.useFavoriteMeal(other))
        XCTAssertEqual(model.selectedFavorite?.name, "Brød")
        XCTAssertTrue(model.useFavoriteMeal(favorite))
        model.carbohydratesText = "45"
        model.insulinToLogText = "0"
        XCTAssertFalse(model.requestLog())
        XCTAssertEqual(model.confirmationDraft?.favoriteID, favorite.id)
        model.cancelLogConfirmation()
        XCTAssertEqual(model.selectedFavorite, favorite)
        XCTAssertTrue(try store.allMetadata().isEmpty)
        XCTAssertNil(try latest(favorite.id))
        XCTAssertFalse(model.requestLog())
        let mealID = try XCTUnwrap(model.confirmationDraft?.operation.mealUUID)
        let saved = await model.confirmLog()
        XCTAssertTrue(saved)
        XCTAssertNil(model.selectedFavorite)
        XCTAssertEqual(try latest(favorite.id), mealID)
        XCTAssertNil(try latest(other.id))
        XCTAssertEqual(try store.metadata(for: mealID)?.lastStoredMealGrams, 45)
        let rows = try MealPlanReminderCoordinator.storedTreatments(coreDataManager: core, uuids: [mealID])
        XCTAssertEqual(rows.map(\.value), [45])
        let reopened = MealPlanMetadataStore(directory: directory)
        XCTAssertEqual(try MealPlanReminderCoordinator.latestFavoriteMeal(favoriteID: favorite.id,
            coreDataManager: core, store: reopened), mealID)
    }

    func testFavoriteHistoryExcludesOrphansPlansDeletedMealsAndOtherMealsWithIdenticalGrams() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let store = MealPlanMetadataStore(directory: directory)
        let journal = PenDoseLogJournal(directory: directory)
        let id = UUID()
        let older = PenDoseLogOperation()
        let plan = PenDoseLogOperation()
        let now = Date()
        func latest() throws -> String? {
            try MealPlanReminderCoordinator.latestFavoriteMeal(favoriteID: id, coreDataManager: core, store: store)
        }
        func log(_ operation: PenDoseLogOperation, at date: Date, eatingAt: Date? = nil, favorite: UUID?) throws {
            _ = try PenDoseTreatmentLogger.log(coreDataManager: core, insulinUnits: 0,
                carbohydrateGrams: 20, mealKind: .normal, plannedDate: eatingAt, operation: operation,
                now: date, journal: journal, favoriteID: favorite, metadataStore: store).get()
        }
        let firstDate = now.addingTimeInterval(-3600)
        try log(older, at: firstDate, favorite: id)
        try log(older, at: firstDate, favorite: id)
        try log(.init(), at: now.addingTimeInterval(-90), favorite: UUID())
        try log(.init(), at: now.addingTimeInterval(-60), favorite: nil)
        try store.stage(MealPlanMetadata(mealUUID: UUID().uuidString, bolusUUID: nil,
            loggedAt: now, plannedAt: nil, grams: 20, pizzaSettings: nil, mealKind: .normal, favoriteID: id))
        try log(plan, at: now, eatingAt: now.addingTimeInterval(300), favorite: id)
        XCTAssertEqual(try latest(), older.mealUUID)
        XCTAssertEqual(try store.allMetadata().filter { $0.mealUUID == older.mealUUID }.count, 1)

        let row = try XCTUnwrap(TreatmentEntryAccessor(coreDataManager: core)
            .getTreatments(localUUIDs: [plan.mealUUID]).first)
        let editor = TreatmentEditorViewModel(coreDataManager: core, treatmentToEdit: row,
            localSaveJournal: journal, mealMetadataStore: store)
        XCTAssertTrue(editor.confirmPlannedMealNow())
        XCTAssertEqual(try latest(), plan.mealUUID)
        let editing = TreatmentEditorViewModel(coreDataManager: core, treatmentToEdit: row,
            localSaveJournal: journal, mealMetadataStore: store)
        editing.enteredValue = "22"
        XCTAssertTrue(editing.saveTreatment())
        XCTAssertEqual(try store.metadata(for: plan.mealUUID)?.favoriteID, id)
        XCTAssertEqual(try store.metadata(for: plan.mealUUID)?.lastStoredMealGrams, 22)
        row.treatmentdeleted = true
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertEqual(try latest(), older.mealUUID)
    }
}
