//
//  NightscoutFollowerGapFillTests.swift
//  xdripTests
//
//  Created by Paul Plant on 13/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
import CoreData
@testable import xdrip

final class NightscoutFollowerGapFillTests: XCTestCase {
    private let site = "https://example.com"
    private let auditEnd = Date(timeIntervalSince1970: 2_000_000_000)

    @MainActor func testLegacyExerciseKeepsItsOwnIdentityWhenCarbsArrive() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sync = NightscoutSyncManager(coreDataManager: core, messageHandler: nil, observesSettings: false)
        let remote = TreatmentNSResponse.fromNightscout(dictionary: [
            "_id": "test", "created_at": "2026-01-01T10:00:00Z", "eventType": "Exercise",
            "duration": 23.0, "carbs": 12.0
        ])
        let exercise = try XCTUnwrap(remote.first { $0.eventType == .Exercise })
        let legacy = TreatmentEntry(id: "test-carbs", date: exercise.createdAt, value: 23, treatmentType: .Exercise,
                                    nightscoutEventType: "Exercise", enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertEqual(sync.reconcileDownloadedTreatments([exercise], against: [legacy]).inserted, 0)
        XCTAssertEqual(legacy.id, "test-carbs")
        let first = sync.reconcileDownloadedTreatments(remote, against: [legacy])
        XCTAssertEqual(first.inserted, 1)
        XCTAssertEqual(legacy.id, exercise.id)
        XCTAssertEqual(legacy.treatmentType, .Exercise)
        XCTAssertEqual(legacy.value, 23)
        XCTAssertTrue(core.saveChangesSynchronously())
        let rows = TreatmentEntryAccessor(coreDataManager: core).getLatestTreatmentsForNightscout(limit: 10)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.filter { $0.treatmentType == .Carbs }.map(\.value), [12])
        XCTAssertEqual(sync.reconcileDownloadedTreatments(remote, against: rows).inserted, 0)
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
    }

    @MainActor func testRescueMarkerRemainsPrivateWhenNightscoutAcknowledgesCarbs() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sync = NightscoutSyncManager(coreDataManager: core, messageHandler: nil, observesSettings: false)
        let entry = TreatmentEntry(date: auditEnd, value: 12, treatmentType: .Carbs, nightscoutEventType: nil,
                                   enteredBy: nil, notes: TherapyTreatment.rescueMarker,
                                   nsManagedObjectContext: core.mainManagedObjectContext)
        entry.localTreatmentUUID = UUID().uuidString
        entry.mealKindRaw = TreatmentMealKind.fast.rawValue
        XCTAssertTrue(core.saveChangesSynchronously())
        var document = entry.dictionaryRepresentationForNightscoutUpload()
        XCTAssertNil(document["notes"])
        document["_id"] = "rescue"
        document["created_at"] = document["eventTime"]
        let remote = TreatmentNSResponse.fromNightscout(dictionary: document as NSDictionary)
        let result = sync.reconcileDownloadedTreatments(remote, against: [entry])
        XCTAssertEqual(result.acknowledged, 1)
        XCTAssertEqual(result.inserted, 0)
        XCTAssertEqual(entry.id, "rescue-carbs")
        XCTAssertTrue(TherapyMetricsManager.isRescueCarbohydrate(entry))
        XCTAssertEqual(sync.reconcileDownloadedTreatments(remote, against: [entry]).inserted, 0)
        XCTAssertTrue(TherapyMetricsManager.isRescueCarbohydrate(entry))
    }

    @MainActor func testLostUploadReplyLinksExistingTreatmentBeforeInsertingOtherComponents() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sync = NightscoutSyncManager(coreDataManager: core, messageHandler: nil, observesSettings: false)
        let accessor = TreatmentEntryAccessor(coreDataManager: core)
        let entry = TreatmentEntry(date: auditEnd, value: 2, treatmentType: .Insulin,
                                   nightscoutEventType: nil, enteredBy: "xDrip4iOS Watch",
                                   notes: TreatmentEntry.manualWatchBolusNote, nsManagedObjectContext: core.mainManagedObjectContext)
        let uuid = UUID().uuidString
        entry.localTreatmentUUID = uuid
        XCTAssertTrue(core.saveChangesSynchronously())
        var document = entry.dictionaryRepresentationForNightscoutUpload()
        XCTAssertNil(document["notes"])
        document["_id"] = "remote"
        document["created_at"] = document["eventTime"]
        document["carbs"] = 20.0
        let remote = TreatmentNSResponse.fromNightscout(dictionary: document as NSDictionary)
        XCTAssertEqual(remote.count, 2)
        let result = sync.reconcileDownloadedTreatments(remote, against: [entry])
        XCTAssertEqual(result.acknowledged, 1)
        XCTAssertEqual(result.inserted, 1)
        XCTAssertTrue(core.saveChangesSynchronously())
        let rows = accessor.getLatestTreatmentsForNightscout(limit: 10)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.filter { $0.treatmentType == .Insulin }.map(\.objectID), [entry.objectID])
        XCTAssertEqual(rows.filter { $0.treatmentType == .Carbs }.map(\.value), [20])
        XCTAssertEqual(entry.id, "remote-insulin")
        XCTAssertTrue(entry.uploaded)
        XCTAssertEqual(entry.localTreatmentUUID, uuid)
        XCTAssertEqual(entry.notes, TreatmentEntry.manualWatchBolusNote)
        let repeated = sync.reconcileDownloadedTreatments(remote, against: rows)
        XCTAssertEqual(repeated.inserted, 0)
        XCTAssertEqual(repeated.acknowledged, 0)
        XCTAssertEqual(repeated.updated, 0)
        XCTAssertEqual(entry.notes, TreatmentEntry.manualWatchBolusNote)
    }

    @MainActor func testUploadRecoveryRequiresOneUnclaimedMatchFromTheSameWriter() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sync = NightscoutSyncManager(coreDataManager: core, messageHandler: nil, observesSettings: false)
        func local() -> TreatmentEntry {
            TreatmentEntry(date: auditEnd, value: 20, treatmentType: .Carbs, nightscoutEventType: nil,
                           enteredBy: "local", nsManagedObjectContext: core.mainManagedObjectContext)
        }
        func remote(_ id: String, writer: String = "local") -> TreatmentNSResponse {
            TreatmentNSResponse(id: id + "-carbs", createdAt: auditEnd, eventType: .Carbs, nightscoutEventType: "Carbs",
                                value: 20, valueSecondary: nil, enteredBy: writer, notes: nil)
        }
        let a = local(), b = local(), health = local(), watch = local(), planned = local()
        health.healthKitSampleUUID = UUID().uuidString
        watch.watchSourceUUID = UUID().uuidString
        planned.plannedMealStateRaw = TreatmentMealState.planned.rawValue
        let privateRows = [health, watch, planned]
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertEqual(sync.reconcileDownloadedTreatments([remote("other", writer: "different")], against: [a]).acknowledged, 0)
        XCTAssertEqual(sync.reconcileDownloadedTreatments([remote("ambiguous")], against: [a, b]).acknowledged, 0)
        XCTAssertEqual(sync.reconcileDownloadedTreatments([remote("left"), remote("right")], against: [a]).acknowledged, 0)
        XCTAssertEqual(sync.reconcileDownloadedTreatments([remote("exact")], against: privateRows + [a]).acknowledged, 1)
        XCTAssertEqual(a.id, "exact-carbs")
        XCTAssertEqual(sync.reconcileDownloadedTreatments([remote("exact")], against: [b]).acknowledged, 0)
        for row in privateRows + [b] {
            XCTAssertEqual(row.id, TreatmentEntry.EmptyId)
            XCTAssertFalse(row.uploaded)
        }
    }

    @MainActor func testLiveAndRecoveryGlucoseUnitsAndMixedDocuments() async throws {
        let data = NightscoutGlucoseFixture.documents
        let live = try XCTUnwrap(TreatmentNSResponse.arrayFromData(data))
        let expected = [100.0, 101.0, 5.0.mmolToMgdl(), 6.0.mmolToMgdl()].sorted()
        XCTAssertEqual(live.filter { $0.eventType == .BgCheck }.map(\.value).sorted(), expected)
        XCTAssertEqual(live.filter { $0.eventType == .Carbs }.map(\.value), [17])

        let defaults = UserDefaults.standard
        let keys = ["nightscoutUrl", "nightscoutPort"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) } }
        defaults.nightscoutUrl = "https://nightscout-glucose.invalid"
        defaults.nightscoutPort = 0
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NightscoutGlucoseFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let importer = NightscoutImportService(coreDataManager: core, session: session)
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T20:00:00Z"))
        let interval = DateInterval(start: start, duration: 60)
        _ = try await importer.mergeTreatments(in: interval)
        let repeated = try await importer.mergeTreatments(in: interval)
        XCTAssertEqual(repeated.treatmentsAdded, 0)
        let rows = TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil)
        // Historical import accepts an omitted unit as mg/dL. Live sync still requires one.
        XCTAssertEqual(rows.filter { $0.treatmentType == .BgCheck }.map(\.value).sorted(), (expected + [102.0]).sorted())
        XCTAssertEqual(rows.filter { $0.treatmentType == .Carbs }.map(\.value), [17])
    }

    func testInitialAuditCoversExactlySeventyTwoHours() {
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: nil,
            storedSite: nil,
            currentSite: site
        )

        XCTAssertTrue(window.isInitial)
        XCTAssertEqual(window.interval.end, auditEnd)
        XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testMatchingCheckpointUsesThirtyMinuteOverlap() {
        let checkpoint = auditEnd.addingTimeInterval(-4 * 60 * 60)
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: checkpoint,
            storedSite: site,
            currentSite: site
        )

        XCTAssertFalse(window.isInitial)
        XCTAssertEqual(window.interval.start, checkpoint.addingTimeInterval(-30 * 60))
        XCTAssertEqual(window.interval.end, auditEnd)
    }

    func testIncrementalAuditNeverExceedsSeventyTwoHours() {
        let oldCheckpoint = auditEnd.addingTimeInterval(-7 * 24 * 60 * 60)
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: oldCheckpoint,
            storedSite: site,
            currentSite: site
        )

        XCTAssertFalse(window.isInitial)
        XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testChangedSiteAndFutureCheckpointUseInitialWindow() {
        let changedSite = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: auditEnd.addingTimeInterval(-60),
            storedSite: "https://other.example.com",
            currentSite: site
        )
        let futureCheckpoint = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: auditEnd.addingTimeInterval(60),
            storedSite: site,
            currentSite: site
        )

        XCTAssertTrue(changedSite.isInitial)
        XCTAssertTrue(futureCheckpoint.isInitial)
        XCTAssertEqual(changedSite.interval.duration, 72 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(futureCheckpoint.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testInvalidCheckpointUsesInitialWindow() {
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: Date(timeIntervalSinceReferenceDate: .nan),
            storedSite: site,
            currentSite: site
        )

        XCTAssertTrue(window.isInitial)
        XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testExactlyFifteenMinuteGapIsIgnoredAndLargerGapIsFilled() {
        let start = auditEnd.addingTimeInterval(-60 * 60)
        let interval = DateInterval(start: start, end: auditEnd)
        let timestamps = [
            start,
            start.addingTimeInterval(15 * 60),
            start.addingTimeInterval(30 * 60 + 1),
            start.addingTimeInterval(45 * 60)
        ]

        let gaps = NightscoutFollowerGapFillService.gapFillIntervals(timestamps: timestamps, in: interval)

        XCTAssertEqual(gaps, [
            DateInterval(
                start: start.addingTimeInterval(15 * 60),
                end: start.addingTimeInterval(30 * 60 + 1)
            )
        ])
    }

    func testLeadingAndInternalGapsAreFilledButTrailingGapIsIgnored() {
        let start = auditEnd.addingTimeInterval(-60 * 60)
        let interval = DateInterval(start: start, end: auditEnd)
        let first = start.addingTimeInterval(20 * 60)
        let second = first.addingTimeInterval(5 * 60)
        let third = second.addingTimeInterval(20 * 60)

        let gaps = NightscoutFollowerGapFillService.gapFillIntervals(
            timestamps: [third, first, second],
            in: interval
        )

        XCTAssertEqual(gaps, [
            DateInterval(start: start, end: first),
            DateInterval(start: second, end: third)
        ])
    }

    func testEmptyLocalWindowFillsCompleteAuditInterval() {
        let interval = DateInterval(start: auditEnd.addingTimeInterval(-60 * 60), end: auditEnd)

        XCTAssertEqual(
            NightscoutFollowerGapFillService.gapFillIntervals(timestamps: [], in: interval),
            [interval]
        )
    }

    func testLegacyCheckpointMigratesAsGlucoseCoverageOnly() {
        let legacyEnd = auditEnd.addingTimeInterval(-60 * 60)

        let coverage = NightscoutFollowerGapFillService.migratedCoverage(
            storedCoverage: nil,
            legacyEnd: legacyEnd,
            legacySite: site,
            currentSite: site
        )

        XCTAssertEqual(coverage.site, site)
        XCTAssertEqual(coverage.bgReadingsEnd, legacyEnd)
        XCTAssertNil(coverage.treatmentsEnd)
        XCTAssertNil(coverage.deviceStatusEnd)
        XCTAssertNil(coverage.profilesEnd)
    }

    func testChangedSiteDoesNotMigrateLegacyCoverage() {
        let coverage = NightscoutFollowerGapFillService.migratedCoverage(
            storedCoverage: nil,
            legacyEnd: auditEnd.addingTimeInterval(-60),
            legacySite: "https://other.example.com",
            currentSite: site
        )

        XCTAssertEqual(coverage, .init(site: site))
    }

    func testFreshCoveragePlansAllEnabledResourcesForSeventyTwoHours() {
        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: .init(site: site),
            importsTreatments: true,
            importsStatus: true
        )

        XCTAssertEqual(Set(plan.windows.keys), Set(NightscoutFollowerGapFillService.Resource.allCases))
        for window in plan.windows.values {
            XCTAssertTrue(window.isInitial)
            XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
        }
    }

    func testExistingGlucoseCheckpointDoesNotSuppressInitialSparseRecovery() throws {
        let recent = auditEnd.addingTimeInterval(-5 * 60)
        let coverage = NightscoutFollowerGapFillService.CoverageState(
            site: site,
            bgReadingsEnd: recent
        )

        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: coverage,
            importsTreatments: true,
            importsStatus: true
        )

        XCTAssertNil(plan.windows[.bgReadings])
        XCTAssertEqual(try XCTUnwrap(plan.windows[.treatments]).interval.duration, 72 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(plan.windows[.deviceStatus]).interval.duration, 72 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(plan.windows[.profiles]).interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testIncrementalSparseRecoveryUsesThirtyMinuteOverlap() {
        let checkpoint = auditEnd.addingTimeInterval(-2 * 60 * 60)
        let coverage = NightscoutFollowerGapFillService.CoverageState(
            site: site,
            bgReadingsEnd: checkpoint,
            treatmentsEnd: checkpoint,
            deviceStatusEnd: checkpoint,
            profilesEnd: checkpoint
        )

        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: coverage,
            importsTreatments: true,
            importsStatus: true
        )

        for window in plan.windows.values {
            XCTAssertFalse(window.isInitial)
            XCTAssertEqual(window.interval.start, checkpoint.addingTimeInterval(-30 * 60))
            XCTAssertEqual(window.interval.end, auditEnd)
        }
    }

    func testPolicyGatesSparseResources() {
        let noTherapy = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: .init(site: site),
            importsTreatments: false,
            importsStatus: false
        )
        let treatmentsOnly = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: .init(site: site),
            importsTreatments: true,
            importsStatus: false
        )

        XCTAssertEqual(Set(noTherapy.windows.keys), [.bgReadings])
        XCTAssertEqual(Set(treatmentsOnly.windows.keys), [.bgReadings, .treatments])
    }

    func testRecentSuccessfulEndpointsAreCoalesced() {
        let recent = auditEnd.addingTimeInterval(-5 * 60)
        let coverage = NightscoutFollowerGapFillService.CoverageState(
            site: site,
            bgReadingsEnd: recent,
            treatmentsEnd: recent,
            deviceStatusEnd: recent,
            profilesEnd: recent
        )

        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: coverage,
            importsTreatments: true,
            importsStatus: true
        )

        XCTAssertTrue(plan.isEmpty)
    }

    func testProfileRecoveryIncludesBaselineAndInWindowChanges() {
        let start = auditEnd.addingTimeInterval(-72 * 60 * 60)
        let interval = DateInterval(start: start, end: auditEnd)

        func profile(id: String, startDate: Date) -> NightscoutProfile {
            var profile = NightscoutProfile()
            profile.id = id
            profile.startDate = startDate
            return profile
        }

        let old = profile(id: "old", startDate: start.addingTimeInterval(-48 * 60 * 60))
        let baseline = profile(id: "baseline", startDate: start.addingTimeInterval(-60 * 60))
        let firstChange = profile(id: "first", startDate: start.addingTimeInterval(60 * 60))
        let secondChange = profile(id: "second", startDate: auditEnd.addingTimeInterval(-60 * 60))
        let atEnd = profile(id: "end", startDate: auditEnd)

        let selected = NightscoutImportService.profilesForFollowerRecovery(
            [secondChange, old, atEnd, firstChange, baseline],
            in: interval
        )

        XCTAssertEqual(selected.map(\.id), ["baseline", "first", "second"])
    }
}

private final class NightscoutGlucoseFixture: URLProtocol {
    static let documents = Data("""
    [
      {"_id":"a","created_at":"2026-09-07T20:00:01Z","glucose":100,"units":"mg/dL"},
      {"_id":"b","created_at":"2026-09-07T20:00:02Z","glucose":101,"units":" MG/DL "},
      {"_id":"c","created_at":"2026-09-07T20:00:03Z","glucose":5,"units":"mmol/L"},
      {"_id":"d","created_at":"2026-09-07T20:00:04Z","glucose":6,"units":"mmol"},
      {"_id":"e","created_at":"2026-09-07T20:00:05Z","glucose":7,"units":"unknown","carbs":17},
      {"_id":"f","created_at":"2026-09-07T20:00:06Z","glucose":102},
      {"_id":"g","created_at":"2026-09-07T20:00:07Z","glucose":9,"units":42}
    ]
    """.utf8)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                                   headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.documents)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
