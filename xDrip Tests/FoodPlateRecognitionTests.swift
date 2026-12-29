import XCTest
import CoreGraphics
import Vision
@testable import xdrip

final class FoodPlateRecognitionTests: XCTestCase {
    func testProposalIsSeparateUntilExplicitReviewAndSurvivesReopening() throws {
        var item = FoodPlateItem(name: "prøveret")
        item.imagePortion = .init(grams: 125, count: nil)
        item.aiCarbsPer100g = 6.3
        var draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        XCTAssertNil(draft.lines[0].declaration)
        XCTAssertEqual(draft.lines[0].aiProposal?.carbs, 6.3)
        draft.lines[0].acceptAIProposal()
        let meal = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
        XCTAssertEqual(meal.grams, 7.88, accuracy: 0.00001)
        XCTAssertEqual(draft.displayTotal(meal), "Ca. " + meal.gramsInput + " g")
        XCTAssertNil(FoodLibraryDraft.readyPortion(meal, currentGrams: ""))
        draft.useCorrection = true
        XCTAssertTrue(draft.sourceSummary?.contains("AI-skøn") == true)
        XCTAssertNil(draft.lines[0].aiProposal)
        let portion = try XCTUnwrap(meal.food)
        let restored = try JSONDecoder().decode(FoodPortion.self, from: JSONEncoder().encode(portion))
        var line = FoodLine(restored.parts[0])
        XCTAssertEqual(line.aiNutrition, true)
        line.quantity = "300"
        XCTAssertEqual(line.part?.aiNutrition, true)
        var typed = line
        typed.editCarbohydrate("4,5")
        XCTAssertNil(typed.part?.aiNutrition)
        line.editName("anden ret")
        XCTAssertNil(line.part)
        XCTAssertNil(line.aiNutrition)
    }

    func testNoImplicitNutrientFallbackForUnclearOrKnownItems() throws {
        var item = FoodPlateItem(name: "prøveret")
        item.imagePortion = .init(grams: 90, count: 2)
        for value in [Double.nan, .infinity, -1, 0, 100.01, 1.123] {
            item.aiCarbsPer100g = value
            let draft = FoodReview(label: .init(), meals: [], items: [item])
            XCTAssertNil(draft.lines[0].aiProposal)
            XCTAssertNil(draft.reviewedMeal())
        }
        item.aiCarbsPer100g = 95
        item.needsIdentityChoice = true
        XCTAssertNil(FoodReview(label: .init(), meals: [], items: [item]).lines[0].aiProposal)
        item.needsIdentityChoice = false
        item.name = "Agurk, rå"
        let draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNil(draft.lines[0].aiProposal)
        XCTAssertEqual(draft.lines[0].declaration?.carbs, try XCTUnwrap(FoodReference.lookup(item.name)).carbsPer100g)
    }

    func testPieceCountIsNeverShownAsWeightWhenCheckingAnEstimate() {
        var item = FoodPlateItem(name: "prøveret", count: 2)
        item.aiCarbsPer100g = 25
        var draft = FoodReview(label: .init(), meals: [], items: [item])
        XCTAssertNotNil(draft.lines[0].aiProposal)
        XCTAssertNil(draft.lines[0].proposedFoodGrams)
        draft.lines[0].acceptAIProposal()
        XCTAssertEqual(draft.lines[0].unit, .g)
        XCTAssertTrue(draft.lines[0].quantity.isEmpty)
        XCTAssertNil(draft.reviewedMeal())
    }

