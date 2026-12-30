import CoreData
import Foundation
import UserNotifications
import UIKit

enum MealDiaryCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case breakfast, lunch, dinner, snack

    var title: String {
        switch self {
        case .breakfast: return "Morgenmad"
        case .lunch: return "Frokost"
        case .dinner: return "Aftensmad"
        case .snack: return "Snack"
        }
    }

    static func suggested(at date: Date, calendar: Calendar = .current) -> Self {
        switch calendar.component(.hour, from: date) {
        case 5..<11: return .breakfast
        case 11..<15: return .lunch
        case 17..<22: return .dinner
        default: return .snack
        }
    }
}

/// Private display data, captured with the confirmed draft. Never feed these
/// quantities into treatment calculations, HealthKit or remote integrations.
struct MealDiaryDetails: Codable, Equatable, Sendable {
    var food: FoodPortion?
    var proteinGrams: Double?
    var fatGrams: Double?
    var category: MealDiaryCategory?

    static func nutrient(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.count < 2 || parts[1].count <= 2,
              value.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
              let grams = Double(value), (0...500).contains(grams) else { return nil }
        return grams
    }

    func snapshot(for grams: Double) -> Self? {
        var copy = self
        if let source = food, let calculated = source.calculatedGrams {
            // The declaration and the weighed amounts belong to this meal. A
            // corrected total never changes the original ingredient weights.
            // Preserve the serving and source, never the barcode or learned choices.
            copy.food = FoodPortion(packageAmount: source.packageAmount, parts: source.parts,
                                    correctedGrams: abs(calculated - grams) > 0.000001 ? grams : nil,
                                    packageSource: source.packageSource, sourceKind: source.sourceKind,
                                    sharedPackage: source.sharedPackage)
        } else {
            copy.food = nil
        }
        return copy == Self() ? nil : copy
    }
}

/// Local coordination data only. Core Data remains the sole source of treatments and IOB/COB.
struct MealPlanMetadata: Codable, Equatable {
    let mealUUID: String
    let favoriteID: UUID?
    // A display-only snapshot survives renaming or deleting the favorite. Never exported.
    var mealName: String?
    var diary: MealDiaryDetails?
    // When History changes only the carb total, keep the original serving as
    // a reference. Do not silently carry its nutrients into a different portion.
    var diaryReferenceGrams: Double?
    var food: FoodPortion? { diary?.food }
    var proteinGrams: Double? { diaryReferenceGrams == nil ? diary?.proteinGrams : nil }
    var fatGrams: Double? { diaryReferenceGrams == nil ? diary?.fatGrams : nil }
    var category: MealDiaryCategory? { diary?.category }

    func validFood(for grams: Double) -> FoodPortion? {
        guard let food, lastStoredMealGrams == grams, let calculated = food.calculatedGrams,
              abs((food.correctedGrams ?? calculated) - (diaryReferenceGrams ?? grams)) <= 0.000001 else { return nil }
        // Reuse the current confirmed total with the existing corrected-portion
        // controls. The source weights and the first logged total stay immutable.
        return diaryReferenceGrams == nil ? food : diary?.snapshot(for: grams)?.food
    }
    // Older, manually logged meals have no calculator choices to restore.
    var nameOnly: Bool?
    var bolusUUID: String?
    let loggedAt: Date
    var plannedAt: Date?
    var followupAt: Date?
    var lastStoredMealDate: Date?
    var lastStoredMealGrams: Double?
    let pizzaPercentageNow: Int?
    let pizzaReminderMinutes: Int?
    var pizzaReminderEligible: Bool?
    var pizzaReminderAt: Date?

    init(mealUUID: String, bolusUUID: String?, loggedAt: Date, plannedAt: Date?, grams: Double,
         pizzaSettings: PizzaSplitSettings?, mealKind: TreatmentMealKind, favoriteID: UUID? = nil,
         mealName: String? = nil, diary: MealDiaryDetails? = nil) {
        self.favoriteID = favoriteID
        self.diary = diary?.snapshot(for: grams)
        self.mealName = Self.displayName(mealName)
        self.mealUUID = mealUUID
        self.bolusUUID = bolusUUID
        self.loggedAt = loggedAt
        self.plannedAt = plannedAt
        self.followupAt = plannedAt.flatMap { bolusUUID == nil ? nil : $0.addingTimeInterval(15 * 60) }
        self.lastStoredMealDate = plannedAt ?? loggedAt
        self.lastStoredMealGrams = grams
        let split = pizzaSettings?.isEnabled == true && mealKind == .slow
        self.pizzaPercentageNow = split ? pizzaSettings?.percentageNow : nil
        self.pizzaReminderMinutes = split ? pizzaSettings?.reminderMinutes : nil
        self.pizzaReminderEligible = split
        self.pizzaReminderAt = plannedAt == nil && split
            ? loggedAt.addingTimeInterval(TimeInterval((pizzaSettings?.reminderMinutes ?? 0) * 60)) : nil
    }

    static func displayName(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return trimmed.isEmpty ? nil : String(trimmed.prefix(90))
    }

    func resolvedName(in favorites: [PenFavoriteMeal]) -> String? {
        Self.displayName(mealName) ?? favoriteID.flatMap { id in
            Self.displayName(favorites.first { $0.id == id }?.name)
        }
    }

    func matchesLogAttempt(_ other: Self) -> Bool {
        mealUUID == other.mealUUID && favoriteID == other.favoriteID &&
            bolusUUID == other.bolusUUID && loggedAt == other.loggedAt &&
            plannedAt == other.plannedAt && lastStoredMealGrams == other.lastStoredMealGrams &&
            pizzaPercentageNow == other.pizzaPercentageNow &&
            pizzaReminderMinutes == other.pizzaReminderMinutes
    }

