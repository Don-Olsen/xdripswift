import SwiftUI
import CoreData
import XCTest
@testable import xdrip

@MainActor final class MealCourseHistoryTests: XCTestCase {
    @MainActor private final class Fixture {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults: UserDefaults
        let suite = UUID().uuidString
        let mealID = UUID().uuidString
        let bolusID = UUID().uuidString
        let mealDate = Date(timeIntervalSince1970: 1_800_036_000)
        let store: MealPlanMetadataStore
        let log: GlucoseForecastLog
        let sensor: Sensor

        init() {
            defaults = UserDefaults(suiteName: suite)!
            defaults.therapyDataSourceType = .none
            store = MealPlanMetadataStore(directory: root)
            let clock = mealDate.addingTimeInterval(86400)
            log = GlucoseForecastLog(directory: root.appendingPathComponent("forecast"), clock: { clock })
            sensor = Sensor(startDate: mealDate.addingTimeInterval(-3600), nsManagedObjectContext: core.mainManagedObjectContext)
        }

        func cleanup() {
            log.waitUntilIdle()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        func minute(_ n: Int) -> Date { mealDate.addingTimeInterval(Double(n) * 60) }

        @discardableResult
        func row(_ type: TreatmentType, _ amount: Double, at date: Date, id: String = UUID().uuidString) -> TreatmentEntry {
            let result = TreatmentEntry(date: date, value: amount, treatmentType: type,
                nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: core.mainManagedObjectContext)
            result.localTreatmentUUID = id
            result.createdAt = date
            result.modifiedAt = date
            return result
        }
        @discardableResult
        func reading(_ value: Double, minute n: Int, sensor: Sensor? = nil) -> BgReading {
            let row = BgReading(timeStamp: minute(n), sensor: sensor ?? self.sensor, calibration: nil,
                rawData: 1, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
            row.calculatedValue = value
            return row
        }
        func pizza(prebolus: Int = 0, favoriteID: UUID? = nil) throws {
            let meal = row(.Carbs, 60, at: mealDate, id: mealID)
            meal.mealKindRaw = TreatmentMealKind.slow.rawValue
            meal.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
            row(.Insulin, 4, at: minute(prebolus), id: bolusID)
            try store.stage(.init(mealUUID: mealID, bolusUUID: bolusID, loggedAt: minute(prebolus),
                plannedAt: nil, grams: 60, pizzaSettings: .init(isEnabled: true, percentageNow: 70, reminderMinutes: 90),
                mealKind: .slow, favoriteID: favoriteID))
        }
        func load(_ minute: Int = 90, favoriteID: UUID? = nil,
                  period: MealCourseHistory.ComparisonPeriod? = nil) async throws -> MealCourseHistory? {
            try await MealCourseHistory.load(mealUUID: mealID, coreDataManager: core,
                                             favoriteID: favoriteID, comparisonPeriod: period, store: store,
                                             now: self.minute(minute), log: log, defaults: defaults)
        }

        func snapshot(mealUUID: String?, sensorID: String, referenceMinute: Int = 1,
                      computedMinute: Int = 1, additionalSnack: Bool = false,
                      duplicateMeal: Bool = false, build: String = "synthetic",
                      savedRisePerMinute: Double? = nil) throws -> GlucoseForecastLogSnapshot {
            let reference = minute(referenceMinute)
            let samples = stride(from: -30, through: 0, by: 1).map {
                GlucoseForecastSample(date: reference.addingTimeInterval(Double($0) * 60),
                                      glucoseMgdl: 120, sensorID: sensorID)
            }
            var treatments = [
                TherapyTreatment(date: mealDate, amount: 60, isIOB: false,
                    carbohydrateDurationMinutes: 300, stableIdentity: mealUUID.map { "local:" + $0 }),
                TherapyTreatment(date: mealDate, amount: 4, isIOB: true, stableIdentity: "local:" + bolusID)
            ]
            if duplicateMeal { treatments.append(treatments[0]) }
            if additionalSnack {
                treatments.append(TherapyTreatment(date: minute(1), amount: 5, isIOB: false))
            }
            let input = GlucoseForecastInput(glucose: samples, treatments: treatments,
                settings: TherapyModelSettings(), sensitivityMgdlPerUnit: 30, carbohydrateRatioGramsPerUnit: 10,
                horizonMinutes: 120, now: reference)
            let result: GlucoseForecastResult
            if let savedRisePerMinute {
                let points = stride(from: 0, through: 120, by: 5).map { offset in
                    GlucoseForecastPoint(date: reference.addingTimeInterval(Double(offset) * 60),
                                         glucoseMgdl: 120 + savedRisePerMinute * Double(offset))
                }
                result = .init(points: points, referenceDate: reference, reason: nil)
            } else {
                result = GlucoseForecastEngine.predict(input)
            }
            XCTAssertNil(result.reason)
            return try .make(input: input, result: result,
                context: .init(appVersion: "7.1.1", appBuild: build, sourceIdentity: "sensor:" + sensorID,
                    sensorIdentity: sensorID, knownReference: samples.last, computedAt: minute(computedMinute),
                    horizonMinutes: 120))
        }
    }

    func testDiaryGroupsActualIngredientsBySavedCategoryAndHonoursManualCarbTotal() throws {
        let f = Fixture()
        defer { f.cleanup() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = calendar.startOfDay(for: f.mealDate)
        func at(_ hour: Int) -> Date { start.addingTimeInterval(Double(hour * 3600)) }
        let breakfast = f.row(.Carbs, 11, at: at(8), id: f.mealID)
        let lunch = f.row(.Carbs, 30, at: at(12))
        let snack = f.row(.Carbs, 5, at: at(13))
        let dinner = f.row(.Carbs, 40, at: at(19))
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let food = FoodPortion(parts: [
            .init(name: "Skyr", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 200),
            .init(name: "Blåbær", basis: .init(carbs: 10, amount: 100, unit: .g), quantity: 21)
        ])
        let plan = MealPlanMetadata(mealUUID: f.mealID, bolusUUID: nil, loggedAt: breakfast.date,
            plannedAt: nil, grams: 11, pizzaSettings: nil, mealKind: .normal,
            diary: MealDiaryDetails(food: food, proteinGrams: 17, fatGrams: 0.4))
        let snackID = try XCTUnwrap(snack.localTreatmentUUID)
        let custom = MealPlanMetadata(mealUUID: snackID, bolusUUID: nil, loggedAt: snack.date,
            plannedAt: nil, grams: 5, pizzaSettings: nil, mealKind: .normal,
            diary: MealDiaryDetails(category: .snack))
        let rows = [dinner, snack, lunch, breakfast].map { TreatmentSnapshot(treatmentEntry: $0) }
        let diary = MealDiaryDay(rows: rows, plans: [f.mealID: plan, snackID: custom], calendar: calendar)
        XCTAssertEqual(diary.groups.map(\.id), [.breakfast, .lunch, .dinner, .snack])
        XCTAssertEqual(diary.groups.map(\.carbs), [11, 30, 40, 5])
        XCTAssertEqual(diary.carbs, 86)
        let item = try XCTUnwrap(diary.groups.first?.items.first)
        XCTAssertEqual(item.food?.parts.map(\.quantity), [200, 21])
        XCTAssertEqual(item.food?.correctedGrams, 11)
        XCTAssertEqual(item.proteinGrams, 17)
        XCTAssertEqual(item.fatGrams, 0.4)
        XCTAssertNil(diary.groups[1].items.first?.food)
    }

    func testHistoryCarbEditsKeepTheFirstServingAsReferenceWithoutReplacingTheRecordedTotal() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let meal = f.row(.Carbs, 28, at: f.mealDate, id: f.mealID)
        f.row(.Insulin, 4, at: f.mealDate, id: f.bolusID)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let food = FoodPortion(parts: [
            .init(name: "Brød", basis: .init(carbs: 40, amount: 100, unit: .g), quantity: 75)
        ])
        let original = MealPlanMetadata(mealUUID: f.mealID, bolusUUID: f.bolusID, loggedAt: meal.date,
            plannedAt: nil, grams: 28, pizzaSettings: nil, mealKind: .normal, mealName: "Madpakke",
            diary: .init(food: food, proteinGrams: 11, fatGrams: 3, category: .lunch))
        try f.store.stage(original)
        for total in [36.0, 35, 28] {
            meal.value = total
            XCTAssertTrue(f.core.saveChangesSynchronously())
            XCTAssertNil(MealPlanReminderCoordinator.refresh(coreDataManager: f.core, mealUUID: f.mealID,
                                                             store: f.store))
            let saved = try XCTUnwrap(f.store.metadata(for: f.mealID))
            XCTAssertEqual(saved.diary, original.diary)
            XCTAssertEqual(saved.diaryReferenceGrams, total == 28 ? nil : 28)
            XCTAssertEqual(saved.mealName, "Madpakke")
            XCTAssertEqual(saved.bolusUUID, f.bolusID)
            XCTAssertNil(saved.validFood(for: 99))
            let day = MealDiaryDay(rows: [TreatmentSnapshot(treatmentEntry: meal)],
                                   plans: [f.mealID: saved], calendar: .current)
            let item = try XCTUnwrap(day.groups.first?.items.first)
            XCTAssertEqual(day.carbs, total)
            XCTAssertEqual(day.groups.first?.id, .lunch)
            XCTAssertEqual(item.isOriginalPortion, total != 28)
            XCTAssertEqual(item.food?.parts, food.parts)
            XCTAssertEqual(item.food?.calculatedGrams, 30)
            XCTAssertEqual(item.food?.correctedGrams, total)
            XCTAssertEqual(item.fatGrams, 3)
            XCTAssertEqual(item.proteinGrams, 11)
            var repeatMeal = YesterdayMealShortcut(objectID: meal.objectID, originalMealUUID: f.mealID,
                date: meal.date, grams: total, kind: .normal, originalDurationMinutes: 180)
            repeatMeal.applyDetails(saved)
            XCTAssertEqual(repeatMeal.food, item.food)
            XCTAssertEqual(repeatMeal.proteinGrams, total == 28 ? 11 : nil)
            XCTAssertEqual(repeatMeal.fatGrams, total == 28 ? 3 : nil)
        }
    }

    func testHistoryCorrectionKeepsNutrientsWithoutInventingIngredientsOrShowingAStalePortion() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let meal = f.row(.Carbs, 25, at: f.mealDate, id: f.mealID)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        try f.store.stage(.init(mealUUID: f.mealID, bolusUUID: nil, loggedAt: meal.date,
            plannedAt: nil, grams: 22, pizzaSettings: nil, mealKind: .normal, diary: .init(fatGrams: 0)))
        XCTAssertNil(MealPlanReminderCoordinator.refresh(coreDataManager: f.core, mealUUID: f.mealID, store: f.store))
        let plan = try XCTUnwrap(f.store.metadata(for: f.mealID))
        func displayedItem() throws -> MealDiaryDay.Item {
            let day = MealDiaryDay(rows: [TreatmentSnapshot(treatmentEntry: meal)],
                                   plans: [f.mealID: plan], calendar: .current)
            return try XCTUnwrap(day.groups.first?.items.first)
        }
        let current = try displayedItem()
        XCTAssertTrue(current.isOriginalPortion)
        XCTAssertEqual(current.fatGrams, 0)
        XCTAssertNil(current.food)
        XCTAssertNil(current.proteinGrams)
        meal.value = 36
        let stale = try displayedItem()
        XCTAssertFalse(stale.isOriginalPortion)
        XCTAssertNil(stale.fatGrams)
    }

