import XCTest
import CoreData
@testable import xdrip

/// Real manager + URLSession + Core Data, with all HTTP confined to an in-memory server.
/// No test submits readings to a real Nightscout or to the app's persistent glucose store.
final class NightscoutHistoryWriteTests: XCTestCase {
    private final class HistoryReadCounter: BgReadingsAccessor {
        var scopedReads = 0

        override func watchHistoryCandidates(sensorID: String, payloadID: String, at date: Date) throws -> [BgReading] {
            scopedReads += 1
            return try super.watchHistoryCandidates(sensorID: sensorID, payloadID: payloadID, at: date)
        }

        override func savedHistoricalRows(ids: Set<String>, sensorID: String) throws -> [BgReading] {
            scopedReads += 1
            return try super.savedHistoricalRows(ids: ids, sensorID: sensorID)
        }
    }

    @MainActor func testSingleHistoryRowExactlyAtExportBoundary() async throws {
        let h = Harness()
        let access = HistoryReadCounter(coreDataManager: h.stack)
        let context = h.stack.mainManagedObjectContext
        let live = h.reading(15)
        try context.save()
        let start = ProcessInfo.processInfo.systemUptime
        let sensorID = h.sensor.id, payloadID = UUID().uuidString
        var sentToNightscout = [String](), sentToHealthKit = [String]()
        func deliver() throws -> LibreWatchDeliveryOutcome {
            let existing = try access.watchHistoryCandidates(sensorID: sensorID, payloadID: payloadID, at: h.base)
            if let prior = LibreWatchStoredReadingPolicy.priorOutcome(
                rows: existing, sensorID: sensorID, payloadID: payloadID, measuredAt: h.base
            ) { return prior }
            let row = h.reading()
            row.id = payloadID
            try context.save()
            let exported = try access.exportSavedHistory(ids: [payloadID], sensorID: sensorID, nightscout: {
                sentToNightscout += $0.map(\.id)
            }, healthKit: { sentToHealthKit += $0.map(\.id) })
            XCTAssertEqual(exported.map(\.timeStamp), [h.base])
            return .historicalInserted
        }
        XCTAssertEqual(try deliver(), .historicalInserted)
        print("Synthetic history scoped reads", access.scopedReads, "ms", (ProcessInfo.processInfo.systemUptime - start) * 1000)
        XCTAssertEqual(access.scopedReads, 2)
        XCTAssertEqual(try deliver(), .duplicate)
        XCTAssertEqual(access.scopedReads, 3)
        XCTAssertEqual(sentToNightscout, [payloadID])
        XCTAssertEqual(sentToHealthKit, [payloadID])
        XCTAssertEqual(access.last(forSensor: nil, includingSuppressed: true)?.id, live.id)
        XCTAssertFalse(LibreWatchGlucoseProcessingMode.historicalBackfill.permitsCurrentValueAndLiveSideEffects)
        for offset in [-10.0, 10.0] {
            let date = h.base.addingTimeInterval(offset)
            let rows = try access.watchHistoryCandidates(sensorID: sensorID, payloadID: "different", at: date)
            XCTAssertEqual(LibreWatchStoredReadingPolicy.priorOutcome(rows: rows, sensorID: sensorID,
                payloadID: "different", measuredAt: date), .duplicate)
        }
        XCTAssertTrue(try access.savedHistoricalRows(ids: [payloadID], sensorID: "wrong").isEmpty)
        let hidden = h.reading(8)
        hidden.isSuppressedByFiveMinuteCadence = true
        try context.save()
        XCTAssertTrue(try access.savedHistoricalRows(ids: [hidden.id], sensorID: sensorID).isEmpty)
        await h.finish()
    }

