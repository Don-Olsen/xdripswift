//
//  TreatmentsViewModel.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI
import CoreData
import OSLog

/// Loads treatment snapshots and applies the selected day and persisted filters.
///
/// Core Data objects are converted to value snapshots before publication so the SwiftUI list does
/// not retain managed objects while rows are filtered, edited or deleted.
@MainActor final class TreatmentsViewModel: ObservableObject {
    // MARK: - @Published properties

    private(set) var mealContinuations: Set<NSManagedObjectID> = []
    // Published with filteredTreatments. The temporary override never changes stored filters.
    enum DayReadStatus { case waiting, loaded, failed, uncertainWrite }
    private(set) var dayReadStatus: DayReadStatus = .waiting
    private(set) var hiddenByFilters = 0
    private(set) var showingAllForDay = false
    @Published private(set) var filteredTreatments: [TreatmentSnapshot] = []
    @Published private(set) var mealDiary: MealDiaryDay?
    @Published private(set) var selectedDateDayName = ""
    @Published private(set) var showBasalFilter = UserDefaults.standard.dataFlowPolicy.showsPumpData
    @Published var datePickerReset = UUID()

    @Published private(set) var showSmallBolusTreatments = UserDefaults.standard.showSmallBolusTreatmentsInList
    @Published private(set) var showBolusTreatments = UserDefaults.standard.showBolusTreatmentsInList
    @Published private(set) var showCarbsTreatments = UserDefaults.standard.showCarbsTreatmentsInList
    @Published private(set) var showBasalTreatments = UserDefaults.standard.showBasalTreatmentsInList
    @Published private(set) var showBgCheckTreatments = UserDefaults.standard.showBgCheckTreatmentsInList
    @Published private(set) var showBasalInjectionTreatments = UserDefaults.standard.showBasalInjectionTreatmentsInList
    @Published private(set) var showNoteTreatments = UserDefaults.standard.showNoteTreatmentsInList
    @Published private(set) var selectedDate: Date
    @Published var deletionFailureMessage: String?

    // MARK: - private properties

