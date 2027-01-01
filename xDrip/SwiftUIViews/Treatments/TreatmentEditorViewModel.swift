//
//  TreatmentEditorViewModel.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import CryptoKit
import CoreData
import OSLog
import UserNotifications

@MainActor final class TreatmentEditorViewModel: ObservableObject {
    // MARK: - public static properties

    /// Permit a small amount of advance entry without allowing accidental future-day treatments.
    nonisolated static let maximumFutureTreatmentInterval: TimeInterval = 60 * 60

    static let supportedTreatmentTypes: [TreatmentType] = [.Insulin, .Carbs, .BgCheck, .Exercise, .BasalInjection, .Note]

    // MARK: - @Published properties

    @Published var selectedType: TreatmentType
    @Published var selectedDate: Date
    @Published var enteredValue: String
    @Published var enteredByValue: String
    @Published var enteredNotesValue: String
    @Published var enteredInsulinDescription: String
    @Published var selectedMealKind: TreatmentMealKind
    @Published var isPlanningNewMeal: Bool
    @Published var alertMessage: TreatmentEditorAlertMessage?
    @Published private(set) var localSaveGateState: PenDoseLogJournal.RecoveryState

    /// Only show the copied-values footer when both fields were prefilled for a new injection.
    let didPrefillBasalInjection: Bool
    let carbohydrateAdviceEvidence: CarbohydrateAdviceEvidence?
    @Published var forLowGlucose: Bool
    @Published private var checkSaveUncertain = false
    private let carbohydrateAdviceJournal: CarbohydrateAdviceJournal

    // MARK: - private properties

