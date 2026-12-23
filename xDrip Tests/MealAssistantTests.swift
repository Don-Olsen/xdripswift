import UIKit
import XCTest
@testable import xdrip

@MainActor final class MealAssistantTests: XCTestCase {
    private let pass = String(repeating: "a", count: 64)

    func testOneAutomaticAttemptPerPhotoAndOnlyAfterLocalChecks() throws {
        var attempt = AutomaticMealPhoto()
        let manual = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let enabled = manual.usingAutomaticPhotos(true)
        let id = UUID()
        let clear = FoodLabelRead()
        XCTAssertFalse(attempt.begin(id: id, server: nil, label: clear, pendingCode: nil, appleCloud: false))
        XCTAssertFalse(attempt.begin(id: id, server: manual, label: clear, pendingCode: nil, appleCloud: false))
        XCTAssertFalse(attempt.begin(id: id, server: enabled, label: clear, pendingCode: "123", appleCloud: false))
        XCTAssertFalse(attempt.begin(id: id, server: enabled, label: clear, pendingCode: nil, appleCloud: true))
        let excluded: [FoodLabelRead?] = [nil, .init(barcode: "123"), .init(ambiguous: true), .init(evidence: "Label"),
                                          .init(packageAmount: 200), .init(preventAutomaticSharing: true)]
        for label in excluded {
            XCTAssertFalse(attempt.begin(id: id, server: enabled, label: label, pendingCode: nil, appleCloud: false))
        }
        XCTAssertTrue(attempt.begin(id: id, server: enabled, label: clear, pendingCode: nil, appleCloud: false))
        XCTAssertFalse(attempt.begin(id: id, server: enabled, label: clear, pendingCode: nil, appleCloud: false))
        XCTAssertTrue(attempt.begin(id: UUID(), server: enabled, label: clear, pendingCode: nil, appleCloud: false))
    }

