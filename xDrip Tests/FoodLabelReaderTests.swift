import XCTest
import UIKit
@testable import xdrip

final class FoodLabelReaderTests: XCTestCase {
    private func fragment(_ text: String, x: CGFloat = 0.4, y: CGFloat = 0.2,
                          confidence: Float = 1) -> FoodLabelReader.Fragment {
        .init(text: text, box: CGRect(x: x, y: y, width: 0.12, height: 0.07), confidence: confidence)
    }

    func testAutomaticCropKeepsAllColumnsAndChecksTheFullFrameFirst() throws {
        let rows = [fragment("Pr. 100 ml", x: 0.4, y: 0.8), fragment("Kulhydrat", x: 0.25, y: 0.65),
                    fragment("8 g", x: 0.6, y: 0.65)]
        let label = FoodLabelReader.analyze(fragments: rows, barcodes: [])
        let crop = try XCTUnwrap(label.panelCrop)
        // Vision uses lower-left coordinates, rendered images use top-left.
        for row in rows {
            XCTAssertTrue(crop.contains(CGRect(x: row.box.minX, y: 1 - row.box.maxY,
                                               width: row.box.width, height: row.box.height)))
        }
        XCTAssertLessThan(crop.maxY, 0.55)
        let blocked = FoodLabelReader.analyze(fragments: rows + [fragment("Patient", x: 0.01, y: 0.01)], barcodes: [])
        XCTAssertNotNil(blocked.sharingBlock)
        XCTAssertNil(blocked.panelCrop)
        let front = FoodLabelReader.analyze(fragments: [fragment("Multifrugt")], barcodes: [])
        XCTAssertTrue(front.hasProminentText)
        XCTAssertNil(front.panelCrop)
    }

