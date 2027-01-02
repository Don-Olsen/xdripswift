import XCTest
import CoreData
import HealthKit
import Combine
import UserNotifications
@testable import xdrip

private final class FakePhoneHealthAuthorizationStore: HealthKitAuthorizationStoring {
    var requests: [(share: Set<HKSampleType>?, read: Set<HKObjectType>?)] = []
    var requestCompletions: [@Sendable (Bool, Error?) -> Void] = []
    var statusRequests: [(share: Set<HKSampleType>, read: Set<HKObjectType>)] = []
    var sharing: [String: HKAuthorizationStatus] = [:]

    func requestAuthorization(toShare: Set<HKSampleType>?, read: Set<HKObjectType>?,
                              completion: @escaping @Sendable (Bool, Error?) -> Void) {
        requests.append((toShare, read))
        requestCompletions.append(completion)
    }

    func getRequestStatusForAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>,
                                          completion: @escaping @Sendable (HKAuthorizationRequestStatus, Error?) -> Void) {
        statusRequests.append((toShare, read))
        completion(.unnecessary, nil)
    }

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        sharing[type.identifier] ?? .notDetermined
    }
}

// Explicit instants make a sleeping Watch deterministic: ContinuousClock advances while the
// injected system-uptime values used by the other Bluetooth budgets can remain unchanged.
private let pendingConnectionTestEpoch = ContinuousClock().now
private func pendingConnectionTestInstant(_ seconds: TimeInterval) -> ContinuousClock.Instant {
    pendingConnectionTestEpoch.advanced(by: .milliseconds(Int64((seconds * 1_000).rounded())))
}

extension LibreWatchValuePipelineTests {
    func testPhoneStatusPreservesIndependentlyConfiguredFiniteChartThresholds() throws {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var status = displayStatusSnapshot(at: now)
        status["urgentLowLimitInMgDl"] = 90.0
        status["lowLimitInMgDl"] = 80.0
        status["highLimitInMgDl"] = 0.0
        status["urgentHighLimitInMgDl"] = -1.0
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(status, stream: .status, sessionID: nil, at: now, defaults: defaults))
        let saved = try XCTUnwrap(WatchPhoneSnapshotStore.stored(.status, defaults: defaults))
        XCTAssertEqual(saved["urgentLowLimitInMgDl"] as? Double, 90)
        XCTAssertEqual(saved["lowLimitInMgDl"] as? Double, 80)
        XCTAssertEqual(saved["highLimitInMgDl"] as? Double, 0)
        XCTAssertEqual(saved["urgentHighLimitInMgDl"] as? Double, -1)
        let invalidThresholds: [Any] = [Double.nan, Double.infinity, true, "80"]
        for invalid in invalidThresholds {
            var malformed = status
            malformed["generatedAt"] = now.addingTimeInterval(1).timeIntervalSince1970
            malformed["lowLimitInMgDl"] = invalid
            XCTAssertFalse(WatchPhoneSnapshotStore.accept(malformed, stream: .status, sessionID: nil, at: now, defaults: defaults))
        }
        XCTAssertEqual(WatchPhoneSnapshotStore.stored(.status, defaults: defaults)?["lowLimitInMgDl"] as? Double, 80)
    }

    func testUnscopedReinstalledPhoneSnapshotRequiresExplicitPhoneOwnedOptIn() {
        let (watch, watchSuite) = displaySnapshotDefaults()
        let (newPhone, phoneSuite) = displaySnapshotDefaults()
        defer { watch.removePersistentDomain(forName: watchSuite); newPhone.removePersistentDomain(forName: phoneSuite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let retainedWatchSession = UUID()
        let earlier = now.addingTimeInterval(-10)
        let previous = displayBGSnapshot(at: earlier, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: retainedWatchSession, at: earlier, defaults: watch))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(previous, stream: .bgReadings,
            sessionID: retainedWatchSession, at: now, defaults: watch))

        for stream in WatchPhoneSnapshotStore.Stream.allCases {
            let generation = WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: newPhone)
            let unscoped = stream == .bgReadings
                ? displayBGSnapshot(at: now, generation: generation)
                : displayStatusSnapshot(at: now, generation: generation)
            // Default/Watch-owned validation stays strict, including after a new installation.
            XCTAssertFalse(WatchPhoneSnapshotStore.isValid(unscoped, stream: stream,
                sessionID: retainedWatchSession, at: now))
            XCTAssertFalse(WatchPhoneSnapshotStore.accept(unscoped, stream: stream,
                sessionID: retainedWatchSession, at: now, defaults: watch))
            XCTAssertFalse(WatchPhoneSnapshotStore.accept(unscoped, stream: stream,
                sessionID: retainedWatchSession, allowUnscopedPhoneSession: false, at: now, defaults: watch))
            // WatchStateModel supplies true only for its already-committed .iphone owner.
            XCTAssertTrue(WatchPhoneSnapshotStore.isValid(unscoped, stream: stream,
                sessionID: retainedWatchSession, allowUnscopedPhoneSession: true, at: now))
            XCTAssertTrue(WatchPhoneSnapshotStore.accept(unscoped, stream: stream,
                sessionID: retainedWatchSession, allowUnscopedPhoneSession: true, at: now, defaults: watch))
        }
        let differentSession = displayBGSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: UUID(), at: now, defaults: newPhone))
        XCTAssertFalse(WatchPhoneSnapshotStore.isValid(differentSession, stream: .bgReadings,
            sessionID: retainedWatchSession, allowUnscopedPhoneSession: true, at: now))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(differentSession, stream: .bgReadings,
            sessionID: retainedWatchSession, allowUnscopedPhoneSession: true, at: now, defaults: watch))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(previous, stream: .bgReadings,
            sessionID: retainedWatchSession, allowUnscopedPhoneSession: true, at: now, defaults: watch))
    }
}

// Runtime decisions are pure so a foreground Watch takeover, authorization failure,
// and competing workout can be checked without starting HealthKit or WatchKit in XCTest.
extension LibreWatchValuePipelineTests {
    private func preferredWatchRuntime(
        userInitiated: Bool = true,
        active: Bool = true,
        owner: LibreWatchOwnership = .watch,
        authorized: Bool = true,
        workoutFailed: Bool = false,
        hasWorkout: Bool = false,
        hasExtended: Bool = false
    ) -> LibreWatchRuntimePolicy.StartAction {
        LibreWatchRuntimePolicy.preferredStart(
            userInitiatedTakeover: userInitiated,
            applicationIsActive: active,
            ownership: owner,
            healthKitAuthorized: authorized,
            workoutFailed: workoutFailed,
            hasWorkout: hasWorkout,
            hasExtended: hasExtended
        )
    }

    func testWatchTakeoverPrefersWorkoutOnlyWhenUserStartedItInForeground() {
        XCTAssertEqual(preferredWatchRuntime(), .workout)
        XCTAssertEqual(preferredWatchRuntime(userInitiated: false), .none)
        XCTAssertEqual(preferredWatchRuntime(active: false), .none)
        for owner: LibreWatchOwnership in [.iphone, .releasingToWatch, .releasingToPhone, .recovery] {
            XCTAssertEqual(preferredWatchRuntime(owner: owner), .none)
        }
    }

    func testWorkoutPermissionDenialAndStartFailureSelectPhysicalTherapyFallback() {
        XCTAssertEqual(preferredWatchRuntime(authorized: false), .extended)
        XCTAssertEqual(preferredWatchRuntime(workoutFailed: true), .extended)
        XCTAssertEqual(preferredWatchRuntime(authorized: false, workoutFailed: true), .extended)
        XCTAssertEqual(preferredWatchRuntime(userInitiated: false, authorized: false), .none)
        XCTAssertEqual(preferredWatchRuntime(active: false, workoutFailed: true), .none)
    }

    func testRuntimeSelectionNeverStartsASecondSessionWhileOneExists() {
        XCTAssertEqual(preferredWatchRuntime(hasWorkout: true), .none)
        XCTAssertEqual(preferredWatchRuntime(hasExtended: true), .none)
        XCTAssertEqual(preferredWatchRuntime(hasWorkout: true, hasExtended: true), .none)
        XCTAssertEqual(preferredWatchRuntime(authorized: false, hasWorkout: true), .none)
        XCTAssertEqual(preferredWatchRuntime(workoutFailed: true, hasExtended: true), .none)
    }

    func testBothRunningKindsEnableTheSameBackgroundRecoveryAndDeliveryWindow() {
        for kind: LibreWatchRuntimePolicy.RuntimeKind in [.workout, .extended] {
            let running = LibreWatchRuntimePolicy.executionIsAvailable(kind: kind)
            XCTAssertTrue(running)
            XCTAssertTrue(LibreWatchLifecyclePolicy.recoveryIsAllowed(
                applicationIsActive: false, extendedRuntimeIsRunning: running, ownership: .watch
            ))
            XCTAssertEqual(LibreWatchLifecyclePolicy.receivingExecutionBudget(
                applicationState: .background, extendedRuntimeIsRunning: running
            ), 180)
            XCTAssertEqual(LibreWatchLifecyclePolicy.noDataRecoveryDelay(
                applicationIsActive: false, extendedRuntimeIsRunning: running, ownership: .watch
            ), 180)
            XCTAssertNotEqual(LibreWatchLifecyclePolicy.reconnectFallbackAction(
                deadline: receivedAt.addingTimeInterval(30), now: receivedAt,
                applicationIsActive: false, extendedRuntimeIsRunning: running, ownership: .watch
            ), .noAdditionalWork)
        }
        for kind: LibreWatchRuntimePolicy.RuntimeKind in [.none, .startingWorkout, .pausedWorkout, .startingExtended] {
            XCTAssertFalse(LibreWatchRuntimePolicy.executionIsAvailable(kind: kind))
        }
    }

    func testWorkoutStartupTimeoutUsesAwakeTimeAndLeavesRoomForLateRunningState() {
        XCTAssertFalse(LibreWatchRuntimePolicy.workoutNonRunningIsOverdue(
            sinceUptime: nil, nowUptime: 130
        ))
        XCTAssertFalse(LibreWatchRuntimePolicy.workoutNonRunningIsOverdue(
            sinceUptime: 100, nowUptime: 129.9
        ))
        // A long wall-clock sleep does not advance systemUptime by 30 seconds.
        XCTAssertFalse(LibreWatchRuntimePolicy.workoutNonRunningIsOverdue(
            sinceUptime: 100, nowUptime: 105
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.workoutNonRunningIsOverdue(
            sinceUptime: 100, nowUptime: 130
        ))
        XCTAssertFalse(LibreWatchRuntimePolicy.workoutNonRunningIsOverdue(
            sinceUptime: 100, nowUptime: 99
        ))
    }

    func testWorkoutEndsForReturnSensorChangeSessionEndAndAtFifteenPercentBattery() {
        XCTAssertFalse(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, sensorChanged: false, watchSessionEnded: false, batteryLevel: nil
        ), "An unavailable battery reading must not terminate the sensor session")
        XCTAssertFalse(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, sensorChanged: false, watchSessionEnded: false, batteryLevel: 0.1501
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, sensorChanged: false, watchSessionEnded: false, batteryLevel: 0.15
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, batteryLevel: Double(Float(0.15))
        ), "The 15% threshold must survive WKInterfaceDevice's Float representation")
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, sensorChanged: false, watchSessionEnded: false, batteryLevel: 0.10
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .releasingToPhone, sensorChanged: false, watchSessionEnded: false, batteryLevel: nil
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .iphone, sensorChanged: false, watchSessionEnded: false, batteryLevel: nil
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, sensorChanged: true, watchSessionEnded: false, batteryLevel: nil
        ))
        XCTAssertTrue(LibreWatchRuntimePolicy.shouldStop(
            ownership: .watch, sensorChanged: false, watchSessionEnded: true, batteryLevel: nil
        ))
    }

    func testUnexpectedWorkoutEndCanRetryOnlyOnForegroundAndNeverAfterCompetingWorkout() {
        XCTAssertTrue(LibreWatchRuntimePolicy.mayRestartWorkout(
            afterCompetingWorkout: false, applicationIsActive: true, ownership: .watch
        ))
        XCTAssertFalse(LibreWatchRuntimePolicy.mayRestartWorkout(
            afterCompetingWorkout: true, applicationIsActive: true, ownership: .watch
        ))
        XCTAssertFalse(LibreWatchRuntimePolicy.mayRestartWorkout(
            afterCompetingWorkout: false, applicationIsActive: false, ownership: .watch
        ))
        for owner: LibreWatchOwnership in [.iphone, .releasingToPhone, .releasingToWatch, .recovery] {
            XCTAssertFalse(LibreWatchRuntimePolicy.mayRestartWorkout(
                afterCompetingWorkout: false, applicationIsActive: true, ownership: owner
            ))
        }
    }
}

// Tests exercise the production shared storage/validation/expiry helpers, not a copied policy.
extension LibreWatchValuePipelineTests {
    private func displaySnapshotDefaults() -> (UserDefaults, String) {
        let suite = "WatchPhoneSnapshotTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func displayBGSnapshot(at date: Date, value: Double = 123,
                                   generation: [String: Any]? = nil) -> [String: Any] {
        let payload: [String: Any] = ["generatedAt": date.timeIntervalSince1970,
            "bgReadingValues": [value, 120.0],
            "bgReadingDatesAsDouble": [date.timeIntervalSince1970 - 10, date.timeIntervalSince1970 - 70],
            "slopeOrdinal": 4, "deltaValueInUserUnit": 3.0]
        return generation.map { WatchPhoneSnapshotStore.attaching($0, to: payload) } ?? payload
    }

    private func displayStatusSnapshot(at date: Date, generation: [String: Any]? = nil) -> [String: Any] {
        let payload: [String: Any] = ["generatedAt": date.timeIntervalSince1970,
            "isMgDl": true, "isMaster": true, "keepAliveIsDisabled": false,
            "urgentLowLimitInMgDl": 60.0, "lowLimitInMgDl": 80.0,
            "highLimitInMgDl": 170.0, "urgentHighLimitInMgDl": 250.0,
            "sensorAgeInMinutes": 100.0, "sensorMaxAgeInMinutes": 14400.0]
        return generation.map { WatchPhoneSnapshotStore.attaching($0, to: payload) } ?? payload
    }

    private func complicationSnapshot(at date: Date,
                                      source: ComplicationReadingSource = .phone) -> ComplicationSharedUserDefaultsModel {
        ComplicationSharedUserDefaultsModel(bgReadingValues: [123, 120],
            bgReadingDatesAsDouble: [date.timeIntervalSince1970, date.timeIntervalSince1970 - 60],
            isMgDl: true, slopeOrdinal: 4, deltaValueInUserUnit: 3,
            urgentLowLimitInMgDl: 60, lowLimitInMgDl: 80, highLimitInMgDl: 170,
            urgentHighLimitInMgDl: 250, keepAliveIsDisabled: false, readingSource: source)
    }

    func testPhoneDeltaNeedsComparableReadingsAndKeepsTheReportedUnit() {
        let time = 10_000.0
        XCTAssertNil(WatchGlucoseDelta.fromPhone(0, valuesMgDl: [120], dates: [time]))
        XCTAssertNil(WatchGlucoseDelta.fromPhone(-3.3, valuesMgDl: [90, 150], dates: [time, time - 30 * 60]))
        XCTAssertNil(WatchGlucoseDelta.fromPhone(0.2, valuesMgDl: [124, 120], dates: [time, time]))
        XCTAssertNil(WatchGlucoseDelta.fromPhone(6, valuesMgDl: [221, 120], dates: [time, time - 60]))
        XCTAssertNil(WatchGlucoseDelta.fromPhone(nil, valuesMgDl: [120, 120], dates: [time, time - 60]))

        let validDates = [time, time - 60]
        XCTAssertEqual(WatchGlucoseDelta.fromPhone(0, valuesMgDl: [120, 120], dates: validDates), 0)
        XCTAssertEqual(WatchGlucoseDelta.fromPhone(100, valuesMgDl: [220, 120], dates: validDates), 100)
        XCTAssertEqual(WatchGlucoseDelta.fromPhone(-0.3, valuesMgDl: [115, 120, 140],
                                                  dates: [time, time - 5 * 60, time - 60 * 60]), -0.3)
        XCTAssertEqual(WatchGlucoseDelta.fromPhone(4, valuesMgDl: [124, 120], dates: [time, time - 21 * 60]), 4)
        XCTAssertNil(WatchGlucoseDelta.fromPhone(4, valuesMgDl: [124, 120], dates: [time, time - 21 * 60 - 1]))
    }

    func testLegacyPhoneSnapshotKeepsGlucoseWhenRestoringUnknownDeltaAndThenMeasuredZero() throws {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var publication = ComplicationPublicationState()
        for index in 0...1 {
            let hasPrevious = index == 1
            let now = start.addingTimeInterval(TimeInterval(index * 60))
            let dates = hasPrevious ? [now.timeIntervalSince1970, start.timeIntervalSince1970] : [now.timeIntervalSince1970]
            let values = hasPrevious ? [120.0, 120.0] : [120.0]
            var legacy = displayBGSnapshot(at: now)
            legacy["bgReadingDatesAsDouble"] = dates
            legacy["bgReadingValues"] = values
            legacy["deltaValueInUserUnit"] = 0.0
            XCTAssertTrue(WatchPhoneSnapshotStore.accept(legacy, stream: .bgReadings, sessionID: nil,
                                                         at: now, defaults: defaults))
            let stored = try XCTUnwrap(WatchPhoneSnapshotStore.stored(.bgReadings, defaults: defaults))
            let storedValues = try XCTUnwrap(stored["bgReadingValues"] as? [Double])
            let storedDates = try XCTUnwrap(stored["bgReadingDatesAsDouble"] as? [Double])
            var model = complicationSnapshot(at: now)
            model.isMgDl = false
            model.bgReadingValues = storedValues
            model.bgReadingDatesAsDouble = storedDates
            model.deltaValueInUserUnit = WatchGlucoseDelta.fromPhone(stored["deltaValueInUserUnit"] as? Double,
                                                                     valuesMgDl: storedValues, dates: storedDates)
            var written: Data?
            XCTAssertTrue(publication.publishIfChanged(model, at: now, write: { written = $0 }, reload: {}))
            let restored = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(written))
            XCTAssertTrue(restored.readingIsCurrent(at: now))
            XCTAssertEqual(restored.bgReadingValues, values)
            XCTAssertEqual(restored.bgReadingDatesAsDouble, dates)
            XCTAssertEqual(WatchGlucoseDelta.formatted(restored.deltaValueInUserUnit, isMgDl: false),
                           hasPrevious ? "+0.0" : nil)
        }
    }

    func testOldComplicationCacheWithOneReadingDropsOnlyTheUnverifiedPhoneDelta() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for source: ComplicationReadingSource? in [nil, .phone, .directLibre] {
            var cached = complicationSnapshot(at: now)
            cached.bgReadingValues = [120]
            cached.bgReadingDatesAsDouble = [now.timeIntervalSince1970]
            cached.readingSource = source
            // Direct Libre can supply a separate delta even if only its latest point was cached.
            cached.deltaValueInUserUnit = source == .directLibre ? -4 : 0
            let restored = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(JSONEncoder().encode(cached)))
            XCTAssertEqual(restored.deltaValueInUserUnit, source == .directLibre ? -4 : nil)
            XCTAssertEqual(restored.bgReadingValues, [120])
            XCTAssertEqual(restored.readingSource, source)
            XCTAssertTrue(restored.readingIsCurrent(at: now))
        }
    }

    func testComplicationUnchangedStatusPublishesOnceAndWritesBeforeReload() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = complicationSnapshot(at: now)
        var publication = ComplicationPublicationState()
        var written: Data?
        var events: [String] = []
        for seconds in [0.0, 1, 15, 60] {
            let published = publication.publishIfChanged(model, at: now.addingTimeInterval(seconds), write: {
                written = $0
                events.append("write")
            }, reload: {
                XCTAssertNotNil(written, "WidgetKit must reload only after the new payload is stored")
                events.append("reload")
            })
            XCTAssertEqual(published, seconds == 0)
        }
        XCTAssertEqual(events, ["write", "reload"])
        XCTAssertEqual(try JSONDecoder().decode(ComplicationSharedUserDefaultsModel.self, from: XCTUnwrap(written)), model)
    }

    func testComplicationEveryDisplayedInputAndHistoricalPointInvalidatesPublication() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let initial = complicationSnapshot(at: now)
        let changes: [(String, (inout ComplicationSharedUserDefaultsModel) -> Void)] = [
            ("latest glucose", { $0.bgReadingValues[0] += 1 }),
            ("historical glucose", { $0.bgReadingValues[1] += 1 }),
            ("latest date", { $0.bgReadingDatesAsDouble[0] += 1 }),
            ("historical date", { $0.bgReadingDatesAsDouble[1] -= 1 }),
            ("units", { $0.isMgDl = false }),
            ("slope", { $0.slopeOrdinal = 3 }),
            ("delta", { $0.deltaValueInUserUnit = 4 }),
            ("missing delta", { $0.deltaValueInUserUnit = nil }),
            ("urgent low", { $0.urgentLowLimitInMgDl += 1 }),
            ("low", { $0.lowLimitInMgDl += 1 }),
            ("high", { $0.highLimitInMgDl += 1 }),
            ("urgent high", { $0.urgentHighLimitInMgDl += 1 }),
            ("disabled", { $0.keepAliveIsDisabled = true }),
            ("source", { $0.readingSource = .directLibre }),
            ("legacy source", { $0.readingSource = nil })
        ]
        for (name, change) in changes {
            var publication = ComplicationPublicationState()
            var writes = 0
            var reloads = 0
            XCTAssertTrue(publication.publishIfChanged(initial, at: now,
                write: { _ in writes += 1 }, reload: { reloads += 1 }), name)
            var changed = initial
            change(&changed)
            XCTAssertTrue(publication.publishIfChanged(changed, at: now,
                write: { _ in writes += 1 }, reload: { reloads += 1 }), name)
            XCTAssertFalse(publication.publishIfChanged(changed, at: now,
                write: { _ in writes += 1 }, reload: { reloads += 1 }), name)
            XCTAssertEqual(writes, 2, name)
            XCTAssertEqual(reloads, 2, name)
        }
    }

    func testComplicationRestartStillPublishesRestoredUnchangedSnapshot() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = complicationSnapshot(at: now)
        var previous = ComplicationPublicationState()
        var stored: Data?
        XCTAssertTrue(previous.publishIfChanged(model, at: now, write: { stored = $0 }, reload: {}))
        let restored = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(stored))
        var restarted = ComplicationPublicationState()
        var reloads = 0
        XCTAssertTrue(restarted.publishIfChanged(restored, at: now,
            write: { stored = $0 }, reload: { reloads += 1 }))
        XCTAssertEqual(reloads, 1)
    }

    func testComplicationFreshnessTransitionReloadsAndPreservesScheduledExpiry() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sourceLifetimes: [(ComplicationReadingSource, TimeInterval)] = [(.directLibre, 180), (.phone, 1200)]
        for (source, lifetime) in sourceLifetimes {
            let model = complicationSnapshot(at: now, source: source)
            var publication = ComplicationPublicationState()
            var writes = 0
            var reloads = 0
            func publish(at date: Date) -> Bool {
                publication.publishIfChanged(model, at: date,
                    write: { _ in writes += 1 }, reload: { reloads += 1 })
            }
            XCTAssertTrue(publish(at: now))
            XCTAssertEqual(model.timelineDates(startingAt: now), [now, now.addingTimeInterval(lifetime + 0.001)])
            XCTAssertFalse(publish(at: now.addingTimeInterval(lifetime)))
            let expiredAt = now.addingTimeInterval(lifetime + 0.001)
            XCTAssertTrue(publish(at: expiredAt))
            XCTAssertEqual(model.timelineDates(startingAt: expiredAt), [expiredAt])
            XCTAssertFalse(publish(at: now.addingTimeInterval(lifetime + 30)))
            XCTAssertTrue(publish(at: now), "A clock correction back to a current reading is also a presentation change")
            XCTAssertEqual(writes, 3)
            XCTAssertEqual(reloads, 3)
        }
    }

    func testComplicationEncodingFailureDoesNotReloadOrConsumeLaterValidPublication() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let initial = complicationSnapshot(at: now)
        var publication = ComplicationPublicationState()
        var writes = 0
        var reloads = 0
        func publish(_ model: ComplicationSharedUserDefaultsModel) -> Bool {
            publication.publishIfChanged(model, at: now,
                write: { _ in writes += 1 }, reload: { reloads += 1 })
        }
        var invalid = initial
        invalid.deltaValueInUserUnit = .infinity
        XCTAssertFalse(publish(invalid))
        XCTAssertFalse(publish(invalid))
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(reloads, 0)
        XCTAssertTrue(publish(initial))
        XCTAssertFalse(publish(invalid))
        XCTAssertFalse(publish(initial), "A failed encoding must not replace the last successful snapshot")
        var corrected = initial
        corrected.deltaValueInUserUnit = 4
        XCTAssertTrue(publish(corrected))
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(reloads, 2)
    }

    func testDisplayedDirectProvenanceKeepsThreeMinuteExpiryAcrossPersistence() throws {
        let measuredAt = Date(timeIntervalSince1970: 1_800_000_000)
        var cached = ComplicationSharedUserDefaultsModel(bgReadingValues: [123],
            bgReadingDatesAsDouble: [measuredAt.timeIntervalSince1970], isMgDl: true,
            slopeOrdinal: 4, deltaValueInUserUnit: 3, urgentLowLimitInMgDl: 60,
            lowLimitInMgDl: 80, highLimitInMgDl: 170, urgentHighLimitInMgDl: 250,
            keepAliveIsDisabled: false, readingSource: .directLibre)
        // Physical ownership is deliberately absent from the measurement expiry model.
        let restored = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(JSONEncoder().encode(cached)))
        XCTAssertEqual(restored.latestReadingDate, measuredAt)
        XCTAssertEqual(restored.readingSource, .directLibre)
        XCTAssertTrue(restored.readingIsCurrent(at: measuredAt.addingTimeInterval(180)))
        XCTAssertFalse(restored.readingIsCurrent(at: measuredAt.addingTimeInterval(181)))
        XCTAssertFalse(ComplicationReadingSource.directLibre.isCurrent(measuredAt: measuredAt, at: measuredAt.addingTimeInterval(181)))
        cached.readingSource = .phone // A validated phone replacement uses its own source window.
        XCTAssertTrue(cached.readingIsCurrent(at: measuredAt.addingTimeInterval(181)))
    }

    func testPhoneBGRejectsOutOfOrderAndAllowsNewerSnapshotCorrection() throws {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a = displayBGSnapshot(at: now.addingTimeInterval(-5), generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now.addingTimeInterval(-5), defaults: defaults))
        let b = displayBGSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: defaults))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(b, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(a, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        var correction = displayBGSnapshot(at: now, value: 125, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: defaults))
        correction["generatedAt"] = now.addingTimeInterval(1).timeIntervalSince1970
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(correction, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        XCTAssertEqual((WatchPhoneSnapshotStore.stored(.bgReadings, defaults: defaults)?["bgReadingValues"] as? [Double])?.first, 125)
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(correction, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
    }

    func testStatusOrderingDoesNotConsumeIndependentBGWatermark() {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let bg = displayBGSnapshot(at: now.addingTimeInterval(-10), generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now.addingTimeInterval(-10), defaults: defaults))
        let a = displayStatusSnapshot(at: now.addingTimeInterval(-5), generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now.addingTimeInterval(-5), defaults: defaults))
        let b = displayStatusSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: defaults))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(b, stream: .status, sessionID: nil, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(a, stream: .status, sessionID: nil, at: now, defaults: defaults))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(bg, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
    }

    func testPhoneSnapshotAndWatermarkRestoreTogetherAfterRestart() throws {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firstGeneration = WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: defaults)
        let bg = displayBGSnapshot(at: now, value: 147, generation: firstGeneration)
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(bg, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        let restarted = try XCTUnwrap(UserDefaults(suiteName: suite))
        let restored = try XCTUnwrap(WatchPhoneSnapshotStore.stored(.bgReadings, defaults: restarted))
        XCTAssertTrue(WatchPhoneSnapshotStore.isValid(restored, stream: .bgReadings, sessionID: nil, at: now))
        XCTAssertEqual(restored["bgReadingValues"] as? [Double], [147, 120])
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(bg, stream: .bgReadings, sessionID: nil, at: now, defaults: restarted))
        let next = WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: restarted)
        XCTAssertEqual(next["installationID"] as? String, firstGeneration["installationID"] as? String)
        XCTAssertEqual(next["revision"] as? String, "2")
    }

    func testNewPhoneInstallationRetiresOldSnapshotsAcrossBothStreams() throws {
        let (watch, watchSuite) = displaySnapshotDefaults()
        let (newPhone, phoneSuite) = displaySnapshotDefaults()
        defer { watch.removePersistentDomain(forName: watchSuite); newPhone.removePersistentDomain(forName: phoneSuite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = displayBGSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: watch))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(old, stream: .bgReadings, sessionID: nil, at: now, defaults: watch))
        let later = now.addingTimeInterval(10)
        let newStatus = displayStatusSnapshot(at: later, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: later, defaults: newPhone))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(newStatus, stream: .status, sessionID: nil, at: later, defaults: watch))
        XCTAssertNil(WatchPhoneSnapshotStore.stored(.bgReadings, defaults: watch))
        let oldPhoneDelayed = displayBGSnapshot(at: later, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: later, defaults: watch))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(oldPhoneDelayed, stream: .bgReadings, sessionID: nil, at: later, defaults: watch))
        let newBG = displayBGSnapshot(at: later, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: later, defaults: newPhone))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(newBG, stream: .bgReadings, sessionID: nil, at: later, defaults: watch))
    }

    func testSnapshotSessionChangeRejectsPriorSensorSession() {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let oldSession = UUID(), newSession = UUID()
        let old = displayBGSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: oldSession, at: now, defaults: defaults))
        let current = displayBGSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: newSession, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(old, stream: .bgReadings, sessionID: newSession, at: now, defaults: defaults))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(current, stream: .bgReadings, sessionID: newSession, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.isValid(current, stream: .bgReadings, sessionID: nil, at: now))
    }

    func testLegacySnapshotsRemainMonotonicAndCannotDowngradeVersionedPhone() {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a = displayBGSnapshot(at: now.addingTimeInterval(-10))
        let b = displayBGSnapshot(at: now.addingTimeInterval(-5))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(b, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(a, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        let versioned = displayBGSnapshot(at: now, generation:
            WatchPhoneSnapshotStore.nextGeneration(sessionID: nil, at: now, defaults: defaults))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(versioned, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(displayBGSnapshot(at: now.addingTimeInterval(1)), stream: .bgReadings,
            sessionID: nil, at: now, defaults: defaults))
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(displayStatusSnapshot(at: now), stream: .status,
            sessionID: nil, at: now, defaults: defaults))
    }

    func testInvalidPhoneArraysNeverAdvanceSnapshotOrInventGlucose() {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let valid = displayBGSnapshot(at: now)
        var missing = valid; missing.removeValue(forKey: "bgReadingValues")
        var mismatch = valid; mismatch["bgReadingValues"] = [123.0]
        var empty = valid; empty["bgReadingValues"] = [Double](); empty["bgReadingDatesAsDouble"] = [Double]()
        var nonfinite = valid; nonfinite["bgReadingValues"] = [Double.nan, 120]
        var future = valid; future["bgReadingDatesAsDouble"] = [now.timeIntervalSince1970 + 21, now.timeIntervalSince1970]
        var unsorted = valid; unsorted["bgReadingDatesAsDouble"] = [now.timeIntervalSince1970 - 70, now.timeIntervalSince1970 - 10]
        var boolean = valid; boolean["bgReadingValues"] = [true, false]
        for bad in [missing, mismatch, empty, nonfinite, future, unsorted, boolean] {
            XCTAssertFalse(WatchPhoneSnapshotStore.accept(bad, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
            XCTAssertNil(WatchPhoneSnapshotStore.stored(.bgReadings, defaults: defaults))
        }
        XCTAssertFalse(WatchPhoneSnapshotStore.accept(valid, stream: .bgReadings, sessionID: nil,
            displayedReadingDate: now, at: now, defaults: defaults))
        XCTAssertTrue(WatchPhoneSnapshotStore.accept(valid, stream: .bgReadings, sessionID: nil, at: now, defaults: defaults))
    }
}

private final class LibreWatchOwnershipPublicationFixture {
    @Published var ownership: LibreWatchOwnership = .iphone
}

extension LibreWatchValuePipelineTests {
    func testSubmittedPhoneReturnKeepsUnknownOutcomeAndCutoffThroughRestart() throws {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var pending = LibreWatchPhoneReturnTransaction(session: session, cutoff: receivedAt, startingRevision: 11)
        pending.wasSubmitted = true
        LibreWatchSessionStore.saveSession(session, defaults: defaults)
        LibreWatchSessionStore.saveOwnership(.releasingToPhone, defaults: defaults)
        LibreWatchSessionStore.savePhoneReturn(pending, defaults: defaults)
        let restarted = try XCTUnwrap(UserDefaults(suiteName: suite))
        let restored = try XCTUnwrap(LibreWatchSessionStore.loadPhoneReturn(defaults: restarted))
        XCTAssertEqual(restored, pending)
        for _ in 0..<4 {
            XCTAssertEqual(restored.resolution(for: .unknown,
                currentSession: LibreWatchSessionStore.loadSession(defaults: restarted),
                ownership: LibreWatchSessionStore.loadOwnership(defaults: restarted), acceptedRevision: 11), .pending)
            XCTAssertEqual(restored.resolution(for: .notSent, currentSession: session,
                ownership: .releasingToPhone, acceptedRevision: 11), .pending)
        }
        XCTAssertEqual(restored.cutoff, receivedAt)
        XCTAssertEqual(restored.id, pending.id)
    }

    func testPhoneReturnRequiresDefiniteResponseOrNewerAuthoritativePhoneOwner() {
        var pending = LibreWatchPhoneReturnTransaction(session: session, cutoff: receivedAt, startingRevision: 11)
        XCTAssertEqual(pending.resolution(for: .notSent, currentSession: session,
            ownership: .releasingToPhone, acceptedRevision: 11), .watch, "Nothing was submitted: local retry is safe")
        pending.wasSubmitted = true
        XCTAssertEqual(pending.resolution(for: .unknown, currentSession: session,
            ownership: .releasingToPhone, acceptedRevision: 99), .pending, "A revision alone is not a release receipt")
        XCTAssertEqual(pending.resolution(for: .unknown, currentSession: session,
            ownership: .iphone, acceptedRevision: 11), .obsolete, "An equal/old snapshot must not resolve this transaction")
        XCTAssertEqual(pending.resolution(for: .unknown, currentSession: session,
            ownership: .iphone, acceptedRevision: 12), .phone)
        XCTAssertEqual(pending.resolution(for: .accepted, currentSession: session,
            ownership: .releasingToPhone, acceptedRevision: 11), .phone)
        XCTAssertEqual(pending.resolution(for: .rejectedByWatchOwner, currentSession: session,
            ownership: .releasingToPhone, acceptedRevision: 11), .watch)
    }

    func testPhoneReturnReplyClassificationNeverReclaimsFromAmbiguousOrWrongSessionReply() {
        let pending = LibreWatchPhoneReturnTransaction(session: session, cutoff: receivedAt, startingRevision: 11)
        let replies: [(Bool, LibreWatchOwnership?, LibreWatchDeliveryOutcome?, LibreWatchPhoneReturnTransaction.Resolution)] = [
            (true, .iphone, nil, .phone),
            (false, .watch, .wrongOwnership, .watch),
            (false, .watch, .invalidPayload, .watch),
            (false, .watch, .wrongSession, .pending),
            (false, .iphone, .invalidPayload, .pending),
            (true, .watch, nil, .pending),
            (false, nil, nil, .pending)
        ]
        for (success, owner, outcome, expected) in replies {
            let response = LibreWatchPhoneReturnTransaction.response(success: success, owner: owner, outcome: outcome)
            XCTAssertEqual(pending.resolution(for: response, currentSession: session,
                ownership: .releasingToPhone, acceptedRevision: 11), expected)
        }
    }

    func testPhoneReturnRejectsChangedSessionAndChangedSensorWithSameSessionID() {
        let current = session
        let pending = LibreWatchPhoneReturnTransaction(session: current, cutoff: receivedAt, startingRevision: 11)
        func replacement(id: UUID, uid: Data) -> LibreWatchDirectSession {
            LibreWatchDirectSession(id: id, createdAt: current.createdAt, sensorUID: uid,
                patchInfo: current.patchInfo, sensorSerialNumber: current.sensorSerialNumber,
                sensorTypeRawValue: current.sensorTypeRawValue, expectedPeripheralName: current.expectedPeripheralName,
                unlockCode: current.unlockCode, unlockCount: current.unlockCount, algorithmParameters: current.algorithmParameters)
        }
        for changed in [replacement(id: UUID(), uid: current.sensorUID),
                        replacement(id: current.id, uid: Data([8, 7, 6, 5, 4, 3, 2, 1]))] {
            XCTAssertFalse(pending.matches(changed))
            XCTAssertEqual(pending.resolution(for: .accepted, currentSession: changed,
                ownership: .releasingToPhone, acceptedRevision: 12), .obsolete)
        }
        XCTAssertEqual(pending.resolution(for: .accepted, currentSession: nil,
            ownership: .releasingToPhone, acceptedRevision: 12), .obsolete)
    }

    func testInterruptedPhoneReturnCleanupRetainsResolvedOwnerAndDoesNotReclaimWatch() throws {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var pending = LibreWatchPhoneReturnTransaction(session: session, cutoff: receivedAt, startingRevision: 11)
        pending.wasSubmitted = true
        LibreWatchSessionStore.saveSession(session, defaults: defaults)
        LibreWatchSessionStore.savePhoneReturn(pending, defaults: defaults)
        LibreWatchSessionStore.saveHandoffRevision(12, defaults: defaults)
        LibreWatchSessionStore.saveOwnership(.iphone, defaults: defaults)
        // Simulate termination before the redundant transaction record is removed.
        let restored = try XCTUnwrap(LibreWatchSessionStore.loadPhoneReturn(defaults: defaults))
        XCTAssertEqual(restored.resolution(for: .unknown, currentSession: LibreWatchSessionStore.loadSession(defaults: defaults),
            ownership: LibreWatchSessionStore.loadOwnership(defaults: defaults), acceptedRevision: 12), .phone)
        LibreWatchSessionStore.savePhoneReturn(nil, defaults: defaults)
        XCTAssertNil(LibreWatchSessionStore.loadPhoneReturn(defaults: defaults))
        XCTAssertEqual(LibreWatchSessionStore.loadOwnership(defaults: defaults), .iphone)
    }

    func testPhoneReturnPersistenceIsOptionalAndSessionClearRemovesIt() {
        let (defaults, suite) = displaySnapshotDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(LibreWatchSessionStore.loadPhoneReturn(defaults: defaults))
        LibreWatchSessionStore.savePhoneReturn(.init(session: session, cutoff: receivedAt, startingRevision: 1), defaults: defaults)
        XCTAssertNotNil(LibreWatchSessionStore.loadPhoneReturn(defaults: defaults))
        LibreWatchSessionStore.clear(defaults: defaults)
        XCTAssertNil(LibreWatchSessionStore.loadPhoneReturn(defaults: defaults))
    }

    @MainActor
    func testWatchReceiptIsWithheldAfterParentSaveFailureAndRetryPersistsExactlyOnce() async throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sensor = Sensor(startDate: receivedAt.addingTimeInterval(-3600), nsManagedObjectContext: stack.mainManagedObjectContext)
        let reading = BgReading(timeStamp: receivedAt, sensor: sensor, calibration: nil, rawData: 85,
            deviceName: nil, nsManagedObjectContext: stack.mainManagedObjectContext)
        reading.calculatedValue = 85
        reading.ageAdjustedRawValue = 85
        let id = reading.id
        let parent = stack.privateManagedObjectContext
        // An invalid object only in the parent allows the child save to succeed, then
        // fails the actual durable-save step (distinct from the existing child-failure test).
        var invalidParentObject: NSManagedObject?
        parent.performAndWait {
            invalidParentObject = NSEntityDescription.insertNewObject(forEntityName: "BgReading", into: parent)
            invalidParentObject?.setValue(nil, forKey: "id")
        }
        let failed = expectation(description: "Parent validation failure must withhold receipt")
        stack.saveChanges { saved in
            XCTAssertFalse(saved)
            XCTAssertFalse(stack.mainManagedObjectContext.hasChanges, "Child save already succeeded")
            failed.fulfill()
        }
        await fulfillment(of: [failed], timeout: 5)
        parent.performAndWait {
            if let invalidParentObject { parent.delete(invalidParentObject) }
        }
        let confirmed = expectation(description: "Retry flushes pending parent changes exactly once")
        stack.saveChanges { saved in
            XCTAssertTrue(saved)
            let reader = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            reader.persistentStoreCoordinator = parent.persistentStoreCoordinator
            reader.perform {
                let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
                request.predicate = NSPredicate(format: "id == %@", id)
                XCTAssertEqual(try? reader.count(for: request), 1)
                confirmed.fulfill()
            }
        }
        await fulfillment(of: [confirmed], timeout: 5)
    }
}

extension LibreWatchValuePipelineTests {
    func testCommittedOwnershipObserverStartsAfterAssignmentWithoutTakeoverCompletion() {
        let fixture = LibreWatchOwnershipPublicationFixture()
        let applied = expectation(description: "committed ownership delivered")
        var events: [LibreWatchOwnership] = []
        let subscription = LibreWatchLifecyclePolicy.observeCommittedOwnership(fixture.$ownership,
            current: { fixture.ownership }, receive: { value in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(fixture.ownership, .watch)
                events.append(value)
                applied.fulfill()
            })
        DispatchQueue.main.async {
            fixture.ownership = .watch
            XCTAssertTrue(events.isEmpty, "Reconciliation must not run inside Published.willSet")
        }
        wait(for: [applied], timeout: 5)
        withExtendedLifetime(subscription) { XCTAssertEqual(events, [.watch]) }
    }

    func testCommittedOwnershipObserverRejectsQueuedTakeoverAfterReturn() {
        let fixture = LibreWatchOwnershipPublicationFixture()
        let applied = expectation(description: "current phone ownership delivered")
        var events: [LibreWatchOwnership] = []
        let subscription = LibreWatchLifecyclePolicy.observeCommittedOwnership(fixture.$ownership,
            current: { fixture.ownership }, receive: { value in events.append(value); applied.fulfill() })
        DispatchQueue.main.async {
            fixture.ownership = .watch
            fixture.ownership = .iphone
        }
        wait(for: [applied], timeout: 5)
        withExtendedLifetime(subscription) { XCTAssertEqual(events, [.iphone]) }
    }

    func testLegacyConnectingObservationAdoptsExistingSystemAttemptWithoutManualConnect() {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        XCTAssertNil(timing.deadline, "Do not fabricate a connection deadline in this fixture")
        var gate = LibreWatchDisconnectGate()
        XCTAssertTrue(gate.accept())
        XCTAssertEqual(LibreWatchLifecyclePolicy.disconnectRecoveryAction(isDeliberate: false,
            systemIsReconnecting: true, ownership: .watch), .waitForSystemReconnect)
        timing.invalidate()
        timing.beginConnection(at: receivedAt, applicationIsActive: false, executionIsAvailable: false)
        let adoptedGeneration = timing.generation
        XCTAssertFalse(timing.canConnect(at: receivedAt, peripheralIsDisconnected: false, retiredPeripheralIsReleased: true))
        timing.beginConnection(at: receivedAt.addingTimeInterval(600), applicationIsActive: true)
        XCTAssertEqual(timing.generation, adoptedGeneration)
        XCTAssertEqual(timing.remainingExecutionTime(at: receivedAt.addingTimeInterval(600)), 90)
        XCTAssertFalse(gate.accept(), "A following modern callback cannot create a second recovery")
    }

    func testFinalTransientOutboxItemRetriesOnExistingExecutionOpportunityAfterReturn() throws {
        let item = LibreWatchOutboxItem.reading(payload(raw: 847, previousRaw: 829, domain: .factoryNativeMGDL))
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(item, now: receivedAt)
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: false, outcome: .historyNotInserted))
        outbox.markSubmitted(id: item.id, at: receivedAt)
        XCTAssertFalse(outbox.retryIsDue(at: receivedAt.addingTimeInterval(59), opportunity: .existingExecution(isAvailable: true), hasInFlightItem: false))
        let restored = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: JSONEncoder().encode(outbox))
        let next = receivedAt.addingTimeInterval(60)
        XCTAssertFalse(restored.retryIsDue(at: next, opportunity: .existingExecution(isAvailable: false), hasInFlightItem: false))
        XCTAssertFalse(restored.retryIsDue(at: next, opportunity: .existingExecution(isAvailable: true), hasInFlightItem: true))
        XCTAssertTrue(restored.retryIsDue(at: next, opportunity: .existingExecution(isAvailable: true), hasInFlightItem: false))
        XCTAssertEqual(restored.nextEligible(at: next)?.id, item.id)
        // Ownership isn't an input to transport retry; the historical receiver still enforces cutoff.
        outbox.remove(id: item.id)
        XCTAssertFalse(outbox.retryIsDue(at: next, opportunity: .existingExecution(isAvailable: true), hasInFlightItem: false))
    }

    func testFirstWatchPacketMissedDeadlineExistsWithoutInventingAReading() throws {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.beginWatchOwnership(at: receivedAt)
        let due = try XCTUnwrap(state.nextMissedAlarm(settings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, now: receivedAt))
        XCTAssertEqual(due.date, receivedAt.addingTimeInterval(300))
        XCTAssertNil(state.lastReadingAt)
        XCTAssertNil(state.lastReadingID)
        XCTAssertTrue(state.notificationMayBePresented(kind: .missed,
            notificationSessionID: session.id.uuidString, notificationReadingID: nil,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
            notificationsAuthorized: true, at: due.date, notificationMissedBaseline: receivedAt))
        XCTAssertFalse(state.notificationMayBePresented(kind: .low,
            notificationSessionID: session.id.uuidString, notificationReadingID: nil,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
            notificationsAuthorized: true, at: due.date))
    }

    func testFirstPacketDeadlinePersistsWithoutRenewingOnWakeAndRespectsSnooze() throws {
        let settings = alarmSettings(snoozeAllUntil: receivedAt.addingTimeInterval(600))
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.beginWatchOwnership(at: receivedAt)
        state.snooze(.missed, until: receivedAt.addingTimeInterval(900))
        let defaults = isolatedDefaults()
        LibreWatchAlarmStore.save(state, defaults: defaults)
        var restored = LibreWatchAlarmStore.state(defaults: defaults)
        restored.beginWatchOwnership(at: receivedAt.addingTimeInterval(200))
        XCTAssertEqual(restored.ownershipStartedAt, receivedAt)
        XCTAssertEqual(restored.nextMissedAlarm(settings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, now: receivedAt.addingTimeInterval(200))?.date, receivedAt.addingTimeInterval(900))
        XCTAssertNil(restored.nextMissedAlarm(settings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: false, now: receivedAt))
    }

    func testFreshFrameInvalidatesFirstPacketDeadlineWithoutChangingMeasurementTime() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.beginWatchOwnership(at: receivedAt)
        let measured = receivedAt.addingTimeInterval(60)
        _ = state.accept(id: UUID(), measuredAt: measured, glucose: 120, settings: settings,
            delegation: alarmDelegation(settings), watchOwnsSensor: true, now: measured)
        XCTAssertEqual(state.lastReadingAt, measured)
        XCTAssertEqual(state.nextMissedAlarm(settings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, now: measured)?.date, measured.addingTimeInterval(300))
        XCTAssertFalse(state.notificationMayBePresented(kind: .missed,
            notificationSessionID: session.id.uuidString, notificationReadingID: nil,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
            notificationsAuthorized: true, at: measured, notificationMissedBaseline: receivedAt))
        state.endWatchOwnership()
        state.beginWatchOwnership(at: measured.addingTimeInterval(600))
        XCTAssertEqual(state.missedReadingBaseline, measured.addingTimeInterval(600))
    }

    func testPendingAlarmRevisionKeepsCommittedEvaluationAndMissedDeadline() throws {
        let initial = alarmSettings()
        let changedRules = initial.rules.map { rule in
            LibreWatchAlarmRule(kind: rule.kind, startMinute: rule.startMinute,
                value: rule.kind == .veryLow ? 70 : rule.value, enabled: rule.enabled,
                snoozeMinutes: rule.snoozeMinutes, allowsSnooze: rule.allowsSnooze,
                soundEnabled: rule.soundEnabled, vibrate: rule.vibrate, title: rule.title)
        }
        let next = LibreWatchAlarmSettings(sessionID: initial.sessionID, sensorIdentity: initial.sensorIdentity,
            revision: 2, generatedAt: receivedAt, isMgDl: initial.isMgDl, rules: changedRules,
            snoozes: initial.snoozes, snoozeAllUntil: initial.snoozeAllUntil)
        var configuration = LibreWatchAlarmConfiguration(settings: initial, delegation: alarmDelegation(initial))
        var state = LibreWatchAlarmState()
        state.use(initial)
        state.beginWatchOwnership(at: receivedAt)
        state.scheduledMissedID = "previous-system-request"
        let before = state.nextMissedAlarm(settings: initial, delegation: configuration.delegation, watchOwnsSensor: true, now: receivedAt)?.date
        XCTAssertTrue(configuration.propose(next, session: session))
        let effective = try XCTUnwrap(configuration.effectiveSettings)
        state.use(try XCTUnwrap(configuration.settings))
        XCTAssertEqual(configuration.offeredSettings?.revision, 2, "Acknowledge the candidate, not the old active revision")
        XCTAssertEqual(effective.revision, 1)
        XCTAssertEqual(state.scheduledMissedID, "previous-system-request")
        XCTAssertEqual(state.nextMissedAlarm(settings: effective, delegation: configuration.delegation,
            watchOwnsSensor: true, now: receivedAt)?.date, before)
        // A reply to an older ACK still carries D1, even when its R2-ready flag is false.
        XCTAssertTrue(configuration.confirm(alarmDelegation(initial), session: session))
        XCTAssertEqual(configuration.pendingSettings, next)
        XCTAssertEqual(configuration.effectiveSettings?.rules, initial.rules)
        XCTAssertEqual(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 38,
            settings: effective, delegation: configuration.delegation, watchOwnsSensor: true, now: receivedAt)?.kind, .veryLow)
        XCTAssertTrue(configuration.confirm(alarmDelegation(next), session: session))
        XCTAssertNil(configuration.pendingSettings)
        XCTAssertEqual(configuration.settings?.revision, 2)
        XCTAssertEqual(configuration.effectiveSettings?.rules, changedRules)
        XCTAssertTrue(configuration.delegation?.matches(next) == true)
    }

    func testCommittedAlarmPairAndPendingRevisionSurviveRestartAtomically() throws {
        let initial = alarmSettings()
        var next = initial
        next.revision = 2
        var configuration = LibreWatchAlarmConfiguration(settings: initial, delegation: alarmDelegation(initial))
        XCTAssertTrue(configuration.propose(next, session: session))
        let defaults = isolatedDefaults()
        LibreWatchAlarmStore.save(configuration, defaults: defaults)
        let restored = LibreWatchAlarmStore.configuration(defaults: defaults)
        XCTAssertEqual(restored, configuration)
        XCTAssertTrue(restored.delegation?.matches(try XCTUnwrap(restored.settings)) == true)
        XCTAssertEqual(restored.offeredSettings?.revision, 2)
    }

    func testAlarmDelegationCarriesExactSettingsWhenNewerOfferOvertakesReply() throws {
        let first = alarmSettings()
        var second = first
        second.revision = 2
        var third = second
        third.revision = 3
        var configuration = LibreWatchAlarmConfiguration(settings: first, delegation: alarmDelegation(first))
        XCTAssertTrue(configuration.propose(third, session: session))
        XCTAssertTrue(configuration.confirm(alarmDelegation(second), session: session))
        XCTAssertEqual(configuration.settings, second)
        XCTAssertEqual(configuration.pendingSettings, third)
        XCTAssertFalse(configuration.confirm(alarmDelegation(first), session: session))
        XCTAssertTrue(configuration.confirm(alarmDelegation(third), session: session))
        XCTAssertEqual(configuration.settings, third)
        XCTAssertNil(configuration.pendingSettings)
    }

    func testPendingAlarmSnoozeAppliesImmediatelyButUnsnoozeWaitsForConfirmation() throws {
        let initial = alarmSettings()
        var snoozed = alarmSettings(snoozeAllUntil: receivedAt.addingTimeInterval(600))
        snoozed.revision = 2
        var configuration = LibreWatchAlarmConfiguration(settings: initial, delegation: alarmDelegation(initial))
        XCTAssertTrue(configuration.propose(snoozed, session: session))
        let effective = try XCTUnwrap(configuration.effectiveSettings)
        XCTAssertEqual(effective.snoozeAllUntil, snoozed.snoozeAllUntil)
        XCTAssertEqual(effective.rules, initial.rules)
        XCTAssertTrue(configuration.delegation?.matches(effective) == true)
        XCTAssertTrue(configuration.confirm(alarmDelegation(snoozed), session: session))
        var unsnoozed = initial
        unsnoozed.revision = 3
        XCTAssertTrue(configuration.propose(unsnoozed, session: session))
        XCTAssertEqual(configuration.effectiveSettings?.snoozeAllUntil, snoozed.snoozeAllUntil)
        XCTAssertTrue(configuration.confirm(alarmDelegation(unsnoozed), session: session))
        XCTAssertNil(configuration.effectiveSettings?.snoozeAllUntil)
    }

    func testAlarmRevocationRejectsDelayedOldDelegationAndSessionMismatch() {
        let first = alarmSettings()
        var second = first
        second.revision = 2
        var configuration = LibreWatchAlarmConfiguration(settings: first, delegation: alarmDelegation(first))
        XCTAssertTrue(configuration.propose(second, session: session))
        XCTAssertTrue(configuration.confirm(nil, session: session))
        XCTAssertNil(configuration.delegation)
        XCTAssertFalse(configuration.confirm(alarmDelegation(first), session: session))
        XCTAssertFalse(configuration.confirm(LibreWatchAlarmDelegation(sessionID: UUID(),
            sensorIdentity: first.sensorIdentity, settingsRevision: 3), session: session))
        XCTAssertEqual(configuration.settings, second)
    }

    func testLegacyAlarmConfigurationAndStateDecodeWithoutNewFields() throws {
        let settings = alarmSettings()
        let defaults = isolatedDefaults()
        var legacyDelegation = alarmDelegation(settings)
        legacyDelegation.confirmedSettings = nil
        LibreWatchAlarmStore.save(settings, defaults: defaults)
        LibreWatchAlarmStore.save(legacyDelegation, defaults: defaults)
        let restored = LibreWatchAlarmStore.configuration(defaults: defaults)
        XCTAssertEqual(restored.settings, settings)
        XCTAssertTrue(restored.delegation?.matches(settings) == true)
        XCTAssertNil(restored.pendingSettings)
        let state = try JSONDecoder().decode(LibreWatchAlarmState.self, from: Data("{\"snoozes\":[]}".utf8))
        XCTAssertNil(state.ownershipStartedAt)
        XCTAssertNil(state.lastReadingAt)
        LibreWatchAlarmStore.clearSession(defaults: defaults)
        XCTAssertNil(LibreWatchAlarmStore.configuration(defaults: defaults).settings)
    }
}

extension LibreWatchValuePipelineTests {
    private var readSuccessReceiptKey: String { "transmitterReadSuccess.receipts.v1" }

    private func readSuccessReceipt(_ id: String, sensorID: String = "sensor", measuredAt: Date,
                                    storedAt: Date? = nil, fromWatch: Bool = false,
                                    historical: Bool = false) -> TransmitterReadSuccessReceipt {
        TransmitterReadSuccessReceipt(id: id, sensorID: sensorID, measuredAt: measuredAt,
            storedAt: storedAt ?? measuredAt, fromWatch: fromWatch, historical: historical)
    }

    private func readSuccessDefaults() throws -> (UserDefaults, String) {
        let suite = "ReadSuccessReceiptCacheTests-" + UUID().uuidString
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    private func assertReadSuccessReceipts(_ actual: [TransmitterReadSuccessReceipt],
                                          _ expected: [TransmitterReadSuccessReceipt],
                                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.map(\.id), expected.map(\.id), file: file, line: line)
        XCTAssertEqual(actual.map(\.sensorID), expected.map(\.sensorID), file: file, line: line)
        XCTAssertEqual(actual.map(\.measuredAt), expected.map(\.measuredAt), file: file, line: line)
        XCTAssertEqual(actual.map(\.storedAt), expected.map(\.storedAt), file: file, line: line)
        XCTAssertEqual(actual.map(\.fromWatch), expected.map(\.fromWatch), file: file, line: line)
        XCTAssertEqual(actual.map(\.historical), expected.map(\.historical), file: file, line: line)
    }

    func testReadSuccessReceiptCacheDecodesUnchangedPersistedDataOnlyOnce() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let records = [readSuccessReceipt("reading", measuredAt: now, fromWatch: true)]
        let data = try JSONEncoder().encode(records)
        var cache = TransmitterReadSuccessEvidence.ReceiptCache()
        var decodeCount = 0
        let decode: (Data) throws -> [TransmitterReadSuccessReceipt] = {
            decodeCount += 1
            return try JSONDecoder().decode([TransmitterReadSuccessReceipt].self, from: $0)
        }
        for _ in 0..<3 {
            assertReadSuccessReceipts(cache.load(Data(data), decode: decode), records)
        }
        XCTAssertEqual(decodeCount, 1)
    }

    func testReadSuccessReceiptCacheSeededByWriteAvoidsDecode() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let records = [readSuccessReceipt("stored", measuredAt: now, historical: true)]
        let data = try JSONEncoder().encode(records)
        var cache = TransmitterReadSuccessEvidence.ReceiptCache()
        cache.store(records, encoded: data)
        var decodeCount = 0
        let loaded = cache.load(data) {
            decodeCount += 1
            return try JSONDecoder().decode([TransmitterReadSuccessReceipt].self, from: $0)
        }
        assertReadSuccessReceipts(loaded, records)
        XCTAssertEqual(decodeCount, 0)
    }

    func testReadSuccessReceiptCacheInvalidatesChangedMissingAndCorruptData() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = [readSuccessReceipt("first", measuredAt: now)]
        let second = [readSuccessReceipt("second", measuredAt: now, fromWatch: true)]
        let firstData = try JSONEncoder().encode(first)
        let secondData = try JSONEncoder().encode(second)
        let corruptData = Data("not receipt JSON".utf8)
        var cache = TransmitterReadSuccessEvidence.ReceiptCache()
        var decodeCount = 0
        let decode: (Data) throws -> [TransmitterReadSuccessReceipt] = {
            decodeCount += 1
            return try JSONDecoder().decode([TransmitterReadSuccessReceipt].self, from: $0)
        }
        assertReadSuccessReceipts(cache.load(firstData, decode: decode), first)
        assertReadSuccessReceipts(cache.load(secondData, decode: decode), second)
        assertReadSuccessReceipts(cache.load(secondData, decode: decode), second)
        XCTAssertEqual(decodeCount, 2)
        XCTAssertTrue(cache.load(nil, decode: decode).isEmpty)
        XCTAssertEqual(decodeCount, 2)
        assertReadSuccessReceipts(cache.load(secondData, decode: decode), second)
        XCTAssertEqual(decodeCount, 3, "Missing defaults must discard the previous entry")
        XCTAssertTrue(cache.load(corruptData, decode: decode).isEmpty)
        XCTAssertTrue(cache.load(corruptData, decode: decode).isEmpty)
        XCTAssertEqual(decodeCount, 5, "Failed decoding must not become a cached success")
        assertReadSuccessReceipts(cache.load(secondData, decode: decode), second)
        XCTAssertEqual(decodeCount, 6, "Valid data must recover after a corrupt replacement")
    }

    func testReadSuccessReceiptsObserveSameSuiteReplacementRemovalAndReset() throws {
        let (defaults, suite) = try readSuccessDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let otherInstance = try XCTUnwrap(UserDefaults(suiteName: suite))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = readSuccessReceipt("first", measuredAt: now)
        let replacement = readSuccessReceipt("replacement", measuredAt: now, historical: true)
        TransmitterReadSuccessEvidence.record(first, defaults: defaults)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: otherInstance), [first])
        otherInstance.set(try JSONEncoder().encode([replacement]), forKey: readSuccessReceiptKey)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [replacement])
        otherInstance.removeObject(forKey: readSuccessReceiptKey)
        XCTAssertTrue(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults).isEmpty)
        TransmitterReadSuccessEvidence.record(first, defaults: otherInstance)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [first])
        defaults.removePersistentDomain(forName: suite)
        XCTAssertTrue(TransmitterReadSuccessEvidence.receipts(at: now, defaults: otherInstance).isEmpty)
    }

    func testReadSuccessReceiptsRemainIsolatedAcrossDefaultsSuites() throws {
        let (firstDefaults, firstSuite) = try readSuccessDefaults()
        let (secondDefaults, secondSuite) = try readSuccessDefaults()
        defer {
            firstDefaults.removePersistentDomain(forName: firstSuite)
            secondDefaults.removePersistentDomain(forName: secondSuite)
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = readSuccessReceipt("first-suite", measuredAt: now)
        let second = readSuccessReceipt("second-suite", measuredAt: now, fromWatch: true)
        TransmitterReadSuccessEvidence.record(first, defaults: firstDefaults)
        XCTAssertTrue(TransmitterReadSuccessEvidence.receipts(at: now, defaults: secondDefaults).isEmpty)
        TransmitterReadSuccessEvidence.record(second, defaults: secondDefaults)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: firstDefaults), [first])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: secondDefaults), [second])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: firstDefaults), [first])
    }

    func testReadSuccessReceiptsFilterBoundariesWithoutPruningStoredHistory() throws {
        let (defaults, suite) = try readSuccessDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = readSuccessReceipt("just-too-old", measuredAt: now.addingTimeInterval(-86_401))
        let boundary = readSuccessReceipt("exactly-24-hours", measuredAt: now.addingTimeInterval(-86_400))
        let inside = readSuccessReceipt("inside", measuredAt: now.addingTimeInterval(-60))
        let current = readSuccessReceipt("current", measuredAt: now)
        let future = readSuccessReceipt("future", measuredAt: now.addingTimeInterval(1))
        let data = try JSONEncoder().encode([old, boundary, inside, current, future])
        defaults.set(data, forKey: readSuccessReceiptKey)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults),
            [boundary, inside, current])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now.addingTimeInterval(1), defaults: defaults),
            [inside, current, future])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now.addingTimeInterval(-2), defaults: defaults),
            [old, boundary, inside])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults),
            [boundary, inside, current])
        XCTAssertEqual(defaults.data(forKey: readSuccessReceiptKey), data, "Reads must leave persisted evidence intact")
    }

    func testReadSuccessReceiptsPreserveFirstDuplicateButAllowSameIDOnAnotherSensor() throws {
        let (defaults, suite) = try readSuccessDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = readSuccessReceipt("same-id", sensorID: "first-sensor", measuredAt: now.addingTimeInterval(-60),
            storedAt: now.addingTimeInterval(-30), fromWatch: true, historical: true)
        let duplicate = readSuccessReceipt("same-id", sensorID: "first-sensor", measuredAt: now.addingTimeInterval(-20),
            storedAt: now, fromWatch: false, historical: false)
        let otherSensor = readSuccessReceipt("same-id", sensorID: "second-sensor", measuredAt: now)
        TransmitterReadSuccessEvidence.record(first, defaults: defaults)
        let firstData = try XCTUnwrap(defaults.data(forKey: readSuccessReceiptKey))
        TransmitterReadSuccessEvidence.record(duplicate, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: readSuccessReceiptKey), firstData)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [first])
        TransmitterReadSuccessEvidence.record(otherSensor, defaults: defaults)
        let stored = try XCTUnwrap(defaults.data(forKey: readSuccessReceiptKey))
        XCTAssertNotEqual(stored, firstData)
        assertReadSuccessReceipts(try JSONDecoder().decode([TransmitterReadSuccessReceipt].self, from: stored),
            [first, otherSensor])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [first, otherSensor])
    }

    func testReadSuccessReceiptsAppendRetainsLatest4000AndReloadsFromPersistence() throws {
        let (defaults, suite) = try readSuccessDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let seed = (0..<4_000).map {
            readSuccessReceipt("seed-\($0)", measuredAt: now.addingTimeInterval(-Double(4_000 - $0)))
        }
        defaults.set(try JSONEncoder().encode(seed), forKey: readSuccessReceiptKey)
        XCTAssertEqual(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults).count, 4_000)
        let appended = readSuccessReceipt("appended", measuredAt: now, fromWatch: true, historical: true)
        TransmitterReadSuccessEvidence.record(appended, defaults: defaults)
        let expected = Array(seed.dropFirst()) + [appended]
        let persisted = try XCTUnwrap(defaults.data(forKey: readSuccessReceiptKey))
        assertReadSuccessReceipts(try JSONDecoder().decode([TransmitterReadSuccessReceipt].self, from: persisted), expected)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), expected)
        // An empty cache models a new process and must recover the same durable sequence.
        var restartedCache = TransmitterReadSuccessEvidence.ReceiptCache()
        assertReadSuccessReceipts(restartedCache.load(persisted), expected)
    }

    func testReadSuccessReceiptsAcceptLegacySerializedInput() throws {
        let (defaults, suite) = try readSuccessDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyData = Data("""
            [{"id":"legacy-reading","sensorID":"legacy-sensor","measuredAt":800000000,"storedAt":800000060,"fromWatch":true,"historical":true}]
            """.utf8)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_060)
        let legacy = readSuccessReceipt("legacy-reading", sensorID: "legacy-sensor",
            measuredAt: Date(timeIntervalSinceReferenceDate: 800_000_000), storedAt: now,
            fromWatch: true, historical: true)
        defaults.set(legacyData, forKey: readSuccessReceiptKey)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [legacy])
        let appended = readSuccessReceipt("new-reading", measuredAt: now)
        TransmitterReadSuccessEvidence.record(appended, defaults: defaults)
        let persisted = try XCTUnwrap(defaults.data(forKey: readSuccessReceiptKey))
        var restartedCache = TransmitterReadSuccessEvidence.ReceiptCache()
        assertReadSuccessReceipts(restartedCache.load(persisted), [legacy, appended])
    }

    func testReadSuccessReceiptEncodingFailurePreservesPersistenceAndCacheThenRecovers() throws {
        let (defaults, suite) = try readSuccessDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = readSuccessReceipt("first", measuredAt: now.addingTimeInterval(-60), storedAt: now)
        TransmitterReadSuccessEvidence.record(first, defaults: defaults)
        let originalData = try XCTUnwrap(defaults.data(forKey: readSuccessReceiptKey))
        let invalid = readSuccessReceipt("retry", measuredAt: now,
            storedAt: Date(timeIntervalSinceReferenceDate: .infinity))
        XCTAssertThrowsError(try JSONEncoder().encode([invalid]))
        TransmitterReadSuccessEvidence.record(invalid, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: readSuccessReceiptKey), originalData)
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [first])
        let validRetry = readSuccessReceipt("retry", measuredAt: now)
        TransmitterReadSuccessEvidence.record(validRetry, defaults: defaults)
        let recoveredData = try XCTUnwrap(defaults.data(forKey: readSuccessReceiptKey))
        assertReadSuccessReceipts(try JSONDecoder().decode([TransmitterReadSuccessReceipt].self, from: recoveredData),
            [first, validRetry])
        assertReadSuccessReceipts(TransmitterReadSuccessEvidence.receipts(at: now, defaults: defaults), [first, validRetry])
    }
}

extension LibreWatchValuePipelineTests {
    func testConfiguredReadSuccessCadenceDoesNotShrinkDuringOutageOrBackfill() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(3600)
        let contexts = [TransmitterReadSuccessContext(effectiveAt: start, source: "Libre2", interval: 60, visibleInterval: 60)]
        let before = TransmitterReadSuccessPolicy.counts(timestamps: [start, start.addingTimeInterval(60)],
            start: start, end: end, contexts: contexts, fallbackInterval: 60)
        XCTAssertEqual(before.expected, 60)
        XCTAssertEqual(before.actual, 2)
        let after = TransmitterReadSuccessPolicy.counts(timestamps: (0..<60).map { start.addingTimeInterval(Double($0) * 60) },
            start: start, end: end, contexts: contexts, fallbackInterval: 60)
        XCTAssertEqual(after.expected, before.expected)
        XCTAssertEqual(after.actual, 60)
    }

    func testConfiguredReadSuccessMixedIntervalsAndMinuteJitter() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let contexts = [
            TransmitterReadSuccessContext(effectiveAt: start, source: "Libre2", interval: 60, visibleInterval: 60),
            TransmitterReadSuccessContext(effectiveAt: start.addingTimeInterval(3600), source: "Dexcom", interval: 300, visibleInterval: 300)
        ]
        let counts = TransmitterReadSuccessPolicy.counts(timestamps: [], start: start,
            end: start.addingTimeInterval(7200), contexts: contexts, fallbackInterval: 60)
        XCTAssertEqual(counts.expected, 72)
        let jitter = TransmitterReadSuccessPolicy.counts(timestamps: [59, 120.1, 179].map { start.addingTimeInterval($0) },
            start: start, end: start.addingTimeInterval(180), contexts: contexts, fallbackInterval: 60)
        XCTAssertEqual(jitter, .init(expected: 3, actual: 3))
        let visibleOnly = Array(contexts.prefix(1)) + [TransmitterReadSuccessContext(effectiveAt: start.addingTimeInterval(30),
            source: "Libre2", interval: 60, visibleInterval: 300)]
        XCTAssertEqual(TransmitterReadSuccessPolicy.counts(timestamps: [], start: start,
            end: start.addingTimeInterval(180), contexts: Array(visibleOnly), fallbackInterval: 60).expected, 3)
        let unknown = [contexts[0],
            TransmitterReadSuccessContext(effectiveAt: start.addingTimeInterval(3600), source: "Bubble", interval: 0, visibleInterval: 300),
            TransmitterReadSuccessContext(effectiveAt: start.addingTimeInterval(7200), source: "Libre2", interval: 60, visibleInterval: 60)]
        XCTAssertEqual(TransmitterReadSuccessPolicy.counts(timestamps: [], start: start,
            end: start.addingTimeInterval(10800), contexts: unknown, fallbackInterval: 60).expected, 120)
    }

    @MainActor
    func testReadSuccessUsesCurrentSensorAndSeparatesDelayedPhoneStorage() throws {
        let suite = "ReadSuccessRegression-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.Libre2.rawValue
        let now = Date()
        let start = now.addingTimeInterval(-600)
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sensor = Sensor(startDate: start, nsManagedObjectContext: stack.mainManagedObjectContext)
        let other = Sensor(startDate: start, nsManagedObjectContext: stack.mainManagedObjectContext)
        let current = BgReading(timeStamp: start.addingTimeInterval(60), sensor: sensor, calibration: nil,
            rawData: 85, deviceName: nil, nsManagedObjectContext: stack.mainManagedObjectContext)
        current.calculatedValue = 85
        current.ageAdjustedRawValue = 85
        let unrelated = BgReading(timeStamp: start.addingTimeInterval(120), sensor: other, calibration: nil,
            rawData: 86, deviceName: nil, nsManagedObjectContext: stack.mainManagedObjectContext)
        unrelated.calculatedValue = 86
        unrelated.ageAdjustedRawValue = 86
        XCTAssertTrue(stack.saveChanges())
        let receipt = TransmitterReadSuccessReceipt(id: current.id, sensorID: sensor.id,
            measuredAt: current.timeStamp, storedAt: now, fromWatch: true, historical: true)
        TransmitterReadSuccessEvidence.record(receipt, defaults: defaults)
        TransmitterReadSuccessEvidence.record(receipt, defaults: defaults)
        let display = TransmitterReadSuccessManager(bgReadingsAccessor: BgReadingsAccessor(coreDataManager: stack),
            nowProvider: { now }, defaults: defaults).getReadSuccess(forSensor: sensor)
        XCTAssertEqual(display.expected24h, 10)
        XCTAssertEqual(display.actual24h, 1)
        XCTAssertEqual(display.timelyReceiptCount, 0)
        XCTAssertEqual(display.delayedReceiptCount, 1)
        XCTAssertTrue(display.deliveryEvidence.contains("BLE outages and transport delay are separate"))
    }

    func testCorrectedLogDeliveryIntervalsRemainHistoricalNotCurrent() {
        // Receipt-minus-measurement intervals from the supplied 18:58:25 report.
        // These prove late phone registration, not the location of the delay or a BLE outage.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for age in [519.0, 2_415, 206, 184] {
            XCTAssertGreaterThan(age, LibreWatchReadingAcceptancePolicy.maximumTransportAge)
            XCTAssertLessThan(age, LibreWatchHistoryPolicy.maximumAge)
            XCTAssertTrue(LibreWatchStoredReadingPolicy.requiresHistoricalPath(measuredAt: now.addingTimeInterval(-age),
                latestStoredAt: now.addingTimeInterval(-60)))
            let routing = LibreWatchGlucoseProcessingMode.historicalBackfill.routing
            XCTAssertFalse(routing.triggersAlerts)
            XCTAssertFalse(routing.resetsMissedReadingState)
            XCTAssertFalse(routing.updatesCurrentValue)
        }
    }

    func testStoredWatchReceiptDistinguishesPermanentErrorAndPendingCalibration() {
        XCTAssertEqual(LibreWatchStoredReadingPolicy.outcome(isValid: false, calculatedValue: 0), .historyNotInserted)
        XCTAssertEqual(LibreWatchStoredReadingPolicy.outcome(isValid: false, calculatedValue: 38), .invalidPayload)
        XCTAssertEqual(LibreWatchStoredReadingPolicy.outcome(isValid: true, calculatedValue: 38), .duplicate)
        XCTAssertEqual(LibreWatchStoredReadingPolicy.outcome(isValid: true, calculatedValue: 39), .duplicate)
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.isTerminal(.invalidPayload))
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.isTerminal(.historyNotInserted))
    }

    @MainActor
    func testWatchStorageConfirmationWaitsForParentStoreAndCanRetryFailedChildSave() async throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sensor = Sensor(startDate: Date().addingTimeInterval(-3600), nsManagedObjectContext: stack.mainManagedObjectContext)
        let reading = BgReading(timeStamp: Date(), sensor: sensor, calibration: nil, rawData: 85,
            deviceName: nil, nsManagedObjectContext: stack.mainManagedObjectContext)
        reading.calculatedValue = 85
        reading.ageAdjustedRawValue = 85
        let id = reading.id
        reading.setValue(nil, forKey: "id")
        let failed = expectation(description: "Invalid child save is not a receipt")
        stack.saveChanges { saved in XCTAssertFalse(saved); failed.fulfill() }
        await fulfillment(of: [failed], timeout: 5)
        reading.id = id
        let confirmed = expectation(description: "Valid retry is durable before receipt")
        stack.saveChanges { saved in
            XCTAssertTrue(saved)
            let reader = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            reader.persistentStoreCoordinator = stack.privateManagedObjectContext.persistentStoreCoordinator
            reader.perform {
                let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
                request.predicate = NSPredicate(format: "id == %@", id)
                XCTAssertEqual(try? reader.count(for: request), 1)
                confirmed.fulfill()
            }
        }
        await fulfillment(of: [confirmed], timeout: 5)
    }
}

extension LibreWatchValuePipelineTests {
    func testNightscoutDispatchGateHonorsDisabledEnabledAndDisabledDuringRead() async {
        let reading: [String: Any] = ["_id": "enabled-gate", "type": "sgv", "date": 1_000, "sgv": 85]
        var enabled = false
        var actions = [String]()
        let disabled = await NightscoutReadingConfirmation.reconcile([reading], isUploadAllowed: { enabled },
            fetch: { _ in actions.append("read"); return [] }, upload: { _ in actions.append("write"); return true })
        XCTAssertFalse(disabled)
        XCTAssertTrue(actions.isEmpty)
        enabled = true
        var stored = false
        let accepted = await NightscoutReadingConfirmation.reconcile([reading], isUploadAllowed: { enabled },
            fetch: { _ in actions.append("read"); return stored ? [reading] : [] },
            upload: { _ in actions.append("write"); stored = true; return true })
        XCTAssertTrue(accepted)
        XCTAssertEqual(actions, ["read", "write", "read"])
        actions.removeAll()
        let toggled = await NightscoutReadingConfirmation.reconcile([reading], isUploadAllowed: { enabled },
            fetch: { _ in actions.append("read"); enabled = false; return [] },
            upload: { _ in actions.append("write"); return true })
        XCTAssertFalse(toggled)
        XCTAssertEqual(actions, ["read"], "Turning upload off while a request is pending must prevent its retry POST")
    }

    func testHealthKitDispatchGateHonorsDisabledEnabledAndDisabledDuringQuery() {
        var enabled = false
        var actions = [String]()
        HealthKitLegacyReplacement.perform(isEnabled: { enabled },
            query: { complete in actions.append("query"); complete(.success([String]())) },
            remove: { _, complete in actions.append("delete"); complete(true) },
            save: { actions.append("save") }, failed: { actions.append("retained") })
        XCTAssertEqual(actions, ["retained"])
        actions.removeAll()
        enabled = true
        HealthKitLegacyReplacement.perform(isEnabled: { enabled },
            query: { complete in actions.append("query"); complete(.success([String]())) },
            remove: { _, complete in actions.append("delete"); complete(true) },
            save: { actions.append("save") }, failed: { actions.append("retained") })
        XCTAssertEqual(actions, ["query", "save"])
        actions.removeAll()
        HealthKitLegacyReplacement.perform(isEnabled: { enabled },
            query: { complete in actions.append("query"); enabled = false; complete(.success(["legacy"])) },
            remove: { _, complete in actions.append("delete"); complete(true) },
            save: { actions.append("save") }, failed: { actions.append("retained") })
        XCTAssertEqual(actions, ["query", "retained"])
    }

    func testCalendarDispatchGateHonorsDisabledAndEnabled() {
        var actions = [String]()
        XCTAssertFalse(CalendarShareReplacement.perform(enabled: false, save: { actions.append("save") },
            removePrevious: { actions.append("removePrevious") }))
        XCTAssertTrue(actions.isEmpty)
        XCTAssertTrue(CalendarShareReplacement.perform(enabled: true, save: { actions.append("save") },
            removePrevious: { actions.append("removePrevious") }))
        XCTAssertEqual(actions, ["save", "removePrevious"])
    }

    func testNightscoutCode66RequiresPerReadingConfirmationOfMixedBatch() async {
        let first: [String: Any] = ["_id": "first", "type": "sgv", "date": 1_000, "sgv": 85]
        let second: [String: Any] = ["_id": "second", "type": "sgv", "date": 61_000, "sgv": 89]
        var server = ["first": first]
        var posts = [String]()
        let confirmed = await NightscoutReadingConfirmation.reconcile([first, second], fetch: { id in
            server[id].map { [$0] } ?? []
        }, upload: { reading in
            let id = reading["_id"] as! String
            posts.append(id)
            server[id] = reading
            return true
        })
        XCTAssertTrue(confirmed)
        XCTAssertEqual(posts, ["second"])
        let replay = await NightscoutReadingConfirmation.reconcile([first, second], fetch: { id in
            server[id].map { [$0] } ?? []
        }, upload: { _ in XCTFail("Confirmed IDs must not be posted again"); return false })
        XCTAssertTrue(replay)
    }

    func testNightscoutDoesNotConfirmConflictsFailedPostOrFailedRead() async {
        let reading: [String: Any] = ["_id": "first", "type": "sgv", "date": 1_000, "sgv": 85]
        var conflicting = reading
        conflicting["sgv"] = 90
        let conflict = await NightscoutReadingConfirmation.reconcile([reading], fetch: { _ in [conflicting] }, upload: { _ in
            XCTFail("A real collision must not overwrite server data"); return false
        })
        XCTAssertFalse(conflict)
        let failedPost = await NightscoutReadingConfirmation.reconcile([reading], fetch: { _ in [] }, upload: { _ in false })
        XCTAssertFalse(failedPost)
        for code in [NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, 401, 500] {
            let failedRead = await NightscoutReadingConfirmation.reconcile([reading], fetch: { _ in
                throw NSError(domain: "TestTransport", code: code)
            }, upload: { _ in XCTFail("An unverified read must not lead to blind posting"); return false })
            XCTAssertFalse(failedRead)
        }
    }

    func testNightscoutCode66IsFailureNotBatchReceiptAndCheckpointIsMonotonic() {
        let body = Data(#"{"description":{"code":66}}"#.utf8)
        XCTAssertTrue(NightscoutReadingConfirmation.isDuplicateBatchFailure(status: 500, data: body))
        XCTAssertFalse(NightscoutReadingConfirmation.isDuplicateBatchFailure(status: 401, data: body))
        XCTAssertFalse(NightscoutReadingConfirmation.isDuplicateBatchFailure(status: 500, data: Data("bad response".utf8)))
        let current = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(NightscoutReadingConfirmation.checkpoint(current: current, confirmed: current.addingTimeInterval(-60)), current)
        XCTAssertEqual(NightscoutReadingConfirmation.checkpoint(current: current, confirmed: current.addingTimeInterval(60)), current.addingTimeInterval(60))
    }

    func testHistoricalNightscoutQueueRetainsUnconfirmedAndNewerRevisionsAcrossRestart() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var queue = NightscoutHistoricalQueue(siteFingerprint: "site-fingerprint")
        let old = NightscoutHistoricalQueue.Entry(id: "reading", measuredAt: now.addingTimeInterval(-600), payload: Data("old".utf8))
        queue.enqueue(old, now: now)
        queue = try JSONDecoder().decode(NightscoutHistoricalQueue.self, from: JSONEncoder().encode(queue))
        XCTAssertEqual(queue.entries, [old])
        let corrected = NightscoutHistoricalQueue.Entry(id: old.id, measuredAt: old.measuredAt, payload: Data("corrected".utf8))
        queue.enqueue(corrected, now: now)
        queue.confirm([old])
        XCTAssertEqual(queue.entries, [corrected], "An older in-flight response cannot clear a newer pending payload")
        queue.confirm([corrected])
        XCTAssertTrue(queue.entries.isEmpty)
    }

    func testHealthKitRetryKeepsSyncIdentityAndRevisionAndDoesNotClearNewerValue() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var queue = HealthKitReplacementQueue()
        queue.enqueue(id: "reading", timeStamp: now.addingTimeInterval(-600), value: 85, now: now)
        let original = try XCTUnwrap(queue.entries.first)
        XCTAssertEqual(original.metadata[HKMetadataKeySyncIdentifier] as? String, "xdrip.bg.reading")
        XCTAssertEqual((original.metadata[HKMetadataKeySyncVersion] as? NSNumber)?.int64Value, original.revision)
        queue = try JSONDecoder().decode(HealthKitReplacementQueue.self, from: JSONEncoder().encode(queue))
        queue.enqueue(id: original.id, timeStamp: original.timeStamp, value: original.value, now: now.addingTimeInterval(30))
        XCTAssertEqual(queue.entries, [original], "A retry must retain the persisted sync version")
        queue.enqueue(id: original.id, timeStamp: original.timeStamp, value: 90, now: now.addingTimeInterval(31))
        let corrected = try XCTUnwrap(queue.entries.first)
        XCTAssertGreaterThan(corrected.revision, original.revision)
        queue.confirm(original)
        XCTAssertEqual(queue.entries, [corrected])
        queue.confirm(corrected)
        XCTAssertTrue(queue.entries.isEmpty)
    }

    func testHealthKitCadenceDeletionRetainsOtherRevisionsAndSurvivesRestart() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var queue = HealthKitReplacementQueue()
        queue.enqueue(id: "suppressed", timeStamp: now.addingTimeInterval(-600), value: 85, now: now)
        queue.enqueue(id: "visible", timeStamp: now.addingTimeInterval(-300), value: 90, now: now)
        let inFlight = try XCTUnwrap(queue.entries.first { $0.id == "suppressed" })
        let retained = try XCTUnwrap(queue.entries.first { $0.id == "visible" })

        queue.remove(ids: ["suppressed", "already-deleted"])
        queue = try JSONDecoder().decode(HealthKitReplacementQueue.self, from: JSONEncoder().encode(queue))
        XCTAssertEqual(queue.entries, [retained], "A cadence rebuild must retain other samples and their sync revisions")

        queue.enqueue(id: inFlight.id, timeStamp: inFlight.timeStamp, value: 88, now: now.addingTimeInterval(30))
        let reenabled = try XCTUnwrap(queue.entries.first { $0.id == inFlight.id })
        XCTAssertGreaterThan(reenabled.revision, inFlight.revision)
        queue.confirm(inFlight)
        XCTAssertTrue(queue.entries.contains(reenabled), "A late completion from before deletion cannot clear a later revision")
        XCTAssertTrue(queue.entries.contains(retained))
    }

    func testHealthKitLegacyReplacementDoesNotSaveAfterQueryOrDeleteFailure() {
        enum Failure: Error { case query }
        var actions = [String]()
        HealthKitLegacyReplacement.perform(query: { complete in
            complete(.failure(Failure.query))
        }, remove: { (_: [String], complete: (Bool) -> Void) in actions.append("delete"); complete(true) },
           save: { actions.append("save") }, failed: { actions.append("retry") })
        XCTAssertEqual(actions, ["retry"])
        actions.removeAll()
        HealthKitLegacyReplacement.perform(query: { complete in complete(.success(["legacy"])) },
            remove: { _, complete in actions.append("delete"); complete(false) },
            save: { actions.append("save") }, failed: { actions.append("retry") })
        XCTAssertEqual(actions, ["delete", "retry"])
        actions.removeAll()
        HealthKitLegacyReplacement.perform(query: { complete in complete(.success(["legacy"])) },
            remove: { _, complete in actions.append("delete"); complete(true) },
            save: { actions.append("save") }, failed: { actions.append("retry") })
        XCTAssertEqual(actions, ["delete", "save"])
    }

    func testCalendarReplacementPreservesExistingEventWhenSaveFails() {
        enum Failure: Error { case save }
        var actions = [String]()
        XCTAssertThrowsError(try CalendarShareReplacement.perform(save: {
            actions.append("save")
            throw Failure.save
        }, removePrevious: { actions.append("removePrevious") }))
        XCTAssertEqual(actions, ["save"])
        actions.removeAll()
        CalendarShareReplacement.perform(save: { actions.append("save") }, removePrevious: { actions.append("removePrevious") })
        XCTAssertEqual(actions, ["save", "removePrevious"])
    }
}

extension LibreWatchValuePipelineTests {
    @MainActor
    func testLiveGapBoundariesKeepStoredCalibrationHistory() throws {
        // 15:03:55 -> 15:06:54 is a 179-second gap, processed later at 15:09:07.
        // Calibration history comes from storage, not the +/-150-second duplicate window.
        let start = Date(timeIntervalSince1970: 1_788_613_435)
        for gap in [149.0, 150, 151, 179, 290, 291] {
            let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let context = stack.mainManagedObjectContext
            let sensor = Sensor(startDate: start.addingTimeInterval(-3_600), nsManagedObjectContext: context)
            let calibration = Calibration(timeStamp: start.addingTimeInterval(-1_800), sensor: sensor,
                bg: 100, rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1,
                rawTimeStamp: start.addingTimeInterval(-1_800), slope: 1.1, intercept: 4,
                distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1,
                deviceName: nil, nsManagedObjectContext: context)
            let previous = BgReading(timeStamp: start, sensor: sensor, calibration: calibration,
                rawData: 100, deviceName: nil, nsManagedObjectContext: context)
            previous.calculatedValue = 114
            previous.ageAdjustedRawValue = 100
            XCTAssertTrue(stack.saveChanges())
            let incomingAt = start.addingTimeInterval(gap)
            XCTAssertEqual(GlucoseReadingInsertionPolicy.disposition(measuredAt: incomingAt,
                latestStoredAt: start, isNewestInBatch: true, historicalOnly: false,
                hasSameSlot: gap <= 150), .live)

            let accessor = BgReadingsAccessor(coreDataManager: stack)
            var history = accessor.calibrationHistory(before: incomingAt, for: sensor)
            XCTAssertEqual(history.map(\.id), [previous.id], "gap=\(gap)")
            var calibrations = [calibration]
            let result = Libre1Calibrator().createNewBgReading(rawData: 110_000,
                timeStamp: incomingAt, sensor: sensor, last3Readings: &history,
                lastCalibrationsForActiveSensorInLastXDays: &calibrations,
                firstCalibration: calibration, lastCalibration: calibration, deviceName: nil,
                nsManagedObjectContext: context)
            XCTAssertEqual(result.calculatedValue, 125, accuracy: 0.000_001)
            XCTAssertTrue(result.isValidForDownstream)
            XCTAssertTrue(stack.saveChanges())
            XCTAssertEqual(accessor.last(forSensor: sensor, includingSuppressed: true)?.timeStamp, incomingAt)
        }
    }

    @MainActor
    func testExistingCalibrationCalculatesEvenWithoutPreviousRows() {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_788_613_807)
        let sensor = Sensor(startDate: now.addingTimeInterval(-3_600), nsManagedObjectContext: context)
        let calibration = Calibration(timeStamp: now.addingTimeInterval(-1_800), sensor: sensor,
            bg: 100, rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1,
            rawTimeStamp: now.addingTimeInterval(-1_800), slope: 1.1, intercept: 4,
            distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1,
            deviceName: nil, nsManagedObjectContext: context)
        let calibrators: [Calibrator] = [Libre1Calibrator(), Libre1NonFixedSlopeCalibrator()]
        for calibrator in calibrators {
            var history = [BgReading]()
            var calibrations = [calibration]
            let result = calibrator.createNewBgReading(rawData: 110_000, timeStamp: now, sensor: sensor,
                last3Readings: &history, lastCalibrationsForActiveSensorInLastXDays: &calibrations,
                firstCalibration: calibration, lastCalibration: calibration, deviceName: nil,
                nsManagedObjectContext: context)
            XCTAssertEqual(result.calculatedValue, 125, accuracy: 0.000_001)
            XCTAssertTrue(result.isValidForDownstream)
        }
    }

    @MainActor
    func testDelayedCalibrationContextExcludesFutureAndOtherSensorRows() {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_788_613_807)
        let sensor = Sensor(startDate: now.addingTimeInterval(-3_600), nsManagedObjectContext: context)
        let otherSensor = Sensor(startDate: now.addingTimeInterval(-4_000), nsManagedObjectContext: context)
        let earlier = BgReading(timeStamp: now.addingTimeInterval(-600), sensor: sensor,
            calibration: nil, rawData: 100, deviceName: nil, nsManagedObjectContext: context)
        earlier.calculatedValue = 100
        let later = BgReading(timeStamp: now, sensor: sensor, calibration: nil,
            rawData: 120, deviceName: nil, nsManagedObjectContext: context)
        later.calculatedValue = 120
        let other = BgReading(timeStamp: now.addingTimeInterval(-450), sensor: otherSensor,
            calibration: nil, rawData: 110, deviceName: nil, nsManagedObjectContext: context)
        other.calculatedValue = 110
        XCTAssertTrue(stack.saveChanges())
        let delayedAt = now.addingTimeInterval(-300)
        let disposition = GlucoseReadingInsertionPolicy.disposition(measuredAt: delayedAt,
            latestStoredAt: now, isNewestInBatch: true, historicalOnly: false, hasSameSlot: false)
        XCTAssertEqual(disposition, .historical)
        let history = BgReadingsAccessor(coreDataManager: stack).calibrationHistory(before: delayedAt, for: sensor)
        XCTAssertEqual(history.map(\.id), [earlier.id])
        XCTAssertFalse(LibreWatchGlucoseProcessingMode.historicalBackfill.permitsCurrentValueAndLiveSideEffects)
        XCTAssertEqual(later.calculatedValue, 120)
    }
}

private final class LibreWatchDiscoveryTestPeripheral {
    var isDisconnected = true
}

private final class LibreWatchDiscoveryTestClock {
    var uptime: TimeInterval = 1_000
}

// This fixture invokes the same production transitions as the collector. Only the native
// peripheral-state read and the actual connect side effect are replaced with test doubles.
private final class LibreWatchDiscoveryTestDriver {
    typealias Handoff = LibreWatchDiscoveryHandoff<LibreWatchDiscoveryTestPeripheral>
    let clock = LibreWatchDiscoveryTestClock()
    lazy var handoff = Handoff(now: { [clock] in clock.uptime })
    var session: LibreWatchDirectSession
    var centralInstanceID = UUID()
    var generation = UUID()
    var ownership: LibreWatchOwnership = .watch
    var poweredOn = true
    var selectionIsAllowed = true
    var retirementIsPending = true
    private(set) var connectRequests: [Handoff.Candidate] = []

    init(session: LibreWatchDirectSession) { self.session = session }

    var context: Handoff.Context {
        .init(session: session, centralInstanceID: centralInstanceID, generation: generation,
              ownership: ownership, bluetoothIsPoweredOn: poweredOn,
              selectionIsAllowed: selectionIsAllowed)
    }

    @discardableResult
    func discover(_ peripheral: LibreWatchDiscoveryTestPeripheral,
                  name: String?, advertisedName: String? = nil) -> Handoff.Outcome {
        handoff.didDiscover(peripheral, peripheralName: name, advertisedName: advertisedName,
            rssi: -60, context: context, retiredPeripheralIsReleased: !retirementIsPending,
            isDisconnected: { $0.isDisconnected }, connect: { self.connectRequests.append($0) })
    }

    @discardableResult
    func release() -> Handoff.Outcome {
        retirementIsPending = false
        return handoff.retiredPeripheralWasReleased(context: context,
            isDisconnected: { $0.isDisconnected }, connect: { self.connectRequests.append($0) })
    }
}

extension LibreWatchValuePipelineTests {
    func testDiscoveryBeforeRetiredDisconnectConnectsWithoutSecondAdvertisement() throws {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        // Reach the production retirement state via its existing cancellation watchdog.
        var timing = LibreWatchConnectionTiming()
        timing.beginCancellation(at: receivedAt)
        let deadline = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(timing.finishCancellation(deadline, ownership: .watch,
            returningToPhone: false, peripheralIsDisconnected: false, at: deadline.expiresAt), .retireForScan)
        driver.generation = timing.generation
        XCTAssertEqual(driver.discover(peripheral, name: session.expectedPeripheralName), .deferred)
        XCTAssertTrue(driver.connectRequests.isEmpty)
        XCTAssertNotNil(driver.handoff.pending)

        XCTAssertEqual(driver.release(), .connectRequested)
        XCTAssertNil(driver.handoff.pending)
        XCTAssertEqual(driver.connectRequests.count, 1)
        XCTAssertTrue(driver.connectRequests.first?.peripheral === peripheral)
        // The delivered candidate still enters normal connection timing; retirement cannot
        // itself bypass the native proof needed by canConnect or imply a received frame.
        timing.beginConnection(at: deadline.expiresAt, applicationIsActive: false,
            executionIsAvailable: false, monotonicTime: driver.clock.uptime)
        XCTAssertTrue(timing.canConnect(at: deadline.expiresAt, peripheralIsDisconnected: true,
            retiredPeripheralIsReleased: true, monotonicTime: driver.clock.uptime))
        XCTAssertFalse(timing.canConnect(at: deadline.expiresAt, peripheralIsDisconnected: true,
            retiredPeripheralIsReleased: false, monotonicTime: driver.clock.uptime))
        XCTAssertEqual(timing.phase, .connection)
    }

    func testDuplicateLegacyAndModernRetirementObservationsConsumeDiscoveryOnce() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        XCTAssertEqual(driver.discover(peripheral, name: session.expectedPeripheralName), .deferred)
        XCTAssertEqual(driver.discover(peripheral, name: session.expectedPeripheralName), .duplicate)
        XCTAssertEqual(driver.release(), .connectRequested) // legacy callback or native-state observation
        XCTAssertEqual(driver.release(), .ignored) // duplicate modern callback
        XCTAssertEqual(driver.release(), .ignored)
        XCTAssertEqual(driver.connectRequests.count, 1)
    }

    func testPendingDiscoveryCanReuseRetiredNativeObjectOnlyOnceItIsDisconnected() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        peripheral.isDisconnected = false
        XCTAssertEqual(driver.discover(peripheral, name: session.expectedPeripheralName), .deferred)
        XCTAssertTrue(driver.connectRequests.isEmpty)
        peripheral.isDisconnected = true
        XCTAssertEqual(driver.release(), .connectRequested)
        // Collector marks this old disconnect handled before reusing the object. didConnect,
        // not connect submission, is the existing reset boundary for the duplicate gate.
        var disconnectGate = LibreWatchDisconnectGate()
        XCTAssertTrue(disconnectGate.accept())
        XCTAssertFalse(disconnectGate.accept())
        disconnectGate.reset()
        XCTAssertTrue(disconnectGate.accept())
        XCTAssertEqual(driver.connectRequests.count, 1)
    }

    func testDiscoveryRetainsObservedAdvertisementNameWithoutInventingIdentity() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        XCTAssertEqual(driver.discover(peripheral, name: nil), .ignored)
        XCTAssertNil(driver.handoff.pending)
        XCTAssertEqual(driver.discover(peripheral, name: nil,
            advertisedName: session.expectedPeripheralName.lowercased()), .deferred)
        XCTAssertEqual(driver.release(), .connectRequested)
        XCTAssertEqual(driver.connectRequests.first?.observedName, session.expectedPeripheralName.lowercased())
    }

    func testWrongObservedSensorCannotHideBehindMatchingAdvertisedNameOrReplacePending() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let correct = LibreWatchDiscoveryTestPeripheral()
        XCTAssertEqual(driver.discover(correct, name: session.expectedPeripheralName), .deferred)
        XCTAssertEqual(driver.discover(LibreWatchDiscoveryTestPeripheral(), name: "001122334455",
            advertisedName: session.expectedPeripheralName), .ignored)
        XCTAssertEqual(driver.release(), .connectRequested)
        XCTAssertTrue(driver.connectRequests.first?.peripheral === correct)
    }

    func testOnlyLatestVerifiedNativeCandidateIsRetainedDuringRetirement() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let first = LibreWatchDiscoveryTestPeripheral()
        let latest = LibreWatchDiscoveryTestPeripheral()
        XCTAssertEqual(driver.discover(first, name: session.expectedPeripheralName), .deferred)
        XCTAssertEqual(driver.discover(latest, name: session.expectedPeripheralName), .deferred)
        XCTAssertTrue(driver.connectRequests.isEmpty)
        XCTAssertEqual(driver.release(), .connectRequested)
        XCTAssertEqual(driver.connectRequests.count, 1)
        XCTAssertTrue(driver.connectRequests.first?.peripheral === latest)
    }

    func testPendingDiscoveryCannotCrossOwnershipChangeOrPhoneReturn() {
        for owner in [LibreWatchOwnership.iphone, .releasingToPhone, .releasingToWatch, .recovery] {
            let driver = LibreWatchDiscoveryTestDriver(session: session)
            driver.discover(LibreWatchDiscoveryTestPeripheral(), name: session.expectedPeripheralName)
            driver.ownership = owner
            XCTAssertEqual(driver.release(), .ignored)
            XCTAssertNil(driver.handoff.pending)
            driver.ownership = .watch
            XCTAssertEqual(driver.release(), .ignored)
            XCTAssertTrue(driver.connectRequests.isEmpty)
        }
    }

    func testPendingDiscoveryCannotCrossCentralOrConnectionGeneration() {
        for changesCentral in [false, true] {
            let driver = LibreWatchDiscoveryTestDriver(session: session)
            driver.discover(LibreWatchDiscoveryTestPeripheral(), name: session.expectedPeripheralName)
            if changesCentral { driver.centralInstanceID = UUID() } else { driver.generation = UUID() }
            XCTAssertEqual(driver.release(), .ignored)
            XCTAssertNil(driver.handoff.pending)
            XCTAssertTrue(driver.connectRequests.isEmpty)
        }
    }

    func testPendingDiscoveryCannotCrossSessionOrSensorChange() {
        for changesSession in [false, true] {
            let driver = LibreWatchDiscoveryTestDriver(session: session)
            driver.discover(LibreWatchDiscoveryTestPeripheral(), name: session.expectedPeripheralName)
            driver.session = LibreWatchDirectSession(
                id: changesSession ? UUID() : session.id, createdAt: session.createdAt,
                sensorUID: changesSession ? session.sensorUID : Data(repeating: 9, count: 8),
                patchInfo: session.patchInfo, sensorSerialNumber: session.sensorSerialNumber,
                sensorTypeRawValue: session.sensorTypeRawValue,
                expectedPeripheralName: session.expectedPeripheralName, unlockCode: session.unlockCode,
                unlockCount: session.unlockCount, algorithmParameters: session.algorithmParameters)
            XCTAssertEqual(driver.release(), .ignored)
            XCTAssertNil(driver.handoff.pending)
            XCTAssertTrue(driver.connectRequests.isEmpty)
        }
    }

    func testUnlockCounterRefreshDoesNotDiscardTheSameSensorDiscovery() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        driver.discover(LibreWatchDiscoveryTestPeripheral(), name: session.expectedPeripheralName)
        driver.session.unlockCount += 1
        XCTAssertEqual(driver.release(), .connectRequested)
        XCTAssertEqual(driver.session.unlockCount, session.unlockCount + 1)
    }

    func testPendingDiscoveryRequiresPoweredOnAndAnAvailableSelectionPath() {
        for losesPower in [false, true] {
            let driver = LibreWatchDiscoveryTestDriver(session: session)
            driver.discover(LibreWatchDiscoveryTestPeripheral(), name: session.expectedPeripheralName)
            if losesPower { driver.poweredOn = false } else { driver.selectionIsAllowed = false }
            XCTAssertEqual(driver.release(), .ignored)
            driver.poweredOn = true
            driver.selectionIsAllowed = true
            XCTAssertEqual(driver.release(), .ignored)
            XCTAssertTrue(driver.connectRequests.isEmpty)
        }
    }

    func testStopOrPowerResetInvalidatesPendingBeforeAnyLaterCallback() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        driver.discover(LibreWatchDiscoveryTestPeripheral(), name: session.expectedPeripheralName)
        driver.handoff.invalidate() // same production call used by stop/session/power-reset paths
        XCTAssertEqual(driver.release(), .ignored)
        XCTAssertTrue(driver.connectRequests.isEmpty)
    }

    func testPendingDiscoveryRejectsCandidateAlreadyConnectedOrConnectingElsewhere() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        driver.discover(peripheral, name: session.expectedPeripheralName)
        peripheral.isDisconnected = false
        XCTAssertEqual(driver.release(), .ignored)
        XCTAssertNil(driver.handoff.pending)
        XCTAssertTrue(driver.connectRequests.isEmpty)
    }

    func testPendingAdvertisementExpiryUsesInjectedMonotonicClockWithoutTimer() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        driver.discover(peripheral, name: session.expectedPeripheralName)
        driver.clock.uptime += 121
        // No background timer ran or changed Bluetooth state during this simulated suspension.
        XCTAssertNotNil(driver.handoff.pending)
        XCTAssertTrue(driver.connectRequests.isEmpty)
        XCTAssertEqual(driver.release(), .ignored)
        XCTAssertNil(driver.handoff.pending)
        XCTAssertEqual(driver.discover(peripheral, name: session.expectedPeripheralName), .connectRequested)
        XCTAssertEqual(driver.connectRequests.count, 1)
    }

    func testPendingDiscoveryIsRemovedBeforeReentrantReleaseAndImmediateDiscoveryStillWorks() {
        let driver = LibreWatchDiscoveryTestDriver(session: session)
        let peripheral = LibreWatchDiscoveryTestPeripheral()
        driver.discover(peripheral, name: session.expectedPeripheralName)
        var connections = 0
        XCTAssertEqual(driver.handoff.retiredPeripheralWasReleased(context: driver.context,
            isDisconnected: { $0.isDisconnected }, connect: { _ in
                connections += 1
                XCTAssertEqual(driver.handoff.retiredPeripheralWasReleased(context: driver.context,
                    isDisconnected: { $0.isDisconnected }, connect: { _ in connections += 1 }), .ignored)
            }), .connectRequested)
        XCTAssertEqual(connections, 1)
        driver.retirementIsPending = false
        XCTAssertEqual(driver.discover(peripheral, name: session.expectedPeripheralName), .connectRequested)
        XCTAssertEqual(driver.connectRequests.count, 1)
    }
}

private final class LibreWatchKnownPeripheralTestDriver {
    typealias Recovery = LibreWatchKnownPeripheralRecovery<LibreWatchDiscoveryTestPeripheral>
    let recovery = Recovery()
    let peripheral = LibreWatchDiscoveryTestPeripheral()
    var session: LibreWatchDirectSession
    var centralInstanceID = UUID()
    var generation = UUID()
    var ownership: LibreWatchOwnership = .watch
    var poweredOn = true
    var recoveryIsAllowed = true
    var retiredPeripheralIsReleased = true

    init(session: LibreWatchDirectSession) { self.session = session }

    var context: Recovery.Context {
        .init(session: session, centralInstanceID: centralInstanceID, generation: generation,
              ownership: ownership, bluetoothIsPoweredOn: poweredOn, recoveryIsAllowed: recoveryIsAllowed)
    }

    func frame() {
        recovery.recordValidFrame(from: peripheral, observedName: session.expectedPeripheralName, context: context)
    }

    @discardableResult
    func prepare(phase: LibreWatchConnectionTiming.Phase? = .connection,
                 systemReconnect: Bool = true) -> Bool {
        recovery.prepareForCancellation(of: peripheral, context: context,
                                        phase: phase, systemReconnectIsActive: systemReconnect)
    }

    func consume(_ outcome: LibreWatchConnectionTiming.CancellationResult = .confirmedDisconnected)
        -> Recovery.Candidate? {
        recovery.consumeAfterCancellation(of: peripheral, context: context, outcome: outcome,
            peripheralIsDisconnected: peripheral.isDisconnected,
            retiredPeripheralIsReleased: retiredPeripheralIsReleased)
    }
}

extension LibreWatchValuePipelineTests {
    func test4276StalledSystemReconnectsCanRetryKnownSensorBeforeAnotherAdvertisement() throws {
        // Replay the two stalled system attempts; the scan in 4276 discovered the sensor
        // 130 and 97 seconds after cancellation. Do not simulate a successful radio link.
        for scanDelay: TimeInterval in [130, 97] {
            let driver = LibreWatchKnownPeripheralTestDriver(session: session)
            var timing = LibreWatchConnectionTiming()
            driver.frame()
            let receivingGeneration = driver.generation
            timing.beginConnection(at: receivedAt, applicationIsActive: false,
                executionIsAvailable: true, monotonicTime: 1_000)
            driver.generation = timing.generation
            XCTAssertNotEqual(driver.generation, receivingGeneration)
            let deadline = try XCTUnwrap(timing.deadline)
            XCTAssertEqual(deadline.expiresAt.timeIntervalSince(receivedAt), 90)
            XCTAssertTrue(timing.timeoutIsCurrent(deadline, ownership: .watch, cancelling: false,
                at: receivedAt.addingTimeInterval(90), monotonicTime: 1_090))
            XCTAssertTrue(driver.prepare())
            timing.beginCancellation(at: receivedAt.addingTimeInterval(90))
            let cancellation = try XCTUnwrap(timing.deadline)
            let confirmedAt = receivedAt.addingTimeInterval(91)
            let outcome = try XCTUnwrap(timing.finishCancellation(cancellation, ownership: .watch,
                returningToPhone: false, peripheralIsDisconnected: true, at: confirmedAt))
            XCTAssertEqual(outcome, .confirmedDisconnected)
            // As in the collector, driver.context still represents the cancelled generation.
            let candidate = try XCTUnwrap(driver.consume(outcome))
            XCTAssertTrue(candidate.peripheral === driver.peripheral)
            XCTAssertEqual(candidate.observedName, session.expectedPeripheralName)
            timing.beginConnection(at: confirmedAt, applicationIsActive: false,
                executionIsAvailable: true, monotonicTime: 1_091)
            XCTAssertTrue(timing.canConnect(at: confirmedAt, peripheralIsDisconnected: true,
                retiredPeripheralIsReleased: true, monotonicTime: 1_091))
            XCTAssertLessThan(confirmedAt, receivedAt.addingTimeInterval(90 + scanDelay))
            XCTAssertEqual(timing.phase, .connection) // not receiving until real GATT/frame evidence
            XCTAssertEqual(timing.executionBudget?.remaining, 90)
        }
    }

    func testKnownPeripheralRetryIsConsumedOnceAndOnlyValidFrameReplenishesIt() throws {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        driver.frame()
        XCTAssertTrue(driver.prepare())
        XCTAssertNotNil(driver.consume())
        XCTAssertNil(driver.consume()) // duplicate legacy/modern cancellation callback
        driver.generation = UUID()
        // didConnect, setup, and a later stalled system reconnect without a new valid frame
        // must not create an unlimited cancel/connect cycle.
        XCTAssertFalse(driver.prepare())
        XCTAssertNil(driver.consume())
        driver.frame()
        XCTAssertTrue(driver.prepare())
        XCTAssertNotNil(driver.consume())
    }

    func testKnownPeripheralRetryRequiresAValidFrameAndAnObservedMatchingName() {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        XCTAssertFalse(driver.prepare())
        for name: String? in [nil, "001122334455"] {
            driver.recovery.recordValidFrame(from: driver.peripheral, observedName: name, context: driver.context)
            XCTAssertFalse(driver.prepare())
            XCTAssertNil(driver.consume())
        }
        driver.recovery.recordValidFrame(from: driver.peripheral,
            observedName: session.expectedPeripheralName.lowercased(), context: driver.context)
        XCTAssertTrue(driver.prepare())
        XCTAssertEqual(driver.consume()?.observedName, session.expectedPeripheralName.lowercased())
    }

    func testFirstConnectionGATTAndLivenessRecoveryRetainExistingScanFallback() {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        for phase: LibreWatchConnectionTiming.Phase? in [nil, .services, .characteristics,
                .notifications, .unlock, .receiving, .cancelling] {
            driver.frame()
            XCTAssertFalse(driver.prepare(phase: phase))
            XCTAssertNil(driver.consume())
        }
        driver.frame()
        XCTAssertFalse(driver.prepare(systemReconnect: false))
        XCTAssertNil(driver.consume())
    }

    func testKnownPeripheralRetryNeverUsesUnconfirmedCancellationOrOutstandingRetirement() {
        for outcome in [LibreWatchConnectionTiming.CancellationResult.retireForScan, .awaitConfirmedDisconnection] {
            let driver = LibreWatchKnownPeripheralTestDriver(session: session)
            driver.frame()
            XCTAssertTrue(driver.prepare())
            XCTAssertNil(driver.consume(outcome))
            XCTAssertNil(driver.consume()) // late proof cannot resurrect a retired ticket
        }
        for nativeStillConnected in [false, true] {
            let driver = LibreWatchKnownPeripheralTestDriver(session: session)
            driver.frame()
            XCTAssertTrue(driver.prepare())
            driver.peripheral.isDisconnected = !nativeStillConnected
            driver.retiredPeripheralIsReleased = nativeStillConnected
            XCTAssertNil(driver.consume())
            driver.peripheral.isDisconnected = true
            driver.retiredPeripheralIsReleased = true
            XCTAssertNil(driver.consume())
        }
    }

    func testKnownPeripheralRetryRejectsEveryNonWatchOwnerIncludingPhoneReturn() {
        for owner in [LibreWatchOwnership.iphone, .releasingToPhone, .releasingToWatch, .recovery] {
            let driver = LibreWatchKnownPeripheralTestDriver(session: session)
            driver.frame()
            XCTAssertTrue(driver.prepare())
            driver.ownership = owner
            XCTAssertNil(driver.consume())
            driver.ownership = .watch
            XCTAssertNil(driver.consume())
            XCTAssertFalse(driver.prepare())
        }
    }

    func testKnownPeripheralRetryRejectsChangedSessionSensorCentralAndCancellationGeneration() {
        for change in 0..<4 {
            let driver = LibreWatchKnownPeripheralTestDriver(session: session)
            driver.frame()
            XCTAssertTrue(driver.prepare())
            if change < 2 {
                driver.session = LibreWatchDirectSession(
                    id: change == 0 ? UUID() : session.id, createdAt: session.createdAt,
                    sensorUID: change == 1 ? Data(repeating: 9, count: 8) : session.sensorUID,
                    patchInfo: session.patchInfo, sensorSerialNumber: session.sensorSerialNumber,
                    sensorTypeRawValue: session.sensorTypeRawValue,
                    expectedPeripheralName: session.expectedPeripheralName, unlockCode: session.unlockCode,
                    unlockCount: session.unlockCount, algorithmParameters: session.algorithmParameters)
            } else if change == 2 {
                driver.centralInstanceID = UUID()
            } else {
                driver.generation = UUID()
            }
            XCTAssertNil(driver.consume())
            XCTAssertFalse(driver.prepare())
        }
    }

    func testKnownPeripheralRetryRejectsDifferentNativeObjectEvenWithSameSensorName() {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        let replacement = LibreWatchDiscoveryTestPeripheral()
        driver.frame()
        XCTAssertFalse(driver.recovery.prepareForCancellation(of: replacement, context: driver.context,
            phase: .connection, systemReconnectIsActive: true))
        driver.frame()
        XCTAssertTrue(driver.prepare())
        XCTAssertNil(driver.recovery.consumeAfterCancellation(of: replacement, context: driver.context,
            outcome: .confirmedDisconnected, peripheralIsDisconnected: true, retiredPeripheralIsReleased: true))
        XCTAssertNil(driver.consume())
    }

    func testKnownPeripheralRetryRejectsPowerLossOrNoExecutionOpportunity() {
        for losesPower in [false, true] {
            let driver = LibreWatchKnownPeripheralTestDriver(session: session)
            driver.frame()
            XCTAssertTrue(driver.prepare())
            if losesPower { driver.poweredOn = false } else { driver.recoveryIsAllowed = false }
            XCTAssertNil(driver.consume())
            driver.poweredOn = true
            driver.recoveryIsAllowed = true
            XCTAssertNil(driver.consume())
        }
    }

    func testKnownPeripheralRetryCannotCarryFrameEvidenceAcrossCentralChangeBeforeCancellation() {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        driver.frame()
        driver.centralInstanceID = UUID()
        XCTAssertFalse(driver.prepare())
        XCTAssertNil(driver.consume())
    }

    func testKnownPeripheralRetryInvalidationClearsBothFrameEvidenceAndPreparedRetry() {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        driver.frame()
        driver.recovery.invalidate()
        XCTAssertFalse(driver.prepare())
        driver.frame()
        XCTAssertTrue(driver.prepare())
        driver.recovery.invalidate()
        XCTAssertNil(driver.consume())
    }

    func testKnownPeripheralRetryAllowsUnlockCounterRefreshButKeepsNormalRetryDeadline() throws {
        let driver = LibreWatchKnownPeripheralTestDriver(session: session)
        driver.frame()
        driver.session.unlockCount += 1
        XCTAssertTrue(driver.prepare())
        XCTAssertNotNil(driver.consume())
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
            executionIsAvailable: true, monotonicTime: 100)
        let deadline = try XCTUnwrap(timing.deadline)
        // An immediate failed-connect callback stays within the same 90-second budget.
        timing.beginConnection(at: receivedAt.addingTimeInterval(60), applicationIsActive: false,
            executionIsAvailable: true, monotonicTime: 160)
        XCTAssertEqual(timing.deadline, deadline)
        XCTAssertEqual(timing.failedConnectionAction(at: receivedAt.addingTimeInterval(90),
            bluetoothIsPoweredOn: true, monotonicTime: 190), .scanConfirmedSensor)
        XCTAssertFalse(driver.prepare())
    }
}

final class LibreWatchValuePipelineTests: XCTestCase {
    private let receivedAt = Date(timeIntervalSince1970: 1_788_333_200)

    override func tearDown() {
        clearPhoneLibreParserCache()
        super.tearDown()
    }

    func testSameDecryptedFrameProducesSameNativeValueOnWatchAndIPhone() throws {
        let frame = decryptedFrame(currentRaw: 847, previousRaw: 830)
        let watchReading = try Libre2WatchDirectAlgorithms.parseDirectReading(
            decryptedData: frame,
            parameters: watchAlgorithmParameters,
            receivedAt: receivedAt
        )

        let phoneReading = phoneParsedValue(frame: frame, parameters: phoneAlgorithmParameters)

        XCTAssertEqual(watchReading.rawGlucose, 847)
        XCTAssertEqual(watchReading.previousRawGlucose, 830)
        XCTAssertEqual(watchReading.nativeGlucoseMGDL, phoneReading, accuracy: 0.000_001)
    }

    func testRawGlucoseTimesLibreMultiplierMatchesNormalIPhoneXDripInput() throws {
        let frame = decryptedFrame(currentRaw: 847, previousRaw: 830)
        let watchReading = try Libre2WatchDirectAlgorithms.parseDirectReading(
            decryptedData: frame,
            parameters: watchAlgorithmParameters,
            receivedAt: receivedAt
        )
        let payload = watchReading.payload(
            sessionID: session.id,
            valueDomain: .xDripRawGlucose,
            calibrationRevision: 10
        )

        let phoneInput = phoneParsedValue(frame: frame, parameters: nil)

        XCTAssertEqual(payload.xDripCalibrationInput, Double(847) * ConstantsBloodGlucose.libreMultiplier)
        XCTAssertEqual(payload.xDripCalibrationInput, phoneInput, accuracy: 0.000_001)
    }

    func testWatchAndIPhoneFinalValuesMatchForFixedAndNonFixedSlope() throws {
        let reading = payload(raw: 900, previousRaw: 875, domain: .xDripRawGlucose)

        for calibrationType in [LibreWatchCalibrationType.fixedSlope, .nonFixedSlope] {
            let snapshot = calibration(
                type: calibrationType,
                slope: 1.08,
                intercept: -7.5
            )
            let iPhoneDivider = calibrationType == .fixedSlope
                ? Libre1Calibrator().rawValueDivider
                : Libre1NonFixedSlopeCalibrator().rawValueDivider
            let expectedIPhoneValue = iphoneCalibratedValue(
                input: reading.xDripCalibrationInput,
                slope: snapshot.slope,
                intercept: snapshot.intercept,
                divider: iPhoneDivider
            )

            XCTAssertEqual(snapshot.rawValueDivider, iPhoneDivider)
            let watchValue = try XCTUnwrap(snapshot.displayedGlucose(for: reading))
            XCTAssertEqual(watchValue, expectedIPhoneValue, accuracy: 0.000_001)
        }
    }

    func testFactoryValueUsesNativeDomainWithoutSecondCalibration() throws {
        let reading = payload(
            native: 112.4,
            previousNative: 110.2,
            raw: 950,
            previousRaw: 930,
            domain: .factoryNativeMGDL
        )
        let snapshot = calibration(type: .factoryCalibrated, slope: 1, intercept: 0)

        let watchValue = try XCTUnwrap(snapshot.displayedGlucose(for: reading))
        XCTAssertEqual(watchValue, 112.4, accuracy: 0.000_001)
        XCTAssertEqual(reading.sourceValue(for: snapshot.requiredValueDomain), 112.4, accuracy: 0.000_001)
        XCTAssertNotEqual(watchValue, reading.xDripCalibrationInput)
    }

    func testNativeFourPointSevenDoesNotBecomeLowWithXDripCalibration() throws {
        let reading = payload(
            native: 4.7 / ConstantsBloodGlucose.mgDlToMmoll,
            previousNative: 82,
            raw: 720,
            previousRaw: 700,
            domain: .xDripRawGlucose
        )
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let iPhoneDivider = Libre1Calibrator().rawValueDivider

        let displayed = try XCTUnwrap(snapshot.displayedGlucose(for: reading))
        XCTAssertEqual(displayed, Double(720) * ConstantsBloodGlucose.libreMultiplier / iPhoneDivider, accuracy: 0.000_001)
        XCTAssertGreaterThanOrEqual(displayed, 40)
        XCTAssertEqual(displayed * ConstantsBloodGlucose.mgDlToMmoll, 4.7, accuracy: 0.02)

        let formerWrongDomainResult = iphoneCalibratedValue(
            input: reading.nativeGlucoseMGDL,
            slope: 1,
            intercept: 0,
            divider: 1_000
        )
        XCTAssertEqual(formerWrongDomainResult, 38)
        XCTAssertNotEqual(displayed, formerWrongDomainResult)
    }

    func testTrendAndDeltaUseSelectedDomainWithoutIntercept() throws {
        let reading = payload(raw: 900, previousRaw: 850, domain: .xDripRawGlucose)
        let snapshot = calibration(type: .nonFixedSlope, slope: 1.2, intercept: 45)
        let sourceDifference = Double(60) * ConstantsBloodGlucose.libreMultiplier

        let expectedTrend = 1.2 * (
            (Double(900 - 850) * ConstantsBloodGlucose.libreMultiplier) / 2
        ) / 1_000
        let expectedDelta = 1.2 * sourceDifference / 1_000

        let watchTrend = try XCTUnwrap(snapshot.displayedTrend(for: reading))
        let watchDelta = try XCTUnwrap(snapshot.displayedDelta(sourceDelta: sourceDifference))
        XCTAssertEqual(watchTrend, expectedTrend, accuracy: 0.000_001)
        XCTAssertEqual(watchDelta, expectedDelta, accuracy: 0.000_001)
        XCTAssertNotEqual(watchTrend, expectedTrend + snapshot.intercept)
        XCTAssertNotEqual(watchDelta, expectedDelta + snapshot.intercept)
    }

    func testOldOrIncompletePayloadCannotProduceOrPersistFalseLow() throws {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let oldVersion = payload(
            version: 1,
            raw: 720,
            previousRaw: 700,
            domain: .xDripRawGlucose
        )
        let incomplete = payload(
            raw: 0,
            previousRaw: 700,
            domain: .xDripRawGlucose
        )

        XCTAssertFalse(oldVersion.isValid(for: snapshot))
        XCTAssertFalse(incomplete.isValid(for: snapshot))
        XCTAssertNil(snapshot.displayedGlucose(for: oldVersion))
        XCTAssertNil(snapshot.displayedGlucose(for: incomplete))

        let legacyJSON = try JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString,
            "sessionID": session.id.uuidString,
            "glucoseMGDL": 84.7,
            "sensorTimeInMinutes": 1_000,
            "receivedAt": receivedAt.timeIntervalSinceReferenceDate
        ])
        XCTAssertNil(try? JSONDecoder().decode(LibreWatchDirectReadingPayload.self, from: legacyJSON))

        let defaults = isolatedDefaults()
        defaults.set(legacyJSON, forKey: LibreWatchMessageKey.legacyPersistedReading)
        XCTAssertNil(LibreWatchSessionStore.loadReading(defaults: defaults))
        XCTAssertNil(defaults.data(forKey: LibreWatchMessageKey.legacyPersistedReading))
    }

    func testCalibrationAndAlgorithmStayStableAcrossOwnershipCycle() {
        let defaults = isolatedDefaults()
        let snapshot = calibration(type: .nonFixedSlope, slope: 1.17, intercept: -11)
        LibreWatchSessionStore.saveSession(session, defaults: defaults)
        LibreWatchSessionStore.saveCalibration(snapshot, defaults: defaults)

        var ownership = LibreWatchOwnership.iphone
        for next in [
            LibreWatchOwnership.releasingToWatch,
            .watch,
            .watch,
            .releasingToPhone,
            .iphone
        ] {
            XCTAssertTrue(ownership.canTransition(to: next))
            ownership = next
            LibreWatchSessionStore.saveOwnership(ownership, defaults: defaults)
            XCTAssertEqual(LibreWatchSessionStore.loadCalibration(defaults: defaults), snapshot)
            XCTAssertEqual(
                LibreWatchSessionStore.loadCalibration(defaults: defaults)?.requiredValueDomain,
                .xDripRawGlucose
            )
        }
    }

    func testReadingOlderThanThreeMinutesKeepsValueButHidesTrendAndDelta() throws {
        let reading = payload(raw: 900, previousRaw: 875, domain: .xDripRawGlucose)
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let sourceDelta = Double(25) * ConstantsBloodGlucose.libreMultiplier

        let current = try XCTUnwrap(snapshot.presentation(
            for: reading,
            sourceDelta: sourceDelta,
            at: receivedAt.addingTimeInterval(179)
        ))
        let stale = try XCTUnwrap(snapshot.presentation(
            for: reading,
            sourceDelta: sourceDelta,
            at: receivedAt.addingTimeInterval(181)
        ))

        XCTAssertFalse(current.isStale)
        XCTAssertNotNil(current.trendMGDLPerMinute)
        XCTAssertNotNil(current.deltaMGDL)
        XCTAssertTrue(stale.isStale)
        XCTAssertEqual(stale.glucoseMGDL, current.glucoseMGDL, accuracy: 0.000_001)
        XCTAssertNil(stale.trendMGDLPerMinute)
        XCTAssertNil(stale.deltaMGDL)
    }

    func testDirectDeltaAcceptsThreeMinuteBoundaryButRejectsLongSuspensionGap() throws {
        let snapshot = calibration(type: .fixedSlope, slope: 1.1, intercept: 20)
        let previous = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: receivedAt
        )
        let boundary = payload(
            raw: 820,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: receivedAt.addingTimeInterval(LibreWatchDirectDeltaPolicy.maximumGap)
        )
        let afterSuspension = payload(
            raw: 830,
            previousRaw: 820,
            domain: .xDripRawGlucose,
            sensorTime: 1_002,
            at: receivedAt.addingTimeInterval(LibreWatchDirectDeltaPolicy.maximumGap + 0.001)
        )

        XCTAssertEqual(
            try XCTUnwrap(LibreWatchDirectDeltaPolicy.sourceDelta(
                current: boundary,
                previous: previous,
                calibration: snapshot
            )),
            boundary.xDripCalibrationInput - previous.xDripCalibrationInput,
            accuracy: 0.000_001
        )
        XCTAssertNil(LibreWatchDirectDeltaPolicy.sourceDelta(
            current: afterSuspension,
            previous: previous,
            calibration: snapshot
        ))
    }

    func testDirectDeltaRejectsWrongSessionDomainRevisionAndSensorOrder() {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0, revision: 10)
        let previous = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: receivedAt,
            revision: 10
        )
        let wrongSession = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: receivedAt.addingTimeInterval(60),
            sessionID: UUID()
        )
        let wrongDomain = payload(
            raw: 810,
            previousRaw: 800,
            domain: .factoryNativeMGDL,
            sensorTime: 1_001,
            at: receivedAt.addingTimeInterval(60)
        )
        let wrongRevision = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: receivedAt.addingTimeInterval(60),
            revision: 9
        )
        let nonIncreasingSensorTime = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: receivedAt.addingTimeInterval(60)
        )

        for current in [wrongSession, wrongDomain, wrongRevision, nonIncreasingSensorTime] {
            XCTAssertNil(LibreWatchDirectDeltaPolicy.sourceDelta(
                current: current,
                previous: previous,
                calibration: snapshot
            ))
        }
    }

    func testFortyEightMinuteGapFromNinePointSevenToSixPointSevenHasNoDeltaButKeepsTrend() throws {
        let snapshot = calibration(type: .factoryCalibrated, slope: 1, intercept: 0)
        let previous = payload(
            native: 9.7 * ConstantsBloodGlucose.mmollToMgdl,
            previousNative: 9.6 * ConstantsBloodGlucose.mmollToMgdl,
            raw: 900,
            previousRaw: 890,
            domain: .factoryNativeMGDL,
            sensorTime: 1_000,
            at: receivedAt
        )
        let current = payload(
            native: 6.7 * ConstantsBloodGlucose.mmollToMgdl,
            previousNative: 6.6 * ConstantsBloodGlucose.mmollToMgdl,
            raw: 700,
            previousRaw: 690,
            domain: .factoryNativeMGDL,
            sensorTime: 1_048,
            at: receivedAt.addingTimeInterval(48 * 60)
        )

        let sourceDelta = LibreWatchDirectDeltaPolicy.sourceDelta(
            current: current,
            previous: previous,
            calibration: snapshot
        )
        let presentation = try XCTUnwrap(snapshot.presentation(
            for: current,
            sourceDelta: sourceDelta,
            at: current.receivedAt.addingTimeInterval(1)
        ))

        XCTAssertNil(sourceDelta)
        XCTAssertNil(presentation.deltaMGDL)
        XCTAssertNotNil(presentation.trendMGDLPerMinute)
    }

    func testDirectWatchDisplayAndComplicationDistinguishUnknownDeltaFromMeasuredZero() throws {
        let snapshot = calibration(type: .factoryCalibrated, slope: 1, intercept: 0)
        let current = payload(native: 120, previousNative: 118, raw: 850, previousRaw: 840,
                              domain: .factoryNativeMGDL, sensorTime: 1_000)
        let previous = payload(native: 120, raw: 850, previousRaw: 840, domain: .factoryNativeMGDL,
                               sensorTime: 999, at: receivedAt.addingTimeInterval(-60))
        let beforeGap = payload(native: 160, raw: 900, previousRaw: 890, domain: .factoryNativeMGDL,
                                sensorTime: 952, at: receivedAt.addingTimeInterval(-48 * 60))
        let cases: [(String, LibreWatchDirectReadingPayload?, Double?)] = [
            ("first reading", nil, nil), ("first reading after gap", beforeGap, nil),
            ("two equal readings one minute apart", previous, 0)
        ]
        for isMgDl in [true, false] {
            var publication = ComplicationPublicationState()
            var written: Data?
            for (name, prior, expected) in cases {
                let sourceDelta = prior.flatMap {
                    LibreWatchDirectDeltaPolicy.sourceDelta(current: current, previous: $0, calibration: snapshot)
                }
                let display = try XCTUnwrap(snapshot.presentation(for: current, sourceDelta: sourceDelta, at: receivedAt))
                let delta = WatchGlucoseDelta.inUserUnit(directMgDl: display.deltaMGDL, isMgDl: isMgDl)
                XCTAssertEqual(delta, expected, name)
                let expectedText: String? = expected == nil ? nil : (isMgDl ? "+0" : "+0.0")
                XCTAssertEqual(WatchGlucoseDelta.formatted(delta, isMgDl: isMgDl), expectedText, name)
                XCTAssertEqual(display.glucoseMGDL, 120, name)
                XCTAssertNotNil(display.trendMGDLPerMinute, name)

                var model = complicationSnapshot(at: receivedAt, source: .directLibre)
                model.isMgDl = isMgDl
                model.bgReadingValues = [display.glucoseMGDL]
                model.bgReadingDatesAsDouble = [receivedAt.timeIntervalSince1970]
                model.deltaValueInUserUnit = delta
                _ = publication.publishIfChanged(model, at: receivedAt, write: { written = $0 }, reload: {})
                let restored = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(written))
                XCTAssertEqual(restored.deltaValueInUserUnit, expected, name)
                XCTAssertEqual(WatchGlucoseDelta.formatted(restored.deltaValueInUserUnit, isMgDl: restored.isMgDl),
                               expectedText, name)
            }
        }
    }

    func testWatchDeltaUsesTheDirectConversionAndKeepsPhoneValuesInTheirReportedUnit() {
        for sign in [-1.0, 1.0] {
            let direct = 18.0182 * sign
            XCTAssertEqual(WatchGlucoseDelta.inUserUnit(directMgDl: direct, isMgDl: true), direct)
            XCTAssertEqual(WatchGlucoseDelta.inUserUnit(directMgDl: direct, isMgDl: false), sign)
        }
        // Phone snapshots already contain the change in the user-selected unit.
        XCTAssertEqual(WatchGlucoseDelta.formatted(0.5, isMgDl: false), "+0.5")
        XCTAssertEqual(WatchGlucoseDelta.formatted(-2.0, isMgDl: true), "-2")
    }

    func testActiveApplicationAllowsRecoveryWithoutExtendedRuntime() {
        XCTAssertTrue(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationIsActive: true,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertTrue(LibreWatchLifecyclePolicy.shouldStartExtendedRuntime(
            userInitiatedTakeover: true,
            applicationIsActive: true,
            ownership: .watch,
            alreadyHasSession: false
        ))
    }

    func testInactiveApplicationAllowsRecoveryWhileExtendedRuntimeIsRunning() {
        XCTAssertTrue(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationIsActive: false,
            extendedRuntimeIsRunning: true,
            ownership: .watch
        ))
    }

    func testInactiveWatchOwnerPreservesCoreBluetoothWithoutStartingTimedRecovery() {
        XCTAssertFalse(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationIsActive: false,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertTrue(LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(
            ownership: .watch
        ))
        XCTAssertFalse(LibreWatchLifecyclePolicy.shouldStartExtendedRuntime(
            userInitiatedTakeover: false,
            applicationIsActive: true,
            ownership: .watch,
            alreadyHasSession: false
        ))
    }

    func testSystemAutoReconnectDoesNotStartParallelManualConnection() {
        let action = LibreWatchLifecyclePolicy.disconnectRecoveryAction(
            isDeliberate: false,
            systemIsReconnecting: true,
            ownership: .watch
        )

        XCTAssertEqual(action, .waitForSystemReconnect)
        XCTAssertNotEqual(action, .reconnectManually)
    }

    func testLongInactivePeriodPreservesEventDrivenRecoveryAfterForegroundRefresh() {
        XCTAssertFalse(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationIsActive: false,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertTrue(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationIsActive: true,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertTrue(LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(
            ownership: .watch
        ))
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.disconnectRecoveryAction(
                isDeliberate: false,
                systemIsReconnecting: true,
                ownership: .watch
            ),
            .waitForSystemReconnect
        )
    }

    func testInactiveWatchOwnerAllowsOnlyOneManualConnectPerDisconnectDelivery() {
        let action = LibreWatchLifecyclePolicy.disconnectRecoveryAction(
            isDeliberate: false,
            systemIsReconnecting: false,
            ownership: .watch
        )
        var disconnectWasHandled = false
        var manualConnectCount = 0

        for _ in 0 ..< 2 {
            guard LibreWatchLifecyclePolicy.shouldHandleDisconnect(
                alreadyHandled: disconnectWasHandled
            ) else { continue }
            disconnectWasHandled = true
            if action == .reconnectManually {
                manualConnectCount += 1
            }
        }

        XCTAssertEqual(action, .reconnectManually)
        XCTAssertEqual(manualConnectCount, 1)
    }

    func testSuspendedWatchOwnerStartsNoFallbackTimerOrScanLoop() {
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.reconnectFallbackAction(
                deadline: receivedAt.addingTimeInterval(90),
                now: receivedAt.addingTimeInterval(300),
                applicationIsActive: false,
                extendedRuntimeIsRunning: false,
                ownership: .watch
            ),
            .noAdditionalWork
        )
        XCTAssertNil(LibreWatchLifecyclePolicy.noDataRecoveryDelay(
            applicationIsActive: false,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
    }

    func testReceivingSuspensionResumesBudgetWithoutImmediateBluetoothAction() throws {
        var timing = LibreWatchConnectionTiming()
        let firstFrameAt = receivedAt
        timing.receivedPacketOrEnabledNotifications(at: firstFrameAt)
        timing.recordReceivingProgress(
            at: firstFrameAt,
            timeout: 120,
            executionIsAvailable: true,
            monotonicTime: 1_000
        )
        let generation = timing.generation
        let beforeSuspension = try XCTUnwrap(timing.deadline)

        let suspendedAt = firstFrameAt.addingTimeInterval(30)
        XCTAssertTrue(timing.setExecutionAvailable(
            false,
            at: suspendedAt,
            monotonicTime: 1_030
        ))
        XCTAssertNil(timing.deadline)
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(
                at: suspendedAt,
                monotonicTime: 1_030
            )),
            90,
            accuracy: 0.000_001
        )

        // Several wall-clock minutes without execution do not consume the paused allowance.
        let resumedAt = suspendedAt.addingTimeInterval(20 * 60)
        XCTAssertTrue(timing.setExecutionAvailable(
            true,
            at: resumedAt,
            monotonicTime: 2_500
        ))
        let resumed = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(timing.generation, generation)
        XCTAssertEqual(resumed.expiresAt, resumedAt.addingTimeInterval(90))
        XCTAssertFalse(timing.timeoutIsCurrent(
            beforeSuspension,
            ownership: .watch,
            cancelling: false,
            at: resumedAt,
            monotonicTime: 2_500
        ))
        XCTAssertFalse(timing.timeoutIsCurrent(
            resumed,
            ownership: .watch,
            cancelling: false,
            at: resumedAt,
            monotonicTime: 2_500
        ))
        let timeoutIsDue = timing.timeoutIsCurrent(
            resumed,
            ownership: .watch,
            cancelling: false,
            at: resumedAt,
            monotonicTime: 2_500
        )
        let recordedBluetoothActions: [LibreWatchExpiredPhaseAction] = timeoutIsDue
            ? [LibreWatchExpiredPhasePolicy.action(
                phase: timing.phase,
                peripheralState: .connected,
                ownership: .watch,
                cancellationIsActive: false
            )]
            : []
        XCTAssertTrue(recordedBluetoothActions.isEmpty) // no cancel, scan, or connect
    }

    func testValidFrameAfterResumeInvalidatesOldTimerBeforeDownstreamDecision() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        timing.recordReceivingProgress(
            at: receivedAt,
            timeout: 120,
            executionIsAvailable: true,
            monotonicTime: 100
        )
        XCTAssertTrue(timing.setExecutionAvailable(
            false,
            at: receivedAt.addingTimeInterval(20),
            monotonicTime: 120
        ))
        let resumedAt = receivedAt.addingTimeInterval(900)
        XCTAssertTrue(timing.setExecutionAvailable(
            true,
            at: resumedAt,
            monotonicTime: 900
        ))
        let resumeTimer = try XCTUnwrap(timing.deadline)

        var liveness = LibreWatchFrameLiveness()
        let frameAt = resumedAt.addingTimeInterval(61)
        liveness.validFrame(at: frameAt)
        timing.receivedPacketOrEnabledNotifications(at: frameAt)
        timing.recordReceivingProgress(
            at: frameAt,
            timeout: 120,
            executionIsAvailable: true,
            monotonicTime: 961
        )
        let accepted = false // duplicate/out-of-order clinical payload

        XCTAssertFalse(accepted)
        XCTAssertEqual(liveness.lastValidBLEFrameAt, frameAt)
        XCTAssertEqual(timing.dataExpectedSince, frameAt)
        XCTAssertFalse(timing.timeoutIsCurrent(
            resumeTimer,
            ownership: .watch,
            cancelling: false,
            at: resumeTimer.expiresAt,
            monotonicTime: try XCTUnwrap(resumeTimer.monotonicExpiresAt)
        ))
        XCTAssertNotEqual(timing.deadline?.token, resumeTimer.token)
    }

    func testRestoredConnectedStreamWaitsForPoweredOnThenReusesExactNotificationStream() {
        let generation = UUID()
        var restoration = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation
        )

        XCTAssertEqual(restorationAction(
            &restoration,
            generation: generation,
            centralIsPoweredOn: false
        ), .waitForBluetooth)
        XCTAssertFalse(restoration.awaitingStreamEvidence)

        XCTAssertEqual(restorationAction(
            &restoration,
            generation: generation
        ), .awaitExistingStream)
        XCTAssertTrue(restoration.awaitingStreamEvidence)
    }

    func testPartialRestorationDiscoversOnlyTheFirstMissingLayer() {
        let generation = UUID()
        XCTAssertEqual(freshRestorationAction(
            generation: generation,
            hasService: false,
            hasWriteCharacteristic: false,
            hasReceiveCharacteristic: false,
            receiveIsNotifying: false
        ),
                       .discoverServices)
        XCTAssertEqual(freshRestorationAction(
            generation: generation,
            hasService: true,
            hasWriteCharacteristic: true,
            hasReceiveCharacteristic: false,
            receiveIsNotifying: false
        ),
                       .discoverCharacteristics)
        XCTAssertEqual(freshRestorationAction(
            generation: generation,
            hasService: true,
            hasWriteCharacteristic: true,
            hasReceiveCharacteristic: true,
            receiveIsNotifying: false
        ),
                       .enableNotifications)
        XCTAssertEqual(freshRestorationAction(
            generation: generation,
            hasService: true,
            hasWriteCharacteristic: true,
            hasReceiveCharacteristic: true,
            receiveIsNotifying: true
        ),
                       .awaitExistingStream)
    }

    func testDisconnectedRestorationDiscardsStaleGATTGraphBeforeReconnect() {
        let restoredGeneration = UUID()
        let reconnectedGeneration = UUID()
        var restoration = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: restoredGeneration
        )

        // CoreBluetooth service/characteristic objects restored for the old link are invalid
        // after a real disconnect, even if their UUIDs and isNotifying flags still look usable.
        restoration.beginConnectionGeneration(reconnectedGeneration)
        XCTAssertEqual(restorationAction(
            &restoration,
            generation: reconnectedGeneration,
            hasService: true,
            hasWriteCharacteristic: true,
            hasReceiveCharacteristic: true,
            receiveIsNotifying: true
        ), .discoverServices)
    }

    func testRestorationObjectGraphIsReusableOnlyForAnActuallyConnectedRestore() {
        let generation = UUID()
        var connected = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation,
            mayReuseRestoredObjectGraph: true
        )
        var disconnected = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation,
            mayReuseRestoredObjectGraph: false
        )

        XCTAssertEqual(restorationAction(&connected, generation: generation), .awaitExistingStream)
        XCTAssertEqual(restorationAction(&disconnected, generation: generation), .discoverServices)
    }

    func testDidConnectRetiresStaleRestoredSetupAndReceivingGraphs() {
        for interruptedPhase in [
            LibreWatchConnectionTiming.Phase.services,
            .characteristics,
            .receiving
        ] {
            var timing = LibreWatchConnectionTiming()
            if interruptedPhase == .receiving {
                timing.receivedPacketOrEnabledNotifications(at: receivedAt)
            } else {
                timing.beginSetup(at: receivedAt, startingAt: interruptedPhase)
            }
            let oldGeneration = timing.generation
            var restoration = LibreWatchRestorationState(
                sessionID: session.id,
                sensorIdentity: session.redactedIdentity(),
                generation: oldGeneration,
                mayReuseRestoredObjectGraph: true
            )

            XCTAssertTrue(timing.acceptDidConnect(
                at: receivedAt.addingTimeInterval(1),
                applicationIsActive: false
            ))
            restoration.beginConnectionGeneration(timing.generation)

            XCTAssertNotEqual(timing.generation, oldGeneration)
            XCTAssertEqual(restorationAction(
                &restoration,
                generation: timing.generation,
                connectionPhase: timing.phase
            ), .discoverServices)
        }
    }

    func testRestoredPeripheralSelectionRequiresOneObservedExactName() {
        let expected = session.expectedPeripheralName
        XCTAssertEqual(
            LibreWatchRestoredPeripheralSelection.select(
                observedNames: ["WRONG", expected, nil], expectedSession: session
            ),
            .match(index: 1)
        )
        XCTAssertEqual(
            LibreWatchRestoredPeripheralSelection.unselectedIndices(count: 3, selectedIndex: 1),
            [0, 2]
        )
        XCTAssertEqual(
            LibreWatchRestoredPeripheralSelection.select(
                observedNames: [nil], expectedSession: session
            ),
            .unresolved
        )
        XCTAssertEqual(
            LibreWatchRestoredPeripheralSelection.select(
                observedNames: ["WRONG"], expectedSession: session
            ),
            .mismatch
        )
        XCTAssertEqual(
            LibreWatchRestoredPeripheralSelection.select(
                observedNames: [expected, expected], expectedSession: session
            ),
            .ambiguous
        )
    }

    func testRepeatedRestorationCallbacksDoNotRenewInFlightGATTBudget() throws {
        let generation = UUID()
        var restoration = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation
        )
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt, startingAt: .notifications)
        let original = try XCTUnwrap(timing.deadline)

        for _ in 0 ..< 5 {
            XCTAssertEqual(restorationAction(
                &restoration,
                generation: generation,
                connectionPhase: timing.phase
            ), .waitForCurrentOperation)
        }
        XCTAssertEqual(timing.deadline, original)
    }

    func testUnknownRestoredUnlockStatusGetsOneBoundedUnlockAttempt() throws {
        let generation = UUID()
        let token = UUID()
        var restoration = LibreWatchRestorationState(
            token: token,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation
        )
        XCTAssertEqual(restorationAction(
            &restoration,
            generation: generation
        ), .awaitExistingStream)

        XCTAssertTrue(restoration.claimUnknownUnlockRecovery(
            capturedToken: token,
            currentGeneration: generation,
            phase: .notifications,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            ownership: .watch,
            cancellationIsActive: false
        ))
        XCTAssertFalse(restoration.claimUnknownUnlockRecovery(
            capturedToken: token,
            currentGeneration: generation,
            phase: .notifications,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            ownership: .watch,
            cancellationIsActive: false
        ))
    }

    func testRestoredFrameEvidencePreventsFallbackUnlockAndPreservesStream() {
        let generation = UUID()
        let token = UUID()
        var restoration = LibreWatchRestorationState(
            token: token,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation
        )
        restoration.beginAwaitingStreamEvidence()
        restoration.recordStreamEvidence()

        XCTAssertFalse(restoration.claimUnknownUnlockRecovery(
            capturedToken: token,
            currentGeneration: generation,
            phase: .notifications,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            ownership: .watch,
            cancellationIsActive: false
        ))
        XCTAssertEqual(restorationAction(
            &restoration,
            generation: generation,
            connectionPhase: .receiving
        ), .preserveActiveStream)
    }

    func testNewRestoredConnectionGenerationRequiresFreshStreamEvidence() {
        let oldGeneration = UUID()
        var restoration = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: oldGeneration
        )
        restoration.beginAwaitingStreamEvidence()
        restoration.recordStreamEvidence()

        let newGeneration = UUID()
        restoration.beginConnectionGeneration(newGeneration)

        XCTAssertEqual(restoration.generation, newGeneration)
        XCTAssertFalse(restoration.streamEvidenceWasReceived)
        XCTAssertFalse(restoration.awaitingStreamEvidence)
        XCTAssertFalse(restoration.unlockWasRequested)
        XCTAssertEqual(restorationAction(
            &restoration,
            generation: newGeneration
        ), .discoverServices)
    }

    func testRestorationRejectsChangedOwnershipSessionGenerationAndStaleObjects() {
        let generation = UUID()
        let token = UUID()
        var restoration = LibreWatchRestorationState(
            token: token,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation
        )
        restoration.beginAwaitingStreamEvidence()

        XCTAssertFalse(restoration.claimUnknownUnlockRecovery(
            capturedToken: token,
            currentGeneration: generation,
            phase: .notifications,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            ownership: .iphone,
            cancellationIsActive: false
        ))
        XCTAssertFalse(restoration.claimUnknownUnlockRecovery(
            capturedToken: token,
            currentGeneration: UUID(),
            phase: .notifications,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            ownership: .watch,
            cancellationIsActive: false
        ))
        XCTAssertFalse(restoration.claimUnknownUnlockRecovery(
            capturedToken: token,
            currentGeneration: generation,
            phase: .notifications,
            sessionID: UUID(),
            sensorIdentity: session.redactedIdentity(),
            ownership: .watch,
            cancellationIsActive: false
        ))

        let current = NSObject()
        let stale = NSObject()
        XCTAssertTrue(LibreWatchRestoredObjectIdentity.isCurrent(current, expected: current))
        XCTAssertFalse(LibreWatchRestoredObjectIdentity.isCurrent(stale, expected: current))
        XCTAssertFalse(LibreWatchRestoredObjectIdentity.isCurrent(current, expected: nil))
    }

    func testRestoredGATTPhaseHasFreshBudgetIndependentOfOldConnectionAge() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false)
        let oldConnection = try XCTUnwrap(timing.deadline)
        let connectedAt = receivedAt.addingTimeInterval(300)
        timing.beginSetup(at: connectedAt, startingAt: .notifications)
        let restoredSetup = try XCTUnwrap(timing.deadline)

        XCTAssertEqual(timing.phase, .notifications)
        XCTAssertEqual(restoredSetup.expiresAt, connectedAt.addingTimeInterval(60))
        XCTAssertFalse(timing.timeoutIsCurrent(
            oldConnection,
            ownership: .watch,
            cancelling: false,
            at: oldConnection.expiresAt
        ))
    }

    func testReceivingBudgetExpiresOnceAndStillRequiresConfirmedCancellation() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        timing.recordReceivingProgress(
            at: receivedAt,
            timeout: 120,
            executionIsAvailable: true,
            monotonicTime: 1_000
        )
        let deadline = try XCTUnwrap(timing.deadline)
        let expiryUptime = try XCTUnwrap(deadline.monotonicExpiresAt)
        XCTAssertTrue(timing.timeoutIsCurrent(
            deadline,
            ownership: .watch,
            cancelling: false,
            at: deadline.expiresAt,
            monotonicTime: expiryUptime
        ))
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: timing.phase,
                peripheralState: .connected,
                ownership: .watch,
                cancellationIsActive: false
            ),
            .beginControlledRecovery
        )

        timing.beginCancellation(at: deadline.expiresAt)
        XCTAssertFalse(timing.timeoutIsCurrent(
            deadline,
            ownership: .watch,
            cancelling: true,
            at: deadline.expiresAt,
            monotonicTime: expiryUptime
        ))
        XCTAssertFalse(timing.canStartBluetoothOperation)
        let cancellation = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(timing.finishCancellation(
            cancellation,
            ownership: .watch,
            returningToPhone: false,
            peripheralIsDisconnected: true,
            at: deadline.expiresAt.addingTimeInterval(1)
        ), .confirmedDisconnected)
        XCTAssertTrue(timing.canStartBluetoothOperation)
    }

    func testReceivingLifecycleChurnCannotRefillFiniteExecutionBudget() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        timing.recordReceivingProgress(
            at: receivedAt,
            timeout: 120,
            executionIsAvailable: true,
            monotonicTime: 0
        )
        let generation = timing.generation
        var wallTime = receivedAt
        var uptime: TimeInterval = 0

        for (cycle, consumed) in [30.0, 20.0, 20.0].enumerated() {
            wallTime = wallTime.addingTimeInterval(consumed)
            uptime += consumed
            XCTAssertTrue(timing.setExecutionAvailable(
                false,
                at: wallTime,
                monotonicTime: uptime
            ))
            wallTime = wallTime.addingTimeInterval(10_000)
            let remaining = try XCTUnwrap(timing.remainingExecutionTime(
                at: wallTime,
                monotonicTime: uptime
            ))
            XCTAssertEqual(remaining, 90 - TimeInterval(cycle * 20), accuracy: 0.000_001)
            XCTAssertFalse(timing.setExecutionAvailable(
                false,
                at: wallTime,
                monotonicTime: uptime
            ))
            XCTAssertTrue(timing.setExecutionAvailable(
                true,
                at: wallTime,
                monotonicTime: uptime
            ))
        }

        XCTAssertEqual(timing.generation, generation)
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(
                at: wallTime.addingTimeInterval(20),
                monotonicTime: 90
            )),
            30,
            accuracy: 0.000_001
        )
    }

    func testInactiveAndBackgroundRemainDistinctWithoutClaimingTimerExecution() {
        XCTAssertTrue(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationState: .active,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertFalse(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationState: .inactive,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertFalse(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationState: .background,
            extendedRuntimeIsRunning: false,
            ownership: .watch
        ))
        XCTAssertTrue(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationState: .inactive,
            extendedRuntimeIsRunning: true,
            ownership: .watch
        ))
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.receivingExecutionBudget(
                applicationState: .active,
                extendedRuntimeIsRunning: false
            ),
            120
        )
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.receivingExecutionBudget(
                applicationState: .background,
                extendedRuntimeIsRunning: true
            ),
            180
        )
    }

    func testExpiredReceivingTimerReconcilesSystemReconnectInsteadOfCancellingIt() {
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: .receiving,
                peripheralState: .connecting,
                ownership: .watch,
                cancellationIsActive: false
            ),
            .reconcileObservedLink
        )
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: .notifications,
                peripheralState: .disconnected,
                ownership: .watch,
                cancellationIsActive: false
            ),
            .reconcileObservedLink
        )
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: .connection,
                peripheralState: .connected,
                ownership: .watch,
                cancellationIsActive: false
            ),
            .beginGATTSetup
        )
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: .connection,
                peripheralState: .connecting,
                ownership: .watch,
                cancellationIsActive: false
            ),
            .beginControlledRecovery
        )
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: .connection,
                peripheralState: .disconnected,
                ownership: .watch,
                cancellationIsActive: false
            ),
            .beginControlledRecovery,
            "an expired system reconnect must not reschedule the same zero-second deadline"
        )
        XCTAssertEqual(
            LibreWatchExpiredPhasePolicy.action(
                phase: .receiving,
                peripheralState: .connected,
                ownership: .iphone,
                cancellationIsActive: false
            ),
            .noAdditionalWork
        )
    }

    func testConnectionBudgetsStartWithSixtyForegroundOrNinetyRuntimeSeconds() throws {
        for (active, duration) in [(true, 60.0), (false, 90.0)] {
            var timing = LibreWatchConnectionTiming()
            timing.beginConnection(
                at: receivedAt,
                applicationIsActive: active,
                executionIsAvailable: true
            )
            let deadline = try XCTUnwrap(timing.deadline)
            XCTAssertEqual(deadline.expiresAt, receivedAt.addingTimeInterval(duration))
            XCTAssertEqual(
                try XCTUnwrap(timing.remainingExecutionTime(at: receivedAt)),
                duration,
                accuracy: 0.000_001
            )
            XCTAssertFalse(timing.timeoutIsCurrent(
                deadline, ownership: .watch, cancelling: false,
                at: receivedAt.addingTimeInterval(duration - 1)
            ))
            XCTAssertTrue(timing.timeoutIsCurrent(
                deadline, ownership: .watch, cancelling: false, at: deadline.expiresAt
            ))
        }
    }

    func testEighteenMinuteTwentyNineSecondSuspensionPreservesRemainingExecutionBudget() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(
            at: receivedAt,
            applicationIsActive: true,
            executionIsAvailable: true
        )
        let prePause = try XCTUnwrap(timing.deadline)
        let pausedAt = receivedAt.addingTimeInterval(12)

        XCTAssertTrue(timing.setExecutionAvailable(false, at: pausedAt))
        XCTAssertNil(timing.deadline)
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(at: pausedAt)),
            48,
            accuracy: 0.000_001
        )
        XCTAssertFalse(timing.timeoutIsCurrent(
            prePause,
            ownership: .watch,
            cancelling: false,
            at: pausedAt.addingTimeInterval(18 * 60 + 29)
        ))

        let resumedAt = pausedAt.addingTimeInterval(18 * 60 + 29)
        XCTAssertTrue(timing.setExecutionAvailable(true, at: resumedAt))
        let resumed = try XCTUnwrap(timing.deadline)
        XCTAssertNotEqual(resumed.token, prePause.token)
        XCTAssertEqual(resumed.expiresAt, resumedAt.addingTimeInterval(48))
        XCTAssertFalse(timing.timeoutIsCurrent(
            resumed,
            ownership: .watch,
            cancelling: false,
            at: resumedAt.addingTimeInterval(47.999)
        ))
        XCTAssertTrue(timing.timeoutIsCurrent(
            resumed,
            ownership: .watch,
            cancelling: false,
            at: resumed.expiresAt
        ))
    }

    func testBackgroundConnectingEpisodePreservesExecutionBudgetOnWake() throws {
        var timing = LibreWatchConnectionTiming()
        let observedConnectingAt = receivedAt
        timing.beginConnection(
            at: observedConnectingAt,
            applicationIsActive: false,
            executionIsAvailable: false
        )
        let generation = timing.generation

        XCTAssertNil(timing.deadline)
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(at: observedConnectingAt)),
            90,
            accuracy: 0.000_001
        )

        let foregroundWake = observedConnectingAt.addingTimeInterval(3 * 60 * 60)
        XCTAssertTrue(timing.setExecutionAvailable(true, at: foregroundWake))
        let armed = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(timing.generation, generation)
        XCTAssertEqual(armed.expiresAt, foregroundWake.addingTimeInterval(90))
        XCTAssertFalse(timing.timeoutIsCurrent(
            armed,
            ownership: .watch,
            cancelling: false,
            at: foregroundWake
        ))
    }

    private func pendingReconnectIsOverdue(
        _ timing: LibreWatchConnectionTiming,
        at continuousSeconds: TimeInterval,
        generation: UUID? = nil,
        state: LibreWatchObservedPeripheralState = .connecting,
        ownership: LibreWatchOwnership = .watch,
        executionIsAvailable: Bool = true,
        cancelling: Bool = false
    ) -> Bool {
        timing.pendingConnectionIsOverdue(
            generation: generation ?? timing.generation,
            peripheralState: state,
            ownership: ownership,
            executionIsAvailable: executionIsAvailable,
            cancellationIsActive: cancelling,
            continuousNow: pendingConnectionTestInstant(continuousSeconds)
        )
    }

    func testPendingReconnectAgeExpiresAtThreeMinutesDespitePausedExecutionBudget() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 1_000,
                               continuousNow: pendingConnectionTestInstant(1_000))

        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 1_179.999))
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 1_180))
        XCTAssertNil(timing.deadline, "Age eligibility must not fabricate background timer runtime")
        XCTAssertEqual(try XCTUnwrap(timing.remainingExecutionTime(
            at: receivedAt.addingTimeInterval(180), monotonicTime: 1_180
        )), 90, accuracy: 0.001, "The separate execution budget is still paused")
    }

    func test4272ReconnectIsEligibleAtWakeAfterFourMinutesWith87SecondsBudgetLeft() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 1_000,
                               continuousNow: pendingConnectionTestInstant(1_000))
        let generation = timing.generation
        timing.setExecutionAvailable(true, at: receivedAt.addingTimeInterval(8), monotonicTime: 1_008)
        timing.setExecutionAvailable(false, at: receivedAt.addingTimeInterval(10.9), monotonicTime: 1_010.9)
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 1_263, executionIsAvailable: false))

        // While Watch slept, ContinuousClock advanced; the execution budget remained paused.
        timing.setExecutionAvailable(true, at: receivedAt.addingTimeInterval(263), monotonicTime: 1_010.9)
        XCTAssertEqual(timing.generation, generation)
        XCTAssertEqual(try XCTUnwrap(timing.remainingExecutionTime(
            at: receivedAt.addingTimeInterval(263), monotonicTime: 1_010.9
        )), 87.1, accuracy: 0.001)
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 1_263))
    }

    func testRepeatedShortWakesAndConnectingObservationsDoNotRestartPendingAge() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 500,
                               continuousNow: pendingConnectionTestInstant(500))
        let generation = timing.generation
        for elapsed in [30.0, 60, 90, 120, 150] {
            let date = receivedAt.addingTimeInterval(elapsed)
            timing.setExecutionAvailable(true, at: date, monotonicTime: 500 + elapsed)
            timing.beginConnection(at: date, applicationIsActive: true,
                                   executionIsAvailable: true, monotonicTime: 500 + elapsed,
                                   continuousNow: pendingConnectionTestInstant(500 + elapsed))
            XCTAssertFalse(timing.observeLink(
                connected: false, connecting: true, hasReceptionState: false,
                at: date, applicationIsActive: true, monotonicTime: 500 + elapsed
            ))
            timing.setExecutionAvailable(false, at: date.addingTimeInterval(1),
                                         monotonicTime: 501 + elapsed)
        }
        XCTAssertEqual(timing.generation, generation)
        XCTAssertEqual(try XCTUnwrap(timing.pendingConnectionAge(
            continuousNow: pendingConnectionTestInstant(680)
        )), 180)
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 680))
    }

    func testOldPendingReconnectCannotActForOtherOwnerOrWithoutExecution() {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 100,
                               continuousNow: pendingConnectionTestInstant(100))
        for owner: LibreWatchOwnership in [.iphone, .releasingToWatch, .releasingToPhone, .recovery] {
            XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 10_000, ownership: owner))
        }
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 10_000, executionIsAvailable: false))
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 10_000, cancelling: true))
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 10_000, generation: UUID()))
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 10_000))
    }

    func testJustConnectedNativeStateTakesPrecedenceOverOldPendingReconnectAge() {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 100,
                               continuousNow: pendingConnectionTestInstant(100))
        for nativeState: LibreWatchObservedPeripheralState in [.connected, .disconnected, .disconnecting, .unknown] {
            XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 1_000, state: nativeState),
                           "Age recovery is only for the unchanged native connecting state: \(nativeState)")
        }
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 1_000, state: .connecting))
    }

    func testConnectionProgressClearsPendingAgeAndPreservesSetupBudget() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 100,
                               continuousNow: pendingConnectionTestInstant(100))
        let connectedAt = receivedAt.addingTimeInterval(179)
        timing.beginSetup(at: connectedAt, executionIsAvailable: true, monotonicTime: 279)
        XCTAssertNil(timing.pendingConnectionAge(continuousNow: pendingConnectionTestInstant(1_000)))
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 1_000))
        XCTAssertEqual(try XCTUnwrap(timing.remainingExecutionTime(
            at: connectedAt, monotonicTime: 279
        )), 60, accuracy: 0.001)
    }

    func testReceivingProgressCannotBeCancelledByOldPendingConnectionAge() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 100,
                               continuousNow: pendingConnectionTestInstant(100))
        timing.receivedPacketOrEnabledNotifications(at: receivedAt.addingTimeInterval(1))
        timing.recordReceivingProgress(at: receivedAt.addingTimeInterval(1), timeout: 180,
                                       executionIsAvailable: false, monotonicTime: 101)
        XCTAssertNil(timing.pendingConnectionAge(continuousNow: pendingConnectionTestInstant(10_000)))
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 10_000))
        XCTAssertEqual(try XCTUnwrap(timing.remainingExecutionTime(
            at: receivedAt.addingTimeInterval(9_900), monotonicTime: 10_000
        )), 180, accuracy: 0.001)
    }

    func testPendingAgeRecoveryBecomesIneligibleAsSoonAsCancellationBegins() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 100,
                               continuousNow: pendingConnectionTestInstant(100))
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 280))
        timing.beginCancellation(at: receivedAt.addingTimeInterval(180))
        let cancellation = try XCTUnwrap(timing.cancellationDeadline)
        XCTAssertNil(timing.pendingConnectionAge(continuousNow: pendingConnectionTestInstant(281)))
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 281))
        timing.beginCancellation(at: receivedAt.addingTimeInterval(181))
        XCTAssertEqual(timing.cancellationDeadline, cancellation, "Do not restart an in-flight cancellation")
        XCTAssertEqual(timing.finishCancellation(
            cancellation, ownership: .watch, returningToPhone: true,
            peripheralIsDisconnected: false, at: cancellation.expiresAt
        ), .awaitConfirmedDisconnection, "An age timeout never authorizes early iPhone ownership")
    }

    func testRetiredPendingGenerationCannotCancelNewConnectionAttempt() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 100,
                               continuousNow: pendingConnectionTestInstant(100))
        let retiredGeneration = timing.generation
        timing.invalidate()
        XCTAssertNil(timing.pendingConnectionAge(continuousNow: pendingConnectionTestInstant(1_000)))
        timing.beginConnection(at: receivedAt.addingTimeInterval(900), applicationIsActive: false,
                               executionIsAvailable: false, monotonicTime: 1_000,
                               continuousNow: pendingConnectionTestInstant(1_000))
        XCTAssertNotEqual(timing.generation, retiredGeneration)
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 1_001))
        XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 1_180, generation: retiredGeneration))
        XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 1_180))
    }

    func testPendingReconnectAgeIgnoresForwardAndBackwardWallClockChanges() throws {
        for clockShift in [-86_400.0, 86_400] {
            var timing = LibreWatchConnectionTiming()
            timing.beginConnection(at: receivedAt, applicationIsActive: false,
                                   executionIsAvailable: false, monotonicTime: 100,
                                   continuousNow: pendingConnectionTestInstant(100))
            timing.setExecutionAvailable(true, at: receivedAt.addingTimeInterval(clockShift),
                                         monotonicTime: 279)
            XCTAssertFalse(pendingReconnectIsOverdue(timing, at: 279))
            XCTAssertTrue(pendingReconnectIsOverdue(timing, at: 280))
            XCTAssertEqual(try XCTUnwrap(timing.pendingConnectionAge(
                continuousNow: pendingConnectionTestInstant(280)
            )), 180)
        }
    }

    func testOnlyCoreBluetoothCallbacksGrantEventDrivenBluetoothActions() {
        let callbackSources: [LibreWatchRecoveryReconcileSource] = [
            .centralStateUpdate,
            .stateRestoration,
            .didConnect,
            .didFailToConnect,
            .didDisconnect,
            .gattCallback,
            .bleNotification
        ]
        let lifecycleAndTimerSources: [LibreWatchRecoveryReconcileSource] = [
            .initialPreparation,
            .sceneActivation,
            .sceneDeactivation,
            .sceneInactive,
            .sceneBackground,
            .extendedRuntimeStarted,
            .extendedRuntimeWillExpire,
            .extendedRuntimeInvalidated,
            .healthTimer,
            .executionBudgetExpired,
            .cancellationWatchdog
        ]

        for source in callbackSources {
            XCTAssertTrue(source.grantsEventDrivenBluetoothAction, "Expected callback source: \(source)")
        }
        for source in lifecycleAndTimerSources {
            XCTAssertFalse(source.grantsEventDrivenBluetoothAction, "Expected passive source: \(source)")
        }
    }

    func testRepeatedWakeTransitionsDoNotRefillOrMoveActiveBudget() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(
            at: receivedAt,
            applicationIsActive: false,
            executionIsAvailable: true
        )
        let generation = timing.generation
        let pausedAt = receivedAt.addingTimeInterval(20)
        XCTAssertTrue(timing.setExecutionAvailable(false, at: pausedAt))
        XCTAssertFalse(timing.setExecutionAvailable(false, at: pausedAt.addingTimeInterval(300)))
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(at: pausedAt.addingTimeInterval(300))),
            70,
            accuracy: 0.000_001
        )

        let resumedAt = pausedAt.addingTimeInterval(600)
        XCTAssertTrue(timing.setExecutionAvailable(true, at: resumedAt))
        let activeDeadline = try XCTUnwrap(timing.deadline)
        XCTAssertFalse(timing.setExecutionAvailable(true, at: resumedAt.addingTimeInterval(10)))
        XCTAssertEqual(timing.deadline, activeDeadline)
        XCTAssertEqual(timing.generation, generation)

        let secondPause = resumedAt.addingTimeInterval(25)
        XCTAssertTrue(timing.setExecutionAvailable(false, at: secondPause))
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(at: secondPause)),
            45,
            accuracy: 0.000_001
        )
    }

    func testPrePauseTimerIsStaleEvenWhenPauseAndResumeShareTimestamp() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(
            at: receivedAt,
            applicationIsActive: true,
            executionIsAvailable: true
        )
        let old = try XCTUnwrap(timing.deadline)
        let transitionAt = receivedAt.addingTimeInterval(10)
        XCTAssertTrue(timing.setExecutionAvailable(false, at: transitionAt))
        XCTAssertTrue(timing.setExecutionAvailable(true, at: transitionAt))
        let current = try XCTUnwrap(timing.deadline)

        XCTAssertNotEqual(old.token, current.token)
        XCTAssertEqual(current.expiresAt, old.expiresAt)
        XCTAssertFalse(timing.timeoutIsCurrent(
            old,
            ownership: .watch,
            cancelling: false,
            at: old.expiresAt
        ))
        XCTAssertTrue(timing.timeoutIsCurrent(
            current,
            ownership: .watch,
            cancelling: false,
            at: current.expiresAt
        ))
    }

    func testLegacyDisconnectIsAcceptedSynchronouslyAndModernDuplicateIsRejected() {
        var gate = LibreWatchDisconnectGate()
        XCTAssertTrue(gate.accept())
        XCTAssertTrue(gate.handled)
        XCTAssertFalse(gate.accept(), "the later modern callback remains a duplicate")
    }

    func testDidConnectResetAllowsTheNextRealDisconnect() {
        var gate = LibreWatchDisconnectGate()
        XCTAssertTrue(gate.accept())
        gate.reset() // Accepted didConnect.
        XCTAssertFalse(gate.handled)
        XCTAssertTrue(gate.accept())
    }

    func testReceivingThenObservedConnectingWithoutAnyDisconnectCreatesOneDeadline() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        // The real failure: receiving with no disconnect callback and NO pre-created deadline.
        XCTAssertEqual(timing.phase, .receiving)
        XCTAssertNil(timing.deadline)
        let observedAt = receivedAt.addingTimeInterval(93)
        XCTAssertTrue(timing.observeLink(
            connected: false, connecting: true, hasReceptionState: true,
            at: observedAt, applicationIsActive: true
        ))
        let deadline = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(deadline.expiresAt, observedAt.addingTimeInterval(60))
        XCTAssertEqual(timing.phase, .connection)
        XCTAssertNil(timing.dataExpectedSince)
        XCTAssertFalse(timing.setupInProgress)
        XCTAssertFalse(timing.canStartBluetoothOperation)
        for seconds in [1.0, 20.0, 80.0] {
            XCTAssertFalse(timing.observeLink(
                connected: false, connecting: true, hasReceptionState: false,
                at: observedAt.addingTimeInterval(seconds), applicationIsActive: false
            ))
            XCTAssertEqual(timing.deadline, deadline)
        }
    }

    func testDisconnectedOrDisconnectingObservationClearsOldSetupOnlyOnce() {
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt)
        XCTAssertTrue(timing.observeLink(
            connected: false, connecting: false, hasReceptionState: true,
            at: receivedAt.addingTimeInterval(5), applicationIsActive: false
        ))
        XCTAssertNil(timing.deadline)
        XCTAssertNil(timing.dataExpectedSince)
        XCTAssertFalse(timing.setupInProgress)
        XCTAssertFalse(timing.observeLink(
            connected: false, connecting: false, hasReceptionState: false,
            at: receivedAt.addingTimeInterval(6), applicationIsActive: true
        ))
    }

    func testDidConnectEndsConnectionTimeoutAndStartsFreshGATTIndependentOfOldPacket() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        timing.observeLink(
            connected: false, connecting: true, hasReceptionState: true,
            at: receivedAt.addingTimeInterval(93), applicationIsActive: true
        )
        let oldConnection = try XCTUnwrap(timing.deadline)
        let connectedAt = receivedAt.addingTimeInterval(600)
        timing.beginSetup(at: connectedAt) // didConnect wins before queued timeout cancellation.
        let setup = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(setup.expiresAt, connectedAt.addingTimeInterval(60))
        XCTAssertFalse(timing.timeoutIsCurrent(
            oldConnection, ownership: .watch, cancelling: false, at: connectedAt
        ))
        XCTAssertFalse(timing.timeoutIsCurrent(
            setup, ownership: .watch, cancelling: false, at: connectedAt.addingTimeInterval(13)
        ))
        XCTAssertFalse(timing.noDataIsOverdue(
            lastPacketAt: receivedAt, at: connectedAt.addingTimeInterval(13), timeout: 120
        ))
    }

    func testEveryGATTProgressRefreshesWatchdogAndUnlockStartsFreshNoDataGrace() throws {
        var timing = LibreWatchConnectionTiming()
        let connectedAt = receivedAt.addingTimeInterval(600)
        timing.beginSetup(at: connectedAt)
        let stages: [LibreWatchConnectionTiming.Phase] = [.services, .characteristics, .notifications, .unlock]
        var progressAt = connectedAt
        for stage in stages {
            let old = try XCTUnwrap(timing.deadline)
            progressAt = progressAt.addingTimeInterval(59)
            XCTAssertTrue(timing.setupProgress(stage, at: progressAt))
            XCTAssertFalse(timing.timeoutIsCurrent(
                old, ownership: .watch, cancelling: false, at: old.expiresAt
            ))
            if stage != .unlock {
                XCTAssertEqual(timing.deadline?.expiresAt, progressAt.addingTimeInterval(60))
            }
        }
        XCTAssertNil(timing.deadline)
        XCTAssertFalse(timing.setupInProgress)
        XCTAssertEqual(timing.phase, .receiving)
        XCTAssertEqual(timing.dataExpectedSince, progressAt)
        for limit in [120.0, 180.0] {
            XCTAssertFalse(timing.noDataIsOverdue(
                lastPacketAt: receivedAt, at: progressAt.addingTimeInterval(limit - 1), timeout: limit
            ))
            XCTAssertTrue(timing.noDataIsOverdue(
                lastPacketAt: receivedAt, at: progressAt.addingTimeInterval(limit), timeout: limit
            ))
        }
    }

    func testGATTProgressAtDeadlineWinsUnlessCancellationAlreadyStarted() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt)
        let old = try XCTUnwrap(timing.deadline)
        XCTAssertTrue(timing.setupProgress(.services, at: old.expiresAt))
        XCTAssertFalse(timing.timeoutIsCurrent(
            old, ownership: .watch, cancelling: false, at: old.expiresAt
        ))
        let current = try XCTUnwrap(timing.deadline)
        XCTAssertTrue(timing.timeoutIsCurrent(
            current, ownership: .watch, cancelling: false, at: current.expiresAt
        ))
        timing.invalidate() // Controlled cancellation has begun on the serial main queue.
        XCTAssertFalse(timing.setupProgress(.characteristics, at: current.expiresAt))
        XCTAssertNil(timing.deadline)
    }

    func testPausedGATTCallbacksAdvanceAndReceiveFreshPausedBudgets() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt, executionIsAvailable: false)
        XCTAssertEqual(timing.phase, .services)
        XCTAssertNil(timing.deadline)
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(at: receivedAt)),
            60,
            accuracy: 0.000_001
        )

        let servicesAt = receivedAt.addingTimeInterval(600)
        XCTAssertTrue(timing.setupProgress(
            .services,
            at: servicesAt,
            executionIsAvailable: false
        ))
        XCTAssertEqual(timing.phase, .characteristics)
        XCTAssertNil(timing.deadline)
        XCTAssertEqual(
            try XCTUnwrap(timing.remainingExecutionTime(at: servicesAt)),
            60,
            accuracy: 0.000_001
        )

        XCTAssertTrue(timing.setExecutionAvailable(true, at: servicesAt))
        let characteristicsDeadline = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(characteristicsDeadline.expiresAt, servicesAt.addingTimeInterval(60))

        XCTAssertTrue(timing.setupProgress(
            .characteristics,
            at: characteristicsDeadline.expiresAt,
            executionIsAvailable: true
        ))
        XCTAssertEqual(timing.phase, .notifications)
        XCTAssertFalse(timing.timeoutIsCurrent(
            characteristicsDeadline,
            ownership: .watch,
            cancelling: false,
            at: characteristicsDeadline.expiresAt
        ))
        XCTAssertEqual(
            timing.deadline?.expiresAt,
            characteristicsDeadline.expiresAt.addingTimeInterval(60)
        )
    }

    func testStaleTimersCannotCancelNewAttemptSetupOrHealthyNotifications() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: true)
        let oldAttempt = try XCTUnwrap(timing.deadline)
        timing.invalidate() // An explicitly retired generation permits a new attempt.
        timing.beginConnection(at: receivedAt.addingTimeInterval(1), applicationIsActive: false)
        let currentAttempt = try XCTUnwrap(timing.deadline)
        XCTAssertNotEqual(oldAttempt.token, currentAttempt.token)
        XCTAssertFalse(timing.timeoutIsCurrent(
            oldAttempt, ownership: .watch, cancelling: false, at: oldAttempt.expiresAt
        ))
        timing.beginSetup(at: receivedAt.addingTimeInterval(2))
        let setup = try XCTUnwrap(timing.deadline)
        timing.receivedPacketOrEnabledNotifications(at: receivedAt.addingTimeInterval(3))
        for retired in [oldAttempt, currentAttempt, setup] {
            XCTAssertFalse(timing.timeoutIsCurrent(
                retired, ownership: .watch, cancelling: false, at: receivedAt.addingTimeInterval(300)
            ))
        }
    }

    func testReturnToPhoneInvalidatesAllWatchTimingAndPreventsFurtherRecovery() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt)
        let old = try XCTUnwrap(timing.deadline)
        timing.invalidate()
        XCTAssertNil(timing.phase)
        XCTAssertNil(timing.dataExpectedSince)
        XCTAssertFalse(timing.setupProgress(.services, at: old.expiresAt))
        XCTAssertFalse(timing.timeoutIsCurrent(
            old, ownership: .iphone, cancelling: false, at: old.expiresAt
        ))
        XCTAssertFalse(LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(ownership: .iphone))
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.reconnectFallbackAction(
                deadline: old.expiresAt, now: old.expiresAt,
                applicationIsActive: true,
                extendedRuntimeIsRunning: true,
                ownership: .iphone
            ),
            .noAdditionalWork
        )
    }

    func testAnExistingConnectionOrSetupNeverStartsParallelScanOrConnect() {
        var timing = LibreWatchConnectionTiming()
        XCTAssertTrue(timing.canStartBluetoothOperation)
        timing.beginConnection(at: receivedAt, applicationIsActive: true)
        XCTAssertFalse(timing.canStartBluetoothOperation)
        timing.beginSetup(at: receivedAt.addingTimeInterval(10))
        XCTAssertFalse(timing.canStartBluetoothOperation)
        timing.receivedPacketOrEnabledNotifications(at: receivedAt.addingTimeInterval(15))
        XCTAssertFalse(timing.canStartBluetoothOperation)
        timing.invalidate() // Only the retired attempt releases the gate for filtered scanning.
        XCTAssertTrue(timing.canStartBluetoothOperation)
    }

    func testForegroundAndRuntimeNoDataRecoveryKeepTheirOwnLimits() {
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.noDataRecoveryDelay(
                applicationIsActive: true,
                extendedRuntimeIsRunning: true,
                ownership: .watch
            ),
            2 * 60
        )
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.noDataRecoveryDelay(
                applicationIsActive: false,
                extendedRuntimeIsRunning: true,
                ownership: .watch
            ),
            3 * 60
        )
    }

    func testRepeatedConnectionFailuresDoNotRefillBudgetOrChangeGeneration() throws {
        for activeAtStart in [true, false] {
            var timing = LibreWatchConnectionTiming()
            timing.beginConnection(
                at: receivedAt,
                applicationIsActive: activeAtStart,
                executionIsAvailable: true
            )
            let original = try XCTUnwrap(timing.deadline)
            let generation = timing.generation
            // didFailToConnect retries use the same beginConnection entry point, without
            // invalidating timing. No callback silently refills the phase budget.
            for seconds in [1.0, 15.0, 30.0, 59.0] {
                timing.beginConnection(at: receivedAt.addingTimeInterval(seconds),
                                       applicationIsActive: !activeAtStart,
                                       executionIsAvailable: true)
                XCTAssertEqual(timing.deadline, original)
                XCTAssertEqual(timing.generation, generation)
                let duration = activeAtStart ? 60.0 : 90.0
                XCTAssertEqual(
                    try XCTUnwrap(timing.remainingExecutionTime(
                        at: receivedAt.addingTimeInterval(seconds)
                    )),
                    duration - seconds,
                    accuracy: 0.000_001
                )
                XCTAssertTrue(timing.canConnect(at: receivedAt.addingTimeInterval(seconds),
                                                peripheralIsDisconnected: true,
                                                retiredPeripheralIsReleased: true))
            }
        }
    }

    func testRetryCannotRenewAnExhaustedExecutionBudget() throws {
        for activeAtStart in [true, false] {
            var timing = LibreWatchConnectionTiming()
            timing.beginConnection(
                at: receivedAt,
                applicationIsActive: activeAtStart,
                executionIsAvailable: true
            )
            let original = try XCTUnwrap(timing.deadline)
            XCTAssertEqual(
                timing.failedConnectionAction(
                    at: original.expiresAt.addingTimeInterval(-0.001),
                    bluetoothIsPoweredOn: true
                ),
                .retryConfirmedPeripheral
            )
            for delay in [0.0, 60.0, 600.0] {
                let now = original.expiresAt.addingTimeInterval(delay)
                timing.beginConnection(
                    at: now,
                    applicationIsActive: !activeAtStart,
                    executionIsAvailable: true
                )
                XCTAssertEqual(timing.deadline, original)
                XCTAssertFalse(timing.canConnect(at: now, peripheralIsDisconnected: true,
                                                 retiredPeripheralIsReleased: true))
                XCTAssertTrue(timing.timeoutIsCurrent(
                    original, ownership: .watch, cancelling: false, at: now
                ))
                XCTAssertEqual(
                    timing.failedConnectionAction(at: now, bluetoothIsPoweredOn: true),
                    .scanConfirmedSensor
                )
                XCTAssertEqual(
                    timing.failedConnectionAction(at: now, bluetoothIsPoweredOn: false),
                    .waitForBluetooth
                )
            }
        }
    }

    func testMissingCancelCallbackRetiresForOneFilteredScanAtWatchdogDeadline() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: true)
        timing.beginCancellation(at: receivedAt.addingTimeInterval(60))
        let cancellation = try XCTUnwrap(timing.deadline)
        XCTAssertEqual(cancellation.expiresAt, receivedAt.addingTimeInterval(65))
        XCTAssertNil(timing.finishCancellation(
            cancellation, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: false, at: cancellation.expiresAt.addingTimeInterval(-1)
        ))
        XCTAssertFalse(timing.canStartBluetoothOperation)
        XCTAssertEqual(timing.finishCancellation(
            cancellation, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: false, at: cancellation.expiresAt
        ), .retireForScan)
        XCTAssertTrue(timing.canStartBluetoothOperation)
        XCTAssertNil(timing.finishCancellation(
            cancellation, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: false, at: cancellation.expiresAt.addingTimeInterval(30)
        ))
    }

    func testCancellationProofRemainsWallClockAndIgnoresExecutionPauses() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginCancellation(at: receivedAt)
        let cancellation = try XCTUnwrap(timing.deadline)

        XCTAssertFalse(timing.setExecutionAvailable(false, at: receivedAt.addingTimeInterval(1)))
        XCTAssertFalse(timing.setExecutionAvailable(true, at: receivedAt.addingTimeInterval(120)))
        XCTAssertEqual(timing.deadline, cancellation)
        XCTAssertNil(timing.finishCancellation(
            cancellation,
            ownership: .watch,
            returningToPhone: false,
            peripheralIsDisconnected: false,
            at: cancellation.expiresAt.addingTimeInterval(-0.001)
        ))
        XCTAssertEqual(timing.finishCancellation(
            cancellation,
            ownership: .watch,
            returningToPhone: false,
            peripheralIsDisconnected: false,
            at: cancellation.expiresAt
        ), .retireForScan)
    }

    func testOldCancellationWatchdogCannotAffectNewConnectionOrSetup() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginCancellation(at: receivedAt)
        let old = try XCTUnwrap(timing.deadline)
        let retiredGeneration = timing.generation
        XCTAssertEqual(timing.finishCancellation(
            old, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: true, at: receivedAt.addingTimeInterval(1)
        ), .confirmedDisconnected)
        timing.beginConnection(at: receivedAt.addingTimeInterval(2), applicationIsActive: true)
        let connection = timing.deadline
        XCTAssertNotEqual(timing.generation, retiredGeneration)
        XCTAssertNil(timing.finishCancellation(
            old, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: false, at: old.expiresAt
        ))
        XCTAssertEqual(timing.deadline, connection)
        timing.beginSetup(at: receivedAt.addingTimeInterval(3))
        let setup = timing.deadline
        XCTAssertNil(timing.finishCancellation(
            old, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: false, at: old.expiresAt
        ))
        XCTAssertEqual(timing.deadline, setup)
    }

    func testConfirmedCancellationWithoutDelegateCallbackCompletesOnlyOnce() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginCancellation(at: receivedAt)
        let deadline = try XCTUnwrap(timing.deadline)
        // A lifecycle/watchdog observation of native .disconnected is also confirmation.
        XCTAssertEqual(timing.finishCancellation(
            deadline, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: true, at: receivedAt.addingTimeInterval(1)
        ), .confirmedDisconnected)
        XCTAssertNil(timing.finishCancellation(
            deadline, ownership: .watch, returningToPhone: false,
            peripheralIsDisconnected: true, at: deadline.expiresAt
        ))
    }

    func testReturnToPhoneTimeoutNeverSubstitutesForConfirmedDisconnection() throws {
        for ownership in [LibreWatchOwnership.watch, .iphone] {
            var timing = LibreWatchConnectionTiming()
            timing.receivedPacketOrEnabledNotifications(at: receivedAt)
            timing.beginCancellation(at: receivedAt)
            let deadline = try XCTUnwrap(timing.deadline)
            XCTAssertEqual(timing.finishCancellation(
                deadline, ownership: ownership, returningToPhone: true,
                peripheralIsDisconnected: false, at: deadline.expiresAt
            ), .awaitConfirmedDisconnection)
            XCTAssertTrue(timing.cancellationWatchdogDidFire)
            XCTAssertFalse(timing.canStartBluetoothOperation)
            XCTAssertNil(timing.finishCancellation(
                deadline, ownership: ownership, returningToPhone: true,
                peripheralIsDisconnected: false, at: deadline.expiresAt.addingTimeInterval(30)
            ))
            XCTAssertEqual(timing.finishCancellation(
                deadline, ownership: ownership, returningToPhone: true,
                peripheralIsDisconnected: true, at: deadline.expiresAt.addingTimeInterval(31)
            ), .confirmedDisconnected)
            XCTAssertFalse(LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(ownership: .iphone))
        }
    }

    func testCancellationAndRetiredPeripheralPreventParallelConnect() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginCancellation(at: receivedAt)
        let cancellation = timing.deadline
        timing.beginConnection(at: receivedAt, applicationIsActive: true)
        timing.beginSetup(at: receivedAt)
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        XCTAssertFalse(timing.observeLink(
            connected: false, connecting: true, hasReceptionState: true,
            at: receivedAt, applicationIsActive: true
        ))
        XCTAssertEqual(timing.phase, .cancelling)
        XCTAssertEqual(timing.deadline, cancellation)
        XCTAssertFalse(timing.canStartBluetoothOperation)
        timing.invalidate()
        timing.beginConnection(at: receivedAt, applicationIsActive: true)
        XCTAssertFalse(timing.canConnect(at: receivedAt, peripheralIsDisconnected: true,
                                         retiredPeripheralIsReleased: false))
        XCTAssertFalse(timing.canConnect(at: receivedAt, peripheralIsDisconnected: false,
                                         retiredPeripheralIsReleased: true))
        XCTAssertTrue(timing.canConnect(at: receivedAt, peripheralIsDisconnected: true,
                                        retiredPeripheralIsReleased: true))
    }

    func testWatchReceivingTimeoutWaitsOnlyForTheOriginalPartialFrame() throws {
        for limit in [120.0, 180.0] {
            var timing = LibreWatchConnectionTiming()
            timing.receivedPacketOrEnabledNotifications(at: receivedAt)
            timing.recordReceivingProgress(at: receivedAt, timeout: limit, executionIsAvailable: true, monotonicTime: 0)
            let expiry = try XCTUnwrap(timing.deadline)
            let due = receivedAt.addingTimeInterval(limit)
            let instant = pendingConnectionTestInstant(limit)
            var assembler = Libre2WatchDirectFrameAssembler()
            XCTAssertEqual(timing.remainingFrameGrace(until: assembler.pendingDeadline, now: instant), 0)
            XCTAssertNil(try assembler.append(fragment: Data(repeating: 1, count: 20), at: due.addingTimeInterval(-1),
                                              arrival: instant.advanced(by: .seconds(-1))))
            let cutoff = try XCTUnwrap(assembler.pendingDeadline)
            timing.notePartialFrame(until: cutoff, at: due.addingTimeInterval(-1), monotonicTime: limit - 1)
            XCTAssertEqual(timing.deadline, expiry, "A partial frame must not replenish the receiving budget")
            XCTAssertTrue(timing.timeoutIsCurrent(expiry, ownership: .watch, cancelling: false, at: due, monotonicTime: limit))
            XCTAssertEqual(timing.remainingFrameGrace(until: cutoff, now: instant), 7)
            for owner in [LibreWatchOwnership.iphone, .releasingToWatch, .releasingToPhone, .recovery] {
                XCTAssertFalse(timing.timeoutIsCurrent(expiry, ownership: owner, cancelling: false, at: due, monotonicTime: limit))
            }
            XCTAssertFalse(timing.timeoutIsCurrent(expiry, ownership: .watch, cancelling: true, at: due, monotonicTime: limit))

            // A second part arrives after the original timeout. A backwards wall clock
            // adjustment must change neither the assembly cutoff nor the receiving budget.
            XCTAssertNil(try assembler.append(fragment: Data(repeating: 2, count: 18), at: due.addingTimeInterval(-60),
                                              arrival: instant.advanced(by: .seconds(2))))
            timing.notePartialFrame(until: assembler.pendingDeadline, at: due.addingTimeInterval(-60), monotonicTime: limit + 2)
            XCTAssertEqual(assembler.pendingDeadline, cutoff)
            XCTAssertEqual(timing.remainingFrameGrace(until: assembler.pendingDeadline, now: instant.advanced(by: .seconds(2))), 5)
            XCTAssertEqual(timing.remainingFrameGrace(until: cutoff, now: cutoff), 0)
            let result = try assembler.append(fragment: Data(repeating: 3, count: 8), at: due.addingTimeInterval(-57),
                                              arrival: instant.advanced(by: .seconds(5)))
            XCTAssertEqual(result?.count, 46)
            XCTAssertEqual(timing.remainingFrameGrace(until: assembler.pendingDeadline, now: instant.advanced(by: .seconds(5))), 0)
            timing.recordReceivingProgress(at: due, timeout: limit, executionIsAvailable: true, monotonicTime: limit + 5)
            XCTAssertFalse(timing.timeoutIsCurrent(expiry, ownership: .watch, cancelling: false, at: due, monotonicTime: limit + 5))
            XCTAssertEqual(timing.remainingFrameGrace(until: cutoff, now: instant), 0)
        }
    }

    func testWatchPartialFrameCannotExtendRecoveryAfterExpiryPauseOrHandoff() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        timing.recordReceivingProgress(at: receivedAt, timeout: 120, executionIsAvailable: true, monotonicTime: 0)
        let due = receivedAt.addingTimeInterval(120)
        let instant = pendingConnectionTestInstant(120)
        let original = instant.advanced(by: .seconds(7))
        let replacement = instant.advanced(by: .seconds(9))
        timing.notePartialFrame(until: original, at: due.addingTimeInterval(-1), monotonicTime: 119)
        timing.notePartialFrame(until: replacement, at: due.addingTimeInterval(1), monotonicTime: 121)
        XCTAssertEqual(timing.remainingFrameGrace(until: replacement, now: instant), 0)
        XCTAssertEqual(timing.remainingFrameGrace(until: nil, now: instant), 0)
        let captured = try XCTUnwrap(timing.deadline)
        timing.setExecutionAvailable(false, at: due, monotonicTime: 121)
        timing.setExecutionAvailable(true, at: due.addingTimeInterval(60), monotonicTime: 121)
        XCTAssertEqual(timing.remainingFrameGrace(until: original, now: instant.advanced(by: .seconds(60))), 0)
        XCTAssertFalse(timing.timeoutIsCurrent(captured, ownership: .watch, cancelling: false, at: due, monotonicTime: 121))
        timing.invalidate()
        XCTAssertEqual(timing.remainingFrameGrace(until: original, now: instant), 0)
    }

    func testWatchFragmentEvidenceCountsActualTimeoutDespiteWallClockChange() throws {
        let state = WatchDeliveryEvidenceFrameState(applicationState: "active", runtimeRunning: true,
            connectionPhase: "receiving", peripheralState: "connected", connectionGeneration: UUID())
        var tracker = LibreWatchFrameGapTracker()
        var assembler = Libre2WatchDirectFrameAssembler()
        XCTAssertNil(tracker.decoded(minute: 10, at: receivedAt, state: state))
        for (elapsed, size) in [(0.0, 20), (3.1, 18), (6.2, 8), (60.0, 20), (68.1, 20), (71.2, 18), (74.3, 8)] {
            let wallTime = receivedAt.addingTimeInterval(-elapsed)
            let frame = try assembler.append(fragment: Data(repeating: 0, count: size), at: wallTime,
                                             arrival: pendingConnectionTestInstant(elapsed))
            tracker.fragmentArrived(timedOut: assembler.lastAppendTimedOut)
            if frame == nil { tracker.partialFragment(at: wallTime) }
            XCTAssertEqual(assembler.lastAppendTimedOut, elapsed == 68.1)
            XCTAssertEqual(frame != nil, elapsed == 6.2 || elapsed == 74.3)
        }
        let gap = try XCTUnwrap(tracker.decoded(minute: 13, at: receivedAt.addingTimeInterval(180), state: state))
        XCTAssertEqual(gap.abandonedPartialFrames, 1)
        XCTAssertEqual(gap.partialFragments, 5)
    }

    func testInvalidFrameKeepsTechnicalNoDataMonitoringAndResetsAssembly() throws {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        var liveness = LibreWatchFrameLiveness()
        var assembler = Libre2WatchDirectFrameAssembler()
        XCTAssertThrowsError(try assembler.append(
            fragment: Data(repeating: 0, count: Libre2WatchDirectConstants.encryptedFrameLength + 1),
            at: receivedAt.addingTimeInterval(60)
        ))
        assembler.reset() // Same catch path as the collector; UI failure does not alter timing.
        XCTAssertFalse(liveness.invalidFrame())
        XCTAssertEqual(assembler.assembledByteCount, 0)
        XCTAssertEqual(timing.phase, .receiving)
        XCTAssertEqual(timing.dataExpectedSince, receivedAt)
        XCTAssertTrue(timing.noDataIsOverdue(
            lastPacketAt: receivedAt, at: receivedAt.addingTimeInterval(120), timeout: 120
        ))
        XCTAssertNil(try assembler.append(
            fragment: Data(repeating: 0, count: 20), at: receivedAt.addingTimeInterval(121)
        ))
        XCTAssertEqual(assembler.assembledByteCount, 20)
    }

    func testValidFrameRecordsTechnicalLivenessAndResetsInvalidFrameCounter() {
        var liveness = LibreWatchFrameLiveness()
        let reading = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            at: receivedAt
        )
        var deliveryAcceptance = LibreWatchReadingAcceptancePolicy()
        XCTAssertTrue(deliveryAcceptance.accept(
            reading,
            for: session.id,
            now: receivedAt.addingTimeInterval(1)
        ))
        XCTAssertFalse(deliveryAcceptance.accept(
            reading,
            for: session.id,
            now: receivedAt.addingTimeInterval(2)
        ))
        XCTAssertFalse(liveness.invalidFrame())
        XCTAssertFalse(liveness.invalidFrame())
        XCTAssertEqual(liveness.consecutiveInvalidFrames, 2)
        let validFrameAt = receivedAt.addingTimeInterval(45)
        liveness.validFrame(at: validFrameAt)
        let livenessWasVisibleBeforeDownstreamRejection =
            liveness.lastValidBLEFrameAt == validFrameAt
        let downstreamAccepted = false
        XCTAssertFalse(downstreamAccepted)
        XCTAssertTrue(livenessWasVisibleBeforeDownstreamRejection)
        XCTAssertEqual(liveness.consecutiveInvalidFrames, 0)
        XCTAssertFalse(liveness.recoveryRequested)
        XCTAssertEqual(liveness.lastValidBLEFrameAt, validFrameAt)
        XCTAssertFalse(liveness.invalidFrame())
        XCTAssertEqual(liveness.consecutiveInvalidFrames, 1)
    }

    func testThreeConsecutiveInvalidFramesRequestExactlyOneRecovery() {
        var liveness = LibreWatchFrameLiveness()
        let requests = (0 ..< 10).map { _ in liveness.invalidFrame() }
        XCTAssertEqual(LibreWatchFrameLiveness.invalidFrameLimit, 3)
        XCTAssertEqual(Array(requests.prefix(3)), [false, false, true])
        XCTAssertEqual(requests.filter { $0 }.count, 1)
        XCTAssertEqual(liveness.consecutiveInvalidFrames, 3)
    }

    func testNewPhysicalConnectionRotatesAStaleSetupGeneration() {
        for interruptedPhase in [
            LibreWatchConnectionTiming.Phase.services,
            .characteristics,
            .notifications,
            .unlock,
            .receiving
        ] {
            var timing = LibreWatchConnectionTiming()
            if interruptedPhase == .receiving {
                timing.receivedPacketOrEnabledNotifications(at: receivedAt)
            } else {
                timing.beginSetup(at: receivedAt, startingAt: interruptedPhase)
            }
            let disconnectedGeneration = timing.generation

            XCTAssertTrue(timing.acceptDidConnect(
                at: receivedAt.addingTimeInterval(1),
                applicationIsActive: false
            ))
            timing.beginSetup(at: receivedAt.addingTimeInterval(1), startingAt: .services)

            XCTAssertNotEqual(timing.generation, disconnectedGeneration,
                "A new observed connection must not accept callbacks from the old \(interruptedPhase.rawValue) phase")
            XCTAssertTrue(timing.acceptsSetup(.services))
        }
    }

    func testBackToBackReconnectsRetireServicesAndCharacteristicsGenerations() throws {
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt, startingAt: .services)
        let servicesGeneration = timing.generation
        let servicesDeadline = try XCTUnwrap(timing.deadline)

        XCTAssertTrue(timing.acceptDidConnect(
            at: receivedAt.addingTimeInterval(1),
            applicationIsActive: false
        ))
        timing.beginSetup(
            at: receivedAt.addingTimeInterval(1),
            startingAt: .services
        )
        XCTAssertTrue(timing.setupProgress(
            .services,
            at: receivedAt.addingTimeInterval(2)
        ))
        let characteristicsGeneration = timing.generation
        let characteristicsDeadline = try XCTUnwrap(timing.deadline)
        XCTAssertTrue(timing.acceptsSetup(.characteristics))

        XCTAssertTrue(timing.acceptDidConnect(
            at: receivedAt.addingTimeInterval(3),
            applicationIsActive: false
        ))
        let finalGeneration = timing.generation
        timing.beginSetup(
            at: receivedAt.addingTimeInterval(3),
            startingAt: .services
        )

        XCTAssertNotEqual(servicesGeneration, characteristicsGeneration)
        XCTAssertNotEqual(characteristicsGeneration, finalGeneration)
        XCTAssertNotEqual(servicesGeneration, finalGeneration)
        XCTAssertFalse(timing.timeoutIsCurrent(
            servicesDeadline,
            ownership: .watch,
            cancelling: false,
            at: servicesDeadline.expiresAt
        ))
        XCTAssertFalse(timing.timeoutIsCurrent(
            characteristicsDeadline,
            ownership: .watch,
            cancelling: false,
            at: characteristicsDeadline.expiresAt
        ))
        XCTAssertTrue(timing.acceptsSetup(.services))
    }

    func testCompletedConnectionKeepsItsAlreadyFreshGenerationWhenSetupBegins() {
        var timing = LibreWatchConnectionTiming()
        timing.beginConnection(at: receivedAt, applicationIsActive: false)
        let connectionGeneration = timing.generation
        XCTAssertFalse(timing.acceptDidConnect(
            at: receivedAt.addingTimeInterval(1),
            applicationIsActive: false
        ))
        timing.beginSetup(at: receivedAt.addingTimeInterval(1), startingAt: .services)

        XCTAssertEqual(timing.generation, connectionGeneration)
        XCTAssertTrue(timing.acceptsSetup(.services))
    }

    func testServiceInvalidationRetiresOnlyTheGATTGeneration() {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        let oldGeneration = timing.generation
        timing.beginSetup(
            at: receivedAt.addingTimeInterval(1),
            startingAt: .services,
            retiringCurrentGeneration: true
        )

        XCTAssertNotEqual(timing.generation, oldGeneration)
        XCTAssertTrue(timing.acceptsSetup(.services))
    }

    func testDisconnectTimestampRejectsOlderCallbackOnlyWhileCurrentLinkIsConnected() {
        let connectedAt = receivedAt.addingTimeInterval(10)
        XCTAssertFalse(LibreWatchDisconnectTimestampPolicy.belongsToCurrentConnection(
            disconnectedAt: connectedAt.addingTimeInterval(-0.001),
            currentConnectionAcceptedAt: connectedAt,
            observedPeripheralState: .connected
        ))
        XCTAssertTrue(LibreWatchDisconnectTimestampPolicy.belongsToCurrentConnection(
            disconnectedAt: connectedAt,
            currentConnectionAcceptedAt: connectedAt,
            observedPeripheralState: .connected
        ))
        XCTAssertTrue(LibreWatchDisconnectTimestampPolicy.belongsToCurrentConnection(
            disconnectedAt: connectedAt,
            currentConnectionAcceptedAt: nil,
            observedPeripheralState: .connected
        ))
        XCTAssertTrue(LibreWatchDisconnectTimestampPolicy.belongsToCurrentConnection(
            disconnectedAt: connectedAt.addingTimeInterval(-0.001),
            currentConnectionAcceptedAt: connectedAt,
            observedPeripheralState: .disconnected
        ))
    }

    func testCurrentServiceInvalidationUsesObjectIdentity() {
        let current = NSObject()
        let unrelated = NSObject()
        XCTAssertTrue(LibreWatchRestoredObjectIdentity.containsCurrent(
            [unrelated, current], expected: current
        ))
        XCTAssertFalse(LibreWatchRestoredObjectIdentity.containsCurrent(
            [unrelated], expected: current
        ))
        XCTAssertFalse(LibreWatchRestoredObjectIdentity.containsCurrent(
            [current], expected: nil
        ))
    }

    func testLegacyDiagnosticEventsStillDecodeWithoutNewContext() throws {
        let data = Data(#"{"kind":"disconnected","isReconnecting":true,"errorCode":7}"#.utf8)
        let event = try JSONDecoder().decode(LibreWatchDiagnosticEvent.self, from: data)
        XCTAssertNil(event.eventID)
        XCTAssertEqual(event.kind, .disconnected)
        XCTAssertEqual(event.isReconnecting, true)
        XCTAssertEqual(event.errorCode, 7)
        XCTAssertNil(event.watchTimestamp)
        XCTAssertNil(event.trigger)
        XCTAssertNil(event.generation)
        XCTAssertNil(event.deadlineAt)
        XCTAssertNil(event.attemptID)
        XCTAssertNil(event.attemptStartedAt)
        XCTAssertNil(event.sessionID)
        XCTAssertNil(event.sensorIdentity)
        XCTAssertNil(event.reconcileSource)
        XCTAssertNil(event.remainingExecutionBudget)
        XCTAssertNil(event.runtimeInvalidationReason)
        XCTAssertNil(event.runtimeError)
        XCTAssertNil(event.applicationState)
        XCTAssertNil(event.sequenceNumber)
        XCTAssertNil(event.bluetoothErrorClassification)
        XCTAssertNil(event.extendedRuntimeState)
        XCTAssertNil(event.extendedRuntimeStartRequested)
        XCTAssertNil(event.processID)
        XCTAssertNil(event.centralInstanceID)
        XCTAssertNil(event.connectionInstanceID)
        XCTAssertNil(event.reconnectObservationSource)
        XCTAssertNil(event.returnAttempt)
        XCTAssertNil(event.runtimeDiagnostic)
        XCTAssertNil(event.callbackElapsedSeconds)
        XCTAssertNil(event.completedCallbackTiming)
    }

    func testCallbackTimingMeasuresWorkAndFlushWithoutLosingLongestCompletedCallback() {
        var tracker = LibreWatchCallbackTimingTracker()
        tracker.begin(.value, at: receivedAt, uptime: 100)
        tracker.begin(.services, at: receivedAt.addingTimeInterval(1), uptime: 100.1)
        XCTAssertNil(tracker.summary, "the current callback is not a completed sample")
        XCTAssertEqual(tracker.elapsed(at: 100.25), 0.25)
        tracker.finish(workFinishedAt: 100.25, flushFinishedAt: 100.75)
        let first = tracker.summary
        XCTAssertEqual(first?.completedCount, 1)
        XCTAssertEqual(first?.last.kind, .value, "nested work belongs to the outer callback")
        XCTAssertEqual(first?.last.workSeconds, 0.25)
        XCTAssertEqual(first?.last.diagnosticFlushSeconds, 0.5)
        XCTAssertNil(tracker.elapsed(at: 101))

        // A wall-clock correction cannot change the monotonic callback duration.
        tracker.begin(.disconnectLegacy, at: receivedAt.addingTimeInterval(-60), uptime: 160)
        tracker.finish(workFinishedAt: 160.125, flushFinishedAt: 160.25)
        XCTAssertEqual(tracker.summary?.completedCount, 2)
        XCTAssertEqual(tracker.summary?.last.kind, .disconnectLegacy)
        XCTAssertEqual(tracker.summary?.last.elapsedSeconds, 0.25)
        XCTAssertEqual(tracker.summary?.longest, first?.last)
        XCTAssertEqual(first?.completedCount, 1, "captured diagnostic snapshots remain immutable")
    }

    func testInvalidCallbackClockSampleCannotFabricateACompletedCallbackOrPoisonNextSample() {
        var tracker = LibreWatchCallbackTimingTracker()
        tracker.begin(.connect, at: receivedAt, uptime: 50)
        XCTAssertNil(tracker.elapsed(at: 49))
        XCTAssertNil(tracker.elapsed(at: .infinity))
        tracker.finish(workFinishedAt: 49, flushFinishedAt: 51)
        XCTAssertNil(tracker.summary)
        tracker.begin(.connect, at: receivedAt, uptime: 60)
        tracker.finish(workFinishedAt: 61, flushFinishedAt: .nan)
        XCTAssertNil(tracker.summary)
        tracker.begin(.value, at: receivedAt, uptime: 70)
        tracker.finish(workFinishedAt: 70.125, flushFinishedAt: 70.25)
        XCTAssertEqual(tracker.summary?.completedCount, 1)
        XCTAssertEqual(tracker.summary?.last.elapsedSeconds, 0.25)
    }

    func testCallbackWorkBreakdownChargesNestedOperationsExclusivelyAndKeepsUnattributedTime() throws {
        var now: TimeInterval = 100
        let profiler = LibreWatchCallbackWorkProfiler(clock: { now }, isOwnerThread: { true })
        profiler.begin(at: now)
        now = 101
        let result = profiler.measure(.transport) {
            now = 102
            profiler.measure(.deliveryEvidence) {
                profiler.begin(at: 102.5) // A nested callback shares the outer sample.
                now = 104
            }
            now = 105
            profiler.measure(.outboxPersistence) { now = 106 }
            now = 108
            return 42
        }
        let breakdown = try XCTUnwrap(profiler.finish(at: 110))
        let stages = Dictionary(uniqueKeysWithValues: breakdown.stages.map { ($0.stage, $0) })
        XCTAssertEqual(result, 42)
        XCTAssertEqual(breakdown.totalSeconds, 10)
        XCTAssertTrue(breakdown.isValid)
        XCTAssertEqual(stages[.transport]?.elapsedSeconds, 4)
        XCTAssertEqual(stages[.deliveryEvidence]?.elapsedSeconds, 2)
        XCTAssertEqual(stages[.outboxPersistence]?.elapsedSeconds, 1)
        XCTAssertEqual(stages[.other]?.elapsedSeconds, 3)
        XCTAssertEqual(stages[.transport]?.calls, 1)
        XCTAssertEqual(stages[.deliveryEvidence]?.calls, 1)
        XCTAssertEqual(stages[.outboxPersistence]?.calls, 1)
        XCTAssertEqual(stages[.localPublication]?.calls, 0)
    }

    func testCallbackWorkProfilerPreservesThrownErrorAndRestoresOuterAttribution() throws {
        enum Failure: Error { case expected }
        var now: TimeInterval = 0
        var bodyCalls = 0
        let profiler = LibreWatchCallbackWorkProfiler(clock: { now }, isOwnerThread: { true })
        profiler.begin(at: now)
        now = 1
        XCTAssertThrowsError(try profiler.measure(.localPublication) {
            bodyCalls += 1
            now = 2
            throw Failure.expected
        }) { error in
            guard case Failure.expected = error else { return XCTFail("The original error must escape") }
        }
        now = 3
        profiler.measure(.deliveryEvidence) { now = 4 }
        let breakdown = try XCTUnwrap(profiler.finish(at: 5))
        let stages = Dictionary(uniqueKeysWithValues: breakdown.stages.map { ($0.stage, $0) })
        XCTAssertEqual(bodyCalls, 1)
        XCTAssertEqual(stages[.localPublication]?.elapsedSeconds, 1)
        XCTAssertEqual(stages[.deliveryEvidence]?.elapsedSeconds, 1)
        XCTAssertEqual(stages[.other]?.elapsedSeconds, 3)
        XCTAssertEqual(breakdown.totalSeconds, 5)
    }

    func testCallbackWorkProfilerInactiveAndOtherThreadPathsDoNotReadTheClockOrChangeTheSample() throws {
        var now: TimeInterval = 100
        var owner = true
        var clockReads = 0
        var bodyCalls = 0
        let profiler = LibreWatchCallbackWorkProfiler(clock: { clockReads += 1; return now },
            isOwnerThread: { owner })
        XCTAssertEqual(profiler.measure(.transport) { bodyCalls += 1; return 7 }, 7)
        XCTAssertEqual(clockReads, 0, "Inactive operations must take the cheap path")
        owner = false
        profiler.begin(at: 50)
        XCTAssertNil(profiler.finish(at: 60))
        owner = true
        profiler.begin(at: now)
        let payloadID = UUID()
        profiler.correlate(decodedPayloadID: payloadID)
        now = 101
        profiler.measure(.transport) {
            owner = false
            profiler.measure(.deliveryEvidence) { bodyCalls += 1; now = 104 }
            profiler.begin(at: 102)
            profiler.correlate(decodedPayloadID: UUID())
            XCTAssertNil(profiler.finish(at: 104))
            XCTAssertEqual(clockReads, 1, "Other queues must not inspect the active sample's clock")
            owner = true
            now = 105
        }
        let breakdown = try XCTUnwrap(profiler.finish(at: 106))
        XCTAssertEqual(bodyCalls, 2)
        XCTAssertEqual(clockReads, 2)
        XCTAssertEqual(breakdown.decodedPayloadID, payloadID)
        XCTAssertEqual(breakdown.totalSeconds, 6)
        XCTAssertEqual(breakdown.stages.first { $0.stage == .transport }?.elapsedSeconds, 4)
        XCTAssertEqual(breakdown.stages.first { $0.stage == .deliveryEvidence }?.calls, 0)
    }

    func testCallbackWorkBreakdownCorrelationResetsAndLastLongestSnapshotsRemainFrozen() throws {
        var now: TimeInterval = 10
        let profiler = LibreWatchCallbackWorkProfiler(clock: { now }, isOwnerThread: { true })
        var tracker = LibreWatchCallbackTimingTracker()
        let payloadID = UUID()
        profiler.begin(at: now)
        tracker.begin(.value, at: receivedAt, uptime: now)
        profiler.correlate(decodedPayloadID: payloadID)
        now = 11
        profiler.measure(.deliveryEvidence) { now = 12 }
        let firstBreakdown = try XCTUnwrap(profiler.finish(at: 13))
        tracker.finish(workFinishedAt: 13, flushFinishedAt: 14, workBreakdown: firstBreakdown)
        let frozen = try XCTUnwrap(tracker.summary)

        now = 20
        profiler.begin(at: now)
        tracker.begin(.value, at: receivedAt.addingTimeInterval(10), uptime: now)
        now = 21
        profiler.measure(.outboxPersistence) { now = 22 }
        let secondBreakdown = try XCTUnwrap(profiler.finish(at: 23))
        tracker.finish(workFinishedAt: 23, flushFinishedAt: 23.5, workBreakdown: secondBreakdown)
        XCTAssertNil(secondBreakdown.decodedPayloadID)
        XCTAssertEqual(tracker.summary?.last.workBreakdown, secondBreakdown)
        XCTAssertEqual(tracker.summary?.longest, frozen.last)
        XCTAssertEqual(frozen.last.workBreakdown?.decodedPayloadID, payloadID)
        XCTAssertEqual(frozen.last.workBreakdown, firstBreakdown)
        XCTAssertEqual(frozen.completedCount, 1)
        XCTAssertEqual(tracker.summary?.completedCount, 2)
        XCTAssertTrue(try XCTUnwrap(tracker.summary).isValid)
    }

    func testCallbackWorkProfilerDropsInvalidClockSamplesAndRecoversForTheNextCallback() throws {
        var now: TimeInterval = 0
        var bodyCalls = 0
        let profiler = LibreWatchCallbackWorkProfiler(clock: { now }, isOwnerThread: { true })
        for invalid in [TimeInterval.nan, .infinity, 9] {
            profiler.begin(at: 10)
            now = invalid
            profiler.measure(.transport) { bodyCalls += 1 }
            XCTAssertNil(profiler.finish(at: 11))
        }
        profiler.begin(at: 20)
        now = 21
        profiler.measure(.deliveryEvidence) { now = 22 }
        XCTAssertNil(profiler.finish(at: 21), "A regressed finish cannot export fabricated durations")
        profiler.begin(at: 30)
        now = 31
        profiler.measure(.outboxPersistence) { now = 32 }
        let recovered = try XCTUnwrap(profiler.finish(at: 33))
        XCTAssertEqual(bodyCalls, 3, "Profiling failure cannot skip or retry the real work")
        XCTAssertEqual(recovered.totalSeconds, 3)
        XCTAssertEqual(recovered.stages.first { $0.stage == .outboxPersistence }?.elapsedSeconds, 1)
        XCTAssertEqual(recovered.stages.first { $0.stage == .deliveryEvidence }?.calls, 0)
    }

    func testReentrantProfilerFinishCannotChargeItsDeferredExitToANewCallback() throws {
        var now: TimeInterval = 0
        let profiler = LibreWatchCallbackWorkProfiler(clock: { now }, isOwnerThread: { true })
        profiler.begin(at: now)
        now = 1
        profiler.measure(.transport) {
            XCTAssertNotNil(profiler.finish(at: 2))
            profiler.begin(at: 10)
            now = 11
            profiler.measure(.deliveryEvidence) { now = 12 }
            now = 13
        }
        let next = try XCTUnwrap(profiler.finish(at: 14))
        XCTAssertEqual(next.totalSeconds, 4)
        XCTAssertEqual(next.stages.first { $0.stage == .deliveryEvidence }?.elapsedSeconds, 1)
        XCTAssertEqual(next.stages.first { $0.stage == .transport }?.calls, 0)
        XCTAssertEqual(next.stages.first { $0.stage == .other }?.elapsedSeconds, 3)
    }

    func testCallbackTimingDecodesLegacySampleAndRejectsMalformedOrExcessWorkBreakdown() throws {
        let legacy = Data(#"{"kind":"value","startedAt":0,"workSeconds":0.25,"diagnosticFlushSeconds":0.5}"#.utf8)
        let timing = try JSONDecoder().decode(LibreWatchCallbackTiming.self, from: legacy)
        XCTAssertNil(timing.workBreakdown)
        XCTAssertTrue(timing.isValid)
        let invalidStages: [[LibreWatchCallbackWorkStageTiming]] = [
            [],
            [.init(stage: .other, elapsedSeconds: -.leastNonzeroMagnitude, calls: 0)],
            [.init(stage: .other, elapsedSeconds: .infinity, calls: 0)],
            [.init(stage: .transport, elapsedSeconds: 0, calls: -1)],
            [.init(stage: .transport, elapsedSeconds: 0, calls: LibreWatchCallbackWorkStageTiming.maximumCalls + 1)],
            [.init(stage: .transport, elapsedSeconds: 0.1, calls: 1),
             .init(stage: .transport, elapsedSeconds: 0.1, calls: 1)]
        ]
        for stages in invalidStages {
            XCTAssertFalse(LibreWatchCallbackWorkBreakdown(decodedPayloadID: nil, stages: stages).isValid)
        }
        func withBreakdown(seconds: TimeInterval) -> LibreWatchCallbackTiming {
            LibreWatchCallbackTiming(kind: .value, startedAt: receivedAt, workSeconds: 0.25,
                diagnosticFlushSeconds: 0.5,
                workBreakdown: .init(decodedPayloadID: nil,
                    stages: [.init(stage: .other, elapsedSeconds: seconds, calls: 0)]))
        }
        XCTAssertTrue(withBreakdown(seconds: 0.2500001).isValid, "Allow insignificant floating-point rounding")
        XCTAssertFalse(withBreakdown(seconds: 0.251).isValid)
        let valid = withBreakdown(seconds: 0.25)
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchCallbackTiming.self, from: JSONEncoder().encode(valid)), valid)
        var tracker = LibreWatchCallbackTimingTracker()
        tracker.begin(.value, at: receivedAt, uptime: 10)
        tracker.finish(workFinishedAt: 10.25, flushFinishedAt: 10.75,
            workBreakdown: withBreakdown(seconds: 0.251).workBreakdown)
        XCTAssertNil(tracker.summary, "An invalid sample must not become the longest completed callback")
        tracker.begin(.value, at: receivedAt, uptime: 11)
        tracker.finish(workFinishedAt: 11.25, flushFinishedAt: 11.75, workBreakdown: valid.workBreakdown)
        XCTAssertEqual(tracker.summary?.completedCount, 1)
    }

    func testCoreBluetoothDiagnosticSnapshotsStayBufferedUntilCallbackWorkCompletes() {
        let connectionID = UUID()
        let entered = LibreWatchDiagnosticEvent(
            eventID: UUID(), kind: .coreBluetoothCallback, trigger: "didConnect",
            connectionPhase: "connection", connectionInstanceID: connectionID
        )
        let issued = LibreWatchDiagnosticEvent(
            eventID: UUID(), kind: .bluetoothAction,
            trigger: "freshConnectionSetup", connectionPhase: "services",
            bluetoothAction: "discoverServices", connectionInstanceID: connectionID
        )
        var buffer = LibreWatchCallbackDiagnosticBuffer()

        XCTAssertTrue(buffer.begin())
        XCTAssertFalse(buffer.begin(), "nested work must share the owning callback batch")
        XCTAssertTrue(buffer.capture(entered))
        XCTAssertEqual(buffer.finish(owner: false), [])
        XCTAssertTrue(buffer.capture(issued))
        let persisted = buffer.finish(owner: true)
        XCTAssertEqual(persisted, [entered, issued])
        XCTAssertEqual(persisted.map(\.connectionPhase), ["connection", "services"])
        XCTAssertEqual(Set(persisted.compactMap(\.connectionInstanceID)), Set([connectionID]))
        XCTAssertFalse(buffer.capture(entered), "outside a callback diagnostics persist immediately")
    }

    func testProcessLocalConnectionObservationStaysStableAcrossGATTAndChangesAtNextConnect() {
        let firstConnection = UUID()
        let secondConnection = UUID()
        let ignoredRepeatedRestorationID = UUID()
        var tracker = LibreWatchConnectionInstanceTracker()
        XCTAssertTrue(tracker.acceptConnectedRestoration(id: firstConnection))
        XCTAssertFalse(tracker.acceptConnectedRestoration(id: ignoredRepeatedRestorationID))
        XCTAssertEqual(tracker.currentID, firstConnection)

        let firstLinkEvents = ["didConnect", "didDiscoverServices", "didDiscoverCharacteristics", "didWriteUnlock"]
            .map {
                LibreWatchDiagnosticEvent(
                    kind: .coreBluetoothCallback, trigger: $0,
                    connectionInstanceID: tracker.currentID
                )
            }
        tracker.retire()
        XCTAssertNil(tracker.currentID)
        tracker.acceptDidConnect(id: secondConnection)
        let nextLinkEvent = LibreWatchDiagnosticEvent(
            kind: .coreBluetoothCallback, trigger: "didConnect",
            connectionInstanceID: tracker.currentID
        )

        XCTAssertEqual(Set(firstLinkEvents.compactMap(\.connectionInstanceID)), Set([firstConnection]))
        XCTAssertNotEqual(firstLinkEvents.last?.connectionInstanceID, nextLinkEvent.connectionInstanceID)
    }

    func testInterruptedServiceDiscoveryFencesExactlyOneAmbiguousCallback() {
        var timing = LibreWatchConnectionTiming()
        timing.beginSetup(at: receivedAt, startingAt: .services)
        let oldGeneration = timing.generation
        let interruptedPhase = timing.phase
        XCTAssertTrue(timing.acceptDidConnect(
            at: receivedAt.addingTimeInterval(1),
            applicationIsActive: false
        ))
        let newGeneration = timing.generation
        timing.beginSetup(at: receivedAt.addingTimeInterval(1), startingAt: .services)
        var fence = LibreWatchServiceDiscoveryFence()

        fence.begin(
            generation: newGeneration,
            interruptedServiceDiscovery: interruptedPhase == .services
        )
        XCTAssertFalse(fence.mustRediscoverBeforeAcceptingCallback(generation: oldGeneration))
        XCTAssertTrue(fence.mustRediscoverBeforeAcceptingCallback(generation: newGeneration))
        XCTAssertEqual(timing.phase, .services,
            "the ambiguous callback must not advance the new setup")
        XCTAssertFalse(fence.mustRediscoverBeforeAcceptingCallback(generation: newGeneration),
            "the bounded confirmation must not create a discovery loop")
        XCTAssertTrue(timing.setupProgress(
            .services,
            at: receivedAt.addingTimeInterval(2)
        ))
        XCTAssertEqual(timing.phase, .characteristics)

        fence.reset()
        XCTAssertNil(fence.generation)
    }

    func testConnectedRestorationWithoutDidConnectTimeAcceptsModernDisconnectTimestamp() {
        // A restored link predates this process. willRestoreState receipt time is not the link's
        // acceptance time and cannot be invented as a lower bound for Apple's callback timestamp.
        XCTAssertTrue(LibreWatchDisconnectTimestampPolicy.belongsToCurrentConnection(
            disconnectedAt: receivedAt,
            currentConnectionAcceptedAt: nil,
            observedPeripheralState: .connected
        ))
    }

    func testReturnPreflightRecordsIntentBeforePermittedDisconnect() {
        var order: [String] = []
        let rejection = LibreWatchReturnAttempt.performPreflight(
            ownership: .watch, activated: true, reachable: true,
            record: { stage, reason in
                order.append(stage.rawValue)
                XCTAssertNil(reason)
            },
            disconnect: { order.append("disconnect") }
        )
        XCTAssertNil(rejection)
        XCTAssertEqual(order, ["requested", "disconnect"])
    }

    func testReturnPreflightRecordsEveryRejectionWithoutDisconnecting() {
        let cases: [(LibreWatchOwnership, Bool, Bool, LibreWatchReturnDiagnostic.Reason)] = [
            (.iphone, true, true, .notWatchOwner),
            (.releasingToWatch, true, true, .notWatchOwner),
            (.releasingToPhone, true, true, .notWatchOwner),
            (.recovery, true, true, .notWatchOwner),
            (.watch, false, false, .notActivated),
            (.watch, false, true, .notActivated),
            (.watch, true, false, .phoneUnreachable)
        ]
        for (ownership, activated, reachable, expected) in cases {
            var stages: [LibreWatchReturnDiagnostic.Stage] = []
            var reasons: [LibreWatchReturnDiagnostic.Reason?] = []
            var disconnectCount = 0
            let rejection = LibreWatchReturnAttempt.performPreflight(
                ownership: ownership, activated: activated, reachable: reachable,
                record: { stage, reason in
                    stages.append(stage)
                    reasons.append(reason)
                },
                disconnect: { disconnectCount += 1 }
            )
            XCTAssertEqual(rejection, expected)
            XCTAssertEqual(stages, [.requested, .preflightRejected])
            XCTAssertEqual(reasons, [nil, expected])
            XCTAssertEqual(disconnectCount, 0)
        }
    }

    func testReturnStagesKeepOriginalAttemptContextAndDistinctEventIDs() throws {
        let attempt = LibreWatchReturnAttempt(
            startedAt: receivedAt, generation: UUID(), sessionID: session.id, origin: .sensorChanged)
        let stages: [LibreWatchReturnDiagnostic.Stage] = [
            .requested, .preflightRejected, .disconnectRequested, .awaitingDisconnection,
            .disconnectionConfirmed, .releasePreparing, .releaseSent, .replyAccepted,
            .replyRejected, .snapshotRejected, .transportFailed, .completed, .failed
        ]
        var eventIDs = Set<UUID>()
        for (index, stage) in stages.enumerated() {
            var event = LibreWatchDiagnosticEvent(kind: .lifecycleChanged,
                watchTimestamp: receivedAt.addingTimeInterval(TimeInterval(index)),
                generation: UUID(), sessionID: attempt.sessionID)
            event.returnAttempt = attempt.diagnostic(stage,
                activationState: index % 3, reachable: index.isMultiple(of: 2))
            let restored = try JSONDecoder().decode(LibreWatchDiagnosticEvent.self,
                from: JSONEncoder().encode(event))
            let context = try XCTUnwrap(restored.returnAttempt)
            XCTAssertEqual(context.attemptID, attempt.id)
            XCTAssertEqual(context.startedAt, receivedAt)
            XCTAssertEqual(context.initialGeneration, attempt.generation)
            XCTAssertEqual(context.origin, .sensorChanged)
            XCTAssertEqual(context.stage, stage)
            XCTAssertEqual(context.activationState, index % 3)
            XCTAssertEqual(context.reachable, index.isMultiple(of: 2))
            XCTAssertNil(restored.attemptID) // A return is not a BLE recovery attempt.
            XCTAssertNil(restored.attemptStartedAt)
            XCTAssertTrue(eventIDs.insert(try XCTUnwrap(restored.eventID)).inserted)
        }
        XCTAssertEqual(eventIDs.count, stages.count)
    }

    func testUnreachableReturnIntentAndRejectionSurviveOfflineJournalRestart() {
        let defaults = isolatedDefaults()
        let attempt = LibreWatchReturnAttempt(
            startedAt: receivedAt, generation: UUID(), sessionID: session.id)
        var journal = LibreWatchDiagnosticJournal()
        let rejection = LibreWatchReturnAttempt.performPreflight(
            ownership: .watch, activated: true, reachable: false,
            record: { stage, reason in
                var event = LibreWatchDiagnosticEvent(kind: .lifecycleChanged,
                    watchTimestamp: self.receivedAt, sessionID: attempt.sessionID)
                event.returnAttempt = attempt.diagnostic(stage,
                    activationState: 2, reachable: false, reason: reason)
                XCTAssertTrue(journal.append(event, at: self.receivedAt).inserted)
            },
            disconnect: { XCTFail("An unreachable return must not disconnect Watch") }
        )
        XCTAssertEqual(rejection, .phoneUnreachable)
        LibreWatchSessionStore.saveDiagnosticJournal(journal, defaults: defaults, at: receivedAt)
        let restored = LibreWatchSessionStore.loadDiagnosticJournal(
            defaults: defaults, at: receivedAt.addingTimeInterval(600))
        let pending = restored.pendingEvents(for: session.id)
        XCTAssertEqual(pending.compactMap(\.returnAttempt).map(\.stage), [.requested, .preflightRejected])
        XCTAssertEqual(pending.compactMap(\.returnAttempt).map(\.reason), [nil, .phoneUnreachable])
        XCTAssertEqual(pending.compactMap(\.returnAttempt).map(\.attemptID), [attempt.id, attempt.id])
        XCTAssertEqual(pending.map(\.watchTimestamp), [receivedAt, receivedAt])
        XCTAssertEqual(pending.map(\.sequenceNumber), [1, 2])
        XCTAssertEqual(pending.map(\.eventID), journal.pendingEvents(for: session.id).map(\.eventID))
    }

    func testBackgroundNotificationQuotaErrorsNeverCountAsInvalidFramesOrStartRecovery() {
        let quotaActions: [LibreWatchNotificationErrorAction] = [
            LibreWatchNotificationErrorPolicy.action(
                isNearBackgroundNotificationLimit: true,
                isExceededBackgroundNotificationLimit: false
            ),
            LibreWatchNotificationErrorPolicy.action(
                isNearBackgroundNotificationLimit: false,
                isExceededBackgroundNotificationLimit: true
            )
        ]
        var liveness = LibreWatchFrameLiveness()
        var recoveryCount = 0

        for action in quotaActions {
            switch action {
            case .recoverBluetoothLink:
                if liveness.invalidFrame() { recoveryCount += 1 }
            case .preserveConnectionNearBackgroundLimit,
                 .preserveConnectionExceededBackgroundLimit:
                break
            }
        }

        XCTAssertEqual(quotaActions.map(\.diagnosticName), [
            "backgroundBudgetNear",
            "backgroundBudgetExceeded"
        ])
        XCTAssertEqual(liveness.consecutiveInvalidFrames, 0)
        XCTAssertEqual(recoveryCount, 0)
        XCTAssertEqual(
            LibreWatchNotificationErrorPolicy.action(
                isNearBackgroundNotificationLimit: false,
                isExceededBackgroundNotificationLimit: false
            ),
            .recoverBluetoothLink
        )
    }

    func testDiagnosticJournalPersistsOriginalOrderAndPendingDeliveryAcrossRestart() throws {
        let defaults = isolatedDefaults()
        let firstID = UUID(uuidString: "A1000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "A2000000-0000-0000-0000-000000000002")!
        let first = LibreWatchDiagnosticEvent(
            eventID: firstID,
            kind: .lifecycleChanged,
            watchTimestamp: receivedAt,
            trigger: "background",
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            applicationState: .background
        )
        let second = LibreWatchDiagnosticEvent(
            eventID: secondID,
            kind: .coreBluetoothCallback,
            watchTimestamp: receivedAt.addingTimeInterval(5),
            trigger: "didConnect",
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            applicationState: .active
        )
        var journal = LibreWatchDiagnosticJournal()

        let firstResult = journal.append(first, at: receivedAt.addingTimeInterval(1))
        let secondResult = journal.append(second, at: receivedAt.addingTimeInterval(6))
        XCTAssertTrue(firstResult.inserted)
        XCTAssertTrue(secondResult.inserted)
        XCTAssertEqual(firstResult.event.sequenceNumber, 1)
        XCTAssertEqual(secondResult.event.sequenceNumber, 2)
        XCTAssertFalse(journal.append(first, at: receivedAt.addingTimeInterval(7)).inserted)

        LibreWatchSessionStore.saveDiagnosticJournal(
            journal,
            defaults: defaults,
            at: receivedAt.addingTimeInterval(7)
        )
        var restored = LibreWatchSessionStore.loadDiagnosticJournal(
            defaults: defaults,
            at: receivedAt.addingTimeInterval(8)
        )
        XCTAssertEqual(
            restored.pendingEvents(for: session.id).compactMap(\.eventID),
            [firstID, secondID]
        )
        XCTAssertTrue(restored.pendingEvents(for: UUID()).isEmpty)
        restored.markHandedToWatchConnectivity(
            eventID: firstID,
            at: receivedAt.addingTimeInterval(10)
        )
        XCTAssertEqual(restored.pendingEvents(for: session.id).compactMap(\.eventID), [firstID, secondID])
        restored.markAcknowledgedByPhone(eventID: firstID, at: receivedAt.addingTimeInterval(10.5))
        LibreWatchSessionStore.saveDiagnosticJournal(
            restored,
            defaults: defaults,
            at: receivedAt.addingTimeInterval(11)
        )
        let deliveredState = LibreWatchSessionStore.loadDiagnosticJournal(
            defaults: defaults,
            at: receivedAt.addingTimeInterval(12)
        )
        XCTAssertEqual(
            deliveredState.pendingEvents(for: session.id).compactMap(\.eventID),
            [secondID]
        )
        XCTAssertEqual(deliveredState.entries.first?.event.watchTimestamp, receivedAt)
    }

    func testDiagnosticJournalIsBoundedAndRecordsDroppedEntriesWithoutRecursiveEvents() throws {
        var journal = LibreWatchDiagnosticJournal()
        let start = receivedAt
        for index in 0 ..< 300 {
            _ = journal.append(LibreWatchDiagnosticEvent(
                kind: .coreBluetoothCallback,
                watchTimestamp: start.addingTimeInterval(TimeInterval(index)),
                trigger: "centralState:poweredOn",
                sessionID: session.id,
                sensorIdentity: session.redactedIdentity(),
                applicationState: .active,
                actionReason: String(repeating: "x", count: 2_000)
            ), at: start.addingTimeInterval(TimeInterval(index)))
        }

        let encoded = try JSONEncoder().encode(journal)
        XCTAssertLessThanOrEqual(journal.entries.count, LibreWatchDiagnosticJournal.maximumEntries)
        XCTAssertLessThanOrEqual(encoded.count, LibreWatchDiagnosticJournal.maximumEncodedBytes)
        XCTAssertGreaterThan(journal.droppedCount, 0)
        XCTAssertTrue(journal.entries.allSatisfy { $0.event.actionReason?.count == 513 })
        XCTAssertEqual(
            journal.entries.compactMap { $0.event.sequenceNumber },
            journal.entries.compactMap { $0.event.sequenceNumber }.sorted()
        )
        XCTAssertFalse(journal.entries.contains { $0.event.kind == .journalRotated })
    }

    func testDiagnosticJournalAssignsStableIDAndExpiresByLocalRecordTime() throws {
        var journal = LibreWatchDiagnosticJournal()
        let event = LibreWatchDiagnosticEvent(
            eventID: nil,
            kind: .callbackRejected,
            watchTimestamp: receivedAt.addingTimeInterval(365 * 24 * 60 * 60),
            trigger: "staleSetupGeneration",
            sessionID: session.id
        )
        let result = journal.append(event, at: receivedAt)
        let generatedID = try XCTUnwrap(result.event.eventID)
        XCTAssertEqual(journal.entries.first?.event.eventID, generatedID)

        journal.prune(at: receivedAt.addingTimeInterval(
            LibreWatchDiagnosticJournal.maximumAge + 0.001
        ))
        XCTAssertTrue(journal.entries.isEmpty)
        XCTAssertGreaterThan(journal.droppedCount, 0)
    }

    func testQueuedDiagnosticPreservesWatchTimestampAndPhaseContext() throws {
        let eventID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let attemptID = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        let event = LibreWatchDiagnosticEvent(
            eventID: eventID, kind: .recoveryStarted,
            watchTimestamp: receivedAt, trigger: "invalidFrames",
            applicationIsActive: false, extendedRuntimeIsRunning: true,
            peripheralState: "connected", connectionPhase: "cancelling",
            deadlinePhase: "cancelling", deadlineAt: receivedAt.addingTimeInterval(5),
            generation: UUID(), attemptID: attemptID,
            attemptStartedAt: receivedAt.addingTimeInterval(-30),
            sessionID: session.id, sensorIdentity: session.redactedIdentity(),
            reconcileSource: .gattCallback, remainingExecutionBudget: 42
        )
        let encoded = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(
            LibreWatchDiagnosticEvent.self, from: encoded
        )
        XCTAssertEqual(decoded, event)
        XCTAssertEqual(decoded.eventID, eventID)
        XCTAssertEqual(decoded.attemptID, attemptID)
        XCTAssertEqual(decoded.remainingExecutionBudget, 42)
        XCTAssertEqual(decoded.watchTimestamp, receivedAt) // Not the later iPhone receipt time.

        // A fallback delivery must persist the exact snapshot, not reconstruct it later.
        let item = LibreWatchOutboxItem.command(
            .reportDiagnostic,
            sessionID: session.id,
            diagnosticEvent: encoded,
            id: eventID,
            createdAt: receivedAt.addingTimeInterval(60)
        )
        let queuedEvent = try JSONDecoder().decode(
            LibreWatchDiagnosticEvent.self,
            from: try XCTUnwrap(item.diagnosticEvent)
        )
        XCTAssertEqual(queuedEvent, event)
    }

    func testRecoveryAttemptRetainsImmutableContextUntilSuccessOrInvalidation() throws {
        let original = LibreWatchRecoveryAttemptContext(
            attemptID: UUID(uuidString: "30000000-0000-0000-0000-000000000003")!,
            originalTrigger: "disconnect",
            startedAt: receivedAt,
            generation: UUID(uuidString: "40000000-0000-0000-0000-000000000004")!,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity()
        )
        let later = LibreWatchRecoveryAttemptContext(
            originalTrigger: "sceneActivation",
            startedAt: receivedAt.addingTimeInterval(600),
            generation: UUID(),
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity()
        )
        var state = LibreWatchRecoveryAttemptState()

        XCTAssertEqual(state.begin(original), original)
        XCTAssertNil(state.begin(later))
        XCTAssertEqual(state.context, original)
        XCTAssertEqual(state.reportFailure(), original)
        XCTAssertNil(state.reportFailure())
        XCTAssertEqual(state.context?.startedAt, receivedAt)

        let defaults = isolatedDefaults()
        LibreWatchSessionStore.saveRecoveryAttempt(state, defaults: defaults)
        var restored = LibreWatchSessionStore.loadRecoveryAttempt(defaults: defaults)
        XCTAssertEqual(restored, state)
        XCTAssertNil(restored.reportFailure()) // The one failure report survives restoration too.
        XCTAssertEqual(restored.finishSuccess(), original)
        LibreWatchSessionStore.saveRecoveryAttempt(restored, defaults: defaults)
        XCTAssertNil(LibreWatchSessionStore.loadRecoveryAttempt(defaults: defaults).context)
        XCTAssertNil(defaults.data(forKey: LibreWatchMessageKey.persistedRecoveryAttempt))
    }

    func testDiagnosticReceiptDeduplicatesStableEventIDAndAcceptsLegacyEvents() {
        let eventID = UUID(uuidString: "50000000-0000-0000-0000-000000000005")!
        var ledger = LibreWatchDiagnosticReceiptLedger()

        XCTAssertTrue(ledger.accept(eventID, at: receivedAt))
        XCTAssertFalse(ledger.accept(eventID, at: receivedAt.addingTimeInterval(1)))
        XCTAssertTrue(ledger.accept(nil, at: receivedAt.addingTimeInterval(2)))
        XCTAssertTrue(ledger.accept(nil, at: receivedAt.addingTimeInterval(3)))
        XCTAssertEqual(ledger.receipts[eventID], receivedAt)

        ledger.prune(at: receivedAt.addingTimeInterval(LibreWatchDiagnosticReceiptLedger.maximumAge))
        XCTAssertNotNil(ledger.receipts[eventID])
        ledger.prune(at: receivedAt.addingTimeInterval(
            LibreWatchDiagnosticReceiptLedger.maximumAge + 0.001
        ))
        XCTAssertNil(ledger.receipts[eventID])
    }

    func testConnectivityDeliveryPolicyCoversActivationAndReachability() {
        XCTAssertEqual(
            LibreWatchConnectivityDeliveryPolicy.action(
                sessionIsActivated: false,
                phoneIsReachable: false
            ),
            .activateAndQueue
        )
        XCTAssertEqual(
            LibreWatchConnectivityDeliveryPolicy.action(
                sessionIsActivated: false,
                phoneIsReachable: true
            ),
            .activateAndQueue
        )
        XCTAssertEqual(
            LibreWatchConnectivityDeliveryPolicy.action(
                sessionIsActivated: true,
                phoneIsReachable: false
            ),
            .transferUserInfo
        )
        XCTAssertEqual(
            LibreWatchConnectivityDeliveryPolicy.action(
                sessionIsActivated: true,
                phoneIsReachable: true
            ),
            .sendMessage
        )
        XCTAssertEqual(
            LibreWatchConnectivityDeliveryPolicy.actionAfterSendError(
                sessionIsActivated: true
            ),
            .transferUserInfo
        )
        XCTAssertEqual(
            LibreWatchConnectivityDeliveryPolicy.actionAfterSendError(
                sessionIsActivated: false
            ),
            .activateAndQueue
        )
        XCTAssertTrue(
            LibreWatchConnectivityDeliveryPolicy.shouldRetryReadingAsQueued(
                after: .wrongOwnership
            )
        )
        XCTAssertTrue(
            LibreWatchConnectivityDeliveryPolicy.shouldRetryReadingAsQueued(
                after: .tooOld
            )
        )
        XCTAssertFalse(
            LibreWatchConnectivityDeliveryPolicy.shouldRetryReadingAsQueued(
                after: .wrongSession
            )
        )
        XCTAssertFalse(
            LibreWatchConnectivityDeliveryPolicy.shouldRetryReadingAsQueued(
                after: .duplicate
            )
        )
    }

    func testHistoricalProcessingModeCannotDriveCurrentValueOrLiveAlerts() {
        let live = LibreWatchGlucoseProcessingMode.live
        XCTAssertTrue(live.permitsCurrentValueAndLiveSideEffects)
        XCTAssertEqual(
            live.routing,
            LibreWatchGlucoseProcessingRouting(
                updatesCurrentValue: true,
                resetsMissedReadingState: true,
                triggersAlerts: true,
                exportsToIntegrations: true
            )
        )

        let historical = LibreWatchGlucoseProcessingMode.historicalBackfill
        XCTAssertFalse(historical.permitsCurrentValueAndLiveSideEffects)
        XCTAssertFalse(historical.routing.updatesCurrentValue)
        XCTAssertFalse(historical.routing.resetsMissedReadingState)
        XCTAssertFalse(historical.routing.triggersAlerts)
        XCTAssertFalse(historical.routing.exportsToIntegrations)
    }

    func testBackgroundBLENotificationRetriesPersistedReadingsWithoutTimerPermission() throws {
        let now = receivedAt.addingTimeInterval(8 * 60)
        var outbox = LibreWatchConnectivityOutbox()
        let reading = outboxReading(index: 0, at: receivedAt)
        outbox.enqueue(reading, now: now)
        outbox.markSubmitted(id: reading.id, at: now.addingTimeInterval(-60))
        let restored = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: JSONEncoder().encode(outbox))
        let timed = LibreWatchLifecyclePolicy.recoveryIsAllowed(applicationState: .background,
            extendedRuntimeIsRunning: false, ownership: .watch)
        XCTAssertFalse(timed)
        XCTAssertFalse(restored.retryIsDue(at: now, opportunity: .existingExecution(isAvailable: timed),
            hasInFlightItem: false))
        XCTAssertTrue(restored.retryIsDue(at: now, opportunity: .validatedBLENotification(ownership: .watch),
            hasInFlightItem: false))
        XCTAssertEqual(restored.nextEligible(at: now)?.id, reading.id)
        var delivered: [UUID] = []
        LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: restored, at: now,
            opportunity: .validatedBLENotification(ownership: .watch), sessionIsActivated: true,
            hasInFlightItem: false) {
            delivered.append(reading.id)
        }
        XCTAssertEqual(delivered, [reading.id], "Drive the same dispatch boundary used by WatchStateModel")
        // A short callback can enqueue with the OS; it does not make the phone reachable
        // and does not authorize a timer, scan or connect in the lifecycle policy.
        XCTAssertEqual(LibreWatchConnectivityDeliveryPolicy.action(sessionIsActivated: true,
            phoneIsReachable: false), .transferUserInfo)
        XCTAssertFalse(LibreWatchLifecyclePolicy.recoveryIsAllowed(applicationState: .background,
            extendedRuntimeIsRunning: false, ownership: .watch))
    }

    func testPendingReadingsDoNotGrantBackgroundTimerExecutionWithoutBLEEvent() {
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(outboxReading(index: 0), now: receivedAt)
        var deliveries = 0
        for seconds in [0.0, 60, 480, 1_800] {
            let timed = LibreWatchLifecyclePolicy.recoveryIsAllowed(applicationState: .background,
                extendedRuntimeIsRunning: false, ownership: .watch)
            XCTAssertFalse(outbox.retryIsDue(at: receivedAt.addingTimeInterval(seconds),
                opportunity: .existingExecution(isAvailable: timed), hasInFlightItem: false))
            LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: outbox,
                at: receivedAt.addingTimeInterval(seconds), opportunity: .existingExecution(isAvailable: timed),
                sessionIsActivated: true, hasInFlightItem: false) { deliveries += 1 }
        }
        XCTAssertEqual(deliveries, 0)
        XCTAssertNil(outbox.lastSubmittedAt)
        XCTAssertNil(outbox.didPrioritizeLatestReading)
    }

    func testBLENotificationCannotGrantDeliveryAfterOwnershipChanges() {
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(outboxReading(index: 0), now: receivedAt)
        var deliveries = 0
        let nonWatchOwners: [LibreWatchOwnership] = [.iphone, .releasingToPhone, .releasingToWatch, .recovery]
        for owner in nonWatchOwners {
            XCTAssertFalse(outbox.retryIsDue(at: receivedAt,
                opportunity: .validatedBLENotification(ownership: owner), hasInFlightItem: false))
            LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: outbox, at: receivedAt,
                opportunity: .validatedBLENotification(ownership: owner), sessionIsActivated: true,
                hasInFlightItem: false) { deliveries += 1 }
        }
        XCTAssertEqual(deliveries, 0)
        // This restriction is on BLE-origin retries, not on the existing foreground/WC
        // path which must still drain already-owned pre-cutoff readings after a handoff.
        XCTAssertTrue(outbox.retryIsDue(at: receivedAt,
            opportunity: .existingExecution(isAvailable: true), hasInFlightItem: false))
    }

    func testBLEDeliveryOpportunityPreservesRetryBackoffAndInFlightGate() throws {
        var outbox = LibreWatchConnectivityOutbox()
        let reading = outboxReading(index: 0)
        outbox.enqueue(reading, now: receivedAt)
        outbox.markSubmitted(id: reading.id, at: receivedAt)
        let opportunity = LibreWatchOutboxDeliveryOpportunity.validatedBLENotification(ownership: .watch)
        var gate = LibreWatchConnectivitySendAttemptGate()
        XCTAssertEqual(LibreWatchConnectivityOutbox.retryInterval, 60)
        XCTAssertFalse(outbox.retryIsDue(at: receivedAt.addingTimeInterval(59.999),
            opportunity: opportunity, hasInFlightItem: !gate.isIdle))
        let due = receivedAt.addingTimeInterval(60)
        XCTAssertTrue(outbox.retryIsDue(at: due, opportunity: opportunity, hasInFlightItem: !gate.isIdle))
        let attempt = try XCTUnwrap(gate.begin(payloadID: reading.id))
        XCTAssertFalse(outbox.retryIsDue(at: due, opportunity: opportunity, hasInFlightItem: !gate.isIdle))
        XCTAssertTrue(gate.finish(attempt))
        XCTAssertTrue(outbox.retryIsDue(at: due, opportunity: opportunity, hasInFlightItem: !gate.isIdle))
        var deliveries = 0
        LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: outbox, at: due,
            opportunity: opportunity, sessionIsActivated: false, hasInFlightItem: false) { deliveries += 1 }
        LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: outbox, at: due,
            opportunity: opportunity, sessionIsActivated: true, hasInFlightItem: true) { deliveries += 1 }
        LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: outbox,
            at: receivedAt.addingTimeInterval(59.999), opportunity: opportunity,
            sessionIsActivated: true, hasInFlightItem: false) { deliveries += 1 }
        XCTAssertEqual(deliveries, 0)
        LibreWatchConnectivityDeliveryPolicy.retryPendingDelivery(outbox: outbox, at: due,
            opportunity: opportunity, sessionIsActivated: true, hasInFlightItem: false) { deliveries += 1 }
        XCTAssertEqual(deliveries, 1)
        XCTAssertEqual(LibreWatchConnectivityDeliveryPolicy.action(sessionIsActivated: false,
            phoneIsReachable: true), .activateAndQueue)
    }

    func testEightMinuteOutboxSelectsNewestOnceThenAscendingCreatedAt() throws {
        let now = receivedAt.addingTimeInterval(8 * 60)
        var outbox = LibreWatchConnectivityOutbox()
        for minute in [3, 8, 0, 6, 2, 7, 1, 5, 4] {
            outbox.enqueue(outboxReading(index: minute,
                at: receivedAt.addingTimeInterval(Double(minute) * 60)), now: now)
        }
        var submitted: [UUID] = []
        while let item = outbox.nextEligible(at: now) {
            submitted.append(item.id)
            // Same reservation/persistence order as beginOutboxAttempt, before transport.
            outbox.markSelected(id: item.id)
            outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
                from: JSONEncoder().encode(outbox))
            outbox.remove(id: item.id)
        }
        XCTAssertEqual(submitted, ([8] + Array(0 ... 7)).map(outboxFixtureID))
        XCTAssertNil(outbox.didPrioritizeLatestReading)
    }

    func testFailedFreshnessPromotionAndNewArrivalsDoNotOvertakeBacklogAgain() throws {
        let now = receivedAt.addingTimeInterval(8 * 60)
        var outbox = LibreWatchConnectivityOutbox()
        for minute in [0, 4, 8] {
            outbox.enqueue(outboxReading(index: minute,
                at: receivedAt.addingTimeInterval(Double(minute) * 60)), now: now)
        }
        let latest = try XCTUnwrap(outbox.nextEligible(at: now))
        XCTAssertEqual(latest.id, outboxFixtureID(8))
        // A failed interactive attempt reserves its promotion before the error callback,
        // which records the unchanged retry backoff. Restore between those operations.
        outbox.markSelected(id: latest.id)
        outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: JSONEncoder().encode(outbox))
        outbox.markSubmitted(id: latest.id, at: now)
        outbox.enqueue(outboxReading(index: 9, at: now.addingTimeInterval(1)), now: now.addingTimeInterval(1))
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(1))?.id, outboxFixtureID(0))
        outbox.markSubmitted(id: outboxFixtureID(0), at: now.addingTimeInterval(1))
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(1))?.id, outboxFixtureID(4))
        outbox.remove(id: outboxFixtureID(4))
        // Expired backoff rejoins by createdAt, not another newest-first promotion.
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(61))?.id, outboxFixtureID(0))
        outbox.remove(id: outboxFixtureID(0))
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(61))?.id, latest.id)
        outbox.retry(id: latest.id)
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(61))?.id, latest.id)
        outbox.remove(id: latest.id)
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(61))?.id, outboxFixtureID(9))
    }

    func testOutboxPromotionIsReservedBeforeReplyAndResetsOnlyWhenEmpty() throws {
        let now = receivedAt.addingTimeInterval(10)
        var outbox = LibreWatchConnectivityOutbox()
        for index in 0 ... 2 { outbox.enqueue(outboxReading(index: index), now: now) }
        let selected = try XCTUnwrap(outbox.nextEligible(at: now))
        XCTAssertEqual(selected.id, outboxFixtureID(2))
        // Merely evaluating retry eligibility must not consume the priority.
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, selected.id)
        outbox.markSelected(id: selected.id)
        outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: JSONEncoder().encode(outbox))
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, outboxFixtureID(0))
        outbox.remove(id: selected.id)
        outbox.enqueue(outboxReading(index: 3), now: now)
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, outboxFixtureID(0))
        for id in outbox.items.map(\.id) { outbox.remove(id: id) }
        for index in 4 ... 5 { outbox.enqueue(outboxReading(index: index), now: now) }
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, outboxFixtureID(5))
    }

    func testLegacyOutboxPromotionUsesStableTieBreakAndCommandsKeepFIFOAfterward() throws {
        let now = receivedAt
        let olderCommand = LibreWatchOutboxItem.command(.updateUnlockCounter,
            sessionID: session.id, unlockCounter: 9, id: outboxFixtureID(10),
            createdAt: now.addingTimeInterval(-1))
        let items = [outboxReading(index: 2, at: now), olderCommand, outboxReading(index: 1, at: now)]
        let legacy = try JSONSerialization.data(withJSONObject: [
            "items": try JSONSerialization.jsonObject(with: JSONEncoder().encode(items))
        ])
        var outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: legacy)
        outbox.prune(at: now)
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, outboxFixtureID(2))
        outbox.markSelected(id: outboxFixtureID(2))
        outbox.remove(id: outboxFixtureID(2))
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, olderCommand.id)
        outbox.remove(id: olderCommand.id)
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, outboxFixtureID(1))
    }

    func testOutboxPriorityCannotExtendAgeOrChangeCapacityBounds() {
        let now = receivedAt.addingTimeInterval(300)
        let maximumItems = LibreWatchConnectivityOutbox.maximumItems
        var outbox = LibreWatchConnectivityOutbox()
        for index in 0 ..< LibreWatchConnectivityOutbox.maximumItems {
            outbox.enqueue(outboxReading(index: index, at: receivedAt), now: now)
        }
        outbox.markSelected(id: outboxFixtureID(maximumItems - 1))
        XCTAssertFalse(outbox.enqueue(outboxReading(index: maximumItems, at: receivedAt), now: now))
        XCTAssertEqual(outbox.items.count, maximumItems)
        XCTAssertEqual(LibreWatchConnectivityOutbox.maximumItems, 512)
        XCTAssertEqual(LibreWatchConnectivityOutbox.maximumAge, 6 * 60 * 60)
        XCTAssertEqual(LibreWatchDiagnosticJournal.maximumEncodedBytes, 64 * 1_024)
        outbox.prune(at: receivedAt.addingTimeInterval(LibreWatchConnectivityOutbox.maximumAge))
        XCTAssertEqual(outbox.items.count, maximumItems)
        XCTAssertEqual(outbox.didPrioritizeLatestReading, true)
        outbox.prune(at: receivedAt.addingTimeInterval(LibreWatchConnectivityOutbox.maximumAge + 0.001))
        XCTAssertTrue(outbox.items.isEmpty)
        XCTAssertNil(outbox.didPrioritizeLatestReading)
    }

    func testOutboxDeduplicatesOrdersPersistsAndAcknowledgesByStableID() throws {
        let now = Date()
        let older = payload(
            id: UUID(uuidString: "60000000-0000-0000-0000-000000000006")!,
            raw: 790,
            previousRaw: 780,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-60)
        )
        let newer = payload(
            id: UUID(uuidString: "70000000-0000-0000-0000-000000000007")!,
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: now
        )
        let commandID = UUID(uuidString: "80000000-0000-0000-0000-000000000008")!
        let command = LibreWatchOutboxItem.command(
            .updateUnlockCounter,
            sessionID: session.id,
            unlockCounter: 9,
            id: commandID,
            createdAt: now.addingTimeInterval(-120)
        )
        var outbox = LibreWatchConnectivityOutbox()

        outbox.enqueue(.reading(newer), now: now)
        outbox.enqueue(command, now: now)
        outbox.enqueue(.reading(older), now: now)
        outbox.enqueue(.reading(older), now: now)
        XCTAssertEqual(outbox.items.map(\.id), [commandID, older.id, newer.id])
        XCTAssertEqual(outbox.next?.id, commandID)

        let defaults = isolatedDefaults()
        LibreWatchSessionStore.saveOutbox(outbox, defaults: defaults)
        var restored = LibreWatchSessionStore.loadOutbox(defaults: defaults)
        XCTAssertEqual(restored, outbox)
        restored.remove(id: newer.id)
        XCTAssertEqual(restored.items.map(\.id), [commandID, older.id])
        XCTAssertNotNil(restored.items.first(where: { $0.id == older.id }))
        XCTAssertNotNil(restored.items.first(where: { $0.id == commandID }))
    }

    func testOutboxDiagnosticStormRetainsOldestUnacknowledgedReading() {
        let now = receivedAt.addingTimeInterval(1_000)
        let reading = outboxReading(index: 0)
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(reading, now: now)
        outbox.markSubmitted(id: reading.id, at: now)
        for offset in 1 ... (LibreWatchConnectivityOutbox.maximumItems + 16) {
            outbox.enqueue(.command(
                .reportDiagnostic,
                sessionID: session.id,
                diagnosticEvent: Data([UInt8(offset & 0xFF)]),
                id: outboxFixtureID(offset),
                createdAt: receivedAt.addingTimeInterval(Double(offset))
            ), now: now)
        }
        XCTAssertEqual(outbox.items.count, LibreWatchConnectivityOutbox.maximumItems)
        XCTAssertEqual(outbox.items.first, reading)
        XCTAssertEqual(outbox.lastSubmittedAt?[reading.id], now)
        XCTAssertEqual(outbox.nextEligible(at: now)?.id, outboxFixtureID(1))
        XCTAssertEqual(outbox.capacityDroppedReadings ?? 0, 0)
        XCTAssertEqual(outbox.capacityDroppedDiagnostics, 17)
    }

    func testOutboxMixedCapacityEvictsDiagnosticsThenCommandsAndPersistsSeparateCounts() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        let maximumItems = LibreWatchConnectivityOutbox.maximumItems
        var outbox = LibreWatchConnectivityOutbox()
        for index in 0 ..< (LibreWatchConnectivityOutbox.maximumItems - 2) {
            outbox.enqueue(outboxReading(index: index), now: now)
        }
        let counter = LibreWatchOutboxItem.command(.updateUnlockCounter,
            sessionID: session.id, unlockCounter: 42, id: outboxFixtureID(900),
            createdAt: receivedAt.addingTimeInterval(-2))
        let diagnostic = LibreWatchOutboxItem.command(.reportDiagnostic,
            sessionID: session.id, diagnosticEvent: Data("{}".utf8), id: outboxFixtureID(901),
            createdAt: receivedAt.addingTimeInterval(-1))
        outbox.enqueue(counter, now: now)
        outbox.enqueue(diagnostic, now: now)
        outbox.markSubmitted(id: diagnostic.id, at: now)
        outbox.markSubmitted(id: counter.id, at: now)

        XCTAssertTrue(outbox.enqueue(outboxReading(index: maximumItems - 2), now: now))
        XCTAssertFalse(outbox.items.contains { $0.id == diagnostic.id })
        XCTAssertTrue(outbox.items.contains { $0.id == counter.id })
        XCTAssertNil(outbox.lastSubmittedAt?[diagnostic.id])
        XCTAssertTrue(outbox.enqueue(outboxReading(index: maximumItems - 1), now: now))
        XCTAssertFalse(outbox.items.contains { $0.id == counter.id })
        XCTAssertNil(outbox.lastSubmittedAt?[counter.id])
        XCTAssertEqual(outbox.items.map(\.id), (0 ..< maximumItems).map(outboxFixtureID))
        XCTAssertEqual(outbox.capacityDroppedDiagnostics, 1)
        XCTAssertEqual(outbox.capacityDroppedCommands, 1)
        XCTAssertEqual(outbox.capacityDroppedReadings ?? 0, 0)
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: JSONEncoder().encode(outbox)), outbox)
    }

    func testOutboxReadingOnlyOverflowPreservesOldestFirstWithDeterministicTieBreak() {
        let now = receivedAt.addingTimeInterval(1_000)
        let maximumItems = LibreWatchConnectivityOutbox.maximumItems
        var outbox = LibreWatchConnectivityOutbox()
        for index in (1 ... LibreWatchConnectivityOutbox.maximumItems).reversed() {
            outbox.enqueue(outboxReading(index: index, at: receivedAt), now: now)
        }
        let rejected = outboxReading(index: maximumItems + 1, at: receivedAt)
        XCTAssertFalse(outbox.enqueue(rejected, now: now))
        XCTAssertTrue(outbox.enqueue(outboxReading(index: 0, at: receivedAt), now: now))
        XCTAssertEqual(outbox.items.map(\.id), (0 ..< maximumItems).map(outboxFixtureID))
        XCTAssertEqual(outbox.capacityDroppedReadings, 2)
        XCTAssertEqual(outbox.capacityDroppedDiagnostics ?? 0, 0)
    }

    func testOutboxFullDiagnosticReplayDoesNotChurnOrResetSubmissionThrottle() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        var outbox = LibreWatchConnectivityOutbox()
        for index in 0 ..< (LibreWatchConnectivityOutbox.maximumItems - 1) {
            let item = outboxReading(index: index)
            outbox.enqueue(item, now: now)
            outbox.markSubmitted(id: item.id, at: now)
        }
        var journal = LibreWatchDiagnosticJournal()
        for index in 0 ..< 3 {
            _ = journal.append(LibreWatchDiagnosticEvent(eventID: outboxFixtureID(900 + index),
                kind: .disconnected, watchTimestamp: now,
                sessionID: session.id), at: now)
        }
        let events = journal.pendingEvents()
        let firstID = try XCTUnwrap(events.first?.eventID)
        let first = LibreWatchOutboxItem.command(.reportDiagnostic,
            sessionID: session.id, diagnosticEvent: try JSONEncoder().encode(events[0]),
            id: firstID, createdAt: now)
        XCTAssertTrue(outbox.enqueue(first, now: now))
        outbox.markSubmitted(id: firstID, at: now)
        let retainedIDs = outbox.items.map(\.id)

        // Reconciliation on consecutive flush opportunities must not create fresh eligible
        // replacements of submitted payloads merely because the journal remains unacked.
        for second in 1 ... 3 {
            let retryDate = now.addingTimeInterval(Double(second))
            for event in journal.pendingEvents() {
                outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
                    diagnosticEvent: try JSONEncoder().encode(event),
                    id: try XCTUnwrap(event.eventID), createdAt: retryDate), now: retryDate)
            }
            XCTAssertEqual(outbox.items.map(\.id), retainedIDs)
            XCTAssertNil(outbox.nextEligible(at: retryDate))
            XCTAssertEqual(outbox.lastSubmittedAt?[firstID], now)
        }
        XCTAssertEqual(journal.pendingEvents().count, 3)
        journal.markAcknowledgedByPhone(eventID: firstID, at: now.addingTimeInterval(4))
        outbox.remove(id: firstID)
        let next = try XCTUnwrap(journal.pendingEvents().first)
        let nextID = try XCTUnwrap(next.eventID)
        XCTAssertTrue(outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: try JSONEncoder().encode(next), id: nextID,
            createdAt: now.addingTimeInterval(4)), now: now.addingTimeInterval(4)))
        XCTAssertEqual(outbox.nextEligible(at: now.addingTimeInterval(4))?.id, nextID)
        XCTAssertEqual(outbox.items.filter { $0.kind == .reading }.count,
            LibreWatchConnectivityOutbox.maximumItems - 1)
    }

    func testOutboxDuplicateExpiredAndInvalidAdmissionsCannotEvictRetainedPayloads() {
        let now = receivedAt.addingTimeInterval(1_000)
        var outbox = LibreWatchConnectivityOutbox()
        for index in 0 ..< LibreWatchConnectivityOutbox.maximumItems {
            outbox.enqueue(outboxReading(index: index), now: now)
        }
        outbox.markSubmitted(id: outboxFixtureID(0), at: now)
        let before = outbox
        XCTAssertTrue(outbox.enqueue(outboxReading(index: 0), now: now))
        XCTAssertFalse(outbox.enqueue(outboxReading(index: 900,
            at: now.addingTimeInterval(-LibreWatchConnectivityOutbox.maximumAge - 0.001)), now: now))
        XCTAssertFalse(outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
            id: outboxFixtureID(901), createdAt: now), now: now))
        XCTAssertEqual(outbox, before)
    }

    func testOutboxLegacyOversizedQueuePrunesCapacityWithoutDroppingOldestReading() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        let reading = outboxReading(index: 0)
        let diagnostics = (1 ... LibreWatchConnectivityOutbox.maximumItems).map { index in
            LibreWatchOutboxItem.command(.reportDiagnostic, sessionID: session.id,
                diagnosticEvent: Data("{}".utf8), id: outboxFixtureID(index),
                createdAt: receivedAt.addingTimeInterval(Double(index)))
        }
        let legacy = try JSONSerialization.data(withJSONObject: [
            "items": try JSONSerialization.jsonObject(with: JSONEncoder().encode(Array(diagnostics.reversed()) + [reading]))
        ])
        var outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: legacy)
        outbox.prune(at: now)
        XCTAssertEqual(outbox.items.count, LibreWatchConnectivityOutbox.maximumItems)
        XCTAssertEqual(outbox.items.first, reading)
        XCTAssertEqual(outbox.items.last?.id, outboxFixtureID(LibreWatchConnectivityOutbox.maximumItems - 1))
        XCTAssertEqual(outbox.capacityDroppedDiagnostics, 1)
    }

    func testOutboxRejectsSingleOversizedDiagnosticWithoutChangingRetainedRetries() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        let reading = outboxReading(index: 0)
        let diagnostic = LibreWatchOutboxItem.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data("{}".utf8), id: outboxFixtureID(900), createdAt: receivedAt)
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertTrue(outbox.enqueue(reading, now: now))
        XCTAssertTrue(outbox.enqueue(diagnostic, now: now))
        for item in outbox.items { outbox.markSubmitted(id: item.id, at: now) }
        let retainedIDs = outbox.items.map(\.id)
        let submittedAt = outbox.lastSubmittedAt

        XCTAssertFalse(outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data(repeating: 0, count: 512 * 1_024),
            id: outboxFixtureID(901), createdAt: now), now: now))
        XCTAssertEqual(outbox.items.map(\.id), retainedIDs)
        XCTAssertEqual(outbox.lastSubmittedAt, submittedAt)
        XCTAssertNil(outbox.nextEligible(at: now.addingTimeInterval(1)))
        XCTAssertEqual(outbox.capacityDroppedDiagnostics, 1)
        XCTAssertEqual(outbox.capacityDroppedReadings ?? 0, 0)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(outbox).count,
            LibreWatchConnectivityOutbox.maximumEncodedBytes)
    }

    func testOutboxByteFullDiagnosticReplayPreservesIDsAndSubmissionThrottleBelowItemLimit() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertTrue(outbox.enqueue(outboxReading(index: 0), now: now))
        XCTAssertTrue(outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data("{}".utf8), id: outboxFixtureID(900), createdAt: now), now: now))
        for item in outbox.items { outbox.markSubmitted(id: item.id, at: now) }

        // Measure the empty Data wrapper, then fill its base64 in whole four-byte groups.
        var probe = outbox
        XCTAssertTrue(probe.enqueue(.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data(), id: outboxFixtureID(901), createdAt: now), now: now))
        let remainingBytes = LibreWatchConnectivityOutbox.maximumEncodedBytes - 1_024 -
            (try JSONEncoder().encode(probe).count)
        XCTAssertGreaterThan(remainingBytes, 0)
        XCTAssertTrue(outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data(repeating: 0, count: remainingBytes / 4 * 3),
            id: outboxFixtureID(901), createdAt: now), now: now))
        outbox.markSubmitted(id: outboxFixtureID(901), at: now)
        XCTAssertLessThan(outbox.items.count, LibreWatchConnectivityOutbox.maximumItems)
        XCTAssertGreaterThan(try JSONEncoder().encode(outbox).count,
            LibreWatchConnectivityOutbox.maximumEncodedBytes - 1_024 - 4)
        let retainedIDs = outbox.items.map(\.id)
        let submittedAt = outbox.lastSubmittedAt

        var journal = LibreWatchDiagnosticJournal()
        for index in 0 ..< 3 {
            _ = journal.append(LibreWatchDiagnosticEvent(eventID: outboxFixtureID(910 + index),
                kind: .disconnected, watchTimestamp: now, sessionID: session.id), at: now)
        }
        for second in 1 ... 3 {
            let retryDate = now.addingTimeInterval(Double(second))
            for event in journal.pendingEvents() {
                XCTAssertFalse(outbox.enqueue(.command(.reportDiagnostic, sessionID: session.id,
                    diagnosticEvent: try JSONEncoder().encode(event),
                    id: try XCTUnwrap(event.eventID), createdAt: retryDate), now: retryDate))
            }
            XCTAssertEqual(outbox.items.map(\.id), retainedIDs)
            XCTAssertEqual(outbox.lastSubmittedAt, submittedAt)
            XCTAssertNil(outbox.nextEligible(at: retryDate))
            XCTAssertLessThanOrEqual(try JSONEncoder().encode(outbox).count,
                LibreWatchConnectivityOutbox.maximumEncodedBytes)
        }
        XCTAssertEqual(journal.pendingEvents().count, 3)
        XCTAssertEqual(outbox.capacityDroppedDiagnostics, 9)
        XCTAssertEqual(outbox.capacityDroppedReadings ?? 0, 0)
    }

    func testOutboxAllFiveHundredTwelveReadingsFitByteBoundWithSubmissionMetadata() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertEqual(LibreWatchConnectivityOutbox.maximumItems, 512)
        XCTAssertEqual(LibreWatchConnectivityOutbox.maximumEncodedBytes, 512 * 1_024)
        for index in 0 ..< LibreWatchConnectivityOutbox.maximumItems {
            XCTAssertTrue(outbox.enqueue(outboxReading(index: index), now: now))
        }
        for item in outbox.items { outbox.markSubmitted(id: item.id, at: now) }
        XCTAssertEqual(outbox.items.count, 512)
        XCTAssertEqual(outbox.lastSubmittedAt?.count, 512)
        XCTAssertEqual(outbox.didPrioritizeLatestReading, true)
        XCTAssertEqual(outbox.capacityDroppedReadings ?? 0, 0)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(outbox).count,
            LibreWatchConnectivityOutbox.maximumEncodedBytes)
    }

    func testOutboxLegacyOversizedDataPrunesDiagnosticsBeforeCommandsOrReadings() throws {
        let now = receivedAt.addingTimeInterval(1_000)
        let counter = LibreWatchOutboxItem.command(.updateUnlockCounter, sessionID: session.id,
            unlockCounter: 42, id: outboxFixtureID(900), createdAt: receivedAt.addingTimeInterval(-2))
        let oversized = LibreWatchOutboxItem.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data(repeating: 0, count: 512 * 1_024), id: outboxFixtureID(901),
            createdAt: receivedAt.addingTimeInterval(-1))
        let newerDiagnostic = LibreWatchOutboxItem.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data("{}".utf8), id: outboxFixtureID(902), createdAt: now)
        let items = [newerDiagnostic, outboxReading(index: 1), oversized, outboxReading(index: 0), counter]
        let legacy = try JSONSerialization.data(withJSONObject: [
            "items": try JSONSerialization.jsonObject(with: JSONEncoder().encode(items))
        ])
        var outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: legacy)
        XCTAssertLessThan(outbox.items.count, LibreWatchConnectivityOutbox.maximumItems)
        XCTAssertGreaterThan(try JSONEncoder().encode(outbox).count,
            LibreWatchConnectivityOutbox.maximumEncodedBytes)
        XCTAssertNil(outbox.didPrioritizeLatestReading)
        outbox.prune(at: now)
        // Byte pressure uses the same newest-diagnostic-first retention priority as count pressure.
        XCTAssertEqual(outbox.items.map(\.id), [counter.id, outboxFixtureID(0), outboxFixtureID(1)])
        XCTAssertEqual(outbox.capacityDroppedDiagnostics, 2)
        XCTAssertEqual(outbox.capacityDroppedCommands ?? 0, 0)
        XCTAssertEqual(outbox.capacityDroppedReadings ?? 0, 0)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(outbox).count,
            LibreWatchConnectivityOutbox.maximumEncodedBytes)
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: JSONEncoder().encode(outbox)), outbox)
    }

    private func outboxFixtureID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "A0000000-0000-0000-0000-%012d", index))!
    }

    private func outboxReading(index: Int, at date: Date? = nil) -> LibreWatchOutboxItem {
        .reading(payload(
            id: outboxFixtureID(index), raw: 800, previousRaw: 790,
            domain: .xDripRawGlucose, sensorTime: UInt16(1_000 + index),
            at: date ?? receivedAt.addingTimeInterval(Double(index))
        ))
    }

    func testOutboxSendAttemptRejectsBusyBeginAndStaleSamePayloadCallbacks() throws {
        let payloadID = outboxFixtureID(0)
        var gate = LibreWatchConnectivitySendAttemptGate()
        let attemptA = try XCTUnwrap(gate.begin(payloadID: payloadID, token: outboxFixtureID(1)))
        XCTAssertFalse(gate.isIdle)
        XCTAssertNil(gate.begin(payloadID: outboxFixtureID(10), token: outboxFixtureID(2)))
        XCTAssertTrue(gate.finish(attemptA))
        let attemptB = try XCTUnwrap(gate.begin(payloadID: payloadID, token: outboxFixtureID(3)))
        XCTAssertFalse(gate.matches(attemptA), "A delayed reply/error from attempt A is not attempt B")
        XCTAssertFalse(gate.finish(attemptA))
        XCTAssertTrue(gate.matches(attemptB))
        XCTAssertFalse(gate.finish(.init(payloadID: outboxFixtureID(10), token: attemptB.token)))
        XCTAssertTrue(gate.finish(attemptB))
        XCTAssertTrue(gate.isIdle)
    }

    func testOutboxSendAttemptInvalidationRejectsEveryOldSessionCallback() throws {
        var gate = LibreWatchConnectivitySendAttemptGate()
        let old = try XCTUnwrap(gate.begin(payloadID: outboxFixtureID(0), token: outboxFixtureID(1)))
        gate.invalidate()
        XCTAssertFalse(gate.matches(old))
        XCTAssertFalse(gate.finish(old))
        let current = try XCTUnwrap(gate.begin(payloadID: old.payloadID, token: outboxFixtureID(2)))
        XCTAssertFalse(gate.finish(old))
        XCTAssertEqual(gate.activeAttempt, current)
    }

    func testOutboxDurableReceiptReleasesOnlyMatchingActivePayloadAndRevokesItsCallback() throws {
        var outbox = LibreWatchConnectivityOutbox()
        let first = outboxReading(index: 0)
        let second = outboxReading(index: 1)
        outbox.enqueue(first, now: receivedAt.addingTimeInterval(1))
        outbox.enqueue(second, now: receivedAt.addingTimeInterval(1))
        var gate = LibreWatchConnectivitySendAttemptGate()
        let attempt = try XCTUnwrap(gate.begin(payloadID: second.id, token: outboxFixtureID(9)))

        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(first,
            success: true, outcome: .historicalInserted, durableReceipt: true))
        outbox.remove(id: first.id)
        if let active = gate.activeAttempt, active.payloadID == first.id { gate.finish(active) }
        XCTAssertEqual(gate.activeAttempt, attempt, "A receipt for another payload cannot release this attempt")

        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(second,
            success: true, outcome: .liveAccepted, durableReceipt: false))
        XCTAssertEqual(outbox.next?.id, second.id)
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(second,
            success: true, outcome: .liveAccepted, durableReceipt: true))
        outbox.remove(id: second.id)
        if let active = gate.activeAttempt, active.payloadID == second.id { gate.finish(active) }
        XCTAssertTrue(gate.isIdle)
        XCTAssertFalse(gate.matches(attempt), "The later interactive callback is revoked by the durable receipt")
        XCTAssertFalse(gate.finish(attempt))
        XCTAssertTrue(outbox.items.isEmpty)
    }

    func testOutboxPrunesStrictlyAfterSixHoursAndRetainsOnlyActiveSession() {
        let active = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            at: receivedAt
        )
        let otherSessionID = UUID(uuidString: "90000000-0000-0000-0000-000000000009")!
        let other = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_235,
            at: receivedAt.addingTimeInterval(1),
            sessionID: otherSessionID
        )
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(.reading(active), now: receivedAt.addingTimeInterval(1))
        outbox.enqueue(.reading(other), now: receivedAt.addingTimeInterval(1))

        XCTAssertEqual(LibreWatchReadingAcceptancePolicy.maximumTransportAge, 3 * 60)
        XCTAssertTrue(active.isCurrent(at: receivedAt.addingTimeInterval(3 * 60)))
        XCTAssertFalse(active.isCurrent(at: receivedAt.addingTimeInterval(3 * 60 + 0.001)))
        XCTAssertEqual(LibreWatchConnectivityOutbox.maximumAge, 6 * 60 * 60)
        outbox.prune(at: receivedAt.addingTimeInterval(LibreWatchConnectivityOutbox.maximumAge))
        XCTAssertEqual(Set(outbox.items.map(\.id)), Set([active.id, other.id]))
        outbox.retain(sessionID: session.id)
        XCTAssertEqual(outbox.items.map(\.id), [active.id])

        outbox.prune(at: receivedAt.addingTimeInterval(
            LibreWatchConnectivityOutbox.maximumAge + 0.001
        ))
        XCTAssertTrue(outbox.items.isEmpty)
    }

    func testReadingAcceptanceRejectsDuplicateStaleAndOutOfOrderPayloads() {
        let firstID = UUID()
        let first = payload(
            id: firstID,
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: receivedAt
        )
        var acceptance = LibreWatchReadingAcceptancePolicy()

        XCTAssertTrue(acceptance.accept(first, for: session.id, now: receivedAt.addingTimeInterval(1)))
        XCTAssertFalse(acceptance.accept(first, for: session.id, now: receivedAt.addingTimeInterval(2)))

        let lowerSensorTime = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 999,
            at: receivedAt.addingTimeInterval(60)
        )
        XCTAssertFalse(acceptance.accept(
            lowerSensorTime,
            for: session.id,
            now: receivedAt.addingTimeInterval(61)
        ))

        let olderTimestamp = payload(
            raw: 820,
            previousRaw: 810,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: receivedAt
        )
        XCTAssertFalse(acceptance.accept(
            olderTimestamp,
            for: session.id,
            now: receivedAt.addingTimeInterval(62)
        ))

        let staleTransport = payload(
            raw: 830,
            previousRaw: 820,
            domain: .xDripRawGlucose,
            sensorTime: 1_002,
            at: receivedAt.addingTimeInterval(120)
        )
        XCTAssertFalse(acceptance.accept(
            staleTransport,
            for: session.id,
            now: receivedAt.addingTimeInterval(301)
        ))
    }

    func testLiveTransportKeepsThreeMinuteBoundary() {
        let now = receivedAt.addingTimeInterval(600)
        let exactBoundary = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-LibreWatchReadingAcceptancePolicy.maximumTransportAge)
        )
        let pastBoundary = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: now.addingTimeInterval(-LibreWatchReadingAcceptancePolicy.maximumTransportAge - 0.001)
        )
        var exactAcceptance = LibreWatchReadingAcceptancePolicy()
        var staleAcceptance = LibreWatchReadingAcceptancePolicy()

        XCTAssertTrue(exactAcceptance.accept(exactBoundary, for: session.id, now: now))
        XCTAssertFalse(staleAcceptance.accept(pastBoundary, for: session.id, now: now))
    }

    func testQueuedHistoryUsesReceiverTransportAndSixHourBoundary() {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        // Keep both age-boundary fixtures after the unchanged session start.
        let now = receivedAt.addingTimeInterval(LibreWatchHistoryPolicy.maximumAge + 400)
        XCTAssertEqual(LibreWatchHistoryPolicy.maximumAge, 6 * 60 * 60)
        let exactBoundary = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-LibreWatchHistoryPolicy.maximumAge)
        )
        let pastBoundary = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: now.addingTimeInterval(-LibreWatchHistoryPolicy.maximumAge - 0.001)
        )
        let future = payload(
            raw: 820,
            previousRaw: 810,
            domain: .xDripRawGlucose,
            sensorTime: 1_002,
            at: now.addingTimeInterval(1)
        )

        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: exactBoundary,
            transport: .queuedUserInfo,
            session: session,
            calibration: snapshot,
            ownership: .watch,
            now: now
        ))
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: exactBoundary,
            transport: .interactiveMessage,
            session: session,
            calibration: snapshot,
            ownership: .watch,
            now: now
        ), .invalidPayload)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: pastBoundary,
            transport: .queuedUserInfo,
            session: session,
            calibration: snapshot,
            ownership: .watch,
            now: now
        ), .tooOld)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: future,
            transport: .queuedUserInfo,
            session: session,
            calibration: snapshot,
            ownership: .watch,
            now: now
        ), .tooOld)
    }

    func testFreshQueuedFallbackUsesLiveRouteBeforeHistoricalBackfill() {
        XCTAssertEqual(
            LibreWatchQueuedReadingRoutingPolicy.route(
                transportAge: LibreWatchReadingAcceptancePolicy.maximumTransportAge,
                ownership: .watch
            ),
            .attemptLiveAcceptance
        )
        XCTAssertEqual(
            LibreWatchQueuedReadingRoutingPolicy.route(
                transportAge: LibreWatchReadingAcceptancePolicy.maximumTransportAge + 0.001,
                ownership: .watch
            ),
            .historicalBackfill
        )
        XCTAssertEqual(
            LibreWatchQueuedReadingRoutingPolicy.route(transportAge: 30, ownership: .iphone),
            .historicalBackfill
        )
    }

    func testFourHundredSecondQueuedReadingRemainsHistoricalWithSixHourRetention() {
        let now = receivedAt.addingTimeInterval(600)
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let reading = payload(raw: 800, previousRaw: 790, domain: .xDripRawGlucose,
            sensorTime: 1_000, at: now.addingTimeInterval(-400))
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertTrue(outbox.enqueue(.reading(reading), now: now))
        XCTAssertEqual(outbox.items.map(\.id), [reading.id])
        XCTAssertEqual(LibreWatchQueuedReadingRoutingPolicy.route(
            transportAge: now.timeIntervalSince(reading.receivedAt), ownership: .watch), .historicalBackfill)

        var liveAcceptance = LibreWatchReadingAcceptancePolicy()
        XCTAssertFalse(liveAcceptance.accept(reading, for: session.id, now: now))
        XCTAssertNil(liveAcceptance.lastReceivedAt)
        XCTAssertNil(liveAcceptance.lastSensorTimeInMinutes)
        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: reading, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .watch, now: now))
        let historical = LibreWatchGlucoseProcessingMode.historicalBackfill
        XCTAssertFalse(historical.permitsCurrentValueAndLiveSideEffects)
        XCTAssertFalse(historical.routing.updatesCurrentValue)
        XCTAssertFalse(historical.routing.resetsMissedReadingState)
        XCTAssertFalse(historical.routing.triggersAlerts)
        XCTAssertFalse(historical.routing.exportsToIntegrations)
    }

    func testSixtySecondQueuedReadingStillUsesLiveAcceptanceWithSixHourRetention() {
        let now = receivedAt.addingTimeInterval(600)
        let reading = payload(raw: 800, previousRaw: 790, domain: .xDripRawGlucose,
            sensorTime: 1_000, at: now.addingTimeInterval(-60))
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertTrue(outbox.enqueue(.reading(reading), now: now))
        XCTAssertEqual(outbox.items.map(\.id), [reading.id])
        XCTAssertEqual(LibreWatchReadingAcceptancePolicy.maximumTransportAge, 3 * 60)
        XCTAssertEqual(LibreWatchQueuedReadingRoutingPolicy.route(
            transportAge: now.timeIntervalSince(reading.receivedAt), ownership: .watch), .attemptLiveAcceptance)

        var liveAcceptance = LibreWatchReadingAcceptancePolicy()
        XCTAssertTrue(liveAcceptance.accept(reading, for: session.id, now: now))
        XCTAssertEqual(liveAcceptance.lastReceivedAt, reading.receivedAt)
        XCTAssertEqual(liveAcceptance.lastSensorTimeInMinutes, reading.sensorTimeInMinutes)
        XCTAssertTrue(LibreWatchGlucoseProcessingMode.live.permitsCurrentValueAndLiveSideEffects)
    }

    func testReleaseReceiptAllowsOnlyPreCutoffQueuedHistoryAcrossPhoneReturn() throws {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let cutoff = receivedAt.addingTimeInterval(600)
        var receipt = try XCTUnwrap(LibreWatchReleaseReceipt(
            session: session,
            calibration: snapshot,
            cutoff: cutoff,
            now: cutoff
        ))
        let before = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: cutoff.addingTimeInterval(-60)
        )
        let after = payload(
            raw: 810,
            previousRaw: 800,
            domain: .xDripRawGlucose,
            sensorTime: 1_001,
            at: cutoff.addingTimeInterval(1)
        )

        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: before, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .releasingToPhone,
            receipt: receipt, now: cutoff.addingTimeInterval(10)
        ))
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: before, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone,
            receipt: receipt, now: cutoff.addingTimeInterval(10)
        ), .missingReceipt)

        receipt.complete()
        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: before, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone,
            receipt: receipt, now: cutoff.addingTimeInterval(10)
        ))
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: after, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone,
            receipt: receipt, now: cutoff.addingTimeInterval(10)
        ), .afterCutoff)
    }

    func testReleaseReceiptIsPersistedAndCannotCrossSessionOrCalibration() throws {
        let defaults = isolatedDefaults()
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let cutoff = receivedAt.addingTimeInterval(600)
        var receipt = try XCTUnwrap(LibreWatchReleaseReceipt(
            session: session,
            calibration: snapshot,
            cutoff: cutoff,
            now: cutoff
        ))
        receipt.complete()
        LibreWatchSessionStore.saveSession(session, defaults: defaults)
        LibreWatchSessionStore.saveReleaseReceipt(receipt, defaults: defaults)
        XCTAssertEqual(LibreWatchSessionStore.loadReleaseReceipt(defaults: defaults), receipt)

        let changedCalibration = calibration(type: .fixedSlope, slope: 1.1, intercept: 0)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: payload(
                raw: 800,
                previousRaw: 790,
                domain: .xDripRawGlucose,
                sensorTime: 1_000,
                at: cutoff.addingTimeInterval(-60)
            ),
            transport: .queuedUserInfo,
            session: session,
            calibration: changedCalibration,
            ownership: .iphone,
            receipt: receipt,
            now: cutoff.addingTimeInterval(10)
        ), .missingReceipt)

        let replacementSession = LibreWatchDirectSession(
            sensorUID: session.sensorUID,
            patchInfo: session.patchInfo,
            sensorSerialNumber: session.sensorSerialNumber,
            sensorTypeRawValue: session.sensorTypeRawValue,
            expectedPeripheralName: session.expectedPeripheralName,
            unlockCode: session.unlockCode,
            unlockCount: session.unlockCount,
            algorithmParameters: session.algorithmParameters
        )
        LibreWatchSessionStore.saveSession(replacementSession, defaults: defaults)
        XCTAssertNil(LibreWatchSessionStore.loadReleaseReceipt(defaults: defaults))
    }

    func testFailedReleaseClearsReceiptAndRestoresConservativeWatchOwner() throws {
        let defaults = isolatedDefaults()
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let cutoff = receivedAt.addingTimeInterval(600)
        let receipt = try XCTUnwrap(LibreWatchReleaseReceipt(
            session: session,
            calibration: snapshot,
            cutoff: cutoff,
            now: cutoff
        ))
        LibreWatchSessionStore.saveSession(session, defaults: defaults)
        LibreWatchSessionStore.saveReleaseReceipt(receipt, defaults: defaults)
        LibreWatchSessionStore.saveOwnership(.releasingToPhone, defaults: defaults)

        // Mirrors the failed returnSensorToPhone branch: never enable iPhone when
        // the physical release was not completed.
        LibreWatchSessionStore.clearReleaseReceipt(defaults: defaults)
        LibreWatchSessionStore.saveOwnership(.watch, defaults: defaults)

        XCTAssertNil(LibreWatchSessionStore.loadReleaseReceipt(defaults: defaults))
        let startup = LibreWatchPhoneStartupDecision.resolve(
            persistedOwnership: LibreWatchSessionStore.loadOwnership(defaults: defaults),
            persistedSession: LibreWatchSessionStore.loadSession(defaults: defaults),
            activeSensorUID: session.sensorUID,
            activePatchInfo: session.patchInfo
        )
        XCTAssertTrue(startup.phoneConnectionIsBlocked)
        XCTAssertEqual(startup.ownership, .watch)
    }

    func testExpiredReceiptCannotAuthorizeQueuedHistoryAfterReturn() throws {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let cutoff = receivedAt.addingTimeInterval(600)
        var receipt = try XCTUnwrap(LibreWatchReleaseReceipt(
            session: session,
            calibration: snapshot,
            cutoff: cutoff,
            now: cutoff
        ))
        receipt.complete()
        let reading = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: cutoff.addingTimeInterval(-60)
        )
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: reading,
            transport: .queuedUserInfo,
            session: session,
            calibration: snapshot,
            ownership: .iphone,
            receipt: receipt,
            now: receipt.expiresAt.addingTimeInterval(0.001)
        ), .tooOld)
    }

    func testReleaseReceiptExpiresStrictlyAtSixHoursWhileReadingAgeBoundaryIsInclusive() throws {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let cutoff = receivedAt.addingTimeInterval(600)
        var receipt = try XCTUnwrap(LibreWatchReleaseReceipt(
            session: session, calibration: snapshot, cutoff: cutoff, now: cutoff))
        receipt.complete()
        XCTAssertEqual(receipt.expiresAt, cutoff.addingTimeInterval(6 * 60 * 60))
        // A reading exactly at cutoff stays age-valid at expiry, isolating the receipt guard.
        let reading = payload(raw: 800, previousRaw: 790, domain: .xDripRawGlucose,
            sensorTime: 1_000, at: cutoff)

        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: reading, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone, receipt: receipt,
            now: receipt.expiresAt.addingTimeInterval(-0.001)))
        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: reading, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .watch, now: receipt.expiresAt))
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: reading, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone, receipt: receipt,
            now: receipt.expiresAt), .missingReceipt)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: reading, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone, receipt: receipt,
            now: receipt.expiresAt.addingTimeInterval(0.001)), .tooOld)
    }

    func testReleaseReceiptCreationKeepsStrictSixHourCutoffBoundary() throws {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let cutoff = receivedAt.addingTimeInterval(600)
        let expiresAt = cutoff.addingTimeInterval(LibreWatchHistoryPolicy.maximumAge)
        let receipt = try XCTUnwrap(LibreWatchReleaseReceipt(
            session: session, calibration: snapshot, cutoff: cutoff,
            now: expiresAt.addingTimeInterval(-0.001)))
        XCTAssertEqual(receipt.expiresAt, expiresAt)
        XCTAssertNil(LibreWatchReleaseReceipt(
            session: session, calibration: snapshot, cutoff: cutoff, now: expiresAt))
        XCTAssertNil(LibreWatchReleaseReceipt(
            session: session, calibration: snapshot, cutoff: cutoff,
            now: expiresAt.addingTimeInterval(0.001)))
    }

    @MainActor
    func testBackfillUsesPersistentPayloadIdentityAndPreservesPhoneCollision() async throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let sensor = Sensor(startDate: session.createdAt, nsManagedObjectContext: context)
        let reading = payload(
            raw: 847,
            previousRaw: 830,
            domain: .factoryNativeMGDL,
            sensorTime: 1_234,
            at: receivedAt
        )
        let phone = BgReading(
            timeStamp: receivedAt,
            sensor: sensor,
            calibration: nil,
            rawData: 120,
            deviceName: nil,
            nsManagedObjectContext: context
        )
        phone.calculatedValue = 120
        phone.id = reading.id.uuidString
        XCTAssertTrue(stack.saveChanges())

        let sensorID = sensor.id
        await stack.privateManagedObjectContext.perform {}
        context.reset()
        let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", reading.id.uuidString)
        let stored = try XCTUnwrap(context.fetch(request).first)

        XCTAssertFalse(stored.objectID.isTemporaryID)
        XCTAssertTrue(LibreWatchHistoryPolicy.collides(
            payloadID: reading.id.uuidString,
            measuredAt: receivedAt.addingTimeInterval(-600),
            sensorID: sensorID,
            existingID: stored.id,
            existingAt: stored.timeStamp,
            existingSensorID: stored.sensor?.id
        ))
        XCTAssertTrue(LibreWatchHistoryPolicy.collides(
            payloadID: UUID().uuidString,
            measuredAt: receivedAt.addingTimeInterval(5),
            sensorID: sensorID,
            existingID: stored.id,
            existingAt: stored.timeStamp,
            existingSensorID: stored.sensor?.id
        ))
        XCTAssertFalse(LibreWatchHistoryPolicy.collides(
            payloadID: reading.id.uuidString,
            measuredAt: receivedAt,
            sensorID: "another-sensor",
            existingID: stored.id,
            existingAt: stored.timeStamp,
            existingSensorID: stored.sensor?.id
        ))
        XCTAssertEqual(stored.calculatedValue, 120)
        XCTAssertEqual(try context.count(for: BgReading.fetchRequest()), 1)
    }

    @MainActor
    func testHistoricalTimeCollisionIgnoresInvalidDifferentPayloadButPreservesExactIdentity() throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let sensor = Sensor(startDate: session.createdAt, nsManagedObjectContext: context)
        let invalid = BgReading(
            timeStamp: receivedAt,
            sensor: sensor,
            calibration: nil,
            rawData: 100,
            deviceName: nil,
            nsManagedObjectContext: context
        )
        invalid.calculatedValue = 0
        invalid.id = UUID().uuidString
        let incomingID = UUID().uuidString

        XCTAssertFalse(invalid.isValidForDownstream)
        XCTAssertFalse(LibreWatchHistoryPolicy.collides(
            payloadID: incomingID,
            measuredAt: receivedAt,
            sensorID: sensor.id,
            existingID: invalid.id,
            existingAt: invalid.timeStamp,
            existingSensorID: invalid.sensor?.id,
            existingIsValid: invalid.isValidForDownstream
        ))
        XCTAssertTrue(LibreWatchHistoryPolicy.collides(
            payloadID: invalid.id,
            measuredAt: receivedAt.addingTimeInterval(-600),
            sensorID: sensor.id,
            existingID: invalid.id,
            existingAt: invalid.timeStamp,
            existingSensorID: invalid.sensor?.id,
            existingIsValid: invalid.isValidForDownstream
        ))
        XCTAssertEqual(
            LibreWatchStoredReadingPolicy.outcome(
                isValid: invalid.isValidForDownstream,
                calculatedValue: invalid.calculatedValue
            ),
            .historyNotInserted
        )

        invalid.calculatedValue = 100
        invalid.ageAdjustedRawValue = 100
        XCTAssertTrue(invalid.isValidForDownstream)
        XCTAssertTrue(LibreWatchHistoryPolicy.collides(
            payloadID: incomingID,
            measuredAt: receivedAt,
            sensorID: sensor.id,
            existingID: invalid.id,
            existingAt: invalid.timeStamp,
            existingSensorID: invalid.sensor?.id,
            existingIsValid: invalid.isValidForDownstream
        ))
    }

    @MainActor
    func testHistoricalCalibrationDoesNotRefineCalibrationOrChangeCurrentValueAndTrend() throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let sensor = Sensor(startDate: session.createdAt, nsManagedObjectContext: context)
        let calibration = Calibration(
            timeStamp: receivedAt.addingTimeInterval(-600),
            sensor: sensor,
            bg: 100,
            rawValue: 100,
            adjustedRawValue: 100,
            sensorConfidence: 1,
            rawTimeStamp: receivedAt.addingTimeInterval(-600),
            slope: 1.1,
            intercept: 4,
            distanceFromEstimate: 0,
            estimateRawAtTimeOfCalibration: 100,
            slopeConfidence: 1,
            deviceName: nil,
            nsManagedObjectContext: context
        )
        let current = BgReading(
            timeStamp: receivedAt,
            sensor: sensor,
            calibration: calibration,
            rawData: 100,
            deviceName: nil,
            nsManagedObjectContext: context
        )
        current.calculatedValue = 114
        current.calculatedValueSlope = 0.02
        current.calibrationFlag = true

        let calibrators: [Calibrator] = [Libre1Calibrator(), Libre1NonFixedSlopeCalibrator()]
        for calibrator in calibrators {
            var previous = [current]
            var calibrations = [calibration]
            let reading = calibrator.createHistoricalBgReading(
                rawData: 847 * ConstantsBloodGlucose.libreMultiplier,
                timeStamp: receivedAt.addingTimeInterval(-300),
                sensor: sensor,
                last3Readings: &previous,
                lastCalibrationsForActiveSensorInLastXDays: &calibrations,
                firstCalibration: calibration,
                lastCalibration: calibration,
                deviceName: nil,
                nsManagedObjectContext: context
            )
            XCTAssertEqual(
                reading.calculatedValue,
                iphoneCalibratedValue(
                    input: 847 * ConstantsBloodGlucose.libreMultiplier,
                    slope: 1.1,
                    intercept: 4,
                    divider: 1_000
                ),
                accuracy: 0.000_001
            )
            XCTAssertEqual(calibration.slope, 1.1)
            XCTAssertEqual(calibration.intercept, 4)
            XCTAssertEqual(calibration.estimateRawAtTimeOfCalibration, 100)
            XCTAssertEqual(current.calculatedValue, 114)
            XCTAssertEqual(current.calculatedValueSlope, 0.02)
        }
    }

    func testHistoricalOutOfOrderEligibilityDoesNotMoveLiveWatermark() {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let now = receivedAt.addingTimeInterval(3_600)
        let live = payload(
            raw: 900,
            previousRaw: 890,
            domain: .xDripRawGlucose,
            sensorTime: 2_000,
            at: now
        )
        let historicalNewer = payload(
            raw: 850,
            previousRaw: 840,
            domain: .xDripRawGlucose,
            sensorTime: 1_500,
            at: now.addingTimeInterval(-600)
        )
        let historicalOlder = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-1_800)
        )
        var liveAcceptance = LibreWatchReadingAcceptancePolicy()
        XCTAssertTrue(liveAcceptance.accept(live, for: session.id, now: now))

        for reading in [historicalNewer, historicalOlder] {
            XCTAssertNil(LibreWatchHistoryPolicy.rejection(
                reading: reading,
                transport: .queuedUserInfo,
                session: session,
                calibration: snapshot,
                ownership: .watch,
                now: now
            ))
        }
        XCTAssertEqual(liveAcceptance.lastSensorTimeInMinutes, live.sensorTimeInMinutes)
        XCTAssertEqual(liveAcceptance.lastReceivedAt, live.receivedAt)
        XCTAssertTrue(liveAcceptance.accept(
            payload(
                raw: 910,
                previousRaw: 900,
                domain: .xDripRawGlucose,
                sensorTime: 2_001,
                at: now.addingTimeInterval(60)
            ),
            for: session.id,
            now: now.addingTimeInterval(60)
        ))
    }

    func testQueuedHistoryRejectsOwnershipSessionCalibrationAndValueMismatches() {
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)
        let now = receivedAt.addingTimeInterval(600)
        let valid = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-300)
        )
        let wrongSession = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-300),
            sessionID: UUID()
        )
        let wrongRevision = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-300),
            revision: snapshot.revision - 1
        )
        let invalidValue = payload(
            native: 0,
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-300)
        )
        let zeroID = payload(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: now.addingTimeInterval(-300)
        )
        let beforeSession = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: session.createdAt.addingTimeInterval(-1)
        )
        let zeroSensorTime = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 0,
            at: now.addingTimeInterval(-300)
        )

        XCTAssertNil(LibreWatchHistoryPolicy.rejection(
            reading: valid, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .watch, now: now
        ))
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: valid, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .iphone, now: now
        ), .missingReceipt)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: wrongSession, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .watch, now: now
        ), .wrongSession)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: wrongRevision, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .watch, now: now
        ), .wrongCalibration)
        XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
            reading: invalidValue, transport: .queuedUserInfo, session: session,
            calibration: snapshot, ownership: .watch, now: now
        ), .invalidPayload)
        for invalid in [zeroID, beforeSession, zeroSensorTime] {
            XCTAssertEqual(LibreWatchHistoryPolicy.rejection(
                reading: invalid, transport: .queuedUserInfo, session: session,
                calibration: snapshot, ownership: .watch, now: now
            ), .invalidPayload)
        }
    }

    func testReadingAcceptanceAllowsFreshLowThenNextNormalReading() throws {
        let snapshot = calibration(type: .factoryCalibrated, slope: 1, intercept: 0)
        let low = payload(
            native: 38,
            previousNative: 45,
            raw: 1,
            previousRaw: 2,
            domain: .factoryNativeMGDL,
            sensorTime: 1_000,
            at: receivedAt
        )
        let normal = payload(
            native: 90,
            previousNative: 85,
            raw: 900,
            previousRaw: 850,
            domain: .factoryNativeMGDL,
            sensorTime: 1_001,
            at: receivedAt.addingTimeInterval(60)
        )
        var acceptance = LibreWatchReadingAcceptancePolicy()

        XCTAssertEqual(try XCTUnwrap(snapshot.displayedGlucose(for: low)), 38)
        XCTAssertTrue(acceptance.accept(low, for: session.id, now: receivedAt.addingTimeInterval(1)))
        XCTAssertTrue(acceptance.accept(
            normal,
            for: session.id,
            now: receivedAt.addingTimeInterval(61)
        ))
        XCTAssertGreaterThan(try XCTUnwrap(snapshot.displayedGlucose(for: normal)), 38)
    }

    func testInternalCalibrationMarkerIsNotAClinicalLowButCompletedThirtyNineIsValid() {
        XCTAssertEqual(
            BgReadingDownstreamPolicy.validity(
                calculatedValue: 92,
                rawData: 92,
                ageAdjustedRawValue: 0,
                finalValue: 92,
                calibrationUsesErrorSentinel: false
            ),
            .valid
        )
        XCTAssertEqual(
            BgReadingDownstreamPolicy.validity(
                calculatedValue: 38,
                rawData: 0.12,
                ageAdjustedRawValue: 0.12,
                finalValue: 38,
                calibrationUsesErrorSentinel: true
            ),
            .internalCalibrationError
        )
        XCTAssertEqual(
            BgReadingDownstreamPolicy.validity(
                calculatedValue: 39,
                rawData: 11.7,
                ageAdjustedRawValue: 11.7,
                finalValue: 39,
                calibrationUsesErrorSentinel: true
            ),
            .valid
        )
        XCTAssertEqual(
            BgReadingDownstreamPolicy.validity(
                calculatedValue: 95,
                rawData: 95,
                ageAdjustedRawValue: 0,
                finalValue: 95,
                calibrationUsesErrorSentinel: false
            ),
            .valid
        )
    }

    func testFreshNativeThirtyEightRemainsAValidPhysiologicalLow() {
        XCTAssertEqual(
            BgReadingDownstreamPolicy.validity(
                calculatedValue: 38,
                rawData: 38,
                ageAdjustedRawValue: 0,
                finalValue: 38,
                calibrationUsesErrorSentinel: false
            ),
            .valid
        )
    }

    func testTwoUncalibratedRawReadingsRequestInitialCalibrationExactlyOnce() {
        var gate = InitialCalibrationRequestGate()

        XCTAssertFalse(gate.shouldRequest(
            for: "sensor-a",
            newRawReadingStored: false,
            validRawReadingCount: 2,
            initialCalibrationIsRequired: true
        ))
        XCTAssertFalse(gate.shouldRequest(
            for: "sensor-a",
            newRawReadingStored: true,
            validRawReadingCount: 1,
            initialCalibrationIsRequired: true
        ))
        XCTAssertTrue(gate.shouldRequest(
            for: "sensor-a",
            newRawReadingStored: true,
            validRawReadingCount: 2,
            initialCalibrationIsRequired: true
        ))
        XCTAssertFalse(gate.shouldRequest(
            for: "sensor-a",
            newRawReadingStored: true,
            validRawReadingCount: 3,
            initialCalibrationIsRequired: true
        ))
        XCTAssertEqual(gate.requestedSensorID, "sensor-a")
    }

    func testUncalibratedRawReadingsRemainUnavailableToDownstreamConsumers() {
        let readings = [
            (rawValue: 82.0, calculatedValue: 0.0),
            (rawValue: 84.0, calculatedValue: 0.0)
        ]
        var gate = InitialCalibrationRequestGate()

        XCTAssertTrue(gate.shouldRequest(
            for: "sensor-a",
            newRawReadingStored: true,
            validRawReadingCount: readings.count,
            initialCalibrationIsRequired: true
        ))

        let downstreamReadings = readings.filter {
            BgReadingDownstreamPolicy.validity(
                calculatedValue: $0.calculatedValue,
                rawData: $0.rawValue,
                ageAdjustedRawValue: $0.rawValue,
                finalValue: $0.calculatedValue,
                calibrationUsesErrorSentinel: true
            ) == .valid
        }

        XCTAssertTrue(downstreamReadings.isEmpty)
    }

    func testCompletedReadingResumesDownstreamAfterInitialCalibration() {
        var gate = InitialCalibrationRequestGate()
        let completed = (rawValue: 84.0, calculatedValue: 91.0)

        XCTAssertFalse(gate.shouldRequest(
            for: "sensor-a",
            newRawReadingStored: true,
            validRawReadingCount: 2,
            initialCalibrationIsRequired: false
        ))
        XCTAssertEqual(
            BgReadingDownstreamPolicy.validity(
                calculatedValue: completed.calculatedValue,
                rawData: completed.rawValue,
                ageAdjustedRawValue: completed.rawValue,
                finalValue: completed.calculatedValue,
                calibrationUsesErrorSentinel: true
            ),
            .valid
        )
    }

    func testWatchRejectsFailedXDripCalculationInsteadOfDisplayingFalseLow() {
        let failed = payload(
            native: 84,
            previousNative: 83,
            raw: 1,
            previousRaw: 1,
            domain: .xDripRawGlucose
        )
        let completedLow = payload(
            native: 84,
            previousNative: 83,
            raw: 100,
            previousRaw: 100,
            domain: .xDripRawGlucose
        )
        let snapshot = calibration(type: .fixedSlope, slope: 1, intercept: 0)

        XCTAssertNil(snapshot.displayedGlucose(for: failed))
        XCTAssertEqual(snapshot.displayedGlucose(for: completedLow), 39)
    }

    func testHealthKitUploadStateSerializesConcurrentStoreRequestsWithoutSkippingFailures() {
        let first = receivedAt
        let second = receivedAt.addingTimeInterval(60)
        var state = HealthKitUploadState(latestStoredTimeStamp: receivedAt.addingTimeInterval(-60))

        XCTAssertTrue(state.begin(timeStamp: first, now: receivedAt))
        XCTAssertFalse(state.begin(timeStamp: second, now: receivedAt))
        XCTAssertFalse(state.beginReplacement(timeStamp: first))
        XCTAssertTrue(state.beginReplacement(timeStamp: second))
        XCTAssertTrue(state.isInFlight(timeStamp: second))
        state.finishReplacement(timeStamp: second)
        XCTAssertEqual(
            state.finish(timeStamp: second, succeeded: true, now: receivedAt),
            .ignored
        )

        let retryAt = receivedAt.addingTimeInterval(30)
        XCTAssertEqual(
            state.finish(timeStamp: first, succeeded: false, now: receivedAt),
            .retry(retryAt)
        )
        XCTAssertEqual(state.latestStoredTimeStamp, receivedAt.addingTimeInterval(-60))
        XCTAssertFalse(state.begin(timeStamp: first, now: retryAt.addingTimeInterval(-1)))
        XCTAssertTrue(state.begin(timeStamp: first, now: retryAt))
        XCTAssertEqual(
            state.finish(timeStamp: first, succeeded: true, now: retryAt),
            .stored(first)
        )
        XCTAssertTrue(state.begin(timeStamp: second, now: retryAt))
        XCTAssertEqual(
            state.finish(timeStamp: second, succeeded: true, now: retryAt),
            .stored(second)
        )
        state.synchronizeLatestStoredTimeStamp(first)
        XCTAssertEqual(state.latestStoredTimeStamp, second)
    }

    func testHealthKitBacklogPagesCover2015Through5000Rows() {
        let checkpoint = Date(timeIntervalSince1970: 1_800_000_000)
        for total in [2015, 2016, 2017, 5000] {
            let source = Array(1...total)
            let page: (Int) -> (rows: [Int], scannedCount: Int?) = { offset in
                let raw = Array(source.dropFirst(offset).prefix(256))
                return (raw, raw.count)
            }
            let timestamp: (Int) -> Date = { checkpoint.addingTimeInterval(Double($0) * 360) }
            XCTAssertEqual(HealthKitGlucoseBacklog.countEligible(after: checkpoint,
                frequent: false, pageSize: 256, page: page, time: timestamp), total)

            var stored = [Int]()
            var latest = checkpoint
            while let next = HealthKitGlucoseBacklog.oldestEligible(after: latest,
                frequent: false, pageSize: 256,
                page: { offset in
                    let remaining = source.drop(while: { timestamp($0) <= latest })
                    let raw = Array(remaining.dropFirst(offset).prefix(256))
                    return (raw, raw.count)
                }, time: timestamp) {
                stored.append(next)
                latest = timestamp(next)
            }
            XCTAssertEqual(stored, source)
        }
    }

    func testHealthKitBacklogScansPastEntireFilteredPagesAndKeepsFailedCheckpoint() {
        let checkpoint = Date(timeIntervalSince1970: 1_800_000_000)
        let source = Array(1...600)
        let timestamp: (Int) -> Date = { checkpoint.addingTimeInterval(Double($0) * 360) }
        let page: (Int) -> (rows: [Int], scannedCount: Int?) = { offset in
            let raw = Array(source.dropFirst(offset).prefix(256))
            return (raw.filter { $0 > 300 }, raw.count)
        }
        XCTAssertEqual(HealthKitGlucoseBacklog.oldestEligible(after: checkpoint,
            frequent: false, pageSize: 256, page: page, time: timestamp), 301)
        XCTAssertEqual(HealthKitGlucoseBacklog.countEligible(after: checkpoint,
            frequent: false, pageSize: 256, page: page, time: timestamp), 300)

        var state = HealthKitUploadState(latestStoredTimeStamp: checkpoint)
        let first = timestamp(301)
        XCTAssertTrue(state.begin(timeStamp: first, now: checkpoint))
        XCTAssertEqual(state.finish(timeStamp: first, succeeded: false, now: checkpoint),
            .retry(checkpoint.addingTimeInterval(30)))
        XCTAssertEqual(state.latestStoredTimeStamp, checkpoint)
        state.allowImmediateRetry()
        XCTAssertTrue(state.begin(timeStamp: first, now: checkpoint))
        XCTAssertEqual(state.finish(timeStamp: first, succeeded: true, now: checkpoint), .stored(first))
        XCTAssertEqual(HealthKitGlucoseBacklog.oldestEligible(after: first,
            frequent: false, pageSize: 256,
            page: { offset in
                let raw = Array(source.filter { timestamp($0) > first }.dropFirst(offset).prefix(256))
                return (raw, raw.count)
            }, time: timestamp), 302)
    }

    func testHealthKitStatusRecordsOnlyConfirmedWritesAndTechnicalErrors() throws {
        let suite = "HealthKitExportStatus.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HealthKitExportStatusStore(defaults: defaults)
        XCTAssertNil(store.snapshot(.glucose).lastConfirmedWrite)
        XCTAssertNil(store.snapshot(.glucose).pendingWrites)
        store.setPending(kind: .glucose, writes: 5000)
        store.recordFailure(kind: .glucose, operation: "skrivning",
            error: NSError(domain: "HKErrorDomain", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "private glucose value 123"]))
        XCTAssertNil(store.snapshot(.glucose).lastConfirmedWrite)
        XCTAssertEqual(store.snapshot(.glucose).pendingWrites, 5000)
        XCTAssertEqual(store.snapshot(.glucose).lastErrorDomain, "HKErrorDomain")
        XCTAssertEqual(store.snapshot(.glucose).lastErrorCode, 4)
        XCTAssertFalse(defaults.dictionaryRepresentation().description.contains("private glucose value"))
        store.recordSuccess(kind: .glucose, operation: "skrivning")
        XCTAssertNotNil(store.snapshot(.glucose).lastConfirmedWrite)
        store.setPending(kind: .glucose, writes: 4999, deletes: 2)
        store.invalidatePendingWrites(kind: .glucose)
        XCTAssertNil(store.snapshot(.glucose).pendingWrites,
            "A changed local glucose queue must be unknown until the next full count")
        XCTAssertEqual(store.snapshot(.glucose).pendingDeletes, 2)
        XCTAssertNotNil(store.snapshot(.glucose).lastConfirmedWrite)
        XCTAssertEqual(store.snapshot(.glucose).lastErrorDomain, "HKErrorDomain")
        store.recordSuccess(kind: .insulin, operation: "sletning")
        XCTAssertNil(store.snapshot(.insulin).lastConfirmedWrite)
        store.clearPending(kind: .glucose)
        XCTAssertNil(store.snapshot(.glucose).pendingWrites)
    }

    func testPhoneHealthAuthorizationCoalescesRequestsAndChecksEachWriteType() {
        let fake = FakePhoneHealthAuthorizationStore()
        let center = HealthKitPhoneAuthorizationCenter(store: fake, isAvailable: { true })
        let identifiers = Set(HealthKitExportKind.allCases.map { $0.quantityIdentifier.rawValue })
        let callbacks = expectation(description: "both callers finish")
        callbacks.expectedFulfillmentCount = 2
        center.request { completed, error in
            XCTAssertTrue(completed)
            XCTAssertNil(error)
            callbacks.fulfill()
        }
        center.request { completed, error in
            XCTAssertTrue(completed)
            XCTAssertNil(error)
            callbacks.fulfill()
        }
        DispatchQueue.main.async {
            XCTAssertEqual(fake.requests.count, 1)
            XCTAssertEqual(Set(fake.requests[0].share?.map(\.identifier) ?? []), identifiers)
            XCTAssertEqual(Set(fake.requests[0].read?.map(\.identifier) ?? []), identifiers)
            fake.sharing[HKQuantityTypeIdentifier.bloodGlucose.rawValue] = .sharingAuthorized
            fake.sharing[HKQuantityTypeIdentifier.insulinDelivery.rawValue] = .sharingDenied
            fake.sharing[HKQuantityTypeIdentifier.dietaryCarbohydrates.rawValue] = .notDetermined
            fake.requestCompletions[0](true, nil)
        }
        wait(for: [callbacks], timeout: 2)
        XCTAssertEqual(center.sharingStatus(for: .glucose), .sharingAuthorized)
        XCTAssertEqual(center.sharingStatus(for: .insulin), .sharingDenied)
        XCTAssertEqual(center.sharingStatus(for: .carbohydrates), .notDetermined)

        let status = expectation(description: "request status")
        center.requestStatus { result, error in
            XCTAssertEqual(result, .unnecessary)
            XCTAssertNil(error)
            status.fulfill()
        }
        wait(for: [status], timeout: 2)
        XCTAssertEqual(Set(fake.statusRequests[0].share.map(\.identifier)), identifiers)
        XCTAssertEqual(Set(fake.statusRequests[0].read.map(\.identifier)), identifiers)
    }

    func testPhoneHealthAuthorizationReturnsFailureAndUnavailableToEveryCaller() {
        let fake = FakePhoneHealthAuthorizationStore()
        let center = HealthKitPhoneAuthorizationCenter(store: fake, isAvailable: { true })
        let failed = expectation(description: "both failures")
        failed.expectedFulfillmentCount = 2
        for _ in 0..<2 {
            center.request { completed, error in
                XCTAssertFalse(completed)
                XCTAssertEqual((error as NSError?)?.domain, "HKErrorDomain")
                failed.fulfill()
            }
        }
        DispatchQueue.main.async {
            XCTAssertEqual(fake.requests.count, 1)
            fake.requestCompletions[0](false, NSError(domain: "HKErrorDomain", code: 17))
        }
        wait(for: [failed], timeout: 2)

        let unavailable = HealthKitPhoneAuthorizationCenter(store: fake, isAvailable: { false })
        XCTAssertNil(unavailable.sharingStatus(for: .glucose))
        let unavailableResult = expectation(description: "unavailable result")
        unavailable.request { completed, error in
            XCTAssertFalse(completed)
            XCTAssertEqual((error as NSError?)?.domain, "HealthKitAuthorization")
            unavailableResult.fulfill()
        }
        wait(for: [unavailableResult], timeout: 2)
        XCTAssertEqual(fake.requests.count, 1)
    }

    func testColdLaunchWithMatchingWatchOwnerBlocksPhoneBeforeBluetoothStarts() {
        let decision = LibreWatchPhoneStartupDecision.resolve(
            persistedOwnership: .watch,
            persistedSession: session,
            activeSensorUID: session.sensorUID,
            activePatchInfo: session.patchInfo
        )

        XCTAssertEqual(decision.ownership, .watch)
        XCTAssertTrue(decision.phoneConnectionIsBlocked)
        XCTAssertEqual(decision.session?.id, session.id)
    }

    func testCompletedReturnToIPhoneAllowsNormalPhoneConnection() {
        let decision = LibreWatchPhoneStartupDecision.resolve(
            persistedOwnership: .iphone,
            persistedSession: session,
            activeSensorUID: session.sensorUID,
            activePatchInfo: session.patchInfo
        )

        XCTAssertEqual(decision.ownership, .iphone)
        XCTAssertFalse(decision.phoneConnectionIsBlocked)
    }

    func testInterruptedHandoffsStayWithWatchAndSensorChangeCannotCreateDualOwnership() {
        for interrupted in [
            LibreWatchOwnership.releasingToWatch,
            .releasingToPhone,
            .recovery
        ] {
            let decision = LibreWatchPhoneStartupDecision.resolve(
                persistedOwnership: interrupted,
                persistedSession: session,
                activeSensorUID: session.sensorUID,
                activePatchInfo: session.patchInfo
            )
            XCTAssertEqual(decision.ownership, .watch)
            XCTAssertTrue(decision.phoneConnectionIsBlocked)
        }

        let changedSensor = LibreWatchPhoneStartupDecision.resolve(
            persistedOwnership: .watch,
            persistedSession: session,
            activeSensorUID: Data(repeating: 9, count: 8),
            activePatchInfo: session.patchInfo
        )
        XCTAssertEqual(changedSensor.ownership, .iphone)
        XCTAssertFalse(changedSensor.phoneConnectionIsBlocked)
    }

    func testReadingAcceptanceResetsForNewOwnershipSession() {
        let first = payload(
            raw: 800,
            previousRaw: 790,
            domain: .xDripRawGlucose,
            sensorTime: 1_000,
            at: receivedAt
        )
        var acceptance = LibreWatchReadingAcceptancePolicy()
        XCTAssertTrue(acceptance.accept(first, for: session.id, now: receivedAt.addingTimeInterval(1)))

        acceptance.reset(for: session.id)
        XCTAssertTrue(acceptance.accept(first, for: session.id, now: receivedAt.addingTimeInterval(2)))

        acceptance.reset()
        XCTAssertNil(acceptance.sessionID)
        XCTAssertNil(acceptance.lastSensorTimeInMinutes)
        XCTAssertNil(acceptance.lastReceivedAt)
    }

    func testReturningOwnershipToIPhoneStopsRuntimeAndRecovery() {
        XCTAssertTrue(LibreWatchLifecyclePolicy.shouldStopExtendedRuntime(
            ownership: .releasingToPhone
        ))
        XCTAssertTrue(LibreWatchLifecyclePolicy.shouldStopExtendedRuntime(
            ownership: .iphone
        ))
        XCTAssertFalse(LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationIsActive: true,
            extendedRuntimeIsRunning: true,
            ownership: .iphone
        ))
        XCTAssertFalse(LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(
            ownership: .iphone
        ))
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.disconnectRecoveryAction(
                isDeliberate: false,
                systemIsReconnecting: false,
                ownership: .iphone
            ),
            .noAdditionalWork
        )
        XCTAssertEqual(
            LibreWatchLifecyclePolicy.disconnectRecoveryAction(
                isDeliberate: true,
                systemIsReconnecting: false,
                ownership: .watch
            ),
            .finishDeliberateDisconnect
        )
    }

    private func restorationAction(
        _ restoration: inout LibreWatchRestorationState,
        generation: UUID,
        centralIsPoweredOn: Bool = true,
        peripheralState: LibreWatchObservedPeripheralState = .connected,
        hasService: Bool = true,
        hasWriteCharacteristic: Bool = true,
        hasReceiveCharacteristic: Bool = true,
        receiveIsNotifying: Bool = true,
        connectionPhase: LibreWatchConnectionTiming.Phase? = nil,
        ownership: LibreWatchOwnership = .watch,
        cancellationIsActive: Bool = false
    ) -> LibreWatchRestorationState.Action {
        restoration.nextAction(
            centralIsPoweredOn: centralIsPoweredOn,
            peripheralState: peripheralState,
            hasService: hasService,
            hasWriteCharacteristic: hasWriteCharacteristic,
            hasReceiveCharacteristic: hasReceiveCharacteristic,
            receiveIsNotifying: receiveIsNotifying,
            connectionPhase: connectionPhase,
            currentGeneration: generation,
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            ownership: ownership,
            cancellationIsActive: cancellationIsActive
        )
    }

    private func freshRestorationAction(
        generation: UUID,
        hasService: Bool,
        hasWriteCharacteristic: Bool,
        hasReceiveCharacteristic: Bool,
        receiveIsNotifying: Bool
    ) -> LibreWatchRestorationState.Action {
        var restoration = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: generation
        )
        return restorationAction(
            &restoration,
            generation: generation,
            hasService: hasService,
            hasWriteCharacteristic: hasWriteCharacteristic,
            hasReceiveCharacteristic: hasReceiveCharacteristic,
            receiveIsNotifying: receiveIsNotifying
        )
    }

    private var watchAlgorithmParameters: LibreWatchAlgorithmParameters {
        LibreWatchAlgorithmParameters(
            slopeSlope: 0,
            slopeOffset: 0,
            offsetSlope: 0.1,
            offsetOffset: 0,
            extraSlope: 1,
            extraOffset: 0,
            sensorSerialNumber: "TEST-SENSOR"
        )
    }

    private var phoneAlgorithmParameters: Libre1DerivedAlgorithmParameters {
        Libre1DerivedAlgorithmParameters(
            slope_slope: watchAlgorithmParameters.slopeSlope,
            slope_offset: watchAlgorithmParameters.slopeOffset,
            offset_slope: watchAlgorithmParameters.offsetSlope,
            offset_offset: watchAlgorithmParameters.offsetOffset,
            isValidForFooterWithReverseCRCs: 0,
            extraSlope: watchAlgorithmParameters.extraSlope,
            extraOffset: watchAlgorithmParameters.extraOffset,
            sensorSerialNumber: watchAlgorithmParameters.sensorSerialNumber
        )
    }

    private var session: LibreWatchDirectSession {
        LibreWatchDirectSession(
            id: UUID(uuidString: "A0B1C2D3-E4F5-4678-9123-456789ABCDEF")!,
            createdAt: receivedAt.addingTimeInterval(-3_600),
            sensorUID: Data([1, 2, 3, 4, 5, 6, 7, 8]),
            patchInfo: Data([0, 1, 2, 3, 4, 5]),
            sensorSerialNumber: "TEST-SENSOR",
            sensorTypeRawValue: "7F",
            expectedPeripheralName: "AABBCCDDEEFF",
            unlockCode: 1_000,
            unlockCount: 4,
            algorithmParameters: watchAlgorithmParameters
        )
    }

    private func calibration(
        type: LibreWatchCalibrationType,
        slope: Double,
        intercept: Double,
        revision: UInt64 = 10
    ) -> LibreWatchCalibrationSnapshot {
        LibreWatchCalibrationSnapshot(
            activeSensorID: "active-sensor",
            sensorUID: session.sensorUID,
            sensorSerialNumber: session.sensorSerialNumber,
            watchSessionID: session.id,
            calibrationType: type,
            slope: slope,
            intercept: intercept,
            rawValueDivider: type.usesXDripCalibration ? 1_000 : 1,
            calibratedAt: receivedAt.addingTimeInterval(-600),
            revision: revision
        )
    }

    private func payload(
        version: Int = LibreWatchDirectReadingPayload.currentVersion,
        id: UUID = UUID(),
        native: Double = 84.7,
        previousNative: Double = 82.9,
        raw: UInt16,
        previousRaw: UInt16,
        domain: LibreWatchValueDomain,
        sensorTime: UInt16 = 1_234,
        at timestamp: Date? = nil,
        sessionID: UUID? = nil,
        revision: UInt64 = 10
    ) -> LibreWatchDirectReadingPayload {
        LibreWatchDirectReadingPayload(
            version: version,
            id: id,
            sessionID: sessionID ?? session.id,
            valueDomain: domain,
            nativeGlucoseMGDL: native,
            previousNativeGlucoseMGDL: previousNative,
            rawGlucose: raw,
            previousRawGlucose: previousRaw,
            sensorTimeInMinutes: sensorTime,
            receivedAt: timestamp ?? receivedAt,
            calibrationRevision: revision
        )
    }

    private func iphoneCalibratedValue(
        input: Double,
        slope: Double,
        intercept: Double,
        divider: Double
    ) -> Double {
        let calculated = slope * (input / divider) + intercept
        if calculated < 10 { return 38 }
        return min(400, max(39, calculated))
    }

    private func phoneParsedValue(
        frame: Data,
        parameters: Libre1DerivedAlgorithmParameters?
    ) -> Double {
        clearPhoneLibreParserCache()
        defer { clearPhoneLibreParserCache() }
        return Libre2BLEUtilities.parseBLEData(
            frame,
            libre1DerivedAlgorithmParameters: parameters,
            newestReadingDate: receivedAt
        ).bleGlucose.first!.glucoseLevelRaw
    }

    private func decryptedFrame(currentRaw: Int, previousRaw: Int) -> Data {
        var frame = Data(repeating: 0, count: Libre2WatchDirectConstants.decryptedFrameLength)
        for sampleIndex in 0 ..< 7 {
            let raw = max(1, currentRaw - sampleIndex * (currentRaw - previousRaw))
            setBits(raw, in: &frame, byteOffset: sampleIndex * 4, bitOffset: 0, bitCount: 14)
            setBits(2_000, in: &frame, byteOffset: sampleIndex * 4, bitOffset: 14, bitCount: 12)
        }
        frame[40] = 0xD2
        frame[41] = 0x04
        return frame
    }

    private func setBits(
        _ value: Int,
        in data: inout Data,
        byteOffset: Int,
        bitOffset: Int,
        bitCount: Int
    ) {
        for index in 0 ..< bitCount {
            let absoluteBit = byteOffset * 8 + bitOffset + index
            let byteIndex = absoluteBit / 8
            let bitMask = UInt8(1 << (absoluteBit % 8))
            if (value & (1 << index)) != 0 {
                data[byteIndex] |= bitMask
            } else {
                data[byteIndex] &= ~bitMask
            }
        }
    }

    private func clearPhoneLibreParserCache() {
        UserDefaults.standard.previousRawGlucoseValues = nil
        UserDefaults.standard.previousRawTemperatureValues = nil
        UserDefaults.standard.previousTemperatureAdjustmentValues = nil
    }

    private func isolatedDefaults() -> UserDefaults {
        let suiteName = "LibreWatchValuePipelineTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}

extension LibreWatchValuePipelineTests {
    func testComplicationMissingOrCorruptStorageNeverProducesSampleReadings() throws {
        XCTAssertNil(ComplicationSharedUserDefaultsModel.decodeStoredData(nil))
        XCTAssertNil(ComplicationSharedUserDefaultsModel.decodeStoredData(Data("invalid".utf8)))
        var model = complicationModel()
        model.bgReadingDatesAsDouble = []
        XCTAssertNil(ComplicationSharedUserDefaultsModel.decodeStoredData(try JSONEncoder().encode(model)))
    }

    func testDirectComplicationTimelineExpiresWithoutAnotherWatchUpdate() throws {
        let model = complicationModel()
        let readingDate = try XCTUnwrap(model.latestReadingDate)
        let entries = model.timelineDates(startingAt: readingDate.addingTimeInterval(30))
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(model.readingIsCurrent(at: entries[0]))
        XCTAssertTrue(model.readingIsCurrent(at: readingDate.addingTimeInterval(180)))
        XCTAssertFalse(model.readingIsCurrent(at: entries[1]))
        XCTAssertEqual(entries[1].timeIntervalSince(readingDate), 180.001, accuracy: 0.0001)
        XCTAssertEqual(model.bgReadingValues, [85])
        XCTAssertEqual(model.slopeOrdinal, 4) // Storage is unchanged; the expired presentation hides it.
    }

    func testDirectComplicationExpirySurvivesProcessRestart() throws {
        let model = complicationModel()
        let restarted = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(JSONEncoder().encode(model)))
        let now = try XCTUnwrap(model.latestReadingDate).addingTimeInterval(240)
        XCTAssertEqual(restarted.readingSource, .directLibre)
        XCTAssertEqual(restarted.latestReadingDate, model.latestReadingDate)
        XCTAssertFalse(restarted.readingIsCurrent(at: now))
        XCTAssertEqual(restarted.timelineDates(startingAt: now), [now])
    }

    func testLegacyPhoneComplicationStorageKeepsItsExistingFreshnessWindow() throws {
        var model = complicationModel()
        model.readingSource = nil
        let encoded = try JSONEncoder().encode(model)
        let legacy = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(encoded))
        let readingDate = try XCTUnwrap(legacy.latestReadingDate)
        XCTAssertNil(legacy.readingSource)
        XCTAssertTrue(legacy.readingIsCurrent(at: readingDate.addingTimeInterval(181)))
        XCTAssertFalse(legacy.readingIsCurrent(at: readingDate.addingTimeInterval(1_201)))
    }

    func testComplicationKeepsValidLowAndDoesNotInventDataWhenDisabled() throws {
        var model = complicationModel()
        model.bgReadingValues = [38]
        let decoded = try XCTUnwrap(ComplicationSharedUserDefaultsModel.decodeStoredData(JSONEncoder().encode(model)))
        XCTAssertEqual(decoded.bgReadingValues, [38])
        model.keepAliveIsDisabled = true
        let now = try XCTUnwrap(model.latestReadingDate)
        XCTAssertFalse(model.readingIsCurrent(at: now))
        XCTAssertEqual(model.timelineDates(startingAt: now), [now])
    }

    private func complicationModel() -> ComplicationSharedUserDefaultsModel {
        ComplicationSharedUserDefaultsModel(
            bgReadingValues: [85],
            bgReadingDatesAsDouble: [Date(timeIntervalSince1970: 1_783_000_000).timeIntervalSince1970],
            isMgDl: false,
            slopeOrdinal: 4,
            deltaValueInUserUnit: 0.1,
            urgentLowLimitInMgDl: 60,
            lowLimitInMgDl: 80,
            highLimitInMgDl: 180,
            urgentHighLimitInMgDl: 250,
            keepAliveIsDisabled: false,
            readingSource: .directLibre
        )
    }
}

extension LibreWatchValuePipelineTests {
    private func checkAutomaticWatchTransition(
        from initial: Double, kind: LibreWatchAlarmKind,
        to next: Double, expecting expected: LibreWatchAlarmKind?,
        seconds: TimeInterval = 60, manualPause: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let settings = alarmSettings()
        let lease = alarmDelegation(settings)
        let id = UUID()
        let deadline = receivedAt.addingTimeInterval(300)
        var state = LibreWatchAlarmState()
        state.use(settings)
        let first = try XCTUnwrap(state.accept(id: id, measuredAt: receivedAt, glucose: initial,
            settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt),
            file: file, line: line)
        XCTAssertEqual(first.kind, kind, file: file, line: line)
        state.recordAutomaticThrottle(kind, readingID: id, until: deadline)
        if manualPause {
            state.snoozeFromUser(kind, until: deadline, at: receivedAt.addingTimeInterval(1))
        }
        let stored = try JSONEncoder().encode(state)
        var restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: stored)
        let now = receivedAt.addingTimeInterval(seconds)
        let nextID = UUID()
        let candidate = restored.accept(id: nextID, measuredAt: now, glucose: next,
            settings: settings, delegation: lease, watchOwnsSensor: true, now: now)
        XCTAssertEqual(restored.lastReadingID, nextID, file: file, line: line)
        XCTAssertEqual(candidate?.kind, expected, file: file, line: line)
        if let rule = candidate {
            XCTAssertTrue(restored.glucoseNotificationIsCurrent(readingID: nextID, rule: rule,
                submittedSettings: settings, currentSettings: settings, delegation: lease,
                watchOwnsSensor: true, notificationsAuthorized: true, now: now), file: file, line: line)
        }
    }

    func testAutomaticWatchLowAllowsEscalationAfterReload() throws {
        try checkAutomaticWatchTransition(from: 70, kind: .low, to: 38, expecting: .veryLow)
    }

    func testAutomaticWatchHighAllowsEscalationAfterReload() throws {
        try checkAutomaticWatchTransition(from: 200, kind: .high, to: 260, expecting: .veryHigh)
    }

    func testAutomaticWatchPauseStillBlocksRepeatsAndDowngrades() throws {
        try checkAutomaticWatchTransition(from: 70, kind: .low, to: 69, expecting: nil)
        try checkAutomaticWatchTransition(from: 200, kind: .high, to: 205, expecting: nil)
        try checkAutomaticWatchTransition(from: 38, kind: .veryLow, to: 39, expecting: nil)
        try checkAutomaticWatchTransition(from: 260, kind: .veryHigh, to: 259, expecting: nil)
        try checkAutomaticWatchTransition(from: 38, kind: .veryLow, to: 70, expecting: nil)
        try checkAutomaticWatchTransition(from: 260, kind: .veryHigh, to: 200, expecting: nil)
    }

    func testAutomaticWatchPauseExpiresAtTheDeadline() throws {
        try checkAutomaticWatchTransition(from: 70, kind: .low, to: 69, expecting: nil, seconds: 299)
        try checkAutomaticWatchTransition(from: 70, kind: .low, to: 69, expecting: .low, seconds: 300)
    }

    func testExplicitWatchPauseWithSameDeadlineSurvivesReloadWithoutWideningLow() throws {
        try checkAutomaticWatchTransition(from: 70, kind: .low, to: 38, expecting: .veryLow, manualPause: true)
        try checkAutomaticWatchTransition(from: 70, kind: .low, to: 69, expecting: nil, manualPause: true)
        try checkAutomaticWatchTransition(from: 38, kind: .veryLow, to: 70, expecting: nil, manualPause: true)
        try checkAutomaticWatchTransition(from: 200, kind: .high, to: 260, expecting: nil, manualPause: true)
    }

    func testWatchAlarmsUseActualThresholdsAndAcceptGenuineLow() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let lease = alarmDelegation(settings)
        let low = state.accept(id: UUID(), measuredAt: receivedAt, glucose: 38, settings: settings,
            delegation: lease, watchOwnsSensor: true, now: receivedAt)
        XCTAssertEqual(low?.kind, .veryLow)
        let next = receivedAt.addingTimeInterval(60)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: next, glucose: 120, settings: settings,
            delegation: lease, watchOwnsSensor: true, now: next))
        let high = next.addingTimeInterval(60)
        XCTAssertEqual(state.accept(id: UUID(), measuredAt: high, glucose: 260, settings: settings,
            delegation: lease, watchOwnsSensor: true, now: high)?.kind, .veryHigh)
    }

    func testWatchAlarmsDoNotEnableDisabledRulesOrDelegateWithoutPermission() {
        let enabled = alarmSettings()
        XCTAssertNil(enabled.readinessRevision(notificationsAuthorized: false))
        let disabled = alarmSettings(enabled: false)
        XCTAssertEqual(disabled.readinessRevision(notificationsAuthorized: false), disabled.revision)
        var state = LibreWatchAlarmState()
        state.use(disabled)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 38, settings: disabled,
            delegation: alarmDelegation(disabled), watchOwnsSensor: true, now: receivedAt))
        XCTAssertNil(state.nextMissedAlarm(settings: disabled, delegation: alarmDelegation(disabled),
            watchOwnsSensor: true, now: receivedAt))
    }

    func testWatchAlarmsRequireMatchingDelegationAndCurrentOwnership() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let wrong = LibreWatchAlarmDelegation(sessionID: UUID(), sensorIdentity: settings.sensorIdentity, settingsRevision: settings.revision)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 38, settings: settings,
            delegation: wrong, watchOwnsSensor: true, now: receivedAt))
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 38, settings: settings,
            delegation: alarmDelegation(settings), watchOwnsSensor: false, now: receivedAt))
        XCTAssertNil(state.lastReadingAt)
        XCTAssertNil(state.nextMissedAlarm(settings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: false, now: receivedAt))
    }

    func testWatchAlarmsRejectHistoricalDuplicateAndOutOfOrderReadings() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let lease = alarmDelegation(settings)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt.addingTimeInterval(-181), glucose: 38,
            settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt))
        XCTAssertNil(state.lastReadingAt)
        let id = UUID()
        XCTAssertNil(state.accept(id: id, measuredAt: receivedAt, glucose: 120,
            settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt))
        XCTAssertNil(state.accept(id: id, measuredAt: receivedAt, glucose: 38,
            settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt))
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt.addingTimeInterval(-60), glucose: 38,
            settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt))
        XCTAssertEqual(state.lastReadingAt, receivedAt)
    }

    func testWatchMissedAlarmUsesOriginalMeasurementAndSnoozeDeadlineAfterRestart() throws {
        let defaults = isolatedDefaults()
        let until = receivedAt.addingTimeInterval(20 * 60)
        let settings = alarmSettings(snoozeAllUntil: until)
        var state = LibreWatchAlarmState()
        state.use(settings)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 38,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true, now: receivedAt))
        state.snooze(.missed, until: receivedAt.addingTimeInterval(30 * 60))
        LibreWatchAlarmStore.save(state, defaults: defaults)
        LibreWatchAlarmStore.save(settings, defaults: defaults)
        LibreWatchAlarmStore.save(alarmDelegation(settings), defaults: defaults)
        let restored = LibreWatchAlarmStore.state(defaults: defaults)
        let restoredSettings = try XCTUnwrap(LibreWatchAlarmStore.settings(defaults: defaults))
        let due = restored.nextMissedAlarm(settings: restoredSettings,
            delegation: LibreWatchAlarmStore.delegation(defaults: defaults), watchOwnsSensor: true,
            now: receivedAt.addingTimeInterval(60))
        XCTAssertEqual(due?.date, receivedAt.addingTimeInterval(30 * 60))
        XCTAssertEqual(restored.lastReadingAt, receivedAt)
        XCTAssertEqual(restoredSettings.snoozeAllUntil, until)
    }

    func testWatchLowSnoozeSurvivesNewConfigButNeverSuppressesUrgentLow() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.snooze(.low, until: receivedAt.addingTimeInterval(600))
        var newer = settings
        newer.revision += 1
        state.use(newer)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 70,
            settings: newer, delegation: alarmDelegation(newer), watchOwnsSensor: true, now: receivedAt))
        let later = receivedAt.addingTimeInterval(60)
        XCTAssertEqual(state.accept(id: UUID(), measuredAt: later, glucose: 38,
            settings: newer, delegation: alarmDelegation(newer), watchOwnsSensor: true, now: later)?.kind, .veryLow)
    }

    func testLowOnlyHandoffAcrossLegacyWireRestartAndReplyAcknowledgement() throws {
        struct OldWatchPayload: Decodable { let snoozes: [LibreWatchAlarmSnooze] }
        let original = alarmSettings()
        let deadline = receivedAt.addingTimeInterval(600)
        var state = LibreWatchAlarmState()
        state.use(original)
        state.snooze(.low, until: deadline)
        XCTAssertEqual(state.userSnoozes, [.init(kind: .low, until: deadline)])
        var offered = original
        offered.revision += 1
        offered.snoozes = state.userSnoozes
        XCTAssertEqual(LibreWatchAlarmState().snoozedUntil(.veryLow, settings: offered), .distantPast)
        offered.separateIndividualLow()
        XCTAssertFalse(original.sameConfiguration(as: offered))
        let data = try JSONEncoder().encode(offered)
        XCTAssertTrue(try JSONDecoder().decode(OldWatchPayload.self, from: data).snoozes.isEmpty)
        let echoed = try JSONDecoder().decode(LibreWatchAlarmSettings.self, from: data)
        state.acknowledgePhoneSnoozes(echoed)
        XCTAssertTrue(state.userSnoozes.isEmpty)
        XCTAssertEqual(state.snoozedUntil(.low, settings: echoed), deadline)
        XCTAssertEqual(state.snoozedUntil(.veryLow, settings: echoed), .distantPast)
        XCTAssertTrue(echoed.matchesPendingGlucoseSettings(original, kind: .veryLow, at: receivedAt))
        XCTAssertFalse(echoed.matchesPendingGlucoseSettings(original, kind: .low, at: receivedAt))
        var negotiation = LibreWatchAlarmConfiguration(settings: original, delegation: alarmDelegation(original))
        XCTAssertTrue(negotiation.propose(echoed, session: session))
        let pending = try XCTUnwrap(negotiation.effectiveSettings)
        XCTAssertEqual(state.snoozedUntil(.low, settings: pending), deadline)
        XCTAssertEqual(state.snoozedUntil(.veryLow, settings: pending), .distantPast)
        XCTAssertTrue(negotiation.confirm(alarmDelegation(echoed), session: session))
        XCTAssertFalse(negotiation.confirm(alarmDelegation(original), session: session))
        XCTAssertEqual(negotiation.effectiveSettings, echoed)
        state.snooze(.veryLow, until: deadline)
        XCTAssertEqual(state.snoozedUntil(.veryLow, settings: original), deadline)
        XCTAssertEqual(state.snoozedUntil(.low, settings: original), deadline)
    }

    func testWatchAlarmSensorSessionChangeInvalidatesPreviousMeasurementAndSnooze() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        _ = state.accept(id: UUID(), measuredAt: receivedAt, glucose: 120,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true, now: receivedAt)
        state.snooze(.low, until: receivedAt.addingTimeInterval(600))
        let changed = LibreWatchAlarmSettings(sessionID: UUID(), sensorIdentity: "Libre-other", revision: 3,
            generatedAt: receivedAt, isMgDl: false, rules: settings.rules, snoozes: [], snoozeAllUntil: nil)
        state.use(changed)
        XCTAssertNil(state.lastReadingAt)
        XCTAssertTrue(state.snoozes.isEmpty)
        XCTAssertNil(state.nextMissedAlarm(settings: changed, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, now: receivedAt))
    }

    func testWatchSnoozeBecomesPhoneAuthoritativeOnlyAfterStoredExpiryIsReturned() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let expiry = receivedAt.addingTimeInterval(600)
        state.snooze(.low, until: expiry)
        state.acknowledgePhoneSnoozes(settings)
        XCTAssertFalse(state.snoozes.isEmpty)
        let echoed = LibreWatchAlarmSettings(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity,
            revision: 2, generatedAt: receivedAt, isMgDl: settings.isMgDl, rules: settings.rules,
            snoozes: state.snoozes, snoozeAllUntil: nil)
        state.acknowledgePhoneSnoozes(echoed)
        XCTAssertTrue(state.snoozes.isEmpty)
        XCTAssertEqual(state.snoozedUntil(.low, settings: echoed), expiry)
        XCTAssertEqual(state.snoozedUntil(.low, settings: settings), .distantPast)
    }

    func testWatchAlarmCompletionRevalidatesSettingsPermissionSnoozeAndLatestReading() throws {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let readingID = UUID()
        let rule = try XCTUnwrap(state.accept(id: readingID, measuredAt: receivedAt, glucose: 38,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true, now: receivedAt))
        func permitted(_ state: LibreWatchAlarmState, _ current: LibreWatchAlarmSettings?, authorized: Bool = true) -> Bool {
            state.glucoseNotificationIsCurrent(readingID: readingID, rule: rule, submittedSettings: settings,
                currentSettings: current, delegation: alarmDelegation(settings), watchOwnsSensor: true,
                notificationsAuthorized: authorized, now: receivedAt)
        }
        XCTAssertTrue(permitted(state, settings))
        XCTAssertFalse(permitted(state, settings, authorized: false))
        var newer = settings
        newer.revision += 1
        XCTAssertFalse(permitted(state, newer))
        let snoozed = alarmSettings(snoozeAllUntil: receivedAt.addingTimeInterval(60))
        XCTAssertFalse(permitted(state, snoozed))
        var locallySnoozed = state
        locallySnoozed.snooze(.low, until: receivedAt.addingTimeInterval(60))
        XCTAssertTrue(permitted(locallySnoozed, settings))
        locallySnoozed.snooze(.veryLow, until: receivedAt.addingTimeInterval(60))
        XCTAssertFalse(permitted(locallySnoozed, settings))
        _ = state.accept(id: UUID(), measuredAt: receivedAt.addingTimeInterval(1), glucose: 120,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
            now: receivedAt.addingTimeInterval(1))
        XCTAssertFalse(permitted(state, settings))
    }

    func testWatchMissedAlarmRestoresUnconfirmedIntentButNotAlreadyDeliveredAlarm() throws {
        var state = LibreWatchAlarmState()
        state.scheduledMissedID = "scheduled-test"
        state.scheduledMissedAt = receivedAt.addingTimeInterval(300)
        state.scheduledMissedConfirmed = false
        let restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
        XCTAssertTrue(restored.shouldRestoreMissingMissedNotification(at: receivedAt.addingTimeInterval(600)))
        state.scheduledMissedConfirmed = true
        XCTAssertTrue(state.shouldRestoreMissingMissedNotification(at: receivedAt))
        XCTAssertFalse(state.shouldRestoreMissingMissedNotification(at: receivedAt.addingTimeInterval(600)))
        state.scheduledMissedID = nil
        XCTAssertFalse(state.shouldRestoreMissingMissedNotification(at: receivedAt))
    }

    func testQueuedWatchAlarmPresentationRechecksAuthorityButAllowsMissingReading() {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let readingID = UUID()
        state.lastReadingID = readingID
        state.lastReadingAt = receivedAt.addingTimeInterval(-3600)
        func permitted(_ kind: LibreWatchAlarmKind, owner: Bool = true, authorized: Bool = true,
                       notificationSessionID: String? = nil, lease: LibreWatchAlarmDelegation? = nil) -> Bool {
            state.notificationMayBePresented(kind: kind,
                notificationSessionID: notificationSessionID ?? settings.sessionID.uuidString,
                notificationReadingID: readingID,
                settings: settings, delegation: lease ?? alarmDelegation(settings), watchOwnsSensor: owner,
                notificationsAuthorized: authorized, at: receivedAt)
        }
        XCTAssertTrue(permitted(.missed))
        XCTAssertFalse(permitted(.missed, owner: false))
        XCTAssertFalse(permitted(.missed, authorized: false))
        XCTAssertFalse(permitted(.low, notificationSessionID: UUID().uuidString))
        XCTAssertFalse(permitted(.low, lease: LibreWatchAlarmDelegation(sessionID: settings.sessionID,
            sensorIdentity: settings.sensorIdentity, settingsRevision: settings.revision + 1)))
        state.lastReadingAt = receivedAt
        state.recordAutomaticThrottle(.low, readingID: readingID, until: receivedAt.addingTimeInterval(300))
        XCTAssertTrue(permitted(.low), "Automatic post-enqueue throttle must not suppress its own notification")
        state.snooze(.low, until: receivedAt.addingTimeInterval(100))
        XCTAssertFalse(permitted(.low), "A manual snooze must suppress even with an unchanged maximum expiry")
    }

    func testQueuedGlucoseAlarmDoesNotOutliveItsReadingOrManualSnoozeAfterRestart() throws {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let oldID = UUID()
        _ = state.accept(id: oldID, measuredAt: receivedAt, glucose: 38, settings: settings,
            delegation: alarmDelegation(settings), watchOwnsSensor: true, now: receivedAt)
        state.recordAutomaticThrottle(.veryLow, readingID: oldID, until: receivedAt.addingTimeInterval(300))
        func permitted(_ value: LibreWatchAlarmState) -> Bool {
            value.notificationMayBePresented(kind: .veryLow, notificationSessionID: settings.sessionID.uuidString,
                notificationReadingID: oldID, settings: settings, delegation: alarmDelegation(settings),
                watchOwnsSensor: true, notificationsAuthorized: true, at: receivedAt.addingTimeInterval(60))
        }
        let restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
        XCTAssertTrue(permitted(restored))
        state.snooze(.low, until: receivedAt.addingTimeInterval(600))
        let snoozed = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
        XCTAssertTrue(permitted(snoozed))
        state.snooze(.veryLow, until: receivedAt.addingTimeInterval(600))
        XCTAssertFalse(permitted(state))
        state = restored
        _ = state.accept(id: UUID(), measuredAt: receivedAt.addingTimeInterval(60), glucose: 120,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
            now: receivedAt.addingTimeInterval(60))
        XCTAssertFalse(permitted(state), "A queued low from the previous reading is no longer current")
    }

    func testWatchMissedAlarmUsesPhoneMidnightBaseSchedule() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 86_400 + 2 * 60)
        let settings = alarmSettings()
        XCTAssertEqual(settings.rules.filter { $0.kind == .missed }.first?.startMinute, 0)
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.lastReadingAt = now.addingTimeInterval(-4 * 60)
        state.lastReadingID = UUID()
        let next = state.nextMissedAlarm(settings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, now: now, calendar: calendar)
        XCTAssertEqual(next?.date, now.addingTimeInterval(60))
        XCTAssertEqual(next?.rule.startMinute, 0)
    }

    func testWatchDelegationDoesNotSuppressNewlyEnabledPhoneAlarmWhileOffline() throws {
        let disabled = alarmSettings(enabled: false)
        let lease = LibreWatchAlarmDelegation.confirmed(for: disabled)
        XCTAssertFalse(lease.covers(.low))
        var enabled = alarmSettings()
        enabled.revision = disabled.revision + 1
        XCTAssertFalse(lease.matches(enabled))
        XCTAssertFalse(lease.covers(.low), "New phone settings do not enlarge an offline Watch delegation")
        let confirmed = LibreWatchAlarmDelegation.confirmed(for: enabled)
        XCTAssertTrue(confirmed.covers(.low))
        XCTAssertTrue(confirmed.matches(enabled))
        let restored = try JSONDecoder().decode(LibreWatchAlarmDelegation.self,
            from: JSONEncoder().encode(confirmed))
        XCTAssertTrue(restored.covers(.missed))
        let legacy = LibreWatchAlarmDelegation(sessionID: enabled.sessionID,
            sensorIdentity: enabled.sensorIdentity, settingsRevision: enabled.revision)
        XCTAssertFalse(legacy.covers(.low), "Unspecified legacy delegation must never suppress phone alarms")
        XCTAssertFalse(legacy.matches(enabled), "Unspecified legacy delegation must not enable local Watch alarms")
    }

    func testWatchUserHighSnoozeDistinguishesTheTapFromAutomaticThrottling() throws {
        for kind: LibreWatchAlarmKind in [.high, .veryHigh] {
            let settings = alarmSettings()
            var state = LibreWatchAlarmState()
            state.use(settings)
            let until = receivedAt.addingTimeInterval(15 * 60)
            state.recordAutomaticThrottle(kind, readingID: UUID(), until: until)
            XCTAssertNil(state.userHighSnooze, "Delivering a high alarm is not a user-requested quiet period")
            state.snooze(kind, until: until)
            XCTAssertNil(state.userHighSnooze, "Legacy per-kind state alone cannot authorize broader silence")

            state.snoozeFromUser(kind, until: until, at: receivedAt)
            let action = try XCTUnwrap(state.userHighSnooze)
            XCTAssertEqual(action.requestedAt, receivedAt)
            XCTAssertEqual(action.until, until)
            XCTAssertTrue(action.hasValidInterval)
            XCTAssertNil(state.automaticThrottle)
            XCTAssertEqual(state.snoozedUntil(.high, settings: settings), until)
            XCTAssertEqual(state.snoozedUntil(.veryHigh, settings: settings), until)
            XCTAssertEqual(state.snoozedUntil(.low, settings: settings), .distantPast)
            XCTAssertEqual(state.snoozedUntil(.missed, settings: settings), .distantPast)
        }
    }

    func testWatchNonHighUserSnoozeNeverRequestsSelectiveSilence() {
        for kind: LibreWatchAlarmKind in [.low, .veryLow, .missed] {
            let settings = alarmSettings()
            var state = LibreWatchAlarmState()
            state.use(settings)
            let until = receivedAt.addingTimeInterval(600)
            state.snoozeFromUser(kind, until: until, at: receivedAt)
            XCTAssertNil(state.userHighSnooze)
            XCTAssertEqual(state.snoozedUntil(kind, settings: settings), until)
            XCTAssertEqual(state.snoozedUntil(.high, settings: settings), .distantPast)
        }
    }

    func testWatchUserHighSnoozeIsBackwardCompatibleAndKeepsIdentityAcrossRestartAndAcknowledgement() throws {
        let settings = alarmSettings()
        let defaults = isolatedDefaults()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let legacyData = try JSONEncoder().encode(state)
        let legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: legacyData) as? [String: Any])
        XCTAssertNil(legacyObject["userHighSnooze"])
        XCTAssertNil(try JSONDecoder().decode(LibreWatchAlarmState.self, from: legacyData).userHighSnooze)

        state.snoozeFromUser(.high, until: receivedAt.addingTimeInterval(600), at: receivedAt)
        let action = try XCTUnwrap(state.userHighSnooze)
        LibreWatchAlarmStore.save(state, defaults: defaults)
        var restored = LibreWatchAlarmStore.state(defaults: defaults)
        XCTAssertEqual(restored.userHighSnooze, action)
        let echoed = LibreWatchAlarmSettings(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity,
            revision: 2, generatedAt: receivedAt, isMgDl: settings.isMgDl, rules: settings.rules,
            snoozes: state.snoozes, snoozeAllUntil: nil)
        restored.acknowledgePhoneSnoozes(echoed)
        XCTAssertTrue(restored.snoozes.isEmpty)
        restored.recordAutomaticThrottle(.high, readingID: UUID(), until: action.until.addingTimeInterval(300))
        restored.snoozeFromUser(.low, until: action.until.addingTimeInterval(300), at: action.until)
        LibreWatchAlarmStore.save(restored, defaults: defaults)
        let replay = try JSONDecoder().decode(LibreWatchAlarmState.self,
            from: JSONEncoder().encode(LibreWatchAlarmStore.state(defaults: defaults)))
        XCTAssertEqual(replay.userHighSnooze, action,
            "Acknowledgement, later alarm delivery, low snooze and reconnect must not manufacture a new high action")
    }

    func testWatchUserHighSnoozeAllowsLowAndMissedAlarmsAndExpiresAtOriginalDeadline() throws {
        let settings = alarmSettings()
        let lease = alarmDelegation(settings)
        let until = receivedAt.addingTimeInterval(600)
        for lowCase: (kind: LibreWatchAlarmKind, value: Double) in [(.low, 70), (.veryLow, 40)] {
            var state = LibreWatchAlarmState()
            state.use(settings)
            state.snoozeFromUser(.high, until: until, at: receivedAt)
            XCTAssertNil(state.accept(id: UUID(), measuredAt: receivedAt, glucose: 300,
                settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt))
            let next = receivedAt.addingTimeInterval(60)
            XCTAssertEqual(state.accept(id: UUID(), measuredAt: next, glucose: lowCase.value,
                settings: settings, delegation: lease, watchOwnsSensor: true, now: next)?.kind, lowCase.kind)
            let missed = try XCTUnwrap(state.nextMissedAlarm(settings: settings, delegation: lease,
                watchOwnsSensor: true, now: next))
            XCTAssertEqual(missed.date, next.addingTimeInterval(5 * 60))
            XCTAssertLessThan(missed.date, until, "High snooze must not delay the missing-reading watchdog")
            let restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
            state = restored
            XCTAssertEqual(state.accept(id: UUID(), measuredAt: until, glucose: 300,
                settings: settings, delegation: lease, watchOwnsSensor: true, now: until)?.kind, .veryHigh)
        }
    }

    func testWatchUserHighSnoozeRejectsInvalidIntervalsAndKeepsLatestExplicitIdentity() throws {
        var state = LibreWatchAlarmState()
        state.use(alarmSettings())
        let invalidIntervals: [(Date, Date)] = [
            (receivedAt, receivedAt.addingTimeInterval(-1)),
            (receivedAt, receivedAt.addingTimeInterval(7 * 24 * 60 * 60 + 1)),
            (receivedAt, Date(timeIntervalSince1970: .infinity)),
            (Date(timeIntervalSince1970: .nan), receivedAt)
        ]
        for (start, end) in invalidIntervals {
            let previous = state
            state.snoozeFromUser(.high, until: end, at: start)
            XCTAssertEqual(state, previous)
            XCTAssertFalse(LibreWatchUserHighSnooze(id: UUID(), requestedAt: start, until: end).hasValidInterval)
        }
        state.snoozeFromUser(.high, until: receivedAt, at: receivedAt)
        XCTAssertNil(state.userHighSnooze, "A zero-duration snooze must not start a broader pause")
        state.snoozeFromUser(.high, until: receivedAt.addingTimeInterval(7 * 24 * 60 * 60), at: receivedAt)
        let first = try XCTUnwrap(state.userHighSnooze)
        XCTAssertTrue(first.hasValidInterval)
        let next = receivedAt.addingTimeInterval(1)
        state.snoozeFromUser(.veryHigh, until: next.addingTimeInterval(600), at: next)
        let second = try XCTUnwrap(state.userHighSnooze)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(second.requestedAt, next)
        XCTAssertEqual(second.until, first.until,
            "A shorter second tap must keep the longer high-group pause already active on Watch")
        XCTAssertFalse(LibreWatchUserHighSnooze(id: UUID(), requestedAt: next, until: next).hasValidInterval)
    }

    func testWatchSensorChangeDropsPreviousUserHighSnooze() throws {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.snoozeFromUser(.veryHigh, until: receivedAt.addingTimeInterval(600), at: receivedAt)
        XCTAssertNotNil(state.userHighSnooze)
        let changed = LibreWatchAlarmSettings(sessionID: UUID(), sensorIdentity: "Libre-other", revision: 1,
            generatedAt: receivedAt, isMgDl: false, rules: settings.rules, snoozes: [], snoozeAllUntil: nil)
        state.use(changed)
        XCTAssertNil(state.userHighSnooze)
        XCTAssertTrue(state.snoozes.isEmpty)
    }

    func testSelectiveSilenceSettingsRemainBackwardCompatibleAndPersistExpiry() throws {
        let original = alarmSettings()
        let legacyData = try JSONEncoder().encode(original)
        let legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: legacyData) as? [String: Any])
        XCTAssertNil(legacyObject["selectiveSilenceUntil"])
        let legacy = try JSONDecoder().decode(LibreWatchAlarmSettings.self, from: legacyData)
        XCTAssertNil(legacy.selectiveSilenceUntil)
        XCTAssertEqual(legacy, original)

        var silenced = original
        silenced.selectiveSilenceUntil = receivedAt.addingTimeInterval(600)
        XCTAssertFalse(silenced.sameConfiguration(as: original))
        let restored = try JSONDecoder().decode(LibreWatchAlarmSettings.self,
            from: JSONEncoder().encode(silenced))
        XCTAssertEqual(restored, silenced)
        XCTAssertEqual(restored.rules, original.rules)
        XCTAssertEqual(restored.snoozes, original.snoozes)
        XCTAssertNil(restored.snoozeAllUntil)
    }

    func testSelectiveSilenceSuppressesOnlyHighFamilyAndStillAcceptsReadings() throws {
        var settings = alarmSettings()
        settings.selectiveSilenceUntil = receivedAt.addingTimeInterval(600)
        let lease = alarmDelegation(settings)
        XCTAssertEqual(LibreWatchAlarmSettings.selectivelySilencedKinds, [.high, .veryHigh])
        for kind in LibreWatchAlarmKind.allCases {
            XCTAssertEqual(settings.selectivelySuppresses(kind, at: receivedAt),
                kind == .high || kind == .veryHigh)
        }
        let cases: [(Double, LibreWatchAlarmKind?)] = [
            (38, .veryLow), (70, .low), (200, nil), (300, nil)
        ]
        for (glucose, expected) in cases {
            var state = LibreWatchAlarmState()
            state.use(settings)
            let id = UUID()
            XCTAssertEqual(state.accept(id: id, measuredAt: receivedAt, glucose: glucose,
                settings: settings, delegation: lease, watchOwnsSensor: true, now: receivedAt)?.kind,
                expected)
            XCTAssertEqual(state.lastReadingID, id)
            XCTAssertEqual(state.lastReadingAt, receivedAt)
            XCTAssertTrue(state.snoozes.isEmpty, "A suppressed condition must not add a user snooze")
            let missed = try XCTUnwrap(state.nextMissedAlarm(settings: settings,
                delegation: lease, watchOwnsSensor: true, now: receivedAt))
            XCTAssertEqual(missed.date, receivedAt.addingTimeInterval(300))
            XCTAssertEqual(missed.rule.kind, .missed)
        }
    }

    func testSelectiveSilenceExpiresAtOriginalDeadlineAfterRestartWithoutPhone() throws {
        let defaults = isolatedDefaults()
        var settings = alarmSettings()
        let until = receivedAt.addingTimeInterval(120)
        settings.selectiveSilenceUntil = until
        let configuration = LibreWatchAlarmConfiguration(settings: settings,
            delegation: alarmDelegation(settings))
        LibreWatchAlarmStore.save(configuration, defaults: defaults)
        let restored = LibreWatchAlarmStore.configuration(defaults: defaults)
        let actual = try XCTUnwrap(restored.effectiveSettings)
        XCTAssertTrue(actual.selectivelySuppresses(.high, at: until.addingTimeInterval(-0.001)))
        XCTAssertFalse(actual.selectivelySuppresses(.high, at: until))
        XCTAssertEqual(actual.selectiveSilenceUntil, until)
        var state = LibreWatchAlarmState()
        state.use(actual)
        XCTAssertNil(state.accept(id: UUID(), measuredAt: until.addingTimeInterval(-1), glucose: 300,
            settings: actual, delegation: restored.delegation, watchOwnsSensor: true,
            now: until.addingTimeInterval(-1)))
        XCTAssertEqual(state.accept(id: UUID(), measuredAt: until, glucose: 300,
            settings: actual, delegation: restored.delegation, watchOwnsSensor: true,
            now: until)?.kind, .veryHigh)
    }

    func testSelectiveSilenceDoesNotAcknowledgeOrEraseIndependentWatchSnooze() throws {
        var settings = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let manualExpiry = receivedAt.addingTimeInterval(600)
        state.snooze(.high, until: manualExpiry)
        let originalSnoozes = state.snoozes
        settings.selectiveSilenceUntil = receivedAt.addingTimeInterval(1200)
        state.acknowledgePhoneSnoozes(settings)
        XCTAssertEqual(state.snoozes, originalSnoozes)
        settings.selectiveSilenceUntil = nil
        settings.revision += 1
        state.acknowledgePhoneSnoozes(settings)
        let restored = try JSONDecoder().decode(LibreWatchAlarmState.self,
            from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.snoozes, originalSnoozes)
        XCTAssertEqual(restored.snoozedUntil(.high, settings: settings), manualExpiry)
        XCTAssertEqual(restored.snoozedUntil(.veryHigh, settings: settings), manualExpiry)
        XCTAssertEqual(restored.snoozedUntil(.low, settings: settings), .distantPast)
        var actual = restored
        let now = receivedAt.addingTimeInterval(60)
        XCTAssertNil(actual.accept(id: UUID(), measuredAt: now, glucose: 300,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true, now: now))
    }

    func testPendingSelectiveSilenceStartsImmediatelyAndEndingRequiresConfirmation() throws {
        let initial = alarmSettings()
        var configuration = LibreWatchAlarmConfiguration(settings: initial,
            delegation: alarmDelegation(initial))
        var silenced = initial
        silenced.revision = 2
        silenced.selectiveSilenceUntil = receivedAt.addingTimeInterval(600)
        XCTAssertTrue(configuration.propose(silenced, session: session))
        let effective = try XCTUnwrap(configuration.effectiveSettings)
        XCTAssertTrue(effective.selectivelySuppresses(.high, at: receivedAt))
        XCTAssertFalse(effective.selectivelySuppresses(.low, at: receivedAt))
        XCTAssertTrue(configuration.delegation?.matches(effective) == true)
        XCTAssertEqual(effective.rules, initial.rules)
        XCTAssertEqual(effective.snoozes, initial.snoozes)
        XCTAssertTrue(configuration.confirm(alarmDelegation(silenced), session: session))
        var ended = initial
        ended.revision = 3
        XCTAssertTrue(configuration.propose(ended, session: session))
        XCTAssertTrue(configuration.effectiveSettings?.selectivelySuppresses(.high, at: receivedAt) == true)
        XCTAssertTrue(configuration.confirm(alarmDelegation(ended), session: session))
        XCTAssertNil(configuration.effectiveSettings?.selectiveSilenceUntil)
        XCTAssertFalse(configuration.propose(silenced, session: session), "An old offer cannot restart Lydløs")
        XCTAssertFalse(configuration.confirm(alarmDelegation(silenced), session: session))
        XCTAssertNil(configuration.effectiveSettings?.selectiveSilenceUntil)
    }

    func testQueuedWatchHighIsBlockedBySelectiveSilenceButLowAndMissingRemainEligible() throws {
        var settings = alarmSettings()
        settings.selectiveSilenceUntil = receivedAt.addingTimeInterval(120)
        var state = LibreWatchAlarmState()
        state.use(settings)
        let id = UUID()
        state.lastReadingID = id
        state.lastReadingAt = receivedAt
        for kind in LibreWatchAlarmKind.allCases {
            XCTAssertEqual(state.notificationMayBePresented(kind: kind,
                notificationSessionID: settings.sessionID.uuidString, notificationReadingID: id,
                settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
                notificationsAuthorized: true, at: receivedAt), kind != .high && kind != .veryHigh)
        }
        let high = try XCTUnwrap(settings.rule(for: .high, at: receivedAt))
        XCTAssertFalse(state.glucoseNotificationIsCurrent(readingID: id, rule: high,
            submittedSettings: settings, currentSettings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, notificationsAuthorized: true, now: receivedAt))
        let low = try XCTUnwrap(settings.rule(for: .low, at: receivedAt))
        XCTAssertTrue(state.glucoseNotificationIsCurrent(readingID: id, rule: low,
            submittedSettings: settings, currentSettings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, notificationsAuthorized: true, now: receivedAt))
        var ended = settings
        ended.selectiveSilenceUntil = nil
        ended.revision += 1
        XCTAssertFalse(state.glucoseNotificationIsCurrent(readingID: id, rule: high,
            submittedSettings: settings, currentSettings: ended, delegation: alarmDelegation(ended),
            watchOwnsSensor: true, notificationsAuthorized: true, now: receivedAt),
            "A late reply from before the settings change cannot restore a high notification")
    }

    func testSelectiveSilenceUpdateCannotCancelAnAlreadySubmittedLow() throws {
        let initial = alarmSettings()
        var state = LibreWatchAlarmState()
        state.use(initial)
        let id = UUID()
        state.lastReadingID = id
        state.lastReadingAt = receivedAt
        var silenced = initial
        silenced.selectiveSilenceUntil = receivedAt.addingTimeInterval(600)
        silenced.revision += 1
        silenced.generatedAt = receivedAt.addingTimeInterval(1)
        for kind: LibreWatchAlarmKind in [.low, .veryLow] {
            let rule = try XCTUnwrap(initial.rule(for: kind, at: receivedAt))
            func permitted(_ current: LibreWatchAlarmSettings) -> Bool {
                state.glucoseNotificationIsCurrent(readingID: id, rule: rule,
                    submittedSettings: initial, currentSettings: current,
                    delegation: alarmDelegation(current), watchOwnsSensor: true,
                    notificationsAuthorized: true, now: receivedAt)
            }
            XCTAssertTrue(permitted(silenced), "Only high alarms are affected by Lydløs")
            var globallySnoozed = alarmSettings(snoozeAllUntil: receivedAt.addingTimeInterval(600))
            globallySnoozed.selectiveSilenceUntil = silenced.selectiveSilenceUntil
            XCTAssertFalse(permitted(globallySnoozed))
            var disabled = alarmSettings(enabled: false)
            disabled.selectiveSilenceUntil = silenced.selectiveSilenceUntil
            XCTAssertFalse(permitted(disabled))
            var merelyRevised = initial
            merelyRevised.revision += 1
            XCTAssertFalse(permitted(merelyRevised), "The existing general revision check remains")
        }
        let high = try XCTUnwrap(initial.rule(for: .high, at: receivedAt))
        XCTAssertFalse(state.glucoseNotificationIsCurrent(readingID: id, rule: high,
            submittedSettings: initial, currentSettings: silenced,
            delegation: alarmDelegation(silenced), watchOwnsSensor: true,
            notificationsAuthorized: true, now: receivedAt))
    }

    func testPendingSelectiveSilenceWithExistingSnoozesPreservesInFlightLowReplies() throws {
        let base = alarmSettings()
        let initial = LibreWatchAlarmSettings(sessionID: base.sessionID,
            sensorIdentity: base.sensorIdentity, revision: base.revision, generatedAt: base.generatedAt,
            isMgDl: base.isMgDl, rules: base.rules, snoozes: [
                .init(kind: .high, until: receivedAt.addingTimeInterval(600)),
                .init(kind: .low, until: receivedAt.addingTimeInterval(-60))
            ], snoozeAllUntil: nil)
        for kind: LibreWatchAlarmKind in [.low, .veryLow] {
            var state = LibreWatchAlarmState()
            state.use(initial)
            let id = UUID()
            let rule = try XCTUnwrap(state.accept(id: id, measuredAt: receivedAt,
                glucose: kind == .low ? 70 : 38, settings: initial,
                delegation: alarmDelegation(initial), watchOwnsSensor: true, now: receivedAt))
            XCTAssertEqual(rule.kind, kind)
            var configuration = LibreWatchAlarmConfiguration(settings: initial,
                delegation: alarmDelegation(initial))
            var silence = initial
            silence.revision += 1
            silence.selectiveSilenceUntil = receivedAt.addingTimeInterval(1200)
            XCTAssertTrue(configuration.propose(silence, session: session))
            let pending = try XCTUnwrap(configuration.effectiveSettings)
            XCTAssertEqual(pending.snoozes.count, initial.snoozes.count * 2,
                "Exercise the actual pending merge, not a manually prepared snapshot")
            XCTAssertFalse(pending.sameConfiguration(as: silence),
                "Ordinary configuration comparisons remain exact")
            func permitted(_ configuration: LibreWatchAlarmConfiguration,
                           submitted: LibreWatchAlarmSettings? = nil, authorized: Bool = true,
                           owner: Bool = true, readingID: UUID? = nil, date: Date? = nil) -> Bool {
                state.glucoseNotificationIsCurrent(readingID: readingID ?? id, rule: rule,
                    submittedSettings: submitted ?? initial, currentSettings: configuration.effectiveSettings,
                    delegation: configuration.delegation, watchOwnsSensor: owner,
                    notificationsAuthorized: authorized, now: date ?? receivedAt)
            }
            func pendingReply(_ configuration: LibreWatchAlarmConfiguration) throws
                -> (LibreWatchAlarmConfiguration) -> Bool {
                let submitted = try XCTUnwrap(configuration.effectiveSettings)
                var pendingState = LibreWatchAlarmState()
                pendingState.use(submitted)
                let pendingID = UUID()
                let pendingRule = try XCTUnwrap(pendingState.accept(id: pendingID, measuredAt: receivedAt,
                    glucose: kind == .low ? 70 : 38, settings: submitted,
                    delegation: configuration.delegation, watchOwnsSensor: true, now: receivedAt))
                return { current in
                    pendingState.glucoseNotificationIsCurrent(readingID: pendingID, rule: pendingRule,
                        submittedSettings: submitted, currentSettings: current.effectiveSettings,
                        delegation: current.delegation, watchOwnsSensor: true,
                        notificationsAuthorized: true, now: self.receivedAt)
                }
            }
            let replySubmittedDuringStart = try pendingReply(configuration)
            XCTAssertTrue(permitted(configuration), "Lydløs cannot cancel an already submitted low")
            XCTAssertFalse(permitted(configuration, authorized: false))
            XCTAssertFalse(permitted(configuration, owner: false))
            XCTAssertFalse(permitted(configuration, readingID: UUID()))
            XCTAssertFalse(permitted(configuration, date: receivedAt.addingTimeInterval(181)))
            XCTAssertTrue(configuration.confirm(alarmDelegation(silence), session: session))
            XCTAssertTrue(permitted(configuration), "The same low survives completed negotiation too")
            XCTAssertTrue(replySubmittedDuringStart(configuration),
                "A low submitted while start was pending also survives confirmation")
            var ended = initial
            ended.revision = silence.revision + 1
            XCTAssertTrue(configuration.propose(ended, session: session))
            let pendingEnd = try XCTUnwrap(configuration.effectiveSettings)
            XCTAssertEqual(pendingEnd.selectiveSilenceUntil, silence.selectiveSilenceUntil,
                "An unconfirmed end retains the old expiry")
            XCTAssertEqual(pendingEnd.snoozes.count, silence.snoozes.count * 2)
            XCTAssertTrue(permitted(configuration, submitted: silence),
                "Ending Lydløs must preserve a low submitted during the active pause")
            let replySubmittedDuringEnd = try pendingReply(configuration)
            XCTAssertTrue(configuration.confirm(alarmDelegation(ended), session: session))
            XCTAssertTrue(permitted(configuration, submitted: silence))
            XCTAssertTrue(replySubmittedDuringEnd(configuration),
                "A low submitted while end was pending also survives confirmation")
            XCTAssertEqual(state.snoozes, [])
        }
    }

    func testUserHighSnoozeNegotiationPreservesPendingLowWhileChangingHighSnoozes() throws {
        let initial = alarmSettings()
        let expiry = receivedAt.addingTimeInterval(1200)
        let highSnoozes: [LibreWatchAlarmSnooze] = [
            .init(kind: .high, until: expiry), .init(kind: .veryHigh, until: expiry)
        ]
        func setting(revision: UInt64, snoozes: [LibreWatchAlarmSnooze], silence: Date?) -> LibreWatchAlarmSettings {
            LibreWatchAlarmSettings(sessionID: initial.sessionID, sensorIdentity: initial.sensorIdentity,
                revision: revision, generatedAt: receivedAt, isMgDl: initial.isMgDl,
                rules: initial.rules, snoozes: snoozes, snoozeAllUntil: nil, selectiveSilenceUntil: silence)
        }
        for kind: LibreWatchAlarmKind in [.low, .veryLow] {
            var state = LibreWatchAlarmState()
            state.use(initial)
            let id = UUID()
            let rule = try XCTUnwrap(state.accept(id: id, measuredAt: receivedAt,
                glucose: kind == .low ? 70 : 40, settings: initial, delegation: alarmDelegation(initial),
                watchOwnsSensor: true, now: receivedAt))
            func permitted(_ configuration: LibreWatchAlarmConfiguration,
                           submitted: LibreWatchAlarmSettings? = nil) -> Bool {
                state.glucoseNotificationIsCurrent(readingID: id, rule: rule,
                    submittedSettings: submitted ?? initial, currentSettings: configuration.effectiveSettings,
                    delegation: configuration.delegation, watchOwnsSensor: true,
                    notificationsAuthorized: true, now: receivedAt)
            }
            var configuration = LibreWatchAlarmConfiguration(settings: initial,
                delegation: alarmDelegation(initial))
            let silenced = setting(revision: 2, snoozes: highSnoozes, silence: expiry)
            XCTAssertTrue(configuration.propose(silenced, session: session))
            let pending = try XCTUnwrap(configuration.effectiveSettings)
            XCTAssertEqual(pending.snoozes, highSnoozes)
            XCTAssertFalse(pending.sameConfiguration(as: initial), "Ordinary configuration identity stays strict")
            XCTAssertTrue(permitted(configuration), "A high Snooze tap cannot cancel a pending low")
            XCTAssertTrue(configuration.confirm(alarmDelegation(silenced), session: session))
            XCTAssertTrue(permitted(configuration))
            XCTAssertTrue(permitted(configuration, submitted: pending),
                "A low submitted while the combined high pause was pending also survives acknowledgement")

            let changedHighExpiry = setting(revision: 3, snoozes: [
                .init(kind: .high, until: expiry.addingTimeInterval(60)),
                .init(kind: .veryHigh, until: expiry.addingTimeInterval(60))
            ], silence: expiry)
            var alreadySilenced = configuration
            XCTAssertTrue(alreadySilenced.propose(changedHighExpiry, session: session))
            XCTAssertTrue(permitted(alreadySilenced, submitted: silenced),
                "While selective silence is active, high-only snooze changes do not cancel a low")
            XCTAssertTrue(alreadySilenced.confirm(alarmDelegation(changedHighExpiry), session: session))
            XCTAssertTrue(permitted(alreadySilenced, submitted: silenced))

            let ended = setting(revision: 3, snoozes: [], silence: nil)
            XCTAssertTrue(configuration.propose(ended, session: session))
            let pendingEnd = try XCTUnwrap(configuration.effectiveSettings)
            XCTAssertTrue(permitted(configuration, submitted: silenced))
            XCTAssertTrue(configuration.confirm(alarmDelegation(ended), session: session))
            XCTAssertTrue(permitted(configuration, submitted: silenced))
            XCTAssertTrue(permitted(configuration, submitted: pendingEnd))

            for protectedKind: LibreWatchAlarmKind in [.low, .veryLow, .missed] {
                let protectedSnooze = LibreWatchAlarmSnooze(kind: protectedKind, until: expiry)
                let changed = setting(revision: 2, snoozes: highSnoozes + [protectedSnooze], silence: expiry)
                var guarded = LibreWatchAlarmConfiguration(settings: initial, delegation: alarmDelegation(initial))
                XCTAssertTrue(guarded.propose(changed, session: session))
                XCTAssertEqual(permitted(guarded), kind == .veryLow && protectedKind == .low)
                XCTAssertTrue(guarded.confirm(alarmDelegation(changed), session: session))
                XCTAssertEqual(permitted(guarded), kind == .veryLow && protectedKind == .low)
            }
            let noSelectivePause = setting(revision: 2, snoozes: highSnoozes, silence: nil)
            var ordinary = LibreWatchAlarmConfiguration(settings: initial, delegation: alarmDelegation(initial))
            XCTAssertTrue(ordinary.propose(noSelectivePause, session: session))
            XCTAssertFalse(permitted(ordinary), "The exception is limited to a selective-pause transition or active pause")
            XCTAssertTrue(ordinary.confirm(alarmDelegation(noSelectivePause), session: session))
            XCTAssertFalse(permitted(ordinary))
        }
    }

    func testPendingSelectiveSilenceStillRejectsChangedProtectedSnoozeExpiryOrConfirmedRules() throws {
        let base = alarmSettings()
        let oldSnooze = LibreWatchAlarmSnooze(kind: .missed, until: receivedAt.addingTimeInterval(600))
        let initial = LibreWatchAlarmSettings(sessionID: base.sessionID,
            sensorIdentity: base.sensorIdentity, revision: base.revision, generatedAt: base.generatedAt,
            isMgDl: base.isMgDl, rules: base.rules, snoozes: [oldSnooze], snoozeAllUntil: nil)
        for kind: LibreWatchAlarmKind in [.low, .veryLow] {
            var state = LibreWatchAlarmState()
            state.use(initial)
            let id = UUID()
            let rule = try XCTUnwrap(state.accept(id: id, measuredAt: receivedAt,
                glucose: kind == .low ? 70 : 38, settings: initial,
                delegation: alarmDelegation(initial), watchOwnsSensor: true, now: receivedAt))
            func permitted(_ configuration: LibreWatchAlarmConfiguration) -> Bool {
                state.glucoseNotificationIsCurrent(readingID: id, rule: rule,
                    submittedSettings: initial, currentSettings: configuration.effectiveSettings,
                    delegation: configuration.delegation, watchOwnsSensor: true,
                    notificationsAuthorized: true, now: receivedAt)
            }
            let changedExpiry = LibreWatchAlarmSettings(sessionID: initial.sessionID,
                sensorIdentity: initial.sensorIdentity, revision: 2, generatedAt: receivedAt,
                isMgDl: initial.isMgDl, rules: initial.rules,
                snoozes: [.init(kind: .missed, until: oldSnooze.until.addingTimeInterval(1))],
                snoozeAllUntil: nil, selectiveSilenceUntil: receivedAt.addingTimeInterval(1200))
            var configuration = LibreWatchAlarmConfiguration(settings: initial,
                delegation: alarmDelegation(initial))
            XCTAssertTrue(configuration.propose(changedExpiry, session: session))
            XCTAssertFalse(permitted(configuration), "Even a one-second expiry change is not a duplicate")
            XCTAssertTrue(configuration.confirm(alarmDelegation(changedExpiry), session: session))
            XCTAssertFalse(permitted(configuration))

            let changedRules = initial.rules.map { original in
                LibreWatchAlarmRule(kind: original.kind, startMinute: original.startMinute,
                    value: original.kind == kind ? original.value + 1 : original.value,
                    enabled: original.enabled, snoozeMinutes: original.snoozeMinutes,
                    allowsSnooze: original.allowsSnooze, soundEnabled: original.soundEnabled,
                    vibrate: original.vibrate, title: original.title)
            }
            let changedRule = LibreWatchAlarmSettings(sessionID: initial.sessionID,
                sensorIdentity: initial.sensorIdentity, revision: 2, generatedAt: receivedAt,
                isMgDl: initial.isMgDl, rules: changedRules, snoozes: initial.snoozes,
                snoozeAllUntil: nil, selectiveSilenceUntil: receivedAt.addingTimeInterval(1200))
            configuration = LibreWatchAlarmConfiguration(settings: initial,
                delegation: alarmDelegation(initial))
            XCTAssertTrue(configuration.propose(changedRule, session: session))
            XCTAssertEqual(configuration.effectiveSettings?.rules, initial.rules,
                "Pending rules do not replace the confirmed rules")
            XCTAssertTrue(configuration.confirm(alarmDelegation(changedRule), session: session))
            XCTAssertFalse(permitted(configuration), "A changed confirmed rule must reject the old reply")
        }
    }

    func testLegacyWatchPauseMigrationSeparatesAutomaticReceiptFromAmbiguousLowPair() throws {
        let settings = alarmSettings()
        var state = LibreWatchAlarmState(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity)
        let end = receivedAt.addingTimeInterval(300)
        state.snoozes = [.init(kind: .low, until: end), .init(kind: .veryLow, until: end)]
        let legacy = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(legacy.snoozedUntil(.low, settings: settings), end)
        XCTAssertEqual(legacy.snoozedUntil(.veryLow, settings: settings), .distantPast)
        var explicit = legacy
        explicit.snoozeFromUser(.veryLow, until: end, at: receivedAt)
        let current = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(explicit))
        XCTAssertEqual(current.snoozedUntil(.veryLow, settings: settings), end)
        var distinct = legacy
        distinct.snoozes = [.init(kind: .low, until: end), .init(kind: .veryLow, until: end.addingTimeInterval(-15))]
        XCTAssertEqual(distinct.snoozedUntil(.veryLow, settings: settings), end.addingTimeInterval(-15))
        state.automaticThrottle = .init(kind: .low, readingID: UUID(), until: end)
        XCTAssertTrue(state.userSnoozes.isEmpty)
        XCTAssertEqual(state.candidate(glucose: 44, settings: settings, now: receivedAt)?.kind, .veryLow)
        state.snoozeFromUser(.low, until: end, at: receivedAt)
        XCTAssertEqual(state.snoozedUntil(.low, settings: settings), end)
        XCTAssertEqual(state.snoozedUntil(.veryLow, settings: settings), .distantPast)
        XCTAssertEqual(state.candidate(glucose: 44, settings: settings, now: receivedAt)?.kind, .veryLow)
    }

    func testPendingWatchRequestRechecksNewestAfterEscalationNormalStopAndTransfer() throws {
        let settings = alarmSettings()
        let delegation = alarmDelegation(settings)
        for scenario in ["worse", "normal", "user", "urgentPause", "sensor", "cancel"] {
            var state = LibreWatchAlarmState(sessionID: settings.sessionID, sensorIdentity: settings.sensorIdentity)
            var queue = WatchGlucoseDeliveryQueue()
            func accept(_ glucose: Double, _ offset: Double) -> WatchGlucoseDeliveryQueue.Candidate? {
                let id = UUID()
                let when = receivedAt.addingTimeInterval(offset)
                guard let rule = state.accept(id: id, measuredAt: when, glucose: glucose, settings: settings,
                    delegation: delegation, watchOwnsSensor: true, now: when) else { return nil }
                return .init(id: id, glucose: glucose, measuredAt: when, settings: settings, rule: rule,
                             quietGeneration: 0, silenceGeneration: 0)
            }
            let first = try XCTUnwrap(queue.enqueue(accept(70, 0)))
            XCTAssertNil(queue.enqueue(accept(69, 1)))
            let latest = try XCTUnwrap(accept(42, 2))
            XCTAssertNil(queue.enqueue(latest))
            let now = receivedAt.addingTimeInterval(4)
            if scenario == "normal" { XCTAssertNil(queue.enqueue(accept(114, 3))) }
            if scenario == "urgentPause" { state.snoozeFromUser(.veryLow, until: now.addingTimeInterval(300), at: now) }
            if scenario == "user" { state.snoozeFromUser(.low, until: now.addingTimeInterval(300), at: now) }
            if scenario == "sensor" {
                state.use(.init(sessionID: UUID(), sensorIdentity: "replaced", revision: 1,
                    generatedAt: now, isMgDl: false, rules: settings.rules, snoozes: [], snoozeAllUntil: nil))
            }
            if scenario == "cancel" { queue.cancel() }
            var echoed = settings
            echoed.automaticThrottles = [.init(kind: .low, readingID: first.id, until: now.addingTimeInterval(300))]
            func current(_ item: WatchGlucoseDeliveryQueue.Candidate) -> Bool {
                state.glucoseNotificationIsCurrent(readingID: item.id, rule: item.rule, submittedSettings: settings,
                    currentSettings: echoed, delegation: delegation, watchOwnsSensor: true,
                    notificationsAuthorized: true, now: now)
            }
            XCTAssertFalse(current(first))
            let waiting = queue.finished(first.id)
            if scenario == "worse" || scenario == "user" {
                let next = try XCTUnwrap(waiting)
                XCTAssertEqual(next.id, latest.id)
                XCTAssertTrue(current(next))
                XCTAssertEqual(queue.enqueue(next)?.rule.kind, .veryLow)
                XCTAssertNil(queue.finished(first.id))
                XCTAssertEqual(queue.submitting, latest.id)
                XCTAssertNil(state.accept(id: latest.id, measuredAt: now, glucose: 42, settings: settings,
                    delegation: delegation, watchOwnsSensor: true, now: now))
            } else {
                XCTAssertFalse(waiting.map(current) ?? false, scenario)
            }
        }
    }

    private func alarmSettings(enabled: Bool = true, snoozeAllUntil: Date? = nil) -> LibreWatchAlarmSettings {
        let rules = zip(LibreWatchAlarmKind.allCases, [60.0, 80, 180, 250, 5]).map { kind, value in
            LibreWatchAlarmRule(kind: kind, startMinute: 0, value: value, enabled: enabled,
                snoozeMinutes: 15, allowsSnooze: true, soundEnabled: false, vibrate: false, title: "Test")
        }
        return LibreWatchAlarmSettings(sessionID: session.id, sensorIdentity: session.redactedIdentity(), revision: 1,
            generatedAt: receivedAt, isMgDl: false, rules: rules, snoozes: [], snoozeAllUntil: snoozeAllUntil)
    }

    private func alarmDelegation(_ settings: LibreWatchAlarmSettings) -> LibreWatchAlarmDelegation {
        LibreWatchAlarmDelegation.confirmed(for: settings)
    }
}

extension LibreWatchValuePipelineTests {
    func testTakeoverSnapshotRequiresMatchingCalibrationBeforeWatchOwnership() throws {
        let snapshot = LibreWatchHandoffSnapshot(
            session: session,
            calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0),
            ownership: .watch,
            revision: 31
        )
        XCTAssertTrue(snapshot.canApply(after: 30))
        XCTAssertFalse(snapshot.canApply(after: 31))
        XCTAssertFalse(snapshot.canApply(after: 32))
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchHandoffSnapshot.self,
            from: JSONEncoder().encode(snapshot)), snapshot)
        XCTAssertFalse(LibreWatchHandoffSnapshot(
            session: session, calibration: nil, ownership: .watch, revision: 32
        ).isValid)
        var anotherSession = session
        anotherSession.unlockCount += 1
        let current = LibreWatchHandoffSnapshot(
            session: anotherSession, calibration: snapshot.calibration, ownership: .watch, revision: 32
        )
        XCTAssertTrue(current.isValid)
        XCTAssertEqual(current.session.unlockCount, session.unlockCount + 1)
    }

    func testPhoneReconnectsAndDelayedCounterMessageNeverRollBackUnlockCounter() {
        var prepared = session
        prepared.unlockCount = 4
        var persisted = session
        persisted.unlockCount = 7
        XCTAssertEqual(LibreWatchUnlockCounterPolicy.highest(
            incoming: 5, session: prepared, storedSession: persisted,
            activeSensorUID: session.sensorUID, activePatchInfo: session.patchInfo,
            activeCounter: 12
        ), 12)
        XCTAssertEqual(LibreWatchUnlockCounterPolicy.highest(
            incoming: 14, session: prepared, storedSession: persisted,
            activeSensorUID: session.sensorUID, activePatchInfo: session.patchInfo,
            activeCounter: 12
        ), 14)
        XCTAssertEqual(LibreWatchUnlockCounterPolicy.highest(
            incoming: 5, session: prepared, storedSession: nil,
            activeSensorUID: Data(repeating: 0, count: 8), activePatchInfo: session.patchInfo,
            activeCounter: 500
        ), 5)
    }

    func testHandoffRevisionPersistsAndRejectsDelayedOwnershipContextAfterRestart() {
        let defaults = isolatedDefaults()
        let first = LibreWatchSessionStore.nextHandoffRevision(at: receivedAt, defaults: defaults)
        let second = LibreWatchSessionStore.nextHandoffRevision(at: receivedAt.addingTimeInterval(-60), defaults: defaults)
        XCTAssertGreaterThan(second, first)
        XCTAssertEqual(LibreWatchSessionStore.loadHandoffRevision(defaults: defaults), second)
        let delayed = LibreWatchHandoffSnapshot(
            session: session, calibration: nil, ownership: .iphone, revision: first
        )
        XCTAssertFalse(delayed.canApply(after: LibreWatchSessionStore.loadHandoffRevision(defaults: defaults)))
    }

    func testWatchOutboxRetainsSubmittedPayloadUntilDurableReceiverReceipt() throws {
        let item = LibreWatchOutboxItem.reading(payload(raw: 847, previousRaw: 829, domain: .factoryNativeMGDL))
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(item, now: receivedAt)
        outbox.markSubmitted(id: item.id, at: receivedAt)
        XCTAssertEqual(outbox.items.map(\.id), [item.id])
        XCTAssertNil(outbox.nextEligible(at: receivedAt.addingTimeInterval(59)))
        let restored = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: JSONEncoder().encode(outbox))
        XCTAssertEqual(restored.nextEligible(at: receivedAt.addingTimeInterval(60))?.id, item.id)
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: true, outcome: nil))
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: false, outcome: .historyNotInserted))
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: false, outcome: .collectorUnavailable))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: true, outcome: .liveAccepted, durableReceipt: true))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: true, outcome: .historicalInserted, durableReceipt: true))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: true, outcome: .duplicate, durableReceipt: true))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: false, outcome: .wrongCalibration))
        outbox.remove(id: item.id)
        XCTAssertNil(outbox.nextEligible(at: receivedAt.addingTimeInterval(61)))
    }

    func testLegacyOutboxDecodesWithoutSubmissionMetadataAndKeepsStableIDs() throws {
        let item = LibreWatchOutboxItem.reading(payload(raw: 847, previousRaw: 829, domain: .factoryNativeMGDL))
        let legacy = try JSONSerialization.data(withJSONObject: [
            "items": try JSONSerialization.jsonObject(with: JSONEncoder().encode([item]))
        ])
        let outbox = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: legacy)
        XCTAssertEqual(outbox.nextEligible(at: receivedAt)?.id, item.id)
        XCTAssertNil(outbox.lastSubmittedAt)
        XCTAssertNil(outbox.capacityDroppedReadings)
        XCTAssertNil(outbox.capacityDroppedDiagnostics)
        XCTAssertNil(outbox.capacityDroppedCommands)
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldRetryReadingAsQueued(after: .outOfOrder))
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.isTerminal(.outOfOrder))
    }

    func testDiagnosticJournalSeparatesConfirmedRotationFromUnacknowledgedLoss() throws {
        var journal = LibreWatchDiagnosticJournal()
        for index in 0 ..< 160 {
            let date = receivedAt.addingTimeInterval(Double(index))
            let event = LibreWatchDiagnosticEvent(kind: .coreBluetoothCallback,
                watchTimestamp: date, trigger: "didConnect", sessionID: session.id, appBuild: "4252")
            _ = journal.append(event, at: date)
            journal.markHandedToWatchConnectivity(eventID: event.eventID, at: date)
            journal.markAcknowledgedByPhone(eventID: event.eventID, at: date.addingTimeInterval(0.5))
        }
        XCTAssertGreaterThan(journal.droppedCount, 0)
        XCTAssertEqual(journal.unacknowledgedDropCount ?? 0, 0)
        for index in 160 ..< 320 {
            _ = journal.append(LibreWatchDiagnosticEvent(kind: .disconnected,
                sessionID: UUID(), appBuild: "4252"), at: receivedAt.addingTimeInterval(Double(index)))
        }
        XCTAssertGreaterThan(journal.unacknowledgedDropCount ?? 0, 0)
        let restored = try JSONDecoder().decode(LibreWatchDiagnosticJournal.self,
            from: JSONEncoder().encode(journal))
        XCTAssertEqual(restored.unacknowledgedDropCount, journal.unacknowledgedDropCount)
        XCTAssertFalse(restored.pendingEvents().isEmpty)
        XCTAssertTrue(restored.entries.allSatisfy { $0.event.appBuild == "4252" })
    }

    func testSessionChangeKeepsPendingDiagnosticsButNeverOldSensorReadings() {
        let diagnostic = LibreWatchOutboxItem.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: Data("{}".utf8), createdAt: receivedAt)
        let reading = LibreWatchOutboxItem.reading(payload(raw: 847, previousRaw: 829, domain: .factoryNativeMGDL))
        var outbox = LibreWatchConnectivityOutbox()
        outbox.enqueue(diagnostic, now: receivedAt)
        outbox.enqueue(reading, now: receivedAt)
        outbox.retain(sessionID: UUID())
        XCTAssertEqual(outbox.items.map(\.id), [diagnostic.id])
    }

    func testOldPhoneSuccessDoesNotAcknowledgeReadingOrDiagnosticStorage() throws {
        let reading = LibreWatchOutboxItem.reading(payload(raw: 847, previousRaw: 829, domain: .factoryNativeMGDL))
        let event = LibreWatchDiagnosticEvent(kind: .recoveryStarted, watchTimestamp: receivedAt, sessionID: session.id)
        let diagnostic = LibreWatchOutboxItem.command(.reportDiagnostic, sessionID: session.id,
            diagnosticEvent: try JSONEncoder().encode(event), id: try XCTUnwrap(event.eventID), createdAt: receivedAt)
        let counter = LibreWatchOutboxItem.command(.updateUnlockCounter, sessionID: session.id,
            unlockCounter: 42, createdAt: receivedAt)
        var outbox = LibreWatchConnectivityOutbox()
        for item in [reading, diagnostic] {
            outbox.enqueue(item, now: receivedAt)
            let oldOutcome: LibreWatchDeliveryOutcome? = item.kind == .reading ? .liveAccepted : nil
            XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: true, outcome: oldOutcome))
            XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item, success: true, outcome: oldOutcome, durableReceipt: false))
            outbox.markSubmitted(id: item.id, at: receivedAt)
        }
        let restored = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: JSONEncoder().encode(outbox))
        XCTAssertEqual(Set(restored.items.map(\.id)), Set([reading.id, diagnostic.id]))
        XCTAssertNotNil(restored.nextEligible(at: receivedAt.addingTimeInterval(60)))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(reading, success: true, outcome: .liveAccepted, durableReceipt: true))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(diagnostic, success: true, outcome: nil, durableReceipt: true))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(counter, success: true, outcome: nil))
        XCTAssertFalse(LibreWatchConnectivityDeliveryPolicy.shouldFinish(diagnostic, success: false, outcome: nil))
        XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(diagnostic, success: false, outcome: .invalidPayload))
    }
}

extension LibreWatchValuePipelineTests {
    func testObservedDisconnectedClearsStaleReceptionWithoutContinuousExecution() {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        let generation = timing.generation

        XCTAssertTrue(timing.observeLink(
            connected: false, connecting: false, hasReceptionState: true,
            at: receivedAt.addingTimeInterval(93), applicationIsActive: false,
            executionIsAvailable: false
        ))
        XCTAssertNotEqual(timing.generation, generation)
        XCTAssertNil(timing.phase)
        XCTAssertNil(timing.deadline)
    }

    func testCancellationDoesNotGrantRecoveryForPhoneOwnership() {
        var timing = LibreWatchConnectionTiming()
        timing.receivedPacketOrEnabledNotifications(at: receivedAt)
        timing.beginCancellation(at: receivedAt.addingTimeInterval(93))

        XCTAssertFalse(timing.observeLink(
            connected: false, connecting: false, hasReceptionState: true,
            at: receivedAt.addingTimeInterval(93.1), applicationIsActive: false,
            executionIsAvailable: false
        ))
        XCTAssertEqual(timing.phase, .cancelling)
        XCTAssertEqual(LibreWatchLifecyclePolicy.disconnectRecoveryAction(
            isDeliberate: true, systemIsReconnecting: false, ownership: .iphone
        ), .finishDeliberateDisconnect)
        for ownership in [LibreWatchOwnership.iphone, .releasingToPhone, .releasingToWatch, .recovery] {
            XCTAssertFalse(LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(ownership: ownership))
            XCTAssertEqual(LibreWatchLifecyclePolicy.disconnectRecoveryAction(
                isDeliberate: false, systemIsReconnecting: false, ownership: ownership
            ), .noAdditionalWork)
        }
    }
}

extension LibreWatchValuePipelineTests {
    private enum OutboxFileTestError: Error { case injectedWriteFailure }

    private func submissionCache(_ reading: LibreWatchDirectReadingPayload,
                                 confirmed: Bool? = nil) -> LibreWatchPersistedDirectReading {
        LibreWatchPersistedDirectReading(sessionID: session.id, sensorIdentity: session.redactedIdentity(),
            sourceReading: reading, displayedGlucoseMGDL: 100, displayedTrendMGDLPerMinute: nil,
            calibrationRevision: reading.calibrationRevision, queuePersistenceConfirmed: confirmed)
    }

    func testSubmissionCommitsRealOutboxBeforePublishingAndAllowsDiagnosticReads() throws {
        let fixture = try outboxFileFixture()
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        var outbox = try store.load(at: receivedAt)
        var acceptance = LibreWatchReadingAcceptancePolicy()
        var published = 0
        for index in 0..<3 {
            let now = receivedAt.addingTimeInterval(Double(index) * 60)
            let reading = try XCTUnwrap(fileOutboxReading(index, at: now).reading)
            XCTAssertTrue(LibreWatchReadingSubmission.receive(reading, sessionID: session.id,
                acceptance: acceptance, outbox: outbox, at: now,
                persist: { pending in
                    do { try store.prepareForDelivery(&pending, sessionID: self.session.id, at: now); return true }
                    catch { XCTFail("Unexpected persistence failure: \(error)"); return false }
                }, publishLocally: { commit in
                    // Use the same value-copy boundary as WatchStateModel, including reads
                    // during publication: no inout property may remain exclusively borrowed.
                    outbox = commit.outbox
                    acceptance = commit.acceptance
                    XCTAssertEqual(commit.persistence, .durable)
                    XCTAssertTrue(acceptance.acceptedPayloadIDs.contains(reading.id))
                    let restarted = try? LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
                        defaults: fixture.defaults).load(at: now)
                    XCTAssertEqual(restarted, outbox, "Publication must follow the real file commit")
                    LibreWatchSessionStore.saveReading(self.submissionCache(reading, confirmed: true), defaults: fixture.defaults)
                    published += 1
                }))
        }
        XCTAssertEqual(published, 3)
        XCTAssertEqual(outbox.items.count, 3)
        XCTAssertEqual(LibreWatchSessionStore.loadReading(defaults: fixture.defaults)?.queuePersistenceConfirmed, true)
    }

    func testSubmissionRestartBetweenQueueAndDisplayCacheRecoversNewestReading() throws {
        let fixture = try outboxFileFixture()
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        let old = try XCTUnwrap(fileOutboxReading(0, at: receivedAt).reading)
        LibreWatchSessionStore.saveReading(submissionCache(old, confirmed: true), defaults: fixture.defaults)
        let now = receivedAt.addingTimeInterval(60)
        let newest = try XCTUnwrap(fileOutboxReading(1, at: now).reading)
        let outbox = try store.load(at: now)
        XCTAssertTrue(LibreWatchReadingSubmission.receive(newest, sessionID: session.id,
            acceptance: LibreWatchReadingAcceptancePolicy(), outbox: outbox, at: now,
            persist: { pending in
                do { try store.prepareForDelivery(&pending, sessionID: self.session.id, at: now); return true }
                catch { XCTFail("Unexpected persistence failure: \(error)"); return false }
            }, publishLocally: { _ in
                // Stop at the production publication boundary; deliberately no cache write.
            }))
        let restarted = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        let restored = try XCTUnwrap(LibreWatchReadingSubmission.restore(
            cached: LibreWatchSessionStore.loadReading(defaults: fixture.defaults),
            outbox: try restarted.load(at: now), session: session,
            calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0), at: now,
            persist: { pending in (try? restarted.prepareForDelivery(&pending, sessionID: self.session.id, at: now)) != nil }))
        XCTAssertEqual(restored.reading, newest)
        XCTAssertEqual(restored.persistence, .durable)
        XCTAssertEqual(restored.outbox.items.map(\.id), [newest.id])
    }

    func testSubmissionRepairsLegacyAndFailedWriteCacheOnceWithoutChangingID() throws {
        for confirmed: Bool? in [nil, false] {
            let fixture = try outboxFileFixture()
            let reading = try XCTUnwrap(fileOutboxReading(0, at: receivedAt).reading)
            let original = submissionCache(reading, confirmed: confirmed)
            let encoded = try JSONEncoder().encode(original)
            if confirmed == nil {
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
                XCTAssertNil(json["queuePersistenceConfirmed"], "Old v2 cache needs no migration")
            }
            let cached = try JSONDecoder().decode(LibreWatchPersistedDirectReading.self, from: encoded)
            for _ in 0..<2 {
                let restarted = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
                let restored = try XCTUnwrap(LibreWatchReadingSubmission.restore(cached: cached,
                    outbox: try restarted.load(at: receivedAt), session: session,
                    calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0), at: receivedAt,
                    persist: { pending in
                        (try? restarted.prepareForDelivery(&pending, sessionID: self.session.id, at: self.receivedAt)) != nil
                    }))
                XCTAssertEqual(restored.reading, reading)
                XCTAssertEqual(restored.outbox.items.map(\.id), [reading.id])
                XCTAssertEqual(restored.persistence, .durable)
            }
        }
    }

    func testSubmissionConfirmedAndAcknowledgedCacheIsNotRequeuedOnRestart() throws {
        let reading = try XCTUnwrap(fileOutboxReading(0, at: receivedAt).reading)
        let restored = try XCTUnwrap(LibreWatchReadingSubmission.restore(
            cached: submissionCache(reading, confirmed: true), outbox: LibreWatchConnectivityOutbox(),
            session: session, calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0),
            at: receivedAt, persist: { _ in true }))
        XCTAssertEqual(restored.reading, reading)
        XCTAssertTrue(restored.outbox.items.isEmpty)
        XCTAssertEqual(restored.persistence, .durable)
    }

    func testSubmissionFailedWriteKeepsRAMAndClinicalPublicationThenRetries() throws {
        let fixture = try outboxFileFixture()
        var failWrite = false
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { data, url in
            if failWrite { throw OutboxFileTestError.injectedWriteFailure }
            try data.write(to: url, options: .atomic)
        }
        var outbox = try store.load(at: receivedAt)
        outbox.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        try store.save(outbox)
        let before = try Data(contentsOf: fixture.fileURL)
        failWrite = true
        let now = receivedAt.addingTimeInterval(60)
        let reading = try XCTUnwrap(fileOutboxReading(1, at: now).reading)
        var published = 0
        XCTAssertTrue(LibreWatchReadingSubmission.receive(reading, sessionID: session.id,
            acceptance: LibreWatchReadingAcceptancePolicy(), outbox: outbox, at: now,
            persist: { pending in (try? store.prepareForDelivery(&pending, sessionID: self.session.id, at: now)) != nil },
            publishLocally: { commit in
                outbox = commit.outbox
                XCTAssertEqual(commit.persistence, .pendingWrite)
                XCTAssertNotNil(commit.persistence.issue)
                LibreWatchSessionStore.saveReading(self.submissionCache(reading, confirmed: false), defaults: fixture.defaults)
                published += 1 // Local clinical path is not disabled by phone/disk availability.
            }))
        XCTAssertEqual(published, 1)
        XCTAssertEqual(try Data(contentsOf: fixture.fileURL), before)
        XCTAssertEqual(outbox.items.count, 2)
        XCTAssertEqual(LibreWatchSessionStore.loadReading(defaults: fixture.defaults)?.queuePersistenceConfirmed, false)
        failWrite = false
        try store.prepareForDelivery(&outbox, sessionID: session.id, at: now)
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: now), outbox)
        XCTAssertEqual(published, 1, "Persistence retry must not publish or alarm again")
    }

    func testSubmissionRestartRepairsLatestCachedReadingAfterQueueWriteFailure() throws {
        let fixture = try outboxFileFixture()
        let reading = try XCTUnwrap(fileOutboxReading(0, at: receivedAt).reading)
        let failed = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { _, _ in
            throw OutboxFileTestError.injectedWriteFailure
        }
        let empty = try failed.load(at: receivedAt)
        XCTAssertTrue(LibreWatchReadingSubmission.receive(reading, sessionID: session.id,
            acceptance: LibreWatchReadingAcceptancePolicy(), outbox: empty, at: receivedAt,
            persist: { pending in (try? failed.prepareForDelivery(&pending, sessionID: self.session.id)) != nil },
            publishLocally: { commit in
                LibreWatchSessionStore.saveReading(self.submissionCache(reading,
                    confirmed: commit.persistence == .durable), defaults: fixture.defaults)
            }))
        let restarted = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        let restored = try XCTUnwrap(LibreWatchReadingSubmission.restore(
            cached: LibreWatchSessionStore.loadReading(defaults: fixture.defaults), outbox: try restarted.load(at: receivedAt),
            session: session, calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0), at: receivedAt,
            persist: { pending in (try? restarted.prepareForDelivery(&pending, sessionID: self.session.id)) != nil }))
        XCTAssertEqual(restored.outbox.items.map(\.id), [reading.id])
        XCTAssertEqual(restored.persistence, .durable)
    }

    func testSubmissionDuplicateOutOfOrderAndWrongSessionDoNotPersistOrPublish() throws {
        let reading = try XCTUnwrap(fileOutboxReading(1, at: receivedAt).reading)
        var acceptance = LibreWatchReadingAcceptancePolicy()
        acceptance.reset(for: session.id, seeding: reading)
        let older = try XCTUnwrap(fileOutboxReading(0, at: receivedAt.addingTimeInterval(-60)).reading)
        for (candidate, expectedSession) in [(reading, session.id), (older, session.id), (reading, UUID())] {
            XCTAssertFalse(LibreWatchReadingSubmission.receive(candidate, sessionID: expectedSession,
                acceptance: acceptance, outbox: LibreWatchConnectivityOutbox(), at: receivedAt,
                persist: { _ in XCTFail("Rejected reading must not write"); return true },
                publishLocally: { _ in XCTFail("Rejected reading must not publish/alert") }))
        }
    }

    func testSubmissionRestorePreservesSessionCalibrationAndAgeBounds() throws {
        let reading = try XCTUnwrap(fileOutboxReading(0, at: receivedAt).reading)
        let cached = submissionCache(reading)
        var queue = LibreWatchConnectivityOutbox()
        queue.enqueue(.reading(reading), now: receivedAt)
        let newerCalibration = calibration(type: .fixedSlope, slope: 1, intercept: 0, revision: 11)
        let wrongSession = LibreWatchDirectSession(id: UUID(), createdAt: session.createdAt,
            sensorUID: session.sensorUID, patchInfo: session.patchInfo, sensorSerialNumber: session.sensorSerialNumber,
            sensorTypeRawValue: session.sensorTypeRawValue, expectedPeripheralName: session.expectedPeripheralName,
            unlockCode: session.unlockCode, unlockCount: session.unlockCount, algorithmParameters: session.algorithmParameters)
        XCTAssertNil(LibreWatchReadingSubmission.restore(cached: cached, outbox: queue, session: wrongSession,
            calibration: newerCalibration, at: receivedAt, persist: { _ in XCTFail("Wrong session"); return true }))
        // Display recalculation is still allowed; repair must not insert across calibration revisions.
        let recalibrated = try XCTUnwrap(LibreWatchReadingSubmission.restore(cached: cached,
            outbox: LibreWatchConnectivityOutbox(), session: session, calibration: newerCalibration,
            at: receivedAt, persist: { _ in true }))
        XCTAssertTrue(recalibrated.outbox.items.isEmpty)
        let expired = try XCTUnwrap(LibreWatchReadingSubmission.restore(cached: cached, outbox: queue, session: session,
            calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0),
            at: receivedAt.addingTimeInterval(LibreWatchConnectivityOutbox.maximumAge + 1), persist: { _ in true }))
        XCTAssertTrue(expired.outbox.items.isEmpty)
        XCTAssertEqual(expired.reading.receivedAt, reading.receivedAt, "Do not freshen stale display timestamps")
        XCTAssertEqual(expired.persistence, .notRetained)
    }

    func testSubmissionRestoreSelectsNewerFileReadingAfterInitialReadFailure() throws {
        let fixture = try outboxFileFixture()
        let old = try XCTUnwrap(fileOutboxReading(0, at: receivedAt).reading)
        let now = receivedAt.addingTimeInterval(60)
        let newer = try XCTUnwrap(fileOutboxReading(1, at: now).reading)
        let firstStore = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        var onDisk = try firstStore.load(at: now)
        XCTAssertTrue(onDisk.enqueue(.reading(newer), now: now))
        try firstStore.save(onDisk)

        var readFails = true
        let recoveringStore = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults,
            reader: { url in
                if readFails { throw CocoaError(.fileReadNoPermission) }
                return try Data(contentsOf: url)
            })
        XCTAssertThrowsError(try recoveringStore.load(at: now))
        readFails = false
        let restored = try XCTUnwrap(LibreWatchReadingSubmission.restore(
            cached: submissionCache(old, confirmed: true),
            outbox: LibreWatchConnectivityOutbox(),
            session: session,
            calibration: calibration(type: .fixedSlope, slope: 1, intercept: 0),
            at: now,
            persist: { pending in
                (try? recoveringStore.prepareForDelivery(&pending, sessionID: self.session.id, at: now)) != nil
            }))
        XCTAssertEqual(restored.reading.id, newer.id)
        XCTAssertEqual(restored.outbox.items.map(\.id), [newer.id])
        XCTAssertEqual(restored.persistence, .durable)
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: now), restored.outbox)
    }

    private func outboxFileFixture() throws -> (fileURL: URL, defaults: UserDefaults) {
        let identifier = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LibreWatchOutboxFileTests-\(identifier)", isDirectory: true)
        let suiteName = "LibreWatchOutboxFileTests.\(identifier)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        return (directory.appendingPathComponent("queue/outbox-v2.json"), defaults)
    }

    private func fileOutboxReading(_ index: Int, at date: Date) -> LibreWatchOutboxItem {
        .reading(payload(id: outboxFixtureID(index), raw: 847, previousRaw: 829,
            domain: .xDripRawGlucose, sensorTime: UInt16(1_000 + index), at: date))
    }

    func testFileOutboxRestartsAfterEveryReadingAndDurableAcknowledgement() throws {
        let fixture = try outboxFileFixture()
        var expected = LibreWatchConnectivityOutbox()
        for index in 0..<12 {
            let now = receivedAt.addingTimeInterval(Double(index) * 60)
            let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
            var restored = try store.load(at: now)
            XCTAssertEqual(restored, expected)
            let item = fileOutboxReading(index, at: now)
            XCTAssertTrue(restored.enqueue(item, now: now))
            restored.markSubmitted(id: item.id, at: now)
            try store.save(restored)
            expected = restored
            XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
                defaults: fixture.defaults).load(at: now), expected,
                "Every reading is durable before another frame or batching interval")
        }

        let now = receivedAt.addingTimeInterval(12 * 60)
        for id in expected.items.map(\.id) {
            let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
            var restored = try store.load(at: now)
            let item = try XCTUnwrap(restored.items.first { $0.id == id })
            XCTAssertTrue(LibreWatchConnectivityDeliveryPolicy.shouldFinish(item,
                success: true, outcome: .historicalInserted, durableReceipt: true))
            restored.remove(id: id)
            try store.save(restored)
            expected = restored
            let restarted = try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
                defaults: fixture.defaults).load(at: now)
            XCTAssertEqual(restarted, expected)
            XCTAssertNil(restarted.lastSubmittedAt?[id])
        }
        XCTAssertTrue(expected.items.isEmpty)
        XCTAssertNil(expected.didPrioritizeLatestReading)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.fileURL.path),
            "An acknowledged empty queue remains an authoritative durable snapshot")
    }

    func testFileOutboxMigratesLegacyOnlyAfterFirstSuccessfulFileCommit() throws {
        let fixture = try outboxFileFixture()
        var legacy = LibreWatchConnectivityOutbox()
        let item = fileOutboxReading(0, at: receivedAt)
        legacy.enqueue(item, now: receivedAt)
        legacy.markSubmitted(id: item.id, at: receivedAt)
        let legacyData = try JSONEncoder().encode(legacy)
        fixture.defaults.set(legacyData, forKey: LibreWatchMessageKey.persistedOutbox)
        var writeCount = 0
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { data, url in
            writeCount += 1
            XCTAssertEqual(fixture.defaults.data(forKey: LibreWatchMessageKey.persistedOutbox), legacyData,
                "The migration source survives until the file commit succeeds")
            try data.write(to: url, options: .atomic)
        }
        let loaded = try store.load(at: receivedAt.addingTimeInterval(10))
        XCTAssertEqual(loaded, legacy)
        XCTAssertEqual(writeCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.fileURL.path))
        try store.save(loaded)
        XCTAssertEqual(writeCount, 1)
        XCTAssertNil(fixture.defaults.data(forKey: LibreWatchMessageKey.persistedOutbox))
        try store.save(loaded)
        XCTAssertEqual(writeCount, 1, "An identical successful snapshot needs no second write")
        let restarted = try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt.addingTimeInterval(10))
        XCTAssertEqual(restarted, legacy)
        XCTAssertNil(restarted.nextEligible(at: receivedAt.addingTimeInterval(59)))
        XCTAssertEqual(restarted.nextEligible(at: receivedAt.addingTimeInterval(60))?.id, item.id)
    }

    func testFileOutboxMigrationWriteFailureRetainsLegacyAndRetriesIdenticalSnapshot() throws {
        let fixture = try outboxFileFixture()
        var legacy = LibreWatchConnectivityOutbox()
        legacy.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        let legacyData = try JSONEncoder().encode(legacy)
        fixture.defaults.set(legacyData, forKey: LibreWatchMessageKey.persistedOutbox)
        var shouldFail = true
        var writeCount = 0
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { data, url in
            writeCount += 1
            if shouldFail { throw OutboxFileTestError.injectedWriteFailure }
            try data.write(to: url, options: .atomic)
        }
        let loaded = try store.load(at: receivedAt)
        XCTAssertThrowsError(try store.save(loaded))
        XCTAssertEqual(writeCount, 1)
        XCTAssertEqual(fixture.defaults.data(forKey: LibreWatchMessageKey.persistedOutbox), legacyData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.fileURL.path))
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt), legacy)

        shouldFail = false
        try store.save(loaded)
        XCTAssertEqual(writeCount, 2, "The failed snapshot was never cached as durable")
        XCTAssertNil(fixture.defaults.data(forKey: LibreWatchMessageKey.persistedOutbox))
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt), legacy)
    }

    func testDiagnosticCallbackBatchSurvivesOutboxWriteFailureAndReplaysOnceInOrder() throws {
        let fixture = try outboxFileFixture()
        let firstID = UUID()
        let secondID = UUID()
        let events = [
            LibreWatchDiagnosticEvent(
                eventID: firstID, kind: .coreBluetoothCallback,
                watchTimestamp: receivedAt, trigger: "didConnect"
            ),
            LibreWatchDiagnosticEvent(
                eventID: secondID, kind: .bluetoothAction,
                watchTimestamp: receivedAt, trigger: "freshConnectionSetup",
                bluetoothAction: "discoverServices"
            )
        ]
        var journal = LibreWatchDiagnosticJournal()
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertEqual(LibreWatchDiagnosticBatch.stage(
            events,
            fallbackSessionID: session.id,
            journal: &journal,
            outbox: &outbox,
            at: receivedAt
        ), [firstID, secondID])
        XCTAssertEqual(journal.entries.compactMap { $0.event.eventID }, [firstID, secondID])
        XCTAssertEqual(outbox.items.map(\.id), [firstID, secondID])
        XCTAssertEqual(LibreWatchDiagnosticBatch.stage(
            events,
            fallbackSessionID: session.id,
            journal: &journal,
            outbox: &outbox,
            at: receivedAt
        ), [])
        XCTAssertEqual(outbox.items.map(\.id), [firstID, secondID])

        LibreWatchSessionStore.saveDiagnosticJournal(
            journal, defaults: fixture.defaults, at: receivedAt
        )
        let failingStore = LibreWatchOutboxFileStore(
            fileURL: fixture.fileURL,
            defaults: fixture.defaults,
            writer: { _, _ in throw OutboxFileTestError.injectedWriteFailure }
        )
        _ = try failingStore.load(at: receivedAt)
        XCTAssertThrowsError(try failingStore.save(outbox))

        let restoredJournal = LibreWatchSessionStore.loadDiagnosticJournal(
            defaults: fixture.defaults, at: receivedAt
        )
        var restartedOutbox = LibreWatchConnectivityOutbox()
        XCTAssertEqual(LibreWatchDiagnosticBatch.replayPending(
            journal: restoredJournal,
            outbox: &restartedOutbox,
            at: receivedAt.addingTimeInterval(1)
        ), [firstID, secondID])
        XCTAssertEqual(restartedOutbox.items.map(\.id), [firstID, secondID])
        XCTAssertEqual(LibreWatchDiagnosticBatch.replayPending(
            journal: restoredJournal,
            outbox: &restartedOutbox,
            at: receivedAt.addingTimeInterval(1)
        ), [])
        XCTAssertEqual(restartedOutbox.items.map(\.id), [firstID, secondID])
    }

    func testDiagnosticJournalValidationCacheDoesNotPersistOrHideExpiryAfterRestart() throws {
        var journal = LibreWatchDiagnosticJournal()
        let expiringID = UUID()
        let retainedID = UUID()
        let earlier = receivedAt.addingTimeInterval(-LibreWatchDiagnosticJournal.maximumAge + 1)
        _ = journal.append(LibreWatchDiagnosticEvent(eventID: expiringID,
            kind: .disconnected, watchTimestamp: earlier, sessionID: session.id), at: earlier)
        _ = journal.append(LibreWatchDiagnosticEvent(eventID: retainedID,
            kind: .recoverySucceeded, watchTimestamp: receivedAt, sessionID: session.id), at: receivedAt)
        journal.prune(at: receivedAt)

        let data = try JSONEncoder().encode(journal)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["encodedSizeIsValidated"])
        var restarted = try JSONDecoder().decode(LibreWatchDiagnosticJournal.self, from: data)
        XCTAssertEqual(restarted, journal, "Execution-only validation state does not change stored evidence equality")
        restarted.prune(at: receivedAt)
        XCTAssertEqual(restarted, journal)
        restarted.prune(at: receivedAt.addingTimeInterval(2))
        XCTAssertEqual(restarted.entries.compactMap { $0.event.eventID }, [retainedID])
        XCTAssertEqual(restarted.droppedCount, journal.droppedCount + 1)
        XCTAssertEqual(restarted.unacknowledgedDropCount, 1)
    }

    func testDiagnosticJournalRevalidatesLegacyDecodeAndAllDeliveryMetadataGrowth() throws {
        var journal = LibreWatchDiagnosticJournal()
        for index in 0..<180 {
            let result = journal.append(LibreWatchDiagnosticEvent(kind: .coreBluetoothCallback,
                watchTimestamp: receivedAt, trigger: "didConnect", sessionID: session.id,
                actionReason: String(repeating: "x", count: 500)), at: receivedAt)
            XCTAssertTrue(result.inserted)
            XCTAssertEqual(result.event.journalDroppedCount, journal.droppedCount)
            XCTAssertEqual(result.event.journalUnacknowledgedDropCount, journal.unacknowledgedDropCount ?? 0)
            XCTAssertLessThanOrEqual(try JSONEncoder().encode(journal).count,
                LibreWatchDiagnosticJournal.maximumEncodedBytes, "Append \(index) includes its final rotation counters")
        }
        let droppedBeforeMetadata = journal.droppedCount
        let ids = journal.entries.compactMap { $0.event.eventID }
        for id in ids {
            journal.markHandedToWatchConnectivity(eventID: id, at: receivedAt.addingTimeInterval(1))
            XCTAssertLessThanOrEqual(try JSONEncoder().encode(journal).count,
                LibreWatchDiagnosticJournal.maximumEncodedBytes)
            journal.markAcknowledgedByPhone(eventID: id, outcome: String(repeating: "a", count: 64),
                at: receivedAt.addingTimeInterval(2))
            XCTAssertLessThanOrEqual(try JSONEncoder().encode(journal).count,
                LibreWatchDiagnosticJournal.maximumEncodedBytes)
        }
        XCTAssertGreaterThan(journal.droppedCount, droppedBeforeMetadata,
            "Acknowledgement and handoff fields must be included in the byte limit")

        let encoded = try JSONEncoder().encode(journal)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let entry = try XCTUnwrap((legacy["entries"] as? [[String: Any]])?.last)
        legacy["entries"] = Array(repeating: entry, count: 256)
        legacy.removeValue(forKey: "unacknowledgedDropCount")
        legacy["encodedSizeIsValidated"] = true // Unknown external keys cannot bypass fresh validation.
        let oversized = try JSONSerialization.data(withJSONObject: legacy)
        XCTAssertGreaterThan(oversized.count, LibreWatchDiagnosticJournal.maximumEncodedBytes)
        var restored = try JSONDecoder().decode(LibreWatchDiagnosticJournal.self, from: oversized)
        XCTAssertNil(restored.unacknowledgedDropCount)
        restored.prune(at: receivedAt.addingTimeInterval(3))
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(restored).count,
            LibreWatchDiagnosticJournal.maximumEncodedBytes)
    }

    func testDiagnosticReplayRetainsExistingPayloadAndRetryBackoff() throws {
        let ids = [UUID(), UUID(), UUID()]
        let events = ids.map { LibreWatchDiagnosticEvent(eventID: $0, kind: .coreBluetoothCallback,
            watchTimestamp: receivedAt, trigger: "didConnect", sessionID: session.id) }
        var journal = LibreWatchDiagnosticJournal()
        var outbox = LibreWatchConnectivityOutbox()
        XCTAssertEqual(LibreWatchDiagnosticBatch.stage(events, fallbackSessionID: session.id,
            journal: &journal, outbox: &outbox, at: receivedAt), ids)
        outbox.markSubmitted(id: ids[0], at: receivedAt)
        outbox.markSubmitted(id: ids[2], at: receivedAt)
        let first = try XCTUnwrap(outbox.items.first { $0.id == ids[0] })
        outbox.remove(id: ids[1]) // Journal-first commit followed by an incomplete outbox snapshot.
        let replayAt = receivedAt.addingTimeInterval(2)
        XCTAssertEqual(LibreWatchDiagnosticBatch.replayPending(journal: journal,
            outbox: &outbox, at: replayAt), [ids[1]])
        XCTAssertEqual(outbox.items.first { $0.id == ids[0] }, first)
        XCTAssertEqual(outbox.lastSubmittedAt?[ids[0]], receivedAt)
        XCTAssertEqual(Set(outbox.items.map(\.id)), Set(ids))
        XCTAssertEqual(LibreWatchDiagnosticBatch.replayPending(journal: journal,
            outbox: &outbox, at: replayAt), [])
        outbox.markSubmitted(id: ids[1], at: replayAt)
        XCTAssertNil(outbox.nextEligible(at: receivedAt.addingTimeInterval(59)))
        XCTAssertEqual(outbox.nextEligible(at: receivedAt.addingTimeInterval(60))?.id, ids[0])
    }

    func testDiagnosticDeliveryCoalescesUntilItsScheduledOpportunityRuns() {
        var scheduled: [() -> Void] = []
        var deliveries = 0
        let scheduler = LibreWatchDiagnosticDeliveryScheduler(schedule: { scheduled.append($0) })
        for _ in 0..<10 { scheduler.request { deliveries += 1 } }
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(deliveries, 0)
        scheduled.removeFirst()()
        XCTAssertEqual(deliveries, 1)
        scheduler.request { deliveries += 1 }
        XCTAssertEqual(scheduled.count, 1)
        scheduled.removeFirst()()
        XCTAssertEqual(deliveries, 2)
    }

    func testDiagnosticDeliveryReentrantRequestGetsTheNextOpportunity() {
        var scheduled: [() -> Void] = []
        var deliveries = 0
        let scheduler = LibreWatchDiagnosticDeliveryScheduler(schedule: { scheduled.append($0) })
        scheduler.request {
            deliveries += 1
            scheduler.request { deliveries += 1 }
        }
        scheduled.removeFirst()()
        XCTAssertEqual(deliveries, 1)
        XCTAssertEqual(scheduled.count, 1)
        scheduled.removeFirst()()
        XCTAssertEqual(deliveries, 2)
    }

    func testDiagnosticDeliveryMayWaitWhileCommittedBatchSurvivesRestart() throws {
        let fixture = try outboxFileFixture()
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        var outbox = try store.load(at: receivedAt)
        var journal = LibreWatchDiagnosticJournal()
        let event = LibreWatchDiagnosticEvent(kind: .disconnected, watchTimestamp: receivedAt,
            sessionID: session.id)
        let ids = LibreWatchDiagnosticBatch.stage([event], fallbackSessionID: session.id,
            journal: &journal, outbox: &outbox, at: receivedAt)
        LibreWatchSessionStore.saveDiagnosticJournal(journal, defaults: fixture.defaults, at: receivedAt)
        try store.save(outbox)
        var scheduled: [() -> Void] = []
        var deliveries = 0
        let scheduler = LibreWatchDiagnosticDeliveryScheduler(schedule: { scheduled.append($0) })
        scheduler.request { deliveries += 1 }

        // Do not execute the queued closure: model suspension immediately after the callback.
        XCTAssertEqual(deliveries, 0)
        XCTAssertEqual(scheduled.count, 1)
        let restoredJournal = LibreWatchSessionStore.loadDiagnosticJournal(
            defaults: fixture.defaults, at: receivedAt.addingTimeInterval(1))
        let restoredOutbox = try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt.addingTimeInterval(1))
        XCTAssertEqual(restoredJournal.pendingEvents().compactMap(\.eventID), ids)
        XCTAssertEqual(restoredOutbox.items.map(\.id), ids)
    }

    func testDiagnosticRepeatedPruneAndReplayPreservesSyntheticPendingBatch() {
        var journal = LibreWatchDiagnosticJournal()
        var outbox = LibreWatchConnectivityOutbox()
        let events = (0..<64).map { index in
            LibreWatchDiagnosticEvent(kind: .coreBluetoothCallback, watchTimestamp: receivedAt,
                trigger: "syntheticCallback\(index)", sessionID: session.id, appBuild: "synthetic")
        }
        XCTAssertEqual(LibreWatchDiagnosticBatch.stage(events, fallbackSessionID: session.id,
            journal: &journal, outbox: &outbox, at: receivedAt).count, 64)
        let originalJournal = journal
        let originalOutbox = outbox
        let started = ProcessInfo.processInfo.systemUptime
        var replayedCount = 0
        for _ in 0..<100 {
            journal.prune(at: receivedAt)
            replayedCount += LibreWatchDiagnosticBatch.replayPending(journal: journal,
                outbox: &outbox, at: receivedAt).count
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        print("Synthetic diagnostic benchmark: 64 pending events, 100 prune/replay passes, \(elapsed) seconds")
        XCTAssertEqual(replayedCount, 0)
        XCTAssertEqual(journal, originalJournal)
        XCTAssertEqual(outbox, originalOutbox)
    }

    func testFileOutboxFailedReplacementPreservesPreviousFileAndDoesNotAdvanceCache() throws {
        let fixture = try outboxFileFixture()
        var shouldFail = false
        var writeCount = 0
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { data, url in
            writeCount += 1
            if shouldFail { throw OutboxFileTestError.injectedWriteFailure }
            try data.write(to: url, options: .atomic)
        }
        var outbox = try store.load(at: receivedAt)
        outbox.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        try store.save(outbox)
        let previousFile = try Data(contentsOf: fixture.fileURL)
        let previousOutbox = outbox
        try store.save(outbox)
        XCTAssertEqual(writeCount, 1)

        outbox.enqueue(fileOutboxReading(1, at: receivedAt.addingTimeInterval(60)),
            now: receivedAt.addingTimeInterval(60))
        shouldFail = true
        XCTAssertThrowsError(try store.save(outbox))
        XCTAssertEqual(writeCount, 2)
        XCTAssertEqual(try Data(contentsOf: fixture.fileURL), previousFile)
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt.addingTimeInterval(60)), previousOutbox)
        XCTAssertEqual(outbox.items.count, 2, "The caller retains the new reading for a persistence retry")

        shouldFail = false
        try store.save(outbox)
        try store.save(outbox)
        XCTAssertEqual(writeCount, 3)
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt.addingTimeInterval(60)), outbox)
    }

    func testFileOutboxClearWritesEmptyTombstoneThatWinsOverStaleLegacyData() throws {
        let fixture = try outboxFileFixture()
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        var outbox = try store.load(at: receivedAt)
        outbox.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        try store.save(outbox)
        let staleLegacy = try JSONEncoder().encode(outbox)
        try store.clear()
        // Model termination after the atomic empty commit but before preferences removal.
        fixture.defaults.set(staleLegacy, forKey: LibreWatchMessageKey.persistedOutbox)
        let restarted = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        let empty = try restarted.load(at: receivedAt)
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.fileURL.path))
        try restarted.save(empty)
        XCTAssertNil(fixture.defaults.data(forKey: LibreWatchMessageKey.persistedOutbox))
        XCTAssertTrue(try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: Data(contentsOf: fixture.fileURL)).items.isEmpty)
    }

    func testFileOutboxCorruptPrimaryCannotFallBackToLegacyOrAuthorizeOverwrite() throws {
        let fixture = try outboxFileFixture()
        try FileManager.default.createDirectory(at: fixture.fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        let corrupt = Data("not an outbox snapshot".utf8)
        try corrupt.write(to: fixture.fileURL, options: .atomic)
        var legacy = LibreWatchConnectivityOutbox()
        legacy.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        let legacyData = try JSONEncoder().encode(legacy)
        fixture.defaults.set(legacyData, forKey: LibreWatchMessageKey.persistedOutbox)
        var writeCount = 0
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { _, _ in
            writeCount += 1
        }
        XCTAssertThrowsError(try store.load(at: receivedAt))
        XCTAssertThrowsError(try store.save(LibreWatchConnectivityOutbox()))
        XCTAssertThrowsError(try store.clear())
        XCTAssertEqual(writeCount, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.fileURL), corrupt)
        XCTAssertEqual(fixture.defaults.data(forKey: LibreWatchMessageKey.persistedOutbox), legacyData)
    }

    func testFileOutboxPrunedLoadMustCommitBeforeItsChangedSnapshotCanBeCached() throws {
        let fixture = try outboxFileFixture()
        var original = LibreWatchConnectivityOutbox()
        original.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        original.enqueue(fileOutboxReading(1, at: receivedAt.addingTimeInterval(60)),
            now: receivedAt.addingTimeInterval(60))
        let initialStore = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        _ = try initialStore.load(at: receivedAt)
        try initialStore.save(original)
        var writeCount = 0
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults) { data, url in
            writeCount += 1
            try data.write(to: url, options: .atomic)
        }
        let now = receivedAt.addingTimeInterval(LibreWatchConnectivityOutbox.maximumAge + 0.001)
        let pruned = try store.load(at: now)
        XCTAssertEqual(pruned.items.map(\.id), [outboxFixtureID(1)])
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchConnectivityOutbox.self,
            from: Data(contentsOf: fixture.fileURL)), original)
        try store.save(pruned)
        try store.save(pruned)
        XCTAssertEqual(writeCount, 1)
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: now), pruned)
    }

    func testFileOutboxRetriesInitialReadFailureWithoutLosingNewRAMReadings() throws {
        let fixture = try outboxFileFixture()
        let firstStore = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        var old = try firstStore.load(at: receivedAt)
        old.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        old.markSubmitted(id: outboxFixtureID(0), at: receivedAt)
        try firstStore.save(old)
        let previousFile = try Data(contentsOf: fixture.fileURL)
        var readFails = true
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults,
            reader: { url in
                if readFails { throw CocoaError(.fileReadNoPermission) }
                return try Data(contentsOf: url)
            })
        XCTAssertThrowsError(try store.load(at: receivedAt))
        var pending = LibreWatchConnectivityOutbox()
        pending.enqueue(fileOutboxReading(1, at: receivedAt.addingTimeInterval(1)),
            now: receivedAt.addingTimeInterval(1))
        // A late replay of an existing ID must not reset that payload's retry backoff.
        pending.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt.addingTimeInterval(1))
        XCTAssertThrowsError(try store.prepareForDelivery(&pending, sessionID: session.id,
            at: receivedAt.addingTimeInterval(2)))
        XCTAssertEqual(try Data(contentsOf: fixture.fileURL), previousFile)
        XCTAssertEqual(pending.items.count, 2)
        readFails = false
        try store.prepareForDelivery(&pending, sessionID: session.id,
            at: receivedAt.addingTimeInterval(3))
        XCTAssertEqual(pending.items.map(\.id), [outboxFixtureID(0), outboxFixtureID(1)])
        XCTAssertEqual(pending.lastSubmittedAt?[outboxFixtureID(0)], receivedAt)
        XCTAssertEqual(pending.didPrioritizeLatestReading, true)
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt.addingTimeInterval(3)), pending)
    }

    func testFileOutboxReadRecoveryMergesLatestSubmissionBeforePersistingRetryBackoff() throws {
        let cases: [(stored: TimeInterval?, pending: TimeInterval)] = [
            (nil, 20), (10, 20), (20, 10), (20, 20)
        ]
        for offsets in cases {
            let fixture = try outboxFileFixture()
            let firstStore = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
            var stored = try firstStore.load(at: receivedAt)
            let item = fileOutboxReading(0, at: receivedAt)
            stored.enqueue(item, now: receivedAt)
            if let offset = offsets.stored {
                stored.markSubmitted(id: item.id, at: receivedAt.addingTimeInterval(offset))
            }
            try firstStore.save(stored)

            var readFails = true
            let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults,
                reader: { url in
                    if readFails { throw CocoaError(.fileReadNoPermission) }
                    return try Data(contentsOf: url)
                })
            XCTAssertThrowsError(try store.load(at: receivedAt.addingTimeInterval(30)))
            var pending = LibreWatchConnectivityOutbox()
            pending.enqueue(item, now: receivedAt)
            pending.markSubmitted(id: item.id, at: receivedAt.addingTimeInterval(offsets.pending))

            readFails = false
            try store.prepareForDelivery(&pending, sessionID: session.id,
                at: receivedAt.addingTimeInterval(30))
            let latestSubmission = receivedAt.addingTimeInterval(max(offsets.stored ?? 0, offsets.pending))
            XCTAssertEqual(pending.items.map(\.id), [item.id], "A replay remains one durable payload")
            XCTAssertEqual(pending.lastSubmittedAt?[item.id], latestSubmission)
            XCTAssertEqual(pending.didPrioritizeLatestReading, true)

            let restarted = try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
                defaults: fixture.defaults).load(at: receivedAt.addingTimeInterval(30))
            XCTAssertEqual(restarted, pending)
            XCTAssertNil(restarted.nextEligible(at: latestSubmission.addingTimeInterval(59)))
            XCTAssertEqual(restarted.nextEligible(at: latestSubmission.addingTimeInterval(60))?.id, item.id)
        }
    }

    func testFileOutboxLateReadRecoveryDoesNotReintroduceReplacedSensorSession() throws {
        let fixture = try outboxFileFixture()
        let firstStore = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        var old = try firstStore.load(at: receivedAt)
        old.enqueue(fileOutboxReading(0, at: receivedAt), now: receivedAt)
        try firstStore.save(old)
        var pending = LibreWatchConnectivityOutbox()
        let newSession = UUID()
        let newer = payload(id: outboxFixtureID(1), raw: 847, previousRaw: 829,
            domain: .xDripRawGlucose, sensorTime: 1_001, at: receivedAt, sessionID: newSession)
        pending.enqueue(.reading(newer), now: receivedAt)
        let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
        try store.prepareForDelivery(&pending, sessionID: newSession, at: receivedAt)
        XCTAssertEqual(pending.items.map(\.id), [newer.id])
        XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
            defaults: fixture.defaults).load(at: receivedAt).items.map(\.id), [newer.id])
    }

    func testFileOutboxSixHour360And400ReadingSnapshotsStayBoundedAcrossRestart() throws {
        XCTAssertEqual(LibreWatchConnectivityOutbox.maximumAge, 6 * 60 * 60)
        XCTAssertEqual(LibreWatchReadingAcceptancePolicy.maximumTransportAge, 3 * 60)
        for readingCount in [360, 400] {
            let fixture = try outboxFileFixture()
            let now = receivedAt.addingTimeInterval(6 * 60 * 60)
            var outbox = LibreWatchConnectivityOutbox()
            for index in 0..<readingCount {
                // Include an exact six-hour boundary and a full-capacity reading fixture;
                // cadence here is a storage input, not a claim about sensor production rate.
                let date = receivedAt.addingTimeInterval(Double(index) * (6 * 60 * 60) / Double(readingCount - 1))
                let item = fileOutboxReading(index, at: date)
                XCTAssertTrue(outbox.enqueue(item, now: now))
                if index % 10 == 0 { outbox.markSubmitted(id: item.id, at: now) }
            }
            XCTAssertEqual(outbox.items.count, readingCount)
            XCTAssertEqual(outbox.items.first?.createdAt, receivedAt)
            let store = LibreWatchOutboxFileStore(fileURL: fixture.fileURL, defaults: fixture.defaults)
            _ = try store.load(at: now)
            try store.save(outbox)
            let file = try Data(contentsOf: fixture.fileURL)
            print("Libre outbox file: \(readingCount) readings, \(file.count) encoded bytes")
            XCTAssertLessThanOrEqual(file.count, LibreWatchConnectivityOutbox.maximumEncodedBytes)
            XCTAssertEqual(try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
                defaults: fixture.defaults).load(at: now), outbox)
            let justExpired = try LibreWatchOutboxFileStore(fileURL: fixture.fileURL,
                defaults: fixture.defaults).load(at: now.addingTimeInterval(0.001))
            XCTAssertEqual(justExpired.items.count, readingCount - 1)
            XCTAssertFalse(justExpired.items.contains { $0.id == outboxFixtureID(0) })
            XCTAssertNil(justExpired.lastSubmittedAt?[outboxFixtureID(0)])
        }
    }
}

// RSSI diagnostics deliberately share no recovery/timing mutations with the collector.
extension LibreWatchValuePipelineTests {
    private func rssiContext(sessionID: UUID = UUID(), sensorUID: Data = Data([1, 2]),
                             central: UUID = UUID(), connection: UUID = UUID(), generation: UUID = UUID())
        -> LibreWatchRSSIMonitor<NSObject>.Context {
        .init(sessionID: sessionID, sensorUID: sensorUID, centralInstanceID: central,
              connectionInstanceID: connection, generation: generation)
    }

    func testRSSIHasOnePendingAndSixtySecondMonotonicThrottleIncludingFailures() throws {
        let monitor = LibreWatchRSSIMonitor<NSObject>()
        let peripheral = NSObject(), context = rssiContext(), payload = UUID()
        let request = try XCTUnwrap(monitor.begin(peripheral: peripheral, context: context,
            payloadID: payload, at: receivedAt, continuousSeconds: 100))
        XCTAssertNil(monitor.begin(peripheral: peripheral, context: context,
            payloadID: UUID(), at: receivedAt.addingTimeInterval(1), continuousSeconds: 101))
        let failed = try XCTUnwrap(monitor.complete(peripheral: peripheral, currentContext: context,
            rssi: -70, errorPresent: true, at: receivedAt.addingTimeInterval(2), continuousSeconds: 102))
        XCTAssertEqual(failed.outcome, .failed)
        XCTAssertNil(failed.rssi)
        XCTAssertEqual(failed.requestID, request.requestID)
        XCTAssertEqual(failed.decodedPayloadID, payload)
        XCTAssertEqual(failed.requestElapsedSeconds, 2)
        for tick in [99.0, 100, 159.999] {
            XCTAssertNil(monitor.begin(peripheral: peripheral, context: context,
                payloadID: UUID(), at: receivedAt.addingTimeInterval(6000), continuousSeconds: tick))
        }
        XCTAssertNotNil(monitor.begin(peripheral: peripheral, context: context,
            payloadID: UUID(), at: receivedAt.addingTimeInterval(-6000), continuousSeconds: 160))
    }

    func testRSSILostCallbackCannotCreateOverlappingRequestsEvenAfterLongSuspension() {
        let monitor = LibreWatchRSSIMonitor<NSObject>()
        let peripheral = NSObject(), context = rssiContext()
        XCTAssertNotNil(monitor.begin(peripheral: peripheral, context: context,
            payloadID: UUID(), at: receivedAt, continuousSeconds: 100))
        XCTAssertNil(monitor.begin(peripheral: peripheral, context: rssiContext(),
            payloadID: UUID(), at: receivedAt.addingTimeInterval(86400), continuousSeconds: 86500))
        XCTAssertTrue(monitor.hasPendingRequest)
    }

    func testRSSIOldSamePeripheralResponseKeepsOriginalContextAcrossAllIdentityChanges() throws {
        let original = rssiContext()
        let contexts = [
            rssiContext(sessionID: UUID(), sensorUID: original.sensorUID, central: original.centralInstanceID,
                connection: original.connectionInstanceID, generation: original.generation),
            rssiContext(sessionID: original.sessionID, sensorUID: Data([9]), central: original.centralInstanceID,
                connection: original.connectionInstanceID, generation: original.generation),
            rssiContext(sessionID: original.sessionID, sensorUID: original.sensorUID, central: UUID(),
                connection: original.connectionInstanceID, generation: original.generation),
            rssiContext(sessionID: original.sessionID, sensorUID: original.sensorUID, central: original.centralInstanceID,
                connection: UUID(), generation: original.generation),
            rssiContext(sessionID: original.sessionID, sensorUID: original.sensorUID, central: original.centralInstanceID,
                connection: original.connectionInstanceID, generation: UUID())
        ]
        for current in contexts {
            let monitor = LibreWatchRSSIMonitor<NSObject>(), peripheral = NSObject()
            let request = try XCTUnwrap(monitor.begin(peripheral: peripheral, context: original,
                payloadID: UUID(), at: receivedAt, continuousSeconds: 100))
            XCTAssertNil(monitor.begin(peripheral: peripheral, context: current,
                payloadID: UUID(), at: receivedAt.addingTimeInterval(1), continuousSeconds: 101))
            let stale = try XCTUnwrap(monitor.complete(peripheral: peripheral, currentContext: current,
                rssi: -75, errorPresent: false, at: receivedAt.addingTimeInterval(2), continuousSeconds: 102))
            XCTAssertEqual(stale.outcome, .stale)
            XCTAssertEqual(stale.sessionID, original.sessionID)
            XCTAssertEqual(stale.connectionInstanceID, original.connectionInstanceID)
            XCTAssertEqual(stale.centralInstanceID, original.centralInstanceID)
            XCTAssertEqual(stale.generation, original.generation)
            XCTAssertEqual(stale.requestID, request.requestID)
            XCTAssertTrue(stale.isValid)
            XCTAssertFalse(monitor.hasPendingRequest)
            XCTAssertNotNil(monitor.begin(peripheral: peripheral, context: current,
                payloadID: UUID(), at: receivedAt.addingTimeInterval(62), continuousSeconds: 162))
        }
    }

    func testRSSIWrongObjectCannotDrainPendingAndOwnershipLossMakesReplyStale() throws {
        let monitor = LibreWatchRSSIMonitor<NSObject>(), peripheral = NSObject(), other = NSObject()
        let context = rssiContext()
        _ = monitor.begin(peripheral: peripheral, context: context, payloadID: UUID(), at: receivedAt, continuousSeconds: 100)
        XCTAssertNil(monitor.complete(peripheral: other, currentContext: context,
            rssi: -80, errorPresent: false, at: receivedAt, continuousSeconds: 101))
        XCTAssertTrue(monitor.hasPendingRequest)
        let result = try XCTUnwrap(monitor.complete(peripheral: peripheral, currentContext: nil,
            rssi: -80, errorPresent: false, at: receivedAt, continuousSeconds: 102))
        XCTAssertEqual(result.outcome, .stale)
        XCTAssertNil(monitor.complete(peripheral: peripheral, currentContext: context,
            rssi: -80, errorPresent: false, at: receivedAt, continuousSeconds: 103))
    }

    func testRSSILateResponseIsStaleAndUnavailableSentinelIsNeverSignalStrength() throws {
        for (delay, value, outcome) in [(1.0, 127, LibreWatchRSSIDiagnostic.Outcome.unavailable),
                                      (60.0, -127, .succeeded), (60.001, -70, .stale)] {
            let monitor = LibreWatchRSSIMonitor<NSObject>(), peripheral = NSObject(), context = rssiContext()
            _ = monitor.begin(peripheral: peripheral, context: context, payloadID: UUID(), at: receivedAt, continuousSeconds: 100)
            let result = try XCTUnwrap(monitor.complete(peripheral: peripheral, currentContext: context,
                rssi: value, errorPresent: false, at: receivedAt.addingTimeInterval(delay), continuousSeconds: 100 + delay))
            XCTAssertEqual(result.outcome, outcome)
            XCTAssertTrue(result.isValid)
            if value == 127 { XCTAssertNil(result.rssi) }
        }
    }

    func testRSSIDiscoveryRecordsEachMatchedObservationWithoutInventingConnectionOrName() throws {
        let central = UUID(), generation = UUID()
        func observe(_ name: String?, advertised: String?, owner: LibreWatchOwnership = .watch,
                     poweredOn: Bool = true, at: Date) -> LibreWatchRSSIDiagnostic? {
            LibreWatchRSSIMonitor<NSObject>.discovery(rssi: -74, peripheralName: name,
                advertisedName: advertised, session: session, centralInstanceID: central,
                generation: generation, ownership: owner, bluetoothIsPoweredOn: poweredOn, at: at, continuousSeconds: 100)
        }
        let first = try XCTUnwrap(observe(session.expectedPeripheralName, advertised: nil, at: receivedAt))
        let duplicate = try XCTUnwrap(observe(session.expectedPeripheralName, advertised: nil,
            at: receivedAt.addingTimeInterval(2)))
        XCTAssertEqual(first.source, .discoveryRSSI)
        XCTAssertEqual(first.observedAt, receivedAt)
        XCTAssertEqual(duplicate.observedAt, receivedAt.addingTimeInterval(2))
        XCTAssertNil(first.connectionInstanceID)
        XCTAssertNil(first.requestID)
        XCTAssertNotNil(observe(nil, advertised: session.expectedPeripheralName, at: receivedAt))
        XCTAssertNil(observe("unmatched", advertised: session.expectedPeripheralName, at: receivedAt))
        XCTAssertNil(observe(nil, advertised: nil, at: receivedAt))
        XCTAssertNil(observe(session.expectedPeripheralName, advertised: nil, owner: .iphone, at: receivedAt))
        XCTAssertNil(observe(session.expectedPeripheralName, advertised: nil, poweredOn: false, at: receivedAt))
    }

    func testRSSILEBoundsPreservePositiveValuesAndRejectSentinelInBothSources() throws {
        for value in [-128, -127, 0, 1, 20, 21, 126, 127] {
            let expected: Int? = [-127, 0, 1, 20].contains(value) ? value : nil
            let monitor = LibreWatchRSSIMonitor<NSObject>(), peripheral = NSObject(), context = rssiContext()
            _ = monitor.begin(peripheral: peripheral, context: context, payloadID: UUID(),
                at: receivedAt, continuousSeconds: 100)
            let connected = try XCTUnwrap(monitor.complete(peripheral: peripheral, currentContext: context,
                rssi: value, errorPresent: false, at: receivedAt.addingTimeInterval(1), continuousSeconds: 101))
            XCTAssertEqual(connected.rssi, expected)
            XCTAssertEqual(connected.outcome, expected == nil ? .unavailable : .succeeded)
            XCTAssertTrue(connected.isValid)
            let discovery = try XCTUnwrap(LibreWatchRSSIMonitor<NSObject>.discovery(rssi: value,
                peripheralName: session.expectedPeripheralName, advertisedName: nil, session: session,
                centralInstanceID: UUID(), generation: UUID(), ownership: .watch,
                bluetoothIsPoweredOn: true, at: receivedAt, continuousSeconds: 100))
            XCTAssertEqual(discovery.rssi, expected)
            XCTAssertEqual(discovery.outcome, expected == nil ? .unavailable : .observed)
            XCTAssertTrue(discovery.isValid)
        }
    }

    func testRSSIOptionalDiagnosticRoundTripAndLegacyAbsence() throws {
        let monitor = LibreWatchRSSIMonitor<NSObject>(), peripheral = NSObject(), context = rssiContext()
        let request = try XCTUnwrap(monitor.begin(peripheral: peripheral, context: context,
            payloadID: UUID(), at: receivedAt, continuousSeconds: 100))
        var event = LibreWatchDiagnosticEvent(kind: .bluetoothAction, watchTimestamp: request.observedAt,
            generation: request.generation, sessionID: request.sessionID, bluetoothAction: "readRSSI",
            centralInstanceID: request.centralInstanceID, connectionInstanceID: request.connectionInstanceID)
        event.rssiDiagnostic = request
        let encoded = try JSONEncoder().encode(event)
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchDiagnosticEvent.self, from: encoded).validatedRSSIDiagnostic, request)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "rssiDiagnostic")
        XCTAssertNil(try JSONDecoder().decode(LibreWatchDiagnosticEvent.self,
            from: JSONSerialization.data(withJSONObject: legacy)).rssiDiagnostic)
        event.sessionID = UUID()
        XCTAssertNil(event.validatedRSSIDiagnostic)
    }
}

extension LibreWatchValuePipelineTests {
    private struct AlarmReadinessFixture {
        var state: LibreWatchAlarmState
        var configuration: LibreWatchAlarmConfiguration
        var pending: LibreWatchAlarmPendingRequest?
    }

    private func alarmReadinessFixture(soundEnabled: Bool = true, enabled: Bool = true,
                                       snoozeAllUntil: Date? = nil) throws -> AlarmReadinessFixture {
        let base = alarmSettings(enabled: enabled, snoozeAllUntil: snoozeAllUntil)
        let rules = base.rules.map { rule in
            LibreWatchAlarmRule(kind: rule.kind, startMinute: rule.startMinute, value: rule.value,
                enabled: rule.enabled, snoozeMinutes: rule.snoozeMinutes, allowsSnooze: rule.allowsSnooze,
                soundEnabled: soundEnabled, vibrate: rule.vibrate, title: rule.title)
        }
        let settings = LibreWatchAlarmSettings(sessionID: base.sessionID, sensorIdentity: base.sensorIdentity,
            revision: base.revision, generatedAt: base.generatedAt, isMgDl: base.isMgDl,
            rules: rules, snoozes: base.snoozes, snoozeAllUntil: base.snoozeAllUntil)
        let configuration = LibreWatchAlarmConfiguration(settings: settings, delegation: alarmDelegation(settings))
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.beginWatchOwnership(at: receivedAt)
        state.scheduledMissedID = state.missedNotificationIdentifier(settings: settings)
        state.scheduledMissedAt = receivedAt.addingTimeInterval(300)
        state.scheduledMissedInterval = 300
        state.scheduledMissedConfirmed = true
        let pending = LibreWatchAlarmPendingRequest(identifier: try XCTUnwrap(state.scheduledMissedID),
            kind: .missed, sessionID: settings.sessionID.uuidString, baseline: state.missedReadingBaseline,
            triggerInterval: state.scheduledMissedInterval, repeats: false)
        return AlarmReadinessFixture(state: state, configuration: configuration, pending: pending)
    }

    private func evaluateAlarmReadiness(_ fixture: AlarmReadinessFixture, owner: Bool = true,
        permissionsKnown: Bool = true, authorized: Bool = true, alerts: Bool = true, sounds: Bool = true,
        queryCompleted: Bool = true, at date: Date? = nil) -> LibreWatchAlarmReadiness {
        LibreWatchAlarmReadiness.evaluate(state: fixture.state, configuration: fixture.configuration,
            watchOwnsSensor: owner, permissionsKnown: permissionsKnown,
            notificationsFullyAuthorized: authorized, alertsEnabled: alerts, soundsEnabled: sounds,
            pendingQueryCompleted: queryCompleted, pendingRequest: fixture.pending, at: date ?? receivedAt)
    }

    func testTakeoverReadinessRequiresActualPendingRequestBeyondSuccessfulSubmission() throws {
        var fixture = try alarmReadinessFixture()
        let before = fixture
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .readyScheduled)
        XCTAssertEqual(evaluateAlarmReadiness(fixture).missedMinutes, 5)
        XCTAssertNil(evaluateAlarmReadiness(fixture).warning)
        XCTAssertEqual(fixture.configuration, before.configuration, "The user's phone settings stay unchanged")
        XCTAssertEqual(fixture.state, before.state, "A read-only check does not reschedule the alarm")
        XCTAssertEqual(evaluateAlarmReadiness(fixture, queryCompleted: false).status, .checkingSchedule)
        fixture.pending = nil
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .notScheduled,
            "Successful add, delivered-only evidence or no pending request cannot establish readiness")
        XCTAssertNotNil(evaluateAlarmReadiness(fixture).warning)
        fixture.state.scheduledMissedConfirmed = false
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .checkingSchedule)
    }

    func testTakeoverReadinessUsesOriginalTimerIntervalAfterTimePasses() throws {
        var fixture = try alarmReadinessFixture()
        let pending = try XCTUnwrap(fixture.pending)
        let timer = UNTimeIntervalNotificationTrigger(timeInterval: 300, repeats: false)
        fixture.pending = LibreWatchAlarmPendingRequest(identifier: pending.identifier,
            kind: pending.kind, sessionID: pending.sessionID, baseline: pending.baseline,
            triggerInterval: timer.timeInterval, repeats: timer.repeats)

        // A timer's nextTriggerDate is relative to the inspection time. Its original
        // interval stays fixed while the scheduled missed-reading deadline approaches.
        for elapsed in [0.0, 6.0, 60.0, 240.0] {
            XCTAssertEqual(evaluateAlarmReadiness(fixture,
                at: receivedAt.addingTimeInterval(elapsed)).status, .readyScheduled)
        }
        XCTAssertEqual(evaluateAlarmReadiness(fixture,
            at: receivedAt.addingTimeInterval(301)).status, .notScheduled)
    }

    func testTakeoverReadinessTreatsLegacyIntervalAsUnverified() throws {
        var fixture = try alarmReadinessFixture()
        fixture.state.scheduledMissedInterval = nil
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .checkingSchedule,
            "A pending request from an older build must not be reported as verified")
        fixture.pending = nil
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .notScheduled)

        let original = try alarmReadinessFixture()
        let encodedState = try JSONEncoder().encode(original.state)
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedState) as? [String: Any])
        encoded.removeValue(forKey: "scheduledMissedInterval")
        let legacy = try JSONDecoder().decode(LibreWatchAlarmState.self,
            from: JSONSerialization.data(withJSONObject: encoded))
        XCTAssertNil(legacy.scheduledMissedInterval, "An older persisted Watch state must still decode")
    }

    func testTakeoverReadinessRequiresCurrentRuleSnoozeStateAndConfirmedSettings() throws {
        var fixture = try alarmReadinessFixture(enabled: false)
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .missedRuleDisabled)
        fixture = try alarmReadinessFixture(snoozeAllUntil: receivedAt.addingTimeInterval(60))
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .snoozed)
        fixture = try alarmReadinessFixture()
        fixture.state.snooze(.missed, until: receivedAt.addingTimeInterval(60))
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .snoozed)
        fixture = try alarmReadinessFixture()
        var newer = try XCTUnwrap(fixture.configuration.settings)
        newer.revision += 1
        XCTAssertTrue(fixture.configuration.propose(newer, session: session))
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .settingsPending)
        XCTAssertTrue(fixture.configuration.confirm(alarmDelegation(newer), session: session))
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .notScheduled,
            "The pending request still belongs to the previous settings revision")
    }

    func testTakeoverReadinessPermissionFailuresKeepAnInAppWarningWithoutNotifications() throws {
        let fixture = try alarmReadinessFixture()
        let cases: [(LibreWatchAlarmReadiness, LibreWatchAlarmReadiness.Status)] = [
            (evaluateAlarmReadiness(fixture, permissionsKnown: false), .checkingPermissions),
            (evaluateAlarmReadiness(fixture, authorized: false), .notificationsDenied),
            (evaluateAlarmReadiness(fixture, alerts: false), .alertsDisabled),
            (evaluateAlarmReadiness(fixture, sounds: false), .soundsDisabled)
        ]
        for (readiness, expected) in cases {
            XCTAssertEqual(readiness.status, expected)
            XCTAssertNotNil(readiness.warning)
            var state = fixture.state
            XCTAssertFalse(state.claimTakeoverReadinessFeedback(readiness))
        }
        let silentRule = try alarmReadinessFixture(soundEnabled: false)
        XCTAssertEqual(evaluateAlarmReadiness(silentRule, sounds: false).status, .readyScheduled,
            "The check follows the user's sound setting without enabling sound")
    }

    func testTakeoverReadinessRequiresMatchingSessionOwnerAndMissedAlarmAuthority() throws {
        var fixture = try alarmReadinessFixture()
        XCTAssertEqual(evaluateAlarmReadiness(fixture, owner: false).status, .inactive)
        XCTAssertNil(evaluateAlarmReadiness(fixture, owner: false).warning)
        fixture.state.sessionID = UUID()
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .settingsMissing)
        fixture = try alarmReadinessFixture()
        fixture.configuration = LibreWatchAlarmConfiguration(settings: fixture.configuration.settings)
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .authorityMissing)
        fixture.configuration = LibreWatchAlarmConfiguration()
        XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .settingsMissing)
    }

    func testTakeoverReadinessRejectsWrongPendingIdentityPayloadDeadlineAndRepeats() throws {
        var fixture = try alarmReadinessFixture()
        let good = try XCTUnwrap(fixture.pending)
        let bad: [LibreWatchAlarmPendingRequest] = [
            .init(identifier: "old-request", kind: .missed, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: good.triggerInterval, repeats: false),
            .init(identifier: good.identifier, kind: .low, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: good.triggerInterval, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: UUID().uuidString,
                baseline: good.baseline, triggerInterval: good.triggerInterval, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: good.sessionID,
                baseline: receivedAt.addingTimeInterval(-60), triggerInterval: good.triggerInterval, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: nil, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: 360, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: 0, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: .nan, repeats: false),
            .init(identifier: good.identifier, kind: .missed, sessionID: good.sessionID,
                baseline: good.baseline, triggerInterval: good.triggerInterval, repeats: true)
        ]
        for request in bad {
            fixture.pending = request
            XCTAssertEqual(evaluateAlarmReadiness(fixture).status, .notScheduled)
        }
        fixture.pending = good
        XCTAssertEqual(evaluateAlarmReadiness(fixture, at: receivedAt.addingTimeInterval(301)).status, .notScheduled,
            "An elapsed deadline is not a future scheduled alarm")
        fixture.state.lastReadingAt = receivedAt.addingTimeInterval(60)
        fixture.state.lastReadingID = UUID()
        XCTAssertEqual(evaluateAlarmReadiness(fixture, at: receivedAt.addingTimeInterval(60)).status, .notScheduled,
            "A new reading invalidates evidence for the previous deadline")
    }

    func testTakeoverReadinessPendingCallbackRejectsReturnNewQuerySettingsAndFreshReading() throws {
        let original = try alarmReadinessFixture()
        let query = LibreWatchAlarmReadinessQuery(generation: 4, state: original.state,
            configuration: original.configuration)
        func current(_ fixture: AlarmReadinessFixture, generation: UInt64 = 4, owner: Bool = true) -> Bool {
            query.isCurrent(generation: generation, state: fixture.state,
                configuration: fixture.configuration, watchOwnsSensor: owner)
        }
        XCTAssertTrue(current(original))
        XCTAssertFalse(current(original, generation: 5))
        XCTAssertFalse(current(original, owner: false))
        var changed = original
        changed.state.lastReadingAt = receivedAt.addingTimeInterval(60)
        changed.state.lastReadingID = UUID()
        XCTAssertFalse(current(changed))
        changed = original
        changed.state.snooze(.missed, until: receivedAt.addingTimeInterval(60))
        XCTAssertFalse(current(changed))
        changed = original
        changed.state.endWatchOwnership()
        changed.state.beginWatchOwnership(at: receivedAt.addingTimeInterval(60))
        XCTAssertFalse(current(changed))
        changed = original
        var settings = try XCTUnwrap(changed.configuration.settings)
        settings.revision += 1
        XCTAssertTrue(changed.configuration.propose(settings, session: session))
        XCTAssertFalse(current(changed))
        changed = original
        changed.state.sessionID = UUID()
        XCTAssertFalse(current(changed))
    }

    func testNotificationPermissionRefreshRejectsOldDenialAfterTakeoverGrant() {
        var refresh = LibreWatchAlarmPermissionRefresh()
        let startup = refresh.begin()
        let takeover = refresh.begin(takeover: true)
        XCTAssertFalse(refresh.readinessKnown)

        XCTAssertEqual(refresh.accept(generation: takeover, authorized: true), .reconcileScheduled)
        XCTAssertTrue(refresh.readinessKnown)
        XCTAssertTrue(refresh.notificationsAuthorized)
        XCTAssertEqual(refresh.accept(generation: startup, authorized: false), .ignored,
            "A late startup response must not cancel the Watch's scheduled alarm")
        XCTAssertTrue(refresh.notificationsAuthorized)
    }

    func testNotificationPermissionRefreshRejectsOldTakeoverAndAppliesLatestDenial() {
        var refresh = LibreWatchAlarmPermissionRefresh()
        let takeover = refresh.begin(takeover: true)
        let laterRefresh = refresh.begin()

        XCTAssertEqual(refresh.accept(generation: laterRefresh, authorized: false), .cancelScheduled)
        XCTAssertFalse(refresh.notificationsAuthorized)
        XCTAssertTrue(refresh.readinessKnown)
        XCTAssertEqual(refresh.accept(generation: takeover, authorized: true), .ignored,
            "An old takeover response must not restore authorization after denial")
        XCTAssertFalse(refresh.notificationsAuthorized)
    }

    func testTakeoverReadinessRequestsOneFeedbackAcrossReadingsWakesAndRestart() throws {
        var fixture = try alarmReadinessFixture()
        let ready = evaluateAlarmReadiness(fixture)
        XCTAssertTrue(fixture.state.claimTakeoverReadinessFeedback(ready))
        XCTAssertFalse(fixture.state.claimTakeoverReadinessFeedback(ready))
        fixture.state.beginWatchOwnership(at: receivedAt.addingTimeInterval(30))
        fixture.state.lastReadingAt = receivedAt.addingTimeInterval(60)
        fixture.state.lastReadingID = UUID()
        XCTAssertFalse(fixture.state.claimTakeoverReadinessFeedback(ready), "A reading does not create another takeover")
        let defaults = isolatedDefaults()
        LibreWatchAlarmStore.save(fixture.state, defaults: defaults)
        var restarted = LibreWatchAlarmStore.state(defaults: defaults)
        XCTAssertFalse(restarted.claimTakeoverReadinessFeedback(ready))
        restarted.endWatchOwnership()
        XCTAssertFalse(restarted.claimTakeoverReadinessFeedback(ready))
        restarted.beginWatchOwnership(at: receivedAt.addingTimeInterval(600))
        XCTAssertTrue(restarted.claimTakeoverReadinessFeedback(ready))
        XCTAssertFalse(restarted.claimTakeoverReadinessFeedback(ready))
        let legacy = try JSONDecoder().decode(LibreWatchAlarmState.self, from: Data("{\"snoozes\":[]}".utf8))
        XCTAssertNil(legacy.readinessFeedbackOwnershipStartedAt)
    }

    func testTakeoverReadinessFailureDoesNotConsumeLaterReadyFeedback() throws {
        var fixture = try alarmReadinessFixture()
        let blocked = evaluateAlarmReadiness(fixture, alerts: false)
        XCTAssertFalse(fixture.state.claimTakeoverReadinessFeedback(blocked))
        XCTAssertNil(fixture.state.readinessFeedbackOwnershipStartedAt)
        XCTAssertTrue(fixture.state.claimTakeoverReadinessFeedback(evaluateAlarmReadiness(fixture)))
        XCTAssertFalse(fixture.state.claimTakeoverReadinessFeedback(blocked))
        XCTAssertFalse(fixture.state.claimTakeoverReadinessFeedback(evaluateAlarmReadiness(fixture)))
    }
}

extension LibreWatchValuePipelineTests {
    // Synthetic values exercise both signs of the 2001 -> 1970 -> 2001 rounding error.
    private var fractionalAlarmBaselines: [Date] {
        [800_000_000.0000001, 800_000_000.0000004].map(Date.init(timeIntervalSinceReferenceDate:))
    }

    private func notificationBaselineRoundTrip(_ date: Date) throws -> Date {
        let info: [String: Any] = ["libreWatchAlarmBaseline": date.timeIntervalSince1970]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        let restored = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        return Date(timeIntervalSince1970: try XCTUnwrap(restored["libreWatchAlarmBaseline"] as? Double))
    }

    private func fractionalAlarmFixture(_ baseline: Date, hasReading: Bool) throws -> AlarmReadinessFixture {
        var fixture = try alarmReadinessFixture()
        fixture.state.ownershipStartedAt = baseline.addingTimeInterval(hasReading ? -60 : 0)
        fixture.state.lastReadingID = hasReading ? UUID() : nil
        fixture.state.lastReadingAt = hasReading ? baseline : nil
        let settings = try XCTUnwrap(fixture.configuration.settings)
        fixture.state.scheduledMissedID = fixture.state.missedNotificationIdentifier(settings: settings)
        fixture.state.scheduledMissedAt = baseline.addingTimeInterval(300)
        fixture.state.scheduledMissedInterval = 300
        fixture.pending = LibreWatchAlarmPendingRequest(identifier: try XCTUnwrap(fixture.state.scheduledMissedID),
            kind: .missed, sessionID: settings.sessionID.uuidString,
            baseline: try notificationBaselineRoundTrip(baseline),
            triggerInterval: fixture.state.scheduledMissedInterval, repeats: false)
        return fixture
    }

    func testMissedReadinessAcceptsFractionalBaselineAfterNotificationSerialization() throws {
        for baseline in fractionalAlarmBaselines {
            let restored = try notificationBaselineRoundTrip(baseline)
            XCTAssertNotEqual(restored, baseline, "The fixture must reproduce the actual Date conversion failure")
            for hasReading in [false, true] {
                let fixture = try fractionalAlarmFixture(baseline, hasReading: hasReading)
                let before = fixture
                XCTAssertEqual(evaluateAlarmReadiness(fixture, at: baseline.addingTimeInterval(1)).status, .readyScheduled)
                XCTAssertEqual(fixture.state, before.state)
                XCTAssertEqual(fixture.configuration, before.configuration)
            }
        }
    }

    func testMissedPresentationAcceptsFractionalBaselineBeforeAndAfterFirstReading() throws {
        for baseline in fractionalAlarmBaselines {
            for hasReading in [false, true] {
                let fixture = try fractionalAlarmFixture(baseline, hasReading: hasReading)
                let settings = try XCTUnwrap(fixture.configuration.settings)
                XCTAssertTrue(fixture.state.notificationMayBePresented(kind: .missed,
                    notificationSessionID: settings.sessionID.uuidString,
                    notificationReadingID: fixture.state.lastReadingID, settings: settings,
                    delegation: alarmDelegation(settings), watchOwnsSensor: true, notificationsAuthorized: true,
                    at: baseline.addingTimeInterval(301), notificationMissedBaseline: fixture.pending?.baseline))
            }
        }
    }

    func testMissedSerializedBaselineStillRejectsOtherInstantsAndInvalidEvidence() throws {
        let baseline = fractionalAlarmBaselines[0]
        let original = try fractionalAlarmFixture(baseline, hasReading: true)
        let settings = try XCTUnwrap(original.configuration.settings)
        let pending = try XCTUnwrap(original.pending)
        // Even a microsecond is a different wire timestamp; do not add an arbitrary tolerance.
        let invalid: [Date?] = [nil, baseline.addingTimeInterval(-60), baseline.addingTimeInterval(60),
            baseline.addingTimeInterval(0.000001), Date(timeIntervalSince1970: .nan),
            Date(timeIntervalSince1970: .infinity)]
        for date in invalid {
            var fixture = original
            fixture.pending = LibreWatchAlarmPendingRequest(identifier: pending.identifier, kind: pending.kind,
                sessionID: pending.sessionID, baseline: date, triggerInterval: pending.triggerInterval, repeats: false)
            XCTAssertEqual(evaluateAlarmReadiness(fixture, at: baseline).status, .notScheduled)
            XCTAssertFalse(fixture.state.notificationMayBePresented(kind: .missed,
                notificationSessionID: settings.sessionID.uuidString, notificationReadingID: nil,
                settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
                notificationsAuthorized: true, at: baseline.addingTimeInterval(301), notificationMissedBaseline: date))
        }
        var newer = original
        newer.state.lastReadingAt = baseline.addingTimeInterval(60)
        newer.state.lastReadingID = UUID()
        XCTAssertEqual(evaluateAlarmReadiness(newer, at: baseline.addingTimeInterval(60)).status, .notScheduled)
        XCTAssertFalse(newer.state.notificationMayBePresented(kind: .missed,
            notificationSessionID: settings.sessionID.uuidString, notificationReadingID: original.state.lastReadingID,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true,
            notificationsAuthorized: true, at: baseline.addingTimeInterval(301), notificationMissedBaseline: pending.baseline))
    }

    func testFractionalAlarmReadinessPreservesConfiguredDelayDisabledRuleAndSnoozes() throws {
        let baseline = fractionalAlarmBaselines[0]
        for minutes in [5.0, 11.0, 30.0] {
            var fixture = try fractionalAlarmFixture(baseline, hasReading: true)
            let base = try XCTUnwrap(fixture.configuration.settings)
            let settings = LibreWatchAlarmSettings(sessionID: base.sessionID, sensorIdentity: base.sensorIdentity,
                revision: base.revision, generatedAt: base.generatedAt, isMgDl: base.isMgDl,
                rules: base.rules.map { rule in
                    LibreWatchAlarmRule(kind: rule.kind, startMinute: rule.startMinute,
                        value: rule.kind == .missed ? minutes : rule.value, enabled: rule.enabled,
                        snoozeMinutes: rule.snoozeMinutes, allowsSnooze: rule.allowsSnooze,
                        soundEnabled: rule.soundEnabled, vibrate: rule.vibrate, title: rule.title)
                }, snoozes: [], snoozeAllUntil: nil)
            fixture.configuration = LibreWatchAlarmConfiguration(settings: settings, delegation: alarmDelegation(settings))
            fixture.state.scheduledMissedID = fixture.state.missedNotificationIdentifier(settings: settings)
            fixture.state.scheduledMissedAt = baseline.addingTimeInterval(minutes * 60)
            fixture.state.scheduledMissedInterval = minutes * 60
            fixture.pending = LibreWatchAlarmPendingRequest(identifier: try XCTUnwrap(fixture.state.scheduledMissedID),
                kind: .missed, sessionID: settings.sessionID.uuidString,
                baseline: try notificationBaselineRoundTrip(baseline),
                triggerInterval: fixture.state.scheduledMissedInterval, repeats: false)
            let ready = evaluateAlarmReadiness(fixture, at: baseline)
            XCTAssertEqual(ready.status, .readyScheduled)
            XCTAssertEqual(ready.missedMinutes, minutes)
            XCTAssertEqual(fixture.configuration.settings, settings)
            fixture.state.snooze(.missed, until: baseline.addingTimeInterval(600))
            XCTAssertEqual(evaluateAlarmReadiness(fixture, at: baseline).status, .snoozed)
            XCTAssertNotNil(evaluateAlarmReadiness(fixture, at: baseline).warning)
        }
        var disabled = try alarmReadinessFixture(enabled: false)
        disabled.state.ownershipStartedAt = baseline
        XCTAssertEqual(evaluateAlarmReadiness(disabled, at: baseline).status, .missedRuleDisabled)
        XCTAssertNotNil(evaluateAlarmReadiness(disabled, at: baseline).warning)
    }

    private func verifyFractionalGlucoseAlarm(_ kind: LibreWatchAlarmKind, glucose: Double) throws {
        let baseline = fractionalAlarmBaselines[0]
        let settings = alarmSettings()
        let readingID = UUID()
        var state = LibreWatchAlarmState()
        state.use(settings)
        let rule = try XCTUnwrap(state.accept(id: readingID, measuredAt: baseline, glucose: glucose,
            settings: settings, delegation: alarmDelegation(settings), watchOwnsSensor: true, now: baseline))
        XCTAssertEqual(rule.kind, kind)
        XCTAssertTrue(state.glucoseNotificationIsCurrent(readingID: readingID, rule: rule,
            submittedSettings: settings, currentSettings: settings, delegation: alarmDelegation(settings),
            watchOwnsSensor: true, notificationsAuthorized: true, now: baseline))
        state.recordAutomaticThrottle(kind, readingID: readingID, until: baseline.addingTimeInterval(300))
        let restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
        // Low/high notifications already use a UUID, rather than a timestamp, for identity.
        let info: [String: Any] = ["libreWatchAlarmSession": settings.sessionID.uuidString,
                                  "libreWatchAlarmReading": readingID.uuidString,
                                  "libreWatchAlarmKind": kind.rawValue]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        let payload = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        func permitted(_ candidate: LibreWatchAlarmState, settings current: LibreWatchAlarmSettings? = nil,
                       owner: Bool = true, authorized: Bool = true) -> Bool {
            let current = current ?? settings
            return candidate.notificationMayBePresented(kind: LibreWatchAlarmKind(rawValue: payload["libreWatchAlarmKind"] as! Int)!,
                notificationSessionID: payload["libreWatchAlarmSession"] as! String,
                notificationReadingID: UUID(uuidString: payload["libreWatchAlarmReading"] as! String),
                settings: current, delegation: alarmDelegation(current), watchOwnsSensor: owner,
                notificationsAuthorized: authorized, at: baseline.addingTimeInterval(60))
        }
        XCTAssertTrue(permitted(restored))
        XCTAssertFalse(permitted(restored, owner: false))
        XCTAssertFalse(permitted(restored, authorized: false))
        XCTAssertFalse(permitted(restored, settings: alarmSettings(enabled: false)))
        XCTAssertFalse(permitted(restored, settings: alarmSettings(snoozeAllUntil: baseline.addingTimeInterval(600))))
        var changed = restored
        changed.snooze(kind, until: baseline.addingTimeInterval(300))
        XCTAssertFalse(permitted(changed), "Explicit snooze must still suppress its own automatic throttle")
        changed = restored
        changed.lastReadingID = UUID()
        changed.lastReadingAt = baseline.addingTimeInterval(60)
        XCTAssertFalse(permitted(changed))
        changed = restored
        changed.sessionID = UUID()
        XCTAssertFalse(permitted(changed))
    }

    func testVeryLowWatchAlarmSurvivesFractionalTimestampAndSerialization() throws {
        try verifyFractionalGlucoseAlarm(.veryLow, glucose: 40)
    }
    func testLowWatchAlarmSurvivesFractionalTimestampAndSerialization() throws {
        try verifyFractionalGlucoseAlarm(.low, glucose: 70)
    }
    func testHighWatchAlarmSurvivesFractionalTimestampAndSerialization() throws {
        try verifyFractionalGlucoseAlarm(.high, glucose: 200)
    }
    func testVeryHighWatchAlarmSurvivesFractionalTimestampAndSerialization() throws {
        try verifyFractionalGlucoseAlarm(.veryHigh, glucose: 280)
    }
}

// The literal pre-optimization query is retained only as an independent test oracle.
// These tests use the real managed-object contexts, including their pending changes.
extension LibreWatchValuePipelineTests {
    @MainActor
    private func calibrationHistoryReference(_ stack: CoreDataManager, before date: Date,
                                             sensor: Sensor) throws -> [BgReading] {
        let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        request.predicate = NSPredicate(format: "sensor == %@ AND timeStamp < %@ AND rawData > 0", sensor, date as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: false)]
        return Array(try stack.mainManagedObjectContext.fetch(request).lazy
            .filter { $0.isValidForDownstream }.prefix(3))
    }

    @MainActor @discardableResult
    private func calibrationHistoryRow(_ name: String, at date: Date, sensor: Sensor,
                                       context: NSManagedObjectContext, raw: Double = 100,
                                       calculated: Double = 100, suppressed: Bool = false) -> BgReading {
        let row = BgReading(timeStamp: date, sensor: sensor, calibration: nil, rawData: raw,
                            deviceName: "Calibration history test", nsManagedObjectContext: context)
        row.id = name
        row.calculatedValue = calculated
        row.ageAdjustedRawValue = raw
        row.isSuppressedByFiveMinuteCadence = suppressed
        return row
    }

    @MainActor
    private func calibrationHistorySQLiteStack() throws -> CoreDataManager {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CalibrationHistory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try CoreDataManager(testModelName: ConstantsCoreData.modelName,
                                   persistentStoreURL: directory.appendingPathComponent("history.sqlite"))
    }

    @MainActor
    func testCalibrationHistoryBoundsMaterializedSQLiteRowsAndMatchesFullHistory() throws {
        let stack = try calibrationHistorySQLiteStack()
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sensor = Sensor(startDate: now.addingTimeInterval(-400_000), nsManagedObjectContext: context)
        for index in 1...5_000 {
            calibrationHistoryRow("stored-\(index)", at: now.addingTimeInterval(-Double(index) * 60),
                                  sensor: sensor, context: context, calculated: Double(100 + index % 40))
        }
        try context.obtainPermanentIDs(for: [sensor])
        let sensorObjectID = sensor.objectID
        XCTAssertTrue(stack.saveChangesSynchronously())
        context.reset()
        stack.privateManagedObjectContext.performAndWait { stack.privateManagedObjectContext.reset() }
        context.retainsRegisteredObjects = true
        let reloadedSensor = try XCTUnwrap(context.existingObject(with: sensorObjectID) as? Sensor)
        let actual = BgReadingsAccessor(coreDataManager: stack).calibrationHistory(before: now, for: reloadedSensor)
        // Assert before the reference fetch itself materializes the complete history.
        let materializedCount = context.registeredObjects.filter { $0 is BgReading }.count
        XCTAssertGreaterThanOrEqual(materializedCount, 3)
        XCTAssertLessThanOrEqual(materializedCount, 32, "The normal path must not materialize all 5,000 rows")
        XCTAssertEqual(actual.map(\.id), ["stored-1", "stored-2", "stored-3"])
        XCTAssertEqual(actual.map(\.objectID),
                       try calibrationHistoryReference(stack, before: now, sensor: reloadedSensor).map(\.objectID))
    }

    @MainActor
    func testCalibrationHistoryPreservesSensorTimeRawAndSuppressedSelection() throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sensor = Sensor(startDate: now.addingTimeInterval(-3_600), nsManagedObjectContext: context)
        let other = Sensor(startDate: now.addingTimeInterval(-4_000), nsManagedObjectContext: context)
        calibrationHistoryRow("future", at: now.addingTimeInterval(1), sensor: sensor, context: context)
        calibrationHistoryRow("at-boundary", at: now, sensor: sensor, context: context)
        calibrationHistoryRow("other-sensor", at: now.addingTimeInterval(-1), sensor: other, context: context)
        calibrationHistoryRow("zero-raw", at: now.addingTimeInterval(-2), sensor: sensor, context: context, raw: 0)
        calibrationHistoryRow("negative-raw", at: now.addingTimeInterval(-3), sensor: sensor, context: context, raw: -1)
        calibrationHistoryRow("suppressed", at: now.addingTimeInterval(-4), sensor: sensor, context: context, suppressed: true)
        let native38 = calibrationHistoryRow("native-38", at: now.addingTimeInterval(-5), sensor: sensor,
                                            context: context, raw: 38, calculated: 38)
        native38.ageAdjustedRawValue = 0
        calibrationHistoryRow("valid-39", at: now.addingTimeInterval(-6), sensor: sensor, context: context, calculated: 39)
        calibrationHistoryRow("older", at: now.addingTimeInterval(-7), sensor: sensor, context: context)
        let actual = BgReadingsAccessor(coreDataManager: stack).calibrationHistory(before: now, for: sensor)
        XCTAssertEqual(actual.map(\.id), ["suppressed", "native-38", "valid-39"])
        XCTAssertEqual(actual.map(\.objectID), try calibrationHistoryReference(stack, before: now, sensor: sensor).map(\.objectID))
    }

    @MainActor
    func testCalibrationHistoryInvalidPrefixFallsBackToFullSQLiteHistory() throws {
        let stack = try calibrationHistorySQLiteStack()
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sensor = Sensor(startDate: now.addingTimeInterval(-20_000), nsManagedObjectContext: context)
        for index in 1...96 {
            let row = calibrationHistoryRow("invalid-\(index)", at: now.addingTimeInterval(-Double(index)),
                                            sensor: sensor, context: context)
            switch index % 4 {
            case 0: row.calculatedValue = 0
            case 1: row.calculatedValue = ConstantsCalibrationAlgorithms.bgReadingErrorValue
            case 2: row.adjustedValue = NSNumber(value: 0)
            default: row.smoothedValue = NSNumber(value: -1)
            }
            XCTAssertFalse(row.isValidForDownstream)
        }
        for index in 1...5 {
            calibrationHistoryRow("valid-\(index)", at: now.addingTimeInterval(-100 - Double(index)),
                                  sensor: sensor, context: context, suppressed: index == 1)
        }
        XCTAssertTrue(stack.saveChangesSynchronously())
        let actual = BgReadingsAccessor(coreDataManager: stack).calibrationHistory(before: now, for: sensor)
        XCTAssertEqual(actual.map(\.id), ["valid-1", "valid-2", "valid-3"])
        XCTAssertEqual(actual.map(\.objectID), try calibrationHistoryReference(stack, before: now, sensor: sensor).map(\.objectID))
    }

    @MainActor
    func testCalibrationHistoryHandlesEmptyShortAndNonFinitePendingHistory() throws {
        let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sensor = Sensor(startDate: now.addingTimeInterval(-3_600), nsManagedObjectContext: context)
        let accessor = BgReadingsAccessor(coreDataManager: stack)
        XCTAssertTrue(accessor.calibrationHistory(before: now, for: sensor).isEmpty)
        for index in 1...40 {
            let row = calibrationHistoryRow("nonfinite-\(index)", at: now.addingTimeInterval(-Double(index)),
                                            sensor: sensor, context: context)
            switch index % 4 {
            case 0: row.calculatedValue = .infinity
            case 1: row.ageAdjustedRawValue = .nan
            case 2: row.adjustedValue = NSNumber(value: Double.infinity)
            default: row.smoothedValue = NSNumber(value: Double.nan)
            }
            XCTAssertFalse(row.isValidForDownstream)
        }
        XCTAssertTrue(accessor.calibrationHistory(before: now, for: sensor).isEmpty)
        for index in 1...2 {
            calibrationHistoryRow("short-\(index)", at: now.addingTimeInterval(-50 - Double(index)),
                                  sensor: sensor, context: context)
            let actual = accessor.calibrationHistory(before: now, for: sensor)
            XCTAssertEqual(actual.count, index)
            XCTAssertEqual(actual.map(\.objectID), try calibrationHistoryReference(stack, before: now, sensor: sensor).map(\.objectID))
        }
    }

    @MainActor
    func testCalibrationHistorySQLiteIncludesPendingInsertUpdateAndDeletion() throws {
        let stack = try calibrationHistorySQLiteStack()
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sensor = Sensor(startDate: now.addingTimeInterval(-20_000), nsManagedObjectContext: context)
        let other = Sensor(startDate: now.addingTimeInterval(-30_000), nsManagedObjectContext: context)
        var stored = [BgReading]()
        for index in 1...80 {
            stored.append(calibrationHistoryRow("stored-\(index)", at: now.addingTimeInterval(-Double(index) * 60),
                                                sensor: sensor, context: context))
        }
        XCTAssertTrue(stack.saveChangesSynchronously())
        context.delete(stored[0])
        stored[1].calculatedValue = 0
        stored[2].sensor = other
        stored[3].timeStamp = now
        stored[69].timeStamp = now.addingTimeInterval(-20)
        stored[69].isSuppressedByFiveMinuteCadence = true
        calibrationHistoryRow("pending-new", at: now.addingTimeInterval(-10), sensor: sensor, context: context)
        calibrationHistoryRow("pending-invalid", at: now.addingTimeInterval(-5), sensor: sensor, context: context, calculated: 0)
        XCTAssertTrue(context.hasChanges)
        let actual = BgReadingsAccessor(coreDataManager: stack).calibrationHistory(before: now, for: sensor)
        XCTAssertEqual(actual.map(\.id), ["pending-new", "stored-70", "stored-5"])
        XCTAssertEqual(actual.map(\.objectID), try calibrationHistoryReference(stack, before: now, sensor: sensor).map(\.objectID))
        XCTAssertTrue(context.hasChanges, "History selection must not save the pending batch")
    }

    @MainActor
    func testCalibrationHistoryPreservesFullFetchOrderForTiedSQLiteTimestamps() throws {
        let stack = try calibrationHistorySQLiteStack()
        let context = stack.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sensor = Sensor(startDate: now.addingTimeInterval(-3_600), nsManagedObjectContext: context)
        for index in 0..<80 {
            calibrationHistoryRow("tied-\(index)", at: now.addingTimeInterval(-60), sensor: sensor,
                                  context: context, calculated: Double(100 + index))
        }
        XCTAssertTrue(stack.saveChangesSynchronously())
        for iteration in 0..<2 {
            if iteration == 1 {
                calibrationHistoryRow("pending-tie", at: now.addingTimeInterval(-60), sensor: sensor, context: context)
            }
            let actual = BgReadingsAccessor(coreDataManager: stack).calibrationHistory(before: now, for: sensor)
            XCTAssertEqual(actual.count, 3)
            XCTAssertEqual(actual.map(\.objectID), try calibrationHistoryReference(stack, before: now, sensor: sensor).map(\.objectID))
        }
    }

    @MainActor
    func testCalibrationHistoryPendingBackfillProducesIdenticalCalibratedValuesAndCurves() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for fixedSlope in [true, false] {
            func replay(optimized: Bool) throws -> [[Double]] {
                let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
                let context = stack.mainManagedObjectContext
                let sensor = Sensor(startDate: now.addingTimeInterval(-50_000), nsManagedObjectContext: context)
                let calibration = Calibration(timeStamp: now.addingTimeInterval(-1_800), sensor: sensor,
                    bg: 100, rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1,
                    rawTimeStamp: now.addingTimeInterval(-1_800), slope: 1.1, intercept: 4,
                    distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1,
                    deviceName: nil, nsManagedObjectContext: context)
                for index in 1...100 {
                    let row = calibrationHistoryRow("seed-\(index)", at: now.addingTimeInterval(-Double(index) * 60),
                        sensor: sensor, context: context, raw: Double(100 + index % 10),
                        calculated: Double(114 + index % 10), suppressed: index % 2 == 0)
                    row.calibration = calibration
                }
                calibrationHistoryRow("future", at: now.addingTimeInterval(3_600), sensor: sensor, context: context)
                XCTAssertTrue(stack.saveChangesSynchronously())
                let accessor = BgReadingsAccessor(coreDataManager: stack)
                let calibrator: Calibrator = fixedSlope ? Libre1Calibrator() : Libre1NonFixedSlopeCalibrator()
                var outputs = [[Double]]()
                for index in 0..<4 {
                    let date = now.addingTimeInterval(Double(index) * 60)
                    var history = optimized ? accessor.calibrationHistory(before: date, for: sensor)
                        : try calibrationHistoryReference(stack, before: date, sensor: sensor)
                    XCTAssertEqual(history.count, 3)
                    if index > 0 { XCTAssertEqual(history.first?.id, "backfill-\(index - 1)") }
                    var calibrations = [calibration]
                    let row = calibrator.createHistoricalBgReading(rawData: Double(110_000 + index * 1_000),
                        timeStamp: date, sensor: sensor, last3Readings: &history,
                        lastCalibrationsForActiveSensorInLastXDays: &calibrations,
                        firstCalibration: calibration, lastCalibration: calibration,
                        deviceName: nil, nsManagedObjectContext: context)
                    row.id = "backfill-\(index)"
                    XCTAssertTrue(row.isValidForDownstream)
                    outputs.append([row.calculatedValue, row.finalValue, row.ageAdjustedRawValue,
                                    row.calculatedValueSlope, row.a, row.b, row.c, row.ra, row.rb, row.rc,
                                    row.hideSlope ? 1 : 0, calibration.slope, calibration.intercept])
                }
                XCTAssertTrue(context.hasChanges, "Successive backfill readings remain in the pending batch")
                return outputs
            }
            XCTAssertEqual(try replay(optimized: true), try replay(optimized: false))
        }
    }
}

extension LibreWatchValuePipelineTests {
    private func offlineSnapshot(enabledAlarms: Bool = true) -> LibreWatchHandoffSnapshot {
        LibreWatchHandoffSnapshot(session: session,
            calibration: calibration(type: .factoryCalibrated, slope: 1, intercept: 0),
            ownership: .iphone, revision: 31, alarmSettings: alarmSettings(enabled: enabledAlarms),
            offlineTakeoverOfferID: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            ownershipRevision: 30)
    }

    private func offlineTransaction(version: Int = LibreWatchOfflineTakeoverTransaction.currentVersion,
                                    requestID: UUID = UUID(), originInstallationID: UUID = UUID(),
                                    createdAt: Date? = nil) -> LibreWatchOfflineTakeoverTransaction {
        let snapshot = offlineSnapshot()
        return LibreWatchOfflineTakeoverTransaction(version: version, requestID: requestID,
            originInstallationID: originInstallationID, offerID: snapshot.offlineTakeoverOfferID!,
            session: snapshot.session, calibration: snapshot.calibration!, alarmSettings: snapshot.alarmSettings!,
            startingRevision: snapshot.revision, createdAt: createdAt ?? receivedAt.addingTimeInterval(-1))
    }

    private func offlinePhoneDecision(_ transaction: LibreWatchOfflineTakeoverTransaction,
                                      owner: LibreWatchOwnership = .iphone, ownerRevision: UInt64 = 30,
                                      offerID: UUID? = nil, calibration: LibreWatchCalibrationSnapshot? = nil,
                                      settings: LibreWatchAlarmSettings? = nil,
                                      receipt: LibreWatchOfflineTakeoverReceipt? = nil) -> LibreWatchOfflineTakeoverPolicy.PhoneDecision {
        LibreWatchOfflineTakeoverPolicy.phoneDecision(transaction: transaction, currentSession: session,
            currentCalibration: calibration ?? transaction.calibration,
            currentAlarmSettings: settings ?? transaction.alarmSettings,
            activeOfferID: offerID ?? transaction.offerID, ownership: owner, ownershipRevision: ownerRevision,
            receipt: receipt, at: receivedAt)
    }

    func testLegacyHandoffDecodesButDoesNotAuthorizeOfflineTakeover() throws {
        let snapshot = LibreWatchHandoffSnapshot(session: session,
            calibration: calibration(type: .factoryCalibrated, slope: 1, intercept: 0),
            ownership: .iphone, revision: 31, alarmSettings: alarmSettings())
        let data = try JSONEncoder().encode(snapshot)
        let restored = try JSONDecoder().decode(LibreWatchHandoffSnapshot.self, from: data)
        XCTAssertTrue(restored.isValid)
        XCTAssertNil(restored.offlineTakeoverOfferID)
        XCTAssertNil(restored.ownershipRevision)
        XCTAssertNil(restored.offlineTakeoverReceipt)
        XCTAssertFalse(LibreWatchOfflineTakeoverPolicy.canBegin(snapshot: restored, session: session,
            calibration: restored.calibration, alarmSettings: restored.alarmSettings, notificationsAuthorized: true))
    }

    func testOfflineCapabilityRequiresMatchingCachedCalibrationAlarmsAndPermissions() throws {
        let snapshot = offlineSnapshot()
        XCTAssertEqual(try JSONDecoder().decode(LibreWatchHandoffSnapshot.self,
            from: JSONEncoder().encode(snapshot)), snapshot)
        XCTAssertTrue(LibreWatchOfflineTakeoverPolicy.canBegin(snapshot: snapshot, session: session,
            calibration: snapshot.calibration, alarmSettings: snapshot.alarmSettings, notificationsAuthorized: true))
        XCTAssertFalse(LibreWatchOfflineTakeoverPolicy.canBegin(snapshot: snapshot, session: session,
            calibration: snapshot.calibration, alarmSettings: snapshot.alarmSettings, notificationsAuthorized: false))
        XCTAssertFalse(LibreWatchOfflineTakeoverPolicy.canBegin(snapshot: snapshot, session: session,
            calibration: calibration(type: .factoryCalibrated, slope: 1, intercept: 0, revision: 11),
            alarmSettings: snapshot.alarmSettings, notificationsAuthorized: true))
        var changed = snapshot.alarmSettings!
        changed.revision += 1
        XCTAssertFalse(LibreWatchOfflineTakeoverPolicy.canBegin(snapshot: snapshot, session: session,
            calibration: snapshot.calibration, alarmSettings: changed, notificationsAuthorized: true))
        let disabled = offlineSnapshot(enabledAlarms: false)
        XCTAssertTrue(LibreWatchOfflineTakeoverPolicy.canBegin(snapshot: disabled, session: session,
            calibration: disabled.calibration, alarmSettings: disabled.alarmSettings, notificationsAuthorized: false))
    }

    func testOfflineCapabilityCannotBeAddedWithoutAnOwnershipEpochOrMatchingSettings() {
        var snapshot = offlineSnapshot()
        snapshot.ownershipRevision = nil
        XCTAssertFalse(snapshot.isValid)
        snapshot = offlineSnapshot()
        snapshot.ownershipRevision = 32
        XCTAssertFalse(snapshot.isValid)
        snapshot = offlineSnapshot()
        snapshot.alarmSettings = nil
        XCTAssertFalse(snapshot.isValid)
    }

    func testOfflineTransactionRejectsUnsupportedVersionAndFutureIntent() {
        XCTAssertEqual(offlinePhoneDecision(offlineTransaction(version: 2)), .invalid)
        XCTAssertEqual(offlinePhoneDecision(offlineTransaction(createdAt: receivedAt.addingTimeInterval(3_601))), .invalid)
        XCTAssertEqual(offlinePhoneDecision(offlineTransaction()), .accept)
    }

    func testOfflineClaimRejectsRetiredOfferNewOwnershipAndChangedCalibrationOrAlarmSettings() {
        let transaction = offlineTransaction()
        XCTAssertEqual(offlinePhoneDecision(transaction, offerID: UUID()), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction, ownerRevision: 32), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .watch), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction,
            calibration: calibration(type: .factoryCalibrated, slope: 1, intercept: 0, revision: 11)), .wrongCalibration)
        var changed = transaction.alarmSettings
        changed.revision += 1
        XCTAssertEqual(offlinePhoneDecision(transaction, settings: changed), .wrongAlarmSettings)
        XCTAssertEqual(LibreWatchOfflineTakeoverPolicy.phoneDecision(transaction: transaction,
            currentSession: nil, currentCalibration: transaction.calibration,
            currentAlarmSettings: transaction.alarmSettings, activeOfferID: transaction.offerID,
            ownership: .iphone, ownershipRevision: 30, receipt: nil, at: receivedAt), .wrongSession)
    }

    func testOfflineReceiptPersistsIdempotentAcceptanceAndRetirementAcrossRestart() throws {
        let defaults = isolatedDefaults()
        let transaction = offlineTransaction()
        var receipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 32, state: .accepted)
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeoverReceipt(receipt, defaults: defaults))
        let restarted = try XCTUnwrap(LibreWatchSessionStore.loadOfflineTakeoverReceipt(defaults: defaults))
        XCTAssertEqual(restarted, receipt)
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .watch, ownerRevision: 32, receipt: restarted), .duplicate)
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .watch, ownerRevision: 33, receipt: restarted), .staleOwnership,
            "The explicit epoch is persisted before receipt retirement or owner changes")
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .iphone, ownerRevision: 32, receipt: restarted), .staleOwnership)
        receipt.state = .retired
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeoverReceipt(receipt, defaults: defaults))
        let retired = try XCTUnwrap(LibreWatchSessionStore.loadOfflineTakeoverReceipt(defaults: defaults))
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .watch, receipt: retired), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .iphone, receipt: retired), .staleOwnership)
    }

    func testOfflineReleasingReceiptResumesBothSidesOfDurableOwnershipWrite() throws {
        let transaction = offlineTransaction()
        let receipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 0, state: .releasing)
        XCTAssertTrue(receipt.isValid)
        for owner in [LibreWatchOwnership.iphone, .releasingToWatch, .watch] {
            XCTAssertEqual(offlinePhoneDecision(transaction, owner: owner, receipt: receipt), .resume)
        }
        XCTAssertEqual(offlinePhoneDecision(transaction, ownerRevision: 32, receipt: receipt), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .releasingToWatch, ownerRevision: 32, receipt: receipt), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction, offerID: UUID(), receipt: receipt), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(transaction, owner: .releasingToPhone, receipt: receipt), .staleOwnership)
        XCTAssertEqual(offlinePhoneDecision(offlineTransaction(), owner: .iphone, receipt: receipt), .conflictingRequest,
            "A crash before the owner write must not let a second request replace the durable first intent")
        var retired = receipt
        retired.state = .retired
        XCTAssertFalse(retired.isValid, "Retirement must first record the explicit ownership revision")
        retired.acceptedRevision = 32
        XCTAssertTrue(retired.isValid)
    }

    func testOfflineReceiptCannotAcknowledgeConflictingRequestOrAnotherWatchInstallation() {
        let transaction = offlineTransaction()
        let receipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 32, state: .accepted)
        let changedOrigin = offlineTransaction(requestID: transaction.requestID, originInstallationID: UUID())
        XCTAssertFalse(receipt.matches(changedOrigin))
        XCTAssertEqual(offlinePhoneDecision(changedOrigin, owner: .watch, receipt: receipt), .conflictingRequest)
        let changedTime = offlineTransaction(requestID: transaction.requestID,
            originInstallationID: transaction.originInstallationID, createdAt: transaction.createdAt.addingTimeInterval(1))
        XCTAssertFalse(receipt.matches(changedTime))
        XCTAssertEqual(offlinePhoneDecision(changedTime, owner: .watch, receipt: receipt), .conflictingRequest)
    }

    func testOfflineAttemptPersistsAcrossRestartWithoutExpiringOrConsumingAnotherCounter() throws {
        let defaults = isolatedDefaults()
        var pending = LibreWatchOfflineTakeoverState(transaction:
            offlineTransaction(createdAt: receivedAt.addingTimeInterval(-8 * 60 * 60)))
        XCTAssertTrue(pending.canAttemptInitialUnlock(counter: session.unlockCount + 1))
        XCTAssertFalse(pending.canAttemptInitialUnlock(counter: session.unlockCount + 2))
        pending.attemptedUnlockCounter = session.unlockCount + 1
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeover(pending, defaults: defaults))
        var restarted = try XCTUnwrap(LibreWatchSessionStore.loadOfflineTakeover(defaults: defaults))
        XCTAssertEqual(restarted, pending)
        XCTAssertNil(restarted.confirmedAt)
        XCTAssertFalse(restarted.canAttemptInitialUnlock(counter: session.unlockCount + 1))
        XCTAssertFalse(restarted.canAttemptInitialUnlock(counter: session.unlockCount + 2))
        restarted.initialAttemptFailed = true
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeover(restarted, defaults: defaults))
        XCTAssertTrue(try XCTUnwrap(LibreWatchSessionStore.loadOfflineTakeover(defaults: defaults)).initialAttemptFailed)
        XCTAssertFalse(restarted.isReconciled)
    }

    func testOfflineStateRejectsCounterJumpAndConfirmationWithoutAnUnlockAttempt() {
        var pending = LibreWatchOfflineTakeoverState(transaction: offlineTransaction())
        pending.attemptedUnlockCounter = session.unlockCount + 2
        XCTAssertFalse(pending.isValid)
        pending.attemptedUnlockCounter = nil
        pending.confirmedAt = receivedAt
        XCTAssertFalse(pending.isValid)
    }

    func testOfflineConfirmationRequiresANewValidatedFrameNotConnectionOrPriorCache() {
        var pending = LibreWatchOfflineTakeoverState(transaction: offlineTransaction())
        let current = payload(raw: 847, previousRaw: 829, domain: .factoryNativeMGDL)
        XCTAssertFalse(pending.confirmReceivedFrame(current, at: receivedAt))
        pending.attemptedUnlockCounter = session.unlockCount + 1
        XCTAssertNil(pending.confirmedAt)
        XCTAssertFalse(pending.confirmReceivedFrame(payload(raw: 847, previousRaw: 829,
            domain: .factoryNativeMGDL, at: receivedAt.addingTimeInterval(-2)), at: receivedAt))
        XCTAssertFalse(pending.confirmReceivedFrame(payload(raw: 847, previousRaw: 829,
            domain: .factoryNativeMGDL, sessionID: UUID()), at: receivedAt))
        XCTAssertFalse(pending.confirmReceivedFrame(payload(raw: 847, previousRaw: 829,
            domain: .factoryNativeMGDL, revision: 9), at: receivedAt))
        XCTAssertFalse(pending.confirmReceivedFrame(payload(raw: 0, previousRaw: 829,
            domain: .factoryNativeMGDL), at: receivedAt))
        XCTAssertTrue(pending.confirmReceivedFrame(current, at: receivedAt))
        XCTAssertEqual(pending.confirmedAt, receivedAt)
        XCTAssertFalse(pending.isReconciled, "A direct frame alone does not acknowledge phone persistence")
    }

    func testOfflinePhoneReceiptAllowsOnlyNormalNextActualCounterAfterFailedCachedAttempt() {
        let transaction = offlineTransaction()
        var pending = LibreWatchOfflineTakeoverState(transaction: transaction)
        pending.attemptedUnlockCounter = session.unlockCount + 1
        pending.initialAttemptFailed = true
        pending.receipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 32, state: .accepted)
        var current = session
        current.unlockCount = 12
        XCTAssertTrue(pending.isReconciled)
        XCTAssertFalse(pending.canAttemptInitialUnlock(counter: 13))
        XCTAssertTrue(pending.canAttemptInitialUnlock(counter: 13, currentSession: current))
        XCTAssertFalse(pending.canAttemptInitialUnlock(counter: 14, currentSession: current))
        pending.attemptedUnlockCounter = 13
        XCTAssertTrue(pending.isValid)
        let changedCalibration = calibration(type: .factoryCalibrated, slope: 1, intercept: 0, revision: 11)
        XCTAssertTrue(pending.confirmReceivedFrame(payload(raw: 847, previousRaw: 829,
            domain: .factoryNativeMGDL, revision: 11), currentCalibration: changedCalibration, at: receivedAt))
        XCTAssertFalse(pending.initialAttemptFailed)
        XCTAssertEqual(pending.confirmedAt, receivedAt)
    }

    func testOfflinePersistencePreservesCorruptAndFuturePendingIntentBytes() throws {
        let defaults = isolatedDefaults()
        let pending = LibreWatchOfflineTakeoverState(transaction: offlineTransaction())
        for invalid in [Data("interrupted".utf8), try JSONEncoder().encode(
            LibreWatchOfflineTakeoverState(transaction: offlineTransaction(version: 2)))] {
            defaults.set(invalid, forKey: LibreWatchMessageKey.persistedOfflineTakeover)
            XCTAssertTrue(LibreWatchSessionStore.hasOfflineTakeoverRecord(defaults: defaults))
            XCTAssertNil(LibreWatchSessionStore.loadOfflineTakeover(defaults: defaults))
            XCTAssertFalse(LibreWatchSessionStore.saveOfflineTakeover(pending, defaults: defaults))
            XCTAssertEqual(defaults.data(forKey: LibreWatchMessageKey.persistedOfflineTakeover), invalid)
        }
    }

    func testOfflineReceiptCannotArriveAheadOfItsAuthoritativeSnapshotRevision() {
        let transaction = offlineTransaction()
        var snapshot = offlineSnapshot()
        snapshot.offlineTakeoverReceipt = LibreWatchOfflineTakeoverReceipt(
            transaction: transaction, acceptedRevision: 32, state: .accepted)
        XCTAssertFalse(snapshot.isValid)
        snapshot.offlineTakeoverReceipt?.acceptedRevision = 31
        XCTAssertFalse(snapshot.isValid, "The accepted receipt must follow its starting revision")
    }

    func testInterruptedOfflineReceiptRetirementCannotPublishAnOldAcceptedGrant() throws {
        let transaction = offlineTransaction()
        let receipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 32, state: .accepted)
        let defaults = isolatedDefaults()
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeoverReceipt(receipt, defaults: defaults))
        LibreWatchSessionStore.saveOwnership(.watch, defaults: defaults)
        // Simulate stopping after the revocation epoch, before receipt/owner writes.
        LibreWatchSessionStore.saveOwnershipRevision(33, defaults: defaults)
        let restarted = try XCTUnwrap(LibreWatchSessionStore.loadOfflineTakeoverReceipt(defaults: defaults))
        let epoch = LibreWatchSessionStore.loadOwnershipRevision(defaults: defaults)
        XCTAssertFalse(restarted.isConsistent(withOwnershipRevision: epoch))
        var snapshot = LibreWatchHandoffSnapshot(session: session, calibration: transaction.calibration,
            ownership: LibreWatchSessionStore.loadOwnership(defaults: defaults), revision: 34,
            alarmSettings: transaction.alarmSettings, ownershipRevision: epoch, offlineTakeoverReceipt: restarted)
        XCTAssertFalse(snapshot.isValid, "A newer envelope cannot revive a receipt revoked by an explicit owner epoch")
        snapshot.offlineTakeoverReceipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction,
            acceptedRevision: 0, state: .releasing)
        XCTAssertFalse(snapshot.isValid)
        snapshot.offlineTakeoverReceipt = LibreWatchOfflineTakeoverReceipt(transaction: transaction,
            acceptedRevision: 33, state: .retired)
        XCTAssertTrue(snapshot.isValid, "The explicit retirement remains usable after safe owner reconciliation")
    }

    func testOfflineStoreClearRemovesCapabilityPendingIntentAndReceiptTogether() {
        let defaults = isolatedDefaults()
        let transaction = offlineTransaction()
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeover(
            LibreWatchOfflineTakeoverState(transaction: transaction), defaults: defaults))
        XCTAssertTrue(LibreWatchSessionStore.saveOfflineTakeoverReceipt(
            LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 32, state: .accepted), defaults: defaults))
        LibreWatchSessionStore.saveOfflineTakeoverOfferID(transaction.offerID, defaults: defaults)
        LibreWatchSessionStore.saveOwnershipRevision(32, defaults: defaults)
        LibreWatchSessionStore.clear(defaults: defaults)
        XCTAssertFalse(LibreWatchSessionStore.hasOfflineTakeoverRecord(defaults: defaults))
        XCTAssertNil(LibreWatchSessionStore.loadOfflineTakeoverReceipt(defaults: defaults))
        XCTAssertNil(LibreWatchSessionStore.loadOfflineTakeoverOfferID(defaults: defaults))
        XCTAssertEqual(LibreWatchSessionStore.loadOwnershipRevision(defaults: defaults), 0)
    }

    func testCorruptOfflineIntentNeedsExplicitEpochAndSurvivesLostOnlineReply() throws {
        let old = offlineSnapshot()
        func allows(_ snapshot: LibreWatchHandoffSnapshot) -> Bool {
            LibreWatchOfflineTakeoverPolicy.allowsCorruptRecordRecovery(snapshot: snapshot,
                acceptedRevision: old.revision, currentSession: session)
        }
        let metadata = LibreWatchHandoffSnapshot(session: session, calibration: old.calibration,
            ownership: .iphone, revision: 50, alarmSettings: old.alarmSettings,
            offlineTakeoverOfferID: old.offlineTakeoverOfferID, ownershipRevision: old.ownershipRevision)
        XCTAssertFalse(allows(metadata), "A newer context must not erase an unknown consumed counter")
        let freshPhone = LibreWatchHandoffSnapshot(session: session, calibration: old.calibration,
            ownership: .iphone, revision: 52, alarmSettings: old.alarmSettings,
            offlineTakeoverOfferID: UUID(), ownershipRevision: 51)
        XCTAssertTrue(allows(freshPhone))
        let onlineGrant = LibreWatchHandoffSnapshot(session: session, calibration: old.calibration,
            ownership: .watch, revision: 53, alarmSettings: old.alarmSettings, ownershipRevision: 52)
        let afterRestart = try JSONDecoder().decode(LibreWatchHandoffSnapshot.self,
            from: JSONEncoder().encode(onlineGrant))
        XCTAssertTrue(allows(afterRestart), "The explicit native grant survives a lost reply and ephemeral request marker")
        let ordinaryWatch = LibreWatchHandoffSnapshot(session: session, calibration: old.calibration,
            ownership: .watch, revision: 53, alarmSettings: old.alarmSettings, ownershipRevision: 30)
        XCTAssertFalse(allows(ordinaryWatch), "A newer snapshot with the old epoch is not an online repair grant")
        let uncalibrated = LibreWatchHandoffSnapshot(session: session, calibration: nil,
            ownership: .watch, revision: 53, alarmSettings: old.alarmSettings, ownershipRevision: 52)
        XCTAssertFalse(allows(uncalibrated))
        XCTAssertFalse(allows(old))
    }
}

extension LibreWatchValuePipelineTests {
    func testWatchColdLaunchAcceptsEscalationBeforePermissionAndRetainsOnlyCurrentCandidate() throws {
        let settings = alarmSettings()
        let lease = alarmDelegation(settings)
        var state = LibreWatchAlarmState()
        state.use(settings)
        let first = UUID()
        _ = state.accept(id: first, measuredAt: receivedAt, glucose: 70, settings: settings,
                         delegation: lease, watchOwnsSensor: true, now: receivedAt)
        let episode = try XCTUnwrap(state.episode)
        state.recordAutomaticThrottle(.low, readingID: first, until: receivedAt.addingTimeInterval(300))
        var restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
        var queue = WatchGlucoseDeliveryQueue()
        let now = receivedAt.addingTimeInterval(60)
        let urgent = UUID()
        let rule = try XCTUnwrap(restored.accept(id: urgent, measuredAt: now, glucose: 38, settings: settings,
            delegation: lease, watchOwnsSensor: true, now: now))
        XCTAssertEqual(rule.kind, .veryLow)
        let candidate = WatchGlucoseDeliveryQueue.Candidate(id: urgent, glucose: 38, measuredAt: now,
            settings: settings, rule: rule, quietGeneration: 0, silenceGeneration: 0)
        queue.holdForPermission(candidate)
        XCTAssertNil(queue.submitting)
        XCTAssertFalse(restored.snoozeNotification(kind: .low, session: settings.sessionID.uuidString,
            reading: first, episodeID: episode.id, identifier: "libreWatchAlarm.1", baseline: nil,
            settings: settings, delegation: lease, watchOwnsSensor: true, notificationsAuthorized: true, at: now))
        XCTAssertTrue(restored.userSnoozes.isEmpty)
        let waiting = try XCTUnwrap(queue.takeAfterPermission())
        XCTAssertTrue(restored.glucoseNotificationIsCurrent(readingID: waiting.id, rule: waiting.rule,
            submittedSettings: waiting.settings, currentSettings: settings, delegation: lease,
            watchOwnsSensor: true, notificationsAuthorized: true, now: now))
        XCTAssertNil(queue.takeAfterPermission())
        queue.holdForPermission(candidate)
        queue.holdForPermission(nil)
        XCTAssertNil(queue.takeAfterPermission(), "Normalization must discard the waiting candidate")
        queue.holdForPermission(candidate)
        queue.cancel()
        XCTAssertNil(queue.takeAfterPermission(), "Denial or handoff must discard the waiting candidate")
    }

    func testWatchPauseGenerationsSurviveRestartAndRetireOnlyAffectedEpisodes() throws {
        let settings = alarmSettings()
        let lease = alarmDelegation(settings)
        for value in [38.0, 70, 190, 270] {
            var state = LibreWatchAlarmState()
            state.use(settings)
            state.beganMealQuiet()
            state.beganSelectiveSilence()
            let id = UUID()
            let rule = try XCTUnwrap(state.accept(id: id, measuredAt: receivedAt, glucose: value, settings: settings,
                delegation: lease, watchOwnsSensor: true, now: receivedAt))
            var restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(state))
            XCTAssertEqual(restored.mealQuietGeneration, 1)
            XCTAssertEqual(restored.selectiveSilenceGeneration, 1)
            var current = restored
            XCTAssertTrue(current.snoozeNotification(kind: rule.kind, session: settings.sessionID.uuidString,
                reading: id, episodeID: state.episode?.id, identifier: "libreWatchAlarm.\(rule.kind.rawValue)",
                baseline: nil, settings: settings, delegation: lease, watchOwnsSensor: true,
                notificationsAuthorized: true, at: receivedAt.addingTimeInterval(1)))
            restored.beganMealQuiet()
            XCTAssertEqual(restored.episode == nil, rule.kind == .high)
            restored.beganSelectiveSilence()
            XCTAssertEqual(restored.episode == nil, rule.kind == .high || rule.kind == .veryHigh)
        }
    }

    func testWatchSnoozeRequiresContinuousCurrentEpisodeAndCurrentAuthority() throws {
        let settings = alarmSettings()
        let lease = alarmDelegation(settings)
        let first = UUID()
        var state = LibreWatchAlarmState()
        state.use(settings)
        state.beginWatchOwnership(at: receivedAt)
        XCTAssertEqual(state.accept(id: first, measuredAt: receivedAt, glucose: 70, settings: settings,
            delegation: lease, watchOwnsSensor: true, now: receivedAt)?.kind, .low)
        let episodeID = try XCTUnwrap(state.episode?.id)
        state.recordAutomaticThrottle(.low, readingID: first, until: receivedAt.addingTimeInterval(300))

        func attempt(_ value: inout LibreWatchAlarmState, at seconds: TimeInterval = 90,
                     owner: Bool = true, allowed: Bool = true, delegated: Bool = true) -> Bool {
            value.snoozeNotification(kind: .low, session: settings.sessionID.uuidString, reading: first,
                episodeID: episodeID, identifier: "libreWatchAlarm.1", baseline: nil, settings: settings,
                delegation: delegated ? lease : nil, watchOwnsSensor: owner, notificationsAuthorized: allowed,
                at: receivedAt.addingTimeInterval(seconds))
        }

        let original = state
        XCTAssertFalse(attempt(&state, owner: false))
        XCTAssertFalse(attempt(&state, allowed: false))
        XCTAssertFalse(attempt(&state, delegated: false))
        XCTAssertFalse(attempt(&state, at: 181))
        XCTAssertEqual(state, original)
        state.endWatchOwnership()
        state.beginWatchOwnership(at: receivedAt.addingTimeInterval(60))
        XCTAssertFalse(attempt(&state), "A new handoff cannot revive the previous owner's action")

        for next in [38.0, 115, 270, 69] {
            var restored = try JSONDecoder().decode(LibreWatchAlarmState.self, from: JSONEncoder().encode(original))
            let when = receivedAt.addingTimeInterval(60)
            _ = restored.accept(id: UUID(), measuredAt: when, glucose: next, settings: settings,
                                delegation: lease, watchOwnsSensor: true, now: when)
            let before = restored
            XCTAssertEqual(attempt(&restored), next == 69)
            if next == 69 {
                XCTAssertEqual(restored.snoozedUntil(.low, settings: settings), receivedAt.addingTimeInterval(990))
                XCTAssertEqual(restored.snoozedUntil(.veryLow, settings: settings), .distantPast)
                XCTAssertFalse(attempt(&restored), "The same action cannot extend a user pause")
            } else {
                XCTAssertEqual(restored, before, "Escalation or normalization makes the earlier low stale")
                let again = receivedAt.addingTimeInterval(120)
                _ = restored.accept(id: UUID(), measuredAt: again, glucose: 70, settings: settings,
                                    delegation: lease, watchOwnsSensor: true, now: again)
                XCTAssertFalse(attempt(&restored, at: 121), "A second low is a different episode")
            }
        }
    }

    func testWatchMissedActionRequiresTheCurrentlyScheduledBaselineAndDeadline() throws {
        let fixture = try alarmReadinessFixture()
        let settings = try XCTUnwrap(fixture.configuration.settings)
        let id = try XCTUnwrap(fixture.state.scheduledMissedID)
        var state = fixture.state
        func attempt(at seconds: TimeInterval) -> Bool {
            state.snoozeNotification(kind: .missed, session: settings.sessionID.uuidString, reading: nil,
                episodeID: nil, identifier: id, baseline: receivedAt, settings: settings,
                delegation: fixture.configuration.delegation, watchOwnsSensor: true,
                notificationsAuthorized: true, at: receivedAt.addingTimeInterval(seconds))
        }
        XCTAssertFalse(attempt(at: 299))
        XCTAssertTrue(attempt(at: 301))
        XCTAssertFalse(attempt(at: 302))
        state = fixture.state
        state.lastReadingAt = receivedAt.addingTimeInterval(60)
        XCTAssertFalse(attempt(at: 301))
        XCTAssertTrue(state.userSnoozes.isEmpty)
    }

    func testWatchRejectedMissedReplacementRetainsLastDeadlineAndRechecksRetryAndLateReply() throws {
        let fixture = try alarmReadinessFixture()
        var state = fixture.state
        let config = fixture.configuration
        let now = receivedAt.addingTimeInterval(60)
        state.lastReadingID = UUID()
        state.lastReadingAt = now
        let previous = state
        func candidate(at seconds: TimeInterval) throws -> LibreWatchMissedDeadline {
            try XCTUnwrap(LibreWatchMissedDeadline(state: state, configuration: config, watchOwnsSensor: true,
                                                   authorized: true, now: now.addingTimeInterval(seconds)))
        }
        func evidence(_ request: LibreWatchMissedDeadline) -> LibreWatchAlarmPendingRequest {
            .init(identifier: request.identifier, kind: .missed, sessionID: request.sessionID.uuidString,
                  baseline: request.baseline, triggerInterval: request.interval, repeats: false)
        }
        let first = try candidate(at: 0)
        XCTAssertNotEqual(first.identifier, previous.scheduledMissedID)
        let fallbackID = try XCTUnwrap(previous.scheduledMissedID)
        let firedAt = try XCTUnwrap(previous.scheduledMissedAt)
        let atFallback = try candidate(at: firedAt.timeIntervalSince(now))
        XCTAssertTrue(atFallback.needsReplacement(whenPresenting: fallbackID, baseline: receivedAt,
            state: state, at: firedAt), "A stale foreground fallback must re-arm the current deadline")
        XCTAssertFalse(atFallback.needsReplacement(whenPresenting: first.identifier, baseline: now,
            state: state, at: firedAt))
        XCTAssertFalse(atFallback.needsReplacement(whenPresenting: "unrelated", baseline: receivedAt,
            state: state, at: firedAt))
        XCTAssertFalse(first.confirm(nil, delivered: false, state: &state, configuration: config,
            watchOwnsSensor: true, authorized: true, now: now))
        XCTAssertEqual(state, previous, "Rejected add must leave the previous deadline intact")
        XCTAssertEqual(LibreWatchMissedDeadline.retryDelays, [1, 4])
        let retry = try candidate(at: 1)
        XCTAssertEqual(retry.date, first.date, "Retry must not extend the deadline")
        XCTAssertFalse(retry.confirm(evidence(first), delivered: false, state: &state, configuration: config,
            watchOwnsSensor: true, authorized: true, now: now.addingTimeInterval(1)))
        XCTAssertEqual(state, previous)
        let last = try candidate(at: 5)
        let accepted = evidence(last)
        XCTAssertFalse(last.confirm(accepted, delivered: false, state: &state, configuration: config,
            watchOwnsSensor: false, authorized: true, now: now.addingTimeInterval(5)))
        XCTAssertFalse(last.confirm(accepted, delivered: false, state: &state, configuration: config,
            watchOwnsSensor: true, authorized: false, now: now.addingTimeInterval(5)))
        XCTAssertEqual(state, previous)
        XCTAssertTrue(last.confirm(accepted, delivered: false, state: &state, configuration: config,
            watchOwnsSensor: true, authorized: true, now: now.addingTimeInterval(5)))
        XCTAssertEqual(state.scheduledMissedID, first.identifier)
        XCTAssertEqual(state.scheduledMissedAt, first.date)
        XCTAssertEqual(state.scheduledMissedInterval, 295)
        state.lastReadingAt = now.addingTimeInterval(60)
        let newer = state
        XCTAssertFalse(first.confirm(evidence(first), delivered: false, state: &state, configuration: config,
            watchOwnsSensor: true, authorized: true, now: now.addingTimeInterval(60)))
        XCTAssertEqual(state, newer)
    }

    func testWatchMissedDeadlineSurvivesPendingDisableButStopsForConfirmedDisable() throws {
        var fixture = try alarmReadinessFixture()
        var disabled = alarmSettings(enabled: false)
        disabled.revision += 1
        XCTAssertTrue(fixture.configuration.propose(disabled, session: session))
        XCTAssertNotNil(LibreWatchMissedDeadline(state: fixture.state, configuration: fixture.configuration,
            watchOwnsSensor: true, authorized: true, now: receivedAt))
        XCTAssertTrue(fixture.configuration.confirm(alarmDelegation(disabled), session: session))
        XCTAssertNil(LibreWatchMissedDeadline(state: fixture.state, configuration: fixture.configuration,
            watchOwnsSensor: true, authorized: true, now: receivedAt))
        fixture.state.clearMissedNotification()
        XCTAssertNil(fixture.state.scheduledMissedID)
        XCTAssertNil(fixture.state.scheduledMissedConfirmed)
        XCTAssertNil(fixture.state.scheduledMissedInterval)
        XCTAssertNil(fixture.state.scheduledMissedAt)
    }

    func testWatchTapPolicyAndLocalProbeAreIndependentOfDiscreetAndRealAlarms() throws {
        let defaults = isolatedDefaults()
        for discreet in [false, true] {
            if discreet { XCTAssertTrue(DiscreetAlertPeriod.start(minutes: 30, at: receivedAt, defaults: defaults)) }
            XCTAssertEqual(DiscreetAlertPeriod.active(at: receivedAt, defaults: defaults), discreet)
            for kind in LibreWatchAlarmKind.allCases {
                for sound in [false, true] {
                    for vibrate in [false, true] {
                        let rule = LibreWatchAlarmRule(kind: kind, startMinute: 0, value: 1, enabled: true,
                            snoozeMinutes: 15, allowsSnooze: true, soundEnabled: sound, vibrate: vibrate, title: "Test")
                        XCTAssertFalse(rule.requestsForegroundTap(active: false))
                        XCTAssertEqual(rule.requestsForegroundTap(active: true), kind != .missed && vibrate && !sound)
                    }
                }
            }
        }
        for sound in [false, true] {
            let probe = LibreWatchAlarmTest.request(sound: sound)
            XCTAssertFalse(ForecastAlertDeliveryTest.isTest(probe.identifier))
            XCTAssertFalse(probe.identifier.hasPrefix("libreWatchAlarm."))
            XCTAssertTrue(probe.content.categoryIdentifier.isEmpty)
            XCTAssertTrue(probe.content.userInfo.isEmpty)
            XCTAssertEqual(probe.content.sound != nil, sound)
            let trigger = try XCTUnwrap(probe.trigger as? UNTimeIntervalNotificationTrigger)
            XCTAssertEqual(trigger.timeInterval, 15)
            XCTAssertFalse(trigger.repeats)
        }
    }
}
