//
//  WatchManager.swift
//  xdrip
//
//  Created by Paul Plant on 9/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Combine
import CoreData
import CryptoKit
import Foundation
import OSLog
import UIKit
import UserNotifications
import WatchConnectivity
import WidgetKit

/// Coalesces only the same already-validated ownership transaction while CoreBluetooth
/// finishes its disconnect. A receipt cannot escape before the release completion.
final class LibreWatchOfflinePhoneReleaseCoordinator {
    enum Start: Equatable { case started, joined, conflict }
    private(set) var requestID: UUID?
    private var replies: [([String: Any]) -> Void] = []

    func begin(requestID: UUID, reply: @escaping ([String: Any]) -> Void) -> Start {
        if let active = self.requestID {
            guard active == requestID else { return .conflict }
            replies.append(reply)
            return .joined
        }
        self.requestID = requestID
        replies = [reply]
        return .started
    }

    /// Re-evaluated after the asynchronous native callback and its synchronous
    /// preparation observers. A result from an older ownership epoch is never authority.
    static func canComplete(transaction: LibreWatchOfflineTakeoverTransaction,
                            session: LibreWatchDirectSession?, calibration: LibreWatchCalibrationSnapshot?,
                            settings: LibreWatchAlarmSettings?, ownership: LibreWatchOwnership,
                            ownershipRevision: UInt64, receipt: LibreWatchOfflineTakeoverReceipt?,
                            at date: Date = Date()) -> Bool {
        guard ownership == .releasingToWatch, receipt?.state == .releasing else { return false }
        return LibreWatchOfflineTakeoverPolicy.phoneDecision(transaction: transaction,
            currentSession: session, currentCalibration: calibration, currentAlarmSettings: settings,
            activeOfferID: nil, ownership: ownership, ownershipRevision: ownershipRevision,
            receipt: receipt, at: date) == .resume
    }

    /// A terminal configuration mismatch can revoke only the exact preparation
    /// that was offered, or its own persisted release. Malformed/unrelated claims
    /// never gain authority over the current collector by being rejected.
    static func canRetireRejectedPreparation(decision: LibreWatchOfflineTakeoverPolicy.PhoneDecision,
                                             transaction: LibreWatchOfflineTakeoverTransaction,
                                             session: LibreWatchDirectSession?, activeOfferID: UUID?,
                                             ownership: LibreWatchOwnership, ownershipRevision: UInt64,
                                             receipt: LibreWatchOfflineTakeoverReceipt?) -> Bool {
        guard [.wrongCalibration, .wrongAlarmSettings].contains(decision), transaction.isValid,
              transaction.matches(session: session), ownershipRevision <= transaction.startingRevision else { return false }
        if let receipt, receipt.state != .retired, receipt.transaction.matches(session: session),
           ownershipRevision <= max(receipt.transaction.startingRevision, receipt.acceptedRevision) {
            guard receipt.matches(transaction), receipt.state == .releasing else { return false }
            if [.releasingToWatch, .watch].contains(ownership) { return true }
        }
        return ownership == .iphone && activeOfferID == transaction.offerID
    }

    /// The explicit epoch is written first when revoking a preparation. If the
    /// process stopped before the receipt/owner writes, finish that revocation before
    /// any cached Watch grant can be published. Write phone ownership before the
    /// retired receipt so another interruption remains recognizable and safe.
    @discardableResult
    static func recoverInterruptedRevocation(session: LibreWatchDirectSession?,
                                             defaults: UserDefaults = .standard) -> Bool {
        guard var receipt = LibreWatchSessionStore.loadOfflineTakeoverReceipt(defaults: defaults),
              receipt.transaction.matches(session: session),
              !receipt.isConsistent(withOwnershipRevision: LibreWatchSessionStore.loadOwnershipRevision(defaults: defaults))
        else { return false }
        LibreWatchSessionStore.saveOwnership(.iphone, defaults: defaults)
        receipt.acceptedRevision = max(receipt.acceptedRevision,
            LibreWatchSessionStore.loadOwnershipRevision(defaults: defaults))
        receipt.state = .retired
        LibreWatchSessionStore.saveOfflineTakeoverReceipt(receipt, defaults: defaults)
        return true
    }

    func complete(requestID: UUID, response: [String: Any]) {
        guard self.requestID == requestID else { return }
        let callbacks = replies
        self.requestID = nil
        replies.removeAll()
        callbacks.forEach { $0(response) }
    }
}

/// The phone is the only writer of manual Watch treatments to the regular treatment
/// database. A stable Watch UUID identifies a single entry even if WCSession replays it
/// after a process restart or loses the first acknowledgement.
enum WatchManualTreatmentStore {
    enum Outcome: Equatable {
        case stored
        case alreadyStored
        case invalid
        case failed

        var isStored: Bool { self == .stored || self == .alreadyStored }
    }

    static func decode(_ message: [String: Any], at now: Date = Date()) -> WatchManualTreatment? {
        guard let rawID = message[WatchManualTreatmentMessageKey.treatmentID] as? String,
              let id = UUID(uuidString: rawID),
              let data = message[WatchManualTreatmentMessageKey.treatment] as? Data,
              let treatment = try? JSONDecoder().decode(WatchManualTreatment.self, from: data),
              treatment.id == id, treatment.isValid(at: now)
        else { return nil }
        return treatment
    }

    static func rejectionReason(_ message: [String: Any]) -> String {
        guard let data = message[WatchManualTreatmentMessageKey.treatment] as? Data else {
            return "invalidTreatment"
        }
        do {
            _ = try JSONDecoder().decode(WatchManualTreatment.self, from: data)
        } catch WatchManualTreatmentKind.DecodingError.unsupportedKind {
            return "unsupportedTreatmentKind"
        } catch { }
        return "invalidTreatment"
    }

    static func save(_ treatment: WatchManualTreatment, coreDataManager: CoreDataManager,
                     at now: Date = Date(), completion: @escaping (Outcome) -> Void) {
        guard treatment.isValid(at: now) else { completion(.invalid); return }
        let context = coreDataManager.mainManagedObjectContext
        context.perform {
            let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
            request.fetchLimit = 2
            request.predicate = NSPredicate(format: "watchSourceUUID == %@", treatment.id.uuidString)
            let existing: TreatmentEntry?
            do {
                let rows = try context.fetch(request)
                guard rows.count <= 1 else { completion(.invalid); return }
                existing = rows.first
            } catch {
                completion(.failed)
                return
            }

            let type: TreatmentType
            switch treatment.kind {
            case .insulin: type = .Insulin
            case .carbs, .rescueCarbs: type = .Carbs
            case .basalInjection: type = .BasalInjection
            }
            if let existing,
               (existing.treatmentType != type ||
                TherapyMetricsManager.isRescueCarbohydrate(existing) != (treatment.kind == .rescueCarbs) ||
                existing.value != treatment.amount || existing.date != treatment.recordedAt ||
                existing.treatmentdeleted) {
                // A receipt can be lost before the user edits or deletes the
                // intake. Acknowledge only the committed revision for this
                // Watch ID. Never restore the old amount, time or marker.
                if treatment.kind == .rescueCarbs, existing.treatmentType == .Carbs,
                   !existing.hasChanges, !existing.isDeleted,
                   let created = existing.createdAt, created >= treatment.recordedAt,
                   let modified = existing.modifiedAt, modified > created,
                   let store = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator {
                    let reader = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
                    reader.persistentStoreCoordinator = store
                    guard let rows = try? reader.fetch(request), rows.count == 1, let saved = rows.first,
                          saved.objectID == existing.objectID, saved.createdAt == created,
                          saved.modifiedAt == modified, saved.treatmentType == .Carbs,
                          saved.treatmentdeleted == existing.treatmentdeleted,
                          saved.value == existing.value, saved.date == existing.date,
                          saved.notes == existing.notes, saved.isWatchLocalOnly else {
                        completion(.failed)
                        return
                    }
                    completion(.alreadyStored)
                    return
                }
                completion(.invalid)
                return
            }
            if existing == nil {
                let entry = TreatmentEntry(date: treatment.recordedAt, value: treatment.amount,
                    treatmentType: type, nightscoutEventType: nil, enteredBy: "xDrip4iOS Watch",
                    nsManagedObjectContext: context)
                entry.watchSourceUUID = treatment.id.uuidString
                if treatment.kind == .rescueCarbs {
                    entry.notes = TherapyTreatment.rescueMarker
                    entry.mealKindRaw = TreatmentMealKind.fast.rawValue
                    entry.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.fast.durationMinutes)
                    entry.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
                }
                // Receipt on the phone is the first durable proof that this Watch
                // treatment was available to historical local forecasts.
                entry.createdAt = now
                entry.modifiedAt = now
            }

            // saveChanges() only saves the child context before returning. Its completion
            // variant confirms that the parent SQLite store has committed the entry.
            // Repeat that parent save for an existing row, too: a prior attempt may have
            // saved only the child before failing or before the phone was terminated.
            coreDataManager.saveChanges { stored in
                completion(stored ? (existing == nil ? .stored : .alreadyStored) : .failed)
            }
        }
    }
}

/// A durable receipt for the single reviewed Watch Log action. The marker is written before
/// the first phone insertion; its immutable payload survives an uncertain response and restart.
@MainActor final class WatchPenOperationLedger {
    private struct Record: Codable {
        let operation: WatchBolusOperation
        let pizzaEnabled: Bool
        let pizzaPercentageNow: Int
        let pizzaReminderMinutes: Int
        var stored: Bool

        var pizzaSettings: PizzaSplitSettings {
            PizzaSplitSettings(isEnabled: pizzaEnabled,
                percentageNow: pizzaPercentageNow, reminderMinutes: pizzaReminderMinutes)
        }
    }

    enum Reservation {
        case pending(PizzaSplitSettings)
        case stored
        case conflict
        case failed
    }

    private let directory: URL
    private let files: FileManager

    init(directory: URL? = nil, files: FileManager = .default) {
        self.files = files
        self.directory = directory ?? files.urls(for: .applicationSupportDirectory,
            in: .userDomainMask)[0].appendingPathComponent("PenDose/watch-operations", isDirectory: true)
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    private func read(_ id: UUID) throws -> Record? {
        let path = url(for: id)
        guard files.fileExists(atPath: path.path) else { return nil }
        return try JSONDecoder().decode(Record.self, from: Data(contentsOf: path))
    }

    private func write(_ record: Record) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path)
        let path = url(for: record.operation.operationID)
        try JSONEncoder().encode(record).write(to: path, options: .atomic)
        try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: path.path)
        let handle = try FileHandle(forWritingTo: path)
        handle.synchronizeFile()
        try handle.close()
    }

    func reserve(_ operation: WatchBolusOperation, pizzaSettings: PizzaSplitSettings) -> Reservation {
        do {
            if let prior = try read(operation.operationID) {
                guard prior.operation == operation else { return .conflict }
                return prior.stored ? .stored : .pending(prior.pizzaSettings)
            }
            // Legacy watches only sent a flag. New watches freeze both settings before
            // queueing. An invalid optional reminder must never drop an already taken dose.
            let frozen = operation.splitReminder
            let enabled = operation.pizzaReminderRequested && (frozen?.isValid ?? pizzaSettings.isEnabled)
            let record = Record(operation: operation,
                pizzaEnabled: enabled,
                pizzaPercentageNow: frozen?.percentageNow ?? pizzaSettings.percentageNow,
                pizzaReminderMinutes: frozen?.minutes ?? pizzaSettings.reminderMinutes, stored: false)
            try write(record)
            return .pending(record.pizzaSettings)
        } catch { return .failed }
    }

    func markStored(_ operation: WatchBolusOperation) -> Bool {
        do {
            guard var record = try read(operation.operationID), record.operation == operation else {
                return false
            }
            if record.stored { return true }
            record.stored = true
            try write(record)
            return true
        } catch { return false }
    }

    func lookup(_ id: UUID) -> (operation: WatchBolusOperation, stored: Bool)? {
        guard let record = try? read(id) else { return nil }
        return (record.operation, record.stored)
    }
}

/// Treatment revisions do not cover corrections to earlier CGM samples. Track
/// saves synchronously on the posting queue, without refetching hours of glucose
/// on each status update or passing managed objects between contexts.
final class WatchPenGlucoseRevision: @unchecked Sendable {
    private let lock = NSLock()
    private var revision = UUID()
    private var observers: [NSObjectProtocol] = []

    init(core: CoreDataManager) {
        for context in [core.mainManagedObjectContext, core.privateManagedObjectContext] {
            observers.append(NotificationCenter.default.addObserver(
                forName: .NSManagedObjectContextDidSave, object: context, queue: nil
            ) { [weak self] notification in
                guard let self, [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey].contains(where: {
                    (notification.userInfo?[$0] as? Set<NSManagedObject>)?.contains(where: { $0 is BgReading }) == true
                }) else { return }
                self.lock.lock()
                self.revision = UUID()
                self.lock.unlock()
            })
        }
    }

    var token: String {
        lock.lock()
        defer { lock.unlock() }
        return revision.uuidString
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}

/// Watch uses the existing phone calculator and logger, independent of whether Home is open.
@MainActor enum WatchPenPhoneService {
    private static weak var glucoseSource: CoreDataManager?
    private static var glucoseRevision: WatchPenGlucoseRevision?

    static var lowStatus: WatchLowStatus {
        let store = LowFollowUpStore.shared
        let check = store.pending.map {
            WatchLowCheck(id: $0.id, takenAt: $0.takenAt, dueAt: $0.dueAt, grams: $0.grams)
        }
        let now = Date()
        let facts = LowHelpMonitor.shared.facts(now: now)
        return WatchLowStatus(generatedAt: now, check: check, unavailable: store.unavailable,
                              lowAt: facts.low ? facts.reading?.date : nil,
                              lowMgdl: facts.low ? facts.reading?.mgdl : nil,
                              possibleDuplicate: store.possibleDuplicate,
                              reminderIsScheduled: store.reminderIsScheduled, watchReminders: store.watchReminders)
    }

    struct CalculationFailure: Error, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    enum LogOutcome: Equatable {
        case stored
        case invalidOperation
        case conflictingOperation
        case persistenceFailed
        case sourceUnavailable

        var isStored: Bool { self == .stored }
        var wireError: String {
            switch self {
            case .stored: return ""
            case .invalidOperation: return "invalidOperation"
            case .conflictingOperation: return "conflictingOperation"
            case .persistenceFailed: return "persistenceFailed"
            case .sourceUnavailable: return "sourceUnavailable"
            }
        }
    }

    private enum PersistedMatch { case none, exact, conflict, readFailed }

    nonisolated static func profileSignature(_ profile: PenDoseProfile) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard profile.isConfirmed, let data = try? encoder.encode(profile) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func profileSettings() -> WatchPenProfileSettings? {
        let profile = PenDoseProfile.load()
        let signature = profileSignature(profile)
        guard profile.isConfirmed, profile.settings.isValid, !signature.isEmpty else { return nil }
        let pizza = PizzaSplitSettings.load()
        return WatchPenProfileSettings(penStepUnits: profile.settings.penStepUnits,
            maximumUnits: profile.settings.maximumSuggestionUnits, profileSignature: signature,
            splitEnabled: pizza.isEnabled,
            splitReminder: pizza.isEnabled ? WatchSplitReminder(minutes: pizza.reminderMinutes,
                percentageNow: pizza.percentageNow) : nil)
    }

    /// Identify schedule slots, even if adjacent slots happen to have identical values.
    nonisolated static func activePeriod(_ profile: PenDoseProfile, at date: Date,
                                         calendar: Calendar = .current) -> String {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let ratio = profile.settings.carbohydrateRatios.last { $0.startMinute <= minute }?.startMinute
        let target = profile.settings.targetsMmol.last { $0.startMinute <= minute }?.startMinute
        let day = calendar.startOfDay(for: date).timeIntervalSince1970
        return "\(day)|\(calendar.timeZone.secondsFromGMT(for: date))|\(ratio ?? -1)|\(target ?? -1)"
    }

