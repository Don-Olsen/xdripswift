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

    private var acceptedModel: ForecastAlertMLModel {
        .init(id: "synthetic-model", version: "3/engine/features", trainedAt: minute(-1500),
              generation: 1, availableSince: minute(-60))
    }

    private func frozenOutcome(at reference: Date, current: Double = 120) -> GlucoseForecastSafetyOutcome {
        var frozen = outcome(Array(repeating: current, count: 13), at: reference, earlier: 119)
        frozen.observationMLInput = .init(glucose: frozen.observationSamples, treatments: [], settings: .init(),
            sensitivityMgdlPerUnit: 45, carbohydrateRatioGramsPerUnit: 10, horizonMinutes: 60, now: reference)
        frozen.observationMLInputsAreCurrent = { true }
        return frozen
    }

    private func observations(in folder: URL) throws -> [ForecastAlertObservation] {
        let decoder = GlucoseForecastLogSnapshot.decoder()
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".alerts.jsonl") }.flatMap { url in
                try Data(contentsOf: url).split(separator: 10).map {
                    try decoder.decode(ForecastAlertObservation.self, from: Data($0))
                }
            }
    }

    func testRawModelInterpolatedCrossingAndCoverageUseActualFinishTime() throws {
        var observation = record(reference: base, current: 120, at: minute(1))
        _ = observation.evaluate(outcome: frozenOutcome(at: base), prior: [])
        // Model is below 180 through +45 and reaches it at +46.666..., inside
        // an interval ending +47 from the sensor (+45 from infer completion).
        let raw = points([120,120,120,120,120,120,120,120,120,178,184,190,196], reference: base)
        let model = observation.personalModelObservation(model: acceptedModel, at: minute(2), points: raw)
        XCTAssertEqual(model.decisionAt, minute(1))
        XCTAssertEqual(model.at, minute(2))
        XCTAssertEqual(model.mlModelID, acceptedModel.id)
        XCTAssertEqual(model.mlReferenceHorizonMgdl, [120, 178, 196])
        let windows = try XCTUnwrap(model.windows)
        XCTAssertEqual(windows.map(\.covered), [true, true, false])
        XCTAssertNil(windows[0].high)
        XCTAssertEqual(try XCTUnwrap(windows[1].high).timeIntervalSince(base), 2800, accuracy: 0.001)
        XCTAssertEqual(windows[1].high, windows[2].high)
        XCTAssertEqual(observation.personalModelObservation(model: acceptedModel, at: minute(7), points: raw).reason,
                       "staleAtMLDecision")
        let empty = observation.personalModelObservation(model: acceptedModel, at: minute(2), unavailable: "missingModel")
        XCTAssertTrue(try XCTUnwrap(empty.windows).allSatisfy { !$0.covered && $0.high == nil })
        XCTAssertNotEqual(empty.deduplicationKey, model.deduplicationKey)
    }

    func testSlowPersonalModelLeavesJournalAndNewAlarmStagesAvailable() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let started = DispatchSemaphore(value: 0), finish = DispatchSemaphore(value: 0)
        let model = acceptedModel, now = minute(2)
        let provider = GlucoseForecastLog.AlertMLProvider(model: { model }, infer: { _, engine, _ in
            started.signal()
            _ = finish.wait(timeout: .now() + 10)
            return .init(points: engine.points, band: [], modelID: "synthetic-model")
        })
        let log = GlucoseForecastLog(directory: folder, clock: { now.addingTimeInterval(0.5) }, alertML: provider)
        func submit(_ id: String, _ date: Date) {
            log.observeAlert(readingID: id, sensorID: "sensor", reference: date, currentMgdl: 120,
                             at: now, highLimitMgdl: 180, outcome: frozenOutcome(at: date))
        }
        submit("first", base)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let later = now.addingTimeInterval(0.1)
        log.observeAlert(readingID: "corrected", sensorID: "sensor", reference: base, currentMgdl: 121,
                         at: later, highLimitMgdl: 180, outcome: frozenOutcome(at: base, current: 121))
        submit("next", minute(1))
        log.alertStage(readingID: "next", sensorID: "sensor", reference: minute(1), direction: .low,
                       stage: .requested, decisionAt: now, at: now)
        log.waitUntilIdle()
        let live = try observations(in: folder)
        XCTAssertTrue(live.contains { $0.readingID == "next" && $0.stage == .requested })
        XCTAssertTrue(live.contains { $0.readingID == "next" && $0.reason == "mlBusy" })
        XCTAssertTrue(live.contains { $0.readingID == "corrected" && $0.reason == "mlBusy" })
        finish.signal()
        log.waitForAlertMLForTesting()
        XCTAssertTrue(try observations(in: folder).contains { $0.readingID == "first" && $0.reason == "supersededMLReading" })
    }

    func testReprocessedAndRestartedReadingCannotAddSecondSuccessfulModelCurve() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = acceptedModel, at = minute(1)
        var calls = 0
        let provider = GlucoseForecastLog.AlertMLProvider(model: { model }, infer: { input, engine, source in
            calls += 1
            XCTAssertEqual(input.glucose.last?.date, engine.referenceDate)
            XCTAssertEqual(input.horizonMinutes, 60)
            XCTAssertEqual(source, "source")
            return .init(points: engine.points, band: [], modelID: "synthetic-model")
        })
        for i in 0..<2 {
            let time = at.addingTimeInterval(Double(i))
            let log = GlucoseForecastLog(directory: folder, clock: { time }, alertML: provider)
            log.observeAlert(readingID: "reading-\(i)", sensorID: "sensor", reference: base, currentMgdl: 120,
                             at: time, highLimitMgdl: 180, outcome: frozenOutcome(at: base))
            log.waitForAlertMLForTesting()
        }
        let rows = try observations(in: folder)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(rows.filter { $0.recordType == .alertML && $0.reason == nil }.count, 1)
        XCTAssertEqual(rows.filter { $0.recordType == .alertObservation }.count, 2)
    }

    func testMissingChangedAndFutureModelCannotBecomeProspectiveEvidence() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = acceptedModel, now = minute(1)
        var token = ForecastAlertMLModel(id: nil, version: nil, trainedAt: nil, generation: 0, availableSince: base)
        let later = ForecastAlertMLModel(id: "next-model", version: "4", trainedAt: base,
                                         generation: 2, availableSince: minute(2))
        let provider = GlucoseForecastLog.AlertMLProvider(model: { token }, infer: { _, result, _ in
            token = later
            return .init(points: result.points, band: [], modelID: "synthetic-model")
        })
        let log = GlucoseForecastLog(directory: folder, clock: { now }, alertML: provider)
        func submit(_ second: Int) {
            let date = base.addingTimeInterval(Double(second))
            log.observeAlert(readingID: String(second), sensorID: "sensor", reference: date, currentMgdl: 120,
                at: now, highLimitMgdl: 180, outcome: frozenOutcome(at: date))
            log.waitForAlertMLForTesting()
        }
        submit(0)
        token = old
        submit(1)
        submit(2)
        let modelRows = try observations(in: folder).filter { $0.recordType == .alertML }
        XCTAssertEqual(modelRows.map(\.reason), ["missingModel", "modelChanged", "modelChanged"])
        XCTAssertTrue(modelRows.allSatisfy { $0.windows?.contains(where: \.covered) == false })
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
        let snooze = LowSoonSnoozeEvidence(allUntil: nil, lowSoonUntil: minute(46))
        log.alertStage(readingID: "saved", sensorID: sensor.id, reference: base, direction: .low,
                       stage: .skipped, reason: "snoozed", decisionAt: minute(1), at: minute(1), snooze: snooze)
        let bundle = try log.exportEvaluationForTesting(coreDataManager: core, to: dir.appendingPathComponent("evaluation"))
        XCTAssertEqual(bundle.urls.map(\.lastPathComponent), ["forecast.csv", "actual-glucose.csv", "coverage.txt", "alert-observations.jsonl"])
        let actual = try String(contentsOf: bundle.urls[1], encoding: .utf8)
        XCTAssertTrue(actual.contains("146.5,sensor:sensor,sensor"))
        XCTAssertEqual(try String(contentsOf: bundle.urls[0], encoding: .utf8).split(whereSeparator: \.isNewline).count, 1)
        let rows = try Data(contentsOf: bundle.urls[3]).split(separator: 10).map {
            try GlucoseForecastLogSnapshot.decoder().decode(ForecastAlertObservation.self, from: Data($0))
        }
        XCTAssertEqual(rows.map(\.reason), ["missingOutcome", "snoozed"])
        XCTAssertTrue(try XCTUnwrap(rows.first?.windows).allSatisfy { !$0.covered })
        XCTAssertNil(rows.first?.snooze)
        XCTAssertEqual(rows.last?.snooze, snooze)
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
