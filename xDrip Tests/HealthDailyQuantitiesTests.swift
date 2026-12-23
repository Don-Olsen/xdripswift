import HealthKit
import XCTest
@testable import xdrip

final class HealthDailyQuantitiesTests: XCTestCase {
    private let locale = Locale(identifier: "da_DK")

    private func metric(_ identifier: HKQuantityTypeIdentifier, isMgDl: Bool = false) throws -> HealthDailyQuantities.Metric {
        try XCTUnwrap(HealthDailyQuantities.catalog(isMgDl: isMgDl).first { $0.identifier == identifier })
    }

    func testReadSetContainsOnlyUniqueCompatibleQuantitiesWithCorrectAggregation() {
        let types = HealthDailyQuantities.readTypes
        XCTAssertFalse(types.contains(HKQuantityType(.insulinDelivery)))
        XCTAssertTrue(types.allSatisfy { $0 is HKQuantityType })
        for isMgDl in [false, true] {
            let metrics = HealthDailyQuantities.catalog(isMgDl: isMgDl)
            XCTAssertEqual(metrics.count, types.count)
            XCTAssertEqual(Set(metrics.map { $0.identifier.rawValue }).count, types.count)
            for metric in metrics {
                let type = HKQuantityType(metric.identifier)
                XCTAssertTrue(types.contains(type))
                XCTAssertTrue(type.is(compatibleWith: metric.unit), type.identifier)
                XCTAssertEqual(type.aggregationStyle == .cumulative, metric.summary == .total, type.identifier)
            }
        }
    }

    func testUnknownAndIncompatibleReadingsAreOmittedButZeroIsPreserved() throws {
        let metric = try metric(.stepCount)
        XCTAssertNil(metric.row(nil))
        XCTAssertNil(metric.row(HKQuantity(unit: .meter(), doubleValue: 20)))
        XCTAssertEqual(metric.row(HKQuantity(unit: .count(), doubleValue: 0), locale: locale)?.value, "0")
    }

    func testGlucoseUsesAppUnitAndOriginalQuantityInEitherDisplayMode() throws {
        let quantity = HKQuantity(unit: .gramUnit(with: .milli).unitDivided(by: .literUnit(with: .deci)), doubleValue: 99)
        let mmol = try XCTUnwrap(metric(.bloodGlucose).row(quantity, locale: locale))
        let mgdl = try XCTUnwrap(metric(.bloodGlucose, isMgDl: true).row(quantity, locale: locale))
        XCTAssertEqual(mmol.value, "5,5 mmol/L")
        XCTAssertEqual(mgdl.value, "99 mg/dL")
        XCTAssertEqual(mmol.id, mgdl.id)
        XCTAssertTrue(mmol.title.contains("gns."))
    }

    func testDescriptiveUnitsAndLabelsForMeansLatestAndTotals() throws {
        let oxygen = try metric(.oxygenSaturation)
        XCTAssertEqual(oxygen.row(HKQuantity(unit: .percent(), doubleValue: 0.975), locale: locale)?.value, "97,5 %")
        XCTAssertEqual(oxygen.summary.option, .discreteAverage)
        let weight = try metric(.bodyMass)
        let row = try XCTUnwrap(weight.row(HKQuantity(unit: .gram(), doubleValue: 72300), locale: locale))
        XCTAssertEqual(row.value, "72,3 kg")
        XCTAssertTrue(row.title.contains("seneste"))
        XCTAssertEqual(weight.summary.option, .mostRecent)
        let distance = try metric(.distanceWalkingRunning)
        XCTAssertEqual(distance.row(HKQuantity(unit: .meter(), doubleValue: 1250), locale: locale)?.value, "1,25 km")
        XCTAssertEqual(distance.summary.option, .cumulativeSum)
        let walkingSpeed = try metric(.walkingSpeed)
        let speed = HKQuantity(unit: HKUnit.meter().unitDivided(by: .second()), doubleValue: 1)
        XCTAssertEqual(walkingSpeed.row(speed, locale: locale)?.value, "3,6 km/t")
        XCTAssertEqual(try metric(.dietaryCarbohydrates).summary.option, .cumulativeSum)
    }