    @MainActor func testLiveReadingResumesImmediatelyAfterSlowHistoryIncludingHTTPFailure() async throws {
        for status in [200, 503] {
            let h = Harness()
            let older = h.reading()
            XCTAssertTrue(h.stack.saveChanges())
            let started = expectation(description: "historical request is outstanding")
            h.server.nextStatus = status
            h.server.holdNextRequest { started.fulfill() }
            h.manager.storeHistoricalBgReadingsInNightscout(bgReadings: [older])
            await fulfillment(of: [started], timeout: 5)
            let live = h.reading(15, value: 144)
            XCTAssertTrue(h.stack.saveChanges())
            h.manager.uploadLatestBgReadings(lastConnectionStatusChangeTimeStamp: nil)
            h.manager.uploadLatestBgReadings(lastConnectionStatusChangeTimeStamp: nil)
            XCTAssertEqual(h.server.requests.compactMap(\.entries).count, 1)
            h.server.releaseHeld()
            await h.manager.waitForHistoricalBgUpload()
            await h.manager.waitForDirectBgUpload()
            let payloads = h.server.requests.compactMap(\.entries).flatMap { $0 }
            XCTAssertEqual(payloads.compactMap { $0["sgv"] as? Int }, [110, 144])
            XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, live.timeStamp)
            let queue = try JSONDecoder().decode(NightscoutHistoricalQueue.self,
                from: XCTUnwrap(UserDefaults.standard.data(forKey: "nightscoutHistoricalReadings.v1")))
            XCTAssertEqual(queue.entries.count, status == 200 ? 0 : 1)
            await h.finish()
        }
    }

    @MainActor func testQueuedLiveRespectsOptOutAndSiteChangeBeforeHistoryReturns() async {
        for changeDestination in [true, false] {
            let h = Harness()
            let older = h.reading()
            XCTAssertTrue(h.stack.saveChanges())
            let started = expectation(description: "waiting for history before switching")
            h.server.holdNextRequest { started.fulfill() }
            h.manager.storeHistoricalBgReadingsInNightscout(bgReadings: [older])
            await fulfillment(of: [started], timeout: 5)
            _ = h.reading(15)
            XCTAssertTrue(h.stack.saveChanges())
            h.manager.uploadLatestBgReadings(lastConnectionStatusChangeTimeStamp: nil)
            if changeDestination { UserDefaults.standard.nightscoutPort = 1234 }
            else { UserDefaults.standard.masterUploadDataToNightscout = false }
            h.server.releaseHeld()
            await h.manager.waitForHistoricalBgUpload()
            await h.manager.waitForDirectBgUpload()
            XCTAssertEqual(h.server.requests.compactMap(\.entries).count, 1)
            XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
            await h.finish()
        }
    }

    @MainActor private final class Harness {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let server = NightscoutHistoryServer()
        let session: URLSession
        let manager: NightscoutSyncManager
        let sensor: Sensor
        let base = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 1800)
        private let savedDefaults: [String: Any]

        init() {
            savedDefaults = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [NightscoutHistoryURLProtocol.self]
            configuration.timeoutIntervalForRequest = 5
            session = URLSession(configuration: configuration)
            NightscoutHistoryURLProtocol.register(server)
            let defaults = UserDefaults.standard
            defaults.nightscoutUrl = "https://" + server.host
            defaults.nightscoutPort = 0
            defaults.nightscoutAPIKey = "synthetic-test-secret"
            defaults.nightscoutToken = nil
            defaults.nightscoutEnabled = true
            defaults.therapyDataSourceType = .nightscout
            defaults.nightscoutFollowType = .none
            defaults.nightscoutUseSchedule = false
            defaults.uploadSensorStartTimeToNS = false
            defaults.transmitterBatteryInfo = nil
            defaults.isMaster = true
            defaults.masterUploadDataToNightscout = true
            defaults.storeFrequentReadingsInNightscout = true
            defaults.timeStampLatestNightscoutUploadedBgReading = .distantPast
            defaults.removeObject(forKey: "nightscoutHistoricalReadings.v1")
            defaults.enableSmoothing = false
            defaults.enableAdjustment = false
            defaults.useFiveMinuteReadings = false
            defaults.postProcessingSourceContextIdentifier = nil
            manager = NightscoutSyncManager(coreDataManager: stack, messageHandler: nil,
                urlSession: session, observesSettings: false)
            sensor = Sensor(startDate: base.addingTimeInterval(-60), nsManagedObjectContext: stack.mainManagedObjectContext)
        }

        func reading(_ index: Int = 0, value: Double = 110) -> BgReading {
            let reading = BgReading(timeStamp: base.addingTimeInterval(Double(index) * 60),
                sensor: sensor, calibration: nil, rawData: value, deviceName: "isolated-test",
                nsManagedObjectContext: stack.mainManagedObjectContext)
            reading.calculatedValue = value
            reading.ageAdjustedRawValue = value
            return reading
        }

        func treatment(_ id: String, value: Double = 20, offset: TimeInterval = 0) -> TreatmentEntry {
            TreatmentEntry(id: id, date: base.addingTimeInterval(offset), value: value,
                treatmentType: .Carbs, nightscoutEventType: "Carb Correction", enteredBy: "isolated-test",
                nsManagedObjectContext: stack.mainManagedObjectContext)
        }

        func seedTreatment(_ remoteID: String, value: Double = 20, offset: TimeInterval = 0) {
            server.seed(["_id": remoteID, "created_at": base.addingTimeInterval(offset).ISOStringFromDate(),
                "carbs": value, "eventType": "Carb Correction", "enteredBy": "isolated-test"])
        }

        func finish() async {
            await manager.waitForBgReplacements()
            await manager.waitForHistoricalBgUpload()
            await manager.waitForDirectBgUpload()
            session.invalidateAndCancel()
            NightscoutHistoryURLProtocol.unregister(server)
            UserDefaults.standard.setPersistentDomain(savedDefaults, forName: Bundle.main.bundleIdentifier!)
        }
    }

    @MainActor func testSmoothingUpdatesThirtyValuesWithoutDeletingOrChangingServerIDs() async throws {
        let h = Harness()
        let readings = (0..<30).map { h.reading($0) }
        for reading in readings { h.server.seed(reading.dictionaryRepresentationForNightscoutUpload()) }
        let timestamp = readings[0].timeStamp.toMillisecondsAsInt64()
        h.server.seed(["_id": "calibration", "type": "cal", "date": timestamp])
        h.server.seed(["_id": "manual", "type": "mbg", "date": timestamp])
        readings[0].smoothedValue = NSNumber(value: 125)
        h.manager.replaceBgReadingsInNightscout(bgReadings: readings)
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.map(\.method), ["POST"])
        let payload = try XCTUnwrap(h.server.requests.first?.entries)
        XCTAssertEqual(payload.count, 30)
        XCTAssertTrue(payload.allSatisfy { $0["_id"] == nil && $0["type"] as? String == "sgv" })
        XCTAssertEqual(payload[0]["sysTime"] as? String, readings[0].timeStamp.ISOStringFromDate())
        XCTAssertEqual(h.server.entries.count, 32)
        XCTAssertEqual(h.server.entry(at: timestamp, type: "sgv")?["_id"] as? String, readings[0].id)
        XCTAssertEqual(h.server.entry(at: timestamp, type: "sgv")?["sgv"] as? Int, 125)
        XCTAssertNotNil(h.server.entry(at: timestamp, type: "cal"))
        XCTAssertNotNil(h.server.entry(at: timestamp, type: "mbg"))
        await h.finish()
    }

    @MainActor func testRepeatedUpsertAndChangedValueUpdateOneRemoteRecord() async {
        let h = Harness()
        let reading = h.reading()
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForBgReplacements()
        let serverID = h.server.entries.first?["_id"] as? String
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForBgReplacements()
        reading.calculatedValue = 140
        reading.calculatedValueSlope = 2 / 60
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.entries.count, 1)
        XCTAssertEqual(h.server.entries[0]["_id"] as? String, serverID)
        XCTAssertEqual(h.server.entries[0]["sgv"] as? Int, 140)
        XCTAssertEqual(h.server.entries[0]["direction"] as? String, reading.slopeName)
        XCTAssertTrue(h.server.requests.allSatisfy { $0.method == "POST" })
        await h.finish()
    }

    @MainActor func testNewRevisionQueuedDuringUploadUsesSnapshotsAndCannotBeOvertaken() async {
        let h = Harness()
        let reading = h.reading()
        let started = expectation(description: "first upload")
        h.server.holdNextRequest { started.fulfill() }
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await fulfillment(of: [started], timeout: 5)
        reading.calculatedValue = 130
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        reading.calculatedValue = 150 // Mutation after enqueue must not alter either snapshot.
        XCTAssertEqual(h.server.requests.count, 1)
        h.server.releaseHeld()
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.compactMap { $0.entries?.first?["sgv"] as? Int }, [110, 130])
        XCTAssertEqual(h.server.entries.first?["sgv"] as? Int, 130)
        await h.finish()
    }

    @MainActor func testLostUploadReplyRetriesWithoutDeletionOrDuplicate() async {
        let h = Harness()
        let reading = h.reading()
        h.server.failNextUploadAfterStoring = true
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
        XCTAssertEqual(h.server.entries.count, 1)
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.entries.count, 1)
        XCTAssertEqual(h.server.requests.map(\.method), ["POST", "POST"])
        XCTAssertGreaterThan(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading!, .distantPast)
        await h.finish()
    }

    @MainActor func testFailedChunkStopsLaterChunksAndDoesNotAdvanceCursor() async {
        let h = Harness()
        let readings = (0..<301).map { h.reading($0) }
        h.server.nextStatus = 503
        h.manager.replaceBgReadingsInNightscout(bgReadings: readings)
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.count, 1)
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
        h.manager.replaceBgReadingsInNightscout(bgReadings: readings)
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.compactMap { $0.entries?.count }, [300, 300, 1])
        XCTAssertEqual(h.server.entries.count, 301)
        await h.finish()
    }

    @MainActor func testDisableUploadWhileWaitingStopsQueuedRevisionAndLaterChunks() async {
        let h = Harness()
        let started = expectation(description: "first chunk")
        h.server.holdNextRequest { started.fulfill() }
        let readings = (0..<301).map { h.reading($0) }
        h.manager.replaceBgReadingsInNightscout(bgReadings: readings)
        await fulfillment(of: [started], timeout: 5)
        h.manager.replaceBgReadingsInNightscout(bgReadings: [readings[0]])
        UserDefaults.standard.masterUploadDataToNightscout = false
        h.server.releaseHeld()
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.count, 1)
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
        await h.finish()
    }

    @MainActor func testDestinationChangeCannotRedirectQueuedDataOrConfirmOldSite() async {
        let h = Harness()
        let started = expectation(description: "original site upload")
        h.server.holdNextRequest { started.fulfill() }
        let reading = h.reading()
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await fulfillment(of: [started], timeout: 5)
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        UserDefaults.standard.nightscoutUrl = "https://another-isolated-site.invalid"
        h.server.releaseHeld()
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.count, 1)
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
        await h.finish()
    }

    @MainActor func testDelayedPUTPreservesNewerEditOrDeletionDuringReloadAndRetry() async throws {
        for deletion in [false, true] {
            let h = Harness()
            let row = h.treatment("abc-123-carbs", value: 25)
            row.uploaded = false
            row.modifiedAt = h.base
            h.seedTreatment("abc-123")
            XCTAssertTrue(h.stack.saveChanges())
            let started = expectation(description: "first revision in flight")
            h.server.holdNextRequest(matching: { $0.method == "PUT" }) { started.fulfill() }
            h.manager.syncAllWithNightscout()
            await fulfillment(of: [started], timeout: 5)
            row.modifiedAt = h.base.addingTimeInterval(30)
            row.treatmentdeleted = deletion
            if !deletion { row.value = 35 }
            XCTAssertTrue(h.stack.saveChanges())
            h.server.releaseHeld()
            await h.manager.waitForTreatmentSync()
            XCTAssertEqual(h.server.requests.map(\.method), ["PUT", "GET"])
            XCTAssertEqual(h.server.entries.first?["carbs"] as? Double, 25)
            XCTAssertFalse(row.uploaded)
            XCTAssertEqual(row.treatmentdeleted, deletion)
            XCTAssertEqual(row.value, deletion ? 25 : 35)
            let access = TreatmentEntryAccessor(coreDataManager: h.stack)
            XCTAssertEqual(try access.pendingNightscoutTreatments(limit: 50).map(\.objectID), [row.objectID])
            let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                                              urlSession: h.session, observesSettings: false)
            retry.syncAllWithNightscout()
            await retry.waitForTreatmentSync()
            XCTAssertTrue(row.uploaded)
            XCTAssertEqual(h.server.entries.count, deletion ? 0 : 1)
            if deletion {
                XCTAssertEqual(h.server.requests.first { $0.method == "DELETE" }?.path, "/api/v1/treatments/abc-123")
            } else {
                XCTAssertEqual(h.server.entries.first?["carbs"] as? Double, 35)
            }
            XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 1)
            await h.finish()
        }
    }

    @MainActor func testDelayedFirstPOSTLinksIDWithoutLosingCorrectionOrDeletion() async throws {
        for deletion in [false, true] {
            let h = Harness()
            let row = h.treatment("")
            row.localTreatmentUUID = UUID().uuidString
            XCTAssertTrue(h.stack.saveChanges())
            let started = expectation(description: "server has assigned an ID")
            h.server.holdNextRequest(matching: { $0.method == "POST" }) { started.fulfill() }
            h.manager.syncAllWithNightscout()
            await fulfillment(of: [started], timeout: 5)
            row.treatmentdeleted = deletion
            if !deletion { row.value = 37 }
            row.modifiedAt = h.base.addingTimeInterval(15)
            XCTAssertTrue(h.stack.saveChanges())
            h.server.releaseHeld()
            await h.manager.waitForTreatmentSync()
            XCTAssertEqual(row.id, "generated-1-carbs")
            XCTAssertTrue(row.uploaded)
            XCTAssertEqual(row.treatmentdeleted, deletion)
            XCTAssertEqual(h.server.requests.map(\.method), ["POST", deletion ? "DELETE" : "PUT", "GET"])
            XCTAssertEqual(h.server.entries.count, deletion ? 0 : 1)
            if !deletion { XCTAssertEqual(h.server.entries.first?["carbs"] as? Double, 37) }
            XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 1)
            await h.finish()
        }
    }

    @MainActor func testLostPOSTResponseAndEditUseOriginalPayloadToRecoverID() async throws {
        let h = Harness()
        let row = h.treatment("")
        XCTAssertTrue(h.stack.saveChanges())
        h.server.failNextUploadAfterStoring = true
        let started = expectation(description: "old response lost")
        h.server.holdNextRequest(matching: { $0.method == "POST" }) { started.fulfill() }
        h.manager.syncAllWithNightscout()
        await fulfillment(of: [started], timeout: 5)
        row.value = 49
        row.localTreatmentUUID = UUID().uuidString // First edit of a legacy local row.
        XCTAssertTrue(h.stack.saveChanges())
        h.server.releaseHeld()
        await h.manager.waitForTreatmentSync()
        XCTAssertEqual(row.id, "generated-1-carbs")
        XCTAssertFalse(row.uploaded)
        XCTAssertEqual(row.value, 49)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 1)
        await h.finish()
    }

    @MainActor func testLostPOSTAndFailedReceiptLookupRecoverBeforeResendIncludingDelayedEdit() async throws {
        for exportOnly in [true, false] {
            let h = Harness()
            if exportOnly { UserDefaults.standard.therapyDataSourceType = .none }
            let row = h.treatment("")
            row.localTreatmentUUID = UUID().uuidString
            XCTAssertTrue(h.stack.saveChangesSynchronously())
            h.server.failNextUploadAfterStoring = true
            let started = expectation(description: "POST stored, response lost")
            h.server.holdNextRequest(matching: { $0.method == "POST" }) { started.fulfill() }
            h.manager.syncAllWithNightscout()
            await fulfillment(of: [started], timeout: 5)
            if !exportOnly { h.server.nextStatus = 503 }
            h.server.releaseHeld()
            await h.manager.waitForTreatmentSync()
            XCTAssertFalse(row.uploaded)
            XCTAssertTrue(row.id.isEmpty)
            XCTAssertEqual(h.server.entries.count, 1)
            XCTAssertTrue(TreatmentSnapshot(treatmentEntry: row, exportsToNightscout: true).awaitingNightscout)

            // Recreate the manager, change the original row and lose the next lookup too.
            row.value = 37
            row.modifiedAt = h.base.addingTimeInterval(10)
            XCTAssertTrue(h.stack.saveChangesSynchronously())
            h.server.nextStatus = 503
            let offline = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                                                 urlSession: h.session, observesSettings: false)
            offline.syncAllWithNightscout()
            await offline.waitForTreatmentSync()
            XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, 1)
            XCTAssertFalse(row.uploaded)

            let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                                               urlSession: h.session, observesSettings: false)
            retry.syncAllWithNightscout()
            await retry.waitForTreatmentSync()
            XCTAssertTrue(row.uploaded)
            XCTAssertEqual(row.id, "generated-1-carbs")
            XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, 1)
            XCTAssertEqual(h.server.entries.count, 1)
            XCTAssertEqual(h.server.entries.first?["carbs"] as? Double, 37)
            XCTAssertFalse(TreatmentSnapshot(treatmentEntry: row, exportsToNightscout: true).awaitingNightscout)
            XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 1)
            await h.finish()
        }
    }

    @MainActor func testDeniedReceiptLookupDefersOnlyUncertainWindowAndNeverCountsAsEmpty() async throws {
        let h = Harness()
        UserDefaults.standard.therapyDataSourceType = .none // export only
        let uncertain = h.treatment("")
        uncertain.localTreatmentUUID = UUID().uuidString
        XCTAssertTrue(h.stack.saveChangesSynchronously())
        h.server.failNextUploadAfterStoring = true
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        XCTAssertFalse(uncertain.uploaded)
        for offset in [120.0, 240.0] {
            let other = h.treatment("", value: 31, offset: offset)
            other.localTreatmentUUID = UUID().uuidString
            XCTAssertTrue(h.stack.saveChangesSynchronously())
            h.server.nextStatus = 403
            let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                urlSession: h.session, observesSettings: false, receiptClock: { h.base.addingTimeInterval(offset) })
            retry.syncAllWithNightscout()
            await retry.waitForTreatmentSync()
            XCTAssertTrue(other.uploaded)
            XCTAssertFalse(uncertain.uploaded)
            XCTAssertTrue(uncertain.id.isEmpty)
        }
        XCTAssertEqual(h.server.requests.filter { $0.query.contains { $0.name == "find[created_at][$lte]" } }.count, 2)
        let restored = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
            urlSession: h.session, observesSettings: false)
        restored.syncAllWithNightscout()
        await restored.waitForTreatmentSync()
        XCTAssertEqual(uncertain.id, "generated-1-carbs")
        XCTAssertTrue(uncertain.uploaded)
        XCTAssertEqual(h.server.entries.count, 3)
        XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, 3)
        await h.finish()
    }

    @MainActor func testFailedReceiptLookupAbortsWhenCredentialsOrSiteChange() async throws {
        for changeKey in [false, true] {
            let h = Harness()
            UserDefaults.standard.therapyDataSourceType = .none
            let first = h.treatment("")
            first.localTreatmentUUID = UUID().uuidString
            XCTAssertTrue(h.stack.saveChangesSynchronously())
            h.server.failNextUploadAfterStoring = true
            h.manager.syncAllWithNightscout()
            await h.manager.waitForTreatmentSync()
            let other = h.treatment("", offset: 120)
            other.localTreatmentUUID = UUID().uuidString
            XCTAssertTrue(h.stack.saveChangesSynchronously())
            let started = expectation(description: "waiting for bounded receipt lookup")
            h.server.nextStatus = 403
            h.server.holdNextRequest(matching: { $0.method == "GET" }) { started.fulfill() }
            let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                urlSession: h.session, observesSettings: false)
            retry.syncAllWithNightscout()
            await fulfillment(of: [started], timeout: 5)
            if changeKey { UserDefaults.standard.nightscoutAPIKey = "other-synthetic-key" }
            else { UserDefaults.standard.nightscoutPort = 1234 }
            h.server.releaseHeld()
            await retry.waitForTreatmentSync()
            XCTAssertFalse(first.uploaded)
            XCTAssertFalse(other.uploaded)
            XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, 1)
            await h.finish()
        }
    }

    @MainActor func testGenuinelySeparateIdenticalMealsGetSeparateReceiptsWithoutLocalDuplicates() async throws {
        let h = Harness()
        let rows = [h.treatment(""), h.treatment("")]
        for row in rows { row.localTreatmentUUID = UUID().uuidString }
        XCTAssertTrue(h.stack.saveChangesSynchronously())
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        XCTAssertTrue(rows.allSatisfy { $0.uploaded })
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
        XCTAssertEqual(h.server.entries.count, 2)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 2)
        await h.finish()
    }

    @MainActor func testFailedPOSTBeforeStorageRequiresSeparatedEmptyReadsBeforeRetry() async throws {
        let h = Harness()
        UserDefaults.standard.therapyDataSourceType = .none
        let row = h.treatment("")
        row.localTreatmentUUID = UUID().uuidString
        XCTAssertTrue(h.stack.saveChangesSynchronously())
        h.server.nextStatus = 503
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        XCTAssertTrue(h.server.entries.isEmpty)
        for offset in [0.0, 1, 60] {
            let time = h.base.addingTimeInterval(3600 + offset)
            let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                urlSession: h.session, observesSettings: false, receiptClock: { time })
            retry.syncAllWithNightscout()
            await retry.waitForTreatmentSync()
            XCTAssertEqual(row.uploaded, offset == 60)
            XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, offset == 60 ? 2 : 1)
        }
        XCTAssertEqual(h.server.entries.count, 1)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 1)
        await h.finish()
    }

    @MainActor func testFirstIdenticalPOSTLosesReplyAndDoesNotStealSecondMealOrImportItsEcho() async throws {
        let h = Harness()
        let rows = [h.treatment(""), h.treatment("")]
        for row in rows { row.localTreatmentUUID = UUID().uuidString }
        XCTAssertTrue(h.stack.saveChangesSynchronously())
        h.server.failNextUploadAfterStoring = true
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        XCTAssertEqual(rows.filter(\.uploaded).count, 1)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 2)
        let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                                          urlSession: h.session, observesSettings: false)
        retry.syncAllWithNightscout()
        await retry.waitForTreatmentSync()
        XCTAssertTrue(rows.allSatisfy(\.uploaded))
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
        XCTAssertEqual(h.server.entries.count, 2)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 2)
        await h.finish()
    }

    @MainActor func testAmbiguousPOSTEchoCannotReenterAsNewMealOrBlockUnrelatedImports() async throws {
        let h = Harness()
        let row = h.treatment("")
        row.localTreatmentUUID = UUID().uuidString
        XCTAssertTrue(h.stack.saveChangesSynchronously())
        h.seedTreatment("ambiguous-copy")
        h.seedTreatment("other-meal", value: 15, offset: 120)
        h.server.failNextUploadAfterStoring = true
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        XCTAssertFalse(row.uploaded)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 2)
        h.seedTreatment("another-meal", value: 44, offset: 180)
        let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                                          urlSession: h.session, observesSettings: false)
        retry.syncAllWithNightscout()
        await retry.waitForTreatmentSync()
        XCTAssertFalse(row.uploaded)
        XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, 1)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 3)
        await h.finish()
    }

    @MainActor func testRoundedServerTimeNeverCountsAsEmptyOrANewLocalTreatment() async throws {
        for rounding in [FloatingPointRoundingRule.down, .toNearestOrAwayFromZero] {
            let h = Harness()
            let row = h.treatment("", offset: 0.811)
            row.localTreatmentUUID = UUID().uuidString
            h.server.roundTreatmentTime = rounding
            XCTAssertTrue(h.stack.saveChangesSynchronously())
            h.manager.syncAllWithNightscout()
            await h.manager.waitForTreatmentSync()
            for offset in [0.0, 61] {
                let time = h.base.addingTimeInterval(3600 + offset)
                let retry = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
                    urlSession: h.session, observesSettings: false, receiptClock: { time })
                retry.syncAllWithNightscout()
                await retry.waitForTreatmentSync()
            }
            XCTAssertFalse(row.uploaded, "A nearby timestamp alone must never confirm an upload")
            XCTAssertEqual(h.server.requests.filter { $0.method == "POST" }.count, 1)
            XCTAssertEqual(h.server.entries.count, 1)
            XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 1)
            await h.finish()
        }
    }

    @MainActor func testGETAndDELETECheckRevisionEvenWhenValuesOrUploadStatusMatchAgain() async throws {
        for deleting in [false, true] {
            let h = Harness()
            h.seedTreatment("abc-123", value: 13)
            let row = h.treatment("abc-123-carbs")
            row.treatmentdeleted = deleting
            row.uploaded = !deleting
            XCTAssertTrue(h.stack.saveChanges())
            let started = expectation(description: "stale response")
            h.server.holdNextRequest(matching: { $0.method == (deleting ? "DELETE" : "GET") }) { started.fulfill() }
            h.manager.syncAllWithNightscout()
            await fulfillment(of: [started], timeout: 5)
            row.modifiedAt = h.base.addingTimeInterval(60)
            XCTAssertTrue(h.stack.saveChanges())
            h.server.releaseHeld()
            await h.manager.waitForTreatmentSync()
            XCTAssertEqual(row.value, 20)
            XCTAssertEqual(row.uploaded, !deleting)
            XCTAssertEqual(row.treatmentdeleted, deleting)
            await h.finish()
        }
    }

    @MainActor func testTreatmentOutboxSkipsFiftyNewerConfirmedRowsAndDrainsStablePages() async throws {
        let h = Harness()
        UserDefaults.standard.therapyDataSourceType = .none
        let pending = (0..<51).reversed().map { h.treatment("", value: Double($0 + 1), offset: Double($0)) }
        for index in 0..<50 { _ = h.treatment("sent-\(index)-carbs", offset: Double(500 + index)) }
        h.treatment("", offset: -50).watchSourceUUID = UUID().uuidString
        h.treatment("", offset: -40).healthKitSampleUUID = UUID().uuidString
        h.treatment("", offset: -30).plannedMealStateRaw = TreatmentMealState.planned.rawValue
        h.treatment("", offset: -20).plannedMealStateRaw = TreatmentMealState.cancelled.rawValue
        h.treatment("", offset: -10).treatmentdeleted = true
        XCTAssertTrue(h.stack.saveChanges())
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        XCTAssertEqual(h.server.requests.map(\.method), ["POST", "POST"])
        XCTAssertEqual(h.server.requests.compactMap { $0.entries?.count }, [50, 1])
        XCTAssertEqual(h.server.entries.compactMap { $0["carbs"] as? Int }, Array(1...51))
        XCTAssertTrue(pending.allSatisfy { $0.uploaded && !$0.id.isEmpty })
        XCTAssertEqual(Set(pending.map(\.id)).count, 51)
        let old = try XCTUnwrap(pending.last)
        old.uploaded = false
        let access = TreatmentEntryAccessor(coreDataManager: h.stack)
        XCTAssertEqual(try access.pendingNightscoutTreatments(limit: 50).map(\.objectID), [old.objectID])
        await h.finish()
    }

    @MainActor func testSamePrefixServerIDsStaySeparateAndCombinedDocumentRetainsSibling() async throws {
        let h = Harness()
        UserDefaults.standard.therapyDataSourceType = .none
        let a = h.treatment("abc-123-carbs")
        a.treatmentdeleted = true
        a.uploaded = false
        let b = h.treatment("abc-123-456-carbs", value: 31, offset: 60)
        b.uploaded = false
        _ = TreatmentEntry(id: "abc-123-insulin", date: a.date, value: 1.5, treatmentType: .Insulin,
                           nightscoutEventType: "Meal Bolus", enteredBy: "isolated-test",
                           nsManagedObjectContext: h.stack.mainManagedObjectContext)
        let untouched = h.treatment("abc-789-carbs")
        h.seedTreatment("abc-789")
        XCTAssertTrue(h.stack.saveChanges())
        h.manager.syncAllWithNightscout()
        await h.manager.waitForTreatmentSync()
        let documents = h.server.requests.compactMap(\.document)
        XCTAssertEqual(documents.compactMap { $0["_id"] as? String }, ["abc-123", "abc-123-456"])
        XCTAssertNil(documents.first?["carbs"])
        XCTAssertEqual(documents.first?["insulin"] as? Double, 1.5)
        XCTAssertNil(documents.last?["insulin"])
        XCTAssertEqual(documents.last?["carbs"] as? Double, 31)
        XCTAssertTrue(untouched.uploaded)
        XCTAssertEqual(h.server.entries.count, 3)
        await h.finish()
    }

    @MainActor func testWeekOfHistoryMergesRevisionsPrunesAndConfirmsInOrder() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var queue = NightscoutHistoricalQueue(siteFingerprint: "isolated-test")
        let rows = (0..<10_000).map { index in
            NightscoutHistoricalQueue.Entry(id: "row-\(index)", measuredAt: now.addingTimeInterval(-60 * Double(index)),
                                            payload: Data("sample".utf8))
        }
        let revised = NightscoutHistoricalQueue.Entry(id: rows[10].id, measuredAt: rows[10].measuredAt,
                                                        payload: Data("revised".utf8))
        queue.enqueue(rows + [revised, .init(id: "expired", measuredAt: now.addingTimeInterval(-604_801), payload: Data())], now: now)
        XCTAssertEqual(queue.entries.map(\.id), rows.reversed().map(\.id))
        queue.confirm(rows)
        XCTAssertEqual(queue.entries, [revised])
        var cap = NightscoutHistoricalQueue(siteFingerprint: "isolated-test")
        let extras = (0..<100).map {
            NightscoutHistoricalQueue.Entry(id: "new-\($0)", measuredAt: now, payload: Data())
        }
        cap.enqueue(rows + extras, now: now)
        XCTAssertEqual(cap.entries.count, 10_080)
        XCTAssertEqual(cap.entries.first, rows[9979])
        XCTAssertEqual(Array(cap.entries.suffix(100)), extras)
    }

    @MainActor func testTreatmentBulkResponseAfterSiteSwitchCannotImportUpdateOrAcknowledge() async throws {
        try await assertTreatmentBulkResponseIgnoredAfterSourceChange(changePort: false)
    }

    @MainActor func testTreatmentBulkResponseAfterPortSwitchCannotImportUpdateOrAcknowledge() async throws {
        try await assertTreatmentBulkResponseIgnoredAfterSourceChange(changePort: true)
    }

    @MainActor private func assertTreatmentBulkResponseIgnoredAfterSourceChange(changePort: Bool) async throws {
        let h = Harness()
        let otherServer = NightscoutHistoryServer()
        NightscoutHistoryURLProtocol.register(otherServer)
        defer { NightscoutHistoryURLProtocol.unregister(otherServer) }
        let existing = h.treatment("existing-carbs")
        let pending = h.treatment(TreatmentEntry.EmptyId, value: 35, offset: 60)
        h.seedTreatment("existing", value: 99)
        h.seedTreatment("pending", value: 35, offset: 60)
        h.seedTreatment("new", value: 45, offset: 120)
        XCTAssertTrue(h.stack.saveChanges())
        let started = expectation(description: "bulk treatment download")
        let completed = expectation(description: "stale treatment download discarded")
        h.server.holdNextRequest { started.fulfill() }
        h.manager.getLatestTreatmentsNSResponses(treatmentsToSync: [existing, pending]) { result in
            XCTAssertEqual(result.amountOfNewOrUpdatedTreatments(), 0)
            completed.fulfill()
        }
        await fulfillment(of: [started], timeout: 5)
        if changePort {
            UserDefaults.standard.nightscoutPort = 8443
        } else {
            UserDefaults.standard.nightscoutUrl = "https://" + otherServer.host
        }
        h.server.releaseHeld()
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertEqual(existing.value, 20)
        XCTAssertFalse(existing.treatmentdeleted)
        XCTAssertEqual(pending.id, TreatmentEntry.EmptyId)
        XCTAssertFalse(pending.uploaded)
        XCTAssertEqual(try h.stack.mainManagedObjectContext.count(for: TreatmentEntry.fetchRequest()), 2)
        XCTAssertEqual(h.server.requests.count, 1)
        XCTAssertTrue(otherServer.requests.isEmpty)
        await h.finish()
    }

    @MainActor func testTreatmentSiteSwitchDuringExactLookupPreservesEntriesAndStopsLookups() async {
        await assertTreatmentExactLookupIgnoredAfterSourceChange(changePort: false)
    }

    @MainActor func testTreatmentPortSwitchDuringExactLookupPreservesEntriesAndStopsLookups() async {
        await assertTreatmentExactLookupIgnoredAfterSourceChange(changePort: true)
    }

    @MainActor private func assertTreatmentExactLookupIgnoredAfterSourceChange(changePort: Bool) async {
        let h = Harness()
        let otherServer = NightscoutHistoryServer()
        NightscoutHistoryURLProtocol.register(otherServer)
        defer { NightscoutHistoryURLProtocol.unregister(otherServer) }
        let missing = [h.treatment("first-carbs"), h.treatment("second-carbs", offset: 60)]
        XCTAssertTrue(h.stack.saveChanges())
        let started = expectation(description: "first exact treatment lookup")
        let completed = expectation(description: "source change stops reconciliation")
        h.server.holdNextRequest(matching: { $0.query.contains { $0.name == "find[_id]" } }) {
            started.fulfill()
        }
        h.manager.getLatestTreatmentsNSResponses(treatmentsToSync: missing) { result in
            XCTAssertEqual(result.amountOfNewOrUpdatedTreatments(), 0)
            completed.fulfill()
        }
        await fulfillment(of: [started], timeout: 5)
        if changePort {
            UserDefaults.standard.nightscoutPort = 8443
        } else {
            UserDefaults.standard.nightscoutUrl = "https://" + otherServer.host
        }
        h.server.releaseHeld()
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertTrue(missing.allSatisfy { !$0.treatmentdeleted && $0.uploaded })
        XCTAssertEqual(h.server.requests.count, 2) // Bulk and the first exact lookup only.
        XCTAssertTrue(otherServer.requests.isEmpty)
        await h.finish()
    }

    @MainActor func testTreatmentReconciliationRechecksSourceBeforeApplyingExactResponse() async {
        let h = Harness()
        let missing = [h.treatment("first-carbs"), h.treatment("second-carbs", offset: 60)]
        var sourceIsCurrent = true
        var lookedUp: [String] = []
        var completed = false
        h.manager.reconcileRemoteTreatmentDeletions(treatments: missing, downloaded: [],
            isSourceCurrent: { sourceIsCurrent }, lookup: { id, finished in
                lookedUp.append(id)
                // Even a successful response is obsolete before the Core Data mutation.
                sourceIsCurrent = false
                finished(Data("[]".utf8), true)
            }) { count in
                XCTAssertEqual(count, 0)
                completed = true
            }
        XCTAssertTrue(completed)
        XCTAssertEqual(lookedUp, ["first"])
        XCTAssertTrue(missing.allSatisfy { !$0.treatmentdeleted })
        await h.finish()
    }

    @MainActor func testTreatmentUnchangedSourceImportsUpdatesAndConfirmsDeletion() async throws {
        let h = Harness()
        let existing = h.treatment("existing-carbs")
        let missing = h.treatment("missing-carbs", offset: 180)
        h.seedTreatment("existing", value: 99)
        h.seedTreatment("new", value: 45, offset: 120)
        XCTAssertTrue(h.stack.saveChanges())
        let completed = expectation(description: "current source treatment sync")
        h.manager.getLatestTreatmentsNSResponses(treatmentsToSync: [existing, missing]) { result in
            XCTAssertTrue(result.successFull())
            XCTAssertGreaterThan(result.amountOfNewOrUpdatedTreatments(), 0)
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertEqual(existing.value, 99)
        XCTAssertTrue(missing.treatmentdeleted)
        XCTAssertTrue(missing.uploaded)
        let entries = try h.stack.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest())
        XCTAssertEqual(entries.count, 3)
        XCTAssertTrue(entries.contains { $0.id == "new-carbs" && $0.value == 45 })
        XCTAssertEqual(h.server.requests.count, 2)
        await h.finish()
    }

    @MainActor func testExplicitDeletionKeepsCalibrationsManualAndNeighbouringReadings() async {
        let h = Harness()
        let removed = h.reading(), retained = h.reading(1)
        for reading in [removed, retained] { h.server.seed(reading.dictionaryRepresentationForNightscoutUpload()) }
        let stamp = removed.timeStamp.toMillisecondsAsInt64()
        for type in ["cal", "mbg", "legacy"] { h.server.seed(["type": type, "date": stamp]) }
        h.manager.replaceBgReadingsInNightscout(bgReadings: [retained],
            timeStampsToDelete: [removed.timeStamp, removed.timeStamp, retained.timeStamp], blocksDirectLiveUpload: true)
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.map(\.method), ["DELETE", "POST"])
        XCTAssertEqual(h.server.requests[0].query.filter { $0.name == "find[date][$in][]" }.count, 1)
        XCTAssertNil(h.server.entry(at: stamp, type: "sgv"))
        XCTAssertEqual(h.server.entries.count, 4)
        XCTAssertNotNil(h.server.entry(at: retained.timeStamp.toMillisecondsAsInt64(), type: "sgv"))
        XCTAssertFalse(h.server.requests.contains { $0.query.contains { $0.name.contains("$gte") || $0.name.contains("$lte") } })
        await h.finish()
    }

    @MainActor func testExactDeletionChunksFiftyTimestampsWithTypeOnEveryRequest() async {
        let h = Harness()
        let stamps = (0..<101).map { h.base.addingTimeInterval(Double($0) * 60) }
        h.manager.replaceBgReadingsInNightscout(bgReadings: [], timeStampsToDelete: stamps)
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.map { $0.query.filter { $0.name == "find[date][$in][]" }.count }, [50, 50, 1])
        XCTAssertTrue(h.server.requests.allSatisfy { $0.method == "DELETE" && $0.query.contains(URLQueryItem(name: "find[type]", value: "sgv")) })
        await h.finish()
    }

    @MainActor func testZeroOrUnknownDeleteCountNeverTriggersUntypedFallback() async {
        let h = Harness()
        for response in ["{\"n\":0}", "{\"deletedCount\":0}", "{\"result\":{\"n\":0}}", "{}"] {
            h.server.nextDeleteBody = Data(response.utf8)
            h.manager.deleteBgReadingFromNightscout(timeStampOfBgReadingToDelete: h.base)
            await h.manager.waitForBgReplacements()
        }
        XCTAssertEqual(h.server.requests.count, 4)
        XCTAssertTrue(h.server.requests.allSatisfy { $0.query.contains(URLQueryItem(name: "find[type]", value: "sgv")) })
        await h.finish()
    }

    func testDeleteCountFormatsAndUnknownRemainDistinct() throws {
        let decoder = JSONDecoder()
        typealias Response = NightscoutSyncManager.NightscoutDeleteEntriesResponse
        for text in ["{\"n\":7}", "{\"deletedCount\":7}", "{\"result\":{\"n\":7}}"] {
            XCTAssertEqual(try decoder.decode(Response.self, from: Data(text.utf8)).deletedEntriesCount, 7)
        }
        XCTAssertNil(try decoder.decode(Response.self, from: Data("{}".utf8)).deletedEntriesCount)
        XCTAssertThrowsError(try decoder.decode(Response.self, from: Data("{\"n\":\"invalid\"}".utf8)))
    }

    @MainActor func testDeleteFailureDoesNotUploadOrAdvanceAndCanBeRetried() async {
        let h = Harness()
        let reading = h.reading(1)
        h.server.nextStatus = 500
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading], timeStampsToDelete: [h.base])
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.map(\.method), ["DELETE"])
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
        h.server.nextDeleteBody = Data("not-json".utf8)
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading], timeStampsToDelete: [h.base])
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.map(\.method), ["DELETE", "DELETE"])
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading], timeStampsToDelete: [h.base])
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.map(\.method), ["DELETE", "DELETE", "DELETE", "POST"])
        await h.finish()
    }

    @MainActor func testDisabledUploadDoesNotSendAnyRequest() async {
        let h = Harness()
        UserDefaults.standard.nightscoutEnabled = false
        h.manager.replaceBgReadingsInNightscout(bgReadings: [h.reading()], timeStampsToDelete: [h.base])
        await h.manager.waitForBgReplacements()
        XCTAssertTrue(h.server.requests.isEmpty)
        await h.finish()
    }

    @MainActor func testExplicitPostProcessingCadenceDeletesOnlySuppressedReadings() async {
        let h = Harness()
        let readings = (0..<12).map { h.reading($0) }
        XCTAssertTrue(h.stack.saveChanges())
        UserDefaults.standard.useFiveMinuteReadings = true
        let processor = BgPostProcessingManager(coreDataManager: h.stack, nightscoutSyncManager: h.manager, healthKitManager: nil)
        _ = processor.processBgReadings(processingStartDateOverride: h.base,
            fiveMinuteReadingsStartTimeStampOverride: h.base, allowHistoricalDownstreamRewrite: true)
        await h.manager.waitForBgReplacements()
        let expected = Set(readings.filter(\.isSuppressedByFiveMinuteCadence).map { String($0.timeStamp.toMillisecondsAsInt64()) })
        let actual = Set(h.server.requests.filter { $0.method == "DELETE" }.flatMap(\.query).filter { $0.name == "find[date][$in][]" }.compactMap(\.value))
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(actual, expected)
        XCTAssertTrue(h.server.requests.contains { $0.method == "POST" })
        await h.finish()
    }

    @MainActor func testPostProcessingWithoutCadenceRebuildNeverDeletes() async {
        let h = Harness()
        _ = (0..<12).map { h.reading($0) }
        XCTAssertTrue(h.stack.saveChanges())
        UserDefaults.standard.enableSmoothing = true
        let processor = BgPostProcessingManager(coreDataManager: h.stack, nightscoutSyncManager: h.manager, healthKitManager: nil)
        _ = processor.processBgReadings(processingStartDateOverride: h.base, allowHistoricalDownstreamRewrite: true)
        await h.manager.waitForBgReplacements()
        XCTAssertFalse(h.server.requests.isEmpty)
        XCTAssertTrue(h.server.requests.allSatisfy { $0.method == "POST" })
        await h.finish()
    }

    @MainActor func testQueuedBackfillCannotUndoNewerReplacementOrConflictWithServerID() async throws {
        let h = Harness()
        let reading = h.reading(), blocker = h.reading(20)
        XCTAssertTrue(h.stack.saveChanges())
        let started = expectation(description: "replacement blocks backfill")
        h.server.holdNextRequest { started.fulfill() }
        h.manager.replaceBgReadingsInNightscout(bgReadings: [blocker])
        await fulfillment(of: [started], timeout: 5)
        h.manager.storeHistoricalBgReadingsInNightscout(bgReadings: [reading])
        let queuedData = try XCTUnwrap(UserDefaults.standard.data(forKey: "nightscoutHistoricalReadings.v1"))
        let queued = try JSONDecoder().decode(NightscoutHistoricalQueue.self, from: queuedData)
        XCTAssertEqual(queued.entries.map(\.id), [reading.id])
        reading.calculatedValue = 140
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        h.server.releaseHeld()
        await h.manager.waitForBgReplacements()
        await h.manager.waitForHistoricalBgUpload()
        let matching = h.server.requests.compactMap(\.entries).flatMap { $0 }.filter {
            ($0["date"] as? NSNumber)?.int64Value == reading.timeStamp.toMillisecondsAsInt64()
        }
        XCTAssertEqual(matching.compactMap { $0["sgv"] as? Int }, [140, 140])
        XCTAssertTrue(matching.allSatisfy { $0["_id"] == nil })
        XCTAssertEqual(h.server.entries.count, 2)
        XCTAssertEqual(h.server.entry(at: reading.timeStamp.toMillisecondsAsInt64(), type: "sgv")?["sgv"] as? Int, 140)
        let remaining = try JSONDecoder().decode(NightscoutHistoricalQueue.self,
            from: XCTUnwrap(UserDefaults.standard.data(forKey: "nightscoutHistoricalReadings.v1")))
        XCTAssertTrue(remaining.entries.isEmpty)
        await h.finish()
    }

    @MainActor func testLiveUploadAfterReplacementPreservesServerIDAndOnlyOneEntry() async {
        let h = Harness()
        let reading = h.reading()
        XCTAssertTrue(h.stack.saveChanges())
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForBgReplacements()
        let serverID = h.server.entries.first?["_id"] as? String
        // A live handoff/retry must coexist with a server-created historical upsert.
        UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading = .distantPast
        h.manager.uploadLatestBgReadings(lastConnectionStatusChangeTimeStamp: nil)
        await h.manager.waitForDirectBgUpload()
        XCTAssertEqual(h.server.requests.count, 2)
        XCTAssertEqual(h.server.entries.count, 1)
        XCTAssertEqual(h.server.entries.first?["_id"] as? String, serverID)
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, reading.timeStamp)
        XCTAssertEqual(reading.id.count, 24) // The local stable ID was never changed.
        await h.finish()
    }

    @MainActor func testReplacementWaitsForInFlightLiveValueBeforeWritingNewRevision() async {
        let h = Harness()
        let reading = h.reading()
        XCTAssertTrue(h.stack.saveChanges())
        let started = expectation(description: "live request")
        h.server.holdNextRequest { started.fulfill() }
        h.manager.uploadLatestBgReadings(lastConnectionStatusChangeTimeStamp: nil)
        await fulfillment(of: [started], timeout: 5)
        reading.calculatedValue = 140
        h.manager.replaceBgReadingsInNightscout(bgReadings: [reading])
        XCTAssertEqual(h.server.requests.count, 1)
        h.server.releaseHeld()
        await h.manager.waitForBgReplacements()
        XCTAssertEqual(h.server.requests.compactMap { $0.entries?.first?["sgv"] as? Int }, [110, 140])
        XCTAssertEqual(h.server.entries.first?["sgv"] as? Int, 140)
        await h.finish()
    }

    @MainActor func testSuppressedPendingBackfillIsNotReinsertedAfterExactDeletion() async throws {
        let h = Harness()
        let removed = h.reading(), retained = h.reading(10)
        XCTAssertTrue(h.stack.saveChanges())
        let started = expectation(description: "hold initial replacement")
        h.server.holdNextRequest { started.fulfill() }
        h.manager.replaceBgReadingsInNightscout(bgReadings: [retained])
        await fulfillment(of: [started], timeout: 5)
        h.manager.storeHistoricalBgReadingsInNightscout(bgReadings: [removed])
        h.manager.replaceBgReadingsInNightscout(bgReadings: [retained], timeStampsToDelete: [removed.timeStamp])
        h.server.releaseHeld()
        await h.manager.waitForBgReplacements()
        await h.manager.waitForHistoricalBgUpload()
        XCTAssertEqual(h.server.requests.map(\.method), ["POST", "DELETE", "POST"])
        XCTAssertNil(h.server.entry(at: removed.timeStamp.toMillisecondsAsInt64(), type: "sgv"))
        let remaining = try JSONDecoder().decode(NightscoutHistoricalQueue.self,
            from: XCTUnwrap(UserDefaults.standard.data(forKey: "nightscoutHistoricalReadings.v1")))
        XCTAssertTrue(remaining.entries.isEmpty)
        await h.finish()
    }

    @MainActor func testRestartReplaysLegacyQueueAfterLostReplyWithoutIDConflict() async throws {
        let h = Harness()
        let reading = h.reading()
        XCTAssertTrue(h.stack.saveChanges())
        h.server.failNextUploadAfterStoring = true
        h.manager.storeHistoricalBgReadingsInNightscout(bgReadings: [reading])
        await h.manager.waitForHistoricalBgUpload()
        let queued = try JSONDecoder().decode(NightscoutHistoricalQueue.self,
            from: XCTUnwrap(UserDefaults.standard.data(forKey: "nightscoutHistoricalReadings.v1")))
        XCTAssertEqual(queued.entries.map(\.id), [reading.id])
        let legacyPayload = try JSONSerialization.jsonObject(with: XCTUnwrap(queued.entries.first?.payload)) as? [String: Any]
        XCTAssertEqual(legacyPayload?["_id"] as? String, reading.id)
        let serverID = h.server.entries.first?["_id"] as? String
        let restarted = NightscoutSyncManager(coreDataManager: h.stack, messageHandler: nil,
            urlSession: h.session, observesSettings: false)
        restarted.uploadLatestBgReadings(lastConnectionStatusChangeTimeStamp: nil)
        await restarted.waitForHistoricalBgUpload()
        XCTAssertEqual(h.server.requests.count, 2)
        XCTAssertEqual(h.server.entries.count, 1)
        XCTAssertEqual(h.server.entries.first?["_id"] as? String, serverID)
        let confirmed = try JSONDecoder().decode(NightscoutHistoricalQueue.self,
            from: XCTUnwrap(UserDefaults.standard.data(forKey: "nightscoutHistoricalReadings.v1")))
        XCTAssertTrue(confirmed.entries.isEmpty)
        XCTAssertEqual(UserDefaults.standard.timeStampLatestNightscoutUploadedBgReading, .distantPast)
        await h.finish()
    }
}

