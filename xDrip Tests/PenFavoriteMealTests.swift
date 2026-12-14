import XCTest
@testable import xdrip

@MainActor final class PenFavoriteMealTests: XCTestCase {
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
