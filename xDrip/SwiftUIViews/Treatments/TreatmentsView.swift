//
//  TreatmentsView.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI
import Combine
import UserNotifications

/// Owns the treatment list model and presents the add/edit sheet.
struct TreatmentsView: View {
    // MARK: - private properties

    @StateObject private var viewModel: TreatmentsViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    @State private var treatmentEditorState: TreatmentEditorState?
    @State private var showsPenCalculator = false
    @State private var bolusReceipt: String?
    @State private var foodDraft: PenDoseCalculatorViewModel?
    @State private var calculatorReminderMealUUID: String?
    @State private var mealNotice: String?
    @State private var basalNotice: String?
    @State private var openingMealReminder: (uuid: String, pizza: Bool)?
    @State private var editorIsVisible = false
    @State private var calculatorIsVisible = false
    // Dismissing a read-error notice must not immediately recreate the same notice.
    @State private var unavailableMealUUID: String?
    @State private var basalReadFailed = false

    // MARK: - initialization

    init(coreDataManager: CoreDataManager) {
        _viewModel = StateObject(wrappedValue: TreatmentsViewModel(coreDataManager: coreDataManager))
    }

    // MARK: - SwiftUI views

    var body: some View {
        TreatmentsListView(
            viewModel: viewModel,
            onAddTreatment: {
                treatmentEditorState = .add
            },
            onQuickCarbs: { grams in
                treatmentEditorState = .quickCarbs(grams)
            },
            onPenCalculator: {
                calculatorReminderMealUUID = nil
                showsPenCalculator = true
            },
            onRepeatMeal: openDiaryMeal,
            onSelectTreatment: { treatment in
                treatmentEditorState = .edit(treatment)
            }
        )
        .sheet(item: $treatmentEditorState, onDismiss: reminderPresentationFinished) { editorState in
            TreatmentEditorContainerView(
                coreDataManager: viewModel.coreDataManager,
                editorState: editorState,
                onSave: {
                    viewModel.reloadTreatments()
                    treatmentEditorState = nil
                },
                onCancel: {
                    treatmentEditorState = nil
                }
            )
            .onAppear {
                editorIsVisible = true
                if case .edit(let meal) = editorState {
                    acknowledgeMealPresentation(uuid: meal.localTreatmentUUID, pizza: false)
                } else if case .basal = editorState {
                    _ = BasalReminderScheduler.consumePendingOpen()
                }
            }
            .onDisappear { editorIsVisible = false }
        }
        .sheet(isPresented: $showsPenCalculator, onDismiss: {
            calculatorReminderMealUUID = nil
            foodDraft = nil
            reminderPresentationFinished()
        }) {
            PenDoseCalculatorScreen(coreDataManager: viewModel.coreDataManager,
                reminderMealUUID: calculatorReminderMealUUID,
                viewModel: calculatorReminderMealUUID == nil ? foodDraft : nil,
                keepFoodDraft: { foodDraft = $0 },
                onReceipt: { bolusReceipt = $0 },
                onSave: {
                    viewModel.reloadTreatments()
                    showsPenCalculator = false
                },
                onCancel: { showsPenCalculator = false })
                .onAppear {
                    calculatorIsVisible = true
                    acknowledgeMealPresentation(uuid: calculatorReminderMealUUID, pizza: true)
                }
                .onDisappear { calculatorIsVisible = false }
        }
        .modifier(BolusReceiptBanner(message: $bolusReceipt, blocked: showsPenCalculator || calculatorIsVisible))
        .onAppear {
            isVisible = true
            openPendingReminders()
        }
        .onDisappear { isVisible = false }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                unavailableMealUUID = nil
                basalReadFailed = false
                openPendingReminders(phase: phase)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PlannedMealReminder.openRequested)) { _ in
            unavailableMealUUID = nil
            openPendingReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: PizzaSplitReminder.openRequested)) { _ in
            unavailableMealUUID = nil
            openPendingReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: BasalReminderScheduler.openRequested)) { _ in
            basalReadFailed = false
            openPendingReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            unavailableMealUUID = nil
            basalReadFailed = false
            openPendingReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { _ in
            unavailableMealUUID = nil
            basalReadFailed = false
            openPendingReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: MealPlanReminderCoordinator.presentationDidDismiss)) { _ in
            openPendingReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: MealReminderIssueCenter.reported)) { notification in
            mealNotice = notification.object as? String
        }
        .alert("Måltidsplan", isPresented: Binding(
            get: { mealNotice != nil },
            set: { if !$0 { mealNotice = nil } }
        )) {
            Button("OK") { mealNotice = nil }
        } message: {
            Text(mealNotice ?? "")
        }
        .alert("Basal", isPresented: Binding(
            get: { basalNotice != nil },
            set: { if !$0 { basalNotice = nil } }
        )) {
            Button("OK") { basalNotice = nil }
        } message: {
            Text(basalNotice ?? "")
        }
    }

    private func openDiaryMeal(_ item: MealDiaryDay.Item) -> Bool {
        guard isVisible, scenePhase == .active, !showsPenCalculator, treatmentEditorState == nil,
              openingMealReminder == nil, mealNotice == nil, basalNotice == nil,
              let entry = viewModel.diaryEntryForReuse(item) else { return false }
        let draft = PenDoseCalculatorViewModel(coreDataManager: viewModel.coreDataManager,
            offerMealDose: true, enablesCarbohydrateAdvice: true, foodOnly: true)
        guard draft.useDiaryMeal(entry) else { return false }
        foodDraft = draft
        calculatorReminderMealUUID = nil
        showsPenCalculator = true
        return true
    }

    private func acknowledgeMealPresentation(uuid: String?, pizza: Bool) {
        guard let request = openingMealReminder, request.uuid == uuid, request.pizza == pizza else { return }
        if pizza { PizzaSplitReminder.clearPendingOpenUUID(request.uuid) }
        else { PlannedMealReminder.clearPendingOpenUUID(request.uuid) }
        openingMealReminder = nil
    }

    private func reminderPresentationFinished() {
        openingMealReminder = nil
        openPendingReminders()
        MealPlanReminderCoordinator.presentationFinished()
    }

    private func openPendingReminders(phase: ScenePhase? = nil) {
        guard isVisible, (phase ?? scenePhase) == .active else { return }
        // Install the dismissal observation before checking our SwiftUI modal bindings.
        let hasPresentedController = MealPlanReminderCoordinator.hasPresentedController
        // Repeated taps for an already open destination leave its draft untouched.
        if editorIsVisible, let uuid = PlannedMealReminder.pendingOpenUUID,
           case .edit(let meal) = treatmentEditorState, meal.localTreatmentUUID == uuid {
            PlannedMealReminder.clearPendingOpenUUID(uuid)
        }
        if calculatorIsVisible, let uuid = PizzaSplitReminder.pendingOpenUUID,
           calculatorReminderMealUUID == uuid {
            PizzaSplitReminder.clearPendingOpenUUID(uuid)
        }
        if editorIsVisible, case .basal = treatmentEditorState {
            _ = BasalReminderScheduler.consumePendingOpen()
        }
        guard treatmentEditorState == nil, !showsPenCalculator,
              mealNotice == nil, basalNotice == nil, !hasPresentedController else { return }
        if let uuid = PlannedMealReminder.pendingOpenUUID {
            guard uuid != unavailableMealUUID else { return }
            openMealReminder(uuid: uuid, pizza: false)
        } else if let uuid = PizzaSplitReminder.pendingOpenUUID {
            guard uuid != unavailableMealUUID else { return }
            openMealReminder(uuid: uuid, pizza: true)
        } else {
            openRequestedBasal()
        }
    }

    private func openMealReminder(uuid: String, pizza: Bool) {
        MealPlanReminderCoordinator.deliverOpenRequest(coreDataManager: viewModel.coreDataManager,
            uuid: uuid, pizza: pizza,
            canPresent: !MealPlanReminderCoordinator.hasPresentedController,
            present: { destination in
                switch destination {
                case .plannedMeal(let meal):
                    openingMealReminder = (uuid, false)
                    treatmentEditorState = .edit(meal)
                case .pizza(let uuid):
                    openingMealReminder = (uuid, true)
                    calculatorReminderMealUUID = uuid
                    showsPenCalculator = true
                case .notice(let message):
                    mealNotice = message
                case .unavailable:
                    unavailableMealUUID = uuid
                    mealNotice = "Måltidsstatus kunne ikke læses. Påmindelsen er bevaret; prøv igen, når appen er klar."
                }
            }, consume: { handledUUID in
                if pizza { PizzaSplitReminder.clearPendingOpenUUID(handledUUID) }
                else { PlannedMealReminder.clearPendingOpenUUID(handledUUID) }
            })
    }

    private func openRequestedBasal() {
        guard BasalReminderScheduler.hasPendingOpen, !basalReadFailed,
              treatmentEditorState == nil, !showsPenCalculator else { return }
        switch BasalReminderScheduler.preparePendingOpen(coreDataManager: viewModel.coreDataManager) {
        case .unavailable:
            basalReadFailed = true
            basalNotice = "Seneste registrerede basal kunne ikke læses. Prøv igen."
        case .recorded(let injection):
            _ = BasalReminderScheduler.consumePendingOpen()
            let time = injection.date.formatted(date: .abbreviated, time: .shortened)
            basalNotice = "Der er allerede registreret basal \(time). \(injection.historyText)."
        case .expired:
            _ = BasalReminderScheduler.consumePendingOpen()
            basalNotice = "Påmindelsen gælder ikke længere. Kontrollér registreringerne i Historik."
        case .draft:
            // Keep the durable request until the actual editor appears.
            treatmentEditorState = .basal
        }
    }
}

