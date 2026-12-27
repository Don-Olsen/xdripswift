
import Foundation
import CoreData
import os

/// Insertion cadence and historical routing must not change calibration context.
enum GlucoseReadingInsertionPolicy {
    enum Disposition: Equatable { case skip, live, historical }

    static func disposition(measuredAt: Date, latestStoredAt: Date, isNewestInBatch: Bool,
                            historicalOnly: Bool, hasSameSlot: Bool) -> Disposition {
        if historicalOnly { return .historical } // exact persistent-ID collision is checked separately
        if measuredAt <= latestStoredAt {
            return hasSameSlot ? .skip : .historical
        }
        if !hasSameSlot || measuredAt.timeIntervalSince(latestStoredAt) > 290 ||
            (isNewestInBatch && measuredAt.timeIntervalSince(latestStoredAt) > 10) {
            return .live
        }
        return .skip
    }
}

enum LibreWatchStoredReadingPolicy {
    static func priorOutcome(rows: [BgReading], sensorID: String, payloadID: String,
                             measuredAt: Date) -> LibreWatchDeliveryOutcome? {
        if let exact = rows.first(where: { $0.sensor?.id == sensorID && $0.id == payloadID }) {
            return outcome(isValid: exact.isValidForDownstream, calculatedValue: exact.calculatedValue)
        }
        return rows.contains {
            LibreWatchHistoryPolicy.collides(payloadID: nil, measuredAt: measuredAt, sensorID: sensorID,
                existingID: $0.id, existingAt: $0.timeStamp, existingSensorID: $0.sensor?.id,
                existingIsValid: $0.isValidForDownstream)
        } ? .duplicate : nil
    }

    static func outcome(isValid: Bool, calculatedValue: Double) -> LibreWatchDeliveryOutcome {
        if isValid { return .duplicate }
        // Zero can mean calibration is not yet ready. A completed internal error is a
        // permanent rejection, not an endlessly retryable successful storage receipt.
        return calculatedValue == 0 ? .historyNotInserted : .invalidPayload
    }

    static func requiresHistoricalPath(measuredAt: Date, latestStoredAt: Date?) -> Bool {
        latestStoredAt.map { measuredAt <= $0 } ?? false
    }
}

/// Only the detached values used by the phone's existing Watch graph payload.
struct WatchBgReadingSnapshot: Sendable, Equatable {
    let timeStamp: Date
    let finalValue: Double
    let slopeOrdinal: Int
}

class BgReadingsAccessor: ObservableObject {

    // MARK: - Properties

