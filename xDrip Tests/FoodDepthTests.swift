import XCTest
@testable import xdrip

final class FoodDepthTests: XCTestCase {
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
        FoodDepthVolume.estimate(width: 120, height: 100, fx: 100, fy: 100, depth: depth)
    }

    func testSingleCenteredObjectUsesMetricDepthAndCalibration() throws {
        // 30 × 20 pixels between 36 and 40 cm. V = pixels × (z2³ − z1³)/(3 fx fy).
        let value = try XCTUnwrap(estimate { x, y in
            (45..<75).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40
        })
        XCTAssertEqual(value, 346.88, accuracy: 0.01)
        let halfResolution = FoodDepthVolume.estimate(width: 60, height: 50, fx: 50, fy: 50) { x, y in
            (22..<37).contains(x) && (20..<30).contains(y) ? 0.36 : 0.40
        }
        XCTAssertEqual(try XCTUnwrap(halfResolution), value, accuracy: 0.01)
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
        XCTAssertNil(FoodDepthVolume.estimate(width: 120, height: 100, fx: 0, fy: 100) { _, _ in 0.4 })
        XCTAssertNil(FoodDepthVolume.estimate(width: 120, height: 100, fx: .nan, fy: 100) { _, _ in 0.4 })
    }

    func testOffCenterClippedAndSeparateObjectsAreNotCountedAsOnePortion() {
        XCTAssertNil(estimate { x, y in (15..<40).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40 })
        XCTAssertNil(estimate { x, y in (12..<70).contains(x) && (40..<60).contains(y) ? 0.36 : 0.40 })
        XCTAssertNil(estimate { x, y in
            ((45..<75).contains(x) || (80..<98).contains(x)) && (40..<60).contains(y) ? 0.36 : 0.40
        })
    }
}