    static func pizzaDueAt(actualMealAt: Date, confirmedAt: Date, intervalMinutes: Int) -> Date {
        max(actualMealAt.addingTimeInterval(TimeInterval(intervalMinutes * 60)),
            confirmedAt.addingTimeInterval(15 * 60))
    }
}

/// A per-meal atomic file is staged before a calculator treatment save. A crash can leave an
/// orphan file, but cannot leave a verified planned treatment without its selected settings.
@MainActor final class MealPlanMetadataStore {
    enum StoreError: Error { case invalidIdentity, conflictingOperation, unreadable, writeFailed }
    static let shared = MealPlanMetadataStore()

    private let directory: URL
    private let fileManager: FileManager
    private let isProtectedFile: (URL) throws -> Bool
    private(set) var revision: UInt = 0
    // This transient index only locates candidate files; always re-read their saved contents.
    private var pizzaIndex: (since: Date, uuids: Set<String>)?
    private var favoriteIDsByMeal: [String: UUID]?

    fileprivate struct SavedMeal {
        let metadata: MealPlanMetadata
        let protectedRevision: UInt?
    }

    init(directory: URL? = nil, fileManager: FileManager = .default,
         isProtectedFile: @escaping (URL) throws -> Bool = { url in
             try url.resourceValues(forKeys: [.fileProtectionKey]).fileProtection == .completeUntilFirstUserAuthentication
         }) {
        self.fileManager = fileManager
        self.isProtectedFile = isProtectedFile
        let root = directory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = root.appendingPathComponent("PenDose/MealPlans", isDirectory: true)
    }

    func metadata(for uuid: String) throws -> MealPlanMetadata? {
        let url = try fileURL(for: uuid)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let metadata = try JSONDecoder().decode(MealPlanMetadata.self, from: Data(contentsOf: url))
            guard metadata.mealUUID == uuid else { throw StoreError.unreadable }
            return metadata
        } catch { throw StoreError.unreadable }
    }

    func stage(_ metadata: MealPlanMetadata) throws {
        if let existing = try self.metadata(for: metadata.mealUUID) {
            guard existing.matchesLogAttempt(metadata) else { throw StoreError.conflictingOperation }
            return
        }
        try replace(metadata)
    }

    func replace(_ metadata: MealPlanMetadata) throws {
        let url = try fileURL(for: metadata.mealUUID)
        do {
            // Reconciliation often yields the same saved values. Keep the existing durable
            // file only when its protection is also complete; a partial write must be repaired.
            if let saved = try? self.metadata(for: metadata.mealUUID), saved == metadata,
               let directoryAttributes = try? fileManager.attributesOfItem(atPath: directory.path),
               directoryAttributes[.protectionKey] as? FileProtectionType ==
                    .completeUntilFirstUserAuthentication,
               let fileAttributes = try? fileManager.attributesOfItem(atPath: url.path),
               fileAttributes[.protectionKey] as? FileProtectionType ==
                    .completeUntilFirstUserAuthentication {
                return
            }

            // Invalidate earlier reads even when part of the following write fails.
            revision &+= 1
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                          ofItemAtPath: directory.path)
            try JSONEncoder().encode(metadata).write(to: url, options: .atomic)
            try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                          ofItemAtPath: url.path)
            let handle = try FileHandle(forWritingTo: url)
            handle.synchronizeFile()
            try handle.close()
            favoriteIDsByMeal?[metadata.mealUUID] = metadata.favoriteID
            if let since = pizzaIndex?.since {
                if let due = metadata.pizzaReminderAt, due > since {
                    pizzaIndex?.uuids.insert(metadata.mealUUID)
                } else {
                    pizzaIndex?.uuids.remove(metadata.mealUUID)
                }
            }
        } catch {
            pizzaIndex = nil
            favoriteIDsByMeal = nil
            throw StoreError.writeFailed
        }
    }

    fileprivate func replace(_ metadata: MealPlanMetadata, previouslyRead: SavedMeal?) throws {
        if let previouslyRead, previouslyRead.protectedRevision == revision,
           previouslyRead.metadata == metadata { return }
        try replace(metadata)
    }

    func remove(uuid: String) throws {
        let url = try fileURL(for: uuid)
        try removeThumbnail(for: uuid)
        guard fileManager.fileExists(atPath: url.path) else { return }
        revision &+= 1
        try fileManager.removeItem(at: url)
        pizzaIndex?.uuids.remove(uuid)
        favoriteIDsByMeal?[uuid] = nil
    }

    // Optional, separate from the JSON read by reminders. No image bytes in favorites,
    // the treatment store, notification payloads, or background reconciliation.
    private func thumbnailURL(_ uuid: String) throws -> URL {
        try fileURL(for: uuid).deletingPathExtension().appendingPathExtension("jpg")
    }

    func saveThumbnail(_ jpeg: Data, for uuid: String) throws {
        guard !jpeg.isEmpty, jpeg.count <= 64 * 1024, let plan = try metadata(for: uuid),
              plan.plannedAt == nil else { throw StoreError.invalidIdentity }
        var url = try thumbnailURL(uuid)
        try jpeg.write(to: url, options: [.atomic, .completeFileProtection])
        revision &+= 1
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    func thumbnail(for uuid: String) -> Data? {
        guard let url = try? thumbnailURL(uuid), fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url), data.count <= 64 * 1024 else { return nil }
        return data
    }

    func removeThumbnail(for uuid: String) throws {
        let url = try thumbnailURL(uuid)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
            revision &+= 1
        }
    }

    func allMetadata() throws -> [MealPlanMetadata] {
        try readMeals(checkingProtection: false).map(\.metadata)
    }

    fileprivate func mealUUIDs(forFavorite id: UUID) throws -> [String] {
        if favoriteIDsByMeal == nil { _ = try readMeals(checkingProtection: false) }
        return favoriteIDsByMeal?.compactMap { $0.value == id ? $0.key : nil } ?? []
    }

    fileprivate func pizzaPlans(dueAfter now: Date) throws -> [MealPlanMetadata] {
        if pizzaIndex.map({ now < $0.since }) ?? true {
            _ = try readMeals(checkingProtection: false, now: now)
        }
        let plans = try (pizzaIndex?.uuids ?? []).compactMap { uuid -> MealPlanMetadata? in
            guard let plan = try metadata(for: uuid) else { throw StoreError.unreadable }
            guard let due = plan.pizzaReminderAt, due > now,
                  plan.pizzaPercentageNow != nil, plan.pizzaReminderEligible != false else { return nil }
            return plan
        }
        pizzaIndex = (now, Set(plans.map(\.mealUUID)))
        return plans
    }

    fileprivate func readMeals(checkingProtection: Bool, now: Date = .now) throws -> [SavedMeal] {
        pizzaIndex = nil
        favoriteIDsByMeal = nil
        let keys: [URLResourceKey]? = checkingProtection ? [.fileProtectionKey] : nil
        let urls: [URL]
        do {
            urls = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
                .filter { $0.pathExtension == "json" }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            pizzaIndex = (now, [])
            favoriteIDsByMeal = [:]
            return []
        }
        // Capture fresh protection once per directory and use each listed URL's prefetched value.
        let directoryIsProtected = checkingProtection &&
            (try? fileManager.attributesOfItem(atPath: directory.path)[.protectionKey] as? FileProtectionType)
                == .completeUntilFirstUserAuthentication
        let readRevision = revision
        let meals = try urls.map { url in
            guard let value = try metadata(for: url.deletingPathExtension().lastPathComponent) else {
                throw StoreError.unreadable
            }
            let verified = directoryIsProtected && (try? isProtectedFile(url)) == true
            return SavedMeal(metadata: value, protectedRevision: verified ? readRevision : nil)
        }
        pizzaIndex = (now, Set(meals.compactMap { meal in
            guard let due = meal.metadata.pizzaReminderAt, due > now else { return nil }
            return meal.metadata.mealUUID
        }))
        favoriteIDsByMeal = meals.reduce(into: [:]) { $0[$1.metadata.mealUUID] = $1.metadata.favoriteID }
        return meals
    }

    private func fileURL(for uuid: String) throws -> URL {
        guard let parsed = UUID(uuidString: uuid), parsed.uuidString == uuid.uppercased() else {
            throw StoreError.invalidIdentity
        }
        return directory.appendingPathComponent(uuid + ".json")
    }
}

