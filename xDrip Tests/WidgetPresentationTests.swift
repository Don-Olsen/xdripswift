import CoreData
import XCTest
import SwiftUI
import WidgetKit
@testable import xdrip

// The test target compiles the actual widget Entry and Provider source files.
// Only the namespace is supplied here; no storage, timeline or presentation logic is copied.
enum XDripWidget {}

final class WidgetPresentationTests: XCTestCase {
    func testStandByAgeAndContrastAcrossBothLayoutsAndReadingThresholds() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var combinations = 0
        for (hour, minute, night) in [(21, 59, false), (22, 0, true), (22, 59, true),
                                       (23, 0, true), (7, 59, true), (8, 0, false)] {
            let at = try XCTUnwrap(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date))
            for age: TimeInterval in [419, 420, 1199, 1200] {
                let reading = at.addingTimeInterval(-age)
                for contrast in [false, true] {
                    for big in [false, true] {
                        let state = XDripWidget.Entry.WidgetState(bgReadingValues: [110], bgReadingDates: [reading],
                            followerPatientName: nil, allowStandByHighContrast: contrast, forceStandByBigNumbers: big)
                        let display = state.standBy(at: at, calendar: calendar)
                        XCTAssertEqual(display.readingDate, reading)
                        XCTAssertEqual(display.night, contrast && night)
                        XCTAssertEqual(display.fresh, age < 420)
                        XCTAssertEqual(display.highlight, contrast && night && age < 420)
                        XCTAssertEqual(state.bgValueForDisplay(at: at), age < 1200 ? 110 : nil)
                        combinations += 1
                    }
                }
            }
        }
        XCTAssertEqual(combinations, 96)
        XCTAssertNil(XDripWidget.Entry.WidgetState(followerPatientName: nil).standBy(at: date).readingDate)
    }

    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let bundleID = "WidgetPresentationTests.synthetic"

    private final class CountingAccessor: BgReadingsAccessor {
        var separateDeltaQueries = 0

        override func get2LatestBgReadings(minimumTimeIntervalInMinutes: Double) -> [BgReading] {
            separateDeltaQueries += 1
            return super.get2LatestBgReadings(minimumTimeIntervalInMinutes: minimumTimeIntervalInMinutes)
        }
    }

    @MainActor func testWidgetReusesCurrentHistoryWithoutMissingMinuteUpdatesOrCorrections() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = core.mainManagedObjectContext
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let sensor = Sensor(startDate: now.addingTimeInterval(-3600), nsManagedObjectContext: context)
        let accessor = CountingAccessor(coreDataManager: core)
        let original = BgReadingsAccessor(coreDataManager: core)
        func add(_ minutesAgo: Int) -> BgReading {
            let reading = BgReading(timeStamp: now.addingTimeInterval(-Double(minutesAgo) * 60),
                sensor: sensor, calibration: nil, rawData: 100, deviceName: "Synthetic widget",
                nsManagedObjectContext: context)
            reading.calculatedValue = Double(100 + minutesAgo)
            return reading
        }
        let rows = (1...12).map(add)
        XCTAssertTrue(core.saveChangesSynchronously())
        let initial = accessor.widgetReadings()
        XCTAssertEqual(initial.latest.map(\.finalValue), [101, 105])
        XCTAssertEqual(initial.history.map(\.id), rows.map(\.id))
        XCTAssertEqual(accessor.separateDeltaQueries, 0)

        let newest = add(0)
        rows[3].smoothedValue = 125
        let pending = accessor.widgetReadings()
        XCTAssertEqual(pending.latest.map(\.id), original.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4).map(\.id))
        XCTAssertEqual(accessor.separateDeltaQueries, 1)
        XCTAssertTrue(core.saveChangesSynchronously())
        let updated = accessor.widgetReadings()
        XCTAssertEqual(updated.latest.first?.id, newest.id)
        XCTAssertEqual(updated.latest.map(\.finalValue), [100, 125])
        XCTAssertEqual(accessor.separateDeltaQueries, 1)

        // Invalid final values are filtered after Core Data applies the nine-row limit.
        for row in rows[3...7] { row.smoothedValue = -1 }
        XCTAssertTrue(core.saveChangesSynchronously())
        let filtered = accessor.widgetReadings()
        XCTAssertEqual(filtered.latest.map(\.id), [newest.id])
        XCTAssertEqual(filtered.latest.map(\.id), original.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4).map(\.id))
        XCTAssertTrue(filtered.history.contains { $0.id == rows[8].id })
        XCTAssertEqual(accessor.separateDeltaQueries, 1)

        rows[8].timeStamp = rows[7].timeStamp
        XCTAssertTrue(core.saveChangesSynchronously())
        _ = accessor.widgetReadings()
        XCTAssertEqual(accessor.separateDeltaQueries, 2, "Retain the original query when rows nine and ten tie")
    }

    private func defaults() -> UserDefaults {
        let suite = "WidgetPresentationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private final class CountingDefaults: UserDefaults {
        var writes = 0
        override func set(_ value: Any?, forKey key: String) {
            writes += 1
            super.set(value, forKey: key)
        }
    }

    @MainActor func testWidgetWarningOnlyWritesChangesAndRepairsLostStateWithoutGlucose() throws {
        let suite = "WidgetWarningTests.\(UUID())"
        let defaults = try XCTUnwrap(CountingDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = WidgetSharedUserDefaultsModel.keepAliveDisabledMessageKey(for: bundleID)
        @MainActor func publish(_ warning: String) {
            RootApplicationCoordinator.publishWidgetWarning(warning, to: defaults, bundleID: bundleID)
        }
        for _ in 0..<60 { publish("") }
        XCTAssertEqual(defaults.writes, 1)
        XCTAssertEqual(defaults.string(forKey: key), "")
        publish("Disabled")
        publish("Disabled")
        XCTAssertEqual(defaults.writes, 2)
        assertEmpty(provider(defaults).snapshot(isPreview: false), message: "Disabled")
        defaults.removeObject(forKey: key)
        publish("Disabled")
        XCTAssertEqual(defaults.string(forKey: key), "Disabled")
        publish("")
        assertEmpty(provider(defaults).snapshot(isPreview: false))
    }

    func testWidgetCoalescesBurstsButPreservesNewMinutesCorrectionsAndSettings() throws {
        let defaults = defaults()
        let key = WidgetSharedUserDefaultsModel.widgetDataKey(for: bundleID)
        var publication = WidgetTimelinePublication()
        var model = payload()
        func publish(_ seconds: TimeInterval, force: Bool = false) -> Bool {
            publication.publish(model, to: defaults, key: key, now: date.addingTimeInterval(seconds), force: force)
        }
        XCTAssertTrue(publish(0))
        for _ in 0..<60 { XCTAssertFalse(publish(1)) }
        model.bgReadingValues[1] += 1
        XCTAssertTrue(publish(1))
        model.isMgDl.toggle()
        XCTAssertTrue(publish(1))
        model.bgReadingDatesAsDouble[0] += 1
        XCTAssertTrue(publish(1))
        defaults.removeObject(forKey: key)
        XCTAssertTrue(publish(2))
        XCTAssertFalse(publish(3))
        XCTAssertTrue(publish(3, force: true))
        XCTAssertTrue(publish(8))
        for minute in 1...60 {
            let seconds = TimeInterval(minute * 60)
            model.bgReadingDatesAsDouble[0] = date.timeIntervalSince1970 + seconds
            XCTAssertTrue(publish(seconds))
            XCTAssertFalse(publish(seconds + 1))
        }
        let saved = try XCTUnwrap(defaults.data(forKey: key))
        XCTAssertEqual(try JSONDecoder().decode(WidgetSharedUserDefaultsModel.self, from: saved), model)
    }

    func testWidgetNeverHidesExpiredOrChangedTherapyAndAgingReadings() {
        let defaults = defaults()
        var publication = WidgetTimelinePublication()
        var model = payload()
        let metric = TherapyMetricState(amount: 2, source: .local, referenceDate: date,
            expiresAt: date.addingTimeInterval(3), visibilityDeadline: date.addingTimeInterval(4), reason: nil)
        model.therapyMetrics = .init(iob: metric, cob: metric)
        func publish(_ seconds: TimeInterval) -> Bool {
            publication.publish(model, to: defaults, key: bundleID, now: date.addingTimeInterval(seconds))
        }
        XCTAssertTrue(publish(0))
        model.therapyMetrics?.iob.referenceDate = date.addingTimeInterval(1)
        XCTAssertFalse(publish(1))
        model.therapyMetrics?.cob.amount = 3
        XCTAssertTrue(publish(2))
        XCTAssertTrue(publish(3))
        XCTAssertTrue(publish(4))
        XCTAssertFalse(publish(5))
        let stale = ConstantsWidgetExtension.bgReadingDateStaleInMinutes
        XCTAssertTrue(publish(stale - 1))
        XCTAssertTrue(publish(stale))
        XCTAssertTrue(publish(0))
    }

    private func provider(_ defaults: UserDefaults?, at date: Date? = nil) -> XDripWidget.Provider {
        let capturedDate = date ?? self.date
        return XDripWidget.Provider(sharedUserDefaults: defaults,
                                    mainAppBundleIdentifier: bundleID, currentDate: { capturedDate })
    }

    private func payload(isMgDl: Bool = true) -> WidgetSharedUserDefaultsModel {
        WidgetSharedUserDefaultsModel(bgReadingValues: [126, 120],
            bgReadingDatesAsDouble: [date.timeIntervalSince1970, date.addingTimeInterval(-300).timeIntervalSince1970],
            isMgDl: isMgDl, slopeOrdinal: 3, deltaValueInUserUnit: isMgDl ? 6 : 0.3,
            urgentLowLimitInMgDl: 55, lowLimitInMgDl: 75, highLimitInMgDl: 155, urgentHighLimitInMgDl: 220,
            dataSourceDescription: "Synthetic source", followerPatientName: "Synthetic follower",
            allowStandByHighContrast: false, forceStandByBigNumbers: true)
    }

    private func save(_ payload: WidgetSharedUserDefaultsModel, to defaults: UserDefaults) throws {
        defaults.set(try JSONEncoder().encode(payload),
                     forKey: WidgetSharedUserDefaultsModel.widgetDataKey(for: bundleID))
    }

    private func assertEmpty(_ entry: XDripWidget.Entry, message: String? = nil,
                             file: StaticString = #filePath, line: UInt = #line) {
        let state = entry.widgetState
        XCTAssertTrue(state.bgReadingValues?.isEmpty ?? true, file: file, line: line)
        XCTAssertTrue(state.bgReadingDates?.isEmpty ?? true, file: file, line: line)
        XCTAssertNil(state.bgValueInMgDl, file: file, line: line)
        XCTAssertNil(state.bgReadingDate, file: file, line: line)
        XCTAssertEqual(state.bgValueStringInUserChosenUnit(at: entry.date), state.isMgDl ? "---" : "-.-", file: file, line: line)
        XCTAssertEqual(state.trendArrow(at: entry.date), "", file: file, line: line)
        XCTAssertNil(state.gaugeModel(at: entry.date).value, file: file, line: line)
        XCTAssertEqual(state.keepAliveDisabledMessage, message, file: file, line: line)
    }

    @MainActor func testDeltaRequiresComparableSourceReadingsAndRetainsGenuineZero() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = core.mainManagedObjectContext
        let sensor = Sensor(startDate: date.addingTimeInterval(-3600), nsManagedObjectContext: context)
        func reading(_ secondsAgo: Double) -> BgReading {
            let row = BgReading(timeStamp: date.addingTimeInterval(-secondsAgo),
                sensor: sensor, calibration: nil, rawData: 120, deviceName: "Synthetic widget",
                nsManagedObjectContext: context)
            row.calculatedValue = 120
            return row
        }
        let latest = reading(0)
        let previous = reading(300)
        for units in [true, false] {
            XCTAssertNil(WidgetTimelinePublication.displayDelta([latest], isMgDl: units))
            XCTAssertNil(WidgetTimelinePublication.displayDelta([latest, latest], isMgDl: units))
            XCTAssertNil(WidgetTimelinePublication.displayDelta([latest, reading(1800)], isMgDl: units))
            XCTAssertEqual(WidgetTimelinePublication.displayDelta([latest, previous], isMgDl: units), 0)
        }
        latest.calculatedValue = 126
        XCTAssertEqual(WidgetTimelinePublication.displayDelta([latest, previous], isMgDl: true), 6)
        XCTAssertEqual(try XCTUnwrap(WidgetTimelinePublication.displayDelta([latest, previous], isMgDl: false)),
                       0.3, accuracy: 0.0001)
    }

    func testLegacySingleReadingZeroIsUnknownAndCurrentPayloadRetainsDeltaEvidence() throws {
        let store = defaults()
        let provider = provider(store)
        var data = payload()
        data.deltaValueInUserUnit = 0
        try save(data, to: store)
        XCTAssertEqual(provider.snapshot(isPreview: false).widgetState.deltaChangeStringInUserChosenUnit(at: date), "+0")
        data.bgReadingValues = [126]
        data.bgReadingDatesAsDouble = [date.timeIntervalSince1970]
        try save(data, to: store)
        XCTAssertEqual(provider.snapshot(isPreview: false).widgetState.deltaChangeStringInUserChosenUnit(at: date), "-")
        data.hasDelta = true // The previous reading was not shown on the downsampled chart.
        try save(data, to: store)
        XCTAssertEqual(provider.snapshot(isPreview: false).widgetState.deltaChangeStringInUserChosenUnit(at: date), "+0")
        data.hasDelta = false
        try save(data, to: store)
        XCTAssertEqual(provider.snapshot(isPreview: false).widgetState.deltaChangeStringInUserChosenUnit(at: date), "-")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        XCTAssertEqual(object["deltaValueInUserUnit"] as? Double, 0)
    }

    func testFutureWidgetDoesNotPublishNumberTrendOrHistory() throws {
        let store = defaults()
        try save(payload(), to: store)
        let early = provider(store, at: date.addingTimeInterval(-1))
        assertEmpty(early.snapshot(isPreview: false))
        XCTAssertEqual(early.timeline().entries.count, 1)
        XCTAssertEqual(provider(store).snapshot(isPreview: false).widgetState.bgReadingDate, date)
    }

    func testPreviewUsesSampleButRealSnapshotUsesOnlyStoredPayload() throws {
        let defaults = defaults()
        let data = payload(isMgDl: false)
        try save(data, to: defaults)
        let provider = provider(defaults)
        let preview = provider.snapshot(isPreview: true)
        XCTAssertEqual(preview.widgetState.bgReadingValues, ConstantsWidgetExtension.bgReadingValuesPlaceholderData)
        XCTAssertEqual(preview.widgetState.bgReadingDate, date)
        XCTAssertEqual(preview.date, date)

        let real = provider.snapshot(isPreview: false)
        XCTAssertEqual(real.widgetState.bgReadingValues, data.bgReadingValues)
        XCTAssertEqual(real.widgetState.bgReadingDates?.map(\.timeIntervalSince1970), data.bgReadingDatesAsDouble)
        XCTAssertEqual(real.date, date)
        XCTAssertFalse(real.widgetState.isMgDl)
        XCTAssertEqual(real.widgetState.deltaValueInUserUnit, 0.3)
        XCTAssertEqual(real.widgetState.slopeOrdinal, 3)
        XCTAssertEqual(real.widgetState.urgentLowLimitInMgDl, 55)
        XCTAssertEqual(real.widgetState.lowLimitInMgDl, 75)
        XCTAssertEqual(real.widgetState.highLimitInMgDl, 155)
        XCTAssertEqual(real.widgetState.urgentHighLimitInMgDl, 220)
        XCTAssertFalse(real.widgetState.allowStandByHighContrast)
        XCTAssertTrue(real.widgetState.forceStandByBigNumbers)
        XCTAssertEqual(real.widgetState.followerPatientName, data.followerPatientName)
        XCTAssertEqual(real.widgetState.dataSourceDescription, data.dataSourceDescription)
    }

    func testMissingUnreadableAndUnavailableStorageNeverCreateSampleReadings() {
        let defaults = defaults()
        let message = "Synthetic keep-alive message"
        defaults.set(message, forKey: WidgetSharedUserDefaultsModel.keepAliveDisabledMessageKey(for: bundleID))
        assertEmpty(provider(defaults).snapshot(isPreview: false), message: message)
        assertEmpty(provider(defaults).timeline().entries[0], message: message)
        defaults.set(Data("not JSON".utf8), forKey: WidgetSharedUserDefaultsModel.widgetDataKey(for: bundleID))
        assertEmpty(provider(defaults).snapshot(isPreview: false), message: message)
        assertEmpty(provider(defaults).timeline().entries[0], message: message)
        assertEmpty(provider(nil).snapshot(isPreview: false))
        XCTAssertEqual(provider(nil).timeline().entries.count, 1)
        XCTAssertFalse(provider(nil).snapshot(isPreview: true).widgetState.bgReadingValues?.isEmpty ?? true)
    }

    func testEmptyPayloadPreservesUserUnitsAndOptionsAndMalformedPairsStayEmpty() throws {
        let defaults = defaults()
        var data = payload(isMgDl: false)
        data.bgReadingValues = []
        data.bgReadingDatesAsDouble = []
        try save(data, to: defaults)
        let empty = provider(defaults).snapshot(isPreview: false)
        assertEmpty(empty)
        XCTAssertFalse(empty.widgetState.isMgDl)
        XCTAssertFalse(empty.widgetState.allowStandByHighContrast)
        XCTAssertTrue(empty.widgetState.forceStandByBigNumbers)
        XCTAssertEqual(empty.widgetState.lowLimitInMgDl, 75)
        XCTAssertEqual(provider(defaults).timeline().entries.count, 1)

        data.bgReadingValues = [126]
        try save(data, to: defaults)
        assertEmpty(provider(defaults).snapshot(isPreview: false))
    }

    func testTimelineAgesUnchangedReadingsAtExactSevenAndTwentyMinuteBoundaries() throws {
        let defaults = defaults()
        try save(payload(), to: defaults)
        let entries = provider(defaults).timeline().entries
        XCTAssertEqual(entries.map(\.date), [date, date.addingTimeInterval(7 * 60), date.addingTimeInterval(20 * 60)])
        for entry in entries {
            XCTAssertEqual(entry.widgetState.bgReadingValues, [126, 120])
            XCTAssertEqual(entry.widgetState.bgReadingDate, date)
        }
        let fresh = entries[0]
        XCTAssertEqual(fresh.widgetState.bgValueStringInUserChosenUnit(at: fresh.date), "126")
        XCTAssertEqual(fresh.widgetState.bgTextColor(at: fresh.date), .green)
        XCTAssertEqual(fresh.widgetState.deltaChangeTextColor(at: fresh.date), .colorPrimary)
        XCTAssertEqual(fresh.widgetState.deltaChangeStringInUserChosenUnit(at: fresh.date), "+6")
        XCTAssertEqual(fresh.widgetState.trendArrow(at: fresh.date), "↗")

        let stale = entries[1]
        XCTAssertEqual(stale.widgetState.bgValueStringInUserChosenUnit(at: stale.date), "126")
        XCTAssertEqual(stale.widgetState.bgTextColor(at: stale.date), .colorTertiary)
        XCTAssertEqual(stale.widgetState.deltaChangeTextColor(at: stale.date), .colorTertiary)
        XCTAssertEqual(stale.widgetState.deltaChangeStringInUserChosenUnit(at: stale.date), "-")
        XCTAssertEqual(stale.widgetState.trendArrow(at: stale.date), "")
        XCTAssertEqual(stale.widgetState.gaugeModel(at: stale.date).gaugeColor, .colorTertiary)
        XCTAssertTrue(stale.widgetState.gaugeModel(at: stale.date).gaugeGradient.stops.allSatisfy { $0.color == .colorTertiary })

        let expired = entries[2]
        XCTAssertEqual(expired.widgetState.bgValueStringInUserChosenUnit(at: expired.date), "---")
        XCTAssertEqual(expired.widgetState.deltaChangeStringInUserChosenUnit(at: expired.date), "-")
        XCTAssertEqual(expired.widgetState.trendArrow(at: expired.date), "")
        XCTAssertNil(expired.widgetState.gaugeModel(at: expired.date).value)
        XCTAssertEqual(expired.widgetState.bgTextColor(at: expired.date), .colorTertiary)
        XCTAssertEqual(fresh.widgetState.bgTextColor(at: stale.date.addingTimeInterval(-0.001)), .green)
        XCTAssertEqual(fresh.widgetState.bgValueStringInUserChosenUnit(at: expired.date.addingTimeInterval(-0.001)), "126")
    }

    func testStaleAndExpiredLoadsOnlyScheduleFutureTransitions() throws {
        let defaults = defaults()
        try save(payload(), to: defaults)
        for minutes in [7.0, 10.0] {
            let start = date.addingTimeInterval(minutes * 60)
            let entries = provider(defaults, at: start).timeline().entries
            XCTAssertEqual(entries.map(\.date), [start, date.addingTimeInterval(20 * 60)])
            XCTAssertFalse(entries[0].widgetState.hasFreshGlucose(at: entries[0].date))
        }
        for minutes in [20.0, 45.0] {
            let start = date.addingTimeInterval(minutes * 60)
            let entries = provider(defaults, at: start).timeline().entries
            XCTAssertEqual(entries.map(\.date), [start])
            XCTAssertEqual(entries[0].widgetState.bgValueStringInUserChosenUnit(at: start), "---")
            XCTAssertNil(entries[0].widgetState.gaugeModel(at: start).value)
        }
    }

    func testTherapyDeadlinesRemainSortedDeduplicatedAndKeepTheirPayload() throws {
        let defaults = defaults()
        var data = payload()
        let metrics = TherapyMetricsSnapshot(
            iob: TherapyMetricState(amount: 1.25, source: .local, referenceDate: date,
                expiresAt: date.addingTimeInterval(7 * 60), visibilityDeadline: date.addingTimeInterval(25 * 60)),
            cob: TherapyMetricState(amount: 12, source: .local, referenceDate: date,
                expiresAt: date.addingTimeInterval(3 * 60), visibilityDeadline: date.addingTimeInterval(30 * 60)))
        data.therapyMetrics = metrics
        try save(data, to: defaults)
        let entries = provider(defaults).timeline().entries
        XCTAssertEqual(entries.map(\.date), [0, 3, 7, 20, 25, 30].map { date.addingTimeInterval(Double($0) * 60) })
        XCTAssertTrue(entries.allSatisfy { $0.widgetState.therapyMetrics == metrics })
        let expired = provider(defaults, at: date.addingTimeInterval(21 * 60)).timeline().entries
        XCTAssertEqual(expired.map(\.date), [21, 25, 30].map { date.addingTimeInterval(Double($0) * 60) })
    }

    func testMmolFormattingAndGaugeRangeKeepUserSettingsAcrossAging() throws {
        let defaults = defaults()
        var data = payload(isMgDl: false)
        data.bgReadingValues[0] = 180
        try save(data, to: defaults)
        let entries = provider(defaults).timeline().entries
        let fresh = entries[0]
        XCTAssertEqual(fresh.widgetState.bgValueStringInUserChosenUnit(at: fresh.date), Double(180).mgDlToMmolAndToString(mgDl: false))
        XCTAssertEqual(fresh.widgetState.deltaChangeStringInUserChosenUnit(at: fresh.date), "+" + Double(0.3).mmolToString())
        XCTAssertEqual(fresh.widgetState.bgTextColor(at: fresh.date), .yellow)
        XCTAssertEqual(fresh.widgetState.gaugeModel(at: fresh.date).value, 180)
        XCTAssertEqual(fresh.widgetState.gaugeModel(at: fresh.date).minValue, 75)
        XCTAssertEqual(fresh.widgetState.gaugeModel(at: fresh.date).maxValue, 220)
        let expired = entries[2]
        XCTAssertEqual(expired.widgetState.bgValueStringInUserChosenUnit(at: expired.date), "-.-")
        XCTAssertEqual(expired.widgetState.deltaChangeStringInUserChosenUnit(at: expired.date), "-.-")
        XCTAssertNil(expired.widgetState.gaugeModel(at: expired.date).value)
        XCTAssertFalse(expired.widgetState.allowStandByHighContrast)
        XCTAssertTrue(expired.widgetState.forceStandByBigNumbers)
    }
}