    /// The Watch can expire a result at the first schedule boundary even if the
    /// phone sleeps. The result is only current for one minute.
    nonisolated static func expiry(for profile: PenDoseProfile, calculatedAt: Date,
                                   glucoseAt: Date?, calendar: Calendar = .current) -> Date {
        guard let glucoseAt, let minute = calendar.dateInterval(of: .minute, for: calculatedAt)
        else { return calculatedAt }
        let limit = min(calculatedAt.addingTimeInterval(WatchPenCalculationResponse.maximumAge),
                        glucoseAt.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge))
        if minute.end < limit,
           activePeriod(profile, at: minute.end, calendar: calendar) !=
            activePeriod(profile, at: calculatedAt, calendar: calendar) { return minute.end }
        return limit
    }

    static func dataSignature(coreDataManager: CoreDataManager) -> String {
        if glucoseSource !== coreDataManager {
            glucoseSource = coreDataManager
            glucoseRevision = WatchPenGlucoseRevision(core: coreDataManager)
        }
        let therapy = TherapyMetricsManager.shared
        let pizza = PizzaSplitSettings.load()
        let latest = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadingSnapshots(limit: 1, fromDate: nil, forSensor: nil,
                ignoreRawData: true, ignoreCalculatedValue: false).first
        let profile = PenDoseProfile.load()
        let plan = WalkPlanStore.shared.diary.plan
        let now = Date()
        let walk = plan?.isCurrent(at: now) == true ? plan?.id.uuidString : nil
        let low = LowFollowUpStore.shared
        let followUp = [low.pending?.id ?? "", String(low.pending?.revision.timeIntervalSince1970 ?? 0),
                        String(LowHelpMonitor.shared.facts(now: now).priority)].joined(separator: "|")
        let input = [profileSignature(profile), activePeriod(profile, at: now), walk ?? "", followUp,
            glucoseRevision?.token ?? "",
            String(therapy.treatmentChangeRevision),
            String(therapy.forecastInputChangeRevision),
            String(therapy.hasUncommittedForecastInputChanges),
            GlucoseForecastDataAdapter.presentationInputSignature(horizonMinutes: 120),
            String(pizza.isEnabled), String(pizza.percentageNow), String(pizza.reminderMinutes),
            latest?.id ?? "", String(latest?.timeStamp.timeIntervalSince1970 ?? 0),
            String(latest?.finalValue ?? 0), latest?.sensorID ?? ""].joined(separator: "|")
        return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func calculate(_ request: WatchPenCalculationRequest,
                          coreDataManager: CoreDataManager,
                          ledger: WatchPenOperationLedger? = nil,
                          confirmedReading: (UUID) -> Bool = { _ in false },
                          profileProvider: @escaping () -> PenDoseProfile = { PenDoseProfile.load() },
                          sourceReadyOverride: (() -> Bool)? = nil,
                          snapshotProvider: ((Date, Bool) async -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason>)? = nil,
                          dataSignatureProvider: (() -> String)? = nil,
                          forecastDefaults: UserDefaults = .standard) async
        -> Result<WatchPenCalculationResponse, CalculationFailure> {
        guard request.carbohydrateGrams.isFinite,
              (0...500).contains(request.carbohydrateGrams),
              let mealKind = TreatmentMealKind(rawValue: request.mealKindRaw) else {
            return .failure(.init("Indtast en gyldig mængde kulhydrat og madtype."))
        }
        let ledger = ledger ?? WatchPenOperationLedger()
        func unresolved() -> (treatments: [UUID], readings: [UUID]) {
            let treatments = request.pendingTreatmentIDs.filter { id in
                guard let entry = ledger.lookup(id) else {
                    return !legacyWatchTreatmentIsStored(id, coreDataManager: coreDataManager)
                }
                if entry.stored { return false }
                guard case .exact = persistedMatch(entry.operation,
                    coreDataManager: coreDataManager) else { return true }
                return !ledger.markStored(entry.operation)
            }
            return (treatments, request.pendingReadingIDs.filter { !confirmedReading($0) })
        }
        // Interactive Watch queue sends and this request may overtake one another. Give the
        // existing durable phone receipts a brief chance to arrive, without assuming delivery.
        var pending = unresolved()
        for _ in 0..<8 where !pending.treatments.isEmpty || !pending.readings.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
            pending = unresolved()
        }
        guard pending.treatments.isEmpty else {
            return .failure(.init("Ventende behandlinger på uret er ikke bekræftet gemt på iPhone."))
        }
        guard pending.readings.isEmpty else {
            return .failure(.init("Nyere Watch-CGM er endnu ikke bekræftet gemt på iPhone."))
        }
        let profile = profileProvider()
        let profileID = profileSignature(profile)
        guard profile.isConfirmed, profile.settings.isValid,
              !profileID.isEmpty, profileID == request.profileSignature else {
            return .failure(.init("Doseringsprofilen er ændret eller ikke bekræftet. Synkronisér uret og prøv igen."))
        }
        let signature = dataSignatureProvider ?? { dataSignature(coreDataManager: coreDataManager) }
        let before = signature()
        let calculator = PenDoseCalculatorViewModel(coreDataManager: coreDataManager,
            profileProvider: profileProvider, sourceReadyOverride: sourceReadyOverride,
            snapshotProvider: snapshotProvider, forecastDefaults: forecastDefaults)
        calculator.carbohydratesText = String(request.carbohydrateGrams)
        calculator.mealKind = mealKind
        guard request.hasExplicitMealChoice, let split = request.splitRequested,
              !split || calculator.showsSplitChoice else {
            return .failure(.init("Tjek deling på iPhone, og beregn igen."))
        }
        calculator.chooseMealSplit(split)
        await calculator.calculate()
        let after = signature()
        guard before == after,
              profileID == profileSignature(profileProvider()) else {
            return .failure(.init("Beregningsgrundlaget ændrede sig. Tryk Beregn igen."))
        }
        if let newestWatchReading = request.latestWatchReadingAt {
            guard newestWatchReading <= Date().addingTimeInterval(60),
                  let received = calculator.latestGlucoseDate,
                  received.addingTimeInterval(1) >= newestWatchReading else {
                return .failure(.init("Nyere Watch-CGM er endnu ikke behandlet på iPhone."))
            }
        }
        var response = calculator.watchResponse(requestID: request.requestID,
            profileSignature: profileID, dataSignature: after)
        response.splitRequested = split
        response.validUntil = expiry(for: profile, calculatedAt: response.calculatedAt,
                                     glucoseAt: response.glucoseMeasuredAt)
        return .success(response)
    }

    static func log(_ operation: WatchBolusOperation,
                    coreDataManager: CoreDataManager,
                    ledger: WatchPenOperationLedger? = nil,
                    journal: PenDoseLogJournal? = nil,
                    metadataStore: MealPlanMetadataStore? = nil,
                    sourceReadyOverride: (() -> Bool)? = nil,
                    now: Date = .now) -> LogOutcome {
        let ledger = ledger ?? WatchPenOperationLedger()
        let journal = journal ?? .shared
        let metadataStore = metadataStore ?? .shared
        guard operation.isValid(at: now),
              operation.operationID != operation.insulinID,
              operation.operationID != operation.carbsID,
              operation.insulinID != operation.carbsID,
              let mealKind = TreatmentMealKind(rawValue: operation.mealKindRaw) else {
            return .invalidOperation
        }
        let settings = PenDoseProfile.load().settings
        let pizza = PizzaSplitSettings.load()
        switch ledger.reserve(operation, pizzaSettings: pizza) {
        case .stored: return .stored
        case .conflict: return .conflictingOperation
        case .failed: return .persistenceFailed
        case .pending(let storedPizza):
            let logOperation = PenDoseLogOperation(bolusUUID: operation.insulinID.uuidString,
                mealUUID: operation.carbsID.uuidString)
            switch persistedMatch(operation, coreDataManager: coreDataManager) {
            case .exact:
                // A prior attempt may have committed the treatments but ended before
                // its existing meal reminder refresh. Reconcile the staged frozen meal
                // metadata without writing either treatment again.
                if operation.carbohydrateGrams > 0,
                   let warning = MealPlanReminderCoordinator.refresh(
                    coreDataManager: coreDataManager,
                    mealUUID: operation.carbsID.uuidString,
                    confirmedAt: operation.recordedAt, now: now,
                    store: metadataStore, onIssue: MealReminderIssueCenter.report) {
                    MealReminderIssueCenter.report(warning)
                }
                return ledger.markStored(operation) ? .stored : .persistenceFailed
            case .conflict:
                return .conflictingOperation
            case .readFailed:
                return .persistenceFailed
            case .none:
                break
            }
            let defaults = UserDefaults.standard
            guard sourceReadyOverride?() ?? TherapyMetricsManager.doseSourceIsReady(
                defaults.dataFlowPolicy,
                cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults) else {
                return .sourceUnavailable
            }
            let result = PenDoseTreatmentLogger.log(coreDataManager: coreDataManager,
                insulinUnits: operation.insulinUnits,
                carbohydrateGrams: operation.carbohydrateGrams,
                mealKind: mealKind, plannedDate: nil, operation: logOperation,
                now: operation.recordedAt, knownAt: now, journal: journal,
                penSettings: settings,
                frozenPenStepUnits: operation.penStepUnits,
                frozenMaximumUnits: operation.maximumUnits,
                enteredBy: "xDrip4iOS Watch",
                manualWithoutCurrentSuggestion: operation.manualWithoutCurrentSuggestion,
                pizzaSettings: storedPizza,
                metadataStore: metadataStore,
                onReminderIssue: MealReminderIssueCenter.report,
                allowsMealQuietStart: mealQuietStartIsAllowed(operation, coreDataManager: coreDataManager, at: now))
            switch result {
            case .success(let receipt):
                guard case .exact = persistedMatch(operation, coreDataManager: coreDataManager) else {
                    return .persistenceFailed
                }
                guard ledger.markStored(operation) else { return .persistenceFailed }
                if let warning = receipt.reminderWarning { MealReminderIssueCenter.report(warning) }
                return .stored
            case .failure(.invalidInput): return .invalidOperation
            case .failure(.storageFailed), .failure(.metadataFailed): return .persistenceFailed
            }
        }
    }

    private static func mealQuietStartIsAllowed(_ operation: WatchBolusOperation,
                                                coreDataManager: CoreDataManager, at now: Date) -> Bool {
        // An empty Watch outbox also follows permanent rejection. Read actual phone
        // glucose instead of treating queue removal as a successful CGM receipt.
        var latestPhoneReadingAt: Date?
        if operation.allowsMealQuietStart == true, operation.latestWatchReadingAt != nil,
           let latest = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadingSnapshots(limit: 1, fromDate: nil, forSensor: nil,
                ignoreRawData: true, ignoreCalculatedValue: true).first,
           latest.isValidForDownstream {
            latestPhoneReadingAt = latest.timeStamp
        }
        return operation.mayStartMealQuiet(at: now, latestPhoneReadingAt: latestPhoneReadingAt,
            phoneOwnsSensor: LibreWatchSessionStore.loadOwnership() == .iphone)
    }

    private static func persistedMatch(_ operation: WatchBolusOperation,
                                       coreDataManager: CoreDataManager) -> PersistedMatch {
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator else {
            return .readFailed
        }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var match: PersistedMatch = .readFailed
        context.performAndWait {
            let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
            request.predicate = NSPredicate(format: "localTreatmentUUID IN %@",
                [operation.insulinID.uuidString, operation.carbsID.uuidString])
            guard let rows = try? context.fetch(request) else { return }
            if rows.isEmpty { match = .none; return }
            let expected = (operation.insulinUnits > 0 ? 1 : 0) +
                (operation.carbohydrateGrams > 0 ? 1 : 0)
            guard rows.count == expected else { match = .conflict; return }
            let insulin = rows.filter { $0.localTreatmentUUID == operation.insulinID.uuidString }
            let carbs = rows.filter { $0.localTreatmentUUID == operation.carbsID.uuidString }
            let insulinMatches = insulin.count == (operation.insulinUnits > 0 ? 1 : 0) &&
                insulin.allSatisfy { $0.treatmentType == .Insulin && !$0.treatmentdeleted &&
                    $0.value == operation.insulinUnits && $0.date == operation.recordedAt }
            let carbsMatches = carbs.count == (operation.carbohydrateGrams > 0 ? 1 : 0) &&
                carbs.allSatisfy { $0.treatmentType == .Carbs && !$0.treatmentdeleted &&
                    $0.value == operation.carbohydrateGrams && $0.date == operation.recordedAt &&
                    $0.mealKindRaw == operation.mealKindRaw }
            match = insulinMatches && carbsMatches ? .exact : .conflict
        }
        return match
    }

    private static func legacyWatchTreatmentIsStored(_ id: UUID,
                                                      coreDataManager: CoreDataManager) -> Bool {
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator else {
            return false
        }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var stored = false
        context.performAndWait {
            let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
            request.predicate = NSPredicate(format: "watchSourceUUID == %@", id.uuidString)
            guard let rows = try? context.fetch(request), rows.count == 1 else { return }
            stored = rows[0].treatmentType == .Insulin || rows[0].treatmentType == .Carbs
        }
        return stored
    }

    /// A Watch CGM payload is reconciled only after the validated reading reached SQLite.
    /// The application's main context may already contain a row while its parent save is
    /// still pending or has failed, so it cannot prove durability for a dose snapshot.
    static func durablyStoredWatchReading(_ id: UUID, sensorID: String,
                                          coreDataManager: CoreDataManager) -> Bool {
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator else {
            return false
        }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var stored = false
        context.performAndWait {
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@ AND sensor.id == %@",
                id.uuidString, sensorID)
            request.fetchLimit = 1
            guard let reading = try? context.fetch(request).first else { return }
            stored = reading.isValidForDownstream
        }
        return stored
    }
}

/// Reuses only the settings identity, not a dose or a transport result. All inputs are
/// captured before decoding; an unrelated defaults notification needs no JSON/hash work.
struct WatchPenConfigurationSignatureCache {
    private struct Inputs: Equatable {
        let profileData: Data?
        let pizza: PizzaSplitSettings
    }

    private var cached: (inputs: Inputs, signature: String)?
    private let profileSignature: (PenDoseProfile) -> String

    init(profileSignature: @escaping (PenDoseProfile) -> String = WatchPenPhoneService.profileSignature) {
        self.profileSignature = profileSignature
    }

    mutating func signature(defaults: UserDefaults = .standard) -> String {
        let inputs = Inputs(profileData: defaults.data(forKey: PenDoseProfile.storageKey),
                            pizza: PizzaSplitSettings.load(defaults: defaults))
        if let cached, cached.inputs == inputs { return cached.signature }
        let signature = [profileSignature(PenDoseProfile.load(data: inputs.profileData)),
            String(inputs.pizza.isEnabled), String(inputs.pizza.percentageNow),
            String(inputs.pizza.reminderMinutes)].joined(separator: "|")
        cached = (inputs, signature)
        return signature
    }
}

// WatchConnectivity delegate callbacks can trigger async AGP generation
// mutable watch payloads are still committed back on the main queue
final class WatchManager: NSObject, ObservableObject, @unchecked Sendable {
    // MARK: - private properties

    /// a watch connectivity session instance
    private var session: WCSession

    /// prevents duplicate activate calls while WatchConnectivity is already processing one
    private let sessionActivationLock = NSLock()
    private var sessionActivationRequested = false