    func testDiaryUsesOnlyConfirmedDayRowsAndRejectsStaleDraftWithoutChangingFilters() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let defaults = UserDefaults.standard
        let keys = ["showCarbsTreatmentsInList", TreatmentSourceCutover.defaultsKey]
        let prior = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, prior) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        defaults.showCarbsTreatmentsInList = false
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: f.core, externalStatus: { nil })
        let normal = f.row(.Carbs, 20, at: f.mealDate)
        let fast = f.row(.Carbs, 8, at: f.mealDate)
        fast.mealKindRaw = TreatmentMealKind.fast.rawValue
        f.row(.Carbs, 30, at: f.mealDate).plannedMealStateRaw = TreatmentMealState.planned.rawValue
        f.row(.Carbs, 40, at: f.mealDate).plannedMealStateRaw = TreatmentMealState.cancelled.rawValue
        f.row(.Carbs, 50, at: f.mealDate).treatmentdeleted = true
        f.row(.Carbs, 60, at: f.minute(1))
        f.row(.Carbs, 70, at: f.minute(-1440))
        f.row(.Insulin, 4, at: f.mealDate)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let list = TreatmentsViewModel(coreDataManager: f.core, therapyMetricsManager: manager,
            clock: { f.mealDate }, reconcileReminders: {})
        list.initializeViewIfNeeded()
        list.showMealDiary(true)
        let day = try XCTUnwrap(list.mealDiary)
        let items = day.groups.flatMap(\.items)
        XCTAssertEqual(day.carbs, 28)
        XCTAssertEqual(items.count, 2)
        let reusable = try XCTUnwrap(items.first { $0.canReuse })
        XCTAssertEqual(list.diaryEntryForReuse(reusable)?.objectID, normal.objectID)
        let quick = try XCTUnwrap(items.first { !$0.canReuse })
        XCTAssertNil(list.diaryEntryForReuse(quick))
        normal.value = 25
        XCTAssertNil(list.diaryEntryForReuse(reusable))
        XCTAssertTrue(f.core.saveChangesSynchronously())
        list.reloadTreatments()
        XCTAssertEqual(list.mealDiary?.carbs, 33)
        XCTAssertNil(list.diaryEntryForReuse(reusable))
        list.showMealDiary(false)
        XCTAssertFalse(defaults.showCarbsTreatmentsInList)
        XCTAssertFalse(list.filteredTreatments.contains { $0.treatmentType == .Carbs })
    }

    func testHistoryFilterPreviewPreservesChoicesAndLimitsRowsToSelectedDayAndEligiblePlans() {
        let f = Fixture()
        defer { f.cleanup() }
        let defaults = UserDefaults.standard
        let keys = ["showCarbsTreatmentsInList", "showBasalInjectionTreatmentsInList", TreatmentSourceCutover.defaultsKey]
        let prior = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, prior) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        defaults.showCarbsTreatmentsInList = false
        defaults.showBasalInjectionTreatmentsInList = false
        let plan = f.row(.Carbs, 19, at: f.minute(1440))
        plan.plannedMealStateRaw = TreatmentMealState.planned.rawValue
        let today = f.row(.BasalInjection, 3, at: f.mealDate)
        let yesterday = f.row(.BasalInjection, 2, at: f.minute(-1440))
        let deleted = f.row(.BasalInjection, 4, at: f.mealDate)
        deleted.treatmentdeleted = true
        XCTAssertTrue(f.core.saveChangesSynchronously())
        var fetches = 0
        var reconciliations = 0
        let accessor = TreatmentEntryAccessor(coreDataManager: f.core)
        let days = [today.date, yesterday.date]
        let list = TreatmentsViewModel(coreDataManager: f.core, clock: { f.mealDate },
            loadTreatments: {
                guard fetches < days.count else {
                    XCTFail("Unexpected diary fetch")
                    return nil
                }
                defer { fetches += 1 }
                return try? accessor.diaryTreatments(day: days[fetches], calendar: .current)
            },
            reconcileReminders: { reconciliations += 1 })
        list.initializeViewIfNeeded()
        XCTAssertEqual(list.hiddenByFilters, 2)
        XCTAssertTrue(list.filteredTreatments.isEmpty)
        list.toggleShowAllForDay()
        XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [19, 3])
        XCTAssertFalse(defaults.showCarbsTreatmentsInList)
        XCTAssertFalse(defaults.showBasalInjectionTreatmentsInList)
        list.toggleShowAllForDay()
        XCTAssertTrue(list.filteredTreatments.isEmpty)
        list.toggleShowAllForDay()
        XCTAssertEqual(fetches, 1, "Filter previews must reuse the loaded day")
        list.selectedDateChanged(yesterday.date)
        XCTAssertEqual(fetches, 2, "Changing calendar day requires one bounded query")
        XCTAssertFalse(list.showingAllForDay)
        XCTAssertEqual(list.hiddenByFilters, 1)
        list.toggleShowAllForDay()
        XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
        list.toggleCarbsFilter()
        XCTAssertFalse(list.showingAllForDay)
        XCTAssertTrue(list.filteredTreatments.isEmpty)
        list.toggleBasalInjectionFilter()
        XCTAssertEqual(list.hiddenByFilters, 0)
        XCTAssertEqual(list.filteredTreatments.map(\.rawValue), [2])
        XCTAssertEqual(fetches, 2, "No extra reads on filter changes")
        XCTAssertEqual(reconciliations, 1)
    }

    func testHistoryLinksOnlySavedSameTimeMealAndBolus() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let meal = f.row(.Carbs, 25, at: f.mealDate, id: f.mealID)
        let bolus = f.row(.Insulin, 5, at: f.mealDate, id: f.bolusID)
        let unrelated = f.row(.Insulin, 2, at: f.mealDate)
        try f.store.stage(.init(mealUUID: f.mealID, bolusUUID: f.bolusID, loggedAt: f.mealDate,
                                plannedAt: nil, grams: 25, pizzaSettings: nil, mealKind: .normal))
        func links(_ entries: [TreatmentEntry]) -> Set<NSManagedObjectID> {
            TreatmentSnapshot.mealContinuations(in: entries.map(TreatmentSnapshot.init(treatmentEntry:))) {
                try? f.store.metadata(for: $0)?.bolusUUID
            }
        }
        XCTAssertEqual(links([meal, bolus]), [bolus.objectID])
        XCTAssertEqual(links([bolus, meal]), [meal.objectID])
        XCTAssertTrue(links([meal, unrelated]).isEmpty)
        XCTAssertTrue(links([bolus]).isEmpty)
        meal.plannedMealStateRaw = TreatmentMealState.planned.rawValue
        XCTAssertTrue(links([meal, bolus]).isEmpty)
        meal.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        bolus.date = f.minute(1)
        XCTAssertTrue(links([meal, bolus]).isEmpty)
    }

    func testPreviousServingUsesCommittedDiaryAndOnlyWalkingTimeInTheFirstTwoHours() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let id = UUID()
        try f.pizza(favoriteID: id)
        var metadata = try XCTUnwrap(f.store.metadata(for: f.mealID))
        metadata.mealName = "Frokost"
        metadata.diary = .init(food: FoodPortion(parts: [
            .init(name: "Pizza", basis: .init(carbs: 24, amount: 100, unit: .g), quantity: 250)
        ]))
        try f.store.replace(metadata)
        f.reading(120, minute: 1)
        func read(_ favoriteID: UUID) async throws -> MealCourseHistory.PreviousMeal? {
            try await MealCourseHistory.previousMeal(for: favoriteID, coreDataManager: f.core, store: f.store,
                                                     now: f.minute(180), log: f.log, defaults: f.defaults)
        }
        let staged = try await read(id)
        XCTAssertNil(staged)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let other = try await read(UUID())
        XCTAssertNil(other)
        let found = try await read(id)
        let item = try XCTUnwrap(found)
        XCTAssertEqual(item.name, "Frokost")
        XCTAssertEqual(item.portion, "250 g Pizza")
        XCTAssertEqual(item.history.glucoseSegments.first?.first?.glucoseMgdl, 120)
        XCTAssertNil(item.priorIOB, "Recorded bolus units must never stand in for previous active insulin.")
        XCTAssertNil(item.walkingMinutes([]))
        XCTAssertEqual(item.walkingMinutes([
            DateInterval(start: f.minute(110), end: f.minute(160)),
            DateInterval(start: f.minute(-5), end: f.minute(10)),
            DateInterval(start: f.minute(5), end: f.minute(20))
        ]), 30)
        metadata.diaryReferenceGrams = 60
        try f.store.replace(metadata)
        let edited = try await read(id)
        XCTAssertNil(edited?.portion)
    }

    func testHistoricalActiveInsulinRequiresUniqueCurrentMealAndBolusPair() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let id = UUID()
        try f.pizza(favoriteID: id)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let stamp = GlucoseForecastLogSnapshot.isoDate(f.mealDate)
        let directory = f.root.appendingPathComponent("forecast")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(String(stamp.prefix(10)) + ".pen.jsonl")
        func read(_ status: String, units: Double = 4, duplicate: Bool = false) async throws -> Double? {
            let row: [String: Any] = [
                "schemaVersion": 1, "recordType": "penObservation", "engineVersion": GlucoseForecastEngine.engineVersion,
                "appBuild": "synthetic", "bolusUUID": f.bolusID, "mealUUID": f.mealID, "mealDate": stamp,
                "loggedAt": stamp, "committedAt": stamp, "insulinUnits": units, "carbohydrateGrams": 60,
                "mealKind": TreatmentMealKind.slow.rawValue, "referenceDate": stamp, "matchesSuggestion": false,
                "iobUnits": 0.75, "status": status, "baseline": [Int](), "scenario": [Int]()
            ]
            let data = try JSONSerialization.data(withJSONObject: row) + Data([10])
            try (duplicate ? data + data : data).write(to: file)
            let result = try await MealCourseHistory.previousMeal(for: id, coreDataManager: f.core, store: f.store,
                                                                 now: f.minute(180), log: f.log, defaults: f.defaults)
            return result?.priorIOB
        }
        let valid = try await read("differentDose")
        XCTAssertEqual(valid, 0.75)
        let changed = try await read("differentDose", units: 2)
        XCTAssertNil(changed)
        let stale = try await read("stale")
        XCTAssertNil(stale)
        let conflict = try await read("differentDose", duplicate: true)
        XCTAssertNil(conflict)
    }

    func testAllRecordedFavoritesExtendMeasuredHistoryWithoutExtendingForecastOrReminder() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let favoriteID = UUID()
        try f.pizza(favoriteID: favoriteID)
        f.reading(120, minute: 1)
        f.reading(165, minute: 180)
        f.reading(160, minute: 300)
        f.reading(155, minute: 301)
        f.row(.Carbs, 15, at: f.minute(180))
        f.row(.Insulin, 1, at: f.minute(300))
        f.row(.Insulin, 2, at: f.minute(301))
        XCTAssertTrue(f.core.saveChangesSynchronously())
        f.log.enqueue(try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id))
        f.log.waitUntilIdle()

        let finished = try await f.load(310, favoriteID: favoriteID)
        let course = try XCTUnwrap(finished)
        XCTAssertTrue(course.showsElapsedTime)
        XCTAssertEqual(course.endDate, f.minute(300))
        XCTAssertEqual(course.glucoseSegments.map { $0.map(\.date) }, [[f.minute(1)], [f.minute(180)], [f.minute(300)]])
        XCTAssertTrue(course.hasGlucoseGaps)
        XCTAssertEqual(course.events.filter { $0.kind == .carbohydrates }.map(\.date), [f.minute(180)])
        XCTAssertEqual(course.events.filter { $0.kind == .insulin }.map(\.date), [f.minute(0), f.minute(300)])
        XCTAssertEqual(course.forecast.last?.date, f.minute(121))

        let elapsed = try await f.load(175, favoriteID: favoriteID)
        XCTAssertEqual(elapsed?.endDate, f.minute(175))
        XCTAssertEqual(elapsed?.glucoseSegments.last?.last?.date, f.minute(1))
        XCTAssertEqual(elapsed?.events.last?.date, f.mealDate)
        let reminder = try await f.load(310)
        XCTAssertEqual(reminder?.endDate, f.minute(121))
        XCTAssertEqual(reminder?.showsElapsedTime, false)
        let mismatch = try await f.load(310, favoriteID: UUID())
        XCTAssertNil(mismatch)

        let meal = try XCTUnwrap(TreatmentEntryAccessor(coreDataManager: f.core)
            .getTreatments(localUUIDs: [f.mealID]).first)
        meal.mealKindRaw = TreatmentMealKind.normal.rawValue
        meal.modifiedAt = f.minute(5)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let ordinary = try await f.load(310, favoriteID: favoriteID)
        XCTAssertEqual(ordinary?.endDate, f.minute(300))
        XCTAssertEqual(ordinary?.showsElapsedTime, true)
        XCTAssertEqual(ordinary?.glucoseSegments.last?.last?.date, f.minute(300))
        XCTAssertNil(ordinary?.favoriteSummary)
        XCTAssertEqual(ordinary?.forecast.isEmpty, true)
    }

    func testFavoriteSummaryUsesOnlyComparableCommittedFiveHourCourses() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let favorite = UUID()
        @discardableResult
        func meal(_ day: Int, peak: Int = 60, baseline: Double = 110, grams: Double = 24,
                  dose: Double = 3, bolusMinute: Int = 0, gap: Bool = false, otherFavorite: Bool = false,
                  kind: TreatmentMealKind = .normal) throws -> String {
            let id = UUID().uuidString, insulin = UUID().uuidString
            let start = day * 1440
            let row = f.row(.Carbs, grams, at: f.minute(start), id: id)
            row.mealKindRaw = kind.rawValue
            row.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
            f.row(.Insulin, dose, at: f.minute(start + bolusMinute), id: insulin)
            try f.store.stage(.init(mealUUID: id, bolusUUID: insulin, loggedAt: f.minute(start),
                plannedAt: nil, grams: grams, pizzaSettings: nil, mealKind: kind,
                favoriteID: otherFavorite ? UUID() : favorite))
            for minute in stride(from: 0, through: 300, by: 5) where !gap || minute != 120 {
                let rise = max(0, 50 - Double(abs(minute - peak)) * 0.5)
                f.reading(baseline + rise, minute: start + minute)
            }
            return id
        }
        let unrelated = try meal(0, otherFavorite: true)
        let portion = try meal(1, grams: 30)
        let fast = try meal(2, kind: .fast)
        try meal(3, baseline: 160)
        try meal(4, dose: 4)
        try meal(5, bolusMinute: -25)
        try meal(6, gap: true)
        try meal(7)
        f.row(.Carbs, 12, at: f.minute(7 * 1440 + 45))
        try meal(8)
        f.row(.Insulin, 1, at: f.minute(8 * 1440 + 210))
        let earlier = try meal(9, peak: 150, bolusMinute: -10)
        let latest = try meal(10, peak: 180)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let now = f.minute(10 * 1440 + 305)
        let ids = try MealPlanReminderCoordinator.recentFavoriteMeals(favoriteID: favorite, coreDataManager: f.core,
                                                                      store: f.store, now: now)
        XCTAssertEqual(ids.first, latest)
        XCTAssertFalse(ids.contains(unrelated))
        XCTAssertFalse(ids.contains(portion))
        XCTAssertFalse(ids.contains(fast))
        let prior = Array(ids.dropFirst()) + [earlier, unrelated, latest]
        func load(at date: Date) async throws -> MealCourseHistory? {
            try await MealCourseHistory.load(mealUUID: latest, coreDataManager: f.core, favoriteID: favorite,
                previousMealIDs: prior, store: f.store, now: date, log: f.log, defaults: f.defaults)
        }
        let incomplete = try await load(at: f.minute(10 * 1440 + 299))
        XCTAssertNil(incomplete?.favoriteSummary)
        let result = try await load(at: now)
        let history = try XCTUnwrap(result)
        XCTAssertEqual(history.favoriteSummary?.count, 2)
        XCTAssertEqual(history.favoriteSummary?.medianPeakMinutes, 165)
        XCTAssertEqual(history.favoriteSummary?.lastPeakMinutes, 180)
        XCTAssertEqual(history.favoriteSummary?.mealsBelowRange, 0)
        XCTAssertEqual(history.favoriteSummary?.mealsAboveRange, 0)
        XCTAssertEqual(history.events.count, 2)
        XCTAssertTrue(history.forecast.isEmpty)
        try renderCharts(history, slowFavorite: true)
        f.row(.Carbs, 12, at: f.minute(10 * 1440 + 200))
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let mixed = try await load(at: now)
        XCTAssertNil(mixed?.favoriteSummary)
        XCTAssertEqual(mixed?.events.last?.kind, .carbohydrates)
        XCTAssertEqual(mixed?.endDate, f.minute(10 * 1440 + 300))
    }

    func testFavoriteRangeCountsMealsOncePerDirectionFromEatingTimeOnly() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let favorite = UUID()
        let older = UUID().uuidString
        let latest = f.mealID
        for (start, id) in [(0, older), (1440, latest)] {
            let dose = UUID().uuidString
            let meal = f.row(.Carbs, 28, at: f.minute(start), id: id)
            meal.mealKindRaw = TreatmentMealKind.normal.rawValue
            meal.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
            f.row(.Insulin, 2, at: f.minute(start - 10), id: dose)
            try f.store.stage(.init(mealUUID: id, bolusUUID: dose, loggedAt: f.minute(start - 10),
                plannedAt: f.minute(start), grams: 28, pizzaSettings: nil, mealKind: .normal, favoriteID: favorite))
            for minute in stride(from: -10, through: 300, by: 5) {
                let mgdl: Double
                switch minute {
                case -10: mgdl = 54
                case -5: mgdl = 225
                case 60, 65: mgdl = id == older ? 65 : 70
                case 145, 150: mgdl = id == older ? 190 : 180
                default: mgdl = 110
                }
                f.reading(mgdl, minute: start + minute)
            }
        }
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let single = try await f.load(1740, favoriteID: favorite)
        XCTAssertEqual(single?.favoriteSummary?.count, 1)
        XCTAssertEqual(single?.favoriteSummary?.lastMinimumMgdl, 70)
        XCTAssertEqual(single?.favoriteSummary?.lastMaximumMgdl, 180)
        XCTAssertEqual(single?.favoriteSummary?.mealsBelowRange, 0)
        XCTAssertEqual(single?.favoriteSummary?.mealsAboveRange, 0)
        let combined = try await MealCourseHistory.load(mealUUID: latest, coreDataManager: f.core,
            favoriteID: favorite, previousMealIDs: [older, older, latest], store: f.store,
            now: f.minute(1740), log: f.log, defaults: f.defaults)
        let summary = try XCTUnwrap(combined?.favoriteSummary)
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.mealsBelowRange, 1)
        XCTAssertEqual(summary.mealsAboveRange, 1)
        XCTAssertEqual(summary.lastMinimumMgdl, 70)
        XCTAssertEqual(summary.lastMaximumMgdl, 180)
        let reminder = try await f.load(1740)
        XCTAssertNil(reminder?.favoriteSummary)
    }

    func testReminderOnlyShowsActuallyCommittedTreatmentsAcrossBothSnackPathsAndReopening() async throws {
        for snackHasBolus in [false, true] {
            let f = Fixture()
            defer { f.cleanup() }
            try f.pizza()
            f.row(.Carbs, 15, at: f.minute(45))
            if snackHasBolus { f.row(.Insulin, 1.5, at: f.minute(45)) }
            f.row(.Carbs, 19, at: f.minute(60)).plannedMealStateRaw = TreatmentMealState.planned.rawValue
            f.row(.Carbs, 8, at: f.minute(50)).treatmentdeleted = true
            f.row(.Insulin, 3, at: f.minute(91))
            f.reading(100, minute: 0); f.reading(110, minute: 90); f.reading(140, minute: 91)
            XCTAssertTrue(f.core.saveChangesSynchronously())
            // An uncommitted dose proposal/draft cannot appear in the read-only view.
            f.row(.Insulin, 3.5, at: f.minute(45))
            for _ in 0..<2 {
                let value = try await f.load()
                let course = try XCTUnwrap(value)
                XCTAssertEqual(course.mealDate, f.mealDate)
                XCTAssertEqual(course.startDate, f.mealDate)
                XCTAssertEqual(course.endDate, f.minute(90))
                XCTAssertEqual(course.events.filter { $0.kind == .meal }.map(\.amount), [60])
                XCTAssertEqual(course.events.filter { $0.kind == .carbohydrates }.map(\.amount), [15])
                XCTAssertEqual(course.events.filter { $0.kind == .insulin }.map(\.amount), snackHasBolus ? [4, 1.5] : [4])
                XCTAssertEqual(course.glucoseSegments.flatMap { $0 }.map(\.date), [f.mealDate, f.minute(90)])
                XCTAssertTrue(course.hasGlucoseGaps)
                XCTAssertTrue(course.forecast.isEmpty)
            }
            XCTAssertTrue(f.core.mainManagedObjectContext.hasChanges)
        }
    }

    func testLinkedPrebolusKeepsItsActualTimeWithoutAddingEarlierUnrelatedInsulin() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        try f.pizza(prebolus: -10)
        f.row(.Insulin, 5, at: f.minute(-5))
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let loaded = try await f.load()
        let course = try XCTUnwrap(loaded)
        XCTAssertEqual(course.startDate, f.minute(-10))
        XCTAssertEqual(course.events.filter { $0.kind == .insulin }.map(\.date), [f.minute(-10)])
        XCTAssertEqual(course.events.filter { $0.kind == .meal }.map(\.date), [f.mealDate])
    }

    func testMissingMealAndInvalidOrDeletedMealDoNotResolve() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        var result = try await f.load()
        XCTAssertNil(result)
        let meal = f.row(.Carbs, 30, at: f.mealDate, id: f.mealID)
        for state in [TreatmentMealState.cancelled.rawValue, TreatmentMealState.planned.rawValue, "unknown"] {
            meal.plannedMealStateRaw = state
            XCTAssertTrue(f.core.saveChangesSynchronously())
            result = try await f.load()
            XCTAssertNil(result)
        }
        meal.plannedMealStateRaw = nil
        meal.treatmentdeleted = true
        XCTAssertTrue(f.core.saveChangesSynchronously())
        result = try await f.load()
        XCTAssertNil(result)
    }

    func testLinesBreakAtConflictsMissingReadingsAndSensorChanges() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        try f.pizza()
        let other = Sensor(startDate: f.minute(18), nsManagedObjectContext: f.core.mainManagedObjectContext)
        f.reading(100, minute: 0); f.reading(100, minute: 0)
        f.reading(102, minute: 5); f.reading(110, minute: 5) // contradictory
        f.reading(105, minute: 6); f.reading(107, minute: 17)
        f.reading(109, minute: 18, sensor: other)
        f.reading(110, minute: 23, sensor: other)
        f.reading(130, minute: 24, sensor: other).isSuppressedByFiveMinuteCadence = true
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let value = try await f.load()
        let course = try XCTUnwrap(value)
        XCTAssertEqual(course.glucoseSegments.map { $0.map(\.glucoseMgdl) }, [[100], [105], [107], [109, 110]])
        XCTAssertTrue(course.hasGlucoseGaps)
    }

    func testLegacyPairedMealRequiresUniqueActualAndLoggedEvidenceIncludingDeletedRows() async throws {
        for failure in ["none", "tombstone", "twoLoggedMeals", "laterEdit", "missingKnowledge", "missingBolus",
                        "laterComputation", "otherSensor", "modernLog"] {
            let f = Fixture()
            defer { f.cleanup() }
            try f.pizza()
            f.reading(120, minute: 1)
            if failure == "tombstone" {
                // Even a never-displayed competing dose with this precise old timestamp is ambiguous.
                f.row(.Insulin, 4, at: f.mealDate).treatmentdeleted = true
            }
            if failure == "laterEdit" || failure == "missingKnowledge" || failure == "missingBolus" {
                let accessor = TreatmentEntryAccessor(coreDataManager: f.core)
                let bolus = try XCTUnwrap(accessor.getTreatments(localUUIDs: [f.bolusID]).first)
                if failure == "laterEdit" { bolus.modifiedAt = f.minute(30) }
                if failure == "missingKnowledge" { bolus.modifiedAt = nil }
                if failure == "missingBolus" { bolus.treatmentdeleted = true }
            }
            XCTAssertTrue(f.core.saveChangesSynchronously())
            let snapshot = try f.snapshot(mealUUID: nil, sensorID: failure == "otherSensor" ? "obsolete" : f.sensor.id,
                computedMinute: failure == "laterComputation" ? 45 : 1, duplicateMeal: failure == "twoLoggedMeals",
                build: failure == "modernLog" ? "4378" : "4377")
            XCTAssertNil(snapshot.mealCourseInputIndices)
            f.log.enqueue(snapshot); f.log.waitUntilIdle()
            let result = try await f.load()
            let course = try XCTUnwrap(result)
            XCTAssertEqual(course.forecast.isEmpty, failure != "none", failure)
            XCTAssertEqual(course.events.filter { $0.kind == .meal }.count, 1, failure)
        }
    }

    func testFavoriteTimingUsesOriginalWindowAndTreatmentStartDate() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let favorite = UUID()
        try f.pizza(favoriteID: favorite)
        let rise = PenBolusCalculator.mgdlPerMmol
        let saved = try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id, savedRisePerMinute: rise / 30)
        f.log.enqueue(saved); f.log.waitUntilIdle()
        for minute in stride(from: 1, through: 126, by: 5) {
            f.reading(120 + rise * Double(minute - 1) / 60, minute: minute)
        }
        f.row(.Carbs, 15, at: f.minute(122)) // After the original two-hour curve.
        XCTAssertTrue(f.core.saveChangesSynchronously())
        let value = try await f.load(300, favoriteID: favorite, period: .since(f.mealDate))
        let summary = try XCTUnwrap(value?.timingSummary)
        XCTAssertEqual(summary.reviewed, 1)
        XCTAssertEqual(summary.pairedMinutes.count, 1)
        XCTAssertEqual(summary.medianMinutesEarly, 30)
        let laterStart = try await f.load(300, favoriteID: favorite, period: .since(f.minute(1)))
        XCTAssertEqual(laterStart?.timingSummary?.reviewed, 0)
        let original = try await f.load(300, favoriteID: favorite)
        XCTAssertNil(original?.timingSummary)
        XCTAssertEqual(original?.forecast, value?.forecast)
        let reminder = try await f.load(300, period: .all)
        XCTAssertNil(reminder?.timingSummary)
    }

    func testFavoriteTimingIncludesOlderDocumentedPairsWhenLatestHasNoForecast() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let favorite = UUID()
        try f.pizza(favoriteID: favorite)
        let rise = PenBolusCalculator.mgdlPerMmol
        let saved = try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id, savedRisePerMinute: rise / 30)
        f.log.enqueue(saved); f.log.waitUntilIdle()
        for minute in stride(from: 1, through: 126, by: 5) {
            f.reading(120 + rise * Double(minute - 1) / 30, minute: minute)
        }
        let id = UUID().uuidString
        let meal = f.row(.Carbs, 60, at: f.minute(1440), id: id)
        meal.mealKindRaw = TreatmentMealKind.slow.rawValue
        meal.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        try f.store.stage(.init(mealUUID: id, bolusUUID: nil, loggedAt: meal.date,
            plannedAt: nil, grams: 60, pizzaSettings: nil, mealKind: .slow, favoriteID: favorite))
        XCTAssertTrue(f.core.saveChangesSynchronously())
        func load(_ period: MealCourseHistory.ComparisonPeriod) async throws -> MealCourseHistory.TimingSummary? {
            try await MealCourseHistory.load(mealUUID: id, coreDataManager: f.core, favoriteID: favorite,
                previousMealIDs: [f.mealID, f.mealID, id], comparisonPeriod: period, store: f.store,
                now: f.minute(1450), log: f.log, defaults: f.defaults)?.timingSummary
        }
        let all = try await load(.all)
        XCTAssertEqual(all?.reviewed, 2)
        XCTAssertEqual(all?.pairedMinutes.count, 1)
        XCTAssertEqual(all?.missing, 1)
        XCTAssertEqual(all?.medianMinutesEarly, 0)
        let newer = try await load(.since(f.minute(10)))
        XCTAssertEqual(newer?.reviewed, 1)
        XCTAssertEqual(newer?.pairedMinutes.count, 0)
    }

    func testFavoriteTimingSeparatesUnpairedRisesGapsAndLaterTreatments() async throws {
        let rise = PenBolusCalculator.mgdlPerMmol
        for condition in ["food", "insulin", "gap", "missingForecast", "forecastOnly", "sensorOnly", "neither", "late"] {
            let f = Fixture()
            defer { f.cleanup() }
            let favorite = UUID()
            try f.pizza(favoriteID: favorite)
            if condition != "missingForecast" {
                let slope = ["neither", "sensorOnly"].contains(condition) ? 0 : rise / 60
                let saved = try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id, savedRisePerMinute: slope)
                f.log.enqueue(saved); f.log.waitUntilIdle()
            }
            for minute in stride(from: 1, through: 126, by: 5) where !(condition == "gap" && minute == 46) {
                let slope = ["neither", "forecastOnly"].contains(condition) ? 0 : rise / 30
                f.reading(120 + slope * Double(minute - 1), minute: minute)
            }
            if condition == "food" { f.row(.Carbs, 12, at: f.minute(45)) }
            if condition == "insulin" { f.row(.Insulin, 1, at: f.minute(45)) }
            XCTAssertTrue(f.core.saveChangesSynchronously())
            let value = try await f.load(180, favoriteID: favorite, period: .all)
            let summary = try XCTUnwrap(value?.timingSummary)
            XCTAssertEqual(summary.reviewed, 1, condition)
            XCTAssertEqual(summary.laterTreatment, ["food", "insulin"].contains(condition) ? 1 : 0, condition)
            XCTAssertEqual(summary.missing, ["gap", "missingForecast"].contains(condition) ? 1 : 0, condition)
            XCTAssertEqual(summary.forecastOnly, condition == "forecastOnly" ? 1 : 0, condition)
            XCTAssertEqual(summary.sensorOnly, condition == "sensorOnly" ? 1 : 0, condition)
            XCTAssertEqual(summary.neither, condition == "neither" ? 1 : 0, condition)
            XCTAssertEqual(summary.medianMinutesEarly, condition == "late" ? -30 : nil, condition)
        }
    }

    func testOnlySavedContemporaneousRegisteredEngineCurveMatchesIdentitiesAndActualSensor() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        try f.pizza()
        f.reading(120, minute: 1)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        for wrong in [
            try f.snapshot(mealUUID: nil, sensorID: f.sensor.id),
            try f.snapshot(mealUUID: UUID().uuidString, sensorID: f.sensor.id),
            try f.snapshot(mealUUID: f.mealID, sensorID: "different_sensor"),
            try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id, computedMinute: 45),
            try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id, additionalSnack: true)
        ] {
            // Different directories avoid the real logger's first-forecast-per-reference dedup.
            let logger = GlucoseForecastLog(directory: f.root.appendingPathComponent(UUID().uuidString),
                clock: { f.mealDate })
            logger.enqueue(wrong); logger.waitUntilIdle()
            let value = try await MealCourseHistory.load(mealUUID: f.mealID, coreDataManager: f.core,
                store: f.store, now: f.minute(90), log: logger, defaults: f.defaults)
            XCTAssertTrue(try XCTUnwrap(value).forecast.isEmpty)
        }
        let expected = try f.snapshot(mealUUID: f.mealID, sensorID: f.sensor.id)
        f.log.enqueue(expected); f.log.waitUntilIdle()
        var value = try await f.load()
        let course = try XCTUnwrap(value)
        XCTAssertEqual(course.forecast.first?.date, f.minute(1))
        XCTAssertEqual(course.forecast.last?.date, f.minute(86))
        XCTAssertEqual(course.forecast.map(\.glucoseMgdl), Array(expected.points.prefix(18)).map(\.glucoseMgdl))
        let finished = try await f.load(180)
        XCTAssertEqual(try XCTUnwrap(finished).forecast.last?.date, f.minute(121))
        XCTAssertEqual(finished?.endDate, f.minute(121))
        let meal = try XCTUnwrap(TreatmentEntryAccessor(coreDataManager: f.core).getTreatments(localUUIDs: [f.mealID]).first)
        meal.value = 61
        meal.modifiedAt = f.minute(30)
        XCTAssertTrue(f.core.saveChangesSynchronously())
        value = try await f.load()
        XCTAssertTrue(try XCTUnwrap(value).forecast.isEmpty)
    }
}