/// A passive, noninteractive view reports completion of an already blocking presentation.
/// No polling or fixed delay: retry once after UIKit removes the view from its window.
@MainActor private final class MealReminderDismissalObserver: UIView {
    private var wasInWindow = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            wasInWindow = true
        } else if wasInWindow {
            wasInWindow = false
            // Finish the current UIKit removal before asking the existing owners to retry.
            DispatchQueue.main.async { MealPlanReminderCoordinator.presentationFinished() }
        }
    }
}

/// A successful fresh-store read is required before metadata cleanup or notification updates.
@MainActor enum MealPlanReminderCoordinator {
    /// Existing pending reminder identities are retried when a blocking presentation ends.
    static let presentationDidDismiss = Notification.Name("xdrip.mealReminder.presentationDidDismiss")

    static func presentationFinished() {
        NotificationCenter.default.post(name: presentationDidDismiss, object: nil)
    }

    static var hasPresentedController: Bool {
        guard let controller = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?
            .keyWindow?.rootViewController?.presentedViewController else { return false }
        // A binding can clear before UIKit finishes dismissing, and system share/alert views
        // do not all have a SwiftUI onDismiss. Observe the presentation container's removal;
        // never insert UIKit children into a SwiftUI-owned hosting view or replace its delegate.
        if let container = controller.presentationController?.containerView,
           !container.subviews.contains(where: { $0 is MealReminderDismissalObserver }) {
            container.addSubview(MealReminderDismissalObserver(frame: .zero))
        }
        return true
    }

    /// Delivery consumes only a handled destination. A blocked presentation/read can be retried
    /// with the original durable request, without touching any existing editor or calculator.
    @discardableResult
    static func deliverOpenRequest(coreDataManager: CoreDataManager, uuid: String, pizza: Bool,
        canPresent: Bool, present: (OpenDestination) -> Void, consume: (String) -> Void) -> Bool {
        guard canPresent else { return false }
        let destination = openDestination(coreDataManager: coreDataManager, uuid: uuid, pizza: pizza)
        present(destination)
        // Real sheets acknowledge from onAppear; setting a binding is not presentation.
        if case .notice = destination { consume(uuid) }
        return true
    }

    struct StoredTreatment {
        let uuid: String
        let type: TreatmentType
        let value: Double
        let date: Date
        let deleted: Bool
        let mealState: TreatmentMealState?
        let mealKind: TreatmentMealKind

        init(_ entry: TreatmentEntry) {
            uuid = entry.localTreatmentUUID ?? ""
            type = entry.treatmentType
            value = entry.value
            date = entry.date
            deleted = entry.treatmentdeleted
            mealState = entry.plannedMealStateRaw.flatMap(TreatmentMealState.init(rawValue:))
            mealKind = entry.mealKind
        }

        var isPlannedMeal: Bool { type == .Carbs && mealState == .planned && !deleted }
        var isConfirmedMeal: Bool { type == .Carbs && (mealState == nil || mealState == .confirmed) && !deleted }
    }

    enum MealStatus: Equatable { case planned, confirmed, cancelled, deleted, unavailable }

    static func storedTreatments(coreDataManager: CoreDataManager, uuids: [String]) throws -> [StoredTreatment] {
        try storedTreatmentValues(coreDataManager: coreDataManager, uuids: uuids, transform: StoredTreatment.init)
    }

