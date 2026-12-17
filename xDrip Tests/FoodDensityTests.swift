import XCTest
@testable import xdrip

final class FoodDensityTests: XCTestCase {
    func testAdditionalDensitiesMatchExactFridaPreparations() throws {
        let rows: [(String, Int, Double)] = [
            ("Boghvede, hel, rå", 67, 0.625), ("Hirse, hele korn", 385, 0.64),
            ("Ris, polerede, rå", 1252, 0.82), ("Bygmel", 1294, 0.61),
            ("Spinat, rå", 50, 0.08), ("Mungbønner, tørrede, rå", 58, 0.79),
            ("Hørfrø, rå", 149, 0.70), ("Grønne bønner, rå", 764, 0.53),
            ("Kogte kartofler", 801, 0.59), ("Peber, chili, rå", 808, 0.50),
            ("Sojabønner, tørrede, rå", 1217, 0.74), ("Skummetmælkspulver", 158, 0.56),
            ("Sødmælkspulver", 511, 0.56), ("Hvidløg, tørret, pulver", 650, 0.32)
        ]
        for (name, id, density) in rows {
            let reference = try XCTUnwrap(FoodReference.lookup(name), name)
            XCTAssertEqual(reference.foodID, id, name)
            XCTAssertEqual(FoodDensity.gramsPerML(for: reference.foodID), density, name)
        }
        // Raw potato, instant mash, frozen spinach, canned beans, edamame,
        // millet flakes, cooked rice (own conversion), liquid milk, flax oil.
        for id in [4, 412, 843, 680, 1806, 331, 1973, 6, 1418] {
            XCTAssertNil(FoodDensity.gramsPerML(for: id), String(id))
        }
    }

    func testBulkDensitiesDistinguishProcessingAndPreparation() {
        XCTAssertEqual(FoodDensity.gramsPerML(for: 59), 0.34)
        XCTAssertEqual(FoodDensity.gramsPerML(for: 35), 0.46)
        XCTAssertEqual(FoodDensity.gramsPerML(for: 395), 0.10)
        XCTAssertEqual(FoodDensity.gramsPerML(for: 436), 0.18)
        XCTAssertEqual(FoodDensity.gramsPerML(for: 1802), 0.75)
        XCTAssertEqual(FoodDensity.gramsPerML(for: 1816), 0.79)
        XCTAssertNil(FoodDensity.gramsPerML(for: 1810)) // Canned, liquid content unknown.
    }

    func testWhiteToastAndRyeFlourAreNeverUsedForSeededRyeOrRolls() {
        XCTAssertEqual(FoodDensity.gramsPerML(for: 701), 0.29)
        XCTAssertEqual(FoodDensity.gramsPerML(for: 1727), 0.67)
        for id in [646, 1670, 1671, 413, 838, 1014, 1047, 1063, 899, 0, -1] {
            XCTAssertNil(FoodDensity.gramsPerML(for: id))
        }
    }

    private let photographedApple = FoodPlateItem(name: "Æble, råt", count: 1,
                                                  isolatedOnFlatSurface: true, estimatedGrams: 150)

    private func review(_ items: [FoodPlateItem], volume: Double? = 200, wholeFruit: Double? = 160) -> FoodReview {
        FoodReview(label: .init(), meals: [], items: items, volumeML: volume, wholeFruitML: wholeFruit)
    }

    func testAppleDepthChoiceUsesEdibleGramsForTheSingleDraftIngredient() throws {
        var draft = review([photographedApple])
        let lineID = try XCTUnwrap(draft.lines.first?.id)
        let estimate = try XCTUnwrap(draft.lines.first?.wholeAppleEstimate)
        XCTAssertEqual(estimate.wholeGrams, 135)
        XCTAssertEqual(estimate.edibleGrams, 120)
        XCTAssertEqual(draft.lines[0].portionSource, .photo)
        XCTAssertEqual(draft.portion?.calculatedGrams, 16.95)

        draft.lines[0].useAppleEstimate()
        draft.lines[0].useAppleEstimate()
        XCTAssertEqual(draft.lines.map(\.id), [lineID])
        XCTAssertEqual(draft.lines[0].portionSource, .depth)
        XCTAssertEqual(draft.portion?.parts.map(\.quantity), [120])
        XCTAssertEqual(draft.reviewedMeal()?.grams, 13.56)

        draft.lines[0].chooseFraction(0.5)
        XCTAssertEqual(draft.portion?.parts.map(\.quantity), [60])
        draft.lines[0].chooseFraction(1)
        XCTAssertEqual(draft.portion?.parts.map(\.quantity), [120])

        draft.lines[0].quantity = "113"
        XCTAssertNil(draft.lines[0].portionSource)
        XCTAssertEqual(draft.portion?.parts.map(\.quantity), [113])
        XCTAssertEqual(draft.reviewedMeal()?.grams, 12.77)
    }