extension MealCourseHistoryTests {
    @MainActor func testRenderRecordedMealCourseInBothGlucoseUnits() throws {
        let start = Date(timeIntervalSince1970: 1_796_144_400)
        func t(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes) * 60) }
        let history = MealCourseHistory(mealDate: start, startDate: start, endDate: t(90), events: [
            .init(id: "meal", date: start, amount: 60, kind: .meal),
            .init(id: "first", date: start, amount: 3, kind: .insulin),
            .init(id: "snack", date: t(45), amount: 15, kind: .carbohydrates),
            .init(id: "bolus", date: t(45), amount: 1, kind: .insulin)
        ], glucoseSegments: [[0, 5, 10, 15, 20], Array(stride(from: 40, through: 90, by: 5))].map { minutes in
            minutes.map { .init(date: t($0), glucoseMgdl: 110 + Double($0) * 0.6) }
        }, forecast: Array(stride(from: 0, through: 60, by: 5)).map {
            .init(date: t($0), glucoseMgdl: 110 + Double($0) * 0.4)
        })
        let existing = MealCourseHistoryChart(title: "", history: history, usesMgdl: false)
        XCTAssertEqual(existing.timeTicks, [start, t(90)])
        try renderCharts(history, slowFavorite: false)
    }

    func testElapsedAxisStartsAtMealAndOnlyLabelsElapsedTime() {
        let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
        func t(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes) * 60) }
        for (minutes, expected, lastLabel) in [(0, [0], "Måltid"), (14, [0, 14], "+14 min"),
                                               (90, [0, 90], "+1 t 30 min"), (120, [0, 120], "+2 t"),
                                               (215, [0, 120, 215], "+3 t 35 min"), (300, [0, 120, 300], "+5 t")] {
            let history = MealCourseHistory(mealDate: start, startDate: t(-10), endDate: t(minutes),
                                            events: [], glucoseSegments: [], forecast: [], showsElapsedTime: true)
            let chart = MealCourseHistoryChart(title: "", history: history, usesMgdl: false)
            XCTAssertEqual(chart.timeTicks, expected.map(t))
            XCTAssertEqual(chart.elapsedLabel(at: t(minutes)), lastLabel)
        }
    }

    func testRenderFiveHourFavoriteWithMealTimeGroupsAndActualRecordedEvents() throws {
        let start = Date(timeIntervalSince1970: 1_796_144_400)
        func t(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes) * 60) }
        let history = MealCourseHistory(mealDate: start, startDate: t(-10), endDate: t(300), events: [
            .init(id: "prebolus", date: t(-10), amount: 3, kind: .insulin),
            .init(id: "meal", date: start, amount: 60, kind: .meal),
            .init(id: "snack", date: t(45), amount: 15, kind: .carbohydrates),
            .init(id: "dose", date: t(45).addingTimeInterval(12), amount: 1, kind: .insulin)
        ], glucoseSegments: [Array(stride(from: -10, through: 100, by: 5)),
                             Array(stride(from: 125, through: 300, by: 5))].map { minutes in
            minutes.map { minute in
                let lateRise = Double(min(90, max(0, minute - 150))) * 0.6
                return .init(date: t(minute), glucoseMgdl: 115 + lateRise)
            }
        }, forecast: Array(stride(from: 0, through: 120, by: 5)).map { minute in
            .init(date: t(minute), glucoseMgdl: 115 + Double(minute) * 0.11)
        }, showsElapsedTime: true)
        let chart = MealCourseHistoryChart(title: "", history: history, usesMgdl: false)
        XCTAssertEqual(chart.eventGroups.map(\.key), [t(-10), start, t(45)])
        XCTAssertEqual(chart.eventGroups.map { $0.value.map(\.id) }, [["prebolus"], ["meal"], ["snack", "dose"]])
        try renderCharts(history, slowFavorite: true)
    }

    private func renderCharts(_ history: MealCourseHistory, slowFavorite: Bool) throws {
        for (width, large) in [(360.0, false), (320.0, true)] {
            let chart = MealCourseHistoryChart(title: (slowFavorite || large) ? "Hvordan gik det sidst?" : "Siden måltidet",
                                              history: history, usesMgdl: large)
                .padding().frame(width: width).background(Color(.systemBackground))
                .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, large ? .accessibility2 : .large)
                .environment(\.locale, Locale(identifier: "da_DK"))
                .environment(\.timeZone, TimeZone(identifier: "Europe/Copenhagen")!)
            let renderer = ImageRenderer(content: chart)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertGreaterThan(image.size.height, 180)
            let attachment = XCTAttachment(image: image)
            if history.favoriteSummary != nil {
                attachment.name = large ? "Måltidshukommelse-stor-tekst" : "Måltidshukommelse-normal-tekst"
            } else if slowFavorite {
                attachment.name = large ? "Fem-timer-stor-tekst" : "Fem-timer-normal-tekst"
            } else {
                attachment.name = large ? "Favorit-stor-tekst" : "Pizzapaamindelse-syntetisk"
            }
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