    private let coreDataManager: CoreDataManager?
    // Keep the main-context object for the lifetime of this editor. Its objectID may change
    // from temporary to permanent while the parent context saves a newly added treatment.
    private let originalTreatment: TreatmentEntry?
    private let deletionSnapshot: TreatmentSnapshot?
    private let initialTreatmentState: TreatmentEditorInitialState?
    private let localSaveJournal: PenDoseLogJournal
    private let originalMarker: PenDoseLogJournal.RecoveryMarker?
    private let mealMetadataStore: MealPlanMetadataStore
    private let localSaveOperation = PenDoseLogOperation()
    // The view can receive another tap before dismissal, including after a child-only save.
    private var didAttemptProtectedWrite = false
    private let localSaveStartedAt = Date()
    private let localSaveOverride: (() -> Bool)?
    private let considerMealQuiet: ((String, String, Date, Date, Bool) -> Void)?
    private let cartridgeMonitor: PenCartridgeMonitor
    private let cartridgeStepProvider: () -> Double
    @Published private var cartridgeRevision = 0
    private var requestedExistingMealState: TreatmentMealState?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataTreatments)

    // MARK: - initialization

    init(coreDataManager: CoreDataManager?, treatmentToEdit: TreatmentEntry?, initialType: TreatmentType = .Carbs,
         quickCarbohydrateGrams: Double? = nil, localSaveJournal: PenDoseLogJournal? = nil,
         localSaveOverride: (() -> Bool)? = nil, mealMetadataStore: MealPlanMetadataStore? = nil,
         carbohydrateAdviceEvidence: CarbohydrateAdviceEvidence? = nil,
         carbohydrateAdviceJournal: CarbohydrateAdviceJournal = .shared,
         considerMealQuiet: ((String, String, Date, Date, Bool) -> Void)? = nil,
         cartridgeMonitor: PenCartridgeMonitor? = nil,
         cartridgeStepProvider: @escaping () -> Double = { PenDoseProfile.load().settings.penStepUnits }) {
        self.carbohydrateAdviceEvidence = carbohydrateAdviceEvidence
        self.forLowGlucose = treatmentToEdit.map(TherapyMetricsManager.isRescueCarbohydrate) ??
            (carbohydrateAdviceEvidence != nil || quickCarbohydrateGrams != nil)
        self.carbohydrateAdviceJournal = carbohydrateAdviceJournal
        let localSaveJournal = localSaveJournal ?? .shared
        self.didPrefillBasalInjection = treatmentToEdit == nil && initialType == .BasalInjection
            && UserDefaults.standard.lastBasalInjectionUnits > 0
            && !UserDefaults.standard.lastBasalInjectionInsulinDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.coreDataManager = coreDataManager
        self.localSaveJournal = localSaveJournal
        self.originalMarker = localSaveJournal.recoveryMarker
        self.mealMetadataStore = mealMetadataStore ?? .shared
        self.localSaveOverride = localSaveOverride
        self.considerMealQuiet = considerMealQuiet
        self.cartridgeMonitor = cartridgeMonitor ?? .shared
        self.cartridgeStepProvider = cartridgeStepProvider
        self.localSaveGateState = coreDataManager.map { localSaveJournal.recoveryState(coreDataManager: $0) } ?? .ready
        self.originalTreatment = treatmentToEdit
        self.deletionSnapshot = treatmentToEdit.map(TreatmentSnapshot.init(treatmentEntry:))
        self.initialTreatmentState = treatmentToEdit.map {
            TreatmentEditorInitialState(
                selectedType: $0.treatmentType,
                selectedDate: $0.date,
                storedValue: $0.value,
                enteredBy: $0.enteredBy,
                notes: $0.notes,
                mealKind: $0.treatmentType == .Carbs ? $0.mealKind : nil,
                mealState: $0.treatmentType == .Carbs ? ($0.plannedMealStateRaw.flatMap(TreatmentMealState.init(rawValue:)) ?? .confirmed) : nil
            )
        }
        self.selectedType = treatmentToEdit?.treatmentType ?? initialType
        self.selectedDate = treatmentToEdit?.date ?? Date()
        self.enteredByValue = treatmentToEdit?.enteredBy ?? ConstantsHomeView.applicationName
        self.enteredNotesValue = treatmentToEdit?.notes ?? ""
        self.selectedMealKind = treatmentToEdit?.treatmentType == .Carbs ? (treatmentToEdit?.mealKind ?? .normal)
            : (quickCarbohydrateGrams == nil ? .normal : .fast)
        self.isPlanningNewMeal = treatmentToEdit?.isPlannedMeal ?? false
        // Editing always uses the saved treatment. Defaults only prefill a new injection draft.
        self.enteredInsulinDescription = treatmentToEdit?.notes ?? (initialType == .BasalInjection ? UserDefaults.standard.lastBasalInjectionInsulinDescription : "")

        if let treatmentToEdit = treatmentToEdit {
            if treatmentToEdit.treatmentType == .Note {
                self.enteredValue = ""
            } else if treatmentToEdit.treatmentType == .BgCheck {
                self.enteredValue = treatmentToEdit.value.mgDlToMmolAndToString(
                    mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl
                )
            } else {
                self.enteredValue = treatmentToEdit.value.stringWithoutTrailingZeroes
            }
        } else if initialType == .BasalInjection, UserDefaults.standard.lastBasalInjectionUnits > 0 {
            self.enteredValue = String(UserDefaults.standard.lastBasalInjectionUnits)
        } else if initialType == .Carbs, let quickCarbohydrateGrams,
                  quickCarbohydrateGrams.isFinite, quickCarbohydrateGrams > 0 {
            self.enteredValue = quickCarbohydrateGrams.stringWithoutTrailingZeroes
        } else {
            self.enteredValue = ""
        }
    }

    private var cartridgeBolusID: String? {
        guard let entry = originalTreatment, !entry.isDeleted, !entry.treatmentdeleted,
              entry.treatmentType == .Insulin, entry.isAppLocalTreatment,
              selectedType == .Insulin, selectedDate == entry.date,
              normalizedValue() == entry.value else { return nil }
        return [entry.watchSourceUUID, entry.localTreatmentUUID].compactMap { $0 }
            .first { UUID(uuidString: $0) != nil }
    }

    var canAdjustCartridgeAllocation: Bool {
        cartridgeMonitor.isEnabled && cartridgeBolusID != nil && localSaveGateState == .ready &&
            cartridgeStepProvider() > 0
    }

    var cartridgeAllocationSummary: String? {
        guard let id = cartridgeBolusID, let allocation = cartridgeMonitor.allocation,
              allocation.normalizedBolusID == UUID(uuidString: id)?.uuidString else { return nil }
        guard allocation.totalUnits == originalTreatment?.value else {
            return "Dosis er ændret. Kontrollér ampulfordelingen."
        }
        return "Fra gammel \(PenDoseDisplayFormatter.insulin(allocation.oldUnits)) E · fra ny \(PenDoseDisplayFormatter.insulin(allocation.totalUnits - allocation.oldUnits)) E"
    }

    func cartridgeAllocationRequest() -> PenCartridgeAllocationRequest? {
        guard canAdjustCartridgeAllocation, let id = cartridgeBolusID, let coreDataManager,
              let units = try? PenCartridgeMonitor.storedDose(id, coreDataManager: coreDataManager),
              units == originalTreatment?.value else { return nil }
        return cartridgeMonitor.allocationRequest(bolusID: id, total: units,
            penStep: cartridgeStepProvider(), existingTreatment: true)
    }

    func saveCartridgeAllocation(_ request: PenCartridgeAllocationRequest, oldUnits: Double,
                                 startsNewCartridge: Bool) -> Bool {
        guard let current = cartridgeAllocationRequest(), current.bolusID == request.bolusID,
              current.penStepUnits == request.penStepUnits,
              current.totalUnits == request.totalUnits, current.baselineID == request.baselineID,
              cartridgeMonitor.saveAllocation(request, oldUnits: oldUnits,
                                                startsNewCartridge: startsNewCartridge) else { return false }
        cartridgeRevision += 1
        return true
    }

    // MARK: - public computed properties

    var isAddMode: Bool {
        originalTreatment == nil
    }

    /// Insulin is recorded as already taken. Only explicitly planned carbs can be future-dated.
    var latestSelectableDate: Date {
        let allowsFuture = selectedType == .Carbs
            ? (isPlanningNewMeal || originalTreatment?.isPlannedMeal == true)
            : ![TreatmentType.BgCheck, .Insulin, .BasalInjection].contains(selectedType)
        return Date().addingTimeInterval(allowsFuture ? Self.maximumFutureTreatmentInterval : 0)
    }

    var isExistingPlannedMeal: Bool { originalTreatment?.isPlannedMeal == true }
    var isExistingCancelledMeal: Bool { originalTreatment?.isCancelledMeal == true }
    var canConfirmWithSelectedDate: Bool {
        isExistingPlannedMeal && selectedDate != originalTreatment?.date && selectedDate <= Date()
    }
    var selectedCarbohydrateDurationMinutes: Double { selectedMealKind.durationMinutes }
    var deletionMayLeaveHealthCopy: Bool { deletionSnapshot?.deletionMayLeaveHealthCopy == true }
    var requiresDeletionConfirmation: Bool { deletionSnapshot?.requiresDeletionConfirmation == true }
    var deletionDescription: String { deletionSnapshot?.deletionDescription ?? "" }

    var navigationTitle: String {
        isAddMode ? Texts_TreatmentsView.addTreatmentTitle : Texts_TreatmentsView.editTreatmentTitle
    }

    var unitText: String {
        selectedType.unit()
    }

    var showsNumericValueEditor: Bool {
        selectedType != .Note
    }

    var showsNotesEditor: Bool {
        selectedType == .Note
    }

    var valuePlaceholder: String {
        if selectedType == .BgCheck {
            return Double(0).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        }

        return "0"
    }

    var helperText: String? {
        if selectedType == .Note {
            return normalizedNotesValue() == nil && !enteredNotesValue.isEmpty ? Texts_TreatmentsView.invalidNoteMessage : nil
        }

        if let value = normalizedValue(), value > 0 {
            return nil
        }

        if enteredValue.isEmpty {
            return nil
        }

        return selectedType == .BasalInjection ? Texts_TreatmentsView.invalidBasalInjectionValueMessage : Texts_TreatmentsView.invalidValueMessage
    }

    var canSaveTreatment: Bool {
        guard !didAttemptProtectedWrite else { return false }
        if isExistingCancelledMeal || wouldChangeHealthSyncedTreatmentType { return false }
        if (requiresDurableLocalInsert || requiresDurableLocalMutation),
           let coreDataManager,
           localSaveJournal.recoveryState(coreDataManager: coreDataManager) != .ready { return false }
        guard currentInputIsValid else {
            return false
        }

        if isAddMode {
            return true
        }

        return treatmentHasChanges
    }

    // MARK: - public functions

    func validateSelectedDateIfNeeded() {
        let latestDate = latestSelectableDate
        guard selectedDate > latestDate else { return }

        // Also enforce the picker bound for restored drafts and direct save calls.
        selectedDate = latestDate
        if selectedType == .BgCheck {
            alertMessage = TreatmentEditorAlertMessage(
                title: Texts_Common.warning,
                message: Texts_TreatmentsView.cannotStoreFutureBGCheck
            )
        }
    }

    var isCarbohydrateAdviceEntry: Bool { carbohydrateAdviceEvidence != nil }
    var historyDataManager: CoreDataManager? { coreDataManager }

    var isRescueEntry: Bool {
        selectedType == .Carbs && selectedMealKind == .fast && !isPlanningNewMeal &&
            (isCarbohydrateAdviceEntry || forLowGlucose)
    }

    private var treatmentNotes: String? {
        switch selectedType {
        case .BasalInjection: return normalizedInsulinDescription()
        case .Note: return normalizedNotesValue()
        case .Carbs where isRescueEntry: return TherapyTreatment.rescueMarker
        default: return nil
        }
    }

    private var carbohydrateAdviceEntryIsValid: Bool {
        guard isCarbohydrateAdviceEntry else { return true }
        let defaults = UserDefaults.standard
        return isAddMode && selectedType == .Carbs && selectedMealKind == .fast &&
            !isPlanningNewMeal && selectedDate <= Date() &&
            TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
                cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults)
    }

    func saveTreatment() -> Bool {
        guard !didAttemptProtectedWrite else { return false }
        guard carbohydrateAdviceEntryIsValid else {
            alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                message: "Kontrollér lokal logning og registrér kun hurtige kulhydrater, du har spist.")
            return false
        }
        validateSelectedDateIfNeeded()
        guard currentInputIsValid else { return false }

        guard let coreDataManager = coreDataManager else {
            return false
        }

        // The toolbar and save path share the same requirement. Whitespace is not an insulin type.
        guard selectedType != .BasalInjection || normalizedInsulinDescription() != nil else { return false }

        let normalizedNotesValue = normalizedNotesValue()
        let storedNotesValue = treatmentNotes
        let storedNightscoutEventType = selectedType == .Note || selectedType == .BasalInjection ? ConstantsNightscout.noteEventType : nil
        let storedValue: Double

        if selectedType == .Note {
            guard normalizedNotesValue != nil else {
                alertMessage = TreatmentEditorAlertMessage(
                    title: Texts_Common.warning,
                    message: Texts_TreatmentsView.invalidNoteMessage
                )
                return false
            }

            storedValue = 0
        } else {
            guard let value = normalizedValue(), value > 0 else {
                alertMessage = TreatmentEditorAlertMessage(
                    title: Texts_Common.warning,
                    message: Texts_TreatmentsView.invalidValueMessage
                )
                return false
            }

            storedValue = storedValueForCurrentType(value)
        }

        let treatmentToEdit = treatmentToEdit(in: coreDataManager)
        // Capture the explicit state transition before mutating the existing row.
        // Ordinary edits and merely reaching a planned time are not eating confirmations.
        let confirmsPlannedMeal = requestedExistingMealState == .confirmed &&
            treatmentToEdit?.isPlannedMeal == true && selectedType == .Carbs
        // An edit whose target was deleted or detached must never fall through to insertion.
        guard isAddMode || treatmentToEdit != nil else { return false }
        let changesBasal = selectedType == .BasalInjection ||
            treatmentToEdit?.treatmentType == .BasalInjection
        let now = Date()
        if isAddMode && selectedType == .Carbs {
            let metadata = MealPlanMetadata(mealUUID: localSaveOperation.mealUUID,
                bolusUUID: nil, loggedAt: localSaveStartedAt,
                plannedAt: selectedMealStateForSave == .planned ? selectedDate : nil,
                grams: storedValue,
                pizzaSettings: nil, mealKind: selectedMealKind)
            do { try mealMetadataStore.stage(metadata) }
            catch {
                alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                    message: "Måltidsplanens metadata kunne ikke gemmes. Prøv igen.")
                return false
            }
        }
        if requiresDurableLocalInsert {
            localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
            let intent = PenDoseLogIntent(
                insulinUnits: selectedType == .Carbs ? 0 : storedValue,
                carbohydrateGrams: selectedType == .Carbs ? storedValue : 0,
                mealKind: selectedType == .Carbs ? selectedMealKind : nil,
                insulinDate: selectedType == .Carbs ? nil : selectedDate,
                mealDate: selectedType == .Carbs ? selectedDate : nil,
                isBasal: selectedType == .BasalInjection)
            guard localSaveGateState == .ready,
                  localSaveJournal.begin(localSaveOperation,
                    expectsBolus: selectedType == .Insulin, expectsMeal: selectedType == .Carbs,
                    intent: intent) else {
                localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                    message: localSaveGateState.message.isEmpty ?
                        "Kan ikke bekræfte lokal lagring. Kontrollér behandlingshistorikken før ny registrering." :
                        localSaveGateState.message)
                return false
            }
        }
        if wouldChangeHealthSyncedTreatmentType {
            alertMessage = TreatmentEditorAlertMessage(
                title: Texts_Common.warning,
                message: "En behandling, der er sendt til Sundhed, kan ikke ændres til en anden type. Opret i stedet en ny registrering."
            )
            return false
        }
        if treatmentToEdit != nil && !treatmentHasChanges { return true }
        // Preserve the original type across the mutation itself.
        let durableMutation = requiresDurableLocalMutation
        if durableMutation {
            guard let treatmentToEdit, deletionSnapshot?.matchesValues(of: treatmentToEdit) == true else {
                alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                    message: "Behandlingen er ændret. Åbn den igen fra Historik.")
                return false
            }
            guard localSaveJournal.beginMutation(treatmentToEdit) else {
                localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                    message: localSaveGateState.message.isEmpty ?
                        "En tidligere ændring kan ikke afstemmes sikkert. Kontrollér behandlingshistorikken." :
                        localSaveGateState.message)
                return false
            }
            didAttemptProtectedWrite = true
        }
        let mealState = selectedType == .Carbs ? selectedMealStateForSave : nil
        var savedTreatment: TreatmentEntry?

        if let treatmentToEdit {
            var treatmentChanged = false

            if treatmentToEdit.value != storedValue {
                treatmentToEdit.value = storedValue
                treatmentChanged = true
            }

            if treatmentToEdit.date != selectedDate {
                treatmentToEdit.date = selectedDate
                treatmentChanged = true
            }

            if treatmentToEdit.treatmentType != selectedType {
                treatmentToEdit.treatmentType = selectedType
                treatmentChanged = true
            }

            if treatmentToEdit.nightscoutEventType != storedNightscoutEventType {
                treatmentToEdit.nightscoutEventType = storedNightscoutEventType
                treatmentChanged = true
            }

            let normalizedEnteredByValue = normalizedEnteredByValue()
            if treatmentToEdit.enteredBy != normalizedEnteredByValue {
                treatmentToEdit.enteredBy = normalizedEnteredByValue
                treatmentChanged = true
            }

            if treatmentToEdit.notes != storedNotesValue {
                treatmentToEdit.notes = storedNotesValue
                treatmentChanged = true
            }

            let mealKindRaw = selectedType == .Carbs ? selectedMealKind.rawValue : nil
            let mealDuration = selectedType == .Carbs ? NSNumber(value: selectedCarbohydrateDurationMinutes) : nil
            let mealStateRaw = mealState?.rawValue
            if treatmentToEdit.mealKindRaw != mealKindRaw ||
                treatmentToEdit.carbohydrateDurationMinutes != mealDuration ||
                treatmentToEdit.plannedMealStateRaw != mealStateRaw {
                treatmentToEdit.mealKindRaw = mealKindRaw
                treatmentToEdit.carbohydrateDurationMinutes = mealDuration
                treatmentToEdit.plannedMealStateRaw = mealStateRaw
                treatmentChanged = true
            }

            if durableMutation && !treatmentChanged {
                // Complete a no-op only after confirming the row on disk. A successful
                // dismissal must never leave a mutation marker blocking the next editor.
                guard localSaveJournal.completeMutationVerified(coreDataManager: coreDataManager,
                    entry: treatmentToEdit) else {
                    localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                    return false
                }
                return true
            }
            if treatmentChanged {
                // A legacy local record gets an identity on its first edit. Imported and Watch
                // records retain their original source identity.
                if treatmentToEdit.localTreatmentUUID == nil,
                   treatmentToEdit.id == TreatmentEntry.EmptyId,
                   !treatmentToEdit.isHealthKitImported, !treatmentToEdit.isWatchLocalOnly {
                    treatmentToEdit.localTreatmentUUID = UUID().uuidString
                }
                if treatmentToEdit.createdAt == nil { treatmentToEdit.createdAt = now }
                treatmentToEdit.modifiedAt = now
                markHealthWritePendingIfNeeded(treatmentToEdit)
                treatmentToEdit.uploaded = false
                let saved = durableMutation || changesBasal || selectedType == .BgCheck
                    ? (localSaveOverride?() ?? coreDataManager.saveChangesSynchronously())
                    : coreDataManager.saveChanges()
                guard saved, !durableMutation ||
                    localSaveJournal.completeMutationVerified(coreDataManager: coreDataManager,
                        entry: treatmentToEdit) else {
                    if selectedType == .BgCheck { markCheckUncertain() }
                    if durableMutation {
                        localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                        alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                            message: "Lagringsstatus er usikker. Kontrollér behandlingshistorikken og eventuelt Sundhed. Log ikke samme dosis igen.")
                    }
                    trace("failed to save an edited treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
                    return false
                }
                if durableMutation { localSaveGateState = .ready }

                // A treatment edit is an explicit user-provoked data change. Keep the developer
                // trace useful while attaching only the controlled type and treatment date to the
                // shareable log. Never include the amount, note, entered-by value or server ID.
                trace(
                    "edited %{public}@ treatment at %{public}@",
                    log: log,
                    category: ConstantsLog.categoryApplicationDataTreatments,
                    type: .info,
                    troubleshooting: .standard(.treatment(.edited(
                        kind: TroubleshootingTreatmentKind(selectedType),
                        treatmentAt: selectedDate
                    ))),
                    selectedType.asString(),
                    selectedDate.description
                )
                if mealState != .planned && mealState != .cancelled {
                    setNightscoutSyncRequiredToTrue()
                }
            }
            savedTreatment = treatmentToEdit
        } else {
            if requiresDurableLocalInsert { didAttemptProtectedWrite = true }
            let entry = TreatmentEntry(
                date: selectedDate,
                value: storedValue,
                treatmentType: selectedType,
                nightscoutEventType: storedNightscoutEventType,
                enteredBy: normalizedEnteredByValue(),
                notes: storedNotesValue,
                nsManagedObjectContext: coreDataManager.mainManagedObjectContext
            )
            entry.localTreatmentUUID = requiresDurableLocalInsert
                ? (selectedType == .Carbs ? localSaveOperation.mealUUID : localSaveOperation.bolusUUID)
                : UUID().uuidString
            entry.createdAt = now
            entry.modifiedAt = now
            if selectedType == .Carbs {
                entry.mealKindRaw = selectedMealKind.rawValue
                entry.carbohydrateDurationMinutes = NSNumber(value: selectedCarbohydrateDurationMinutes)
                entry.plannedMealStateRaw = mealState?.rawValue
            }
            markHealthWritePendingIfNeeded(entry)

            let saved = requiresDurableLocalInsert || changesBasal || selectedType == .BgCheck
                ? (localSaveOverride?() ?? coreDataManager.saveChangesSynchronously())
                : coreDataManager.saveChanges()
            guard saved, !requiresDurableLocalInsert || localSaveJournal.completeVerified(
                coreDataManager: coreDataManager, operation: localSaveOperation,
                insulinUnits: selectedType == .Carbs ? 0 : storedValue,
                carbohydrateGrams: selectedType == .Carbs ? storedValue : 0) else {
                if selectedType == .BgCheck { markCheckUncertain() }
                if requiresDurableLocalInsert {
                    localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                    alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                        message: localSaveGateState.message)
                }
                trace("failed to save a new treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
                return false
            }
            if requiresDurableLocalInsert { localSaveGateState = .ready }

            trace(
                "added %{public}@ treatment at %{public}@",
                log: log,
                category: ConstantsLog.categoryApplicationDataTreatments,
                type: .info,
                troubleshooting: .standard(.treatment(.added(
                    kind: TroubleshootingTreatmentKind(selectedType),
                    treatmentAt: selectedDate
                ))),
                selectedType.asString(),
                selectedDate.description
            )
            if mealState != .planned && mealState != .cancelled {
                setNightscoutSyncRequiredToTrue()
            }
            savedTreatment = entry
        }

        if let savedTreatment, let uuid = savedTreatment.localTreatmentUUID {
            if savedTreatment.treatmentType == .Carbs || initialTreatmentState?.selectedType == .Carbs {
                let warning = MealPlanReminderCoordinator.refresh(coreDataManager: coreDataManager,
                    mealUUID: uuid, confirmedAt: mealState == .confirmed ? now : nil,
                    store: mealMetadataStore, onIssue: MealReminderIssueCenter.report)
                if let warning { MealReminderIssueCenter.report(warning) }
            } else if savedTreatment.treatmentType == .Insulin {
                MealPlanReminderCoordinator.refreshLinkedMeals(coreDataManager: coreDataManager,
                    bolusUUID: uuid, store: mealMetadataStore, onIssue: MealReminderIssueCenter.report)
            }
        }
        if changesBasal {
            BasalReminderScheduler.shared.refreshAfterTreatmentChange(
                coreDataManager: coreDataManager,
                savedBasalAt: selectedType == .BasalInjection ? selectedDate : nil)
        }
        if confirmsPlannedMeal, let meal = savedTreatment, meal.isConfirmedMeal,
           meal.value.isFinite, meal.value > 0, let mealID = meal.localTreatmentUUID,
           let metadata = try? mealMetadataStore.metadata(for: mealID),
           let bolusID = metadata.bolusUUID,
           let rows = try? MealPlanReminderCoordinator.storedTreatments(
            coreDataManager: coreDataManager, uuids: [mealID, bolusID]),
           rows.count == 2,
           rows.filter({ $0.uuid == mealID && $0.isConfirmedMeal &&
               $0.value == meal.value && $0.date == meal.date }).count == 1,
           rows.filter({ $0.uuid == bolusID && $0.type == .Insulin &&
               !$0.deleted && $0.value.isFinite && $0.value > 0 }).count == 1 {
            if let considerMealQuiet {
                considerMealQuiet(mealID, bolusID, meal.date, now, true)
            } else {
                MealQuietManager.shared.considerCommittedMeal(coreDataManager: coreDataManager,
                    mealID: mealID, bolusID: bolusID, eatingAt: meal.date, eventAt: now)
            }
        }
        requestedExistingMealState = nil

        // Only a successful explicit save updates the next draft. Cancel and failed saves must
        // leave these preferences alone, and editing a bolus must never replace the basal defaults.
        if selectedType == .BasalInjection, let units = Int(exactly: storedValue) {
            UserDefaults.standard.lastBasalInjectionUnits = units
            UserDefaults.standard.lastBasalInjectionInsulinDescription = storedNotesValue ?? ""
        }

        if let evidence = carbohydrateAdviceEvidence, requiresDurableLocalInsert,
           let entry = savedTreatment, entry.isConfirmedMeal, !entry.treatmentdeleted,
           let identity = entry.localTreatmentUUID {
            carbohydrateAdviceJournal.enqueue(evidence.recordingVerifiedCarbohydrates(
                id: identity, grams: entry.value, date: entry.date, at: now))
        }
        return true
    }

    /// Confirmation is a separate user action. Opening an overdue plan or reaching its time
    /// never changes it into a meal that was actually eaten.
    func confirmPlannedMeal() -> Bool {
        guard canConfirmWithSelectedDate else {
            alertMessage = TreatmentEditorAlertMessage(
                title: Texts_Common.warning,
                message: "Vælg det faktiske spisetidspunkt, eller brug 'Jeg spiser nu'."
            )
            return false
        }
        requestedExistingMealState = .confirmed
        let saved = saveTreatment()
        if !saved { requestedExistingMealState = nil }
        return saved
    }

    func confirmPlannedMealNow() -> Bool {
        guard isExistingPlannedMeal else { return false }
        selectedDate = Date()
        return confirmPlannedMeal()
    }

    func cancelPlannedMeal() -> Bool {
        guard isExistingPlannedMeal else { return false }
        requestedExistingMealState = .cancelled
        let saved = saveTreatment()
        if !saved { requestedExistingMealState = nil }
        return saved
    }

    func deleteTreatment() -> Bool {
        guard let coreDataManager = coreDataManager, let treatmentToEdit = treatmentToEdit(in: coreDataManager) else {
            return false
        }
        guard deletionSnapshot?.stillMatchesForDeletion(treatmentToEdit) == true else {
            alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                message: "Behandlingen er ændret eller kan ikke slettes her. Kontrollér Historik igen.")
            return false
        }
        let durableMutation = treatmentToEdit.treatmentType.requiresProtectedWrite
        if durableMutation {
            guard localSaveJournal.beginMutation(treatmentToEdit) else {
                localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                    message: localSaveGateState.message.isEmpty ?
                        "En tidligere ændring kan ikke afstemmes sikkert." : localSaveGateState.message)
                return false
            }
        }

        treatmentToEdit.treatmentdeleted = true
        treatmentToEdit.uploaded = false
        treatmentToEdit.modifiedAt = Date()

        let saved = durableMutation || treatmentToEdit.treatmentType == .BasalInjection
            ? (localSaveOverride?() ?? coreDataManager.saveChangesSynchronously())
            : coreDataManager.saveChanges()
        guard saved, !durableMutation ||
            localSaveJournal.completeMutationVerified(coreDataManager: coreDataManager,
                entry: treatmentToEdit) else {
            if durableMutation {
                localSaveGateState = localSaveJournal.recoveryState(coreDataManager: coreDataManager)
                alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
                    message: "Sletningen kunne ikke bekræftes. Kontrollér behandlingshistorikken og eventuelt Sundhed før ny registrering.")
            }
            trace("failed to save a deleted treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
            return false
        }
        if durableMutation { localSaveGateState = .ready }
        if durableMutation && treatmentToEdit.treatmentType != .BasalInjection { HealthKitLocalTherapyWriter.shared.retryPending() }
        if treatmentToEdit.treatmentType == .BasalInjection {
            BasalReminderScheduler.shared.refreshAfterTreatmentChange(coreDataManager: coreDataManager)
        }

        if let uuid = treatmentToEdit.localTreatmentUUID {
            if treatmentToEdit.treatmentType == .Carbs {
                let warning = MealPlanReminderCoordinator.refresh(coreDataManager: coreDataManager,
                    mealUUID: uuid, store: mealMetadataStore, onIssue: MealReminderIssueCenter.report)
                if let warning { MealReminderIssueCenter.report(warning) }
            } else if treatmentToEdit.treatmentType == .Insulin {
                MealPlanReminderCoordinator.refreshLinkedMeals(coreDataManager: coreDataManager,
                    bolusUUID: uuid, store: mealMetadataStore, onIssue: MealReminderIssueCenter.report)
            }
        }

        trace(
            "deleted %{public}@ treatment at %{public}@",
            log: log,
            category: ConstantsLog.categoryApplicationDataTreatments,
            type: .info,
            troubleshooting: .standard(.treatment(.deleted(
                kind: TroubleshootingTreatmentKind(treatmentToEdit.treatmentType),
                treatmentAt: treatmentToEdit.date
            ))),
            treatmentToEdit.treatmentType.asString(),
            treatmentToEdit.date.description
        )
        setNightscoutSyncRequiredToTrue()

        return true
    }

    // MARK: - private functions

    /// New bolus, basal and carbohydrate entries receive a durable operation marker before insertion.
    /// An uncertain parent save must not be retried with another UUID, even after reopening.
    private var requiresDurableLocalInsert: Bool {
        isAddMode && selectedType.requiresProtectedWrite
    }

    private var requiresDurableLocalMutation: Bool {
        !isAddMode && (selectedType.requiresProtectedWrite ||
                       originalTreatment?.treatmentType.requiresProtectedWrite == true)
    }

    func acknowledgePreviouslyFoundTreatment() {
        guard localSaveGateState.canAcknowledge else { return }
        guard let coreDataManager else { return }
        localSaveGateState = localSaveJournal.acknowledge(localSaveGateState, marker: originalMarker,
                                                          coreDataManager: coreDataManager)
        if localSaveGateState == .ready { HealthKitLocalTherapyWriter.shared.retryPending() }
    }

    private var wouldChangeHealthSyncedTreatmentType: Bool {
        guard let originalTreatment, originalTreatment.localTreatmentUUID != nil,
              originalTreatment.healthKitSyncVersion != nil || originalTreatment.healthKitSyncStateRaw != nil,
              originalTreatment.treatmentType == .Insulin || originalTreatment.treatmentType == .Carbs else {
            return false
        }
        // A stable Health sync ID cannot safely change between insulin and carbohydrate samples.
        return selectedType != originalTreatment.treatmentType
    }

    private func markCheckUncertain() {
        checkSaveUncertain = true
        alertMessage = TreatmentEditorAlertMessage(title: Texts_Common.warning,
            message: "Fingerprikken kunne ikke bekræftes. Kontrollér Historik, før du registrerer igen.")
    }

    var invalidFingerCheck: Bool {
        guard selectedType == .BgCheck, !enteredValue.isEmpty else { return false }
        guard let input = enteredValue.toDouble(), input.isFinite else { return true }
        let mgdl = input.mmolToMgdl(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        return !(20...600).contains(mgdl) || !(20...600).contains(storedValueForCurrentType(input))
    }

    private func normalizedValue() -> Double? {
        guard let value = enteredValue.toDouble(), value.isFinite else { return nil }
        // A number pad helps entry, but pasted values still need whole-unit validation.
        if selectedType == .BasalInjection, Int(exactly: value) == nil { return nil }
        return value
    }

    private func normalizedInsulinDescription() -> String? {
        enteredInsulinDescription.trimmingCharacters(in: .whitespacesAndNewlines).toNilIfLength0()
    }

    private func normalizedEnteredByValue() -> String? {
        enteredByValue.toNilIfLength0()
    }

    private func normalizedNotesValue() -> String? {
        let trimmedNotes = enteredNotesValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedNotes.isEmpty ? nil : trimmedNotes
    }

    private func storedValueForCurrentType(_ value: Double) -> Double {
        if selectedType == .BgCheck {
            return value
                .mmolToMgdl(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
                .bgValueRounded(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        }

        return value
    }

    private var currentInputIsValid: Bool {
        guard !checkSaveUncertain, !invalidFingerCheck, carbohydrateAdviceEntryIsValid else { return false }
        guard selectedDate <= latestSelectableDate else { return false }
        if selectedType == .Carbs, isAddMode, isPlanningNewMeal, selectedDate <= Date() { return false }

        if selectedType == .BasalInjection, normalizedInsulinDescription() == nil {
            return false
        }

        if selectedType == .Note {
            return normalizedNotesValue() != nil
        }

        guard let value = normalizedValue() else {
            return false
        }

        return value > 0
    }

    private var treatmentHasChanges: Bool {
        guard let initialTreatmentState else {
            return true
        }

        return currentStoredState() != initialTreatmentState
    }

    private func currentStoredState() -> TreatmentEditorInitialState? {
        let storedNotesValue = treatmentNotes
        let storedValue: Double

        if selectedType == .Note {
            storedValue = 0
        } else {
            guard let value = normalizedValue(), value > 0 else {
                return nil
            }

            storedValue = storedValueForCurrentType(value)
        }

        return TreatmentEditorInitialState(
            selectedType: selectedType,
            selectedDate: selectedDate,
            storedValue: storedValue,
            enteredBy: normalizedEnteredByValue(),
            notes: storedNotesValue,
            mealKind: selectedType == .Carbs ? selectedMealKind : nil,
            mealState: selectedType == .Carbs ? selectedMealStateForSave : nil
        )
    }

    private var selectedMealStateForSave: TreatmentMealState {
        if let requestedExistingMealState { return requestedExistingMealState }
        if originalTreatment?.isCancelledMeal == true { return .cancelled }
        if originalTreatment?.isPlannedMeal == true { return .planned }
        return isPlanningNewMeal ? .planned : .confirmed
    }

    private func markHealthWritePendingIfNeeded(_ entry: TreatmentEntry) {
        guard entry.localTreatmentUUID != nil,
              entry.treatmentType == .Insulin || entry.isConfirmedMeal else { return }
        let nextVersion = max(1, (entry.healthKitSyncVersion?.intValue ?? 0) + 1)
        entry.healthKitSyncVersion = NSNumber(value: nextVersion)
        entry.healthKitSyncStateRaw = HealthLocalTherapySyncState.pending(version: nextVersion)
    }

    private func treatmentToEdit(in coreDataManager: CoreDataManager) -> TreatmentEntry? {
        guard let originalTreatment,
              originalTreatment.managedObjectContext === coreDataManager.mainManagedObjectContext,
              !originalTreatment.isDeleted,
              !originalTreatment.treatmentdeleted else {
            return nil
        }

        return originalTreatment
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

private struct TreatmentEditorInitialState: Equatable {
    let selectedType: TreatmentType
    let selectedDate: Date
    let storedValue: Double
    let enteredBy: String?
    let notes: String?
    let mealKind: TreatmentMealKind?
    let mealState: TreatmentMealState?
}

struct TreatmentEditorAlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// This is a calculator input only; it is never a CGM reading, treatment or alarm input.
struct ManualDoseGlucoseRecord: Codable, Equatable {
    let valueMgdl: Double
    let measuredAt: Date
    let recordedAt: Date
    let source: String

    init?(valueMgdl: Double, measuredAt: Date, recordedAt: Date = Date()) {
        guard valueMgdl.isFinite, (20...600).contains(valueMgdl),
              measuredAt <= recordedAt, recordedAt.timeIntervalSince(measuredAt) <= 24 * 60 * 60 else {
            return nil
        }
        self.valueMgdl = valueMgdl
        self.measuredAt = measuredAt
        self.recordedAt = recordedAt
        self.source = "manual"
    }
}

/// Serializes the one explicitly entered value in protected, normally backed-up Application Support.
/// Loading it never selects it for a later calculator session.
actor ManualDoseGlucoseStore {
    static let shared = ManualDoseGlucoseStore()
    private let fileManager: FileManager
    private let fileURL: URL

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let root = directory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.fileURL = root.appendingPathComponent("PenDose", isDirectory: true)
            .appendingPathComponent("manual-glucose.json")
    }

    func load() -> ManualDoseGlucoseRecord? {
        guard let data = try? Data(contentsOf: fileURL),
              let record = try? JSONDecoder().decode(ManualDoseGlucoseRecord.self, from: data),
              record.source == "manual",
              record.valueMgdl.isFinite, (20...600).contains(record.valueMgdl) else { return nil }
        return record
    }

    @discardableResult
    func save(valueMgdl: Double, measuredAt: Date, now: Date = Date()) throws -> ManualDoseGlucoseRecord {
        guard let record = ManualDoseGlucoseRecord(valueMgdl: valueMgdl, measuredAt: measuredAt, recordedAt: now) else {
            throw ManualDoseGlucoseStoreError.invalidValue
        }
        let folder = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                      ofItemAtPath: folder.path)
        let data = try JSONEncoder().encode(record)
        try data.write(to: fileURL, options: .atomic)
        try fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                      ofItemAtPath: fileURL.path)
        return record
    }
}

enum ManualDoseGlucoseStoreError: Error {
    case invalidValue
}

enum PenDoseGlucoseChoice: String, CaseIterable {
    case currentCGM
    case confirmStaleCGM
    case manual
}

/// One immutable user registration. The proposal is deliberately absent from this record.
struct PenDoseLogDraft {
    let loggedAt: Date
    let insulinUnits: Double
    let carbohydrateGrams: Double
    let mealKind: TreatmentMealKind
    let plannedDate: Date?
    let operation: PenDoseLogOperation
    let pizzaSettings: PizzaSplitSettings
    let favoriteID: UUID?
    let favoriteSplitPreference: Bool?
    let mealName: String?
    let diary: MealDiaryDetails?

    var receiptText: String {
        let time = loggedAt.formatted(date: .omitted, time: .shortened)
        var lines = [String]()
        if insulinUnits > 0 {
            lines.append("\(PenDoseDisplayFormatter.insulinInput(insulinUnits)) E kl. \(time)")
        }
        if carbohydrateGrams > 0 {
            let food = "\(PenDoseDisplayFormatter.carbs(carbohydrateGrams)) g kulhydrat"
            if let plannedDate {
                lines.append("\(food) planlagt kl. \(plannedDate.formatted(date: .omitted, time: .shortened))")
            } else {
                lines.append("\(food) kl. \(time)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Values captured with the calculation; an open explanation never mixes newer inputs in.
struct PenDoseCalculationDetails {
    let calculation: PenDoseCalculation
    let calculatedAt: Date
    let glucoseMgdl: Double?
    let glucoseMeasuredAt: Date?
    let iobUnits: Double
    /// COB actually used by the proposed dose; it never exceeds curve COB.
    let cobGrams: Double
    let curveCOBGrams: Double
    let estimatedCOBGrams: Double?
    let cobFallbackReason: PenCOBFallbackReason?
    let newCarbsGrams: Double
    let carbohydrateRatio: Double
    let targetMmol: Double
    let correctionMmolPerUnit: Double
    let penStepUnits: Double
    let maximumUnits: Double
    let pizzaPercentageNow: Int?
    let pizzaReminderMinutes: Int?
    let suggestedNowUnits: Double?
    let walking: Bool
    let forecastSensitivityMgdl: Double?
    let forecastCarbRatio: Double?

    /// Compare only a completed baseline with the pen values captured at the
    /// same instant. Compare in display units to avoid spurious rounding alerts.
    func profileDifferences(mgdl: Bool) -> (ratio: String?, correction: String?) {
        guard let forecastSensitivityMgdl, let forecastCarbRatio else { return (nil, nil) }
        func comparison(_ pen: Double, _ forecast: Double, unit: String) -> String? {
            let a = PenDoseDisplayFormatter.number(pen, maxDecimals: 3)
            let b = PenDoseDisplayFormatter.number(forecast, maxDecimals: 3)
            return a == b ? nil : "Pen \(a) · Prognose \(b) \(unit)"
        }
        let factor = PenBolusCalculator.mgdlPerMmol
        return (comparison(carbohydrateRatio, forecastCarbRatio, unit: "g/E"),
                comparison(mgdl ? correctionMmolPerUnit * factor : correctionMmolPerUnit,
                           mgdl ? forecastSensitivityMgdl : forecastSensitivityMgdl / factor,
                           unit: mgdl ? "mg/dL pr. E" : "mmol/L pr. E"))
    }
}

private extension MealPlanMetadata {
    /// A reviewed serving is reusable even if it never became a named favorite.
    /// Only derive a title from this exact stored portion, never a similar carb total.
    func shortcutName(for grams: Double, favorites: [PenFavoriteMeal]) -> String? {
        if let name = Self.displayName(mealName) { return name }
        if let food = validFood(for: grams) {
            let names = food.parts.compactMap { Self.displayName($0.name) }
            if names.count == food.parts.count, !names.contains("Vælg madvare"), !names.contains("Vare fra etiket") {
                return Self.displayName(names.joined(separator: " + "))
            }
        }
        return resolvedName(in: favorites)
    }
}

/// A value-only shortcut. Historical insulin, identifiers for logging and eating time are
/// deliberately absent. The calculator uses the selected kind's current absorption duration;
/// an imported/custom historical duration is never installed as a new calculator setting.
struct YesterdayMealShortcut: Equatable {
    let objectID: NSManagedObjectID
    let originalMealUUID: String?
    let date: Date
    let grams: Double
    let kind: TreatmentMealKind
    let originalDurationMinutes: Double
    var mealName: String?
    var favoriteID: UUID?
    var thumbnail: Data?
    var food: FoodPortion?
    var proteinGrams: Double?
    var fatGrams: Double?
    var category: MealDiaryCategory?

    mutating func applyDetails(_ metadata: MealPlanMetadata) {
        guard metadata.mealUUID == originalMealUUID else { return }
        category = metadata.category
        guard metadata.lastStoredMealGrams == grams else { return }
        food = metadata.validFood(for: grams)
        proteinGrams = metadata.proteinGrams
        fatGrams = metadata.fatGrams
    }

    var title: String {
        let symbol: String
        switch kind {
        case .fast: symbol = "🍭"
        case .normal: symbol = "🌮"
        case .slow: symbol = "🍕"
        }
        return "I går: \(symbol) \(PenDoseDisplayFormatter.carbs(grams)) g"
    }

    /// Compare wall-clock time on the previous calendar day, not a fixed 24-hour offset.
    /// Both occurrences of a repeated autumn hour are eligible; a missing spring hour
    /// has no rows. The SQL window covers only the matching hours, clipped to yesterday.
    static func window(at now: Date, calendar: Calendar) -> DateInterval? {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
              let day = calendar.dateInterval(of: .day, for: yesterday) else { return nil }
        let target = clockSeconds(now, calendar: calendar)
        func boundary(_ seconds: Int, repeated: Calendar.RepeatedTimePolicy) -> Date? {
            if seconds <= 0 { return day.start }
            if seconds >= 86400 { return day.end }
            return calendar.nextDate(after: day.start.addingTimeInterval(-1),
                matching: DateComponents(hour: seconds / 3600, minute: (seconds % 3600) / 60,
                                         second: seconds % 60),
                matchingPolicy: .nextTime, repeatedTimePolicy: repeated, direction: .forward)
        }
        guard let start = boundary(target - 3600, repeated: .first),
              let end = boundary(target + 3600, repeated: .last), start <= end else { return nil }
        return DateInterval(start: max(day.start, start), end: min(day.end, end))
    }

    static func clockSeconds(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0)
    }
}

/// Read-only chart presentation. Only the baseline may carry an independently matched ML reference.
struct PenDoseScenarioForecast {
    let baseline: GlucoseForecastResult
    let scenarioPoints: [GlucoseForecastPoint]?
    let scenarioUnavailable: Bool
    let mlReference: GlucoseForecastMLForecast?
    let slowMealPercentBeyondChart: Int?
    let reminderGlucoseChangeMgdl: Double?
}

/// UI state for a read-only pen suggestion and an independent local treatment log.
@MainActor final class PenDoseCalculatorViewModel: ObservableObject {
    static let clockInterval: TimeInterval = 15

    @Published var carbohydratesText = "" {
        didSet {
            mealDraftRevision &+= 1
            transferUndo = nil
            scheduleCalculation()
        }
    }
    @Published var mealKind: TreatmentMealKind = .normal {
        didSet {
            if oldValue != mealKind {
                splitRequested = false
                favoriteSplitWasEdited = false
            }
            scheduleCalculation()
        }
    }
    @Published private(set) var splitRequested = false
    private var favoriteSplitWasEdited = false

    var showsSplitChoice: Bool {
        mealKind == .slow && reminderMealUUID == nil && PizzaSplitSettings.load().isEnabled
    }

    private var effectivePizzaSettings: PizzaSplitSettings {
        var settings = PizzaSplitSettings.load()
        settings.isEnabled = settings.isEnabled && mealKind == .slow && splitRequested && reminderMealUUID == nil
        return settings
    }

    func chooseMealSplit(_ enabled: Bool) {
        guard showsSplitChoice, !isSaving, confirmationDraft == nil, enabled != splitRequested else { return }
        splitRequested = enabled
        favoriteSplitWasEdited = selectedFavorite?.kind == .slow
        scheduleCalculation()
    }

    @Published var isPlannedMeal = false { didSet { scheduleCalculation() } }
    @Published var plannedDate = Date().addingTimeInterval(15 * 60) { didSet { scheduleCalculation() } }
    @Published var glucoseChoice: PenDoseGlucoseChoice = .currentCGM { didSet { scheduleCalculation() } }
    @Published var manualGlucoseText = "" { didSet { scheduleCalculation() } }
    @Published var manualGlucoseDate = Date() { didSet { scheduleCalculation() } }
    @Published var insulinToLogText = "" {
        didSet {
            if !isUpdatingAutomaticInsulin {
                if insulinEntry == .expiredCopy { statusMessage = nil }
                insulinEntry = .manual
                updateScenarioDraft(at: .now)
            }
        }
    }
    @Published private(set) var selectedFavorite: PenFavoriteMeal?
    @Published private(set) var repeatedMeal: YesterdayMealShortcut?
    @Published var manualMealName = ""
    @Published var mealCategory: MealDiaryCategory?
    @Published var proteinText = ""
    @Published var fatText = ""

    var mealDetailsValid: Bool {
        [proteinText, fatText].allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || MealDiaryDetails.nutrient($0) != nil
        }
    }

    private func resetMealDetails() {
        proteinText = ""
        fatText = ""
        mealCategory = nil
    }

    // Historical ingredients stay independent of any favorite subsequently edited or deleted.
    var editableMeal: PenFavoriteMeal? {
        if let selectedFavorite { return selectedFavorite }
        guard let meal = repeatedMeal, let food = meal.food, let total = food.calculatedGrams else { return nil }
        return PenFavoriteMeal(name: meal.mealName ?? "", grams: food.correctedGrams ?? total,
                               kind: meal.kind, food: food)
    }
    var currentFavoriteID: UUID? {
        if let scannedFood, scannedFood.libraryOnly { return scannedFood.original?.id }
        return selectedFavorite?.id ?? repeatedMeal?.favoriteID
    }
    var currentMealName: String? {
        selectedFavorite?.name ?? repeatedMeal?.mealName ?? MealPlanMetadata.displayName(manualMealName)
    }

    func clearMealSelection() {
        guard !isSaving, confirmationDraft == nil else { return }
        let needsSuggestions = isOpen && repeatedMeal != nil && suggestionCache == nil
        resetMealDetails()
        selectedFavorite = nil
        repeatedMeal = nil
        scannedFood = nil
        manualMealName = ""
        carbohydratesText = ""
        mealKind = .normal
        isPlannedMeal = false
        expiredPlan = false
        splitRequested = false
        favoriteSplitWasEdited = false
        if needsSuggestions { refreshYesterdayMeal(force: true) }
    }
    private var scannedFood: (reviewed: PenFavoriteMeal, original: PenFavoriteMeal?, libraryOnly: Bool)?
    @Published private(set) var yesterdayMeal: YesterdayMealShortcut?
    @Published private(set) var suggestedMeals: [YesterdayMealShortcut] = []
    private var suggestionCache: (key: MealShortcutRefreshKey, rows: [YesterdayMealShortcut])?
    @Published private(set) var calculation: PenDoseCalculation?
    @Published private(set) var carbohydrateAdvice: CarbohydrateAdviceResult?
    private var carbohydrateAdviceContext: CarbohydrateAdviceContext?
    private var scenarioForecastRevision: Int?
    @Published private var scenarioReadingRevision = 0
    private var scenarioPoints: [GlucoseForecastPoint]?
    private var scenarioUnavailable = false
    private var scenarioSlowMeal: TherapyTreatment?
    private var carbohydrateAdviceEvidence: CarbohydrateAdviceEvidence?
    @Published private(set) var calculationDetails: PenDoseCalculationDetails?
    @Published private(set) var latestGlucoseDate: Date?
    @Published private(set) var latestGlucoseValueMgdl: Double?
    @Published private(set) var isCalculating = false
    @Published private(set) var isSaving = false
    @Published private(set) var currentTime = Date()
    @Published private(set) var confirmationDraft: PenDoseLogDraft?
    private var pendingPenObservation: PenDoseObservation.Capture?
    private let penObservationLog: GlucoseForecastLog
    @Published private(set) var expiredPlan = false
    @Published private(set) var postSaveReminderWarning: String?
    private(set) var lastRegistrationReceipt: String?
    @Published private(set) var storageGateState: PenDoseLogJournal.RecoveryState = .ready
    @Published var statusMessage: String?

    let reminderMealUUID: String?
    private let coreDataManager: CoreDataManager
    private let glucoseStore: ManualDoseGlucoseStore
    private let logJournal: PenDoseLogJournal
    private let originalMarker: PenDoseLogJournal.RecoveryMarker?
    private let metadataStore: MealPlanMetadataStore
    private let profileProvider: () -> PenDoseProfile
    private let sourceReadyOverride: (() -> Bool)?
    private let snapshotProvider: ((Date, Bool) async -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason>)?
    private var calculatedDraftSignature: String?
    private var frozenSuggestionGeneration: Int?
    private var frozenInsulinText: String?
    private var lowRiskConflict = false
    private var snapshotAtCalculation: PenDoseInputSnapshot?
    private var reviewedSafetyForecast: GlucoseForecastResult?
    private var calculatedAt: Date?
    private var logOperation: PenDoseLogOperation?
    private var selectedManualRecord: ManualDoseGlucoseRecord?
    private var pinnedCGM: (value: Double, date: Date, sensorID: String)?
    private var latestGlucoseSamples: [GlucoseForecastSample] = []
    private(set) var calculationGeneration = 0
    private var debounceTask: Task<Void, Never>?
    private var isOpen = false
    private let automaticallyFillMealDose: Bool
    // The phone offers a single, checked registration. Its input is reserved
    // for a dose the user actually typed or deliberately selected.
    private let offerMealDose: Bool
    private let walkStatus: @MainActor () -> Bool
    var hasOpenWalk: Bool { walkStatus() }
    var rescueHold: Bool { calculation?.heldForRescueCarbs == true }
    static let walkNotice = "Prognosen medregner ikke gåturen. Insulinforslag er sat på pause."
    static let rescueNotice = "Kulhydrater mod lavt blodsukker er stadig aktive. Insulinforslaget er sat på pause."
    static let lowRiskNotice = "Risiko for lavt blodsukker. Insulinforslaget er sat på pause."
    @Published private(set) var foodOnly: Bool
    private(set) var didLogFromReview = false

    func includeInsulin() {
        guard foodOnly, !isSaving, confirmationDraft == nil, !didLogFromReview else { return }
        foodOnly = false
        scheduleCalculation(debounce: false)
    }

    var canLogFromReview: Bool {
        foodOnly && !didLogFromReview && canStartIngredientMeal &&
            insulinToLogText.isEmpty && !hasManualInsulinEntry && cartridgeAllocation == nil &&
            manualGlucoseText.isEmpty && glucoseChoice == .currentCGM && logOperation == nil
    }

    /// The explicit food button is one transaction on the main actor. Never replace
    /// a pending dose, a plan or another draft. A retry cannot commit the same review twice.
    func logFoodFromReview(_ meal: PenFavoriteMeal, original: PenFavoriteMeal?, photo: Bool) -> Bool {
        guard canLogFromReview, storageGateState == .ready, localLoggingIsActive,
              logJournal.recoveryState(coreDataManager: coreDataManager) == .ready else { return false }
        let accepted = photo ? useScannedFood(meal, original: original) : startIngredientMeal(meal, original: original)
        guard accepted else { return false }
        guard !requestLog(), let draft = confirmationDraft, draft.insulinUnits == 0,
              draft.plannedDate == nil, draft.carbohydrateGrams == meal.grams else {
            cancelLogConfirmation()
            clearMealSelection()
            return false
        }
        let saved = commitFrozenDraft(at: .now)
        if saved { didLogFromReview = true }
        else if confirmationDraft == nil { clearMealSelection() }
        return saved
    }
    private let enablesCarbohydrateAdvice: Bool
    private let carbohydrateAdviceJournal: CarbohydrateAdviceJournal
    private let forecastDefaults: UserDefaults
    private let cartridgeMonitor: PenCartridgeMonitor
    @Published private var cartridgeAllocation: PenCartridgeAllocation?
    private var cartridgeBaselineID: UUID?
    private var cartridgeSaveWarning: String?
    @Published private(set) var showsCombinedInsulinSuggestion = false
    // Once manual selection is needed, this draft must never switch back to auto-fill.
    private var requiresExplicitPizzaDose = false
    private var pizzaCheck: (metadataRevision: UInt, treatmentRevision: Int, checkedAt: Date, due: Date?)?
    // A copy is tied to one calculation. Only typed amounts and a confirmed
    // cartridge allocation represent the user's own record across refreshes.
    private enum InsulinEntry: Equatable { case automatic, selectedMeal(Double), copied(Int), expiredCopy, manual }
    private var insulinEntry = InsulinEntry.automatic
    private var hasManualInsulinEntry: Bool { insulinEntry == .manual }
    private var isUpdatingAutomaticInsulin = false
    private let mealShortcutDefaults: UserDefaults
    private let mealShortcutTherapyManager: TherapyMetricsManager
    private let mealShortcutCalendar: () -> Calendar
    private var mealShortcutRefreshKey: MealShortcutRefreshKey?

    private struct MealShortcutRefreshKey: Equatable {
        var minute: Int
        let metadataRevision: UInt
        let calendar: Calendar
        let revision: Int
        let pending: Bool
        let source: Int
        let importsNightscout: Bool
        let importsCareLink: Bool
        let carbsSource: String?
        let importsCarbs: Bool
        let cutover: TreatmentSourceCutover?
        let sourceIsConsistent: Bool
    }

    init(coreDataManager: CoreDataManager, reminderMealUUID: String? = nil,
         glucoseStore: ManualDoseGlucoseStore = .shared,
         logJournal: PenDoseLogJournal? = nil,
         metadataStore: MealPlanMetadataStore? = nil,
         profileProvider: @escaping () -> PenDoseProfile = { PenDoseProfile.load() },
         sourceReadyOverride: (() -> Bool)? = nil,
         snapshotProvider: ((Date, Bool) async -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason>)? = nil,
         automaticallyFillMealDose: Bool = false,
         offerMealDose: Bool = false,
         enablesCarbohydrateAdvice: Bool = false,
         foodOnly: Bool = false,
         penObservationLog: GlucoseForecastLog = .shared,
         carbohydrateAdviceJournal: CarbohydrateAdviceJournal = .shared,
         forecastDefaults: UserDefaults = .standard,
         mealShortcutDefaults: UserDefaults = .standard,
         mealShortcutTherapyManager: TherapyMetricsManager = .shared,
         mealShortcutCalendar: @escaping () -> Calendar = { .current },
         cartridgeMonitor: PenCartridgeMonitor? = nil,
         walkStatus: @escaping @MainActor () -> Bool = { WalkPlanStore.hasOpenWalk }) {
        let logJournal = logJournal ?? .shared
        self.walkStatus = walkStatus
        self.coreDataManager = coreDataManager
        self.reminderMealUUID = reminderMealUUID
        self.glucoseStore = glucoseStore
        self.logJournal = logJournal
        self.originalMarker = logJournal.recoveryMarker
        self.metadataStore = metadataStore ?? .shared
        self.profileProvider = profileProvider
        self.sourceReadyOverride = sourceReadyOverride
        self.snapshotProvider = snapshotProvider
        self.automaticallyFillMealDose = automaticallyFillMealDose && !offerMealDose
        self.offerMealDose = offerMealDose
        self.foodOnly = foodOnly && reminderMealUUID == nil
        self.enablesCarbohydrateAdvice = enablesCarbohydrateAdvice
        self.penObservationLog = penObservationLog
        self.carbohydrateAdviceJournal = carbohydrateAdviceJournal
        self.forecastDefaults = forecastDefaults
        self.mealShortcutDefaults = mealShortcutDefaults
        self.mealShortcutTherapyManager = mealShortcutTherapyManager
        self.mealShortcutCalendar = mealShortcutCalendar
        self.cartridgeMonitor = cartridgeMonitor ?? .shared
        self.storageGateState = logJournal.recoveryState(coreDataManager: coreDataManager)
        if storageGateState != .ready { statusMessage = storageGateState.message }
    }

    var profile: PenDoseProfile { profileProvider() }
    var glucoseUnitIsMgdl: Bool { UserDefaults.standard.bloodGlucoseUnitIsMgDl }
    var isReviewCurrent: Bool { reviewIsCurrent(at: max(currentTime, Date())) }

    private func reviewIsCurrent(at now: Date) -> Bool {
        guard !isCalculating, let calculation, calculation.unavailableReason == nil,
              let calculatedAt, (0...60).contains(now.timeIntervalSince(calculatedAt)),
              calculatedDraftSignature == draftSignature(at: now) else { return false }
        guard glucoseChoice == .currentCGM else { return true }
        guard let date = calculation.glucoseMeasuredAt else { return false }
        let age = now.timeIntervalSince(date)
        // A forecast can expire before CGM eligibility does. Recalculate to
        // report the unchecked status instead of reusing a checked result.
        let limit = calculation.forecastMinimumMgdl == nil
            ? PenBolusCalculator.freshCGMSeconds : GlucoseForecastEngine.maximumGlucoseAge
        return (0...limit).contains(age)
    }
    var suggestedUnits: Double? {
        guard isReviewCurrent, !hasOpenWalk else { return nil }
        return calculationDetails?.suggestedNowUnits
    }
    private var allowsMealAutofill: Bool {
        guard !foodOnly, automaticallyFillMealDose, profile.isConfirmed,
              !requiresExplicitPizzaDose, reminderMealUUID == nil,
              (parsedCarbs ?? 0) > 0 else { return false }
        // Opting out of a split must not silently place the larger full proposal in the insulin field.
        return !showsSplitChoice || splitRequested
    }
    var usesAutomaticMealDose: Bool {
        guard allowsMealAutofill else { return false }
        switch insulinEntry {
        case .automatic, .selectedMeal: return true
        default: return false
        }
    }
    var isLoggingOwnDose: Bool { hasManualInsulinEntry && (parsedUnits ?? 0) > 0 }

    var canReturnToFreshCGM: Bool {
        guard glucoseChoice != .currentCGM, let latest = latestGlucoseSamples.last,
              (0...PenBolusCalculator.freshCGMSeconds).contains(currentTime.timeIntervalSince(latest.date)) else { return false }
        return PenBolusCalculator.twentyMinuteChange(latestGlucoseSamples, at: latest.date) != nil
    }
    private var canPrefillInsulin: Bool {
        guard case .checked? = calculation?.safety, !hasOpenWalk, !rescueHold, !prioritizesLowHelp,
              !lowRiskConflict, isReviewCurrent else { return false }
        return true
    }

    // Help must be independent of dose eligibility, trend and forecast freshness.
    // Isolated calculators used by the replay tests are not live patient sessions.
    /// Validate the field even when we cannot build a dose snapshot. A draft
    /// can veto a suggestion here, but never resolves a persisted follow-up.
    private func manualInput(at now: Date) -> ManualDoseGlucoseRecord? {
        guard glucoseChoice == .manual else { return nil }
        let text = manualGlucoseText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let input = Double(text), input.isFinite else { return nil }
        let mgdl = glucoseUnitIsMgdl ? input : input * PenBolusCalculator.mgdlPerMmol
        return ManualDoseGlucoseRecord(valueMgdl: mgdl, measuredAt: manualGlucoseDate, recordedAt: now)
    }

    var lowHelp: LowHelpFacts {
        let now = max(currentTime, Date())
        let manual = manualInput(at: now)
        if LowHelpMonitor.shared.monitors(coreDataManager) {
            return LowHelpMonitor.shared.facts(manual: manual, now: now)
        }
        let last = latestGlucoseSamples.last
        return LowHelpFacts(sensor: last.map { LowHelpReading(date: $0.date, mgdl: $0.glucoseMgdl, manual: false) },
                            manual: manual.map(LowHelpReading.init), due: nil, unavailable: false, now: now)
    }

    var prioritizesLowHelp: Bool { lowHelp.priority }
    var canLogLowIntake: Bool { localLoggingIsActive && !isSaving && confirmationDraft == nil }
    private var lowWasVisible = false
    func lowHelpChanged() {
        let priority = prioritizesLowHelp
        objectWillChange.send()
        guard priority != lowWasVisible else { return }
        lowWasVisible = priority
        if priority, frozenSuggestionGeneration != nil, !isSaving { rejectExpiredSuggestion() }
        if !isSaving && confirmationDraft == nil { scheduleCalculation(debounce: false) }
    }

    var canCopySuggestion: Bool {
        !foodOnly && !isSaving && confirmationDraft == nil && cartridgeAllocation == nil &&
            canPrefillInsulin && suggestedUnits != nil
    }

    var suggestionHoldMessage: String? {
        if prioritizesLowHelp && !rescueHold { return "Tjek blodsukkeret. Insulinforslaget er sat på pause." }
        if hasOpenWalk {
            return WalkPlanStore.shared.loaded ? Self.walkNotice : "Aktivitet afventer kontrol. Insulinforslag er sat på pause."
        }
        guard isReviewCurrent else {
            return insulinEntry == .expiredCopy ? "Det kopierede forslag er udløbet." : nil
        }
        if rescueHold { return Self.rescueNotice }
        if let safety = calculation?.safety {
            switch safety {
            case .checked: break
            case .forecastUnchecked(.staleGlucose), .forecastUnchecked(.awaitingNextReading):
                return "Afventer ny måling til prognosetjek."
            case .forecastUnchecked(.insufficientHistory), .forecastUnchecked(.historyGap):
                return "Prognosetjek mangler sammenhængende målinger."
            case .forecastUnchecked(.missingProfile), .forecastUnchecked(.invalidProfile):
                return "Kontrollér prognosens indstillinger."
            default: return Self.safetyMessage(safety)
            }
        }
        if lowRiskConflict { return Self.lowRiskNotice }
        if cartridgeAllocation != nil { return "Ampulfordeling valgt. Ret selv den samlede dosis, hvis den har ændret sig." }
        return nil
    }
    var latestGlucoseAgeMinutes: Int? {
        latestGlucoseDate.map { max(0, Int(currentTime.timeIntervalSince($0) / 60)) }
    }
    var displayedGlucoseValueMgdl: Double? {
        glucoseChoice == .confirmStaleCGM ? pinnedCGM?.value : latestGlucoseValueMgdl
    }
    var displayedGlucoseDate: Date? {
        glucoseChoice == .confirmStaleCGM ? pinnedCGM?.date : latestGlucoseDate
    }
    var displayedGlucoseSource: String {
        switch glucoseChoice {
        case .currentCGM: return "CGM"
        case .confirmStaleCGM: return "Valgt CGM · uden trend"
        case .manual: return "Manuel · uden trend"
        }
    }
    var glucoseStatusMessage: String? {
        guard glucoseChoice == .currentCGM else { return nil }
        guard let latest = latestGlucoseSamples.last else { return "Ingen CGM-måling" }
        if currentTime.timeIntervalSince(latest.date) > PenBolusCalculator.freshCGMSeconds {
            return "Seneste måling er \(latestGlucoseAgeMinutes ?? 0) min gammel"
        }
        if PenBolusCalculator.twentyMinuteChange(latestGlucoseSamples, at: latest.date) == nil {
            let from = latest.date.addingTimeInterval(-PenBolusCalculator.trendWindowSeconds)
            let sameSensor = latestGlucoseSamples.filter {
                $0.sensorID == latest.sensorID && $0.date >= from && $0.date <= latest.date
            }
            let span = sameSensor.first.map { latest.date.timeIntervalSince($0.date) } ?? 0
            return span < PenBolusCalculator.minimumTrendSpanSeconds
                ? "Ingen trend – ikke nok CGM-historik endnu"
                : "Ingen trend – huller i CGM de sidste 20 min"
        }
        return nil
    }
    private var localLoggingIsActive: Bool {
        if let sourceReadyOverride { return sourceReadyOverride() }
        let defaults = UserDefaults.standard
        return TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
            cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults)
    }
    var canAdjustCartridgeAllocation: Bool {
        guard cartridgeMonitor.isEnabled, localLoggingIsActive, !isSaving, confirmationDraft == nil,
              storageGateState == .ready, let units = parsedUnits, units > 0, profile.settings.isValid,
              unitsAreOnPenStep(units) else { return false }
        return hasManualInsulinEntry || canPrefillInsulin
    }

    var cartridgeAllocationSummary: String? {
        guard let allocation = cartridgeAllocation, let total = parsedUnits else { return nil }
        guard cartridgeMonitor.snapshot.baselineID == cartridgeBaselineID else {
            return "Ampullen er ændret. Kontrollér fordelingen."
        }
        guard total >= allocation.oldUnits else { return "Dosis er mindre end delen fra den gamle ampul. Ret fordelingen." }
        return "Fra gammel \(PenDoseDisplayFormatter.insulin(allocation.oldUnits)) E · fra ny \(PenDoseDisplayFormatter.insulin(total - allocation.oldUnits)) E"
    }

    func cartridgeAllocationRequest() -> PenCartridgeAllocationRequest? {
        guard canAdjustCartridgeAllocation, let total = parsedUnits else { return nil }
        if logOperation == nil { logOperation = PenDoseLogOperation() }
        guard let operation = logOperation else { return nil }
        return cartridgeMonitor.allocationRequest(bolusID: operation.bolusUUID, total: total,
            penStep: profile.settings.penStepUnits, existingTreatment: false)
    }

    func saveCartridgeAllocation(_ request: PenCartridgeAllocationRequest, oldUnits: Double,
                                 startsNewCartridge: Bool) -> Bool {
        guard canAdjustCartridgeAllocation, request.totalUnits == parsedUnits,
              request.penStepUnits == profile.settings.penStepUnits,
              logOperation?.bolusUUID == request.bolusID,
              cartridgeMonitor.saveAllocation(request, oldUnits: oldUnits,
                                                startsNewCartridge: startsNewCartridge) else { return false }
        cartridgeAllocation = PenCartridgeAllocation(bolusID: request.bolusID,
            oldUnits: oldUnits, totalUnits: request.totalUnits)
        cartridgeBaselineID = cartridgeMonitor.snapshot.baselineID
        // The user has started this injection. New calculations can update the review,
        // while their actual dose field remains under their control.
        insulinEntry = .manual
        return true
    }

    /// Read-only preview, never included in the dose suggestion or inventory.
    var lowCartridgeAfterEntry: Double? {
        guard cartridgeAllocation == nil, let total = parsedUnits,
              let threshold = cartridgeMonitor.threshold, !cartridgeNeedsReplacement(for: total),
              let projected = PenCartridgeInventory.projectedRemaining(
                after: total, remaining: cartridgeMonitor.snapshot.remainingUnits),
              projected <= threshold else { return nil }
        return projected
    }

    var cartridgeNeedsReplacement: Bool {
        guard let total = parsedUnits else { return false }
        return cartridgeNeedsReplacement(for: total)
    }

    private func cartridgeNeedsReplacement(for total: Double) -> Bool {
        guard cartridgeAllocation == nil, cartridgeMonitor.isEnabled,
              let remaining = cartridgeMonitor.snapshot.remainingUnits, total > 0 else { return false }
        return remaining < total + 2
    }

    private func updateCartridgeAllocationBeforeLog(total: Double) {
        cartridgeSaveWarning = nil
        guard let allocation = cartridgeAllocation else { return }
        if let baselineID = cartridgeBaselineID,
           let request = cartridgeMonitor.allocationRequest(bolusID: allocation.bolusID, total: total,
               penStep: profile.settings.penStepUnits, existingTreatment: false),
           request.baselineID == baselineID, !request.startsNewCartridge,
           cartridgeMonitor.saveAllocation(request, oldUnits: allocation.oldUnits, startsNewCartridge: false) {
            cartridgeBaselineID = cartridgeMonitor.snapshot.baselineID
            cartridgeAllocation = PenCartridgeAllocation(bolusID: allocation.bolusID,
                oldUnits: allocation.oldUnits, totalUnits: total)
        } else {
            // Saving the actual dose has priority over a stock estimate. Do not let a
            // later physical count or failed allocation write silently debit the full dose.
            cartridgeMonitor.invalidateAllocationEstimate()
            cartridgeSaveWarning = "Kontrollér ampulresten. Fordelingen kunne ikke afstemmes med den aktuelle ampul."
        }
    }

    var logValidationMessage: String? {
        logValidationMessage(for: parsedUnits)
    }

    private func logValidationMessage(for amount: Double?) -> String? {
        if isSaving { return "Registrerer…" }
        guard storageGateState == .ready else { return storageGateState.message }
        let current = logJournal.recoveryState(coreDataManager: coreDataManager)
        guard current == .ready else { return current.message }
        if confirmationDraft != nil { return "Registrerer…" }
        guard localLoggingIsActive else { return "Lokal logning er ikke klar" }
        let settings = profile.settings
        guard let units = amount else { return "Ugyldig insulinmængde" }
        guard units >= 0, !foodOnly || units == 0 else { return "Kontrollér insulinmængden" }
        guard units == 0 || settings.isValid else { return "Udfyld først doseringsprofilen" }
        if let allocation = cartridgeAllocation, units < allocation.oldUnits {
            return "Ret ampulfordelingen til den faktiske dosis"
        }
        guard units == 0 || units <= settings.maximumSuggestionUnits else {
            return "Max \(settings.maximumSuggestionUnits) E"
        }
        guard unitsAreOnPenStep(units) else {
            return "Brug \(settings.penStepUnits) E-trin"
        }
        guard let carbs = parsedCarbs else { return "Kulhydrat skal være 0–500 g" }
        if carbs > 0 && !mealDetailsValid { return "Kontrollér fedt og protein" }
        if insulinEntry == .expiredCopy { return "Vælg nyt forslag eller indtast dosis" }
        if case .selectedMeal(let chosen) = insulinEntry,
           !canPrefillInsulin || !allowsMealAutofill || suggestedUnits != chosen || insulinToLogText.isEmpty {
            return "Kontrollér forslaget igen"
        }
        if units > 0 && !hasManualInsulinEntry && !canPrefillInsulin {
            return "Afventer nyt forslag"
        }
        guard units > 0 || carbs > 0 else { return "Indtast kulhydrater eller insulin" }
        // A blank automatic field during refresh is not an intentional zero dose.
        // Explicit manual input (including zero/clearing) keeps the existing log path.
        if usesAutomaticMealDose && !isReviewCurrent {
            return isCalculating ? "Beregner insulinforslag…" : "Indtast insulin selv"
        }
        if isPlannedMeal {
            guard reminderMealUUID == nil, carbs > 0 else { return "Vælg kulhydrater til planen" }
            guard plannedDate > currentTime else { return "Tidspunktet er passeret" }
            guard plannedDate <= currentTime.addingTimeInterval(60 * 60) else {
                return "Vælg højst 60 minutter frem"
            }
        }
        return nil
    }
    var logButtonTitle: String {
        if let reason = logValidationMessage { return reason }
        guard let units = parsedUnits, let carbs = parsedCarbs, units > 0 || carbs > 0 else {
            return "Indtast kulhydrater eller insulin"
        }
        return Registration.actionTitle(carbs: carbs, units: units, date: isPlannedMeal ? plannedDate : nil)
    }
    var canLog: Bool {
        logValidationMessage == nil
    }

    /// Keep a displayed action bound to the exact draft. A tap arriving after a
    /// refresh must never substitute a different dose or silently log food alone.
    struct Registration: Equatable {
        let generation: Int
        let carbs: Double
        let units: Double
        let date: Date?
        let isProposal: Bool
        let originalText: String

        var title: String {
            Self.actionTitle(carbs: carbs, units: units, date: date)
        }

        /// Describe the pending action. Only a separate confirmation may speak for the user.
        static func actionTitle(carbs: Double, units: Double, date: Date?) -> String {
            let dose = "\(PenDoseDisplayFormatter.insulinInput(units)) E insulin"
            let food = "\(PenDoseDisplayFormatter.carbs(carbs)) g kulhydrat"
            if let date {
                let plan = "Planlæg \(food) kl. \(date.formatted(date: .omitted, time: .shortened))"
                return units > 0 ? "Registrér \(dose)\n\(plan)" : plan
            }
            if units == 0 { return "Registrér \(food) uden insulin" }
            if carbs == 0 { return "Registrér \(dose)" }
            return "Registrér \(food)\nog \(dose)"
        }
    }

    enum RegistrationResult: Equatable { case rejected, confirm, save }

    private var offeredDose: Double? {
        guard offerMealDose, insulinEntry == .automatic, insulinToLogText.isEmpty,
              !requiresExplicitPizzaDose, !showsSplitChoice || splitRequested,
              canCopySuggestion, let units = suggestedUnits, units > 0,
              units <= profile.settings.maximumSuggestionUnits, unitsAreOnPenStep(units),
              !cartridgeNeedsReplacement(for: units) else { return nil }
        return units
    }

    func registration(allowDose: Bool, onlyFood: Bool = false) -> Registration? {
        guard let carbs = parsedCarbs, let entered = parsedUnits else { return nil }
        if !onlyFood, offerMealDose, !foodOnly, insulinEntry == .automatic, entered == 0,
           carbs > 0, isCalculating { return nil }
        let proposal = allowDose && !onlyFood ? offeredDose : nil
        if onlyFood {
            guard canChooseFoodOnly else { return nil }
        } else {
            guard logValidationMessage(for: proposal ?? entered) == nil else { return nil }
        }
        return Registration(generation: calculationGeneration, carbs: carbs,
            units: onlyFood ? 0 : (proposal ?? entered), date: isPlannedMeal ? plannedDate : nil,
            isProposal: proposal != nil, originalText: insulinToLogText)
    }

    func requestRegistration(_ shown: Registration, allowDose: Bool, onlyFood: Bool = false) -> RegistrationResult {
        guard !isSaving, confirmationDraft == nil,
              registration(allowDose: allowDose, onlyFood: onlyFood) == shown else { return .rejected }
        if onlyFood {
            let omittingDose = (parsedUnits ?? 0) > 0
            guard requestFoodOnlyLog() else { return .rejected }
            return omittingDose ? .confirm : .save
        }
        if shown.isProposal {
            // Explicit acknowledgement owns this one generation. Keep the same
            // source re-read, freshness and pen checks as a copied proposal.
            copySuggestion()
            guard parsedUnits == shown.units, !hasManualInsulinEntry,
                  canPrefillInsulin else { return .rejected }
        }
        let needsConfirmation = requestLog()
        guard let draft = confirmationDraft else { return .rejected }
        guard draft.insulinUnits == shown.units, draft.carbohydrateGrams == shown.carbs,
              draft.plannedDate == shown.date else {
            cancelLogConfirmation()
            return .rejected
        }
        return needsConfirmation || isLoggingOwnDose ? .confirm : .save
    }

    /// Alternate action to omit a dose or proceed while no checked proposal is available.
    /// No pending cartridge allocation, reminder or plan may be discarded.
    var canChooseFoodOnly: Bool {
        guard !foodOnly, !didLogFromReview, !isSaving, confirmationDraft == nil,
              !isPlannedMeal, !expiredPlan, reminderMealUUID == nil,
              logOperation == nil, cartridgeAllocation == nil,
              let units = parsedUnits, let carbs = parsedCarbs, carbs > 0,
              units > 0 || offeredDose != nil || (insulinToLogText.isEmpty && !hasManualInsulinEntry &&
                (insulinEntry == .expiredCopy || (usesAutomaticMealDose && !isReviewCurrent))),
              mealDetailsValid, storageGateState == .ready, localLoggingIsActive else { return false }
        return logJournal.recoveryState(coreDataManager: coreDataManager) == .ready
    }

    @discardableResult func requestFoodOnlyLog() -> Bool {
        guard canChooseFoodOnly, let carbs = parsedCarbs else { return false }
        // Keep the text untouched until this operation commits. A failed
        // operation must never retry as a combined food and insulin log.
        freezeLog(units: 0, carbs: carbs)
        return confirmationDraft?.insulinUnits == 0 && confirmationDraft?.carbohydrateGrams == carbs
    }

    func start(now: Date = .now) {
        LowHelpMonitor.shared.refresh(coreDataManager)
        lowWasVisible = prioritizesLowHelp
        isOpen = true
        pizzaCheck = nil
        refreshPendingPizza(now: now)
        refreshYesterdayMeal(now: now, force: true)
        scheduleCalculation(debounce: false)
    }

    private func refreshPendingPizza(now: Date) {
        guard (automaticallyFillMealDose || offerMealDose), reminderMealUUID == nil else { return }
        let revision = mealShortcutTherapyManager.treatmentChangeRevision
        if let check = pizzaCheck, check.metadataRevision == metadataStore.revision,
           check.treatmentRevision == revision, now >= check.checkedAt,
           check.due.map({ now < $0 }) ?? true { return }
        let isPending: Bool
        let needsManualDose: Bool
        do {
            let due = try MealPlanReminderCoordinator.pendingPizzaUntil(coreDataManager: coreDataManager,
                store: metadataStore, now: now)
            pizzaCheck = (metadataStore.revision, revision, now, due)
            isPending = due != nil
            needsManualDose = isPending
        } catch {
            // An unreadable plan cannot authorize auto-fill or a claim that a reminder exists.
            pizzaCheck = (metadataStore.revision, revision, now, nil)
            isPending = false
            needsManualDose = true
        }
        if needsManualDose && !requiresExplicitPizzaDose {
            invalidateAutomaticInsulin()
            requiresExplicitPizzaDose = true
        }
        if showsCombinedInsulinSuggestion != isPending { showsCombinedInsulinSuggestion = isPending }
    }

    private func mealSourceKey(at now: Date) -> MealShortcutRefreshKey {
        let calendar = mealShortcutCalendar()
        let defaults = mealShortcutDefaults
        let policy = defaults.dataFlowPolicy
        let importer = HealthKitTherapyImportManager.shared
        let cutover = TreatmentSourceCutover.current(defaults: defaults)
        let manager = mealShortcutTherapyManager
        return MealShortcutRefreshKey(minute: Int(now.timeIntervalSince1970 / 60),
            metadataRevision: metadataStore.revision,
            calendar: calendar, revision: manager.treatmentChangeRevision,
            pending: manager.hasUncommittedTreatmentChanges,
            source: Int(policy.therapyDataSource.rawValue),
            importsNightscout: policy.importsTreatmentsFromNightscout,
            importsCareLink: policy.importsTherapyFromCareLink,
            carbsSource: importer.selectedSource(.carbohydrates)?.bundleIdentifier,
            importsCarbs: importer.isEnabled(.carbohydrates), cutover: cutover,
            sourceIsConsistent: TherapyMetricsManager.cutoverPolicyIsConsistent(policy,
                cutover: cutover, defaults: defaults))
    }

    /// A small bounded read on opening, minute/calendar changes, committed treatment changes
    /// or source changes. Ordinary CGM refreshes and the 15-second clock reuse the snapshot.
    func refreshYesterdayMeal(now: Date = .now, force: Bool = false) {
        guard reminderMealUUID == nil, now.timeIntervalSince1970.isFinite else {
            publishYesterdayMealIfChanged(nil)
            clearMealSuggestions()
            return
        }
        let key = mealSourceKey(at: now)
        guard force || key != mealShortcutRefreshKey else { return }
        mealShortcutRefreshKey = key
        let calendar = key.calendar
        guard !key.pending, key.sourceIsConsistent,
              let window = YesterdayMealShortcut.window(at: now, calendar: calendar),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else {
            publishYesterdayMealIfChanged(nil)
            clearMealSuggestions()
            return
        }
        let rows = TreatmentEntryAccessor(coreDataManager: coreDataManager).getTreatments(
            fromDate: window.start, toDate: window.end, on: coreDataManager.mainManagedObjectContext)
        let target = YesterdayMealShortcut.clockSeconds(now, calendar: calendar)
        let eligible = TherapyMetricsManager.eligibleTreatments(rows,
            policy: mealShortcutDefaults.dataFlowPolicy, insulinSource: nil, carbsSource: key.carbsSource,
            insulinEnabled: false, carbsEnabled: key.importsCarbs, cutover: key.cutover)
        // Fast absorption is not a repeat-meal shortcut. This only filters the suggestion;
        // it neither classifies hypo treatment nor changes the recorded meal or its COB.
        let candidates = eligible.filter {
            $0.treatmentType == .Carbs && !$0.isDeleted && !$0.hasChanges && $0.isConfirmedMeal &&
                $0.mealKind != .fast &&
                $0.effectiveCarbohydrateDurationMinutes > TreatmentMealKind.fast.durationMinutes &&
                $0.value.isFinite && $0.value > 0 && $0.value <= 500 &&
                calendar.isDate($0.date, inSameDayAs: yesterday) &&
                abs(YesterdayMealShortcut.clockSeconds($0.date, calendar: calendar) - target) <= 3600
        }.map {
            YesterdayMealShortcut(objectID: $0.objectID, originalMealUUID: $0.localTreatmentUUID,
                date: $0.date, grams: $0.value, kind: $0.mealKind, originalDurationMinutes: $0.effectiveCarbohydrateDurationMinutes)
        }
        var candidate = candidates.min { lhs, rhs in
            let left = abs(YesterdayMealShortcut.clockSeconds(lhs.date, calendar: calendar) - target)
            let right = abs(YesterdayMealShortcut.clockSeconds(rhs.date, calendar: calendar) - target)
            if left != right { return left < right }
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.objectID.uriRepresentation().absoluteString < rhs.objectID.uriRepresentation().absoluteString
        }
        // Only the winning row needs a lookup. Do not infer identity from similar grams.
        if var match = candidate, let uuid = match.originalMealUUID,
           let plan = try? metadataStore.metadata(for: uuid) {
            try? applyMealDetails(plan, to: &match)
            candidate = match
        }
        publishYesterdayMealIfChanged(candidate)
        // The ranked list is hidden while editing a repeated meal. Defer a cold
        // 90-day scan until the selection is cleared. Min mad loads its own list.
        if repeatedMeal != nil && suggestionCache == nil { return }
        refreshMealSuggestions(at: now, key: key, force: force)
    }

    /// Only read on opening Min mad. Use the actual committed portion, including
    /// today's meals, regardless of later changes to the favorite's standard.
    func recentLibraryMeals(now: Date = .now) -> [YesterdayMealShortcut] {
        guard now.timeIntervalSince1970.isFinite else { return [] }
        refreshYesterdayMeal(now: now)
        guard reminderMealUUID == nil, let key = mealShortcutRefreshKey,
              !key.pending, key.sourceIsConsistent,
              let start = key.calendar.date(byAdding: .day, value: -7, to: now),
              let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
              !coordinator.persistentStores.isEmpty else { return [] }
        // A newly saved row can still have a temporary ID in the child context.
        // Read only committed meal rows and keep their stable IDs for revalidation.
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(format: "date >= %@ AND date <= %@ AND treatmentType == %@ AND localTreatmentUUID != nil",
            start as NSDate, now as NSDate, NSNumber(value: TreatmentType.Carbs.rawValue))
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false),
                                   NSSortDescriptor(key: #keyPath(TreatmentEntry.localTreatmentUUID), ascending: true)]
        guard let rows = try? context.fetch(request) else { return [] }
        let eligible = TherapyMetricsManager.eligibleTreatments(rows,
            policy: mealShortcutDefaults.dataFlowPolicy, insulinSource: nil, carbsSource: key.carbsSource,
            insulinEnabled: false, carbsEnabled: key.importsCarbs, cutover: key.cutover)
        var recent = [YesterdayMealShortcut]()
        for row in eligible where row.isAppLocalTreatment {
            guard let meal = diaryShortcut(for: row, now: now, committedContext: context),
                  let name = MealPlanMetadata.displayName(meal.mealName) else { continue }
            // Two servings of the same dish can have different ingredients or
            // different weights. Collapse identical portions, not the whole dish.
            guard !recent.contains(where: {
                $0.mealName?.lowercased() == name.lowercased() && $0.favoriteID == meal.favoriteID &&
                    $0.kind == meal.kind && $0.grams == meal.grams && $0.food == meal.food &&
                    $0.proteinGrams == meal.proteinGrams && $0.fatGrams == meal.fatGrams &&
                    $0.category == meal.category && $0.originalDurationMinutes == meal.originalDurationMinutes
            }) else { continue }
            recent.append(meal)
            if recent.count == 6 { break }
        }
        return recent
    }

    @discardableResult func useRecentLibraryMeal(_ meal: YesterdayMealShortcut, now: Date = .now) -> Bool {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              now.timeIntervalSince1970.isFinite else { return false }
        guard recentLibraryMeals(now: now).contains(meal) else { return false }
        return applyRepeatMeal(meal)
    }

    private func publishYesterdayMealIfChanged(_ candidate: YesterdayMealShortcut?) {
        guard yesterdayMeal != candidate else { return }
        yesterdayMeal = candidate
    }

    @discardableResult func useFavoriteMeal(_ meal: PenFavoriteMeal) -> Bool {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil, meal.isValid else { return false }
        resetMealDetails()
        scannedFood = nil
        manualMealName = ""
        repeatedMeal = nil
        selectedFavorite = meal
        carbohydratesText = meal.gramsInput
        mealKind = meal.kind
        splitRequested = meal.prefersMealSplit
        favoriteSplitWasEdited = false
        return true
    }

    @discardableResult func useScannedFood(_ meal: PenFavoriteMeal, original: PenFavoriteMeal?) -> Bool {
        guard meal.food?.calculatedGrams != nil, original == nil || original?.id == meal.id,
              useFavoriteMeal(meal) else { return false }
        scannedFood = (meal, original, false)
        return true
    }

    @discardableResult func useLibraryPortion(_ meal: PenFavoriteMeal, original: PenFavoriteMeal?) -> Bool {
        guard meal.food?.calculatedGrams != nil, original == nil || original?.id == meal.id,
              useFavoriteMeal(meal) else { return false }
        scannedFood = (meal, original, true)
        return true
    }

    // Keep only the food fields a transfer may replace. Undo must never restore
    // an old glucose value, insulin suggestion, dose entry or logging operation.
    fileprivate struct MealSnapshot: Equatable {
        let revision: UInt
        let grams, name, protein, fat: String
        let category: MealDiaryCategory?
        let favorite: PenFavoriteMeal?
        let repeated: YesterdayMealShortcut?
        let original: PenFavoriteMeal?
        let libraryOnly: Bool?
        let kind: TreatmentMealKind
        let split, editedSplit: Bool
    }

    private var mealDraftRevision: UInt = 0
    private var mealSnapshot: MealSnapshot {
        MealSnapshot(revision: mealDraftRevision, grams: carbohydratesText, name: manualMealName, protein: proteinText, fat: fatText,
                     category: mealCategory, favorite: selectedFavorite, repeated: repeatedMeal,
                     original: scannedFood?.original, libraryOnly: scannedFood?.libraryOnly,
                     kind: mealKind, split: splitRequested, editedSplit: favoriteSplitWasEdited)
    }

    final class MealTransfer {
        enum Choice { case replace, add }
        fileprivate let before: MealSnapshot
        fileprivate let original: PenFavoriteMeal?
        fileprivate let photo: Bool
        fileprivate let history: (meal: YesterdayMealShortcut, isYesterday: Bool)?
        let incoming: PenFavoriteMeal
        let combined: PenFavoriteMeal?
        let additionIssue: String?
        var existingInput: String { before.grams }

        fileprivate init(before: MealSnapshot, original: PenFavoriteMeal?, photo: Bool, incoming: PenFavoriteMeal,
                         combined: PenFavoriteMeal?, additionIssue: String?,
                         history: (meal: YesterdayMealShortcut, isYesterday: Bool)? = nil) {
            self.before = before
            self.original = original
            self.photo = photo
            self.incoming = incoming
            self.combined = combined
            self.additionIssue = additionIssue
            self.history = history
        }
    }

    private var transferUndo: (before: MealSnapshot, after: MealSnapshot)?
    private var canTransferMeal: Bool {
        reminderMealUUID == nil && !isSaving && confirmationDraft == nil && !didLogFromReview
    }

    var hasMealDraft: Bool {
        !carbohydratesText.isEmpty || !manualMealName.isEmpty || selectedFavorite != nil || repeatedMeal != nil ||
            mealCategory != nil || !proteinText.isEmpty || !fatText.isEmpty
    }

    /// Preparing the choice leaves both the open review and Bolus untouched.
    func prepareMealTransfer(_ meal: PenFavoriteMeal, original: PenFavoriteMeal?, photo: Bool) -> MealTransfer? {
        guard canTransferMeal, meal.isValid, meal.food?.calculatedGrams != nil,
              original == nil || original?.id == meal.id else { return nil }
        var issue: String?
        let combined = hasMealDraft ? addingToDraft(meal, issue: &issue) : nil
        return MealTransfer(before: mealSnapshot, original: original, photo: photo, incoming: meal,
                            combined: combined, additionIssue: issue)
    }

    func prepareRepeatTransfer(_ meal: YesterdayMealShortcut, isYesterday: Bool) -> MealTransfer? {
        guard canTransferMeal, hasMealDraft else { return nil }
        let name = meal.mealName ?? "Tidligere måltid"
        let food = meal.food ?? FoodPortion(parts: [
            .init(name: name, basis: .init(carbs: meal.grams, amount: 1, unit: .portion), quantity: 1)
        ])
        let incoming = PenFavoriteMeal(name: name, grams: meal.grams, kind: meal.kind, food: food)
        guard incoming.isValid else { return nil }
        var issue: String?
        let combined = addingToDraft(incoming, issue: &issue)
        return MealTransfer(before: mealSnapshot, original: nil, photo: false, incoming: incoming,
                            combined: combined, additionIssue: issue, history: (meal, isYesterday))
    }

    private func addingToDraft(_ incoming: PenFavoriteMeal, issue: inout String?) -> PenFavoriteMeal? {
        guard let grams = parsedCarbs, grams > 0 else {
            issue = "Indtast et gyldigt antal gram i Bolus for at lægge til."
            return nil
        }
        let name = currentMealName ?? "Manuelt indtastet"
        let existing = editableMeal ?? PenFavoriteMeal(name: name, grams: grams, kind: mealKind)
        func contribution(_ food: FoodPortion?, selected: Double) -> Double {
            guard let food, food.calculatedGrams == selected, let raw = food.unroundedGrams else { return selected }
            return raw
        }
        let sum = contribution(existing.food, selected: grams) + contribution(incoming.food, selected: incoming.grams)
        guard sum <= 500 else {
            issue = "Summen overstiger 500 g kulhydrat."
            return nil
        }
        var base = existing
        if base.food == nil {
            // A typed carbohydrate amount is one serving, never a food weight.
            base.food = FoodPortion(parts: [.init(name: name, basis: .init(carbs: grams, amount: 1, unit: .portion),
                                                 quantity: 1)])
        }
        guard var review = FoodReview(editing: base, original: nil, calculatorGrams: grams) else {
            issue = FoodReview.PhotoAddIssue.invalid.rawValue
            return nil
        }
        // The value typed into Bolus is the chosen value even when an older
        // ingredient breakdown differs. Never add a partial scan under a full sum.
        if review.previousGrams != nil { review.useCorrection = true }
        let expectedCount = review.lines.count + (incoming.food?.parts.count ?? 0)
        if let failure = review.appendPhoto(incoming, onlyNew: true) {
            issue = failure.rawValue
            return nil
        }
        guard review.lines.count == expectedCount else {
            issue = FoodReview.PhotoAddIssue.duplicate.rawValue
            return nil
        }
        review.title = name + " + " + incoming.name
        guard var combined = review.reviewedMeal(forCalculator: true),
              combined.grams == FoodPortion.roundedGrams(sum) else {
            issue = "Kontrollér summen af ingredienserne, før du lægger til."
            return nil
        }
        combined.kind = mealKind
        combined.splitPreference = splitRequested
        return combined
    }

    @discardableResult func applyMealTransfer(_ transfer: MealTransfer, choice: MealTransfer.Choice, now: Date = .now) -> Bool {
        guard canTransferMeal, mealSnapshot == transfer.before else { return false }
        // The diary row could have changed while the choice was visible.
        if let history = transfer.history {
            if history.isYesterday {
                refreshYesterdayMeal(now: now, force: true)
                guard yesterdayMeal == history.meal else { return false }
            } else {
                guard recentLibraryMeals(now: now).contains(history.meal) else { return false }
            }
        }
        let offerInsulin = canLogFromReview
        let keepUndo = hasMealDraft
        switch choice {
        case .replace:
            if let history = transfer.history {
                guard applyRepeatMeal(history.meal) else { return false }
            } else if transfer.photo {
                guard useScannedFood(transfer.incoming, original: transfer.original) else { return false }
            } else {
                guard useLibraryPortion(transfer.incoming, original: transfer.original) else { return false }
            }
        case .add:
            // A combined dish has its own identity. Neither source favorite
            // should learn the other one's ingredients or serving size.
            guard let combined = transfer.combined else { return false }
            selectedFavorite = combined
            scannedFood = (combined, nil, true)
            repeatedMeal = nil
            manualMealName = ""
            carbohydratesText = combined.gramsInput
        }
        if offerInsulin { includeInsulin() }
        if keepUndo { transferUndo = (transfer.before, mealSnapshot) }
        return true
    }

    var canUndoMealTransfer: Bool {
        guard canTransferMeal, let transferUndo else { return false }
        return transferUndo.after == mealSnapshot
    }

    @discardableResult func undoMealTransfer() -> Bool {
        guard canUndoMealTransfer, let prior = transferUndo?.before else { return false }
        selectedFavorite = prior.favorite
        repeatedMeal = prior.repeated
        if let food = prior.favorite, let libraryOnly = prior.libraryOnly {
            scannedFood = (food, prior.original, libraryOnly)
        } else { scannedFood = nil }
        manualMealName = prior.name
        mealCategory = prior.category
        proteinText = prior.protein
        fatText = prior.fat
        mealKind = prior.kind
        splitRequested = prior.split
        favoriteSplitWasEdited = prior.editedSplit
        carbohydratesText = prior.grams
        return true
    }

    // Direct search builds a new dish. Recheck when accepting the result so
    // it cannot replace a manual total or another draft created in the interim.
    var canStartIngredientMeal: Bool {
        reminderMealUUID == nil && !isSaving && confirmationDraft == nil &&
            selectedFavorite == nil && repeatedMeal == nil && carbohydratesText.isEmpty &&
            manualMealName.isEmpty && mealCategory == nil && proteinText.isEmpty && fatText.isEmpty &&
            !isPlannedMeal && mealKind == .normal
    }

    func startIngredientMeal(_ meal: PenFavoriteMeal, original: PenFavoriteMeal?) -> Bool {
        guard canStartIngredientMeal else { return false }
        return useLibraryPortion(meal, original: original)
    }

    func ingredientReview() -> FoodReview? {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              let meal = editableMeal else { return nil }
        if repeatedMeal != nil {
            return FoodReview(editing: meal, original: nil, calculatorGrams: FoodLine.number(carbohydratesText))
        }
        return FoodReview(editing: meal, original: scannedFood == nil ? meal : scannedFood?.original,
                          calculatorGrams: FoodLine.number(carbohydratesText))
    }

    /// Replacing the ingredients changes the carb input, not the user's meal type or split choice.
    @discardableResult func updateIngredients(_ meal: PenFavoriteMeal, original: PenFavoriteMeal?) -> Bool {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              let previous = editableMeal, previous.food != nil, meal.isValid,
              let calculated = meal.food?.calculatedGrams, original == nil || original?.id == meal.id else { return false }
        if previous.food?.parts != meal.food?.parts {
            proteinText = ""
            fatText = ""
        }
        if var repeatDraft = repeatedMeal {
            // An edit to a copy must not teach the photo model or overwrite a favorite.
            if let original {
                // A copy explicitly saved during review has its own identity.
                repeatDraft.favoriteID = original.id
            } else if previous.name != meal.name || previous.food?.parts.map(\.name) != meal.food?.parts.map(\.name) {
                repeatDraft.favoriteID = nil
            }
            repeatDraft.mealName = meal.name
            repeatDraft.food = meal.food
            repeatDraft.food?.correctedGrams = abs(calculated - meal.grams) > 0.000001 ? meal.grams : nil
            repeatDraft.thumbnail = nil
            repeatedMeal = repeatDraft
            carbohydratesText = meal.gramsInput
            return true
        }
        var updated = meal
        updated.draftThumbnail = previous.draftThumbnail
        selectedFavorite = updated
        scannedFood = (updated, original, scannedFood?.libraryOnly ?? true)
        carbohydratesText = updated.gramsInput
        return true
    }

    /// Edits in the picker can rename or remove the selected favorite while its draft stays open.
    func favoritesDidChange(_ favorites: [PenFavoriteMeal]) {
        refreshYesterdayMeal(force: true)
        guard let selectedFavorite else { return }
        let current = favorites.first { $0.id == selectedFavorite.id }
        if let scannedFood, current == scannedFood.original { return }
        if var draft = scannedFood, draft.libraryOnly {
            // A star toggle or separate edit of the template must not replace
            // the ingredients currently being reviewed in the calculator.
            if let current, current.food == draft.original?.food {
                draft.original = current
                draft.reviewed.name = current.name
            } else {
                draft.original = nil
            }
            scannedFood = draft
            self.selectedFavorite = draft.reviewed
            return
        }
        scannedFood = nil
        if current?.food != selectedFavorite.food { resetMealDetails() }
        if current?.splitPreference != selectedFavorite.splitPreference { favoriteSplitWasEdited = false }
        self.selectedFavorite = current
    }

    /// Re-read before applying exactly what the user saw. A changed/deleted candidate updates
    /// the button but never substitutes a different meal during that same tap.
    @discardableResult func useYesterdayMeal(now: Date = .now) -> Bool {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              let displayed = yesterdayMeal else { return false }
        refreshYesterdayMeal(now: now, force: true)
        guard yesterdayMeal == displayed else { return false }
        return applyRepeatMeal(displayed)
    }

    @discardableResult func useSuggestedMeal(_ meal: YesterdayMealShortcut, now: Date = .now) -> Bool {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              selectedFavorite == nil, repeatedMeal == nil, carbohydratesText.isEmpty,
              suggestedMeals.contains(meal) else { return false }
        refreshYesterdayMeal(now: now, force: true)
        guard suggestedMeals.contains(meal),
              let row = TreatmentEntryAccessor(coreDataManager: coreDataManager).getTreatment(objectID: meal.objectID),
              diaryShortcut(for: row, now: now) == meal else {
            statusMessage = "Måltidet er ændret. Vælg igen."
            return false
        }
        return applyRepeatMeal(meal)
    }

    @discardableResult func useDiaryMeal(_ entry: TreatmentEntry, now: Date = .now) -> Bool {
        guard reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              selectedFavorite == nil, repeatedMeal == nil, carbohydratesText.isEmpty,
              now.timeIntervalSince1970.isFinite else { return false }
        refreshYesterdayMeal(now: now)
        guard let meal = diaryShortcut(for: entry, now: now) else { return false }
        return applyRepeatMeal(meal)
    }

    /// A cached Home choice need not still win the ranking. Validate that one
    /// committed portion, including its provenance and metadata, before mutation.
    func useHomeMeal(_ displayed: YesterdayMealShortcut, entry: TreatmentEntry, now: Date) -> Bool {
        guard storageGateState == .ready, reminderMealUUID == nil, !isSaving, confirmationDraft == nil,
              selectedFavorite == nil, repeatedMeal == nil, carbohydratesText.isEmpty, insulinToLogText.isEmpty,
              now.timeIntervalSince1970.isFinite, displayed.originalMealUUID?.isEmpty == false,
              entry.objectID == displayed.objectID else { return false }
        let key = mealSourceKey(at: now)
        guard !MealSuggestionRanking.suggestions(from: [displayed], at: now, calendar: key.calendar,
                                                 excluding: nil).isEmpty,
              diaryShortcut(for: entry, now: now, sourceKey: key) == displayed else { return false }
        return applyRepeatMeal(displayed)
    }

    private func diaryShortcut(for row: TreatmentEntry, now: Date,
                               sourceKey: MealShortcutRefreshKey? = nil,
                               committedContext: NSManagedObjectContext? = nil) -> YesterdayMealShortcut? {
        guard let key = sourceKey ?? mealShortcutRefreshKey, !key.pending, key.sourceIsConsistent,
              row.managedObjectContext === (committedContext ?? coreDataManager.mainManagedObjectContext),
              !row.objectID.isTemporaryID, !row.hasChanges, !row.isDeleted, !row.treatmentdeleted,
              row.treatmentType == .Carbs, row.isConfirmedMeal, row.date <= now,
              row.value.isFinite, row.value > 0, row.value <= 500, row.mealKind != .fast,
              row.effectiveCarbohydrateDurationMinutes > TreatmentMealKind.fast.durationMinutes,
              !TherapyMetricsManager.eligibleTreatments([row], policy: mealShortcutDefaults.dataFlowPolicy,
                insulinSource: nil, carbsSource: key.carbsSource, insulinEnabled: false,
                carbsEnabled: key.importsCarbs, cutover: key.cutover).isEmpty else { return nil }
        var shortcut = YesterdayMealShortcut(objectID: row.objectID, originalMealUUID: row.localTreatmentUUID,
            date: row.date, grams: row.value, kind: row.mealKind,
            originalDurationMinutes: row.effectiveCarbohydrateDurationMinutes)
        if let uuid = row.localTreatmentUUID {
            do {
                if let plan = try metadataStore.metadata(for: uuid) {
                    try applyMealDetails(plan, to: &shortcut)
                }
            } catch { return nil }
        }
        return shortcut
    }

    private func applyMealDetails(_ plan: MealPlanMetadata, to shortcut: inout YesterdayMealShortcut) throws {
        guard plan.mealUUID == shortcut.originalMealUUID else { return }
        shortcut.applyDetails(plan)
        shortcut.favoriteID = plan.favoriteID
        shortcut.thumbnail = metadataStore.thumbnail(for: plan.mealUUID)
        shortcut.mealName = plan.shortcutName(for: shortcut.grams, favorites: [])
        if shortcut.mealName == nil, plan.favoriteID != nil {
            shortcut.mealName = plan.resolvedName(in: try PenFavoriteMealStore(defaults: mealShortcutDefaults).meals())
        }
    }

    private func applyRepeatMeal(_ displayed: YesterdayMealShortcut) -> Bool {
        // The pre-choice shortcut used the current pizza settings for a slow meal.
        // A saved choice on this exact meal takes precedence; never reuse its dose.
        var repeatSplit = displayed.kind == .slow
        if repeatSplit, let uuid = displayed.originalMealUUID {
            do {
                if let saved = try metadataStore.metadata(for: uuid), saved.nameOnly != true {
                    repeatSplit = saved.pizzaReminderEligible ?? (saved.pizzaPercentageNow != nil)
                }
            } catch {
                statusMessage = "Måltidets tidligere valg kunne ikke læses."
                return false
            }
        }
        scannedFood = nil
        selectedFavorite = nil
        manualMealName = ""
        repeatedMeal = displayed
        mealCategory = displayed.category
        proteinText = displayed.proteinGrams.map(PenDoseDisplayFormatter.profileInput) ?? ""
        fatText = displayed.fatGrams.map(PenDoseDisplayFormatter.profileInput) ?? ""
        carbohydratesText = PenDoseDisplayFormatter.profileInput(displayed.grams)
        mealKind = displayed.kind
        splitRequested = repeatSplit
        favoriteSplitWasEdited = false
        return true
    }

    func stop() {
        isOpen = false
        calculatedDraftSignature = nil
        invalidateAutomaticInsulin()
        scenarioForecastRevision = nil
        scenarioPoints = nil
        scenarioSlowMeal = nil
        calculationGeneration &+= 1
        debounceTask?.cancel()
        debounceTask = nil
        isCalculating = false
        carbohydrateAdvice = nil
        carbohydrateAdviceContext = nil
        carbohydrateAdviceEvidence = nil
        pinnedCGM = nil
        glucoseChoice = .currentCGM
    }

    /// Reuse the UI clock to age inputs and refresh the time-dependent IOB, COB and profile.
    func refreshClock(now: Date = .now) {
        let crossedMinute = Int(currentTime.timeIntervalSince1970 / 60) !=
            Int(now.timeIntervalSince1970 / 60)
        let wasFresh = latestGlucoseDate.map {
            currentTime.timeIntervalSince($0) <= PenBolusCalculator.freshCGMSeconds
        } ?? false
        currentTime = now
        refreshPendingPizza(now: now)
        updateScenarioDraft(at: now)
        refreshYesterdayMeal(now: now)
        if isPlannedMeal && plannedDate <= now { expiredPlan = true }
        let isFresh = latestGlucoseDate.map {
            now.timeIntervalSince($0) <= PenBolusCalculator.freshCGMSeconds
        } ?? false
        let expired = !isCalculating && calculatedDraftSignature != nil &&
            calculation?.unavailableReason == nil && !reviewIsCurrent(at: now)
        if crossedMinute || expired || (wasFresh && !isFresh && glucoseChoice == .currentCGM) {
            scheduleCalculation()
        } else if needsCarbohydrateRefresh(at: now) {
            scheduleCalculation(debounce: false)
        }
    }

    /// The advice can expire between minute boundaries. Reuse the visible clock
    /// and the normal generation check so a new quantity always has fresh evidence.
    private func needsCarbohydrateRefresh(at now: Date) -> Bool {
        // A refresh also replaces automatic insulin. Keep the usual refresh
        // schedule while that field belongs to an active meal suggestion.
        guard isOpen, !isSaving, confirmationDraft == nil, !usesAutomaticMealDose,
              let previous = carbohydrateAdvice, let context = carbohydrateAdviceContext,
              glucoseChoice == .currentCGM, isReviewCurrent, localLoggingIsActive else { return false }
        let age = now.timeIntervalSince(min(context.snapshot.capturedAt, context.computedAt))
        if previous.status == .estimated,
           age + Self.clockInterval > CarbohydrateAdvice.maximumSnapshotAge {
            return true
        }
        let fresh = CarbohydrateAdvice.evaluate(context, at: now)
        return fresh.status == .estimated && fresh.grams != previous.grams
    }

    /// Opening skips the input debounce but still invalidates the copyable suggestion immediately.
    /// A slow older calculation may finish, but only the newest generation can publish it.
    func scheduleCalculation(debounce: Bool = true) {
        guard isOpen else { return }
        calculationGeneration &+= 1
        let generation = calculationGeneration
        calculatedDraftSignature = nil
        invalidateAutomaticInsulin(recalculating: true)
        isCalculating = true
        updateScenarioDraft(at: .now)
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard !Task.isCancelled else { return }
            await self?.calculateForGeneration(generation)
        }
    }

    func calculate() async {
        calculationGeneration &+= 1
        debounceTask?.cancel()
        calculatedDraftSignature = nil
        invalidateAutomaticInsulin(recalculating: true)
        isCalculating = true
        updateScenarioDraft(at: .now)
        await calculateForGeneration(calculationGeneration)
    }

    private func readDoseInput(at date: Date, allowMissingGlucose: Bool)
        async -> Result<PenDoseInputSnapshot, PenDoseUnavailableReason> {
        if let snapshotProvider { return await snapshotProvider(date, allowMissingGlucose) }
        return await TherapyMetricsManager.shared.penDoseSnapshot(at: date,
            allowMissingGlucose: allowMissingGlucose)
    }

    private func calculateForGeneration(_ generation: Int) async {
        guard generation == calculationGeneration else { return }
        let now = Date()
        let signature = draftSignature(at: now)
        let readingRevision = scenarioReadingRevision
        let forecastRevision = isOpen ? TherapyMetricsManager.shared.forecastInputChangeRevision : nil
        func stillCurrent() -> Bool {
            guard generation == calculationGeneration else { return false }
            guard signature == draftSignature(at: Date()) else {
                clearCalculation("Grundlaget er ændret. Beregn igen.", generation: generation)
                scheduleCalculation()
                return false
            }
            return true
        }
        refreshPendingPizza(now: now)
        storageGateState = logJournal.recoveryState(coreDataManager: coreDataManager)
        guard profile.isConfirmed else {
            clearCalculation(foodOnly ? nil : "Bekræft først doseringsprofilen i indstillingerne.", generation: generation)
            return
        }
        guard let newCarbs = newCarbsInput() else {
            clearCalculation("Indtast en gyldig mængde kulhydrat.", generation: generation)
            return
        }
        let inputResult = await readDoseInput(at: now, allowMissingGlucose: glucoseChoice != .currentCGM)
        guard stillCurrent() else { return }
        guard case .success(let snapshot) = inputResult else {
            if case .failure(let reason) = inputResult {
                if reason == .missingGlucose {
                    latestGlucoseSamples = []
                    latestGlucoseDate = nil
                    latestGlucoseValueMgdl = nil
                }
                clearCalculation(Self.unavailableText(reason), generation: generation)
            }
            return
        }
        latestGlucoseSamples = snapshot.glucose
        latestGlucoseDate = snapshot.glucose.last?.date
        latestGlucoseValueMgdl = snapshot.glucose.last?.glucoseMgdl
        if glucoseChoice == .confirmStaleCGM, let pinnedCGM,
           let latest = snapshot.glucose.last, latest.date > pinnedCGM.date,
           now.timeIntervalSince(latest.date) <= PenBolusCalculator.freshCGMSeconds,
           PenBolusCalculator.twentyMinuteChange(snapshot.glucose, at: latest.date) != nil {
            self.pinnedCGM = nil
            glucoseChoice = .currentCGM
            return
        }
        guard let glucose = await glucoseInput(snapshot: snapshot, now: now) else {
            clearCalculation("Indtast og vælg en gyldig blodsukkerværdi.", generation: generation)
            return
        }
        guard stillCurrent() else { return }
        let chosenProfile = profile
        let forecastSensitivity = forecastDefaults.glucoseForecastManualSensitivityMgdlPerUnit
        let forecastRatio = forecastDefaults.glucoseForecastManualCarbRatioGramsPerUnit
        let safety = glucoseChoice == .currentCGM
            ? PenBolusCalculator.safetyForecast(snapshot: snapshot, at: now,
                sensitivityMgdlPerUnit: forecastSensitivity,
                carbohydrateRatioGramsPerUnit: forecastRatio) : nil
        let result = PenBolusCalculator.calculate(snapshot: snapshot, profile: chosenProfile,
            glucose: glucose, newCarbs: newCarbs, safetyForecast: safety, at: now)
        guard stillCurrent() else { return }
        let pizza = effectivePizzaSettings
        let pizzaApplies = pizza.isEnabled && (parsedCarbs ?? 0) > 0
        let walking = hasOpenWalk
        let suggestionNow: Double? = walking ? nil : result.suggestedUnits.flatMap { suggestion in
            guard pizzaApplies else { return suggestion }
            return PenDoseStep.roundedProposal(suggestion * Double(pizza.percentageNow) / 100,
                step: chosenProfile.settings.penStepUnits, maximum: chosenProfile.settings.maximumSuggestionUnits)
        }
        let values = chosenProfile.values(at: now)
        calculation = result
        snapshotAtCalculation = snapshot
        reviewedSafetyForecast = safety
        calculatedAt = now
        calculatedDraftSignature = signature
        if let values {
            calculationDetails = PenDoseCalculationDetails(calculation: result, calculatedAt: now,
                glucoseMgdl: result.glucoseMgdl, glucoseMeasuredAt: result.glucoseMeasuredAt,
                iobUnits: snapshot.iobUnits,
                cobGrams: result.cobEvidence?.usedGrams ?? snapshot.cobGrams,
                curveCOBGrams: result.cobEvidence?.curveGrams ?? snapshot.cobGrams,
                estimatedCOBGrams: result.cobEvidence?.estimatedGrams,
                cobFallbackReason: result.cobEvidence?.fallbackReason,
                newCarbsGrams: reminderMealUUID == nil ? (parsedCarbs ?? 0) : 0,
                carbohydrateRatio: values.carbohydrateRatio, targetMmol: values.targetMmol,
                correctionMmolPerUnit: values.correctionMmolPerUnit,
                penStepUnits: chosenProfile.settings.penStepUnits,
                maximumUnits: chosenProfile.settings.maximumSuggestionUnits,
                pizzaPercentageNow: pizzaApplies ? pizza.percentageNow : nil,
                pizzaReminderMinutes: pizzaApplies ? pizza.reminderMinutes : nil,
                suggestedNowUnits: suggestionNow, walking: walking,
                forecastSensitivityMgdl: result.forecastMinimumMgdl != nil ? forecastSensitivity : nil,
                forecastCarbRatio: result.forecastMinimumMgdl != nil ? forecastRatio : nil)
        } else {
            calculationDetails = nil
        }
        // Watch also needs the same hold decision, without publishing or
        // recording a separate carbohydrate assessment for that surface.
        let context = CarbohydrateAdviceContext(snapshot: snapshot,
            forecast: safety ?? GlucoseForecastResult(points: [], referenceDate: nil, reason: .dataUnavailable),
            glucoseInput: glucose, sensitivityMgdlPerUnit: forecastSensitivity,
            carbohydrateRatioGramsPerUnit: forecastRatio, computedAt: now)
        let advice = CarbohydrateAdvice.evaluate(context, at: now)
        switch advice.status {
        case .estimated, .currentLow, .tooSoon, .aboveModelLimit, .recentCarbs:
            lowRiskConflict = true
        case .noRisk, .missingData, .manualGlucose:
            lowRiskConflict = false
        }
        if enablesCarbohydrateAdvice {
            carbohydrateAdviceContext = context
            scenarioForecastRevision = readingRevision == scenarioReadingRevision ? forecastRevision : nil
            carbohydrateAdvice = advice
            let rawID = "\(CarbohydrateAdvice.version)|\(now.timeIntervalSince1970)|\(snapshot.capturedAt.timeIntervalSince1970)|\(signature)|\(snapshot.sourceSignature)|\(snapshot.glucose.last?.date.timeIntervalSince1970 ?? 0)|\(snapshot.treatmentRevision)|\(advice.status.rawValue)"
            let identity = SHA256.hash(data: Data(rawID.utf8)).map { String(format: "%02x", $0) }.joined()
            let evidence = CarbohydrateAdviceEvidence(recordID: identity, event: .assessed,
                recordedAt: now, referenceDate: snapshot.glucose.last?.date,
                engineVersion: GlucoseForecastEngine.engineVersion,
                sourceSignature: snapshot.sourceSignature, treatmentRevision: snapshot.treatmentRevision,
                glucoseMgdl: snapshot.glucose.last?.glucoseMgdl,
                predictedMinimumMgdl: advice.forecastMinimumMgdl,
                predictedMinimumDate: advice.forecastMinimumDate,
                estimatedGrams: advice.grams.map(Double.init), status: advice.status.rawValue,
                sensitivityMgdlPerUnit: forecastSensitivity,
                carbohydrateRatioGramsPerUnit: forecastRatio,
                fastAbsorptionMinutes: TreatmentMealKind.fast.durationMinutes,
                targetMgdl: LowSoonAlertPolicy.predictedLimitMgdl,
                forecastPoints: (safety?.points ?? []).map { .init(date: $0.date, glucoseMgdl: $0.glucoseMgdl) },
                observedGlucose: snapshot.glucose.map { .init(date: $0.date, glucoseMgdl: $0.glucoseMgdl) })
            carbohydrateAdviceEvidence = evidence
            carbohydrateAdviceJournal.enqueue(evidence)
        }
        statusMessage = result.unavailableReason.map(Self.unavailableText) ??
            (insulinEntry == .expiredCopy ? "Det kopierede forslag er udløbet. Gennemgå den nye beregning." : nil)
        isCalculating = false
        refreshAutomaticInsulin()
        updateScenarioDraft(at: .now)
    }

    /// Glucose commits have no treatment revision. A calculation already in flight
    /// must not republish a chart based on the reading that was just replaced.
    func scenarioReadingsDidChange() {
        guard isOpen else { return }
        scenarioForecastRevision = nil
        scenarioReadingRevision &+= 1
        scheduleCalculation()
    }

    /// Reuse the chart's full freshness checks without requesting a display ML prediction.
    private func validatedScenarioContext(at now: Date) -> CarbohydrateAdviceContext? {
        let therapy = TherapyMetricsManager.shared
        guard isOpen, !isSaving, storageGateState == .ready, confirmationDraft == nil,
              glucoseChoice == .currentCGM,
              let context = carbohydrateAdviceContext, context.forecast.reason == nil,
              let sensor = context.snapshot.glucose.last?.sensorID, !sensor.isEmpty,
              context.forecast.referenceSensorID == sensor,
              let reference = context.forecast.referenceDate,
              (0...GlucoseForecastEngine.maximumGlucoseAge).contains(now.timeIntervalSince(reference)),
              scenarioForecastRevision == therapy.forecastInputChangeRevision,
              context.snapshot.treatmentRevision == therapy.treatmentChangeRevision,
              !therapy.hasUncommittedForecastInputChanges, localLoggingIsActive,
              !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.insulin),
              !HealthKitTherapyImportManager.shared.localInputIsIncomplete(.carbohydrates),
              context.snapshot.sourceSignature == GlucoseForecastDataAdapter.presentationInputSignature(
                horizonMinutes: 120, defaults: forecastDefaults)
        else { return nil }

        return context
    }

    /// The screen reuses the already computed two-hour safety curve as its unmodified baseline.
    var scenarioForecast: PenDoseScenarioForecast? {
        let now = max(Date(), currentTime)
        guard let context = validatedScenarioContext(at: now),
              let reference = context.forecast.referenceDate else { return nil }
        let ml = GlucoseForecastMLManager.scenarioReference(baseline: context.forecast,
            snapshot: context.snapshot, sensitivity: context.sensitivityMgdlPerUnit,
            ratio: context.carbohydrateRatioGramsPerUnit, at: now, defaults: forecastDefaults)
        let remainingPercent: Int? = scenarioSlowMeal.flatMap { meal in
            guard let end = context.forecast.points.last?.date, end >= meal.date,
                  let duration = meal.carbohydrateDurationMinutes else { return nil }
            let remaining = TherapyCalculations.carbsRemaining(grams: 100,
                minutes: end.timeIntervalSince(meal.date) / 60, duration: duration)
            let percent = Int(remaining.rounded())
            return percent > 0 ? percent : nil
        }
        let measuredChange = reminderMealUUID != nil && scenarioSlowMeal != nil
            ? PenBolusCalculator.twentyMinuteChange(context.snapshot.glucose, at: reference) : nil
        return PenDoseScenarioForecast(baseline: context.forecast, scenarioPoints: scenarioPoints,
            scenarioUnavailable: scenarioUnavailable, mlReference: ml,
            slowMealPercentBeyondChart: remainingPercent, reminderGlucoseChangeMgdl: measuredChange)
    }

    /// Only detached, unsaved quantities from the visible fields enter this overlay.
    private func updateScenarioDraft(at date: Date) {
        scenarioPoints = nil
        scenarioUnavailable = false
        scenarioSlowMeal = nil
        guard isOpen, glucoseChoice == .currentCGM, let context = carbohydrateAdviceContext,
              context.forecast.reason == nil, let sensitivity = context.sensitivityMgdlPerUnit,
              let ratio = context.carbohydrateRatioGramsPerUnit else { return }
        guard let grams = parsedCarbs, let units = parsedUnits, units >= 0,
              units <= profile.settings.maximumSuggestionUnits, unitsAreOnPenStep(units),
              !isPlannedMeal || (grams > 0 && plannedDate > date && plannedDate.timeIntervalSince(date) <= 3600)
        else { scenarioUnavailable = true; return }
        // During meal-dose autofill the temporary blank is not an intentional zero.
        guard !(isCalculating && usesAutomaticMealDose && insulinToLogText.isEmpty) else { return }
        var proposed: [TherapyTreatment] = []
        if units > 0 {
            proposed.append(TherapyTreatment(date: date, amount: units, isIOB: true))
        }
        // parsedCarbs already excludes food registered before a pizza reminder.
        if let reminderMealUUID {
            // The reminder meal is already part of the baseline. Match its persisted identity
            // only for display. Other meals in the same window cannot stand in for it.
            let matches = context.snapshot.treatments.filter { $0.stableIdentity == "local:\(reminderMealUUID)" }
            if matches.count == 1, let meal = matches.first, !meal.isIOB,
               !meal.isDeletedCurrentRevision, let reference = context.forecast.referenceDate,
               meal.date <= reference, (meal.knownAt ?? meal.date) <= reference,
               meal.carbohydrateDurationMinutes != nil {
                scenarioSlowMeal = meal
            }
        } else if grams > 0 {
            let meal = TherapyTreatment(date: isPlannedMeal ? plannedDate : date, amount: grams,
                isIOB: false, carbohydrateDurationMinutes: mealKind.durationMinutes)
            proposed.append(meal)
            if mealKind == .slow { scenarioSlowMeal = meal }
        }
        guard !proposed.isEmpty else { return }
        scenarioPoints = GlucoseForecastEngine.scenarioPoints(base: context.forecast, proposed: proposed,
            sensitivityMgdlPerUnit: sensitivity, carbohydrateRatioGramsPerUnit: ratio,
            settings: context.snapshot.therapySettings)
        scenarioUnavailable = scenarioPoints == nil
        if scenarioUnavailable && reminderMealUUID == nil { scenarioSlowMeal = nil }
    }

    var currentCarbohydrateAdvice: CarbohydrateAdviceResult? {
        carbohydrateAdviceForDisplay(at: max(currentTime, Date()))
    }

    // The existing view clock redraws this state. Never silently replace a stored
    // assessment with a different gram amount from aging the same inputs.
    func carbohydrateAdviceForDisplay(at now: Date) -> CarbohydrateAdviceResult? {
        guard isReviewCurrent, enablesCarbohydrateAdvice, localLoggingIsActive,
              let context = carbohydrateAdviceContext, let previous = carbohydrateAdvice else { return nil }
        let fresh = CarbohydrateAdvice.evaluate(context, at: now)
        // Expiring a hidden, uneventful review should not make a warning card appear.
        if previous.status == .noRisk, fresh.status == .missingData,
           now.timeIntervalSince(context.snapshot.capturedAt) > CarbohydrateAdvice.maximumSnapshotAge {
            return nil
        }
        if fresh.status != .estimated { return fresh }
        guard previous.status == .estimated, fresh.grams == previous.grams else { return nil }
        return previous
    }

    func carbohydrateAdviceEditorRequest(at now: Date = .now) -> CarbohydrateAdviceEditorRequest? {
        guard !prioritizesLowHelp, !isSaving, confirmationDraft == nil, isReviewCurrent, localLoggingIsActive,
              storageGateState == .ready,
              let context = carbohydrateAdviceContext, let previous = carbohydrateAdvice,
              let evidence = carbohydrateAdviceEvidence else { return nil }
        let fresh = CarbohydrateAdvice.evaluate(context, at: now)
        guard fresh.status == .estimated, let grams = fresh.grams,
              fresh.grams == previous.grams else {
            scheduleCalculation(debounce: false)
            return nil
        }
        // Keep a manually entered dose, never freeze an automatically populated
        // proposal as a taken dose when opening the rescue editor.
        invalidateAutomaticInsulin()
        insulinEntry = .manual
        return CarbohydrateAdviceEditorRequest(grams: Double(grams), evidence: evidence)
    }

    /// A user edit owns the field until an explicit selection of the current suggestion.
    func copySuggestion(displayedUnits: Double, generation: Int, replacing text: String) {
        guard generation == calculationGeneration, displayedUnits == suggestedUnits,
              text == insulinToLogText, canCopySuggestion else { return }
        copySuggestion()
    }

    func copySuggestion() {
        guard canCopySuggestion, let units = suggestedUnits else { return }
        if insulinEntry == .expiredCopy { statusMessage = nil }
        insulinEntry = allowsMealAutofill ? .selectedMeal(units) : .copied(calculationGeneration)
        setAutomaticInsulin(PenDoseDisplayFormatter.insulinInput(units))
        updateScenarioDraft(at: .now)
    }

    private func setAutomaticInsulin(_ text: String) {
        isUpdatingAutomaticInsulin = true
        insulinToLogText = text
        isUpdatingAutomaticInsulin = false
    }

    private func invalidateAutomaticInsulin(recalculating: Bool = false) {
        guard !hasManualInsulinEntry, !isSaving, confirmationDraft == nil else { return }
        if case .copied = insulinEntry { insulinEntry = .expiredCopy }
        if case .selectedMeal = insulinEntry, !recalculating { insulinEntry = .expiredCopy }
        guard !insulinToLogText.isEmpty else { return }
        setAutomaticInsulin("")
    }

    private func refreshAutomaticInsulin() {
        guard automaticallyFillMealDose || offerMealDose, !isSaving, confirmationDraft == nil else { return }
        // A meal can commit while the asynchronous dose calculation is in flight.
        refreshPendingPizza(now: .now)
        guard automaticallyFillMealDose else { return }
        // An explicit choice survives a refresh only if exactly the same checked
        // amount is still offered. Never substitute another amount or a blank zero.
        if case .selectedMeal(let chosen) = insulinEntry {
            guard allowsMealAutofill, canPrefillInsulin, let current = suggestedUnits else {
                invalidateAutomaticInsulin()
                return
            }
            guard chosen == current else {
                invalidateAutomaticInsulin()
                statusMessage = "Forslaget er ændret fra \(PenDoseDisplayFormatter.insulinInput(chosen)) E til \(PenDoseDisplayFormatter.insulinInput(current)) E. Vælg igen."
                return
            }
        } else if insulinEntry != .automatic { return }
        guard usesAutomaticMealDose, canPrefillInsulin, let units = suggestedUnits,
              units.isFinite, units >= 0 else {
            setAutomaticInsulin("")
            return
        }
        setAutomaticInsulin(PenDoseDisplayFormatter.insulinInput(units))
    }

    /// Freeze the same validated input that the calculator used, before the save changes
    /// its revision. A planned meal is not evidence that food was actually eaten.
    private func penObservation(for draft: PenDoseLogDraft, reviewCurrent: Bool) -> PenDoseObservation.Capture? {
        guard enablesCarbohydrateAdvice, draft.insulinUnits > 0 else { return nil }
        let details = reviewCurrent ? calculationDetails : nil
        let context = validatedScenarioContext(at: max(currentTime, draft.loggedAt))
        let status: PenDoseObservation.Status
        if draft.plannedDate != nil { status = .plannedMeal }
        else if glucoseChoice == .manual { status = .manualGlucose }
        else if glucoseChoice == .confirmStaleCGM { status = .stale }
        else if !reviewCurrent { status = isCalculating || calculation != nil ? .stale : .unavailable }
        else if lowRiskConflict || rescueHold || hasOpenWalk { status = .blocked }
        else {
            switch calculation?.safety {
            case .blockedCurrentLow, .blockedForecastLow, .eatFirst, .eatFirstForecastUnchecked:
                status = .blocked
            case .checked:
                if context == nil { status = .stale }
                else if let nowUnits = details?.suggestedNowUnits, nowUnits > 0 {
                    status = abs(nowUnits - draft.insulinUnits) < 1e-8 ? .matched : .differentDose
                } else { status = .noSuggestion }
            default:
                status = carbohydrateAdviceContext?.forecast.reason == .staleGlucose ? .stale : .unavailable
            }
        }
        let reviewedUnits = status == .matched || status == .differentDose ? details?.suggestedNowUnits : nil
        return .init(draft: draft, status: status, suggestedNowUnits: reviewedUnits,
                     iobUnits: details?.iobUnits, cobUsedGrams: details?.cobGrams, context: context)
    }

    /// Capture the actual quantities once. Return true for a separate manual
    /// confirmation. An expired proposal cannot enter the manual path.
    @discardableResult func requestLog() -> Bool {
        guard !isSaving, confirmationDraft == nil else { return false }
        if !hasManualInsulinEntry, !insulinToLogText.isEmpty, !canPrefillInsulin {
            rejectExpiredSuggestion()
            return false
        }
        guard logValidationMessage == nil, let units = parsedUnits, let carbs = parsedCarbs else { return false }
        freezeLog(units: units, carbs: carbs)
        return requiresLogConfirmation
    }

    private func freezeLog(units: Double, carbs: Double) {
        let operation = logOperation ?? PenDoseLogOperation()
        logOperation = operation
        updateCartridgeAllocationBeforeLog(total: units)
        let newScannedFavorite = scannedFood.map { !$0.libraryOnly && $0.original == nil } ?? false
        let rememberSplit = mealKind == .slow && (favoriteSplitWasEdited || newScannedFavorite)
        let diary = MealDiaryDetails(food: selectedFavorite?.food ?? repeatedMeal?.food,
            proteinGrams: MealDiaryDetails.nutrient(proteinText), fatGrams: MealDiaryDetails.nutrient(fatText),
            category: mealCategory)
        let draft = PenDoseLogDraft(loggedAt: Date(), insulinUnits: units,
            carbohydrateGrams: reminderMealUUID == nil ? carbs : 0,
            mealKind: mealKind, plannedDate: isPlannedMeal ? plannedDate : nil,
            operation: operation, pizzaSettings: effectivePizzaSettings,
            favoriteID: reminderMealUUID == nil && carbs > 0 ? currentFavoriteID : nil,
            favoriteSplitPreference: rememberSplit ? splitRequested : nil,
            mealName: reminderMealUUID == nil && carbs > 0 ? currentMealName : nil,
            diary: reminderMealUUID == nil && carbs > 0 ? diary : nil)
        let reviewCurrent = isReviewCurrent
        pendingPenObservation = penObservation(for: draft, reviewCurrent: reviewCurrent)
        frozenInsulinText = insulinToLogText
        frozenSuggestionGeneration = !hasManualInsulinEntry && units > 0 ? calculationGeneration : nil
        confirmationDraft = draft
        requiresLogConfirmation = units > 0 && !canPrefillInsulin
    }

    @Published private(set) var requiresLogConfirmation = false

    func cancelLogConfirmation() {
        guard !isSaving else { return }
        pendingPenObservation = nil
        frozenInsulinText = nil
        frozenSuggestionGeneration = nil
        confirmationDraft = nil
        requiresLogConfirmation = false
        if cartridgeAllocation == nil { logOperation = nil }
        if case .copied(let original) = insulinEntry, original != calculationGeneration || !canPrefillInsulin {
            invalidateAutomaticInsulin()
        }
        refreshAutomaticInsulin()
    }

    private func rejectExpiredSuggestion() {
        cancelLogConfirmation()
        invalidateAutomaticInsulin()
        statusMessage = "Grundlaget har ændret sig. Gennemgå beregningen igen."
        scheduleCalculation(debounce: false)
    }

    /// Never change frozen quantities. Only save a copied/automatic amount if
    /// it still belongs to the reviewed calculation. A typed dose stays manual.
    func confirmLog(at now: Date = Date()) async -> Bool {
        guard !isSaving, confirmationDraft != nil else { return false }
        if let generation = frozenSuggestionGeneration {
            guard generation == calculationGeneration, canPrefillInsulin,
                  reviewIsCurrent(at: now), let original = snapshotAtCalculation else {
                rejectExpiredSuggestion()
                return false
            }
            // A writer may have committed before its notification reaches the
            // visible sheet. Compare stable inputs only. IOB/COB decay with
            // elapsed seconds and must never replace a frozen quantity.
            isSaving = true
            let latest = await readDoseInput(at: now, allowMissingGlucose: false)
            isSaving = false
            guard !Task.isCancelled, case .success(let fresh) = latest,
                  Self.reviewInputsMatch(original, fresh, allowElapsedTime: true) else {
                rejectExpiredSuggestion()
                return false
            }
        }
        return commitFrozenDraft(at: max(now, Date()))
    }

    private func commitFrozenDraft(at now: Date) -> Bool {
        guard !isSaving, let draft = confirmationDraft else { return false }
        // A confirmation left open for a long time cannot establish when insulin was taken.
        // Keep the user's fields, but require a new explicit Log action with a new timestamp.
        if !(0...300).contains(now.timeIntervalSince(draft.loggedAt)) {
            statusMessage = "Bekræftelsen er udløbet. Tryk Log igen med det aktuelle tidspunkt."
            cancelLogConfirmation()
            return false
        }
        guard insulinToLogText == frozenInsulinText else {
            cancelLogConfirmation()
            statusMessage = "Insulinfeltet har ændret sig. Kontrollér registreringen igen."
            return false
        }
        if let frozenSuggestionGeneration,
           frozenSuggestionGeneration != calculationGeneration || !canPrefillInsulin ||
            !reviewIsCurrent(at: now) || draft.insulinUnits != parsedUnits {
            rejectExpiredSuggestion()
            return false
        }
        if draft.insulinUnits > 0 && !requiresLogConfirmation && !canPrefillInsulin {
            cancelLogConfirmation()
            statusMessage = "Grundlaget har ændret sig. Bekræft den registrerede mængde igen."
            return false
        }
        guard storageGateState == .ready,
              logJournal.recoveryState(coreDataManager: coreDataManager) == .ready,
              localLoggingIsActive,
              draft.insulinUnits >= 0,
              draft.insulinUnits == 0 || (profile.settings.isValid &&
                draft.insulinUnits <= profile.settings.maximumSuggestionUnits),
              unitsAreOnPenStep(draft.insulinUnits),
              (0...500).contains(draft.carbohydrateGrams),
              draft.insulinUnits > 0 || draft.carbohydrateGrams > 0 else {
            statusMessage = "Registreringen kan ikke gemmes med de aktuelle indstillinger."
            cancelLogConfirmation()
            return false
        }
        if let date = draft.plannedDate,
           date <= now || date > now.addingTimeInterval(60 * 60) {
            expiredPlan = true
            statusMessage = "Tidspunktet er passeret. Vælg, om du spiser nu eller et nyt tidspunkt."
            cancelLogConfirmation()
            return false
        }
        isSaving = true
        let result = PenDoseTreatmentLogger.log(coreDataManager: coreDataManager,
            insulinUnits: draft.insulinUnits, carbohydrateGrams: draft.carbohydrateGrams,
            mealKind: draft.mealKind, plannedDate: draft.plannedDate,
            operation: draft.operation, now: draft.loggedAt, reminderClock: now, journal: logJournal,
            penSettings: profile.settings,
            pizzaSettings: draft.pizzaSettings, favoriteID: draft.favoriteID, mealName: draft.mealName,
            diary: draft.diary, metadataStore: metadataStore,
            onReminderIssue: { [weak self] message in
                Task { @MainActor in
                    self?.postSaveReminderWarning = message
                    self?.statusMessage = "Registreret – påmindelsen kunne ikke oprettes"
                    MealReminderIssueCenter.report(message)
                }
            }, phoneConfirmedAt: requiresLogConfirmation ? now : nil)
        // The logger is synchronous. Unlock before rolling back a recoverable
        // failure so cancelLogConfirmation can release the frozen operation.
        isSaving = false
        switch result {
        case .success(let receipt):
            lastRegistrationReceipt = draft.receiptText
            if receipt.insertedBolus, let capture = pendingPenObservation,
               capture.draft.operation == draft.operation {
                penObservationLog.observeCommittedPenDose(capture, committedAt: Date())
            }
            var foodWarning: String?
            if let photo = scannedFood?.reviewed.draftThumbnail,
               let uuid = receipt.confirmedMealUUID, uuid == draft.operation.mealUUID,
               draft.favoriteID == scannedFood?.reviewed.id, draft.plannedDate == nil {
                do { try metadataStore.saveThumbnail(photo, for: uuid) }
                catch { foodWarning = "Måltidet er registreret. Fotoet kunne ikke gemmes." }
            }
            let favoriteStore = PenFavoriteMealStore(defaults: mealShortcutDefaults)
            let splitSource = scannedFood?.libraryOnly == true ? scannedFood?.original : selectedFavorite
            do {
                if let scan = scannedFood, !scan.libraryOnly, draft.favoriteID == scan.reviewed.id,
                   receipt.confirmedMealUUID == draft.operation.mealUUID {
                    try favoriteStore.rememberFood(scan.reviewed, original: scan.original,
                        loggedGrams: draft.carbohydrateGrams, loggedKind: draft.mealKind,
                        splitPreference: draft.favoriteSplitPreference)
                } else if let preference = draft.favoriteSplitPreference, let splitSource,
                          draft.favoriteID == splitSource.id, splitSource.kind == .slow,
                          try favoriteStore.meals().first(where: { $0.id == splitSource.id }) == splitSource {
                    var updated = splitSource
                    updated.splitPreference = preference
                    try favoriteStore.save(updated)
                }
            } catch {
                foodWarning = "Måltidet er registreret, men favoritten kunne ikke opdateres i Min mad."
            }
            scannedFood = nil
            pendingPenObservation = nil
            frozenInsulinText = nil
            frozenSuggestionGeneration = nil
            confirmationDraft = nil
            requiresLogConfirmation = false
            logOperation = nil
            cartridgeAllocation = nil
            cartridgeBaselineID = nil
            insulinEntry = .automatic
            setAutomaticInsulin("")
            selectedFavorite = nil
            repeatedMeal = nil
            manualMealName = ""
            resetMealDetails()
            splitRequested = false
            favoriteSplitWasEdited = false
            carbohydratesText = ""
            postSaveReminderWarning = [receipt.reminderWarning, cartridgeSaveWarning, foodWarning].compactMap { $0 }.joined(separator: "\n")
            if postSaveReminderWarning?.isEmpty == true { postSaveReminderWarning = nil }
            statusMessage = postSaveReminderWarning == nil
                ? "Behandlingen er registreret." : "Registreret – kontrollér den viste besked"
            if let foodWarning { statusMessage = foodWarning }
            cartridgeSaveWarning = nil
            return true
        case .failure(.invalidInput):
            statusMessage = "Registreringen er ikke gyldig. Kontrollér mængder og spisetid."
            cancelLogConfirmation()
            return false
        case .failure(.metadataFailed):
            statusMessage = "Måltidsplanen kunne ikke sikres. Ingen behandling er registreret."
            cancelLogConfirmation()
            return false
        case .failure(.storageFailed):
            storageGateState = .awaitingRestart
            clearCalculation("Lagring kunne ikke bekræftes. Kontrollér behandlingshistorikken. Denne beregner kan ikke logge igen, før du åbner den på ny.")
            return false
        }
    }

    /// Compatibility entry point for existing callers; the new screen calls requestLog first.
    func logReviewedTreatment() async -> Bool {
        guard confirmationDraft == nil, !requestLog() else { return false }
        return await confirmLog()
    }

    func selectCurrentCGM() {
        pinnedCGM = nil
        glucoseChoice = .currentCGM
    }

    func selectDisplayedCGMWithoutTrend() {
        guard let latest = latestGlucoseSamples.last,
              let sensorID = latest.sensorID, !sensorID.isEmpty,
              latest.glucoseMgdl.isFinite, (20...600).contains(latest.glucoseMgdl) else { return }
        pinnedCGM = (latest.glucoseMgdl, latest.date, sensorID)
        glucoseChoice = .confirmStaleCGM
    }

    func selectManual() {
        if manualGlucoseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            manualGlucoseDate = Date()
        }
        glucoseChoice = .manual
    }

    func selectNewManualMeasurement() {
        guard !isSaving, confirmationDraft == nil else { return }
        selectedManualRecord = nil
        manualGlucoseText = ""
        manualGlucoseDate = Date()
        glucoseChoice = .manual
    }

    func shiftPlannedMeal(byMinutes minutes: Int) {
        guard reminderMealUUID == nil else { return }
        let base = isPlannedMeal ? plannedDate : Date()
        let proposed = base.addingTimeInterval(Double(minutes) * 60)
        let now = Date()
        if proposed <= now { isPlannedMeal = false; expiredPlan = false }
        else if proposed <= now.addingTimeInterval(60 * 60) {
            plannedDate = proposed
            isPlannedMeal = true
            expiredPlan = false
        }
    }

    func resolveExpiredPlanEatNow() {
        isPlannedMeal = false
        expiredPlan = false
        statusMessage = nil
    }

    func resolveExpiredPlanNewTime() {
        plannedDate = Date().addingTimeInterval(15 * 60)
        isPlannedMeal = true
        expiredPlan = false
        statusMessage = nil
    }

    func acknowledgePreviouslyFoundTreatment() {
        guard storageGateState.canAcknowledge else { return }
        storageGateState = logJournal.acknowledge(storageGateState, marker: originalMarker,
                                                   coreDataManager: coreDataManager)
        statusMessage = storageGateState == .ready ? "Kontrol bekræftet." : storageGateState.message
    }

    private var parsedCarbs: Double? {
        guard reminderMealUUID == nil else { return 0 }
        let text = carbohydratesText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if text.isEmpty { return 0 }
        guard let value = Double(text), value.isFinite, (0...500).contains(value) else { return nil }
        return value
    }
    private var parsedUnits: Double? {
        let text = insulinToLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? 0 : PenDoseStep.number(text)
    }
    private func unitsAreOnPenStep(_ units: Double) -> Bool {
        units == 0 || PenDoseStep.isValid(units, step: profile.settings.penStepUnits)
    }
    private func newCarbsInput() -> PenDoseNewCarbs? {
        guard let grams = parsedCarbs else { return nil }
        return reminderMealUUID == nil
            ? .unrecorded(grams: grams) : .alreadyRecorded
    }
    private func draftSignature(at now: Date) -> String {
        let profile = profileProvider()
        let period = WatchPenPhoneService.activePeriod(profile, at: now)
        let pizza = effectivePizzaSettings
        let forecastInputSignature = GlucoseForecastDataAdapter.presentationInputSignature(
            horizonMinutes: 120, defaults: forecastDefaults)
        return [carbohydratesText, mealKind.rawValue, String(isPlannedMeal),
         String(plannedDate.timeIntervalSince1970), glucoseChoice.rawValue,
         manualGlucoseText, String(manualGlucoseDate.timeIntervalSince1970),
         String(scenarioReadingRevision), period,
         reminderMealUUID ?? "", String(describing: profile.settings),
         String(profile.isConfirmed), String(profile.confirmedAt?.timeIntervalSince1970 ?? 0),
         String(pizza.isEnabled),
         String(pizza.percentageNow), String(pizza.reminderMinutes),
         String(describing: UserDefaults.standard.dataFlowPolicy),
         String(TherapyMetricsManager.shared.treatmentChangeRevision),
         String(TherapyMetricsManager.shared.forecastInputChangeRevision),
         String(TherapyMetricsManager.shared.hasUncommittedForecastInputChanges),
         String(hasOpenWalk), forecastInputSignature].joined(separator: "|")
    }
    private func glucoseInput(snapshot: PenDoseInputSnapshot, now: Date) async -> PenDoseGlucoseInput? {
        switch glucoseChoice {
        case .currentCGM: return .currentCGM
        case .confirmStaleCGM:
            guard let pinnedCGM else { return nil }
            return .confirmedStale(valueMgdl: pinnedCGM.value,
                measuredAt: pinnedCGM.date, sensorID: pinnedCGM.sensorID)
        case .manual:
            guard let validated = manualInput(at: now) else { return nil }
            let mgdl = validated.valueMgdl
            if let existing = selectedManualRecord,
               existing.valueMgdl == mgdl, existing.measuredAt == manualGlucoseDate {
                return .manual(valueMgdl: existing.valueMgdl, measuredAt: existing.measuredAt)
            }
            guard let record = try? await glucoseStore.save(valueMgdl: mgdl,
                measuredAt: manualGlucoseDate, now: now) else { return nil }
            selectedManualRecord = record
            return .manual(valueMgdl: record.valueMgdl, measuredAt: record.measuredAt)
        }
    }
    private func clearCalculation(_ message: String?, generation: Int? = nil) {
        if let generation, generation != calculationGeneration { return }
        calculation = nil
        calculationDetails = nil
        carbohydrateAdvice = nil
        carbohydrateAdviceContext = nil
        carbohydrateAdviceEvidence = nil
        snapshotAtCalculation = nil
        lowRiskConflict = false
        reviewedSafetyForecast = nil
        calculatedDraftSignature = nil
        statusMessage = message
        isCalculating = false
        invalidateAutomaticInsulin()
    }
    private static func safetyIdentity(_ state: PenDoseSafetyState?) -> String {
        switch state {
        case .checked: return "checked"
        case .eatFirst: return "eatFirst"
        case .blockedCurrentLow: return "blockedCurrentLow"
        case .blockedForecastLow: return "blockedForecastLow"
        case .forecastUnchecked: return "forecastUnchecked"
        case .eatFirstForecastUnchecked: return "eatFirstForecastUnchecked"
        case nil: return "missing"
        }
    }
    static func reviewInputsMatch(_ old: PenDoseInputSnapshot,
                                  _ fresh: PenDoseInputSnapshot, allowElapsedTime: Bool = false) -> Bool {
        // Live review compares the original instant. At Log, the glucose window
        // moves and the same treatments have decayed. Compare all remaining
        // readings so a correction/backfill cannot slip past an unchanged latest value.
        let cutoff = fresh.capturedAt.addingTimeInterval(-GlucoseForecastGlucoseSelection.fetchWindow)
        if allowElapsedTime {
            guard old.glucose.last == fresh.glucose.last,
                  old.glucose.drop(while: { $0.date < cutoff }).elementsEqual(fresh.glucose) else { return false }
        } else {
            guard old.glucose == fresh.glucose, old.iobUnits == fresh.iobUnits,
                  old.cobGrams == fresh.cobGrams else { return false }
        }
        guard old.treatmentRevision == fresh.treatmentRevision,
              old.sourceSignature == fresh.sourceSignature,
              old.historicalGlucose == fresh.historicalGlucose,
              old.historicalGlucoseIssue == fresh.historicalGlucoseIssue,
              old.therapySettings == fresh.therapySettings,
              old.treatments.count == fresh.treatments.count else { return false }
        return zip(old.treatments, fresh.treatments).allSatisfy { left, right in
            left.date == right.date && left.amount == right.amount &&
                left.isIOB == right.isIOB &&
                left.isRescueCarbohydrate == right.isRescueCarbohydrate &&
                left.carbohydrateDurationMinutes == right.carbohydrateDurationMinutes &&
                left.knownAt == right.knownAt &&
                left.createdAt == right.createdAt &&
                left.modifiedAt == right.modifiedAt &&
                left.isAppLocal == right.isAppLocal &&
                left.isDeletedCurrentRevision == right.isDeletedCurrentRevision &&
                left.stableIdentity == right.stableIdentity
        }
    }
    static func unavailableText(_ reason: PenDoseUnavailableReason) -> String {
        switch reason {
        case .unconfirmedProfile: return "Bekræft først doseringsprofilen."
        case .invalidProfile: return "Doseringsprofilen indeholder ugyldige tal."
        case .incompleteTherapySources:
            return "Kan ikke beregne: gennemfør først skiftet til lokal behandlingslogning, så både insulin og kulhydrater har én sikker kilde."
        case .uncommittedTreatments, .treatmentReadFailed,
             .treatmentChangedDuringRead, .invalidTreatment:
            return "Kan ikke beregne: insulin- eller kulhydratgrundlaget er ufuldstændigt."
        case .glucoseReadFailed: return "CGM-data kunne ikke læses. Prøv igen."
        case .invalidGlucose, .missingGlucose: return "Kan ikke beregne: ingen gyldig blodsukkerværdi."
        case .glucoseNeedsConfirmation: return "Målingen er over 15 minutter gammel. Bekræft den eller indtast en manuel værdi."
        case .missingTwentyMinuteTrend: return "Kan ikke beregne: der mangler sammenhængende 20-minutters glukosehistorik."
        case .invalidCarbohydrates: return "Indtast en gyldig kulhydratmængde."
        case .invalidCalculation: return "Kan ikke beregne med de aktuelle oplysninger."
        }
    }

    /// The Watch asks this same view model to calculate without opening a phone screen.
    /// Keep its safety wording and all displayed values tied to the completed calculation.
    static func safetyMessage(_ safety: PenDoseSafetyState) -> String {
        switch safety {
        case .checked: return "Prognose for allerede registrerede behandlinger er beregnet."
        case .eatFirst: return "Spis først. Blodsukkeret er under 3,9 mmol/L."
        case .blockedCurrentLow: return "Intet insulinforslag. Blodsukkeret er under 3,0 mmol/L."
        case .blockedForecastLow: return "Intet insulinforslag. Prognosen går under 3,0 mmol/L."
        case .forecastUnchecked: return "Prognosetjek mangler. Forslaget er ikke prognosekontrolleret."
        case .eatFirstForecastUnchecked: return "Spis først. Prognosetjekket kunne ikke gennemføres."
        }
    }

    func watchResponse(requestID: UUID, profileSignature: String,
                       dataSignature: String) -> WatchPenCalculationResponse {
        let details = calculationDetails
        let available = calculation?.isAvailable == true && details != nil && canPrefillInsulin
        let differences = details?.profileDifferences(mgdl: glucoseUnitIsMgdl)
        var safety = calculation?.safety
        // Watch renders "checked" in green. Never imply clearance for a held
        // proposal, but retain low-glucose warnings from the baseline.
        if !available, case .checked? = safety { safety = nil }
        let safetyRaw: String?
        switch safety {
        case .checked: safetyRaw = "checked"
        case .eatFirst: safetyRaw = "eatFirst"
        case .blockedCurrentLow: safetyRaw = "blockedCurrentLow"
        case .blockedForecastLow: safetyRaw = "blockedForecastLow"
        case .forecastUnchecked: safetyRaw = "forecastUnchecked"
        case .eatFirstForecastUnchecked: safetyRaw = "eatFirstForecastUnchecked"
        case nil: safetyRaw = nil
        }
        let measuredAt = details?.glucoseMeasuredAt
        let trend = measuredAt.flatMap {
            PenBolusCalculator.twentyMinuteChange(latestGlucoseSamples, at: $0)
        }
        return WatchPenCalculationResponse(requestID: requestID,
            calculatedAt: calculatedAt ?? Date(),
            suggestedUnits: available ? details?.suggestedNowUnits : nil,
            glucoseMgdl: details?.glucoseMgdl ?? latestGlucoseValueMgdl,
            glucoseMeasuredAt: measuredAt ?? latestGlucoseDate,
            glucoseTrendMgdl: trend,
            iobUnits: details?.iobUnits ?? 0,
            cobGrams: details?.cobGrams ?? 0,
            safetyRaw: safetyRaw,
            safetyReason: suggestionHoldMessage ?? safety.map(Self.safetyMessage),
            unavailableReason: available ? nil :
                (suggestionHoldMessage ?? statusMessage ??
                    calculation?.unavailableReason.map(Self.unavailableText) ??
                    "Kan ikke beregne med de aktuelle oplysninger."),
            pizzaNowUnits: available && details?.pizzaPercentageNow != nil
                ? details?.suggestedNowUnits : nil,
            pizzaReminderMinutes: available ? details?.pizzaReminderMinutes : nil,
            profileSignature: profileSignature, dataSignature: dataSignature,
            limitReached: calculation?.limitReached, trendMinutes: calculation?.trendMinutes,
            profileMismatch: differences?.ratio != nil || differences?.correction != nil,
            pizzaPercentageNow: available ? details?.pizzaPercentageNow : nil)
    }
}

