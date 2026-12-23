import XCTest
import CoreGraphics
@testable import xdrip

final class FoodPlateRecognitionTests: XCTestCase {
    func testCloudRequiresProvisionedBuildAndExplicitChoice() async throws {
        #if !XDRIP_PCC_PHOTOS
        XCTAssertFalse(FoodPlateRecognition.cloudProvisioned)
        XCTAssertFalse(FoodPlateRecognition.cloudAvailable)
        #endif
        let names = ["Min ret"]
        let local = try await FoodPlateRecognition.labelsWithFallback(useCloud: false, names: names) {
            XCTFail("No photo may be sent by default")
            return []
        } local: { vocabulary in
            XCTAssertEqual(vocabulary, names)
            return [FoodPlateItem(name: "Æble")]
        }
        XCTAssertEqual(local.map(\.name), ["Æble"])
    }

    func testOptionalPhotoAnalysisFallsBackOnlyAfterFailure() async throws {
        let names = ["Min ret"]
        var localCalls = 0
        let recovered = try await FoodPlateRecognition.labelsWithFallback(useCloud: true, names: names) {
            throw FoodPlateRecognition.Failure.unavailable
        } local: { vocabulary in
            localCalls += 1
            XCTAssertEqual(vocabulary, names)
            return [FoodPlateItem(name: "Pære")]
        }
        XCTAssertEqual(recovered.map(\.name), ["Pære"])
        XCTAssertEqual(localCalls, 1)
        for result in [[], [FoodPlateItem(name: "Banan")]] {
            let labels = try await FoodPlateRecognition.labelsWithFallback(useCloud: true, names: names) {
                result
            } local: { _ in
                XCTFail("A valid result must not trigger a second analysis")
                return []
            }
            XCTAssertEqual(labels, result)
        }
    }

    func testCancellingPhotoAnalysisDoesNotRetryOrReturnDraft() async {
        do {
            _ = try await FoodPlateRecognition.labelsWithFallback(useCloud: true, names: []) {
                throw CancellationError()
            } local: { _ in
                XCTFail("Cancelled capture cannot be retried")
                return []
            }
            XCTFail("Cancelled capture produced a draft")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testAutomaticSharingRequiresSuccessfulChecksAndNoFacesOrDocuments() {
        let plate: [String: Float] = ["plate": 0.9]
        XCTAssertTrue(FoodPlateRecognition.allowsAutomaticSharing(labels: plate, faceCount: 0))
        XCTAssertFalse(FoodPlateRecognition.allowsAutomaticSharing(labels: plate, faceCount: nil))
        XCTAssertFalse(FoodPlateRecognition.allowsAutomaticSharing(labels: plate, faceCount: 1))
        XCTAssertFalse(FoodPlateRecognition.allowsAutomaticSharing(labels: [:], faceCount: 0))
        for label in ["document", "screenshot"] {
            XCTAssertFalse(FoodPlateRecognition.allowsAutomaticSharing(labels: [label: 1, "food": 1], faceCount: 0))
        }
    }

    func testBlankFramesAreRejectedBeforeLookingAtTheFoodVocabulary() async throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                            bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                            bitmapInfo: CGImageAlphaInfo.none.rawValue))
        image.setFillColor(gray: 0.5, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let blank = try XCTUnwrap(image.makeImage())
        XCTAssertFalse(FoodPlateRecognition.hasVisibleDetail(blank))
        let shareable = await FoodPlateRecognition.isShareablePlate(blank)
        XCTAssertFalse(shareable)
        image.setFillColor(gray: 0.9, alpha: 1)
        image.fill(CGRect(x: 16, y: 16, width: 32, height: 32))
        XCTAssertTrue(FoodPlateRecognition.hasVisibleDetail(try XCTUnwrap(image.makeImage())))
    }

