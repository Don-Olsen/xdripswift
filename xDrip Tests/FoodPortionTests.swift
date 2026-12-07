import XCTest
import SwiftUI
@testable import xdrip

@MainActor final class FoodPortionTests: XCTestCase {
    private let bottle = FoodLabelRead(barcode: "4006381333931",
        basis: .init(carbs: 8.5, amount: 100, unit: .ml),
        evidence: "Pr. 100 ml · Pr. portion\nKulhydrat 8,5 g · 21,25 g", packageAmount: 500)

    func testKnownBarcodeRestoresPortionWithoutConfusingSimilarProducts() throws {
        var review = FoodReview(label: bottle, meals: [])
        XCTAssertNil(review.portion)
        review.lines[0].quantity = "250"
        review.title = "Frugtdrik"
        let first = try XCTUnwrap(review.reviewedMeal())
        XCTAssertEqual(first.grams, 21.25)
        let saved = FoodReview(label: .init(barcode: bottle.barcode), meals: [first])
        XCTAssertEqual(saved.lines.first?.quantity, "250")
        XCTAssertEqual(saved.original?.id, first.id)
        var other = bottle
        other.barcode = "5901234123457"
        let different = FoodReview(label: other, meals: [first])
        XCTAssertNil(different.original)
        XCTAssertNil(different.portion)
        other.barcode = bottle.barcode
        other.basis?.carbs = 2
        var conflict = FoodReview(label: other, meals: [first])
        XCTAssertNil(conflict.reviewedMeal())
        conflict.useLabel()
        XCTAssertNil(conflict.portion)
        conflict.lines[0].quantity = "250"
        XCTAssertEqual(conflict.portion?.calculatedGrams, 5)
        XCTAssertNil(FoodPortion.product(bottle.barcode, in: [first, first]))
    }