/// Never a dose supplied by an intent. Only the authenticated, freshly rechecked
/// review in the phone process can create an insulin-only log draft.
@MainActor struct LivePenReview {
    let units: Double
    let measuredAt: Date
    let glucoseMgdl: Double
    let sensorID: String
    let signature: String
    let calculatedAt: Date
    let model: PenDoseCalculatorViewModel
    fileprivate let outcome: GlucoseForecastSafetyOutcome

    func stillPredictsHigh(limitMgdl: Double, at now: Date) -> Bool {
        guard model.isReviewCurrent, model.calculationDetails?.calculatedAt == calculatedAt,
              model.liveSignature(at: now) == signature else { return false }
        return HighSoonAdvisoryPolicy.prediction(from: outcome, expectedReferenceDate: measuredAt,
            expectedSensorID: sensorID, expectedGlucoseMgdl: glucoseMgdl,
            highLimitMgdl: limitMgdl, at: now) != nil
    }

    func logTaken() async -> Bool {
        await model.logLiveReview(self)
    }
}

@MainActor enum LivePenCalculation {
    static func review(coreDataManager: CoreDataManager) async -> LivePenReview? {
        await review(model: PenDoseCalculatorViewModel(coreDataManager: coreDataManager))
    }

    static func review(model: PenDoseCalculatorViewModel) async -> LivePenReview? {
        guard let before = model.liveSignature(at: .now) else { return nil }
        await model.calculate()
        return model.liveReview(matching: before, at: .now)
    }
}

