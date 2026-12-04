import XCTest
@testable import xdrip

@MainActor final class PenFavoriteMealTests: XCTestCase {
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
}
