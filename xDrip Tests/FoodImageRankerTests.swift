import CoreGraphics
import ImageIO
import XCTest
@testable import xdrip

final class FoodImageRankerTests: XCTestCase {
    func testAmbiguityUnsupportedPicturesAndDuplicatePrompts() {
        let names = ["Rugbrød", "Rugbrød", "Bolle", "Ris", ""]
        XCTAssertEqual(FoodImageRanker.rankedNames(names, scores: [0.16, 0.159, 0.15, 0.13, 0.10]), ["Rugbrød", "Bolle"])
        XCTAssertTrue(FoodImageRanker.rankedNames(names, scores: [0.16, 0.159, 0.15, 0.13, 0.17]).isEmpty)
        XCTAssertTrue(FoodImageRanker.rankedNames(names, scores: [0.10, 0.08, 0.07, 0.06, 0.05]).isEmpty)
        XCTAssertTrue(FoodImageRanker.rankedNames(names, scores: [0.16, 0.159, 0.15, 0.13, 0.159]).isEmpty)
        XCTAssertTrue(FoodImageRanker.rankedNames(["Rugbrød"], scores: [0.8]).isEmpty)
    }

    func testBundledEmbeddingsResolveToCatalogAndRealEncoderRejectsBlankFrame() async throws {
        guard #available(iOS 18.0, *) else { return }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "FoodVisualVocabulary", withExtension: "json",
                                                 subdirectory: "FoodVisualData"))
        struct Labels: Decodable { let labels: [String] }
        let labels = try JSONDecoder().decode(Labels.self, from: Data(contentsOf: url)).labels
        XCTAssertTrue(labels.contains(""))
        for name in Set(labels) where !name.isEmpty {
            XCTAssertNotNil(FoodReference.lookup(name), name)
        }
        let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                                              bytesPerRow: 256 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        let image = try XCTUnwrap(context.makeImage())
        let ranker = FoodImageRanker()
        let names = try await ranker.predict(image)
        XCTAssertEqual(names, [])

        // Original vector-drawn fixture with no third-party or personal data.
        let carrotURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SyntheticCarrot",
                                                               withExtension: "png"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(carrotURL as CFURL, nil))
        let carrot = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let positive = try await ranker.predict(carrot)
        XCTAssertTrue(positive.contains("Gulerod, rå"))
    }
}
