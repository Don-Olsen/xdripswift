import Combine
import CoreData
import Foundation
import UserNotifications

/// A check is attached to one saved, confirmed intake. Neither the model's
/// absorption duration nor the time we received the row sets this deadline.
struct LowFollowUp: Codable, Equatable, Identifiable {
    let id: String
    let grams: Double
    let takenAt: Date
    let revision: Date
    var dueAt: Date { takenAt.addingTimeInterval(15 * 60) }
    fileprivate var sourceID: String { String(id.dropFirst(6)) } // "local:" or "watch:"

    fileprivate static func fastEntry(_ entry: TreatmentEntry) -> Self? {
        guard !entry.isDeleted, !entry.treatmentdeleted, entry.isAppLocalTreatment,
              entry.isConfirmedMeal, entry.mealKind == .fast,
              entry.value.isFinite, entry.value > 0 else { return nil }
        let id: String
        if let source = entry.watchSourceUUID, !source.isEmpty {
            id = "watch:\(source)"
        } else if let local = entry.localTreatmentUUID, !local.isEmpty {
            id = "local:\(local)"
        } else { return nil }
        return Self(id: id, grams: entry.value, takenAt: entry.date,
                    revision: entry.knownAtForCurrentRevision ?? entry.date)
    }
}

/// Keep only unresolved checks and enough receipts to avoid re-opening checked
/// rows when the app is launched again. Core Data remains the treatment log.
private struct LowCheckLedger: Codable, Equatable {
    var open: [LowFollowUp] = []
    var checked: [LowFollowUp] = []
    var manualLowAt: Date?
    var sensorLowAt: Date?

    mutating func reconcile(_ intakes: [LowFollowUp]) {
        checked = checked.filter { intakes.contains($0) }
        open = intakes.filter { !checked.contains($0) }.sorted {
            if $0.takenAt == $1.takenAt { return $0.id < $1.id }
            return $0.takenAt < $1.takenAt
        }
    }

    /// The caller validates the source. Never clear solely because the clock
    /// advanced or use a previously accepted value to clear a different event.
    mutating func observe(at date: Date, mgdl: Double, manual: Bool, now: Date) -> Bool {
        guard !open.isEmpty else { return false }
        let limits = GlucoseForecastEngine.configuration
        guard (0...GlucoseForecastEngine.maximumGlucoseAge).contains(now.timeIntervalSince(date)),
              (limits.minimumGlucoseMgdl...limits.maximumGlucoseMgdl).contains(mgdl) else { return false }
        if mgdl < CarbohydrateAdvice.currentLowMgdl {
            if manual {
                manualLowAt = max(manualLowAt ?? date, date)
            } else {
                sensorLowAt = max(sensorLowAt ?? date, date)
            }
            return false
        }
        let oppositeLow = manual ? sensorLowAt : manualLowAt
        if let low = oppositeLow, now.timeIntervalSince(low) <= GlucoseForecastEngine.maximumGlucoseAge {
            return false
        }
        if let low = manual ? manualLowAt : sensorLowAt, date <= low { return false }
        let covered = open.filter { $0.dueAt <= date }
        guard !covered.isEmpty else { return false }
        checked += covered
        open.removeAll { $0.dueAt <= date }
        return true
    }
}

@MainActor final class LowFollowUpStore: ObservableObject {
    static let shared = LowFollowUpStore()
    nonisolated static let identifierPrefix = "xdrip.lowFollowUp."
    nonisolated static let changed = Notification.Name("xdrip.lowFollowUp.changed")
    @Published private(set) var pending: LowFollowUp?
    @Published private(set) var recentFast: CarbohydrateAdviceResult.FastCarbohydrates?
    @Published private(set) var manualCheck: ManualDoseGlucoseRecord?
    @Published private(set) var unavailable = false
    @Published private(set) var notificationIssue: String?
    @Published private(set) var possibleDuplicate = false
    private var scheduled: LowFollowUp?
    private var acceptedWatchReminders: [LowFollowUp] = []
    var watchReminders: [WatchLowReminder]? {
        let now = Date()
        let others = (ledger?.open ?? []).filter {
            $0.id.hasPrefix("watch:") && $0.id != pending?.id && $0.dueAt > now && $0.takenAt <= now
        }
        guard !others.isEmpty else { return nil }
        // Keep the existing 4 KiB wire limit for mixed-version clients.
        return others.prefix(10).map {
            WatchLowReminder(check: .init(id: $0.id, takenAt: $0.takenAt, dueAt: $0.dueAt, grams: $0.grams),
                             scheduled: !unavailable && acceptedWatchReminders.contains($0))
        }
    }
    var reminderIsScheduled: Bool { !unavailable && pending != nil && scheduled == pending }
    var blocksSuggestion: Bool { pending != nil || unavailable }