    func testFailedOrMalformedResponsesKeepLocalDraftButValidEmptyIsRespected() throws {
        let local = [FoodPlateItem(name: "Mandel", count: 1)]
        for response in [nil, Data("invalid".utf8)] {
            let result = try resolved(local: local, remote: response)
            XCTAssertEqual(result.items, local)
            XCTAssertEqual(result.source, .fallback)
        }
        let empty = try resolved(local: local, remote: Data(#"{"foods":[],"isolated":false}"#.utf8))
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertEqual(empty.source, .openAI)
        let citrus = Data(#"{"foods":[{"name":"Mandarin","partial":true,"uncertain":false}],"isolated":false}"#.utf8)
        let result = try resolved(local: local, remote: citrus)
        XCTAssertEqual(result.items.map(\.name), ["Mandarin"])
        XCTAssertNil(result.items.first?.count)
        XCTAssertTrue(result.items.first?.isPartialFruit == true)
    }

    private func resolved(local: [FoodPlateItem], remote: Data?) throws -> (items: [FoodPlateItem], source: AutomaticMealPhoto.Source) {
        var answers = AutomaticMealPhoto.Answers()
        XCTAssertNil(answers.receive(.local(local)))
        return try XCTUnwrap(answers.receive(.remote(remote)))
    }

    private let bread = Data(#"{"foods":[{"name":"Mørkt rugbrød","partial":false,"uncertain":false}],"isolated":true}"#.utf8)

    private func portionReply(_ name: String = "småkage", grams: Int, pieces: Int,
                              partial: Bool = false, uncertain: Bool = false) -> Data {
        Data(#"{"foods":[{"name":"\#(name)","partial":\#(partial),"uncertain":\#(uncertain),"visibleGrams":\#(grams),"pieces":\#(pieces),"carbs":99}],"isolated":true,"portionVersion":1}"#.utf8)
    }

    func testVisibleGramsAreTheTotalEvenForSeveralPiecesAndTinyServings() throws {
        for (weight, pieces, carbs) in [(18, 2, 11.14), (3, 1, 1.86)] {
            let reply = portionReply(grams: weight, pieces: pieces)
            let items = try MealAssistantRelay.items(reply)
            XCTAssertEqual(items.first?.isolatedOnFlatSurface, pieces == 1)
            XCTAssertNil(AutomaticMealPhoto.manualPortions(for: items).reviewedMeal(forCalculator: true))
            let result = try resolved(local: [], remote: reply)
            XCTAssertEqual(result.source, .openAI)
            let draft = FoodReview(label: .init(), meals: [], items: result.items)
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

    func testLocalWeightOrPieceCountConflictRequiresChoosingAPortion() throws {
        let reply = portionReply(grams: 18, pieces: 2)
        for (grams, count, conflict) in [(17, 2, false), (60, 2, true), (18, 3, true)] {
            let item = FoodPlateItem(name: "småkager", count: count, estimatedGrams: Double(grams))
            let result = try resolved(local: [item], remote: reply)
            var draft = FoodReview(label: .init(), meals: [], items: result.items)
            var line = try XCTUnwrap(draft.lines.first)
            XCTAssertEqual(line.weightConflict, conflict)
            XCTAssertEqual(line.proposal?.source, .vision)
            XCTAssertEqual(line.proposal?.fullGrams, 18)
            if conflict {
                XCTAssertEqual(line.quantity, "")
                XCTAssertNil(draft.reviewedMeal(forCalculator: true))
                line.chooseFraction(1)
                draft.lines[0] = line
            }
            XCTAssertEqual(draft.reviewedMeal(forCalculator: true)?.food?.parts.first?.quantity, 18)
        }
    }

    func testPartialVisibleWeightNeedsATapAndUncertainNameCannotPrefillWeight() throws {
        let partial = portionReply("Mandarin", grams: 27, pieces: 1, partial: true)
        let result = try resolved(local: [], remote: partial)
        var draft = FoodReview(label: .init(), meals: [], items: result.items)
        var line = try XCTUnwrap(draft.lines.first)
        XCTAssertTrue(line.isPartialFruit)
        XCTAssertNil(line.visibleCount)
        XCTAssertEqual(line.proposal?.fullGrams, 27)
        XCTAssertEqual(line.quantity, "")
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        line.chooseFraction(1)
        draft.lines[0] = line
        XCTAssertEqual(draft.reviewedMeal(forCalculator: true)?.food?.parts.first?.quantity, 27)

        let uncertain = try resolved(local: [], remote: portionReply(grams: 18, pieces: 2, uncertain: true))
        XCTAssertNil(uncertain.items.first?.imagePortion)
        XCTAssertTrue(uncertain.items.first?.needsIdentityChoice == true)
        XCTAssertNil(FoodReview(label: .init(), meals: [], items: uncertain.items).reviewedMeal(forCalculator: true))
    }

    func testUnsupportedMissingOrInvalidPortionsCannotSupplyServings() throws {
        for version in ["", #","portionVersion":2"#] {
            let reply = Data(#"{"foods":[{"name":"småkage","partial":false,"uncertain":false,"visibleGrams":18,"pieces":2}],"isolated":true\#(version)}"#.utf8)
            XCTAssertNil(try MealAssistantRelay.items(reply).first?.imagePortion)
        }
        let empty = Data(#"{"foods":[{"name":"småkage","partial":false,"uncertain":false,"visibleGrams":null,"pieces":null}],"isolated":false,"portionVersion":1}"#.utf8)
        for reply in [empty, portionReply(grams: 0, pieces: 0), portionReply(grams: 1001, pieces: 100)] {
            let result = try resolved(local: [], remote: reply)
            XCTAssertNil(result.items.first?.imagePortion?.grams)
            XCTAssertNil(result.items.first?.imagePortion?.count)
            XCTAssertNil(FoodReview(label: .init(), meals: [], items: result.items).reviewedMeal(forCalculator: true))
        }
        let invalid = Data(#"{"foods":[{"name":"småkage","partial":false,"uncertain":false,"visibleGrams":"18","pieces":2}],"isolated":false,"portionVersion":1}"#.utf8)
        let local = [FoodPlateItem(name: "småkager", count: 2, estimatedGrams: 17)]
        XCTAssertEqual(try resolved(local: local, remote: invalid).items, local)
    }

    // Unversioned replies are trusted for names only. Include plausible but conflicting
    // nutrition, serving and count fields even in otherwise valid responses.
    private func biscuitReply(_ name: String, uncertain: Bool = false) -> Data {
        Data(#"{"foods":[{"name":"\#(name)","partial":false,"uncertain":\#(uncertain),"grams":80,"estimatedGrams":90,"count":4,"carbs":17}],"isolated":true}"#.utf8)
    }

    func testMatchingBiscuitAliasesOfferOnlyTheLocalTotalAfterExplicitChoice() throws {
        for (remoteName, localName, foodID, carbs, total) in [
            ("småkage", "småkager", 1173, 61.9, 9.29),
            ("cookie", "cookies", 1574, 58.4, 8.76),
            ("cookies", "cookie", 1574, 58.4, 8.76)
        ] {
            let local = FoodPlateItem(name: localName, count: 3, estimatedGrams: 15)
            let remote = biscuitReply(remoteName)
            for remoteFirst in [false, true] {
                var answers = AutomaticMealPhoto.Answers()
                let first = remoteFirst ? AutomaticMealPhoto.Event.remote(remote) : .local([local])
                XCTAssertNil(answers.receive(first))
                if remoteFirst {
                    let early = AutomaticMealPhoto.manualPortions(for: answers.earlyNames)
                    XCTAssertEqual(early.lines.first?.quantity, "")
                    XCTAssertNil(early.lines.first?.proposal)
                    XCTAssertNil(early.reviewedMeal())
                }
                let result = try XCTUnwrap(answers.receive(remoteFirst ? .local([local]) : .remote(remote)))
                XCTAssertEqual(result.source, .openAI)
                XCTAssertEqual(result.items.first?.estimatedGrams, 15)
                XCTAssertEqual(result.items.first?.count, 3)
                var draft = FoodReview(label: .init(), meals: [], items: result.items)
                var line = try XCTUnwrap(draft.lines.first)
                XCTAssertEqual(FoodReference.lookup(line.name)?.foodID, foodID)
                XCTAssertEqual(line.proposal?.source, .photo)
                XCTAssertEqual(line.proposal?.fullGrams, 15)
                XCTAssertEqual(line.quantity, "")
                XCTAssertNil(line.portionSource)
                XCTAssertNil(draft.reviewedMeal(forCalculator: true))
                line.chooseFraction(1)
                XCTAssertEqual(line.portionSource, .photo)
                draft.lines[0] = line
                let meal = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
                let part = try XCTUnwrap(meal.food?.parts.first)
                XCTAssertEqual(part.quantity, 15)
                XCTAssertEqual(part.basis, FoodBasis(carbs: carbs, amount: 100, unit: .g))
                XCTAssertEqual(meal.grams, total)
            }
        }
    }

    func testBiscuitNameAloneCannotSupplyGramsOrBorrowAnotherPlatesWeight() throws {
        let biscuit = FoodPlateItem(name: "småkager", count: 3, estimatedGrams: 15)
        let cookie = FoodPlateItem(name: "cookies", count: 2, estimatedGrams: 40)
        let apple = FoodPlateItem(name: "Æble", estimatedGrams: 130)
        let unclear = FoodPlateItem(name: "småkage", estimatedGrams: 15, needsIdentityChoice: true)
        let cases: [(String, Int, [FoodPlateItem])] = [
            ("småkage", 1173, []), ("cookie", 1574, []), ("cookies", 1574, []),
            ("småkage", 1173, [cookie]), ("cookies", 1574, [biscuit]),
            ("småkage", 1173, [biscuit, apple]), ("småkage", 1173, [unclear])
        ]
        for (name, foodID, local) in cases {
            let result = try resolved(local: local, remote: biscuitReply(name))
            XCTAssertEqual(result.source, .openAI)
            let item = try XCTUnwrap(result.items.first)
            XCTAssertNil(item.estimatedGrams)
            XCTAssertNil(item.count)
            let draft = FoodReview(label: .init(), meals: [], items: result.items, volumeML: 90)
            let line = try XCTUnwrap(draft.lines.first)
            XCTAssertEqual(FoodReference.lookup(line.name)?.foodID, foodID)
            XCTAssertNil(line.proposal)
            XCTAssertEqual(line.quantity, "")
            XCTAssertNil(draft.reviewedMeal())
        }
    }

    func testUncertainBiscuitOrUnknownRecipeNeedsExplicitFoodChoiceEvenWithTypedGrams() throws {
        let local = [FoodPlateItem(name: "cookies", count: 3, estimatedGrams: 15)]
        for remote in [biscuitReply("cookie", uncertain: true), biscuitReply("chocolate chip cookie")] {
            let result = try resolved(local: local, remote: remote)
            XCTAssertEqual(result.source, .openAI)
            XCTAssertNil(result.items.first?.estimatedGrams)
            var draft = FoodReview(label: .init(), meals: [], items: result.items)
            let line = try XCTUnwrap(draft.lines.first)
            XCTAssertTrue(line.needsFoodChoice)
            XCTAssertNil(line.proposal)
            XCTAssertEqual(line.quantity, "")
            draft.lines[0].quantity = "15"
            XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        }
    }

    func testEarlyFoodNamesAreEditableWithoutBorrowingPortionsOrDepth() throws {
        var answers = AutomaticMealPhoto.Answers()
        XCTAssertNil(answers.receive(.remote(bread)))
        XCTAssertEqual(answers.earlyNames.map(\.name), ["Mørkt rugbrød"])
        let draft = AutomaticMealPhoto.manualPortions(for: answers.earlyNames)
        XCTAssertEqual(draft.lines.first?.quantity, "")
        XCTAssertNil(draft.reviewedMeal())
        let local = FoodPlateItem(name: "Mørkt rugbrød", count: 2, isolatedOnFlatSurface: true, estimatedGrams: 80)
        let finished = try XCTUnwrap(answers.receive(.local([local])))
        XCTAssertEqual(finished.source, .openAI)
        XCTAssertEqual(finished.items.first?.estimatedGrams, 80)
        XCTAssertEqual(finished.items.first?.isolatedOnFlatSurface, true)
        XCTAssertEqual(draft.lines.first?.quantity, "")
    }

    func testReadyLocalResponseAfterGracePeriodCannotBeOverwrittenByLateRemote() throws {
        let local = [FoodPlateItem(name: "Banan")]
        for events in [[AutomaticMealPhoto.Event.local(local), .allowLocalFallback],
                       [.allowLocalFallback, .local(local)]] {
            var answers = AutomaticMealPhoto.Answers()
            XCTAssertNil(answers.receive(events[0]))
            let result = try XCTUnwrap(answers.receive(events[1]))
            XCTAssertEqual(result.items, local)
            XCTAssertEqual(result.source, .fallback)
            XCTAssertNil(answers.receive(.remote(bread)))
        }
    }

    func testNoLocalGuessKeepsWaitingAndEmptyRemoteFinishesImmediately() throws {
        var emptyLocal = AutomaticMealPhoto.Answers()
        XCTAssertNil(emptyLocal.receive(.local([])))
        XCTAssertNil(emptyLocal.receive(.allowLocalFallback))
        let items = try XCTUnwrap(emptyLocal.receive(.remote(bread))).items
        XCTAssertEqual(items.first?.name, "Mørkt rugbrød")
        XCTAssertFalse(try XCTUnwrap(items.first).isolatedOnFlatSurface)

        var emptyRemote = AutomaticMealPhoto.Answers()
        let empty = Data(#"{"foods":[],"isolated":false}"#.utf8)
        let result = try XCTUnwrap(emptyRemote.receive(.remote(empty)))
        XCTAssertEqual(result.source, .openAI)
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertNil(emptyRemote.receive(.local([FoodPlateItem(name: "Banan")])))
    }

    func testAmbiguousLocalResultDoesNotShortenTheRemoteDeadline() throws {
        for item in [FoodPlateItem(name: "Vælg madvare"), FoodPlateItem(name: "Banan", needsIdentityChoice: true)] {
            var answers = AutomaticMealPhoto.Answers()
            XCTAssertNil(answers.receive(.local([item])))
            XCTAssertNil(answers.receive(.allowLocalFallback))
            let result = try XCTUnwrap(answers.receive(.remote(bread)))
            XCTAssertEqual(result.items.first?.name, "Mørkt rugbrød")
            XCTAssertEqual(result.source, .openAI)
        }
    }

    func testEarlyPartialFruitStillRequiresReviewAndLocalVetoSurvivesOrder() throws {
        let remote = Data(#"{"foods":[{"name":"Æble","partial":false,"uncertain":false}],"isolated":true}"#.utf8)
        var answers = AutomaticMealPhoto.Answers()
        XCTAssertNil(answers.receive(.remote(remote)))
        XCTAssertNil(answers.receive(.allowLocalFallback))
        let local = [FoodPlateItem(name: "Æble", estimatedGrams: 60, isPartialFruit: true)]
        let result = try XCTUnwrap(answers.receive(.local(local)))
        XCTAssertTrue(try XCTUnwrap(result.items.first).isPartialFruit)
        XCTAssertNil(result.items.first?.estimatedGrams)
        let draft = FoodReview(label: .init(), meals: [], items: result.items, volumeML: 100)
        XCTAssertNil(draft.reviewedMeal())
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

    func testPhotoCarriesOnlyJPEGAndRespectsServerLimit() throws {
        let relay = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let pixels = Data([255, 216, 255]) + Data(repeating: 255, count: 749_997)
        let request = try relay.request(.photo(pixels))
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Meal-Portions"), "1")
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
        let items = try resolved(local: [], remote: data).items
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
