//
//  RootHomeStatusViews.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

private enum RootHomeDisplayStyle {
    static let historicalValueOpacity = 0.7
}

private extension Bool {
    var rootHomeHistoricalValueOpacity: Double {
        self ? RootHomeDisplayStyle.historicalValueOpacity : 1
    }
}

enum RootHomeText {
    static func label(_ key: String, _ fallback: String) -> String {
        NSLocalizedString(key, tableName: "HomeView", value: fallback, comment: "")
    }
}

struct RootHomeAlarmPauseStatusView: View {
    let pauses: [RootHomeAlarmPause]
    let openSnooze: () -> Void
    @State private var lastExpiry = Date.distantPast

    var body: some View {
        let now = max(Date(), lastExpiry)
        let active = RootHomeAlarmPause.summary(pauses, at: now)
        let until = active.map(\.until).min()
        Group {
            if let first = active.first {
                Button(action: openSnooze) {
                    HStack(spacing: 8) {
                        Image(systemName: "bell.slash").accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(for: first))
                            if active.count > 1 {
                                Text(title(for: active[1])).font(.footnote)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if active.count > 2 {
                            Text("+\(active.count - 2)").fontWeight(.semibold)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(active.map { title(for: $0) }.joined(separator: ", "))
                .accessibilityIdentifier("home.alarmPause")
            }
        }
        .task(id: until) {
            guard let until else { return }
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) }
            catch { return }
            lastExpiry = until
        }
    }

    private func title(for pause: RootHomeAlarmPause) -> String {
        let time = pause.until.formatted(date: Calendar.current.isDateInToday(pause.until) ? .omitted : .numeric,
                                         time: .shortened)
        switch pause.scope {
        case .all:
            return String(format: RootHomeText.label("homeAllPaused", "All alerts paused until %@"), time)
        case .selective:
            return String(format: RootHomeText.label("homeSilentUntil", "Silent until %@"), time)
        case .individual(let kind):
            return String(format: RootHomeText.label("homeIndividualPaused", "%@ paused until %@"), kind.largeSnoozeTitle(), time)
        }
    }
}

/// A short-lived hint only. Tapping the normal shortcut always opens a new
/// calculator, without copying a quantity, logging a meal or changing snooze.
@MainActor final class HomeCarbohydrateMonitor: ObservableObject {
    static let shared = HomeCarbohydrateMonitor()
    @Published private var review: HomeCarbohydrateReview?
    private var work: Task<Void, Never>?

    func clear() {
        work?.cancel()
        work = nil
        if review != nil { review = nil }
    }

    func receive(_ outcome: GlucoseForecastSafetyOutcome, reading: GlucoseForecastSample) {
        clear()
        guard let input = outcome.homeCarbohydrates else { return }
        work = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled,
                  let candidate = input.review(outcome: outcome, reading: reading, at: .now) else { return }
            await self?.present(candidate, reading: reading)
        }
    }

    private var ready: Bool {
        let defaults = UserDefaults.standard
        return PenDoseProfile.load().isConfirmed && !PenDoseLogJournal.shared.hasPendingLog &&
            TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
                cutover: TreatmentSourceCutover.current(defaults: defaults), defaults: defaults)
    }

    private func present(_ candidate: HomeCarbohydrateReview, reading: GlucoseForecastSample) async {
        guard !Task.isCancelled, ready, candidate.visibleResult(for: reading, at: .now) != nil else { return }
        review = candidate
        do { try await Task.sleep(for: .seconds(max(0, candidate.expires.timeIntervalSinceNow))) }
        catch { return }
        guard !Task.isCancelled else { return }
        clear()
    }

    func result(for reading: GlucoseForecastSample?) -> CarbohydrateAdviceResult? {
        guard !LowHelpMonitor.shared.facts().priority, let review, let reading, ready else { return nil }
        return review.visibleResult(for: reading, at: .now)
    }

    func invalidateIfNeeded() {
        guard let review else { return }
        if result(for: review.context.snapshot.glucose.last) == nil { clear() }
    }
}

