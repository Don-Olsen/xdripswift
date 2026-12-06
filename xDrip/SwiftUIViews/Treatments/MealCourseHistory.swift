import CoreData
import Foundation

/// A read-only view of the committed meal, recorded treatment events and measured glucose.
struct MealCourseHistory: Sendable {
    enum Kind: Sendable { case meal, carbohydrates, insulin }
    struct Event: Identifiable, Sendable {
        let id: String
        let date: Date
        let amount: Double
        let kind: Kind
    }
    typealias Point = GlucoseForecastPoint

    let mealDate: Date
    let startDate: Date
    let endDate: Date
    let events: [Event]
    let glucoseSegments: [[Point]]
    let forecast: [Point]
    var showsElapsedTime = false
    struct FavoriteSummary: Sendable {
        let count: Int
        let medianPeakMinutes: Int
    }
    var favoriteSummary: FavoriteSummary? = nil

    var hasGlucoseGaps: Bool {
        guard glucoseSegments.count == 1, let first = glucoseSegments.first?.first,
              let last = glucoseSegments.first?.last else { return true }
        let gap = GlucoseForecastEngine.configuration.maximumHistoryGapSeconds
        return first.date.timeIntervalSince(startDate) > gap || endDate.timeIntervalSince(last.date) > gap
    }