    func testWholeAppleChoiceRequiresBothValidDepthMeasurements() {
        let invalid: [(Double?, Double?)] = [
            (nil, 160), (200, nil), (.nan, 160), (200, .nan),
            (.infinity, 160), (200, .infinity), (0, 160), (200, -1),
            (10, 5), (200, 201), (2000, 1800)
        ]
        for (volume, wholeFruit) in invalid {
            var draft = review([photographedApple], volume: volume, wholeFruit: wholeFruit)
            XCTAssertNil(draft.lines[0].wholeAppleEstimate)
            draft.lines[0].useAppleEstimate()
            XCTAssertEqual(draft.lines[0].portionSource, .photo)
            XCTAssertEqual(draft.portion?.parts.map(\.quantity), [150])
        }
    }

    func testWholeAppleChoiceRequiresOneIsolatedUnambiguousWholeFruit() {
        var sliced = photographedApple
        sliced.name = "æblebåde"
        var several = photographedApple
        several.count = 2
        var noCount = photographedApple
        noCount.count = nil
        var uncertain = photographedApple
        uncertain.needsIdentityChoice = true
        var notIsolated = photographedApple
        notIsolated.isolatedOnFlatSurface = false
        let pear = FoodPlateItem(name: "Pære, rå", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 150)
        for items in [[sliced], [several], [noCount], [uncertain], [notIsolated], [pear], [photographedApple, pear]] {
            XCTAssertTrue(review(items).lines.allSatisfy { $0.wholeAppleEstimate == nil },
                          items.map(\.name).joined(separator: ", "))
        }
    }

    func testReplacingOrRestoringFoodDiscardsWholeAppleMeasurement() throws {
        var draft = review([photographedApple])
        draft.lines[0].useAppleEstimate()
        let saved = try XCTUnwrap(draft.reviewedMeal())
        let pear = try XCTUnwrap(FoodReference.lookup("Pære, rå"))
        draft.replaceFood(lineID: draft.lines[0].id, with: pear)
        XCTAssertNil(draft.lines[0].wholeAppleEstimate)
        XCTAssertNotEqual(draft.lines[0].portionSource, .depth)

        draft.restore(saved)
        XCTAssertNil(draft.lines[0].wholeAppleEstimate)
        XCTAssertNil(draft.lines[0].portionSource)
        XCTAssertEqual(draft.reviewedMeal()?.id, saved.id)
        XCTAssertEqual(draft.portion?.parts.map(\.quantity), [120])
    }

    func testReplacingFoodDoesNotTurnFractionalDepthIntoTypedGrams() throws {
        var draft = review([photographedApple])
        draft.lines[0].useAppleEstimate()
        draft.lines[0].chooseFraction(0.5)
        XCTAssertEqual(draft.lines[0].quantity, "60")
        let pear = try XCTUnwrap(FoodReference.lookup("Pære, rå"))
        var manual = draft
        manual.lines[0].quantity = "60"
        manual.replaceFood(lineID: manual.lines[0].id, with: pear)
        XCTAssertEqual(manual.lines[0].quantity, "60")
        XCTAssertNil(manual.lines[0].portionSource)
        draft.replaceFood(lineID: draft.lines[0].id, with: pear)
        XCTAssertEqual(draft.lines[0].portionSource, .standard)
        XCTAssertEqual(draft.portion?.parts.first?.quantity, pear.standardGrams)
    }

    func testReplacingPhotoFoodClearsComparedServingButKeepsTypedMassAndCompatibleFraction() throws {
        let rye = try XCTUnwrap(FoodReference.lookup("Rugbrød med frø og kerner"))
        let apple = try XCTUnwrap(FoodReference.lookup("Æble"))
        for saved in [nil, 42.0] as [Double?] {
            var line = FoodLine(reference: rye, estimatedGrams: 120, count: 1, savedAlternative: saved)
            line.chooseComparedWeight()
            XCTAssertEqual(line.portionSource, saved == nil ? .standard : .previous)
            line.useReference(apple)
            XCTAssertTrue(line.quantity.isEmpty)
            XCTAssertNil(line.part)
        }
        var fruit = FoodLine(reference: try XCTUnwrap(FoodReference.lookup("Appelsin")), estimatedGrams: 120)
        fruit.chooseFraction(0.5)
        fruit.useReference(try XCTUnwrap(FoodReference.lookup("Mandarin")))
        XCTAssertEqual(fruit.quantity, "60")
        XCTAssertEqual(fruit.portionSource, .photo)
        fruit.quantity = "60"
        fruit.useReference(apple)
        XCTAssertEqual(fruit.quantity, "60")
        XCTAssertNil(fruit.portionSource)
    }
}
