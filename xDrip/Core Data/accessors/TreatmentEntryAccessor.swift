//
//  TreatmentEntryAccessor.swift
//  xdrip
//
//  Created by Eduardo Pietre on 24/12/21.
//  Copyright © 2021 Johan Degraeve. All rights reserved.
//

import Foundation
import CoreData
import os

class TreatmentEntryAccessor {

    // MARK: - Properties

    /// for logging
    private var log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataTreatments)

    /// CoreDataManager to use
    private let coreDataManager:CoreDataManager

    // MARK: - initializer

    init(coreDataManager:CoreDataManager) {
        self.coreDataManager = coreDataManager
    }

    // MARK: - public functions

    /// Gives the 100 latest treatments
    ///
    /// - parameters:
    ///     - howOld : maximum age, if nil then no limit in age
    /// - returns: an array with treatments, can be empty array.
    ///     Order by timestamp, descending meaning the treatment at index 0 is the youngest
    func getLatestTreatments(howOld: TimeInterval?) -> [TreatmentEntry] {
        return getLatestTreatments(limit: nil, howOld: howOld)
    }

    /// A successful empty history is different from a failed read when retaining list snapshots.
    /// Other callers keep the established empty-array-on-error behavior.
    func getLatestTreatmentsIfAvailable() -> [TreatmentEntry]? {
        fetchTreatmentsIfAvailable(limit: nil, fromDate: nil)
    }

    private enum DiaryReadError: Error { case invalidCalendarDay, unavailableStore }

    /// One calendar day (including midnight, excluding the next one) plus open plans.
    /// A Health import on that day may duplicate an origin recorded on a different day.
    /// Resolve only those origins before applying the ordinary source rules.
    @MainActor func diaryTreatments(day: Date, calendar: Calendar) throws -> [TreatmentEntry] {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { throw DiaryReadError.invalidCalendarDay }
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
              !coordinator.persistentStores.isEmpty else { throw DiaryReadError.unavailableStore }
        let context = coreDataManager.mainManagedObjectContext
        let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(
            format: "(treatmentdeleted == NO OR treatmentdeleted == nil) AND ((date >= %@ AND date < %@) OR (treatmentType == %d AND plannedMealStateRaw == %@))",
            interval.start as NSDate, interval.end as NSDate, TreatmentType.Carbs.rawValue, TreatmentMealState.planned.rawValue)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
        request.returnsObjectsAsFaults = false
        var rows = try context.fetch(request)
        let origins = Array(Set(rows.filter(\.isHealthKitImported).flatMap {
            [$0.healthKitExternalUUID, $0.healthKitSyncIdentifier].compactMap { $0 }
        }))
        guard !origins.isEmpty else { return rows }
        var seen = Set(rows.map(\.objectID))
        for start in stride(from: 0, to: origins.count, by: 150) {
            let ids = Array(origins[start...].prefix(150))
            let typed = ids.flatMap { [$0, $0 + TreatmentType.Insulin.idExtension(), $0 + TreatmentType.Carbs.idExtension()] }
            request.predicate = NSPredicate(
                format: "(treatmentdeleted == NO OR treatmentdeleted == nil) AND healthKitSampleUUID == nil AND (id IN %@ OR careLinkSourceIdentifier IN %@)",
                typed, ids)
            for match in try context.fetch(request) where seen.insert(match.objectID).inserted {
                rows.append(match)
            }
        }
        return rows
    }

    typealias LocalIdentityFetch = (NSManagedObjectContext, NSFetchRequest<TreatmentEntry>) throws -> [TreatmentEntry]

    /// Identity checks must include pending edits/inserts and soft-deleted rows in
    /// the live context. A failed read must not be mistaken for an unused identity.
    func getTreatments(localUUIDs: [String], fetch: LocalIdentityFetch? = nil) throws -> [TreatmentEntry] {
        guard !localUUIDs.isEmpty else { return [] }
        let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(format: "localTreatmentUUID IN %@", localUUIDs)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
        request.includesPendingChanges = true
        request.returnsObjectsAsFaults = false
        let context = coreDataManager.mainManagedObjectContext
        return try context.performAndWait {
            if let fetch { return try fetch(context, request) }
            return try context.fetch(request)
        }
    }

    /// Gives latest treatments
    ///
    /// - parameters:
    ///     - limit : maximum amount of treatments to return, if nil then no limit in amount
    /// - returns: an array with treatments, can be empty array.
    ///     Order by timestamp, descending meaning the treatment at index 0 is the youngest
    func getLatestTreatments(limit:Int) -> [TreatmentEntry] {
        return getLatestTreatments(limit:limit, howOld:nil)
    }

    /// HealthKit imports and manual Watch entries are local-only. Exclude both before
    /// applying Nightscout's limit so they cannot crowd out treatments waiting to sync.
    func getLatestTreatmentsForNightscout(limit: Int) -> [TreatmentEntry] {
        fetchTreatments(limit: limit, fromDate: nil, excludingExternalLocalOnly: true)
    }

    /// Select unsent work before limiting the fetch. A deletion without a server ID
    /// needs no request. If an outstanding POST returns an ID it becomes eligible then.
    func pendingNightscoutTreatments(limit: Int, excluding deferred: [TreatmentEntry] = []) throws -> [TreatmentEntry] {
        let request = TreatmentEntry.fetchRequest()
        var predicates = [
            NSPredicate(format: "uploaded == NO AND (treatmentdeleted == NO OR treatmentdeleted == nil OR id != '')"),
            NSPredicate(format: "healthKitSampleUUID == nil AND watchSourceUUID == nil"),
            NSPredicate(format: "treatmentType != %d OR plannedMealStateRaw == nil OR plannedMealStateRaw == %@",
                        TreatmentType.Carbs.rawValue, TreatmentMealState.confirmed.rawValue)
        ]
        if !deferred.isEmpty { predicates.append(NSPredicate(format: "NOT (SELF IN %@)", deferred)) }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.sortDescriptors = ["date", "id", "localTreatmentUUID", "careLinkSourceIdentifier", "treatmentType"]
            .map { NSSortDescriptor(key: $0, ascending: true) }
        request.fetchLimit = limit
        request.returnsObjectsAsFaults = false
        let context = coreDataManager.mainManagedObjectContext
        return try context.performAndWait { try context.fetch(request) }
    }

    /// Fail closed if siblings cannot be fetched. Treating an error as an empty result
    /// could DELETE a combined record while another local component is still active.
    func nightscoutComponents(serverID: String) throws -> [TreatmentEntry] {
        guard !serverID.isEmpty else { return [] }
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ OR id BEGINSWITH %@", serverID, serverID + "-")
        request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: true)]
        let context = coreDataManager.mainManagedObjectContext
        return try context.performAndWait {
            try context.fetch(request).filter { $0.nightscoutServerID == serverID && $0.permitsNightscoutExport }
        }
    }

    /// Gives treatments with maximumDays old
    ///
    /// - parameters:
    ///     - limit : maximum amount of treatments to return, if nil then no limit in amount
    ///     - howOld : maximum age, if nil then no limit in age
    /// - returns: an array with treatments, can be empty array.
    ///     Order by timestamp, descending meaning the treatment at index 0 is the youngest
    func getLatestTreatments(limit:Int?, howOld: TimeInterval?) -> [TreatmentEntry] {

        // if maximum age specified then create fromdate
        var fromDate:Date?
        if let howOld = howOld, howOld >= 0 {
            fromDate = Date(timeIntervalSinceNow: -howOld)
        }

        return getLatestTreatments(limit: limit, fromDate: fromDate)
    }

    /// Gives treatments with timestamp higher than fromDate
    ///
    /// - parameters:
    ///     - limit : maximum amount of treatments to return, if nil then no limit in amount
    ///     - fromDate : treatment must have date > fromDate
    /// - returns: an array with treatments, can be empty array.
    ///     Order by timestamp, descending meaning the treatment at index 0 is the youngest
    func getLatestTreatments(limit:Int?, fromDate:Date?) -> [TreatmentEntry] {
        return fetchTreatments(limit: limit, fromDate: fromDate)
    }

    /// Gets treatments, synchronously, in the managedObjectContext's thread between fromDate and toDate
    /// Keep the fromDate and toDate as optional (and build the predicate with this in mind) just in case we want to use this function later on to pull all treatments using only one parameter
    ///
    /// - parameters:
    ///     - fromDate : treatment must have date > fromDate
    ///     - toDate : treatment must have date > fromDate
    ///     - managedObjectContext : the ManagedObjectContext to use
    /// - returns: an array with treatments, can be empty array.
    ///     Order by timestamp, descending meaning the treatment at index 0 is the youngest
    func getTreatments(fromDate: Date?, toDate: Date?, on managedObjectContext: NSManagedObjectContext) -> [TreatmentEntry] {
        let fetchRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.includesPropertyValues = true

        // create predicate between two dates
        if let from = fromDate, toDate == nil {
            let predicate = NSPredicate(format: "date >= %@", NSDate(timeIntervalSince1970: from.timeIntervalSince1970))
            fetchRequest.predicate = predicate
        } else if let to = toDate, fromDate == nil {
            let predicate = NSPredicate(format: "date <= %@", NSDate(timeIntervalSince1970: to.timeIntervalSince1970))
            fetchRequest.predicate = predicate
        } else if let to = toDate, let from = fromDate {
            let predicate = NSPredicate(format: "date <= %@ AND date >= %@", NSDate(timeIntervalSince1970: to.timeIntervalSince1970), NSDate(timeIntervalSince1970: from.timeIntervalSince1970))
            fetchRequest.predicate = predicate
        }

        var treatments = [TreatmentEntry]()

        managedObjectContext.performAndWait {
            do {
                // Execute Fetch Request
                treatments = try fetchRequest.execute()
            } catch {
                let fetchError = error as NSError
                trace("in fetchTreatments, Unable to Execute fetchTreatments Fetch Request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, fetchError.localizedDescription)
            }
        }

        return treatments
    }

    /// gets most recent treatment
    func latest() -> TreatmentEntry? {
        let treatments = getLatestTreatments(limit: 1, howOld: nil)
        if treatments.count > 0 {
            return treatments.last
        } else {
            return nil
        }
    }

    /// Returns persisted, non-deleted site-change dates as value types for safe background caching.
    ///
    /// Historical CAGE presentation only needs timestamps. Materialising that small value array here
    /// prevents the Home view from retaining managed objects or querying Core Data during scrolling.
    func siteChangeDates(fromDate: Date? = nil, toDate: Date) -> [Date] {
        let fetchRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        var predicates = [
            NSPredicate(format: "date <= %@", toDate as NSDate),
            NSPredicate(format: "treatmentType == %@", NSNumber(value: TreatmentType.SiteChange.rawValue)),
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "treatmentdeleted == NO"),
                NSPredicate(format: "treatmentdeleted == nil")
            ]),
        ]

        if let fromDate {
            predicates.append(NSPredicate(format: "date >= %@", fromDate as NSDate))
        }

        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: true)]
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.includesPropertyValues = true

        var siteChangeDates = [Date]()
        let context = coreDataManager.privateManagedObjectContext
        context.performAndWait {
            do {
                siteChangeDates = try context.fetch(fetchRequest).map(\.date)
            } catch {
                let fetchError = error as NSError
                trace("in siteChangeDates, unable to execute fetch request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, fetchError.localizedDescription)
            }
        }

        return siteChangeDates
    }

    /// Returns only the newest active site change before a reference timestamp.
    ///
    /// Live CAGE refreshes need one date, not every treatment from the retention period. Keeping
    /// this as a fetch-limit-one query avoids repeatedly materialising months of treatment objects.
    func latestSiteChangeDate(atOrBefore date: Date = .now) -> Date? {
        let fetchRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        fetchRequest.fetchLimit = 1
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "date <= %@", date as NSDate),
            NSPredicate(format: "treatmentType == %@", NSNumber(value: TreatmentType.SiteChange.rawValue)),
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "treatmentdeleted == NO"),
                NSPredicate(format: "treatmentdeleted == nil")
            ]),
        ])
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
        fetchRequest.returnsObjectsAsFaults = false

        let context = coreDataManager.privateManagedObjectContext
        var date: Date?
        context.performAndWait {
            do {
                date = try context.fetch(fetchRequest).first?.date
            } catch {
                trace("in latestSiteChangeDate, unable to execute fetch request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, error.localizedDescription)
            }
        }

        return date
    }

    /// deletes treatmentEntry, synchronously, in the managedObjectContext's thread
    /// - parameters:
    ///     - treatmentEntry : treatmentEntry to delete
    ///     - managedObjectContext : the ManagedObjectContext to use
    func delete(treatmentEntry: TreatmentEntry, on managedObjectContext: NSManagedObjectContext) {
        managedObjectContext.performAndWait {

            managedObjectContext.delete(treatmentEntry)

            // save changes to coredata
            do {
                try managedObjectContext.save()
            } catch {
                trace("in delete treatmentEntry,  Unable to Save Changes, error.localizedDescription  = %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, error.localizedDescription)
            }
        }
    }

    /// Given an id, returns if exists a treatment with that id.
    /// - parameters:
    ///     - id : the id string
    func existsTreatmentWithId(_ id: String) -> Bool {
        return getTreatmentById(id) != nil
    }

    /// Given an Id, returns the TreatmentEntry's that have an id that contains the given id
    /// - parameters:
    ///     - thatContainId : the id string
    func getTreatments(thatContainId id: String) -> [TreatmentEntry] {

        // EmptyId is not a valid id
        guard id != TreatmentEntry.EmptyId else {
            return [TreatmentEntry]()
        }

        let fetchRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()

        // Filter by treatmententries that contain the id
        fetchRequest.predicate = NSPredicate(format: "id CONTAINS %@", id)

        return getTreatments(withFetchRequest: fetchRequest)
    }

    /// Given an Id, returns the TreatmentEntry with that id, if it exists.
    /// - parameters:
    ///     - id : the id string
    func getTreatmentById(_ id: String) -> TreatmentEntry? {
        // EmptyId is not a valid id
        guard id != TreatmentEntry.EmptyId else {
            return nil
        }

        let fetchRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()

        // limit to 1, although there shouldn't be more than 1 with the same id.
        fetchRequest.fetchLimit = 1

        // Filter by id
        fetchRequest.predicate = NSPredicate(format: "id == %@", id)

        return getTreatments(withFetchRequest: fetchRequest).first
    }

    /// Given an NSManagedObjectID, returns the matching TreatmentEntry if it still exists.
    /// - parameters:
    ///     - objectID : the managed object identifier
    func getTreatment(objectID: NSManagedObjectID) -> TreatmentEntry? {
        var treatmentEntry: TreatmentEntry?

        coreDataManager.mainManagedObjectContext.performAndWait {
            treatmentEntry = try? coreDataManager.mainManagedObjectContext.existingObject(with: objectID) as? TreatmentEntry
        }

        return treatmentEntry
    }

    // MARK: - private helper functions

    /// Given an Id, returns the TreatmentEntry with that id, if it exists.
    /// - parameters:
    ///     - id : the id string
    private func getTreatments(withFetchRequest fetchRequest: NSFetchRequest<TreatmentEntry>) -> [TreatmentEntry] {
        var treatments = [TreatmentEntry]()

        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.includesPropertyValues = true

        coreDataManager.mainManagedObjectContext.performAndWait {
            do {
                // Execute Fetch Request
                // Since it returns an array, get the first elem
                treatments = (try fetchRequest.execute())

            } catch {
                let fetchError = error as NSError
                trace("in fetchTreatments, Unable to Execute getTreatmentById Fetch Request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, fetchError.localizedDescription)
            }
        }

        return treatments
    }

    /// returnvalue can be empty array
    /// - parameters:
    ///     - limit: maximum amount of treatments to fetch, if 0 then no limit
    ///     - fromDate : if specified, only return readings with timestamp > fromDate
    /// - returns:
    ///     List of treatments, descending, ie first is youngest
    private func fetchTreatments(limit:Int?, fromDate:Date?, excludingExternalLocalOnly: Bool = false) -> [TreatmentEntry] {
        fetchTreatmentsIfAvailable(limit: limit, fromDate: fromDate,
            excludingExternalLocalOnly: excludingExternalLocalOnly) ?? []
    }

    private func fetchTreatmentsIfAvailable(limit:Int?, fromDate:Date?, excludingExternalLocalOnly: Bool = false) -> [TreatmentEntry]? {
        let fetchRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.includesPropertyValues = true

        var predicates: [NSPredicate] = []
        if let fromDate = fromDate {
            predicates.append(NSPredicate(format: "date > %@", fromDate as NSDate))
        }
        if excludingExternalLocalOnly {
            predicates.append(NSPredicate(format: "healthKitSampleUUID == nil"))
            predicates.append(NSPredicate(format: "watchSourceUUID == nil"))
            // A proposed or cancelled meal is not a treatment and must not leave the device.
            // Confirmed and legacy carbohydrate entries retain the existing export path.
            predicates.append(NSPredicate(
                format: "treatmentType != %d OR plannedMealStateRaw == nil OR plannedMealStateRaw == %@",
                TreatmentType.Carbs.rawValue, TreatmentMealState.confirmed.rawValue))
        }
        if !predicates.isEmpty {
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        }

        // set fetchLimit
        if let limit = limit, limit >= 0 {
            fetchRequest.fetchLimit = limit
        }

        var treatments: [TreatmentEntry]?

        coreDataManager.mainManagedObjectContext.performAndWait {
            do {
                // Execute Fetch Request
                treatments = try fetchRequest.execute()
            } catch {
                let fetchError = error as NSError
                trace("in fetchTreatments, Unable to Execute fetchTreatments Fetch Request : %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, fetchError.localizedDescription)
            }
        }

        return treatments
    }
}
