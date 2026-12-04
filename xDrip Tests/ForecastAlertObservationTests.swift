import XCTest
@testable import xdrip

final class ForecastAlertObservationTests: XCTestCase {
    let base = Date(timeIntervalSince1970: 1_798_500_000)
    func minute(_ n: Double) -> Date { base.addingTimeInterval(n * 60) }

    private func points(_ values: [Double], reference: Date) -> [GlucoseForecastPoint] {
        values.enumerated().map { .init(date: reference.addingTimeInterval(Double($0.offset) * 300), glucoseMgdl: $0.element) }
    }

    private func record(reference: Date, current: Double, at: Date) -> ForecastAlertObservation {
        .init(recordType: .alertObservation, appBuild: "synthetic", readingID: "reading", sensorID: "sensor",
              reference: reference, decisionAt: at, at: at, currentMgdl: current, highLimitMgdl: 180)
    }

    private func outcome(_ values: [Double], at reference: Date, earlier: Double, preceding: Double? = nil,
                         slope: Double = 1, revision: Int = 0,
                         treatments: [TherapyTreatment] = []) -> GlucoseForecastSafetyOutcome {
        var samples = [GlucoseForecastSample(date: reference.addingTimeInterval(-300), glucoseMgdl: earlier, sensorID: "sensor")]
        if let preceding {
            samples.append(.init(date: reference.addingTimeInterval(-60), glucoseMgdl: preceding, sensorID: "sensor"))
        }
        samples.append(.init(date: reference, glucoseMgdl: values[0], sensorID: "sensor"))
        return .init(result: .init(points: points(values, reference: reference),
                                   referenceDate: reference, reason: nil, referenceSensorID: "sensor"),
                     referenceGlucoseMgdl: values[0], activeInsulinUnits: 1.5, slope15MgdlPerMinute: slope,
                     observationSamples: samples, observationSourceSignature: "source", observationTreatmentRevision: revision,
                     observationTreatments: treatments)
    }

    func testFirstRealCrossingHandlesTouchesAlreadyOutsideAndIrregularDecisionTime() throws {
        let grid = points([155, 180, 155, 170, 190, 160, 150], reference: base)
        let cross = ForecastAlertCrossing.first(in: grid, from: minute(2.5), through: minute(28), threshold: 180, direction: .high)
        XCTAssertEqual(try XCTUnwrap(cross), minute(17.5))
        XCTAssertNil(ForecastAlertCrossing.first(in: grid, from: base, through: minute(15), threshold: 180, direction: .high))
        XCTAssertNil(ForecastAlertCrossing.first(in: grid, from: minute(20), through: minute(28), threshold: 180, direction: .high))
        let low = points([80, 72, 65], reference: base)
        XCTAssertEqual(ForecastAlertCrossing.first(in: low, from: minute(5), through: minute(10), threshold: 72, direction: .low), minute(5))
        XCTAssertNil(ForecastAlertCrossing.first(in: low, from: minute(5), through: minute(11), threshold: 70, direction: .low))
    }

    func testDecisionAgeCoverageNoUnseenFutureInterpolationAndSlowMeal() throws {
        let foods = [TherapyTreatment(date: minute(-210), amount: 40, isIOB: false, carbohydrateDurationMinutes: 300),
                     TherapyTreatment(date: minute(-10), amount: 2, isIOB: true),
                     TherapyTreatment(date: minute(15), amount: 15, isIOB: false)]
        let forecast = outcome([160,165,170,174,177,179,180,185,190,195,200,205,210],
                               at: base, earlier: 155, treatments: foods)
        var row = record(reference: base, current: 160, at: minute(3))
        _ = row.evaluate(outcome: forecast, prior: [])
        let windows = try XCTUnwrap(row.windows)
        XCTAssertEqual(windows.map(\.covered), [true, true, false])
        XCTAssertEqual(windows[0].high, minute(30))
        XCTAssertEqual(windows[2].high, minute(30), "Partial coverage still contains this known crossing")
        XCTAssertEqual(row.slowMeal2To5h, true)
        XCTAssertEqual(row.lastFood, foods[0].date)
        XCTAssertEqual(row.lastBolus, foods[1].date)
        row = record(reference: base, current: 160, at: minute(7))
        _ = row.evaluate(outcome: forecast, prior: [])
        XCTAssertTrue(try XCTUnwrap(row.windows).allSatisfy { !$0.covered })
        XCTAssertNotNil(row.reason)
    }

