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
}