fileprivate extension PenDoseCalculatorViewModel {
    /// Include the active schedule slot. The saved profile itself need not change
    /// when a different target or ratio takes effect between display and tap.
    func liveSignature(at now: Date) -> String? {
        let therapy = TherapyMetricsManager.shared
        let importer = HealthKitTherapyImportManager.shared
        guard !prioritizesLowHelp, !Task.isCancelled, !isOpen, !isSaving, confirmationDraft == nil,
              logOperation == nil, cartridgeAllocation == nil,
              glucoseChoice == .currentCGM, carbohydratesText.isEmpty, insulinToLogText.isEmpty,
              !isPlannedMeal, !splitRequested, reminderMealUUID == nil,
              PlannedMealReminder.pendingOpenUUID == nil, PizzaSplitReminder.pendingOpenUUID == nil,
              localLoggingIsActive, !therapy.hasUncommittedForecastInputChanges,
              !importer.localInputIsIncomplete(.insulin), !importer.localInputIsIncomplete(.carbohydrates),
              storageGateState == .ready, logJournal.recoveryState(coreDataManager: coreDataManager) == .ready,
              let values = profile.values(at: now) else { return nil }
        do {
            guard try MealPlanReminderCoordinator.pendingPizzaUntil(coreDataManager: coreDataManager,
                store: metadataStore, now: now) == nil else { return nil }
        } catch { return nil }
        let source = WatchPenPhoneService.dataSignature(coreDataManager: coreDataManager)
        let fields = [source, WatchPenPhoneService.profileSignature(profile),
                      String(values.carbohydrateRatio), String(values.targetMmol),
                      String(metadataStore.revision), String(cartridgeMonitor.isEnabled),
                      cartridgeMonitor.snapshot.baselineID?.uuidString ?? ""]
        return SHA256.hash(data: Data(fields.joined(separator: "|").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func liveReview(matching signature: String, at now: Date) -> LivePenReview? {
        guard canPrefillInsulin, let calculation,
              !calculation.trendWasIntentionallyZero,
              let units = suggestedUnits, units.isFinite, units > 0, units == calculation.suggestedUnits,
              unitsAreOnPenStep(units), units <= profile.settings.maximumSuggestionUnits,
              let calculatedAt, (0...30).contains(now.timeIntervalSince(calculatedAt)),
              let input = snapshotAtCalculation, (0...30).contains(now.timeIntervalSince(input.capturedAt)),
              input.treatmentRevision == TherapyMetricsManager.shared.treatmentChangeRevision,
              input.sourceSignature == GlucoseForecastDataAdapter.presentationInputSignature(
                horizonMinutes: 120, defaults: forecastDefaults),
              let latest = input.glucose.last, let sensor = latest.sensorID, !sensor.isEmpty,
              calculation.glucoseMeasuredAt == latest.date, calculation.glucoseSensorID == sensor,
              calculation.glucoseMgdl == latest.glucoseMgdl,
              let trend = PenBolusCalculator.twentyMinuteChange(input.glucose, at: latest.date), trend >= 0,
              let slope = GlucoseForecastDataAdapter.rawSlope15(input.glucose), slope >= 0,
              let forecast = reviewedSafetyForecast,
              let minimum = calculation.forecastMinimumMgdl, minimum >= LowSoonAlertPolicy.currentMinimumMgdl,
              liveSignature(at: now) == signature else { return nil }
        // Check the whole next half-hour from the actual tap, including interpolated
        // endpoints. Reuse the same 120-minute curve, without triggering ML or alerts.
        let context = HighSoonAdvisoryContext(capturedAt: input.capturedAt,
            treatmentRevision: input.treatmentRevision,
            forecastInputChangeRevision: TherapyMetricsManager.shared.forecastInputChangeRevision,
            sourceSignature: input.sourceSignature, profile: profile, safetyForecast: forecast,
            calculation: calculation)
        let outcome = GlucoseForecastSafetyOutcome(result: forecast, referenceGlucoseMgdl: latest.glucoseMgdl,
            activeInsulinUnits: input.iobUnits, slope15MgdlPerMinute: slope, highAdvisory: context)
        guard let window = LowSoonAlertPolicy.validatedPrediction(from: outcome,
            expectedReferenceDate: latest.date, expectedSensorID: sensor,
            expectedGlucoseMgdl: latest.glucoseMgdl, at: now),
            window.minimumMgdl >= LowSoonAlertPolicy.predictedLimitMgdl else { return nil }
        guard !cartridgeMonitor.isEnabled || (cartridgeMonitor.snapshot.remainingUnits?.isFinite == true &&
              !cartridgeNeedsReplacement(for: units)) else { return nil }
        return LivePenReview(units: units, measuredAt: latest.date, glucoseMgdl: latest.glucoseMgdl,
            sensorID: sensor, signature: signature, calculatedAt: calculatedAt, model: self, outcome: outcome)
    }

    func logLiveReview(_ review: LivePenReview) async -> Bool {
        guard let current = liveReview(matching: review.signature, at: .now),
              current.calculatedAt == review.calculatedAt, current.measuredAt == review.measuredAt,
              current.glucoseMgdl == review.glucoseMgdl, current.sensorID == review.sensorID,
              current.units == review.units else { return false }
        // Consume before creating an operation or suspending, even if persistence fails.
        reviewedSafetyForecast = nil
        defer { calculatedDraftSignature = nil }
        insulinEntry = .copied(calculationGeneration)
        setAutomaticInsulin(String(current.units))
        guard !requestLog(), let draft = confirmationDraft, draft.insulinUnits == current.units,
              draft.carbohydrateGrams == 0, draft.plannedDate == nil else { return false }
        return await confirmLog()
    }
}

struct PenDoseLogReceipt {
    let insertedBolus: Bool
    let confirmedMealUUID: String?
    let reminderWarning: String?
}

enum PenDoseLogError: Error { case invalidInput, storageFailed, metadataFailed }

/// Stable IDs for one reviewed Log action, retained across an uncertain save result.
struct PenDoseLogOperation: Codable, Equatable {
    let bolusUUID: String
    let mealUUID: String
    init(bolusUUID: String = UUID().uuidString, mealUUID: String = UUID().uuidString) {
        self.bolusUUID = bolusUUID
        self.mealUUID = mealUUID
    }
}

/// Values bound to a journal identity before any treatment is written. An uncertain attempt
/// cannot later reuse its UUIDs for another amount, meal kind or treatment time.
struct PenDoseLogIntent: Codable, Equatable {
    let insulinUnits: Double
    let carbohydrateGrams: Double
    let mealKindRaw: String?
    let insulinDate: Date?
    let mealDate: Date?
    // Older journals have no discriminator. Their insulin UUID always denotes a bolus.
    let isBasal: Bool?

    init(insulinUnits: Double, carbohydrateGrams: Double, mealKind: TreatmentMealKind?,
         insulinDate: Date?, mealDate: Date?, isBasal: Bool = false) {
        self.isBasal = isBasal ? true : nil
        self.insulinUnits = insulinUnits
        self.carbohydrateGrams = carbohydrateGrams
        self.mealKindRaw = carbohydrateGrams > 0 ? mealKind?.rawValue : nil
        self.insulinDate = insulinUnits > 0 ? insulinDate : nil
        self.mealDate = carbohydrateGrams > 0 ? mealDate : nil
    }
}

/// A protected write-ahead gate. A failed parent save may leave child objects in memory;
/// reopening the calculator in the same process must never create a second dose.
@MainActor final class PenDoseLogJournal {
    private struct PersistedTreatment {
        let localTreatmentUUID: String?
        let treatmentType: TreatmentType
        let treatmentdeleted: Bool
        let value: Double
    }
    enum RecoveryState: Equatable {
        case ready
        case awaitingRestart
        case foundPriorEntry
        case noLocalEntryHealthUncertain
        case partialOrUnreadable
        case uncertainMutationAfterRestart
        case noLocalBasalEntry

        var canAcknowledge: Bool {
            self == .foundPriorEntry || self == .noLocalEntryHealthUncertain ||
                self == .uncertainMutationAfterRestart || self == .noLocalBasalEntry
        }

        var acknowledgementTitle: String {
            self == .noLocalBasalEntry ? "Jeg har kontrolleret Historik" : "Jeg har kontrolleret xDrip og Sundhed"
        }

        var message: String {
            switch self {
            case .ready: return ""
            case .awaitingRestart:
                return "En tidligere lagring er usikker. Luk og genåbn appen, og kontrollér behandlingshistorikken før ny logning."
            case .foundPriorEntry:
                return "En tidligere registrering blev fundet. Kontrollér den i behandlingshistorikken før ny logning."
            case .noLocalBasalEntry:
                return "Ingen lokal basalregistrering blev fundet. Kontrollér Historik før ny registrering."
            case .noLocalEntryHealthUncertain:
                return "Ingen lokal registrering blev fundet, men Sundhed kan have modtaget en kopi. Kontrollér både xDrip og Sundhed før ny logning."
            case .partialOrUnreadable:
                return "Tidligere lagring kan ikke afstemmes sikkert. Kontrollér Historik, før du registrerer igen."
            case .uncertainMutationAfterRestart:
                return "En ændring af insulin eller kulhydrater kunne ikke bekræftes. Kontrollér behandlingshistorikken og eventuelt Sundhed før ny registrering."
            }
        }
    }
    private struct Pending: Codable {
        let operation: PenDoseLogOperation
        let expectsBolus: Bool
        let expectsMeal: Bool
        let processToken: String
        let intent: PenDoseLogIntent?
    }
    private struct PendingMutation: Codable {
        let objectURI: String
        let processToken: String
    }
    private struct MutationSnapshot: Equatable {
        let date: Date
        let value: Double
        let type: TreatmentType
        let deleted: Bool
        let localUUID: String?
        let createdAt: Date?
        let modifiedAt: Date?
        let mealKind: String?
        let mealDuration: Double?
        let mealState: String?
        let healthSyncVersion: Int?
        let note: String?
        let enteredBy: String?
        let nightscoutEventType: String?

        init(_ entry: TreatmentEntry) {
            date = entry.date
            value = entry.value
            type = entry.treatmentType
            deleted = entry.treatmentdeleted
            localUUID = entry.localTreatmentUUID
            createdAt = entry.createdAt
            modifiedAt = entry.modifiedAt
            mealKind = entry.mealKindRaw
            mealDuration = entry.carbohydrateDurationMinutes?.doubleValue
            mealState = entry.plannedMealStateRaw
            healthSyncVersion = entry.healthKitSyncVersion?.intValue
            note = entry.notes
            enteredBy = entry.enteredBy
            nightscoutEventType = entry.nightscoutEventType
        }
    }
    static let shared = PenDoseLogJournal()
    private static let currentProcessToken = UUID().uuidString
    private let fileManager: FileManager
    private let fileURL: URL
    private let mutationFileURL: URL
    private let processToken: String

    init(directory: URL? = nil, fileManager: FileManager = .default,
         processToken: String? = nil) {
        self.fileManager = fileManager
        self.processToken = processToken ?? Self.currentProcessToken
        let root = directory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.fileURL = root.appendingPathComponent("PenDose", isDirectory: true)
            .appendingPathComponent("pending-log.json")
        self.mutationFileURL = root.appendingPathComponent("PenDose", isDirectory: true)
            .appendingPathComponent("pending-mutation.json")
    }

    func begin(_ operation: PenDoseLogOperation, expectsBolus: Bool, expectsMeal: Bool,
               intent: PenDoseLogIntent? = nil) -> Bool {
        guard !fileManager.fileExists(atPath: mutationFileURL.path) else { return false }
        if fileManager.fileExists(atPath: fileURL.path) {
            guard let pending = try? readPending() else { return false }
            return pending.operation == operation && pending.expectsBolus == expectsBolus &&
                pending.expectsMeal == expectsMeal && pending.intent == intent &&
                pending.processToken == processToken
        }
        let pending = Pending(operation: operation, expectsBolus: expectsBolus,
                              expectsMeal: expectsMeal, processToken: processToken, intent: intent)
        do {
            let folder = fileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: folder.path)
            try JSONEncoder().encode(pending).write(to: fileURL, options: .atomic)
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: fileURL.path)
            let handle = try FileHandle(forWritingTo: fileURL)
            handle.synchronizeFile()
            try handle.close()
            return true
        } catch {
            try? fileManager.removeItem(at: fileURL)
            return false
        }
    }

    /// Write before changing an existing dose. A failed parent save can otherwise be committed
    /// by an unrelated later save after the editor has reported failure.
    func beginMutation(_ entry: TreatmentEntry) -> Bool {
        if entry.objectID.isTemporaryID {
            guard let context = entry.managedObjectContext else { return false }
            do { try context.obtainPermanentIDs(for: [entry]) }
            catch { return false }
        }
        guard !entry.objectID.isTemporaryID,
              !fileManager.fileExists(atPath: fileURL.path),
              !fileManager.fileExists(atPath: mutationFileURL.path) else { return false }
        let pending = PendingMutation(objectURI: entry.objectID.uriRepresentation().absoluteString,
                                      processToken: processToken)
        do {
            let folder = mutationFileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: folder.path)
            try JSONEncoder().encode(pending).write(to: mutationFileURL, options: .atomic)
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: mutationFileURL.path)
            let handle = try FileHandle(forWritingTo: mutationFileURL)
            handle.synchronizeFile()
            try handle.close()
            return true
        } catch {
            try? fileManager.removeItem(at: mutationFileURL)
            return false
        }
    }

    /// Check the persistent store in a fresh context; a child-context save alone is not proof.
    func completeMutationVerified(coreDataManager: CoreDataManager,
                                  entry: TreatmentEntry) -> Bool {
        guard let pending = try? JSONDecoder().decode(PendingMutation.self,
                from: Data(contentsOf: mutationFileURL)),
              pending.processToken == processToken,
              pending.objectURI == entry.objectID.uriRepresentation().absoluteString,
              let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
              let url = URL(string: pending.objectURI),
              let objectID = coordinator.managedObjectID(forURIRepresentation: url) else { return false }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var persisted: MutationSnapshot?
        context.performAndWait {
            if let stored = try? context.existingObject(with: objectID) as? TreatmentEntry {
                persisted = MutationSnapshot(stored)
            }
        }
        guard persisted == MutationSnapshot(entry) else { return false }
        do { try fileManager.removeItem(at: mutationFileURL); return true }
        catch { return false }
    }

    @discardableResult
    func complete() -> Bool {
        for url in [fileURL, mutationFileURL] where fileManager.fileExists(atPath: url.path) {
            do { try fileManager.removeItem(at: url) }
            catch { return false }
        }
        return true
    }

    /// The Home hint may only use an idle journal. Leave reconciliation to the editor.
    var hasPendingLog: Bool {
        fileManager.fileExists(atPath: mutationFileURL.path) || fileManager.fileExists(atPath: fileURL.path)
    }

    /// Two editors may present the same warning. An acknowledgement belongs
    /// only to the operation shown when that editor opened.
    fileprivate enum RecoveryMarker: Equatable {
        case insertion(String, PenDoseLogOperation)
        case mutation(String, String)
    }

    fileprivate var recoveryMarker: RecoveryMarker? {
        if fileManager.fileExists(atPath: mutationFileURL.path) {
            guard !fileManager.fileExists(atPath: fileURL.path),
                  let pending = try? JSONDecoder().decode(PendingMutation.self,
                      from: Data(contentsOf: mutationFileURL)) else { return nil }
            return .mutation(pending.processToken, pending.objectURI)
        }
        guard fileManager.fileExists(atPath: fileURL.path), let pending = try? readPending() else { return nil }
        return .insertion(pending.processToken, pending.operation)
    }

    fileprivate func acknowledge(_ displayed: RecoveryState, marker: RecoveryMarker?,
                                 coreDataManager: CoreDataManager) -> RecoveryState {
        let current = recoveryState(coreDataManager: coreDataManager)
        guard current == displayed else { return current }
        guard let marker, marker == recoveryMarker, complete() else { return .partialOrUnreadable }
        return .ready
    }

    func recoveryState(coreDataManager: CoreDataManager) -> RecoveryState {
        if fileManager.fileExists(atPath: mutationFileURL.path) {
            guard let pending = try? JSONDecoder().decode(PendingMutation.self,
                    from: Data(contentsOf: mutationFileURL)) else { return .partialOrUnreadable }
            return pending.processToken == processToken ? .awaitingRestart : .uncertainMutationAfterRestart
        }
        guard fileManager.fileExists(atPath: fileURL.path) else { return .ready }
        guard let pending = try? readPending() else { return .partialOrUnreadable }
        if pending.processToken == processToken { return .awaitingRestart }
        let found = persistedEntries(coreDataManager: coreDataManager, operation: pending.operation)
        guard let found else { return .partialOrUnreadable }
        let basal = pending.intent?.isBasal == true
        let expectedInsulin = pending.expectsBolus || basal
        let insulinCount = found.filter {
            $0.localTreatmentUUID == pending.operation.bolusUUID &&
                $0.treatmentType == (basal ? .BasalInjection : .Insulin) && !$0.treatmentdeleted
        }.count
        let mealCount = found.filter {
            $0.localTreatmentUUID == pending.operation.mealUUID &&
                $0.treatmentType == .Carbs && !$0.treatmentdeleted
        }.count
        let count = insulinCount + mealCount
        let expected = (expectedInsulin ? 1 : 0) + (pending.expectsMeal ? 1 : 0)
        if found.isEmpty {
            if basal { return .noLocalBasalEntry }
            // A Health write may have seen a child-context save before the parent failed.
            // A missing local row is not proof that no Health sample was delivered.
            return .noLocalEntryHealthUncertain
        }
        return found.count == expected && count == expected &&
            insulinCount == (expectedInsulin ? 1 : 0) &&
            mealCount == (pending.expectsMeal ? 1 : 0) ? .foundPriorEntry : .partialOrUnreadable
    }

    /// A successful context save is not enough: inspect the persistent store in a fresh
    /// context before removing the write-ahead marker or reporting a completed treatment.
    func completeVerified(coreDataManager: CoreDataManager, operation: PenDoseLogOperation,
                          insulinUnits: Double, carbohydrateGrams: Double) -> Bool {
        guard let pending = try? readPending(), pending.operation == operation,
              pending.processToken == processToken,
              let found = persistedEntries(coreDataManager: coreDataManager, operation: operation) else {
            return false
        }
        let insulinType: TreatmentType = pending.intent?.isBasal == true ? .BasalInjection : .Insulin
        let bolus = found.filter { $0.localTreatmentUUID == operation.bolusUUID }
        let meal = found.filter { $0.localTreatmentUUID == operation.mealUUID }
        guard bolus.count == (insulinUnits > 0 ? 1 : 0),
              meal.count == (carbohydrateGrams > 0 ? 1 : 0),
              found.count == bolus.count + meal.count,
              bolus.allSatisfy({ $0.treatmentType == insulinType && !$0.treatmentdeleted && $0.value == insulinUnits }),
              meal.allSatisfy({ $0.treatmentType == .Carbs && !$0.treatmentdeleted && $0.value == carbohydrateGrams }) else {
            return false
        }
        return complete()
    }

    private func persistedEntries(coreDataManager: CoreDataManager,
                                  operation: PenDoseLogOperation) -> [PersistedTreatment]? {
        guard let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator,
              !coordinator.persistentStores.isEmpty else { return nil }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var found: [PersistedTreatment]?
        context.performAndWait {
            let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
            request.predicate = NSPredicate(format: "localTreatmentUUID IN %@",
                [operation.bolusUUID, operation.mealUUID])
            found = try? context.fetch(request).map {
                PersistedTreatment(localTreatmentUUID: $0.localTreatmentUUID,
                    treatmentType: $0.treatmentType, treatmentdeleted: $0.treatmentdeleted,
                    value: $0.value)
            }
        }
        return found
    }

    private func readPending() throws -> Pending {
        try JSONDecoder().decode(Pending.self, from: Data(contentsOf: fileURL))
    }
}