    /// Resolve the persisted identity, not an age-limited list or a potentially stale row cache.
    /// An unavailable store is retryable and must not consume the notification's pending request.
    enum OpenDestination {
        case plannedMeal(TreatmentSnapshot)
        case pizza(String)
        case notice(String)
        case unavailable
    }

    static func openDestination(coreDataManager: CoreDataManager, uuid: String,
                                pizza: Bool) -> OpenDestination {
        let rows: [(StoredTreatment, TreatmentSnapshot)]
        do {
            rows = try storedTreatmentValues(coreDataManager: coreDataManager, uuids: [uuid]) {
                (StoredTreatment($0), TreatmentSnapshot(treatmentEntry: $0))
            }
        } catch { return .unavailable }
        guard rows.count <= 1 else { return .unavailable }
        guard let (meal, snapshot) = rows.first, meal.type == .Carbs, !meal.deleted else {
            return .notice("Måltidsplanen er slettet.")
        }
        if pizza {
            guard meal.isConfirmedMeal && meal.mealKind == .slow else {
                return .notice("Måltidet er ændret. Påmindelsen gælder ikke længere.")
            }
            return .pizza(uuid)
        }
        if meal.isPlannedMeal { return .plannedMeal(snapshot) }
        if meal.isConfirmedMeal { return .notice("Måltidet er allerede bekræftet.") }
        return .notice("Måltidsplanen er annulleret.")
    }

    private static func storedTreatmentValues<Value>(coreDataManager: CoreDataManager,
        uuids: [String], transform: (TreatmentEntry) -> Value) throws -> [Value] {
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
              !coordinator.persistentStores.isEmpty else {
            // Core Data can return an empty fetch with no stores attached. That is not
            // evidence that a previously saved meal was deleted.
            throw MealPlanMetadataStore.StoreError.unreadable
        }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var rows: [Value] = []
        var readError: Error?
        context.performAndWait {
            let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
            request.predicate = NSPredicate(format: "localTreatmentUUID IN %@", uuids)
            do { rows = try context.fetch(request).map(transform) }
            catch { readError = error }
        }
        if let readError { throw readError }
        return rows
    }

    static func status(coreDataManager: CoreDataManager, uuid: String) -> MealStatus {
        guard let rows = try? storedTreatments(coreDataManager: coreDataManager, uuids: [uuid]) else {
            return .unavailable
        }
        guard let meal = rows.first(where: { $0.uuid == uuid && $0.type == .Carbs }) else { return .deleted }
        if meal.deleted { return .deleted }
        if meal.isPlannedMeal { return .planned }
        if meal.isConfirmedMeal { return .confirmed }
        return .cancelled
    }

    /// Staged metadata can outlive a failed save. Only confirmed food in the persistent
    /// treatment store constitutes a previous meal, including the portion as actually logged.
    static func latestFavoriteMeal(favoriteID: UUID, coreDataManager: CoreDataManager,
                                   store: MealPlanMetadataStore? = nil, now: Date = .now) throws -> String? {
        try recentFavoriteMeals(favoriteID: favoriteID, coreDataManager: coreDataManager, store: store, now: now).first
    }

    /// Limit on-demand sensor reads to the latest ten actual portions of this kind and size.
    static func recentFavoriteMeals(favoriteID: UUID, coreDataManager: CoreDataManager,
                                    store: MealPlanMetadataStore? = nil, now: Date = .now) throws -> [String] {
        let uuids = try (store ?? .shared).mealUUIDs(forFavorite: favoriteID)
        guard !uuids.isEmpty else { return [] }
        let rows = try storedTreatmentValues(coreDataManager: coreDataManager, uuids: uuids) {
            (meal: StoredTreatment($0), valid: $0.hasValidMealMetadata)
        }
        let meals = try Dictionary(grouping: rows, by: { $0.meal.uuid }).values.compactMap { matches -> StoredTreatment? in
            guard matches.count == 1, let row = matches.first else { throw MealPlanMetadataStore.StoreError.unreadable }
            guard row.valid, row.meal.isConfirmedMeal, row.meal.date <= now,
                  row.meal.value.isFinite, row.meal.value > 0 else { return nil }
            return row.meal
        }
        guard let latest = meals.max(by: { ($0.date, $0.uuid) < ($1.date, $1.uuid) }) else { return [] }
        return meals.filter { $0.value == latest.value && $0.mealKind == latest.mealKind }
            .sorted { ($0.date, $0.uuid) > ($1.date, $1.uuid) }.prefix(10).map(\.uuid)
    }

    /// Only persisted reminder dates and confirmed, committed slow meals are eligible.
    /// A notification tap is a navigation event and is not required for this lookup.
    static func pendingPizzaUntil(coreDataManager: CoreDataManager, store: MealPlanMetadataStore,
                                  now: Date) throws -> Date? {
        let plans = try store.pizzaPlans(dueAfter: now)
        guard !plans.isEmpty else { return nil }
        let rows = try storedTreatmentValues(coreDataManager: coreDataManager, uuids: plans.map(\.mealUUID)) {
            (meal: StoredTreatment($0), valid: $0.hasValidMealMetadata)
        }
        let byUUID = Dictionary(grouping: rows, by: { $0.meal.uuid })
        return try plans.compactMap { plan -> Date? in
            guard let matches = byUUID[plan.mealUUID] else { return nil }
            guard matches.count == 1, let row = matches.first, row.valid else {
                throw MealPlanMetadataStore.StoreError.unreadable
            }
            let meal = row.meal
            guard meal.isConfirmedMeal, meal.mealKind == .slow, meal.date <= now else { return nil }
            guard meal.date == plan.lastStoredMealDate, meal.value == plan.lastStoredMealGrams,
                  meal.value.isFinite, meal.value > 0 else { throw MealPlanMetadataStore.StoreError.unreadable }
            return plan.pizzaReminderAt
        }.min()
    }