/// Visible one-tap entry points share the same actions as the established phone shortcuts.
struct RootHomeEntryActions: View {
    let openCalculator: () -> Void
    let openFoodCamera: () -> Void
    let openMeals: () -> Void
    let longPressFeedback: () -> Void
    var currentReading: GlucoseForecastSample? = nil
    @ObservedObject private var help = HomeCarbohydrateMonitor.shared
    @ObservedObject private var lows = LowHelpMonitor.shared
    var body: some View {
        let advice = lows.facts().priority ? nil : help.result(for: currentReading)
        RootHomeEntryButtons(openCalculator: openCalculator, openFoodCamera: openFoodCamera,
                             openMeals: openMeals, longPressFeedback: longPressFeedback,
                             estimateGrams: advice?.grams, riskWithoutGrams: advice != nil && advice?.grams == nil)
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)
            .receive(on: RunLoop.main)) { _ in help.invalidateIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: HealthKitTherapyImportManager.statusDidChange)
            .receive(on: RunLoop.main)) { _ in help.invalidateIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in help.invalidateIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            help.invalidateIfNeeded()
        }
    }
}

/// The same actions stay available when a temporary suggestion appears.
/// Opening the suggestion always requests a fresh review in the calculator.
struct RootHomeEntryButtons: View {
    let openCalculator: () -> Void
    let openFoodCamera: () -> Void
    let openMeals: () -> Void
    let longPressFeedback: () -> Void
    let estimateGrams: Int?
    var riskWithoutGrams: Bool = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(spacing: 6) {
            layout {
                Button(action: openMeals) {
                    entryLabel("fork.knife", text: RootHomeText.label("homeFoodEntry", "Food"))
                }
                .buttonStyle(.plain)
                .accessibilityHint(RootHomeText.label("homeMeals", "My food"))
                .accessibilityIdentifier("home.meals")

                Button(action: openFoodCamera) {
                    entryLabel("camera.fill", text: RootHomeText.label("homeCameraEntry", "Camera"), prominent: true)
                }
                .buttonStyle(.plain)
                .accessibilityHint(RootHomeText.label("homeFoodPhoto", "Food photo"))
                .accessibilityIdentifier("home.foodCamera")

                let insulin = RootHomeText.label("homeInsulinEntry", "Insulin")
                entryLabel("plus.forwardslash.minus", text: insulin)
                    .gesture(LongPressGesture(minimumDuration: 0.35).exclusively(before: TapGesture())
                        .onEnded { result in
                            RootHomeCalculatorShortcutPolicy.perform(result, calculator: openCalculator,
                                                                     camera: openFoodCamera, haptic: longPressFeedback)
                        })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(insulin)
                    .accessibilityHint(RootHomeText.label("homeCalculator", "Calculator"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { openCalculator() }
                    .accessibilityAction(named: Text(RootHomeText.label("homeFoodPhoto", "Food photo"))) { openFoodCamera() }
                    .accessibilityIdentifier("home.bolusCalculator")

                WalkPlanRow(onHome: true)
            }

            if let grams = estimateGrams {
                Button(action: openCalculator) {
                    HStack {
                        Image(systemName: "fork.knife.circle.fill").accessibilityHidden(true)
                        Text(String(format: RootHomeText.label("homeQuickCarbsEstimate", "About %d g fast carbs"), grams))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ConstantsAppColors.caution)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(ConstantsAppColors.caution.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(RootHomeText.label("homeReviewEstimate", "Open the calculator for a new assessment"))
                .accessibilityIdentifier("home.quickCarbsEstimate")
            } else if riskWithoutGrams {
                Button(action: openCalculator) {
                    Label("Risiko for lavt blodsukker · se vurdering", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.bold()).foregroundStyle(ConstantsAppColors.caution)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("home.lowRisk")
            }
            WalkHomeStatus()
        }
    }

    private func entryLabel(_ icon: String, text: String, prominent: Bool = false) -> some View {
        let blue = Color(red: 0.02, green: 0.39, blue: 0.79)
        return ViewThatFits(in: .horizontal) {
            Label(text, systemImage: icon).fixedSize(horizontal: true, vertical: false)
            Text(text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(prominent ? .white : Color.primary)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(prominent ? blue : ConstantsAppColors.homePanelBackground,
                    in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

/// Observe only the existing quiet state, without refreshing Home's graphs or clinical data.
/// One cancellable expiry task removes the row even without a new glucose reading.
struct RootHomeMealQuietStatusView: View {
    @ObservedObject var mealQuiet: MealQuietManager
    @State private var observedExpiry = Date.distantPast
    let openSnooze: () -> Void

    init(mealQuiet: MealQuietManager = .shared, openSnooze: @escaping () -> Void) {
        self.mealQuiet = mealQuiet
        self.openSnooze = openSnooze
    }

    var body: some View {
        let period = mealQuiet.activePeriod()
        let expiry = period?.until ?? mealQuiet.waitingUntil
        Group {
            if let expiry, expiry > max(observedExpiry, Date()) {
                Button(action: openSnooze) {
                    HStack(spacing: 8) {
                        Image(systemName: "fork.knife").accessibilityHidden(true)
                        Text(period == nil ? MealQuietManager.waitingTitle :
                            "Måltidsro til \(expiry.formatted(date: .omitted, time: .shortened))")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.accent)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(ConstantsAppColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.mealQuiet")
                .accessibilityHint("Åbner alarmvisningen, hvor du kan afslutte Måltidsro.")
            }
        }
        .task(id: expiry) {
            guard let until = expiry else { return }
            let delay = max(0, until.timeIntervalSinceNow)
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled else { return }
            observedExpiry = until
        }
    }
}

/// Compact pump status displayed beside the current glucose reading.
struct RootHomePumpView: View {
    let state: RootHomePumpState

    static let preferredWidth: CGFloat = 158

    var body: some View {
        VStack(spacing: 0) {
            RootHomeHorizontalMetricView(metric: state.basal, valueOpacity: state.isHistorical.rootHomeHistoricalValueOpacity)
            RootHomeHorizontalMetricView(metric: state.reservoir, valueOpacity: state.isHistorical.rootHomeHistoricalValueOpacity)
            RootHomeHorizontalMetricView(metric: state.battery, valueOpacity: state.isHistorical.rootHomeHistoricalValueOpacity)
            if let cage = state.cage {
                RootHomeHorizontalMetricView(metric: cage, valueOpacity: state.isHistorical.rootHomeHistoricalValueOpacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(width: Self.preferredWidth)
        .frame(maxHeight: .infinity)
        .background(panelBackground(isHistorical: state.isHistorical))
        .clipShape(RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
    }
}

/// Only an authoritative local treatment boundary can open the pen calculator from Home.
/// Source identity, rather than metric availability, keeps external IOB/COB out of this action.
enum RootHomeCalculatorShortcutPolicy {
    static func perform(_ result: ExclusiveGesture<LongPressGesture, TapGesture>.Value,
                        calculator: () -> Void, camera: (() -> Void)?, haptic: () -> Void) {
        switch result {
        case .first(let completed):
            guard completed, let camera else { return }
            haptic()
            camera()
        case .second:
            calculator()
        }
    }

    static func isVisible(policy: DataFlowPolicy, cutover: TreatmentSourceCutover?,
                          iobSource: TherapyMetricSource?, cobSource: TherapyMetricSource?,
                          isHistorical: Bool, localInputsComplete: Bool = true,
                          defaults: UserDefaults = .standard) -> Bool {
        guard !isHistorical, localInputsComplete,
              TherapyMetricsManager.doseSourceIsReady(policy, cutover: cutover,
                                                       defaults: defaults) else { return false }
        return (iobSource == nil || iobSource == .local)
            && (cobSource == nil || cobSource == .local)
    }
}

/// Requests Home's existing calculator sheet. The shortcut stays pending until the sheet
/// actually appears; SwiftUI may defer presentation during a foreground or modal transition.
enum RootHomeCalculatorQuickActionPresentation {
    /// Legacy onChange closures capture the previous view. Pass the complete new value
    /// into the handler instead of rereading the old request or presentation gates.
    struct Delivery: Equatable {
        let request: UUID?
        let revision: Int
        let isReady: Bool
        let isAlreadyPresented: Bool
        let isVisible: Bool
    }

    /// Presenting the calculator only needs a local treatment owner and an available sheet.
    /// Home's metric visibility can lag behind a foreground refresh; the calculator separately
    /// validates the current glucose and treatment snapshot before offering a dose.
    static func isReady(policy: DataFlowPolicy, cutover: TreatmentSourceCutover?,
                        sceneIsActive: Bool, allowsPresentation: Bool,
                        showsExpandedChart: Bool, usesNightLayout: Bool,
                        defaults: UserDefaults = .standard) -> Bool {
        sceneIsActive && allowsPresentation && !showsExpandedChart && !usesNightLayout
            && TherapyMetricsManager.doseSourceIsReady(policy, cutover: cutover, defaults: defaults)
    }

    /// Home's cartridge action opens the same calculator before any inventory change.
    /// A stale confirmation must not allocate a dose against a newer cartridge/count.
    @discardableResult
    static func openCartridgeAllocation(expectedBaseline: UUID?, currentBaseline: UUID?,
                                        isEnabled: Bool, isReady: Bool,
                                        isAlreadyPresented: Bool, present: () -> Void) -> Bool {
        guard isEnabled, let expectedBaseline, expectedBaseline == currentBaseline,
              isReady, !isAlreadyPresented else { return false }
        present()
        return true
    }

    static func open(request: UUID?, isReady: Bool, isAlreadyPresented: Bool,
                     isVisible: Bool,
                     present: () -> Void, consume: (UUID) -> Void) {
        guard let request else { return }
        if isAlreadyPresented && isVisible {
            consume(request)
        } else if isReady && !isAlreadyPresented && !isVisible {
            present()
        }
    }
}

/// Loop status row displayed below the pump and glucose values.
struct RootHomeLoopView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedMetric: Bool?
    @State private var showsMetricDetails = false
    let state: RootHomeLoopState
    let actions: RootHomeActions
    let showsCalculatorShortcut: Bool
    let onBolusCalculator: () -> Void
    let onFoodCamera: (() -> Void)?

    init(state: RootHomeLoopState, actions: RootHomeActions,
         showsCalculatorShortcut: Bool = false,
         onBolusCalculator: @escaping () -> Void = {},
         onFoodCamera: (() -> Void)? = nil) {
        self.state = state
        self.actions = actions
        self.showsCalculatorShortcut = showsCalculatorShortcut
        self.onBolusCalculator = onBolusCalculator
        self.onFoodCamera = onFoodCamera
    }

    private enum Layout {
        static let statusSymbolSize: CGFloat = 18
        static let height: CGFloat = 34
        static let calculatorTouchSize: CGFloat = 44
    }

    @ViewBuilder private var calculatorShortcut: some View {
        let icon = Image(systemName: "plus.circle.fill")
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(ConstantsAppColors.accent)
            .frame(width: Layout.calculatorTouchSize, height: Layout.calculatorTouchSize)
            .contentShape(Rectangle())
        if let onFoodCamera {
            // A completed hold consumes the touch, including the subsequent release.
            icon.gesture(LongPressGesture(minimumDuration: 0.35)
                .exclusively(before: TapGesture())
                .onEnded { handleCalculatorGesture($0) })
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onBolusCalculator() }
                .accessibilityAction(named: Text("Scan mad")) { onFoodCamera() }
        } else {
            Button(action: onBolusCalculator) { icon }
        }
    }

    func handleCalculatorGesture(_ result: ExclusiveGesture<LongPressGesture, TapGesture>.Value) {
        RootHomeCalculatorShortcutPolicy.perform(result, calculator: onBolusCalculator,
                                                 camera: onFoodCamera, haptic: actions.toolbarLongPressActivated)
    }

    // The local phone layout has dedicated action buttons directly below it. Keep
    // the compact strip on iPad and whenever pump or remote status shares the row.
    private var usesLocalSummary: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone, !showsCalculatorShortcut,
              !state.showsAIDStatus, let metrics = state.therapyMetrics else { return false }
        return (!state.showsIOB || metrics.iob.source == .local)
            && (!state.showsCOB || metrics.cob.source == .local)
    }

    var body: some View {
        Group {
            if usesLocalSummary {
                let stacked = dynamicTypeSize >= .xxLarge
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if state.showsIOB { metricButton(isIOB: true) }
                    if state.showsIOB && state.showsCOB {
                        if stacked { Divider() } else { Divider().frame(height: 27) }
                    }
                    if state.showsCOB { metricButton(isIOB: false) }
                }
                .padding(.horizontal, 14)
                .background(panelBackground(isHistorical: state.isHistorical), in: RoundedRectangle(cornerRadius: 14))
            } else {
                compactStrip
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsMetricDetails) {
            NavigationStack {
                if let isIOB = selectedMetric, let metrics = state.therapyMetrics {
                    TherapyMetricDetailsView(metric: isIOB ? metrics.iob : metrics.cob, isIOB: isIOB)
                }
            }
        }
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    private var compactStrip: some View {
        HStack(spacing: 0) {
            if state.showsIOB {
                metricButton(isIOB: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if showsCalculatorShortcut {
                Spacer(minLength: 0)
            }

            if showsCalculatorShortcut {
                calculatorShortcut
                    .accessibilityLabel("Bolusberegner")
                    .accessibilityIdentifier("home.bolusCalculator")
                    .layoutPriority(1)
            }

            if state.showsCOB {
                if state.showsIOB && !showsCalculatorShortcut {
                    Divider().frame(height: 18)
                }
                metricButton(isIOB: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if showsCalculatorShortcut {
                Spacer(minLength: 0)
            }

            if state.showsAIDStatus {
                Button(action: actions.showAIDStatus) { loopStatusView }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        // Give the entire hit region its own 44-point layout. The painted strip remains
        // 34 points at ordinary text sizes, so no hit target spills into neighboring rows.
        .frame(height: showsCalculatorShortcut ? Layout.calculatorTouchSize : Layout.height)
        .background {
            RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius,
                             style: .continuous)
                .fill(panelBackground(isHistorical: state.isHistorical))
                .frame(height: showsCalculatorShortcut && dynamicTypeSize.isAccessibilitySize
                    ? Layout.calculatorTouchSize : Layout.height)
        }
    }

    private func metricButton(isIOB: Bool) -> some View {
        let metric = isIOB ? state.therapyMetrics?.iob : state.therapyMetrics?.cob
        let displayed = isIOB ? state.iob : state.cob
        return Button {
            if metric?.source == .local { selectedMetric = isIOB; showsMetricDetails = true }
            else { actions.showAIDStatus() }
        } label: {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    if usesLocalSummary {
                        Text(displayed.value)
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(displayed.valueColor)
                            .opacity(state.isHistorical.rootHomeHistoricalValueOpacity)
                        Text(isIOB ? RootHomeText.label("homeActiveInsulin", "Active insulin")
                                   : RootHomeText.label("homeActiveCarbs", "Active carbs"))
                            .font(.caption)
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        RootHomeInlineMetricView(metric: displayed, valueOpacity: state.isHistorical.rootHomeHistoricalValueOpacity)
                    }
                    if let date = displayed.lastCalculatedAt {
                        Text(Self.lastCalculatedCaption(at: date))
                            .font(usesLocalSummary ? .caption2 : .system(size: 10))
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityHidden(true)
                    }
                }
                if usesLocalSummary { Spacer(minLength: 0) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, usesLocalSummary ? 5 : 0)
            .frame(maxWidth: .infinity, minHeight: usesLocalSummary ? 44 : Layout.height,
                   alignment: isIOB || usesLocalSummary ? .leading : .trailing)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(metric?.accessibilityName(isIOB: isIOB) ?? (isIOB ? "IOB" : "COB"))
        .accessibilityValue(displayed.lastCalculatedAt.map {
            "\(displayed.value), \(Self.lastCalculatedAccessibility(at: $0))"
        } ?? displayed.value)
    }

    private static func lastCalculatedCaption(at date: Date) -> String {
        let format = NSLocalizedString("therapy.lastCalculatedShort", tableName: "Common",
            value: "Last %@", comment: "Compact timestamp for a previous IOB or COB calculation")
        return String(format: format, date.formatted(date: .omitted, time: .shortened))
    }

    private static func lastCalculatedAccessibility(at date: Date) -> String {
        let format = NSLocalizedString("therapy.lastCalculated", tableName: "Common",
            value: "Last calculated at %@", comment: "Previous IOB or COB value while inputs refresh")
        return String(format: format, date.formatted(date: .omitted, time: .shortened))
    }

    private var loopStatusView: some View {
        HStack(spacing: 6) {
            if state.showsUploaderBattery {
                Image(systemName: state.uploaderBatterySystemImage)
                    .font(.system(size: 14))
                    .foregroundStyle(state.uploaderBatteryColor)
                    .opacity(state.isHistorical.rootHomeHistoricalValueOpacity)
            }

            if state.showsActivityIndicator {
                ProgressView()
                    .scaleEffect(0.75)
                    .tint(state.isHistorical ? ConstantsAppColors.secondaryText : ConstantsAppColors.primaryText)
                    .opacity(state.isHistorical.rootHomeHistoricalValueOpacity)
            }

            if state.showsStatusTimeAgo {
                Text(state.statusTimeAgo)
                    .font(.system(size: 16))
                    .foregroundStyle(state.isHistorical ? ConstantsAppColors.secondaryText : ConstantsAppColors.primaryText)
                    .opacity(state.isHistorical.rootHomeHistoricalValueOpacity)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }

            if let statusSymbol = state.statusSymbol {
                AIDStatusSymbolImage(symbol: statusSymbol)
                    .font(.system(size: Layout.statusSymbolSize, weight: .black))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(state.statusColor)
                    .opacity(state.isHistorical.rootHomeHistoricalValueOpacity)
            }
        }
    }
}

private func panelBackground(isHistorical: Bool) -> Color {
    ConstantsAppColors.homePanelBackground.opacity(isHistorical ? 0.3 : 1)
}

/// One compact title and value pair used inside the pump panel.
struct RootHomeInlineMetricView: View {
    let metric: RootHomeMetricState
    var valueOpacity = 1.0

    var body: some View {
        HStack(spacing: 6) {
            Text(metric.title)
                .font(.system(size: 16))
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(metric.value)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(metric.valueColor)
                .opacity(valueOpacity)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
    }
}

/// One horizontal title and value pair used by the loop row.
struct RootHomeHorizontalMetricView: View {
    let metric: RootHomeMetricState
    var valueOpacity = 1.0

    var body: some View {
        HStack(spacing: 4) {
            Text(metric.title)
                .font(.system(size: 15))
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(metric.value)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(metric.valueColor)
                .opacity(valueOpacity)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxHeight: .infinity)
    }
}