    /// for logging
    private var log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataBgReadings)

    /// CoreDataManager to use
    private let coreDataManager:CoreDataManager

    // MARK: - initializer

    init(coreDataManager:CoreDataManager) {

        self.coreDataManager = coreDataManager

    }

    // MARK: - public functions

    // Both history lookups run on the main context and never change the normal,
    // open bounds used by charts, cursors and live imports. A failed duplicate
    // check must prevent insertion instead of looking like an empty database.
    func watchHistoryCandidates(sensorID: String, payloadID: String, at date: Date) throws -> [BgReading] {
        let tolerance = LibreWatchHistoryPolicy.collisionTolerance
        let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        request.predicate = NSPredicate(format: "sensor.id == %@ AND (id == %@ OR (timeStamp >= %@ AND timeStamp <= %@))",
            sensorID, payloadID, date.addingTimeInterval(-tolerance) as NSDate, date.addingTimeInterval(tolerance) as NSDate)
        return try coreDataManager.mainManagedObjectContext.fetch(request)
    }

    /// Fetch by identity after post-processing. In particular a one-row batch
    /// has its oldest and newest timestamps at the very same instant.
    func savedHistoricalRows(ids: Set<String>, sensorID: String) throws -> [BgReading] {
        guard !ids.isEmpty else { return [] }
        let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        request.predicate = NSPredicate(format: "sensor.id == %@ AND id IN %@", sensorID, Array(ids))
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true)]
        var seen = Set<String>()
        return try coreDataManager.mainManagedObjectContext.fetch(request).filter {
            $0.isValidForDownstream && !$0.isSuppressedByFiveMinuteCadence && seen.insert($0.id).inserted
        }
    }

    func exportSavedHistory(ids: Set<String>, sensorID: String,
                            nightscout: ([BgReading]) -> Void,
                            healthKit: ([BgReading]) -> Void) throws -> [BgReading] {
        let rows = try savedHistoricalRows(ids: ids, sensorID: sensorID)
        guard !rows.isEmpty else { return [] }
        // Each destination applies its own opt-in and cadence. No live cursor or alarm.
        nightscout(rows)
        healthKit(rows)
        return rows
    }

    /// Calibration context is independent of the incoming batch's duplicate window. Fetch
    /// earlier rows for this sensor only, including one-minute rows hidden by display cadence.
    func calibrationHistory(before date: Date, for sensor: Sensor) -> [BgReading] {
        var readings: [BgReading] = []
        coreDataManager.mainManagedObjectContext.performAndWait {
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.predicate = NSPredicate(format: "sensor == %@ AND timeStamp < %@ AND rawData > 0", sensor, date as NSDate)
            request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: false)]
            // Usually the first few rows contain all three valid predecessors. Avoid
            // fetching the sensor's entire history on every live/backfilled reading.
            // Keep pending main-context changes and the original validity/order rules.
            request.fetchLimit = 32
            do {
                let recent = try coreDataManager.mainManagedObjectContext.fetch(request)
                readings = Array(recent.lazy.filter { $0.isValidForDownstream }.prefix(3))
                let hasTimestampTies = Set(recent.map(\.timeStamp)).count != recent.count
                let selectionTouchesBoundary = readings.last?.timeStamp == recent.last?.timeStamp
                if readings.count < 3 || hasTimestampTies || selectionTouchesBoundary {
                    // An invalid prefix (or pending edits/deletions) must not hide older
                    // evidence. Preserve the original fetch's unspecified tie ordering too,
                    // including a possible tie beyond the limited window's final row.
                    request.fetchLimit = 0
                    readings = Array(try coreDataManager.mainManagedObjectContext.fetch(request)
                        .lazy.filter { $0.isValidForDownstream }.prefix(3))
                }
            } catch {
                // Preserve the original all-or-empty failure behavior.
                readings = []
            }
        }
        return readings
    }


    /// - Gives 2 latest readings with calculatedValue != 0, minimum time between the two readings specified by minimumTimeIntervalInMinutes
    ///
    /// - parameters:
    ///     - minimumTimeIntervalInMinutes : minimum time between the two readings in seconds
    /// - returns: 0 1 or 2 readings, minimum time diff between the two readings
    ///     Order by timestamp, descending meaning the reading at index 0 is the youngest
    func get2LatestBgReadings(minimumTimeIntervalInMinutes: Double) -> [BgReading] {

        // assuming there will be at most 1 reading per minute stored, feching minimumTimeIntervalInMinutes readings should be enough, adding 5 to be sure we fetch enough readings
        let readingsToFetch = Int(minimumTimeIntervalInMinutes) + 5

        // to define the fromDate, assume there's one reading every 5 minutes, and multiple with readingsToFetch
        let fromDate = Date(timeIntervalSinceNow: -(Double(readingsToFetch) * 5.0 * 60.0))

        // get latest readings
        let latestReadings = getLatestBgReadings(limit: readingsToFetch, fromDate: fromDate, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)

        return Self.latestPair(in: latestReadings, minimumTimeIntervalInMinutes: minimumTimeIntervalInMinutes)
    }

    private static func latestPair(in readings: [BgReading], minimumTimeIntervalInMinutes: Double) -> [BgReading] {
        guard let latest = readings.first else { return [] }
        let interval = minimumTimeIntervalInMinutes * 60
        guard let previous = readings.dropFirst().first(where: {
            abs($0.timeStamp.timeIntervalSince(latest.timeStamp)) >= interval
        }) else { return [latest] }
        return [latest, previous]
    }

    /// The widget and Live Activity need both a 12-hour graph and Home's delta.
    /// Reuse the raw prefix of this same fetch, never the downsampled graph or a previous update.
    @MainActor func widgetReadings() -> (history: [BgReading], latest: [BgReading]) {
        let minimumMinutes = 4.0
        let limit = Int(minimumMinutes) + 5
        var latest: [BgReading]?
        let history = fetchLatestBgReadings(limit: nil, fromDate: Date(timeIntervalSinceNow: -12 * 3600),
            forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false, includingSuppressed: false,
            prefetchSensor: false) { rows in
                // Match get2LatestBgReadings: the fetch limit applies BEFORE downstream validation.
                // Keep the original limited query for pending edits, sparse data and ambiguous ties,
                // including a tie between the ninth and tenth rows.
                let prefix = rows.prefix(limit + 1)
                guard !self.coreDataManager.mainManagedObjectContext.hasChanges,
                      prefix.count == limit + 1,
                      Set(prefix.map(\.timeStamp)).count == prefix.count,
                      rows[limit - 1].timeStamp > Date(timeIntervalSinceNow: -Double(limit) * 5 * 60) else { return }
                latest = Self.latestPair(in: rows.prefix(limit).filter(\.isValidForDownstream),
                                         minimumTimeIntervalInMinutes: minimumMinutes)
            }
        return (history, latest ?? get2LatestBgReadings(minimumTimeIntervalInMinutes: minimumMinutes))
    }

    /// Gives readings for which calculatedValue != 0, rawdata != 0, matching sensorid if sensorid not nil, with maximumDays old
    ///
    /// - parameters:
    ///     - limit : maximum amount of readings to return, if nil then no limit in amount
    ///     - howOld : maximum age in days, it will calculate exacte (24 hours) * howOld, if nil then no limit in age
    ///     - forSensor : if not nil, then only readings for the given sensor will be returned - if nil, then sensor is ignored
    ///     - if ignoreRawData = true, then value of rawdata will be ignored
    ///     - if ignoreCalculatedValue = true, then value of calculatedValue will be ignored
    /// - returns: an array with readings, can be empty array.
    ///     Order by timestamp, descending meaning the reading at index 0 is the youngest
    func getLatestBgReadings(limit:Int?, howOld:Int?, forSensor sensor:Sensor?, ignoreRawData:Bool, ignoreCalculatedValue:Bool, includingSuppressed: Bool = false) -> [BgReading] {

        // if maximum age specified then create fromdate
        var fromDate:Date?
        if let howOld = howOld, howOld >= 0 {
            fromDate = Date(timeIntervalSinceNow: Double(-howOld * 60 * 60 * 24))
        }

        return getLatestBgReadings(limit: limit, fromDate: fromDate, forSensor: sensor, ignoreRawData: ignoreRawData, ignoreCalculatedValue: ignoreCalculatedValue, includingSuppressed: includingSuppressed)

    }

    /// Gives readings for which calculatedValue != 0, rawdata != 0, matching sensorid if sensorid not nil, with timestamp higher than fromDate
    ///
    /// - parameters:
    ///     - limit : maximum amount of readings to return, if nil then no limit in amount
    ///     - fromDate : reading must have date > fromDate
    ///     - forSensor : if not nil, then only readings for the given sensor will be returned - if nil, then sensor is ignored
    ///     - if ignoreRawData = true, then value of rawdata will be ignored
    ///     - if ignoreCalculatedValue = true, then value of calculatedValue will be ignored
    /// - returns: an array with readings, can be empty array.
    ///     Order by timestamp, descending meaning the reading at index 0 is the youngest

    func getLatestBgReadings(limit: Int?, fromDate: Date?, forSensor sensor: Sensor?, ignoreRawData: Bool, ignoreCalculatedValue: Bool, includingSuppressed: Bool = false) -> [BgReading] {

        fetchLatestBgReadings(limit: limit, fromDate: fromDate, forSensor: sensor, ignoreRawData: ignoreRawData,
                             ignoreCalculatedValue: ignoreCalculatedValue, includingSuppressed: includingSuppressed,
                             prefetchSensor: true, inspectRows: nil)
    }

    private func fetchLatestBgReadings(limit: Int?, fromDate: Date?, forSensor sensor: Sensor?,
                                       ignoreRawData: Bool, ignoreCalculatedValue: Bool, includingSuppressed: Bool,
                                       prefetchSensor: Bool, inspectRows: (([BgReading]) -> Void)?) -> [BgReading] {
        var returnValue: [BgReading] = []

        // Core Data contexts are not thread-safe. We must run fetches/updates inside
        // performAndWait to ensure all access happens on the context's own queue.
        coreDataManager.mainManagedObjectContext.performAndWait {
            let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: false)]
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.includesPropertyValues = true
            if prefetchSensor { fetchRequest.relationshipKeyPathsForPrefetching = ["sensor"] }

            var subPredicates = [NSPredicate]()

            if let fromDate = fromDate {
                subPredicates.append(NSPredicate(format: "timeStamp > %@", NSDate(timeIntervalSince1970: fromDate.timeIntervalSince1970)))
            }

            if !includingSuppressed {
                subPredicates.append(NSPredicate(format: "isSuppressedByFiveMinuteCadence == NO"))
            }

            if !ignoreCalculatedValue {
                // 38 is the xDrip calibrator's error marker. Preserve a genuine native 38,
                // which is identifiable as an unadjusted raw pass-through, and keep 39 because
                // it is the normal completed-calculation lower clamp.
                subPredicates.append(NSPredicate(
                    format: "calculatedValue != 0.0 AND (calculatedValue != %f OR (rawData == %f AND ageAdjustedRawValue == 0.0))",
                    ConstantsCalibrationAlgorithms.bgReadingErrorValue,
                    ConstantsCalibrationAlgorithms.bgReadingErrorValue
                ))
            }

            if subPredicates.count > 0 {
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: subPredicates)
            }

            if let limit = limit, limit >= 0 {
                fetchRequest.fetchLimit = limit
            }

            do {
                let bgReadings = try fetchRequest.execute()
                inspectRows?(bgReadings)
                let sensorId = sensor?.id
                let ignoreSensorId = (sensorId == nil)

                for bgReading in bgReadings {
                    if !ignoreSensorId {
                        guard let fetchedSensor = bgReading.sensor, fetchedSensor.id == sensorId else { continue }
                    }

                    guard (ignoreCalculatedValue || bgReading.isValidForDownstream) && (ignoreRawData || bgReading.rawData != 0.0) else { continue }

                    returnValue.append(bgReading)

                    if let limit = limit, returnValue.count == limit { break }
                }
            } catch {
                let fetchError = error as NSError

                trace("in getLatestBgReading, Unable to Execute BgReading Fetch Request: %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, fetchError.localizedDescription)
            }
        }

        return returnValue
    }

    /// Matches the Watch graph's full-snapshot selection without materialising sensor or
    /// calibration relationships. Keep the main context so pending changes remain visible.
    func getWatchBgReadingSnapshots(fromDate: Date) -> [WatchBgReadingSnapshot] {
        var result: [WatchBgReadingSnapshot] = []
        coreDataManager.mainManagedObjectContext.performAndWait {
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: false)]
            request.returnsObjectsAsFaults = false
            request.includesPropertyValues = true
            request.predicate = NSPredicate(format:
                "timeStamp > %@ AND isSuppressedByFiveMinuteCadence == NO AND calculatedValue != 0.0 AND (calculatedValue != %f OR (rawData == %f AND ageAdjustedRawValue == 0.0))",
                NSDate(timeIntervalSince1970: fromDate.timeIntervalSince1970),
                ConstantsCalibrationAlgorithms.bgReadingErrorValue,
                ConstantsCalibrationAlgorithms.bgReadingErrorValue)
            do {
                result = try coreDataManager.mainManagedObjectContext.fetch(request).compactMap { reading in
                    guard reading.isValidForDownstream else { return nil }
                    return WatchBgReadingSnapshot(timeStamp: reading.timeStamp,
                        finalValue: reading.finalValue, slopeOrdinal: reading.slopeOrdinal())
                }
            } catch {
                let fetchError = error as NSError
                trace("in getWatchBgReadingSnapshots, unable to fetch, domain=%{public}@ code=%{public}ld",
                    log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings,
                    type: .error, fetchError.domain, fetchError.code)
            }
        }
        return result
    }

    /// Snapshot variant that returns value types (thread-safe, no Core Data objects escape)
    ///
    /// Gives readings for which calculatedValue != 0, rawdata != 0, matching sensorid if sensorid not nil, with timestamp higher than fromDate
    ///
    /// - parameters:
    ///     - limit : maximum amount of readings to return, if nil then no limit in amount
    ///     - fromDate : reading must have date > fromDate
    ///     - forSensor : if not nil, then only readings for the given sensor will be returned - if nil, then sensor is ignored
    ///     - if ignoreRawData = true, then value of rawdata will be ignored
    ///     - if ignoreCalculatedValue = true, then value of calculatedValue will be ignored
    /// - returns: an array with 'Snapshot" readings, can be empty array.
    ///     Order by timestamp, descending meaning the reading at index 0 is the youngest
    func getLatestBgReadingSnapshots(limit: Int?, fromDate: Date?, forSensor sensor: Sensor?, ignoreRawData: Bool, ignoreCalculatedValue: Bool, includingSuppressed: Bool = false) -> [BgReadingSnapshot] {
        getBgReadingSnapshots(limit: limit, fromDate: fromDate, forSensor: sensor,
            ignoreRawData: ignoreRawData, ignoreCalculatedValue: ignoreCalculatedValue,
            includingSuppressed: includingSuppressed, ascending: false, offset: 0).snapshots
    }

    /// HealthKit catch-up starts at the oldest unprocessed row. This leaves the ordering
    /// contract of getLatestBgReadingSnapshots unchanged for every other caller.
    func getOldestBgReadingSnapshotPage(limit: Int, fromDate: Date?, offset: Int,
                                        context: NSManagedObjectContext? = nil) ->
        (snapshots: [BgReadingSnapshot], scannedCount: Int?) {
        getBgReadingSnapshots(limit: limit, fromDate: fromDate, forSensor: nil,
            ignoreRawData: true, ignoreCalculatedValue: false,
            includingSuppressed: false, ascending: true, offset: offset, context: context)
    }

    /// Normal export needs one value, not a page of sensor/calibration snapshots. Keep
    /// this read on the existing context, including pending changes, and never cache it
    /// across HealthKit callbacks. Ambiguous/filtered prefixes use the original pager.
    func nextHealthKitExportReading(after checkpoint: Date, frequent: Bool) -> HealthKitExportReading? {
        var result: HealthKitExportReading?
        let context = coreDataManager.mainManagedObjectContext
        context.performAndWait {
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true)]
            request.returnsObjectsAsFaults = false
            request.fetchLimit = 32
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "timeStamp > %@", NSDate(timeIntervalSince1970: checkpoint.timeIntervalSince1970)),
                NSPredicate(format: "isSuppressedByFiveMinuteCadence == NO"),
                NSPredicate(format: "calculatedValue != 0.0 AND (calculatedValue != %f OR (rawData == %f AND ageAdjustedRawValue == 0.0))",
                    ConstantsCalibrationAlgorithms.bgReadingErrorValue, ConstantsCalibrationAlgorithms.bgReadingErrorValue)
            ])
            do {
                let rows = try context.fetch(request)
                let candidate = rows.first { $0.isValidForDownstream &&
                    HealthKitGlucoseBacklog.isEligible($0.timeStamp, after: checkpoint, frequent: frequent) }
                let hasTimestampTies = Set(rows.map(\.timeStamp)).count != rows.count
                let touchesBoundary = candidate == nil || candidate?.timeStamp == rows.last?.timeStamp
                if !hasTimestampTies && !touchesBoundary {
                    result = candidate.map { HealthKitExportReading(id: $0.id, timeStamp: $0.timeStamp,
                        value: $0.finalValue, revision: 1) }
                    return
                }
                // Preserve the old page-size-dependent ordering for equal timestamps,
                // including possible ties beyond the small window, and scan past invalid
                // pages. Pending deletions can shorten a limited fetch, so a short prefix
                // alone is not proof of exhaustion. Cadence/checkpoint stay unchanged.
                let pageSize = 256
                let legacy = HealthKitGlucoseBacklog.oldestEligible(after: checkpoint,
                    frequent: frequent, pageSize: pageSize, page: { offset in
                        let page = self.getOldestBgReadingSnapshotPage(limit: pageSize,
                            fromDate: checkpoint, offset: offset)
                        return (page.snapshots, page.scannedCount)
                    }, time: { $0.timeStamp })
                result = legacy.map { HealthKitExportReading(id: $0.id, timeStamp: $0.timeStamp,
                    value: $0.finalValue, revision: 1) }
            } catch {
                let fetchError = error as NSError
                trace("in nextHealthKitExportReading, unable to fetch, domain=%{public}@ code=%{public}ld",
                    log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings,
                    type: .error, fetchError.domain, fetchError.code)
            }
        }
        return result
    }

    /// Read only committed rows on a separate coordinator-backed queue. A child of the
    /// main context would still ask the UI queue to fetch the entire backlog.
    func countPendingHealthKitGlucose(after checkpoint: Date, frequent: Bool, pageSize: Int,
                                     completion: @escaping (Int?) -> Void) {
        let parent = coreDataManager.privateManagedObjectContext
        // A queued parent-save notification can arrive after a newer child save.
        // Check the actual parent on its queue; that newer uncommitted row is not zero.
        parent.perform {
            guard ![parent.insertedObjects, parent.updatedObjects, parent.deletedObjects]
                .contains(where: { $0.contains { $0 is BgReading } }) else {
                completion(nil)
                return
            }
            let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = parent.persistentStoreCoordinator
            context.perform {
                let count = HealthKitGlucoseBacklog.countEligible(after: checkpoint, frequent: frequent,
                    pageSize: pageSize, page: { offset in
                        autoreleasepool {
                            let page = self.getOldestBgReadingSnapshotPage(limit: pageSize,
                                fromDate: checkpoint, offset: offset, context: context)
                            // Snapshots are values; do not retain every fetched managed object.
                            context.reset()
                            return (page.snapshots, page.scannedCount)
                        }
                    }, time: { $0.timeStamp })
                completion(count)
            }
        }
    }

    private func getBgReadingSnapshots(limit: Int?, fromDate: Date?, forSensor sensor: Sensor?,
                                       ignoreRawData: Bool, ignoreCalculatedValue: Bool,
                                       includingSuppressed: Bool, ascending: Bool, offset: Int,
                                       context: NSManagedObjectContext? = nil) ->
        (snapshots: [BgReadingSnapshot], scannedCount: Int?) {
        var returnValue: [BgReadingSnapshot] = []
        var scannedCount: Int?

        // Core Data contexts are not thread-safe. We must run fetches/updates inside
        // performAndWait to ensure all access happens on the context's own queue.
        let context = context ?? coreDataManager.mainManagedObjectContext
        context.performAndWait {
            let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: ascending)]
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.includesPropertyValues = true
            fetchRequest.relationshipKeyPathsForPrefetching = ["sensor"]

            var subPredicates = [NSPredicate]()

            if let fromDate = fromDate {
                subPredicates.append(NSPredicate(format: "timeStamp > %@", NSDate(timeIntervalSince1970: fromDate.timeIntervalSince1970)))
            }

            if !includingSuppressed {
                subPredicates.append(NSPredicate(format: "isSuppressedByFiveMinuteCadence == NO"))
            }

            if !ignoreCalculatedValue {
                subPredicates.append(NSPredicate(
                    format: "calculatedValue != 0.0 AND (calculatedValue != %f OR (rawData == %f AND ageAdjustedRawValue == 0.0))",
                    ConstantsCalibrationAlgorithms.bgReadingErrorValue,
                    ConstantsCalibrationAlgorithms.bgReadingErrorValue
                ))
            }

            if subPredicates.count > 0 {
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: subPredicates)
            }

            if let limit = limit, limit >= 0 {
                fetchRequest.fetchLimit = limit
            }
            fetchRequest.fetchOffset = offset

            do {
                let bgReadings = try context.fetch(fetchRequest)
                scannedCount = bgReadings.count
                let sensorId = sensor?.id
                let ignoreSensorId = (sensorId == nil)

                for bgReading in bgReadings {
                    if !ignoreSensorId {
                        guard let fetchedSensor = bgReading.sensor, fetchedSensor.id == sensorId else { continue }
                    }

                    guard (ignoreCalculatedValue || bgReading.isValidForDownstream) && (ignoreRawData || bgReading.rawData != 0.0) else { continue }

                    // this is the big difference here.
                    // Use snapshots instead of BgReading objects to avoid Core Data crashes.
                    // They’re plain value types, detached from the context, and safe to use on any thread.
                    let calibrationSnapshot: CalibrationSnapshot?
                    if let calibration = bgReading.calibration {
                        calibrationSnapshot = CalibrationSnapshot(id: calibration.id, timeStamp: calibration.timeStamp, slope: calibration.slope, intercept: calibration.intercept, bg: calibration.bg, rawValue: calibration.rawValue)
                    } else {
                        calibrationSnapshot = nil
                    }

                    returnValue.append(BgReadingSnapshot(timeStamp: bgReading.timeStamp, calculatedValue: bgReading.calculatedValue, rawData: bgReading.rawData, ageAdjustedRawValue: bgReading.ageAdjustedRawValue, finalValue: bgReading.finalValue, adjustedValue: bgReading.adjustedValue?.doubleValue, smoothedValue: bgReading.smoothedValue?.doubleValue, backfilledAt: bgReading.backfilledAt, calculatedValueSlope: bgReading.calculatedValueSlope, hideSlope: bgReading.hideSlope, id: bgReading.id, deviceName: bgReading.deviceName, calibrationSnapshot: calibrationSnapshot, sensorID: bgReading.sensor?.id, objectID: bgReading.objectID))

                    if let limit = limit, returnValue.count == limit { break }
                }
            } catch {
                let fetchError = error as NSError
                trace("in getLatestBgReadingSnapshots, unable to fetch, domain=%{public}@ code=%{public}ld", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, fetchError.domain, fetchError.code)
            }
        }

        return (returnValue, scannedCount)
    }

    /// Returns plain Date timestamps for readings in the last 24 hours up to endingAt.
    /// Only readings with meaningful values are included (calculatedValue != 0.0 OR rawData != 0.0).
    /// - Parameters:
    ///   - forSensor: If not nil, restrict results to this sensor.
    ///   - endingAt: The window end time. The window start is "endingAt - 24h".
    /// - Returns: An array of timestamps sorted ascending. May be empty.
    func getReadingTimestampsForLast24h(forSensor sensor: Sensor?, endingAt endDate: Date) -> [Date] {
        let twentyFourHoursBefore = endDate.addingTimeInterval(-24 * 3600)

        return getReadingTimestamps(fromDate: twentyFourHoursBefore, toDate: endDate, forSensor: sensor)
    }

    /// Returns plain Date timestamps for readings in the requested window.
    ///
    /// This can optionally filter by Sensor relationship, but callers that represent a physical
    /// sensor session should prefer passing nil and clamping `fromDate` to the sensor start date.
    func getReadingTimestamps(fromDate: Date, toDate: Date, forSensor sensor: Sensor?, onlyValidated: Bool = false) -> [Date] {
        var timestamps: [Date] = []

        coreDataManager.mainManagedObjectContext.performAndWait {
            let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true)]
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.includesPropertyValues = true
            fetchRequest.fetchBatchSize = 512

            var subpredicates: [NSPredicate] = []
            // Meaningful values only
            subpredicates.append(NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "calculatedValue != 0.0"),
                NSPredicate(format: "rawData != 0.0")
            ]))
            // Time window
            subpredicates.append(NSPredicate(format: "timeStamp >= %@ AND timeStamp <= %@", NSDate(timeIntervalSince1970: fromDate.timeIntervalSince1970), NSDate(timeIntervalSince1970: toDate.timeIntervalSince1970)))
            // Sensor filter if provided
            if let sensorId = sensor?.id {
                subpredicates.append(NSPredicate(format: "sensor.id == %@", sensorId as CVarArg))
            }
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)

            do {
                let results = try fetchRequest.execute()
                timestamps.reserveCapacity(results.count)
                for reading in results {
                    if onlyValidated && !reading.isValidForDownstream { continue }
                    timestamps.append(reading.timeStamp)
                }
            } catch {
                let fetchError = error as NSError
                trace("in getReadingTimestamps, fetch error: %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, fetchError.localizedDescription)
            }
        }

        return timestamps
    }

    /// gets last reading, ignores rawData and calculatedValue
    /// - parameters:
    ///     - sensor: sensor for which reading is asked, if nil then sensor value is ignored
    func last(forSensor sensor:Sensor?, includingSuppressed: Bool = false) -> BgReading? {
        let readings = getLatestBgReadings(limit: 1, howOld: nil, forSensor: sensor, ignoreRawData: true, ignoreCalculatedValue: true, includingSuppressed: includingSuppressed)
        if readings.count > 0 {
            return readings.last
        } else {
            return nil
        }
    }

    /// Convenience: last snapshot, ignoring value filters
    ///
    /// gets last reading, ignores rawData and calculatedValue
    /// - parameters:
    ///     - sensor: sensor for which reading is asked, if nil then sensor value is ignored
    func lastSnapshot(forSensor sensor: Sensor?, includingSuppressed: Bool = false) -> BgReadingSnapshot? {
        getLatestBgReadingSnapshots(limit: 1, fromDate: nil, forSensor: sensor, ignoreRawData: true, ignoreCalculatedValue: true, includingSuppressed: includingSuppressed).first
    }

    /// gets bgReadings, synchronously, in the managedObjectContext's thread
    /// - returns:
    ///        readings sorted by timestamp, ascending (ie first is oldest)
    /// - parameters:
    ///     - to : if specified, only return readings with timestamp  smaller than fromDate (not equal to)
    ///     - from : if specified, only return readings with timestamp greater than fromDate (not equal to)
    ///     - managedObjectContext : the ManagedObjectContext to use
    func getBgReadings(from: Date?, to: Date?, on managedObjectContext: NSManagedObjectContext, includingSuppressed: Bool = false) -> [BgReading] {

        let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true)]

        // create predicate
        var subPredicates = [NSPredicate]()

        if let from = from, to == nil {
            subPredicates.append(NSPredicate(format: "timeStamp > %@", NSDate(timeIntervalSince1970: from.timeIntervalSince1970)))
        } else if let to = to, from == nil {
            subPredicates.append(NSPredicate(format: "timeStamp < %@", NSDate(timeIntervalSince1970: to.timeIntervalSince1970)))
        } else if let to = to, let from = from {
            subPredicates.append(NSPredicate(format: "timeStamp < %@ AND timeStamp > %@", NSDate(timeIntervalSince1970: to.timeIntervalSince1970), NSDate(timeIntervalSince1970: from.timeIntervalSince1970)))
        }

        if !includingSuppressed {
            subPredicates.append(NSPredicate(format: "isSuppressedByFiveMinuteCadence == NO"))
        }

        if subPredicates.count > 0 {
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: subPredicates)
        }

        var bgReadings = [BgReading]()

        managedObjectContext.performAndWait {
            do {
                // Execute Fetch Request
                bgReadings = try fetchRequest.execute()
            } catch {
                let fetchError = error as NSError
                trace("in getBgReadings, Unable to Execute BgReading Fetch Request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, fetchError.localizedDescription)
            }
        }

        return bgReadings

    }

    /// Summary accessor for TransmitterReadSuccess feature
    /// Returns earliest timestamp, latest timestamp, and a distinct count of timestamps within the range.
    /// - Parameters:
    ///   - fromDate: If specified, only include readings with timeStamp >= fromDate
    ///   - toDate: If specified, only include readings with timeStamp <= toDate
    ///   - forSensor: If not nil, only include readings belonging to this sensor
    /// - Returns: TransmitterReadSuccessResultwith optional earliest/latest and a distinct timestamps count
    func getTransmitterReadSuccess(fromDate: Date?, toDate: Date?, forSensor sensor: Sensor?) -> TransmitterReadSuccessResult {
        var earliest: Date?
        var latest: Date?
        var distinctCount: Int = 0

        // Build a shared predicate: valid values, optional sensor, optional date range
        var subpredicates: [NSPredicate] = []
        // Only consider readings that have meaningful values
        let validValuePredicate = NSCompoundPredicate(orPredicateWithSubpredicates: [
            NSPredicate(format: "calculatedValue != 0.0"),
            NSPredicate(format: "rawData != 0.0")
        ])
        subpredicates.append(validValuePredicate)

        if let sensorId = sensor?.id {
            subpredicates.append(NSPredicate(format: "sensor.id == %@", sensorId as CVarArg))
        }
        if let from = fromDate {
            subpredicates.append(NSPredicate(format: "timeStamp >= %@", NSDate(timeIntervalSince1970: from.timeIntervalSince1970)))
        }
        if let to = toDate {
            subpredicates.append(NSPredicate(format: "timeStamp <= %@", NSDate(timeIntervalSince1970: to.timeIntervalSince1970)))
        }
        let fullPredicate = NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)

        coreDataManager.mainManagedObjectContext.performAndWait {
            do {
                // 1) Earliest
                do {
                    let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
                    fetchRequest.predicate = fullPredicate
                    fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true)]
                    fetchRequest.fetchLimit = 1
                    fetchRequest.includesPropertyValues = true
                    fetchRequest.returnsObjectsAsFaults = false
                    if let first = try fetchRequest.execute().first { earliest = first.timeStamp }
                }

                // 2) Latest
                do {
                    let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
                    fetchRequest.predicate = fullPredicate
                    fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: false)]
                    fetchRequest.fetchLimit = 1
                    fetchRequest.includesPropertyValues = true
                    fetchRequest.returnsObjectsAsFaults = false
                    if let last = try fetchRequest.execute().first { latest = last.timeStamp }
                }

                // 3) Distinct count of timestamps (timestamp-only, distinct)
                do {
                    let fetchRequest = NSFetchRequest<NSDictionary>(entityName: "BgReading")
                    fetchRequest.predicate = fullPredicate
                    fetchRequest.resultType = .dictionaryResultType
                    fetchRequest.returnsDistinctResults = true

                    let timeStampDescription = NSExpressionDescription()
                    timeStampDescription.name = "timeStamp"
                    timeStampDescription.expression = NSExpression(forKeyPath: "timeStamp")
                    timeStampDescription.expressionResultType = .dateAttributeType
                    fetchRequest.propertiesToFetch = [timeStampDescription]

                    let dicts = try coreDataManager.mainManagedObjectContext.fetch(fetchRequest)
                    distinctCount = dicts.count
                }

            } catch {
                let fetchError = error as NSError
                trace("in getTransmitterReadSuccess, fetch error: %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, fetchError.localizedDescription)
            }
        }

        return TransmitterReadSuccessResult(earliestTimestamp: earliest, latestTimestamp: latest, distinctTimestampsCount: distinctCount)
    }

    /// deletes bgReading, synchronously, in the managedObjectContext's thread
    ///     - bgReading : bgReading to delete
    ///     - managedObjectContext : the ManagedObjectContext to use
    func delete(bgReading: BgReading, on managedObjectContext: NSManagedObjectContext) {

        managedObjectContext.performAndWait {

            managedObjectContext.delete(bgReading)

            // save changes to coredata
            do {

                try managedObjectContext.save()

            } catch {

                trace("in delete bgReading,  Unable to Save Changes, error.localizedDescription  = %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, error.localizedDescription)

            }

        }

    }


    /// deletes bgReading
    ///     - bgReading : bgReading to delete
    func delete(bgReading: BgReading) {

        coreDataManager.mainManagedObjectContext.performAndWait {

            coreDataManager.mainManagedObjectContext.delete(bgReading)

            // save changes to coredata
            do {

                try coreDataManager.mainManagedObjectContext.save()

            } catch {

                trace("in delete bgReading,  Unable to Save Changes, error.localizedDescription  = %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, error.localizedDescription)

            }

        }

    }

    /// Deletes a BG reading using its object ID.
    ///
    /// The Boolean result is intentionally based on the Core Data save, not merely on marking the
    /// object as deleted in the context. User-facing callers use it to avoid claiming in the Activity
    /// Log that a reading was removed when persistence actually failed.
    ///
    /// - Returns: `true` only when the object existed as a `BgReading` and the deletion was saved.
    @discardableResult
    func delete(bgReadingObjectID: NSManagedObjectID) -> Bool {
        var deletionSaved = false

        coreDataManager.mainManagedObjectContext.performAndWait {
            do {
                if let bgReading = try coreDataManager.mainManagedObjectContext.existingObject(with: bgReadingObjectID) as? BgReading {
                    coreDataManager.mainManagedObjectContext.delete(bgReading)
                    try coreDataManager.mainManagedObjectContext.save()
                    deletionSaved = true
                }
            } catch {
                trace("in delete bgReadingObjectID, Unable to Save Changes, error.localizedDescription  = %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, error.localizedDescription)
            }
        }

        return deletionSaved
    }


    // MARK: - private helper functions

    /// returnvalue can be empty array
    /// - parameters:
    ///     - limit: maximum amount of readings to fetch, if 0 then no limit
    ///     - fromDate : if specified, only return readings with timestamp > fromDate
    /// - returns:
    ///     List of readings, descending, ie first is youngest
    private func fetchBgReadings(limit:Int?, fromDate:Date?) -> [BgReading] {
        let fetchRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: false)]

        // if fromDate specified then create predicate
        if let fromDate = fromDate {
            let predicate = NSPredicate(format: "timeStamp > %@", NSDate(timeIntervalSince1970: fromDate.timeIntervalSince1970))
            fetchRequest.predicate = predicate
        }

        // set fetchLimit
        if let limit = limit, limit >= 0 {
            fetchRequest.fetchLimit = limit
        }

        var bgReadings = [BgReading]()

        coreDataManager.mainManagedObjectContext.performAndWait {
            do {
                // Execute Fetch Request
                bgReadings = try fetchRequest.execute()
            } catch {
                let fetchError = error as NSError
                trace("in fetchBgReadings, Unable to Execute BgReading Fetch Request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataBgReadings, type: .error, fetchError.localizedDescription)
            }
        }

        return bgReadings
    }

}
