import HealthKit
import SwiftUI
import XCTest
@testable import xdrip

final class HealthDayOverviewTests: XCTestCase {
    func testCombinedAuthorizationIsReadOnlyContextWithoutInsulinOrMedication() {
        let types = HealthDayOverview.readTypes
        if #available(iOS 27, *) { XCTAssertEqual(types.count, 44) }
        XCTAssertTrue(types.contains(HKObjectType.workoutType()))
        XCTAssertTrue(types.contains(HKCategoryType(.sleepAnalysis)))
        XCTAssertTrue(types.contains(HKQuantityType(.heartRateVariabilitySDNN)))
        XCTAssertTrue(types.contains(HKQuantityType(.restingHeartRate)))
        XCTAssertTrue(types.contains(HKQuantityType(.stepCount)))
        XCTAssertFalse(types.contains(HKQuantityType(.insulinDelivery)))
        XCTAssertTrue(types.allSatisfy { $0 is HKSampleType })
        if #available(iOS 26, *) {
            XCTAssertFalse(types.contains(HKObjectType.userAnnotatedMedicationType()))
            XCTAssertFalse(types.contains(HKObjectType.medicationDoseEventType()))
        }
        XCTAssertEqual(types, HealthDailyQuantities.readTypes.union(HealthRestAndTraining.readTypes))
    }

    func testNewHeartSampleDoesNotReloadWalkHistoryOrOtherMeasurements() {
        let now = Date()
        let heart: Set = [HKQuantityTypeIdentifier.heartRate.rawValue]
        func previous(_ date: Date, partial: Bool = false) -> HealthDayOverview {
            .init(fetchedAt: date, day: Calendar.current.startOfDay(for: date),
                  rest: nil, rows: [], partial: partial)
        }
        let changes = HealthDayOverview.incrementalTypes(heart, previous: previous(now), now: now)
        XCTAssertEqual(changes, heart)
        XCTAssertFalse(changes?.contains(HKObjectType.workoutType().identifier) ?? true)
        XCTAssertNil(HealthDayOverview.incrementalTypes(heart, previous: nil, now: now))
        XCTAssertNil(HealthDayOverview.incrementalTypes(heart, previous: previous(now, partial: true), now: now))
        let old = previous(now.addingTimeInterval(-48 * 3600))
        XCTAssertNil(HealthDayOverview.incrementalTypes(heart, previous: old, now: now))
        XCTAssertNil(HealthDayOverview.incrementalTypes([], previous: previous(now), now: now))
        XCTAssertNil(HealthDayOverview.incrementalTypes(HealthDayOverview.identifiers, previous: previous(now), now: now))
    }

    @MainActor func testHealthScreenCanOpenWithoutAutomaticallyPromptingForAccess() throws {
        let suite = "DayOverviewUI." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = NavigationStack { WalkHealthHistoryView() }
            .environment(\.scenePhase, .inactive)
            .environment(\.dynamicTypeSize, .accessibility2)
            .defaultAppStorage(defaults)
        let host = UIHostingController(rootView: screen)
        host.loadViewIfNeeded()
        host.view.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        host.view.layoutIfNeeded()
        XCTAssertFalse(HealthDayStore.shared.requesting)
        XCTAssertFalse(defaults.bool(forKey: HealthDayOverview.enabledKey))
        XCTAssertFalse(defaults.bool(forKey: WalkHealthHistory.walksKey))
        XCTAssertFalse(defaults.bool(forKey: WalkHealthHistory.medicationsKey))
    }

    func testOneChoiceLeavesTherapySettingsAndExistingWalkOptOutIntact() throws {
        let suite = "DayOverview." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(defaults.bool(forKey: HealthDayOverview.enabledKey))
        HealthDayOverview.enable(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: HealthDayOverview.enabledKey))
        XCTAssertTrue(defaults.bool(forKey: WalkHealthHistory.walksKey))
        XCTAssertFalse(defaults.bool(forKey: WalkHealthHistory.medicationsKey))
        XCTAssertEqual(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys),
                       [HealthDayOverview.enabledKey, WalkHealthHistory.walksKey])
        defaults.set(false, forKey: WalkHealthHistory.walksKey)
        HealthDayOverview.enable(in: defaults)
        XCTAssertFalse(defaults.bool(forKey: WalkHealthHistory.walksKey))
        for key in [HealthDayOverview.enabledKey, WalkHealthHistory.walksKey, WalkHealthHistory.medicationsKey] {
            XCTAssertFalse(BackupService.isPortableSetting(key))
        }
    }

    func testRefreshCoalescesBurstsAndResetsAfterMidnightOrClockChange() {
        let start = Date(timeIntervalSince1970: 3600 * 12)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func needs(_ age: Double) -> Bool {
            HealthDayOverview.needsRefresh(last: start, now: start.addingTimeInterval(age), calendar: calendar)
        }
        XCTAssertTrue(HealthDayOverview.needsRefresh(last: nil, now: start))
        XCTAssertFalse(needs(0))
        XCTAssertFalse(needs(299))
        XCTAssertTrue(needs(300))
        XCTAssertTrue(needs(-1))
        let midnight = start.addingTimeInterval(43200)
        XCTAssertTrue(HealthDayOverview.needsRefresh(last: midnight.addingTimeInterval(-15),
            now: midnight.addingTimeInterval(15), calendar: calendar))
    }

    func testDayClippedToPresentAndLocalDayLength() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Copenhagen"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 10)))
        let current = try XCTUnwrap(HealthDayOverview.interval(now, now: now, calendar: calendar))
        XCTAssertEqual(current.end, now)
        XCTAssertNil(HealthDayOverview.interval(now.addingTimeInterval(86400), now: now, calendar: calendar))
        for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
            let time = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let period = try XCTUnwrap(HealthDayOverview.interval(time, now: now, calendar: calendar))
            XCTAssertEqual(period.duration, Double(hours) * 3600)
        }
    }
}
