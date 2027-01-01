//
//  TreatmentEditorView.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import CoreData
import Foundation
import SwiftUI

/// Presents treatment type selection for new entries, or opens an existing entry directly.
struct TreatmentEditorContainerView: View {
    let coreDataManager: CoreDataManager
    let editorState: TreatmentEditorState
    var carbohydrateAdviceEvidence: CarbohydrateAdviceEvidence? = nil
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            switch editorState {
            case .add:
                List {
                    Section(Texts_TreatmentsView.treatmentType) {
                        ForEach(TreatmentEditorViewModel.supportedTreatmentTypes, id: \.rawValue) { treatmentType in
                            NavigationLink {
                                TreatmentEditorScreen(
                                    coreDataManager: coreDataManager,
                                    treatmentToEdit: nil,
                                    initialType: treatmentType,
                                    onSave: onSave
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    treatmentType.iconView()
                                        .frame(width: 24)
                                        .accessibilityHidden(true)
                                    Text(treatmentType.asString())
                                        .foregroundStyle(ConstantsAppColors.rowTitleText)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .ipadReadableContentWidth(720)
                .navigationTitle(Texts_TreatmentsView.addTreatmentTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(Texts_Common.Cancel, action: onCancel)
                            .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                    }
                }
            case .quickCarbs(let grams):
                TreatmentEditorScreen(
                    coreDataManager: coreDataManager,
                    treatmentToEdit: nil,
                    initialType: .Carbs,
                    quickCarbohydrateGrams: grams,
                    carbohydrateAdviceEvidence: carbohydrateAdviceEvidence,
                    onSave: onSave,
                    onCancel: onCancel
                )
            case .basal:
                TreatmentEditorScreen(
                    coreDataManager: coreDataManager,
                    treatmentToEdit: nil,
                    initialType: .BasalInjection,
                    onSave: onSave,
                    onCancel: onCancel
                )
            case .edit(let treatment):
                // A stale or deleted row must not open an empty editor in add mode.
                if let entry = TreatmentEntryAccessor(coreDataManager: coreDataManager)
                    .getTreatment(objectID: treatment.objectID), !entry.isDeleted, !entry.treatmentdeleted {
                    TreatmentEditorScreen(
                        coreDataManager: coreDataManager,
                        treatmentToEdit: entry,
                        onSave: onSave,
                        onCancel: onCancel
                    )
                } else {
                    Text(Texts_TreatmentsView.noTreatmentsToShow)
                        .navigationTitle(Texts_TreatmentsView.editTreatmentTitle)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button(Texts_Common.Cancel, action: onCancel)
                            }
                        }
                }
            }
        }
    }
}

/// Owns a separate draft for each entry form, so choosing another type starts fresh.
struct TreatmentEditorScreen: View {
    @StateObject private var viewModel: TreatmentEditorViewModel
    private enum ConfirmationAction { case confirmMeal, cancelMeal, deleteTreatment }
    @State private var pendingConfirmation: ConfirmationAction?
    @State private var editingMealTime = false

    let onSave: () -> Void
    let onCancel: (() -> Void)?

    init(
        coreDataManager: CoreDataManager,
        treatmentToEdit: TreatmentEntry?,
        initialType: TreatmentType = .Carbs,
        quickCarbohydrateGrams: Double? = nil,
        carbohydrateAdviceEvidence: CarbohydrateAdviceEvidence? = nil,
        onSave: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: TreatmentEditorViewModel(
            coreDataManager: coreDataManager,
            treatmentToEdit: treatmentToEdit,
            initialType: initialType,
            quickCarbohydrateGrams: quickCarbohydrateGrams,
            carbohydrateAdviceEvidence: carbohydrateAdviceEvidence
        ))
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        TreatmentEditorView(
            viewModel: viewModel,
            onDelete: {
                if viewModel.requiresDeletionConfirmation {
                    pendingConfirmation = .deleteTreatment
                } else if viewModel.deleteTreatment() {
                    onSave()
                }
            },
            onConfirmMeal: { pendingConfirmation = .confirmMeal },
            onCancelMeal: { pendingConfirmation = .cancelMeal }
        )
        .navigationTitle(viewModel.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onCancel = onCancel {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(Texts_Common.Cancel, action: onCancel)
                        .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button(Texts_TreatmentsView.saveTreatment) {
                    if viewModel.saveTreatment() {
                        onSave()
                    }
                }
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(!viewModel.canSaveTreatment)
            }
        }
        .confirmationDialog(confirmationTitle, isPresented: Binding(
            get: { pendingConfirmation != nil },
            set: { if !$0 { pendingConfirmation = nil } }
        ), titleVisibility: .visible) {
            switch pendingConfirmation {
            case .confirmMeal:
                Button("Jeg spiser nu") {
                    if viewModel.confirmPlannedMealNow() { onSave() }
                }
                if viewModel.canConfirmWithSelectedDate {
                    Button("Bekræft valgt tidspunkt") {
                        if viewModel.confirmPlannedMeal() { onSave() }
                    }
                }
                Button("Vælg nyt tidspunkt") { editingMealTime = true }
            case .cancelMeal:
                Button("Annuller planen", role: .destructive) {
                    if viewModel.cancelPlannedMeal() { onSave() }
                }
            case .deleteTreatment:
                Button("Slet behandling", role: .destructive) {
                    if viewModel.deleteTreatment() { onSave() }
                }
            case .none:
                EmptyView()
            }
        } message: {
            switch pendingConfirmation {
            case .confirmMeal:
                Text("Vælg, hvornår du faktisk spiste måltidet.")
            case .deleteTreatment:
                Text(viewModel.deletionDescription)
            case .cancelMeal:
                Text("Kun måltidsplanen annulleres. Den registrerede insulin bevares.")
            case .none:
                EmptyView()
            }
        }
        .sheet(isPresented: $editingMealTime) {
            MealTimePicker(selectedDate: $viewModel.selectedDate, latest: viewModel.latestSelectableDate)
        }
    }

    private var confirmationTitle: String {
        switch pendingConfirmation {
        case .confirmMeal: return "Har du spist dette måltid?"
        case .cancelMeal: return "Annuller planlagt måltid?"
        case .deleteTreatment: return "Slet denne behandling?"
        case .none: return "Bekræft handling"
        }
    }
}

private struct MealTimePicker: View {
    @Binding var selectedDate: Date
    @State private var draft: Date
    @Environment(\.dismiss) private var dismiss
    let latest: Date

    init(selectedDate: Binding<Date>, latest: Date) {
        _selectedDate = selectedDate
        _draft = State(initialValue: min(selectedDate.wrappedValue, latest))
        self.latest = latest
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Spisetid", selection: $draft, in: ...latest,
                           displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                Text("Tidspunktet føres tilbage til måltidet. Vælg Gem for at ændre planen eller Bekræft spist for at registrere indtaget.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Vælg spisetid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Brug tid") { selectedDate = draft; dismiss() }
                }
            }
        }
    }
}

/// Native form used to add or edit a treatment.
struct TreatmentEditorView: View {
    // MARK: - private properties

    @ObservedObject var viewModel: TreatmentEditorViewModel
    @State private var cartridgeAllocation: PenCartridgeAllocationRequest?

    let onDelete: (() -> Void)?
    var onConfirmMeal: (() -> Void)?
    var onCancelMeal: (() -> Void)?

    // MARK: - SwiftUI views