    func testIncrementalRefreshReadsOnlyChangesAndPreservesCatalogueOrder() async throws {
        let steps = try metric(.stepCount)
        let distance = try metric(.distanceWalkingRunning)
        let water = try metric(.dietaryWater)
        let metrics = [steps, distance, water]
        let prior = try metrics.reversed().map { item in
            try XCTUnwrap(item.row(HKQuantity(unit: item.unit, doubleValue: 5)))
        }
        var queries = [String]()
        let result = try await HealthDailyQuantities.refresh(metrics: metrics,
            changes: [distance.identifier.rawValue, "outside-catalogue"], prior: prior) { type, summary in
            queries.append(type.identifier)
            XCTAssertEqual(summary, .total)
            return HKQuantity(unit: distance.unit, doubleValue: 8)
        }
        XCTAssertEqual(queries, [distance.identifier.rawValue])
        XCTAssertFalse(result.partial)
        XCTAssertEqual(result.rows.map(\.id), metrics.map { $0.identifier.rawValue })
        XCTAssertEqual(result.rows.map(\.value), [prior[2].value, "8 km", prior[0].value])
        let cached = try await HealthDailyQuantities.refresh(metrics: metrics, changes: [], prior: prior) { _, _ in
            XCTFail("No changed types")
            return nil
        }
        XCTAssertEqual(cached.rows.map(\.value), prior.reversed().map(\.value))
        XCTAssertFalse(cached.partial)
    }

    func testChangingFieldDisappearsOnDenialNoDataOrEmptyResultWithoutPartialFailure() async throws {
        let steps = try metric(.stepCount)
        let prior = try XCTUnwrap(steps.row(HKQuantity(unit: .count(), doubleValue: 15)))
        let errors: [HKError.Code?] = [.errorNoData, .errorAuthorizationDenied, .errorAuthorizationNotDetermined, nil]
        for code in errors {
            let result = try await HealthDailyQuantities.refresh(metrics: [steps],
                changes: [prior.id], prior: [prior]) { _, _ in
                if let code { throw NSError(domain: HKErrorDomain, code: code.rawValue) }
                return nil
            }
            XCTAssertTrue(result.rows.isEmpty)
            XCTAssertFalse(result.partial)
        }
    }

    func testFullRefreshIsolatesUnexpectedErrorsAndDropsAllStaleRows() async throws {
        let metrics = try [metric(.stepCount), metric(.distanceWalkingRunning), metric(.dietaryWater)]
        let prior = try metrics.map { item in
            try XCTUnwrap(item.row(HKQuantity(unit: item.unit, doubleValue: 10)))
        }
        var count = 0
        let result = try await HealthDailyQuantities.refresh(metrics: metrics, changes: nil, prior: prior) { type, _ in
            count += 1
            if type.identifier == prior[0].id { throw CocoaError(.fileReadUnknown) }
            if type.identifier == prior[1].id { return nil }
            return HKQuantity(unit: .literUnit(with: .milli), doubleValue: 250)
        }
        XCTAssertEqual(count, 3)
        XCTAssertTrue(result.partial)
        XCTAssertEqual(result.rows.map(\.id), [prior[2].id])
        XCTAssertEqual(result.rows.first?.value, "250 ml")
    }

    func testCancellationNeverPublishesAnIncompleteRefresh() async throws {
        let metrics = try [metric(.stepCount), metric(.dietaryWater)]
        var count = 0
        do {
            _ = try await HealthDailyQuantities.refresh(metrics: metrics, changes: nil, prior: []) { _, _ in
                count += 1
                throw CancellationError()
            }
            XCTFail("Cancellation must propagate")
        } catch is CancellationError {
            XCTAssertEqual(count, 1)
        }
    }
}
