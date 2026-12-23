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