    /// Called only after the treatment/journal has verified the permanent store.
    @discardableResult
    static func refresh(coreDataManager: CoreDataManager, mealUUID: String,
                        confirmedAt: Date? = nil, now: Date = .now,
                        store: MealPlanMetadataStore? = nil,
                        onIssue: ((String) -> Void)? = nil) -> String? {
        refresh(coreDataManager: coreDataManager, mealUUID: mealUUID,
                confirmedAt: confirmedAt, now: now, store: store ?? .shared,
                onIssue: onIssue, savedMeal: nil) {
            try storedTreatments(coreDataManager: coreDataManager, uuids: $0)
        }
    }

    /// Reconciliation supplies one fresh, value-only snapshot for this synchronous pass.
    /// Standalone refreshes and asynchronous notification guards still read the store afresh.
    private static func refresh(coreDataManager: CoreDataManager, mealUUID: String,
        confirmedAt: Date? = nil, now: Date, store: MealPlanMetadataStore,
        onIssue: ((String) -> Void)?, savedMeal: MealPlanMetadataStore.SavedMeal?,
        readTreatments: ([String]) throws -> [StoredTreatment]) -> String? {
        do {
            let rows = try readTreatments([mealUUID])
            guard let meal = rows.first(where: { $0.uuid == mealUUID && $0.type == .Carbs && !$0.deleted }) else {
                PlannedMealReminder.cancel(uuid: mealUUID)
                PizzaSplitReminder.cancel(uuid: mealUUID)
                try store.remove(uuid: mealUUID)
                return nil
            }
            var metadata = try savedMeal?.metadata ?? store.metadata(for: mealUUID) ?? MealPlanMetadata(
                mealUUID: mealUUID, bolusUUID: nil, loggedAt: meal.date,
                plannedAt: meal.isPlannedMeal ? meal.date : nil, grams: meal.value,
                pizzaSettings: nil, mealKind: meal.mealKind)
            let savedMealDateChanged = metadata.lastStoredMealDate != nil &&
                metadata.lastStoredMealDate != meal.date
            let savedMealAmountChanged = metadata.lastStoredMealGrams != nil &&
                metadata.lastStoredMealGrams != meal.value
            if savedMealAmountChanged, let diary = metadata.diary,
               diary.food != nil || diary.proteinGrams != nil || diary.fatGrams != nil {
                let original = metadata.diaryReferenceGrams ?? metadata.lastStoredMealGrams
                metadata.diaryReferenceGrams = original == meal.value ? nil : original
            }
            let linkedBolus = try metadata.bolusUUID.flatMap { bolusUUID -> StoredTreatment? in
                try readTreatments([bolusUUID])
                    .first(where: { $0.uuid == bolusUUID && $0.type == .Insulin && !$0.deleted && $0.value > 0 })
            }
            if metadata.bolusUUID != nil && linkedBolus == nil { metadata.bolusUUID = nil }
            if meal.isPlannedMeal {
                if metadata.plannedAt != meal.date {
                    // Editing only moves a follow-up that has not already fallen due.
                    if let followupAt = metadata.followupAt, followupAt > now {
                        metadata.followupAt = metadata.bolusUUID == nil ? nil : meal.date.addingTimeInterval(15 * 60)
                    }
                    metadata.plannedAt = meal.date
                }
                if metadata.bolusUUID == nil { metadata.followupAt = nil }
                metadata.pizzaReminderAt = nil
                metadata.lastStoredMealDate = meal.date
                metadata.lastStoredMealGrams = meal.value
                try store.replace(metadata, previouslyRead: savedMeal)
                PizzaSplitReminder.cancel(uuid: mealUUID)
                if meal.date > now, let request = PlannedMealReminder.request(
                    uuid: mealUUID, grams: meal.value, bolusUnits: linkedBolus?.value,
                    at: meal.date, now: now) {
                    PlannedMealReminder.schedule(request, mealUUID: mealUUID, coreDataManager: coreDataManager,
                        expectedDate: meal.date, expectedGrams: meal.value,
                        expectedBolus: linkedBolus?.value, expectedDue: meal.date,
                        store: store, onIssue: onIssue)
                }
                if let due = metadata.followupAt, due > now,
                   let bolus = linkedBolus,
                   let request = PlannedMealReminder.followupRequest(
                    uuid: mealUUID, bolusUnits: bolus.value, at: due, now: now) {
                    PlannedMealReminder.schedule(request, mealUUID: mealUUID, coreDataManager: coreDataManager,
                        expectedDate: meal.date, expectedGrams: meal.value,
                        expectedBolus: bolus.value, expectedDue: due,
                        store: store, onIssue: onIssue)
                } else if linkedBolus == nil {
                    PlannedMealReminder.cancelFollowup(uuid: mealUUID)
                }
            } else {
                PlannedMealReminder.cancel(uuid: mealUUID)
                if !meal.isConfirmedMeal {
                    PizzaSplitReminder.cancel(uuid: mealUUID)
                    try store.remove(uuid: mealUUID)
                    return nil
                }
                if savedMealDateChanged || savedMealAmountChanged {
                    PizzaSplitReminder.cancel(uuid: mealUUID)
                    if savedMealDateChanged, let oldDue = metadata.pizzaReminderAt,
                       oldDue > now, let interval = metadata.pizzaReminderMinutes {
                        metadata.pizzaReminderAt = MealPlanMetadata.pizzaDueAt(
                            actualMealAt: meal.date, confirmedAt: now, intervalMinutes: interval)
                    }
                }
                metadata.lastStoredMealDate = meal.date
                metadata.lastStoredMealGrams = meal.value
                if let interval = metadata.pizzaReminderMinutes,
                   metadata.pizzaPercentageNow != nil, metadata.pizzaReminderEligible != false,
                   meal.mealKind == .slow {
                    if metadata.pizzaReminderAt == nil {
                        let confirmedAt = confirmedAt ?? now
                        metadata.pizzaReminderAt = MealPlanMetadata.pizzaDueAt(
                            actualMealAt: meal.date, confirmedAt: confirmedAt, intervalMinutes: interval)
                    }
                    try store.replace(metadata, previouslyRead: savedMeal)
                    if let due = metadata.pizzaReminderAt, due > now,
                       let request = PizzaSplitReminder.request(uuid: mealUUID, at: due, now: now) {
                        PizzaSplitReminder.schedule(request, mealUUID: mealUUID,
                            coreDataManager: coreDataManager, expectedDate: meal.date,
                            expectedDue: due, store: store, onIssue: onIssue)
                    } else if confirmedAt != nil, let due = metadata.pizzaReminderAt, due <= now {
                        // First delivery (including recovery) only. Routine reconciliation
                        // must not repeatedly warn about historical meals.
                        return MealReminderIssueCenter.overdue
                    }
                } else {
                    PizzaSplitReminder.cancel(uuid: mealUUID)
                    if meal.mealKind != .slow {
                        // A deliberate kind edit ends this meal's split. Retain the logged
                        // choice for audit, but do not revive its old request if edited back.
                        metadata.pizzaReminderEligible = false
                        metadata.pizzaReminderAt = nil
                    }
                    try store.replace(metadata, previouslyRead: savedMeal)
                }
            }
            return nil
        } catch {
            return "Registreret – påmindelsen kunne ikke oprettes. Kontrollér måltidsplanen."
        }
    }

