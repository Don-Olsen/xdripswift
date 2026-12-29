import CoreVideo
import XCTest
@testable import xdrip

final class FoodDepthTests: XCTestCase {
    func testLiveGuidanceUsesLightDistanceAndFocusWithoutRequiringDepthForTheShutter() {
        func hint(_ distance: Float, _ exposure: Float = 0, focusing: Bool = false) -> FoodCameraGuide {
            FoodCameraGuide.assess(exposure: exposure, focusing: focusing) { _, _ in distance }
        }
        XCTAssertEqual(hint(0.35), .neutral)
        XCTAssertEqual(hint(.nan), .neutral)
        XCTAssertEqual(hint(0.22), .close)
        XCTAssertEqual(hint(0.75), .far)
        XCTAssertEqual(hint(0.40, -1.5), .dark)
        XCTAssertEqual(hint(0.40, 1.2), .bright)
        XCTAssertEqual(hint(0.35, focusing: true), .focus)
    }

    func testLiveGuidanceUsesConsistentOpposingEdgesAndDebouncesChanges() {
        XCTAssertEqual(FoodCameraGuide.assess(exposure: 0, focusing: false) { x, _ in
            0.3 + Float(x) * 0.04
        }, .tilt)
        XCTAssertEqual(FoodCameraGuide.assess(exposure: 0, focusing: false) { _, y in
            0.6 - Float(y) * 0.05
        }, .tilt)
        XCTAssertEqual(FoodCameraGuide.assess(exposure: 0, focusing: false) { x, y in
            x == 0 && y == 1 ? 0.25 : 0.4
        }, .neutral)
        var hints = FoodCameraGuide.Stability()
        XCTAssertNil(hints.update(.tilt))
        XCTAssertNil(hints.update(.close))
        XCTAssertEqual(hints.update(.close), .close)
        XCTAssertNil(hints.update(.close))
        XCTAssertNil(hints.update(.neutral))
        XCTAssertEqual(hints.update(.neutral), .neutral)
    }

    func testKeepsPreferredVideoWithItsOwnDepthEvenWhenLastVideoOnlyHasDisparity() {
        let pairs = FoodDepthFormat.candidates([
            .init(width: 1920, binned: false, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  depthTypes: [kCVPixelFormatType_DepthFloat16, kCVPixelFormatType_DepthFloat16, kCVPixelFormatType_DepthFloat32]),
            .init(width: 1920, binned: false, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  depthTypes: [kCVPixelFormatType_DisparityFloat16]),
            .init(width: 1280, binned: false, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  depthTypes: [kCVPixelFormatType_DepthFloat16])
        ])
        XCTAssertEqual(pairs.map(\.video), [0, 2])
        XCTAssertEqual(pairs.map(\.depth), [1, 0])
    }

    func testDifferentResolutionAndFloat32CanStillSupplyMetricDepth() {
        let pairs = FoodDepthFormat.candidates([
            .init(width: 1440, binned: false, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                  depthTypes: [kCVPixelFormatType_DisparityFloat32, kCVPixelFormatType_DepthFloat32]),
            .init(width: 1920, binned: true, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  depthTypes: [kCVPixelFormatType_DepthFloat16])
        ])
        XCTAssertEqual(pairs.map(\.video), [0, 1])
        XCTAssertEqual(pairs.map(\.depth), [1, 0])
    }

    func testNoMetricDepthKeepsRegularCameraFallback() {
        XCTAssertTrue(FoodDepthFormat.candidates([]).isEmpty)
        XCTAssertTrue(FoodDepthFormat.candidates([
            .init(width: 1920, binned: false, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  depthTypes: []),
            .init(width: 1920, binned: false, pixelType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  depthTypes: [kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32])
        ]).isEmpty)
    }

    func testClosingCameraBeforePreviewAppearsPreventsLateStartAndCapture() async {
        let camera = FoodDepthCamera()
        camera.stop()
        camera.stop() // Close button followed by the sheet disappearing.
        let started = await camera.start()
        XCTAssertFalse(started)
        XCTAssertFalse(camera.session.isRunning)
        let rejected = expectation(description: "Dismissed preview rejects the shutter")
        camera.capture { data, volume in
            XCTAssertNil(data)
            XCTAssertNil(volume)
            rejected.fulfill()
        }
        await fulfillment(of: [rejected], timeout: 2)
    }