    let coreDataManager: CoreDataManager
    private let treatmentEntryAccessor: TreatmentEntryAccessor
    private let localSaveJournal: PenDoseLogJournal
    private let therapyMetricsManager: TherapyMetricsManager
    private let localSaveOverride: (() -> Bool)?
    private let loadTreatments: (Date, Calendar) -> [TreatmentEntry]?
    private let reconcileReminders: () -> Void
    private let clock: () -> Date
    private let calendarProvider: () -> Calendar
    private var followsCurrentDay = true
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataTreatments)

    private var daySnapshots: [TreatmentSnapshot] = []
    private var displayedMealLinkRevision: UInt?
    // Keep only this day's visible meals. No history-wide file scan or per-row body I/O.
    private var visiblePlans: [String: MealPlanMetadata] = [:]
    private var didInitializeView = false
    private var loadedTreatmentRevision: Int?
    private var loadedCalendar: Calendar?
    private var snapshotDay: Date?
    private var lastSettings = ListSettings()

    /// Only source preferences require new treatment snapshots. Display settings reuse the loaded
    /// rows; unrelated defaults must not fetch history, reconcile files or republish the list.
    private struct ListSettings: Equatable {
        let filters: [Bool]
        let smallBolusThreshold: Double
        let usesMgDl: Bool
        let quickCarbs: Double?
        let sourcePolicy: [Bool]
        let insulinSource: String?
        let carbsSource: String?
        let importsInsulin: Bool
        let importsCarbs: Bool
        let exportsToNightscout: Bool
        let cutover: TreatmentSourceCutover?
        let invalidCutover: Bool

        func hasSameTreatmentSources(as other: Self) -> Bool {
            sourcePolicy == other.sourcePolicy && exportsToNightscout == other.exportsToNightscout &&
                insulinSource == other.insulinSource &&
                carbsSource == other.carbsSource && importsInsulin == other.importsInsulin &&
                importsCarbs == other.importsCarbs && cutover == other.cutover &&
                invalidCutover == other.invalidCutover
        }

        init() {
            let defaults = UserDefaults.standard
            let policy = defaults.dataFlowPolicy
            let importer = HealthKitTherapyImportManager.shared
            filters = [defaults.showSmallBolusTreatmentsInList, defaults.showBolusTreatmentsInList,
                defaults.showCarbsTreatmentsInList, defaults.showBasalTreatmentsInList,
                defaults.showBgCheckTreatmentsInList, defaults.showBasalInjectionTreatmentsInList,
                defaults.showNoteTreatmentsInList]
            smallBolusThreshold = defaults.smallBolusTreatmentThreshold
            usesMgDl = defaults.bloodGlucoseUnitIsMgDl
            quickCarbs = defaults.quickCarbohydrateGrams
            sourcePolicy = [policy.importsTherapyFromCareLink, policy.importsTreatmentsFromNightscout,
                            policy.showsPumpData]
            insulinSource = importer.selectedSource(.insulin)?.bundleIdentifier
            carbsSource = importer.selectedSource(.carbohydrates)?.bundleIdentifier
            importsInsulin = importer.isEnabled(.insulin)
            importsCarbs = importer.isEnabled(.carbohydrates)
            exportsToNightscout = policy.exportsTreatmentsToNightscout && defaults.nightscoutUrl != nil
            cutover = TreatmentSourceCutover.current()
            invalidCutover = TreatmentSourceCutover.hasInvalidStoredValue()
        }
    }

    // MARK: - initialization

    init(coreDataManager: CoreDataManager, localSaveJournal: PenDoseLogJournal? = nil,
         localSaveOverride: (() -> Bool)? = nil,
         therapyMetricsManager: TherapyMetricsManager = .shared,
         clock: @escaping () -> Date = Date.init,
         calendarProvider: @escaping () -> Calendar = { .current },
         loadTreatments: (() -> [TreatmentEntry]?)? = nil,
         reconcileReminders: (() -> Void)? = nil) {
        self.coreDataManager = coreDataManager
        let accessor = TreatmentEntryAccessor(coreDataManager: coreDataManager)
        self.treatmentEntryAccessor = accessor
        let journal = localSaveJournal ?? .shared
        self.localSaveJournal = journal
        self.loadTreatments = { date, calendar in
            if let loadTreatments { return loadTreatments() }
            return try? accessor.diaryTreatments(day: date, calendar: calendar)
        }
        self.reconcileReminders = reconcileReminders ?? {
            MealPlanReminderCoordinator.reconcile(coreDataManager: coreDataManager,
                journal: journal, onIssue: MealReminderIssueCenter.report)
        }
        self.localSaveOverride = localSaveOverride
        self.therapyMetricsManager = therapyMetricsManager
        self.clock = clock
        self.calendarProvider = calendarProvider
        self.selectedDate = calendarProvider().startOfDay(for: clock())

        updateDayName()
    }

    // MARK: - public functions

    /// First presentation loads fresh rows. Reopening an unchanged, successfully loaded list
    /// reuses its snapshots; reminder reconciliation still retries protected-data/notification work.
    func initializeViewIfNeeded() {
        if didInitializeView {
            let dayChanged = updateSelectedDayIfNeeded()
            if !dayChanged, !localSaveJournal.hasPendingLog, let loadedTreatmentRevision,
               loadedTreatmentRevision == therapyMetricsManager.treatmentChangeRevision,
               !therapyMetricsManager.hasUncommittedTreatmentChanges,
               snapshotDay == selectedDate, loadedCalendar == calendarProvider(),
               ListSettings().hasSameTreatmentSources(as: lastSettings) {
                handleUserDefaultsDidChange()
                reconcileReminders()
                return
            }
        }

        didInitializeView = true
        reloadTreatments()
    }

    func reloadTreatments() {
        reloadDay(reconcile: true)
    }

    private func reloadDay(reconcile: Bool) {
        updateSelectedDayIfNeeded()
        // A failed child-context save can still be visible to a fetch on that same
        // context. Only inspect the reconciled history after reopening the store.
        if localSaveJournal.hasPendingLog,
           localSaveJournal.recoveryState(coreDataManager: coreDataManager) == .awaitingRestart {
            dayReadStatus = .uncertainWrite
            loadedTreatmentRevision = nil
            applyFilters()
            return
        }
        // The previous snapshots stay immutable until the parent save is durable. A day
        // rollover still filters those snapshots so yesterday's rows cannot appear under today.
        guard !therapyMetricsManager.hasUncommittedTreatmentChanges else {
            dayReadStatus = .waiting
            loadedTreatmentRevision = nil
            applyFilters()
            return
        }
        let settings = ListSettings()
        let revision = therapyMetricsManager.treatmentChangeRevision
        let calendar = calendarProvider()
        guard let fetched = loadTreatments(selectedDate, calendar) else {
            dayReadStatus = .failed
            loadedTreatmentRevision = nil
            applyFilters()
            return
        }
        let importer = HealthKitTherapyImportManager.shared
        let cutover = TreatmentSourceCutover.current()
        // Match the source, cutover and origin-dedup rules used by live IOB/COB. Turning the
        // Health importer off at cutover must not hide the already imported mySugr history.
        let eligibleActualIDs = Set(TherapyMetricsManager.eligibleTreatments(
            fetched.filter { !$0.treatmentdeleted && ($0.treatmentType == .Insulin || $0.treatmentType == .Carbs) },
            policy: UserDefaults.standard.dataFlowPolicy,
            insulinSource: importer.selectedSource(.insulin)?.bundleIdentifier,
            carbsSource: importer.selectedSource(.carbohydrates)?.bundleIdentifier,
            insulinEnabled: importer.isEnabled(.insulin),
            carbsEnabled: importer.isEnabled(.carbohydrates),
            cutover: cutover
        ).map(\.objectID))
        let treatments = fetched.filter { entry in
            guard !entry.treatmentdeleted else { return false }
            if entry.treatmentType == .Insulin || entry.treatmentType == .Carbs {
                if entry.isPlannedMeal || entry.isCancelledMeal {
                    // A plan stays visible for editing/history, but is never counted as eaten.
                    guard entry.isAppLocalTreatment else { return false }
                    guard let cutover else { return true }
                    return cutover.permitsLocal(eventDate: entry.date,
                        localTreatmentUUID: entry.localTreatmentUUID,
                        watchSourceUUID: entry.watchSourceUUID)
                }
                return eligibleActualIDs.contains(entry.objectID)
            }
            guard entry.isHealthKitImported else { return true }
            let kind: HealthTherapyImportKind = entry.treatmentType == .Insulin ? .insulin : .carbohydrates
            return importer.isEnabled(kind) &&
                entry.healthKitSourceBundleIdentifier == importer.selectedSource(kind)?.bundleIdentifier
        }

        // Rows and edit routes retain object IDs rather than managed objects. Make those IDs
        // permanent before publication, even when the asynchronous parent save is still pending.
        let temporaryTreatments = treatments.filter { $0.objectID.isTemporaryID }
        do {
            if !temporaryTreatments.isEmpty {
                try coreDataManager.mainManagedObjectContext.obtainPermanentIDs(for: temporaryTreatments)
            }
        } catch {
            dayReadStatus = .failed
            trace("failed to obtain permanent treatment IDs", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
            loadedTreatmentRevision = nil
            applyFilters()
            return
        }

        let snapshots = treatments.map {
            TreatmentSnapshot(treatmentEntry: $0, exportsToNightscout: settings.exportsToNightscout)
        }
        guard revision == therapyMetricsManager.treatmentChangeRevision,
              !therapyMetricsManager.hasUncommittedTreatmentChanges,
              settings.hasSameTreatmentSources(as: ListSettings()) else {
            dayReadStatus = .waiting
            loadedTreatmentRevision = nil
            applyFilters()
            return
        }
        dayReadStatus = .loaded
        daySnapshots = snapshots
        if lastSettings.filters != settings.filters { showingAllForDay = false }
        lastSettings = settings
        loadedTreatmentRevision = revision
        loadedCalendar = calendar
        snapshotDay = selectedDate
        syncFilterSettingsFromUserDefaults()
        applyFilters()
        if reconcile { reconcileReminders() }
    }

    func plannedMealSnapshot(uuid: String) -> TreatmentSnapshot? {
        daySnapshots.first { $0.localTreatmentUUID == uuid && $0.isPlannedMeal }
    }

    func handleUserDefaultsDidChange() {
        let settings = ListSettings()
        guard settings != lastSettings else { return }
        guard loadedTreatmentRevision != nil,
              settings.hasSameTreatmentSources(as: lastSettings),
              !updateSelectedDayIfNeeded() else {
            reloadTreatments()
            return
        }
        if lastSettings.filters != settings.filters { showingAllForDay = false }
        lastSettings = settings
        syncFilterSettingsFromUserDefaults()
        // Snapshot formatting reads current units/thresholds, and quick-carbs controls redraw
        // with this publication. Neither presentation change needs a database/reminder pass.
        applyFilters()
    }

    /// Data changes must not depend on an incidental defaults write. Ignore glucose-only/status
    /// notifications and wait for the existing durable treatment commit before refreshing rows.
    func handlePersistenceFailure(in context: AnyObject?) {
        guard context === coreDataManager.mainManagedObjectContext ||
                context === coreDataManager.privateManagedObjectContext,
              localSaveJournal.hasPendingLog else { return }
        reloadDay(reconcile: false)
    }

    func handleTherapyMetricsChanged() {
        guard didInitializeView || loadedTreatmentRevision != nil,
              loadedTreatmentRevision != therapyMetricsManager.treatmentChangeRevision,
              !therapyMetricsManager.hasUncommittedTreatmentChanges else { return }
        reloadTreatments()
    }

    func recentDay(daysAgo: Int) -> Date {
        let calendar = calendarProvider()
        let today = calendar.startOfDay(for: clock())
        return calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
    }

    func selectedDateChanged(_ newDate: Date) {
        let now = clock()
        let calendar = calendarProvider()
        showingAllForDay = false
        selectedDate = calendar.startOfDay(for: min(newDate, now))
        followsCurrentDay = calendar.isDate(selectedDate, inSameDayAs: now)
        updateDayName()
        if dayReadStatus != .loaded || snapshotDay != selectedDate || loadedCalendar != calendar {
            reloadDay(reconcile: false)
        } else {
            applyFilters()
        }
        datePickerReset = UUID()
    }

    /// Midnight notifications may be missed while suspended; foreground/tab reloads also check.
    /// An explicitly selected historical day remains selected until the user returns to today.
    func handleCurrentDayChanged() {
        guard updateSelectedDayIfNeeded() else { return }
        reloadTreatments()
    }

    func toggleShowAllForDay() {
        guard hiddenByFilters > 0 else { return }
        showingAllForDay.toggle()
        applyFilters()
    }

    func toggleSmallBolusFilter() {
        guard showBolusTreatments else {
            return
        }

        UserDefaults.standard.showSmallBolusTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    func toggleBolusFilter() {
        UserDefaults.standard.showBolusTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    func toggleCarbsFilter() {
        UserDefaults.standard.showCarbsTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    func toggleBasalFilter() {
        UserDefaults.standard.showBasalTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    func toggleBgCheckFilter() {
        UserDefaults.standard.showBgCheckTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    func toggleBasalInjectionFilter() {
        UserDefaults.standard.showBasalInjectionTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    func toggleNoteFilter() {
        UserDefaults.standard.showNoteTreatmentsInList.toggle()
        handleUserDefaultsDidChange()
    }

    @discardableResult
    func deleteTreatment(_ treatment: TreatmentSnapshot) -> Bool {
        guard let treatmentEntry = treatmentEntryAccessor.getTreatment(objectID: treatment.objectID) else {
            deletionFailureMessage = "Behandlingen kunne ikke findes. Genåbn historikken før ny registrering."
            return false
        }
        guard treatment.stillMatchesForDeletion(treatmentEntry) else {
            deletionFailureMessage = "Behandlingen er ændret eller kan ikke slettes her. Kontrollér Historik igen."
            return false
        }
        let durableMutation = treatmentEntry.treatmentType.requiresProtectedWrite
        if durableMutation && !localSaveJournal.beginMutation(treatmentEntry) {
            let state = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
            deletionFailureMessage = state.message.isEmpty ?
                "En tidligere ændring kan ikke afstemmes sikkert. Kontrollér behandlingshistorikken." :
                state.message
            return false
        }

        treatmentEntry.treatmentdeleted = true
        treatmentEntry.uploaded = false
        treatmentEntry.modifiedAt = Date()

        let saved = durableMutation ? (localSaveOverride?() ?? coreDataManager.saveChangesSynchronously()) :
            coreDataManager.saveChanges()
        guard saved, !durableMutation ||
            localSaveJournal.completeMutationVerified(coreDataManager: coreDataManager,
                entry: treatmentEntry) else {
            deletionFailureMessage = "Sletningen kunne ikke bekræftes. Kontrollér behandlingshistorikken og eventuelt Sundhed før ny registrering."
            trace("failed to save a deleted treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
            return false
        }
        deletionFailureMessage = nil
        if durableMutation && treatmentEntry.treatmentType != .BasalInjection { HealthKitLocalTherapyWriter.shared.retryPending() }
        if treatmentEntry.treatmentType == .BasalInjection {
            BasalReminderScheduler.shared.refreshAfterTreatmentChange(coreDataManager: coreDataManager)
        }
        if let uuid = treatmentEntry.localTreatmentUUID {
            if treatmentEntry.treatmentType == .Carbs {
                let warning = MealPlanReminderCoordinator.refresh(coreDataManager: coreDataManager,
                    mealUUID: uuid, onIssue: MealReminderIssueCenter.report)
                if let warning { MealReminderIssueCenter.report(warning) }
            } else if treatmentEntry.treatmentType == .Insulin {
                MealPlanReminderCoordinator.refreshLinkedMeals(coreDataManager: coreDataManager,
                    bolusUUID: uuid, onIssue: MealReminderIssueCenter.report)
            }
        }

        // Swipe deletion and editor deletion use the same typed fact. Emit it only after the local
        // save succeeds, and keep all treatment values, notes and identifiers in private app data.
        trace(
            "deleted treatment %{public}@ at %{public}@",
            log: log,
            category: ConstantsLog.categoryApplicationDataTreatments,
            type: .info,
            troubleshooting: .standard(.treatment(.deleted(
                kind: TroubleshootingTreatmentKind(treatmentEntry.treatmentType),
                treatmentAt: treatmentEntry.date
            ))),
            treatmentEntry.treatmentType.asString(),
            treatmentEntry.date.description
        )
        setNightscoutSyncRequiredToTrue()
        reloadTreatments()
        return true
    }

    // MARK: - private functions

    @discardableResult private func updateSelectedDayIfNeeded() -> Bool {
        let today = calendarProvider().startOfDay(for: clock())
        guard followsCurrentDay, selectedDate != today else { return false }
        showingAllForDay = false
        selectedDate = today
        updateDayName()
        datePickerReset = UUID()
        return true
    }

    private func syncFilterSettingsFromUserDefaults() {
        showSmallBolusTreatments = UserDefaults.standard.showSmallBolusTreatmentsInList
        showBolusTreatments = UserDefaults.standard.showBolusTreatmentsInList
        showCarbsTreatments = UserDefaults.standard.showCarbsTreatmentsInList
        showBasalTreatments = UserDefaults.standard.showBasalTreatmentsInList
        showBgCheckTreatments = UserDefaults.standard.showBgCheckTreatmentsInList
        showBasalInjectionTreatments = UserDefaults.standard.showBasalInjectionTreatmentsInList
        showNoteTreatments = UserDefaults.standard.showNoteTreatmentsInList
        showBasalFilter = UserDefaults.standard.dataFlowPolicy.showsPumpData
    }

    func showMealDiary(_ show: Bool) {
        guard show != (mealDiary != nil) else { return }
        applyFilters(showDiary: show)
    }

    /// Resolve the exact row the user saw. The calculator also verifies source and
    /// eligibility before accepting the draft. Never keep a managed object in the list.
    func diaryEntryForReuse(_ shown: MealDiaryDay.Item) -> TreatmentEntry? {
        let row = shown.treatment
        guard shown.canReuse, mealDiary?.groups.contains(where: { $0.items.contains(shown) }) == true,
              loadedTreatmentRevision == therapyMetricsManager.treatmentChangeRevision,
              !therapyMetricsManager.hasUncommittedTreatmentChanges,
              lastSettings.hasSameTreatmentSources(as: ListSettings()),
              displayedMealLinkRevision == MealPlanMetadataStore.shared.revision,
              let entry = treatmentEntryAccessor.getTreatment(objectID: row.objectID),
              !entry.hasChanges, !entry.isDeleted, !entry.treatmentdeleted, entry.isConfirmedMeal,
              entry.localTreatmentUUID == row.localTreatmentUUID, entry.mealKind == row.mealKind,
              entry.date == row.date, entry.date <= clock(), entry.value == row.rawValue,
              entry.effectiveCarbohydrateDurationMinutes == row.confirmedMealDuration else { return nil }
        return entry
    }

    private func applyFilters(showDiary: Bool? = nil) {
        let calendar = calendarProvider()
        let now = clock()
        let selectedDayIsToday = calendar.isDate(selectedDate, inSameDayAs: now)

        let dayRows = daySnapshots.filter { treatment in
            calendar.isDate(treatment.date, inSameDayAs: selectedDate) ||
                (treatment.isPlannedMeal && selectedDayIsToday)
        }

        let threshold = UserDefaults.standard.smallBolusTreatmentThreshold
        let matchingRows = dayRows.filter { row in
            switch row.treatmentType {
            case .Insulin: return showBolusTreatments && (showSmallBolusTreatments || !(row.rawValue < threshold))
            case .Carbs: return showCarbsTreatments
            case .Basal, .AutomaticBasal: return showBasalTreatments
            case .BgCheck: return showBgCheckTreatments
            case .BasalInjection: return showBasalInjectionTreatments
            case .Note: return showNoteTreatments
            default: return true
            }
        }
        hiddenByFilters = dayRows.count - matchingRows.count
        if hiddenByFilters == 0 { showingAllForDay = false }
        // The diary has its own day view, independent of saved treatment filters.
        // Reuse the same source-filtered snapshots and only read metadata for this view.
        let diaryVisible = showDiary ?? (mealDiary != nil)
        var visibleRows = diaryVisible ? dayRows.filter { MealDiaryDay.includes($0, at: now) }
                                      : (showingAllForDay ? dayRows : matchingRows)
        let store = MealPlanMetadataStore.shared
        if store.revision != displayedMealLinkRevision {
            visiblePlans.removeAll(keepingCapacity: true)
            displayedMealLinkRevision = store.revision
        }
        var plans = [String: MealPlanMetadata]()
        var library: [PenFavoriteMeal]?
        for i in visibleRows.indices where visibleRows[i].treatmentType == .Carbs {
            guard let uuid = visibleRows[i].localTreatmentUUID,
                  let plan = visiblePlans[uuid] ?? (try? store.metadata(for: uuid)) else { continue }
            plans[uuid] = plan
            if plan.mealName == nil, plan.favoriteID != nil, library == nil {
                library = (try? PenFavoriteMealStore(defaults: .standard).meals()) ?? []
            }
            visibleRows[i].mealName = plan.resolvedName(in: library ?? [])
            visibleRows[i].mealThumbnail = store.thumbnail(for: uuid)
        }
        visiblePlans = plans
        if diaryVisible {
            mealDiary = MealDiaryDay(rows: visibleRows, plans: plans, calendar: calendar,
                                     hasVerifiedDay: dayReadStatus == .loaded)
        } else if mealDiary != nil {
            mealDiary = nil
        }
        mealContinuations = TreatmentSnapshot.mealContinuations(in: visibleRows) { mealID in
            plans[mealID]?.bolusUUID
        }
        filteredTreatments = visibleRows
    }

    func removeMealPhoto(_ row: TreatmentSnapshot) -> Bool {
        guard row.treatmentType == .Carbs, let uuid = row.localTreatmentUUID,
              row.mealThumbnail != nil,
              treatmentEntryAccessor.getTreatment(objectID: row.objectID)?.localTreatmentUUID == uuid
        else { return false }
        do {
            try MealPlanMetadataStore.shared.removeThumbnail(for: uuid)
            applyFilters()
            return true
        } catch { return false }
    }

    /// Edit only the local display label. No treatment mutation, upload or reminder change.
    @discardableResult
    func nameMeal(_ row: TreatmentSnapshot, name: String, store: MealPlanMetadataStore? = nil) -> Bool {
        let store = store ?? MealPlanMetadataStore.shared
        guard row.canNameMeal, let uuid = row.localTreatmentUUID,
              let name = MealPlanMetadata.displayName(name),
              let entry = treatmentEntryAccessor.getTreatment(objectID: row.objectID),
              entry.localTreatmentUUID == uuid, entry.isAppLocalTreatment,
              entry.treatmentType == .Carbs, entry.isConfirmedMeal,
              !entry.treatmentdeleted, !entry.isDeleted, !entry.hasChanges else { return false }
        do {
            let existing = try store.metadata(for: uuid)
            var plan = existing ?? MealPlanMetadata(
                mealUUID: uuid, bolusUUID: nil, loggedAt: entry.date, plannedAt: nil,
                grams: entry.value, pizzaSettings: nil, mealKind: entry.mealKind)
            if existing == nil { plan.nameOnly = true }
            plan.mealName = name
            try store.replace(plan)
            applyFilters()
            return true
        } catch { return false }
    }

    private func updateDayName() {
        let dateFormatter = DateFormatter()
        let calendar = calendarProvider()
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.dateFormat = "EEEE"

        selectedDateDayName = dateFormatter.string(from: selectedDate).capitalized
    }

    private func setNightscoutSyncRequiredToTrue() {
        let latestSyncRequestDate = UserDefaults.standard.timeStampLatestNightscoutSyncRequest ?? Date.distantPast

        if latestSyncRequestDate.timeIntervalSinceNow <
            -ConstantsNightscout.minimiumTimeBetweenTwoTreatmentSyncsInSeconds {
            UserDefaults.standard.timeStampLatestNightscoutSyncRequest = .now
            UserDefaults.standard.nightscoutSyncRequired = true
        }
    }
}

enum TreatmentEditorState: Identifiable {
    case add
    case basal
    case quickCarbs(Double)
    case edit(TreatmentSnapshot)

    var id: String {
        switch self {
        case .add:
            return "add"
        case .basal:
            return "basal"
        case .quickCarbs:
            return "quickCarbs"
        case .edit(let treatment):
            return treatment.objectID.uriRepresentation().absoluteString
        }
    }
}

/// A read-only view over confirmed entries on the selected day. Ingredients and
/// optional nutrients come from that meal's own snapshot, never a later favorite.
struct MealDiaryDay {
    struct Item: Identifiable, Equatable {
        let treatment: TreatmentSnapshot
        let food: FoodPortion?
        let proteinGrams: Double?
        let fatGrams: Double?
        let isOriginalPortion: Bool
        var id: NSManagedObjectID { treatment.objectID }
        var canReuse: Bool {
            treatment.mealKind != .fast && treatment.rawValue <= 500 &&
                (treatment.confirmedMealDuration ?? 0) > TreatmentMealKind.fast.durationMinutes
        }
    }

    struct Group: Identifiable {
        let id: MealDiaryCategory
        let items: [Item]
        var carbs: Double { items.reduce(0) { $0 + $1.treatment.rawValue } }
    }

    let groups: [Group]
    // nil means the day could not be verified. Only a successful empty read means zero.
    let carbs: Double?

    static func includes(_ row: TreatmentSnapshot, at now: Date) -> Bool {
        row.confirmedMealDuration != nil && row.date <= now && row.rawValue.isFinite && row.rawValue > 0
    }

    init(rows: [TreatmentSnapshot], plans: [String: MealPlanMetadata], calendar: Calendar, hasVerifiedDay: Bool = true) {
        var byCategory: [MealDiaryCategory: [Item]] = [:]
        for row in rows.sorted(by: { $0.date < $1.date }) {
            let plan = row.localTreatmentUUID.flatMap { plans[$0] }
            let category = plan?.category ?? .suggested(at: row.date, calendar: calendar)
            let matches = plan?.lastStoredMealGrams == row.rawValue
            let details = matches ? plan?.diary : nil
            let item = Item(treatment: row, food: plan?.validFood(for: row.rawValue),
                            proteinGrams: details?.proteinGrams, fatGrams: details?.fatGrams,
                            isOriginalPortion: matches && plan?.diaryReferenceGrams != nil)
            byCategory[category, default: []].append(item)
        }
        groups = MealDiaryCategory.allCases.compactMap { category in
            byCategory[category].map { Group(id: category, items: $0) }
        }
        carbs = hasVerifiedDay ? groups.reduce(0) { $0 + $1.carbs } : nil
    }
}

extension TreatmentType {
    var requiresProtectedWrite: Bool {
        self == .Insulin || self == .Carbs || self == .BasalInjection
    }
}

/// Immutable treatment data used by list rows and the treatment editor route.
struct TreatmentSnapshot: Hashable {
    let objectID: NSManagedObjectID
    let date: Date
    let treatmentType: TreatmentType
    let rawValue: Double
    let valueSecondary: Double
    let enteredBy: String?
    let notes: String?
    let isHealthKitImported: Bool
    let localTreatmentUUID: String?
    let isPlannedMeal: Bool
    let isCancelledMeal: Bool
    let mealKind: TreatmentMealKind
    let confirmedMealDuration: Double?
    let deletionMayLeaveHealthCopy: Bool
    let awaitingNightscout: Bool
    private let modifiedAt: Date?
    var requiresDeletionConfirmation: Bool {
        treatmentType.requiresProtectedWrite || treatmentType == .Basal || treatmentType == .AutomaticBasal
    }
    var deletionDescription: String {
        let amount = [valueText, unitText].compactMap { $0 }.joined(separator: " ")
        let summary = "\(treatmentType.asString()) · \(amount) · \(date.toStringInUserLocale(timeStyle: .short, dateStyle: .short))"
        if deletionMayLeaveHealthCopy {
            return summary + "\nEn tidligere eksporteret kopi fjernes fra Sundhed, når der er adgang."
        }
        return summary
    }

    /// The row may have changed while a confirmation was open, including through sync.
    func stillMatchesForDeletion(_ entry: TreatmentEntry) -> Bool {
        entry.objectID == objectID && matchesValues(of: entry)
    }

    /// The editor retains the actual object even if the store promotes its temporary ID.
    func matchesValues(of entry: TreatmentEntry) -> Bool {
        !entry.isDeleted && !entry.treatmentdeleted && !entry.isHealthKitImported &&
            entry.localTreatmentUUID == localTreatmentUUID &&
            entry.treatmentType == treatmentType && entry.date == date && entry.value == rawValue &&
            entry.valueSecondary == valueSecondary && entry.modifiedAt == modifiedAt && entry.notes == notes &&
            entry.isPlannedMeal == isPlannedMeal && entry.isCancelledMeal == isCancelledMeal
    }

    var mealName: String?
    var mealThumbnail: Data?
    var canNameMeal: Bool {
        treatmentType == .Carbs && localTreatmentUUID != nil && !isHealthKitImported &&
            !isPlannedMeal && !isCancelledMeal && mealKind != .fast
    }

    init(treatmentEntry: TreatmentEntry) {
        self.init(treatmentEntry: treatmentEntry, exportsToNightscout: false)
    }

    init(treatmentEntry: TreatmentEntry, exportsToNightscout: Bool) {
        modifiedAt = treatmentEntry.modifiedAt
        awaitingNightscout = exportsToNightscout && treatmentEntry.isAppLocalTreatment &&
            treatmentEntry.permitsNightscoutExport && !treatmentEntry.uploaded &&
            !treatmentEntry.treatmentdeleted && !treatmentEntry.hasChanges
        objectID = treatmentEntry.objectID
        date = treatmentEntry.date
        treatmentType = treatmentEntry.treatmentType
        rawValue = treatmentEntry.value
        valueSecondary = treatmentEntry.valueSecondary
        enteredBy = treatmentEntry.enteredBy
        notes = treatmentEntry.notes
        isHealthKitImported = treatmentEntry.isHealthKitImported
        localTreatmentUUID = treatmentEntry.localTreatmentUUID
        isPlannedMeal = treatmentEntry.isPlannedMeal
        isCancelledMeal = treatmentEntry.isCancelledMeal
        mealKind = treatmentEntry.mealKind
        confirmedMealDuration = treatmentEntry.isConfirmedMeal && !treatmentEntry.treatmentdeleted &&
            !treatmentEntry.isDeleted && !treatmentEntry.hasChanges
            ? treatmentEntry.effectiveCarbohydrateDurationMinutes : nil
        deletionMayLeaveHealthCopy = treatmentEntry.localTreatmentUUID != nil &&
            treatmentEntry.healthKitSyncVersion != nil &&
            (treatmentEntry.treatmentType == .Insulin || treatmentEntry.isConfirmedMeal)
    }

    /// Tie adjacent rows only when the saved calculator operation explicitly links their IDs.
    static func mealContinuations(in rows: [Self], linkedBolus: (String) -> String?) -> Set<NSManagedObjectID> {
        var continuations: Set<NSManagedObjectID> = []
        for (first, second) in zip(rows, rows.dropFirst()) where first.date == second.date {
            let meal = first.treatmentType == .Carbs ? first : second
            let bolus = first.treatmentType == .Insulin ? first : second
            guard meal.treatmentType == .Carbs, bolus.treatmentType == .Insulin,
                  !meal.isPlannedMeal, !meal.isCancelledMeal, !meal.isHealthKitImported, !bolus.isHealthKitImported,
                  let mealID = meal.localTreatmentUUID, let bolusID = bolus.localTreatmentUUID,
                  linkedBolus(mealID) == bolusID else { continue }
            continuations.insert(second.objectID)
        }
        return continuations
    }

    var isEditable: Bool {
        // Health-sourced values are corrected in their source app and arrive as a documented
        // HealthKit deletion/new sample. Editing a copy would silently break provenance.
        if isHealthKitImported { return false }
        switch treatmentType {
        case .Insulin, .BasalInjection, .Carbs, .Exercise, .BgCheck, .Note:
            return true
        default:
            return false
        }
    }

    var iconSystemName: String {
        treatmentType.iconSystemName
    }

    var iconSize: CGFloat {
        if isSmallBolus {
            return GlucoseChartTreatmentStyle.treatmentIconSize * GlucoseChartTreatmentStyle.smallBolusScale
        }

        if treatmentType == .BgCheck {
            return 15
        }

        if treatmentType == .Note {
            return 14
        }

        return 13
    }

    var typeText: String {
        if treatmentType == .Carbs {
            let mealSymbol: String
            switch mealKind {
            case .fast: mealSymbol = "🍭"
            case .normal: mealSymbol = "🌮"
            case .slow: mealSymbol = "🍕"
            }
            if isPlannedMeal { return "\(mealSymbol) Planlagt" }
            if isCancelledMeal { return "\(mealSymbol) Annulleret" }
            if let mealName { return mealName }
            if canNameMeal { return "Måltid uden navn" }
            return "\(mealSymbol) \(treatmentType.asString())"
        }
        return treatmentType.asString()
    }

    var timeString: String {
        date.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
    }

    var valueText: String? {
        switch treatmentType {
        case .BgCheck:
            return rawValue.mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        case .SiteChange, .SensorStart, .PumpBatteryChange, .Note:
            return nil
        default:
            return (round(rawValue * 100) / 100).stringWithoutTrailingZeroes
        }
    }

    var unitText: String? {
        switch treatmentType {
        case .SiteChange, .SensorStart, .PumpBatteryChange, .Note:
            return nil
        default:
            return treatmentType.unit()
        }
    }

    var secondaryText: String? {
        if isHealthKitImported { return enteredBy }
        if treatmentType == .Basal {
            return "\(Int(valueSecondary))\(Texts_Common.minuteshort)"
        }

        if treatmentType == .Note {
            return notes
        }

        return nil
    }

    var primaryTextColor: Color {
        if date > Date() {
            return ConstantsAppColors.tertiaryText
        }

        return ConstantsAppColors.primaryText
    }

    private var isSmallBolus: Bool {
        treatmentType == .Insulin && rawValue < UserDefaults.standard.smallBolusTreatmentThreshold
    }
}

/// Shared symbols and colors for treatment rows and type selection.
extension TreatmentType {
    /// Use native symbols consistently in rows and the add/edit flow.
    func iconView(size: Double = GlucoseChartTreatmentStyle.treatmentIconSize) -> some View {
        Image(systemName: iconSystemName)
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(iconColor)
    }

    var iconSystemName: String {
        switch self {
        case .Insulin:
            return GlucoseChartTreatmentStyle.bolusSymbol
        case .BasalInjection:
            return GlucoseChartTreatmentStyle.basalInjectionSymbol
        case .Carbs:
            return GlucoseChartTreatmentStyle.carbsSymbol
        case .Exercise:
            return "figure.run"
        case .BgCheck:
            return GlucoseChartTreatmentStyle.bgCheckSymbol
        case .Basal, .AutomaticBasal:
            return "chart.bar.fill"
        case .SiteChange:
            return "cross.vial.fill"
        case .SensorStart:
            return "sensor.tag.radiowaves.forward.fill"
        case .PumpBatteryChange:
            // Match the existing battery fallback because the percent-suffixed symbol requires iOS 17.
            if #available(iOS 17.0, *) {
                return "battery.100percent"
            }
            return "minus.plus.batteryblock.fill"
        case .Note:
            return GlucoseChartTreatmentStyle.noteSymbol
        }
    }

    var iconColor: Color {
        let baseColor: Color

        switch self {
        case .Insulin:
            baseColor = ConstantsGlucoseChart.bolusTreatmentColor
        case .BasalInjection:
            baseColor = ConstantsGlucoseChart.basalInjectionTreatmentColor
        case .Carbs:
            baseColor = ConstantsGlucoseChart.carbsTreatmentColor
        case .Exercise:
            baseColor = Color(red: 0.7, green: 0.25, blue: 0.85)
        case .BgCheck:
            baseColor = ConstantsGlucoseChart.bgCheckTreatmentColorInner
        case .Basal, .AutomaticBasal:
            baseColor = ConstantsGlucoseChart.basalTreatmentColor
        case .SiteChange, .SensorStart, .PumpBatteryChange:
            baseColor = .yellow
        case .Note:
            baseColor = ConstantsGlucoseChart.noteTreatmentColor
        }

        return baseColor
    }

}