    static func refreshLinkedMeals(coreDataManager: CoreDataManager, bolusUUID: String,
                                   store: MealPlanMetadataStore? = nil,
                                   onIssue: ((String) -> Void)? = nil) {
        let store = store ?? .shared
        guard let metadata = try? store.allMetadata() else {
            onIssue?("Påmindelserne kunne ikke afstemmes. Kontrollér måltidsplanen.")
            return
        }
        for item in metadata where item.bolusUUID == bolusUUID {
            if let warning = refresh(coreDataManager: coreDataManager, mealUUID: item.mealUUID,
                                     store: store, onIssue: onIssue) { onIssue?(warning) }
        }
    }

    static func reconcile(coreDataManager: CoreDataManager, journal: PenDoseLogJournal? = nil,
                          store: MealPlanMetadataStore? = nil, now: Date = .now,
                          readTreatments: (([String]) throws -> [StoredTreatment])? = nil,
                          onIssue: ((String) -> Void)? = nil) {
        let journal = journal ?? .shared
        let store = store ?? .shared
        guard let meals = try? store.readMeals(checkingProtection: true) else {
            onIssue?("Måltidsplanernes metadata kunne ikke læses.")
            return
        }
        guard !meals.isEmpty else { return }
        let rows: [StoredTreatment]
        do {
            let uuids = Array(Set(meals.flatMap { meal in
                [meal.metadata.mealUUID] + (meal.metadata.bolusUUID.map { [$0] } ?? [])
            }))
            rows = try readTreatments?(uuids) ?? storedTreatments(coreDataManager: coreDataManager, uuids: uuids)
        } catch {
            // A failed read is not evidence of deletion. Keep all metadata and requests.
            onIssue?("Påmindelserne kunne ikke afstemmes. Kontrollér måltidsplanen.")
            return
        }
        let rowsByUUID = Dictionary(grouping: rows, by: \.uuid)
        let journalIsReady = journal.recoveryState(coreDataManager: coreDataManager) == .ready
        for meal in meals {
            let item = meal.metadata
            let mealRows = rowsByUUID[item.mealUUID] ?? []
            let bolusRows = item.bolusUUID.flatMap { rowsByUUID[$0] } ?? []
            let hasMeal = mealRows.contains(where: { $0.type == .Carbs && !$0.deleted })
            let needsBolus = mealRows.contains(where: { $0.isPlannedMeal || $0.isConfirmedMeal })
            guard mealRows.count <= 1 && (!needsBolus || bolusRows.count <= 1) else {
                // Ambiguous identities must never select an arbitrary row or erase a plan.
                onIssue?("Påmindelserne kunne ikke afstemmes. Kontrollér måltidsplanen.")
                continue
            }
            // An unacknowledged operation can still become durable after this read.
            if !journalIsReady && !hasMeal { continue }
            if let warning = refresh(coreDataManager: coreDataManager, mealUUID: item.mealUUID,
                now: now, store: store, onIssue: onIssue, savedMeal: meal,
                readTreatments: { $0.flatMap { rowsByUUID[$0] ?? [] } }) { onIssue?(warning) }
        }
    }
}

enum MealNotificationRequest {
    /// Rebuild the relative trigger only after the asynchronous settings and store
    /// checks. Event time is immutable and must never become a new waiting period.
    static func atSubmission(_ request: UNNotificationRequest, dueAt: Date,
                             now: Date = .now) -> UNNotificationRequest? {
        let remaining = dueAt.timeIntervalSince(now)
        guard remaining.isFinite, remaining > 0 else { return nil }
        return UNNotificationRequest(identifier: request.identifier, content: request.content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false))
    }

    static func add(_ request: UNNotificationRequest, dueAt: Date, isStillCurrent: @escaping () -> Bool,
                    onStale: @escaping () -> Void, onIssue: ((String) -> Void)?) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard isStillCurrent() else { return }
                guard let current = atSubmission(request, dueAt: dueAt) else {
                    onIssue?(MealReminderIssueCenter.overdue)
                    return
                }
                guard settings.authorizationStatus == .authorized ||
                        settings.authorizationStatus == .provisional ||
                        settings.authorizationStatus == .ephemeral else {
                    onIssue?("Påmindelsen kunne ikke oprettes. Tillad notifikationer for xDrip i iOS-indstillinger.")
                    return
                }
                center.add(current) { error in
                    DispatchQueue.main.async {
                        if !isStillCurrent() {
                            // An older add callback can arrive after a newer request with the
                            // same stable identifier. Never remove by that identifier here:
                            // re-read the saved plan and let its current request replace ours.
                            onStale()
                        } else if error != nil {
                            onIssue?("Påmindelsen kunne ikke oprettes. Kontrollér notifikationsindstillingerne.")
                        } else if request.identifier.hasPrefix(PlannedMealReminder.identifierPrefix) {
                            NotificationCenter.default.post(name: PlannedMealReminder.scheduleChanged, object: nil)
                        }
                    }
                }
            }
        }
    }
}

