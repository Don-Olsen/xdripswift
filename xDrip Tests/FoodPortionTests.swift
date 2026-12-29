import XCTest
import SwiftUI
@testable import xdrip

@MainActor final class FoodPortionTests: XCTestCase {
    private let bottle = FoodLabelRead(barcode: "4006381333931",
        basis: .init(carbs: 8.5, amount: 100, unit: .ml),
        evidence: "Pr. 100 ml · Pr. portion\nKulhydrat 8,5 g · 21,25 g", packageAmount: 500)

    // Fictional quantities from the workflow specification. They are test
    // inputs, not a declaration for the named product.
    private var breakfast: [MealPhotoEntry] {
        let bread = FoodPlateItem(name: "Et halvt rundstykke", imagePortion: .init(grams: 32, count: nil), aiCarbsPer100g: 50)
        let juice = FoodPackageProduct(name: "Rynkeby Æblejuice", amount: 200, unit: .ml, carbsPer100: 10,
            sourceURL: URL(string: "https://rynkeby.dk/produkter/juice"), sourceKind: .manufacturer, panel: "absent")
        return [.init(id: UUID(), food: bread, product: nil), .init(id: UUID(), food: nil, product: juice)]
    }

    func testMealPhotoHalfJuiceRecalculatesOnlyItsRowAndReopens() throws {
        let items = breakfast
        var review = FoodReview(label: .init(), meals: [], entries: items, depth: nil)
        XCTAssertFalse(review.isPackage)
        XCTAssertEqual(review.lines.map(\.id), items.map(\.id))
        XCTAssertEqual(review.reviewedMeal()?.grams, 36)
        let roll = review.lines[0]
        XCTAssertTrue(roll.isMealEstimate)
        XCTAssertEqual(roll.aiNutrition, true)
        XCTAssertEqual(roll.mealSourceTitle, "AI-skøn af mængde og kulhydrat")
        XCTAssertTrue(review.lines[1].mealSourceTitle.contains("hele pakken"))
        XCTAssertTrue(review.correctFood("Jeg drikker kun halvdelen af juicen."))
        XCTAssertEqual(review.lines[0], roll)
        XCTAssertEqual(review.lines[1].quantity, "100")
        XCTAssertEqual(review.lines[1].productSize, 200)
        XCTAssertEqual(review.lines[1].mealSourceTitle, "Fra producenten · halv pakke")
        XCTAssertEqual(review.lines[1].mealSourceURL, items[1].product?.sourceURL)
        var renamed = review.lines[1]
        renamed.editName("Pærejuice")
        XCTAssertNil(renamed.mealSourceURL)
        var edited = review.lines[1]
        edited.editCarbohydrate("7")
        XCTAssertNil(edited.mealSourceURL)
        let meal = try XCTUnwrap(review.reviewedMeal(forCalculator: true))
        XCTAssertEqual(meal.grams, 26)
        XCTAssertNil(meal.food?.packageAmount)
        XCTAssertNil(meal.food?.barcode)
        let stored = try JSONDecoder().decode(PenFavoriteMeal.self, from: JSONEncoder().encode(meal))
        var reopened = try XCTUnwrap(FoodReview(editing: stored, original: nil))
        XCTAssertEqual(reopened.mealCorrectionItems, review.mealCorrectionItems)
        XCTAssertEqual(reopened.lines.map(\.mealSourceTitle), review.lines.map(\.mealSourceTitle))
        XCTAssertEqual(reopened.lines[1].productSize, 200)
        XCTAssertEqual(reopened.lines[1].photoItem?.productSource, .product)
        XCTAssertEqual(reopened.lines[1].photoItem?.sourceKind, .manufacturer)
        XCTAssertNil(reopened.lines[1].mealSourceURL)
        XCTAssertTrue(reopened.correctFood("Jeg drikker 150 ml juice"))
        XCTAssertEqual(reopened.reviewedMeal()?.grams, 31)
        XCTAssertEqual(reopened.lines[0].part, roll.part)
    }

    func testPackageEstimateStaysAnEstimateAfterEditingAndReopening() throws {
        let product = FoodPackageProduct(name: "Demo Kakao", amount: 500, unit: .ml, carbsPer100: nil,
            sourceURL: nil, lookupReason: .noSource, panel: "absent", estimatedCarbsPer100: 7.5, consumedAmount: 200)
        let item = MealPhotoEntry(id: UUID(), food: nil, product: product)
        var review = FoodReview(label: .init(), meals: [], entries: [item], depth: nil)
        XCTAssertEqual(review.reviewedMeal()?.grams, 15)
        XCTAssertEqual(review.lines[0].quantity, "200")
        XCTAssertTrue(review.correctFood("Jeg drikker kun halvdelen"))
        XCTAssertEqual(review.lines[0].quantity, "100")
        let meal = try XCTUnwrap(review.reviewedMeal(forCalculator: true))
        XCTAssertEqual(meal.food?.packageAmount, 500)
        XCTAssertEqual(meal.food?.packageSource, .estimate)
        XCTAssertEqual(meal.grams, 7.5)
        let stored = try JSONDecoder().decode(PenFavoriteMeal.self, from: JSONEncoder().encode(meal))
        let reopened = try XCTUnwrap(FoodReview(editing: stored, original: nil))
        XCTAssertTrue(reopened.lines[0].isMealEstimate)
        XCTAssertTrue(reopened.lines[0].mealSourceTitle.contains("AI-skøn"))
        XCTAssertNil(FoodLabelRead().combining(product).savedFrontMatch(in: [stored]))
        var unknown = product
        unknown.estimatedCarbsPer100 = nil
        let missing = FoodReview(label: .init(), meals: [stored], entries: [
            .init(id: item.id, food: nil, product: unknown)
        ], depth: nil)
        XCTAssertNil(missing.lines[0].declaration)
        XCTAssertNil(missing.reviewedMeal())
    }

    func testMealPhotoVariantClearsOnlyItsProductAndNeedsNewDeclaration() throws {
        var review = FoodReview(label: .init(), meals: [], entries: breakfast, depth: nil)
        let roll = review.lines[0], juice = review.lines[1]
        XCTAssertTrue(review.correctTotal("38"))
        XCTAssertTrue(review.applyMealChange(.init(id: juice.id, action: "variant", value: nil,
            unit: nil, name: "Rynkeby Æblejuice Light")))
        XCTAssertEqual(review.lines[0], roll)
        XCTAssertEqual(review.lines[1].id, juice.id)
        XCTAssertFalse(review.lines[1].needsVariant)
        XCTAssertNil(review.lines[1].part)
        XCTAssertNil(review.lines[1].declaration)
        XCTAssertNil(review.lines[1].productSize)
        XCTAssertNil(review.previousGrams)
        XCTAssertNil(review.reviewedMeal())
        XCTAssertFalse(review.resolveProduct(id: juice.id, label: .init(ambiguous: true)))
        let newLabel = FoodLabelRead(basis: .init(carbs: 5, amount: 100, unit: .ml), packageAmount: 200)
        XCTAssertTrue(review.resolveProduct(id: juice.id, label: newLabel))
        XCTAssertEqual(review.lines[0], roll)
        XCTAssertEqual(review.lines[1].photoItem?.productSource, .panel)
        XCTAssertEqual(review.reviewedMeal()?.grams, 26)
    }

    func testInvalidCorrectionsNeverChangeExistingDraft() {
        let entries = breakfast
        var review = FoodReview(label: .init(), meals: [], entries: entries, depth: nil)
        let before = review.lines
        let id = entries[1].id
        let invalid: [MealPhotoChange] = [
            .init(id: UUID(), action: "set", value: 100, unit: .ml, name: nil),
            .init(id: id, action: "set", value: 100, unit: .g, name: nil),
            .init(id: id, action: "set", value: 100, unit: nil, name: nil),
            .init(id: id, action: "set", value: 201, unit: .ml, name: nil),
            .init(id: id, action: "scale", value: .infinity, unit: nil, name: nil),
            .init(id: id, action: "scale", value: 0.5, unit: .ml, name: nil),
            .init(id: id, action: "scale", value: -1, unit: nil, name: nil),
            .init(id: id, action: "remove", value: 1, unit: nil, name: nil),
            .init(id: id, action: "variant", value: 8, unit: .ml, name: "Juice"),
            .init(id: id, action: "clarify", value: nil, unit: nil, name: nil)
        ]
        for change in invalid {
            XCTAssertFalse(review.applyMealChange(change))
            XCTAssertEqual(review.lines, before)
        }
        XCTAssertFalse(review.correctFood("Halvdelen"))
        XCTAssertTrue(review.applyMealChange(.init(id: id, action: "remove", value: nil, unit: nil, name: nil)))
        XCTAssertEqual(review.lines, [before[0]])
        XCTAssertFalse(review.applyMealChange(.init(id: id, action: "scale", value: 0.5, unit: nil, name: nil)))
    }

    func testSinglePackageCorrectionsWorkOnLegacyLabelWithoutAlteringSize() {
        var review = FoodReview(label: bottle, meals: [])
        XCTAssertTrue(review.correctFood("Jeg drikker kun halvdelen."))
        XCTAssertEqual(review.lines[0].quantity, "250")
        XCTAssertEqual(review.package, 500)
        XCTAssertEqual(review.reviewedMeal()?.grams, 21.25)
        XCTAssertFalse(review.correctFood("500 g"))
        XCTAssertEqual(review.lines[0].quantity, "250")
    }

    func testPackagePanelRetakePreservesVisibleAmountAndNeverAssignsOtherProduct() throws {
        let estimate = FoodPackageProduct(name: "Demo Kakao", amount: 500, unit: .ml, carbsPer100: nil,
            sourceURL: nil, lookupReason: .noSource, panel: "absent", estimatedCarbsPer100: 8, consumedAmount: 125)
        let item = MealPhotoEntry(id: UUID(), food: nil, product: estimate)
        let other = breakfast[1]
        var review = FoodReview(label: .init(), meals: [], entries: [item, other], depth: nil)
        let before = review.lines
        let wrong = FoodPackageProduct(name: "Demo Kakao Zero", amount: 500, unit: .ml, carbsPer100: 4, sourceURL: nil)
        XCTAssertFalse(review.resolveProduct(id: item.id, label: .init().combining(wrong)))
        XCTAssertFalse(review.resolveProduct(id: item.id, label: .init(basis: .init(carbs: 4, amount: 100, unit: .g))))
        XCTAssertFalse(review.resolveProduct(id: UUID(), label: bottle))
        XCTAssertEqual(review.lines, before)
        XCTAssertTrue(review.resolveProduct(id: item.id, label: bottle))
        XCTAssertEqual(review.lines[1], before[1])
        XCTAssertEqual(review.lines[0].id, item.id)
        XCTAssertEqual(review.lines[0].quantity, "125")
        XCTAssertEqual(review.lines[0].portionSource, .vision)
        XCTAssertEqual(review.lines[0].photoItem?.productSource, .panel)
        XCTAssertNil(review.lines[0].aiNutrition)
        XCTAssertEqual(review.reviewedMeal()?.grams, 30.63)
        XCTAssertNil(review.reviewedMeal()?.food?.barcode)
    }

    func testUnknownVariantNeverContributesAHiddenZeroOrUsesSavedNumbers() {
        let product = FoodPackageProduct(name: "Demo Limonade", amount: 500, unit: .ml, carbsPer100: nil,
            sourceURL: nil, lookupReason: .unknownVariant, panel: "unknownVariant")
        let food = FoodPortion(packageAmount: 500, parts: [
            .init(name: product.name, basis: .init(carbs: 10, amount: 100, unit: .ml), quantity: 500)
        ])
        let saved = PenFavoriteMeal(name: product.name, grams: 50, kind: .normal, food: food)
        let item = MealPhotoEntry(id: UUID(), food: nil, product: product)
        var review = FoodReview(label: .init(), meals: [saved], entries: [breakfast[0], item], depth: nil)
        XCTAssertTrue(review.lines[1].needsVariant)
        XCTAssertNil(review.lines[1].declaration)
        XCTAssertNil(review.reviewedMeal())
        review.lines[1].carbs = "0"
        review.lines[1].quantity = "500"
        XCTAssertNil(review.lines[1].part)
        XCTAssertNil(review.reviewedMeal())
    }

    func testUsualFrontPortionSurvivesFavoriteRenameButNeverBecomesTheStandard() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let basis = FoodBasis(carbs: 12, amount: 330, unit: .ml)
        let food = FoodPortion(barcode: bottle.barcode, packageAmount: 330,
                               parts: [.init(name: "Drik", basis: basis, quantity: 330)], packageSource: .panel)
        let favorite = PenFavoriteMeal(name: "Demo Drik", grams: 12, kind: .normal, food: food)
        try store.save(favorite)

        // Reading a front or changing the displayed serving does not teach a new habit.
        let front = FoodLabelRead(savedFrontName: favorite.name)
        let offer = try XCTUnwrap(FoodFrontChoice(front: front, meals: store.meals()))
        let serving = try XCTUnwrap(offer.meal(quantity: 110, panelConfirmed: false, checking: store.meals()))
        XCTAssertEqual(serving.grams, 4)
        XCTAssertNil(serving.food?.barcode)
        XCTAssertNil(try store.meals().first?.lastScan)
        try store.rememberFood(serving, original: offer.draft.original, loggedGrams: 4, loggedKind: .normal)
        let latest = try XCTUnwrap(store.meals().first)
        XCTAssertEqual(latest.food, food)
        XCTAssertEqual(latest.lastScan?.parts.first?.quantity, 110)
        XCTAssertEqual(FoodFrontChoice(front: front, meals: [latest])?.previousAmount, 110)

        // Editing only the favorite's name keeps the latest serving and invalidates a stale choice.
        var library = try XCTUnwrap(FoodReview(libraryMeal: latest))
        try library.saveRecipe(named: "Min drik", replacing: latest, in: store)
        let renamed = try XCTUnwrap(store.meals().first)
        XCTAssertEqual(renamed.lastScan, latest.lastScan)
        XCTAssertEqual(renamed.food?.parts.first?.quantity, 330)
        let quick = try XCTUnwrap(ConfirmedPackageDraft(label: .init(barcode: bottle.barcode), meals: [renamed],
                                                        imageBlock: nil, followUp: false))
        XCTAssertEqual(quick.meal(for: .previous, checking: [renamed])?.grams, 4)
        XCTAssertEqual(quick.whole.grams, 12)
        XCTAssertNil(offer.meal(quantity: 110, panelConfirmed: false, checking: [renamed]))