    func testUnknownComponentCannotBeCountedAsZeroAndQuantityCanBeCorrected() throws {
        var review = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Kartoffel", count: 3, matchedName: nil),
            .init(name: "Sovs", count: nil, matchedName: nil)])
        review.lines[0].carbs = "12"
        XCTAssertNil(review.portion)
        review.lines[1].quantity = "1"
        review.lines[1].carbs = "6,5"
        XCTAssertEqual(review.portion?.calculatedGrams, 42.5)
        review.lines[0].quantity = "2"
        let meal = try XCTUnwrap(review.reviewedMeal())
        XCTAssertEqual(meal.grams, 30.5)
        XCTAssertEqual(meal.food?.parts.last?.basis.carbs, 6.5)
        XCTAssertEqual(meal.kind, .normal)
        for invalid in ["", "-1", "1,2,3", "2e2", "nan", "1,", "0"] {
            review.lines[0].quantity = invalid
            XCTAssertNil(review.portion)
        }
        var manual = FoodReview(label: .init(), meals: [meal])
        XCTAssertNil(manual.portion)
        manual.restore(meal)
        XCTAssertEqual(manual.portion, meal.food)
    }

    func testHomeScanIsOnlyAReviewedDraftUntilOpeningTheCalculatorAndNeverAddsFoodToAReminder() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = PenDoseLogJournal(directory: folder)
        let metadata = MealPlanMetadataStore(directory: folder)
        let calculator = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: journal,
            metadataStore: metadata, profileProvider: { .prefilledUnconfirmed }, automaticallyFillMealDose: true)
        var review = FoodReview(label: bottle, meals: [])
        review.lines[0].quantity = "250"
        let meal = try XCTUnwrap(review.reviewedMeal())
        XCTAssertTrue(calculator.useScannedFood(meal, original: nil))
        XCTAssertFalse(calculator.isCalculating)
        calculator.start()
        defer { calculator.stop() }
        XCTAssertTrue(calculator.isCalculating)
        XCTAssertEqual(calculator.carbohydratesText, "21,25")
        XCTAssertEqual(calculator.mealKind, .normal)
        XCTAssertNil(calculator.confirmationDraft)
        XCTAssertTrue(try metadata.allMetadata().isEmpty)

        let reminder = PenDoseCalculatorViewModel(coreDataManager: core, reminderMealUUID: UUID().uuidString,
            logJournal: journal, metadataStore: metadata)
        XCTAssertFalse(reminder.useScannedFood(meal, original: nil))
        XCTAssertTrue(reminder.carbohydratesText.isEmpty)
    }

    func testCancelledScanNeverSavesAndLoggedPortionIsRecalledAfterReopening() async throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: id)
        }
        let store = PenFavoriteMealStore(defaults: defaults)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let metadata = MealPlanMetadataStore(directory: folder)
        let model = PenDoseCalculatorViewModel(coreDataManager: core, logJournal: PenDoseLogJournal(directory: folder),
            metadataStore: metadata, profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true },
            mealShortcutDefaults: defaults)
        defer { model.stop() }
        var review = FoodReview(label: bottle, meals: [])
        review.lines[0].quantity = "250"
        let meal = try XCTUnwrap(review.reviewedMeal())
        model.insulinToLogText = "1,5"
        XCTAssertTrue(model.useScannedFood(meal, original: nil))
        XCTAssertEqual(model.insulinToLogText, "1,5")
        XCTAssertEqual(model.carbohydratesText, "21,25")
        model.insulinToLogText = "0"
        XCTAssertFalse(model.requestLog())
        model.cancelLogConfirmation()
        XCTAssertTrue(try store.meals().isEmpty)
        XCTAssertTrue(try metadata.allMetadata().isEmpty)
        model.carbohydratesText = "19"
        XCTAssertFalse(model.requestLog())
        let uuid = try XCTUnwrap(model.confirmationDraft?.operation.mealUUID)
        let logged = await model.confirmLog()
        XCTAssertTrue(logged)
        let reopened = PenFavoriteMealStore(defaults: try XCTUnwrap(UserDefaults(suiteName: id)))
        let meals = try reopened.meals()
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(meals.first?.food?.correctedGrams, 19)
        XCTAssertEqual(meals.first?.id, meal.id)
        XCTAssertEqual(try metadata.metadata(for: uuid)?.lastStoredMealGrams, 19)
        let saved = try XCTUnwrap(meals.first)
        var next = FoodReview(label: .init(barcode: bottle.barcode), meals: meals)
        XCTAssertNil(next.reviewedMeal())
        XCTAssertEqual(next.missingInputTitle, "Vælg total")
        next.useCorrection = true
        XCTAssertEqual(next.reviewedMeal()?.grams, 19)
        next.useCorrection = false
        XCTAssertEqual(next.reviewedMeal()?.grams, 21.25)
        try store.delete(id: saved.id)
        try store.rememberFood(meal, original: saved, loggedGrams: 20, loggedKind: .normal)
        XCTAssertTrue(try store.meals().isEmpty)
    }

    func testOldFavoriteKeepsIDAndDefaultAndNeverGetsInsulinOrImage() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let json = #"[{"id":"36E505AD-E291-41B4-B65A-13735C8F9169","name":"Brød","grams":30,"kind":"normal"}]"#
        defaults.set(Data(json.utf8), forKey: "penDose.favoriteMeals.v1")
        let old = try XCTUnwrap(store.meals().first)
        var review = FoodReview(label: .init(), meals: [old])
        review.restore(old)
        review.lines[0].quantity = "0,5"
        let meal = try XCTUnwrap(review.reviewedMeal())
        try store.rememberFood(meal, original: old, loggedGrams: meal.grams, loggedKind: .normal)
        let saved = try XCTUnwrap(store.meals().first)
        XCTAssertEqual(saved.id, old.id)
        XCTAssertEqual(saved.grams, 30)
        XCTAssertEqual(saved.food?.calculatedGrams, 15)
        let encoded = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        for key in ["insulin", "photo", "image", "evidence"] { XCTAssertFalse(encoded.contains(key)) }
    }
    func testAPlateMatchesItsComponentsAsASetAndCannotInheritSplitFromAnUnrelatedIngredient() throws {
        let bread = PenFavoriteMeal(name: "Brød", grams: 20, kind: .slow)
        let components = [FoodPlateItem(name: "Brød", count: 2, matchedName: "Brød"),
                          FoodPlateItem(name: "Smør", count: 1, matchedName: nil)]
        var first = FoodReview(label: .init(), meals: [bread], items: components)
        XCTAssertTrue(first.suggestions.isEmpty)
        first.lines[0].carbs = "15"
        first.lines[1].carbs = "0"
        let complete = try XCTUnwrap(first.reviewedMeal())
        XCTAssertEqual(complete.kind, .normal)
        let saved = FoodReview(label: .init(), meals: [bread, complete], items: components.reversed())
        XCTAssertEqual(saved.suggestions, [complete.id])
        XCTAssertNil(saved.portion)
        var checked = saved
        checked.restore(bread)
        XCTAssertEqual(checked.reviewedMeal()?.kind, .slow)
    }

    func testPiecesBecomeOneEditableReferencePortionAndFractionsNeverCompound() throws {
        let pieces = FoodPlateItem(name: "Gulerødder", count: 5)
        var review = FoodReview(label: .init(), meals: [], items: [pieces], volumeML: 400)
        XCTAssertEqual(review.lines.first?.proposal?.source, .standard)
        XCTAssertEqual(review.lines.first?.quantity, "100")
        XCTAssertEqual(review.reviewedMeal()?.grams, 6.2)
        review.lines[0].chooseFraction(0.5)
        XCTAssertEqual(review.reviewedMeal()?.grams, 3.1)
        review.lines[0].chooseFraction(0.75)
        XCTAssertEqual(review.reviewedMeal()?.grams, 4.65)
        review.lines[0].chooseFraction(1)
        XCTAssertEqual(review.reviewedMeal()?.grams, 6.2)
        review.lines[0].editName("Gulerodskage")
        XCTAssertNil(review.reviewedMeal())
        XCTAssertNil(review.lines[0].proposal)
    }

    func testDepthRequiresSingleEligibleFoodAndDoesNotScaleByCount() throws {
        let carrot = FoodPlateItem(name: "rå gulerødder", count: 5, isolatedOnFlatSurface: true)
        let apple = FoodPlateItem(name: "Æble", count: 1, isolatedOnFlatSurface: true)
        let review = FoodReview(label: .init(), meals: [], items: [carrot], volumeML: 125)
        XCTAssertEqual(review.lines.first?.proposal?.source, .depth)
        XCTAssertEqual(review.lines.first?.quantity, "130")
        XCTAssertEqual(review.reviewedMeal()?.grams, 8.06)
        for volume in [nil, -10, .nan, .infinity, 20_000] as [Double?] {
            let draft = FoodReview(label: .init(), meals: [], items: [carrot], volumeML: volume)
            XCTAssertEqual(draft.lines.first?.proposal?.source, .standard)
        }
        let mixed = FoodReview(label: .init(), meals: [], items: [carrot, apple], volumeML: 125)
        XCTAssertTrue(mixed.lines.allSatisfy { $0.proposal?.source == .standard })
        XCTAssertEqual(mixed.reviewedMeal()?.grams, 17.5)
        let unknown = FoodReview(label: .init(), meals: [], items: [carrot, .init(name: "Sovs")], volumeML: 125)
        XCTAssertNil(unknown.reviewedMeal())
        let package = FoodReview(label: bottle, meals: [], items: [carrot], volumeML: 125)
        XCTAssertNil(package.lines.first?.proposal)
        XCTAssertNil(package.reviewedMeal())
    }

    func testPhotoRecallsOnlyOneVerifiedMatchingPlateAndKeepsEditedMealSeparate() throws {
        let carrot = FoodPlateItem(name: "Gulerodsstave", isolatedOnFlatSurface: true)
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var draft = FoodReview(label: .init(), meals: [], items: [carrot])
        draft.lines[0].quantity = "145"
        let meal = try XCTUnwrap(draft.reviewedMeal())
        XCTAssertTrue(try store.meals().isEmpty)
        try store.rememberFood(meal, original: nil, loggedGrams: meal.grams, loggedKind: .normal)
        let library = try PenFavoriteMealStore(defaults: defaults).meals()
        var again = FoodReview(label: .init(), meals: library, items: [.init(name: "Gulerødder")])
        XCTAssertEqual(again.lines[0].proposal?.source, .previous)
        XCTAssertEqual(again.lines[0].quantity, "145")
        XCTAssertEqual(again.reviewedMeal()?.id, meal.id)
        let fresh = FoodReview(label: .init(), meals: library, items: [carrot], volumeML: 125)
        XCTAssertEqual(fresh.lines[0].proposal?.source, .depth)
        XCTAssertEqual(fresh.lines[0].quantity, "130")
        again.title = "Min anden ret"
        XCTAssertNotEqual(try XCTUnwrap(again.reviewedMeal()).id, meal.id)
        var other = meal
        other.id = UUID()
        let ambiguous = FoodReview(label: .init(), meals: [meal, other], items: [carrot])
        XCTAssertNil(ambiguous.original)
        XCTAssertEqual(ambiguous.suggestions.count, 2)
        XCTAssertEqual(ambiguous.lines[0].proposal?.source, .standard)
    }

    func testPortionReviewOnSmallAndLargeTextScreens() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        var drink = FoodReview(label: bottle, meals: [])
        drink.lines[0].quantity = "250"
        drink.title = "Frugtdrik"
        var plate = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Kartofler", count: 2, matchedName: nil),
            .init(name: "Sovs", count: 1, matchedName: nil)])
        plate.lines[0].carbs = "12"
        plate.lines[1].carbs = "6"
        let remembered = try XCTUnwrap(plate.reviewedMeal())
        plate.restore(remembered)
        let carrots = FoodReview(label: .init(), meals: [], items: [.init(name: "Gulerødder", count: 5)])
        for (name, draft, size, text) in [("Etiket", drink, CGSize(width: 390, height: 844), DynamicTypeSize.large),
                                          ("Gulerødder", carrots, CGSize(width: 375, height: 812), .large),
                                          ("GulerødderStor", carrots, CGSize(width: 320, height: 690), .accessibility2),
                                          ("Tallerken", plate, CGSize(width: 375, height: 812), .large),
                                          ("Stor", drink, CGSize(width: 320, height: 690), .accessibility2)] {
            window.frame = CGRect(origin: .zero, size: size)
            let appeared = expectation(description: "Mounted " + name)
            let screen = FoodReviewView(review: draft, dishes: [], cancel: {}, retake: { _ in },
                select: { _, _ in XCTFail("A preview must never transfer automatically") })
                .environment(\.dynamicTypeSize, text)
                .environment(\.locale, Locale(identifier: "da_DK"))
                .onAppear { appeared.fulfill() }
            let host = UIHostingController(rootView: screen)
            host.overrideUserInterfaceStyle = .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            await fulfillment(of: [appeared], timeout: 4)
            try await Task.sleep(nanoseconds: 260_000_000)
            host.view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "MinMad-" + name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