    /// a BgReadingsAccessor instance
    private var bgReadingsAccessor: BgReadingsAccessor

    /// a SensorsAccessor instance
    private var sensorsAccessor: SensorsAccessor

    /// Supplies the exact active iPhone calibration used for direct Watch display.
    private var calibrationsAccessor: CalibrationsAccessor

    /// a coreDataManager instance (must be passed from RVC in the initializer)
    private var coreDataManager: CoreDataManager

    /// NightscoutSyncManager instance
    private var nightscoutSyncManager: NightscoutSyncManager

    /// Releases/resumes the exact active Libre transmitter during a Watch hand-off.
    private var bluetoothPeripheralManager: BluetoothPeripheralManager

    private var libreWatchDirectSession: LibreWatchDirectSession?
    private var libreWatchOwnership: LibreWatchOwnership = .iphone
    private var libreWatchCalibrationSnapshot: LibreWatchCalibrationSnapshot?
    private var libreWatchReadingAcceptance = LibreWatchReadingAcceptancePolicy()
    private var libreWatchDiagnosticReceipts = LibreWatchSessionStore.loadDiagnosticReceipts()
    private var libreWatchObservers: [NSObjectProtocol] = []
    private let offlinePhoneRelease = LibreWatchOfflinePhoneReleaseCoordinator()
    private var phoneReturnCheck = LibrePhoneReturnCheck.load()
    private var requestedProofRefresh: UUID?
    private var lastPenConfigurationSignature = ""
    // Seeded before observer registration, then accessed by its MainActor callback.
    private var penConfigurationSignatureCache = WatchPenConfigurationSignatureCache()
    private var mealQuietState: MealQuietSyncState?

    /// Statistics manager used to build compact AGP backgrounds for the Watch chart
    private var statisticsManager: StatisticsManager

    /// hold the current watch status model
    private var status = WatchStatus()

    /// hold the current watch BG readings model
    private var bgReadings = WatchBgReadings()

    /// hold the current AGP chart background model
    private var agp = WatchAGP()

    /// keep track of when we last forced a complication update from within the code
    private var lastForcedComplicationUpdateTimeStamp: Date = .distantPast

    /// Sends CareLink connection and pump-status transitions without waiting for the next glucose reading.
    private var careLinkStatusObserver: AnyCancellable?
    private var alarmSnapshotUpdatePending = false
    private let handoffSnapshotCache = LibreWatchHandoffSnapshotCache()
    private var forcedComplicationPending = false
    /// Preserve the upstream snapshot through our coalesced status delivery.
    private var pendingTherapyMetrics: TherapyMetricsSnapshot?
    private var lastSessionSentRevision: UInt64?
    private var lastSessionSendUptime: TimeInterval = -.infinity

