import XCTest
@testable import xdrip

final class FoodReferenceCatalogTests: XCTestCase {
    func testManualJuiceSearchFindsCompoundsWithoutAutomaticallyChoosingOne() {
        let choices = FoodReferenceCatalog.search("juice")
        XCTAssertGreaterThanOrEqual(choices.count, 10)
        XCTAssertTrue(choices.contains { $0.name.lowercased().contains("æblejuice") })
        XCTAssertNil(FoodReferenceCatalog.lookup("juice"))
        XCTAssertNil(FoodReferenceCatalog.lookup("frugtdrik"))
    }

    func testPhotoWordingOnlyResolvesCompleteEquivalentNames() throws {
        let cases: [(String, Int)] = [
            ("Skiver af agurk", 388), ("agurk i skiver", 388), ("tomat i skiver", 52),
            ("skiver af mørkt rugbrød", 1670), ("skive af kernerugbrød", 646),
            ("  Rød peberfrugt  i strimler ", 38), ("strimler af gul peberfrugt", 1721),
            ("hel mandarin", 560), ("en hel appelsin", 70), ("ristede løg", 114),
            ("icebergsalat", 479), ("frisk dild", 22), ("frisk purløg", 930), ("makrel i tomat", 960)
        ]
        for (label, id) in cases {
            XCTAssertNil(FoodReference.lookup(label), label)
            let ref = try XCTUnwrap(FoodReference.photoEquivalent(label), label)
            XCTAssertEqual(ref.foodID, id, label)
            XCTAssertEqual(FoodReference.lookup(ref.name), ref)
        }
        for label in ["agurk", "mandarinbåde", "skiver af æble", "mandarin i skiver", "halv mandarin",
                      "hel klementin", "skiver af rugbrød", "peberfrugt i strimler", "agurk i skiver med salt",
                      "syltet agurk i skiver", "2 skiver af mørkt rugbrød", "45 g agurk", "løg", "dild", "makrel"] {
            XCTAssertNil(FoodReference.photoEquivalent(label), label)
        }
    }

    func testOpenSandwichOffersBreadSeparatelyFromWholeDish() {
        for name in ["smørrebrød", " SMØRREBRØD  med æg og rejer ", "håndmad", "håndmadder",
                     "rugbrødsmad med ost", "rugbrødsmadder", "rugbrød med pålæg"] {
            XCTAssertNil(FoodReference.lookup(name), name)
            XCTAssertTrue(FoodReference.ingredientChoices(name).isEmpty, name)
            XCTAssertTrue(FoodReference.search(name).isEmpty, name)
            let bread = FoodReference.baseChoices(for: name)
            XCTAssertEqual(bread.map(\.foodID), [646, 1670, 1671, 413], name)
            for ref in bread {
                XCTAssertEqual(FoodReference.lookup(ref.name), ref)
                XCTAssertEqual(ref.breadComparison(1)?.grams, 50)
                XCTAssertEqual(ref.breadComparison(2)?.grams, 100)
            }
        }
        for name in ["smørrebrødssalat", "smørrebrødsbrød", "smørrebrødscreme", "rugbrød", "rugbrød med frø",
                     "sandwich", "pizza", "tomat", ""] {
            XCTAssertTrue(FoodReference.baseChoices(for: name).isEmpty, name)
        }
    }

    func testBiscuitLabelsResolveTheCanonicalFridaRowInSearchAndPhotos() throws {
        let cases: [(Int, [String])] = [
            (1173, ["Småkage", "småkager", "smaakage", "SMAAKAGER"]),
            (1574, ["cookie", "cookies", " amerikansk  cookie ", "amerikansk cookies", "amerikanske cookies"]),
            (1577, ["pebernød", "pebernødder"]),
            (1576, ["brunkage", "brunkager"]),
            (1578, ["klejne", "klejner"]),
            (320, ["vaniljekrans", "vaniljekranse", "vanillekrans", "vanillekranse", "vanilekrans", "vanilekranse"]),
            (174, ["finskbrød", "finsk brød"]),
            (967, ["mariekiks", "Marie kiks"]),
            (1115, ["digestivekiks", "digestive kiks"]),
            (1748, ["riskiks"])
        ]
        for (id, labels) in cases {
            for label in labels {
                let ref = try XCTUnwrap(FoodReference.lookup(label), label)
                XCTAssertEqual(ref.foodID, id, label)
                XCTAssertTrue(ref.catalogOnly, label)
                XCTAssertEqual(FoodReferenceCatalog.lookup(ref.name), ref, label)
                XCTAssertEqual(FoodReference.lookup(ref.name), ref, label)
                let matches = FoodReference.search(label)
                XCTAssertEqual(matches.first, ref, label)
                XCTAssertEqual(Set(matches.map(\.foodID)).count, matches.count, label)
            }
        }
    }

