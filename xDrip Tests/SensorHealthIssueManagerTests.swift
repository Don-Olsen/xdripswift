//
//  SensorHealthIssueManagerTests.swift
//  xdripTests
//
//  Created by Paul Plant on 2/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import UserNotifications
import XCTest
@testable import xdrip

final class SensorExpiryReminderTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 2_000_000_000)

    private final class Center: SensorHealthNotificationScheduling {
        var requests: [UNNotificationRequest] = []
        var cancelled: [String] = []
        var removed: [String] = []
        func add(_ request: UNNotificationRequest, withCompletionHandler callback: (@Sendable (Error?) -> Void)?) {
            requests.append(request)
            callback?(nil)
        }
        func removePendingNotificationRequests(withIdentifiers ids: [String]) { cancelled += ids }
        func removeDeliveredNotifications(withIdentifiers ids: [String]) { removed += ids }
    }

    private final class LibreTransmitter: CGMTransmitter {
        var days: Double? = 15.5
        func maxSensorAgeInDays() -> Double? { days }
        func cgmTransmitterType() -> CGMTransmitterType { .Libre2 }
        func getCBUUID_Service() -> String { "" }
        func getCBUUID_Receive() -> String { "" }
    }

    @MainActor func testRegistrationAutomaticallySchedulesOneDayBeforeChangeAndReplacesOldSensor() async throws {
        let suite = "SensorExpiryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.Libre2.rawValue
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let registration = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let first = Sensor(startDate: registration, nsManagedObjectContext: core.mainManagedObjectContext)
        let transmitter = LibreTransmitter()
        let center = Center()
        let manager = SensorExpiryReminder(defaults: defaults, center: center)

        // No visit to the settings view, no preference written by the user.
        manager.refresh(sensor: first, transmitter: transmitter)
        manager.refresh(sensor: first, transmitter: transmitter)
        XCTAssertEqual(center.requests.count, 1)
        let trigger = try XCTUnwrap(center.requests.first?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(Calendar(identifier: .gregorian).date(from: trigger.dateComponents),
                       first.startDate.addingTimeInterval(14 * 86400))
        XCTAssertFalse(trigger.repeats)

        first.endDate = registration.addingTimeInterval(15 * 86400)
        manager.refresh(sensor: nil, transmitter: transmitter)
        let next = Sensor(startDate: try XCTUnwrap(first.endDate), nsManagedObjectContext: core.mainManagedObjectContext)
        transmitter.days = 14.5
        manager.refresh(sensor: next, transmitter: transmitter)
        for _ in 0..<50 where center.requests.count < 2 { await Task.yield() }
        XCTAssertEqual(center.cancelled, [SensorExpiryReminder.identifier])
        XCTAssertEqual(center.requests.map(\.identifier), Array(repeating: SensorExpiryReminder.identifier, count: 2))
        let replacement = try XCTUnwrap(center.requests.last?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(Calendar(identifier: .gregorian).date(from: replacement.dateComponents),
                       next.startDate.addingTimeInterval(13 * 86400))
    }

    @MainActor func testActiveSensorOnUpgradeUsesKnownPatchAndRespectsOptOut() throws {
        let suite = "SensorExpiryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.Libre2.rawValue
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let originalStart = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 13 * 86400)
        let sensor = Sensor(startDate: originalStart, nsManagedObjectContext: core.mainManagedObjectContext)
        let transmitter = LibreTransmitter()
        transmitter.days = nil
        let center = Center()
        let manager = SensorExpiryReminder(defaults: defaults, center: center)
        manager.refresh(sensor: sensor, transmitter: transmitter)
        XCTAssertTrue(center.requests.isEmpty)
        defaults.librePatchInfo = Data([0x7F, 0x0E, 0x31, 0x01, 0, 0])
        manager.refresh(sensor: sensor, transmitter: transmitter)
        XCTAssertEqual(center.requests.count, 1)
        let trigger = try XCTUnwrap(center.requests.first?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(Calendar(identifier: .gregorian).date(from: trigger.dateComponents),
                       originalStart.addingTimeInterval(14 * 86400))

        defaults.set(false, forKey: SensorExpiryReminder.enabledKey)
        let restarted = SensorExpiryReminder(defaults: defaults, center: center)
        restarted.refresh(sensor: sensor, transmitter: transmitter)
        XCTAssertEqual(center.cancelled, [SensorExpiryReminder.identifier])
        XCTAssertEqual(center.requests.count, 1)
    }

    func testLibreChangeReminderUsesLabelledWearTimeEvenAfterRestart() throws {
        for (sensor, wearDays) in [(LibreSensorType.libre2C6, 15), (.libre27F, 15),
                                    (.libre27FNonPlus, 14), (.libre2C5, 14), (.libre2, 14)] {
            let days = try XCTUnwrap(sensor.maxSensorAgeInDays())
            let plan = try XCTUnwrap(SensorExpiryReminder.Plan(session: "A", source: "Libre2",
                                                               start: start, days: days, hours: 24))
            XCTAssertEqual(plan.expiry, start.addingTimeInterval(Double(wearDays) * 86400))
            XCTAssertEqual(plan.deadline, start.addingTimeInterval(Double(wearDays - 1) * 86400))
            let restored = try JSONDecoder().decode(SensorExpiryReminder.Plan.self, from: JSONEncoder().encode(plan))
            XCTAssertEqual(restored, plan)
        }
    }

    func testAlreadyLabelledLibreLifetimeIsNotShortenedTwice() throws {
        for days in [14.0, 15.0] {
            let plan = try XCTUnwrap(SensorExpiryReminder.Plan(session: "A", source: "Libre2",
                                                               start: start, days: days, hours: 24))
            XCTAssertEqual(plan.expiry, start.addingTimeInterval(days * 86400))
            XCTAssertEqual(plan.deadline, start.addingTimeInterval((days - 1) * 86400))
        }
    }

    func testOtherFractionalWearTimesAreNotRoundedDown() throws {
        let plan = try XCTUnwrap(SensorExpiryReminder.Plan(session: "A", source: "Dexcom G7/ONE+/Stelo",
                                                           start: start, days: 15.5, hours: 24))
        XCTAssertEqual(plan.expiry, start.addingTimeInterval(15.5 * 86400))
        XCTAssertEqual(plan.deadline, start.addingTimeInterval(14.5 * 86400))
    }

    func testExpiryUsesElapsedDaysAndRejectsUnsupportedLifetimeOrLead() throws {
        func plan(_ days: Double, _ hours: Int) -> SensorExpiryReminder.Plan? {
            .init(session: "A", source: "Libre2", start: start, days: days, hours: hours)
        }
        let value = try XCTUnwrap(plan(15.5, 24))
        XCTAssertEqual(value.deadline, start.addingTimeInterval(14 * 86400))
        XCTAssertEqual(value.expiry.timeIntervalSince(value.deadline), 86400)
        XCTAssertNil(plan(.infinity, 24))
        XCTAssertNil(plan(0, 24))
        XCTAssertNil(plan(15.5, 0))
        XCTAssertNil(plan(15.5, 49))
    }

    @MainActor func testOneRequestRearmsForFutureDeadlineAfterOldDeadlinePassedAndCancelsOnStop() async throws {
        let suite = "SensorExpiryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = Center()
        let manager = SensorExpiryReminder(defaults: defaults, center: center)
        let first = try XCTUnwrap(SensorExpiryReminder.Plan(session: "A", source: "Libre2", start: start, days: 15.5, hours: 24))
        let later = try XCTUnwrap(SensorExpiryReminder.Plan(session: "A", source: "Libre2", start: start, days: 15.5, hours: 12))
        XCTAssertNil(defaults.object(forKey: SensorExpiryReminder.enabledKey))
        manager.reconcile(first, now: start)
        manager.reconcile(first, now: start)
        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.requests.first?.trigger?.repeats, false)
        let trigger = try XCTUnwrap(center.requests.first?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.dateComponents.timeZone, TimeZone(secondsFromGMT: 0))
        XCTAssertEqual(Calendar(identifier: .gregorian).date(from: trigger.dateComponents),
                       start.addingTimeInterval(14 * 86400))
        manager.reconcile(later, now: first.deadline.addingTimeInterval(1))
        for _ in 0..<50 where center.requests.count < 2 { await Task.yield() }
        XCTAssertEqual(center.requests.map(\.identifier), Array(repeating: SensorExpiryReminder.identifier, count: 2))
        manager.reconcile(nil)
        for _ in 0..<50 where center.cancelled.count < 2 { await Task.yield() }
        XCTAssertEqual(center.cancelled, [SensorExpiryReminder.identifier, SensorExpiryReminder.identifier])
        XCTAssertEqual(center.removed, center.cancelled)
    }

    @MainActor func testRestartDoesNotFireLateAndNewSessionCanStillSchedule() throws {
        let suite = "SensorExpiryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = Center()
        let initial = try XCTUnwrap(SensorExpiryReminder.Plan(session: "A", source: "Libre2", start: start, days: 15, hours: 24))
        SensorExpiryReminder(defaults: defaults, center: center).reconcile(initial, now: start)
        let restored = SensorExpiryReminder(defaults: defaults, center: center)
        restored.reconcile(initial, now: initial.deadline)
        XCTAssertEqual(center.requests.count, 1)
        let next = SensorExpiryReminder.Plan(session: "B", source: "Libre2", start: initial.expiry, days: 15, hours: 24)
        restored.reconcile(next, now: initial.expiry)
        XCTAssertEqual(center.requests.count, 2)
        XCTAssertEqual(center.cancelled, [SensorExpiryReminder.identifier])
    }
}