    private let file: URL
    private let schedules: Bool
    private var ledger: LowCheckLedger?
    private var ordinaryFast: LowFollowUp?
    // A validated reading may arrive before the first durable treatment fetch.
    private var lastCGM: (date: Date, mgdl: Double)?
    private weak var manager: CoreDataManager?
    private var observer: NSObjectProtocol?
    private var reminderTask: Task<Void, Never>?
    private var lastSubmission: [LowFollowUp]?
    private enum Failure: Error { case ambiguousIdentity, noStore }

    /// Tests use an isolated directory and no system notification center.
    init(directory: URL? = nil, schedules: Bool = true) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.file = base.appendingPathComponent("PenDose", isDirectory: true)
            .appendingPathComponent("low-checks.json")
        self.schedules = schedules
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        reminderTask?.cancel()
    }

    private func bind(_ data: CoreDataManager) {
        guard manager !== data else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        manager = data
        guard schedules else { return }
        // Only a successful writer save can start, change or remove a check.
        let owner = ObjectIdentifier(data)
        observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextDidSave,
            object: data.privateManagedObjectContext, queue: nil) { [weak self] note in
            guard [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey].contains(where: { key in
                (note.userInfo?[key] as? Set<NSManagedObject>)?.contains { $0 is TreatmentEntry } == true
            }) else { return }
            DispatchQueue.main.async {
                guard let self, let data = self.manager, ObjectIdentifier(data) == owner else { return }
                self.refresh(data)
            }
        }
    }

    private func storedLedger() throws -> LowCheckLedger {
        if let ledger { return ledger }
        do {
            let previous = try JSONDecoder().decode(LowCheckLedger.self, from: Data(contentsOf: file))
            ledger = previous
            return previous
        } catch CocoaError.fileReadNoSuchFile { return LowCheckLedger() }
    }

    private func publish(_ next: LowCheckLedger) throws {
        if next != (ledger ?? LowCheckLedger()) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        ledger = next
        // Never coalesce different IDs. Near-identical active entries merit
        // human review, especially after an offline Watch synchronisation.
        let duplicate = next.open.enumerated().contains { index, event in
            next.open.dropFirst(index + 1).prefix { $0.takenAt.timeIntervalSince(event.takenAt) <= 60 }
                .contains { $0.grams == event.grams }
        }
        let changed = pending != next.open.first || unavailable || possibleDuplicate != duplicate
        if possibleDuplicate != duplicate { possibleDuplicate = duplicate }
        if pending != next.open.first { pending = next.open.first }
        if unavailable { unavailable = false }
        if changed { NotificationCenter.default.post(name: Self.changed, object: self) }
    }

    private func readFailed() {
        guard !unavailable else { return }
        unavailable = true
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// Read directly from the persistent store, not from either context's
    /// optimistic edit buffer. Recent rows discover intakes on upgrade. Open
    /// check IDs outlive that window, including an offline hand-back from Watch.
    func refresh(_ coreDataManager: CoreDataManager, now: Date = .now) {
        bind(coreDataManager)
        do {
            let previous = try storedLedger()
            var next = previous
            guard let store = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
                  !store.persistentStores.isEmpty else { throw Failure.noStore }
            let reader = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
            reader.persistentStoreCoordinator = store
            let cutoff = now.addingTimeInterval(-CarbohydrateAdvice.recentFastCarbohydrateInterval)
            let ids = previous.open.map(\.sourceID)
            let request = TreatmentEntry.fetchRequest()
            request.predicate = NSPredicate(format: """
                (treatmentdeleted == NO OR treatmentdeleted == nil) AND date <= %@ AND
                treatmentType IN %@ AND (date >= %@ OR createdAt >= %@ OR modifiedAt >= %@
                OR localTreatmentUUID IN %@ OR watchSourceUUID IN %@)
                """, now as NSDate, [TreatmentType.Carbs.rawValue, TreatmentType.BgCheck.rawValue],
                cutoff as NSDate, cutoff as NSDate, cutoff as NSDate, ids, ids)
            request.returnsObjectsAsFaults = false
            let entries = try reader.fetch(request)
            var seen = Set<String>()
            var rescue: [LowFollowUp] = []
            var ordinary: LowFollowUp?
            var manual: ManualDoseGlucoseRecord?
            for entry in entries {
                if entry.treatmentType == .BgCheck, entry.isAppLocalTreatment,
                   now.timeIntervalSince(entry.date) <= GlucoseForecastEngine.maximumGlucoseAge,
                   let recorded = entry.knownAtForCurrentRevision, recorded <= now,
                   let value = ManualDoseGlucoseRecord(valueMgdl: entry.value,
                       measuredAt: entry.date, recordedAt: recorded) {
                    if let prior = manual, prior.measuredAt > value.measuredAt ||
                        (prior.measuredAt == value.measuredAt && prior.valueMgdl <= value.valueMgdl) {
                        continue
                    }
                    manual = value
                }
                guard let intake = LowFollowUp.fastEntry(entry) else { continue }
                guard seen.insert(intake.id).inserted else { throw Failure.ambiguousIdentity }
                if TherapyMetricsManager.isRescueCarbohydrate(entry) {
                    rescue.append(intake)
                } else if intake.takenAt > cutoff, intake.takenAt > (ordinary?.takenAt ?? .distantPast) {
                    ordinary = intake
                }
            }
            next.reconcile(rescue)
            // Examine both sources for a conflicting low before either can
            // settle an overdue check. Do the same on cold start and late sync.
            if let lastCGM, lastCGM.mgdl < CarbohydrateAdvice.currentLowMgdl {
                _ = next.observe(at: lastCGM.date, mgdl: lastCGM.mgdl, manual: false, now: now)
            }
            if let manual {
                _ = next.observe(at: manual.measuredAt, mgdl: manual.valueMgdl, manual: true, now: now)
            }
            if let lastCGM, lastCGM.mgdl >= CarbohydrateAdvice.currentLowMgdl {
                _ = next.observe(at: lastCGM.date, mgdl: lastCGM.mgdl, manual: false, now: now)
            }
            if manualCheck != manual { manualCheck = manual }
            // Never make an older ordinary snack look like the treatment that
            // caused the hold. Offer an edit only for the latest eligible row.
            if let date = rescue.map(\.takenAt).max(), date >= (ordinary?.takenAt ?? .distantPast) { ordinary = nil }
            ordinaryFast = ordinary
            let recent = ordinary.map { CarbohydrateAdviceResult.FastCarbohydrates(
                stableIdentity: $0.id, grams: $0.grams, date: $0.takenAt) }
            if recentFast != recent { recentFast = recent }
            try publish(next)
            if lastSubmission != next.open {
                schedule(previous: previous.open, current: next.open)
            }
        } catch { readFailed() }
    }

    func invalidateReading() { lastCGM = nil }

    func recheckReminders() {
        guard !unavailable, let current = ledger?.open, current.contains(where: { $0.dueAt > Date() }) else { return }
        schedule(previous: current, current: current)
    }

    func observeReading(measuredAt: Date, glucoseMgdl: Double, now: Date = .now) {
        let limits = GlucoseForecastEngine.configuration
        guard (0...GlucoseForecastEngine.maximumGlucoseAge).contains(now.timeIntervalSince(measuredAt)),
              (limits.minimumGlucoseMgdl...limits.maximumGlucoseMgdl).contains(glucoseMgdl) else { return }
        if let latest = lastCGM, latest.date > measuredAt ||
            (latest.date == measuredAt && latest.mgdl <= glucoseMgdl) { return }
        lastCGM = (measuredAt, glucoseMgdl)
        if let pending, measuredAt >= pending.dueAt, let manager, glucoseMgdl >= CarbohydrateAdvice.currentLowMgdl {
            // Re-read in case a committed manual check or time edit raced the
            // writer observer. Old sensor data cannot clear a revised deadline.
            refresh(manager, now: now)
        } else {
            _ = check(measuredAt: measuredAt, glucoseMgdl: glucoseMgdl, manual: false, now: now)
        }
    }

    @discardableResult
    func confirmCheck(measuredAt: Date, glucoseMgdl: Double, now: Date = .now) -> Bool {
        check(measuredAt: measuredAt, glucoseMgdl: glucoseMgdl, manual: true, now: now)
    }

    private func check(measuredAt: Date, glucoseMgdl: Double, manual: Bool, now: Date) -> Bool {
        guard !unavailable, var next = ledger else { return false }
        let previous = next.open
        let accepted = next.observe(at: measuredAt, mgdl: glucoseMgdl, manual: manual, now: now)
        guard next != ledger else { return false }
        do {
            try publish(next)
            if accepted { schedule(previous: previous, current: next.open) }
            return accepted
        } catch { readFailed(); return false }
    }

    func editablePendingEntry(in data: CoreDataManager) -> TreatmentEntry? {
        guard let pending else { return nil }
        return editable(pending, rescue: true, in: data)
    }

    func editableFastEntry(for recent: CarbohydrateAdviceResult.FastCarbohydrates,
                           in data: CoreDataManager) -> TreatmentEntry? {
        guard recent == recentFast, let ordinaryFast else { return nil }
        return editable(ordinaryFast, rescue: false, in: data)
    }

    private func editable(_ expected: LowFollowUp, rescue: Bool, in data: CoreDataManager) -> TreatmentEntry? {
        guard manager === data, !unavailable else { return nil }
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(format: expected.id.hasPrefix("watch:") ?
            "watchSourceUUID == %@" : "localTreatmentUUID == %@", expected.sourceID)
        request.fetchLimit = 2
        let context = data.mainManagedObjectContext
        guard let rows = try? context.fetch(request), rows.count == 1, let row = rows.first,
              !row.hasChanges, LowFollowUp.fastEntry(row) == expected,
              TherapyMetricsManager.isRescueCarbohydrate(row) == rescue else { return nil }
        return row
    }

    nonisolated private static func identifier(_ event: LowFollowUp) -> String {
        identifierPrefix + event.id
    }

    func isCurrent(_ request: UNNotificationRequest) -> Bool {
        guard let token = request.content.userInfo["due"] as? Double,
              let revision = request.content.userInfo["revision"] as? Double else { return false }
        return ledger?.open.contains {
            request.identifier == Self.identifier($0) && token == $0.dueAt.timeIntervalSinceReferenceDate &&
                revision == $0.revision.timeIntervalSinceReferenceDate
        } == true
    }

    private func schedule(previous: [LowFollowUp], current: [LowFollowUp]) {
        acceptedWatchReminders.removeAll { !current.contains($0) }
        if scheduled != current.first { scheduled = current.first.flatMap { acceptedWatchReminders.contains($0) ? $0 : nil } }
        lastSubmission = current
        guard schedules else { return }
        let replaced = reminderTask
        replaced?.cancel()
        let currentIDs = Set(current.map(Self.identifier))
        let removed = previous.map(Self.identifier).filter { !currentIDs.contains($0) }
        if notificationIssue != nil { notificationIssue = nil }
        guard !current.isEmpty || !removed.isEmpty else { return }
        reminderTask = Task { @MainActor [weak self] in
            // Serialize replacements: an older in-flight add must finish before
            // removing its ID. Even a superseded task must clean up its removals.
            _ = await replaced?.value
            let center = UNUserNotificationCenter.current()
            if !removed.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: removed)
                center.removeDeliveredNotifications(withIdentifiers: removed)
            }
            guard !Task.isCancelled, current.contains(where: { $0.dueAt > Date() }) else { return }
            let settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            guard [.authorized, .ephemeral, .provisional].contains(settings.authorizationStatus) else {
                guard let self else { return }
                self.scheduled = nil
                self.acceptedWatchReminders.removeAll()
                self.notificationIssue = "Beskeder er slået fra. Kontrollér tidspunktet her."
                NotificationCenter.default.post(name: Self.changed, object: self)
                return
            }
            let alertCapable = settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
            for event in current {
                guard !Task.isCancelled else { return }
                let content = UNMutableNotificationContent()
                content.title = "Mål blodsukker nu"
                content.body = "Kontrol efter hurtige kulhydrater. Åbn xDrip for at se den aktuelle måling."
                content.sound = .default
                content.userInfo = ["due": event.dueAt.timeIntervalSinceReferenceDate,
                                    "revision": event.revision.timeIntervalSinceReferenceDate]
                let remaining = event.dueAt.timeIntervalSinceNow
                guard remaining > 0 else { continue }
                let request = UNNotificationRequest(identifier: Self.identifier(event), content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false))
                do {
                    try await center.add(request)
                    if !Task.isCancelled, let self {
                        let prior = self.scheduled
                        let wasAccepted = self.acceptedWatchReminders.contains(event)
                        if event.id.hasPrefix("watch:") {
                            if !alertCapable { self.acceptedWatchReminders.removeAll { $0 == event } }
                            else if !wasAccepted { self.acceptedWatchReminders.append(event) }
                        }
                        if self.pending == event { self.scheduled = alertCapable ? event : nil }
                        if !alertCapable { self.notificationIssue = "Advarsler er begrænset. Kontrollér tidspunktet her." }
                        if prior != self.scheduled || wasAccepted != self.acceptedWatchReminders.contains(event) {
                            NotificationCenter.default.post(name: Self.changed, object: self)
                        }
                    }
                }
                catch {
                    if !Task.isCancelled, let self {
                        self.acceptedWatchReminders.removeAll { $0 == event }
                        if self.scheduled == event { self.scheduled = nil }
                        self.notificationIssue = "Påmindelsen kunne ikke oprettes. Kontrollér tidspunktet her."
                        NotificationCenter.default.post(name: Self.changed, object: self)
                    }
                }
            }
        }
    }
}