private enum MealReminderNumber {
    static func text(_ value: Double, minimumFractionDigits: Int, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = minimumFractionDigits
        formatter.maximumFractionDigits = 4
        formatter.minusSign = "−"
        return formatter.string(from: NSNumber(value: value)) ?? "—"
    }
}

enum MealReminderIssueCenter {
    static let reported = Notification.Name("xdrip.mealReminder.issueReported")
    static let overdue = "Tidspunktet for påmindelsen er passeret. Kontrollér måltidet i Historik."
    static func report(_ message: String) {
        NotificationCenter.default.post(name: reported, object: message)
    }
}

/// A notification asks for confirmation; it never makes a planned meal count as eaten.
enum PlannedMealReminder {
    static let identifierPrefix = "xdrip.plannedMeal."
    static let scheduleChanged = Notification.Name("xdrip.plannedMeal.scheduleChanged")
    private static let dueKey = "plannedMealDue"

    struct Notice: Equatable {
        let due: Date
        let followup: Bool
    }

    /// Show only an actual, pending request for this plan. A relative interval
    /// must never restart just because the user reopens the diary.
    static func next(uuid: String, mealDate: Date, pending: [UNNotificationRequest], now: Date) -> Notice? {
        pending.compactMap { request -> Notice? in
            guard tappedUUID(from: request) == uuid,
                  let timestamp = request.content.userInfo[dueKey] as? Double, timestamp.isFinite else { return nil }
            let followup = request.identifier == followupIdentifier(for: uuid)
            let due = Date(timeIntervalSince1970: timestamp)
            let expected = mealDate.addingTimeInterval(followup ? 900 : 0)
            guard due > now, abs(due.timeIntervalSince(expected)) < 1 else { return nil }
            return Notice(due: due, followup: followup)
        }.min { $0.due < $1.due }
    }

    static func restriction(_ status: UNAuthorizationStatus, alerts: UNNotificationSetting,
                            sound: UNNotificationSetting) -> String? {
        switch status {
        case .provisional: return "Foreløbig tilladelse. Påmindelsen kan komme lydløst."
        case .ephemeral: return "Midlertidig tilladelse til påmindelser."
        case .authorized:
            if alerts != .enabled { return "Visning af varsler er begrænset." }
            return sound == .enabled ? nil : "Lyd er slået fra for påmindelser."
        default: return "Tillad notifikationer i Indstillinger for at få påmindelser."
        }
    }

    static let openRequested = Notification.Name("xdrip.plannedMeal.openRequested")
    static let uuidUserInfoKey = "plannedMealUUID"
    private static let pendingOpenKey = "plannedMealPendingOpenUUID"

    static func identifier(for uuid: String) -> String { identifierPrefix + "meal." + uuid }
    static func followupIdentifier(for uuid: String) -> String { identifierPrefix + "followup." + uuid }