/// Covers sensor-health episode persistence, escalation, notification and recovery rules.
final class SensorHealthIssueManagerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var notificationCenter: NotificationCenterSpy!
    private var suiteName: String!
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        suiteName = "SensorHealthIssueManagerTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        notificationCenter = NotificationCenterSpy()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        notificationCenter = nil
        suiteName = nil
        super.tearDown()
    }

    func testTemporaryStatusRecoversBeforeThreeHours() {
        let manager = makeManager()

        manager.report(
            .temporary(source: .dexcom, reason: .dexcomTemporarySensorIssue),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )
        manager.report(
            .recovered(source: .dexcom),
            sensorID: "A",
            sensorStartDate: start,
            now: start.addingTimeInterval(.hours(2.9))
        )
        manager.report(
            .temporary(source: .dexcom, reason: .dexcomTemporarySensorIssue),
            sensorID: "A",
            sensorStartDate: start,
            now: start.addingTimeInterval(.hours(3))
        )

        XCTAssertNil(manager.visibleIssue)
        XCTAssertTrue(notificationCenter.requests.isEmpty)
    }

    func testManufacturerStatusMappings() {
        XCTAssertEqual(
            DexcomAlgorithmState.excessNoise.sensorHealthEvent,
            .temporary(source: .dexcom, reason: .dexcomExcessNoise)
        )
        XCTAssertEqual(
            DexcomAlgorithmState.SessionFailedDueToTransmitterError.sensorHealthEvent,
            .terminal(source: .dexcom, reason: .dexcomTransmitterFailure)
        )
        XCTAssertEqual(
            DexcomAlgorithmState.sensorFailed.sensorHealthEvent,
            .terminal(source: .dexcom, reason: .dexcomSensorFailure)
        )
        XCTAssertEqual(DexcomAlgorithmState.SensorWarmup.sensorHealthEvent, .recovered(source: .dexcom))
        XCTAssertEqual(
            LibreSensorState.failure.sensorHealthEvent,
            .terminal(source: .libre, reason: .libreSensorFailure)
        )
        XCTAssertEqual(LibreSensorState.ready.sensorHealthEvent, .recovered(source: .libre))
        XCTAssertNil(LibreSensorState.starting.sensorHealthEvent)
        XCTAssertNil(LibreSensorState.shutdown.sensorHealthEvent)
    }

    func testTemporaryStatusTriggersAtThreeHours() {
        let manager = makeManager()
        let event = CGMSensorHealthEvent.temporary(source: .dexcom, reason: .dexcomExcessNoise)

        manager.report(event, sensorID: "A", sensorStartDate: start, now: start)
        manager.report(event, sensorID: "A", sensorStartDate: start, now: start.addingTimeInterval(.hours(3)))

        XCTAssertEqual(manager.visibleIssue?.kind, .temporaryTransmitterIssue)
        XCTAssertEqual(notificationCenter.requests.count, 1)
        XCTAssertNil(notificationCenter.requests.first?.content.sound)
    }

    func testTerminalFailureEscalatesAndUsesOneOffAlarmEntryPoint() {
        let manager = makeManager()
        let alarm = OneOffAlarmSpy()
        manager.configure(oneOffAlarmRaiser: alarm)

        manager.report(
            .temporary(source: .dexcom, reason: .dexcomExcessNoise),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )
        manager.report(
            .temporary(source: .dexcom, reason: .dexcomExcessNoise),
            sensorID: "A",
            sensorStartDate: start,
            now: start.addingTimeInterval(.hours(3))
        )
        manager.report(
            .terminal(source: .dexcom, reason: .dexcomSensorFailure),
            sensorID: "A",
            sensorStartDate: start,
            now: start.addingTimeInterval(.hours(3.1))
        )

        XCTAssertEqual(manager.visibleIssue?.severity, .terminal)
        XCTAssertEqual(manager.visibleIssue?.title, Texts_HomeView.sensorHealthSensorFailedTitle)
        XCTAssertEqual(alarm.issues.count, 1)
        XCTAssertEqual(
            notificationCenter.requests.count,
            1,
            "Only the earlier silent episode should bypass AlertManager"
        )
    }

    func testTerminalFailureNeverBypassesConfiguredAlarmEntryPoint() {
        let manager = makeManager()
        manager.report(
            .terminal(source: .libre, reason: .libreSensorFailure),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )

        XCTAssertTrue(notificationCenter.requests.isEmpty)
    }

    func testWarningNotificationPreferenceDoesNotHideBanner() {
        defaults.sensorHealthNotificationsEnabled = false
        let manager = makeManager()

        manager.report(
            .temporary(source: .dexcom, reason: .dexcomTemporarySensorIssue),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )
        manager.report(
            .temporary(source: .dexcom, reason: .dexcomTemporarySensorIssue),
            sensorID: "A",
            sensorStartDate: start,
            now: start.addingTimeInterval(.hours(3))
        )

        XCTAssertNotNil(manager.visibleIssue)
        XCTAssertTrue(notificationCenter.requests.isEmpty)
    }

    func testTerminalAlarmIsIndependentOfWarningNotificationPreference() {
        defaults.sensorHealthNotificationsEnabled = false
        let manager = makeManager()
        let alarm = OneOffAlarmSpy()
        manager.configure(oneOffAlarmRaiser: alarm)

        manager.report(
            .terminal(source: .libre, reason: .libreSensorFailure),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )

        XCTAssertEqual(alarm.issues.count, 1)
        XCTAssertNotNil(manager.visibleIssue)
        XCTAssertTrue(notificationCenter.requests.isEmpty)
    }

    func testSensorTransmitterFailureAlarmHasNoValueScheduleOrSnooze() {
        let alertKind = AlertKind.sensorTransmitterFailure

        XCTAssertEqual(alertKind.rawValue, 11)
        XCTAssertEqual(alertKind.alertTitle(), "Sensor/Transmitter Failure")
        XCTAssertFalse(alertKind.needsAlertValue())
        XCTAssertFalse(alertKind.needsAlertTriggerValue())
        XCTAssertFalse(alertKind.supportsAlertSchedules())
        XCTAssertFalse(alertKind.supportsSnooze())
    }

    @MainActor func testSensorHealthNotificationRequestsHomeWithoutDetailNavigation() {
        let stateModel = RootTabStateModel()

        XCTAssertEqual(stateModel.sensorHealthHomeRequest, 0)
        stateModel.showHomeForSensorHealthNotification()
        XCTAssertEqual(stateModel.sensorHealthHomeRequest, 1)
    }

    func testMultipleSyntheticTerminalAlarmsCanBeQueuedIndependently() {
        let manager = makeManager()
        let alarm = OneOffAlarmSpy()
        manager.configure(oneOffAlarmRaiser: alarm)
        let fired = expectation(description: "queued terminal tests fire")

        manager.queueTestIssue(.sensorFailure, after: 0)
        manager.queueTestIssue(.transmitterFailure, after: 0)

        DispatchQueue.main.async {
            XCTAssertEqual(alarm.issues.count, 2)
            XCTAssertEqual(Set(alarm.issues.map(\.id)).count, 2)
            XCTAssertTrue(alarm.issues.allSatisfy { $0.sensorSessionID == "test" })
            XCTAssertTrue(alarm.issues.allSatisfy { $0.title.hasPrefix("TEST · ") })
            XCTAssertTrue(alarm.issues.allSatisfy { $0.guidance.contains("Ingen handling") })
            fired.fulfill()
        }

        wait(for: [fired], timeout: 1)
    }

    func testSyntheticWarningBypassesPreferenceForExplicitTesting() {
        defaults.sensorHealthNotificationsEnabled = false
        let manager = makeManager()
        let fired = expectation(description: "queued warning test fires")

        manager.queueTestIssue(.flatline, after: 0)

        DispatchQueue.main.async {
            XCTAssertEqual(self.notificationCenter.requests.count, 1)
            XCTAssertTrue(self.notificationCenter.requests[0].content.title.hasPrefix("TEST · "))
            XCTAssertEqual(self.notificationCenter.requests[0].content.title, manager.visibleIssue?.title)
            XCTAssertEqual(self.notificationCenter.requests[0].content.body, manager.visibleIssue?.guidance)
            XCTAssertEqual(manager.visibleIssue?.sensorSessionID, "test")
            fired.fulfill()
        }

        wait(for: [fired], timeout: 1)
    }

    func testSyntheticPersistentNoiseIsInAppOnly() {
        let manager = makeManager()
        let fired = expectation(description: "queued persistent noise test fires")

        manager.queueTestIssue(.persistentNoise, after: 0)

        DispatchQueue.main.async {
            XCTAssertTrue(self.notificationCenter.requests.isEmpty)
            XCTAssertEqual(manager.visibleIssue?.kind, .persistentNoise)
            fired.fulfill()
        }

        wait(for: [fired], timeout: 1)
    }

    func testDismissalAndDeduplicationPersistAcrossLaunches() {
        let alarm = OneOffAlarmSpy()
        var manager: SensorHealthIssueManager? = makeManager()
        manager?.configure(oneOffAlarmRaiser: alarm)
        manager?.report(
            .terminal(source: .libre, reason: .libreSensorFailure),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )
        manager?.dismissVisibleIssue()
        manager = nil

        let relaunched = makeManager()
        relaunched.configure(oneOffAlarmRaiser: alarm)
        relaunched.report(
            .terminal(source: .libre, reason: .libreSensorFailure),
            sensorID: "A",
            sensorStartDate: start,
            now: start.addingTimeInterval(.minutes(5))
        )

        XCTAssertNil(relaunched.visibleIssue)
        XCTAssertEqual(alarm.issues.count, 1)
        XCTAssertTrue(notificationCenter.requests.isEmpty)
    }

    func testPersistentNoiseNeedsSixtyContinuousRecoveryMinutes() {
        let manager = makeManager()
        manager.reportCalculatedState(
            sensorID: "A",
            sensorStartDate: start,
            measurement: measurement(state: .veryHigh, longTermNoise: 20),
            persistence: SensorNoisePersistenceAssessment(value: 20, coverage: 1),
            sensitivity: .normal,
            now: start.addingTimeInterval(.hours(12))
        )
        XCTAssertEqual(manager.visibleIssue?.kind, .persistentNoise)
        XCTAssertTrue(notificationCenter.requests.isEmpty)

        let recoveryStart = start.addingTimeInterval(.hours(12.1))
        manager.reportCalculatedState(
            sensorID: "A",
            sensorStartDate: start,
            measurement: measurement(state: .low, longTermNoise: 1),
            persistence: SensorNoisePersistenceAssessment(value: 1, coverage: 1),
            sensitivity: .normal,
            now: recoveryStart
        )
        XCTAssertNotNil(manager.visibleIssue)

        manager.reportCalculatedState(
            sensorID: "A",
            sensorStartDate: start,
            measurement: measurement(state: .low, longTermNoise: 1),
            persistence: SensorNoisePersistenceAssessment(value: 1, coverage: 1),
            sensitivity: .normal,
            now: recoveryStart.addingTimeInterval(.hours(1))
        )
        XCTAssertNil(manager.visibleIssue)
    }

    func testPersistentNoiseDetectionDoesNotDependOnShowingSensorNoiseUI() {
        defaults.showSensorNoise = false
        let manager = makeManager()

        manager.reportCalculatedState(
            sensorID: "A",
            sensorStartDate: start,
            measurement: measurement(state: .veryHigh, longTermNoise: 20),
            persistence: SensorNoisePersistenceAssessment(value: 20, coverage: 1),
            sensitivity: .normal,
            now: start.addingTimeInterval(.hours(12))
        )

        XCTAssertFalse(defaults.showSensorNoise)
        XCTAssertEqual(manager.visibleIssue?.kind, .persistentNoise)
    }

    func testPersistentNoiseIncludesThresholdBoundaryForEverySensitivity() {
        for (index, sensitivity) in SensorNoiseSensitivity.allCases.enumerated() {
            let manager = makeManager()
            let threshold = ConstantsSensorNoise.threshold(
                ConstantsSensorNoise.veryHighNoiseStandardDeviation,
                sensitivity: sensitivity
            )
            let sensorID = "boundary-\(index)"

            manager.reportCalculatedState(
                sensorID: sensorID,
                sensorStartDate: start.addingTimeInterval(.hours(Double(index * 24))),
                measurement: measurement(state: .veryHigh, longTermNoise: threshold),
                persistence: SensorNoisePersistenceAssessment(
                    value: threshold,
                    coverage: ConstantsSensorNoise.minimumPersistentNoiseCoverage
                ),
                sensitivity: sensitivity,
                now: start.addingTimeInterval(.hours(Double(index * 24 + 12)))
            )

            XCTAssertEqual(manager.visibleIssue?.kind, .persistentNoise)
        }
    }

    func testFlatlineEpisodeResolvesWhenMeaningfulMovementReturns() {
        let manager = makeManager()
        manager.reportCalculatedState(
            sensorID: "A",
            sensorStartDate: start,
            measurement: measurement(state: .flatlineSuspected, longTermNoise: 0),
            persistence: SensorNoisePersistenceAssessment(value: nil, coverage: 0),
            sensitivity: .normal,
            now: start
        )
        XCTAssertEqual(manager.visibleIssue?.kind, .flatline)

        manager.reportCalculatedState(
            sensorID: "A",
            sensorStartDate: start,
            measurement: measurement(state: .low, longTermNoise: 1),
            persistence: SensorNoisePersistenceAssessment(value: nil, coverage: 0),
            sensitivity: .normal,
            now: start.addingTimeInterval(.minutes(10))
        )

        XCTAssertNil(manager.visibleIssue)
    }

    func testNewSensorSessionClearsPreviousEpisode() {
        let manager = makeManager()
        manager.report(
            .terminal(source: .dexcom, reason: .dexcomSensorFailure),
            sensorID: "A",
            sensorStartDate: start,
            now: start
        )

        manager.reportCalculatedState(
            sensorID: "B",
            sensorStartDate: start.addingTimeInterval(.hours(24)),
            measurement: measurement(state: .low, longTermNoise: 1),
            persistence: SensorNoisePersistenceAssessment(value: nil, coverage: 0),
            sensitivity: .normal,
            now: start.addingTimeInterval(.hours(24))
        )

        XCTAssertNil(manager.visibleIssue)
    }

    private func makeManager() -> SensorHealthIssueManager {
        SensorHealthIssueManager(userDefaults: defaults, notificationCenter: notificationCenter)
    }

    private func measurement(state: SensorNoiseState, longTermNoise: Double?) -> SensorNoiseMeasurement {
        SensorNoiseMeasurement(
            shortTermNoise: longTermNoise,
            longTermNoise: longTermNoise,
            shortTermCoverage: 1,
            longTermCoverage: 1,
            state: state,
            latestReadingAt: start
        )
    }
}

private final class NotificationCenterSpy: SensorHealthNotificationScheduling {
    private(set) var requests = [UNNotificationRequest]()

    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?) {
        requests.append(request)
        completionHandler?(nil)
    }

    func removeDeliveredNotifications(withIdentifiers _: [String]) {}
    func removePendingNotificationRequests(withIdentifiers _: [String]) {}
}

private final class OneOffAlarmSpy: SensorHealthOneOffAlarmRaising {
    private(set) var issues = [SensorHealthIssue]()

    func raiseOneOffSensorFailureAlarm(_ issue: SensorHealthIssue) {
        issues.append(issue)
    }
}