/// Writes only the locally reviewed entries. The existing treatment pipeline observes the
/// durable Core Data save; this code does not initiate any upload or direct HealthKit call.
@MainActor enum PenDoseTreatmentLogger {
    static func log(coreDataManager: CoreDataManager, insulinUnits: Double,
                    carbohydrateGrams: Double, mealKind: TreatmentMealKind,
                    plannedDate: Date?, operation: PenDoseLogOperation = .init(),
                    now: Date = .now, knownAt: Date? = nil,
                    reminderClock: Date? = nil,
                    journal: PenDoseLogJournal? = nil,
                    penSettings: PenDoseProfile.Settings? = nil,
                    frozenPenStepUnits: Double? = nil,
                    frozenMaximumUnits: Double? = nil,
                    enteredBy: String = ConstantsHomeView.applicationName,
                    manualWithoutCurrentSuggestion: Bool = false,
                    pizzaSettings: PizzaSplitSettings = .load(), favoriteID: UUID? = nil,
                    mealName: String? = nil, diary: MealDiaryDetails? = nil,
                    metadataStore: MealPlanMetadataStore? = nil,
                    onReminderIssue: ((String) -> Void)? = nil,
                    saveOverride: (() -> Bool)? = nil,
                    existingTreatmentFetch: TreatmentEntryAccessor.LocalIdentityFetch? = nil,
                    allowsMealQuietStart: Bool = true,
                    phoneConfirmedAt: Date? = nil,
                    considerMealQuiet: ((String, String, Date, Date, Bool) -> Void)? = nil)
        -> Result<PenDoseLogReceipt, PenDoseLogError> {
        let journal = journal ?? .shared
        let metadataStore = metadataStore ?? .shared
        // Delayed Watch delivery keeps its event date but cannot claim that the phone
        // knew the treatment before it arrived. Existing phone callers keep their time.
        let knownAt = knownAt ?? now
        guard knownAt.timeIntervalSince1970.isFinite else { return .failure(.invalidInput) }
        let settings = penSettings ?? PenDoseProfile.load().settings
        let step = frozenPenStepUnits ?? settings.penStepUnits
        let maximum = frozenMaximumUnits ?? settings.maximumSuggestionUnits
        let insulinIsValid: Bool
        if insulinUnits == 0 {
            // Food has no pen dose; it remains loggable when pen settings are unavailable.
            insulinIsValid = true
        } else {
            let penSettingsValid = (frozenPenStepUnits != nil && frozenMaximumUnits != nil)
                ? PenDoseStep.validBounds(step: step, maximum: maximum)
                : settings.isValid
            if penSettingsValid, insulinUnits.isFinite,
               (0...maximum).contains(insulinUnits) {
                insulinIsValid = PenDoseStep.isValid(insulinUnits, step: step)
            } else {
                insulinIsValid = false
            }
        }
        guard insulinUnits.isFinite, carbohydrateGrams.isFinite,
              insulinIsValid,
              (0...500).contains(carbohydrateGrams),
              insulinUnits > 0 || carbohydrateGrams > 0 else { return .failure(.invalidInput) }
        if let plannedDate {
            guard carbohydrateGrams > 0, plannedDate > now,
                  plannedDate <= now.addingTimeInterval(60 * 60) else { return .failure(.invalidInput) }
        }
        if carbohydrateGrams > 0 {
            let metadata = MealPlanMetadata(mealUUID: operation.mealUUID,
                bolusUUID: insulinUnits > 0 ? operation.bolusUUID : nil,
                loggedAt: now, plannedAt: plannedDate,
                grams: carbohydrateGrams,
                pizzaSettings: pizzaSettings, mealKind: mealKind, favoriteID: favoriteID,
                mealName: mealName, diary: diary)
            do { try metadataStore.stage(metadata) }
            catch MealPlanMetadataStore.StoreError.conflictingOperation { return .failure(.invalidInput) }
            catch { return .failure(.metadataFailed) }
        }
        let intent = PenDoseLogIntent(insulinUnits: insulinUnits,
            carbohydrateGrams: carbohydrateGrams,
            mealKind: carbohydrateGrams > 0 ? mealKind : nil,
            insulinDate: insulinUnits > 0 ? now : nil,
            mealDate: carbohydrateGrams > 0 ? (plannedDate ?? now) : nil)
        guard journal.begin(operation, expectsBolus: insulinUnits > 0,
                            expectsMeal: carbohydrateGrams > 0, intent: intent) else {
            return .failure(.storageFailed)
        }
        let context = coreDataManager.mainManagedObjectContext
        guard let existing = try? TreatmentEntryAccessor(coreDataManager: coreDataManager)
            .getTreatments(localUUIDs: [operation.bolusUUID, operation.mealUUID],
                           fetch: existingTreatmentFetch) else {
            return .failure(.storageFailed)
        }
        let priorBolus = existing.first { $0.localTreatmentUUID == operation.bolusUUID }
        let priorMeal = existing.first { $0.localTreatmentUUID == operation.mealUUID }
        guard priorBolus == nil || (insulinUnits > 0 && priorBolus?.treatmentType == .Insulin &&
                  priorBolus?.value == insulinUnits && priorBolus?.date == now &&
                  priorBolus?.treatmentdeleted == false),
              priorMeal == nil || (carbohydrateGrams > 0 && priorMeal?.treatmentType == .Carbs &&
                  priorMeal?.value == carbohydrateGrams && priorMeal?.date == (plannedDate ?? now) &&
                  priorMeal?.mealKind == mealKind && priorMeal?.treatmentdeleted == false) else {
            return .failure(.invalidInput)
        }
        if insulinUnits > 0 && priorBolus == nil {
            let bolus = TreatmentEntry(date: now, value: insulinUnits,
                treatmentType: .Insulin, nightscoutEventType: nil,
                enteredBy: enteredBy,
                nsManagedObjectContext: context)
            bolus.localTreatmentUUID = operation.bolusUUID
            if manualWithoutCurrentSuggestion {
                bolus.notes = TreatmentEntry.manualWatchBolusNote
            }
            bolus.createdAt = knownAt
            bolus.modifiedAt = knownAt
            bolus.healthKitSyncVersion = NSNumber(value: 1)
            bolus.healthKitSyncStateRaw = HealthLocalTherapySyncState.pending(version: 1)
        }
        if carbohydrateGrams > 0 && priorMeal == nil {
            let meal = TreatmentEntry(date: plannedDate ?? now, value: carbohydrateGrams,
                treatmentType: .Carbs, nightscoutEventType: nil,
                enteredBy: enteredBy,
                nsManagedObjectContext: context)
            meal.localTreatmentUUID = operation.mealUUID
            meal.createdAt = knownAt
            meal.modifiedAt = knownAt
            meal.mealKindRaw = mealKind.rawValue
            meal.carbohydrateDurationMinutes = NSNumber(value: mealKind.durationMinutes)
            meal.plannedMealStateRaw = plannedDate == nil
                ? TreatmentMealState.confirmed.rawValue : TreatmentMealState.planned.rawValue
            if plannedDate == nil {
                meal.healthKitSyncVersion = NSNumber(value: 1)
                meal.healthKitSyncStateRaw = HealthLocalTherapySyncState.pending(version: 1)
            }
        }
        guard saveOverride?() ?? coreDataManager.saveChangesSynchronously(),
              journal.completeVerified(coreDataManager: coreDataManager, operation: operation,
                insulinUnits: insulinUnits, carbohydrateGrams: carbohydrateGrams) else {
            return .failure(.storageFailed)
        }
        // Only the first verified paired registration is a new meal event. A retry
        // may acknowledge existing rows, but must never start or extend quiet time.
        // Quiet eligibility uses the immutable event date, including delayed Watch delivery;
        // knownAt remains the separate phone-availability provenance saved above.
        if plannedDate == nil, insulinUnits > 0, carbohydrateGrams > 0,
           priorBolus == nil, priorMeal == nil {
            if let considerMealQuiet {
                considerMealQuiet(operation.mealUUID, operation.bolusUUID, now, now,
                    allowsMealQuietStart)
            } else {
                MealQuietManager.shared.considerCommittedMeal(coreDataManager: coreDataManager,
                    mealID: operation.mealUUID, bolusID: operation.bolusUUID,
                    eatingAt: now, eventAt: now, allowsStart: allowsMealQuietStart,
                    phoneConfirmedAt: phoneConfirmedAt)
            }
        }
        let reminderWarning = carbohydrateGrams > 0 ? MealPlanReminderCoordinator.refresh(
            coreDataManager: coreDataManager, mealUUID: operation.mealUUID,
            confirmedAt: plannedDate == nil ? now : nil, now: reminderClock ?? knownAt,
            store: metadataStore, onIssue: onReminderIssue) : nil
        return .success(PenDoseLogReceipt(insertedBolus: insulinUnits > 0 && priorBolus == nil,
            confirmedMealUUID: plannedDate == nil && carbohydrateGrams > 0 ? operation.mealUUID : nil,
            reminderWarning: reminderWarning))
    }
}