    @MainActor func testOutgoingResolutionDependsOnConsentAndLabelDetail() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 2000, height: 1200)
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        func width(_ read: FoodLabelRead, consent: Bool) throws -> Int {
            let jpeg = try XCTUnwrap(FoodLabelReader.photoJPEG(data, label: read, allowLabels: consent))
            XCTAssertLessThanOrEqual(jpeg.count, 750_000)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
            return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)).width
        }
        XCTAssertEqual(try width(.init(), consent: true), 1024)
        XCTAssertEqual(try width(.init(hasProminentText: true), consent: false), 720)
        XCTAssertEqual(try width(.init(hasProminentText: true), consent: true), 1600)
        let label = FoodLabelRead(evidence: "Pr. 100 ml", panelCrop: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        XCTAssertEqual(try width(label, consent: true), 1000)
        XCTAssertNil(FoodLabelReader.photoJPEG(data, label: label, allowLabels: false))
        XCTAssertNil(FoodLabelReader.photoJPEG(data, label: .init(sharingBlock: "Privat"), allowLabels: true))
    }

    func testBackgroundCartonTextAndCodeAreNotAnAutomaticSharingVeto() {
        let carton = ["Mælk", "Næringsindhold pr. 100 ml", "Kulhydrat 4 g", "Protein 3,5 g", "1 liter"]
            .enumerated().map { index, text in
                fragment(text, x: 0.86, y: 0.8 - CGFloat(index) * 0.1)
            }
        let result = FoodLabelReader.analyze(fragments: carton, barcodes: [fragment("4006381333931", x: 0.86)])
        XCTAssertFalse(result.preventAutomaticSharing)
        XCTAssertNil(result.sharingBlock)
        XCTAssertNil(result.barcode)
        XCTAssertNil(result.basis)
        XCTAssertNil(result.evidence)
        XCTAssertFalse(result.ambiguous)
    }

    func testForegroundLabelAndProductCodesRemainLocal() {
        let text = [fragment("Pr. 100 ml", y: 0.7), fragment("Kulhydrat 4 g", y: 0.6)]
        let result = FoodLabelReader.analyze(fragments: text, barcodes: [fragment("4006381333931", y: 0.3)])
        XCTAssertEqual(result.barcode, "4006381333931")
        XCTAssertEqual(result.basis, FoodBasis(carbs: 4, amount: 100, unit: .ml))
        XCTAssertTrue(result.preventAutomaticSharing)
        XCTAssertNil(result.sharingBlock)
        let main = fragment("4006381333931")
        let other = fragment("12345670", x: 0.87)
        for codes in [[fragment("")], [main, fragment("12345670")], [main, other], [other],
                      [main, fragment("", x: 0.87)], [main, fragment("4006381333932", x: 0.87)]] {
            let ambiguous = FoodLabelReader.analyze(fragments: text, barcodes: codes)
            XCTAssertTrue(ambiguous.ambiguous)
            XCTAssertNil(ambiguous.barcode)
            XCTAssertNil(ambiguous.basis)
            XCTAssertTrue(ambiguous.preventAutomaticSharing)
        }
        let repeated = FoodLabelReader.analyze(fragments: text, barcodes: [main, fragment(main.text, x: 0.87)])
        XCTAssertEqual(repeated.barcode, main.text)
        XCTAssertEqual(repeated.basis, result.basis)
        XCTAssertFalse(repeated.ambiguous)
    }

    func testOnlyProminentNonFoodCodeBlocksSharingAndNeverIdentifiesProduct() {
        let background = FoodLabelReader.analyze(fragments: [], barcodes: [], otherCodes: [fragment("", x: 0.86).box])
        XCTAssertFalse(background.preventAutomaticSharing)
        let foreground = FoodLabelReader.analyze(fragments: [], barcodes: [], otherCodes: [fragment("").box])
        XCTAssertTrue(foreground.preventAutomaticSharing)
        XCTAssertNotNil(foreground.sharingBlock)
        XCTAssertNil(foreground.barcode)
        XCTAssertNil(foreground.basis)
    }

    func testPrivateInformationStillBlocksSharingAtAnyPositionAndDoesNotAppearInReason() {
        for text in ["CPR", "Hemmelig@example.com", "Patientjournal", "123456-7890", "7,0 mmol/l", "MitID",
                     "xDrip4iOS", "Skærmbillede", "Bolusberegner", "4111 1111 1111 1111"] {
            let result = FoodLabelReader.analyze(fragments: [fragment(text, x: 0.85)], barcodes: [])
            XCTAssertTrue(result.preventAutomaticSharing, text)
            XCTAssertTrue(result.sharingBlock?.contains("private oplysninger") == true)
            XCTAssertFalse(result.sharingBlock?.contains(text) == true)
        }
    }

    func testVisibleKitchenScaleStillRequiresAManualWeightCheck() {
        let result = FoodLabelReader.analyze(fragments: [fragment("TARE", y: 0.1), fragment("96 g")], barcodes: [])
        XCTAssertEqual(result.scaleGrams, 96)
        XCTAssertFalse(result.preventAutomaticSharing)
        XCTAssertNil(result.basis)
    }

    func testKitchenScaleNeedsOneExplicitGramDisplayAndScaleMarking() {
        XCTAssertEqual(FoodLabelReader.scaleReading(in: [fragment("ON/TARE/OFF"), fragment("134 g")]), 134)
        XCTAssertEqual(FoodLabelReader.scaleReading(in: [fragment("Max 5kg x 1g | Max 11lb x 0.1oz"),
            fragment("21"), fragment("g", x: 0.52, y: 0.24)]), 21)
        XCTAssertEqual(FoodLabelReader.scaleReading(in: [fragment("TARA"), fragment("3g")]), 3)
        XCTAssertEqual(FoodLabelReader.scaleReading(in: [fragment("Max 5kg × 1g"),
            fragment("Max 11lb x 0.1oz"), fragment("200 g")]), 200)
        XCTAssertNil(FoodLabelReader.scaleReading(in: [fragment("TARA"), fragment("21"), fragment("g", y: 0.4)]))
        XCTAssertNil(FoodLabelReader.scaleReading(in: [fragment("TARE"), fragment("13g", confidence: 0.4)]))
    }

    func testKitchenScaleRejectsPackagingMixedUnitsAndAmbiguousDisplays() {
        for rows in [
            ["134 g"], ["Sukker", "200g"], ["TARE", "200g", "Næringsindhold pr. 100 g"],
            ["TARE", "200g", "Netto 400g"], ["TARE", "200g", "100"], ["TARE", "200g", "200g"],
            ["TARE", "100g", "ml"], ["TARE", "Max 5 kg x 1 g"], ["TARE", "134"],
            ["TARE", "Max 5 kg x 1 g 100 g", "150 g"],
            ["TARE", "0g"], ["TARE", "1001g"], ["TARE", "120ml"], ["TARE", "1.5 oz"],
            ["TARE", "01g"], ["TARE", "9,5 g"], ["TARE", "12 g", "−"], ["TARE", "-123g"]
        ] {
            XCTAssertNil(FoodLabelReader.scaleReading(in: rows.map { fragment($0) }), rows.description)
        }
    }

    @MainActor func testPhotoScanReadsDanishLabelWhenCombinedVisionRequestNeedsCPU() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 820), format: format)
        let data = renderer.pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 820))
            let rows = ["TEST Frugtdrik", "Næringsindhold pr. 100 ml", "Kulhydrat  8,5 g",
                        "heraf sukkerarter  5,0 g", "Nettoindhold  500 ml"]
            for (i, row) in rows.enumerated() {
                (row as NSString).draw(at: CGPoint(x: 74, y: 80 + i * 133), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 66, weight: .medium), .foregroundColor: UIColor.black])
            }
        }
        let label = try await FoodLabelReader.read(data)
        XCTAssertFalse(label.ambiguous)
        XCTAssertEqual(label.basis?.unit, .ml)
        XCTAssertEqual(label.basis?.carbs, 8.5)
        XCTAssertEqual(label.basis?.amount, 100)
        XCTAssertEqual(label.packageAmount, 500)
        XCTAssertNil(label.scaleGrams)
        XCTAssertTrue(label.preventAutomaticSharing)
    }

    func testTwoColumnsKeepDanishDecimalAndUseCarbohydrateNotSugar() throws {
        let heading = "Næringsindhold pr. 100 ml | pr. portion (250 ml)"
        let row = "Kulhydrat 8,5 g | 21,25 g"
        let read = FoodLabelReader.parse(lines: ["Nettoindhold: 0,5 l", heading,
                                                 "Fedt 1,8 g 4,5 g", row, "Heraf sukkerarter 2,5 g 6,25 g"])
        XCTAssertFalse(read.ambiguous)
        XCTAssertEqual(read.evidence, heading + "\n" + row)
        let basis = try XCTUnwrap(read.basis)
        XCTAssertEqual(basis.unit, .ml)
        XCTAssertEqual(basis.carbs, 8.5)
        XCTAssertEqual(basis.amount, 100)
        XCTAssertEqual(read.packageAmount, 500)
        let half = try XCTUnwrap(read.packageAmount) / 2
        XCTAssertEqual(basis.grams(for: half), 21.25)
    }

    func testReversedColumnsAndOneServingAreDistinct() {
        let reversed = FoodLabelReader.parse(lines: ["pr portion (40 g) pr. 100 g", "Kulhydrater 14g 35g"])
        XCTAssertEqual(reversed.basis, FoodBasis(carbs: 35, amount: 100, unit: .g))
        XCTAssertNil(reversed.packageAmount)
        let serving = FoodLabelReader.parse(lines: ["Indhold: 500 ml", "Per serving (100 g)", "Carbohydrate 17.4 g"])
        XCTAssertEqual(serving.basis, FoodBasis(carbs: 17.4, amount: 1, unit: .portion))
        XCTAssertNil(serving.packageAmount)
        let inline = FoodLabelReader.parse(lines: ["Kulhydrat pr. 100 g: 42,1 g", "Nettovægt 0,4 kg"])
        XCTAssertEqual(inline.basis, FoodBasis(carbs: 42.1, amount: 100, unit: .g))
        XCTAssertEqual(inline.packageAmount, 400)
    }

    func testAmbiguousOrIncompleteEvidenceDoesNotProduceAnAmount() {
        for rows in [
            ["Pr. 100 g", "Kulhydrat", "Heraf sukkerarter 6 g"],
            ["Pr. 100 ml", "Kulhydrat heraf sukkerarter 7,6 g"],
            ["Pr. 100 ml", "Kulhydrat < 0,5 g"],
            ["Pr. 100 ml", "Kulhydrat 3,5 g 10 g"],
            ["Pr. 100 g pr. portion", "Kulhydrat 16 g"],
            ["Pr. 100 g", "Pr. 30 g", "Kulhydrat 16 g"],
            ["Pr. 100 g pr. 30 g", "Kulhydrat 16 g"],
            ["Pr. 100 g pr. 100 ml", "Kulhydrat 16 g 17 g"],
            ["Pr. 100 g", "Pr. portion", "Kulhydrat 16 g"],
            ["Pr. 100 g", "Kulhydrat 12,3,4 g"],
            ["Pr. 100 g", "Kulhydrat 140 g"],
            ["Pr. 100 g", "Kulhydrat 12 g", "Kulhydrat 7 g"],
            ["Netto 100 g", "Kulhydrat 12 g"]
        ] {
            let read = FoodLabelReader.parse(lines: rows)
            XCTAssertNil(read.basis, rows.description)
            XCTAssertNil(read.packageAmount)
            XCTAssertTrue(read.ambiguous, rows.description)
            XCTAssertNotNil(read.evidence)
        }
        XCTAssertNil(FoodLabelReader.parse(lines: ["Pr. 100 ml", "Heraf sukkerarter 9,2 g"]).basis)
    }

    func testNoAssumedBottleSizeOrGramsToML() {
        for other in ["Indhold 250 g", "500 ml", "2 x 500 ml", "Vejledende portion 250 ml"] {
            let read = FoodLabelReader.parse(lines: [other, "Pr. 100 ml", "Kulhydrat 1 g"])
            XCTAssertEqual(read.basis?.unit, .ml)
            XCTAssertNil(read.packageAmount)
        }
        let duplicate = FoodLabelReader.parse(lines: ["Netto 50 cl", "Indhold 250 ml", "Pr. 100 ml", "Kulhydrat 8 g"])
        XCTAssertNil(duplicate.packageAmount)
    }

    func testSimilarVariantsStayDistinctAndMultipleCodesAreRejected() {
        let a = "5700000000011", b = "5700000000028"
        XCTAssertEqual(FoodLabelReader.normalizedBarcode("570 0000 000011"), a)
        XCTAssertEqual(FoodLabelReader.normalizedBarcode(b), b)
        XCTAssertEqual(FoodLabelReader.normalizedBarcode("12345670"), "12345670")
        XCTAssertEqual(FoodLabelReader.normalizedBarcode("036000291452"), "0036000291452")
        for bad in ["5700000000012", "5700000000O11", "00000000", "123", "01234567X"] {
            XCTAssertNil(FoodLabelReader.normalizedBarcode(bad))
        }
        let conflicting = FoodLabelReader.parse(lines: ["Pr. 100 ml", "Kulhydrat 4 g"], barcodes: [a, b])
        XCTAssertTrue(conflicting.ambiguous)
        XCTAssertNil(conflicting.barcode)
        XCTAssertNil(conflicting.basis)
        XCTAssertEqual(FoodLabelReader.parse(lines: [], barcodes: [a, a]).barcode, a)
    }

    func testVisionFragmentsFollowPositionsAndDoNotBorrowTheSugarRow() {
        func box(_ text: String, _ x: CGFloat, _ y: CGFloat) -> FoodLabelReader.Fragment {
            .init(text: text, box: CGRect(x: x, y: y, width: 0.2, height: 0.04))
        }
        let fragments = [box("15 g", 0.7, 0.61), box("pr. 100 ml", 0.4, 0.8), box("pr. portion", 0.7, 0.8),
                         box("Heraf sukkerarter", 0, 0.54), box("Kulhydrat", 0, 0.6), box("4 g", 0.4, 0.54)]
        let missing = FoodLabelReader.lines(from: fragments)
        XCTAssertNil(FoodLabelReader.parse(lines: missing).basis)
        let complete = FoodLabelReader.lines(from: fragments + [box("6 g", 0.4, 0.6)])
        XCTAssertEqual(FoodLabelReader.parse(lines: complete).basis, FoodBasis(carbs: 6, amount: 100, unit: .ml))
    }
}