    func testResidualSignalBothDirectionsAndReversalOrLaterTreatmentInvalidates() throws {
        for rising in [true, false] {
            let previousLevel = rising ? 153.0 : 99.0
            let current = rising ? 170.0 : 82.0
            let older = rising ? 166.0 : 89.0
            let slope = rising ? 1.0 : -1.0
            let previous = outcome(Array(repeating: previousLevel, count: 13), at: base, earlier: previousLevel)
            var initial = record(reference: base, current: previousLevel, at: minute(1))
            let frozen = try XCTUnwrap(initial.evaluate(outcome: previous, prior: []))
            func measure(_ revision: Int = 0, preceding: Double? = nil) -> ForecastAlertObservation {
                var row = record(reference: minute(15), current: current, at: minute(16))
                let forecast = outcome(Array(repeating: current, count: 13), at: minute(15),
                                       earlier: older, preceding: preceding, slope: slope, revision: revision)
                _ = row.evaluate(outcome: forecast, prior: [frozen])
                return row
            }
            let confirmed = measure()
            let window = try XCTUnwrap(confirmed.windows?.first)
            XCTAssertTrue(window.residualAvailable)
            XCTAssertNil(rising ? window.high : window.low)
            XCTAssertNotNil(rising ? window.residualHigh : window.residualLow)
            XCTAssertEqual(confirmed.residualReference, base)
            XCTAssertEqual(measure(0, preceding: current + slope).appliedResidualMgdl, 0)
            XCTAssertNil(measure(1).appliedResidualMgdl)
            let tooLate = ForecastAlertObservation.Prior(sensor: frozen.sensor, source: frozen.source,
                treatmentRevision: 0, decidedAt: minute(12), points: frozen.points)
            var late = record(reference: minute(15), current: current, at: minute(16))
            _ = late.evaluate(outcome: outcome(Array(repeating: current, count: 13), at: minute(15),
                                              earlier: older, slope: slope), prior: [tooLate])
            XCTAssertNil(late.residualReference)
        }
    }

    @MainActor
    func testCombinedExportIncludesObservedOpportunitiesAndActualsWhenHomeWasClosed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
                                       persistentStoreURL: dir.appendingPathComponent("synthetic.sqlite"))
        defer { try? core.disconnectPersistentStoresForTesting() }
        let context = core.mainManagedObjectContext
        let sensor = Sensor(startDate: minute(-60), nsManagedObjectContext: context)
        sensor.id = "sensor"
        let reading = BgReading(timeStamp: minute(17), sensor: sensor, calibration: nil, rawData: 1,
                                deviceName: "Synthetic alert outcome", nsManagedObjectContext: context)
        reading.id = "actual"
        reading.calculatedValue = 146.5
        XCTAssertTrue(core.saveChangesSynchronously())
        let now = minute(30)
        let log = GlucoseForecastLog(directory: dir.appendingPathComponent("journal"), clock: { now })
        log.observeAlert(readingID: "saved", sensorID: sensor.id, reference: base, currentMgdl: 120,
                         at: minute(1), highLimitMgdl: 180, outcome: nil)
        let bundle = try log.exportEvaluationForTesting(coreDataManager: core, to: dir.appendingPathComponent("evaluation"))
        XCTAssertEqual(bundle.urls.map(\.lastPathComponent), ["forecast.csv", "actual-glucose.csv", "coverage.txt", "alert-observations.jsonl"])
        let actual = try String(contentsOf: bundle.urls[1], encoding: .utf8)
        XCTAssertTrue(actual.contains("146.5,sensor:sensor,sensor"))
        XCTAssertEqual(try String(contentsOf: bundle.urls[0], encoding: .utf8).split(whereSeparator: \.isNewline).count, 1)
        let row = try GlucoseForecastLogSnapshot.decoder().decode(ForecastAlertObservation.self, from: Data(contentsOf: bundle.urls[3]))
        XCTAssertEqual(row.reason, "missingOutcome")
        XCTAssertTrue(try XCTUnwrap(row.windows).allSatisfy { !$0.covered })
        XCTAssertFalse(context.hasChanges)
    }

    func testJournalDeduplicatesAcrossRestartRetainsRetryTimeAndLeavesForecastCSVAlone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = dir.appendingPathComponent("private-log", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let reference = base, at = minute(1)
        let result = outcome(Array(repeating: 120, count: 13), at: reference, earlier: 119)
        for _ in 0..<2 {
            let log = GlucoseForecastLog(directory: data, clock: { at })
            log.observeAlert(readingID: "same", sensorID: "sensor", reference: reference, currentMgdl: 120,
                             at: at, highLimitMgdl: 180, outcome: result)
            log.alertStage(readingID: "same", sensorID: "sensor", reference: reference, direction: .high,
                           stage: .skipped, reason: "activeInsulinNoPositivePenSuggestion", decisionAt: at, at: at)
            let retry = minute(2)
            log.observeAlert(readingID: "same", sensorID: "sensor", reference: reference, currentMgdl: 120,
                             at: retry, highLimitMgdl: 180, outcome: result)
            log.alertStage(readingID: "same", sensorID: "sensor", reference: reference, direction: .low,
                           stage: .requested, decisionAt: retry, at: minute(2.1))
            log.waitUntilIdle()
        }
        let files = try FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        XCTAssertTrue(file.lastPathComponent.hasSuffix(".alerts.jsonl"))
        let decoder = GlucoseForecastLogSnapshot.decoder()
        let rows = try Data(contentsOf: file).split(separator: 10).map {
            try decoder.decode(ForecastAlertObservation.self, from: Data($0))
        }
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.filter { $0.recordType == .alertObservation }.count, 2)
        XCTAssertEqual(rows.last?.at, minute(2.1))
        let csv = dir.appendingPathComponent("only-home.csv")
        let log = GlucoseForecastLog(directory: data, clock: { at })
        try log.exportCSVForTesting(to: csv)
        XCTAssertEqual(try String(contentsOf: csv, encoding: .utf8).split(whereSeparator: \.isNewline).count, 1)
        let later = at.addingTimeInterval(Double(GlucoseForecastLog.retentionDays + 2) * 86400)
        let afterRetention = GlucoseForecastLog(directory: data, clock: { later })
        try afterRetention.exportCSVForTesting(to: dir.appendingPathComponent("after-expiry.csv"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