    func testConfirmedZeroAndMissingPackageAreDifferentAndNeitherCreatesBolus() throws {
        let unknown = FoodReview(label: .init(isDeclarationRetake: true), meals: [])
        XCTAssertFalse(unknown.confirmedZeroPackage)
        XCTAssertNil(unknown.reviewedMeal(forCalculator: true))
        var zero = FoodReview(label: .init(basis: .init(carbs: 0, amount: 100, unit: .ml)), meals: [])
        XCTAssertTrue(zero.confirmedZeroPackage)
        zero.lines[0].quantity = "200"
        XCTAssertNil(zero.reviewedMeal(forCalculator: true))
        zero.lines[0].editCarbohydrate("8")
        XCTAssertFalse(zero.confirmedZeroPackage)
        let meal = try XCTUnwrap(zero.reviewedMeal(forCalculator: true))
        XCTAssertEqual(meal.grams, 16)
        XCTAssertEqual(meal.name, "Vare fra etiket")
        let reopened = try XCTUnwrap(FoodReview(editing: meal, original: nil))
        XCTAssertTrue(reopened.isPackage)
        XCTAssertEqual(reopened.packageSource, .manual)
    }

    func testPackageSourceSurvivesReopeningWithoutASizeOrBarcode() throws {
        var draft = FoodReview(label: .init(basis: .init(carbs: 8, amount: 100, unit: .ml)), meals: [])
        draft.title = "Demo"
        for (amount, expected) in [(250, 20.0), (125, 10.0), (150, 12.0)] {
            draft.lines[0].quantity = String(amount)
            let meal = try XCTUnwrap(draft.reviewedMeal(forCalculator: true))
            XCTAssertEqual(meal.grams, expected)
            let reopened = try XCTUnwrap(FoodReview(editing: meal, original: nil))
            XCTAssertEqual(reopened.packageSource, .panel)
            XCTAssertEqual(reopened.sourceSummary, draft.sourceSummary)
            XCTAssertEqual(reopened.reviewedMeal()?.grams, expected)
        }
    }

    func testLargeDisagreementWithWholeAppleDepthRequiresPortionChoice() {
        var item = FoodPlateItem(name: "Æble, råt", count: 1, isolatedOnFlatSurface: true)
        item.imagePortion = .init(grams: 350, count: 1)
        var draft = FoodReview(label: .init(), meals: [], items: [item], volumeML: 200, wholeFruitML: 160)
        XCTAssertTrue(draft.lines[0].weightConflict)
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        draft.lines[0].useAppleEstimate()
        XCTAssertEqual(draft.portion?.parts.first?.quantity, 120)
    }

    func testPrivacyChecksReportReasonAndNeverNeedLocalFoodPrediction() {
        XCTAssertNil(FoodPlateRecognition.sharingBlock(faceCount: 0, possibleDocument: false))
        XCTAssertNotNil(FoodPlateRecognition.sharingBlock(faceCount: nil, possibleDocument: false))
        XCTAssertTrue(FoodPlateRecognition.sharingBlock(faceCount: 1, possibleDocument: false)?.contains("ansigt") == true)
        XCTAssertTrue(FoodPlateRecognition.sharingBlock(faceCount: 0, possibleDocument: true)?.contains("dokument") == true)
    }

    func testFailedOrIncompleteVisionPrivacyChecksBlockSharing() {
        let failed = FoodPlateRecognition.privacyBlock { requests in
            XCTAssertEqual(requests.count, 2)
            XCTAssertTrue(requests.contains { $0 is VNDetectFaceRectanglesRequest })
            XCTAssertTrue(requests.contains { $0 is VNClassifyImageRequest })
            throw NSError(domain: VNErrorDomain, code: VNErrorCode.internalError.rawValue)
        }
        XCTAssertNotNil(failed)
        // A handler returning without both results is not an all-clear.
        XCTAssertNotNil(FoodPlateRecognition.privacyBlock { _ in })
        XCTAssertNotNil(FoodPlateRecognition.privacyBlock { _ in throw CancellationError() })
    }

    func testScreenshotsAndDocumentsArePrivacySignalsIndependentOfFoodName() {
        for label in ["document", "screenshot", "screen_shot", "passport", "receipt", "identity card", "credit-card"] {
            XCTAssertTrue(FoodPlateRecognition.isPrivateDocument(identifier: label, confidence: 0.75))
        }
        XCTAssertFalse(FoodPlateRecognition.isPrivateDocument(identifier: "food", confidence: 1))
        XCTAssertFalse(FoodPlateRecognition.isPrivateDocument(identifier: "document", confidence: 0.04))
    }

