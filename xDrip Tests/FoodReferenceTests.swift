import XCTest
@testable import xdrip

final class FoodReferenceTests: XCTestCase {
    func testCarrotPiecesAreOneEditableServingWithoutAnAssumedOrigin() throws {
        let raw = try XCTUnwrap(FoodReference.lookup("Gulerødder"))
        XCTAssertEqual(raw.foodID, 24)
        XCTAssertEqual(raw.carbsPer100g, 6.2)
        XCTAssertEqual(raw.standardGrams, 100)
        XCTAssertEqual(raw.gramsPerMilliliter, 1.04)
        for label in ["GULEROD", " rå  gulerødder ", "Gulerodsstykker", "gulerodsstave", raw.name] {
            XCTAssertEqual(FoodReference.lookup(label), raw, label)
        }
    }

    func testPreparationIsSignificantAndMixedDishesDoNotPartiallyMatch() {
        for label in ["", "brød", "smør", "sovs", "kartoffel", "kartofler", "kartoffelsalat",
                      "ris", "ris med kylling", "rå ris", "pasta", "pasta med kødsovs",
                      "gulerodskage", "kogte gulerødder", "æblejuice", "tørrede abrikoser",
                      "syltet agurk", "jordbær og banan", "5 gulerødder"] {
            XCTAssertNil(FoodReference.lookup(label), label)
        }
        XCTAssertEqual(FoodReference.lookup("rå broccoli")?.foodID, 17)
        XCTAssertEqual(FoodReference.lookup("kogt broccoli")?.foodID, 914)
        XCTAssertEqual(FoodReference.lookup("kogte kartofler")?.carbsPer100g, 17.5)
    }

    func testBulkDensitiesOnlyWhereDocumented() throws {
        let rice = try XCTUnwrap(FoodReference.lookup("kogte ris"))
        let pasta = try XCTUnwrap(FoodReference.lookup("kogt pasta"))
        XCTAssertEqual(rice.carbsPer100g, 28.5)
        XCTAssertEqual(pasta.carbsPer100g, 26.9)
        XCTAssertEqual(rice.gramsPerMilliliter, 0.73)
        XCTAssertEqual(pasta.gramsPerMilliliter, 0.59)
        let fruit = try XCTUnwrap(FoodReference.lookup("æblebåde"))
        XCTAssertEqual(fruit.carbsPer100g, 11.3)
        XCTAssertNil(fruit.gramsPerMilliliter)
    }

    func testPeeledMandarinAndRelatedCitrusRequireDistinctMatches() {
        XCTAssertEqual(FoodReference.lookup("Skrællet mandarin")?.foodID, 560)
        XCTAssertEqual(FoodReference.lookup("Mandarin uden skræl")?.foodID, 560)
        for label in ["klementin", "skrællet klementin", "clementine", "satsuma"] {
            XCTAssertNil(FoodReference.lookup(label))
            XCTAssertEqual(FoodReference.search(label).first?.foodID, 560)
            XCTAssertEqual(FoodReference.ingredientChoices(label).map(\.foodID), [560])
        }
        XCTAssertNil(FoodReference.lookup("mandel"))
        XCTAssertEqual(FoodReference.ingredientChoices("mandel").map(\.foodID), [35])
        XCTAssertNil(FoodReference.lookup("mandarinkage"))
    }
}
