import XCTest
import CoreGraphics
@testable import xdrip

final class FoodPlateRecognitionTests: XCTestCase {
    func testPrivacyChecksReportReasonAndNeverNeedLocalFoodPrediction() {
        XCTAssertNil(FoodPlateRecognition.sharingBlock(faceCount: 0, possibleDocument: false))
        XCTAssertNotNil(FoodPlateRecognition.sharingBlock(faceCount: nil, possibleDocument: false))
        XCTAssertTrue(FoodPlateRecognition.sharingBlock(faceCount: 1, possibleDocument: false)?.contains("ansigt") == true)
        XCTAssertTrue(FoodPlateRecognition.sharingBlock(faceCount: 0, possibleDocument: true)?.contains("dokument") == true)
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