    func testBiscuitChoicesAreExplicitAndKeepThePhotoAndSearchOrder() throws {
        let canonical = try XCTUnwrap(FoodReference.lookup("småkage"))
        for name in ["småkage", "småkager", "smaakager", canonical.name] {
            let choices = FoodReference.ingredientChoices(name)
            XCTAssertEqual(Array(choices.prefix(2)).map(\.foodID), [1173, 1574], name)
            XCTAssertEqual(Array(FoodReference.search(name).prefix(2)).map(\.foodID), [1173, 1574], name)
        }
        for name in ["chocolate chip cookie", "Chocolate chip cookies", "chokoladecookie",
                     "chokoladecookies", "cookie med chokolade", "småkager med chokolade"] {
            XCTAssertNil(FoodReference.lookup(name), name)
            XCTAssertEqual(FoodReference.ingredientChoices(name).first?.foodID, 1574, name)
            XCTAssertEqual(FoodReference.search(name).first?.foodID, 1574, name)
        }
        XCTAssertNil(FoodReference.lookup("kiks"))
        XCTAssertEqual(Array(FoodReference.ingredientChoices("kiks").prefix(2)).map(\.foodID), [967, 1115])
        XCTAssertTrue(FoodReference.alternatives(for: ["småkage", "mælk"]).isEmpty)
        for name in ["cookie dough", "cookieis", "småkage med fyld", "sukkerfri småkager",
                     "chokoladeovertrukne riskiks", "kiks med ost", "vanilje", "kage"] {
            XCTAssertNil(FoodReference.lookup(name), name)
        }
    }

    func testManualSearchFindsFoodByPrefixAliasAndUnorderedWords() throws {
        XCTAssertTrue(FoodReference.search(" ").isEmpty)
        XCTAssertTrue(FoodReference.search("å").isEmpty)
        XCTAssertEqual(FoodReference.search("  ORANGE ").first?.foodID, 70)
        XCTAssertTrue(FoodReference.search("chok mør").contains { $0.foodID == 1022 })
        XCTAssertTrue(FoodReference.search("mør chok").contains { $0.foodID == 1022 })
        XCTAssertTrue(FoodReference.search("gulerød").contains { $0.foodID == 24 })
        XCTAssertTrue(FoodReference.lookup("frits") == nil)
        XCTAssertTrue(FoodReference.search("pomfritter").contains { $0.foodID == 1209 })
        XCTAssertTrue(FoodReference.alternatives(for: ["frits"]).contains { $0.foodID == 1209 })
        let matches = FoodReference.search("rug")
        XCTAssertFalse(matches.isEmpty)
        XCTAssertEqual(matches, FoodReference.search("RUG"))
        XCTAssertEqual(Set(matches.map(\.foodID)).count, matches.count)
        XCTAssertLessThanOrEqual(matches.count, 24)
        for ref in matches { XCTAssertEqual(FoodReference.lookup(ref.name), ref) }
    }

    func testCorrectOnePhotoItemKeepsEditedGramsAndOtherItem() throws {
        var review = FoodReview(label: .init(), meals: [], items: [
            .init(name: "ukendt frugt", estimatedGrams: 150, alternativeNames: ["Appelsin", "Mandarin", "Orange"]),
            .init(name: "Gulerod", estimatedGrams: 30)
        ])
        let first = review.lines[0].id
        let other = review.lines[1]
        XCTAssertEqual(review.lines[0].visualChoices.map(\.foodID), [70, 560])
        XCTAssertNil(review.reviewedMeal())
        review.lines[0].quantity = "125"
        review.replaceFood(lineID: first, with: try XCTUnwrap(FoodReference.lookup("Appelsin")))
        XCTAssertEqual(review.lines[0].id, first)
        XCTAssertEqual(review.lines[0].quantity, "125")
        XCTAssertEqual(review.lines[1], other)
        XCTAssertTrue(review.lines[0].visualChoices.isEmpty)
        XCTAssertEqual(review.reviewedMeal()?.grams, 12.11)
    }

    func testCorrectionDoesNotReuseAnotherFoodsDensityOrFavoriteIdentity() throws {
        let carrot = try XCTUnwrap(FoodReference.lookup("Gulerødder"))
        let orange = try XCTUnwrap(FoodReference.lookup("Appelsin"))
        var line = FoodLine(reference: carrot, volumeML: 200)
        XCTAssertEqual(line.proposal?.source, .depth)
        line.useReference(orange)
        XCTAssertEqual(line.proposal?.source, .standard)
        let original = PenFavoriteMeal(name: "Min portion", grams: 20, kind: .normal)
        var review = FoodReview(label: .init(), meals: [])
        review.restore(original)
        review.replaceFood(lineID: review.lines[0].id, with: orange)
        XCTAssertNil(review.original)
        XCTAssertNotEqual(review.reviewedMeal()?.id, original.id)
    }

    func testManuallyRenamingARestoredPhotoFoodNeedsANewDeclaration() throws {
        let oldMeal = PenFavoriteMeal(name: "Min gamle ret", grams: 20, kind: .normal)
        var review = FoodReview(label: .init(), meals: [oldMeal])
        review.restore(oldMeal)
        review.lines[0].editName("En anden ret")
        review.checkIdentity()
        XCTAssertNil(review.original)
        XCTAssertNil(review.reviewedMeal())
        XCTAssertTrue(review.lines[0].carbs.isEmpty)
    }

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