        // A new declaration must not inherit the previous portion / correction.
        library.lines[0].editCarbohydrate("18")
        try library.saveRecipe(named: "Min drik", replacing: renamed, in: store)
        let changed = try XCTUnwrap(store.meals().first)
        XCTAssertNil(changed.lastScan)
        XCTAssertNil(quick.meal(for: .previous, checking: [changed]))
    }

    func testSavedPhotoPortionRequiresApprovalEvenWithKnownNutrition() throws {
        let basis = FoodBasis(carbs: 50, amount: 100, unit: .g)
        let part = FoodPortion.Part(name: "Brød", basis: basis, quantity: 50, source: .vision)
        var meal = PenFavoriteMeal(name: "Frokost", grams: 25, kind: .normal, food: .init(parts: [part]))
        for source in [FoodLine.Source.vision, .photo, .depth, .usual, .previous, .standard, .piece] {
            meal.food?.parts[0].source = source
            let snapshot = try XCTUnwrap(MealDiaryDetails(food: meal.food).snapshot(for: meal.grams))
            let saved = try JSONDecoder().decode(MealDiaryDetails.self, from: JSONEncoder().encode(snapshot))
            XCTAssertNotNil(saved.food?.estimateLabel)
            XCTAssertTrue(try XCTUnwrap(FoodReview(libraryMeal: meal)).lines[0].isMealEstimate)
            XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
        }
        for source in [FoodLine.Source.weighed, .edited] {
            meal.food?.parts[0].source = source
            XCTAssertNil(meal.food?.estimateLabel)
            XCTAssertNotNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
        }
        meal.food?.parts[0].aiNutrition = true
        XCTAssertEqual(meal.food?.estimateLabel, "AI-skøn af kulhydrat")
        XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
    }

    func testApprovedEstimateCannotBecomeConfirmedThroughAnyProductShortcut() throws {
        let visible = FoodPlateItem(name: "Gulerod", imagePortion: .init(grams: 100, count: 1))
        let plate = FoodReview(label: .init(), meals: [], items: [visible])
        let entry = FoodPackageProduct(name: "Demo Gulerod", amount: 200, unit: .g, carbsPer100: nil,
            sourceURL: nil, lookupReason: .noSource, panel: "absent", estimatedCarbsPer100: 6)
        let offer = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(entry), meals: []))
        XCTAssertTrue(offer.isEstimate)
        XCTAssertTrue(offer.suggestedSize)
        let draft = FoodReview(label: .init(barcode: bottle.barcode), meals: [], entries: [
            .init(id: UUID(), food: nil, product: entry)
        ], depth: nil)
        let saved = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
        XCTAssertEqual(saved.name, entry.name)
        let estimate = try JSONDecoder().decode(PenFavoriteMeal.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(estimate.food?.barcode, bottle.barcode)
        XCTAssertEqual(estimate.food?.parts.first?.aiNutrition, true)
        let front = FoodLabelRead(barcode: bottle.barcode, savedFrontName: entry.name)
        var confirmed = estimate
        confirmed.food?.parts[0].aiNutrition = nil
        confirmed.food?.parts[0].photoItem = nil
        confirmed.food?.packageSource = .panel
        XCTAssertNotNil(plate.lines[0].matchingProduct(in: [confirmed]))
        XCTAssertNotNil(front.savedFrontMatch(in: [confirmed]))
        var latestEstimate = confirmed
        latestEstimate.lastScan = estimate.food
        for unsafe in [estimate, latestEstimate] {
            XCTAssertNil(plate.lines[0].matchingProduct(in: [unsafe]))
            XCTAssertNil(front.savedFrontMatch(in: [unsafe]))
            XCTAssertNil(FoodFrontChoice(front: front, meals: [unsafe]))
            XCTAssertNil(ConfirmedPackageDraft(label: front, meals: [unsafe], imageBlock: nil, followUp: false))
        }
    }

    func testV2WaterFrontWithSkippedSearchAndConflictingEstimate() {
        var product = FoodPackageProduct(name: "Egekilde Danskvand", amount: 500, unit: .ml, carbsPer100: nil,
            sourceURL: nil, lookupReason: .notSearched, panel: "absent")
        XCTAssertEqual(FoodReview(label: .init(product: product), meals: []).waterFront, .sparkling)
        product.estimatedCarbsPer100 = 4
        XCTAssertNil(FoodReview(label: .init(product: product), meals: []).waterFront)
    }

    func testMixedPhotoKeepsFridaAndSavedProductSeparateAndIgnoresDepth() throws {
        let basis = FoodBasis(carbs: 8, amount: 100, unit: .ml)
        let food = FoodPortion(barcode: bottle.barcode, packageAmount: 250,
                               parts: [.init(name: "Juice", basis: basis, quantity: 125)], packageSource: .panel)
        let saved = PenFavoriteMeal(name: "Demo Æblejuice", grams: 10, kind: .normal, food: food)
        let juice = FoodPackageProduct(name: saved.name, amount: 250, unit: .ml, carbsPer100: nil,
            sourceURL: nil, lookupReason: .noSource, panel: "absent", estimatedCarbsPer100: 10)
        let carrot = FoodPlateItem(name: "Gulerod", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 100)
        let entries: [MealPhotoEntry] = [
            .init(id: UUID(), food: nil, product: juice), .init(id: UUID(), food: carrot, product: nil)
        ]
        let depth = FoodDepthMeasurement(moundML: 125, wholeFruitML: nil)
        let review = FoodReview(label: .init(), meals: [saved], entries: entries, depth: depth)
        XCTAssertNil(review.original)
        XCTAssertEqual(review.lines[0].photoItem?.productSource, .saved)
        XCTAssertEqual(review.lines[0].declaration, basis)
        XCTAssertEqual(review.lines[0].quantity, "250")
        XCTAssertEqual(review.lines[1].quantity, "100")
        XCTAssertEqual(review.lines[1].portionSource, .photo)
        XCTAssertTrue(review.lines[1].matchesReference)
        XCTAssertNil(review.reviewedMeal()?.food?.barcode)
        XCTAssertEqual(review.reviewedMeal()?.grams, 26.2)
        let single = FoodReview(label: .init(), meals: [], entries: [entries[1]], depth: depth)
        XCTAssertEqual(single.lines.first?.portionSource, .depth)
        let duplicate = FoodReview(label: .init(), meals: [], entries: [entries[1], entries[1]], depth: nil)
        XCTAssertNil(duplicate.reviewedMeal())
    }

    func testAppendCameraKeepsExistingWeightAndSeparatePhotoSource() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Havregryn")])
        draft.lines[0].quantity = "50"
        let first = draft.lines[0]
        let addition = FoodReview(label: .init(), meals: [], items: [.init(name: "Jordbær", estimatedGrams: 80)])
        let scan = try XCTUnwrap(addition.reviewedMeal(forCalculator: true))
        XCTAssertNil(draft.appendPhoto(scan))
        XCTAssertEqual(draft.lines.count, 2)
        XCTAssertEqual(draft.lines.first, first)
        XCTAssertEqual(draft.lines.last?.quantity, "80")
        XCTAssertEqual(draft.lines.last?.portionSource, .photo)
        XCTAssertEqual(try XCTUnwrap(draft.reviewedMeal()).grams, 34.33, accuracy: 0.0001)
        let before = draft.lines
        XCTAssertEqual(draft.appendPhoto(scan), .duplicate)
        XCTAssertEqual(draft.lines, before)
        // The entire second photo is rejected, including a new ingredient before the duplicate.
        let overlap = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Banan", estimatedGrams: 100), .init(name: "Friske jordbær", estimatedGrams: 50)])
        XCTAssertEqual(draft.appendPhoto(try XCTUnwrap(overlap.reviewedMeal(forCalculator: true))), .duplicate)
        XCTAssertEqual(draft.lines, before)
        draft.replaceFood(lineID: try XCTUnwrap(draft.lines.last?.id), with: try XCTUnwrap(FoodReference.lookup("Banan")))
        XCTAssertTrue(try XCTUnwrap(draft.lines.last).quantity.isEmpty)
    }

    func testSecondPhotoOffersOnlyNewItemsAndKeepsEditedWeightsAndCorrectedTotal() throws {
        var first = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Jordbær", imagePortion: .init(grams: 85, count: nil))
        ])
        first.lines[0].quantity = "60"
        XCTAssertTrue(first.correctTotal("4,5"))
        var incoming = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Friske jordbær", imagePortion: .init(grams: 120, count: nil)),
            .init(name: "Banan", imagePortion: .init(grams: 100, count: 1))
        ])
        let merged = try XCTUnwrap(first.appendingNewItems(from: incoming))
        var addition = incoming
        addition.lines[0].quantity = ""
        XCTAssertFalse(addition.untouchedPhoto)
        XCTAssertTrue(addition.separateExisting(first.lines).isEmpty)
        addition = incoming
        XCTAssertEqual(addition.separateExisting(first.lines).count, 1)
        XCTAssertEqual(addition.lines, [incoming.lines[1]])
        var duplicatesOnly = incoming
        XCTAssertEqual(duplicatesOnly.separateExisting(merged.lines).count, 2)
        XCTAssertTrue(duplicatesOnly.lines.isEmpty)
        XCTAssertNil(duplicatesOnly.reviewedMeal())
        XCTAssertEqual(first.lines.count, 1)
        XCTAssertEqual(merged.lines.first, first.lines.first)
        XCTAssertEqual(merged.lines.map(\.quantity), ["60", "100"])
        let banana = try XCTUnwrap(merged.lines[1].part)
        let carbs = try XCTUnwrap(banana.basis.grams(for: banana.quantity))
        XCTAssertEqual(try XCTUnwrap(merged.reviewedMeal()).grams, 4.5 + carbs, accuracy: 0.001)
        XCTAssertNil(merged.appendingNewItems(from: incoming))
        XCTAssertTrue(incoming.correctTotal("18"))
        // A combined correction cannot be split among overlapping ingredients.
        XCTAssertNil(first.appendingNewItems(from: incoming))
        incoming.removeIngredient(incoming.lines[0].id)
        XCTAssertTrue(incoming.correctTotal("20"))
        XCTAssertEqual(first.appendingNewItems(from: incoming)?.reviewedMeal()?.grams, 24.5)
        incoming.lines[0].quantity = ""
        XCTAssertNil(first.appendingNewItems(from: incoming))
    }

    func testSliceCorrectionOnlyEditsOneKnownBreadAndNeverMultipliesTotalByCount() throws {
        let bread = FoodPlateItem(name: "Rugbrød med kerner", count: 2, imagePortion: .init(grams: 90, count: 2))
        let other = FoodPlateItem(name: "Agurk", imagePortion: .init(grams: 35, count: nil))
        var draft = FoodReview(label: .init(), meals: [], items: [bread, other])
        let unchanged = draft.lines[1]
        XCTAssertEqual(draft.lines[0].quantity, "90")
        XCTAssertEqual(draft.lines[0].servingLabel, "2 skiver")
        XCTAssertTrue(draft.correctFood("Det er kun én skive."))
        XCTAssertEqual(draft.lines[0].quantity, "45")
        XCTAssertEqual(draft.lines[0].servingLabel, "1 skive")
        XCTAssertEqual(draft.lines[1], unchanged)
        XCTAssertTrue(draft.correctFood("Kun én skive"))
        XCTAssertEqual(draft.lines[0].quantity, "45")
        XCTAssertTrue(draft.correctFood("2 skiver"))
        XCTAssertEqual(draft.lines[0].quantity, "90")
        let before = draft.lines
        for invalid in ["1", "3 E", "Tilføj insulin", "Brug 2 skiver og log", "Ret totalen"] {
            XCTAssertFalse(draft.correctFood(invalid))
            XCTAssertEqual(draft.lines, before)
        }
        XCTAssertTrue(draft.correctFood("50 gram agurk"))
        XCTAssertEqual(draft.lines[1].quantity, "50")
        draft.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("Rugbrød med kerner"))))
        XCTAssertFalse(draft.correctFood("1 skive"))
        XCTAssertEqual(draft.lines[0].quantity, "90")
        var countOnly = FoodReview(label: .init(), meals: [], items: [
            .init(name: bread.name, count: 2, imagePortion: .init(grams: nil, count: 2))
        ])
        XCTAssertNil(countOnly.reviewedMeal())
        countOnly.lines[0].quantity = "90"
        XCTAssertEqual(countOnly.reviewedMeal()?.food?.parts.first?.quantity, 90)
    }

    func testUndoRestoresWholeQuantityBeforeTypingOrAddingAnotherItem() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Gulerod", estimatedGrams: 100)])
        let before = draft.lines
        var edits = FoodReview.EditHistory(draft)
        for value in ["", "8", "85"] {
            draft.lines[0].quantity = value
            edits = edits.recording(draft, typing: true)
        }
        XCTAssertEqual(edits.previous?.lines, before)
        edits = edits.finishedTyping()
        draft.lines[0].quantity = "90"
        edits = edits.recording(draft, typing: true)
        XCTAssertEqual(edits.previous?.lines[0].quantity, "85")
        let current = draft.lines
        draft.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("Banan"))))
        edits = edits.recording(draft, typing: false)
        XCTAssertEqual(edits.previous?.lines, current)
    }

    func testManualTotalCannotBypassMissingIngredientAndIsInvalidatedOnEdit() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Gulerod", estimatedGrams: 100)])
        for bad in ["0", "-1", "500,1", "1.111", "2 E", "3,2,1"] {
            XCTAssertFalse(draft.correctTotal(bad))
        }
        XCTAssertTrue(draft.correctTotal("7,25"))
        XCTAssertEqual(draft.reviewedMeal()?.grams, 7.25)
        XCTAssertEqual(draft.lines[0].quantity, "100")
        draft.lines[0].quantity = "50"
        XCTAssertNil(draft.previousGrams)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 3.1)
        draft.lines[0].quantity = ""
        XCTAssertFalse(draft.correctTotal("8"))
        XCTAssertNil(draft.reviewedMeal())
    }

    func testConflictingDepthAndVisionWeightsRequireExplicitChoice() throws {
        let item = FoodPlateItem(name: "Gulerod", count: 1, isolatedOnFlatSurface: true,
                                 imagePortion: .init(grams: 250, count: 1))
        let draft = FoodReview(label: .init(), meals: [], items: [item], volumeML: 100)
        XCTAssertTrue(draft.lines[0].weightConflict)
        XCTAssertNil(draft.reviewedMeal())
        var vision = draft
        vision.lines[0].chooseAIWeight()
        XCTAssertEqual(vision.lines[0].quantity, "250")
        XCTAssertEqual(vision.lines[0].portionSource, .vision)
        var depth = draft
        depth.lines[0].chooseFraction(1)
        XCTAssertEqual(depth.lines[0].portionSource, .depth)
        XCTAssertNotEqual(depth.lines[0].quantity, "250")
        let mixed = FoodReview(label: .init(), meals: [], items: [item, .init(name: "Agurk")], volumeML: 100)
        XCTAssertEqual(mixed.lines[0].portionSource, .vision)
        XCTAssertNil(mixed.lines[0].alternateAIGrams)
    }

    func testAddingLabelToMealPreservesCodeOnlyOnSeparateProduct() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Banan", estimatedGrams: 100)])
        var drink = FoodReview(label: bottle, meals: [])
        drink.title = "Frugtdrik"
        drink.lines[0].quantity = "200"
        let portion = try XCTUnwrap(drink.reviewedMeal(forCalculator: true))
        XCTAssertNil(draft.appendPhoto(portion))
        XCTAssertNil(draft.portion?.barcode)
        XCTAssertNil(draft.portion?.packageAmount)
        let line = try XCTUnwrap(draft.lines.last)
        XCTAssertEqual(line.name, drink.title)
        XCTAssertEqual(line.unit, .ml)
        let standalone = try XCTUnwrap(draft.separateProduct(line.id, excluding: []))
        XCTAssertEqual(standalone.food?.barcode, bottle.barcode)
        XCTAssertEqual(standalone.food?.packageAmount, bottle.packageAmount)
        var renamed = portion
        renamed.name = "Andet navn"
        XCTAssertEqual(draft.appendPhoto(renamed), .duplicate)
        draft.removeIngredient(line.id)
        XCTAssertNil(draft.appendPhoto(renamed))
        XCTAssertEqual(draft.lines.last?.name, "Andet navn")
    }

    func testAppendCameraRejectsCorrectionAndExcessWithoutChangingMeal() throws {
        var review = FoodReview(label: .init(), meals: [], items: [.init(name: "Havregryn")])
        review.lines[0].quantity = "800"
        let before = review.lines
        var addition = FoodReview(label: .init(), meals: [], items: [.init(name: "Banan")])
        addition.lines[0].quantity = "200"
        var meal = try XCTUnwrap(addition.reviewedMeal(forCalculator: true))
        XCTAssertEqual(review.appendPhoto(meal), .invalid)
        meal.grams = 10
        XCTAssertEqual(review.appendPhoto(meal), .correction)
        XCTAssertEqual(review.lines, before)
        let current = try XCTUnwrap(review.reviewedMeal())
        var corrected = try XCTUnwrap(FoodReview(editing: current, original: nil, calculatorGrams: 32))
        addition.lines[0].quantity = "90"
        let smaller = try XCTUnwrap(addition.reviewedMeal(forCalculator: true))
        XCTAssertEqual(corrected.appendPhoto(smaller), .correction)
        corrected.useCorrection = true
        XCTAssertEqual(corrected.appendPhoto(smaller), .correction)
        corrected.useCorrection = false
        XCTAssertNil(corrected.appendPhoto(smaller))
        XCTAssertNil(corrected.previousGrams)
    }

    func testReviewStarNeverRewritesStandardOrRestoresDeletedFavorite() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Havregryn")])
        draft.lines[0].quantity = "55"
        try draft.saveRecipe(named: "Min morgenmad", in: store)
        let standard = try XCTUnwrap(draft.favoriteToPin)
        XCTAssertEqual(standard.pinned, true)
        try draft.toggleFavorite(in: store)
        XCTAssertEqual(try store.meals().first?.pinned, false)
        XCTAssertEqual(try store.meals().first?.food, standard.food)
        draft.lines[0].quantity = "80"
        XCTAssertNil(draft.favoriteToPin)
        XCTAssertThrowsError(try draft.toggleFavorite(in: store))
        XCTAssertEqual(try store.meals().first?.food?.parts.first?.quantity, 55)
        draft.lines[0].quantity = "55"
        try store.delete(id: standard.id)
        XCTAssertThrowsError(try draft.toggleFavorite(in: store))
        XCTAssertTrue(try store.meals().isEmpty)
    }

    func testWeighedSamplesNeedConfirmedNetAndSuccessfulUncorrectedLog() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let item = FoodPlateItem(name: "småkage", imagePortion: .init(grams: 15, count: 1))
        var first = FoodReview(label: .init(scaleGrams: 10), meals: [], items: [item])
        XCTAssertNil(first.reviewedMeal())
        first.lines[0].confirmScaleWeight()
        XCTAssertEqual(first.lines[0].quantity, "10")
        XCTAssertEqual(first.lines[0].weighing?.estimate, 15)
        let recorded = try XCTUnwrap(first.reviewedMeal(forCalculator: true))
        XCTAssertTrue(try store.meals().isEmpty)
        try store.rememberFood(recorded, original: nil, loggedGrams: recorded.grams, loggedKind: .normal)
        var next = FoodReview(label: .init(), meals: try store.meals(), items: [item])
        XCTAssertNil(next.lines[0].history)
        XCTAssertEqual(next.lines[0].quantity, "15")
        XCTAssertFalse(next.lines[0].canConfirmWeight)
        next.lines[0].quantity = "12"
        XCTAssertNil(next.lines[0].weighing)
        next.lines[0].confirmTypedWeight()
        let second = try XCTUnwrap(next.reviewedMeal(forCalculator: true))
        try store.rememberFood(second, original: next.original, loggedGrams: second.grams, loggedKind: .normal)
        let dishes = try store.meals()
        XCTAssertEqual(dishes.count, 1)
        XCTAssertEqual(dishes[0].weighings?.count, 2)
        var final = FoodReview(label: .init(), meals: dishes, items: [item])
        XCTAssertEqual(final.lines[0].history?.meanError, 4)
        XCTAssertEqual(final.lines[0].history?.typical, 11)
        XCTAssertEqual(final.lines[0].quantity, "15")
        final.lines[0].useTypicalPortion()
        XCTAssertEqual(final.lines[0].quantity, "11")
        XCTAssertNil(final.lines[0].weighing)
        let pair = FoodPlateItem(name: "småkager", imagePortion: .init(grams: 22, count: 2))
        let otherCount = FoodReview(label: .init(), meals: dishes, items: [pair])
        XCTAssertNil(otherCount.lines[0].history)
        next.lines[0].quantity = "22"
        XCTAssertFalse(next.lines[0].confirmedWeight)
        var wrong = FoodReview(label: .init(scaleGrams: 23), meals: dishes, items: [item, .init(name: "Æble")])
        XCTAssertNil(wrong.lines[0].scaleGrams)
        wrong.lines[0].quantity = "16"
        wrong.lines[0].confirmTypedWeight()
        let edited = try XCTUnwrap(wrong.reviewedMeal(forCalculator: true))
        try store.rememberFood(edited, original: nil, loggedGrams: edited.grams + 1, loggedKind: .normal)
        XCTAssertNil(try store.meals().last?.weighings)
    }

    func testSavedLabelIsExplicitAndKeepsOnlyVisibleAmount() throws {
        let food = FoodPortion(barcode: "4006381333931", parts: [
            .init(name: "Skyr", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 250)])
        let product = PenFavoriteMeal(name: "Test Skyr", grams: 10, kind: .normal, food: food)
        let photo = FoodPlateItem(name: "Skyr", imagePortion: .init(grams: 170, count: nil))
        var draft = FoodReview(label: .init(), meals: [product], items: [photo])
        let line = draft.lines[0]
        XCTAssertEqual(line.matchingProduct(in: [product]), product)
        XCTAssertNil(line.matchingProduct(in: [product, product]))
        XCTAssertNil(draft.original)
        draft.choosePhotoProduct(lineID: line.id, in: [product])
        XCTAssertEqual(draft.lines[0].name, product.name)
        XCTAssertEqual(draft.lines[0].quantity, "170")
        XCTAssertEqual(draft.reviewedMeal()?.grams, 6.8)
        XCTAssertNil(draft.reviewedMeal()?.food?.barcode)
    }

    func testPieceWeightAlwaysNeedsAChoiceAndUsesSelectedNumberOnlyOnce() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "småkager", count: 6)])
        XCTAssertEqual(draft.lines[0].pieceGuide?.weights, [3, 9, 15])
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertEqual(draft.lines[0].quantity, "")
        draft.lines[0].choosePieces(grams: 9, count: 1)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 5.57)
        XCTAssertEqual(draft.reviewedMeal()?.name, "Småkage")
        XCTAssertEqual(draft.reviewedMeal()?.food?.parts.first?.name, "Småkage, uspec.")
        XCTAssertEqual(draft.lines[0].portionSource, .piece)
        draft.lines[0].choosePieces(grams: 9, count: 2)
        XCTAssertEqual(draft.lines[0].quantity, "18")
        XCTAssertEqual(draft.reviewedMeal()?.grams, 11.14)
        draft.lines[0].choosePieces(grams: 3, count: 2)
        XCTAssertEqual(draft.lines[0].quantity, "6")
        let before = draft.lines[0]
        for (weight, count) in [(65, 1), (3, 0), (3, 100), (3, Int.max)] {
            draft.lines[0].choosePieces(grams: weight, count: count)
            XCTAssertEqual(draft.lines[0], before)
        }
        draft.lines[0].quantity = "12,5"
        XCTAssertNil(draft.lines[0].pieceSelection)
        XCTAssertNil(draft.lines[0].portionSource)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 7.74)
    }

    func testSwappingCookieSizeOrFoodCannotRetainAnotherEstimate() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "småkage", estimatedGrams: 10)])
        let cookie = try XCTUnwrap(FoodReference.lookup("cookie"))
        draft.choosePhotoAlternative(cookie, meals: [])
        XCTAssertNil(draft.lines[0].proposal)
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertEqual(draft.lines[0].pieceGuide?.weights, [10, 20, 65])
        draft.lines[0].choosePieces(grams: 20, count: 2)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 23.36)
        let id = draft.lines[0].id
        draft.replaceFood(lineID: id, with: try XCTUnwrap(FoodReference.lookup("pebernød")))
        XCTAssertEqual(draft.lines[0].quantity, "")
        XCTAssertNil(draft.lines[0].pieceSelection)
        draft.lines[0].choosePieces(grams: 2, count: 1)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 1.34)
        draft.lines[0].quantity = "18"
        draft.replaceFood(lineID: id, with: cookie)
        XCTAssertEqual(draft.lines[0].quantity, "18")
        XCTAssertNil(draft.lines[0].portionSource)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 10.51)
    }

    func testPieceGuideIsUnavailableForPartialFoodProductsAndCustomDeclarations() throws {
        var item = FoodPlateItem(name: "cookie")
        item.applyPhotoPortion(grams: nil, partialFruit: true)
        var draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNil(draft.lines[0].pieceGuide)
        draft.lines[0].choosePieces(grams: 20, count: 1)
        XCTAssertNil(draft.reviewedMeal())
        let cookie = try XCTUnwrap(FoodReference.lookup("cookie"))
        var manual = FoodLine(ingredient: cookie)
        XCTAssertTrue(manual.quantity.isEmpty)
        XCTAssertEqual(manual.pieceGuide?.weights, [10, 20, 65])
        manual.carbs = "70"
        XCTAssertNil(manual.pieceGuide)
        XCTAssertNil(FoodLine(name: cookie.name, basis: .init(carbs: 58.4, amount: 100, unit: .g)).pieceGuide)
        var bread = FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("Rugbrød med frø og kerner")))
        bread.chooseServing(50)
        XCTAssertEqual(bread.portionSource, .standard)
        XCTAssertNil(bread.pieceGuide)
    }

    func testSmallStoredPortionIsOptionalEvenWithoutAWeightFromTheNewPhoto() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "mariekiks"), .init(name: "Agurk")])
        draft.lines[0].quantity = "4"
        let meal = try XCTUnwrap(draft.reviewedMeal())
        var fresh = FoodReview(label: .init(), meals: [meal], items: [.init(name: "mariekiks")])
        XCTAssertTrue(fresh.lines[0].comparisonIsPrior)
        XCTAssertEqual(fresh.lines[0].comparison, 4)
        XCTAssertNil(fresh.reviewedMeal())
        fresh.lines[0].chooseComparedWeight()
        XCTAssertEqual(fresh.lines[0].portionSource, .previous)
        XCTAssertEqual(fresh.reviewedMeal()?.grams, 2.90)
        let saved = try XCTUnwrap(fresh.reviewedMeal())
        let repeated = FoodReview(label: .init(), meals: [saved], items: [.init(name: "mariekiks")])
        XCTAssertEqual(repeated.lines[0].proposal?.source, .previous)
        XCTAssertNil(repeated.reviewedMeal())
    }

    func testSavedWeightSourceSurvivesReuseWithoutInventingASecondWeighing() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Æble, råt", estimatedGrams: 150)])
        let photo = try XCTUnwrap(draft.reviewedMeal()?.food)
        let decoded = try JSONDecoder().decode(FoodPortion.self, from: JSONEncoder().encode(photo))
        var reused = FoodLine(try XCTUnwrap(decoded.parts.first))
        XCTAssertEqual(reused.part?.source, .photo)
        reused.quantity = "135"
        XCTAssertEqual(reused.part?.source, .edited)
        draft.lines[0].quantity = "120"
        draft.lines[0].confirmTypedWeight()
        let weighed = try XCTUnwrap(draft.lines[0].part)
        XCTAssertEqual(weighed.source, .weighed)
        let reopened = FoodLine(weighed)
        XCTAssertNil(reopened.weighing)
        XCTAssertEqual(reopened.part?.source, .weighed)
        let oldPart = FoodPortion.Part(name: weighed.name, basis: weighed.basis, quantity: weighed.quantity)
        XCTAssertNil(try JSONDecoder().decode(FoodPortion.Part.self, from: JSONEncoder().encode(oldPart)).source)
    }

    func testShownPortionSourceAndPrecisionFollowTheSelectedAmount() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Æble, råt", estimatedGrams: 150)])
        XCTAssertEqual(draft.lines[0].portionSource, .photo)
        let carried = try XCTUnwrap(draft.reviewedMeal()?.grams)
        XCTAssertEqual(carried, 16.95)
        let saved = try XCTUnwrap(draft.reviewedMeal())
        var reopened = FoodReview(label: .init(), meals: [saved], items: [])
        reopened.restore(saved)
        XCTAssertTrue(reopened.hasEstimate)
        XCTAssertTrue(reopened.lines[0].isEstimatedPortion)
        XCTAssertNil(reopened.lines[0].portionSource)
        XCTAssertEqual(reopened.reviewedMeal()?.grams, carried)
        reopened.lines[0].quantity = "134"
        XCTAssertFalse(reopened.hasEstimate)
        XCTAssertEqual(reopened.reviewedMeal()?.grams, 15.14)
        XCTAssertEqual(FoodReviewView.estimatedCarbsText(carried), "Ca. 17 g")
        XCTAssertEqual(FoodReviewView.estimatedCarbsText(0.23), "Under 1 g")
        draft.lines[0].quantity = "134"
        XCTAssertNil(draft.lines[0].portionSource)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 15.14)
        draft.lines[0].quantity = "150"
        XCTAssertNil(draft.lines[0].portionSource)
        draft.lines[0].chooseFraction(0.5)
        XCTAssertEqual(draft.lines[0].quantity, "75")
        XCTAssertEqual(draft.lines[0].portionSource, .photo)

        let rye = try XCTUnwrap(FoodReference.lookup("Rugbrød med frø og kerner"))
        var bread = FoodLine(reference: rye, estimatedGrams: 120, count: 1)
        bread.chooseComparedWeight()
        XCTAssertEqual(bread.quantity, "50")
        XCTAssertEqual(bread.portionSource, .standard)
        bread.chooseFraction(1)
        XCTAssertEqual(bread.portionSource, .photo)
    }

    func testOnlyLoggedPhotoClarificationRanksAnAvailableCandidateNextTime() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let orange = try XCTUnwrap(FoodReference.lookup("Appelsin"))
        let mandarin = try XCTUnwrap(FoodReference.lookup("Mandarin"))
        let choices = [orange, mandarin]
        let ambiguous = FoodPlateItem(name: "Appelsin", estimatedGrams: 120,
                                      alternativeNames: choices.map(\.name), needsIdentityChoice: true)
        var draft = FoodReview(label: .init(), meals: [], items: [ambiguous])
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertEqual(draft.lines[0].visualChoices, choices)
        draft.lines[0].quantity = "85"
        draft.replaceFood(lineID: draft.lines[0].id, with: mandarin)
        let reviewed = try XCTUnwrap(draft.reviewedMeal())
        XCTAssertEqual(reviewed.food?.parts.first?.quantity, 85)
        XCTAssertTrue(try store.meals().isEmpty)
        try store.rememberFood(reviewed, original: nil, loggedGrams: reviewed.grams, loggedKind: .normal)
        let saved = try PenFavoriteMealStore(defaults: defaults).meals()
        XCTAssertEqual(saved.first?.pinned, false)
        XCTAssertTrue(FoodLibrary(meals: saved, recent: []).favorites(in: .frequent, query: "").isEmpty)
        XCTAssertEqual(FoodLibrary(meals: saved, recent: []).favorites(in: .products, query: ""), saved)
        XCTAssertEqual(saved.first?.food?.photoCorrections, ["appelsin": mandarin.foodID])
        XCTAssertEqual(FoodReview.rankedChoices(choices, label: "Appelsin", dishes: saved), [mandarin, orange])
        XCTAssertEqual(FoodReview.rankedChoices([orange], label: "Appelsin", dishes: saved), [orange])
        XCTAssertEqual(FoodReview.rankedChoices(choices, label: "Ukendt", dishes: saved), choices)
        var contradictory = reviewed
        contradictory.food?.photoCorrections = ["appelsin": orange.foodID]
        XCTAssertEqual(FoodReview.rankedChoices(choices, label: "Appelsin", dishes: saved + [contradictory]), choices)
        let again = FoodReview(label: .init(), meals: saved, items: [ambiguous])
        XCTAssertNil(again.reviewedMeal())
    }

    private func skyrDraft() -> FoodReview {
        let label = FoodLabelRead(barcode: bottle.barcode, basis: .init(carbs: 4, amount: 100, unit: .g),
                                  evidence: "Pr. 100 g · Kulhydrat 4,0 g", packageAmount: 1000)
        var product = FoodReview(label: label, meals: [])
        product.title = "Skyr med vanilje"
        product.lines[0].quantity = "200"
        return product
    }

    func testCompanionShortcutsUseOnlyTheSelectedFoodAndNeverCopyThePortion() throws {
        let berries = try XCTUnwrap(FoodReference.lookup("blåbær"))
        var saved = skyrDraft()
        saved.addIngredient(FoodLine(ingredient: berries))
        saved.lines[1].quantity = "21"
        let breakfast = try XCTUnwrap(saved.reviewedMeal())

        var today = skyrDraft()
        today.lines[0].quantity = "175"
        let matches = today.companionFoods(in: [breakfast, breakfast])
        XCTAssertEqual(matches, [berries])
        today.addIngredient(FoodLine(ingredient: try XCTUnwrap(matches.first)))
        XCTAssertEqual(today.lines.map(\.quantity), ["175", ""])
        XCTAssertNil(today.reviewedMeal())
        XCTAssertEqual(today.pendingPhotoInput?.id, today.lines[1].id)
        today.lines[1].quantity = "13"
        XCTAssertTrue(today.companionFoods(in: [breakfast]).isEmpty)
        XCTAssertEqual(today.reviewedMeal()?.food?.parts.map(\.quantity), [175, 13])
        XCTAssertEqual(breakfast.food?.parts.map(\.quantity), [200, 21])
    }

    func testCompanionsDoNotGuessWithIncompleteOrDifferentDeclarations() throws {
        var saved = skyrDraft()
        saved.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        saved.lines[1].quantity = "21"
        var meal = try XCTUnwrap(saved.reviewedMeal())
        var draft = skyrDraft()
        draft.unresolved = true
        XCTAssertTrue(draft.companionFoods(in: [meal]).isEmpty)
        XCTAssertEqual(draft.nextStep, "Vælg deklaration for varen")
        draft.unresolved = false
        draft.lines[0].quantity = ""
        XCTAssertTrue(draft.companionFoods(in: [meal]).isEmpty)
        XCTAssertEqual(draft.nextStep, "Vælg eller skriv din mængde")
        draft.lines[0].quantity = "200"
        draft.lines[0].carbs = "6"
        XCTAssertTrue(draft.companionFoods(in: [meal]).isEmpty)
        meal.food?.correctedGrams = 15
        XCTAssertTrue(skyrDraft().companionFoods(in: [meal]).isEmpty)
    }

    func testLibrarySearchFindsProductsAndIngredientsWithoutAssumingWeights() throws {
        let skyr = try XCTUnwrap(skyrDraft().reviewedMeal())
        var review = FoodReview(label: .init(), meals: [])
        let product = try XCTUnwrap(FoodLine(product: skyr))
        review.addIngredient(product)
        XCTAssertEqual(review.lines.count, 1)
        XCTAssertEqual(review.lines[0].quantity, "")
        XCTAssertEqual(review.lines[0].carbs, "4")
        XCTAssertNil(review.reviewedMeal())
        review.lines[0].quantity = "200"
        let berries = try XCTUnwrap(FoodReference.lookup("blåbær"))
        review.addIngredient(FoodLine(ingredient: berries))
        XCTAssertNil(review.reviewedMeal())
        review.lines[1].quantity = "21"
        review.title = "Morgenmad"
        let dish = try XCTUnwrap(review.reviewedMeal())
        XCTAssertNil(dish.food?.barcode)
        XCTAssertNil(FoodLine(product: dish))
        let manual = PenFavoriteMeal(name: "Supplerende", grams: 20, kind: .normal)
        let library = FoodLibrary(meals: [skyr, dish, manual], recent: [])
        XCTAssertEqual(library.favorites(in: .frequent, query: "BLÅBÆR skyr"), [dish])
        XCTAssertEqual(library.favorites(in: .frequent, query: "skyr + blaabaer"), [dish])
        XCTAssertEqual(library.favorites(in: .frequent, query: "blåbær med skyr"), [dish])
        XCTAssertTrue(library.favorites(in: .frequent, query: " + ").isEmpty)
        XCTAssertEqual(library.favorites(in: .recipes, query: try XCTUnwrap(skyr.food?.barcode)), [skyr])
        XCTAssertEqual(library.favorites(in: .products, query: "blaabaer"), [dish])
        XCTAssertTrue(FoodLibrary.references("blaabaer").contains(berries))
        var prioritized = dish
        prioritized.pinned = true
        var hidden = skyr
        hidden.pinned = false
        let favorites = FoodLibrary(meals: [prioritized, hidden, manual], recent: [])
        XCTAssertEqual(favorites.favorites(in: .frequent, query: ""), [prioritized, manual])
        XCTAssertEqual(favorites.favorites(in: .products, query: ""), [hidden])
        XCTAssertEqual(library.favorites(in: .products, query: ""), [skyr])
        XCTAssertEqual(library.favorites(in: .recipes, query: ""), [dish, manual])
        XCTAssertEqual(FoodLibrary.products(library.meals, matching: "vanilje"), [skyr])
        XCTAssertTrue(FoodReference.search("blåbær").contains(berries))
        let old = try XCTUnwrap(FoodReview(libraryMeal: manual))
        XCTAssertEqual(old.lines[0].servingChoices.map(\.1), [0.5, 1, 2])
        XCTAssertTrue(product.servingChoices.isEmpty)
        let bread = FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("Rugbrød med frø og kerner")))
        XCTAssertEqual(bread.servingChoices.map(\.1), [25, 50, 100])
        XCTAssertEqual(bread.quantity, "")
    }

    func testSaveIngredientSeparatelyPreservesPackageAndNeverChangesTheDish() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var review = skyrDraft()
        let productID = review.lines[0].id
        let berries = FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær")))
        review.addIngredient(berries)
        XCTAssertNil(review.separateProduct(berries.id, excluding: []))
        review.lines[1].quantity = "21"
        let dish = try XCTUnwrap(review.reviewedMeal())
        XCTAssertNil(dish.food?.barcode)
        XCTAssertNil(dish.food?.packageAmount)
        let product = try review.saveSeparateProduct(productID, in: store)
        XCTAssertEqual(product.food?.barcode, bottle.barcode)
        XCTAssertEqual(product.food?.packageAmount, 1000)
        XCTAssertEqual(product.food?.parts.map(\.quantity), [200])
        XCTAssertEqual(product.grams, 8)
        XCTAssertNil(review.original)
        XCTAssertEqual(review.reviewedMeal()?.food, dish.food)
        XCTAssertThrowsError(try review.saveSeparateProduct(productID, in: store))
        XCTAssertEqual(try store.meals(), [product])
        let extra = try review.saveSeparateProduct(berries.id, in: store)
        XCTAssertNil(extra.food?.barcode)
        XCTAssertNil(extra.food?.packageAmount)
        XCTAssertEqual(extra.food?.parts.map(\.quantity), [21])
        try review.saveRecipe(named: dish.name, in: store)
        XCTAssertEqual(try store.meals().count, 3)
        XCTAssertEqual(review.original?.food, dish.food)
    }

    func testSeparateProductCannotCarryAChangedLabelOrUnconfirmedEntry() throws {
        var review = skyrDraft()
        let id = review.lines[0].id
        review.lines[0].quantity = ""
        review.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        XCTAssertNil(review.separateProduct(id, excluding: []))
        review.lines[0].quantity = "175"
        XCTAssertEqual(review.separateProduct(id, excluding: [])?.food?.barcode, bottle.barcode)
        XCTAssertEqual(review.separateProduct(id, excluding: [])?.grams, 7)
        review.needsConfirmationOfCode = true
        XCTAssertNil(review.separateProduct(id, excluding: []))
        review.needsConfirmationOfCode = false
        review.lines[0].carbs = "5"
        XCTAssertNil(review.separateProduct(id, excluding: []))
        review.lines[0].carbs = "4"
        review.lines[0].name = "Ændret vare"
        XCTAssertNil(review.separateProduct(id, excluding: []))
        review.removeIngredient(id)
        XCTAssertNil(review.separateProduct(id, excluding: []))
    }

    func testExplicitRecipeEditingCopiesOrReplacesAndChecksSnapshot() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var review = skyrDraft()
        try review.saveRecipe(named: "Skyr", in: store)
        let skyr = try XCTUnwrap(review.original)
        XCTAssertThrowsError(try review.saveRecipe(named: "Anden vare", in: store))
        review.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        XCTAssertThrowsError(try review.saveRecipe(named: "Ufærdig", in: store))
        review.lines[1].quantity = "21"
        try review.saveRecipe(named: "Skyr med blåbær", in: store)
        let original = try XCTUnwrap(review.original)
        review.lines[1].quantity = "35"
        try review.saveRecipe(named: "Ekstra bær", in: store)
        let copy = try XCTUnwrap(review.original)
        XCTAssertEqual(copy.pinned, true)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(try store.meals(), [skyr, original, copy])
        var edit = try XCTUnwrap(FoodReview(libraryMeal: original))
        let first = edit.lines[0].id
        edit.replaceIngredient(lineID: first, with: skyr)
        XCTAssertNil(edit.reviewedMeal())
        XCTAssertEqual(edit.lines[1].quantity, "21")
        edit.lines[0].quantity = "175"
        try edit.saveRecipe(named: "Rettet", replacing: original, kind: .slow, split: false, in: store)
        let updated = try XCTUnwrap(edit.original)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.food?.parts.map(\.quantity), [175, 21])
        XCTAssertFalse(updated.prefersMealSplit)
        XCTAssertThrowsError(try edit.saveRecipe(named: "Forældet", replacing: original, in: store))
        edit.removeIngredient(edit.lines[1].id)
        XCTAssertNil(edit.original)
        XCTAssertEqual(edit.reviewedMeal()?.grams, 7)
        XCTAssertEqual(try store.meals(), [skyr, updated, copy])
        try store.delete(id: updated.id)
        XCTAssertThrowsError(try edit.saveRecipe(named: "Slettet", replacing: updated, in: store))
    }

    func testConfirmedScanRecallsLastWeightSeparatelyFromSavedRecipe() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var product = skyrDraft()
        try product.saveRecipe(named: "Vaniljeskyr", in: store)
        product.lines[0].quantity = "250"
        let latest = try XCTUnwrap(product.reviewedMeal())
        try store.rememberFood(latest, original: product.original, loggedGrams: 11, loggedKind: .normal)
        let saved = try XCTUnwrap(store.meals().first)
        XCTAssertEqual(saved.grams, 8)
        XCTAssertEqual(FoodReview(libraryMeal: saved)?.lines[0].quantity, "200")
        var scan = FoodReview(label: .init(barcode: bottle.barcode), meals: [saved])
        XCTAssertTrue(scan.lines[0].quantity.isEmpty)
        XCTAssertNil(scan.reviewedMeal())
        scan.choosePreviousPackagePortion()
        XCTAssertEqual(scan.lines[0].quantity, "250")
        XCTAssertEqual(scan.original, saved)
        XCTAssertNil(scan.reviewedMeal())
        XCTAssertEqual(scan.previousGrams, 11)
        let berries = FoodPlateItem(name: "Blåbær, rå")
        var photo = FoodReview(label: .init(), meals: [], items: [berries])
        photo.lines[0].quantity = "21"
        try photo.saveRecipe(named: "Bær", in: store)
        photo.lines[0].quantity = "35"
        let meal = try XCTUnwrap(photo.reviewedMeal())
        try store.rememberFood(meal, original: photo.original, loggedGrams: meal.grams, loggedKind: .normal)
        let library = try store.meals()
        let favorite = try XCTUnwrap(library.last)
        XCTAssertEqual(FoodReview(libraryMeal: favorite)?.lines[0].quantity, "21")
        var suggestion = FoodReview(label: .init(), meals: library, items: [berries])
        XCTAssertNil(suggestion.reviewedMeal())
        suggestion.lines[0].chooseFraction(1)
        XCTAssertEqual(suggestion.lines[0].quantity, "35")
    }

    func testLibraryPortionSurvivesLogWithoutRewritingFavoriteOrCreatingNewOnes() async throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: id)
        }
        let store = PenFavoriteMealStore(defaults: defaults)
        let metadata = MealPlanMetadataStore(directory: folder)
        let model = PenDoseCalculatorViewModel(coreDataManager: CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName),
            logJournal: .init(directory: folder), metadataStore: metadata,
            profileProvider: { .prefilledUnconfirmed }, sourceReadyOverride: { true }, mealShortcutDefaults: defaults)
        defer { model.stop() }
        var recipe = skyrDraft()
        recipe.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        recipe.lines[1].quantity = "21"
        try recipe.saveRecipe(named: "Skyr med blåbær", in: store)
        let standard = try XCTUnwrap(recipe.original)
        XCTAssertEqual(standard.grams, 10.205, accuracy: 0.0051)
        var draft = try XCTUnwrap(FoodReview(libraryMeal: standard))
        draft.lines[1].quantity = "35"
        model.insulinToLogText = "1,5"
        XCTAssertTrue(model.useLibraryPortion(try XCTUnwrap(draft.reviewedMeal(forCalculator: true)), original: standard))
        XCTAssertEqual(model.insulinToLogText, "1,5")
        var unpinned = standard
        unpinned.pinned = false
        model.favoritesDidChange([unpinned])
        XCTAssertEqual(model.selectedFavorite?.food?.parts.map(\.quantity), [200, 35])
        XCTAssertEqual(model.currentFavoriteID, standard.id)
        model.favoritesDidChange([standard])
        var reopened = try XCTUnwrap(model.ingredientReview())
        XCTAssertEqual(reopened.lines.map(\.quantity), ["200", "35"])
        XCTAssertTrue(model.updateIngredients(try XCTUnwrap(reopened.reviewedMeal(forCalculator: true)), original: standard))
        XCTAssertTrue(try metadata.allMetadata().isEmpty)
        XCTAssertEqual(model.currentFavoriteID, standard.id)
        model.insulinToLogText = "0"
        XCTAssertFalse(model.requestLog())
        let uuid = try XCTUnwrap(model.confirmationDraft?.operation.mealUUID)
        let confirmed = await model.confirmLog()
        XCTAssertTrue(confirmed)
        let plan = try XCTUnwrap(metadata.metadata(for: uuid))
        XCTAssertEqual(plan.food?.parts.map(\.quantity), [200, 35])
        XCTAssertEqual(try XCTUnwrap(plan.lastStoredMealGrams), 11.675, accuracy: 0.0051)
        XCTAssertEqual(plan.favoriteID, standard.id)
        XCTAssertEqual(try store.meals(), [standard])
        reopened.removeIngredient(reopened.lines[1].id)
        XCTAssertTrue(model.useLibraryPortion(try XCTUnwrap(reopened.reviewedMeal(forCalculator: true)), original: nil))
        XCTAssertNil(model.currentFavoriteID)
        model.insulinToLogText = "0"
        XCTAssertFalse(model.requestLog())
        let second = await model.confirmLog()
        XCTAssertTrue(second)
        XCTAssertEqual(try store.meals(), [standard])
    }

    func testLabelBecomesAnIngredientWithoutTakingOverTheProductBarcode() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let skyr = try XCTUnwrap(skyrDraft().reviewedMeal())
        try store.save(skyr)
        var draft = FoodReview(label: .init(barcode: bottle.barcode), meals: [skyr])
        draft.choosePreviousPackagePortion()
        let berries = FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær")))
        draft.needsConfirmationOfCode = true
        draft.addIngredient(berries)
        XCTAssertEqual(draft.lines.count, 1)
        draft.needsConfirmationOfCode = false
        draft.unresolved = true
        draft.addIngredient(berries)
        XCTAssertTrue(draft.isPackage)
        draft.unresolved = false
        draft.addIngredient(berries)
        XCTAssertNil(draft.original)
        XCTAssertFalse(draft.isPackage)
        XCTAssertEqual(draft.lines.first?.name, skyr.name)
        XCTAssertEqual(draft.lines.first?.quantity, "200")
        XCTAssertEqual(draft.lines.last?.quantity, "")
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertThrowsError(try draft.saveDish(in: store))
        draft.lines[1].quantity = "21"
        draft.title = "Skyr med blåbær"
        try draft.saveDish(in: store)
        XCTAssertThrowsError(try draft.saveDish(in: store))
        let library = try store.meals()
        XCTAssertEqual(library.count, 2)
        XCTAssertEqual(FoodPortion.product(bottle.barcode, in: library), skyr)
        let dish = try XCTUnwrap(library.last)
        XCTAssertEqual(dish, draft.original)
        XCTAssertEqual(dish.name, draft.title)
        XCTAssertNil(dish.food?.barcode)
        XCTAssertNil(dish.food?.packageAmount)
        XCTAssertEqual(dish.food?.parts.map(\.quantity), [200, 21])
        XCTAssertEqual(dish.food?.parts.map(\.basis.carbs), [4, 10.5])
        XCTAssertEqual(dish.ingredientSummary, "200 g Skyr med vanilje · 21 g Blåbær, rå")
        var differentDefault = dish
        differentDefault.grams = 20
        XCTAssertNil(differentDefault.ingredientSummary)
        XCTAssertEqual(dish.grams, 10.205, accuracy: 0.0051)
        XCTAssertEqual(draft.reviewedMeal()?.id, dish.id)
    }

    func testReopenIngredientsFromCalculatorPreservesDraftAndSavesOneDish() async throws {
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
        XCTAssertNil(model.ingredientReview())
        var product = try XCTUnwrap(skyrDraft().reviewedMeal())
        product.draftThumbnail = Data([1, 2])
        XCTAssertTrue(model.useScannedFood(product, original: nil))
        model.insulinToLogText = "1,5"
        model.mealKind = .slow
        var draft = try XCTUnwrap(model.ingredientReview())
        XCTAssertNil(draft.original)
        draft.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("Blåbær, rå"))))
        draft.lines[1].quantity = "21"
        draft.title = "Skyr med blåbær"
        try draft.saveDish(in: store)
        XCTAssertTrue(try metadata.allMetadata().isEmpty)
        XCTAssertEqual(model.selectedFavorite, product)
        XCTAssertEqual(model.carbohydratesText, "8")
        let dish = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
        XCTAssertTrue(model.updateIngredients(dish, original: draft.original))
        XCTAssertNotNil(model.selectedFavorite?.draftIngredients)
        XCTAssertEqual(model.selectedFavorite?.draftThumbnail, product.draftThumbnail)
        XCTAssertEqual(model.insulinToLogText, "1,5")
        XCTAssertEqual(model.mealKind, .slow)
        XCTAssertEqual(model.carbohydratesText, dish.gramsInput)
        model.insulinToLogText = "0"
        XCTAssertFalse(model.requestLog())
        XCTAssertNotNil(model.confirmationDraft)
        XCTAssertNil(model.ingredientReview())
        XCTAssertFalse(model.updateIngredients(product, original: nil))
        let logged = await model.confirmLog()
        XCTAssertTrue(logged)
        let library = try store.meals()
        XCTAssertEqual(library.map(\.id), [dish.id])
        XCTAssertNil(library.first?.draftThumbnail)
        XCTAssertNil(library.first?.draftIngredients)
        XCTAssertTrue(model.useFavoriteMeal(try XCTUnwrap(library.first)))
        var reopened = try XCTUnwrap(model.ingredientReview())
        XCTAssertEqual(reopened.lines.map(\.quantity), ["200", "21"])
        reopened.lines[1].quantity = "40"
        XCTAssertEqual(reopened.reviewedMeal()?.grams, 12.2)
        XCTAssertEqual(try store.meals(), library)
    }

    func testPhotoSkyrCanBeChosenAndExtendedWithBerries() throws {
        let options = FoodReference.ingredientChoices("yoghurt")
        let skyr = try XCTUnwrap(options.first { $0.foodID == 1693 })
        XCTAssertTrue(options.contains { $0.foodID == 12 })
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "yoghurt")])
        draft.choosePhotoAlternative(skyr, meals: [])
        draft.lines[0].quantity = "200"
        let single = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
        var edit = try XCTUnwrap(FoodReview(editing: single, original: nil))
        edit.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        edit.lines[1].quantity = "21"
        let mixed = try XCTUnwrap(edit.reviewedMeal())
        XCTAssertTrue(mixed.name.contains("Blåbær"))
        XCTAssertEqual(mixed.grams, 10.205, accuracy: 0.0051)
        XCTAssertEqual(mixed.food?.photoCorrections?["yoghurt"], 1693)
    }

    func testReopenWithoutBarcodeAndChangeToppingStillNeedsWeight() throws {
        var product = skyrDraft()
        product.label.barcode = nil
        let meal = try XCTUnwrap(product.reviewedMeal(forCalculator: true))
        var draft = try XCTUnwrap(FoodReview(editing: meal, original: nil))
        XCTAssertEqual(draft.lines.first?.name, product.title)
        let berries = FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær")))
        draft.addIngredient(berries)
        draft.replaceFood(lineID: berries.id, with: try XCTUnwrap(FoodReference.lookup("Æble, råt")))
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertTrue(draft.lines[1].quantity.isEmpty)
        draft.lines[1].quantity = "21"
        XCTAssertTrue(try XCTUnwrap(draft.reviewedMeal()).name.contains("Æble"))
        XCTAssertEqual(draft.lines[0].quantity, "200")
        XCTAssertNil(draft.portion?.packageAmount)
    }

    func testIngredientEditorRetainsPhotoEstimateOnlyInTheLiveDraft() throws {
        var item = FoodPlateItem(name: "Æble, råt", estimatedGrams: 135)
        item.thumbnail = Data([1, 2, 3])
        let draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNotNil(draft.lines.first?.thumbnail)
        let meal = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
        var edit = try XCTUnwrap(FoodReview(editing: meal, original: nil))
        XCTAssertEqual(edit.lines.first?.portionSource, .photo)
        XCTAssertNil(edit.lines.first?.thumbnail)
        edit.lines[0].quantity = "140"
        XCTAssertNil(edit.lines.first?.portionSource)
        let saved = try JSONDecoder().decode(PenFavoriteMeal.self, from: JSONEncoder().encode(meal))
        XCTAssertNil(saved.draftIngredients)
    }

    func testSavedDeclarationAndNewLabelSendTheDisplayedBasisToBolusAfterDifferentLoggedScan() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = PenFavoriteMealStore(defaults: defaults)
        let model = PenDoseCalculatorViewModel(
            coreDataManager: CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName),
            logJournal: PenDoseLogJournal(directory: folder), metadataStore: MealPlanMetadataStore(directory: folder),
            profileProvider: { .prefilledUnconfirmed }, mealShortcutDefaults: defaults)
        defer { model.stop() }
        func label(_ carbs: Double) -> FoodLabelRead {
            FoodLabelRead(barcode: bottle.barcode, basis: .init(carbs: carbs, amount: 100, unit: .ml), packageAmount: 250)
        }
        var standard = FoodReview(label: label(8), meals: [])
        standard.title = "Demodrik"
        standard.lines[0].quantity = "200"
        let favorite = try XCTUnwrap(standard.reviewedMeal())
        try store.save(favorite)
        var scan = FoodReview(label: label(5), meals: try store.meals())
        XCTAssertTrue(scan.unresolved)
        scan.useLabel()
        scan.lines[0].quantity = "200"
        let logged = try XCTUnwrap(scan.reviewedMeal())
        try store.rememberFood(logged, original: scan.original, loggedGrams: 11, loggedKind: .normal)
        let library = try store.meals()
        XCTAssertEqual(library.first?.lastScan?.correctedGrams, 11)
        let conflict = FoodReview(label: label(9), meals: library)
        XCTAssertTrue(conflict.unresolved)
        XCTAssertEqual(conflict.original?.food?.parts.first?.basis, label(8).basis)
        XCTAssertNil(conflict.reviewedMeal(forCalculator: true))
        for useSaved in [true, false] {
            var draft = conflict
            if useSaved { draft.useSavedDeclaration() } else { draft.useLabel() }
            XCTAssertEqual(draft.usedSavedDeclaration, useSaved)
            XCTAssertEqual(draft.lines[0].declaration, label(useSaved ? 8 : 9).basis)
            XCTAssertNil(draft.previousPackagePortion)
            XCTAssertTrue(draft.lines[0].quantity.isEmpty)
            XCTAssertNil(draft.reviewedMeal())
            draft.lines[0].quantity = "200"
            XCTAssertNil(draft.previousGrams)
            let meal = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
            XCTAssertTrue(model.useScannedFood(meal, original: draft.original))
            XCTAssertEqual(model.carbohydratesText, useSaved ? "16" : "18")
            XCTAssertEqual(FoodReview(editing: meal, original: draft.original)?.reviewedMeal()?.grams, meal.grams)
        }
        XCTAssertEqual(try store.meals(), library)

        var barcode = FoodReview(label: .init(barcode: bottle.barcode), meals: library)
        XCTAssertTrue(barcode.unresolved)
        XCTAssertEqual(barcode.previousDeclaration, label(5).basis)
        barcode.usePreviousDeclaration()
        XCTAssertTrue(barcode.usedSavedDeclaration)
        XCTAssertTrue(barcode.lines[0].quantity.isEmpty)
        barcode.lines[0].quantity = "200"
        XCTAssertEqual(barcode.reviewedMeal()?.grams, 10)
        XCTAssertTrue(FoodReview(label: label(5), meals: library).unresolved)
        var again = FoodReview(label: label(8), meals: library)
        XCTAssertFalse(again.unresolved)
        XCTAssertNil(again.previousPackagePortion)
        again.lines[0].quantity = "200"
        XCTAssertEqual(again.reviewedMeal()?.grams, 16)
    }

    func testChoosingDeclarationRestoresItsOwnUnitAndSizeAndDiscardsOldCorrection() throws {
        let favorite = try XCTUnwrap(skyrDraft().reviewedMeal())
        var conflict = FoodReview(label: bottle, meals: [favorite])
        XCTAssertTrue(conflict.unresolved)
        conflict.useLabel()
        XCTAssertEqual(conflict.package, 500)
        XCTAssertEqual(conflict.lines[0].unit, .ml)
        conflict.lines[0].quantity = "200"
        XCTAssertTrue(conflict.correctTotal("14"))
        conflict.useSavedDeclaration()
        XCTAssertEqual(conflict.package, 1000)
        XCTAssertEqual(conflict.lines[0].unit, .g)
        XCTAssertNil(conflict.useCorrection)
        XCTAssertNil(conflict.lastCorrection)
        XCTAssertTrue(conflict.lines[0].quantity.isEmpty)
        conflict.lines[0].quantity = "200"
        XCTAssertEqual(conflict.reviewedMeal()?.grams, 8)
        XCTAssertEqual(conflict.original, favorite)
        var recent = favorite
        recent.lastScan = favorite.food
        recent.lastScan?.packageAmount = 330
        var barcode = FoodReview(label: .init(barcode: bottle.barcode), meals: [recent])
        XCTAssertTrue(barcode.unresolved)
        barcode.usePreviousDeclaration()
        XCTAssertEqual(barcode.package, 330)
        XCTAssertTrue(barcode.lines[0].quantity.isEmpty)
    }

    func testFrontLookupKeepsLegacyURLUnclassifiedAndRejectsMismatchedMetadata() throws {
        let legacy = Data(#"{"name":"Demo Juice","amount":250,"unit":"ml","carbsPer100":8,"sourceURL":"https://demo.example.com/juice"}"#.utf8)
        let old = try JSONDecoder().decode(FoodPackageProduct.self, from: legacy)
        XCTAssertTrue(old.valid)
        XCTAssertNil(old.sourceKind)
        XCTAssertNil(old.lookupReason)
        var typed = old
        typed.sourceKind = .manufacturer
        XCTAssertFalse(typed.valid)
        typed.sourceKind = .retailer
        XCTAssertFalse(typed.valid)
        var failed = FoodPackageProduct(name: "Demo Juice", amount: 250, unit: .ml, carbsPer100: nil,
                                        sourceURL: nil, lookupReason: .technical, lookupToken: String(repeating: "a1", count: 32))
        XCTAssertTrue(failed.valid)
        failed.lookupReason = .noSource
        XCTAssertFalse(failed.valid)
        failed.lookupReason = .technical
        failed.lookupToken = String(repeating: "Z", count: 64)
        XCTAssertFalse(failed.valid)
        failed.lookupToken = nil
        failed.sourceName = "Demo Juice"
        XCTAssertFalse(failed.valid)
    }

    func testFrontNameMatchesCaseSpacingAndDanishCompoundsOnly() {
        for wording in ["KINGSWAY Multi  Frugtdrik", "Kingsway Multi-Frugtdrik", "Kingsway Multi Frugt Drik"] {
            XCTAssertTrue(FoodPackageProduct.sameName(wording, "  Kingsway  MultifrugtDrik "), wording)
        }
        for other in ["King Sway Multifrugtdrik", "Kingsway Multifrugtdrik Zero", "Kingsway Multifrugtjuice",
                      "Kingsway Multi Frugtdrik Light", "Kingsway Frugtdrik", "Kingsway Multifrugt-dr ik"] {
            XCTAssertFalse(FoodPackageProduct.sameName(other, "KINGSWAY Multi Frugtdrik"), other)
        }
        XCTAssertTrue(FoodPackageProduct.sameName("DEMO Æble Juice", "Demo Æblejuice"))
        XCTAssertTrue(FoodPackageProduct.sameName("Arla Protein FOOD TOGO Chocolate Caramel",
                                                   "Arla Protein Food To Go Chocolate Caramel"))
        XCTAssertFalse(FoodPackageProduct.sameName("Arla Protein FOOD TOGO Peach Mango",
                                                    "Arla Protein Food To Go Chocolate Caramel"))
        XCTAssertFalse(FoodPackageProduct.sameName("Demo Æblejuice", "Demo Aeblejuice"))
    }

    func testFrontRecognitionSuggestsSavedItemWithoutCopyingItsBarcodeOrServing() throws {
        let basis = FoodBasis(carbs: 8, amount: 100, unit: .ml)
        let food = FoodPortion(barcode: bottle.barcode, packageAmount: 250,
                               parts: [.init(name: "Juice", basis: basis, quantity: 125)], packageSource: .panel)
        var favorite = PenFavoriteMeal(name: "Demo Æblejuice", grams: 10, kind: .normal, food: food)
        let read = FoodLabelRead().combining(.init(name: "DEMO   Æble Juice", amount: nil, unit: nil,
                                                   carbsPer100: nil, sourceURL: nil, lookupReason: .noSource))
        XCTAssertEqual(read.savedFrontMatch(in: [favorite]), favorite)
        XCTAssertNil(read.barcode)
        XCTAssertNil(read.basis)
        XCTAssertNil(read.packageAmount)
        XCTAssertNil(read.savedFrontMatch(in: [favorite, favorite]))
        let candidate = try XCTUnwrap(FoodFrontChoice(front: read, meals: [favorite]))
        XCTAssertNil(candidate.draft.reviewedMeal(forCalculator: true))
        let half = try XCTUnwrap(candidate.meal(quantity: 125, panelConfirmed: false, checking: [favorite]))
        XCTAssertNil(half.food?.barcode)
        XCTAssertEqual(half.grams, 10)
        XCTAssertNil(candidate.meal(quantity: 125, panelConfirmed: false, checking: []))
        favorite.food?.barcode = nil
        XCTAssertEqual(read.savedFrontMatch(in: [favorite]), favorite)
        var stale = favorite
        stale.lastScan = favorite.food
        stale.lastScan?.parts[0].basis.carbs = 12
        XCTAssertNil(read.savedFrontMatch(in: [stale]))
        stale = favorite
        stale.food?.correctedGrams = 10
        XCTAssertNil(read.savedFrontMatch(in: [stale]))
        stale = favorite
        stale.food?.parts[0].aiNutrition = true
        XCTAssertNil(read.savedFrontMatch(in: [stale]))
    }

    func testFrontConflictingCodesUnitsSizesVariantsAndDeclarationsVetoReuse() {
        let basis = FoodBasis(carbs: 8, amount: 100, unit: .ml)
        let food = FoodPortion(barcode: bottle.barcode, packageAmount: 250,
                               parts: [.init(name: "Drik", basis: basis, quantity: 250)], packageSource: .panel)
        let saved = PenFavoriteMeal(name: "Demo Drik", grams: 20, kind: .normal, food: food)
        let read = FoodLabelRead().combining(.init(name: saved.name, amount: 250, unit: .ml, carbsPer100: nil, sourceURL: nil))
        for change: (inout FoodLabelRead) -> Void in [
            { $0.barcode = "96385074" }, { $0.packageAmount = 500 }, { $0.variantMarks.insert("zero") },
            { $0.packMarks.insert(.init(amount: 250, unit: .g)) },
            { $0.basis = .init(carbs: 4, amount: 100, unit: .ml) },
            { $0.product?.lookupReason = .unknownVariant }, { $0.product?.lookupReason = .variantConflict },
            { $0.product?.lookupReason = .unitConflict }, { $0.product?.lookupReason = .sizeConflict }
        ] {
            var other = read
            change(&other)
            XCTAssertNotNil(other.conflict(with: saved))
            XCTAssertNil(other.savedFrontMatch(in: [saved]))
            XCTAssertNil(FoodFrontChoice(front: other, meals: [saved]))
        }
    }

    func testFrontOCRKeepsOnlyMatchingLocalNameAndCompleteVolumeRows() throws {
        func fragment(_ text: String, _ y: CGFloat, _ confidence: Float = 1) -> FoodLabelReader.Fragment {
            .init(text: text, box: .init(x: 0.3, y: y, width: 0.4, height: 0.05), confidence: confidence)
        }
        let shelf = ["Demo Æblejuice", "Demo Æblejuice Zero"]
        let name = [fragment("DEMO", 0.7), fragment("Æble Juice", 0.6)]
        func scan(_ rows: [FoodLabelReader.Fragment]) -> FoodLabelRead {
            FoodLabelReader.analyze(fragments: rows, barcodes: [], savedNames: shelf)
        }
        let local = scan(name + [fragment("0,25 L", 0.08)])
        XCTAssertEqual(local.savedFrontName, shelf[0])
        XCTAssertEqual(local.suggestedPack, .init(amount: 250, unit: .ml))
        XCTAssertNil(local.product)
        XCTAssertNil(local.barcode)
        XCTAssertNil(local.evidence)
        XCTAssertNil(local.basis)
        XCTAssertEqual(scan(name + [fragment("ZERO", 0.5)]).savedFrontName, shelf[1])
        let badge = FoodLabelReader.Fragment(text: "ZERO", box: .init(x: 0.35, y: 0.49, width: 0.08, height: 0.03))
        let zero = FoodLabelReader.analyze(fragments: name + [badge], barcodes: [], savedNames: [shelf[0]])
        XCTAssertNil(zero.savedFrontName)
        XCTAssertTrue(zero.variantMarks.contains("zero"))
        let standard = FoodPackageProduct(name: shelf[0], amount: 250, unit: .ml, carbsPer100: 8, sourceURL: nil)
        XCTAssertEqual(zero.combining(standard).frontConflict, .variantConflict)
        XCTAssertNil(zero.combining(standard).basis)
        XCTAssertNil(scan(name + [fragment("Light", 0.5)]).savedFrontName)
        XCTAssertNil(scan([fragment("Demo", 0.7), fragment("Æble Juice", 0.6, 0.3)]).savedFrontName)
        XCTAssertNil(scan(name + [fragment("1", 0.08, 0.3), fragment("250 ml", 0.08)]).suggestedPack)
        XCTAssertNil(scan(name + [fragment("30 g protein", 0.08)]).suggestedPack)
        XCTAssertNil(scan([fragment("Demo Protein", 0.7), fragment("30 g", 0.08)]).suggestedPack)
        let blocked = scan(name + [fragment("Patient", 0.02)])
        XCTAssertNotNil(blocked.sharingBlock)
        XCTAssertNil(blocked.savedFrontName)
        XCTAssertNil(blocked.suggestedPack)
        let back = FoodLabelFollowUp(name: shelf[0], code: nil, pack: local.suggestedPack)
        let ok = back.draft(read: .init(basis: .init(carbs: 7, amount: 100, unit: .ml)), meals: [])
        XCTAssertEqual(ok.package, 250)
        XCTAssertNil(ok.reviewedMeal())
        let mismatch = back.draft(read: .init(basis: .init(carbs: 7, amount: 100, unit: .g)), meals: [])
        XCTAssertNil(mismatch.package)
        XCTAssertEqual(mismatch.label.frontConflict, .unitConflict)
    }

    func testRetailerAliasNeverCountsAsAnObservedSizeOrAnExactSavedName() {
        var proposal = FoodPackageProduct(name: "Demo Multi Frugtdrik", amount: 250, unit: .ml, carbsPer100: 8,
            sourceURL: URL(string: "https://prej.dk/produkt/demo"), lookupReason: .sizeMissing,
            sourceKind: .retailer, sourceName: "Demo Multifrugtjuice")
        XCTAssertTrue(proposal.valid)
        let label = FoodLabelRead().combining(proposal)
        XCTAssertNil(label.suggestedPack)
        XCTAssertNil(label.frontConflict)
        XCTAssertEqual(label.basis?.carbs, 8)
        XCTAssertNil(FoodReview(label: label, meals: []).reviewedMeal())
        proposal.sourceName = "Demo Multifrugtjuice Zero"
        let conflict = FoodLabelRead().combining(proposal)
        XCTAssertEqual(conflict.frontConflict, .variantConflict)
        XCTAssertNil(conflict.basis)
        XCTAssertNil(conflict.packageAmount)
    }

    func testUncodedRetailProductOffersOnlyMatchingPreviousPortionAndNoAutomaticQuantity() throws {
        let product = FoodPackageProduct(name: "Demo Juice", amount: 250, unit: .ml, carbsPer100: 8,
                                         sourceURL: URL(string: "https://demo.example.com/juice"))
        let label = FoodLabelRead().combining(product)
        var first = FoodReview(label: label, meals: [])
        first.lines[0].quantity = "125"
        let previous = try XCTUnwrap(first.reviewedMeal())
        var again = FoodReview(label: label, meals: [previous])
        XCTAssertEqual(again.original, previous)
        XCTAssertFalse(again.usedSavedDeclaration)
        XCTAssertTrue(again.lines[0].quantity.isEmpty)
        XCTAssertNil(again.reviewedMeal())
        again.choosePreviousPackagePortion()
        XCTAssertEqual(again.reviewedMeal()?.grams, 10)
        XCTAssertNil(again.portion?.barcode)
        XCTAssertNil(FoodReview(label: label, meals: [previous, previous]).original)
        var differentSize = previous
        differentSize.food?.packageAmount = 500
        XCTAssertNil(FoodReview(label: label, meals: [differentSize]).previousPackagePortion)
        var differentCode = previous
        differentCode.food?.barcode = bottle.barcode
        XCTAssertNil(FoodReview(label: label, meals: [differentCode]).previousPackagePortion)
        var estimated = previous
        estimated.food?.parts[0].aiNutrition = true
        XCTAssertNil(FoodReview(label: label, meals: [estimated]).previousPackagePortion)
        var differentUnit = previous
        differentUnit.food?.parts[0].basis.unit = .g
        XCTAssertNil(FoodReview(label: label, meals: [differentUnit]).previousPackagePortion)
    }

    func testKnownBarcodeRestoresPortionWithoutConfusingSimilarProducts() throws {
        var review = FoodReview(label: bottle, meals: [])
        XCTAssertNil(review.portion)
        review.lines[0].quantity = "250"
        review.title = "Frugtdrik"
        let first = try XCTUnwrap(review.reviewedMeal())
        XCTAssertEqual(first.grams, 21.25)
        var saved = FoodReview(label: .init(barcode: bottle.barcode), meals: [first])
        XCTAssertNil(saved.portion)
        saved.choosePreviousPackagePortion()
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
        XCTAssertNil(next.previousGrams)
        next.choosePreviousPackagePortion()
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

    func testPartialMandarinDoesNotPreselectPhotoWeightOrAnEarlierServing() throws {
        let earlier = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Mandarin", count: 1, estimatedGrams: 80)
        ])
        let meal = try XCTUnwrap(earlier.reviewedMeal())
        var fruit = FoodPlateItem(name: "Mandarin", count: 1, isolatedOnFlatSurface: true)
        fruit.applyPhotoPortion(grams: 120, partialFruit: true)
        XCTAssertNil(fruit.count)
        var draft = FoodReview(label: .init(), meals: [meal], items: [fruit], volumeML: 140)
        XCTAssertTrue(draft.lines[0].isPartialFruit)
        XCTAssertEqual(draft.lines[0].proposal?.fullGrams, 120)
        XCTAssertEqual(draft.lines[0].comparison, 80)
        XCTAssertTrue(draft.lines[0].quantity.isEmpty)
        XCTAssertNil(draft.reviewedMeal())
        var quarter = draft
        quarter.lines[0].chooseFraction(0.25)
        XCTAssertEqual(quarter.reviewedMeal()?.grams, 2.49)
        var accepted = draft
        accepted.lines[0].chooseFraction(1)
        XCTAssertEqual(accepted.reviewedMeal()?.grams, 9.96)
        draft.lines[0].quantity = "27"
        let corrected = try XCTUnwrap(draft.reviewedMeal())
        XCTAssertEqual(corrected.food?.parts.first?.quantity, 27)
        XCTAssertEqual(corrected.grams, 2.24)
        XCTAssertEqual(corrected.id, meal.id)
        XCTAssertEqual(meal.food?.parts.first?.quantity, 80)
    }

    func testUncountedCitrusNeedsConfirmationEvenWhenTheNameIsGeneric() throws {
        for label in ["Mandarin", "Klementin", "Citrusfrugt"] {
            for weight in [nil, 120] as [Int?] {
                var fruit = FoodPlateItem(name: label)
                fruit.applyPhotoPortion(grams: weight, partialFruit: false)
                var draft = FoodReview(label: .init(), meals: [], items: [fruit])
                if label != "Mandarin" {
                    draft.choosePhotoAlternative(try XCTUnwrap(FoodReference.lookup("Mandarin")), meals: [])
                }
                XCTAssertTrue(draft.lines[0].savedBasis)
                XCTAssertNil(draft.reviewedMeal())
                XCTAssertEqual(draft.lines[0].proposal?.fullGrams, weight.map { Double($0) })
                draft.lines[0].quantity = "27"
                XCTAssertEqual(draft.reviewedMeal()?.grams, 2.24)
            }
        }
    }

    func testCutFruitNamesDoNotDefaultToWholeOrRememberedFruit() throws {
        for name in ["Mandarinbåde", "Æblebåde", "Bananskiver", "Orange slices", "Kiwiskiver"] {
            var item = FoodPlateItem(name: name, count: 4)
            item.applyPhotoPortion(grams: nil, partialFruit: false)
            XCTAssertTrue(item.isPartialFruit)
            let ref = try XCTUnwrap(FoodReference.lookup(name))
            let whole = FoodReview(label: .init(), meals: [], items: [.init(name: ref.name, estimatedGrams: 85)])
            for library in [[], [try XCTUnwrap(whole.reviewedMeal())]] {
                var draft = FoodReview(label: .init(), meals: library, items: [item])
                XCTAssertNil(draft.lines[0].proposal)
                XCTAssertNil(draft.reviewedMeal())
                draft.replaceFood(lineID: draft.lines[0].id, with: ref)
                XCTAssertNil(draft.reviewedMeal())
                draft.lines[0].quantity = "32,5"
                XCTAssertEqual(draft.reviewedMeal()?.food?.parts.first?.quantity, 32.5)
            }
        }
    }

    func testClementineChoiceAndMixedPlateStillRequirePortionForPieces() throws {
        var item = FoodPlateItem(name: "Klementinbåde")
        item.applyPhotoPortion(grams: 120, partialFruit: false)
        var single = FoodReview(label: .init(), meals: [], items: [item])
        single.choosePhotoAlternative(try XCTUnwrap(single.photoAlternatives.first), meals: [])
        XCTAssertNil(single.reviewedMeal())
        XCTAssertEqual(single.lines.first?.proposal?.fullGrams, 120)
        var mixed = FoodReview(label: .init(), meals: [], items: [item, .init(name: "Gulerod", estimatedGrams: 50)])
        let carrot = mixed.lines[1]
        mixed.replaceFood(lineID: mixed.lines[0].id, with: try XCTUnwrap(FoodReference.lookup("Mandarin")))
        XCTAssertNil(mixed.reviewedMeal())
        mixed.lines[0].quantity = "27"
        XCTAssertEqual(mixed.reviewedMeal()?.grams, 5.34)
        XCTAssertEqual(mixed.lines[1], carrot)
    }

    func testQuarterUsesOriginalPhotoWeightAndCannotFollowAnUnrelatedChoice() throws {
        var item = FoodPlateItem(name: "Mandarin", count: 1)
        item.applyPhotoPortion(grams: 120, partialFruit: false)
        var draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertEqual(draft.reviewedMeal()?.grams, 9.96)
        draft.lines[0].chooseFraction(0.5)
        draft.lines[0].chooseFraction(0.25)
        XCTAssertEqual(draft.lines[0].quantity, "30")
        XCTAssertEqual(draft.reviewedMeal()?.grams, 2.49)
        draft.replaceFood(lineID: draft.lines[0].id, with: try XCTUnwrap(FoodReference.lookup("Æble")))
        XCTAssertNil(draft.reviewedMeal())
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
        XCTAssertNil(again.reviewedMeal())
        again.lines[0].chooseFraction(1)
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
        // A newly available reference may happen to match an older AI guess.
        // Matching numbers alone must not make it an approved declaration.
        var estimate = meal
        estimate.food?.parts[0].aiNutrition = true
        let reviewed = FoodReview(label: .init(), meals: [estimate], items: [carrot])
        XCTAssertNil(reviewed.original)
        XCTAssertNotEqual(reviewed.lines[0].proposal?.source, .previous)
        XCTAssertFalse(reviewed.lines[0].comparisonIsPrior)
    }

    func testEmbeddedSeedsAreOneEditableFoodOnlyAfterClarifyingAmbiguousLabels() throws {
        let seedBread = try XCTUnwrap(FoodReference.lookup("Kernerugbrød"))
        XCTAssertEqual(seedBread.foodID, 646)
        XCTAssertEqual(seedBread.carbsPer100g, 33.2)
        XCTAssertNil(seedBread.gramsPerMilliliter)
        for labels in [["Brød", "Nødder"], ["Kerner", "Rugbrød"], ["rugbrød"], ["Brød"]] {
            let foods = try FoodPlateRecognition.validated(labels.map { ($0, nil) }, names: [])
            var draft = FoodReview(label: .init(), meals: [], items: foods, volumeML: 500)
            XCTAssertNil(draft.reviewedMeal())
            XCTAssertEqual(draft.lines.count, labels.count)
            XCTAssertEqual(draft.photoAlternatives.first, seedBread)
            draft.choosePhotoAlternative(seedBread, meals: [])
            XCTAssertTrue(draft.photoAlternatives.isEmpty)
            XCTAssertEqual(draft.lines.count, 1)
            XCTAssertEqual(draft.lines[0].proposal?.source, .standard)
            XCTAssertEqual(draft.reviewedMeal()?.grams, 16.6)
            draft.lines[0].quantity = "40"
            let saved = try XCTUnwrap(draft.reviewedMeal())
            XCTAssertEqual(saved.grams, 13.28)
            var again = FoodReview(label: .init(), meals: [saved], items: foods)
            again.choosePhotoAlternative(seedBread, meals: [saved])
            XCTAssertNil(again.reviewedMeal())
            again.lines[0].chooseFraction(1)
            XCTAssertEqual(again.reviewedMeal()?.id, saved.id)
            XCTAssertEqual(again.lines[0].proposal?.source, .previous)
            XCTAssertEqual(again.lines[0].quantity, "40")
        }
        let specific = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Rugbrød med solsikkekerner", count: 5, isolatedOnFlatSurface: true)
        ], volumeML: 250)
        XCTAssertTrue(specific.photoAlternatives.isEmpty)
        XCTAssertEqual(specific.reviewedMeal()?.food?.parts.count, 1)
        XCTAssertEqual(specific.reviewedMeal()?.grams, 16.6)
    }

    func testBreadChoiceCannotOverwriteEditedOrUnrelatedItems() throws {
        let seedBread = try XCTUnwrap(FoodReference.lookup("Rugbrød med kerner"))
        var draft = FoodReview(label: .init(), meals: [], items: [.init(name: "Brød"), .init(name: "Nødder")])
        draft.lines[1].carbs = "4"
        draft.lines[1].quantity = "1"
        XCTAssertTrue(draft.photoAlternatives.isEmpty)
        draft.choosePhotoAlternative(seedBread, meals: [])
        XCTAssertEqual(draft.lines.count, 2)
        XCTAssertEqual(draft.lines[1].carbs, "4")
        for labels in [["Brød", "Smør"], ["Brød", "Nødder", "Æble"], ["Smørrebrød"], ["Nødder"]] {
            var other = FoodReview(label: .init(), meals: [], items: labels.map { .init(name: $0) })
            XCTAssertTrue(other.photoAlternatives.isEmpty)
            other.choosePhotoAlternative(seedBread, meals: [])
            XCTAssertEqual(other.lines.count, labels.count)
            XCTAssertNil(other.reviewedMeal())
        }
        let label = FoodReview(label: bottle, meals: [], items: [.init(name: "Brød")])
        XCTAssertTrue(label.photoAlternatives.isEmpty)
    }

    func testPreparedDishesNeedASpecificReferenceOrAnExplicitFavorite() throws {
        for (name, id) in [("Bolle", 1047), ("Pizza", 1646), ("Rugbrød", 646)] {
            let draft = FoodReview(label: .init(), meals: [], items: [.init(name: name, count: 1)])
            XCTAssertNil(draft.reviewedMeal())
            XCTAssertEqual(draft.photoAlternatives.first?.foodID, id)
            XCTAssertGreaterThan(draft.photoAlternatives.count, 1)
        }
        XCTAssertEqual(FoodReference.lookup("Pizza med skinke og ananas")?.carbsPer100g, 23.1)
        XCTAssertEqual(FoodReference.lookup("Grovbolle med kerner")?.carbsPer100g, 46.2)
        XCTAssertNil(FoodReference.lookup("Smørrebrød med æg"))
        let saved = PenFavoriteMeal(name: "Smørrebrød med æg", grams: 21, kind: .normal)
        var draft = FoodReview(label: .init(), meals: [saved], items: try FoodPlateRecognition.validated(
            [("smørrebrød med æg", nil)], names: [saved.name]))
        XCTAssertEqual(draft.suggestions, [saved.id])
        XCTAssertNil(draft.reviewedMeal())
        draft.restore(saved)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 21)
    }

    func testPlainSparklingWaterResolvesToTheExistingFridaDeclarationWithoutGuessingVolume() throws {
        let water = try XCTUnwrap(FoodReference.lookup("Danskvand"))
        XCTAssertEqual(water.foodID, 81)
        XCTAssertEqual(water, FoodReferenceCatalog.lookup(water.name))
        XCTAssertEqual(water.carbsPer100g, 0)
        XCTAssertNil(water.gramsPerMilliliter)
        let line = FoodLine(reference: water, volumeML: 330)
        XCTAssertEqual(line.declaration, FoodBasis(carbs: 0, amount: 100, unit: .g))
        XCTAssertTrue(line.quantity.isEmpty)
        for label in [" DANSK  VAND ", "vand med brus", "mineralvand", "sparkling water"] {
            XCTAssertEqual(FoodReference.lookup(label), water, label)
        }
        for query in ["danskva", "danskvand", "vand", "vand med br", "sparkling"] {
            let results = FoodLibrary.references(query)
            XCTAssertEqual(results.first, water, query)
            XCTAssertEqual(results.filter { $0.foodID == 81 }.count, 1, query)
        }
        for name in ["vand", "danskva", "Egekilde", "Egekilde med smag", "danskvand med sukker",
                     "danskvand citrus", "mineralvand med juice", "sparkling water lemonade", "sodavand"] {
            XCTAssertNil(FoodReference.lookup(name), name)
        }
    }

    func testOrangePhotoMatchesOnlyTheFruitAndKeepsEditableEdibleWeight() throws {
        let reference = try XCTUnwrap(FoodReference.lookup("Appelsin"))
        XCTAssertTrue(reference.usesPeeledCitrusWeight)
        for label in ["Orange", " ORANGES ", "Orange slices", "rå appelsin"] {
            var items = try FoodPlateRecognition.validated([(label, 1)], names: [])
            items[0].estimatedGrams = 150
            var draft = FoodReview(label: .init(), meals: [], items: items)
            XCTAssertEqual(draft.lines.first?.name, "Appelsin, rå")
            XCTAssertEqual(draft.lines.first?.proposal?.source, .photo)
            XCTAssertEqual(draft.lines.first?.quantity, "150")
            XCTAssertEqual(draft.reviewedMeal()?.grams, 12.3)
            draft.lines[0].chooseFraction(0.5)
            XCTAssertEqual(draft.reviewedMeal()?.grams, 6.15)
            draft.lines[0].quantity = "125"
            XCTAssertEqual(draft.reviewedMeal()?.grams, 10.25)
        }
        for label in ["Orange juice", "orange squash", "orange cake", "orange peel", "orange marmalade"] {
            XCTAssertNil(FoodReference.lookup(label), label)
        }
        let duplicate = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Orange", estimatedGrams: 150), .init(name: "Appelsin", estimatedGrams: 150)])
        XCTAssertNil(duplicate.reviewedMeal())
        let saved = PenFavoriteMeal(name: "Orange", grams: 80, kind: .normal)
        let existing = FoodReview(label: .init(), meals: [saved], items: [
            .init(name: "Orange", matchedName: saved.name, estimatedGrams: 150)])
        XCTAssertNil(existing.original)
        XCTAssertEqual(existing.reviewedMeal()?.grams, 12.3)
    }

    func testPhotoSuggestionOpensSavedServingOnceAndProtectsLaterEdits() throws {
        let dish = PenFavoriteMeal(name: "Smørrebrød", grams: 28, kind: .normal)
        let plate = FoodPlateItem(name: "smørrebrød", imagePortion: .init(grams: 220, count: 2))
        var photo = FoodReview(label: .init(), meals: [dish], items: [plate])
        XCTAssertEqual(photo.suggestions, [dish.id])
        XCTAssertNil(photo.reviewedMeal())
        let swap = try XCTUnwrap(FoodReview.PhotoSwap(photo: photo, dish: dish))
        var serving = swap.saved
        XCTAssertEqual(serving.reviewedMeal()?.grams, 28)
        XCTAssertEqual(swap.undo(from: serving)?.lines, photo.lines)
        serving.lines[0].quantity = "2"
        XCTAssertNil(swap.undo(from: serving))
        photo.title = "Frokost"
        XCTAssertNil(FoodReview.PhotoSwap(photo: photo, dish: dish))
        photo.title = ""
        photo.lines[0].quantity = "200"
        XCTAssertNil(FoodReview.PhotoSwap(photo: photo, dish: dish))
        let mixed = FoodReview(label: .init(), meals: [dish], items: [plate, .init(name: "Agurk"), .init(name: "Tomat")])
        XCTAssertTrue(mixed.suggestions.isEmpty)
        XCTAssertTrue(mixed.untouchedPhoto)
        XCTAssertTrue(mixed.photoAlternatives.isEmpty)
    }

    func testClarifyingAPhotoVariantOncePreservesItsOwnAITotal() throws {
        for (label, variant) in [("klementin", "Mandarin"), ("peberfrugt", "rød peberfrugt"),
                                 ("rugbrød", "Rugbrød med frø og kerner")] {
            let item = FoodPlateItem(name: label, imagePortion: .init(grams: 66, count: 1))
            let ref = try XCTUnwrap(FoodReference.lookup(variant))
            for other in [[], [FoodPlateItem(name: "Agurk", estimatedGrams: 45)]] {
                var draft = FoodReview(label: .init(), meals: [], items: [item] + other)
                let first = draft.lines[0]
                XCTAssertEqual(first.photoSearchTerm, label)
                let choices = FoodReference.ingredientChoices(label)
                XCTAssertTrue(choices.contains(where: { $0.foodID == ref.foodID }), label)
                let results = first.searchResults(first.photoSearchTerm, suggestions: choices, companions: [])
                XCTAssertEqual(results.first, choices.first)
                XCTAssertEqual(Set(results.map(\.foodID)).count, results.count)
                XCTAssertEqual(first.searchResults("tomat", suggestions: choices, companions: []), FoodLibrary.references("tomat"))
                draft.selectFood(ref, lineID: first.id, meals: [])
                XCTAssertEqual(draft.lines[0].quantity, "66", label)
                XCTAssertEqual(draft.lines[0].portionSource, .vision, label)
                XCTAssertEqual(draft.lines[0].visibleCount, 1)
                XCTAssertNil(draft.pendingPhotoInput, label)
                XCTAssertNotNil(draft.reviewedMeal(), label)
                draft.lines[0].quantity = "47"
                draft.replaceFood(lineID: draft.lines[0].id, with: ref)
                XCTAssertEqual(draft.lines[0].quantity, "47")
            }
        }
        let cut = FoodPlateItem(name: "Klementin", isPartialFruit: true, imagePortion: .init(grams: 32, count: nil))
        var partial = FoodReview(label: .init(), meals: [], items: [cut])
        partial.choosePhotoAlternative(try XCTUnwrap(partial.photoAlternatives.first), meals: [])
        XCTAssertNil(partial.reviewedMeal())
        XCTAssertEqual(partial.lines[0].proposal?.fullGrams, 32)
        let wrong = FoodPlateItem(name: "Rugbrød", imagePortion: .init(grams: 150, count: 2), portionDisagreement: true)
        var uncertain = FoodReview(label: .init(), meals: [], items: [wrong])
        uncertain.choosePhotoAlternative(try XCTUnwrap(uncertain.photoAlternatives.first), meals: [])
        XCTAssertNil(uncertain.reviewedMeal())
        XCTAssertTrue(uncertain.lines[0].weightConflict)
        XCTAssertEqual(uncertain.lines[0].proposal?.fullGrams, 150)
    }

    func testOpenSandwichChoiceCountsOnlyBreadAndPreservesSeparateItems() throws {
        let sandwich = FoodPlateItem(name: "smørrebrød", imagePortion: .init(grams: 220, count: 2))
        let vegetable = FoodPlateItem(name: "agurk", imagePortion: .init(grams: 45, count: nil))
        let pepper = FoodPlateItem(name: "peberfrugt", imagePortion: .init(grams: 15, count: nil))
        var review = FoodReview(label: .init(), meals: [], items: [sandwich, vegetable, pepper])
        let line = review.lines[0]
        XCTAssertEqual(review.photoHeading, "Smørrebrød")
        XCTAssertNil(review.reviewedMeal())
        let bread = try XCTUnwrap(review.breadOptions(for: line).first)
        let unchanged = Array(review.lines.dropFirst())
        review.chooseBread(lineID: line.id, reference: bread, slices: 0)
        XCTAssertEqual(review.lines[0], line)
        review.lines[0].quantity = "230"
        review.chooseBread(lineID: line.id, reference: bread, slices: 2)
        XCTAssertEqual(review.lines[0].quantity, "100")
        XCTAssertEqual(review.lines[0].portionSource, .standard)
        XCTAssertNil(review.lines[0].proposal)
        XCTAssertEqual(Array(review.lines.dropFirst()), unchanged)
        XCTAssertEqual(review.title, "Smørrebrød")
        XCTAssertEqual(review.pendingPhotoInput?.id, review.lines[2].id)
        review.replaceFood(lineID: review.lines[2].id, with: try XCTUnwrap(FoodReference.lookup("Rød peberfrugt")))
        let meal = try XCTUnwrap(review.reviewedMeal())
        XCTAssertEqual(meal.food?.parts.map(\.quantity), [100, 45, 15])
        XCTAssertEqual(meal.grams, 34.7, accuracy: 0.001)
        let overlap = FoodReview(label: .init(), meals: [], items: [sandwich, .init(name: "Rugbrød")])
        XCTAssertTrue(overlap.breadOptions(for: overlap.lines[0]).isEmpty)
    }

    func testMissingEdibleCitrusMassOffersShortcutsButNeedsOneExplicitChoice() throws {
        for (label, grams) in [("Mandarin", 50.0), ("Appelsin", 160), ("Grapefrugt, rå", 140)] {
            var fruit = FoodPlateItem(name: label)
            fruit.applyPhotoPortion(grams: nil, partialFruit: false)
            var review = FoodReview(label: .init(), meals: [], items: [fruit])
            XCTAssertNil(review.reviewedMeal())
            XCTAssertEqual(review.lines[0].citrusChoices.map { $0.1 }, [grams / 2, grams, 2 * grams])
            review.lines[0].chooseServing(grams / 2)
            XCTAssertEqual(review.lines[0].part?.quantity, grams / 2)
            XCTAssertEqual(review.lines[0].portionSource, .standard)
            XCTAssertNil(review.pendingPhotoInput)
            review.lines[0].quantity = "27"
            XCTAssertTrue(review.lines[0].citrusChoices.isEmpty)
            XCTAssertEqual(review.lines[0].part?.quantity, 27)
        }
    }

    func testSeveralFruitWithoutTotalDoNotHideEdiblePortionsBehindASingleFruitDefault() {
        let local = FoodReview(label: .init(), meals: [], items: [FoodPlateItem(name: "Mandarin", count: 3)])
        XCTAssertNil(local.reviewedMeal())
        XCTAssertNil(local.lines[0].proposal)
        XCTAssertEqual(local.lines[0].citrusChoices.map { $0.1 }, [25, 50, 100])
        var fruit = FoodPlateItem(name: "Mandarin", count: 2)
        fruit.imagePortion = .init(grams: nil, count: 2)
        var draft = FoodReview(label: .init(), meals: [], items: [fruit])
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertNil(draft.lines[0].proposal)
        XCTAssertEqual(draft.lines[0].citrusChoices.map { $0.1 }, [25, 50, 100])
        draft.lines[0].chooseServing(100)
        XCTAssertEqual(draft.reviewedMeal()?.food?.parts.first?.quantity, 100)
    }

    func testGenericCitrusRequiresChoiceAndPreservesPhotoWeight() throws {
        var draft = FoodReview(label: .init(), meals: [], items: [
            .init(name: "citrusfrugt", count: 1, estimatedGrams: 195)])
        XCTAssertNil(draft.reviewedMeal())
        let choices = draft.photoAlternatives
        XCTAssertEqual(choices.map(\.foodID), [70, 560, 1856, 21, 464, 1585])
        draft.choosePhotoAlternative(try XCTUnwrap(choices.first), meals: [])
        XCTAssertEqual(draft.lines.first?.quantity, "195")
        XCTAssertEqual(draft.reviewedMeal()?.grams, 15.99)
    }

    func testBreadCountChecksOnlyTheAlternativeAndLeavesPhotoTotalIntact() throws {
        let bread = FoodPlateItem(name: "Rugbrød med kerner", count: 2, estimatedGrams: 210)
        let scan = FoodReview(label: .init(), meals: [], items: [bread])
        XCTAssertEqual(scan.lines.first?.quantity, "210")
        XCTAssertEqual(scan.lines.first?.comparison, 100)
        XCTAssertEqual(scan.lines.first?.pieceLabel, "2 skiver")
        XCTAssertEqual(scan.reviewedMeal()?.grams, 69.72)
        let pair = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Grovboller", count: 2, estimatedGrams: 140)])
        XCTAssertNil(pair.lines.first?.comparison)
        XCTAssertEqual(pair.lines.first?.quantity, "140")
        XCTAssertNil(FoodReference.lookup("æbleskiver"))
        XCTAssertEqual(FoodReference.lookup("skiver af æble")?.foodID, 2)
        XCTAssertEqual(FoodReference.lookup("rå grønne bønner")?.foodID, 764)
    }

    func testSavedIngredientIsAnOptionalShortcutAcrossDifferentMealsOnlyWhenUnambiguous() throws {
        let bread = FoodPlateItem(name: "Kernerugbrød", count: 1, estimatedGrams: 65)
        var known = FoodReview(label: .init(), meals: [], items: [bread, .init(name: "Agurk")])
        known.lines[0].quantity = "42"
        let first = try XCTUnwrap(known.reviewedMeal())
        func scan(_ meals: [PenFavoriteMeal]) -> FoodReview {
            FoodReview(label: .init(), meals: meals, items: [bread, .init(name: "Tomat")])
        }
        let draft = scan([first])
        XCTAssertNil(draft.original)
        XCTAssertEqual(draft.lines[0].quantity, "65")
        XCTAssertEqual(draft.lines[0].comparison, 42)
        XCTAssertTrue(draft.lines[0].comparisonIsPrior)
        XCTAssertNotEqual(draft.reviewedMeal()?.id, first.id)
        known.lines[0].quantity = "54"
        let other = try XCTUnwrap(known.reviewedMeal())
        XCTAssertNil(scan([first, other]).lines[0].comparison)
        var corrected = first
        corrected.food?.correctedGrams = 30
        XCTAssertNil(scan([corrected]).lines[0].comparison)
        var packaged = first
        packaged.food?.barcode = "4006381333931"
        XCTAssertNil(scan([packaged]).lines[0].comparison)
    }

    func testImageMassIsTotalPerFoodAndDoesNotBecomeARecordedDose() throws {
        let carrot = FoodPlateItem(name: "Gulerødder", count: 5, estimatedGrams: 150)
        let bread = FoodPlateItem(name: "Rugbrød med kerner", count: 1, estimatedGrams: 120)
        var plate = FoodReview(label: .init(), meals: [], items: [carrot, bread], volumeML: 800)
        XCTAssertEqual(plate.lines.map(\.quantity), ["150", "120"])
        XCTAssertTrue(plate.lines.allSatisfy { $0.proposal?.source == .photo })
        XCTAssertEqual(plate.lines[1].comparison, 50)
        XCTAssertTrue(plate.lines[1].highlightsPortionComparison)
        XCTAssertFalse(plate.lines[0].highlightsPortionComparison)
        XCTAssertEqual(plate.reviewedMeal()?.grams, 49.14)
        plate.lines[1].quantity = "63"
        XCTAssertFalse(plate.lines[1].highlightsPortionComparison)
        XCTAssertEqual(plate.lines[1].quantity, "63")
        plate.lines[1].quantity = "50"
        XCTAssertEqual(plate.reviewedMeal()?.grams, 25.9)
        let meal = try XCTUnwrap(plate.reviewedMeal())
        let repeatPlate = FoodReview(label: .init(), meals: [meal], items: [bread, carrot])
        XCTAssertEqual(repeatPlate.lines.first?.comparison, 50)
        XCTAssertTrue(repeatPlate.lines.first?.comparisonIsPrior == true)
        XCTAssertEqual(repeatPlate.lines.first?.quantity, "120")
        XCTAssertEqual(repeatPlate.reviewedMeal()?.id, meal.id)
        let encoded = String(decoding: try JSONEncoder().encode(meal), as: UTF8.self)
        for key in ["estimatedGrams", "photo", "insulin", "comparison", "volumeML"] {
            XCTAssertFalse(encoded.contains(key))
        }
    }

    func testClarificationPreservesWeightWithNoPartialOrDoubleCounting() throws {
        var nuts = FoodReview(label: .init(), meals: [], items: [.init(name: "Nødder", estimatedGrams: 30)])
        XCTAssertNil(nuts.reviewedMeal())
        XCTAssertTrue(nuts.photoAlternatives.isEmpty)
        let choices = FoodReference.ingredientChoices(nuts.lines[0].name)
        XCTAssertEqual(choices.map(\.foodID), [35, 302, 647, 150])
        nuts.lines[0].useReference(try XCTUnwrap(choices.first))
        XCTAssertEqual(nuts.lines[0].quantity, "30")
        XCTAssertEqual(nuts.reviewedMeal()?.grams, 1.98)
        var rye = FoodReview(label: .init(), meals: [], items: [.init(name: "rugbrød", estimatedGrams: 65)])
        XCTAssertEqual(rye.lines[0].unit, .g)
        XCTAssertNil(rye.reviewedMeal())
        rye.choosePhotoAlternative(try XCTUnwrap(rye.photoAlternatives.first), meals: [])
        XCTAssertEqual(rye.lines[0].quantity, "65")
        XCTAssertEqual(rye.reviewedMeal()?.grams, 21.58)
        var mixed = FoodReview(label: .init(), meals: [], items: [
            .init(name: "ukendt ret", estimatedGrams: 230), .init(name: "gulerødder", estimatedGrams: 50)])
        XCTAssertNil(mixed.reviewedMeal())
        mixed.lines[0].quantity = "170"
        mixed.lines[0].useReference(try XCTUnwrap(FoodReference.lookup("Tomatsuppe, spiseklar")))
        XCTAssertEqual(mixed.lines[0].quantity, "170")
        XCTAssertEqual(mixed.reviewedMeal()?.grams, 18.4)
        var separate = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Brød", estimatedGrams: 75), .init(name: "Nødder", estimatedGrams: 40)])
        separate.choosePhotoAlternative(try XCTUnwrap(separate.photoAlternatives.first), meals: [])
        XCTAssertEqual(separate.lines.count, 1)
        XCTAssertEqual(separate.lines[0].proposal?.source, .standard)
    }

    func testAdditionalDensityNeedsGoodGeometryAndUnambiguousFood() throws {
        let oats = FoodPlateItem(name: "Havregryn", isolatedOnFlatSurface: true, estimatedGrams: 95)
        let depth = FoodReview(label: .init(), meals: [], items: [oats], volumeML: 200)
        XCTAssertEqual(depth.lines.first?.quantity, "70")
        XCTAssertEqual(depth.lines.first?.proposal?.source, .depth)
        let poor = FoodReview(label: .init(), meals: [], items: [oats], volumeML: .nan)
        XCTAssertEqual(poor.lines.first?.quantity, "95")
        XCTAssertEqual(poor.lines.first?.proposal?.source, .photo)
        let noMass = FoodReview(label: .init(), meals: [], items: [.init(name: "Fiskefrikadelle", count: 3)])
        XCTAssertTrue(noMass.lines[0].quantity.isEmpty)
        XCTAssertNil(noMass.reviewedMeal())
        var edited = noMass
        edited.lines[0].quantity = "125"
        XCTAssertNotNil(edited.reviewedMeal())
        edited.lines[0].editName("Anden mad")
        XCTAssertNil(edited.reviewedMeal())
        let meal = FoodReview(label: .init(), meals: [], items: [.init(name: "Fiskefrikadeller", count: 3, estimatedGrams: 180)])
        XCTAssertEqual(meal.reviewedMeal()?.grams, 16.56)
        let label = FoodReview(label: bottle, meals: [], items: [oats], volumeML: 200)
        XCTAssertNil(label.lines.first?.proposal)
        XCTAssertNil(label.reviewedMeal())
    }

    func testMixedPhotoReviewAndFoodChoiceScreens() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }

        func capture<V: View>(_ screen: V, size: CGSize, name: String, style: UIUserInterfaceStyle = .dark) async throws {
            let appeared = expectation(description: name)
            window.frame = CGRect(origin: .zero, size: size)
            let host = UIHostingController(rootView: screen.environment(\.locale, Locale(identifier: "da_DK"))
                .onAppear { appeared.fulfill() })
            host.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            await fulfillment(of: [appeared], timeout: 4)
            try await Task.sleep(nanoseconds: 260_000_000)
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

        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        var example = skyrDraft()
        try example.saveRecipe(named: "Vaniljeskyr", in: store)
        example.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        example.lines[1].quantity = "21"
        try example.saveRecipe(named: "Skyr med blåbær", in: store)
        let library = PenFavoriteMealPicker(draftGrams: "", draftKind: .normal, draftSplit: false,
            calculator: PenDoseCalculatorViewModel(coreDataManager: CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)),
            favoritesDidChange: { _ in }, yesterdayMeal: nil, useYesterday: { false },
            recentMeals: { [] }, useRecent: { _ in false }, store: store)
        try await capture(library, size: CGSize(width: 375, height: 812), name: "Bibliotek")
        let portion = FoodReviewView(review: example, dishes: try store.meals(), library: true,
                                     store: store, logFoodOnly: { _, _ in XCTFail(); return false },
                                     cancel: {}, retake: nil, select: { _, _ in XCTFail() })
        try await capture(portion, size: CGSize(width: 375, height: 812), name: "DinPortion")
        try await capture(portion.dynamicTypeSize(.accessibility2), size: CGSize(width: 375, height: 812), name: "StorPortion")
        var citrus = FoodPlateItem(name: "Vælg madvare", alternativeNames: ["Appelsin, rå", "Mandarin, rå"])
        let crop = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
            UIColor.darkGray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
            UIColor.systemOrange.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 4, y: 6, width: 40, height: 35))
        }
        citrus.thumbnail = crop.jpegData(compressionQuality: 0.8)
        var draft = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Rugbrød med frø og kerner", estimatedGrams: 65), citrus])
        let unknown = try XCTUnwrap(draft.lines.last)
        XCTAssertNil(draft.reviewedMeal())
        func reviewScreen(_ draft: FoodReview, thumbnail: UIImage? = nil, dishes: [PenFavoriteMeal] = []) -> some View {
            FoodReviewView(review: draft, dishes: dishes, preview: thumbnail, logFoodOnly: { _, _ in
                XCTFail("Opening the review must never log food")
                return false
            }, cancel: {}, retake: { _ in }, select: { _, _ in XCTFail("Opening the photo review must not select a meal") })
        }
        try await capture(reviewScreen(draft), size: CGSize(width: 375, height: 812), name: "ToMadvarer")
        let openSandwich = FoodReview(label: .init(), meals: [], items: [
            .init(name: "smørrebrød", imagePortion: .init(grams: 220, count: 2)),
            .init(name: "Agurk", imagePortion: .init(grams: 45, count: nil)),
            .init(name: "peberfrugt", imagePortion: .init(grams: 15, count: nil))])
        try await capture(reviewScreen(openSandwich), size: CGSize(width: 393, height: 852), name: "ValgBroed")
        var mandarin = FoodPlateItem(name: "Mandarin")
        mandarin.applyPhotoPortion(grams: nil, partialFruit: false)
        let mandarinDraft = FoodReview(label: .init(), meals: [], items: [mandarin])
        let reply = Data(#"{"foods":[{"name":"Mandarin","partial":false,"uncertain":false,"visibleGrams":63,"pieces":1}],"isolated":true,"portionVersion":1}"#.utf8)
        let items = try MealAssistantRelay.items(reply)
        let ready = FoodReview(label: .init(), meals: [], items: items)
        XCTAssertNil(ready.pendingPhotoInput)
        XCTAssertEqual(ready.reviewedMeal()?.food?.parts.first?.quantity, 63)
        let completed = FoodReviewView(review: ready, dishes: [], preview: crop,
            assistant: { draft in
                AnyView(MealPhotoAssistant(draft: draft, preview: .constant(crop), depth: .constant(nil),
                    meals: [], status: .constant(.received), reference: .constant(nil), started: Date()))
            },
            store: store, logFoodOnly: { _, _ in XCTFail("Photo must never log by itself"); return false },
            cancel: {}, retake: { _ in }, select: { _, _ in XCTFail("Photo must not open the calculator") })
        try await capture(completed, size: CGSize(width: 393, height: 852), name: "ValgAuto")
        var lunch = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Rugbrød med kerner", count: 2, imagePortion: .init(grams: 90, count: 2)),
            .init(name: "Agurk", imagePortion: .init(grams: 45, count: nil)),
            .init(name: "Rød peberfrugt", imagePortion: .init(grams: 15, count: nil))])
        lunch.title = "Frokost"
        let cameraMeal = FoodReviewView(review: lunch, dishes: [], preview: crop,
            assistant: { draft in
                AnyView(MealPhotoAssistant(draft: draft, preview: .constant(crop), depth: .constant(nil),
                    meals: [], status: .constant(.received), reference: .constant(nil), started: Date()))
            },
            store: store, logFoodOnly: { _, _ in XCTFail(); return false },
            cancel: {}, retake: { _ in }, select: { _, _ in XCTFail() })
        try await capture(cameraMeal, size: CGSize(width: 393, height: 852), name: "OpenAI-Mad")
        try await capture(reviewScreen(mandarinDraft, thumbnail: crop), size: CGSize(width: 375, height: 812), name: "ValgFrugt")
        let citrusDish = PenFavoriteMeal(name: "Mandarin", grams: 6, kind: .normal)
        let savedPhoto = FoodReview(label: .init(), meals: [citrusDish], items: [mandarin])
        try await capture(reviewScreen(savedPhoto, thumbnail: crop, dishes: [citrusDish]),
                          size: CGSize(width: 375, height: 812), name: "ValgGemt")
        try await capture(reviewScreen(mandarinDraft, thumbnail: crop).dynamicTypeSize(.accessibility2),
                          size: CGSize(width: 320, height: 690), name: "ValgStor")
        let biscuits = FoodPlateItem(name: "småkager", imagePortion: .init(grams: 18, count: 2))
        let automatic = FoodReview(label: .init(), meals: [], items: [biscuits])
        try await capture(reviewScreen(automatic), size: CGSize(width: 375, height: 812), name: "AutoVaegt")
        let net = FoodReview(label: .init(scaleGrams: 21), meals: [], items: [biscuits])
        try await capture(reviewScreen(net), size: CGSize(width: 375, height: 812), name: "NettoVaegt")
        var biscuit = FoodReview(label: .init(), meals: [], items: [.init(name: "småkage")])
        try await capture(reviewScreen(biscuit), size: CGSize(width: 375, height: 812), name: "Smaakage")
        biscuit.lines[0].choosePieces(grams: 9, count: 2)
        try await capture(reviewScreen(biscuit), size: CGSize(width: 375, height: 812), name: "ToSmaakager")
        try await capture(reviewScreen(biscuit).dynamicTypeSize(.accessibility2),
                          size: CGSize(width: 320, height: 690), name: "SmaakageStor")
        let photo = FoodReviewView(review: draft, dishes: [], preview: crop, assistant: { binding in
            AnyView(Button("Få et ekstra forslag") { XCTFail("Photo review must not request analysis on its own") }
                .onAppear {
                    XCTAssertTrue(binding.wrappedValue.canAddIngredient)
                    XCTAssertNil(binding.wrappedValue.reviewedMeal())
                })
        }, cancel: {}, retake: { _ in }, select: { _, _ in XCTFail("Review requires explicit transfer") })
        try await capture(photo, size: CGSize(width: 375, height: 812), name: "FotoMedForslag")
        try await capture(photo.dynamicTypeSize(.accessibility2), size: CGSize(width: 320, height: 690),
                          name: "FotoMedForslagStor")
        var breakfast = skyrDraft()
        try await capture(reviewScreen(breakfast), size: CGSize(width: 375, height: 812), name: "SkyrEtiket")
        breakfast.addIngredient(FoodLine(ingredient: try XCTUnwrap(FoodReference.lookup("blåbær"))))
        breakfast.lines[1].quantity = "21"
        breakfast.title = "Skyr med blåbær"
        try await capture(reviewScreen(breakfast), size: CGSize(width: 375, height: 812), name: "SkyrMedBlaabaer")
        let photoBreakfast = FoodReviewView(review: breakfast, dishes: [], preview: crop, assistant: { _ in
            AnyView(Label("Forslag fra OpenAI", systemImage: "sparkles").font(.subheadline))
        }, logFoodOnly: { _, _ in XCTFail(); return false },
            cancel: {}, retake: { _ in }, select: { _, _ in XCTFail("Photo must remain a draft") })
        try await capture(photoBreakfast, size: CGSize(width: 375, height: 812), name: "HurtigtMadfoto")
        try await capture(photoBreakfast, size: CGSize(width: 320, height: 690), name: "LilleMadfoto", style: .light)
        let picker = FoodSearchSheet(line: unknown, suggestions: unknown.visualChoices, addManually: nil,
                                     select: { _ in XCTFail("Opening food search must not select a result") })
        try await capture(picker, size: CGSize(width: 375, height: 812), name: "RetMadvare")
        let orange = try XCTUnwrap(unknown.visualChoices.first)
        draft.replaceFood(lineID: unknown.id, with: orange)
        draft.lines[1].quantity = "150"
        XCTAssertNotNil(draft.reviewedMeal())
        try await capture(reviewScreen(draft), size: CGSize(width: 430, height: 932), name: "BlandetKlar")
        try await capture(reviewScreen(draft), size: CGSize(width: 320, height: 690), name: "BlandetKlarLille", style: .light)
        let extra = FoodReviewView(review: draft, dishes: [], addingFromCamera: true,
                                   cancel: {}, retake: { _ in }, select: { _, _ in XCTFail("Explicit addition required") })
        try await capture(extra, size: CGSize(width: 375, height: 812), name: "NytFotoTilMaaltid")
        let item = FoodPlateItem(name: "mandel", estimatedGrams: 120,
                                 alternativeNames: ["Mandarin, rå", "Appelsin, rå"], needsIdentityChoice: true)
        var choice = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNil(choice.reviewedMeal())
        XCTAssertEqual(choice.lines.first?.visualChoices.first?.foodID, 560)
        try await capture(reviewScreen(choice), size: CGSize(width: 375, height: 812), name: "CitrusValg")
        choice.replaceFood(lineID: choice.lines[0].id, with: try XCTUnwrap(choice.lines[0].visualChoices.first))
        XCTAssertTrue(choice.lines[0].quantity.isEmpty)
        XCTAssertNil(choice.reviewedMeal())
        try await capture(reviewScreen(choice), size: CGSize(width: 375, height: 812), name: "CitrusVaegt")
        var fruit = FoodPlateItem(name: "Mandarin")
        fruit.applyPhotoPortion(grams: 120, partialFruit: true)
        var pieces = FoodReview(label: .init(), meals: [], items: [fruit])
        try await capture(reviewScreen(pieces), size: CGSize(width: 375, height: 812), name: "MandarinBaade")
        pieces.lines[0].quantity = "27"
        try await capture(reviewScreen(pieces).dynamicTypeSize(.accessibility2),
                          size: CGSize(width: 320, height: 690), name: "MandarinVejetStor")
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
        let ambiguous = FoodReview(label: .init(), meals: [], items: [.init(name: "Brød"), .init(name: "Nødder")])
        let rye = FoodReview(label: .init(), meals: [], items: [.init(name: "Rugbrød med frø og kerner", count: 1, estimatedGrams: 120)])
        let generic = FoodReview(label: .init(), meals: [], items: [.init(name: "Rugbrød", estimatedGrams: 65)])
        let orange = FoodReview(label: .init(), meals: [], items: [.init(name: "Orange", estimatedGrams: 150)])
        let citrus = FoodReview(label: .init(), meals: [], items: [.init(name: "citrusfrugt", estimatedGrams: 195)])
        let apple = FoodReview(label: .init(), meals: [], items: [.init(name: "Æble, råt", estimatedGrams: 150)])
        let depthApple = FoodReview(label: .init(), meals: [], items: [
            .init(name: "Æble, råt", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 150)
        ], volumeML: 200, wholeFruitML: 160)
        var weighedApple = apple
        weighedApple.lines[0].quantity = "134"
        for (name, draft, size, text) in [("Etiket", drink, CGSize(width: 390, height: 844), DynamicTypeSize.large),
                                          ("AebleFotoskoen", apple, CGSize(width: 390, height: 844), .large),
                                          ("AebleLiDAR", depthApple, CGSize(width: 390, height: 844), .large),
                                          ("AebleLiDARStor", depthApple, CGSize(width: 320, height: 690), .accessibility2),
                                          ("AebleTilpassetStor", weighedApple, CGSize(width: 320, height: 690), .accessibility2),
                                          ("Appelsin", orange, CGSize(width: 390, height: 844), .large),
                                          ("Citrus", citrus, CGSize(width: 390, height: 844), .large),
                                          ("BrodValg", ambiguous, CGSize(width: 375, height: 812), .large),
                                          ("Rugbrod", rye, CGSize(width: 390, height: 844), .large),
                                          ("RugValg", generic, CGSize(width: 375, height: 812), .large),
                                          ("BrodStor", ambiguous, CGSize(width: 320, height: 690), .accessibility2),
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

    func testDifferentFoodRequiresNewWeightAndPreservesManuallyTypedPortion() throws {
        let mandarin = try XCTUnwrap(FoodReference.lookup("Mandarin"))
        for weight in [10.0, 120.0] {
            let item = FoodPlateItem(name: "mandel", isolatedOnFlatSurface: true, estimatedGrams: weight,
                                     alternativeNames: [mandarin.name], needsIdentityChoice: true)
            var draft = FoodReview(label: .init(), meals: [], items: [item], volumeML: 100)
            XCTAssertNil(draft.reviewedMeal())
            draft.replaceFood(lineID: draft.lines[0].id, with: mandarin)
            XCTAssertNil(draft.reviewedMeal())
            XCTAssertNil(draft.lines[0].proposal)
            XCTAssertTrue(draft.lines[0].quantity.isEmpty)
            draft.lines[0].quantity = "80"
            XCTAssertEqual(draft.reviewedMeal()?.grams, 6.64)

            var manual = FoodReview(label: .init(), meals: [], items: [item])
            manual.lines[0].quantity = "65"
            manual.replaceFood(lineID: manual.lines[0].id, with: mandarin)
            XCTAssertEqual(manual.reviewedMeal()?.food?.parts.first?.quantity, 65)
            XCTAssertNil(manual.lines[0].proposal)

            var fractional = FoodReview(label: .init(), meals: [], items: [item])
            fractional.lines[0].chooseFraction(0.5)
            fractional.replaceFood(lineID: fractional.lines[0].id, with: mandarin)
            XCTAssertNil(fractional.reviewedMeal())
        }
    }

    func testRefiningSinglePhotoCitrusKeepsWeightAndOtherFoods() throws {
        let fruit = FoodPlateItem(name: "Appelsin", estimatedGrams: 90)
        let other = FoodPlateItem(name: "Gulerod", estimatedGrams: 30)
        var draft = FoodReview(label: .init(), meals: [], items: [fruit, other])
        let untouched = draft.lines[1]
        draft.replaceFood(lineID: draft.lines[0].id, with: try XCTUnwrap(FoodReference.lookup("Mandarin")))
        XCTAssertEqual(draft.lines[0].quantity, "90")
        XCTAssertEqual(draft.lines[0].proposal?.source, .photo)
        XCTAssertEqual(draft.lines[1], untouched)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 9.33)
    }
}