    private let agpCalculationGate = AGPCalculationGate()
    private lazy var phoneRefresh = WatchPhoneRefreshService(
        schedule: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) },
        build: { [weak self] streams, request, complete in
            guard let self else { complete([:]); return }
            var result: [String: Any] = [:]
            if streams.contains("status") {
                self.status = self.currentStatus(therapyMetrics: self.pendingTherapyMetrics)
                self.pendingTherapyMetrics = nil
                var status = self.status.asDictionary ?? [:]
                if let settings = WatchPenPhoneService.profileSettings() {
                    status[WatchPenMessageKey.profileAvailable] = true
                    status[WatchPenMessageKey.profileSettings] = [
                        "penStepUnits": settings.penStepUnits,
                        "maximumUnits": settings.maximumUnits,
                        "profileSignature": settings.profileSignature,
                        "splitEnabled": settings.splitEnabled == true
                    ] as [String: Any]
                } else {
                    status[WatchPenMessageKey.profileAvailable] = false
                }
                // WatchPhoneRefreshService invokes the snapshot builder on main.
                status[WatchPenMessageKey.dataSignature] = MainActor.assumeIsolated {
                    WatchPenPhoneService.dataSignature(coreDataManager: self.coreDataManager)
                }
                let low: String? = MainActor.assumeIsolated { WatchPenPhoneService.lowStatus.encoded }
                if let low { status[WatchLowStatus.key] = low }
                result["status"] = status
                if self.status.libreAlarmSettings?.revision != self.handoffSnapshotCache.snapshot?.alarmSettings?.revision {
                    self.sendLibreWatchSession()
                }
            }
            if streams.contains("bgReadings") {
                self.bgReadings = self.currentBgReadings()
                result["bgReadings"] = self.bgReadings.asDictionary
            }
            guard streams.contains("agp"), let start = request["visibleStartDate"] as? Double,
                  let end = request["visibleEndDate"] as? Double else { complete(result); return }
            let requestID = request["agpRequestID"] as? Double ?? 0
            let started = self.agpCalculationGate.start(base: result, calculate: { finished in
                Task { [weak self] in
                    guard let self else {
                        DispatchQueue.main.async { finished(nil) }
                        return
                    }
                    let agp = await self.currentAGP(requestID: requestID,
                        visibleStartDate: Date(timeIntervalSince1970: start), visibleEndDate: Date(timeIntervalSince1970: end))
                    DispatchQueue.main.async { finished(agp.asDictionary) }
                }
            }, complete: complete)
            if !started {
                WatchDeliveryEvidenceStore.shared.recordTransport(stream: .agp,
                    action: "calculationAlreadyRunning")
            }
        },
        generation: { [weak self] in WatchPhoneSnapshotStore.nextGeneration(sessionID: self?.libreWatchDirectSession?.id) },
        sessionScope: { [weak self] in self?.libreWatchDirectSession?.id.uuidString ?? "phone" },
        controlSnapshot: { [weak self] in
            guard let self, let snapshot = self.handoffSnapshotCache.current(session: self.libreWatchDirectSession,
                calibration: self.libreWatchCalibrationSnapshot, ownership: self.libreWatchOwnership,
                delegation: LibreWatchAlarmStore.delegation(),
                offlineTakeoverOfferID: self.libreWatchOwnership == .iphone ? LibreWatchSessionStore.loadOfflineTakeoverOfferID() : nil,
                ownershipRevision: LibreWatchSessionStore.loadOwnershipRevision(),
                offlineTakeoverReceipt: self.currentOfflineTakeoverReceipt()) else { return [:] }
            return LibreWatchHandoffSnapshotCache.payload(snapshot) ?? [:]
        },
        publishContext: { [weak self] in self?.publishPhoneSnapshotContext($0) ?? false },
        sendPush: { [weak self] payload, completion in
            guard let self else { completion(false, false); return }
            self.sendPhoneSnapshotPush(payload, completion: completion)
        },
        event: { stream, outcome in
            let category: WatchDeliveryEvidenceStream = stream == "agp" ? .agp : (stream == "bgReadings" ? .graph : .status)
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: category, action: outcome)
        })

    /// for logging
    private var log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryWatchManager)

    // MARK: - intializer

    init(
        coreDataManager: CoreDataManager,
        nightscoutSyncManager: NightscoutSyncManager,
        bluetoothPeripheralManager: BluetoothPeripheralManager,
        session: WCSession = .default
    ) {
        // set coreDataManager and bgReadingsAccessor
        self.coreDataManager = coreDataManager
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        self.sensorsAccessor = SensorsAccessor(coreDataManager: coreDataManager)
        self.calibrationsAccessor = CalibrationsAccessor(coreDataManager: coreDataManager)
        self.nightscoutSyncManager = nightscoutSyncManager
        self.bluetoothPeripheralManager = bluetoothPeripheralManager
        self.statisticsManager = StatisticsManager(coreDataManager: coreDataManager)

        self.session = session

        super.init()

        let recoveredOfflineRevocation = LibreWatchOfflinePhoneReleaseCoordinator.recoverInterruptedRevocation(
            session: LibreWatchSessionStore.loadSession())
        let persistedOwnership = LibreWatchSessionStore.loadOwnership()
        let startupDecision = LibreWatchPhoneStartupDecision.resolve(
            persistedOwnership: persistedOwnership,
            persistedSession: LibreWatchSessionStore.loadSession(),
            activeSensorUID: UserDefaults.standard.libreSensorUID,
            activePatchInfo: UserDefaults.standard.librePatchInfo
        )
        libreWatchDirectSession = startupDecision.session
        libreWatchOwnership = startupDecision.ownership
        libreWatchCalibrationSnapshot = LibreWatchSessionStore.loadCalibration()
        if persistedOwnership != startupDecision.ownership {
            LibreWatchSessionStore.saveOwnership(startupDecision.ownership)
        }
        libreWatchReadingAcceptance.reset(
            for: libreWatchOwnership == .watch ? libreWatchDirectSession?.id : nil
        )
        if startupDecision.phoneConnectionIsBlocked {
            // An interrupted return remains owned by Watch. Its former cutoff must not
            // authorize delayed data after a later, unrelated return.
            cancelLibreWatchReleaseReceipt()
        } else {
            _ = currentLibreWatchReleaseReceipt()
        }

        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: CGMLibre2Transmitter.directFrameProcessed, object: nil, queue: .main
        ) { [weak self] notification in self?.confirmDirectPhoneReading(notification) })

        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: .libreWatchDirectSessionPrepared,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let session = notification.object as? LibreWatchDirectSession else { return }
            self?.storeAndSendLibreWatchSession(session)
        })

        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: .libreWatchDirectOwnershipForcedToPhone,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.cancelLibreWatchReleaseReceipt()
            self.retireOfflineTakeoverAuthority()
            if let session = self.libreWatchDirectSession {
                self.beginPhoneReturnCheck(sessionID: session.id, requestID: UUID())
            }
            self.setLibreWatchOwnership(.iphone)
            self.sendLibreWatchSession()
        })

        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.sendLibreWatchSession()
        })

        for name in [Notification.Name("xDripWalkPlanDidChange"), LowFollowUpStore.changed,
                     UIApplication.significantTimeChangeNotification] {
            libreWatchObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false)
            })
        }
        lastPenConfigurationSignature = penConfigurationSignature()
        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard,
            queue: nil) { [weak self] _ in
            // UserDefaults may post on a worker while main waits for that worker.
            // A main OperationQueue observer would block the posting thread.
            Task { @MainActor [weak self] in
                guard let self else { return }
                let signature = self.penConfigurationSignature()
                guard signature != self.lastPenConfigurationSignature else { return }
                self.lastPenConfigurationSignature = signature
                self.processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false)
            }
        })
        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: TherapyMetricsManager.changed, object: nil, queue: .main) { [weak self] _ in
            self?.processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false)
        })

        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name("xdrip.mealQuiet.changed"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.publishMealQuietState() }
        })
        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: DiscreetAlertPeriod.changed, object: nil, queue: .main) { [weak self] _ in
            self?.publishDiscreetPeriod()
        })
        Task { @MainActor [weak self] in self?.publishMealQuietState() }
        publishDiscreetPeriod()

        if let transmitter = bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter {
            if recoveredOfflineRevocation, let libreWatchDirectSession {
                // The transmitter may have been constructed from the interrupted old
                // owner before this manager repaired it. Resume its existing native path.
                _ = transmitter.returnSensorToPhone(sessionID: libreWatchDirectSession.id)
            }
            if startupDecision.phoneConnectionIsBlocked, let libreWatchDirectSession {
                transmitter.restoreWatchOwnership(libreWatchDirectSession)
            }
            if let currentSession = transmitter.prepareCurrentSensorForWatch() {
                libreWatchDirectSession = currentSession
            }
        }

        if WCSession.isSupported() {
            session.delegate = self
            activateSessionIfNeeded()
        }

        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: SelectiveAlarmSilence.changed, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in self?.scheduleAlarmSettingsUpdate() })

        // add observer to sync to the watch once the device status was updated
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nightscoutDeviceStatusWasUpdated.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue, options: .new, context: nil)
        libreWatchObservers.append(NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: coreDataManager.mainManagedObjectContext, queue: .main
        ) { [weak self] notification in
            let changed = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey].flatMap {
                Array(notification.userInfo?[$0] as? Set<NSManagedObject> ?? [])
            }
            if changed.contains(where: { ["AlertEntry", "AlertType", "SnoozeParameters"].contains($0.entity.name ?? "") }) {
                self?.scheduleAlarmSettingsUpdate()
            }
        })

        careLinkStatusObserver = CareLinkAccountState.shared.$snapshot
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard UserDefaults.standard.followerDataSourceType == .careLink else { return }
                self?.processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false)
            }

        processWatchUpdate(updateTypes: [.status, .bgReadings], forceComplicationUpdate: false)
    }

    // MARK: - overriden functions

    /// when one of the observed settings get changed, possible actions to take
    override public func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if let keyPath = keyPath {
            if let keyPathEnum = UserDefaults.Key(rawValue: keyPath) {
                switch keyPathEnum {
                case .snoozeAllAlertsUntilDate:
                    DispatchQueue.main.async { [weak self] in self?.scheduleAlarmSettingsUpdate() }
                case UserDefaults.Key.nightscoutDeviceStatusWasUpdated:
                    // only ejecute if the key was set to true (to avoid a get-set loop)
                    // if so, process the watch state and set it back to false
                    if UserDefaults.standard.nightscoutDeviceStatusWasUpdated {
                        DispatchQueue.main.async { [weak self] in
                            self?.processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false)
                        }
                        UserDefaults.standard.nightscoutDeviceStatusWasUpdated = false
                    }
                default:
                    break
                }
            }
        }
    }

    // MARK: - private functions

    private enum WatchUpdateType: Hashable {
        case status
        case bgReadings
        case agp
    }

    private func penConfigurationSignature() -> String {
        penConfigurationSignatureCache.signature()
    }

    private func activateSessionIfNeeded() {
        sessionActivationLock.lock()
        let shouldActivate = !sessionActivationRequested
        sessionActivationRequested = true
        sessionActivationLock.unlock()

        if shouldActivate {
            session.activate()
        }
    }

    private func completeSessionActivationRequest() {
        sessionActivationLock.lock()
        sessionActivationRequested = false
        sessionActivationLock.unlock()
    }

    private func processWatchUpdate(updateTypes: Set<WatchUpdateType>, forceComplicationUpdate: Bool, therapyMetrics: TherapyMetricsSnapshot? = nil) {
        // KVO and WatchConnectivity may enter on a background queue. Status providers
        // and UI-owned state are read on main without blocking the notifying writer.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.processWatchUpdate(updateTypes: updateTypes, forceComplicationUpdate: forceComplicationUpdate, therapyMetrics: therapyMetrics)
            }
            return
        }
        if updateTypes.contains(.status) {
            pendingTherapyMetrics = therapyMetrics
        }
        forcedComplicationPending = forcedComplicationPending || forceComplicationUpdate
        phoneRefresh.changed(Set(updateTypes.map { type in
            switch type { case .status: return "status"; case .bgReadings: return "bgReadings"; case .agp: return "agp" }
        }))
    }

    private func currentBgReadings() -> WatchBgReadings {
        // create two simple arrays to send to the watch. One with the bg values in mg/dL and another with the corresponding timestamps
        // this is needed due to the not being able to pass structs that are not codable/hashable
        let hoursOfBgReadingsToSend: Double = 12

        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl

        let bgReadingSnapshots = bgReadingsAccessor.getWatchBgReadingSnapshots(fromDate: .now.addingTimeInterval(-3600 * hoursOfBgReadingsToSend))

        let slopeOrdinal: Int = !bgReadingSnapshots.isEmpty ? bgReadingSnapshots[0].slopeOrdinal : 1

        var previousValueInUserUnit = 0.0
        var actualValueInUserUnit = 0.0
        var deltaValueInUserUnit = 0.0

        // add delta if available
        if bgReadingSnapshots.count > 1 {
            previousValueInUserUnit = bgReadingSnapshots[1].finalValue.mgDlToMmol(mgDl: isMgDl)
            actualValueInUserUnit = bgReadingSnapshots[0].finalValue.mgDlToMmol(mgDl: isMgDl)

            // if the values are in mmol/L, then round them to the nearest decimal point in order to get the same precision out of the next operation
            if !isMgDl {
                previousValueInUserUnit = (previousValueInUserUnit * 10).rounded() / 10
                actualValueInUserUnit = (actualValueInUserUnit * 10).rounded() / 10
            }

            deltaValueInUserUnit = actualValueInUserUnit - previousValueInUserUnit
        }

        var bgReadingValues: [Double] = []
        var bgReadingDatesAsDouble: [Double] = []

        for bgReading in bgReadingSnapshots {
            bgReadingValues.append(bgReading.finalValue)
            bgReadingDatesAsDouble.append(bgReading.timeStamp.timeIntervalSince1970)
        }

        return WatchBgReadings(generatedAt: Date().timeIntervalSince1970, hoursIncluded: hoursOfBgReadingsToSend, bgReadingValues: bgReadingValues, bgReadingDatesAsDouble: bgReadingDatesAsDouble, slopeOrdinal: slopeOrdinal, deltaValueInUserUnit: deltaValueInUserUnit)
    }

    private func currentStatus(therapyMetrics: TherapyMetricsSnapshot? = nil) -> WatchStatus {
        var status = WatchStatus()
        status.mealQuietState = mealQuietState

        if let session = libreWatchDirectSession {
            status.libreAlarmSettings = AlertManager.makeLibreWatchAlarmSettings(session: session, coreDataManager: coreDataManager)
        }

        status.generatedAt = Date().timeIntervalSince1970
        status.isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        status.urgentLowLimitInMgDl = UserDefaults.standard.urgentLowMarkValue
        status.lowLimitInMgDl = UserDefaults.standard.lowMarkValue
        status.highLimitInMgDl = UserDefaults.standard.highMarkValue
        status.urgentHighLimitInMgDl = UserDefaults.standard.urgentHighMarkValue
        status.activeSensorDescription = UserDefaults.standard.activeSensorDescription
        if UserDefaults.standard.isMaster {
            // Use the selected transmitter, not an inactive Anubis saved in the device list.
            coreDataManager.mainManagedObjectContext.performAndWait {
                let peripheral = BLEPeripheralAccessor(coreDataManager: coreDataManager)
                    .getBLEPeripherals()
                    .first(where: { $0.shouldconnect && $0.dexcomG5 != nil })
                if peripheral?.dexcomG5?.isAnubis == true {
                    status.activeSensorDescription = DexcomProductNameResolver.anubisTitle
                }
            }
        }
        status.preferSensorCountdown = UserDefaults.standard.preferSensorCountdown
        status.isMaster = UserDefaults.standard.isMaster
        status.followerDataSourceTypeRawValue = UserDefaults.standard.followerDataSourceType.rawValue
        status.followerBackgroundKeepAliveTypeRawValue = UserDefaults.standard.followerBackgroundKeepAliveType.rawValue
        status.followerConnectionStatusRawValue = UserDefaults.standard.followerDataSourceType == .careLink
            ? CareLinkAccountState.shared.snapshot.status.rawValue
            : nil
        status.keepAliveIsDisabled = !UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType == .disabled

        if let sensorStartDate = UserDefaults.standard.activeSensorStartDate {
            status.sensorStartedAt = sensorStartDate.timeIntervalSince1970
            let minutes = Calendar.current.dateComponents([.minute], from: sensorStartDate, to: .now).minute ?? 0
            status.sensorAgeInMinutes = Double(minutes)
        } else {
            status.sensorAgeInMinutes = 0
        }

        status.sensorMaxAgeInMinutes = (UserDefaults.standard.activeSensorMaxSensorAgeInDays ?? 0) * 24 * 60

        if status.isMaster,
           UserDefaults.standard.showSensorNoise,
           let activeSensor = sensorsAccessor.fetchActiveSensor(),
           activeSensor.noiseAlgorithmVersion == ConstantsSensorNoise.algorithmVersion,
           let latestReadingAt = activeSensor.noiseLatestReadingAt {
            let readingAge = Date().timeIntervalSince(latestReadingAt)

            if readingAge >= -TimeInterval(minutes: 5),
               readingAge <= ConstantsSensorNoise.rootWarningFreshness {
                let rawSensorNoiseState = SensorNoiseState(rawValue: activeSensor.noiseStateRaw) ?? .collecting
                status.sensorNoiseStateRawValue = Int(
                    ConstantsSensorNoise.displayState(
                        rawState: rawSensorNoiseState,
                        shortTermNoise: activeSensor.shortTermNoise?.doubleValue,
                        longTermNoise: activeSensor.longTermNoise?.doubleValue,
                        sensitivity: UserDefaults.standard.sensorNoiseSensitivity
                    ).rawValue
                )
            }
        }

        // let's set the state values if we're using a heartbeat
        if let timeStampOfLastHeartBeat = UserDefaults.standard.timeStampOfLastHeartBeat?.timeIntervalSince1970, let secondsUntilHeartBeatDisconnectWarning = UserDefaults.standard.secondsUntilHeartBeatDisconnectWarning {
            status.secondsUntilHeartBeatDisconnectWarning = Int(secondsUntilHeartBeatDisconnectWarning)
            status.timeStampOfLastHeartBeat = timeStampOfLastHeartBeat
        }

        // let's set the follower server connection values if we're using follower mode
        if let timeStampOfLastFollowerConnection = UserDefaults.standard.timeStampOfLastFollowerConnection?.timeIntervalSince1970 {
            status.secondsUntilFollowerDisconnectWarning = UserDefaults.standard.followerDataSourceType.secondsUntilFollowerDisconnectWarning
            status.timeStampOfLastFollowerConnection = timeStampOfLastFollowerConnection
        }

        // CareLink has no Nightscout device-status record, so both sources are normalized before
        // crossing the Watch boundary rather than making the Watch understand either protocol.
        if UserDefaults.standard.dataFlowPolicy.importsTherapyFromCareLink {
            status.aidStatus = CareLinkAccountState.shared.snapshot.aidStatus
        } else if !UserDefaults.standard.dataFlowPolicy.showsAIDData {
            status.aidStatus = nil
        } else if UserDefaults.standard.nightscoutEnabled, UserDefaults.standard.nightscoutUrl != nil, nightscoutSyncManager.deviceStatus.createdAt != .distantPast {
            status.aidStatus = nightscoutSyncManager.deviceStatus.aidStatus
        } else {
            status.aidStatus = nil
        }

        status.therapyMetrics = therapyMetrics ?? TherapyMetricsManager.shared.snapshot()
        return status
    }

    private func scheduleAlarmSettingsUpdate() {
        guard !alarmSnapshotUpdatePending else { return }
        alarmSnapshotUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.alarmSnapshotUpdatePending = false
            self.sendLibreWatchSession()
        }
    }

    /// The statistics continuation is backed by an OperationQueue and is not Task-cancellable.
    /// A transport timeout must not create more queued statistics work. This gate keeps
    /// exactly one physical calculation until its real callback, with no pending work list.
    /// A busy AGP request still returns its status/graph immediately and is retryable.
    final class AGPCalculationGate {
        private var active: UUID?

        @discardableResult
        func start(base: [String: Any],
                   calculate: (@escaping ([String: Any]?) -> Void) -> Void,
                   complete: @escaping ([String: Any]) -> Void) -> Bool {
            guard active == nil else { complete(base); return false }
            let token = UUID()
            active = token
            calculate { [weak self] agp in
                guard let self, self.active == token else { return }
                self.active = nil
                var result = base
                if let agp { result["agp"] = agp }
                complete(result)
            }
            return true
        }
    }

    private func currentAGP(requestID: Double, visibleStartDate: Date, visibleEndDate: Date) async -> WatchAGP {
        guard visibleStartDate < visibleEndDate else {
            return WatchAGP(generatedAt: Date().timeIntervalSince1970, requestID: requestID, visibleStartDateAsDouble: visibleStartDate.timeIntervalSince1970, visibleEndDateAsDouble: visibleEndDate.timeIntervalSince1970)
        }

        // use the same AGP calculation as the iOS landscape comparison chart
        // for the Watch app, keep the baseline focused on recent days and only send the compact
        // minute-of-day profile. The Watch maps that profile onto its current chart window locally.
        let baseline = await statisticsManager.landscapeBaseline(referenceDate: visibleEndDate, daysBack: ConstantsGlucoseChartSwiftUI.agpDaysBackWatchApp)
        let agpPoints = GlucoseReportAGPDisplayPoints.smoothedDisplayPoints(from: baseline.agpPoints)

        return WatchAGP(
            generatedAt: Date().timeIntervalSince1970,
            requestID: requestID,
            visibleStartDateAsDouble: visibleStartDate.timeIntervalSince1970,
            visibleEndDateAsDouble: visibleEndDate.timeIntervalSince1970,
            dayCount: baseline.dayCount,
            minuteOfDayValues: agpPoints.map(\.minuteOfDay),
            p5Values: agpPoints.map(\.p5MgDl),
            p25Values: agpPoints.map(\.p25MgDl),
            medianValues: agpPoints.map(\.medianMgDl),
            p75Values: agpPoints.map(\.p75MgDl),
            p95Values: agpPoints.map(\.p95MgDl)
        )
    }

    private func publishPhoneSnapshotContext(_ incoming: [String: Any]) -> Bool {
        guard session.activationState == .activated else { activateSessionIfNeeded(); return false }
        guard session.isPaired, session.isWatchAppInstalled else { return false }
        let context = WatchPhoneRefreshService.merging(incoming, into: session.applicationContext)
        do { try session.updateApplicationContext(context) }
        catch {
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .status, action: "contextFailed",
                outcome: WatchDeliveryEvidenceStore.errorClass(error))
            trace("Could not replace Watch state context: %{public}@", log: log,
                category: ConstantsLog.categoryWatchManager, type: .error, error.localizedDescription)
            return false
        }
        if !session.isReachable,
           (session.isComplicationEnabled && lastForcedComplicationUpdateTimeStamp < Date().addingTimeInterval(-Double(UserDefaults.standard.forceComplicationUpdateInMinutes * 60))) || forcedComplicationPending {
            session.transferCurrentComplicationUserInfo(incoming)
            lastForcedComplicationUpdateTimeStamp = Date()
            forcedComplicationPending = false
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .status, action: "complicationSubmitted")
        }
        return true
    }

    private func sendPhoneSnapshotPush(_ payload: [String: Any], completion: @escaping (Bool, Bool) -> Void) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              session.isReachable else {
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .status, action: "pushUnavailable")
            completion(false, false); return
        }
        trace("sending foreground watch update", log: log, category: ConstantsLog.categoryWatchManager, type: .debug)
        let failure: (Error) -> Void = { [weak self] error in
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .status, action: "sendFailed",
                outcome: WatchDeliveryEvidenceStore.errorClass(error))
            guard let self else { return }
            trace("error sending watch update, error = %{public}@", log: self.log,
                category: ConstantsLog.categoryWatchManager, type: .error,
                troubleshooting: .detailed(.integration(name: .watchStatus, activity: .failed)), error.localizedDescription)
            DispatchQueue.main.async { completion(false, false) }
        }
        if payload["legacySnapshot"] as? Bool == true {
            session.sendMessage(payload, replyHandler: nil, errorHandler: failure)
            completion(true, false) // Submission only; evidence explicitly says unconfirmed.
        } else {
            session.sendMessage(payload, replyHandler: { reply in
                DispatchQueue.main.async {
                    let outcome = WatchSnapshotPushContract.outcome(for: reply, sent: payload)
                    completion(outcome.acknowledged, outcome.unsupported)
                }
            }, errorHandler: failure)
        }
    }

    private func setLibreWatchOwnership(_ ownership: LibreWatchOwnership, preservingOfflineTakeover: Bool = false) {
        if ownership == .watch, phoneReturnCheck != nil {
            phoneReturnCheck = nil
            LibrePhoneReturnCheck.save(nil)
        }
        let previousOwnership = libreWatchOwnership
        let ownershipChanged = ownership != libreWatchOwnership
        if ownershipChanged && !preservingOfflineTakeover {
            retireOfflineTakeoverAuthority()
        }
        libreWatchOwnership = ownership
        LibreWatchSessionStore.saveOwnership(ownership)
        if ownershipChanged {
            UserDefaults.standard.set(ownership == .watch ? Date() : nil, forKey: WatchMirror.sinceKey)
            NotificationCenter.default.post(name: WatchMirror.changed, object: nil)
        }
        if ownership == .iphone, LibreWatchAlarmStore.delegation() != nil {
            LibreWatchAlarmStore.save(nil as LibreWatchAlarmDelegation?)
            NotificationCenter.default.post(name: .libreWatchAlarmDelegationChanged, object: nil)
        }
        if ownershipChanged {
            trace(
                "Libre Watch ownership changed: %{public}@ -> %{public}@ sensor=%{public}@",
                log: log,
                category: ConstantsLog.categoryWatchManager,
                type: .info,
                previousOwnership.rawValue,
                ownership.rawValue,
                libreWatchDirectSession?.redactedIdentity() ?? "Libre-none"
            )
            libreWatchReadingAcceptance.reset(
                for: ownership == .watch ? libreWatchDirectSession?.id : nil
            )
        }
    }

    private func currentOfflineTakeoverReceipt() -> LibreWatchOfflineTakeoverReceipt? {
        guard let receipt = LibreWatchSessionStore.loadOfflineTakeoverReceipt(),
              receipt.transaction.matches(session: libreWatchDirectSession) else { return nil }
        return receipt
    }

    /// Explicit ownership actions revoke the old preparation, independently of routine
    /// counter/calibration/alarm snapshots. A delayed offline claim cannot undo them.
    private func retireOfflineTakeoverAuthority(respondToPending: Bool = true) {
        LibreWatchSessionStore.saveOfflineTakeoverOfferID(nil)
        let revision = LibreWatchSessionStore.nextHandoffRevision()
        LibreWatchSessionStore.saveOwnershipRevision(revision)
        if var receipt = LibreWatchSessionStore.loadOfflineTakeoverReceipt() {
            receipt.acceptedRevision = max(revision, receipt.acceptedRevision)
            receipt.state = .retired
            LibreWatchSessionStore.saveOfflineTakeoverReceipt(receipt)
        }
        if respondToPending, let requestID = offlinePhoneRelease.requestID {
            offlinePhoneRelease.complete(requestID: requestID, response: [
                LibreWatchMessageKey.success: false,
                LibreWatchMessageKey.error: "Libre ownership changed during release",
                LibreWatchMessageKey.ownership: libreWatchOwnership.rawValue,
                LibreWatchMessageKey.deliveryOutcome: LibreWatchDeliveryOutcome.wrongOwnership.rawValue
            ])
        }
    }

    private func rejectOfflineLibreWatchRelease(_ transaction: LibreWatchOfflineTakeoverTransaction,
                                               transmitter: CGMLibre2Transmitter,
                                               reason: String, outcome: LibreWatchDeliveryOutcome) {
        // A same-sensor NFC refresh can change algorithm/unlock metadata while this
        // callback is pending. Match the persisted transaction, not that newer session,
        // while still respecting a later explicit ownership epoch.
        if let receipt = LibreWatchSessionStore.loadOfflineTakeoverReceipt(),
           receipt.matches(transaction), receipt.state != .retired,
           LibreWatchSessionStore.loadOwnershipRevision() <= max(transaction.startingRevision, receipt.acceptedRevision),
           [.releasingToWatch, .watch].contains(libreWatchOwnership) {
            _ = transmitter.returnSensorToPhone(sessionID: transaction.session.id)
            retireOfflineTakeoverAuthority(respondToPending: false)
            setLibreWatchOwnership(.iphone, preservingOfflineTakeover: true)
        }
        var response = libreWatchSessionPayload() ?? [:]
        sendLibreWatchSession(payload: response)
        response[LibreWatchMessageKey.success] = false
        response[LibreWatchMessageKey.error] = reason
        response[LibreWatchMessageKey.ownership] = libreWatchOwnership.rawValue
        response[LibreWatchMessageKey.deliveryOutcome] = outcome.rawValue
        offlinePhoneRelease.complete(requestID: transaction.requestID, response: response)
    }

    private func rejectOfflineLibreWatchPreparation(_ transaction: LibreWatchOfflineTakeoverTransaction,
                                                   decision: LibreWatchOfflineTakeoverPolicy.PhoneDecision,
                                                   reason: String, outcome: LibreWatchDeliveryOutcome) -> [String: Any] {
        var response: [String: Any] = [LibreWatchMessageKey.success: false,
            LibreWatchMessageKey.error: reason, LibreWatchMessageKey.deliveryOutcome: outcome.rawValue,
            LibreWatchMessageKey.ownership: libreWatchOwnership.rawValue]
        guard LibreWatchOfflinePhoneReleaseCoordinator.canRetireRejectedPreparation(decision: decision,
            transaction: transaction, session: libreWatchDirectSession,
            activeOfferID: LibreWatchSessionStore.loadOfflineTakeoverOfferID(), ownership: libreWatchOwnership,
            ownershipRevision: LibreWatchSessionStore.loadOwnershipRevision(),
            receipt: LibreWatchSessionStore.loadOfflineTakeoverReceipt()) else { return response }
        if libreWatchOwnership != .iphone {
            guard let transmitter = bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter,
                  transmitter.returnSensorToPhone(sessionID: transaction.session.id) else { return response }
        }
        retireOfflineTakeoverAuthority(respondToPending: false)
        setLibreWatchOwnership(.iphone, preservingOfflineTakeover: true)
        if let payload = libreWatchSessionPayload() {
            sendLibreWatchSession(payload: payload)
            response.merge(payload) { _, current in current }
        }
        response[LibreWatchMessageKey.ownership] = LibreWatchOwnership.iphone.rawValue
        offlinePhoneRelease.complete(requestID: transaction.requestID, response: response)
        return response
    }

    private func receiveOfflineLibreWatchClaim(_ message: [String: Any],
                                               preparedSession: LibreWatchDirectSession,
                                               reply: (([String: Any]) -> Void)?) {
        let respond: ([String: Any]) -> Void = { reply?($0) }
        let failure: (String, LibreWatchDeliveryOutcome) -> [String: Any] = { [weak self] reason, outcome in
            [LibreWatchMessageKey.success: false, LibreWatchMessageKey.error: reason,
             LibreWatchMessageKey.ownership: self?.libreWatchOwnership.rawValue ?? LibreWatchOwnership.iphone.rawValue,
             LibreWatchMessageKey.deliveryOutcome: outcome.rawValue]
        }
        guard let data = message[LibreWatchMessageKey.offlineTakeover] as? Data,
              let transaction = try? JSONDecoder().decode(LibreWatchOfflineTakeoverTransaction.self, from: data),
              message[LibreWatchMessageKey.deliveryItemID] as? String == transaction.requestID.uuidString,
              transaction.startingRevision <= LibreWatchSessionStore.loadHandoffRevision(),
              let counter = message[LibreWatchMessageKey.unlockCounter] as? Int,
              counter >= Int(transaction.session.unlockCount), counter <= Int(UInt16.max)
        else {
            respond(failure("Invalid offline Libre ownership transaction", .invalidPayload))
            return
        }
        refreshLibreWatchCalibrationSnapshot(for: preparedSession)
        let settings = AlertManager.makeLibreWatchAlarmSettings(session: preparedSession, coreDataManager: coreDataManager)
        let decision = LibreWatchOfflineTakeoverPolicy.phoneDecision(transaction: transaction,
            currentSession: preparedSession, currentCalibration: libreWatchCalibrationSnapshot,
            currentAlarmSettings: settings, activeOfferID: LibreWatchSessionStore.loadOfflineTakeoverOfferID(),
            ownership: libreWatchOwnership, ownershipRevision: LibreWatchSessionStore.loadOwnershipRevision(),
            receipt: currentOfflineTakeoverReceipt())
        switch decision {
        case .duplicate:
            var current = preparedSession
            guard updateLibreWatchUnlockCounter(from: message, session: &current),
                  var response = libreWatchSessionPayload() else {
                respond(failure("Current Libre ownership receipt is unavailable", .invalidPayload))
                return
            }
            response[LibreWatchMessageKey.success] = true
            response[LibreWatchMessageKey.durableReceipt] = true
            response[LibreWatchMessageKey.deliveryReceiptID] = transaction.requestID.uuidString
            respond(response)
            return
        case .accept, .resume:
            break
        case .wrongSession:
            respond(failure("Offline Libre preparation no longer matches the sensor", .wrongSession)); return
        case .wrongCalibration:
            respond(rejectOfflineLibreWatchPreparation(transaction, decision: decision,
                reason: "Offline Libre calibration has changed", outcome: .wrongCalibration)); return
        case .wrongAlarmSettings:
            respond(rejectOfflineLibreWatchPreparation(transaction, decision: decision,
                reason: "Offline Libre alarm settings have changed", outcome: .invalidPayload)); return
        case .invalid, .conflictingRequest:
            respond(failure("Invalid offline Libre ownership transaction", .invalidPayload)); return
        case .staleOwnership:
            var response = libreWatchSessionPayload() ?? failure("Offline Libre preparation was retired", .wrongOwnership)
            response[LibreWatchMessageKey.success] = false
            response[LibreWatchMessageKey.error] = "Offline Libre preparation was retired"
            response[LibreWatchMessageKey.deliveryOutcome] = LibreWatchDeliveryOutcome.wrongOwnership.rawValue
            respond(response)
            return
        }
        guard let transmitter = bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter else {
            respond(failure("Libre collector is unavailable", .collectorUnavailable))
            return
        }
        switch offlinePhoneRelease.begin(requestID: transaction.requestID, reply: respond) {
        case .joined: return
        case .conflict:
            respond(failure("Another Libre ownership release is pending", .wrongOwnership)); return
        case .started: break
        }
        let pending = LibreWatchOfflineTakeoverReceipt(transaction: transaction, acceptedRevision: 0, state: .releasing)
        guard LibreWatchSessionStore.saveOfflineTakeoverReceipt(pending) else {
            offlinePhoneRelease.complete(requestID: transaction.requestID,
                response: failure("Could not persist offline Libre ownership", .collectorUnavailable))
            return
        }
        cancelLibreWatchReleaseReceipt()
        setLibreWatchOwnership(.releasingToWatch, preservingOfflineTakeover: true)
        // The phone may already have reconnected before this intent arrived. Release
        // that real connection now, and wait for CoreBluetooth's completion callback.
        transmitter.reconcileOfflineSensorRelease(preparedSession) { [weak self] released in
            guard let self else { return }
            guard self.offlinePhoneRelease.requestID == transaction.requestID else { return }
            guard released, self.libreWatchOwnership == .releasingToWatch,
                  self.currentOfflineTakeoverReceipt()?.state == .releasing,
                  self.currentOfflineTakeoverReceipt()?.matches(transaction) == true,
                  let freshSession = transmitter.prepareCurrentSensorForWatch(),
                  transaction.matches(session: freshSession) else {
                self.rejectOfflineLibreWatchRelease(transaction, transmitter: transmitter,
                    reason: "iPhone could not release the offline Libre session", outcome: .wrongSession)
                return
            }
            self.refreshLibreWatchCalibrationSnapshot(for: freshSession)
            let currentSettings = AlertManager.makeLibreWatchAlarmSettings(session: freshSession, coreDataManager: self.coreDataManager)
            guard LibreWatchOfflinePhoneReleaseCoordinator.canComplete(transaction: transaction,
                session: self.libreWatchDirectSession, calibration: self.libreWatchCalibrationSnapshot,
                settings: currentSettings, ownership: self.libreWatchOwnership,
                ownershipRevision: LibreWatchSessionStore.loadOwnershipRevision(),
                receipt: self.currentOfflineTakeoverReceipt()) else {
                self.rejectOfflineLibreWatchRelease(transaction, transmitter: transmitter,
                    reason: "Libre ownership or configuration changed during release", outcome: .wrongOwnership)
                return
            }
            // Only observed counters are merged, after the phone's final BLE callback.
            var current = freshSession
            guard self.updateLibreWatchUnlockCounter(from: message, session: &current) else {
                self.rejectOfflineLibreWatchRelease(transaction, transmitter: transmitter,
                    reason: "Invalid offline Libre unlock counter", outcome: .invalidPayload)
                return
            }
            let readyRevision = (message[LibreWatchMessageKey.alarmSettingsRevision] as? String).flatMap(UInt64.init)
            AlertManager.setLibreWatchAlarmDelegation(
                readyRevision: message[LibreWatchMessageKey.alarmsReady] as? Bool == true ? readyRevision : nil,
                settings: currentSettings)
            let revision = LibreWatchSessionStore.nextHandoffRevision()
            let accepted = LibreWatchOfflineTakeoverReceipt(transaction: transaction,
                acceptedRevision: revision, state: .accepted)
            guard LibreWatchSessionStore.saveOfflineTakeoverReceipt(accepted) else {
                // Retain the blocked release and pending transaction for a later retry.
                self.offlinePhoneRelease.complete(requestID: transaction.requestID,
                    response: failure("Could not persist offline Libre ownership receipt", .collectorUnavailable))
                return
            }
            LibreWatchSessionStore.saveOfflineTakeoverOfferID(nil)
            self.setLibreWatchOwnership(.watch, preservingOfflineTakeover: true)
            guard var response = self.libreWatchSessionPayload() else {
                self.rejectOfflineLibreWatchRelease(transaction, transmitter: transmitter,
                    reason: "Current Libre calibration is unavailable after release", outcome: .wrongCalibration)
                return
            }
            self.sendLibreWatchSession(payload: response)
            response[LibreWatchMessageKey.success] = true
            response[LibreWatchMessageKey.durableReceipt] = true
            response[LibreWatchMessageKey.deliveryReceiptID] = transaction.requestID.uuidString
            self.offlinePhoneRelease.complete(requestID: transaction.requestID, response: response)
        }
    }

    private func currentLibreWatchReleaseReceipt(
        at date: Date = Date()
    ) -> LibreWatchReleaseReceipt? {
        guard let receipt = LibreWatchSessionStore.loadReleaseReceipt() else { return nil }
        guard receipt.expiresAt > date else {
            LibreWatchSessionStore.clearReleaseReceipt()
            logLibreWatchDelivery(.receiptExpired)
            return nil
        }
        guard let currentSession = libreWatchDirectSession,
              receipt.sessionID == currentSession.id,
              receipt.sensorUID == currentSession.sensorUID,
              receipt.patchInfo == currentSession.patchInfo
        else {
            cancelLibreWatchReleaseReceipt()
            return nil
        }
        return receipt
    }

    private func cancelLibreWatchReleaseReceipt() {
        guard LibreWatchSessionStore.loadReleaseReceipt() != nil else { return }
        LibreWatchSessionStore.clearReleaseReceipt()
        logLibreWatchDelivery(.receiptCancelled)
    }

    private func logLibreWatchDelivery(_ outcome: LibreWatchDeliveryOutcome) {
        trace(
            "Watch Libre delivery state: %{public}@ sensor=%{public}@",
            log: log,
            category: ConstantsLog.categoryWatchManager,
            type: .info,
            outcome.rawValue,
            libreWatchDirectSession?.redactedIdentity() ?? "Libre-none"
        )
    }

    private func storeAndSendLibreWatchSession(_ preparedSession: LibreWatchDirectSession) {
        guard preparedSession.isValid else { return }

        let sessionChanged = libreWatchDirectSession?.id != preparedSession.id ||
            libreWatchDirectSession?.representsSameSensor(as: preparedSession) == false

        if let existing = libreWatchDirectSession,
           !existing.representsSameSensor(as: preparedSession),
           libreWatchOwnership == .watch {
            (bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter)?
                .forceReturnSensorToPhone()
            setLibreWatchOwnership(.iphone)
        }

        if sessionChanged {
            cancelLibreWatchReleaseReceipt()
            retireOfflineTakeoverAuthority()
            phoneReturnCheck = nil
            LibrePhoneReturnCheck.save(nil)
        }
        libreWatchDirectSession = preparedSession
        LibreWatchSessionStore.saveSession(preparedSession)
        if sessionChanged {
            libreWatchReadingAcceptance.reset(
                for: libreWatchOwnership == .watch ? preparedSession.id : nil
            )
        }
        sendLibreWatchSession()
    }

    private func libreWatchSessionPayload() -> [String: Any]? {
        guard let libreWatchDirectSession,
              libreWatchDirectSession.isValid
        else { return nil }

        refreshLibreWatchCalibrationSnapshot(for: libreWatchDirectSession)
        let alarmSettings = AlertManager.makeLibreWatchAlarmSettings(session: libreWatchDirectSession, coreDataManager: coreDataManager)
        if LibreWatchSessionStore.loadOwnershipRevision() == 0 {
            LibreWatchSessionStore.saveOwnershipRevision(LibreWatchSessionStore.nextHandoffRevision())
        }
        if libreWatchOwnership == .iphone,
           libreWatchCalibrationSnapshot?.matches(session: libreWatchDirectSession) == true,
           alarmSettings.matches(libreWatchDirectSession),
           LibreWatchSessionStore.loadOfflineTakeoverOfferID() == nil {
            LibreWatchSessionStore.saveOfflineTakeoverOfferID(UUID())
        }
        guard let snapshot = handoffSnapshotCache.resolve(session: libreWatchDirectSession,
            calibration: libreWatchCalibrationSnapshot, ownership: libreWatchOwnership,
            settings: alarmSettings, delegation: LibreWatchAlarmStore.delegation(),
            offlineTakeoverOfferID: libreWatchOwnership == .iphone ? LibreWatchSessionStore.loadOfflineTakeoverOfferID() : nil,
            ownershipRevision: LibreWatchSessionStore.loadOwnershipRevision(),
            offlineTakeoverReceipt: currentOfflineTakeoverReceipt()) else { return nil }
        return LibreWatchHandoffSnapshotCache.payload(snapshot)
    }

    private func sendLibreWatchSession(payload existingPayload: [String: Any]? = nil) {
        guard session.activationState == .activated,
              let payload = existingPayload ?? libreWatchSessionPayload()
        else { return }
        let context = WatchPhoneRefreshService.merging(payload, into: session.applicationContext)
        if !NSDictionary(dictionary: context).isEqual(to: session.applicationContext) {
            do { try session.updateApplicationContext(context) }
            catch {
                WatchDeliveryEvidenceStore.shared.recordTransport(stream: .session, action: "contextFailed",
                    outcome: WatchDeliveryEvidenceStore.errorClass(error))
                trace("Could not replace Libre Watch session context: %{public}@", log: log,
                    category: ConstantsLog.categoryWatchManager, type: .error, error.localizedDescription)
            }
        }
        let revision = handoffSnapshotCache.snapshot?.revision
        let uptime = ProcessInfo.processInfo.systemUptime
        // Real authority changes bypass this duplicate-only guard and all graph backoff.
        guard revision != lastSessionSentRevision || uptime - lastSessionSendUptime >= 60 else {
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .session, action: "unchangedSuppressed")
            return
        }
        if session.isReachable {
            lastSessionSentRevision = revision; lastSessionSendUptime = uptime
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .session, action: "sendAttempt")
            session.sendMessage(payload, replyHandler: nil, errorHandler: { [weak self] error in
                guard let self else { return }
                WatchDeliveryEvidenceStore.shared.recordTransport(stream: .session, action: "sendFailed",
                    outcome: WatchDeliveryEvidenceStore.errorClass(error))
                trace("Could not send Libre Watch session: %{public}@", log: self.log, category: ConstantsLog.categoryWatchManager, type: .error, error.localizedDescription)
            })
        }
    }

    private func refreshLibreWatchCalibrationSnapshot(for directSession: LibreWatchDirectSession) {
        guard let activeSensor = sensorsAccessor.fetchActiveSensor(),
              let transmitter = bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter
        else {
            libreWatchCalibrationSnapshot = nil
            LibreWatchSessionStore.clearCalibration()
            return
        }

        let calibrationType: LibreWatchCalibrationType
        let slope: Double
        let intercept: Double
        let rawValueDivider: Double
        let calibratedAt: Date

        if transmitter.isWebOOPEnabled() {
            calibrationType = .factoryCalibrated
            slope = 1
            intercept = 0
            rawValueDivider = 1
            calibratedAt = directSession.createdAt
        } else {
            guard let calibration = calibrationsAccessor.lastCalibrationForActiveSensor(withActivesensor: activeSensor) else {
                libreWatchCalibrationSnapshot = nil
                LibreWatchSessionStore.clearCalibration()
                return
            }
            calibrationType = transmitter.isNonFixedSlopeEnabled() ? .nonFixedSlope : .fixedSlope
            slope = calibration.slope
            intercept = calibration.intercept
            rawValueDivider = 1_000
            calibratedAt = calibration.timeStamp
        }

        let draft = LibreWatchCalibrationSnapshot(
            activeSensorID: activeSensor.id,
            sensorUID: directSession.sensorUID,
            sensorSerialNumber: directSession.sensorSerialNumber,
            watchSessionID: directSession.id,
            calibrationType: calibrationType,
            slope: slope,
            intercept: intercept,
            rawValueDivider: rawValueDivider,
            calibratedAt: calibratedAt,
            revision: 1
        )

        let previous = LibreWatchSessionStore.loadCalibration()
        if let previous, previous.hasSameCalibration(as: draft) {
            libreWatchCalibrationSnapshot = previous
            return
        }

        let clockRevision = UInt64(max(1, Date().timeIntervalSince1970 * 1_000))
        let previousRevision = previous?.revision ?? 0
        let nextRevision = max(clockRevision, previousRevision == UInt64.max ? previousRevision : previousRevision + 1)
        let snapshot = LibreWatchCalibrationSnapshot(
            activeSensorID: draft.activeSensorID,
            sensorUID: draft.sensorUID,
            sensorSerialNumber: draft.sensorSerialNumber,
            watchSessionID: draft.watchSessionID,
            calibrationType: draft.calibrationType,
            slope: draft.slope,
            intercept: draft.intercept,
            rawValueDivider: draft.rawValueDivider,
            calibratedAt: draft.calibratedAt,
            revision: nextRevision
        )
        libreWatchCalibrationSnapshot = snapshot
        LibreWatchSessionStore.saveCalibration(snapshot)
    }

    private func checkPhoneReturnReadiness(_ message: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        // This exchange is strictly read-only. A timeout cannot assign either collector.
        let no = { (reason: String) in reply([LibreWatchMessageKey.error: reason]) }
        guard let session = libreWatchDirectSession,
              message[LibreWatchMessageKey.sessionID] as? String == session.id.uuidString,
              let request = message[LibrePhoneReturnCheck.prepareKey] as? String,
              let transmitter = bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter,
              libreWatchOwnership == .watch, transmitter.canResumeAfterWatch(session),
              let sensor = sensorsAccessor.fetchActiveSensor(),
              libreWatchCalibrationSnapshot?.activeSensorID == sensor.id,
              libreWatchCalibrationSnapshot?.matches(session: session) == true
        else { no("Kontrollér sensoren og åbn xDrip på iPhone."); return }
        transmitter.checkRadioForPhoneReturn { [weak self] ready in
            guard ready else { no("Slå Bluetooth til på iPhone og prøv igen."); return }
            UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
                let enabled = settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.libreWatchDirectSession?.id == session.id,
                          self.libreWatchOwnership == .watch, transmitter.canResumeAfterWatch(session)
                    else { no("Sensoren er ændret. Tjek xDrip på iPhone."); return }
                    guard enabled else { no("Tillad beskeder fra xDrip på iPhone før skiftet."); return }
                    reply([LibrePhoneReturnCheck.prepareKey: request])
                }
            }
        }
    }

    private func beginPhoneReturnCheck(sessionID: UUID, requestID: UUID) {
        requestedProofRefresh = nil
        phoneReturnCheck = LibrePhoneReturnCheck(sessionID: sessionID, requestID: requestID)
        LibrePhoneReturnCheck.save(phoneReturnCheck)
    }

    private func confirmDirectPhoneReading(_ notification: Notification) {
        guard let check = phoneReturnCheck,
              check.notificationsEnabled != true || requestedProofRefresh == check.requestID,
              libreWatchOwnership == .iphone,
              let session = libreWatchDirectSession, session.id == check.sessionID,
              let source = notification.object as? CGMLibre2Transmitter,
              source === (bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter),
              let frameAt = notification.userInfo?["received"] as? Date, frameAt > check.startedAt,
              notification.userInfo?["uid"] as? Data == session.sensorUID,
              UserDefaults.standard.libreSensorUID == session.sensorUID,
              UserDefaults.standard.librePatchInfo == session.patchInfo,
              let sensor = sensorsAccessor.fetchActiveSensor(),
              sensor.id == libreWatchCalibrationSnapshot?.activeSensorID,
              let accepted = bgReadingsAccessor.getLatestBgReadings(limit: 1, fromDate: check.startedAt,
                  forSensor: sensor, ignoreRawData: false, ignoreCalculatedValue: false).first,
              accepted.isValidForDownstream, abs(accepted.timeStamp.timeIntervalSince(frameAt)) < 0.001
        else { return }
        let acceptedAt = accepted.timeStamp
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let enabled = settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
            DispatchQueue.main.async {
                guard let self, self.libreWatchOwnership == .iphone,
                      self.libreWatchDirectSession?.id == session.id, self.phoneReturnCheck == check else { return }
                var proof = check
                guard proof.confirm(session: session.id, frameAt: frameAt, acceptedAt: acceptedAt,
                                    notificationsEnabled: enabled, now: Date(),
                                    requestedRefresh: self.requestedProofRefresh == check.requestID) else { return }
                self.requestedProofRefresh = nil
                self.phoneReturnCheck = proof
                LibrePhoneReturnCheck.save(proof)
                self.publishPhoneReturnProof()
            }
        }
    }

    private func publishPhoneReturnProof() {
        guard let check = phoneReturnCheck, check.confirmedAt != nil,
              libreWatchOwnership == .iphone, libreWatchDirectSession?.id == check.sessionID,
              session.activationState == .activated, let data = try? JSONEncoder().encode(check) else { return }
        let message = [LibrePhoneReturnCheck.proofKey: data]
        if session.applicationContext[LibrePhoneReturnCheck.proofKey] as? Data != data {
            try? session.updateApplicationContext(WatchPhoneRefreshService.merging(message, into: session.applicationContext))
        }
        if session.isReachable { session.sendMessage(message, replyHandler: nil, errorHandler: nil) }
    }

    @discardableResult
    private func handleLibreWatchMessage(
        _ message: [String: Any],
        transport: LibreWatchReadingTransport,
        reply: (([String: Any]) -> Void)?
    ) -> Bool {
        guard let rawCommand = message[LibreWatchMessageKey.command] as? String,
              let command = LibreWatchCommand(rawValue: rawCommand)
        else { return false }

        guard let idString = message[LibreWatchMessageKey.sessionID] as? String,
              let sessionID = UUID(uuidString: idString)
        else {
            reply?([
                LibreWatchMessageKey.success: false,
                LibreWatchMessageKey.error: "No matching Libre Watch session"
            ])
            return true
        }

        let interactiveReply = reply
        let itemID = (message[LibreWatchMessageKey.deliveryItemID] as? String).flatMap(UUID.init(uuidString:))
        let evidenceStream: WatchDeliveryEvidenceStream = command == .submitReading ? .reading : (command == .reportDiagnostic ? .diagnostic : .session)
        WatchDeliveryEvidenceStore.shared.recordTransport(stream: evidenceStream, action: "receivedEnvelope",
            outcome: transport == .queuedUserInfo ? "queuedUserInfo" : "interactive")
        if command == .submitReading {
            WatchDeliveryEvidenceStore.shared.record(stage: .transportReceived, payloadID: itemID,
                sessionID: sessionID, outcome: "unvalidatedEnvelope")
        }
        // WCSession delegates arrive on a private queue. Keep all mutable hand-off, calibration,
        // acceptance and UserDefaults state in the manager's existing main isolation domain.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let reply: (([String: Any]) -> Void)? = { response in
                if let interactiveReply {
                    WatchDeliveryEvidenceStore.shared.recordTransport(stream: .receipt,
                        action: "replySubmitted", outcome: response[LibreWatchMessageKey.durableReceipt] as? Bool == true
                            ? "durable" : "responseOnly")
                    interactiveReply(response)
                }
                if transport == .queuedUserInfo, let itemID {
                    self.sendLibreWatchDeliveryReceipt(itemID: itemID, sessionID: sessionID, response: response)
                }
            }
            let fail: (String, LibreWatchDeliveryOutcome?) -> Void = { reason, outcome in
                if command == .submitReading {
                    WatchDeliveryEvidenceStore.shared.record(stage: .phoneRejected, payloadID: itemID,
                        sessionID: sessionID, outcome: outcome?.rawValue ?? "unknown")
                }
                var response: [String: Any] = [
                    LibreWatchMessageKey.success: false,
                    LibreWatchMessageKey.error: reason,
                    LibreWatchMessageKey.ownership: self.libreWatchOwnership.rawValue
                ]
                if let outcome {
                    response[LibreWatchMessageKey.deliveryOutcome] = outcome.rawValue
                }
                reply?(response)
            }

            if command == .reportDiagnostic {
                self.receiveLibreWatchDiagnostic(message, sessionID: sessionID, reply: reply)
                return
            }
            guard var preparedSession = self.libreWatchDirectSession,
                  preparedSession.id == sessionID,
                  preparedSession.isValid
            else {
                fail("No matching Libre Watch session", .wrongSession)
                return
            }

            switch command {
        case .acknowledgeSession:
            if [.watch, .releasingToPhone].contains(self.libreWatchOwnership),
               let data = message[LibreWatchMessageKey.alarmState] as? Data,
               let state = try? JSONDecoder().decode(LibreWatchAlarmState.self, from: data) {
                AlertManager.applyLibreWatchAlarmState(state, session: preparedSession, coreDataManager: self.coreDataManager)
            }
            let alarmSettings = AlertManager.makeLibreWatchAlarmSettings(session: preparedSession, coreDataManager: self.coreDataManager)
            if self.libreWatchOwnership == .watch,
               let rawRevision = message[LibreWatchMessageKey.alarmSettingsRevision] as? String,
               UInt64(rawRevision) == alarmSettings.revision {
                AlertManager.setLibreWatchAlarmDelegation(
                    readyRevision: message[LibreWatchMessageKey.alarmsReady] as? Bool == true ? alarmSettings.revision : nil,
                    settings: alarmSettings)
            }
            var response: [String: Any] = [
                LibreWatchMessageKey.success: true,
                LibreWatchMessageKey.ownership: self.libreWatchOwnership.rawValue,
                LibreWatchMessageKey.alarmsReady: LibreWatchAlarmStore.delegation()?.matches(alarmSettings) == true
            ]
            response[LibreWatchMessageKey.alarmSettings] = try? JSONEncoder().encode(alarmSettings)
            if let delegation = LibreWatchAlarmStore.delegation() {
                response[LibreWatchMessageKey.alarmDelegation] = try? JSONEncoder().encode(delegation)
            }
            reply?(response)

        case .claimOfflineOwnership:
            self.receiveOfflineLibreWatchClaim(message, preparedSession: preparedSession, reply: reply)

        case .requestOwnership:
            self.refreshLibreWatchCalibrationSnapshot(for: preparedSession)
            guard transport == .interactiveMessage,
                  self.libreWatchOwnership == .iphone,
                  self.libreWatchCalibrationSnapshot?.matches(session: preparedSession) == true,
                  let transmitter = self.bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter,
                  transmitter.canReleaseSensorToWatch(preparedSession)
            else {
                fail("iPhone could not release this Libre sensor", .wrongOwnership)
                return
            }

            self.cancelLibreWatchReleaseReceipt()
            self.setLibreWatchOwnership(.releasingToWatch)
            transmitter.releaseSensorToWatch(preparedSession) { [weak self] released in
                guard let self else { return }
                guard released,
                      self.libreWatchDirectSession?.id == preparedSession.id,
                      self.libreWatchDirectSession?.sensorUID == preparedSession.sensorUID,
                      let releasedSession = transmitter.prepareCurrentSensorForWatch(),
                      releasedSession.id == preparedSession.id
                else {
                    _ = transmitter.returnSensorToPhone(sessionID: preparedSession.id)
                    self.setLibreWatchOwnership(.iphone)
                    self.sendLibreWatchSession()
                    fail("iPhone could not release this Libre sensor session", .wrongSession)
                    return
                }
                // Capture after the final phone BLE callback has released the peripheral.
                // Its unlock counter can have advanced since the original NFC preparation.
                self.libreWatchDirectSession = releasedSession
                let alarmSettings = AlertManager.makeLibreWatchAlarmSettings(session: releasedSession, coreDataManager: self.coreDataManager)
                let readyRevision = (message[LibreWatchMessageKey.alarmSettingsRevision] as? String).flatMap(UInt64.init)
                AlertManager.setLibreWatchAlarmDelegation(
                    readyRevision: message[LibreWatchMessageKey.alarmsReady] as? Bool == true ? readyRevision : nil,
                    settings: alarmSettings)
                self.setLibreWatchOwnership(.watch)
                guard var response = self.libreWatchSessionPayload() else {
                    _ = transmitter.returnSensorToPhone(sessionID: releasedSession.id)
                    self.setLibreWatchOwnership(.iphone)
                    fail("Current Libre calibration is unavailable after release", .wrongCalibration)
                    return
                }
                self.sendLibreWatchSession(payload: response)
                response[LibreWatchMessageKey.success] = true
                reply?(response)
            }

        case .releaseOwnership:
            guard transport == .interactiveMessage else {
                fail("Libre ownership release requires interactive delivery", .invalidPayload)
                return
            }
            if self.libreWatchOwnership == .iphone,
               let receipt = self.currentLibreWatchReleaseReceipt(),
               receipt.state == .completed {
                var response = self.libreWatchSessionPayload() ?? [:]
                response[LibreWatchMessageKey.success] = true
                response[LibreWatchMessageKey.ownership] = LibreWatchOwnership.iphone.rawValue
                reply?(response)
                return
            }

            self.refreshLibreWatchCalibrationSnapshot(for: preparedSession)
            let cutoff = (message[LibreWatchMessageKey.releaseCutoff] as? Double)
                .map { Date(timeIntervalSince1970: $0) }
            guard self.libreWatchOwnership == .watch,
                  let cutoff,
                  let calibration = self.libreWatchCalibrationSnapshot,
                  var receipt = LibreWatchReleaseReceipt(
                    session: preparedSession,
                    calibration: calibration,
                    cutoff: cutoff
                  )
            else {
                fail("Invalid Libre release session or cutoff", .invalidPayload)
                return
            }

            _ = self.updateLibreWatchUnlockCounter(from: message, session: &preparedSession)
            if let data = message[LibreWatchMessageKey.alarmState] as? Data,
               let state = try? JSONDecoder().decode(LibreWatchAlarmState.self, from: data) {
                AlertManager.applyLibreWatchAlarmState(state, session: preparedSession, coreDataManager: self.coreDataManager)
            }
            LibreWatchSessionStore.saveReleaseReceipt(receipt)
            self.logLibreWatchDelivery(.receiptCreated)
            self.setLibreWatchOwnership(.releasingToPhone)
            guard let transmitter = self.bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter,
                  transmitter.returnSensorToPhone(sessionID: sessionID)
            else {
                self.cancelLibreWatchReleaseReceipt()
                self.setLibreWatchOwnership(.watch)
                self.sendLibreWatchSession()
                fail("iPhone could not restore this Libre sensor", .wrongOwnership)
                return
            }
            let requestID = (message[LibrePhoneReturnCheck.requestKey] as? String).flatMap(UUID.init(uuidString:))
            self.beginPhoneReturnCheck(sessionID: sessionID, requestID: requestID ?? UUID())
            receipt.complete()
            LibreWatchSessionStore.saveReleaseReceipt(receipt)
            self.logLibreWatchDelivery(.receiptCompleted)
            self.setLibreWatchOwnership(.iphone)
            var response = self.libreWatchSessionPayload() ?? [:]
            self.sendLibreWatchSession(payload: response)
            response[LibreWatchMessageKey.success] = true
            response[LibreWatchMessageKey.ownership] = self.libreWatchOwnership.rawValue
            reply?(response)

        case .updateUnlockCounter:
            guard self.updateLibreWatchUnlockCounter(from: message, session: &preparedSession) else {
                fail("Invalid or stale Libre unlock counter", .invalidPayload)
                return
            }
            reply?([
                LibreWatchMessageKey.success: true,
                LibreWatchMessageKey.ownership: self.libreWatchOwnership.rawValue
            ])

        case .submitReading:
            guard self.currentOfflineTakeoverReceipt()?.state != .releasing else {
                fail("Offline Libre ownership has not been confirmed", .wrongOwnership)
                return
            }
            guard let data = message[LibreWatchMessageKey.reading] as? Data,
                  let reading = try? JSONDecoder().decode(LibreWatchDirectReadingPayload.self, from: data),
                  reading.sessionID == sessionID,
                  itemID == nil || itemID == reading.id
            else {
                fail("Invalid Libre reading", .invalidPayload)
                return
            }

            WatchDeliveryEvidenceStore.shared.recordReading(.phoneReceived, reading: reading,
                outcome: transport == .queuedUserInfo ? "queuedUserInfo" : "interactive")

            // Re-read every mutable hand-off dependency immediately before either the live or
            // historical pipeline. A delayed WatchConnectivity message must not cross a sensor
            // or calibration session; ownership is checked separately for its transport mode.
            guard let currentSession = self.libreWatchDirectSession,
                  currentSession.id == sessionID,
                  currentSession.isValid
            else {
                fail("Libre Watch session changed before delivery", .wrongSession)
                return
            }

            self.refreshLibreWatchCalibrationSnapshot(for: currentSession)
            guard let calibrationSnapshot = self.libreWatchCalibrationSnapshot,
                  calibrationSnapshot.matches(session: currentSession),
                  reading.isValid(for: calibrationSnapshot),
                  calibrationSnapshot.displayedGlucose(for: reading) != nil,
                  let transmitter = self.bluetoothPeripheralManager.getCGMTransmitter() as? CGMLibre2Transmitter
            else {
                fail("Invalid Libre reading context", .invalidPayload)
                return
            }

            let receivedAt = Date()
            let transportAge = receivedAt.timeIntervalSince(reading.receivedAt)
            var candidateAcceptance = self.libreWatchReadingAcceptance
            if transport == .queuedUserInfo {
                // A fresh queued fallback is still clinically live. This occurs when an
                // interactive send fails or the activated phone is temporarily unreachable.
                if LibreWatchQueuedReadingRoutingPolicy.route(
                    transportAge: transportAge,
                    ownership: self.libreWatchOwnership
                ) == .attemptLiveAcceptance,
                   candidateAcceptance.accept(
                    reading,
                    for: currentSession.id,
                    now: receivedAt
                   ) {
                    let outcome = transmitter.receiveReadingFromWatch(
                        reading,
                        calibrationSnapshot: calibrationSnapshot
                    )
                    self.confirmLibreWatchReading(outcome, reading: reading, transmitter: transmitter, reply: reply)
                    return
                }

                let receipt = self.currentLibreWatchReleaseReceipt()
                let outcome: LibreWatchDeliveryOutcome
                if let rejection = LibreWatchHistoryPolicy.rejection(
                    reading: reading,
                    transport: transport,
                    session: currentSession,
                    calibration: calibrationSnapshot,
                    ownership: self.libreWatchOwnership,
                    receipt: receipt,
                    now: receivedAt
                ) {
                    outcome = rejection
                } else {
                    outcome = transmitter.receiveHistoricalReadingFromWatch(
                        reading,
                        session: currentSession,
                        calibrationSnapshot: calibrationSnapshot,
                        releaseReceipt: receipt,
                        now: receivedAt
                    )
                }
                self.confirmLibreWatchReading(outcome, reading: reading, transmitter: transmitter, reply: reply)
                return
            }

            guard self.libreWatchOwnership == .watch else {
                fail("Watch is not the owner of this Libre session", .wrongOwnership)
                return
            }
            if transportAge < 0 || transportAge > LibreWatchReadingAcceptancePolicy.maximumTransportAge {
                fail("Libre reading is too old for interactive delivery", .tooOld)
                return
            }
            guard candidateAcceptance.accept(
                reading,
                for: currentSession.id,
                now: receivedAt
            ) else {
                if transmitter.watchReadingIsStored(reading.id, sensorID: calibrationSnapshot.activeSensorID) {
                    self.confirmLibreWatchReading(.duplicate, reading: reading, transmitter: transmitter, reply: reply)
                } else {
                    fail("Libre reading is out of live order; queued history may fill the gap", .outOfOrder)
                }
                return
            }

            let outcome = transmitter.receiveReadingFromWatch(
                reading,
                calibrationSnapshot: calibrationSnapshot
            )
            self.confirmLibreWatchReading(outcome, reading: reading, transmitter: transmitter, reply: reply)

        case .reportDiagnostic:
            break // The diagnostics-only path is handled before active sensor validation.
            }
        }

        return true
    }

    private func receiveLibreWatchDiagnostic(
        _ message: [String: Any], sessionID: UUID, reply: (([String: Any]) -> Void)?
    ) {
        let fail: (String, LibreWatchDeliveryOutcome?) -> Void = { reason, outcome in
            reply?([
                LibreWatchMessageKey.success: false,
                LibreWatchMessageKey.error: reason,
                LibreWatchMessageKey.deliveryOutcome: outcome?.rawValue ?? LibreWatchDeliveryOutcome.invalidPayload.rawValue
            ])
        }
        guard let data = message[LibreWatchMessageKey.diagnosticEvent] as? Data,
              let event = try? JSONDecoder().decode(LibreWatchDiagnosticEvent.self, from: data)
        else {
            fail("Invalid Libre Watch diagnostic", .invalidPayload)
            return
        }

        let itemID = (message[LibreWatchMessageKey.deliveryItemID] as? String).flatMap(UUID.init(uuidString:))
        guard (event.sessionID == nil || event.sessionID == sessionID),
              itemID == nil || itemID == event.eventID
        else {
            fail("Libre Watch diagnostic context mismatch", .wrongSession)
            return
        }
        // Older builds recorded receipt IDs before exporting the full event. That ledger
        // is not proof of durable journal storage. Always use the export store's stable-ID
        // deduplication, including upgrade/replayed events already present in that ledger.
        let receiptTime = Date()
        TroubleshootingLogStore.shared.recordWatchDiagnostic(
            TroubleshootingWatchDiagnostic(event), receivedAt: receiptTime
        ) { [weak self] stored in
            if stored {
                // This compatibility ledger is not the durable receipt authority.
                // Keep its main-thread ownership without delaying the storage reply on UI work.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    _ = self.libreWatchDiagnosticReceipts.accept(event.eventID)
                    LibreWatchSessionStore.saveDiagnosticReceipts(self.libreWatchDiagnosticReceipts)
                }
            }
            var response: [String: Any] = [
                LibreWatchMessageKey.success: stored,
                LibreWatchMessageKey.durableReceipt: stored
            ]
            if !stored { response[LibreWatchMessageKey.deliveryOutcome] = LibreWatchDeliveryOutcome.collectorUnavailable.rawValue }
            reply?(response)
        }
        // The typed journal export above is the sole consumer-facing BLE fact. Do not also
        // turn Watch-Libre recovery into generic phone Bluetooth or phone-to-Watch sharing.
        // Receipt time remains the trace timestamp; queued Watch events carry their origin time.
        var context = [
                "watchTime=\(event.watchTimestamp.map { ISO8601DateFormatter().string(from: $0) } ?? "n/a")",
                "receiptTime=\(ISO8601DateFormatter().string(from: receiptTime))",
                "trigger=\(event.trigger ?? "n/a")",
                "attempt=\(event.attemptID?.uuidString ?? "n/a")",
                "attemptStarted=\(event.attemptStartedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "n/a")",
                "source=\(event.reconcileSource?.rawValue ?? "n/a")",
                "scene=\(event.applicationState?.rawValue ?? "n/a")",
                "sceneActive=\(event.applicationIsActive.map { String($0) } ?? "n/a")",
                "runtime=\(event.extendedRuntimeIsRunning.map { String($0) } ?? "n/a")",
                "runtimeKind=\(event.runtimeKind ?? "none")",
                "battery=\(event.batteryLevel.map { String(format: "%.3f", $0) } ?? "n/a")",
                "healthTicks10m=\(event.healthTimerTicks.map { String($0) } ?? "n/a")",
                "runtimeState=\(event.extendedRuntimeState ?? "none")",
                "runtimeStartRequested=\(event.extendedRuntimeStartRequested.map { String($0) } ?? "n/a")",
                "app=\(event.appVersion ?? "n/a") (\(event.appBuild ?? "n/a"))",
                "watchOS=\(event.watchOSVersion ?? "n/a")",
                "process=\(event.processID?.uuidString ?? "n/a")",
                "central=\(event.centralInstanceID?.uuidString ?? "n/a")",
                "connection=\(event.connectionInstanceID?.uuidString ?? "n/a")",
                "sequence=\(event.sequenceNumber.map { String($0) } ?? "n/a")",
                "peripheral=\(event.peripheralState ?? "n/a")",
                "phase=\(event.connectionPhase ?? "n/a")",
                "deadlinePhase=\(event.deadlinePhase ?? "none")",
                "deadline=\(event.deadlineAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none")",
                "remainingBudget=\(event.remainingExecutionBudget.map { String(format: "%.1f", $0) } ?? "none")",
                "receivingDeadline=\(event.receivingBudgetDeadline.map { ISO8601DateFormatter().string(from: $0) } ?? "none")",
                "technicalFrame=\(event.technicalFrameAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none")",
                "measurement=\(event.measurementAt.map { ISO8601DateFormatter().string(from: $0) } ?? "none")",
                "action=\(event.bluetoothAction ?? "none")",
                "reason=\(event.actionReason ?? "none")",
                "reconnectSource=\(event.reconnectObservationSource?.rawValue ?? "none")",
                "errorDomain=\(event.errorDomain ?? "none")",
                "errorClass=\(event.bluetoothErrorClassification ?? "none")",
                "journalDropped=\(event.journalDroppedCount.map { String($0) } ?? "0")",
                "generation=\(event.generation?.uuidString ?? "n/a")",
                "runtimeReason=\(event.runtimeInvalidationReason.map { String($0) } ?? "none")",
                "runtimeError=\(event.runtimeError ?? "none")"
        ].joined(separator: " ")
        if let returnAttempt = event.returnAttempt {
            context += " " + returnAttempt.summary { ISO8601DateFormatter().string(from: $0) }
        }
        trace(
                "Watch Libre diagnostic: event=%{public}@ sensor=%{public}@ isReconnecting=%{public}@ errorCode=%{public}@ %{public}@",
                log: self.log,
                category: ConstantsLog.categoryWatchManager,
                type: event.kind == .recoveryFailed ? .error : .info,
            event.kind.rawValue,
            event.sessionID?.uuidString ?? "legacy-session",
            event.isReconnecting.map { String($0) } ?? "n/a",
            event.errorCode.map { String($0) } ?? "none",
            context
        )
    }

    private func confirmLibreWatchReading(
        _ outcome: LibreWatchDeliveryOutcome,
        reading: LibreWatchDirectReadingPayload,
        transmitter: CGMLibre2Transmitter,
        reply: (([String: Any]) -> Void)?
    ) {
        let persistedOutcome = outcome == .liveAccepted || outcome == .historicalInserted || outcome == .duplicate
        let complete: (Bool) -> Void = { [weak self] stored in
            guard let self else { return }
            let finalOutcome = persistedOutcome && !stored ? LibreWatchDeliveryOutcome.historyNotInserted : outcome
            WatchDeliveryEvidencePipeline.phoneStorage(stored && persistedOutcome,
                outcome: finalOutcome, reading: reading)
            if stored, outcome == .liveAccepted,
               self.libreWatchOwnership == .watch,
               self.libreWatchDirectSession?.id == reading.sessionID {
                // A newer save may have completed first. accept() cannot roll its watermark back.
                _ = self.libreWatchReadingAcceptance.accept(reading, for: reading.sessionID, now: Date())
            }
            trace("Watch Libre storage result: %{public}@ payload=%{public}@", log: self.log,
                  category: ConstantsLog.categoryWatchManager,
                  type: stored ? .info : .error, finalOutcome.rawValue, reading.id.uuidString)
            reply?([
                LibreWatchMessageKey.success: persistedOutcome && stored,
                LibreWatchMessageKey.durableReceipt: persistedOutcome && stored,
                LibreWatchMessageKey.deliveryOutcome: finalOutcome.rawValue,
                LibreWatchMessageKey.ownership: self.libreWatchOwnership.rawValue
            ])
        }
        if persistedOutcome {
            transmitter.confirmReadingStorage(completion: complete)
        } else {
            complete(false)
        }
    }

    private func sendLibreWatchDeliveryReceipt(itemID: UUID, sessionID: UUID, response: [String: Any]) {
        guard session.activationState == .activated else { return }
        WatchDeliveryEvidenceStore.shared.recordTransport(stream: .receipt, action: "sendAttempt")
        var receipt = response
        receipt[LibreWatchMessageKey.deliveryReceiptID] = itemID.uuidString
        receipt[LibreWatchMessageKey.sessionID] = sessionID.uuidString
        if session.isReachable {
            session.sendMessage(receipt, replyHandler: nil) { [weak self] error in
                WatchDeliveryEvidenceStore.shared.recordTransport(stream: .receipt, action: "sendFailed",
                    outcome: WatchDeliveryEvidenceStore.errorClass(error))
                DispatchQueue.main.async {
                    guard let self, self.session.activationState == .activated else { return }
                    self.session.transferUserInfo(receipt)
                    WatchDeliveryEvidenceStore.shared.recordTransport(stream: .receipt, action: "queuedSubmitted")
                }
            }
        } else {
            session.transferUserInfo(receipt)
            WatchDeliveryEvidenceStore.shared.recordTransport(stream: .receipt, action: "queuedSubmitted")
        }
    }

    /// Accept independent manual Watch entries even after Libre ownership has returned to the
    /// phone. A receipt means the parent persistent store has committed, never merely that WC
    /// delivered the envelope or the in-memory context contains it.
    @discardableResult
    private func handleManualWatchTreatment(_ message: [String: Any],
                                             reply: (([String: Any]) -> Void)?) -> Bool {
        guard message[WatchManualTreatmentMessageKey.treatment] != nil else { return false }
        let rawID = message[WatchManualTreatmentMessageKey.treatmentID] as? String ?? ""
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let treatment = WatchManualTreatmentStore.decode(message) else {
                let response: [String: Any] = [
                    WatchManualTreatmentMessageKey.treatmentID: rawID,
                    WatchManualTreatmentMessageKey.stored: false,
                    WatchManualTreatmentMessageKey.error: WatchManualTreatmentStore.rejectionReason(message)
                ]
                if let reply { reply(response) } else { self.sendManualWatchTreatmentReceipt(response) }
                return
            }
            WatchManualTreatmentStore.save(treatment, coreDataManager: self.coreDataManager) { [weak self] outcome in
                guard let self else { return }
                if outcome.isStored, treatment.kind == .basalInjection {
                    DispatchQueue.main.async {
                        BasalReminderScheduler.shared.refreshAfterTreatmentChange(
                            coreDataManager: self.coreDataManager,
                            savedBasalAt: treatment.recordedAt)
                    }
                }
                var response: [String: Any] = [
                    WatchManualTreatmentMessageKey.treatmentID: treatment.id.uuidString,
                    WatchManualTreatmentMessageKey.stored: outcome.isStored
                ]
                if !outcome.isStored {
                    response[WatchManualTreatmentMessageKey.error] = outcome == .invalid
                        ? "invalidTreatment" : "persistenceFailed"
                } else if treatment.kind == .rescueCarbs {
                    // This completion runs on main after the persistent parent has committed.
                    let low: String? = MainActor.assumeIsolated {
                        LowFollowUpStore.shared.refresh(self.coreDataManager)
                        return WatchPenPhoneService.lowStatus.encoded
                    }
                    if let low { response[WatchLowStatus.key] = low }
                }
                if let reply { reply(response) } else { self.sendManualWatchTreatmentReceipt(response) }
            }
        }
        return true
    }

    @discardableResult
    private func handleWatchPenCalculation(_ message: [String: Any],
                                           reply: (([String: Any]) -> Void)?) -> Bool {
        // A direct, read-only recheck at copy and confirmation avoids trusting
        // a delayed status push. No new treatment is created on this path.
        if let id = message[WatchPenMessageKey.reviewRequest] as? String {
            Task { @MainActor [weak self] in
                guard let self, UUID(uuidString: id) != nil,
                      !WalkPlanStore.hasOpenWalk, !TherapyMetricsManager.shared.hasUncommittedForecastInputChanges,
                      !LowHelpMonitor.shared.facts().priority,
                      let expected = message[WatchPenMessageKey.dataSignature] as? String,
                      expected == WatchPenPhoneService.dataSignature(coreDataManager: self.coreDataManager)
                else {
                    reply?([WatchPenMessageKey.reviewAccepted: ""])
                    return
                }
                reply?([WatchPenMessageKey.reviewAccepted: id])
            }
            return true
        }
        guard let data = message[WatchPenMessageKey.calculationRequest] as? Data else { return false }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let request = try? JSONDecoder().decode(WatchPenCalculationRequest.self,
                from: data) else {
                reply?([WatchPenMessageKey.calculationError: "Beregnerens forespørgsel er ugyldig."])
                return
            }
            guard request.splitRequested != nil else {
                reply?([WatchPenMessageKey.calculationError: "Opdatér appen på uret for at beregne."])
                return
            }
            guard !LowHelpMonitor.shared.facts().priority else {
                reply?([WatchPenMessageKey.calculationError: "Tjek blodsukker og opfølgning på iPhone.",
                        WatchLowStatus.key: WatchPenPhoneService.lowStatus.encoded ?? ""])
                return
            }
            guard WalkPlanStore.shared.loaded else {
                reply?([WatchPenMessageKey.calculationError: "Aktivitet afventer kontrol. Lås iPhone op. Forslag er sat på pause."])
                return
            }
            let sensorID = self.libreWatchCalibrationSnapshot?.activeSensorID
            let result = await WatchPenPhoneService.calculate(request,
                coreDataManager: self.coreDataManager,
                confirmedReading: { id in
                    guard let sensorID else { return false }
                    return WatchPenPhoneService.durablyStoredWatchReading(id,
                        sensorID: sensorID, coreDataManager: self.coreDataManager)
                })
            switch result {
            case .success(let response):
                guard !LowHelpMonitor.shared.facts().priority else {
                    reply?([WatchPenMessageKey.calculationError: "Tjek blodsukker og opfølgning på iPhone.",
                            WatchLowStatus.key: WatchPenPhoneService.lowStatus.encoded ?? ""])
                    return
                }
                guard let encoded = try? JSONEncoder().encode(response) else {
                    reply?([WatchPenMessageKey.calculationError: "Beregningen kunne ikke sendes til uret."])
                    return
                }
                reply?([WatchPenMessageKey.calculationResponse: encoded])
            case .failure(let reason):
                reply?([WatchPenMessageKey.calculationError: reason.message])
            }
        }
        return true
    }

    private func publishDiscreetPeriod() {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let state = DiscreetAlertPeriod.load(), state.until > Date(),
              let data = try? JSONEncoder().encode(state) else { return }
        let key = DiscreetAlertPeriod.stateKey
        let payload: [String: Any] = [key: data]
        if DiscreetAlertPeriod.decode(session.applicationContext[key]) != state {
            try? session.updateApplicationContext(WatchPhoneRefreshService.merging(payload, into: session.applicationContext))
        }
        guard !state.confirmed() else { return }
        if !session.outstandingUserInfoTransfers.contains(where: { DiscreetAlertPeriod.decode($0.userInfo[key]) == state }) {
            session.transferUserInfo(payload)
        }
        if session.isReachable { session.sendMessage(payload, replyHandler: nil, errorHandler: nil) }
    }

    private func handleDiscreetReceipt(_ message: [String: Any]) -> Bool {
        guard let response = DiscreetAlertPeriod.decode(message[DiscreetAlertPeriod.responseKey]) else { return false }
        DispatchQueue.main.async { DiscreetAlertPeriod.confirm(response) }
        return true
    }

    @MainActor
    private func publishMealQuietState() {
        let latest = MealQuietManager.shared.watchState
        let transported = (session.applicationContext["mealQuietState"] as? Data)
            .flatMap { try? JSONDecoder().decode(MealQuietSyncState.self, from: $0) }
        guard mealQuietState != latest || transported != latest else { return }
        mealQuietState = latest
        processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false)
        guard session.activationState == .activated,
              let data = try? JSONEncoder().encode(latest) else { return }
        let payload: [String: Any] = ["mealQuietState": data]
        try? session.updateApplicationContext(WatchPhoneRefreshService.merging(payload, into: session.applicationContext))
        if session.isReachable { session.sendMessage(payload, replyHandler: nil, errorHandler: nil) }
    }

    @discardableResult
    private func handleMealQuietEnd(_ message: [String: Any], reply: (([String: Any]) -> Void)?) -> Bool {
        guard let mealID = message["mealQuietEndID"] as? String, !mealID.isEmpty else { return false }
        Task { @MainActor [weak self] in
            guard let self else { return }
            // A delayed stop for an earlier meal must never stop a newer period.
            if MealQuietManager.shared.watchState.period?.mealID == mealID {
                MealQuietManager.shared.end(mealID: mealID, reason: "Afsluttet på uret")
            }
            self.publishMealQuietState()
            if let data = try? JSONEncoder().encode(MealQuietManager.shared.watchState) {
                reply?(["mealQuietState": data])
            } else { reply?([:]) }
        }
        return true
    }

    @discardableResult
    private func handleWatchPenLog(_ message: [String: Any],
                                   reply: (([String: Any]) -> Void)?) -> Bool {
        guard let data = message[WatchPenMessageKey.operation] as? Data else { return false }
        let rawID = message[WatchPenMessageKey.operationID] as? String ?? ""
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let operation = try? JSONDecoder().decode(WatchBolusOperation.self,
                from: data), operation.operationID.uuidString == rawID else {
                let response: [String: Any] = [WatchPenMessageKey.operationID: rawID,
                    WatchPenMessageKey.stored: false,
                    WatchPenMessageKey.error: "invalidOperation"]
                if let reply { reply(response) }
                else { self.sendManualWatchTreatmentReceipt(response) }
                return
            }
            let outcome = WatchPenPhoneService.log(operation,
                coreDataManager: self.coreDataManager)
            var response: [String: Any] = [
                WatchPenMessageKey.operationID: operation.operationID.uuidString,
                WatchPenMessageKey.stored: outcome.isStored
            ]
            if !outcome.isStored { response[WatchPenMessageKey.error] = outcome.wireError }
            if let reply { reply(response) }
            else { self.sendManualWatchTreatmentReceipt(response) }
        }
        return true
    }

    private func sendManualWatchTreatmentReceipt(_ receipt: [String: Any]) {
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(receipt, replyHandler: nil) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.session.activationState == .activated else { return }
                    self.session.transferUserInfo(receipt)
                }
            }
        } else {
            session.transferUserInfo(receipt)
        }
    }

    @discardableResult
    private func updateLibreWatchUnlockCounter(
        from message: [String: Any],
        session preparedSession: inout LibreWatchDirectSession
    ) -> Bool {
        guard let counter = message[LibreWatchMessageKey.unlockCounter] as? Int,
              counter >= 0,
              counter <= Int(UInt16.max),
              UserDefaults.standard.libreSensorUID == preparedSession.sensorUID,
              UserDefaults.standard.librePatchInfo == preparedSession.patchInfo
        else { return false }

        preparedSession.unlockCount = LibreWatchUnlockCounterPolicy.highest(
            incoming: UInt16(counter),
            session: preparedSession,
            storedSession: LibreWatchSessionStore.loadSession(),
            activeSensorUID: UserDefaults.standard.libreSensorUID,
            activePatchInfo: UserDefaults.standard.librePatchInfo,
            activeCounter: UserDefaults.standard.libreActiveSensorUnlockCount
        )
        libreWatchDirectSession = preparedSession
        UserDefaults.standard.libreActiveSensorUnlockCount = preparedSession.unlockCount
        LibreWatchSessionStore.saveSession(preparedSession)
        return true
    }

    // MARK: - Public functions

    func updateTherapyMetrics(_ snapshot: TherapyMetricsSnapshot) {
        processWatchUpdate(updateTypes: [.status], forceComplicationUpdate: false, therapyMetrics: snapshot)
    }

    func updateWatchApp(forceComplicationUpdate: Bool) {
        processWatchUpdate(updateTypes: [.status, .bgReadings], forceComplicationUpdate: forceComplicationUpdate)
    }

    /// Sends a newly created or changed iPhone calibration to the active Watch session.
    func publishLibreWatchCalibration() {
        if Thread.isMainThread {
            sendLibreWatchSession()
        } else {
            DispatchQueue.main.async { [weak self] in self?.sendLibreWatchSession() }
        }
    }

    deinit {
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nightscoutDeviceStatusWasUpdated.rawValue)
        libreWatchObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