    var body: some View {
        Form {
            if viewModel.localSaveGateState != .ready {
                Section {
                    Text(viewModel.localSaveGateState.message)
                        .foregroundStyle(ConstantsAppColors.caution)
                    if viewModel.localSaveGateState.canAcknowledge {
                        Button(viewModel.localSaveGateState.acknowledgementTitle) {
                            viewModel.acknowledgePreviouslyFoundTreatment()
                        }
                    }
                }
            }
            Section(footer: editorFooterView()) {
                HStack {
                    Text(Texts_TreatmentsView.type)
                    Spacer()
                    HStack(spacing: 8) {
                        viewModel.selectedType.iconView()
                            .accessibilityHidden(true)
                        Text(viewModel.selectedType.asString())
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                }

                DatePicker(selection: $viewModel.selectedDate, in: ...viewModel.latestSelectableDate, displayedComponents: [.date, .hourAndMinute]) {
                    Text(Texts_BgReadings.date)
                        .foregroundStyle(ConstantsAppColors.primaryText)
                }
                .foregroundStyle(ConstantsAppColors.secondaryText)

                if viewModel.showsNumericValueEditor {
                    LabeledContent(Texts_TreatmentsView.value) {
                        HStack(spacing: 6) {
                            TextField(viewModel.valuePlaceholder, text: $viewModel.enteredValue)
                                .keyboardType(viewModel.selectedType == .BasalInjection ? .numberPad : .decimalPad)
                                .multilineTextAlignment(.trailing)
                                .textFieldStyle(.plain)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                                .frame(minWidth: 72, maxWidth: 96, alignment: .trailing)

                            Text(viewModel.unitText)
                                .foregroundStyle(ConstantsAppColors.tertiaryText)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }

                if viewModel.invalidFingerCheck {
                    Text("Kontrollér fingerprikken og enheden (\(viewModel.unitText)).")
                        .font(.footnote).foregroundStyle(ConstantsAppColors.caution)
                }
                if viewModel.canAdjustCartridgeAllocation {
                    Button {
                        cartridgeAllocation = viewModel.cartridgeAllocationRequest()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(viewModel.cartridgeAllocationSummary == nil
                                 ? "Fordel mellem ampuller" : "Ret ampulfordeling")
                            if let summary = viewModel.cartridgeAllocationSummary {
                                Text(summary).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("treatment.cartridgeAllocation")
                }

                if viewModel.selectedType == .Carbs {
                    if viewModel.selectedMealKind == .fast && !viewModel.isPlanningNewMeal {
                        QuickCarbPurpose(viewModel: viewModel)
                    }
                    if viewModel.isCarbohydrateAdviceEntry {
                        Text("Hurtige kulhydrater mod lavt blodsukker")
                    } else {
                        Picker("Madtype", selection: $viewModel.selectedMealKind) {
                            Text("🍭 Hurtig · 30 min").tag(TreatmentMealKind.fast)
                            Text("🌮 Normal · 240 min").tag(TreatmentMealKind.normal)
                            Text("🍕 Fed/langsom · 300 min").tag(TreatmentMealKind.slow)
                        }
                    }
                    Text("Valgt optagelse: \(Int(viewModel.selectedCarbohydrateDurationMinutes)) minutter")
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)

                    if viewModel.isAddMode && !viewModel.isCarbohydrateAdviceEntry {
                        Toggle("Planlæg til senere", isOn: $viewModel.isPlanningNewMeal)
                        if viewModel.isPlanningNewMeal {
                            Text("Tæller først som spist, når du bekræfter. Planen kan højst ligge 60 minutter fremme.")
                                .font(.footnote)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                        }
                    } else if viewModel.isExistingPlannedMeal {
                        Label("Planlagt – endnu ikke spist", systemImage: "clock")
                            .foregroundStyle(ConstantsAppColors.caution)
                    } else if viewModel.isExistingCancelledMeal {
                        Label("Annulleret plan", systemImage: "xmark.circle")
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                }

                if viewModel.selectedType == .BasalInjection {
                    LabeledContent(Texts_TreatmentsView.insulinDescription) {
                        TextField(Texts_TreatmentsView.insulinDescriptionPlaceholder, text: $viewModel.enteredInsulinDescription)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.plain)
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                }

                if viewModel.showsNotesEditor {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Texts_TreatmentsView.notes)
                        TextEditor(text: $viewModel.enteredNotesValue)
                            .frame(minHeight: 120)
                            .padding(6)
                            .background(ConstantsAppColors.groupedBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .overlay(alignment: .topLeading) {
                                if viewModel.enteredNotesValue.isEmpty {
                                    Text(Texts_TreatmentsView.notePlaceholder)
                                        .foregroundStyle(Color(.placeholderText))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 14)
                                }
                            }
                    }
                }
            }

            Section {
                LabeledContent(Texts_TreatmentsView.enteredBy) {
                    TextField(Texts_Common.unknown, text: $viewModel.enteredByValue)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.plain)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                        .frame(minWidth: 120, maxWidth: 220, alignment: .trailing)
                }
            }

            if let onDelete = onDelete, !viewModel.isAddMode {
                if viewModel.isExistingPlannedMeal {
                    Section {
                        Button("Bekræft spist", action: { onConfirmMeal?() })
                    } footer: {
                        Text("Mængde og tidspunkt ovenfor kan rettes inden bekræftelse.")
                    }
                    Section {
                        Button("Annuller madplan", role: .destructive, action: { onCancelMeal?() })
                    } footer: {
                        Text("Insulin, du har registreret, bliver stående.")
                    }
                }
                Section {
                    Button(role: .destructive, action: onDelete) {
                        Text(Texts_TreatmentsView.deleteTreatment)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .ipadReadableContentWidth(720)
        .alert(item: $viewModel.alertMessage) { message in
            Alert(
                title: Text(message.title),
                message: Text(message.message),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
        .sheet(item: $cartridgeAllocation) { request in
            PenCartridgeSplitEditor(request: request) { oldUnits, startsNew in
                viewModel.saveCartridgeAllocation(request, oldUnits: oldUnits,
                                                  startsNewCartridge: startsNew)
            }
        }
        .onAppear {
            viewModel.validateSelectedDateIfNeeded()
        }
        .onChange(of: viewModel.selectedType) { _ in
            viewModel.validateSelectedDateIfNeeded()
        }
        .onChange(of: viewModel.selectedDate) { _ in
            viewModel.validateSelectedDateIfNeeded()
        }
        .onChange(of: viewModel.isPlanningNewMeal) { _ in
            viewModel.validateSelectedDateIfNeeded()
        }
    }

    @ViewBuilder private func editorFooterView() -> some View {
        if let evidence = viewModel.carbohydrateAdviceEvidence {
            Text("Vejledende estimat fra kl. \(evidence.recordedAt.formatted(date: .omitted, time: .shortened)). Ret mængde og tidspunkt til det, du faktisk har spist. Gem registrerer kun kulhydrater, ingen insulin.")
        }
        if viewModel.selectedType == .BasalInjection, viewModel.didPrefillBasalInjection {
            Text(Texts_TreatmentsView.basalInjectionCopiedFooter)
        }

        if let helperText = viewModel.helperText {
            Text(helperText)
                .foregroundStyle(Color(.systemRed))
        }
    }
}

/// A pen-only calculator. Suggestions are copied explicitly; Log records the user's entry.
/// Read-only wording for the calculation's COB evidence. Home keeps showing curve COB.
enum PenDoseCOBPresentation {
    static func proposalText(_ evidence: PenCOBEvidence?) -> String {
        let used = evidence.map { PenDoseDisplayFormatter.carbs($0.usedGrams) } ?? "—"
        return "COB brugt \(used) g"
    }

    static func usesCGMEstimate(_ evidence: PenCOBEvidence) -> Bool {
        evidence.fallbackReason == nil && evidence.estimatedGrams != nil &&
            evidence.usedGrams < evidence.curveGrams
    }

    static func sourceText(_ evidence: PenCOBEvidence) -> String {
        if usesCGMEstimate(evidence) {
            return "CGM-estimat bruges til COB."
        }
        return "Måltidskurven bruges til COB."
    }

    static func fallbackText(_ reason: PenCOBFallbackReason) -> String {
        switch reason {
        case .noCurrentMeal: return "intet aktivt måltid"
        case .manualOrUntrendedGlucose: return "ingen gyldig CGM-trend"
        case .missingHistory: return "manglende glukosehistorik"
        case .incompleteTreatmentHistory: return "ufuldstændig behandlingshistorik"
        case .changedInputs: return "ændrede beregningsdata"
        case .historicalProfileUnknown: return "ukendt tidligere profil"
        case .missingTreatmentIdentity: return "manglende behandlingsidentitet"
        case .duplicateTreatmentIdentity: return "tvetydig behandlingsidentitet"
        case .sensorMismatch: return "sensor skiftet"
        case .historyGap: return "hul i glukosehistorikken"
        case .invalidHistory: return "ugyldig glukosehistorik"
        case .oscillatingSignal: return "udsvingene i glukosen gav ikke et tydeligt estimat af kulhydratoptagelsen"
        case .insufficientIntervals: return "for få sammenhængende målinger"
        }
    }
}

struct MealThumbnail: View {
    let data: Data?
    @ScaledMetric(relativeTo: .body) private var edge: CGFloat = 44

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: min(edge, 64), height: min(edge, 64))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

struct MealRepeatRow: View {
    let meal: YesterdayMealShortcut
    var isSuggestion = false
    var showPortion = true
    @Environment(\.dynamicTypeSize) private var typeSize

    private var timeLabel: String {
        let day = isSuggestion ? meal.date.formatted(.dateTime.day().month(.abbreviated)) : "I går"
        return "\(day) kl. \(meal.date.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                  : AnyLayout(HStackLayout(spacing: 10))
        let portion = PenFavoriteMeal(name: meal.mealName ?? "", grams: meal.grams,
                                      kind: meal.kind, food: meal.food)
        VStack(alignment: .leading, spacing: 6) {
            layout {
                MealThumbnail(data: meal.thumbnail)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: portion.mealDisplayTitle)
                        .font(.headline)
                    if let estimate = meal.food?.estimateLabel {
                        Text(verbatim: estimate).font(.footnote.weight(.medium)).foregroundStyle(.orange)
                    }
                    if showPortion, let summary = portion.portionSummary {
                        Text(verbatim: summary).font(.subheadline)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    }
                    Text(timeLabel).font(.footnote).foregroundStyle(.secondary)
                    if meal.kind == .slow {
                        Text("Langsom optagelse").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { repeatAction }
                VStack(alignment: .leading, spacing: 6) { repeatAction }
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var repeatAction: some View {
        MealCarbBadge(grams: PenDoseDisplayFormatter.carbs(meal.grams))
            .frame(maxWidth: .infinity, alignment: .leading)
        Label(meal.food?.estimateLabel == nil ? "Brug igen" : "Godkend skøn", systemImage: "arrow.uturn.forward")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
    }
}

private extension PenFavoriteMeal {
    // A diary entry can have ingredients even if nobody gave it a title.
    // Derive a display label only from the actual serving, never a guess.
    var mealDisplayTitle: String {
        if let title = MealPlanMetadata.displayName(name) { return title }
        guard let food, food.calculatedGrams == grams else { return "Måltid uden navn" }
        let names = food.parts.compactMap { MealPlanMetadata.displayName($0.name) }
        guard names.count == food.parts.count else { return "Måltid uden navn" }
        return names.joined(separator: " + ")
    }
}

/// A transient receipt belongs to the presenting screen. Never let it cover
/// low-glucose help, survive a lock, or intercept a touch.
@MainActor struct BolusReceiptBanner: ViewModifier {
    @Binding var message: String?
    let blocked: Bool
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var lows = LowHelpMonitor.shared

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message, !blocked, phase == .active, !lows.facts().priority {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message).font(.headline)
                        Text("Ret i Historik → Behandlinger").font(.footnote)
                    }
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding().accessibilityElement(children: .combine)
                .allowsHitTesting(false)
            }
        }
        .task(id: message) {
            guard let shown = message else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, message == shown { message = nil }
        }
        .onChange(of: phase) { if $0 != .active { message = nil } }
        .onDisappear { message = nil }
    }
}

/// Present on the review itself. Cancelling leaves the photo, any corrections
/// and the original calculator fields mounted exactly as they were.
struct CalculatorMealReview<Content: View>: View {
    let calculator: PenDoseCalculatorViewModel
    let photo: Bool
    let accepted: () -> Void
    let content: (@escaping (PenFavoriteMeal, PenFavoriteMeal?) -> Void) -> Content
    @State private var completed = false
    @State private var pending: PenDoseCalculatorViewModel.MealTransfer?
    @State private var failed = false

    var body: some View {
        content { meal, original in
            guard !completed, !failed, pending == nil else { return }
            guard let transfer = calculator.prepareMealTransfer(meal, original: original, photo: photo) else {
                failed = true
                return
            }
            if calculator.hasMealDraft { pending = transfer }
            else { apply(transfer, .replace) }
        }
        .modifier(MealTransferPrompt(pending: $pending, apply: apply))
        .alert("Gennemgå måltidet igen", isPresented: $failed) {
            Button("OK") {}
        } message: {
            Text("Kladden kunne ikke overføres. Kontrollér mængderne og prøv igen.")
        }
    }

    private func apply(_ transfer: PenDoseCalculatorViewModel.MealTransfer,
                       _ choice: PenDoseCalculatorViewModel.MealTransfer.Choice) {
        guard !completed else { return }
        guard calculator.applyMealTransfer(transfer, choice: choice) else {
            failed = true
            return
        }
        completed = true
        accepted()
    }
}

struct MealTransferPrompt: ViewModifier {
    typealias Transfer = PenDoseCalculatorViewModel.MealTransfer
    @Binding var pending: Transfer?
    let apply: (Transfer, Transfer.Choice) -> Void

    var isPresented: Binding<Bool> {
        Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    }

    func body(content: Content) -> some View {
        content.confirmationDialog("Kulhydrat i Bolus", isPresented: isPresented,
            titleVisibility: .visible, presenting: pending) { transfer in
            Button("Erstat med \(transfer.incoming.gramsInput) g") { apply(transfer, .replace) }
            if let combined = transfer.combined {
                Button("Læg til, i alt \(combined.gramsInput) g") { apply(transfer, .add) }
            }
            Button("Annuller", role: .cancel) { pending = nil }
        } message: { transfer in
            let current = transfer.existingInput.isEmpty ? "Der er allerede en kladde." :
                "Du har allerede \(transfer.existingInput) g i Bolus."
            Text([current, transfer.additionIssue].compactMap { $0 }.joined(separator: " "))
        }
    }
}

struct PenDoseCalculatorScreen: View {
    @StateObject private var viewModel: PenDoseCalculatorViewModel
    @State private var information: PenDoseInformationSnapshot?
    @State private var carbohydrateEditor: CarbohydrateAdviceEditorRequest?
    @State private var cartridgeAllocation: PenCartridgeAllocationRequest?
    @State private var showsLogConfirmation = false
    @State private var showsReminderWarning = false
    @ScaledMetric(relativeTo: .body) private var amountWidth: CGFloat = 120
    @State private var showsFavoriteMeals = false
    @State private var ingredientDraft: IngredientDraft?
    @State private var showsMealDetails = false
    // The shortcut is consumed on appearance. Do not reorder mounted fields
    // when it clears or another advisory arrives while editing a draft.
    @State private var correctionFirst: Bool
    @State private var withoutNewFood: Bool
    @State private var showsMoreMeals = false
    @State private var showsFoodCamera = false
    @State private var didSetInitialFocus = false
    @FocusState private var focusedField: InputField?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let coreDataManager: CoreDataManager
    let refreshRequestRevision: Int
    let startsCartridgeChange: Bool
    private let keepFoodDraft: (PenDoseCalculatorViewModel) -> Void
    private let onReceipt: (String) -> Void
    let onSave: () -> Void
    let onCancel: () -> Void

    private enum InputField: Hashable { case carbohydrates, insulin, glucose, mealName, fat, protein }

    private struct IngredientDraft: Identifiable {
        let id = UUID()
        let review: FoodReview
        let adding: Bool
        var newMeal = false
    }

    init(coreDataManager: CoreDataManager, reminderMealUUID: String? = nil,
         refreshRequestRevision: Int = 0, startsCartridgeChange: Bool = false,
         startsWithCorrection: Bool = false, startsWithInsulin: Bool = false, startsInLibrary: Bool = false,
         viewModel: PenDoseCalculatorViewModel? = nil,
         keepFoodDraft: @escaping (PenDoseCalculatorViewModel) -> Void = { _ in },
         onReceipt: @escaping (String) -> Void = { _ in },
         onSave: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.coreDataManager = coreDataManager
        self.refreshRequestRevision = refreshRequestRevision
        self.startsCartridgeChange = startsCartridgeChange
        _correctionFirst = State(initialValue: startsWithInsulin || startsWithCorrection || startsCartridgeChange)
        _withoutNewFood = State(initialValue: startsWithCorrection || reminderMealUUID != nil)
        _showsFavoriteMeals = State(initialValue: startsInLibrary && reminderMealUUID == nil &&
                                    !startsCartridgeChange && viewModel == nil)
        self.keepFoodDraft = keepFoodDraft
        self.onReceipt = onReceipt
        self.onSave = onSave
        self.onCancel = onCancel
        _viewModel = StateObject(wrappedValue: viewModel ?? PenDoseCalculatorViewModel(
            coreDataManager: coreDataManager, reminderMealUUID: reminderMealUUID,
            offerMealDose: true, enablesCarbohydrateAdvice: true, foodOnly: startsInLibrary))
    }

    var body: some View {
        // Keep the calculator and any manual entries mounted while reviewing a
        // photo. Dismissing a second sheet with the keyboard up can close both.
        ZStack {
            calculator
                .opacity(showsFoodCamera ? 0 : 1)
                .allowsHitTesting(!showsFoodCamera)
                .accessibilityHidden(showsFoodCamera)
            if showsFoodCamera {
                CalculatorMealReview(calculator: viewModel, photo: true, accepted: { showsFoodCamera = false }) { select in
                    FoodScanView(logFoodOnly: viewModel.canLogFromReview ? logCameraMeal : nil,
                                 allowsQuickDraft: true, cancel: { showsFoodCamera = false }, select: select)
                }
            }
        }
    }

    private func logCameraMeal(_ meal: PenFavoriteMeal, _ original: PenFavoriteMeal?) -> Bool {
        guard showsFoodCamera, logPhoto(meal, original) else { return false }
        showsFoodCamera = false
        finishFoodReview()
        return true
    }

    private func logPortion(_ meal: PenFavoriteMeal, _ original: PenFavoriteMeal?) -> Bool {
        viewModel.logFoodFromReview(meal, original: original, photo: false)
    }

    private func logPhoto(_ meal: PenFavoriteMeal, _ original: PenFavoriteMeal?) -> Bool {
        viewModel.logFoodFromReview(meal, original: original, photo: true)
    }

    private func logIngredientMeal(_ meal: PenFavoriteMeal, _ original: PenFavoriteMeal?) -> Bool {
        guard ingredientDraft?.newMeal == true, logPortion(meal, original) else { return false }
        ingredientDraft = nil
        return true
    }

    // Only close the calculator after the child sheet has finished dismissing.
    private func finishFoodReview() {
        guard viewModel.didLogFromReview else { return }
        if viewModel.postSaveReminderWarning != nil { showsReminderWarning = true }
        else { finishRegistration() }
    }

    private func finishRegistration() {
        if let message = viewModel.lastRegistrationReceipt { onReceipt(message) }
        onSave()
    }

    @inline(never)
    private var librarySheet: AnyView {
        let direct = viewModel.canLogFromReview
        return AnyView(PenFavoriteMealPicker(draftGrams: viewModel.carbohydratesText, draftKind: viewModel.mealKind,
            draftSplit: viewModel.splitRequested, calculator: viewModel,
            favoritesDidChange: viewModel.favoritesDidChange, yesterdayMeal: viewModel.yesterdayMeal,
            useYesterday: { [shown = viewModel.yesterdayMeal] in
                shown == viewModel.yesterdayMeal && viewModel.useYesterdayMeal()
            }, recentMeals: { viewModel.recentLibraryMeals() },
            useRecent: { viewModel.useRecentLibraryMeal($0) },
            logPortion: direct ? logPortion : nil, logPhoto: direct ? logPhoto : nil))
    }

    private var calculator: some View {
        NavigationStack {
            calculatorForm
                .navigationTitle("Bolus")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Luk", action: onCancel).disabled(viewModel.isSaving)
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        NavigationLink {
                            PenDoseSettingsView()
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Doseringsprofil")
                        .disabled(viewModel.isSaving)
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Færdig") { focusedField = nil }
                    }
                }
                .sheet(item: $ingredientDraft, onDismiss: finishFoodReview) { draft in
                    FoodReviewView(review: draft.review, dishes: (try? PenFavoriteMealStore(defaults: .standard).meals()) ?? [],
                                   calculatorInput: viewModel.carbohydratesText,
                                   startsAddingIngredient: draft.adding,
                                   logFoodOnly: draft.newMeal && viewModel.canLogFromReview ? logIngredientMeal : nil,
                                   cancel: { ingredientDraft = nil }, retake: nil) { meal, original in
                        let include = draft.newMeal && viewModel.canLogFromReview
                        let accepted = draft.newMeal
                            ? viewModel.startIngredientMeal(meal, original: original)
                            : viewModel.updateIngredients(meal, original: original)
                        if accepted {
                            if include { viewModel.includeInsulin() }
                            ingredientDraft = nil
                        }
                    }
                }
                .sheet(isPresented: $showsFavoriteMeals, onDismiss: finishFoodReview) { librarySheet }
                .sheet(item: $information) { snapshot in
                    PenDoseInformationView(snapshot: snapshot, model: viewModel)
                }
                .sheet(item: $carbohydrateEditor) { request in
                    TreatmentEditorContainerView(coreDataManager: coreDataManager,
                        editorState: .quickCarbs(request.grams), carbohydrateAdviceEvidence: request.evidence,
                        onSave: {
                            carbohydrateEditor = nil
                            viewModel.scheduleCalculation(debounce: false)
                        }, onCancel: { carbohydrateEditor = nil })
                }
                .sheet(item: $cartridgeAllocation) { request in
                    PenCartridgeSplitEditor(request: request) { oldUnits, startsNew in
                        viewModel.saveCartridgeAllocation(request, oldUnits: oldUnits,
                                                          startsNewCartridge: startsNew)
                    }
                }
                .alert(logConfirmationTitle, isPresented: Binding(
                    get: { showsLogConfirmation && viewModel.confirmationDraft != nil },
                    set: { showsLogConfirmation = $0 }
                )) {
                    Button("Annuller", role: .cancel) { viewModel.cancelLogConfirmation() }
                    Button(confirmationButtonLabel) {
                        saveConfirmedDraft()
                    }
                } message: {
                    if viewModel.confirmationDraft?.insulinUnits == 0 {
                        Text("Du har angivet \(viewModel.insulinToLogText) E. Kun maden bliver gemt.")
                    } else if let draft = viewModel.confirmationDraft {
                        Text("Registrér kun det, du har taget eller spist.\n\(draft.receiptText)")
                    }
                }
                .onAppear { viewModel.start() }
                .onDisappear { viewModel.stop() }
                .onChange(of: refreshRequestRevision) { _ in
                    // Reuse the open screen and its draft, but invalidate the old suggestion and
                    // request current inputs even if an action arrived while the app was active.
                    viewModel.scheduleCalculation(debounce: false)
                }
                .task {
                    // Ordinary opening stays unfocused. Both explicit intents start in insulin;
                    // a cartridge request never opens or confirms an allocation automatically.
                    guard viewModel.reminderMealUUID != nil || startsCartridgeChange,
                          !didSetInitialFocus else { return }
                    didSetInitialFocus = true
                    await Task.yield()
                    focusedField = .insulin
                }
                .modifier(CalculatorUpdates(viewModel: viewModel, coreDataManager: coreDataManager))
                .onReceive(LowHelpMonitor.shared.$revision.dropFirst().receive(on: RunLoop.main)) { _ in
                    viewModel.lowHelpChanged()
                    if viewModel.prioritizesLowHelp { information = nil }
                }
        }
    }

    // Keep the form's generic type out of the navigation, sheet and subscription
    // chains. In optimized builds their combined stack frame overflowed on launch.
    @inline(never)
    private var calculatorForm: AnyView {
        AnyView(
            ScrollView {
                VStack(spacing: 12) {
                    let forecast = viewModel.scenarioForecast
                    LowHelpPanel(core: coreDataManager, model: viewModel)
                    storageStatus
                    glucoseCard
                    if !viewModel.prioritizesLowHelp { carbohydrateAdviceCard }
                    if viewModel.reminderMealUUID != nil {
                        card {
                            Label("Ny beregning efter måltidet", systemImage: "arrow.clockwise")
                                .font(.headline)
                            if let change = forecast?.reminderGlucoseChangeMgdl {
                                let delta = PenDoseDisplayFormatter.glucose(change, mgdl: viewModel.glucoseUnitIsMgdl)
                                Text("Målt CGM-ændring over 15–20 min · \(change > 0 ? "+" : "")\(delta)")
                                    .font(.subheadline)
                            }
                            Text("0 g ny mad. Måltidet er registreret. Et eventuelt forslag beregnes på ny ud fra bl.a. aktive kulhydrater.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let uuid = viewModel.reminderMealUUID {
                        inputCard(.insulin)
                        MealCourseHistoryView(source: .reminder(uuid), coreDataManager: coreDataManager,
                                              usesMgdl: viewModel.glucoseUnitIsMgdl)
                            .id(uuid)
                    } else {
                        calculatorInputs
                    }
                    if viewModel.reminderMealUUID == nil && !startsCartridgeChange {
                        WalkPlanRow()
                    }
                    if dynamicTypeSize.isAccessibilitySize { logBar }
                    if let forecast, let anchor = forecast.baseline.referenceDate {
                        PenDoseScenarioChart(forecast: forecast, anchor: anchor,
                                             usesMgdl: viewModel.glucoseUnitIsMgdl)
                    }
                    if viewModel.reminderMealUUID == nil, let favoriteID = viewModel.currentFavoriteID {
                        MealCourseHistoryView(source: .favorite(favoriteID), coreDataManager: coreDataManager,
                                              usesMgdl: viewModel.glucoseUnitIsMgdl)
                            .id(favoriteID)
                    }
                }
                .padding()
                .disabled(viewModel.isSaving)
            }
            .background(Color(.systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // At accessibility sizes the status and action scroll together, leaving
                // room for the inputs instead of covering the screen with a fixed footer.
                if !dynamicTypeSize.isAccessibilitySize { logBar }
            }
        )
    }

    @ViewBuilder private var storageStatus: some View {
        if viewModel.storageGateState != .ready {
            card {
                Label(viewModel.storageGateState.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ConstantsAppColors.caution)
                if viewModel.storageGateState.canAcknowledge {
                    Button(viewModel.storageGateState.acknowledgementTitle) {
                        viewModel.acknowledgePreviouslyFoundTreatment()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var glucoseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    glucoseMetric.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    insulinMetric.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    cobMetric.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    glucoseMetric
                    insulinMetric
                    cobMetric
                }
            }

            if viewModel.glucoseChoice != .currentCGM || viewModel.glucoseStatusMessage != nil {
                Text("Manuel måling og måling uden trend giver intet prognosetjek. Du kan ikke kopiere et forslag.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if viewModel.glucoseChoice == .manual {
                input("Blodsukker", unit: viewModel.glucoseUnitIsMgdl ? "mg/dL" : "mmol/L",
                      text: $viewModel.manualGlucoseText, field: .glucose)
                DatePicker("Målt kl.", selection: $viewModel.manualGlucoseDate,
                           in: Date().addingTimeInterval(-24 * 60 * 60)...Date(),
                           displayedComponents: [.date, .hourAndMinute])
                ViewThatFits(in: .horizontal) {
                    HStack { manualControls }
                    VStack(alignment: .leading) { manualControls }
                }
            }

            if let message = viewModel.glucoseStatusMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(ConstantsAppColors.caution)
            }
            if viewModel.glucoseChoice == .currentCGM,
               let displayedGlucose = viewModel.displayedGlucoseValueMgdl,
               viewModel.glucoseStatusMessage != nil {
                let displayedValue = PenDoseDisplayFormatter.glucose(displayedGlucose,
                    mgdl: viewModel.glucoseUnitIsMgdl)
                let fallbackTitle = viewModel.glucoseStatusMessage?.hasPrefix("Seneste måling") == true
                    ? "Brug \(displayedValue)" : "Brug uden trend"
                Button(fallbackTitle) {
                    focusedField = nil
                    viewModel.selectDisplayedCGMWithoutTrend()
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Fastholder målingens værdi, tidspunkt og sensor. Beregner uden trend.")
            }
            if viewModel.glucoseChoice == .confirmStaleCGM {
                Text("Valgt CGM · uden trend. Målt \(viewModel.displayedGlucoseDate?.formatted(date: .omitted, time: .shortened) ?? "—").")
                    .font(.footnote).foregroundStyle(ConstantsAppColors.caution)
            }
            HStack {
                if viewModel.glucoseChoice != .currentCGM {
                    Button(viewModel.canReturnToFreshCGM ? "Brug ny sensormåling" : "Brug CGM") {
                        viewModel.selectCurrentCGM()
                    }
                }
                if viewModel.glucoseChoice == .confirmStaleCGM || viewModel.glucoseStatusMessage != nil {
                    Button("Indtast selv") {
                        viewModel.selectManual()
                        focusedField = .glucose
                    }
                }
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var carbohydrateAdviceCard: some View {
        if let advice = viewModel.currentCarbohydrateAdvice, advice.status != .noRisk {
            let unavailable = advice.status == .missingData || advice.status == .manualGlucose
            let amber = ConstantsAppColors.caution
            let tint: Color = unavailable ? .secondary : amber
            VStack(alignment: .leading, spacing: 9) {
                if unavailable {
                    Label("Kulhydrathjælp", systemImage: "info.circle").font(.subheadline.bold())
                } else if advice.status == .currentLow {
                    Label("Lavt blodsukker", systemImage: "exclamationmark.triangle")
                        .font(.headline).foregroundStyle(.red)
                } else {
                    HStack {
                        Label("Risiko for lavt", systemImage: "arrow.down.right")
                            .font(.subheadline.bold()).foregroundStyle(tint)
                        Spacer(minLength: 4)
                        Text("Næste \(CarbohydrateAdvice.horizonMinutes) min")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if advice.status == .estimated, let grams = advice.grams {
                    (Text("Ca. \(grams) g ").font(.title.bold()) +
                     Text("hurtige kulhydrater").font(.headline))
                        .accessibilityAddTraits(.isHeader)
                } else {
                    Text(CarbohydrateAdvicePresentation.message(advice)).font(.subheadline)
                }
                if let minimum = advice.forecastMinimumMgdl, let date = advice.forecastMinimumDate {
                    let glucose = PenDoseDisplayFormatter.glucose(minimum, mgdl: viewModel.glucoseUnitIsMgdl)
                    Text("Forventet lavpunkt kl. \(date.formatted(date: .omitted, time: .shortened)) · \(glucose)")
                        .font(.subheadline.weight(.medium))
                }
                if let recent = advice.latestFastCarbs,
                   viewModel.currentTime.timeIntervalSince(recent.date) < CarbohydrateAdvice.recentFastCarbohydrateInterval {
                    Text("Senest registreret: \(PenDoseDisplayFormatter.carbs(recent.grams)) g hurtige kulhydrater kl. \(recent.date.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if advice.status == .estimated, advice.grams != nil {
                    Text("Usikkert skøn kl. \(advice.computedAt.formatted(date: .omitted, time: .shortened)) ud fra registreret mad og insulin. Et fald kan stadig ske.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        focusedField = nil
                        carbohydrateEditor = viewModel.carbohydrateAdviceEditorRequest()
                    } label: {
                        HStack(spacing: 8) {
                            Text("Angiv spist mængde").font(.subheadline.bold())
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(tint.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(tint)
                    .accessibilityIdentifier("calculator.editFastCarbs")
                    .accessibilityHint("Åbner separat registrering. Ret mængden og tryk Gem, når du har spist. Ingen insulin indsættes.")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(tint.opacity(unavailable ? 0.08 : 0.14), in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private enum InputCard: Hashable { case meal, insulin }

    // Each card has one stable identity. Build its large view tree in a separate
    // frame instead of embedding both possible orderings in the form's tuple.
    @inline(never)
    private func inputCard(_ card: InputCard) -> AnyView {
        switch card {
        case .meal: return AnyView(mealCard)
        case .insulin: return AnyView(insulinCard)
        }
    }

    // Keep both fields in a fixed order even when the keyboard closes.
    // Reuse is optional and must never push the insulin field below a list of meals.
    @ViewBuilder private var calculatorInputs: some View {
        let order: [InputCard] = viewModel.foodOnly ? [.meal] : correctionFirst ? [.insulin, .meal] : [.meal, .insulin]
        ForEach(order, id: \.self) { inputCard($0) }
        if viewModel.foodOnly {
            Button {
                focusedField = nil
                viewModel.includeInsulin()
            } label: {
                Label("Tilføj insulin", systemImage: "syringe")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("calculator.includeInsulin")
        }
        if !viewModel.prioritizesLowHelp, !withoutNewFood, viewModel.selectedFavorite == nil, viewModel.repeatedMeal == nil,
           viewModel.carbohydratesText.isEmpty, viewModel.manualMealName.isEmpty,
           !viewModel.isPlannedMeal, focusedField == nil, !startsCartridgeChange,
           viewModel.yesterdayMeal != nil || !viewModel.suggestedMeals.isEmpty {
            previousMeals
        }
    }

    @inline(never)
    private var previousMeals: AnyView {
        AnyView(card { mealSuggestions })
    }

    private var mealCard: some View {
        card {
            // Only the meal options collapse. Typing carbs during a correction
            // must keep the same text field, focus and insulin draft.
            input("Nye kulhydrater", unit: "g", text: $viewModel.carbohydratesText,
                  field: .carbohydrates, accessibilityTitle: "Nye kulhydrater, gram")
            if viewModel.canUndoMealTransfer {
                Button {
                    focusedField = nil
                    viewModel.undoMealTransfer()
                } label: {
                    Label("Fortryd ændring af måltid", systemImage: "arrow.uturn.backward")
                        .font(.subheadline).frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("calculator.undoMealTransfer")
            }
            if withoutNewFood && viewModel.carbohydratesText.isEmpty && !viewModel.isPlannedMeal {
                Button("Tilføj mad") { withoutNewFood = false }
                    .frame(minHeight: 44)
            } else {
                newMealFields
            }
        }
    }

    @ViewBuilder private var newMealFields: some View {
        if viewModel.selectedFavorite != nil || viewModel.repeatedMeal != nil {
            Divider()
            selectedMeal
        } else {
            foodSources
            if !viewModel.carbohydratesText.isEmpty || !viewModel.manualMealName.isEmpty || focusedField == .mealName {
                TextField("Måltidets navn (valgfrit)", text: $viewModel.manualMealName)
                    .focused($focusedField, equals: .mealName)
                    .textInputAutocapitalization(.sentences).submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .font(.subheadline).frame(minHeight: 44)
                    .accessibilityIdentifier("calculator.mealName")
            }
        }
        if !viewModel.carbohydratesText.isEmpty || viewModel.isPlannedMeal ||
            focusedField == .carbohydrates || viewModel.mealKind != .normal {
            mealOptions
        }
        if viewModel.isPlannedMeal {
            if viewModel.expiredPlan {
                Label("Spisetiden er passeret", systemImage: "clock.badge.exclamationmark")
                    .foregroundStyle(ConstantsAppColors.caution)
                ViewThatFits(in: .horizontal) {
                    HStack { expiredPlanActions }
                    VStack(alignment: .leading) { expiredPlanActions }
                }
                .buttonStyle(.bordered)
            } else {
                Text("Kl. \(viewModel.plannedDate.formatted(date: .omitted, time: .shortened)). Maden tæller først, når du bekræfter, at den er spist.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var foodSources: some View {
        foodActions {
            foodAction("Min mad", icon: "books.vertical.fill", id: "calculator.favoriteMeals", action: openLibrary)
                .accessibilityHint("Søg i varer, retter og tidligere måltider")
            foodAction("Kamera", icon: "camera.fill", id: "calculator.foodCamera", action: openCamera)
                .accessibilityHint("Tag eller vælg et foto til et nyt måltid")
        }
        if viewModel.canStartIngredientMeal && !startsCartridgeChange {
            let layout = dynamicTypeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button {
                    focusedField = nil
                    ingredientDraft = IngredientDraft(review: FoodReview(label: .init(), meals: []),
                                                      adding: true, newMeal: true)
                } label: {
                    Label("Søg vare", systemImage: "magnifyingglass")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("calculator.findIngredient")
                if !viewModel.foodOnly && !viewModel.prioritizesLowHelp {
                    Button("Uden ny mad") {
                        focusedField = nil
                        withoutNewFood = true
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                    .accessibilityIdentifier("calculator.noNewFood")
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder private var selectedMeal: some View {
        let meal = viewModel.editableMeal
        let layout = dynamicTypeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                : AnyLayout(HStackLayout(spacing: 10))
        layout {
            MealThumbnail(data: viewModel.selectedFavorite?.draftThumbnail ?? viewModel.repeatedMeal?.thumbnail)
            Text(verbatim: meal?.mealDisplayTitle ?? viewModel.currentMealName ?? "Måltid uden navn")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Menu {
                Button(action: openCamera) { Label("Nyt foto", systemImage: "camera") }
                Button(action: openLibrary) { Label("Vælg fra Min mad", systemImage: "books.vertical") }
                Divider()
                Button(role: .destructive) {
                    focusedField = nil
                    viewModel.clearMealSelection()
                } label: {
                    Label("Ryd måltid og kulhydrater", systemImage: "xmark.circle")
                }
            } label: {
                Label("Skift", systemImage: "chevron.down")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Skift eller ryd måltid")
            .accessibilityIdentifier("calculator.changeMeal")
            .layoutPriority(1)
        }
        if let meal, let total = meal.food?.calculatedGrams, let entered = FoodLine.number(viewModel.carbohydratesText) {
            if abs(entered - total) > 0.000001 {
                Label("Ingredienserne giver \(PenDoseDisplayFormatter.carbs(total)) g kulhydrat. Beregneren bruger din rettede mængde.",
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let summary = meal.portionSummary {
                Text(verbatim: summary)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let food = meal.food, !food.parts.isEmpty,
               abs(entered - total) <= 0.000001 || food.parts.contains(where: { $0.aiNutrition == true }) {
                let reused = viewModel.repeatedMeal != nil || meal.draftIngredients == nil
                MealWeightSourceView(food: food, reused: reused)
            }
            if !viewModel.fatText.isEmpty || !viewModel.proteinText.isEmpty {
                Text("Retter du ingredienserne, skal du indtaste fedt og protein igen.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if let review = viewModel.ingredientReview() {
            foodActions {
                foodAction("Ret portion", icon: "pencil", id: "calculator.editIngredients") {
                    focusedField = nil
                    ingredientDraft = IngredientDraft(review: review, adding: false)
                }
                .accessibilityHint("Ret mængder eller skift en ingrediens i dette måltid")
                if review.canAddIngredient {
                    foodAction("Tilføj ingrediens", icon: "plus", id: "calculator.addIngredient") {
                        focusedField = nil
                        ingredientDraft = IngredientDraft(review: review, adding: true)
                    }
                    .accessibilityHint("Tilføj en ingrediens til dette måltid")
                }
            }
        }
    }

    @ViewBuilder private var mealSuggestions: some View {
        let yesterday = viewModel.yesterdayMeal
        let suggestions = viewModel.suggestedMeals
        let count = suggestions.count + (yesterday == nil ? 0 : 1)
        // Prefer a named meal over anonymous grams. Keep each shortcut's
        // original validation path and make the other choices one tap away.
        let yesterdayFirst = yesterday?.mealName != nil || suggestions.isEmpty
        if count > 0 {
            if yesterdayFirst, let yesterday { yesterdayMealButton(yesterday) }
            let visible = showsMoreMeals ? suggestions.count : (yesterdayFirst ? 0 : 1)
            ForEach(suggestions.prefix(visible), id: \.objectID) { meal in
                Button {
                    focusedField = nil
                    _ = viewModel.useSuggestedMeal(meal)
                } label: {
                    MealRepeatRow(meal: meal, isSuggestion: true)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("calculator.suggestedMeal")
                .accessibilityHint("Åbner måltidet som en kladde. Tidligere insulin følger ikke med.")
            }
            if showsMoreMeals, !yesterdayFirst, let yesterday { yesterdayMealButton(yesterday) }
            if count > 1 {
                let more = NSLocalizedString("treatments_moreMealChoices", tableName: "Treatments",
                                             value: "More meals", comment: "Show other recent meal suggestions")
                let fewer = NSLocalizedString("treatments_fewerMealChoices", tableName: "Treatments",
                                              value: "Show fewer meals", comment: "Collapse recent meal suggestions")
                Button {
                    showsMoreMeals.toggle()
                } label: {
                    Label(showsMoreMeals ? fewer : "\(more) (\(count - 1))",
                          systemImage: showsMoreMeals ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("calculator.moreMeals")
            }
        }
    }

    private var mealOptions: some View {
        let at = viewModel.isPlannedMeal ? viewModel.plannedDate : viewModel.currentTime
        let automatic = MealDiaryCategory.suggested(at: at)
        let when = viewModel.isPlannedMeal ? "Kl. " + at.formatted(date: .omitted, time: .shortened) : "Spiser nu"
        return VStack(alignment: .leading, spacing: 6) {
            DisclosureGroup(isExpanded: $showsMealDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    mealSettings
                    if !viewModel.carbohydratesText.isEmpty {
                        Divider()
                        Picker("Måltid", selection: $viewModel.mealCategory) {
                            Text("Automatisk · \(automatic.title)").tag(nil as MealDiaryCategory?)
                            ForEach(MealDiaryCategory.allCases, id: \.self) { category in
                                Text(verbatim: category.title).tag(Optional(category))
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("calculator.diaryCategory")
                        Text("Valgfrit til maddagbogen. Fedt og protein påvirker ikke beregningen.")
                            .font(.footnote).foregroundStyle(.secondary)
                        input("Fedt", unit: "g", text: $viewModel.fatText, field: .fat)
                        input("Protein", unit: "g", text: $viewModel.proteinText, field: .protein)
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(when + " · " + viewModel.mealKind.favoriteLabel.lowercased() + " optagelse",
                          systemImage: "clock")
                        .font(.subheadline.weight(.medium))
                    if viewModel.mealCategory != nil || !viewModel.fatText.isEmpty || !viewModel.proteinText.isEmpty {
                        Text(verbatim: diarySummary(category: viewModel.mealCategory ?? automatic))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .accessibilityHint("Ret spisetid, optagelse eller oplysninger til maddagbogen")
            }
            .accessibilityIdentifier("calculator.mealOptions")
            .onChange(of: showsMealDetails) { expanded in
                if !expanded { focusedField = nil }
            }
            if viewModel.showsSplitChoice {
                Toggle("Delt forslag og påmindelse", isOn: Binding(
                    get: { viewModel.splitRequested }, set: viewModel.chooseMealSplit))
                    .accessibilityIdentifier("calculator.mealSplit")
            }
            if !viewModel.mealDetailsValid {
                Label("Angiv 0–500 g med højst to decimaler, eller lad feltet stå tomt.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(ConstantsAppColors.caution)
            }
        }
    }

    private func diarySummary(category: MealDiaryCategory) -> String {
        var details = [category.title]
        if let fat = MealDiaryDetails.nutrient(viewModel.fatText) {
            details.append("\(PenDoseDisplayFormatter.profileInput(fat)) g fedt")
        }
        if let protein = MealDiaryDetails.nutrient(viewModel.proteinText) {
            details.append("\(PenDoseDisplayFormatter.profileInput(protein)) g protein")
        }
        return details.joined(separator: " · ")
    }

    @ViewBuilder private var mealSettings: some View {
        let options = dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        options {
            chip("Hurtig", selected: viewModel.mealKind == .fast) { viewModel.mealKind = .fast }
            chip("Normal", selected: viewModel.mealKind == .normal) { viewModel.mealKind = .normal }
            chip("Langsom", selected: viewModel.mealKind == .slow) { viewModel.mealKind = .slow }
        }
        .padding(3)
        .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        let minutes = Int(viewModel.mealKind.durationMinutes)
        let duration = minutes % 60 == 0 ? "\(minutes / 60) timer" : "\(minutes) min"
        let absorption = Text("Optagelse · \(duration)").font(.footnote).foregroundStyle(.secondary)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                absorption
                Spacer(minLength: 0)
                mealTimingControls
            }
            VStack(alignment: .leading, spacing: 4) {
                absorption
                HStack(spacing: 6) { mealTimingControls }
            }
        }
    }

    @ViewBuilder private var expiredPlanActions: some View {
        Button("Spis nu") { viewModel.resolveExpiredPlanEatNow() }
        Button("Vælg ny tid") { viewModel.resolveExpiredPlanNewTime() }
    }

    @ViewBuilder private var mealTimingControls: some View {
        Button { viewModel.shiftPlannedMeal(byMinutes: -5) } label: {
            Image(systemName: "minus").frame(minWidth: 24, minHeight: 24)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Spisetid fem minutter tidligere")
        Text(viewModel.isPlannedMeal
             ? "Om \(max(0, Int((viewModel.plannedDate.timeIntervalSince(viewModel.currentTime) / 60).rounded()))) min"
             : "Spiser nu")
            .font(.subheadline.weight(.medium)).monospacedDigit()
        Button { viewModel.shiftPlannedMeal(byMinutes: 5) } label: {
            Image(systemName: "plus").frame(minWidth: 24, minHeight: 24)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Spisetid fem minutter senere")
    }

    private var insulinCard: some View {
        card {
            if !viewModel.prioritizesLowHelp {
                recommendation
                Divider()
            }
            input("Insulin til registrering", unit: "E", text: $viewModel.insulinToLogText, field: .insulin,
                  accessibilityTitle: "Insulin til registrering, i enheder")
            if viewModel.isReviewCurrent, let details = viewModel.calculationDetails {
                if viewModel.canCopySuggestion, let percent = details.pizzaPercentageNow,
                   let minutes = details.pizzaReminderMinutes {
                    let due = viewModel.currentTime.addingTimeInterval(Double(minutes) * 60)
                    Text("\(percent) % af forslaget nu. Ny vurdering ca. kl. \(due.formatted(date: .omitted, time: .shortened)).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                let difference = details.profileDifferences(mgdl: viewModel.glucoseUnitIsMgdl)
                if difference.ratio != nil || difference.correction != nil {
                    Label("Pen og prognose bruger forskellige faktorer. Se beregningen.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(ConstantsAppColors.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if details.calculation.limitReached, viewModel.canCopySuggestion {
                    Label("Maksimum nået", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(ConstantsAppColors.caution)
                }
            }
            if viewModel.canCopySuggestion, let details = viewModel.calculationDetails, details.cobGrams > 0 {
                Text("Forslaget medregner ca. \(PenDoseDisplayFormatter.number(details.cobGrams, maxDecimals: 1)) g kulhydrat fra tidligere måltider. De registreres ikke igen.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("calculator.combinedCarbohydrates")
            }
            if !startsCartridgeChange, let remaining = viewModel.lowCartridgeAfterEntry {
                Text("Efter denne dosis er der ca. \(PenDoseDisplayFormatter.number(remaining, maxDecimals: 1)) E tilbage i ampullen.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("calculator.cartridgeRemaining")
            }
            if startsCartridgeChange && viewModel.cartridgeAllocationSummary == nil {
                Text("Angiv hele den dosis, du tager, også delen fra den gamle ampul. Fordel derefter mellem ampullerne. Er dosis allerede logget, skal du åbne registreringen i historikken.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("calculator.cartridgeGuidance")
            }
            if startsCartridgeChange || viewModel.canAdjustCartridgeAllocation {
                Button {
                    focusedField = nil
                    cartridgeAllocation = viewModel.cartridgeAllocationRequest()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        if viewModel.cartridgeNeedsReplacement {
                            Text("Ampullen rækker muligvis ikke")
                                .font(.footnote).foregroundStyle(ConstantsAppColors.caution)
                        }
                        Text(viewModel.cartridgeAllocationSummary == nil
                             ? (startsCartridgeChange ? "Fordel mellem ampuller" : "Skift ampul under dosis")
                             : "Ret ampulfordeling")
                        if let summary = viewModel.cartridgeAllocationSummary {
                            Text(summary).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .font(.subheadline)
                .buttonStyle(.plain)
                .foregroundStyle(ConstantsAppColors.accent)
                .disabled(!viewModel.canAdjustCartridgeAllocation)
                .accessibilityIdentifier("calculator.cartridgeAllocation")
            }
        }
    }

    // Only the current, untouched suggestion can be described as automatic.
    // Re-entering the very same number by hand still belongs to the user.
    static func showsAutomaticDose(_ model: PenDoseCalculatorViewModel) -> Bool {
        guard model.usesAutomaticMealDose, model.canCopySuggestion, let units = model.suggestedUnits else { return false }
        return model.insulinToLogText == PenDoseDisplayFormatter.insulinInput(units)
    }

    private var recommendation: some View {
        let automatic = Self.showsAutomaticDose(viewModel)
        let layout = dynamicTypeSize >= .xxLarge || viewModel.showsCombinedInsulinSuggestion
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            HStack(spacing: 4) {
                if viewModel.isCalculating {
                    ProgressView().accessibilityLabel("Beregner forslag")
                } else if viewModel.canCopySuggestion, let suggestion = viewModel.suggestedUnits {
                    let heading = viewModel.showsCombinedInsulinSuggestion
                        ? "Samlet insulinforslag inkl. tidligere mad" : "Forslag nu"
                    VStack(alignment: .leading, spacing: 3) {
                        if automatic && !viewModel.showsCombinedInsulinSuggestion {
                            Label("Forslag udfyldt automatisk", systemImage: "pencil")
                                .accessibilityHint("Ret til den dosis, du faktisk har taget.")
                        } else {
                            Text("\(heading) · \(PenDoseDisplayFormatter.insulinInput(suggestion)) E")
                                .monospacedDigit()
                            if automatic {
                                Text("Udfyldt automatisk").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Intet forslag").foregroundStyle(.secondary)
                }
                Button {
                    focusedField = nil
                    if let details = viewModel.calculationDetails {
                        information = PenDoseInformationSnapshot(details: details, allowed: viewModel.canCopySuggestion,
                            glucoseUnitIsMgdl: viewModel.glucoseUnitIsMgdl)
                    }
                } label: {
                    Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .disabled(viewModel.calculationDetails == nil)
                .accessibilityLabel("Se beregningens grundlag")
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            // A meal can have a zero suggestion. Selection binds to the displayed amount.
            if !automatic, let units = viewModel.suggestedUnits, viewModel.canCopySuggestion,
               viewModel.registration(allowDose: allowProposedRegistration)?.isProposal != true,
               units > 0 || !viewModel.insulinToLogText.isEmpty || !viewModel.carbohydratesText.isEmpty {
                let generation = viewModel.calculationGeneration
                let previous = viewModel.insulinToLogText
                Button {
                    viewModel.copySuggestion(displayedUnits: units, generation: generation, replacing: previous)
                    focusedField = nil
                } label: {
                    Text("Brug forslag").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Kopierer forslaget til insulinfeltet. Du kan rette dosis før registrering.")
            }
        }
    }

    private var suggestionIsBlocked: Bool {
        guard viewModel.isReviewCurrent else { return false }
        switch viewModel.calculation?.safety {
        case .blockedCurrentLow, .blockedForecastLow: return true
        default: return false
        }
    }

    @ViewBuilder private var manualControls: some View {
        Text("Manuel · uden trend").font(.footnote).foregroundStyle(ConstantsAppColors.caution)
        Button("Ny måling") {
            viewModel.selectNewManualMeasurement()
            focusedField = .glucose
        }
        .buttonStyle(.bordered)
        .accessibilityHint("Rydder tallet og sætter tidspunktet til nu")
        .accessibilityIdentifier("calculator.newManualReading")
    }

    @ViewBuilder private var glucoseMetric: some View {
        let details = viewModel.isReviewCurrent ? viewModel.calculationDetails : nil
        let measuredAt = viewModel.glucoseChoice == .manual
            ? viewModel.manualGlucoseDate : viewModel.displayedGlucoseDate
        let age = measuredAt.map {
            "\(max(0, Int(viewModel.currentTime.timeIntervalSince($0) / 60))) min"
        } ?? "—"
        let trend = viewModel.glucoseChoice == .currentCGM && viewModel.glucoseStatusMessage == nil
            ? details?.calculation.measuredTrendMgdl : nil
        let arrow = WatchPenCalculationResponse.trendArrow(trend)
        let glucose = viewModel.glucoseChoice == .manual
            ? details?.glucoseMgdl : viewModel.displayedGlucoseValueMgdl
        let mgdl = viewModel.glucoseUnitIsMgdl
        let value = glucose.map {
            PenDoseDisplayFormatter.number(mgdl ? $0 : $0 / PenBolusCalculator.mgdlPerMmol,
                                           maxDecimals: mgdl ? 0 : 1)
        } ?? "—"
        let caption = "\(mgdl ? "mg/dL" : "mmol/L") · \(age)"
        let display = metric(value + arrow, unit: "", caption: caption)
            .accessibilityLabel("\(viewModel.displayedGlucoseSource), \(value) \(caption)\(arrow)")
        if viewModel.glucoseChoice == .currentCGM && viewModel.glucoseStatusMessage == nil {
            Button {
                viewModel.selectManual()
                focusedField = .glucose
            } label: {
                HStack(spacing: 4) {
                    display
                    Image(systemName: "pencil").font(.caption).foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Indtast selv et målt blodsukker.")
        } else {
            display
        }
    }

    private var insulinMetric: some View {
        let details = viewModel.isReviewCurrent ? viewModel.calculationDetails : nil
        let value = details.map { PenDoseDisplayFormatter.number($0.iobUnits, maxDecimals: 2) } ?? "—"
        return metric(value, unit: "E", caption: "Aktiv insulin")
    }

    private var cobMetric: some View {
        let evidence = viewModel.isReviewCurrent ? viewModel.calculationDetails?.calculation.cobEvidence : nil
        let value = evidence.map { PenDoseDisplayFormatter.number($0.usedGrams, maxDecimals: 1) } ?? "—"
        let caption = evidence.map { PenDoseCOBPresentation.usesCGMEstimate($0) ? "Aktivt kulhydrat · skøn" : "Aktivt kulhydrat" }
        return metric(value, unit: "g", caption: caption ?? "Aktivt kulhydrat")
            .accessibilityLabel(PenDoseCOBPresentation.proposalText(evidence))
            .accessibilityHint(evidence.map(PenDoseCOBPresentation.sourceText) ?? "Aktive kulhydrater")
    }

    private func metric(_ value: String, unit: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.title2.bold()).monospacedDigit()
                if !unit.isEmpty { Text(unit).font(.subheadline.bold()).foregroundStyle(.secondary) }
            }
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var calculationStatus: some View {
        if !viewModel.foodOnly && !viewModel.profile.isConfirmed {
            VStack(alignment: .leading, spacing: 6) {
                Label("Bekræft din doseringsprofil", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ConstantsAppColors.caution)
                NavigationLink("Kontrollér profil") { PenDoseSettingsView() }
                    .buttonStyle(.bordered)
            }
        } else if let message = viewModel.statusMessage {
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: statusIcon)
                    .foregroundStyle(statusColor)
                retryButton
            }
        } else if !viewModel.prioritizesLowHelp, let message = viewModel.suggestionHoldMessage {
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(suggestionIsBlocked ? Color.red : ConstantsAppColors.caution)
                if case .forecastUnchecked = viewModel.calculation?.safety { retryButton }
                if case .eatFirstForecastUnchecked = viewModel.calculation?.safety { retryButton }
            }
        }
    }

    private var logConfirmationTitle: String {
        guard let draft = viewModel.confirmationDraft else { return "Bekræft registrering" }
        if draft.insulinUnits == 0 {
            return "Registrér \(PenDoseDisplayFormatter.carbs(draft.carbohydrateGrams)) g kulhydrat uden insulin?"
        }
        return "Bekræft taget insulin"
    }

    private var confirmationButtonLabel: String {
        guard let draft = viewModel.confirmationDraft, draft.insulinUnits > 0 else { return "Registrér kun mad" }
        return "Jeg har taget \(PenDoseDisplayFormatter.insulinInput(draft.insulinUnits)) E"
    }

    private var retryButton: some View {
        Button("Prøv igen") {
            focusedField = nil
            Task { await viewModel.calculate() }
        }
        .buttonStyle(.bordered)
        .disabled(viewModel.isCalculating || viewModel.isSaving)
    }

    private var statusColor: Color {
        switch viewModel.calculation?.safety {
        case .blockedCurrentLow, .blockedForecastLow: return .red
        case .checked: return viewModel.statusMessage == nil ? .secondary : ConstantsAppColors.caution
        default: return ConstantsAppColors.caution
        }
    }

    private var statusIcon: String {
        if case .checked = viewModel.calculation?.safety, viewModel.statusMessage == nil {
            return "checkmark.shield"
        }
        return "exclamationmark.triangle.fill"
    }

    private var allowProposedRegistration: Bool {
        !startsCartridgeChange && (withoutNewFood || !viewModel.carbohydratesText.isEmpty)
    }

    private var logBar: some View {
        let allowDose = allowProposedRegistration
        let action = viewModel.registration(allowDose: allowDose)
        let food = viewModel.registration(allowDose: false, onlyFood: true)
        return VStack(spacing: 8) {
            calculationStatus
                .disabled(viewModel.isSaving)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action, action.units > 0 {
                Text(viewModel.isLoggingOwnDose
                     ? "Du registrerer din egen dosis. Appen giver aldrig insulin."
                     : "Registrér først, når du har taget dosis. Appen giver aldrig insulin.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                if let action { register(action, allowDose: allowDose) }
            } label: {
                HStack(spacing: 10) {
                    if viewModel.isSaving { ProgressView().tint(.white) }
                    Text(action?.title ?? (viewModel.isCalculating && !viewModel.isSaving ? "Beregner…" : viewModel.logButtonTitle))
                        .font(.headline).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 16))
            .accessibilityIdentifier("calculator.logTreatment")
            .disabled(action == nil || viewModel.isSaving)
            if let food, action?.units != 0 {
                Button(food.title) {
                    register(food, allowDose: false, onlyFood: true)
                }
                .buttonStyle(.borderless)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .accessibilityIdentifier("calculator.logOnlyFood")
            }
        }
        .padding(.horizontal).padding(.vertical, 12)
        .background(.bar)
        .alert("Behandlingen er gemt", isPresented: $showsReminderWarning) {
            Button("OK", action: finishRegistration)
        } message: {
            Text(viewModel.postSaveReminderWarning ?? "Påmindelsen kunne ikke oprettes.")
        }
    }

    private func register(_ action: PenDoseCalculatorViewModel.Registration, allowDose: Bool, onlyFood: Bool = false) {
        focusedField = nil
        switch viewModel.requestRegistration(action, allowDose: allowDose, onlyFood: onlyFood) {
        case .rejected: break
        case .confirm: showsLogConfirmation = true
        case .save: saveConfirmedDraft()
        }
    }

    private func saveConfirmedDraft() {
        Task {
            if await viewModel.confirmLog() {
                if viewModel.postSaveReminderWarning != nil {
                    showsReminderWarning = true
                } else {
                    finishRegistration()
                }
            }
        }
    }

    private func input(_ title: String, unit: String, text: Binding<String>, field: InputField,
                       accessibilityTitle: String? = nil) -> some View {
        let stacked = dynamicTypeSize >= .xxLarge || field == .glucose || text.wrappedValue.count > 5
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(title).font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            let placeholder = field == .insulin ? (viewModel.showsCombinedInsulinSuggestion ? "—" : "0,0")
                : (field == .fat || field == .protein ? "—" : "0")
            quantityField(placeholder, unit: unit, text: text, field: field, accessibilityTitle:
                field == .insulin ? (accessibilityTitle ?? title) : "\(accessibilityTitle ?? title), \(unit)")
                .frame(width: stacked ? nil : amountWidth)
        }
    }

    private func quantityField(_ placeholder: String, unit: String, text: Binding<String>, field: InputField,
                               accessibilityTitle: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .font(field == .insulin ? .title.bold() : .title2.weight(.semibold))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: field)
                .accessibilityLabel(accessibilityTitle)
            Text(unit).font(.headline).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focusedField == field ? Color.accentColor : Color.clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    private func openCamera() {
        focusedField = nil
        keepFoodDraft(viewModel)
        showsFoodCamera = true
    }

    private func openLibrary() {
        focusedField = nil
        showsFavoriteMeals = true
    }

    private func foodActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actions() }
            VStack(spacing: 8) { actions() }
        }
    }

    private func foodAction(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(id)
    }

    private func yesterdayMealButton(_ meal: YesterdayMealShortcut) -> some View {
        Button {
            focusedField = nil
            if viewModel.yesterdayMeal == meal { viewModel.useYesterdayMeal() }
        } label: {
            MealRepeatRow(meal: meal)
        }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("calculator.yesterdayMeal")
            .accessibilityHint("Åbner måltidet fra i går som en kladde. Insulin beregnes på ny, medmindre du selv har indtastet den.")
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? Color(.tertiarySystemGroupedBackground) : .clear,
                            in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct QuickCarbPurpose: View {
    @ObservedObject var viewModel: TreatmentEditorViewModel
    @State private var showsJuice = false

    var body: some View {
        if !viewModel.isCarbohydrateAdviceEntry {
            Toggle("Mod lavt blodsukker", isOn: $viewModel.forLowGlucose)
                .accessibilityIdentifier("carbs.forLow")
        }
        if viewModel.isRescueEntry {
            Text("Tæller med i prognosen. Insulinforslag sættes på pause, mens disse kulhydrater er aktive.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Button {
            showsJuice = true
        } label: {
            Label("Omregn juice fra ml", systemImage: "waterbottle")
        }
        .accessibilityIdentifier("carbs.juice")
        .sheet(isPresented: $showsJuice) { JuiceEntry(grams: $viewModel.enteredValue) }
        if let core = viewModel.historyDataManager { LowHistoryButton(core: core) }
    }
}

private struct JuiceEntry: View {
    @Binding var grams: String
    @Environment(\.dismiss) private var dismiss
    @State private var declaration = UserDefaults.standard.string(forKey: "juice.lastDeclaration") ?? ""
    @State private var millilitres = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    input("Kulhydrat pr. 100 ml", text: $declaration, unit: "g")
                } header: {
                    Text("På flasken")
                } footer: {
                    Text("Tjek den samlede mængde kulhydrat på din juice. Den senest brugte værdi huskes.")
                }
                Section("Jeg har drukket") {
                    input("Juice", text: $millilitres, unit: "ml")
                    if let amount = JuiceLabel(declaration)?.grams(forMillilitres: millilitres) {
                        Button("Brug \(PenDoseDisplayFormatter.carbs(amount)) g kulhydrat") {
                            UserDefaults.standard.set(declaration, forKey: "juice.lastDeclaration")
                            grams = PenDoseDisplayFormatter.carbs(amount)
                            dismiss()
                        }
                        .accessibilityIdentifier("carbs.applyJuice")
                    } else if !millilitres.isEmpty {
                        Text("Tjek kulhydrat og mængde. Indtast højst 1.000 ml.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let volume = JuiceLabel(declaration)?.millilitres(forGrams: grams) {
                    Section("Din indtastning i gram") {
                        Text("\(grams) g kulhydrat svarer til ca. \(Int(volume.rounded())) ml af denne juice.")
                        Text("Registrér kun det, du har drukket. Tryk Gem på den forrige skærm.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Juice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
        }
    }

    private func input(_ title: String, text: Binding<String>, unit: String) -> some View {
        LabeledContent(title) {
            TextField("0", text: text)
                .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                .frame(minWidth: 60, maxWidth: 98)
                .accessibilityLabel(title)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}

private struct CalculatorUpdates: ViewModifier {
    let viewModel: PenDoseCalculatorViewModel
    let coreDataManager: CoreDataManager

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { _ in
                viewModel.refreshYesterdayMeal()
                viewModel.scheduleCalculation()
            }
            .onReceive(NotificationCenter.default.publisher(for: .penDoseSettingsChanged)) { _ in
                viewModel.scheduleCalculation()
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("xDripWalkPlanDidChange"))) { _ in
                viewModel.scheduleCalculation(debounce: false)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                viewModel.refreshYesterdayMeal(force: true)
                viewModel.scheduleCalculation()
            }
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
                viewModel.refreshYesterdayMeal()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification).receive(on: RunLoop.main)) { _ in
                viewModel.refreshYesterdayMeal(force: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: RunLoop.main)) { _ in
                viewModel.refreshYesterdayMeal(force: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSManagedObjectContext.didSaveObjectIDsNotification,
                object: coreDataManager.privateManagedObjectContext).filter { notification in
                    [NSInsertedObjectIDsKey, NSUpdatedObjectIDsKey, NSDeletedObjectIDsKey].contains { key in
                        (notification.userInfo?[key] as? Set<NSManagedObjectID>)?.contains {
                            $0.entity.name == "BgReading" || $0.entity.name == "Sensor"
                        } == true
                    }
                }.receive(on: RunLoop.main)) { _ in
                viewModel.scenarioReadingsDidChange()
            }
            .onReceive(NotificationCenter.default.publisher(for: GlucoseForecastMLManager.modelDidChange)) { _ in
                viewModel.objectWillChange.send()
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name(
                ConstantsNotifications.NotificationIdentifierForBgPostProcessing.bgPostProcessingDidUpdate))) { _ in
                viewModel.scenarioReadingsDidChange()
            }
            .task {
                // Keep the visible age and fixed meal deadline current while this sheet is open.
                // A view-owned task survives ordinary SwiftUI redraws and is cancelled on close.
                viewModel.refreshClock()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(PenDoseCalculatorViewModel.clockInterval))
                    guard !Task.isCancelled else { break }
                    viewModel.refreshClock()
                }
            }
    }
}

/// A read-only view of the same two-hour interval. Neither curve represents an observation.
private struct PenDoseScenarioChart: View {
    let forecast: PenDoseScenarioForecast
    let anchor: Date
    let usesMgdl: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var chartHeight = 88.0

    private let baselineColor = Color.secondary
    private let scenarioColor = ConstantsAppColors.accent
    private let baselineStroke = StrokeStyle(lineWidth: 2, lineCap: .round)
    private let scenarioStroke = StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 4])
    private var end: Date { anchor.addingTimeInterval(120 * 60) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("Prognose").font(.headline)
                Spacer()
                Text(usesMgdl ? "mg/dL" : "mmol/L").font(.caption).foregroundStyle(.secondary)
            }
            Text("Usikkert modelestimat · 2 timer fra målingen kl. \(anchor.formatted(date: .omitted, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            Chart {
                line(forecast.baseline.points, label: "Allerede registreret", color: baselineColor, stroke: baselineStroke)
                if let points = forecast.scenarioPoints {
                    line(points, label: "Med din indtastning", color: scenarioColor, stroke: scenarioStroke)
                }
            }
            .chartXScale(domain: anchor...end)
            .chartYScale(domain: valueRange)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .chartXAxis {
                let ticks = typeSize.isAccessibilitySize ? [anchor, end] : [anchor, anchor.addingTimeInterval(3600), end]
                AxisMarks(values: ticks) { value in
                    AxisValueLabel(anchor: value.index == 0 ? .topLeading : value.index == ticks.count - 1 ? .topTrailing : .top) {
                        if let date = value.as(Date.self) {
                            Text(date, format: .dateTime.hour().minute())
                        }
                    }
                }
            }
            .frame(height: min(chartHeight, 150))
            .accessibilityLabel("Scenarieprognose")
            legend("Allerede registreret", color: baselineColor, stroke: baselineStroke,
                   endpoint: forecast.baseline.points.last)
            if let points = forecast.scenarioPoints {
                legend("Med din indtastning", color: scenarioColor, stroke: scenarioStroke, endpoint: points.last)
                Text("Den nye kurve er en simulering. Prognosetjekket gælder kun det allerede registrerede.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if forecast.scenarioUnavailable {
                Text("Scenariet kan ikke beregnes for din indtastning.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let percent = forecast.slowMealPercentBeyondChart {
                Text("Modellen anslår, at ca. \(percent) % af måltidets kulhydrater optages efter grafens slutning.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let value = forecast.mlReference?.points.last, value.date > anchor {
                let minutes = Int((value.date.timeIntervalSince(anchor) / 60).rounded())
                Text("Personlig prognose uden din indtastning · +\(minutes) min · \(PenDoseDisplayFormatter.glucose(value.glucoseMgdl, mgdl: usesMgdl))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .accessibilityIdentifier("calculator.scenarioForecast")
    }

    private func unitValue(_ mgdl: Double) -> Double {
        usesMgdl ? mgdl : mgdl / PenBolusCalculator.mgdlPerMmol
    }

    private var valueRange: ClosedRange<Double> {
        let values = (forecast.baseline.points + (forecast.scenarioPoints ?? [])).map(\.glucoseMgdl)
        let low = values.min() ?? 80, high = values.max() ?? 180
        // Keep a nearly flat prediction from appearing as a large swing.
        let margin = max(8, (36 - (high - low)) / 2)
        return unitValue(max(0, low - margin))...unitValue(high + margin)
    }

    @ChartContentBuilder
    private func line(_ points: [GlucoseForecastPoint], label: String, color: Color, stroke: StrokeStyle) -> some ChartContent {
        ForEach(points, id: \.date) { point in
            LineMark(x: .value("Tid", point.date), y: .value("Glukose", unitValue(point.glucoseMgdl)),
                     series: .value("Prognose", label))
                .interpolationMethod(.linear)
                .lineStyle(stroke)
                .foregroundStyle(color)
                .accessibilityLabel(label)
        }
    }

    private func legend(_ label: String, color: Color, stroke: StrokeStyle, endpoint: GlucoseForecastPoint?) -> some View {
        let marker = Path { path in
            path.move(to: CGPoint(x: 0, y: 1.5))
            path.addLine(to: CGPoint(x: 22, y: 1.5))
        }
        .stroke(color, style: stroke)
        .frame(width: 22, height: 3)
        .alignmentGuide(.firstTextBaseline) { $0.height + 3 }
        .accessibilityHidden(true)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 7) { marker; Text(label) }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            if let endpoint {
                Text("+120 min · \(PenDoseDisplayFormatter.glucose(endpoint.glucoseMgdl, mgdl: usesMgdl))")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .padding(.leading, typeSize.isAccessibilitySize ? 29 : 0)
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}

/// A copy made at sheet presentation, independent of subsequent readings, drafts and settings.
private struct PenDoseInformationSnapshot: Identifiable {
    let id = UUID()
    let details: PenDoseCalculationDetails
    let allowed: Bool
    let glucoseUnitIsMgdl: Bool
}

private struct PenDoseInformationView: View {
    let snapshot: PenDoseInformationSnapshot
    @ObservedObject var model: PenDoseCalculatorViewModel

    private var showsSuggestion: Bool {
        snapshot.allowed && model.canCopySuggestion &&
            model.calculationDetails?.calculatedAt == snapshot.details.calculatedAt
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Beregnet \(snapshot.details.calculatedAt.formatted(date: .abbreviated, time: .shortened))")
                    if !showsSuggestion {
                        Label(model.suggestionHoldMessage ?? "Se den aktuelle beregning i beregneren.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(ConstantsAppColors.caution)
                    }
                    Text("Prognosetjekket gælder kun registrerede behandlinger. Grafens stiplede kurve viser din kladde.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Grundlag") {
                    if let glucose = snapshot.details.glucoseMgdl {
                        detail("Blodsukker", PenDoseDisplayFormatter.glucose(
                            glucose, mgdl: snapshot.glucoseUnitIsMgdl))
                    }
                    if let measuredAt = snapshot.details.glucoseMeasuredAt {
                        detail("Målt", measuredAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    detail("Aktiv insulin · IOB", "\(PenDoseDisplayFormatter.insulin(snapshot.details.iobUnits)) E")
                    detail("COB fra kurve · som på Home", "\(PenDoseDisplayFormatter.carbs(snapshot.details.curveCOBGrams)) g")
                    if let estimated = snapshot.details.estimatedCOBGrams {
                        detail("CGM-estimeret COB · ikke målt", "\(PenDoseDisplayFormatter.carbs(estimated)) g")
                    }
                    detail("COB brugt i regnestykket", "\(PenDoseDisplayFormatter.carbs(snapshot.details.cobGrams)) g")
                    if let reason = snapshot.details.cobFallbackReason {
                        Text("CGM-estimatet blev ikke brugt: \(PenDoseCOBPresentation.fallbackText(reason)). Kurve-COB blev brugt.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Home viser COB fra måltidskurven. CGM-estimatet er beregnet ud fra glukosemålinger og kan kun sænke COB i denne beregner. Det er ikke en måling af optagelsen.")
                        .font(.footnote).foregroundStyle(.secondary)
                    detail("Nye kulhydrater i regnestykket", "\(PenDoseDisplayFormatter.carbs(snapshot.details.newCarbsGrams)) g")
                }
                Section("Profil ved beregningen") {
                    detail("Kulhydratfaktor", "\(PenDoseDisplayFormatter.profileInput(snapshot.details.carbohydrateRatio)) g/E")
                    detail("Målblodsukker", "\(glucoseNumber(snapshot.details.targetMmol)) \(glucoseUnit)")
                    detail("Korrektionsfaktor", "\(glucoseNumber(snapshot.details.correctionMmolPerUnit)) \(glucoseUnit) pr. E")
                    detail("Pennens trin", "\(PenDoseDisplayFormatter.profileInput(snapshot.details.penStepUnits)) E")
                    detail("Maksimalt forslag", "\(PenDoseDisplayFormatter.profileInput(snapshot.details.maximumUnits)) E")
                }
                let differences = snapshot.details.profileDifferences(mgdl: snapshot.glucoseUnitIsMgdl)
                if differences.ratio != nil || differences.correction != nil {
                    Section("Pen og prognose bruger forskellige værdier") {
                        if let ratio = differences.ratio { detail("Kulhydratfaktor", ratio) }
                        if let correction = differences.correction { detail("Korrektionsfaktor", correction) }
                    }
                }
                if showsSuggestion, let lines = snapshot.details.calculation.lines {
                    Section("Regnestykke") {
                        detail("Kulhydratregning",
                               "(\(PenDoseDisplayFormatter.carbs(snapshot.details.cobGrams)) + \(PenDoseDisplayFormatter.carbs(snapshot.details.newCarbsGrams))) g ÷ \(PenDoseDisplayFormatter.number(snapshot.details.carbohydrateRatio, maxDecimals: 3)) g/E")
                        dose("COB + nye kulhydrater", lines.carbohydratesUnits)
                        if let glucose = snapshot.details.glucoseMgdl {
                            detail("Korrektionsregning",
                                   "(\(glucoseNumber(glucose / PenBolusCalculator.mgdlPerMmol)) − \(glucoseNumber(snapshot.details.targetMmol))) \(glucoseUnit) ÷ \(glucoseNumber(snapshot.details.correctionMmolPerUnit)) \(glucoseUnit)/E")
                        }
                        dose("Korrektion", lines.correctionUnits)
                        detail("Ændringsregning",
                               "\(glucoseNumber(lines.trendUnits * snapshot.details.correctionMmolPerUnit)) \(glucoseUnit) ÷ \(glucoseNumber(snapshot.details.correctionMmolPerUnit)) \(glucoseUnit)/E")
                        if let minutes = snapshot.details.calculation.trendMinutes {
                            dose("Ændring over \(minutes) min", lines.trendUnits)
                        }
                        dose("Aktiv insulin, fratrukket", -lines.insulinOnBoardUnits)
                        dose("Sum før grænser og afrunding", lines.rawUnits)
                        if let suggestion = snapshot.details.calculation.suggestedUnits {
                            dose("Efter grænser og nedrunding", suggestion)
                        }
                        if snapshot.details.calculation.trendWasIntentionallyZero {
                            Text("Ændringsleddet er 0 ved manuelt eller bekræftet gammelt blodsukker.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if snapshot.details.calculation.limitReached {
                            Text("Maksimum nået").foregroundStyle(ConstantsAppColors.caution)
                        }
                        Text("Forslaget begrænses til 0–maksimum og rundes ned til pennens trin.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if showsSuggestion, let percentage = snapshot.details.pizzaPercentageNow {
                    Section("🍕 Fordeling") {
                        detail("Andel nu", "\(percentage) %")
                        if let minutes = snapshot.details.pizzaReminderMinutes {
                            detail("Ny beregning efter", "\(minutes) min")
                        }
                        Text("Påmindelsen lover ingen restdosis.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Resultat") {
                    if showsSuggestion, let suggestion = snapshot.details.suggestedNowUnits {
                        dose("Forslag nu", suggestion)
                    } else {
                        Text("Intet insulinforslag på dette grundlag.")
                    }
                    if let minimum = snapshot.details.calculation.forecastMinimumMgdl {
                        detail("Laveste prognoseværdi", PenDoseDisplayFormatter.glucose(
                            minimum, mgdl: snapshot.glucoseUnitIsMgdl))
                    }
                    Text("Mellemregninger vises afrundet. Forslaget rundes ned til pennens trin. Appen giver aldrig insulin.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Beregning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } }
            }
        }
    }

    private func dose(_ title: String, _ units: Double) -> some View {
        detail(title, "\(PenDoseDisplayFormatter.number(units, maxDecimals: 3)) E")
    }

    private var glucoseUnit: String { snapshot.glucoseUnitIsMgdl ? "mg/dL" : "mmol/L" }

    private func glucoseNumber(_ mmol: Double) -> String {
        PenDoseDisplayFormatter.profileInput(
            snapshot.glucoseUnitIsMgdl ? mmol * PenBolusCalculator.mgdlPerMmol : mmol)
    }

    private func detail(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Wording distinguishes model abstention from an instruction to delay treating a low.
enum CarbohydrateAdvicePresentation {
    static func message(_ result: CarbohydrateAdviceResult) -> String {
        switch result.status {
        case .noRisk: return "Intet forebyggende gramestimat i denne beregning."
        case .estimated: return "Vejledende estimat: \(result.grams.map(String.init) ?? "—") g hurtige kulhydrater nu. Prognosen ser 30 minutter frem."
        case .currentLow: return "Intet forebyggende skøn ved lavt blodsukker. Følg din aftalte plan."
        case .tooSoon: return "Faldet er for tæt på til et gramforslag. Følg din plan ved risiko for lavt blodsukker."
        case .aboveModelLimit: return "Skønnet er uden for modellens grænse. Følg din plan ved risiko for lavt blodsukker."
        case .recentCarbs: return "Virkningen af de seneste hurtige kulhydrater er usikker. Intet nyt skøn. Følg din plan ved lavt blodsukker."
        case .missingData: return "Kan ikke estimere hurtige kulhydrater med de aktuelle data."
        case .manualGlucose: return "Kulhydratestimatet kræver frisk CGM med trend."
        }
    }
}

/// Show how the total was obtained without turning the calculator into an ingredient editor.
private struct MealWeightSourceView: View {
    let food: FoodPortion
    let reused: Bool

    @ViewBuilder var body: some View {
        if food.parts.contains(where: { $0.aiNutrition == true }) {
            Label("Kulhydrat er et AI-skøn. Kontrollér mængden.", systemImage: "exclamationmark.triangle")
                .font(.footnote.weight(.medium)).foregroundStyle(.orange)
                .accessibilityIdentifier("calculator.nutritionEstimate")
        } else if let origin = food.packageSource, food.correctedGrams == nil {
            Text(verbatim: origin.title).font(.footnote).foregroundStyle(.secondary)
        }
        if food.correctedGrams != nil {
            Text("Kulhydrat rettet manuelt").font(.footnote).foregroundStyle(.secondary)
        } else if food.parts.contains(where: { $0.source != nil }) {
            Group {
                if food.parts.count == 1, let origin = food.parts.first?.source {
                    Text(verbatim: (reused ? "Gemt portion · " : "") + origin.rawValue)
                } else {
                    DisclosureGroup(reused ? "Mængder i den gemte portion" : "Sådan er mængderne fundet") {
                        ForEach(Array(food.parts.enumerated()), id: \.offset) { _, part in
                            Text(verbatim: part.name + " · " + (part.source?.rawValue ?? "Kilde ukendt"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .font(.footnote).foregroundStyle(.secondary)
            .accessibilityIdentifier("calculator.mealWeightSource")
        }
    }
}
