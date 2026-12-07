import XCTest
@testable import xdrip

final class FoodReferenceCatalogTests: XCTestCase {
    func testFridaDeclarationValuesAndCanonicalNames() throws {
        for (name, id, carbs) in [("Croissant", 223, 41.7), (" CHOKOLADE,  mørk ", 1022, 59.6),
                                  ("Spinat rå", 50, 0.2), ("Tunsalat", 1945, 2.9),
                                  ("Pad Thai med rejer, takeaway", 1979, 18.1)] {
            let ref = try XCTUnwrap(FoodReferenceCatalog.lookup(name))
            XCTAssertEqual(ref.foodID, id)
            XCTAssertEqual(ref.carbsPer100g, carbs)
            XCTAssertEqual(FoodReference.lookup(ref.name), ref)
            XCTAssertTrue(FoodReferenceCatalog.isCatalogOnly(ref))
            XCTAssertNil(ref.gramsPerMilliliter)
        }
        let carrot = try XCTUnwrap(FoodReference.lookup("Gulerødder"))
        XCTAssertFalse(FoodReferenceCatalog.isCatalogOnly(carrot))
        XCTAssertEqual(carrot.gramsPerMilliliter, 1.04)
    }

    func testNoPartialOrGenericSubstitution() {
        for name in ["", "brød", "rugbrød", "ris", "ris med kylling", "pasta", "kartoffel",
                     "kartofler", "bolle", "smør", "sovs", "pizza", "nødder", "smørrebrød",
                     "gulerodskage", "kogte gulerødder", "æblejuice", "frikadelle", "sushi med kylling"] {
            XCTAssertNil(FoodReferenceCatalog.lookup(name), name)
        }
        for name in ["", "ris med kylling", "pizza med æble", "frikadelle", "kogte gulerødder"] {
            XCTAssertTrue(FoodReferenceCatalog.choices(name).isEmpty, name)
        }
    }

    func testVariantSelectionIsExplicitBoundedAndReopensSameFood() throws {
        for query in ["ris", "pasta", "kartofler", "chokolade", "æblejuice", "spinat", "sushi"] {
            let choices = FoodReferenceCatalog.choices(query)
            XCTAssertTrue((1...4).contains(choices.count), query)
            XCTAssertEqual(choices, FoodReferenceCatalog.choices(query.uppercased()))
            for ref in choices {
                XCTAssertEqual(FoodReference.lookup(ref.name), ref)
                XCTAssertLessThanOrEqual(ref.name.count, 90)
            }
        }
        XCTAssertTrue(FoodReferenceCatalog.choices("ris").allSatisfy { $0.name.lowercased().hasPrefix("ris,") || $0.foodID == 1973 })
        let juice = try XCTUnwrap(FoodReferenceCatalog.choices("æblejuice").first)
        XCTAssertEqual(juice.foodID, 1866)
        XCTAssertEqual(juice.carbsPer100g, 9.5)
        XCTAssertTrue(juice.name.contains("100 g"))
        XCTAssertNil(juice.gramsPerMilliliter)
    }
}