private final class NightscoutHistoryServer {
    struct Request {
        let method: String
        let path: String
        let document: [String: Any]?
        let query: [URLQueryItem]
        let entries: [[String: Any]]?
    }
    let host = UUID().uuidString.lowercased() + ".invalid"
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var stored: [[String: Any]] = []
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return recorded }
    var entries: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return stored }
    var nextStatus: Int?
    var nextDeleteBody: Data?
    var failNextUploadAfterStoring = false
    var roundTreatmentTime: FloatingPointRoundingRule?
    private var onHeld: (() -> Void)?
    private var shouldHold: ((Request) -> Bool)?
    private var held: (() -> Void)?

    func holdNextRequest(matching predicate: @escaping (Request) -> Bool = { _ in true }, _ callback: @escaping () -> Void) {
        lock.lock(); onHeld = callback; shouldHold = predicate; lock.unlock()
    }
    func releaseHeld() { lock.lock(); let action = held; held = nil; lock.unlock(); action?() }
    func seed(_ entry: [String: Any]) { lock.lock(); stored.append(entry); lock.unlock() }
    func entry(at timestamp: Int64, type: String) -> [String: Any]? {
        entries.first { ($0["date"] as? NSNumber)?.int64Value == timestamp && $0["type"] as? String == type }
    }

    func receive(_ request: URLRequest, body: Data?, reply: @escaping (Int, Data?, Error?) -> Void) {
        let entries = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }
        let document = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let row = Request(method: request.httpMethod ?? "GET", path: request.url!.path, document: document,
                          query: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [], entries: entries)
        lock.lock()
        recorded.append(row)
        var status = nextStatus ?? 200
        nextStatus = nil
        var data = Data("[]".utf8)
        var failure: Error?
        if status == 200 && row.path == "/api/v1/treatments" && row.method == "POST", let payload = entries {
            var created = [[String: Any]]()
            for var entry in payload {
                entry["_id"] = "generated-\(stored.count + 1)"
                entry["created_at"] = entry["eventTime"]
                if let roundTreatmentTime, let value = entry["eventTime"] as? String,
                   let date = Date.fromISOString(value) {
                    let seconds = date.timeIntervalSince1970.rounded(roundTreatmentTime)
                    entry["created_at"] = Date(timeIntervalSince1970: seconds).ISOStringFromDate()
                }
                stored.append(entry)
                created.append(entry)
            }
            data = (try? JSONSerialization.data(withJSONObject: Array(created.reversed()))) ?? Data("[]".utf8)
            if failNextUploadAfterStoring { failNextUploadAfterStoring = false; failure = URLError(.timedOut) }
        } else if status == 200 && row.path == "/api/v1/treatments" && row.method == "PUT",
                  var record = document, let id = record["_id"] as? String {
            record["created_at"] = record["eventTime"]
            stored.removeAll { $0["_id"] as? String == id }
            stored.append(record)
        } else if status == 200 && row.method == "POST", let payload = entries {
            // Nightscout v1 storage contract: sysTime + type identifies the upsert;
            // $set without _id preserves an existing server ID and unrelated entry types.
            for entry in payload {
                if let index = stored.firstIndex(where: { $0["sysTime"] as? String == entry["sysTime"] as? String && $0["type"] as? String == entry["type"] as? String }) {
                    if let suppliedID = entry["_id"] as? String, suppliedID != stored[index]["_id"] as? String {
                        status = 500
                        data = Data("{\"description\":{\"code\":66}}".utf8)
                        break // MongoDB immutable _id conflict; never silently replace it.
                    }
                    stored[index].merge(entry) { _, new in new }
                } else {
                    var new = entry
                    if new["_id"] == nil { new["_id"] = UUID().uuidString }
                    stored.append(new)
                }
            }
            if failNextUploadAfterStoring { failNextUploadAfterStoring = false; failure = URLError(.timedOut) }
        }
        if status == 200 && row.method == "GET" {
            let id = row.query.first { $0.name == "find[_id]" }?.value
            data = (try? JSONSerialization.data(withJSONObject: stored.filter { id == nil || $0["_id"] as? String == id })) ?? Data("[]".utf8)
        }
        if status == 200 && row.method == "DELETE" {
            let type = row.query.first { $0.name == "find[type]" }?.value
            let timestamps = Set(row.query.filter { $0.name == "find[date][$in][]" }.compactMap(\.value))
            let before = stored.count
            if row.path.hasPrefix("/api/v1/treatments/") {
                stored.removeAll { $0["_id"] as? String == request.url!.lastPathComponent }
            } else if type == "sgv" && !timestamps.isEmpty {
                stored.removeAll { $0["type"] as? String == type && timestamps.contains(($0["date"] as? NSNumber)?.stringValue ?? "") }
            }
            data = nextDeleteBody ?? Data("{\"deletedCount\":\(before - stored.count)}".utf8)
            nextDeleteBody = nil
        }
        let complete = { reply(status, data, failure) }
        if let callback = onHeld, shouldHold?(row) == true {
            onHeld = nil; shouldHold = nil; held = complete; lock.unlock(); callback()
        } else { lock.unlock(); complete() }
    }
}

private final class NightscoutHistoryURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var servers: [String: NightscoutHistoryServer] = [:]
    static func register(_ server: NightscoutHistoryServer) { lock.lock(); servers[server.host] = server; lock.unlock() }
    static func unregister(_ server: NightscoutHistoryServer) { lock.lock(); servers.removeValue(forKey: server.host); lock.unlock() }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); let server = Self.servers[request.url?.host ?? ""]; Self.lock.unlock()
        guard let server else { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return }
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            body = data
        }
        server.receive(request, body: body) { [weak self] status, data, error in
            guard let self else { return }
            if let error { self.client?.urlProtocol(self, didFailWithError: error); return }
            let response = HTTPURLResponse(url: self.request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data ?? Data())
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