/// One displayed estimate opens a separate carb-only editor. No insulin field or log is touched.
struct CarbohydrateAdviceEditorRequest: Identifiable {
    let id = UUID()
    let grams: Double
    let evidence: CarbohydrateAdviceEvidence
}

extension PenDoseCalculatorViewModel {
    private func clearMealSuggestions() {
        suggestionCache = nil
        if !suggestedMeals.isEmpty { suggestedMeals = [] }
    }

    /// Re-rank in memory as the clock moves. Only read the 90-day window when opening,
    /// crossing a half-hour boundary, changing therapy data or explicitly revalidating.
    private func refreshMealSuggestions(at now: Date, key: MealShortcutRefreshKey, force: Bool) {
        var cacheKey = key
        let dayStart = Int(key.calendar.startOfDay(for: now).timeIntervalSince1970 / 60)
        cacheKey.minute -= (cacheKey.minute - dayStart) % 30
        let reload = force || suggestionCache?.key != cacheKey
        if reload {
            guard let rows = mealSuggestionRows(at: now, key: key) else {
                clearMealSuggestions()
                return
            }
            suggestionCache = (cacheKey, rows)
        }
        let ranked = MealSuggestionRanking.suggestions(from: suggestionCache?.rows ?? [],
            at: now, calendar: key.calendar, excluding: yesterdayMeal)
        let suggestions = ranked.compactMap { candidate -> YesterdayMealShortcut? in
            if !reload, let existing = suggestedMeals.first(where: { $0.objectID == candidate.objectID }) {
                return existing
            }
            guard let id = candidate.originalMealUUID, let plan = try? metadataStore.metadata(for: id) else { return nil }
            var meal = candidate
            meal.applyDetails(plan)
            meal.thumbnail = metadataStore.thumbnail(for: id)
            return meal
        }
        if suggestions != suggestedMeals { suggestedMeals = suggestions }
    }