    private func estimate(_ depth: (Int, Int) -> Double) -> Double? {
        FoodDepthVolume.measure(width: 120, height: 100, fx: 100, fy: 100, depth: depth)?.moundML
    }

    func testSingleCenteredObjectUsesMetricDepthAndCalibration() throws {
        // 30 × 20 pixels between 36 and 40 cm. V = pixels × (z2³ − z1³)/(3 fx fy).
        let value = try XCTUnwrap(estimate { x, y in
            (45..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40
        })
        XCTAssertEqual(value, 346.88, accuracy: 0.01)
        let halfResolution = FoodDepthVolume.measure(width: 60, height: 50, fx: 50, fy: 50) { x, y in
            (22..<37).contains(x) && (20..<30).contains(y) ? 0.36 : 0.40
        }
        XCTAssertEqual(try XCTUnwrap(halfResolution?.moundML), value, accuracy: 0.01)
    }

    func testPlaneFitHandlesSmallTiltButRejectsSteepAngles() {
        func tilted(_ slope: Double) -> Double? {
            estimate { x, y in
                let base = 0.40 / (1 + slope * (Double(x) - 59.5) / 100)
                return base - ((45..<75).contains(x) && (40..<60).contains(y) ? 0.04 : 0)
            }
        }
        XCTAssertNotNil(tilted(0.15))
        XCTAssertNil(tilted(0.40))
    }

    func testInvalidGeometryAndUnreliableDepthHaveNoEstimate() {
        XCTAssertNil(estimate { _, _ in 0.4 })
        XCTAssertNil(estimate { _, _ in .nan })
        XCTAssertNil(estimate { x, y in
            if (55..<65).contains(x) && (45..<55).contains(y) { return .nan }
            return (45..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40
        })
        XCTAssertNil(estimate { x, y in
            if x < 10 && y < 40 { return 0.37 }
            return (45..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40
        })
        XCTAssertNil(FoodDepthVolume.measure(width: 120, height: 100, fx: 0, fy: 100) { _, _ in 0.4 })
        XCTAssertNil(FoodDepthVolume.measure(width: 120, height: 100, fx: .nan, fy: 100) { _, _ in 0.4 })
    }

    /// Intersect calibrated camera rays with the actual curved surface of a 3D ellipsoid.
    /// The reference volume uses only its three known radii.
    private func fruitDepth(_ x: Int, _ y: Int, table: Double, radii: SIMD3<Double>) -> Double {
        let rayX = (Double(x) - 99.5) / 220, rayY = (Double(y) - 79.5) / 220
        let inverseZSquared = 1 / (radii.z * radii.z)
        let center = table - radii.z
        let a = pow(rayX / radii.x, 2) + pow(rayY / radii.y, 2) + inverseZSquared
        let b = center * inverseZSquared
        let c = center * center * inverseZSquared - 1
        let discriminant = b * b - a * c
        return discriminant < 0 ? table : (b - sqrt(discriminant)) / a
    }

    private func measurement(_ depth: (Int, Int) -> Double) -> FoodDepthMeasurement? {
        FoodDepthVolume.measure(width: 200, height: 160, fx: 220, fy: 220, depth: depth)
    }

    func testWholeFruitUsesCurvedUndersideAtDifferentDistancesAndShapes() throws {
        for radii in [SIMD3(0.034, 0.034, 0.034), SIMD3(0.038, 0.034, 0.027)] {
            let actualML = 4 * Double.pi * radii.x * radii.y * radii.z * 1e6 / 3
            for distance in [0.30, 0.40, 0.50] {
                let scan = try XCTUnwrap(measurement { x, y in
                    self.fruitDepth(x, y, table: distance, radii: radii)
                })
                XCTAssertEqual(try XCTUnwrap(scan.wholeFruitML), actualML, accuracy: actualML * 0.05)
                XCTAssertGreaterThan(scan.moundML, actualML * 1.20)
            }
        }
    }

    func testWholeFruitDeclinesFlatAndIncompleteSurfacesEvenWhenMoundIsUsable() throws {
        let sphere = SIMD3(0.034, 0.034, 0.034)
        let flatTop = try XCTUnwrap(measurement { x, y in
            hypot(Double(x) - 99.5, Double(y) - 79.5) >= 20 ? 0.4 : 0.34
        })
        XCTAssertNil(flatTop.wholeFruitML)
        let thinSlice = try XCTUnwrap(measurement { x, y in
            self.fruitDepth(x, y, table: 0.4, radii: SIMD3(0.035, 0.035, 0.009))
        })
        XCTAssertNil(thinSlice.wholeFruitML)
        let missingPixel = try XCTUnwrap(measurement { x, y in
            x == 100 && y == 80 ? .nan : self.fruitDepth(x, y, table: 0.4, radii: sphere)
        })
        XCTAssertNil(missingPixel.wholeFruitML)
        let hollowCenter = try XCTUnwrap(measurement { x, y in
            hypot(Double(x) - 99.5, Double(y) - 79.5) <= 2 ? 0.4 : self.fruitDepth(x, y, table: 0.4, radii: sphere)
        })
        XCTAssertNil(hollowCenter.wholeFruitML)
        let tiltedSupport = try XCTUnwrap(measurement { x, y in
            let rayX = (Double(x) - 99.5) / 220
            let base = 0.40 / (1 + 0.2 * rayX)
            return self.fruitDepth(x, y, table: 0.40, radii: sphere) + (base - 0.40)
        })
        XCTAssertNil(tiltedSupport.wholeFruitML)
    }

    func testOffCenterClippedAndSeparateObjectsAreNotCountedAsOnePortion() {
        XCTAssertNil(estimate { x, y in (15..<40).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40 })
        XCTAssertNil(estimate { x, y in (12..<70).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40 })
        XCTAssertNil(estimate { x, y in
            ((45..<75).contains(x) || (80..<98).contains(x)) && (40..<60).contains(y) ? 0.36 : 0.40
        })
    }
}

#if DEBUG
import SwiftUI

extension FoodDepthTests {
    private func sample(_ grams: Int, name: String = "Gulerod", isolated: Bool = true) -> MealPhotoEntry {
        .init(id: UUID(), food: .init(name: name, count: 1, isolatedOnFlatSurface: isolated,
                                      imagePortion: .init(grams: grams, count: 1)), product: nil)
    }

    func testPairedCaptureUsesSamePhotoWithoutContaminatingOtherArmOrReference() throws {
        let shot = [sample(125)]
        let trial = try XCTUnwrap(FoodDepthTrial(label: .init(), entries: shot, depth: .init(moundML: 100, wholeFruitML: nil)))
        XCTAssertEqual(trial.without.mass, 125)
        XCTAssertEqual(trial.with.mass, 105)
        XCTAssertEqual(trial.without.error(weighed: "101,5"), 23.5)
        XCTAssertEqual(trial.with.error(weighed: "101.5"), 3.5)
        XCTAssertTrue(trial.with.usesDepth)
        XCTAssertFalse(trial.without.usesDepth)
        XCTAssertEqual(shot[0].food?.imagePortion?.grams, 125)
        for text in ["0", "", "inf", "1e2", "10 ml", "-1", "8001"] {
            XCTAssertNil(trial.with.error(weighed: text))
        }
    }

    func testTrialHasNegativeControlsForMixedAndMissingDepth() throws {
        let single = [sample(125)]
        let mixed = single + [sample(75, name: "Agurk")]
        let depth = FoodDepthMeasurement(moundML: 100, wholeFruitML: nil)
        for pair in [(single, nil), (mixed, depth), ([sample(125, isolated: false)], depth)] as [([MealPhotoEntry], FoodDepthMeasurement?)] {
            let trial = try XCTUnwrap(FoodDepthTrial(label: .init(), entries: pair.0, depth: pair.1))
            XCTAssertEqual(trial.with.mass, pair.0.count > 1 ? 200 : 125)
            XCTAssertEqual(trial.without.mass, trial.with.mass)
            XCTAssertEqual(trial.without.carbs, trial.with.carbs)
            XCTAssertFalse(trial.with.usesDepth)
        }
        XCTAssertNil(FoodDepthTrial(label: .init(), entries: [], depth: depth))
        XCTAssertNil(FoodDepthTrial(label: .init(), entries: [single[0], single[0]], depth: depth))
    }

    func testTrialDoesNotChooseOnDisagreementOrSumUnresolvedPlate() throws {
        let depth = FoodDepthMeasurement(moundML: 100, wholeFruitML: nil)
        let trial = try XCTUnwrap(FoodDepthTrial(label: .init(), entries: [sample(250)], depth: depth))
        XCTAssertTrue(trial.with.conflict)
        XCTAssertEqual(trial.without.mass, 250)
        XCTAssertNil(trial.with.mass)
        XCTAssertNil(trial.with.carbs)
        XCTAssertNil(trial.with.error(weighed: "107"))
        let mixed = [sample(125), MealPhotoEntry(id: UUID(), food: .init(name: "ukendt ret", needsIdentityChoice: true), product: nil)]
        let notReady = try XCTUnwrap(FoodDepthTrial(label: .init(), entries: mixed, depth: depth))
        XCTAssertNil(notReady.with.mass)
        XCTAssertNil(notReady.without.carbs)
    }

    func testTrialOnlyAllowsExplicitTestHostWithCurrentV2ConsentAndNoVisibleReferenceWeight() throws {
        let host = "trial.example.org"
        let anonymous = try XCTUnwrap(MealAssistantRelay(host: host, pass: String(repeating: "a", count: 64)))
        let allowed = anonymous.usingAutomaticPhotos(true)
        XCTAssertTrue(FoodDepthTrial.canSend(allowed, current: allowed, testHost: host))
        XCTAssertFalse(FoodDepthTrial.canSend(anonymous, current: anonymous, testHost: host))
        XCTAssertFalse(FoodDepthTrial.canSend(allowed, current: anonymous, testHost: host))
        XCTAssertFalse(FoodDepthTrial.canSend(allowed, current: nil, testHost: host))
        XCTAssertFalse(FoodDepthTrial.canSend(allowed, current: allowed, testHost: nil))
        XCTAssertFalse(FoodDepthTrial.canSend(allowed, current: allowed, testHost: "example.org"))
        for label in [FoodLabelRead(hasProminentText: true), .init(scaleGrams: 92),
                      .init(preventAutomaticSharing: true), .init(sharingBlock: "Privat"), .init(ambiguous: true)] {
            XCTAssertFalse(FoodDepthTrial.canCompare(label))
            XCTAssertNil(FoodDepthTrial(label: label, entries: [sample(90)], depth: nil))
        }
    }

    func testStillDepthDiagnosticReportsOnlyTheFirstFailedGeometryCheck() {
        func check(_ expected: FoodDepthIssue, fx: Double = 100, depth: (Int, Int) -> Double,
                   file: StaticString = #filePath, line: UInt = #line) {
            var issues: [FoodDepthIssue] = []
            let value = FoodDepthVolume.measure(width: 120, height: 100, fx: fx, fy: 100,
                                                onRejection: { issues.append($0) }, depth: depth)
            XCTAssertNil(value, file: file, line: line)
            XCTAssertEqual(issues, [expected], file: file, line: line)
            #if DEBUG
            XCTAssertFalse(expected.message.isEmpty, file: file, line: line)
            #endif
        }
        check(.calibration, fx: 0) { _, _ in .nan }
        check(.coverage) { _, _ in .nan }
        check(.distance) { _, _ in 0.75 }
        check(.angle) { x, _ in 0.4 / (1 + 0.4 * (Double(x) - 59.5) / 100) }
        check(.height) { x, y in x == 60 && y == 50 ? 0.20 : 0.40 }
        check(.centerHoles) { x, y in
            (55..<65).contains(x) && (45..<55).contains(y) ? .nan : 0.40
        }
        check(.rim) { x, y in x < 10 && y < 40 ? 0.37 : 0.40 }
        check(.behind) { x, y in (45..<75).contains(x) && (40..<60).contains(y) ? 0.42 : 0.40 }
        check(.tooSmall) { _, _ in 0.40 }
        check(.tooLarge) { x, y in (20..<100).contains(x) && (15..<85).contains(y) ? 0.38 : 0.40 }
        check(.offCenter) { x, y in (20..<40).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40 }
        check(.edge) { x, y in (12..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40 }
        check(.disconnected) { x, y in
            if (80..<88).contains(x) && (20..<30).contains(y) { return 0.37 }
            return (45..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40
        }
        check(.volume) { x, y in (30..<90).contains(x) && (30..<70).contains(y) ? 0.30 : 0.40 }
    }

    func testStillDepthSuccessAfterRejectionLeavesNoIssueAndPreservesVolume() throws {
        var issues: [FoodDepthIssue] = []
        let rejected = FoodDepthVolume.measure(width: 120, height: 100, fx: 100, fy: 100,
                                               onRejection: { issues.append($0) }) { _, _ in .nan }
        XCTAssertNil(rejected)
        XCTAssertEqual(issues, [.coverage])
        issues.removeAll()
        let measured = FoodDepthVolume.measure(width: 120, height: 100, fx: 100, fy: 100,
                                              onRejection: { issues.append($0) }) { x, y in
            (45..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40
        }
        XCTAssertEqual(try XCTUnwrap(measured?.moundML), 346.88, accuracy: 0.01)
        XCTAssertTrue(issues.isEmpty)
    }

    // Real adapter and relay output with an isolated model stub. Only random
    // IDs are normalized. test-depth-trial.mjs checks these bytes for drift.
    private func wire(_ key: String) throws -> Data {
        let cases = [
            "single": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Gulerod","visibleGrams":125,"pieces":1,"partial":false,"uncertain":false,"carbsPer100g":7}}],"isolated":true,"depthScene":"single"}"#,
            "mound": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogte ris","visibleGrams":175,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":28}}],"isolated":false,"depthScene":"mound"}"#,
            "pasta": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogt pasta","visibleGrams":155,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":25}}],"isolated":false,"depthScene":"mound"}"#,
            "mixed": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogte ris","visibleGrams":175,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":28}},{"id":"10000000-0000-4000-8000-000000000001","food":{"name":"Gulerod","visibleGrams":125,"pieces":1,"partial":false,"uncertain":false,"carbsPer100g":7}}],"isolated":false,"depthScene":"mixed"}"#,
            "vessel": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogte ris","visibleGrams":175,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":28}}],"isolated":false,"depthScene":"vessel"}"#,
            "obstructed": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogte ris","visibleGrams":175,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":28}}],"isolated":false,"depthScene":"obstructed"}"#,
            "unknown": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogte ris","visibleGrams":175,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":28}}],"isolated":false,"depthScene":"unknown"}"#,
            "conflict": #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"Kogte ris","visibleGrams":175,"pieces":null,"partial":false,"uncertain":false,"carbsPer100g":28}}],"isolated":false,"depthScene":"unknown"}"#,
        ]
        return Data(try XCTUnwrap(cases[key]).utf8)
    }

    private func observed(_ key: String, ml: Double = 200) throws -> FoodDepthTrial {
        let data = try wire(key)
        return try XCTUnwrap(FoodDepthTrial(label: .init(), reply: data, depth: .init(moundML: ml, wholeFruitML: nil)))
    }

    func testCookedPortionFromSameSyntheticDepthMapAndWireReplyRejectsRaisedSupport() throws {
        // The 12 mm layer alone can be mistaken for hundreds of mL of food.
        func capture(raised: Bool, check: Bool, issue: inout FoodDepthIssue?) -> FoodDepthMeasurement? {
            FoodDepthVolume.measure(width: 120, height: 100, fx: 100, fy: 100, checkSupport: check,
                                    onRejection: { issue = $0 }) { x, y in
                let base = raised && (30..<90).contains(x) && (25..<75).contains(y) ? 0.388 : 0.4
                return (45..<75).contains(x) && (40..<60).contains(y) ? base - 0.03 : base
            }
        }
        var issue: FoodDepthIssue?
        let before = try XCTUnwrap(capture(raised: true, check: false, issue: &issue))
        XCTAssertGreaterThan(before.moundML, 700)
        let refused = capture(raised: true, check: true, issue: &issue)
        XCTAssertNil(refused)
        XCTAssertEqual(issue, .sensitiveBase)
        let data = try wire("mound")
        let safe = try XCTUnwrap(FoodDepthTrial(label: .init(), reply: data, depth: refused, issue: issue?.message))
        XCTAssertEqual(safe.without.mass, 175)
        XCTAssertNil(safe.lidar)
        XCTAssertFalse(safe.with.usesDepth)
        issue = nil
        let actual = try XCTUnwrap(capture(raised: false, check: true, issue: &issue))
        XCTAssertNil(issue)
        XCTAssertEqual(actual.moundML, 266.94, accuracy: 0.01)
        let trial = try XCTUnwrap(FoodDepthTrial(label: .init(), reply: data, depth: actual))
        XCTAssertEqual(trial.without.mass, 175)
        XCTAssertEqual(trial.lidar?.mass, 195)
        XCTAssertEqual(trial.with.mass, 195)
        XCTAssertTrue(trial.with.usesDepth)
        let plate = try XCTUnwrap(FoodDepthTrial(label: .init(), reply: wire("mixed"), depth: actual))
        XCTAssertNil(plate.lidar)
        XCTAssertFalse(plate.with.usesDepth)
    }

    func testRealV2CookedMoundsDoNotChangeProductionIsolationOrUseGenericWeight() throws {
        for (key, ai, depth, per100) in [("mound", 175.0, 145.0, 28.5), ("pasta", 155.0, 120.0, 26.9)] {
            let entries = try MealAssistantRelay.recognition(wire(key)).entries
            XCTAssertFalse(try XCTUnwrap(entries.first?.food).isolatedOnFlatSurface)
            let normal = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: entries,
                                                  depth: .init(moundML: 200, wholeFruitML: nil))
            XCTAssertEqual(normal.lines.first?.part?.quantity, ai)
            XCTAssertNotEqual(normal.lines.first?.part?.source, .depth)
            var inconsistent = try XCTUnwrap(entries.first?.food)
            inconsistent.isolatedOnFlatSurface = true
            let guarded = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: [
                .init(id: UUID(), food: inconsistent, product: nil)
            ], depth: .init(moundML: 200, wholeFruitML: nil))
            XCTAssertEqual(guarded.lines.first?.part?.quantity, ai)
            XCTAssertNotEqual(guarded.lines.first?.part?.source, .depth)
            let trial = try observed(key)
            XCTAssertEqual(trial.without.mass, ai)
            XCTAssertEqual(trial.without.carbs, ai * per100 / 100)
            XCTAssertEqual(trial.lidar?.mass, depth)
            XCTAssertEqual(trial.with.mass, depth)
            XCTAssertEqual(trial.with.carbs, depth * per100 / 100)
            XCTAssertTrue(trial.with.usesDepth)
        }
        let intact = try observed("single", ml: 100)
        XCTAssertEqual(intact.with.mass, 105)
        XCTAssertEqual(intact.without.mass, 125)
    }

    func testSameExposureCombinedResultIsFixedBeforeAnyWeighing() throws {
        let trial = try observed("mound")
        let ref = trial.compare(weight: "150,0", knownCarbs: "")
        XCTAssertEqual(ref.mass, 150)
        XCTAssertEqual(ref.carbs, 42.75)
        XCTAssertTrue(ref.derived)
        let ai = trial.without.differences(from: ref)
        XCTAssertEqual(ai.food, 25)
        XCTAssertEqual(ai.carbs, 7.125)
        let depth = try XCTUnwrap(trial.lidar).differences(from: ref)
        XCTAssertEqual(depth.food, -5)
        XCTAssertEqual(try XCTUnwrap(depth.carbs), -1.425, accuracy: 1e-8)
        let weighed = trial.compare(weight: "151", knownCarbs: "38,5")
        XCTAssertFalse(weighed.derived)
        XCTAssertEqual(weighed.carbs, 38.5)
        XCTAssertEqual(trial.with.differences(from: weighed).food, -6)
        XCTAssertEqual(trial.without.mass, 175)
        XCTAssertEqual(trial.with.mass, 145)
        XCTAssertEqual(trial.compare(weight: "151", knownCarbs: "0").carbs, 0)
        for invalid in ["NaN", "1e2", "200", "-1", "3 ml"] {
            XCTAssertNil(trial.compare(weight: "150", knownCarbs: invalid).carbs)
        }
        XCTAssertNil(trial.compare(weight: "", knownCarbs: "20").carbs)
    }

    func testNegativeTrialScenesDoNotInventLiDAROrCarbohydrateTruthForAMixedPlate() throws {
        for key in ["mixed", "obstructed", "vessel", "unknown", "conflict"] {
            let trial = try observed(key)
            XCTAssertNil(trial.lidar)
            XCTAssertFalse(trial.with.usesDepth)
            XCTAssertEqual(trial.without.mass, trial.with.mass)
            XCTAssertFalse(trial.reason.isEmpty)
        }
        let plate = try observed("mixed")
        XCTAssertEqual(plate.without.mass, 300)
        XCTAssertEqual(plate.without.carbs, 57.625)
        XCTAssertNil(plate.compare(weight: "225", knownCarbs: "").carbs)
        let delta = plate.without.differences(from: plate.compare(weight: "225", knownCarbs: "39"))
        XCTAssertEqual(delta.food, 75)
        XCTAssertEqual(delta.carbs, 18.625)
    }

    func testTrialRetainsBothEstimatesOnConflictAndNeverInventsMissingAI() throws {
        let conflict = try observed("mound", ml: 75)
        XCTAssertEqual(conflict.without.mass, 175)
        XCTAssertEqual(conflict.lidar?.mass, 55)
        XCTAssertTrue(conflict.with.conflict)
        XCTAssertFalse(conflict.with.usesDepth)
        XCTAssertNil(conflict.with.mass)
        let noAI = MealPhotoEntry(id: UUID(), food: .init(name: "Kogte ris"), product: nil)
        let depth = FoodDepthMeasurement(moundML: 200, wholeFruitML: nil)
        let missing = try XCTUnwrap(FoodDepthTrial(label: .init(), entries: [noAI], depth: depth, scene: .mound))
        XCTAssertNil(missing.without.mass)
        XCTAssertNil(missing.with.mass)
        XCTAssertEqual(missing.lidar?.mass, 145)
        for name in ["Gulerod", "Ris, rå", "Pasta med sovs", "Ris", "Havregryn"] {
            let item = MealPhotoEntry(id: UUID(), food: .init(name: name, imagePortion: .init(grams: 125, count: nil)), product: nil)
            let trial = try XCTUnwrap(FoodDepthTrial(label: .init(), entries: [item], depth: depth, scene: .mound))
            XCTAssertNil(trial.lidar, name)
        }
    }

    func testDepthQualityFromThisFrameAndMissingServerEvidenceBothBlockDepth() throws {
        let data = try wire("mound")
        let refused = try XCTUnwrap(FoodDepthTrial(label: .init(), reply: data, depth: nil, issue: FoodDepthIssue.rim.message))
        XCTAssertEqual(refused.reason, FoodDepthIssue.rim.message)
        XCTAssertNil(refused.lidar)
        XCTAssertEqual(refused.without.mass, 175)
        for ml in [Double.nan, .infinity, -1, 0, 14, 1501] {
            XCTAssertNil(try observed("mound", ml: ml).lidar)
        }
        let generic = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "depthScene", with: "other")
        let old = try XCTUnwrap(FoodDepthTrial(label: .init(), reply: Data(generic.utf8),
                                               depth: .init(moundML: 200, wholeFruitML: nil)))
        XCTAssertNil(old.lidar)
        XCTAssertEqual(old.without.mass, 175)
    }


    @MainActor func testDepthTrialLayoutUsesIsolatedFixtures() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let prior = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; prior?.makeKey() }
        for (size, width, height, mode) in [(DynamicTypeSize.large, 440, 956, "normal"),
                                             (.accessibility3, 320, 680, "stor"),
                                             (.large, 440, 956, "blandet"),
                                             (.large, 440, 956, "uenig")] {
            let trial = try observed(mode == "blandet" ? "mixed" : "mound", ml: mode == "uenig" ? 75 : 200)
            let screen = FoodDepthTrialResult(result: trial, retry: { XCTFail() }, close: { XCTFail() },
                                               reference: mode == "blandet" ? "225" : "150")
            let host = UIHostingController(rootView: screen.environment(\.dynamicTypeSize, size)
                .environment(\.locale, Locale(identifier: "da_DK")))
            host.overrideUserInterfaceStyle = .dark
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(nanoseconds: 300_000_000)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Dybdeproeve-" + mode
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
#endif