// MARK: - conform to WCSessionDelegate protocol

extension WatchManager: WCSessionDelegate {
    func sessionDidBecomeInactive(_: WCSession) {}

    func sessionDidDeactivate(_: WCSession) {
        session = WCSession.default
        session.delegate = self
        activateSessionIfNeeded()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        completeSessionActivationRequest()

        if let error {
            trace("watch session activation failed, error = %{public}@", log: log, category: ConstantsLog.categoryWatchManager, type: .error, troubleshooting: .detailed(.integration(name: .watchConnectivity, activity: .failed)), error.localizedDescription)
            return
        }

        guard activationState == .activated else { return }

        // send the update that was deferred while the session was activating
        DispatchQueue.main.async { [weak self] in
            self?.processWatchUpdate(updateTypes: [.status, .bgReadings], forceComplicationUpdate: false)
            self?.sendLibreWatchSession()
            self?.publishPhoneReturnProof()
            self?.publishDiscreetPeriod()
            Task { @MainActor [weak self] in self?.publishMealQuietState() }
        }
    }

    // process any received messages from the watch app
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let requestID = message[LibrePhoneReturnCheck.refreshKey] as? String {
            DispatchQueue.main.async {
                guard let check = self.phoneReturnCheck, check.requestID.uuidString == requestID,
                      self.libreWatchOwnership == .iphone, check.sessionID == self.libreWatchDirectSession?.id,
                      check.confirmedAt != nil, !check.isFresh(at: Date()) else { return }
                // A stale receipt can only request proof on the next validated direct frame.
                self.requestedProofRefresh = check.requestID
            }
            return
        }
        if handleDiscreetReceipt(message) { return }
        if handleMealQuietEnd(message, reply: nil) { return }
        if handleWatchPenLog(message, reply: nil) { return }
        if handleWatchPenCalculation(message, reply: nil) { return }
        if handleManualWatchTreatment(message, reply: nil) { return }
        if handleLibreWatchMessage(message, transport: .interactiveMessage, reply: nil) { return }
        if let kind = message["requestWatchUpdate"] as? String {
            DispatchQueue.main.async {
                switch kind {
                case "status": self.phoneRefresh.refreshLegacy(["status"])
                case "bgReadings": self.phoneRefresh.refreshLegacy(["bgReadings"])
                case "agp": self.phoneRefresh.refreshLegacy(["agp"], raw: message)
                default: break
                }
            }
        }
    }

    func session(
        _: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        if message[LibrePhoneReturnCheck.prepareKey] != nil {
            DispatchQueue.main.async { self.checkPhoneReturnReadiness(message, reply: replyHandler) }
            return
        }
        if message[WatchMirror.queryKey] as? Bool == true {
            replyHandler(WatchMirror.configuration)
            return
        }
        if handleMealQuietEnd(message, reply: replyHandler) { return }
        if handleWatchPenLog(message, reply: replyHandler) { return }
        if handleWatchPenCalculation(message, reply: replyHandler) { return }
        if handleManualWatchTreatment(message, reply: replyHandler) { return }
        if handleLibreWatchMessage(message, transport: .interactiveMessage, reply: replyHandler) { return }
        DispatchQueue.main.async {
            if self.phoneRefresh.receive(message, reply: replyHandler) { return }
            replyHandler([LibreWatchMessageKey.success: false, "watchRefreshUnsupported": true])
        }
    }

    func session(_: WCSession, didReceive file: WCSessionFile) {
        // WC deletes its temporary URL on return: copy/validate synchronously first.
        _ = WatchDeliveryEvidenceTransfer.shared.receive(fileURL: file.fileURL, metadata: file.metadata)
    }

    func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if handleDiscreetReceipt(userInfo) { return }
        if handleMealQuietEnd(userInfo, reply: nil) { return }
        if handleWatchPenLog(userInfo, reply: nil) { return }
        if handleManualWatchTreatment(userInfo, reply: nil) { return }
        _ = handleLibreWatchMessage(userInfo, transport: .queuedUserInfo, reply: nil)
    }

    func session(_: WCSession, didReceiveMessageData _: Data) {}

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable {
            DispatchQueue.main.async {
                self.phoneRefresh.reachable()
                self.sendLibreWatchSession()
                self.publishPhoneReturnProof()
                self.publishDiscreetPeriod()
                Task { @MainActor [weak self] in self?.publishMealQuietState() }
            }
        }
    }
}
