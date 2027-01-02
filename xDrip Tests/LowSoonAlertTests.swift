import XCTest
import UserNotifications
@testable import xdrip

final class LowSoonReadingLookupTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor func testFreshnessIsInclusiveAndCheckedAgainAfterTheLookup() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let accessor = BgReadingsAccessor(coreDataManager: core)
        let context = core.mainManagedObjectContext
        let sensor = Sensor(startDate: now.addingTimeInterval(-3600), nsManagedObjectContext: context)
        let row = BgReading(timeStamp: now.addingTimeInterval(-330), sensor: sensor, calibration: nil,
                            rawData: 100, deviceName: "Synthetic", nsManagedObjectContext: context)
        row.calculatedValue = 100
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertEqual(RootApplicationCoordinator.latestLowSoonReading(using: accessor) { self.now }?.id, row.id)
        var clock = now
        let expired = RootApplicationCoordinator.latestLowSoonReading(using: accessor) {
            defer { clock = clock.addingTimeInterval(0.1) }
            return clock
        }
        XCTAssertNil(expired)
        XCTAssertNil(RootApplicationCoordinator.latestLowSoonReading(using: accessor) { self.now.addingTimeInterval(600) })
    }

    @MainActor func testFreshLookupSeesCorrectionsAndDoesNotFallBackFromAFutureReading() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let accessor = BgReadingsAccessor(coreDataManager: core)
        let context = core.mainManagedObjectContext
        let sensor = Sensor(startDate: now.addingTimeInterval(-3600), nsManagedObjectContext: context)
        func add(_ offset: TimeInterval) -> BgReading {
            let row = BgReading(timeStamp: now.addingTimeInterval(offset), sensor: sensor, calibration: nil,
                                rawData: 100, deviceName: "Synthetic", nsManagedObjectContext: context)
            row.calculatedValue = 100
            return row
        }
        func latest() -> BgReading? {
            RootApplicationCoordinator.latestLowSoonReading(using: accessor) { self.now }
        }
        let first = add(-60)
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertEqual(latest()?.id, first.id)
        first.calculatedValue = 105
        XCTAssertEqual(latest()?.finalValue, 105)
        let current = add(0)
        XCTAssertEqual(latest()?.id, current.id)
        let future = add(1)
        XCTAssertNil(latest())
        future.isSuppressedByFiveMinuteCadence = true
        XCTAssertEqual(latest()?.id, current.id)
    }
}

