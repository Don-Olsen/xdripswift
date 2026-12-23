import HealthKit
import UserNotifications
import XCTest
@testable import xdrip

/// Uses isolated defaults and synthetic samples. No prompt, Apple Health query or dose is created.
final class WalkHealthHistoryTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "WalkHealthTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor func testHealthReadsDefaultOffAndNeverRequestTherapyTypes() async throws {
        let defaults = try isolatedDefaults()
        XCTAssertFalse(defaults.bool(forKey: WalkHealthHistory.walksKey))
        XCTAssertFalse(defaults.bool(forKey: WalkHealthHistory.medicationsKey))
        XCTAssertEqual(WalkHealthHistory.workoutReadTypes, [
            HKObjectType.workoutType(), HKQuantityType(.heartRate),
            HKQuantityType(.distanceWalkingRunning), HKQuantityType(.stepCount)
        ])
        defaults.set(true, forKey: WalkHealthHistory.medicationsKey)
        let result = try await WalkHealthHistory.replaceWalkHistory(defaults: defaults, fetch: {
            XCTFail("Medication consent never enables walk reads")
            return []
        }, merge: { _ in XCTFail("Disabled reads must not replace the diary") })
        XCTAssertTrue(result.isEmpty)
    }

    @MainActor func testOnlyCompletedRecentWalkingWorkoutsQualify() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        @MainActor func interval(_ activity: HKWorkoutActivityType = .walking, start: Double = -900,
                                end: Double = 0, duration: Double = 800) -> DateInterval? {
            WalkHealthHistory.walkInterval(activity: activity, start: now.addingTimeInterval(start),
                end: now.addingTimeInterval(end), duration: duration, now: now)
        }
        XCTAssertEqual(interval(), DateInterval(start: now.addingTimeInterval(-900), end: now))
        XCTAssertNil(interval(.other), "The Libre session is not a walk")
        XCTAssertNil(interval(.running))
        XCTAssertNil(interval(.cycling))
        XCTAssertNil(interval(start: -91 * 86400, end: -91 * 86400 + 900))
        XCTAssertNil(interval(end: 5))
        XCTAssertNil(interval(start: 0))
        XCTAssertNil(interval(duration: 9010))
        XCTAssertNil(interval(duration: .nan))
        XCTAssertNil(interval(duration: 0))
    }

    @MainActor func testReplacementRetainsOnlyIntervalsAndMirrorsRemovedHealthWorkouts() async throws {
        let defaults = try isolatedDefaults()
        defaults.set(true, forKey: WalkHealthHistory.walksKey)
        let interval = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 1800)
        let walk = WalkHealthHistory.Walk(id: UUID(), interval: interval, minutes: 30, details: ["puls"])
        var merges: [[DateInterval]] = []
        let result = try await WalkHealthHistory.replaceWalkHistory(defaults: defaults,
            fetch: { [walk] }, merge: { merges.append($0) })
        XCTAssertEqual(result.first?.details, ["puls"])
        XCTAssertEqual(merges, [[interval]])
        _ = try await WalkHealthHistory.replaceWalkHistory(defaults: defaults,
            fetch: { [] }, merge: { merges.append($0) })
        XCTAssertEqual(merges, [[interval], []])
    }

    @MainActor func testUnavailableDataAndOptOutDuringFetchNeverReplaceDiary() async throws {
        let defaults = try isolatedDefaults()
        defaults.set(true, forKey: WalkHealthHistory.walksKey)
        do {
            _ = try await WalkHealthHistory.replaceWalkHistory(defaults: defaults,
                fetch: { throw CocoaError(.fileReadNoPermission) },
                merge: { _ in XCTFail("A query error is not an empty result") })
            XCTFail("Expected fetch failure")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadNoPermission)
        }
        _ = try await WalkHealthHistory.replaceWalkHistory(defaults: defaults, fetch: {
            defaults.set(false, forKey: WalkHealthHistory.walksKey)
            return []
        }, merge: { _ in XCTFail("Consent was withdrawn") })
    }

    @MainActor func testMissingIntensityDoesNotSuggestZeroEffort() {
        XCTAssertEqual(WalkHealthHistory.metrics(metres: nil, steps: nil, pulse: nil), [])
        XCTAssertEqual(WalkHealthHistory.metrics(metres: .nan, steps: -1, pulse: 0), [])
        XCTAssertEqual(WalkHealthHistory.metrics(metres: 1050, steps: 1500, pulse: 95).count, 3)
    }

    @MainActor func testSkippedIsDistinctFromMissingOrSnoozed() throws {
        guard #available(iOS 26, *) else { return }
        XCTAssertEqual(WalkHealthHistory.statusText(.taken), "Indtaget")
        XCTAssertEqual(WalkHealthHistory.statusText(.skipped), "Sprunget over")
        XCTAssertEqual(WalkHealthHistory.statusText(.snoozed), "Påmindelse udsat")
        for status in [HKMedicationDoseEvent.LogStatus.notLogged, .notInteracted, .notificationNotSent] {
            XCTAssertEqual(WalkHealthHistory.statusText(status), "Ingen registrering")
        }
    }

    func testBasalNotificationOnlyOffersReminderSnooze() throws {
        let actions = BasalReminderScheduler.notificationCategory.actions
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(action.identifier, BasalReminderScheduler.snoozeActionIdentifier)
        XCTAssertEqual(action.title, "Mind mig om 30 min")
    }
}