    func testAutomaticLabelsPreserveLocalWholeAppleEvidenceOnlyWhenBothSeeIsolation() throws {
        let local = FoodPlateItem(name: "Æble, råt", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 135)
        var remote = FoodPlateItem(name: "Æble", count: 9, isolatedOnFlatSurface: true, estimatedGrams: 900)
        let items = FoodPlateRecognition.combiningAutomaticItems([remote], local: [local])
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.name, "Æble")
        XCTAssertEqual(item.count, 1)
        XCTAssertEqual(item.estimatedGrams, 135)
        XCTAssertNotNil(WholeAppleEstimate(item: item, moundML: 160, wholeFruitML: 140))
        remote.isolatedOnFlatSurface = false
        let onPlate = FoodPlateRecognition.combiningAutomaticItems([remote], local: [local])
        XCTAssertFalse(try XCTUnwrap(onPlate.first).isolatedOnFlatSurface)
    }

    func testAutomaticLabelsNeverApplyAWholeWeightToFruitPieces() throws {
        let whole = FoodPlateItem(name: "Æble", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 160)
        var pieces = FoodPlateItem(name: "Æblebåde")
        pieces.applyPhotoPortion(grams: 45, partialFruit: false)
        var citrus = FoodPlateItem(name: "Mandarin")
        citrus.applyPhotoPortion(grams: nil, partialFruit: false)
        let mandarin = FoodPlateItem(name: "Mandarin", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 120)
        for (remote, local) in [(whole, pieces), (pieces, whole), (citrus, mandarin)] {
            let items = FoodPlateRecognition.combiningAutomaticItems([remote], local: [local])
            let item = try XCTUnwrap(items.first)
            XCTAssertTrue(item.isPartialFruit)
            XCTAssertNil(item.count)
            XCTAssertNil(item.estimatedGrams)
            XCTAssertFalse(item.isolatedOnFlatSurface)
            let draft = FoodReview(label: .init(), meals: [], items: items, volumeML: 160, wholeFruitML: 140)
            XCTAssertNil(draft.reviewedMeal())
        }
    }

    func testAutomaticMixedPlateMatchesOnlyTheSameDistinctFoodsInAnyOrder() {
        let apple = FoodPlateItem(name: "Æble", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 130)
        let berries = FoodPlateItem(name: "Friske blåbær", estimatedGrams: 20)
        let remote = [FoodPlateItem(name: "Blåbær"), FoodPlateItem(name: "Råt æble", isolatedOnFlatSurface: true)]
        let items = FoodPlateRecognition.combiningAutomaticItems(remote, local: [apple, berries])
        XCTAssertEqual(items.map(\.name), remote.map(\.name))
        XCTAssertEqual(items.compactMap(\.estimatedGrams), [20, 130])
        XCTAssertTrue(items.allSatisfy { !$0.isolatedOnFlatSurface })
        XCTAssertTrue(FoodPlateRecognition.combiningAutomaticItems([], local: [apple]).isEmpty)

        var uncertain = apple
        uncertain.needsIdentityChoice = true
        for local in [[], [apple, apple], [uncertain], [berries]] {
            let merged = FoodPlateRecognition.combiningAutomaticItems([apple], local: local)
            XCTAssertEqual(merged, [FoodPlateItem(name: "Æble")])
        }
        // Do not transfer the apple's single-food estimate or LiDAR eligibility.
        // Keep the separate food visible without adding it to the total.
        let subset = FoodPlateRecognition.combiningAutomaticItems([apple], local: [apple, berries])
        var optionalBerries = berries
        optionalBerries.possibleExtra = true
        XCTAssertEqual(subset, [FoodPlateItem(name: "Æble"), optionalBerries])
        let review = FoodReview(label: .init(), meals: [], items: subset, volumeML: 100)
        XCTAssertTrue(review.lines.last?.quantity.isEmpty == true)
        XCTAssertNil(review.reviewedMeal(forCalculator: true))
        let choice = FoodPlateRecognition.combiningAutomaticItems([uncertain], local: [apple])
        XCTAssertEqual(choice, [FoodPlateItem(name: "Æble", needsIdentityChoice: true)])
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

    func testInvalidImageNeedsNoInferenceEvenWithAnIndependentClassifier() async {
        do {
            _ = try await FoodPlateRecognition.recognize(Data(), names: [])
            XCTFail("Empty input produced suggestions")
        } catch FoodPlateRecognition.Failure.unreadableImage {
            // Checked before either model receives an image.
        } catch {
            XCTFail("Unexpected failure for empty input")
        }
    }

    func testNoFoodResponseWinsAndIndependentRegionsRequireConfirmation() {
        let orange = FoodPlateRecognition.RegionEvidence(names: ["Appelsin, rå"], foodScore: 0.8,
                                                         specificProduce: "Appelsin, rå", thumbnail: Data([1]))
        let anotherOrange = FoodPlateRecognition.RegionEvidence(names: ["Appelsin, rå"], foodScore: 0.6,
                                                                 specificProduce: "Appelsin, rå")
        let carrot = FoodPlateRecognition.RegionEvidence(names: ["Gulerod, rå"], foodScore: 0.8,
                                                         specificProduce: "Gulerod, rå", thumbnail: Data([2]))
        let weak = FoodPlateRecognition.RegionEvidence(names: ["Æble, råt"], foodScore: 0.1, specificProduce: nil)
        let regions = [orange, anotherOrange, carrot, weak]
        XCTAssertTrue(FoodPlateRecognition.reviewedItems(primary: [], regions: regions, spatialCount: 4).isEmpty)
        let result = FoodPlateRecognition.reviewedItems(primary: nil, regions: regions, spatialCount: 4)
        XCTAssertEqual(result.map(\.alternativeNames), [orange.names, carrot.names])
        XCTAssertEqual(result.compactMap(\.thumbnail), [Data([1]), Data([2])])
        XCTAssertTrue(result.allSatisfy {
            FoodReference.lookup($0.name) == nil && $0.estimatedGrams == nil && $0.count == nil && !$0.isolatedOnFlatSurface
        })
        let unknown = FoodPlateRecognition.RegionEvidence(names: [], foodScore: 0.8, specificProduce: nil,
                                                         thumbnail: Data([3]))
        let partlyRecognized = FoodPlateRecognition.reviewedItems(primary: nil, regions: [carrot, unknown], spatialCount: 2)
        XCTAssertEqual(partlyRecognized.count, 2)
        XCTAssertEqual(partlyRecognized.last?.alternativeNames, [])
        XCTAssertNil(partlyRecognized.last?.estimatedGrams)
        XCTAssertEqual(partlyRecognized.last?.thumbnail, unknown.thumbnail)
    }

    func testConfusableSingleFoodRequiresVisibleAgreementOrExplicitChoice() throws {
        let primary = FoodPlateItem(name: "Appelsin", count: 1, matchedName: "Min appelsin", estimatedGrams: 135)
        let second = FoodPlateRecognition.RegionEvidence(names: ["Mandarin, rå"], foodScore: 0.8,
                                                          specificProduce: "Mandarin, rå", thumbnail: Data([1]))
        let result = FoodPlateRecognition.reviewedItems(primary: [primary], regions: [second], spatialCount: 1)
        let item = try XCTUnwrap(result.first)
        XCTAssertTrue(item.needsIdentityChoice)
        XCTAssertNil(item.matchedName)
        XCTAssertEqual(item.estimatedGrams, 135)
        XCTAssertEqual(item.alternativeNames, ["Appelsin, rå", "Mandarin, rå"])
        XCTAssertEqual(item.thumbnail, second.thumbnail)
        let agree = FoodPlateRecognition.RegionEvidence(names: ["Appelsin, rå"], foodScore: 0.8, specificProduce: nil)
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [primary], regions: [agree], spatialCount: 1), [primary])
        let tied = FoodPlateRecognition.RegionEvidence(names: ["Appelsin, rå", "Mandarin, rå"],
                                                        foodScore: 0.6, specificProduce: nil)
        XCTAssertTrue(FoodPlateRecognition.reviewedItems(primary: [primary], regions: [tied], spatialCount: 1)[0].needsIdentityChoice)
        let corroborated = FoodPlateRecognition.RegionEvidence(names: tied.names, foodScore: 0.8, specificProduce: "Appelsin, rå")
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [primary], regions: [corroborated], spatialCount: 1), [primary])
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [primary], regions: [second], spatialCount: 2), [primary])
    }

    func testExtraFoodRequiresTwoDistinctSupportedFoodsAndClearsWholePlateWeight() {
        let bread = FoodPlateItem(name: "rugbrød med kerner", count: 1, isolatedOnFlatSurface: true, estimatedGrams: 75)
        let typedBread = FoodPlateRecognition.RegionEvidence(names: ["Mørkt rugbrød"], foodScore: 0.1, specificProduce: nil)
        let orange = FoodPlateRecognition.RegionEvidence(names: ["Appelsin, rå", "Mandarin, rå"], foodScore: 0.7,
                                                         specificProduce: "Appelsin, rå")
        let regions = [typedBread, orange]
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [bread], regions: [orange], spatialCount: 1), [bread])
        let split = FoodPlateRecognition.reviewedItems(primary: [bread], regions: regions, spatialCount: 2)
        XCTAssertEqual(split.count, 2)
        XCTAssertNil(split.first?.estimatedGrams)
        XCTAssertFalse(split[0].isolatedOnFlatSurface)
        XCTAssertEqual(split[1].alternativeNames, orange.names)
        XCTAssertNil(split[1].estimatedGrams)
        let pizza = FoodPlateItem(name: "Pizza med tomat og ost", estimatedGrams: 350)
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [pizza], regions: regions, spatialCount: 2), [pizza])
        let complete = [bread, FoodPlateItem(name: "Appelsin", estimatedGrams: 110)]
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: complete, regions: regions, spatialCount: 2), complete)
    }

    func testAmbiguousPartOnlyReceivesItsOwnRegionalAlternatives() {
        let citrus = FoodPlateItem(name: "citrusfrugt", estimatedGrams: 150)
        let bread = FoodPlateItem(name: "rugbrød med kerner", estimatedGrams: 60)
        let orange = FoodPlateRecognition.RegionEvidence(names: ["Appelsin, rå", "Mandarin, rå"], foodScore: 0.7,
                                                         specificProduce: "Appelsin, rå")
        let darkBread = FoodPlateRecognition.RegionEvidence(names: ["Mørkt rugbrød"], foodScore: 0.2, specificProduce: nil)
        let parts = FoodPlateRecognition.reviewedItems(primary: [bread, citrus], regions: [orange, darkBread], spatialCount: 2)
        XCTAssertEqual(parts.first, bread)
        XCTAssertEqual(parts.last?.alternativeNames, orange.names)
        XCTAssertEqual(parts.last?.estimatedGrams, citrus.estimatedGrams)
        let ambiguous = [FoodPlateItem(name: "brunch"), FoodPlateItem(name: "snack")]
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: ambiguous, regions: [orange], spatialCount: 2), ambiguous)
        let taco = FoodPlateItem(name: "tacos", estimatedGrams: 250)
        let topping = FoodPlateRecognition.RegionEvidence(names: ["Tomat, rå"], foodScore: 0.9,
                                                           specificProduce: "Tomat, rå")
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [taco], regions: [topping], spatialCount: 1), [taco])
        let cake = FoodPlateItem(name: "dansk kage", estimatedGrams: 90)
        XCTAssertEqual(FoodPlateRecognition.reviewedItems(primary: [cake], regions: [darkBread], spatialCount: 1), [cake])
    }

    func testCropsRespectVisionOrientationAndDiscardOverlapsAndTinyObjects() {
        let left = CGRect(x: 0.05, y: 0.65, width: 0.25, height: 0.25)
        let overlapping = left.offsetBy(dx: 0.01, dy: 0.01)
        let right = CGRect(x: 0.6, y: 0.05, width: 0.3, height: 0.3)
        XCTAssertEqual(FoodPlateRecognition.cropRects([left, overlapping, right], width: 1000, height: 1000).count, 1)
        let boxes = FoodPlateRecognition.cropRects([left, right, .zero], width: 1000, height: 1000)
        XCTAssertEqual(boxes.count, 2)
        XCTAssertLessThan(boxes[0].maxY, boxes[1].minY)
        XCTAssertLessThan(boxes[0].maxX, boxes[1].minX)
    }

    func testCancellationBeforeDecoding() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await FoodPlateRecognition.recognize(Data(), names: [])
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled analysis completed")
        } catch is CancellationError {
            // Expected even when the model is not available.
        } catch {
            XCTFail("Cancellation must be checked before model access")
        }
    }

    func testIndependentWholePhotoCanChallengeUnmatchedNameWithoutAssigningFood() throws {
        let region = FoodPlateRecognition.RegionEvidence(names: ["Mandarin, rå", "Fin hvedebolle"],
                                                         foodScore: 0.06, specificProduce: nil)
        let whole = FoodPlateRecognition.RegionEvidence(names: ["Mandarin, rå"], foodScore: 0.06, specificProduce: nil)
        let item = FoodPlateItem(name: "mandel", matchedName: "Mandel", estimatedGrams: 10)
        let regional = FoodPlateRecognition.reviewedItems(primary: [item], regions: [region], spatialCount: 1)
        XCTAssertTrue(try XCTUnwrap(regional.first).alternativeNames.isEmpty)
        let result = FoodPlateRecognition.reviewSingle(item, wholeImage: whole)
        XCTAssertEqual(result.alternativeNames, ["Mandarin, rå"])
        XCTAssertTrue(result.needsIdentityChoice)
        XCTAssertNil(result.matchedName)
        XCTAssertNil(FoodReview(label: .init(), meals: [], items: [result]).reviewedMeal())

        let recognised = FoodPlateItem(name: "rå mandler", estimatedGrams: 15)
        let conflict = FoodPlateRecognition.reviewSingle(recognised, wholeImage: whole)
        XCTAssertEqual(conflict.alternativeNames, ["Mandarin, rå", "Mandel, rå"])
        XCTAssertTrue(conflict.needsIdentityChoice)
        let empty = FoodPlateRecognition.RegionEvidence(names: [], foodScore: 0.9, specificProduce: nil)
        XCTAssertEqual(FoodPlateRecognition.reviewSingle(recognised, wholeImage: empty), recognised)
    }

    func testWholePhotoSupportsExplicitCitrusChoicesWhenCropsDoNotResolveTheFood() {
        let fruit = FoodPlateItem(name: "mandel", estimatedGrams: 120)
        let whole = FoodPlateRecognition.RegionEvidence(names: ["Mandarin, rå", "Appelsin, rå"],
                                                        foodScore: 0.11, specificProduce: nil)
        let reviewed = FoodPlateRecognition.reviewSingle(fruit, wholeImage: whole)
        XCTAssertEqual(reviewed.alternativeNames, whole.names)
        XCTAssertTrue(reviewed.needsIdentityChoice)
        XCTAssertEqual(reviewed.name, fruit.name)
    }
}