    static func request(uuid: String, grams: Double, bolusUnits: Double?, at date: Date,
                        now: Date = .now, locale: Locale = .current) -> UNNotificationRequest? {
        let interval = date.timeIntervalSince(now)
        guard UUID(uuidString: uuid) != nil, grams.isFinite, grams > 0,
              interval > 0, interval <= TreatmentEditorViewModel.maximumFutureTreatmentInterval else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Tid til at spise"
        let gramsText = MealReminderNumber.text(grams, minimumFractionDigits: 0, locale: locale)
        if let bolusUnits, bolusUnits.isFinite, bolusUnits > 0 {
            let insulinText = MealReminderNumber.text(bolusUnits, minimumFractionDigits: 1, locale: locale)
            content.body = "Du har registreret \(insulinText) E til \(gramsText) g. Tryk og bekræft, når du spiser."
        } else {
            content.body = "\(gramsText) g er planlagt nu. Tryk og bekræft, når du spiser."
        }
        content.sound = .default
        content.userInfo = [uuidUserInfoKey: uuid, dueKey: date.timeIntervalSince1970]
        return UNNotificationRequest(identifier: identifier(for: uuid), content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
    }

    static func followupRequest(uuid: String, bolusUnits: Double, at date: Date,
                                now: Date = .now, locale: Locale = .current) -> UNNotificationRequest? {
        let interval = date.timeIntervalSince(now)
        guard UUID(uuidString: uuid) != nil, bolusUnits.isFinite, bolusUnits > 0, interval > 0 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Har du spist?"
        let insulinText = MealReminderNumber.text(bolusUnits, minimumFractionDigits: 1, locale: locale)
        content.body = "Du har registreret \(insulinText) E, men måltidet er ikke bekræftet. Åbn xDrip og kontrollér planen."
        content.sound = .default
        content.userInfo = [uuidUserInfoKey: uuid, dueKey: date.timeIntervalSince1970]
        return UNNotificationRequest(identifier: followupIdentifier(for: uuid), content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
    }

    @MainActor static func schedule(_ request: UNNotificationRequest, mealUUID: String,
                                    coreDataManager: CoreDataManager, expectedDate: Date,
                                    expectedGrams: Double, expectedBolus: Double?, expectedDue: Date,
                                    store: MealPlanMetadataStore,
                                    onIssue: ((String) -> Void)? = nil) {
        MealNotificationRequest.add(request, dueAt: expectedDue, isStillCurrent: {
            guard case .planned = MealPlanReminderCoordinator.status(coreDataManager: coreDataManager,
                                                                      uuid: mealUUID),
                  let rows = try? MealPlanReminderCoordinator.storedTreatments(
                    coreDataManager: coreDataManager, uuids: [mealUUID]),
                  let metadata = try? store.metadata(for: mealUUID),
                  let meal = rows.first(where: { $0.uuid == mealUUID }),
                  meal.date == expectedDate, meal.value == expectedGrams else { return false }
            let currentBolusUnits: Double?
            if let uuid = metadata.bolusUUID {
                guard let bolusRows = try? MealPlanReminderCoordinator.storedTreatments(
                    coreDataManager: coreDataManager, uuids: [uuid]) else { return false }
                currentBolusUnits = bolusRows.first(where: {
                    $0.uuid == uuid && $0.type == .Insulin && !$0.deleted && $0.value > 0
                })?.value
            } else {
                currentBolusUnits = nil
            }
            guard currentBolusUnits == expectedBolus else { return false }
            return request.identifier == followupIdentifier(for: mealUUID)
                ? metadata.followupAt == expectedDue : metadata.plannedAt == expectedDue
        }, onStale: {
            if let warning = MealPlanReminderCoordinator.refresh(coreDataManager: coreDataManager,
                mealUUID: mealUUID, store: store, onIssue: onIssue) { onIssue?(warning) }
        }, onIssue: onIssue)
    }

    static func cancelFollowup(uuid: String) {
        let id = followupIdentifier(for: uuid)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        NotificationCenter.default.post(name: scheduleChanged, object: nil)
    }

    static func cancel(uuid: String) {
        let ids = [identifier(for: uuid), followupIdentifier(for: uuid)]
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func tappedUUID(from request: UNNotificationRequest) -> String? {
        guard let uuid = request.content.userInfo[uuidUserInfoKey] as? String,
              UUID(uuidString: uuid) != nil,
              request.identifier == identifier(for: uuid) ||
                request.identifier == followupIdentifier(for: uuid) else { return nil }
        return uuid
    }

    static func recordTap(uuid: String) {
        UserDefaults.standard.set(uuid, forKey: pendingOpenKey)
        NotificationCenter.default.post(name: openRequested, object: nil)
    }

    static var pendingOpenUUID: String? { UserDefaults.standard.string(forKey: pendingOpenKey) }
    static func clearPendingOpenUUID(_ uuid: String) {
        guard pendingOpenUUID == uuid else { return }
        UserDefaults.standard.removeObject(forKey: pendingOpenKey)
    }
}

/// The 🍕 request opens a fresh calculation; its saved date never shifts on restart.
enum PizzaSplitReminder {
    static let identifierPrefix = "xdrip.pizzaSplit."
    static let uuidUserInfoKey = "pizzaMealUUID"
    static let openRequested = Notification.Name("xdrip.pizzaSplit.openRequested")
    private static let pendingOpenKey = "pizzaSplitPendingOpenUUID"

    static func identifier(for uuid: String) -> String { identifierPrefix + uuid }

    static func request(uuid: String, at date: Date, now: Date = .now) -> UNNotificationRequest? {
        let interval = date.timeIntervalSince(now)
        guard UUID(uuidString: uuid) != nil, interval > 0 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Opfølgning på langsomt måltid"
        content.body = "Tryk for at se glukoseudviklingen og få en ny vurdering i beregneren."
        content.sound = .default
        content.userInfo = [uuidUserInfoKey: uuid]
        return UNNotificationRequest(identifier: identifier(for: uuid), content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
    }

    static func request(uuid: String, after minutes: Int, now: Date = .now) -> UNNotificationRequest? {
        guard (15...240).contains(minutes) else { return nil }
        return request(uuid: uuid, at: now.addingTimeInterval(TimeInterval(minutes * 60)), now: now)
    }

    @MainActor static func schedule(_ request: UNNotificationRequest, mealUUID: String,
                                    coreDataManager: CoreDataManager, expectedDate: Date,
                                    expectedDue: Date, store: MealPlanMetadataStore,
                                    onIssue: ((String) -> Void)? = nil) {
        MealNotificationRequest.add(request, dueAt: expectedDue, isStillCurrent: {
            guard case .confirmed = MealPlanReminderCoordinator.status(coreDataManager: coreDataManager,
                                                                        uuid: mealUUID),
                  let rows = try? MealPlanReminderCoordinator.storedTreatments(
                    coreDataManager: coreDataManager, uuids: [mealUUID]),
                  let metadata = try? store.metadata(for: mealUUID),
                  let meal = rows.first(where: { $0.uuid == mealUUID }) else { return false }
            return meal.date == expectedDate && meal.mealKind == .slow &&
                metadata.pizzaReminderAt == expectedDue && metadata.pizzaPercentageNow != nil &&
                metadata.pizzaReminderEligible != false
        }, onStale: {
            if let warning = MealPlanReminderCoordinator.refresh(coreDataManager: coreDataManager,
                mealUUID: mealUUID, store: store, onIssue: onIssue) { onIssue?(warning) }
        }, onIssue: onIssue)
    }

    static func cancel(uuid: String) {
        let id = identifier(for: uuid)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    static func tappedUUID(from request: UNNotificationRequest) -> String? {
        guard let uuid = request.content.userInfo[uuidUserInfoKey] as? String,
              UUID(uuidString: uuid) != nil, request.identifier == identifier(for: uuid) else { return nil }
        return uuid
    }

    static func recordTap(uuid: String) {
        UserDefaults.standard.set(uuid, forKey: pendingOpenKey)
        NotificationCenter.default.post(name: openRequested, object: nil)
    }

    static var pendingOpenUUID: String? { UserDefaults.standard.string(forKey: pendingOpenKey) }
    static func clearPendingOpenUUID(_ uuid: String) {
        guard pendingOpenUUID == uuid else { return }
        UserDefaults.standard.removeObject(forKey: pendingOpenKey)
    }
}
