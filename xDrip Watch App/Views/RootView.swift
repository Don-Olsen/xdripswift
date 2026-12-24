//
//  RootView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 21/7/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject var watchState: WatchStateModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var libreDirectCollector: LibreWatchDirectCollector

    // save the last selected tab on the Watch so re-opening the app returns to the same page
    @AppStorage("watchAppSelectedPage") private var selectedPage = WatchAppPage.main.rawValue
    @State private var showingBolusCalculator = false
    @State private var showingLibreControls = false

    // keep both main pages on the same chart range so swiping between them only changes whether
    // the AGP background is visible. The chart content should not jump between pages.
    @State private var hoursToShowIndex = ConstantsAppleWatch.hoursToShowDefaultIndex
    
    var body: some View {
        TabView(selection: $selectedPage) {
            // normal main page
            MainView(isVisible: selectedPage == WatchAppPage.main.rawValue, hoursToShowIndex: $hoursToShowIndex)
                .tag(WatchAppPage.main.rawValue)

            // same main page layout, but with the AGP background enabled in the chart
            MainView(showsAGPBackground: true, isVisible: selectedPage == WatchAppPage.agp.rawValue, hoursToShowIndex: $hoursToShowIndex)
                .tag(WatchAppPage.agp.rawValue)

            // large number page
            BigNumberView(libreDirectCollector: libreDirectCollector)
                .tag(WatchAppPage.bigNumber.rawValue)
        }
        .modifier(RootViewTabViewStyleModifier())
        .environmentObject(watchState)
        .toolbar {
            if selectedPage == WatchAppPage.main.rawValue ||
                selectedPage == WatchAppPage.agp.rawValue ||
                selectedPage == WatchAppPage.bigNumber.rawValue {
                ToolbarItem(placement: .topBarLeading) { libreButton }
                ToolbarItem(placement: .topBarTrailing) { calculatorButton }
            }
        }
        .fullScreenCover(isPresented: $showingBolusCalculator) {
            WatchManualTreatmentsView()
                .environmentObject(watchState)
        }
        .fullScreenCover(isPresented: $showingLibreControls) {
            // Reuse the hand-off screen and watchOS' standard close button outside the carousel.
            LibreDirectView(collector: libreDirectCollector)
                .environmentObject(watchState)
        }
        .onAppear {
            if WatchAppPage(rawValue: selectedPage) == nil {
                // Former Libre (3), treatments (4) and other unknown saved pages return to Main.
                selectedPage = WatchAppPage.main.rawValue
            } else if watchState.libreWatchOwnership == .watch {
                selectedPage = WatchAppPage.bigNumber.rawValue
            }
            libreDirectCollector.applicationActivityDidChange(scenePhase.libreWatchApplicationState)
            updatePhoneRefreshVisibility()
        }
        .onChange(of: scenePhase) { newPhase in
            libreDirectCollector.applicationActivityDidChange(newPhase.libreWatchApplicationState)
            if newPhase == .active {
                watchState.refreshLocalAlarmPermission()
                watchState.retryPendingManualTreatments()
            }
            if newPhase == .active, watchState.libreWatchOwnership == .watch {
                selectedPage = WatchAppPage.bigNumber.rawValue
            }
            updatePhoneRefreshVisibility()
        }
        .onChange(of: watchState.libreWatchOwnership) { ownership in
            if ownership == .watch {
                selectedPage = WatchAppPage.bigNumber.rawValue
            }
        }
        .onChange(of: watchState.libreWatchOwnership == .watch && libreDirectCollector.state.stage == .receiving) { connected in
            if connected {
                // The Libre controls now cover the carousel. Reveal Big Number on connection;
                // leave an open bolus calculator and its entered amounts untouched.
                selectedPage = WatchAppPage.bigNumber.rawValue
                showingLibreControls = false
            }
        }
        .onChange(of: selectedPage) { _ in updatePhoneRefreshVisibility() }
        .onChange(of: hoursToShowIndex) { _ in updatePhoneRefreshVisibility() }
        .onDisappear {
            watchState.phoneRefreshVisibilityDidChange(active: false, showsAGP: false,
                hours: ConstantsAppleWatch.hoursToShow[hoursToShowIndex])
        }
    }

    private func updatePhoneRefreshVisibility() {
        watchState.phoneRefreshVisibilityDidChange(active: scenePhase == .active,
            showsAGP: selectedPage == WatchAppPage.agp.rawValue,
            hours: ConstantsAppleWatch.hoursToShow[hoursToShowIndex])
    }

    private var libreButton: some View {
        Button {
            showingLibreControls = true
        } label: {
            Image(systemName: "l.circle.fill")
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Libre – sensorforbindelse")
    }

    private var calculatorButton: some View {
        Button {
            showingBolusCalculator = true
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bolusberegner")
    }
}

private extension ScenePhase {
    var libreWatchApplicationState: LibreWatchApplicationState {
        switch self {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .background
        }
    }
}

private enum WatchAppPage: Int {
    case main = 0
    case agp = 1
    case bigNumber = 2
}

private struct WatchManualTreatmentsView: View {
    @EnvironmentObject private var watchState: WatchStateModel
    @State private var carbohydrateGrams = 0.0
    @State private var insulinUnits = 0.0
    @State private var mealKindRaw = "normal"
    @State private var visibleNow = Date()
    @State private var showingConfirmation = false
    @State private var confirmedDraft: ConfirmationDraft?
    @State private var completedLog: WatchBolusLogCompletion?
    @State private var copiedRequestID: UUID?
    @State private var confirmationInterrupted = false
    @State private var splitRequested = false
    @State private var automaticCalculation: Task<Void, Never>?
    @FocusState private var focusedInput: CrownInput?

    private enum CrownInput: Hashable { case carbohydrates, insulin }

    private struct ConfirmationDraft {
        let carbohydrateGrams: Double
        let insulinUnits: Double
        let mealKindRaw: String
        let split: Bool
        let copiedRequestID: UUID?
        let profileSignature: String?
        let safetyReason: String?

        var amountText: String {
            let food = carbohydrateGrams > 0 ? "\(carbohydrateGrams.formatted()) g" : nil
            let insulin = insulinUnits > 0 ? "\(insulinUnits.formatted()) E" : nil
            if let food, let insulin { return "Log \(food) og \(insulin) nu?" }
            return "Log \(food ?? insulin ?? "") nu?"
        }

        var message: String {
            var lines = [amountText]
            if split { lines.append("Langsom mad · deling valgt") }
            if insulinUnits > 0 && copiedRequestID == nil {
                lines.append("Manuel dosis uden aktuelt kontrolleret forslag.")
                if safetyReason == nil { lines.append("Ingen aktuel sikkerhedskontrol fra iPhone.") }
            }
            if let safetyReason, !safetyReason.isEmpty { lines.append(safetyReason) }
            return lines.joined(separator: "\n")
        }
    }

    private var currentSuggestion: Double? {
        watchState.currentWatchPenSuggestion(carbohydrateGrams: carbohydrateGrams,
            mealKindRaw: mealKindRaw, split: split, at: Date())
    }

    private var split: Bool {
        mealKindRaw == "slow" && carbohydrateGrams > 0 &&
            watchState.phoneIsReachable && watchState.watchPenProfileSettings?.splitEnabled == true && splitRequested
    }

    private var copiedValueExpired: Bool {
        guard let copiedRequestID else { return false }
        return watchState.watchPenCalculation?.requestID != copiedRequestID || currentSuggestion != insulinUnits
    }

    private var manualUnits: Binding<Double> {
        Binding(get: { insulinUnits }, set: { units in
            guard units != insulinUnits else { return }
            confirmationInterrupted = false
            copiedRequestID = nil
            insulinUnits = units
        })
    }

    private var canLog: Bool {
        carbohydrateGrams.isFinite && insulinUnits.isFinite &&
            carbohydrateGrams >= 0 && carbohydrateGrams <= 500 &&
            insulinUnits >= 0 && (carbohydrateGrams > 0 || insulinUnits > 0) &&
            (insulinUnits == 0 || watchState.watchPenProfileSettings?.accepts(insulinUnits) == true) &&
            watchState.manualTreatmentStorageIssue == nil && !copiedValueExpired &&
            watchState.watchPenReviewID == nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // fullScreenCover already supplies watchOS' close button above this content.
                Text("Bolusberegner")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !watchState.phoneIsReachable {
                    Text("Ingen kontakt til iPhone. Beregning kræver forbindelse.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 8) {
                    crownInputCard("Kulhydrater", value: carbohydrateGrams, unit: "g", input: .carbohydrates)
                        .contentShape(Rectangle())
                        .focusable(true)
                        .focused($focusedInput, equals: .carbohydrates)
                        .digitalCrownRotation($carbohydrateGrams, from: 0, through: 500, by: 1,
                            sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                        .onTapGesture { focusedInput = .carbohydrates }
                        .accessibilityHint("Drej Digital Crown for at vælge gram")
                    mealKindPicker
                    if mealKindRaw == "slow" {
                        Text("Langsom optagelse").font(.footnote)
                        if carbohydrateGrams > 0 && watchState.watchPenProfileSettings?.splitEnabled == true {
                            if watchState.phoneIsReachable {
                                Toggle("Del forslaget", isOn: $splitRequested)
                            } else {
                                Text("Uden deling og påmindelse").font(.footnote).foregroundStyle(.orange)
                            }
                        }
                    }
                    if let profile = watchState.watchPenProfileSettings, profile.isValid {
                        crownInputCard("Dosis", value: insulinUnits, unit: "E", input: .insulin)
                            .contentShape(Rectangle())
                            .focusable(true)
                            .focused($focusedInput, equals: .insulin)
                            .digitalCrownRotation(manualUnits, from: 0,
                                through: profile.maximumUnits, by: profile.penStepUnits,
                                sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                            .onTapGesture { focusedInput = .insulin }
                            .accessibilityHint("Drej Digital Crown i \(profile.penStepUnits.formatted()) E-trin")
                        Text("\(profile.penStepUnits.formatted()) E-trin · maks. \(profile.maximumUnits.formatted()) E")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("Pen-trin og maksimum afventer iPhone. Kulhydrater kan stadig logges.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if copiedValueExpired {
                        Text("Det kopierede forslag er udløbet. Beregn igen, eller indtast en taget dosis.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if copiedValueExpired || (insulinUnits > 0 && watchState.watchPenProfileSettings == nil) {
                        Button("Ryd dosis") { manualUnits.wrappedValue = 0 }
                    }
                    if insulinUnits > 0 && watchState.watchPenProfileSettings?.accepts(insulinUnits) != true {
                        Text("Dosis passer ikke til den synkroniserede penprofil.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    calculationResult
                    if watchState.watchPenReviewID != nil {
                        ProgressView("Tjekker på iPhone…")
                    } else if watchState.watchPenIsCalculating {
                        ProgressView("Beregner på iPhone…")
                    } else if currentSuggestion != nil {
                        Button("Brug forslag") { copySuggestion() }
                    } else if watchState.phoneIsReachable {
                        Button(!copiedValueExpired && watchState.watchPenCalculation == nil && watchState.watchPenCalculationIssue == nil
                            ? "Beregn" : "Beregn igen") { calculate() }
                    }
                }
                .padding(.top, 4)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if confirmationInterrupted && watchState.watchPenReviewID == nil {
                        Text("Intet blev logget. Tjek kladden igen.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Log") { prepareConfirmation() }
                        .disabled(!canLog)
                        .buttonStyle(.borderedProminent)
                    deliveryStatus
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .disabled(watchState.watchPenReviewID != nil)
        .onAppear {
            watchState.invalidateWatchPenCalculation()
            focusedInput = .carbohydrates
            watchState.retryPendingManualTreatments()
            if !watchState.phoneIsReachable { watchState.requestWatchStateUpdate() }
        }
        .onReceive(watchState.timer) { date in
            visibleNow = date
            watchState.expireWatchPenSuggestionIfNeeded(at: date)
            if !watchState.phoneIsReachable { splitRequested = false }
        }
        .onDisappear {
            automaticCalculation?.cancel()
            watchState.invalidateWatchPenCalculation()
        }
        .onChange(of: carbohydrateGrams) { grams in
            if grams == 0 { splitRequested = false }
            mealEdited()
        }
        .onChange(of: mealKindRaw) { _ in
            splitRequested = false
            mealEdited()
        }
        .onChange(of: splitRequested) { _ in mealEdited() }
        .onChange(of: watchState.watchPenProfileSettings?.splitEnabled) { enabled in
            if enabled != true { splitRequested = false }
        }
        .onReceive(watchState.$lastStoredBolusOperation) { confirmed in
            // A delayed receipt belongs to its operation, never to the current input fields.
            completedLog?.acceptPhoneConfirmation(confirmed)
        }
        .alert("Bekræft registrering", isPresented: $showingConfirmation) {
            Button("Annuller", role: .cancel) { confirmedDraft = nil }
            Button("Log") {
                guard let draft = confirmedDraft else { return }
                if let id = draft.copiedRequestID {
                    // Invalidation can cancel an in-flight reply. Leave an explicit
                    // outcome at Log until the original draft passes the recheck.
                    confirmationInterrupted = true
                    watchState.reviewWatchPenSuggestion(requestID: id) { finishConfirmation(draft) }
                } else {
                    finishConfirmation(draft)
                }
                confirmedDraft = nil
            }
        } message: {
            Text(confirmedDraft?.message ?? "")
        }
    }

    private func crownInputCard(_ title: String, value: Double, unit: String, input: CrownInput) -> some View {
        let isFocused = focusedInput == input
        return VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isFocused ? Color.accentColor : .secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.formatted())
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(unit)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(isFocused ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(isFocused ? Color.accentColor : Color.white.opacity(0.12),
                lineWidth: isFocused ? 2 : 1))
        .accessibilityElement(children: .combine)
    }

    private var mealKindPicker: some View {
        HStack(spacing: 4) {
            mealButton("🍭", kind: "fast")
            mealButton("🌮", kind: "normal")
            mealButton("🍕", kind: "slow")
        }
    }

    private func mealButton(_ icon: String, kind: String) -> some View {
        let isSelected = mealKindRaw == kind
        return Button(icon) { mealKindRaw = kind }
            .buttonStyle(.bordered)
            .tint(isSelected ? .orange : .gray)
            .overlay {
                Capsule()
                    .strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(kind == "fast" ? "Hurtig mad" : kind == "slow" ? "Langsom mad" : "Normal mad")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var calculationResult: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let issue = watchState.watchPenCalculationIssue {
                Text(issue).font(.footnote).foregroundStyle(.orange)
            }
            if let result = watchState.watchPenCalculation {
                if let warning = warning(for: result) {
                    Text(warning).foregroundStyle(.orange)
                } else if let suggestion = currentSuggestion {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Forslag").font(.caption2.weight(.semibold))
                        Text("\(suggestion.formatted()) E")
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        if result.limitReached == true {
                            Text("Maksimum nået").foregroundStyle(.orange)
                        }
                        if let minutes = result.pizzaReminderMinutes {
                            Text("Beregn igen om \(minutes) min")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if result.profileMismatch == true {
                    Text("Pen og prognose bruger forskellige faktorer.").foregroundStyle(.orange)
                }
                // A blocked low-glucose calculation still has a real snapshot.
                // Other unavailable results carry placeholder 0 values for IOB/COB.
                if result.unavailableReason == nil ||
                    (result.safetyRaw != nil && result.glucoseMeasuredAt != nil) {
                    if let glucose = result.glucoseMgdl, let measuredAt = result.glucoseMeasuredAt {
                        let shown = glucose.mgDlToMmolAndToString(mgDl: watchState.isMgDl)
                        Text("BG \(shown) \(watchState.bgUnitString())\(WatchPenCalculationResponse.trendArrow(result.glucoseTrendMgdl)) · \(max(0, Int(visibleNow.timeIntervalSince(measuredAt) / 60))) min")
                    }
                    if let minutes = result.trendMinutes, let change = result.glucoseTrendMgdl {
                        let delta = change.mgDlToMmolAndToString(mgDl: watchState.isMgDl)
                        Text("\(change > 0 ? "+" : "")\(delta) \(watchState.bgUnitString()) på \(minutes) min")
                    }
                    Text("IOB \(result.iobUnits.formatted()) E · COB \(result.cobGrams.formatted()) g")
                }
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(for result: WatchPenCalculationResponse) -> String? {
        if result.safetyRaw != "checked", let reason = result.safetyReason, !reason.isEmpty { return reason }
        if let reason = result.unavailableReason { return reason }
        if currentSuggestion == nil { return "Mangler et aktuelt prognosetjek. Beregn igen." }
        return nil
    }

    private func calculate() {
        automaticCalculation?.cancel()
        watchState.calculateWatchPenDose(carbohydrateGrams: carbohydrateGrams, mealKindRaw: mealKindRaw,
                                         split: split)
    }

    private func mealEdited() {
        confirmationInterrupted = false
        automaticCalculation?.cancel()
        watchState.invalidateWatchPenCalculation()
        guard carbohydrateGrams > 0, watchState.phoneIsReachable else { return }
        automaticCalculation = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, !showingConfirmation, watchState.phoneIsReachable else { return }
            watchState.calculateWatchPenDose(carbohydrateGrams: carbohydrateGrams, mealKindRaw: mealKindRaw,
                                             split: split)
        }
    }

    private func copySuggestion() {
        guard let id = watchState.watchPenCalculation?.requestID, let units = currentSuggestion else { return }
        watchState.reviewWatchPenSuggestion(requestID: id) {
            guard currentSuggestion == units, watchState.watchPenCalculation?.requestID == id else { return }
            confirmationInterrupted = false
            copiedRequestID = units > 0 ? id : nil
            insulinUnits = units
        }
    }

    private func prepareConfirmation() {
        guard canLog else { return }
        automaticCalculation?.cancel()
        confirmationInterrupted = false
        confirmedDraft = ConfirmationDraft(carbohydrateGrams: carbohydrateGrams,
            insulinUnits: insulinUnits, mealKindRaw: mealKindRaw, split: split,
            copiedRequestID: copiedRequestID, profileSignature: watchState.watchPenProfileSettings?.profileSignature,
            safetyReason: watchState.watchPenCalculation.flatMap { warning(for: $0) })
        showingConfirmation = true
    }

    private func finishConfirmation(_ draft: ConfirmationDraft) {
        guard canLog, draft.insulinUnits == insulinUnits, draft.carbohydrateGrams == carbohydrateGrams,
              draft.mealKindRaw == mealKindRaw, draft.split == split,
              draft.copiedRequestID == copiedRequestID,
              insulinUnits == 0 || draft.profileSignature == watchState.watchPenProfileSettings?.profileSignature
        else {
            confirmationInterrupted = true
            return
        }
        confirmationInterrupted = false
        let recordedAt = Date()
        let previousIDs = Set(watchState.pendingBolusOperations.map(\.id))
        let didStore = watchState.recordWatchBolus(
            carbohydrateGrams: draft.carbohydrateGrams, insulinUnits: draft.insulinUnits,
            mealKindRaw: draft.mealKindRaw, split: draft.split, copiedRequestID: draft.copiedRequestID,
            at: recordedAt)
        if let completion = WatchBolusLogCompletion.finish(didStore: didStore, at: recordedAt,
            previouslyPendingIDs: previousIDs, pending: watchState.pendingBolusOperations,
            submitted: (draft.carbohydrateGrams, draft.insulinUnits, draft.mealKindRaw),
            carbohydrateGrams: &carbohydrateGrams, insulinUnits: &insulinUnits,
            mealKindRaw: mealKindRaw) {
            copiedRequestID = nil
            splitRequested = false
            completedLog = completion
            completedLog?.acceptPhoneConfirmation(watchState.lastStoredBolusOperation)
            focusedInput = .carbohydrates
        }
    }

    @ViewBuilder private var deliveryStatus: some View {
        if let issue = watchState.bolusStorageIssue ?? watchState.manualTreatmentStorageIssue {
            Label(issue, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityLabel("Registrering fejlede: \(issue)")
        } else if let completedLog {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(completedLog.amountText) · \(completedLog.operation.recordedAt.formatted(date: .numeric, time: .shortened))")
                Label(completedLog.isStoredOnPhone ? "Logget på iPhone" : "Gemt på uret – afventer iPhone",
                    systemImage: completedLog.isStoredOnPhone ? "checkmark.circle.fill" : "clock")
                    .foregroundStyle(completedLog.isStoredOnPhone ? .green : .orange)
                if !completedLog.isStoredOnPhone, let issue = watchState.bolusDeliveryIssue {
                    Text(issue).foregroundStyle(.orange)
                }
                if watchState.pendingBolusOperations.contains(where: { $0.id != completedLog.operation.id }) {
                    Label("Andre registreringer afventer iPhone", systemImage: "clock")
                        .foregroundStyle(.orange)
                }
            }
        } else if let pending = watchState.pendingBolusOperations.last {
            Text("\(WatchBolusLogCompletion(operation: pending).amountText) · \(pending.recordedAt.formatted(date: .numeric, time: .shortened))")
            Label(watchState.bolusDeliveryIssue ?? "Gemt på uret – afventer iPhone", systemImage: "clock")
                .foregroundStyle(.orange)
        } else if let stored = watchState.lastStoredBolusOperation {
            Text("\(WatchBolusLogCompletion(operation: stored).amountText) · \(stored.recordedAt.formatted(date: .numeric, time: .shortened))")
            Label("Logget på iPhone", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        }
        if !watchState.pendingManualTreatments.isEmpty {
            Label("Tidligere behandlinger afventer iPhone", systemImage: "clock")
                .foregroundStyle(.orange)
        }
    }
}

#if os(watchOS)
struct RootViewTabViewStyleModifier: ViewModifier {
    
    func body(content: Content) -> some View {
        content.tabViewStyle(.carousel)
    }
}
#else
struct RootViewTabViewStyleModifier: ViewModifier {
    
    func body(content: Content) -> some View {
        content.tabViewStyle(.page)
    }
}
#endif

#Preview {
    RootView(libreDirectCollector: LibreWatchDirectCollector())
        .environmentObject(WatchStateModel())
}