/// Displays treatments for one day with the persisted treatment filters.
struct TreatmentsListView: View {
    // MARK: - private properties

    @ObservedObject var viewModel: TreatmentsViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showScrollToTopButton = false
    @State private var pendingLocalDeletion: TreatmentSnapshot?
    @State private var namingMeal: TreatmentSnapshot?
    @State private var proposedName = ""
    @State private var nameSaveFailed = false
    @State private var photoRemovalFailed = false
    @State private var reuseFailed = false
    private let topScrollAnchorID = "treatmentsTop"
    private let scrollToTopButtonThresholdIndex = 4

    let onAddTreatment: () -> Void
    let onQuickCarbs: (Double) -> Void
    let onPenCalculator: () -> Void
    let onRepeatMeal: (MealDiaryDay.Item) -> Bool
    let onSelectTreatment: (TreatmentSnapshot) -> Void

    // MARK: - SwiftUI views

    var body: some View {
        ScrollViewReader { scrollProxy in
            ZStack(alignment: .bottomTrailing) {
                GeometryReader { geometry in
                    if IPadLayoutClass.resolve(
                        isPad: UIDevice.current.userInterfaceIdiom == .pad,
                        width: geometry.size.width,
                        usesAccessibilityText: dynamicTypeSize.isAccessibilitySize
                    ) != .compact {
                        ipadContent
                    } else {
                        phoneContent
                    }
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())

                if showScrollToTopButton, viewModel.mealDiary == nil {
                    Button {
                        withAnimation {
                            if !dynamicTypeSize.isAccessibilitySize, let firstTreatment = viewModel.filteredTreatments.first {
                                scrollProxy.scrollTo(firstTreatment.objectID, anchor: .top)
                            } else {
                                scrollProxy.scrollTo(topScrollAnchorID, anchor: .top)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ConstantsAppColors.accent)
                            .frame(width: 48, height: 48)
                            .background(Color(.secondarySystemGroupedBackground), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 4)
                    .padding(.trailing, 20)
                    .padding(.bottom, 20)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: showScrollToTopButton)
            .navigationTitle(Texts_TreatmentsView.treatmentsTitle)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    OnlineHelpButton(topic: .treatments)

                    NavigationLink {
                        PenDoseSettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Doseringsprofil")

                    Button(action: onAddTreatment) {
                        Image(systemName: "plus")
                    }
                    .tint(ConstantsAppColors.toolbarAction)
                    .accessibilityLabel("Ny registrering")
                }
            }
            .onAppear {
                viewModel.initializeViewIfNeeded()
            }
            .onReceive(Publishers.MergeMany([
                UIApplication.didBecomeActiveNotification,
                UIApplication.significantTimeChangeNotification,
                .NSCalendarDayChanged,
                .NSSystemTimeZoneDidChange
            ].map { NotificationCenter.default.publisher(for: $0) }).receive(on: RunLoop.main)) { _ in
                viewModel.handleCurrentDayChanged()
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)
            ) { _ in
                viewModel.handleUserDefaultsDidChange()
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .coreDataContextSaveFailed).receive(on: RunLoop.main)
            ) { notification in
                viewModel.handlePersistenceFailure(in: notification.object as AnyObject?)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: TherapyMetricsManager.changed).receive(on: RunLoop.main)
            ) { _ in
                viewModel.handleTherapyMetricsChanged()
            }
        }
    }

    private var phoneContent: some View {
        VStack(spacing: 8) {
            if !dynamicTypeSize.isAccessibilitySize {
                historyHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            treatmentList(horizontalPadding: 16)
        }
    }

    private var historyHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            controlsCard
            if let diary = viewModel.mealDiary {
                diaryTotal(diary)
            } else {
                registrationActions
            }
        }
    }

    // The calendar only changes the list. Neither shortcut backdates a new entry.
    private var registrationHeading: some View {
        Text("Registrér nu")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private var registrationActions: some View {
        VStack(alignment: .leading, spacing: 4) {
            registrationHeading.padding(.leading, 8)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    quickCarbohydrateButton.fixedSize(horizontal: true, vertical: false)
                    penCalculatorButton.fixedSize(horizontal: true, vertical: false)
                }
                VStack(spacing: 6) {
                    quickCarbohydrateButton
                    penCalculatorButton
                }
            }
        }
    }

    private func diaryTotal(_ diary: MealDiaryDay) -> some View {
        let layout = dynamicTypeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kulhydrat i alt").font(.caption).foregroundStyle(.secondary)
                Text(diary.carbs.map { "\(PenDoseDisplayFormatter.carbs($0)) g" } ?? "–")
                    .font(.title3.weight(.semibold)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                registrationHeading
                penCalculatorButton
            }
        }
        .padding(.leading, 8)
    }

    private var ipadContent: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 16) {
                historyHeader

                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        viewModel.selectedDateDayName,
                        systemImage: "calendar"
                    )
                    .font(.headline)

                    if viewModel.dayReadStatus == .loaded {
                        Text(String(format: Texts_TreatmentsView.recordsCount, viewModel.filteredTreatments.count))
                            .font(.subheadline)
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Spacer()
            }
            .frame(width: 310)

            treatmentList(horizontalPadding: 0)
                .frame(maxWidth: 920)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private var controlsCard: some View {
        VStack(spacing: 8) {
            Picker("Vis historik", selection: Binding(
                get: { viewModel.mealDiary != nil }, set: viewModel.showMealDiary
            )) {
                Text("Behandlinger").tag(false)
                Text("Maddagbog").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("history.mode")
            TreatmentsControlsCard(viewModel: viewModel)
        }
        .id(topScrollAnchorID)
        .onAppear { showScrollToTopButton = false }
    }

    @ViewBuilder private var quickCarbohydrateButton: some View {
        if let amount = UserDefaults.standard.quickCarbohydrateGrams {
            Button { onQuickCarbs(amount) } label: {
                quickCarbohydrateLabel(detail: "\(GlucoseForecastSettingsInput.displayNumber(amount)) g")
            }
            .buttonStyle(.plain)
            .accessibilityHint("Åbner en registrering, som du kan rette før gemning")
        } else {
            NavigationLink {
                TreatmentSettingsView()
            } label: {
                quickCarbohydrateLabel(detail: HistoryText.setGrams)
            }
            .buttonStyle(.plain)
        }
    }

    private func quickCarbohydrateLabel(detail: String) -> some View {
        let title = Text("🍭 " + HistoryText.quickCarbs).fontWeight(.semibold)
        let amount = Text(detail).foregroundStyle(.secondary).monospacedDigit()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title.fixedSize()
                Spacer(minLength: 0)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                title
                amount
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var penCalculatorButton: some View {
        Button(action: onPenCalculator) {
            Label(RootHomeText.label("homeCalculator", "Calculator"), systemImage: "plus.forwardslash.minus")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(ConstantsAppColors.accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func treatmentList(horizontalPadding: CGFloat) -> some View {
        List {
            if dynamicTypeSize.isAccessibilitySize {
                historyHeader
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if viewModel.dayReadStatus != .loaded {
                VStack(alignment: .leading, spacing: 6) {
                    if viewModel.dayReadStatus == .uncertainWrite {
                        Label("Seneste lagring er usikker. Genåbn xDrip, og kontrollér Historik.",
                              systemImage: "exclamationmark.triangle")
                    } else {
                        if viewModel.dayReadStatus == .failed {
                            Label("Historik kunne ikke hentes", systemImage: "exclamationmark.triangle")
                        } else {
                            Label("Afventer lagring", systemImage: "clock")
                        }
                        Button("Prøv igen", action: viewModel.reloadTreatments)
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                    }
                }
                .listRowBackground(Color.clear)
            } else if let diary = viewModel.mealDiary {
                diarySections(diary)
            } else if !viewModel.filteredTreatments.isEmpty {
                ForEach(Array(viewModel.filteredTreatments.enumerated()), id: \.element.objectID) { index, treatment in
                    treatmentRow(for: treatment, at: index)
                        .id(treatment.objectID)
                        .onAppear {
                            if index == 0 {
                                showScrollToTopButton = false
                            } else if index >= scrollToTopButtonThresholdIndex {
                                showScrollToTopButton = true
                            }
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if treatment.canNameMeal {
                                Button {
                                    beginNaming(treatment)
                                } label: {
                                    Label(treatment.mealName == nil ? "Giv navn" : "Ret navn", systemImage: "pencil")
                                }.tint(.accentColor)
                            }
                            if treatment.mealThumbnail != nil {
                                Button {
                                    photoRemovalFailed = !viewModel.removeMealPhoto(treatment)
                                } label: {
                                    Label("Fjern foto", systemImage: "photo.badge.minus")
                                }.tint(.orange)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !treatment.isHealthKitImported {
                                Button(role: .destructive) {
                                    if treatment.requiresDeletionConfirmation {
                                        pendingLocalDeletion = treatment
                                    } else {
                                        viewModel.deleteTreatment(treatment)
                                    }
                                } label: {
                                    Label(Texts_Common.delete, systemImage: "trash")
                                }
                                .tint(.red)
                            }
                        }
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))
            } else if viewModel.hiddenByFilters == 0 {
                Text(Texts_TreatmentsView.noTreatmentsToShow)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .padding(.horizontal, horizontalPadding)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .alert("Måltidet kunne ikke genbruges", isPresented: $reuseFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Kontrollér den opdaterede maddagbog, og prøv igen. Der er ikke registreret noget.")
        }
        .confirmationDialog("Slet denne behandling?", isPresented: Binding(
            get: { pendingLocalDeletion != nil },
            set: { if !$0 { pendingLocalDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Slet behandling", role: .destructive) {
                if let pendingLocalDeletion { viewModel.deleteTreatment(pendingLocalDeletion) }
                pendingLocalDeletion = nil
            }
        } message: {
            Text(pendingLocalDeletion?.deletionDescription ?? "")
        }
        .alert("Måltidets navn", isPresented: Binding(
            get: { namingMeal != nil }, set: { if !$0 { namingMeal = nil } }
        ), presenting: namingMeal) { meal in
            TextField("Fx rugbrød med ost", text: $proposedName)
            Button("Annuller", role: .cancel) {}
            Button("Gem navn") {
                nameSaveFailed = !viewModel.nameMeal(meal, name: proposedName)
            }.disabled(MealPlanMetadata.displayName(proposedName) == nil)
        } message: { meal in
            Text("Kl. \(meal.timeString) · \(PenDoseDisplayFormatter.carbs(meal.rawValue)) g kulhydrat")
        }
        .alert("Fotoet kunne ikke fjernes", isPresented: $photoRemovalFailed) {
            Button("OK", role: .cancel) {}
        }
        .alert("Navnet kunne ikke gemmes", isPresented: $nameSaveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Genåbn historikken. Behandlingen er uændret.")
        }
        .alert("Lagring usikker", isPresented: Binding(
            get: { viewModel.deletionFailureMessage != nil },
            set: { if !$0 { viewModel.deletionFailureMessage = nil } }
        )) {
            Button("OK", role: .cancel) { viewModel.deletionFailureMessage = nil }
        } message: {
            Text(viewModel.deletionFailureMessage ?? "Kontrollér behandlingshistorikken.")
        }
    }

    @ViewBuilder private func diarySections(_ diary: MealDiaryDay) -> some View {
        if diary.groups.isEmpty {
            Label("Ingen måltider registreret denne dag", systemImage: "fork.knife")
                .foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
        }
        ForEach(diary.groups) { group in
            Section {
                ForEach(group.items) { item in
                    DiaryMealRow(item: item, onRepeat: {
                        guard onRepeatMeal(item) else {
                            viewModel.reloadTreatments()
                            reuseFailed = true
                            return
                        }
                    }, onName: { beginNaming(item.treatment) })
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))
            } header: {
                let layout = dynamicTypeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(group.id.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(PenDoseDisplayFormatter.carbs(group.carbs)) g kulhydrat")
                        .font(.subheadline.monospacedDigit()).layoutPriority(1)
                }
                .textCase(nil)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func beginNaming(_ treatment: TreatmentSnapshot) {
        proposedName = treatment.mealName ?? ""
        namingMeal = treatment
    }

    @ViewBuilder private func treatmentRow(for treatment: TreatmentSnapshot, at index: Int) -> some View {
        // Only use a neighbour when the persisted meal/bolus link was verified by the model.
        let linked = viewModel.mealContinuations.contains(treatment.objectID)
        let rows = viewModel.filteredTreatments
        let mealName = linked && treatment.treatmentType == .Insulin && index > 0
            && rows.indices.contains(index) && rows[index].objectID == treatment.objectID
            ? rows[index - 1].mealName : nil
        let row = TreatmentRowView(treatment: treatment, continuesMeal: linked, linkedMealName: mealName)
        if treatment.isEditable {
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                            : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button {
                    onSelectTreatment(treatment)
                } label: {
                    row
                }
                .buttonStyle(.plain)
                if treatment.canNameMeal, treatment.mealName == nil {
                    Button("Giv navn") { beginNaming(treatment) }
                        .buttonStyle(.borderless).font(.footnote.weight(.medium))
                        .fixedSize().frame(minHeight: 44)
                }
            }
        } else {
            row
        }
    }
}

private struct DiaryMealRow: View {
    let item: MealDiaryDay.Item
    let onRepeat: () -> Void
    let onName: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsDetails = false

    private var meal: TreatmentSnapshot { item.treatment }
    private var hasDetails: Bool {
        item.food != nil || item.fatGrams != nil || item.proteinGrams != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasDetails {
                DisclosureGroup(isExpanded: $showsDetails) {
                    if let food = item.food {
                        ForEach(food.parts.indices, id: \.self) { index in
                            let part = food.parts[index]
                            LabeledContent {
                                Text(verbatim: quantity(part))
                            } label: {
                                Text(verbatim: MealPlanMetadata.displayName(part.name) ?? "Vare \(index + 1)")
                            }
                        }
                    }
                    if let grams = item.proteinGrams {
                        LabeledContent("Protein", value: "\(PenDoseDisplayFormatter.carbs(grams)) g")
                    }
                    if let grams = item.fatGrams {
                        LabeledContent("Fedt", value: "\(PenDoseDisplayFormatter.carbs(grams)) g")
                    }
                } label: {
                    summary.accessibilityHint("Vis ingredienser og næringsindhold")
                }
            } else {
                summary
            }
            if meal.awaitingNightscout { pendingNightscoutLabel }
            if item.canReuse || meal.canNameMeal {
                let layout = dynamicTypeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if item.canReuse {
                        Button(action: onRepeat) {
                            Label(item.food?.estimateLabel == nil ? "Brug igen" : "Godkend skøn",
                                  systemImage: "arrow.uturn.forward")
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .background(Color.accentColor.opacity(0.13), in: Capsule())
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint("Åbner måltidet som en ny kladde i beregneren uden tidligere insulin.")
                    }
                    if meal.canNameMeal {
                        Button(action: onName) {
                            Text(meal.mealName == nil ? "Giv navn" : "Ret navn")
                                .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private var summary: some View {
        let preview = portionPreview
        let name = meal.mealName ?? (meal.mealKind == .fast ? "Hurtige kulhydrater" : nil)
        let layout = dynamicTypeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                Text("Kl. \(meal.timeString)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(PenDoseDisplayFormatter.carbs(meal.rawValue)) g kulhydrat")
                    .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.accentColor)
                    .layoutPriority(1)
            }
            HStack(alignment: .top, spacing: 10) {
                MealThumbnail(data: meal.mealThumbnail)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: name ?? preview ?? "Måltid uden navn").font(.headline)
                    if let preview, name != nil, !showsDetails {
                        Text(verbatim: preview).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                    if let estimate = item.food?.estimateLabel {
                        Text(verbatim: estimate).font(.footnote.weight(.medium)).foregroundStyle(.orange)
                    }
                    if item.isOriginalPortion {
                        Label("Kulhydrat rettet. Detaljer viser den oprindelige portion.", systemImage: "pencil")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if item.food?.correctedGrams != nil {
                        Label("Rettet kulhydrattal", systemImage: "pencil")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // Amounts describe the logged food. Even after a correction, the total above
    // always comes from the treatment, never a sum or today's favorite.
    private var portionPreview: String? {
        guard let parts = item.food?.parts, !parts.isEmpty else { return nil }
        let first = parts.prefix(2).enumerated().map { index, part in
            let amount = quantity(part)
            let name = MealPlanMetadata.displayName(part.name)
            if parts.count == 1, name == nil || name == meal.mealName {
                return part.basis.unit == .portion ? amount : "Portion · " + amount
            }
            return amount + " " + (name ?? "vare \(index + 1)")
        }
        let remaining = parts.count - first.count
        return first.joined(separator: " · ") + (remaining > 0 ? " · +\(remaining)" : "")
    }

    private func quantity(_ part: FoodPortion.Part) -> String {
        let unit = part.basis.unit == .portion && part.quantity != 1 ? "portioner" : part.basis.unit.rawValue
        return "\(PenDoseDisplayFormatter.carbs(part.quantity)) \(unit)"
    }
}

private enum HistoryText {
    private static func label(_ key: String, _ fallback: String) -> String {
        NSLocalizedString(key, tableName: "Treatments", bundle: .main, value: fallback, comment: "Treatment history")
    }

    static let quickCarbs = label("treatments_quickCarbs", "Fast carbs")
    static let setGrams = label("treatments_setGrams", "Set grams")
    static let hidden = label("treatments_hidden", "Filter · %ld hidden")
    static let showAll = label("treatments_showAll", "Show all")
    static let allVisible = label("treatments_allVisible", "Showing all")
    static let resumeFilters = label("treatments_resumeFilters", "Apply filters")
    static let mealBolus = label("treatments_mealBolus", "Meal bolus")
}

/// Day shortcuts and the calendar share one selection. Filters remain active when switching days.
private struct TreatmentsControlsCard: View {
    @ObservedObject var viewModel: TreatmentsViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            dateAndFilters
            if viewModel.dayReadStatus == .loaded, viewModel.mealDiary == nil, viewModel.hiddenByFilters > 0 {
                Divider()
                Button(action: viewModel.toggleShowAllForDay) {
                    let all = viewModel.showingAllForDay
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text(all ? HistoryText.allVisible : String(format: HistoryText.hidden, viewModel.hiddenByFilters))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(all ? HistoryText.resumeFilters : HistoryText.showAll)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.accentColor)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var dateAndFilters: some View {
        let layout = dynamicTypeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            HStack(spacing: 4) {
                dayButton(Texts_Common.today, date: viewModel.recentDay(daysAgo: 0))
                dayButton(Texts_TreatmentsView.yesterday, date: viewModel.recentDay(daysAgo: 1))
            }
            HStack(spacing: 4) {
                DatePicker(Texts_BgReadings.date, selection: Binding(
                    get: { viewModel.selectedDate }, set: viewModel.selectedDateChanged
                ), in: ...latestSelectableDate, displayedComponents: .date)
                .labelsHidden()
                .accessibilityLabel(Texts_BgReadings.date)
                .id(viewModel.datePickerReset)
                .frame(maxWidth: .infinity, alignment: .trailing)

                if viewModel.mealDiary == nil {
                    filtersMenu
                }
            }
        }
    }

    private var filtersMenu: some View {
        Menu {
            filter(Texts_TreatmentsView.insulin, selected: viewModel.showBolusTreatments, action: viewModel.toggleBolusFilter)
            filter(Texts_TreatmentsView.smallBolus, selected: viewModel.showSmallBolusTreatments, action: viewModel.toggleSmallBolusFilter)
                .disabled(!viewModel.showBolusTreatments)
            filter(Texts_TreatmentsView.carbs, selected: viewModel.showCarbsTreatments, action: viewModel.toggleCarbsFilter)
            filter(Texts_TreatmentsView.bgCheck, selected: viewModel.showBgCheckTreatments, action: viewModel.toggleBgCheckFilter)
            filter(Texts_TreatmentsView.notes, selected: viewModel.showNoteTreatments, action: viewModel.toggleNoteFilter)
            filter(Texts_TreatmentsView.basalInjection, selected: viewModel.showBasalInjectionTreatments, action: viewModel.toggleBasalInjectionFilter)
            if viewModel.showBasalFilter {
                filter(Texts_TreatmentsView.basalRate, selected: viewModel.showBasalTreatments, action: viewModel.toggleBasalFilter)
            }
        } label: {
            Image(systemName: viewModel.hiddenByFilters > 0 && !viewModel.showingAllForDay
                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(Texts_TreatmentsView.filterTreatmentsLabel)
    }

    private func dayButton(_ title: String, date: Date) -> some View {
        let selected = viewModel.selectedDate == date
        return Button {
            if !selected { viewModel.selectedDateChanged(date) }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .bold : .regular))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor.opacity(0.18) : Color.clear, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func filter(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { selected }, set: { _ in action() }))
    }

    private var latestSelectableDate: Date {
        Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Date().toMidnight()) ?? Date()
    }
}

/// No notification permission prompt. Read the system schedule only for open plans.
private struct PlannedMealStatus: View {
    let uuid: String
    let mealDate: Date
    @State private var next: PlannedMealReminder.Notice?
    @State private var limitation: String?
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let next {
                let title = next.followup ? "Har du spist?" : "Tid til at spise"
                let day: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(next.due) ? .omitted : .abbreviated
                Text("Næste · \(title) · \(next.due.formatted(date: day, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
            if let limitation {
                Label(limitation, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .font(.footnote)
        .onReceive(NotificationCenter.default.publisher(for: PlannedMealReminder.scheduleChanged)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in revision += 1 }
        .task(id: revision) {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            let pending = await center.pendingNotificationRequests()
            guard !Task.isCancelled else { return }
            limitation = PlannedMealReminder.restriction(settings.authorizationStatus,
                alerts: settings.alertSetting, sound: settings.soundSetting)
            next = PlannedMealReminder.next(uuid: uuid, mealDate: mealDate, pending: pending, now: Date())
            if let due = next?.due {
                do { try await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow) + 0.1)) }
                catch { return }
                revision += 1
            }
        }
    }
}

@MainActor private var pendingNightscoutLabel: some View {
    Label("Gemt lokalt · Afventer Nightscout", systemImage: "clock")
        .font(.footnote).foregroundStyle(.secondary)
}

/// One treatment row using the same symbols and units as the glucose chart.
private struct TreatmentRowView: View {
    let treatment: TreatmentSnapshot
    let continuesMeal: Bool
    let linkedMealName: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                        : AnyLayout(HStackLayout(spacing: 8))
        HStack(spacing: 8) {
            layout {
                HStack(spacing: 8) {
                    Text(treatment.timeString)
                        .foregroundStyle(treatment.primaryTextColor)
                        .fixedSize(horizontal: true, vertical: false)
                    if let image = treatment.mealThumbnail {
                        MealThumbnail(data: image)
                    } else {
                        treatment.treatmentType.iconView(size: treatment.iconSize)
                            .opacity(treatment.date > Date() ? 0.5 : 1)
                            .frame(width: 16)
                    }
                }
                .font(.subheadline.monospacedDigit())
                VStack(alignment: .leading, spacing: 2) {
                    treatmentTitleView
                    if treatment.awaitingNightscout { pendingNightscoutLabel }
                    if let linkedMealName {
                        Text(verbatim: linkedMealName)
                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    } else if continuesMeal && treatment.treatmentType == .Carbs {
                        Text("Tilknyttet bolus ovenfor")
                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    }
                    if treatment.isPlannedMeal, let uuid = treatment.localTreatmentUUID {
                        PlannedMealStatus(uuid: uuid, mealDate: treatment.date).id(treatment.date)
                    }
                    if treatment.treatmentType == .Carbs, let name = treatment.mealName {
                        if treatment.isPlannedMeal || treatment.isCancelledMeal {
                            Text(verbatim: name).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text(treatment.mealKind == .slow ? "Langsom optagelse" :
                                treatment.mealKind == .fast ? "Hurtig optagelse" : "Normal optagelse")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let value = treatment.valueText, let unit = treatment.unitText {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value).fontWeight(.semibold).monospacedDigit()
                        Text(unit).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            if treatment.isEditable {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ConstantsAppColors.tertiaryText)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var treatmentTitleView: Text {
        // Only the second row in a verified meal/bolus pair has this flag.
        // Same-time entries without the saved link keep their ordinary title.
        let isMealBolus = continuesMeal && treatment.treatmentType == .Insulin
        var title = Text(isMealBolus ? HistoryText.mealBolus : treatment.typeText)
            .foregroundColor(ConstantsAppColors.primaryText)

        if let secondaryText = treatment.secondaryText {
            let separator = treatment.treatmentType == .Note ? ": " : " "
            title = title + Text(separator + secondaryText) // swiftlint:disable:this shorthand_operator
                .font(.subheadline)
                .foregroundColor(ConstantsAppColors.tertiaryText)
        }

        return title
    }
}