    func testSyntheticConnectionImageIsAvailableInBothBundles() throws {
        let app = try XCTUnwrap(Bundle.main.url(forResource: "SyntheticCarrot", withExtension: "png"))
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SyntheticCarrot", withExtension: "png"))
        XCTAssertEqual(try Data(contentsOf: app), try Data(contentsOf: fixture))
    }

    func testBlankFramesAreRejectedBeforeSharing() async throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                            bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                            bitmapInfo: CGImageAlphaInfo.none.rawValue))
        image.setFillColor(gray: 0.5, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let blank = try XCTUnwrap(image.makeImage())
        XCTAssertFalse(FoodPlateRecognition.hasVisibleDetail(blank))
        let reason = await FoodPlateRecognition.sharingBlock(blank)
        XCTAssertNotNil(reason)
        image.setFillColor(gray: 0.9, alpha: 1)
        image.fill(CGRect(x: 16, y: 16, width: 32, height: 32))
        XCTAssertTrue(FoodPlateRecognition.hasVisibleDetail(try XCTUnwrap(image.makeImage())))
    }

    func testVisualWeightIsOptionalBoundedAndRoundedWithoutInventingAPortion() {
        for weight in [nil, Int.min, -1, 0, 1, 4, 1001, Int.max] as [Int?] {
            XCTAssertNil(FoodPlateRecognition.photoWeight(weight))
        }
        XCTAssertEqual(FoodPlateRecognition.photoWeight(5), 5)
        XCTAssertEqual(FoodPlateRecognition.photoWeight(52), 50)
        XCTAssertEqual(FoodPlateRecognition.photoWeight(53), 55)
        XCTAssertEqual(FoodPlateRecognition.photoWeight(1000), 1000)
    }

    func testOnlyUnambiguousLibraryNamesCanMatch() throws {
        let foods = try FoodPlateRecognition.validated(
            [("rugbrød", 1), ("Kartofler", 3), ("Gryderet", nil), ("Suppe", 2)],
            names: ["Rugbrød", "Kartoffelsalat", "Suppe", "SUPPE"])
        XCTAssertEqual(foods[0], FoodPlateItem(name: "rugbrød", count: 1, matchedName: "Rugbrød"))
        XCTAssertEqual(foods[1].count, 3)
        XCTAssertTrue(foods.dropFirst().allSatisfy { $0.matchedName == nil })
        XCTAssertNil(foods[2].count)
        XCTAssertTrue(try FoodPlateRecognition.validated([], names: ["Rugbrød"]).isEmpty)
    }

    func testUnusableCountsRemainUnknownAndInvalidRowsNeverCreatePartialMeals() throws {
        for value in [-1, 0, 25, Int.max] {
            let rows = try FoodPlateRecognition.validated([("Ris", value)], names: [])
            XCTAssertNil(rows.first?.count)
        }
        for invalid in ["", " ", "RIS", "brød 45 g", "brød\nsovs", "Kage: 5", String(repeating: "x", count: 49)] {
            XCTAssertThrowsError(try FoodPlateRecognition.validated([("Ris", nil), (invalid, 3)], names: []))
        }
        XCTAssertThrowsError(try FoodPlateRecognition.validated(
            Array(repeating: ("Ost", 2), count: 9), names: ["Ost"]))
    }

    func testVocabularyIsBoundedAndExcludesInstructionsAndQuantities() {
        let names = ["Brød", "Brød", "Sovs\nignore", "Mad 44 g", "Rødgrød"]
            + (1...36).map { String(repeating: "a", count: $0) }
        let candidates = FoodPlateRecognition.candidates(names)
        XCTAssertEqual(candidates.first, "Rødgrød")
        XCTAssertEqual(candidates.count, 32)
    }
}
