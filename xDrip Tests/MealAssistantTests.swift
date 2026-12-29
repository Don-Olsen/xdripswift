import ImageIO
import UIKit
import XCTest
@testable import xdrip

@MainActor final class MealAssistantTests: XCTestCase {
    private let pass = String(repeating: "a", count: 64)

    func testManufacturerServingReferenceAndVisibleSizeAreIndependent() throws {
        let id = UUID().uuidString.lowercased()
        let text = #"""
        {"mealVersion":2,"isolated":false,"items":[{"id":"\#(id)","product":{
            "name":"Barebells Chocolate Milkshake","unit":"ml","amount":330,"panel":"absent",
            "sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceKind":"manufacturer",
            "sourceMarket":"DK","sourceURL":"https://barebells.dk/produkt/chocolate-milkshake",
            "sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g",
            "basis":{"carbs":12,"amount":330,"unit":"ml"},"carbsPer100":null
        }}]}
        """#
        let product = try XCTUnwrap(MealAssistantRelay.recognition(Data(text.utf8)).product)
        XCTAssertEqual(product.basis, FoodBasis(carbs: 12, amount: 330, unit: .ml))
        XCTAssertNil(product.carbsPer100)
        XCTAssertEqual(product.basis?.grams(for: 165), 6)
        let danishSite = text.replacingOccurrences(of: "barebells.dk/produkt/", with: "barebells.com/da-dk/produkt/")
        XCTAssertEqual(try MealAssistantRelay.recognition(Data(danishSite.utf8)).product?.basis, product.basis)
        let native = text.replacingOccurrences(of: "Barebells", with: "Fjørd")
            .replacingOccurrences(of: "barebells.dk", with: "fjoerd.dk")
        XCTAssertEqual(try MealAssistantRelay.recognition(Data(native.utf8)).product?.basis, product.basis)
        for domain in ["fjord.dk", "fjoerd.com", "fjoerd.dk.example.com"] {
            XCTAssertThrowsError(try MealAssistantRelay.recognition(Data(native.replacingOccurrences(of: "fjoerd.dk", with: domain).utf8)))
        }
        for other in ["da-se", "de-de", "en-us", "da-dk-test"] {
            let mismatch = danishSite.replacingOccurrences(of: "da-dk", with: other)
            XCTAssertThrowsError(try MealAssistantRelay.recognition(Data(mismatch.utf8)))
        }
        for (original, wrong) in [("330 ml", "100 ml"), ("330 ml", "330 g"), ("12 g", "30 g"),
                                  ("pr. 330 ml", "Protein pr. 330 ml"), ("/produkt/", "/en-us/"),
                                  ("Kulhydrat 12 g", "Heraf sukkerarter 12 g"),
                                  ("DK", "US"), ("Chokolade", "Vanilla"), ("barebells.dk", "unknown.dk"),
                                  (#""carbsPer100":null"#, #""carbsPer100":12"#)] {
            XCTAssertThrowsError(try MealAssistantRelay.recognition(Data(text.replacingOccurrences(of: original, with: wrong).utf8)), "Accepted \(wrong) for \(original)")
        }
    }

    func testTwoPackagesAndSafeWhitespaceSurviveOneReply() throws {
        let rows = (0..<2).map { _ in
            #"{"id":"\#(UUID().uuidString.lowercased())","product":{"name":"Demo Juice","unit":"ml","panel":"readable","carbsPer100":6}}"#
        }
        let food = #"{"id":"\#(UUID().uuidString.lowercased())","food":{"name":" café  latte ","partial":false,"uncertain":false}}"#
        let body = #"{"mealVersion":2,"isolated":false,"items":[\#((rows+[food]).joined(separator: ","))]}"#
        let result = try MealAssistantRelay.recognition(Data(body.utf8))
        XCTAssertEqual(result.entries.count, 3)
        XCTAssertEqual(result.items.first?.name, "café latte")
    }

    func testComparableProductNamesAndRealReferenceFromOCR() {
        XCTAssertTrue(FoodPackageProduct.sameName("Eksempel Chokolade Milkshake", "Eksempel  Milkshake Chocolate"))
        XCTAssertFalse(FoodPackageProduct.sameName("Eksempel Chokolade Milkshake", "Eksempel Milkshake Vanilla"))
        XCTAssertFalse(FoodPackageProduct.sameName("Eksempel Sukkerfri Juice", "Eksempel Juice Uden tilsat sukker"))
        let read = FoodLabelReader.parse(lines: ["Pr. 330 ml", "Kulhydrat 12 g"])
        XCTAssertEqual(read.basis, FoodBasis(carbs: 12, amount: 330, unit: .ml))
        XCTAssertNil(read.packageAmount)
    }

    func testTwoExplicitColumnsKeepTheActualReferenceAndNeverConvertBetweenUnits() {
        let expected = FoodBasis(carbs: 12, amount: 330, unit: .ml)
        let dual = FoodLabelReader.parse(lines: ["Pr. 100 ml | pr. 330 ml", "Kulhydrat 3,6 g | 12 g"])
        XCTAssertEqual(dual.basis, expected)
        XCTAssertNil(dual.packageAmount)
        let reversed = FoodLabelReader.parse(lines: ["Pr. 330 ml pr. 100 ml", "Kulhydrat 12 g 3,6 g"])
        XCTAssertEqual(reversed.basis, expected)
        let conflict = FoodLabelReader.parse(lines: ["Pr. 100 ml | pr. 330 ml", "Kulhydrat 3,6 g | 20 g"])
        XCTAssertNil(conflict.basis)
        let twoUnits = ["Pr. 100 g / Pr. 330 ml", "Kulhydrat 3,6 g / 12 g"]
        XCTAssertEqual(FoodLabelReader.parse(lines: ["Netto 330 ml"] + twoUnits).basis, expected)
        XCTAssertNil(FoodLabelReader.parse(lines: twoUnits).basis)
        XCTAssertNil(FoodLabelReader.parse(lines: ["Indhold 250 ml"] + twoUnits).basis)
        XCTAssertNil(FoodLabelReader.parse(lines: ["Indhold 330 ml", "Netto 100 g"] + twoUnits).basis)
    }

    func testVariantLookupContainsOnlyAConsentedProductAndChecksReturnedIdentity() throws {
        let manual = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let relay = manual.usingAutomaticPhotos(true)
        let name = try XCTUnwrap(FoodPackageProduct.variantName("Demo Chocolate Milkshake", replacingWith: "Det er vanilje."))
        XCTAssertEqual(name, "Demo Vanilje Milkshake")
        XCTAssertNil(FoodPackageProduct.variantName("Demo Chocolate Caramel Drink", replacingWith: "vanilje"))
        XCTAssertNil(FoodPackageProduct.variantName("Demo Chocolate Milkshake", replacingWith: "23 E insulin"))
        let input = MealAssistantRelay.Input.productLookup(name: name, amount: 330, unit: .ml, consent: true)
        let request = try relay.request(input)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["productLookup"])
        let product = try XCTUnwrap(object["productLookup"] as? [String: Any])
        XCTAssertEqual(Set(product.keys), ["name", "amount", "unit"])
        XCTAssertEqual(product["name"] as? String, name)
        XCTAssertEqual(product["amount"] as? Int, 330)
        XCTAssertEqual(product["unit"] as? String, "ml")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Version"), "2")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Meal-Request-ID"))
        XCTAssertThrowsError(try manual.request(input))
        XCTAssertThrowsError(try relay.request(input, declarationOnly: true))
        XCTAssertThrowsError(try relay.request(.productLookup(name: name, amount: nil, unit: nil, consent: false)))
        XCTAssertThrowsError(try relay.request(.productLookup(name: "blodsukker 6", amount: nil, unit: nil, consent: true)))
        XCTAssertThrowsError(try relay.request(.productLookup(name: name, amount: 330, unit: nil, consent: true)))

        let response = #"{"mealVersion":2,"isolated":false,"items":[{"id":"\#(UUID().uuidString.lowercased())","product":{"name":"Demo Milkshake Vanilla","unit":"ml","amount":330,"panel":"absent","lookupReason":"noSource"}}]}"#
        let result = try MealAssistantRelay.lookupResult(Data(response.utf8), name: name, amount: 330, unit: .ml)
        XCTAssertNil(result.basis)
        XCTAssertThrowsError(try MealAssistantRelay.lookupResult(Data(response.utf8), name: name, amount: 250, unit: .ml))
        XCTAssertThrowsError(try MealAssistantRelay.lookupResult(Data(response.utf8), name: name, amount: 330, unit: .g))
        XCTAssertThrowsError(try MealAssistantRelay.lookupResult(Data(response.utf8), name: "Demo Chocolate Milkshake", amount: 330, unit: .ml))
    }

    func testBadgeSeparatorPreservesPercentageAndSugarIdentity() {
        let front = "Fjord Milkshake Banan 0,2% fedt, ikke tilsat sukker"
        XCTAssertTrue(FoodPackageProduct.compatibleName(front, "Fjord Milkshake Banan 0.2%"))
        for other in ["Fjord Milkshake Banan 2%", "Fjord Milkshake Banan 0,2% sukkerfri",
                      "Fjord Milkshake Vanilje 0,2%"] {
            XCTAssertFalse(FoodPackageProduct.compatibleName(front, other))
        }
    }

    func testOptionalClaimsAndBarcodeAreIndependentEvidence() {
        let name = "Test Chokolade Milkshake"
        XCTAssertTrue(FoodPackageProduct.compatibleName(name, "Test Milkshake Chocolate No Added Sugar"))
        XCTAssertTrue(FoodPackageProduct.compatibleName(name, "Test Milkshake Uden tilsat sukker Chokolade"))
        for other in ["Test Milkshake Vanilla", "Test Chocolate Milkshake Sukkerfri",
                      "Test Chokolade Drik", "Andet Chocolate Milkshake", "Test Chocolate Milkshake Original"] {
            XCTAssertFalse(FoodPackageProduct.compatibleName(name, other), other)
        }
        XCTAssertFalse(FoodPackageProduct.compatibleName(name + " uden tilsat sukker", name + " Sugar Free"))
        let read = FoodLabelRead(barcode: "5700000000011")
        let result = FoodPackageProduct(name: name, amount: 330, unit: .ml, carbsPer100: nil, sourceURL: nil,
            panel: "readable", referenceBasis: .init(carbs: 12, amount: 330, unit: .ml), barcode: "5700000000028")
        XCTAssertTrue(result.valid)
        XCTAssertNil(FoodLabelRead().combining(result).barcode)
        XCTAssertNotNil(read.combining(result).frontConflict)
        XCTAssertNil(read.combining(result).basis)
        var noCode = result
        noCode.barcode = nil
        XCTAssertNil(read.combining(noCode).frontConflict)
        noCode.barcode = "5700000000012"
        XCTAssertFalse(noCode.valid)
    }

    func testMealV2NegotiatesOnlyWithProductConsentAndConfirmsAllCapabilities() throws {
        let manual = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let server = manual.usingAutomaticPhotos(true)
        let photo = MealAssistantRelay.Input.photo(Data([255, 216, 255]))
        for request in [try server.request(.question("ping")), try server.request(photo), try manual.request(photo, explicitLookup: true),
                        try server.request(.retryLookup(pass))] {
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Version"), "2")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Products"), "1")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Lookup"), "1")
        }
        for request in [try manual.request(photo), try server.request(photo, declarationOnly: true),
                        try server.request(.question("om en time?"))] {
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Meal-Version"))
        }
        let ping = Data(#"{"minutes":0}"#.utf8)
        func check(_ products: String?, _ lookup: String?, _ version: String?) throws -> Bool {
            try MealAssistantRelay.validateProbe(ping, productsRequired: false, products: products,
                                                 estimates: "1", lookup: lookup, version: version).mealV2
        }
        XCTAssertTrue(try check("1", "1", "2"))
        XCTAssertFalse(try check("1", "1", nil))
        XCTAssertFalse(try check("1", "1", "3"))
        XCTAssertFalse(try check(nil, "1", "2"))
        XCTAssertFalse(try check("1", nil, "2"))
    }

    func testMealV2MixedReplyPreservesOrderSizeEvidenceAndDisablesDepth() async throws {
        let first = UUID(), second = UUID()
        let photo = Data(#"""
        {"mealVersion":2,"isolated":true,"items":[
          {"id":"\#(first.uuidString.lowercased())","product":{"name":"Rynkeby Æblejuice","unit":"ml","amount":200,
            "panel":"absent","carbsPer100":10,"sourceURL":"https://www.rynkeby.dk/fixture","sourceKind":"manufacturer",
            "sourceMarket":"DK","sourceName":"Rynkeby Æblejuice","sourceColumn":"pr. 100 ml","carbohydrateRow":"Kulhydrat 10 g",
            "estimatedCarbsPer100":null,"consumedAmount":100}},
          {"id":"\#(second.uuidString.lowercased())","food":{"name":"rundstykke","partial":false,"uncertain":false,
            "visibleGrams":40,"pieces":1,"carbsPer100g":40}}
        ]}
        """#.utf8)
        let response = await AutomaticMealPhoto.recognize { photo }
        XCTAssertEqual(response.status, .received)
        XCTAssertNil(response.product)
        XCTAssertEqual(response.entries.map(\.id), [first, second])
        let product = try XCTUnwrap(response.entries.first?.product)
        XCTAssertEqual(product.amount, 200)
        XCTAssertEqual(product.consumedAmount, 100)
        XCTAssertEqual(product.basis?.grams(for: 100), 10)
        XCTAssertEqual(response.items.count, 1)
        XCTAssertEqual(response.entries.last?.food, response.items.first)
        XCTAssertEqual(response.items.first?.isolatedOnFlatSurface, false)
    }

    func testMealV2NeverConvertsAnEstimateOrAnUnattributedNumberToAPanel() throws {
        let id = UUID().uuidString.lowercased()
        let estimate = #"{"name":"Demo Juice","panel":"absent","unit":"ml","amount":250,"consumedAmount":125,"estimatedCarbsPer100":8.4,"lookupReason":"noSource"}"#
        func product(_ text: String) throws -> FoodPackageProduct {
            let reply = #"{"mealVersion":2,"isolated":false,"items":[{"id":"\#(id)","product":\#(text)}]}"#
            let response = try MealAssistantRelay.recognition(Data(reply.utf8))
            return try XCTUnwrap(response.product)
        }
        for reason in ["noSource", "notSearched", "sourceRejected", "technical", "sizeMissing"] {
            let result = try product(estimate.replacingOccurrences(of: "noSource", with: reason))
            XCTAssertNil(result.basis)
            XCTAssertNil(FoodLabelRead().combining(result).basis)
            XCTAssertEqual(result.estimatedCarbsPer100, 8.4)
        }
        for (old, new) in [("8.4", "101"), ("8.4", "-1"), ("8.4", "7.314"), ("125", "251"),
                           ("absent", "readable"), ("absent", "unknownVariant"), ("noSource", "unitConflict"),
                           ("estimatedCarbsPer100", "carbsPer100"), ("panel", "wrongField")] {
            XCTAssertThrowsError(try product(estimate.replacingOccurrences(of: old, with: new)))
        }
        let panel = #"{"name":"Demo Juice","panel":"readable","unit":"ml","carbsPer100":0}"#
        XCTAssertEqual(try product(panel).basis?.carbs, 0)
        XCTAssertThrowsError(try product(panel.replacingOccurrences(of: "readable", with: "absent")))
        let lookup = #"{"name":"Demo Juice","panel":"absent","unit":"ml","carbsPer100":6,"sourceURL":"https://rynkeby.dk/fixture","sourceKind":"manufacturer"}"#
        XCTAssertThrowsError(try product(lookup))
        XCTAssertThrowsError(try product(lookup.replacingOccurrences(of: "Demo", with: "Rynkeby")))
        XCTAssertThrowsError(try product(lookup.replacingOccurrences(of: "Demo", with: "Rynkeby Zero")
            .replacingOccurrences(of: "rynkeby.dk", with: "rynkeby.dk.example.com")))
    }

    func testMealV2RejectsMixedVersionsDuplicateIDsAndAmbiguousRows() throws {
        XCTAssertFalse(FoodPackageProduct.distinctPhotoItems(foods: ["æblejuice"], products: ["Rynkeby Æblejuice"]))
        XCTAssertFalse(FoodPackageProduct.distinctPhotoItems(foods: ["rugbrød med ost", "ost"], products: []))
        XCTAssertTrue(FoodPackageProduct.distinctPhotoItems(foods: ["rugbrød", "ost"], products: ["Demo Juice"]))
        let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased()
        let row = #"{"id":"\#(a)","food":{"name":"æble","partial":false,"uncertain":false}}"#
        let other = row.replacingOccurrences(of: "æble", with: "banan")
        let duplicate = row.replacingOccurrences(of: a, with: b)
        let both = row.replacingOccurrences(of: #""food":"#, with: #""product":{"name":"demo"},"food":"#)
        for rows in [row + "," + other, row + "," + duplicate, both, #"{"id":"\#(a)"}"#,
                     row.replacingOccurrences(of: a, with: "invalid")] {
            let reply = #"{"mealVersion":2,"isolated":false,"items":[\#(rows)]}"#
            XCTAssertThrowsError(try MealAssistantRelay.recognition(Data(reply.utf8)))
        }
        for extra in [#""mealVersion":3,"#, #""mealVersion":2,"items":[],"#, #""items":[],"#] {
            let reply = #"{\#(extra)"isolated":false,"foods":[]}"#
            XCTAssertThrowsError(try MealAssistantRelay.recognition(Data(reply.utf8)))
        }
    }

    func testOldRelayReturnsOneLegacyReplyWithoutResendOrAssumedPanel() async throws {
        let response = Data(#"{"portionVersion":1,"isolated":false,"foods":[],"product":{"name":"Demo","unit":"ml","carbsPer100":7}}"#.utf8)
        var sends = 0
        let result = await AutomaticMealPhoto.recognize { sends += 1; return response }
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(result.status, .received)
        XCTAssertEqual(result.product?.name, "Demo")
        XCTAssertNil(result.product?.basis)
        XCTAssertTrue(result.entries.isEmpty)
    }

    func testCorrectionSendsOnlyConsentedTextAndMinimalDraftAndRejectsPrivateText() throws {
        let manual = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let server = manual.usingAutomaticPhotos(true)
        let juice = MealCorrectionItem(id: UUID(), name: "Æblejuice", unit: .ml)
        let text = "Jeg drikker kun halvdelen af juicen."
        let approved = MealAssistantRelay.Input.correction(text, items: [juice], consent: true)
        XCTAssertThrowsError(try manual.request(approved))
        XCTAssertNoThrow(try server.request(.correction("1/2 af juicen", items: [juice], consent: true)))
        XCTAssertThrowsError(try server.request(.correction(text, items: [juice], consent: false)))
        XCTAssertThrowsError(try server.request(.correction(text, items: [juice, juice], consent: true)))
        XCTAssertThrowsError(try server.request(.correction(text, items: [], consent: true)))
        let privateItem = MealCorrectionItem(id: UUID(), name: "Insulin", unit: .g)
        XCTAssertThrowsError(try server.request(.correction(text, items: [privateItem], consent: true)))
        for value in ["", "Blodsukker 6", "3 E insulin", "navn@example.com", "https://demo.com", String(repeating: "æ", count: 151)] {
            XCTAssertThrowsError(try server.request(.correction(value, items: [juice], consent: true)))
        }
        let request = try server.request(approved)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Version"), "2")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Meal-Request-ID"))
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["correction", "items"])
        XCTAssertEqual(body["correction"] as? String, text)
        XCTAssertEqual(body["items"] as? [[String: String]], [["id": juice.id.uuidString.lowercased(), "name": "Æblejuice", "unit": "ml"]])
    }

    func testCorrectionReplyCanOnlyChangeOneKnownTargetInItsOwnUnit() throws {
        let food = MealCorrectionItem(id: UUID(), name: "Brød", unit: .g)
        let juice = MealCorrectionItem(id: UUID(), name: "Æblejuice", unit: .ml)
        let id = juice.id.uuidString.lowercased()
        let scale = #"{"mealVersion":2,"change":{"id":"\#(id)","action":"scale","value":0.5,"unit":null,"name":null}}"#
        func change(_ json: String) throws -> MealPhotoChange {
            try MealAssistantRelay.change(Data(json.utf8), items: [food, juice])
        }
        XCTAssertEqual(try change(scale), .init(id: juice.id, action: "scale", value: 0.5, unit: nil, name: nil))
        let set = scale.replacingOccurrences(of: "scale", with: "set").replacingOccurrences(of: #""unit":null"#, with: #""unit":"ml""#)
        XCTAssertEqual(try change(set).unit, .ml)
        XCTAssertThrowsError(try change(set.replacingOccurrences(of: "ml", with: "g")))
        let bare = scale.replacingOccurrences(of: "0.5", with: "null")
        for action in ["remove", "clarify"] {
            XCTAssertEqual(try change(bare.replacingOccurrences(of: "scale", with: action)).action, action)
        }
        let variant = bare.replacingOccurrences(of: "scale", with: "variant")
            .replacingOccurrences(of: #""name":null"#, with: #""name":"Demo Zero""#)
        XCTAssertEqual(try change(variant).name, "Demo Zero")
        XCTAssertThrowsError(try change(variant.replacingOccurrences(of: "Demo Zero", with: "Medicin")))
        for (old, new) in [(id, UUID().uuidString.lowercased()), ("0.5", "0"), ("0.5", "10.1"), ("0.5", "0.1234"),
                           ("scale", "variant"), ("scale", "remove"), ("scale", "set"), ("scale", "log"),
                           (#""name":null"#, #""name":null,"carbs":15"#)] {
            XCTAssertThrowsError(try change(scale.replacingOccurrences(of: old, with: new)))
        }
    }

    func testWaterBrandOnlyOffersPlainWaterWithoutInventingADeclaration() throws {
        for reason in ["", #","lookupReason":"noSource""#, #","lookupReason":"unknownVariant""#] {
            let reply = #"{"portionVersion":1,"isolated":false,"foods":[],"product":{"name":"Egekilde""# + reason + "}}"
            let result = try MealAssistantRelay.recognition(Data(reply.utf8))
            let label = FoodLabelRead().combining(result.product)
            let review = AutomaticMealPhoto.draft(label: label, meals: [], items: result.items, depth: nil)
            XCTAssertEqual(review.title, "Egekilde")
            XCTAssertEqual(review.waterFront, .brand)
            XCTAssertNil(review.lines.first?.declaration)
            XCTAssertFalse(review.confirmedZeroPackage)
            XCTAssertNil(review.reviewedMeal(forCalculator: true))
            XCTAssertNil(FoodFrontChoice(front: label, meals: []))
            let followUp = FoodLabelFollowUp(name: review.title, code: nil)
            var other = followUp.draft(read: .init(basis: .init(carbs: 4, amount: 100, unit: .ml)), meals: [])
            XCTAssertNil(other.waterFront)
            other.lines[0].quantity = "250"
            XCTAssertEqual(other.reviewedMeal()?.grams, 10)
        }
    }

    func testWaterFrontNeverOverridesVariantsOrExistingEvidence() {
        func review(_ name: String, _ read: FoodLabelRead = .init()) -> FoodReview {
            FoodReview(label: read.combining(.init(name: name, amount: 500, unit: .ml,
                                                  carbsPer100: nil, sourceURL: nil)), meals: [])
        }
        XCTAssertTrue(FoodPackageProduct.sameName("Egekilde Dansk Vand", "Egekilde Danskvand"))
        for name in ["Egekilde med brus", "Egekilde Dansk Vand", "Danskvand", "Vand med brus", "Sparkling water"] {
            let draft = review(name)
            XCTAssertEqual(draft.waterFront, .sparkling, name)
            XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        }
        XCTAssertEqual(review("Egekilde uden brus").waterFront, .mineral)
        for name in ["Egekilde Juicy", "Egekilde Plus", "Egekilde Lemon", "Danskvand med sukker",
                     "Egekilde Danskvand Citrus", "Tonic Water", "Sodavand", "Vand", "Demo"] {
            XCTAssertNil(review(name).waterFront, name)
        }
        for label in [FoodLabelRead(ambiguous: true), .init(barcode: "96385074"),
                      .init(productConflict: true), .init(sharingBlock: "Private oplysninger"),
                      .init(variantMarks: ["citron"]), .init(otherDrinkMark: true),
                      .init(packMarks: [.init(amount: 330, unit: .ml)]), .init(isDeclarationRetake: true)] {
            XCTAssertNil(review("Egekilde", label).waterFront)
        }
        let panel = review("Egekilde", .init(basis: .init(carbs: 0, amount: 100, unit: .ml)))
        XCTAssertNil(panel.waterFront)
        XCTAssertTrue(panel.confirmedZeroPackage)
        let withCarbs = review("Egekilde", .init(basis: .init(carbs: 4, amount: 100, unit: .ml)))
        XCTAssertNil(withCarbs.waterFront)
        XCTAssertFalse(withCarbs.confirmedZeroPackage)
        let water = FoodPlateItem(name: "danskvand")
        XCTAssertEqual(FoodReview(label: .init(), meals: [], items: [water]).waterFront, .sparkling)
        for items in [[water, FoodPlateItem(name: "brød")], [.init(name: "danskvand", needsIdentityChoice: true)],
                      [.init(name: "danskvand", aiCarbsPer100g: 5)]] {
            XCTAssertNil(FoodReview(label: .init(), meals: [], items: items).waterFront)
        }
        let conflict = FoodReview(label: .init(otherDrinkMark: true), meals: [],
                                  items: [water, FoodPlateItem(name: "rugbrød")])
        XCTAssertNil(conflict.lines[0].declaration)
        XCTAssertNil(conflict.reviewedMeal(forCalculator: true))
        let uncertain = FoodPackageProduct(name: "Egekilde med mild brus", amount: nil, unit: .ml,
                                            carbsPer100: nil, sourceURL: nil, lookupReason: .unknownVariant)
        XCTAssertEqual(FoodReview(label: .init(product: uncertain), meals: []).waterFront, .unspecified)
    }

    func testWaterTextOnTheFrontRemainsLocalAndVariantEvidenceWins() {
        func read(_ rows: [String]) -> FoodLabelRead {
            FoodLabelReader.analyze(fragments: rows.enumerated().map { index, text in
                .init(text: text, box: .init(x: 0.3, y: 0.65 - CGFloat(index) * 0.12, width: 0.4, height: 0.06))
            }, barcodes: [])
        }
        let logo = read(["EGEKILDE", "50 cl"])
        XCTAssertEqual(logo.waterMark, .brand)
        XCTAssertFalse(logo.isPackage)
        XCTAssertNil(logo.savedFrontName)
        XCTAssertNil(logo.basis)
        let bottle = read(["Naturligt mineralvand", "Fra kilden i skoven", "EGEKILDE", "UDEN BRUS / STILL"])
        XCTAssertEqual(bottle.waterMark, .brand)
        XCTAssertNil(bottle.basis)
        XCTAssertEqual(read(["Dansk", "Vand"]).waterMark, .sparkling)
        for variant in ["JUICY", "PLUS", "Lemon", "TONIC", "Citron", "Blodappelsin", "Rabarber", "FRUGTJUICE"] {
            let local = read(["EGEKILDE", variant])
            XCTAssertNil(local.waterMark)
            let merged = local.combining(.init(name: "Egekilde", amount: nil, unit: nil, carbsPer100: nil, sourceURL: nil))
            XCTAssertNil(FoodReview(label: merged, meals: []).waterFront, variant)
        }
    }

    func testCurrentAndLegacySourceConflictDoesNotPopulateAnIngredientOrReturnThroughManualEditor() throws {
        for kind in [FoodPackageProduct.SourceKind.retailer, nil] {
            let item = FoodPackageProduct(name: "Kingsway Multifrugtdrik", amount: 250, unit: .ml, carbsPer100: 9.2,
                                          sourceURL: URL(string: "https://prej.dk/produkt/kingsway-multifrugtjuice-14565"),
                                          sourceKind: kind)
            let label = FoodLabelRead().combining(item)
            let editor = AutomaticMealPhoto.draft(label: label, meals: [], items: [], depth: nil)
            XCTAssertEqual(editor.label.frontConflict, .unitConflict)
            XCTAssertNil(editor.lines.first?.declaration)
            XCTAssertNil(editor.reviewedMeal())
        }
        let supplied = FoodLabelRead().combining(.init(name: "Arla Demo Drik", amount: nil, unit: .ml,
                                                       carbsPer100: 6, sourceURL: URL(string: "https://www.arla.dk/fixture/"),
                                                       lookupReason: .sizeMissing, sourceKind: .manufacturer))
        let missing = try XCTUnwrap(FoodFrontChoice(front: supplied, meals: []))
        XCTAssertNil(missing.size)
        XCTAssertEqual(missing.meal(quantity: 150, panelConfirmed: false, checking: [])?.grams, 9)
        var newPhoto = FoodLabelRead()
        newPhoto.packMarks.insert(.init(amount: 250, unit: .ml))
        let followUp = FoodLabelFollowUp(name: "Vare", code: nil, pack: newPhoto.suggestedPack)
        let other = followUp.draft(read: .init(basis: .init(carbs: 6, amount: 100, unit: .g)), meals: [])
        XCTAssertNil(other.package)
        XCTAssertEqual(other.label.frontConflict, .unitConflict)
        XCTAssertNil(other.reviewedMeal())
    }

    func testOneUserRequestedRetryContainsNoImageNameOCRQuestionOrOriginalRequest() throws {
        let server = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let enabled = server.usingAutomaticPhotos(true)
        let token = String(repeating: "09af", count: 16)
        XCTAssertThrowsError(try server.request(.retryLookup(token), explicitLookup: true))
        XCTAssertThrowsError(try enabled.request(.retryLookup("not a token")))
        XCTAssertThrowsError(try enabled.request(.retryLookup(token), declarationOnly: true))
        let request = try enabled.request(.retryLookup(token))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String], ["lookupToken": token])
        for header in ["X-Meal-Lookup", "X-Meal-Products", "X-Meal-Portions"] {
            XCTAssertEqual(request.value(forHTTPHeaderField: header), "1")
        }
        let photo = MealAssistantRelay.Input.photo(Data([255, 216, 255]))
        XCTAssertEqual(try enabled.request(photo).value(forHTTPHeaderField: "X-Meal-Lookup"), "1")
        XCTAssertNil(try enabled.request(photo, declarationOnly: true).value(forHTTPHeaderField: "X-Meal-Lookup"))
        XCTAssertNil(try server.request(photo).value(forHTTPHeaderField: "X-Meal-Lookup"))
        XCTAssertNil(try enabled.request(.question("Om en time?")).value(forHTTPHeaderField: "X-Meal-Lookup"))
    }

    func testLookupWithoutPhotoCannotReplaceTheSeenProductOrChangeUnit() throws {
        let token = String(repeating: "1c", count: 32)
        let failed = FoodPackageProduct(name: "ARLA  Æble Juice", amount: 250, unit: .ml, carbsPer100: nil,
                                        sourceURL: nil, lookupReason: .technical, lookupToken: token)
        let front = FoodLabelRead().combining(failed)
        XCTAssertEqual(front.retryToken, token)
        XCTAssertNil(front.afterRetry(nil).retryToken)
        XCTAssertNil(front.afterRetry(failed).retryToken)
        XCTAssertNil(front.afterRetry(nil).basis)
        let url = try XCTUnwrap(URL(string: "https://www.arla.dk/produkter/fixture/"))
        func response(_ name: String = "Arla Æblejuice", _ unit: FoodBasis.Unit = .ml, _ size: Double = 250) -> FoodLabelRead {
            front.afterRetry(.init(name: name, amount: size, unit: unit, carbsPer100: 6, sourceURL: url, sourceKind: .manufacturer))
        }
        XCTAssertEqual(response().basis?.carbs, 6)
        XCTAssertNil(response().retryToken)
        XCTAssertNil(response("Arla Æblejuice Zero").basis)
        XCTAssertEqual(response("Arla Æblejuice", .g).frontConflict, .unitConflict)
        XCTAssertEqual(response("Arla Æblejuice", .ml, 500).frontConflict, .sizeConflict)
        XCTAssertNil(response("Arla Æblejuice", .ml, 500).basis)
        var blocked = front
        blocked.sharingBlock = "Privat"
        XCTAssertNil(blocked.retryToken)
        XCTAssertNil(blocked.afterRetry(response().product).basis)
    }

    func testPossibleListingRequiresCheckingActualLabelAndNeverAddsBarcode() throws {
        let label = FoodLabelRead().combining(.init(name: "KINGSWAY Multi  Frugtdrik", amount: nil, unit: nil,
                                                    carbsPer100: nil, sourceURL: nil))
        let choice = try XCTUnwrap(FoodFrontChoice(front: label, meals: []))
        XCTAssertTrue(choice.checkPanel)
        XCTAssertNil(choice.meal(quantity: 250, panelConfirmed: false, checking: []))
        let full = try XCTUnwrap(choice.meal(quantity: 250, panelConfirmed: true, checking: []))
        XCTAssertNil(full.food?.barcode)
        XCTAssertEqual(full.grams, 23)
        XCTAssertEqual(choice.meal(quantity: 125, panelConfirmed: true, checking: [])?.grams, 11.5)
        XCTAssertEqual(choice.meal(quantity: 150, panelConfirmed: true, checking: [])?.grams, 13.8)
        XCTAssertNil(choice.meal(quantity: 0, panelConfirmed: true, checking: []))
        XCTAssertNil(FoodReview(label: label, meals: []).reviewedMeal())
        for change: (inout FoodLabelRead) -> Void in [
            { $0.barcode = "4006381333931" }, { $0.variantMarks.insert("zero") },
            { $0.packMarks.insert(.init(amount: 500, unit: .ml)) },
            { $0.packMarks.insert(.init(amount: 250, unit: .g)) },
            { $0.product?.lookupReason = .unknownVariant }
        ] {
            var changed = label
            change(&changed)
            XCTAssertNil(FoodFrontChoice(front: changed, meals: []))
            XCTAssertNil(changed.checkingFront(in: []).basis)
        }
    }

    func testConfirmedRepeatKeepsLibraryIdentityWithoutFabricatingScannedCode() throws {
        let suite = "food-front-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PenFavoriteMealStore(defaults: defaults)
        let part = FoodPortion.Part(name: "Juice", basis: .init(carbs: 8, amount: 100, unit: .ml), quantity: 250)
        let food = FoodPortion(barcode: "4006381333931", packageAmount: 250, parts: [part], packageSource: .panel)
        let saved = PenFavoriteMeal(name: "Demo Æblejuice", grams: 20, kind: .normal, food: food)
        let library = try store.save(saved)
        let read = FoodLabelRead(savedFrontName: "DEMO Æble Juice")
        let match = try XCTUnwrap(FoodFrontChoice(front: read, meals: library))
        XCTAssertNil(match.meal(quantity: 125, panelConfirmed: false, checking: []))
        let half = try XCTUnwrap(match.meal(quantity: 125, panelConfirmed: false, checking: library))
        XCTAssertNil(half.food?.barcode)
        try store.rememberFood(half, original: match.draft.original, loggedGrams: 10, loggedKind: .normal)
        let refreshed = try store.meals()
        XCTAssertEqual(refreshed.count, 1)
        XCTAssertEqual(refreshed.first?.lastScan?.barcode, food.barcode)
        XCTAssertEqual(refreshed.first?.lastScan?.parts.first?.quantity, 125)
        XCTAssertNotNil(FoodFrontChoice(front: read, meals: refreshed))
    }

    func testProductSetupProbeAndPhotoHaveSeparateCapabilities() throws {
        let server = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let enabled = server.usingAutomaticPhotos(true)
        let probe = try enabled.request(.question("ping"))
        XCTAssertEqual(probe.value(forHTTPHeaderField: "X-Meal-Products"), "1")
        XCTAssertEqual(probe.value(forHTTPHeaderField: "X-Meal-Estimates"), "1")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(probe.httpBody)) as? [String: String], ["question": "ping"])
        XCTAssertNil(probe.value(forHTTPHeaderField: "X-Meal-Request-ID"))
        XCTAssertNil(try server.request(.question("ping")).value(forHTTPHeaderField: "X-Meal-Products"))
        XCTAssertNil(try enabled.request(.question("Om en time?")).value(forHTTPHeaderField: "X-Meal-Products"))
        XCTAssertNil(try enabled.request(.question("Om en time?")).value(forHTTPHeaderField: "X-Meal-Estimates"))
        let photo = try enabled.request(.photo(Data([255, 216, 255])))
        XCTAssertEqual(photo.value(forHTTPHeaderField: "X-Meal-Estimates"), "1")
    }

    func testOldPingIsStillUsableAndNeverConfirmsUnadvertisedEstimates() throws {
        let body = Data(#"{"minutes":0}"#.utf8)
        let legacy = try MealAssistantRelay.validateProbe(body, productsRequired: true, products: "1", estimates: nil)
        XCTAssertTrue(legacy.products)
        XCTAssertFalse(legacy.estimates)
        XCTAssertFalse(legacy.lookupDetails)
        XCTAssertTrue(try MealAssistantRelay.validateProbe(body, productsRequired: true, products: "1",
                                                          estimates: nil, lookup: "1").lookupDetails)
        let current = try MealAssistantRelay.validateProbe(body, productsRequired: true, products: "1", estimates: "1")
        XCTAssertTrue(current.estimates)
        XCTAssertThrowsError(try MealAssistantRelay.validateProbe(body, productsRequired: true, products: nil, estimates: "1"))
        XCTAssertThrowsError(try MealAssistantRelay.validateProbe(Data(#"{"minutes":45}"#.utf8),
            productsRequired: false, products: nil, estimates: "1"))
        let manual = try MealAssistantRelay.validateProbe(body, productsRequired: false, products: nil, estimates: "2")
        XCTAssertFalse(manual.estimates)
    }

    func testNutrientEstimateIsOnlyAProposalForUncertainPortionsAndUnknownRecipes() throws {
        func photo(_ value: String, uncertain: Bool = false, version: Int = 1) throws -> FoodPlateItem {
            let reply = Data(#"{"foods":[{"name":"demoret","partial":false,"uncertain":\#(uncertain),"visibleGrams":200,"carbsPer100g":\#(value)}],"isolated":false,"portionVersion":\#(version)}"#.utf8)
            return try XCTUnwrap(MealAssistantRelay.items(reply).first)
        }
        for value in ["-1", "101", "null", "8.123"] { XCTAssertNil(try photo(value).aiCarbsPer100g) }
        XCTAssertNil(try photo("8", uncertain: true).aiCarbsPer100g)
        XCTAssertNil(try photo("8", version: 2).aiCarbsPer100g)
        let item = try photo("8.5")
        XCTAssertEqual(item.aiCarbsPer100g, 8.5)
        let draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        XCTAssertNil(draft.lines.first?.declaration)
    }

    func testRetryCanOnlyOfferAProductForASingleUntouchedUnresolvedFood() throws {
        let item = try XCTUnwrap(MealAssistantRelay.items(portionReply("Frugtdrik", grams: 250, pieces: 1)).first)
        let photo = FoodReview(label: .init(), meals: [], items: [item])
        let product = FoodPackageProduct(name: "Demo Frugtdrik", amount: 250, unit: .ml, carbsPer100: 8, sourceURL: nil)
        let better = FoodReview(label: FoodLabelRead().combining(product), meals: [])
        let snapshot = MealPhotoSnapshot(photo)
        XCTAssertTrue(snapshot.canReplace(with: better))
        XCTAssertFalse(snapshot.canReplace(with: photo))
        XCTAssertEqual(better.lines.first?.quantity, "")
        XCTAssertNil(better.reviewedMeal(forCalculator: true))
        var changed = photo
        changed.lines[0].quantity = "120"
        XCTAssertFalse(MealPhotoSnapshot(changed).canReplace(with: better))
        XCTAssertNotEqual(MealPhotoSnapshot(changed), snapshot)
        changed = photo
        changed.title = "Min drik"
        XCTAssertFalse(MealPhotoSnapshot(changed).canReplace(with: better))
        let mixed = FoodReview(label: .init(), meals: [], items: [item, FoodPlateItem(name: "gulerod")])
        XCTAssertFalse(MealPhotoSnapshot(mixed).canReplace(with: better))
    }

    func testProductProposalKeepsSizeSeparateFromConsumedAmountAndSurvivesSaving() async throws {
        let response = Data(#"{"portionVersion":1,"isolated":false,"foods":[],"product":{"name":"Demo Protein Karamel","amount":500,"unit":"ml","carbsPer100":7.3,"sourceURL":"https://demo.example.com/karamel"}}"#.utf8)
        let result = await AutomaticMealPhoto.recognize { response }
        XCTAssertEqual(result.status, .received)
        XCTAssertTrue(result.items.isEmpty)
        let label = FoodLabelRead().combining(result.product)
        var draft = FoodReview(label: label, meals: [])
        XCTAssertTrue(draft.isPackage)
        XCTAssertEqual(draft.title, "Demo Protein Karamel")
        XCTAssertEqual(draft.label.product?.sourceURL?.host, "demo.example.com")
        XCTAssertNil(draft.label.barcode)
        XCTAssertEqual(draft.package, 500)
        XCTAssertEqual(draft.lines[0].unit, .ml)
        XCTAssertNil(draft.reviewedMeal())
        draft.lines[0].quantity = "500"
        XCTAssertEqual(draft.reviewedMeal()?.grams, 36.5)
        draft.lines[0].quantity = "250"
        let meal = try XCTUnwrap(draft.reviewedMeal())
        XCTAssertEqual(meal.grams, 18.25)
        let reopened = try XCTUnwrap(FoodReview(libraryMeal: meal))
        XCTAssertTrue(reopened.isPackage)
        XCTAssertEqual(reopened.package, 500)
        XCTAssertEqual(reopened.reviewedMeal()?.grams, 18.25)
    }

    func testProductConflictsRequireReviewAndFollowUpDoesNotReuseLookup() {
        let web = FoodPackageProduct(name: "Demo Juice", amount: 500, unit: .ml, carbsPer100: 7.3,
                                     sourceURL: URL(string: "https://demo.example.com/juice"))
        let local = FoodLabelRead(basis: .init(carbs: 5, amount: 100, unit: .ml), evidence: "5 pr. 100 ml")
        let conflict = local.combining(web)
        XCTAssertTrue(conflict.productConflict)
        XCTAssertNil(conflict.basis)
        XCTAssertNil(conflict.packageAmount)
        XCTAssertNil(FoodLabelRead().combining(web, declarationOnly: true).basis)
        let pending = FoodLabelFollowUp(name: "Demo Juice", code: "4006381333931")
        let retake = pending.draft(read: local, meals: [])
        XCTAssertEqual(retake.title, "Demo Juice")
        XCTAssertTrue(retake.needsConfirmationOfCode)
        XCTAssertNil(retake.package)
        XCTAssertEqual(retake.lines.first?.declaration, local.basis)
        var another = local
        another.barcode = "96385074"
        let swapped = pending.draft(read: another, meals: [])
        XCTAssertNotEqual(swapped.title, pending.name)
        XCTAssertEqual(swapped.replacedCode, pending.code)
        XCTAssertTrue(swapped.needsConfirmationOfCode)
    }

    func testIncompleteProductDoesNotInventCarbsOrTrustAnInvalidSource() throws {
        let front = FoodPackageProduct(name: "Demo Protein", amount: 330, unit: .ml, carbsPer100: nil, sourceURL: nil)
        var draft = FoodReview(label: FoodLabelRead().combining(front), meals: [])
        draft.lines[0].quantity = "330"
        XCTAssertEqual(draft.lines[0].unit, .ml)
        XCTAssertNil(draft.reviewedMeal())
        let encoded = #"{"portionVersion":1,"isolated":false,"foods":[],"product":{"name":"Demo Juice","amount":250,"unit":"ml","carbsPer100":3.5,"sourceURL":"https://demo.example.com/juice"}}"#
        for (part, replacement) in [("https:", "http:"), ("demo.example.com", "127.0.0.1"),
                                    ("3.5", "101"), ("250", "5500"), ("false", "true"),
                                    ("\"ml\"", "\"portion\""), ("Version\":1", "Version\":2")] {
            XCTAssertThrowsError(try MealAssistantRelay.recognition(Data(encoded.replacingOccurrences(of: part, with: replacement).utf8)))
        }
    }

    func testBackLabelCanBeReadWithoutBrandAndAmbiguousRowsNeedConfirmation() throws {
        let response = Data(#"{"portionVersion":1,"isolated":false,"foods":[],"product":{"name":"","amount":null,"unit":"g","carbsPer100":5.5,"sourceURL":null}}"#.utf8)
        let product = try XCTUnwrap(MealAssistantRelay.recognition(response, declarationOnly: true).product)
        let followUp = FoodLabelFollowUp(name: "Demo", code: nil)
        let back = FoodLabelRead(barcode: "96385074").combining(product, declarationOnly: true)
        let matched = followUp.draft(read: back, meals: [])
        XCTAssertEqual(matched.title, "Demo")
        XCTAssertEqual(matched.lines.first?.declaration, product.basis)
        XCTAssertTrue(matched.needsConfirmationOfCode)
        let split = FoodLabelRead(evidence: "Kulhydrat", ambiguous: true)
        XCTAssertNil(AutomaticMealPhoto.sharingBlock(label: split, imageBlock: nil, allowLabels: true))
        var draft = followUp.draft(read: split.combining(product, declarationOnly: true), meals: [])
        XCTAssertEqual(draft.title, "Demo")
        XCTAssertNil(draft.label.basis)
        XCTAssertNil(draft.lines.first?.declaration)
        draft.confirmPanel()
        XCTAssertEqual(draft.lines.first?.declaration, product.basis)
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertNil(FoodLabelRead(ambiguous: true).combining(product).panelToConfirm)
    }

    func testExistingMealConsentDoesNotSilentlyEnableLabels() throws {
        let legacy = Data(#"{"host":"demo.example.com","pass":"\#(pass)","autoPhotos":true}"#.utf8)
        let older = try JSONDecoder().decode(MealAssistantRelay.self, from: legacy)
        XCTAssertTrue(older.recognizesAutomatically)
        XCTAssertFalse(older.applyingPhotoConsent(older).includesLabels)
        let sample = MealAssistantRelay.Input.photo(Data([255, 216, 255]))
        XCTAssertNil(try older.request(sample).value(forHTTPHeaderField: "X-Meal-Products"))
        XCTAssertEqual(try older.request(sample, explicitLookup: true).value(forHTTPHeaderField: "X-Meal-Products"), "1")
        let optedIn = older.usingAutomaticPhotos(true)
        XCTAssertEqual(try optedIn.request(sample, declarationOnly: true).value(forHTTPHeaderField: "X-Meal-Products"), "label")
        XCTAssertTrue(try JSONDecoder().decode(MealAssistantRelay.self, from: JSONEncoder().encode(optedIn)).includesLabels)
        var attempt = AutomaticMealPhoto()
        let id = UUID()
        var label = FoodLabelRead(barcode: "4006381333931", preventAutomaticSharing: true)
        XCTAssertFalse(attempt.begin(id: id, server: older, label: label, pendingCode: nil, imageBlock: nil))
        XCTAssertFalse(attempt.begin(id: id, server: optedIn, label: label, pendingCode: nil, imageBlock: "Ansigt"))
        XCTAssertTrue(attempt.begin(id: id, server: optedIn, label: label, pendingCode: nil, imageBlock: nil))
        XCTAssertFalse(attempt.begin(id: id, server: optedIn, label: label, pendingCode: nil, imageBlock: nil))
        label.sharingBlock = "Privat tekst"
        XCTAssertFalse(attempt.begin(id: UUID(), server: optedIn, label: label, pendingCode: nil, imageBlock: nil))
    }

    func testOneAutomaticAttemptPerPhotoAndOnlyAfterLocalChecks() throws {
        var attempt = AutomaticMealPhoto()
        let manual = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let enabled = manual.usingAutomaticPhotos(true)
        let id = UUID()
        let clear = FoodLabelRead()
        XCTAssertFalse(attempt.begin(id: id, server: nil, label: clear, pendingCode: nil, imageBlock: nil))
        XCTAssertFalse(attempt.begin(id: id, server: manual, label: clear, pendingCode: nil, imageBlock: nil))
        XCTAssertFalse(attempt.begin(id: id, server: enabled, label: clear, pendingCode: "123", imageBlock: nil))
        XCTAssertFalse(attempt.begin(id: id, server: enabled, label: clear, pendingCode: nil, imageBlock: "Ansigt"))
        let excluded: [FoodLabelRead?] = [nil, .init(barcode: "123"), .init(ambiguous: true), .init(evidence: "Label"),
                                          .init(preventAutomaticSharing: true)]
        for label in excluded {
            XCTAssertFalse(attempt.begin(id: id, server: enabled, label: label, pendingCode: nil, imageBlock: nil))
        }
        XCTAssertTrue(attempt.begin(id: id, server: enabled, label: clear, pendingCode: nil, imageBlock: nil))
        XCTAssertFalse(attempt.begin(id: id, server: enabled, label: clear, pendingCode: nil, imageBlock: nil))
        XCTAssertTrue(attempt.begin(id: UUID(), server: enabled, label: clear, pendingCode: nil, imageBlock: nil))
    }

    func testSingleResponseNeedsNoLocalResultEvenAfterEightSeconds() async throws {
        let reply = portionReply("Mørkt rugbrød", grams: 90, pieces: 2)
        var calls = 0
        let result = await AutomaticMealPhoto.recognize {
            calls += 1
            try await Task.sleep(nanoseconds: 8_000_000_000)
            return reply
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(result.status, .received)
        let draft = AutomaticMealPhoto.draft(label: .init(), meals: [], items: result.items,
                                             depth: .init(moundML: 600, wholeFruitML: nil))
        XCTAssertEqual(draft.lines.first?.visibleCount, 2)
        XCTAssertEqual(draft.reviewedMeal()?.food?.parts.first?.quantity, 90)
    }

    func testEmptyInvalidAndTimedOutResponsesNeverInventAnIngredient() async {
        let empty = await AutomaticMealPhoto.recognize { Data(#"{"foods":[],"isolated":false}"#.utf8) }
        XCTAssertEqual(empty.status, .noMatch)
        let missing = await AutomaticMealPhoto.recognize { Data() }
        XCTAssertEqual(missing.status.text, "Intet svar modtaget")
        let invalid = await AutomaticMealPhoto.recognize { Data("invalid".utf8) }
        let offline = await AutomaticMealPhoto.recognize { throw URLError(.notConnectedToInternet) }
        let timeout = await AutomaticMealPhoto.recognize { throw URLError(.timedOut) }
        XCTAssertEqual(timeout.status.text, "Intet svar modtaget")
        XCTAssertNotEqual(invalid.status, offline.status)
        XCTAssertNotEqual(offline.status, timeout.status)
        for reply in [empty, missing, invalid, offline, timeout] {
            XCTAssertTrue(reply.items.isEmpty)
            let draft = AutomaticMealPhoto.draft(label: .init(), meals: [], items: reply.items, depth: nil)
            XCTAssertTrue(MealPhotoSnapshot(draft).blank)
            XCTAssertNil(draft.reviewedMeal())
        }
    }

    func testRetryCannotOverwriteAnEditOrReviveAnOldResult() {
        var draft = FoodReview(label: .init(), meals: [])
        let untouched = MealPhotoSnapshot(draft)
        XCTAssertTrue(untouched.blank)
        draft.lines[0].name = "Min vare"
        XCTAssertNotEqual(untouched, MealPhotoSnapshot(draft))
        XCTAssertFalse(MealPhotoSnapshot(draft).blank)
        let before = MealPhotoSnapshot(draft)
        draft.lines[0].quantity = "25"
        XCTAssertNotEqual(before, MealPhotoSnapshot(draft))
        let weighed = MealPhotoSnapshot(draft)
        draft.lastCorrection = 18
        XCTAssertNotEqual(weighed, MealPhotoSnapshot(draft))
    }

    func testImageCheckVetoesAutoSharingIndependentlyOfLabel() {
        let reason = "Muligt ansigt"
        XCTAssertEqual(AutomaticMealPhoto.sharingBlock(label: .init(), imageBlock: reason), reason)
        XCTAssertNotNil(AutomaticMealPhoto.sharingBlock(label: nil, imageBlock: nil))
        XCTAssertNil(AutomaticMealPhoto.sharingBlock(label: .init(scaleGrams: 96), imageBlock: nil))
    }

    func testProbeUsesSamePortionsAndDatabaseAsEditorWithoutAnySavedMeals() throws {
        let data = try XCTUnwrap(MealPhotoAssistant.probeJPEG())
        XCTAssertTrue(data.starts(with: [255, 216, 255]))
        XCTAssertLessThanOrEqual(data.count, 750_000)
        let items = try MealAssistantRelay.items(portionReply("gulerod", grams: 80, pieces: 1))
        let message = MealPhotoAssistant.probeSummary(items)
        XCTAssertTrue(message.contains("Test OK"), message)
        XCTAssertTrue(message.contains("80 g"))
        XCTAssertFalse(MealPhotoAssistant.probeSummary([]).contains("Test OK"))
        let wrong = try MealAssistantRelay.items(portionReply("Banan", grams: 80, pieces: 1))
        XCTAssertFalse(MealPhotoAssistant.probeSummary(wrong).contains("Test OK"))
    }

    func testDepthRequiresOneClearIsolatedSupportedItem() throws {
        let depth = FoodDepthMeasurement(moundML: 125, wholeFruitML: nil)
        let one = try MealAssistantRelay.items(portionReply("rå gulerødder", grams: 18, pieces: 1))
        func draft(_ items: [FoodPlateItem], _ d: FoodDepthMeasurement? = nil) -> FoodReview {
            AutomaticMealPhoto.draft(label: .init(), meals: [], items: items, depth: d ?? depth)
        }
        XCTAssertTrue(draft(one).lines[0].weightConflict)
        XCTAssertNil(draft(one).reviewedMeal())
        for excluded in [one + [.init(name: "Agurk")],
                         try MealAssistantRelay.items(portionReply("rå gulerødder", grams: 18, pieces: 2)),
                         try MealAssistantRelay.items(portionReply("Mørkt rugbrød", grams: 18, pieces: 1))] {
            XCTAssertFalse(draft(excluded).lines[0].weightConflict)
            XCTAssertNotEqual(draft(excluded).lines[0].portionSource, .depth)
        }
        XCTAssertFalse(draft(one, .init(moundML: .nan, wholeFruitML: nil)).lines[0].weightConflict)
    }

    private func portionReply(_ name: String = "småkage", grams: Int, pieces: Int,
                              partial: Bool = false, uncertain: Bool = false) -> Data {
        Data(#"{"foods":[{"name":"\#(name)","partial":\#(partial),"uncertain":\#(uncertain),"visibleGrams":\#(grams),"pieces":\#(pieces),"carbs":99}],"isolated":true,"portionVersion":1}"#.utf8)
    }

    func testVisibleGramsAreTheTotalEvenForSeveralPiecesAndTinyServings() throws {
        for (weight, pieces, carbs) in [(18, 2, 11.14), (3, 1, 1.86)] {
            let reply = portionReply(grams: weight, pieces: pieces)
            let items = try MealAssistantRelay.items(reply)
            XCTAssertEqual(items.first?.isolatedOnFlatSurface, pieces == 1)
            let draft = FoodReview(label: .init(), meals: [], items: items)
            let line = try XCTUnwrap(draft.lines.first)
            XCTAssertEqual(line.visibleCount, pieces)
            XCTAssertEqual(line.portionSource, .vision)
            XCTAssertFalse(line.weightConflict)
            XCTAssertNil(line.weighing)
            let meal = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
            let part = try XCTUnwrap(meal.food?.parts.first)
            XCTAssertEqual(part.quantity, Double(weight))
            XCTAssertEqual(part.basis, FoodBasis(carbs: 61.9, amount: 100, unit: .g))
            XCTAssertEqual(meal.grams, carbs)
        }
    }

    func testPartialVisibleWeightNeedsATapAndUncertainNameCannotPrefillWeight() throws {
        let partial = portionReply("Mandarin", grams: 27, pieces: 1, partial: true)
        let items = try MealAssistantRelay.items(partial)
        var draft = FoodReview(label: .init(), meals: [], items: items)
        var line = try XCTUnwrap(draft.lines.first)
        XCTAssertTrue(line.isPartialFruit)
        XCTAssertNil(line.visibleCount)
        XCTAssertEqual(line.proposal?.fullGrams, 27)
        XCTAssertEqual(line.quantity, "")
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        line.chooseFraction(1)
        draft.lines[0] = line
        XCTAssertEqual(draft.reviewedMeal(forCalculator: true)?.food?.parts.first?.quantity, 27)

        let uncertain = try MealAssistantRelay.items(portionReply(grams: 18, pieces: 2, uncertain: true))
        XCTAssertNil(uncertain.first?.imagePortion)
        XCTAssertTrue(uncertain.first?.needsIdentityChoice == true)
        XCTAssertNil(FoodReview(label: .init(), meals: [], items: uncertain).reviewedMeal(forCalculator: true))
    }

    func testUnsupportedMissingOrInvalidPortionsCannotSupplyServings() throws {
        for version in ["", #","portionVersion":2"#] {
            let reply = Data(#"{"foods":[{"name":"småkage","partial":false,"uncertain":false,"visibleGrams":18,"pieces":2}],"isolated":true\#(version)}"#.utf8)
            XCTAssertNil(try MealAssistantRelay.items(reply).first?.imagePortion)
        }
        let empty = Data(#"{"foods":[{"name":"småkage","partial":false,"uncertain":false,"visibleGrams":null,"pieces":null}],"isolated":false,"portionVersion":1}"#.utf8)
        for reply in [empty, portionReply(grams: 0, pieces: 0), portionReply(grams: 1001, pieces: 100)] {
            let items = try MealAssistantRelay.items(reply)
            XCTAssertNil(items.first?.imagePortion?.grams)
            XCTAssertNil(items.first?.imagePortion?.count)
            XCTAssertNil(FoodReview(label: .init(), meals: [], items: items).reviewedMeal(forCalculator: true))
        }
        let invalid = Data(#"{"foods":[{"name":"småkage","partial":false,"uncertain":false,"visibleGrams":"18","pieces":2}],"isolated":false,"portionVersion":1}"#.utf8)
        XCTAssertThrowsError(try MealAssistantRelay.items(invalid))
    }

    // Unversioned replies are trusted for names only. Include plausible but conflicting
    // nutrition, serving and count fields even in otherwise valid responses.
    private func biscuitReply(_ name: String, uncertain: Bool = false) -> Data {
        Data(#"{"foods":[{"name":"\#(name)","partial":false,"uncertain":\#(uncertain),"grams":80,"estimatedGrams":90,"count":4,"carbs":17}],"isolated":true}"#.utf8)
    }

    func testNamesOnlyDoNotBorrowAnotherPortion() throws {
        for (name, foodID) in [("småkage", 1173), ("cookie", 1574), ("cookies", 1574)] {
            let items = try MealAssistantRelay.items(biscuitReply(name))
            let item = try XCTUnwrap(items.first)
            XCTAssertNil(item.estimatedGrams)
            XCTAssertNil(item.count)
            let draft = FoodReview(label: .init(), meals: [], items: items, volumeML: 90)
            let line = try XCTUnwrap(draft.lines.first)
            XCTAssertEqual(FoodReference.lookup(line.name)?.foodID, foodID)
            XCTAssertNil(line.proposal)
            XCTAssertEqual(line.quantity, "")
            XCTAssertNil(draft.reviewedMeal())
        }
    }

    func testUncertainBiscuitOrUnknownRecipeNeedsExplicitFoodChoiceEvenWithTypedGrams() throws {
        for remote in [biscuitReply("cookie", uncertain: true), biscuitReply("chocolate chip cookie")] {
            let items = try MealAssistantRelay.items(remote)
            XCTAssertNil(items.first?.estimatedGrams)
            var draft = FoodReview(label: .init(), meals: [], items: items)
            let line = try XCTUnwrap(draft.lines.first)
            XCTAssertTrue(line.needsFoodChoice)
            XCTAssertNil(line.proposal)
            XCTAssertEqual(line.quantity, "")
            draft.lines[0].quantity = "15"
            XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        }
    }

    func testAutomaticMealCanFinishWithoutAnySelectionOnMixedPlate() throws {
        let response = Data(#"{"foods":[{"name":"Mørkt rugbrød","partial":false,"uncertain":false,"visibleGrams":90,"pieces":2},{"name":"Skiver af agurk","partial":false,"uncertain":false,"visibleGrams":45,"pieces":null},{"name":"Rød peberfrugt i strimler","partial":false,"uncertain":false,"visibleGrams":15,"pieces":null}],"isolated":false,"portionVersion":1}"#.utf8)
        let items = try MealAssistantRelay.items(response)
        let draft = FoodReview(label: .init(), meals: [], items: items)
        XCTAssertNil(draft.pendingPhotoInput)
        let meal = try XCTUnwrap(draft.reviewedMeal())
        XCTAssertEqual(meal.food?.parts.map(\.quantity), [90, 45, 15])
        XCTAssertEqual(meal.grams, 33.63, accuracy: 0.001)
        XCTAssertTrue(draft.lines.allSatisfy { $0.portionSource == .vision })
        XCTAssertNil(draft.original)
    }

    func testGenericBreadNoLongerBorrowsASecondModelsVarietyAndKeepsTotalAfterOneChoice() throws {
        let response = Data(#"{"foods":[{"name":"Rugbrød","partial":false,"uncertain":false,"visibleGrams":90,"pieces":2},{"name":"Skiver af agurk","partial":false,"uncertain":false,"visibleGrams":45,"pieces":null},{"name":"Rød peberfrugt i strimler","partial":false,"uncertain":false,"visibleGrams":15,"pieces":null}],"isolated":false,"portionVersion":1}"#.utf8)
        let items = try MealAssistantRelay.items(response)
        var draft = AutomaticMealPhoto.draft(label: .init(), meals: [], items: items, depth: nil)
        let bread = try XCTUnwrap(draft.pendingPhotoInput)
        XCTAssertEqual(bread.name, "Rugbrød")
        XCTAssertNil(draft.reviewedMeal())
        let rest = Array(draft.lines.dropFirst())
        draft.selectFood(try XCTUnwrap(FoodReference.lookup("Mørkt rugbrød")), lineID: bread.id, meals: [])
        XCTAssertNil(draft.pendingPhotoInput)
        XCTAssertEqual(Array(draft.lines.dropFirst()), rest)
        let meal = try XCTUnwrap(draft.reviewedMeal())
        XCTAssertEqual(meal.food?.parts.map(\.quantity), [90, 45, 15])
        XCTAssertEqual(meal.grams, 33.63, accuracy: 0.001)
    }

    func testEquivalentFoodIDsRecallRecipeButPhotoWinsOverOldPortion() throws {
        let old = FoodReview(label: .init(), meals: [], items: [.init(name: "Rød peberfrugt", estimatedGrams: 50)])
        var saved = try XCTUnwrap(old.reviewedMeal())
        saved.name = "Min snack"
        let remote = portionReply("Peberfrugt, rød, rå", grams: 35, pieces: 1)
        let items = try MealAssistantRelay.items(remote)
        let now = FoodReview(label: .init(), meals: [saved], items: items)
        XCTAssertEqual(now.original?.id, saved.id)
        XCTAssertEqual(now.reviewedMeal()?.name, "Min snack")
        XCTAssertEqual(now.reviewedMeal()?.grams, 1.82)
        XCTAssertEqual(now.lines[0].quantity, "35")
    }

    func testCountWithoutMassDoesNotMultiplyOrSubstituteHistoricalWeight() throws {
        let reply = Data(#"{"foods":[{"name":"Mørkt rugbrød","partial":false,"uncertain":false,"visibleGrams":null,"pieces":2}],"isolated":true,"portionVersion":1}"#.utf8)
        let items = try MealAssistantRelay.items(reply)
        let draft = FoodReview(label: .init(), meals: [], items: items)
        XCTAssertEqual(draft.lines.first?.visibleCount, 2)
        XCTAssertNotEqual(draft.lines.first?.portionSource, .previous)
        XCTAssertNotEqual(draft.lines.first?.portionSource, .usual)
    }

    func testPastedSetupCodeRequiresOneBareHostAndOneServerSecret() throws {
        let host = "demo.example.com"
        let relay = try XCTUnwrap(MealAssistantRelay(setupCode: " \(host.uppercased())#\(pass)\n"))
        XCTAssertEqual(relay.host, host)
        XCTAssertFalse(relay.recognizesAutomatically)
        let request = try relay.request(.question("Om en time?"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Meal-Portions"))
        XCTAssertEqual(request.url?.absoluteString, "https://demo.example.com/v1/assist")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + pass)
        for bad in [pass, host, "#\(pass)", "\(host)#", "\(host)##\(pass)", "\(host)#\(pass)#auto",
                    "\(host)#\(pass.dropFirst())", "\(host)#sk-\(pass)", "\(host)#\(pass)f", "\(host)# \(pass)",
                    "\(host)#\(String(repeating: "f", count: 61))Ａ", "https://\(host)#\(pass)",
                    "\(host)/path#\(pass)", "\(host)@other.example.com#\(pass)"] {
            XCTAssertNil(MealAssistantRelay(setupCode: bad))
        }
    }

    func testLegacyKeychainDataNeedsConsentAndNewChoiceSurvivesReopening() throws {
        let legacy = Data(#"{"host":"demo.example.com","pass":"\#(pass)"}"#.utf8)
        let decoder = JSONDecoder()
        let existing = try decoder.decode(MealAssistantRelay.self, from: legacy)
        XCTAssertFalse(existing.recognizesAutomatically)
        XCTAssertFalse(existing.applyingPhotoConsent(existing).recognizesAutomatically)
        let enabled = existing.usingAutomaticPhotos(true)
        let restored = try decoder.decode(MealAssistantRelay.self, from: JSONEncoder().encode(enabled))
        XCTAssertTrue(restored.recognizesAutomatically)
        XCTAssertTrue(restored.applyingPhotoConsent(restored).recognizesAutomatically)
        let disabled = restored.applyingPhotoConsent(nil)
        XCTAssertFalse(try decoder.decode(MealAssistantRelay.self, from: JSONEncoder().encode(disabled)).recognizesAutomatically)
        XCTAssertThrowsError(try decoder.decode(MealAssistantRelay.self, from:
            Data(#"{"host":"demo.example.com/a","pass":"\#(pass)","autoPhotos":true}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(MealAssistantRelay.self, from:
            Data(#"{"host":"demo.example.com","pass":"\#(pass)","autoPhotos":"true"}"#.utf8)))
    }

    func testConsentCannotTransferToAnotherHostOrAnotherServerCode() throws {
        let first = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let otherHost = try XCTUnwrap(MealAssistantRelay(host: "other.example.com", pass: pass))
        let otherCode = try XCTUnwrap(MealAssistantRelay(host: first.host, pass: String(repeating: "b", count: 64)))
        let approved = first.usingAutomaticPhotos(true)
        XCTAssertTrue(first.applyingPhotoConsent(approved).recognizesAutomatically)
        XCTAssertFalse(otherHost.applyingPhotoConsent(approved).recognizesAutomatically)
        XCTAssertFalse(otherCode.applyingPhotoConsent(approved).recognizesAutomatically)
        XCTAssertFalse(approved.applyingPhotoConsent(nil).recognizesAutomatically)
    }

    func testCredentialsAreScopedToOneHTTPSHost() throws {
        for host in ["http://demo.example.com", "admin@demo.example.com", "demo.example.com/a",
                     "demo.example.com?key", "127.0.0.1", "demo..example.com", ".example.com", "localhost"] {
            XCTAssertNil(MealAssistantRelay(host: host, pass: pass))
        }
        XCTAssertNil(MealAssistantRelay(host: "demo.example.com", pass: "sk-" + pass))
        let relay = try XCTUnwrap(MealAssistantRelay(host: " Demo.example.com ", pass: pass))
        let request = try relay.request(.question("Om en time?"))
        XCTAssertEqual(request.url?.absoluteString, "https://demo.example.com/v1/assist")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + pass)
        let fields = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(fields, ["question": "Om en time?"])
        XCTAssertThrowsError(try relay.request(.question("  ")))
        XCTAssertThrowsError(try relay.request(.question(String(repeating: "æ", count: 151))))
    }

    func testOutgoingPhotoRendersPixelsWithoutCameraOrLocationMetadata() throws {
        let marker = "test-camera-marker"
        let origin = try XCTUnwrap(UIImage(named: "SyntheticCarrot", in: .main, compatibleWith: nil)?.cgImage)
        let raw = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(raw, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, origin, [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: marker],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.0, kCGImagePropertyGPSLatitudeRef: "N"]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        XCTAssertNotNil((raw as Data).range(of: Data(marker.utf8)))
        let image = try XCTUnwrap(UIImage(data: raw as Data))
        let sent = try XCTUnwrap(MealPhotoAssistant.jpeg(image))
        let decoded = try XCTUnwrap(CGImageSourceCreateWithData(sent as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(decoded, 0, nil) as? [String: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil(sent.range(of: Data(marker.utf8)))
        let adaptive = try XCTUnwrap(FoodLabelReader.photoJPEG(raw as Data, label: .init(), allowLabels: true))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(adaptive as CFData, nil))
        let stripped = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertNil(stripped[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil(adaptive.range(of: Data(marker.utf8)))
    }

    func testCancelledAttemptDoesNotUseALateReplyOrMakeAnotherRequest() async {
        let response = portionReply("Mørkt rugbrød", grams: 90, pieces: 2)
        let task = Task {
            await AutomaticMealPhoto.recognize {
                withUnsafeCurrentTask { $0?.cancel() }
                return response
            }
        }
        let reply = await task.value
        XCTAssertTrue(reply.items.isEmpty)
        XCTAssertNotEqual(reply.status, .received)
    }

    func testPhotoCarriesOnlyJPEGAndRespectsServerLimit() throws {
        let relay = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let pixels = Data([255, 216, 255]) + Data(repeating: 255, count: 749_997)
        let request = try relay.request(.photo(pixels))
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Portions"), "1")
        XCTAssertEqual(try relay.usingAutomaticPhotos(true).request(.photo(pixels)).value(forHTTPHeaderField: "X-Meal-Products"), "1")
        XCTAssertNil(try relay.request(.question("ping")).value(forHTTPHeaderField: "X-Meal-Products"))
        let reference = try XCTUnwrap(request.value(forHTTPHeaderField: "X-Meal-Request-ID"))
        XCTAssertNotNil(UUID(uuidString: reference))
        XCTAssertNotEqual(try relay.request(.photo(pixels)).value(forHTTPHeaderField: "X-Meal-Request-ID"), reference)
        XCTAssertNil(try relay.request(.question("ping")).value(forHTTPHeaderField: "X-Meal-Request-ID"))
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertLessThanOrEqual(body.count, 1_000_100)
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        XCTAssertEqual(Array(fields.keys), ["image"])
        XCTAssertTrue(fields["image"] == pixels.base64EncodedString())
        XCTAssertThrowsError(try relay.request(.photo(pixels + Data([1]))))
        XCTAssertThrowsError(try relay.request(.photo(Data([1, 2, 3]))))
    }

    func testForecastOnlyUsesSupportedLocalHorizons() throws {
        for time in [-1, 0, 15, 30, 60, 90, 120, 600] {
            let question = Data("{\"minutes\":\(time),\"answer\":\"ignored\"}".utf8)
            XCTAssertEqual(try MealAssistantRelay.horizon(question), [30, 60, 120].contains(time) ? time : nil)
        }
        XCTAssertThrowsError(try MealAssistantRelay.horizon(Data(#"{"minutes":"60"}"#.utf8)))
    }

    func testMixedPhotoKeepsUncertaintyAndDoesNotAcceptRemoteNutrientsOrWeight() throws {
        let data = Data(#"{"foods":[{"name":"Skyr","uncertain":true,"partial":false,"grams":900,"carbs":999},{"name":"Blåbær","uncertain":false,"partial":false}],"isolated":true}"#.utf8)
        let items = try MealAssistantRelay.items(data)
        XCTAssertEqual(items.map(\.name), ["Skyr", "Blåbær"])
        XCTAssertEqual(items.map(\.needsIdentityChoice), [true, false])
        XCTAssertTrue(items.allSatisfy { !$0.isolatedOnFlatSurface && $0.estimatedGrams == nil })
        let draft = FoodReview(label: .init(), meals: [], items: items)
        XCTAssertNil(draft.reviewedMeal())
    }

    func testUncertainDairyOffersSkyrAndYoghurtWithoutDroppingBerries() throws {
        let data = Data(#"{"foods":[{"name":"Syrnet mælk","uncertain":true,"partial":false},{"name":"Blåbær","uncertain":false,"partial":false}],"isolated":false}"#.utf8)
        let items = try MealAssistantRelay.items(data)
        let draft = FoodReview(label: .init(), meals: [], items: items)
        let dairy = try XCTUnwrap(draft.lines.first)
        let choices = FoodReference.ingredientChoices(dairy.name)
        XCTAssertTrue(choices.contains { $0.foodID == 1693 })
        XCTAssertTrue(choices.contains { $0.foodID == 12 })
        XCTAssertEqual(draft.lines.count, 2)
        XCTAssertNil(draft.reviewedMeal())
    }

    func testCitrusPiecesAndMalformedRepliesNeverBecomeAWholeFruit() throws {
        let food = #"{"name":"Mandarin","uncertain":false,"partial":true}"#
        let one = Data("{\"foods\":[\(food)],\"isolated\":true}".utf8)
        let item = try XCTUnwrap(MealAssistantRelay.items(one).first)
        XCTAssertTrue(item.isPartialFruit)
        XCTAssertFalse(item.isolatedOnFlatSurface)
        XCTAssertNil(item.count)
        XCTAssertNil(item.estimatedGrams)
        let repeated = Data("{\"foods\":[\(food),\(food)],\"isolated\":false}".utf8)
        XCTAssertThrowsError(try MealAssistantRelay.items(repeated))
        XCTAssertThrowsError(try MealAssistantRelay.items(Data(#"{"foods":[{}],"isolated":false}"#.utf8)))
    }
}