    /// The store and the log stay independent. A missing prediction cannot hide the meal.
    @MainActor static func load(mealUUID: String, coreDataManager: CoreDataManager,
                                favoriteID: UUID? = nil, previousMealIDs: [String] = [],
                                store: MealPlanMetadataStore? = nil, now: Date = .now,
                                log: GlucoseForecastLog = .shared,
                                defaults: UserDefaults = .standard) async throws -> Self? {
        guard UUID(uuidString: mealUUID) != nil else { return nil }
        let store = store ?? .shared
        let metadata = try store.metadata(for: mealUUID)
        if let favoriteID, favoriteID != metadata?.favoriteID { return nil }
        // A stale index or missing older plan must never hide the latest meal.
        let previous = Set(previousMealIDs.prefix(9)).subtracting([mealUUID]).compactMap { id -> MealPlanMetadata? in
            guard let favoriteID, let plan = try? store.metadata(for: id), plan.favoriteID == favoriteID else { return nil }
            return plan
        }
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
              !coordinator.persistentStores.isEmpty,
              !TreatmentSourceCutover.hasInvalidStoredValue(defaults: defaults),
              !defaults.bool(forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey) else {
            throw MealPlanMetadataStore.StoreError.unreadable
        }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.undoManager = nil
        let policy = defaults.dataFlowPolicy
        let cutover = TreatmentSourceCutover.current(defaults: defaults)
        let importer = HealthKitTherapyImportManager.shared
        let insulinSource = importer.selectedSource(.insulin)?.bundleIdentifier
        let carbsSource = importer.selectedSource(.carbohydrates)?.bundleIdentifier
        let insulinEnabled = importer.isEnabled(.insulin)
        let carbsEnabled = importer.isEnabled(.carbohydrates)

        let read: CourseRead? = try await context.perform {
            if coordinator.persistentStores.allSatisfy({ $0.type == NSSQLiteStoreType }) {
                try context.setQueryGenerationFrom(.current)
            }
            let anchorRequest = TreatmentEntry.fetchRequest()
            anchorRequest.predicate = NSPredicate(format: "localTreatmentUUID IN %@", [mealUUID] + previous.map(\.mealUUID))
            let anchors = Dictionary(grouping: try context.fetch(anchorRequest), by: { $0.localTreatmentUUID ?? "" })

            func course(_ id: String, _ metadata: MealPlanMetadata?) throws -> CourseRead? {
                guard let matches = anchors[id], matches.count == 1, let meal = matches.first, meal.isConfirmedMeal,
                      !meal.treatmentdeleted, meal.value.isFinite, meal.value > 0, meal.date <= now else { return nil }
                let mealDate = meal.date
                let isFavorite = favoriteID != nil
                let usualEnd = max(mealDate.addingTimeInterval(120 * 60), metadata?.pizzaReminderAt ?? mealDate)
                // Only measured history extends. The saved forecast retains its original horizon.
                let ordinaryEnd = min(now, isFavorite ? mealDate.addingTimeInterval(5 * 3600) : usualEnd)
                // Allow the whole saved two-hour curve if its first CGM was just after eating.
                let end = min(now, max(ordinaryEnd, mealDate.addingTimeInterval(120 * 60 + GlucoseForecastEngine.maximumGlucoseAge)))
                // A linked prebolus can precede the confirmed eating time, e.g. for planned meals.
                let request = TreatmentEntry.fetchRequest()
                // Include both sides of the JSON journal's millisecond precision for the
                // ambiguity check. Earlier, unrelated rows never become chart events.
                var scope = [NSPredicate(format: "date >= %@ AND date <= %@",
                                         mealDate.addingTimeInterval(-0.002) as NSDate, end as NSDate)]
                if let linkedID = metadata?.bolusUUID {
                    scope.append(NSPredicate(format: "localTreatmentUUID == %@ AND treatmentType == %d AND date <= %@",
                                             linkedID, TreatmentType.Insulin.rawValue, end as NSDate))
                }
                request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                    NSCompoundPredicate(orPredicateWithSubpredicates: scope),
                    NSPredicate(format: "treatmentType IN %@", [TreatmentType.Carbs.rawValue, TreatmentType.Insulin.rawValue])
                ])
                let rawRows = try context.fetch(request)
                let legacyDate = Self.legacyPairedMealDate(meal: meal, metadata: metadata, rows: rawRows)
                let events = TherapyMetricsManager.eligibleTreatments(rawRows, policy: policy,
                    insulinSource: insulinSource, carbsSource: carbsSource, insulinEnabled: insulinEnabled,
                    carbsEnabled: carbsEnabled, cutover: cutover)
                    .filter { $0.value.isFinite && $0.value > 0 &&
                        ($0.date >= mealDate || (metadata?.bolusUUID != nil && $0.localTreatmentUUID == metadata?.bolusUUID)) }
                    .map { row in
                        Event(id: row.localTreatmentUUID ?? row.objectID.uriRepresentation().absoluteString,
                              date: row.date, amount: row.value, kind: row.objectID == meal.objectID ? .meal :
                                (row.treatmentType == .Insulin ? .insulin : .carbohydrates))
                    }.sorted {
                        if $0.date != $1.date { return $0.date < $1.date }
                        if ($0.kind == .meal) != ($1.kind == .meal) { return $0.kind == .meal }
                        return $0.id < $1.id
                    }
                guard events.contains(where: { $0.kind == .meal }),
                      Set(events.map(\.id)).count == events.count else { return nil }
                let start = min(mealDate, events.first?.date ?? mealDate)
                let readings = BgReading.fetchRequest()
                readings.predicate = NSPredicate(format: "timeStamp >= %@ AND timeStamp <= %@ AND isSuppressedByFiveMinuteCadence == NO",
                                                 start as NSDate, end as NSDate)
                readings.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true)]
                readings.relationshipKeyPathsForPrefetching = ["sensor"]
                let segments = Self.measuredSegments(try context.fetch(readings))
                return CourseRead(start: start, end: ordinaryEnd, mealDate: mealDate, grams: meal.value,
                    duration: meal.effectiveCarbohydrateDurationMinutes, revisedAt: meal.knownAtForCurrentRevision,
                    mealKind: meal.mealKind, expectsBolus: metadata?.bolusUUID != nil, legacyDate: legacyDate,
                    linked: events.first { $0.id == metadata?.bolusUUID && $0.kind == .insulin },
                    events: events, segments: segments)
            }
            guard var current = try course(mealUUID, metadata) else { return nil }
            if !previous.isEmpty, let reference = current.observation {
                var peaks = [reference.peakMinutes]
                for plan in previous {
                    try Task.checkCancellation()
                    guard let old = try? course(plan.mealUUID, plan), old.mealDate < current.mealDate,
                          old.grams == current.grams, old.mealKind == current.mealKind, old.duration == current.duration,
                          let observed = old.observation, observed.isComparable(to: reference) else { continue }
                    peaks.append(observed.peakMinutes)
                }
                if peaks.count >= 2 {
                    peaks.sort()
                    let median = (peaks[(peaks.count - 1) / 2] + peaks[peaks.count / 2]) / 2
                    current.summary = FavoriteSummary(count: peaks.count, medianPeakMinutes: Int(median.rounded()))
                }
            }
            return current
        }
        guard let read else { return nil }
        try Task.checkCancellation()
        // The first valid CGM after logging can arrive several minutes after the meal.
        let latest = min(read.end, read.mealDate.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge))
        let legacyAnchors = read.legacyDate == nil ? [] : read.segments.flatMap { segment in
            segment.filter { $0.date >= read.mealDate && $0.date <= latest }.map(\.date)
        }
        let snapshot = await log.mealCourseSnapshot(uuid: mealUUID, from: read.mealDate, through: latest,
                                                   legacyAnchors: legacyAnchors) {
            read.matches($0, mealUUID: mealUUID, latest: latest)
        }
        try Task.checkCancellation()
        var end = read.end
        var forecast = [Point]()
        if let snapshot, let reference = snapshot.referenceDate {
            end = min(now, max(end, reference.addingTimeInterval(Double(snapshot.horizonMinutes) * 60)))
            forecast = snapshot.points.compactMap {
                let date = reference.addingTimeInterval(Double($0.offsetMinutes) * 60)
                return date <= end ? Point(date: date, glucoseMgdl: $0.glucoseMgdl) : nil
            }
        }
        let segments = read.segments.map { segment in
            segment.prefix(while: { $0.date <= end }).map { Point(date: $0.date, glucoseMgdl: $0.glucoseMgdl) }
        }.filter { !$0.isEmpty }
        return Self(mealDate: read.mealDate, startDate: read.start, endDate: end,
                    events: read.events.filter { $0.date <= end }, glucoseSegments: segments,
                    forecast: forecast, showsElapsedTime: favoriteID != nil, favoriteSummary: read.summary)
    }

    /// Legacy snapshots lack treatment IDs. Only the original, unedited, simultaneous
    /// calculator pair has corroborating identities and knowledge times on the phone.
    /// Include nonselected and soft-deleted rows in uniqueness checks, before dedup.
    private static func legacyPairedMealDate(meal: TreatmentEntry, metadata: MealPlanMetadata?,
                                             rows: [TreatmentEntry]) -> Date? {
        guard let metadata, let bolusID = metadata.bolusUUID, UUID(uuidString: bolusID) != nil,
              metadata.loggedAt == meal.date, metadata.plannedAt == nil,
              metadata.lastStoredMealDate == meal.date, metadata.lastStoredMealGrams == meal.value,
              meal.isAppLocalTreatment, meal.createdAt == meal.date, meal.modifiedAt == meal.date,
              meal.plannedMealStateRaw == TreatmentMealState.confirmed.rawValue else { return nil }
        let stamp = GlucoseForecastLogSnapshot.isoDate(meal.date)
        let sameInstant = rows.filter { abs($0.date.timeIntervalSince(meal.date)) < 0.002 &&
            GlucoseForecastLogSnapshot.isoDate($0.date) == stamp }
        guard sameInstant.count == 2, let bolus = sameInstant.first(where: { $0.localTreatmentUUID == bolusID }),
              bolus.treatmentType == .Insulin, !bolus.treatmentdeleted, bolus.isAppLocalTreatment,
              bolus.date == meal.date, bolus.createdAt == meal.date, bolus.modifiedAt == meal.date,
              bolus.value.isFinite, bolus.value > 0 else { return nil }
        return GlucoseForecastLogSnapshot.parseDate(stamp)
    }

    private struct Observation {
        let baseline: Double
        let dose: Double?
        let bolusOffset: TimeInterval?
        let peakMinutes: Double

        func isComparable(to other: Self) -> Bool {
            guard abs(baseline - other.baseline) <= PenBolusCalculator.mgdlPerMmol, dose == other.dose else { return false }
            switch (bolusOffset, other.bolusOffset) {
            case (nil, nil): return true
            case let (a?, b?): return abs(a - b) <= 15 * 60
            default: return false
            }
        }
    }

    private struct CourseRead: Sendable {
        let start: Date
        let end: Date
        let mealDate: Date
        let grams: Double
        let duration: Double
        let revisedAt: Date?
        let mealKind: TreatmentMealKind
        let expectsBolus: Bool
        let legacyDate: Date?
        let linked: Event?
        let events: [Event]
        let segments: [[GlucoseForecastSample]]

        var summary: FavoriteSummary? = nil

        /// Descriptive history only. Keep an incomplete or mixed meal on the chart, out of the median.
        var observation: Observation? {
            let gap = GlucoseForecastEngine.configuration.maximumHistoryGapSeconds
            guard end.timeIntervalSince(mealDate) >= 5 * 3600, expectsBolus == (linked != nil),
                  events.allSatisfy({ $0.kind == .meal || $0.id == linked?.id }),
                  let line = segments.first(where: { ($0.last?.date ?? .distantPast) >= mealDate }),
                  let first = line.first(where: { $0.date >= mealDate }), first.date.timeIntervalSince(mealDate) <= gap,
                  let last = line.last, end.timeIntervalSince(last.date) <= gap,
                  let peak = line.lazy.filter({ $0.date >= mealDate }).max(by: { $0.glucoseMgdl < $1.glucoseMgdl })
            else { return nil }
            return Observation(baseline: first.glucoseMgdl, dose: linked?.amount,
                bolusOffset: linked?.date.timeIntervalSince(mealDate),
                peakMinutes: peak.date.timeIntervalSince(mealDate) / 60)
        }

        func matches(_ s: GlucoseForecastLogSnapshot, mealUUID: String, latest: Date) -> Bool {
            // JSONL uses millisecond UTC timestamps. Only a genuinely contemporaneous,
            // recorded engine curve can qualify, including on an edited/backdated meal.
            let epsilon = 0.001
            guard s.recordType == .forecast || s.recordType == .presentation, s.reason == nil,
                  [60, 120].contains(s.horizonMinutes), let reference = s.referenceDate,
                  let sensor = s.sensorIdentity, s.sourceIdentity == "sensor:" + sensor,
                  reference.timeIntervalSince(mealDate) >= -epsilon, reference <= latest,
                  s.computedAt >= reference, s.computedAt <= latest,
                  revisedAt.map({ $0.timeIntervalSince(s.computedAt) <= epsilon }) ?? true,
                  let inputs = s.inputs, inputs.calculationDate >= reference, inputs.calculationDate <= s.computedAt,
                  !inputs.treatments.contains(where: { $0.date.timeIntervalSince(mealDate) > epsilon }),
                  segments.contains(where: { $0.contains { abs($0.date.timeIntervalSince(reference)) < epsilon &&
                      $0.sensorID == sensor && $0.glucoseMgdl == s.referenceGlucoseMgdl } }),
                  s.points.count == s.horizonMinutes / 5 + 1,
                  s.points.enumerated().allSatisfy({ $1.offsetMinutes == $0 * 5 && $1.glucoseMgdl.isFinite &&
                      (20...600).contains($1.glucoseMgdl) }),
                  s.points.first?.glucoseMgdl == s.referenceGlucoseMgdl else { return false }
            if s.mealCourseInputIndices == nil {
                guard let legacyDate, let build = Int(s.appBuild), (1...4377).contains(build),
                      let linked, reference >= legacyDate,
                      segments.contains(where: { $0.contains { abs($0.date.timeIntervalSince(reference)) < epsilon &&
                          $0.sensorID == sensor && $0.glucoseMgdl == s.referenceGlucoseMgdl &&
                          GlucoseForecastLogSnapshot.isoDate($0.date) == GlucoseForecastLogSnapshot.isoDate(reference) } })
                else { return false }
                let pair = inputs.treatments.filter { $0.date == legacyDate }
                return pair.count == 2 && pair.contains { $0.kind == "carbohydrate" && $0.unit == "g" &&
                    $0.amount == grams && $0.carbohydrateDurationMinutes == duration } &&
                    pair.contains { $0.kind == "bolus" && $0.unit == "U" && $0.amount == linked.amount }
            }
            guard let index = s.mealCourseInputIndices?[mealUUID], inputs.treatments.indices.contains(index)
            else { return false }
            let food = inputs.treatments[index]
            guard food.kind == "carbohydrate", food.unit == "g", food.amount == grams,
                  abs(food.date.timeIntervalSince(mealDate)) < epsilon,
                  food.carbohydrateDurationMinutes == duration else { return false }
            if let linked, linked.date <= reference {
                guard let index = s.mealCourseInputIndices?[linked.id], inputs.treatments.indices.contains(index)
                else { return false }
                let dose = inputs.treatments[index]
                guard dose.kind == "bolus", dose.unit == "U", dose.amount == linked.amount,
                      abs(dose.date.timeIntervalSince(linked.date)) < epsilon else { return false }
            }
            return true
        }
    }

    /// A conflicting duplicate, an unusable reading, a new sensor or a CGM gap
    /// ends the line. Identical copies at the same timestamp are a single point.
    private static func measuredSegments(_ rows: [BgReading]) -> [[GlucoseForecastSample]] {
        var segments = [[GlucoseForecastSample]]()
        var line = [GlucoseForecastSample]()
        let byDate = Dictionary(grouping: rows, by: \.timeStamp)
        for date in byDate.keys.sorted() {
            guard let group = byDate[date], let first = group.first, let sensor = first.sensor?.id,
                  !sensor.isEmpty, (20...600).contains(first.finalValue),
                  group.allSatisfy({ $0.isValidForDownstream && $0.sensor?.id == sensor &&
                                     $0.finalValue == first.finalValue }) else {
                if !line.isEmpty { segments.append(line); line = [] }
                continue
            }
            if let previous = line.last, previous.sensorID != sensor ||
                date.timeIntervalSince(previous.date) > GlucoseForecastEngine.configuration.maximumHistoryGapSeconds {
                segments.append(line); line = []
            }
            line.append(.init(date: date, glucoseMgdl: first.finalValue, sensorID: sensor))
        }
        if !line.isEmpty { segments.append(line) }
        return segments
    }
}