final class ReadingAlertRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let maximumAge = ConstantsFollower.maximumBgReadingAgeForAlertsInSeconds

    func testDelayedOrMissingReadingPreservesOnlyTheExistingMissedReadingAlertAmongOwnedAlerts() {
        let ids = AlertManager.ownedPendingNotificationIdentifiers
        let missed = AlertKind.missedreading.notificationIdentifier()
        XCTAssertTrue(ids.contains(missed))
        for date in [nil, now.addingTimeInterval(-maximumAge), now.addingTimeInterval(-24 * 60),
                     now.addingTimeInterval(1), now.addingTimeInterval(maximumAge - 1),
                     now.addingTimeInterval(maximumAge)] {
            let refresh = AlertManager.readingAlertRefresh(latest: date, now: now, maximumAge: maximumAge,
                                                          identifiers: ids, snoozeAllUntil: now,
                                                          phoneCanWarn: true)
            XCTAssertFalse(refresh.evaluate)
            XCTAssertEqual(refresh.clear, ids.filter { $0 != missed })
        }
    }

    func testStaleInputDoesNotOverrideGlobalSnoozeOrDisabledPhoneAlarm() {
        let ids = AlertManager.ownedPendingNotificationIdentifiers
        let choices: [(Date?, Bool)] = [(now.addingTimeInterval(60), true), (nil, false)]
        for (pause, enabled) in choices {
            let refresh = AlertManager.readingAlertRefresh(
                latest: now.addingTimeInterval(-maximumAge), now: now, maximumAge: maximumAge,
                identifiers: ids, snoozeAllUntil: pause, phoneCanWarn: enabled)
            XCTAssertFalse(refresh.evaluate)
            XCTAssertEqual(refresh.clear, ids)
        }
    }

    func testFreshReadingPreservesLossRequestDuringReplacement() {
        let ids = AlertManager.ownedPendingNotificationIdentifiers
        func unexpectedLookup() -> Bool {
            XCTFail("No second settings lookup for fresh readings")
            return true
        }
        for age in [0, 170, maximumAge - 0.1] {
            let refresh = AlertManager.readingAlertRefresh(latest: now.addingTimeInterval(-age), now: now,
                                                          maximumAge: maximumAge, identifiers: ids, snoozeAllUntil: nil,
                                                          phoneCanWarn: unexpectedLookup())
            XCTAssertTrue(refresh.evaluate)
            XCTAssertEqual(refresh.clear, ids.filter { $0 != AlertKind.missedreading.notificationIdentifier() })
        }
    }

    private final class Pending {
        let id = AlertKind.missedreading.notificationIdentifier()
        var request: UNNotificationRequest?
        var scheduleDate: Date?
        var clears: [[String]] = []
        var submissions = 0
        var hold = false
        var attempts: [(UNNotificationRequest, @Sendable (Error?) -> Void)] = []
        var deliveredClears = [[String]]()

        func respond(success: Bool) throws {
            let (attempt, reply) = try XCTUnwrap(attempts.first)
            attempts.removeFirst()
            if success { request = attempt }
            reply(success ? nil : NSError(domain: "Synthetic refusal", code: 1))
        }

        var delivery: AlertManager.ReadingNotifications {
            .init(clear: { ids in
                self.clears.append(ids)
                if ids.contains(self.id) { self.request = nil }
            }, add: { request, completion in
                XCTAssertEqual(request.identifier, self.id)
                self.submissions += 1
                if self.hold { self.attempts.append((request, completion)) }
                else { self.request = request; completion(nil) }
            }, scheduleDate: { self.scheduleDate ?? Date() }, clearDelivered: {
                self.deliveredClears.append($0)
            })
        }

        func delay() throws -> TimeInterval {
            let trigger = try XCTUnwrap(request?.trigger as? UNTimeIntervalNotificationTrigger)
            XCTAssertTrue(trigger.repeats)
            XCTAssertTrue(request?.content.attachments.isEmpty == true)
            return trigger.timeInterval
        }
    }

    @MainActor private func makeAlert() throws -> (AlertManager, BgReading, AlertEntry, Pending) {
        let defaults = UserDefaults.standard
        let keys = [UserDefaults.Key.isMaster.rawValue, UserDefaults.Key.snoozeAllAlertsFromDate.rawValue,
                    UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue]
        let previous = keys.map { defaults.object(forKey: $0) }
        let suite = "ReadingAlertRefreshTests." + UUID().uuidString
        let silence = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            for (key, value) in zip(keys, previous) { UserDefaults.standard.set(value, forKey: key) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        defaults.isMaster = true
        defaults.snoozeAllAlertsUntilDate = nil
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(
            forAlertKind: nil, alertTypesAccessor: AlertTypesAccessor(coreDataManager: core))
        for entry in entries { entry.isDisabled = entry.alertkind != AlertKind.missedreading.rawValue }
        let missed = try XCTUnwrap(entries.first { $0.alertkind == AlertKind.missedreading.rawValue })
        missed.value = 30
        missed.alertType.enabled = true
        missed.alertType.soundname = ""
        let reading = BgReading(timeStamp: Date().addingTimeInterval(-90 * 60), sensor: nil, calibration: nil,
                                rawData: 120, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        reading.calculatedValue = 120
        let pending = Pending()
        let manager = AlertManager(coreDataManager: core, soundPlayer: nil, silenceDefaults: silence,
                                   readingNotifications: pending.delivery)
        // Simulate an existing selective pause without posting an app-wide settings change.
        silence.set(["until": Date().addingTimeInterval(3600)], forKey: SelectiveAlarmSilence.stateKey)
        XCTAssertTrue(SelectiveAlarmSilence.isActive(defaults: silence))
        return (manager, reading, missed, pending)
    }

    @MainActor private func flushReplies() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor func testFutureReadingCannotAdvanceLossDeadlineOrPublishBadge() throws {
        let (manager, reading, _, pending) = try makeAlert()
        manager.unSnooze(alertKind: .missedreading)
        let previous = try XCTUnwrap(pending.request)
        let clock = Date()
        reading.timeStamp = clock.addingTimeInterval(120)
        XCTAssertFalse(manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge))
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertTrue(pending.request === previous)
        XCTAssertEqual(pending.submissions, 1)
        for age in [-239.0, -1, 0, 269.9, 270, 270.01, 900] {
            let date = clock.addingTimeInterval(-age)
            XCTAssertEqual(RootApplicationCoordinator.canPublishReadingBadge(measuredAt: date, now: clock),
                           age >= 0 && age <= 270)
        }
    }

    @MainActor func testTwoRefusalsKeepPreviousLossRequestAndStopRetrying() async throws {
        let (manager, reading, _, pending) = try makeAlert()
        manager.unSnooze(alertKind: .missedreading)
        let previous = try XCTUnwrap(pending.request)
        pending.hold = true
        reading.timeStamp = Date().addingTimeInterval(-10)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        XCTAssertTrue(pending.request === previous)
        for _ in 0..<2 {
            try pending.respond(success: false)
            await flushReplies()
            XCTAssertTrue(pending.request === previous)
        }
        XCTAssertEqual(pending.submissions, 3)
        XCTAssertTrue(pending.attempts.isEmpty)
        XCTAssertTrue(pending.clears.allSatisfy { !$0.contains(pending.id) })
    }

    @MainActor func testRetryRecalculatesRemainingDelayFromOriginalReading() async throws {
        let (manager, reading, _, pending) = try makeAlert()
        let clock = Date()
        reading.timeStamp = clock.addingTimeInterval(-10)
        pending.scheduleDate = clock
        pending.hold = true
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        pending.scheduleDate = clock.addingTimeInterval(15)
        try pending.respond(success: false)
        await flushReplies()
        try pending.respond(success: true)
        await flushReplies()
        XCTAssertEqual(try pending.delay(), 1775)
        XCTAssertEqual(pending.submissions, 2)
        XCTAssertFalse(pending.clears.contains([pending.id]))
    }

    @MainActor func testLateFailureCannotUndoNewerIndividualPause() async throws {
        let (manager, reading, _, pending) = try makeAlert()
        pending.hold = true
        reading.timeStamp = Date().addingTimeInterval(-10)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        pending.hold = false
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        let replacement = try XCTUnwrap(pending.request)
        try pending.respond(success: false)
        await flushReplies()
        XCTAssertTrue(pending.request === replacement)
        XCTAssertEqual(try pending.delay(), 7200, accuracy: 2)
        XCTAssertEqual(pending.submissions, 2)
    }

    @MainActor func testLateSystemAcceptanceCannotReviveCancelledLossRequest() async throws {
        let (manager, reading, entry, pending) = try makeAlert()
        pending.hold = true
        reading.timeStamp = Date().addingTimeInterval(-10)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        entry.isDisabled = true
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        try pending.respond(success: true)
        await flushReplies()
        XCTAssertNil(pending.request)
        XCTAssertEqual(pending.submissions, 1)
    }

    @MainActor func testRefusalWhileGloballyPausedDoesNotRetry() async throws {
        let (manager, reading, _, pending) = try makeAlert()
        pending.hold = true
        reading.timeStamp = Date().addingTimeInterval(-10)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(90)
        manager.refreshSnoozeAllDeadline()
        try pending.respond(success: false)
        await flushReplies()
        XCTAssertNil(pending.request)
        XCTAssertEqual(pending.submissions, 1)
    }

    @MainActor private func addPeriod(to first: AlertEntry, start: Int, minutes: Int) throws -> AlertEntry {
        let context = try XCTUnwrap(first.managedObjectContext)
        let type = AlertType(enabled: true, name: "Synthetic evening", overrideMute: false, snooze: true,
                             snoozePeriod: 10, vibrate: false, soundName: "", alertEntries: nil,
                             nsManagedObjectContext: context)
        return AlertEntry(isDisabled: false, value: minutes, triggerValue: 0, alertKind: .missedreading,
                          start: start, alertType: type, nsManagedObjectContext: context)
    }

    @MainActor func testSilentProfileWaitsForNextStartEvenWithAnOverdueReading() throws {
        let (manager, reading, current, pending) = try makeAlert()
        let clock = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026, month: 1, day: 15, hour: 21, minute: 50, second: 25)))
        pending.scheduleDate = clock
        current.alertType.enabled = false
        current.alertType.snooze = false
        _ = try addPeriod(to: current, start: 22 * 60, minutes: 30)
        reading.timeStamp = clock.addingTimeInterval(-90 * 60)
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertEqual(try pending.delay(), 575)
        XCTAssertEqual(pending.request?.content.categoryIdentifier, "textOnlySnoozeCategoryIdentifier")
        reading.timeStamp = clock.addingTimeInterval(-125)
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertEqual(try pending.delay(), 1675)
    }

    @MainActor func testMissedReadingAtMidnightUsesNewProfileAndHonorsSilentPeriods() throws {
        let (manager, reading, midnight, pending) = try makeAlert()
        let clock = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026, month: 1, day: 15, hour: 23, minute: 50)))
        pending.scheduleDate = clock
        let evening = try addPeriod(to: midnight, start: 18 * 60, minutes: 10)
        evening.alertType.snooze = false
        midnight.alertType.snooze = true
        reading.timeStamp = clock
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertEqual(try pending.delay(), 1800)
        midnight.value = 10
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertEqual(try pending.delay(), 600)
        XCTAssertEqual(pending.request?.content.categoryIdentifier, "textOnlySnoozeCategoryIdentifier")
        midnight.alertType.enabled = false
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertNil(pending.request)
        reading.timeStamp = clock.addingTimeInterval(-60)
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertEqual(try pending.delay(), 540)
    }

    @MainActor func testAddingEditingAndDeletingMissedReadingPeriodSignalsReschedulingOnlyOnSave() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let suite = "ReadingAlertSettings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let add = AlertEntryEditorViewModel(mode: .new(alertKind: .missedreading, minimumStart: 600, maximumStart: 900),
                                           coreDataManager: core, scheduleDefaults: defaults, close: {})
        XCTAssertFalse(defaults.missedReadingAlertChanged)
        add.save()
        XCTAssertTrue(defaults.missedReadingAlertChanged)
        defaults.missedReadingAlertChanged = false
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(
            forAlertKind: .missedreading, alertTypesAccessor: AlertTypesAccessor(coreDataManager: core))
        let added = try XCTUnwrap(entries.first { $0.start == 600 })
        let edit = AlertEntryEditorViewModel(mode: .edit(alertEntry: added, minimumStart: 600, maximumStart: 900),
                                            coreDataManager: core, scheduleDefaults: defaults, close: {})
        edit.value = 40
        edit.save()
        XCTAssertTrue(defaults.missedReadingAlertChanged)
        defaults.missedReadingAlertChanged = false
        edit.requestDelete()
        XCTAssertFalse(defaults.missedReadingAlertChanged)
        try XCTUnwrap(edit.confirmation).action()
        XCTAssertTrue(defaults.missedReadingAlertChanged)
        XCTAssertFalse(defaults.notLoopingAlertChanged)
    }

    @MainActor func testPreSnoozeSurvivesMissingOrDelayedReadingAndUnsnoozeReplacesOnlyItsOwnRequest() throws {
        let (manager, reading, _, pending) = try makeAlert()
        let picker = manager.createPickerViewData(forAlertKind: .missedreading, content: nil,
                                                  actionHandler: nil, cancelHandler: nil)
        picker.actionHandler(try XCTUnwrap(ConstantsAlerts.snoozeValueMinutes.firstIndex(of: 120)))
        XCTAssertEqual(pending.clears, [[pending.id]])
        XCTAssertEqual(try pending.delay(), 7200, accuracy: 2)
        XCTAssertTrue(manager.getSnoozeParameters(alertKind: .missedreading).getSnoozeValue().isSnoozed)
        for minutes in [90, 6] {
            reading.timeStamp = Date().addingTimeInterval(-TimeInterval(minutes * 60))
            _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
            XCTAssertFalse(try XCTUnwrap(pending.clears.last).contains(pending.id))
            XCTAssertEqual(pending.submissions, 1)
            XCTAssertNotNil(pending.request)
        }
        reading.timeStamp = Date().addingTimeInterval(-35 * 60)
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertFalse(try XCTUnwrap(pending.clears.last).contains(pending.id))
        XCTAssertEqual(pending.deliveredClears.last, [pending.id])
        XCTAssertEqual(try pending.delay(), 60)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .missedreading).getSnoozeValue().isSnoozed)
    }

    @MainActor func testNotificationSnoozeRebuildUsesOriginalDeadlineThenExpiresOnFreshInput() throws {
        let (manager, reading, _, pending) = try makeAlert()
        let started = Date().addingTimeInterval(-10 * 60)
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil,
                       notificationActionAt: started)
        let parameters = manager.getSnoozeParameters(alertKind: .missedreading)
        XCTAssertEqual(parameters.snoozePeriodInMinutes, 120)
        XCTAssertEqual(parameters.snoozeTimeStamp, started)
        XCTAssertEqual(try pending.delay(), 6600, accuracy: 2)
        reading.timeStamp = Date()
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        XCTAssertEqual(try pending.delay(), 6600, accuracy: 2)
        XCTAssertEqual(pending.submissions, 2)
        parameters.snoozeTimeStamp = Date().addingTimeInterval(-121 * 60)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        XCTAssertEqual(try pending.delay(), 1800)
        XCTAssertFalse(parameters.getSnoozeValue().isSnoozed)
    }

    @MainActor func testLateNotificationPickerCannotShortenScheduleAfterAReplacementReading() throws {
        let (manager, reading, _, pending) = try makeAlert()
        let picker = manager.createPickerViewData(forAlertKind: .missedreading,
            content: UNMutableNotificationContent(), actionHandler: nil, cancelHandler: nil)
        reading.timeStamp = Date()
        picker.actionHandler(try XCTUnwrap(ConstantsAlerts.snoozeValueMinutes.firstIndex(of: 10)))
        XCTAssertEqual(manager.getSnoozeParameters(alertKind: .missedreading).snoozePeriodInMinutes, 10)
        XCTAssertEqual(try pending.delay(), 1800)
        XCTAssertEqual(pending.submissions, 1)
    }

    @MainActor func testManuallyEndingSnoozeAllRestoresLossWarningDuringOutageAndRespectsIndividualPause() throws {
        let (manager, _, _, pending) = try makeAlert()
        let model = SnoozeViewModel(alertManager: manager)
        func startPause() {
            UserDefaults.standard.snoozeAllAlertsFromDate = Date()
            UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)
            _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
            XCTAssertNil(pending.request)
        }
        startPause()
        model.handleSnoozeAllToggleChanged(isOn: false)
        XCTAssertNil(UserDefaults.standard.snoozeAllAlertsUntilDate)
        XCTAssertNil(UserDefaults.standard.snoozeAllAlertsFromDate)
        XCTAssertEqual(try pending.delay(), 60)
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        startPause()
        model.handleSnoozeAllToggleChanged(isOn: false)
        XCTAssertEqual(try pending.delay(), 7200, accuracy: 2)
    }

    @MainActor func testGlobalPauseClearsAnAlreadyPlannedWarningAndRechecksOnWakeWithoutNewData() throws {
        let (manager, _, _, pending) = try makeAlert()
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertNotNil(pending.request)
        let defaults = UserDefaults.standard
        defaults.snoozeAllAlertsFromDate = Date()
        defaults.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)
        manager.refreshSnoozeAllDeadline()
        XCTAssertNil(pending.request)
        defaults.snoozeAllAlertsUntilDate = Date().addingTimeInterval(7200)
        manager.refreshSnoozeAllDeadline()
        XCTAssertNil(pending.request)
        defaults.snoozeAllAlertsUntilDate = Date().addingTimeInterval(-1)
        manager.refreshSnoozeAllDeadline()
        XCTAssertNil(defaults.snoozeAllAlertsUntilDate)
        XCTAssertEqual(try pending.delay(), 60)
        manager.refreshSnoozeAllDeadline()
        XCTAssertEqual(pending.submissions, 2)
    }

    @MainActor func testGlobalSnoozeAndDisabledRuleCancelTheExistingRequestAndBlockRearming() throws {
        let (manager, _, entry, pending) = try makeAlert()
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        XCTAssertNotNil(pending.request)
        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: maximumAge)
        XCTAssertNil(pending.request)
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertNil(pending.request)
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        XCTAssertNotNil(pending.request)
        entry.isDisabled = true
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertNil(pending.request)
        XCTAssertEqual(pending.submissions, 2)
    }
}