    /// Home shows one already loaded, validated shortcut. Include yesterday
    /// in the ranking so both it and alternatives benefit from repeated meals.
    func rankedHomeMeal(at now: Date) -> YesterdayMealShortcut? {
        guard let cache = suggestionCache,
              let choice = MealSuggestionRanking.suggestions(from: cache.rows, at: now,
                  calendar: cache.key.calendar, excluding: nil).first else { return nil }
        if yesterdayMeal?.objectID == choice.objectID { return yesterdayMeal }
        return suggestedMeals.first { $0.objectID == choice.objectID }
    }

    private func mealSuggestionRows(at now: Date, key: MealShortcutRefreshKey) -> [YesterdayMealShortcut]? {
        let today = key.calendar.startOfDay(for: now)
        guard let start = key.calendar.date(byAdding: .day, value: -90, to: today) else { return nil }
        // Only local meals can have named metadata. Avoid loading insulin and other
        // treatments (which can include thousands of pump deliveries) on opening.
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(format: "date >= %@ AND date < %@ AND treatmentType == %@ AND localTreatmentUUID != nil",
            start as NSDate, today as NSDate, NSNumber(value: TreatmentType.Carbs.rawValue))
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.localTreatmentUUID), ascending: true)]
        request.returnsObjectsAsFaults = false
        guard let rows = try? coreDataManager.mainManagedObjectContext.fetch(request) else { return nil }
        let eligible = TherapyMetricsManager.eligibleTreatments(rows,
            policy: mealShortcutDefaults.dataFlowPolicy, insulinSource: nil, carbsSource: key.carbsSource,
            insulinEnabled: false, carbsEnabled: key.importsCarbs, cutover: key.cutover)
        var favorites: [PenFavoriteMeal]?
        return eligible.compactMap { row -> YesterdayMealShortcut? in
            guard row.isAppLocalTreatment, !row.isDeleted, !row.hasChanges, !row.objectID.isTemporaryID,
                  row.mealKind != .fast, row.effectiveCarbohydrateDurationMinutes > TreatmentMealKind.fast.durationMinutes,
                  row.value.isFinite, row.value > 0, row.value <= 500,
                  // Include the following half hour so a clock tick can surface a new meal without disk I/O.
                  MealSuggestionRanking.clockDistance(row.date, from: now, calendar: key.calendar)
                    <= MealSuggestionRanking.windowSeconds + 1800,
                  let id = row.localTreatmentUUID, let plan = try? metadataStore.metadata(for: id) else { return nil }
            if plan.mealName == nil, plan.favoriteID != nil, favorites == nil {
                favorites = (try? PenFavoriteMealStore(defaults: mealShortcutDefaults).meals()) ?? []
            }
            guard let name = plan.shortcutName(for: row.value, favorites: favorites ?? []) else { return nil }
            return YesterdayMealShortcut(objectID: row.objectID, originalMealUUID: id, date: row.date,
                grams: row.value, kind: row.mealKind, originalDurationMinutes: row.effectiveCarbohydrateDurationMinutes,
                mealName: name, favoriteID: plan.favoriteID)
        }
    }
}