final class LowSoonAlertTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func points(_ values: [Double] = [95, 90, 85, 75, 80, 85, 90],
                        reference: Date? = nil) -> [GlucoseForecastPoint] {
        stride(from: 0, through: 60, by: 5).map { minute in
            GlucoseForecastPoint(date: (reference ?? now).addingTimeInterval(Double(minute) * 60),
                glucoseMgdl: values[min(minute / 5, values.count - 1)])
        }
    }

    private func outcome(points: [GlucoseForecastPoint]? = nil, reference: Date? = nil,
                         sensor: String? = "sensor-A", current: Double? = 95,
                         reason: GlucoseForecastUnavailableReason? = nil,
                         iob: Double? = 1.5) -> GlucoseForecastSafetyOutcome {
        GlucoseForecastSafetyOutcome(
            result: GlucoseForecastResult(points: points ?? self.points(reference: reference),
                referenceDate: reference ?? now, reason: reason, referenceSensorID: sensor),
            referenceGlucoseMgdl: current, activeInsulinUnits: iob, slope15MgdlPerMinute: -0.1)
    }

    private func validated(_ outcome: GlucoseForecastSafetyOutcome,
                           reference: Date? = nil, at date: Date? = nil,
                           expectedCurrent: Double = 95) -> LowSoonAlertPolicy.ValidatedPrediction? {
        LowSoonAlertPolicy.validatedPrediction(from: outcome,
            expectedReferenceDate: reference ?? now, expectedSensorID: "sensor-A",
            expectedGlucoseMgdl: expectedCurrent, at: date ?? now)
    }

    func testThresholdsAreStrictAndRequireCurrentNotAlreadyLow() {
        let currentLimit = LowSoonAlertPolicy.currentMinimumMgdl
        let predictedLimit = LowSoonAlertPolicy.predictedLimitMgdl
        XCTAssertTrue(LowSoonAlertPolicy.condition(currentMgdl: currentLimit,
                                                   minimumMgdl: predictedLimit.nextDown))
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: currentLimit.nextDown,
                                                    minimumMgdl: 4.0 / ConstantsBloodGlucose.mgDlToMmoll))
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: 6.0 / ConstantsBloodGlucose.mgDlToMmoll,
                                                    minimumMgdl: predictedLimit))
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: .nan, minimumMgdl: 60))
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: 90, minimumMgdl: .infinity))
    }

    func testRealEngineDipAndRecoveryWarnsWithoutChangingItsForecast() throws {
        // Measured downward momentum briefly crosses the warning margin before the
        // already recorded fast meal's modeled effect lifts the +30-minute endpoint.
        let samples = stride(from: -30, through: 0, by: 5).map { minute in
            GlucoseForecastSample(date: now.addingTimeInterval(Double(minute) * 60),
                glucoseMgdl: 100 - Double(minute) * 5, sensorID: "sensor-A")
        }
        let treatments = [TherapyTreatment(date: now, amount: 1, isIOB: true),
            TherapyTreatment(date: now, amount: 20, isIOB: false,
                carbohydrateDurationMinutes: TreatmentMealKind.fast.durationMinutes)]
        let input = GlucoseForecastInput(glucose: samples, treatments: treatments,
            settings: TherapyModelSettings(), sensitivityMgdlPerUnit: 40,
            carbohydrateRatioGramsPerUnit: 10, horizonMinutes: 60, now: now)
        let forecast = GlucoseForecastEngine.predict(input)
        XCTAssertNil(forecast.reason)
        let safety = outcome(points: forecast.points, current: 100, iob: 1)
        let prediction = try XCTUnwrap(validated(safety, expectedCurrent: 100))
        XCTAssertEqual(prediction.currentMgdl, 100)
        XCTAssertEqual(prediction.activeInsulinUnits, 1)
        XCTAssertEqual(prediction.minimumDate, now.addingTimeInterval(10 * 60))
        XCTAssertLessThan(prediction.minimumMgdl, LowSoonAlertPolicy.predictedLimitMgdl)
        XCTAssertGreaterThan(prediction.predicted30Mgdl, LowSoonAlertPolicy.predictedLimitMgdl)
        XCTAssertTrue(LowSoonAlertPolicy.condition(currentMgdl: prediction.currentMgdl,
                                                   minimumMgdl: prediction.minimumMgdl))
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: prediction.currentMgdl,
                                                    minimumMgdl: prediction.predicted30Mgdl),
            "the former endpoint-only decision misses this engine-produced dip")
        XCTAssertEqual(safety.result.points, forecast.points)
        XCTAssertEqual(GlucoseForecastEngine.predict(input).points, forecast.points)
    }

    func testPastDipIsExcludedAndNowBoundaryIsInterpolated() throws {
        let reference = now.addingTimeInterval(-330)
        let forecast = points([95, 75, 125], reference: reference)
        let prediction = try XCTUnwrap(validated(outcome(points: forecast, reference: reference),
            reference: reference))
        XCTAssertEqual(prediction.minimumMgdl, 80, accuracy: 1e-9)
        XCTAssertEqual(prediction.minimumDate, now)
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: prediction.currentMgdl,
                                                    minimumMgdl: prediction.minimumMgdl))
        XCTAssertEqual(prediction.windowStart, now)
        XCTAssertEqual(prediction.windowEnd, now.addingTimeInterval(30 * 60))
    }

    func testInterpolatedLowAtNowAndExactNowPointAreIncluded() throws {
        let reference = now.addingTimeInterval(-330)
        let forecast = points([95, 70, 120], reference: reference)
        let interpolated = try XCTUnwrap(validated(outcome(points: forecast, reference: reference),
            reference: reference))
        XCTAssertEqual(interpolated.minimumMgdl, 75, accuracy: 1e-9)
        XCTAssertEqual(interpolated.minimumDate, now)
        XCTAssertTrue(LowSoonAlertPolicy.condition(currentMgdl: interpolated.currentMgdl,
                                                   minimumMgdl: interpolated.minimumMgdl))
        let exactNow = reference.addingTimeInterval(300)
        let exact = try XCTUnwrap(validated(outcome(points: forecast, reference: reference),
            reference: reference, at: exactNow))
        XCTAssertEqual(exact.minimumMgdl, 70)
        XCTAssertEqual(exact.minimumDate, exactNow)
    }

    func testThirtyMinuteEndpointIsIncluded() throws {
        let prediction = try XCTUnwrap(validated(outcome(points: points([95, 95, 95, 95, 95, 95, 70]))))
        XCTAssertEqual(prediction.minimumMgdl, 70)
        XCTAssertEqual(prediction.minimumDate, now.addingTimeInterval(30 * 60))
        XCTAssertEqual(prediction.predicted30Mgdl, 70)
        XCTAssertTrue(LowSoonAlertPolicy.condition(currentMgdl: prediction.currentMgdl,
                                                   minimumMgdl: prediction.minimumMgdl))
    }

    func testAgedAnchorUsesThirtyMinutesFromNowAndRetainsReferenceThirtyValue() throws {
        let reference = now.addingTimeInterval(-330)
        let forecast = points([95, 95, 95, 95, 95, 95, 95, 80, 20], reference: reference)
        let prediction = try XCTUnwrap(validated(outcome(points: forecast, reference: reference),
            reference: reference))
        // now+30 is reference+35.5: interpolate 10% from 80 toward 20. The
        // lower points after that boundary must not influence this decision.
        XCTAssertEqual(prediction.minimumMgdl, 74, accuracy: 1e-9)
        XCTAssertEqual(prediction.minimumDate, now.addingTimeInterval(30 * 60))
        XCTAssertEqual(prediction.predicted30Mgdl, 95)
        XCTAssertTrue(LowSoonAlertPolicy.condition(currentMgdl: prediction.currentMgdl,
                                                   minimumMgdl: prediction.minimumMgdl))
    }

    func testThirtyMinuteLimitSurvivesRestartAndClockRollback() {
        XCTAssertTrue(LowSoonAlertPolicy.maySchedule(lastScheduled: nil, at: now))
        XCTAssertFalse(LowSoonAlertPolicy.maySchedule(lastScheduled: now, at: now.addingTimeInterval(1799)))
        XCTAssertTrue(LowSoonAlertPolicy.maySchedule(lastScheduled: now, at: now.addingTimeInterval(1800)))
        XCTAssertFalse(LowSoonAlertPolicy.maySchedule(lastScheduled: now, at: now.addingTimeInterval(-60)))

        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(now, forKey: LowSoonAlertState.lastScheduledDefaultsKey)
        XCTAssertTrue(LowSoonAlertState.isActive(at: now.addingTimeInterval(1799), defaults: defaults))
        XCTAssertFalse(LowSoonAlertState.isActive(at: now.addingTimeInterval(1800), defaults: defaults))
        XCTAssertFalse(LowSoonAlertState.isActive(at: now.addingTimeInterval(-1), defaults: defaults))
    }

    func testDelayedOrIncompleteForecastCannotProduceAnAlertInput() {
        let valid = outcome()
        XCTAssertNotNil(validated(valid, at: now.addingTimeInterval(330)))
        XCTAssertNil(validated(valid, at: now.addingTimeInterval(330.01)))
        XCTAssertNil(validated(valid, at: now.addingTimeInterval(-1)))
        XCTAssertNil(validated(outcome(sensor: "sensor-B")))
        XCTAssertNil(validated(valid, expectedCurrent: 96))
        XCTAssertNil(validated(valid, reference: now.addingTimeInterval(60)))
        XCTAssertNil(validated(outcome(reason: .dataUnavailable)))
        XCTAssertNil(validated(outcome(points: [])))
        XCTAssertNil(validated(outcome(points: [GlucoseForecastPoint(
            date: now.addingTimeInterval(30 * 60), glucoseMgdl: 70)])))
    }

    func testMalformedGridCannotBeSortedFilledOrPartiallyAccepted() {
        let complete = points()
        var missing = complete
        missing.remove(at: 2)
        var duplicate = complete
        duplicate.insert(complete[2], at: 2)
        var unordered = complete
        unordered.swapAt(2, 3)
        var offGrid = complete
        offGrid[2] = .init(date: complete[2].date.addingTimeInterval(1), glucoseMgdl: 85)
        var wrongAnchorDate = complete
        wrongAnchorDate[0] = .init(date: now.addingTimeInterval(-300), glucoseMgdl: 95)
        var wrongAnchorValue = complete
        wrongAnchorValue[0] = .init(date: now, glucoseMgdl: 94)
        for grid in [missing, duplicate, unordered, offGrid, wrongAnchorDate,
                     wrongAnchorValue, Array(complete.prefix(6))] {
            XCTAssertNil(validated(outcome(points: grid)))
        }
        // A 30-minute grid from the reading is insufficient when consumed 330 seconds later.
        XCTAssertNil(validated(outcome(points: Array(complete.prefix(7))), at: now.addingTimeInterval(330)))
    }

    func testEntireGridRequiresFiniteInRangeValuesAndFiniteDates() {
        for invalid in [Double.nan, .infinity, -.infinity, 19, 601] {
            for index in [3, 12] {
                var grid = points()
                grid[index] = .init(date: grid[index].date, glucoseMgdl: invalid)
                XCTAssertNil(validated(outcome(points: grid)), "Invalid glucose at point \(index)")
            }
        }
        for invalid in [Double.nan, .infinity, -.infinity] {
            for index in [3, 12] {
                var grid = points()
                grid[index] = .init(date: Date(timeIntervalSinceReferenceDate: invalid), glucoseMgdl: 90)
                XCTAssertNil(validated(outcome(points: grid)), "Invalid date at point \(index)")
            }
            let date = Date(timeIntervalSinceReferenceDate: invalid)
            XCTAssertNil(validated(outcome(), at: date))
            XCTAssertNil(validated(outcome(), reference: date))
        }
        for valid in [20.0, 600] {
            XCTAssertNotNil(validated(outcome(points: points([95, valid]))))
        }
    }

    func testUnknownOrInvalidMeasuredGlucoseAndInsulinAreUnavailable() {
        for current: Double? in [nil, .nan, .infinity, -.infinity, 0, 19, 601] {
            XCTAssertNil(validated(outcome(current: current), expectedCurrent: current ?? 95))
        }
        for iob: Double? in [nil, .nan, .infinity, -.infinity, -0.01] {
            XCTAssertNil(validated(outcome(iob: iob)))
        }
        XCTAssertNotNil(validated(outcome(iob: 0)))
        XCTAssertNil(validated(outcome(), expectedCurrent: .nan))
        XCTAssertNil(validated(outcome(), expectedCurrent: .infinity))
    }

    func testPersistedAlertKindAndIndependentNotificationOwnership() {
        XCTAssertEqual(AlertKind.lowSoon.rawValue, 14)
        XCTAssertFalse(AlertKind.lowSoon.defaultIsDisabled())
        XCTAssertFalse(AlertKind.lowSoon.needsAlertValue())
        XCTAssertFalse(AlertKind.lowSoon.supportsAlertSchedules())
        XCTAssertTrue(AlertKind.visibleAlertKinds(for: nil).contains(.lowSoon))
        XCTAssertFalse(AlertManager.ownedPendingNotificationIdentifiers.contains(AlertKind.lowSoon.notificationIdentifier()))
        XCTAssertTrue(AlertManager.ownedPendingNotificationIdentifiers.contains(AlertKind.low.notificationIdentifier()))
    }

    func testNotificationLeadsWithFirstPreventiveCrossingAndSeparatelyNamesClinicalLow() throws {
        let delay = now.addingTimeInterval(60)
        let prediction = try XCTUnwrap(validated(outcome(points: points([95, 85, 75, 65])), at: delay))
        let text = AlertManager.lowSoonNotificationBody(prediction, usesMgDl: false)
        XCTAssertTrue(text.hasPrefix("Forventes under 4,4 mmol/L om ca. 7 min. Forventes under 3,9 mmol/L om ca. 11 min."))
        let mgdl = AlertManager.lowSoonNotificationBody(prediction, usesMgDl: true)
        XCTAssertTrue(mgdl.hasPrefix("Forventes under 79 mg/dL om ca. 7 min. Forventes under 70 mg/dL om ca. 11 min."))
    }

    func testAlreadyInPreventiveBandOnlyOffersAFutureTimeForActualClinicalCrossing() throws {
        func text(_ values: [Double]) throws -> String {
            let prediction = try XCTUnwrap(validated(outcome(points: points(values), current: 75),
                                                     expectedCurrent: 75))
            return AlertManager.lowSoonNotificationBody(prediction, usesMgDl: false)
        }
        let stable = try text([75, 74, 73])
        XCTAssertTrue(stable.hasPrefix("Seneste måling er under 4,4 mmol/L."))
        XCTAssertFalse(stable.contains("3,9 mmol/L"))
        let falling = try text([75, 73, 71, 70, 69])
        XCTAssertTrue(falling.hasPrefix("Forventes under 3,9 mmol/L om ca. 14 min. Seneste måling er under 4,4 mmol/L."))
        let limit = LowSoonAlertPolicy.currentMinimumMgdl
        XCTAssertFalse(try text([75, limit, 76]).contains("3,9 mmol/L"), "Touching the clinical boundary is not crossing it")
        XCTAssertFalse(LowSoonAlertPolicy.condition(currentMgdl: limit.nextDown, minimumMgdl: 60))
    }

    func testDelayedReadingDistinguishesModeledPreventiveLowNowFromMeasuredLow() throws {
        let reference = now.addingTimeInterval(-240)
        let prediction = try XCTUnwrap(validated(outcome(points: points([95, 73, 100], reference: reference),
            reference: reference), reference: reference))
        let text = AlertManager.lowSoonNotificationBody(prediction, usesMgDl: false)
        XCTAssertTrue(text.hasPrefix("Prognosen er under 4,4 mmol/L nu."))
        XCTAssertFalse(text.contains("Seneste måling er under"))
        XCTAssertFalse(text.contains("3,9 mmol/L"))
    }

    func testNotificationBodyUsesMinimumAndTimeFromActualNowInBothUnits() throws {
        let prediction = try XCTUnwrap(validated(outcome(points: points([95, 90, 72, 95])),
            at: now.addingTimeInterval(31)))
        let mgdl = AlertManager.lowSoonNotificationBody(prediction, usesMgDl: true)
        let mmol = AlertManager.lowSoonNotificationBody(prediction, usesMgDl: false)
        XCTAssertTrue(mgdl.contains("Forventet lavpunkt: ca. 72 mg/dL om 10 min"))
        XCTAssertTrue(mmol.contains("Forventet lavpunkt: ca. 4.0 mmol/L om 10 min"))
        let insulin = String(format: "%.1f", locale: Locale.current, 1.5)
        XCTAssertTrue(mgdl.contains("aktiv insulin \(insulin) E"))
        XCTAssertTrue(mmol.contains("aktiv insulin \(insulin) E"))
        XCTAssertFalse(mgdl.contains("om 30 min"))
        XCTAssertFalse(mgdl.contains("95 mg/dL"))
    }

    func testNotificationBodyDistinguishesMinimumNowAndAtWindowEnd() throws {
        let reference = now.addingTimeInterval(-330)
        let immediate = try XCTUnwrap(validated(outcome(
            points: points([95, 70, 120], reference: reference), reference: reference),
            reference: reference))
        XCTAssertTrue(AlertManager.lowSoonNotificationBody(immediate, usesMgDl: true)
            .contains("75 mg/dL nu"))
        let endpoint = try XCTUnwrap(validated(outcome(points: points([95, 95, 95, 95, 95, 95, 70]))))
        XCTAssertTrue(AlertManager.lowSoonNotificationBody(endpoint, usesMgDl: true)
            .contains("70 mg/dL om 30 min"))
    }

    func testDedicatedNotificationCategoriesPreserveOptionalSnoozeAndDismissal() throws {
        let plain = AlertManager.lowSoonNotificationCategory(snoozeAction: nil)
        XCTAssertEqual(plain.identifier, "lowSoonCalculatorDismiss")
        XCTAssertEqual(plain.actions.map(\.identifier), [AlertManager.lowSoonCalculatorActionIdentifier])
        let open = try XCTUnwrap(plain.actions.first)
        XCTAssertEqual(open.title, "Åbn beregner")
        XCTAssertEqual(open.options, [.foreground])
        XCTAssertTrue(plain.options.contains(.customDismissAction))
        let snooze = UNNotificationAction(identifier: "snoozeActionIdentifier", title: "Snooze",
            options: [.authenticationRequired])
        let withSnooze = AlertManager.lowSoonNotificationCategory(snoozeAction: snooze)
        XCTAssertEqual(withSnooze.identifier, "lowSoonCalculatorSnooze")
        XCTAssertNotEqual(withSnooze.identifier, plain.identifier)
        XCTAssertEqual(withSnooze.actions.map(\.identifier),
            [AlertManager.lowSoonCalculatorActionIdentifier, snooze.identifier])
        XCTAssertEqual(withSnooze.actions[0].options, [.foreground])
        XCTAssertEqual(withSnooze.actions[1].title, snooze.title)
        XCTAssertEqual(withSnooze.actions[1].options, snooze.options)
        XCTAssertTrue(withSnooze.options.contains(.customDismissAction))
    }

    func testOnlyExactLowSoonCalculatorActionOpensCalculator() {
        let notification = AlertKind.lowSoon.notificationIdentifier()
        let action = AlertManager.lowSoonCalculatorActionIdentifier
        XCTAssertTrue(AlertManager.opensLowSoonCalculator(notificationIdentifier: notification,
                                                           actionIdentifier: action))
        for other in [UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier,
                      "snoozeActionIdentifier", action + ".other", ""] {
            XCTAssertFalse(AlertManager.opensLowSoonCalculator(notificationIdentifier: notification,
                                                                actionIdentifier: other))
        }
        for other in [AlertKind.low.notificationIdentifier(), notification + ".other", ""] {
            XCTAssertFalse(AlertManager.opensLowSoonCalculator(notificationIdentifier: other,
                                                                actionIdentifier: action))
        }
    }

    @MainActor
    func testLowSoonRecordsOnlyActiveSnoozeDeadlinesAndIgnoresHighGroupSnoozes() throws {
        let defaults = UserDefaults.standard
        let suite = "LowSoonSnooze." + UUID().uuidString
        let silenceDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previousAll = defaults.snoozeAllAlertsUntilDate
        let repeatKey = LowSoonAlertState.lastScheduledDefaultsKey
        let previousRepeat = defaults.object(forKey: repeatKey)
        defer {
            defaults.snoozeAllAlertsUntilDate = previousAll
            defaults.set(previousRepeat, forKey: repeatKey)
            silenceDefaults.removePersistentDomain(forName: suite)
        }
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = AlertManager(coreDataManager: core, soundPlayer: nil, silenceDefaults: silenceDefaults)
        let type = AlertType(enabled: true, name: "Synthetic snooze", overrideMute: false, snooze: true,
            snoozePeriod: 30, vibrate: false, soundName: "", alertEntries: nil,
            nsManagedObjectContext: core.mainManagedObjectContext)
        for kind in [AlertKind.lowSoon, .high, .fastrise] {
            _ = AlertEntry(isDisabled: false, value: 80, triggerValue: 0, alertKind: kind,
                start: 0, alertType: type, nsManagedObjectContext: core.mainManagedObjectContext)
        }
        let reference = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let allEnd = reference.addingTimeInterval(4)
        let lowEnd = reference.addingTimeInterval(7)
        let individual = manager.getSnoozeParameters(alertKind: .lowSoon)
        let candidate = outcome(reference: reference)
        // The repeat limit lets us witness eligibility without asking iOS for a notification.
        defaults.set(reference, forKey: repeatKey)
        func check(at date: Date, expected: LowSoonSnoozeEvidence?, line: UInt = #line) {
            var stages = [ForecastAlertStage]()
            var reasons = [String]()
            manager.checkLowSoon(candidate, expectedReferenceDate: reference, expectedSensorID: "sensor-A",
                expectedGlucoseMgdl: 95, at: date, observe: .init { stage, reason, decision, snooze in
                    stages.append(stage)
                    if let reason { reasons.append(reason) }
                    XCTAssertEqual(decision, date, line: line)
                    XCTAssertEqual(snooze, expected, line: line)
                })
            XCTAssertEqual(stages, expected == nil ? [.eligible, .skipped] : [.skipped], line: line)
            XCTAssertEqual(reasons, [expected == nil ? "repeatLimit" : "snoozed"], line: line)
        }

        defaults.snoozeAllAlertsUntilDate = allEnd
        check(at: reference, expected: .init(allUntil: allEnd, lowSoonUntil: nil))
        individual.snooze(snoozePeriodInMinutes: 1, at: lowEnd.addingTimeInterval(-60))
        check(at: reference, expected: .init(allUntil: allEnd, lowSoonUntil: lowEnd))
        // Snooze All expires at its deadline. The individual pause includes its final instant.
        check(at: allEnd, expected: .init(allUntil: nil, lowSoonUntil: lowEnd))
        check(at: lowEnd, expected: .init(allUntil: nil, lowSoonUntil: lowEnd))
        check(at: lowEnd.addingTimeInterval(1), expected: nil)

        for (index, kind) in [AlertKind.high, .fastrise].enumerated() {
            let at = lowEnd.addingTimeInterval(Double(index + 2))
            manager.applyHighNotificationSnooze(kind, receivedAt: at, now: at)
            XCTAssertEqual(SelectiveAlarmSilence.until(defaults: silenceDefaults), at.addingTimeInterval(1800))
            check(at: at, expected: nil)
        }
    }

    func testJournalPreservesTypedEvidenceAndIncompleteLastLine() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = LowSoonEvaluationJournal(directory: folder)
        let good = LowSoonEvaluationRecord(referenceDate: now, computedAt: now.addingTimeInterval(20),
            currentMgdl: 100, predicted30Mgdl: 72, iobUnits: 2.5, sensorID: "sensor-A",
            status: .warningRequested, detail: nil, policyVersion: LowSoonAlertPolicy.version,
            windowStart: now.addingTimeInterval(20), windowEnd: now.addingTimeInterval(1820),
            minimumMgdl: 65, minimumDate: now.addingTimeInterval(600))
        journal.enqueue(good)
        let firstRead = await journal.records(from: now, to: now.addingTimeInterval(60))
        XCTAssertEqual(firstRead.map(\.status), [.warningRequested])
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil).first)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"truncated\":".utf8))
        try handle.close()
        let loaded = await journal.records(from: now, to: now.addingTimeInterval(60))
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.referenceDate, now)
        XCTAssertEqual(loaded.first?.iobUnits, 2.5)
        XCTAssertEqual(loaded.first?.sensorID, "sensor-A")
        XCTAssertEqual(loaded.first?.predicted30Mgdl, 72)
        XCTAssertEqual(loaded.first?.policyVersion, LowSoonAlertPolicy.version)
        XCTAssertEqual(loaded.first?.windowStart, now.addingTimeInterval(20))
        XCTAssertEqual(loaded.first?.windowEnd, now.addingTimeInterval(1820))
        XCTAssertEqual(loaded.first?.minimumMgdl, 65)
        XCTAssertEqual(loaded.first?.minimumDate, now.addingTimeInterval(600))
        journal.enqueue(.init(referenceDate: now.addingTimeInterval(40),
                              computedAt: now.addingTimeInterval(40), currentMgdl: 100,
                              predicted30Mgdl: 75, iobUnits: 2.0, sensorID: "sensor-A",
                              status: .noWarning, detail: nil))
        let snooze = LowSoonSnoozeEvidence(allUntil: now.addingTimeInterval(1500),
                                          lowSoonUntil: now.addingTimeInterval(300))
        journal.enqueue(.init(referenceDate: now.addingTimeInterval(50),
                              computedAt: now.addingTimeInterval(50), currentMgdl: 100,
                              predicted30Mgdl: 72, iobUnits: 2.0, sensorID: "sensor-A",
                              status: .suppressed, detail: "snoozed", snooze: snooze))
        let recovered = await journal.records(from: now, to: now.addingTimeInterval(60))
        XCTAssertEqual(recovered.map(\.status), [.warningRequested, .noWarning, .suppressed])
        XCTAssertEqual(recovered.last?.snooze, snooze)
        XCTAssertEqual(recovered.last?.detail, "snoozed")
    }

    func testLegacyJournalJSONDecodesWithoutInventingNewPolicyEvidence() throws {
        let json = """
        {"referenceDate":123,"computedAt":143,"currentMgdl":100,"predicted30Mgdl":72,
         "iobUnits":2.5,"sensorID":"sensor-A","status":"warningRequested"}
        """
        let record = try JSONDecoder().decode(LowSoonEvaluationRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.referenceDate, Date(timeIntervalSinceReferenceDate: 123))
        XCTAssertEqual(record.computedAt, Date(timeIntervalSinceReferenceDate: 143))
        XCTAssertEqual(record.status, .warningRequested)
        XCTAssertEqual(record.predicted30Mgdl, 72)
        XCTAssertNil(record.policyVersion)
        XCTAssertNil(record.windowStart)
        XCTAssertNil(record.windowEnd)
        XCTAssertNil(record.minimumMgdl)
        XCTAssertNil(record.minimumDate)
        XCTAssertNil(record.snooze)
    }

    func testJournalPrunesOnlyOldKnownDailyFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = LowSoonEvaluationJournal(directory: folder)
        let old = now.addingTimeInterval(-40 * 24 * 60 * 60)
        journal.enqueue(.init(referenceDate: old, computedAt: old, currentMgdl: nil,
                              predicted30Mgdl: nil, iobUnits: nil, sensorID: nil,
                              status: .unavailable, detail: "missingGlucose"))
        _ = await journal.records(from: old.addingTimeInterval(-1), to: now)
        let unrelated = folder.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        journal.enqueue(.init(referenceDate: now, computedAt: now, currentMgdl: 120,
                              predicted30Mgdl: 110, iobUnits: 0, sensorID: "A",
                              status: .noWarning, detail: nil))
        let recent = await journal.records(from: old, to: now)
        XCTAssertEqual(recent.map(\.status), [.noWarning])
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }
}
