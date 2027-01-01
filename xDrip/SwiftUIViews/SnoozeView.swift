//
//  SnoozeView.swift
//  xdrip
//
//  Created by Paul Plant on 13/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UIKit
import WatchConnectivity

struct AlertAccessAction: View {
    @ObservedObject private var access = PhoneAlertAccess.shared
    var body: some View {
        if access.actionNeeded {
            Button {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                Label("Advarsler er begrænset · Åbn notifikationsindstillinger", systemImage: "bell.slash")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.subheadline)
            }
            .accessibilityHint("Slå notifikationer og advarsler til for xDrip.")
        }
    }
}

/// Delegation is specific to the rule. A paired Watch alone does not own the alarms.
struct AlertRouteLabel: View {
    private static func route() -> String {
        let kinds: [AlertKind] = [.verylow, .low, .high, .veryhigh, .missedreading]
        let direct = kinds.filter { AlertManager.watchOwnsAlarm($0) }
        guard !direct.isEmpty else { return "iPhone fordeler" }
        let alarms = direct.map { $0.alertTitle() }.joined(separator: ", ")
        return "Direkte på ur · " + alarms + ". iPhone fordeler øvrige varsler."
    }

    @State private var label = Self.route()
    var body: some View {
        Text(label).font(.footnote.weight(.semibold))
            .onAppear { label = Self.route() }
            .onReceive(NotificationCenter.default.publisher(for: .libreWatchAlarmDelegationChanged)) { _ in
                label = Self.route()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                label = Self.route()
            }
    }
}

struct DiscreetAlertStatusView: View {
    let controls: Bool
    var started: () -> Void = {}
    @State private var period = DiscreetAlertPeriod.load()
    @State private var now = Date()

    private func refresh() {
        period = DiscreetAlertPeriod.load()
        now = Date()
    }

    private var waiting: Bool {
        guard let period, period.until > now, !period.confirmed(), WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState != .activated || session.isPaired
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let period, period.active(at: now) {
                Button { DiscreetAlertPeriod.end(period) } label: {
                    let endTime = period.until.formatted(date: .omitted, time: .shortened)
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Label("Diskret til \(endTime)", systemImage: "bell.badge").fixedSize()
                            Spacer(minLength: 4)
                            Text("Afslut").bold().fixedSize()
                        }
                        VStack(alignment: .leading) {
                            Text("Diskret til \(endTime)")
                            Text("Afslut").bold()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Afslutter kun Diskret. Andre pauser fortsætter.")
            } else if controls {
                let choices = DiscreetAlertPeriod.choices()
                let minutes = choices.first ?? 60
                Button { activate(minutes) } label: {
                    Label("Diskret · \(duration(minutes))", systemImage: "bell.badge")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityHint("Vigtige alarmer kan stadig give lyd.")
                .buttonStyle(.borderless)
                Text("Vigtige alarmer kan stadig give lyd.").font(.subheadline.bold())
                ViewThatFits(in: .horizontal) {
                    HStack { otherDurations(choices) }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { otherDurations(choices) }
                }
            }
            if waiting {
                Label(period?.stopped == true ? "Afventer ur · afslutning" : "Afventer ur", systemImage: "applewatch")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let period, period.until > now, period.confirmed() {
                Label(period.stopped ? "Ur har bekræftet afslutning" : "Ur har bekræftet Diskret",
                      systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            if controls {
                AlertRouteLabel()
                Text("Diskret dæmper oplæsning og lader systemet styre lyd og vibration. Meget lav, manglende måling og sensorfejl kan stadig give lyd.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: DiscreetAlertPeriod.changed)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in refresh() }
        .task(id: now) {
            guard let seconds = period?.until.timeIntervalSinceNow, seconds > 0, seconds <= 10801 else { return }
            do { try await Task.sleep(nanoseconds: UInt64((seconds + 0.02) * 1e9)) } catch { return }
            refresh()
        }
    }

    private func duration(_ minutes: Int) -> String {
        minutes == 30 ? "30 min." : (minutes == 60 ? "1 time" : "\(minutes / 60) timer")
    }

    private func otherDurations(_ choices: [Int]) -> some View {
        ForEach(choices.dropFirst(), id: \.self) { minutes in
            Button { activate(minutes) } label: {
                Text(duration(minutes)).frame(minHeight: 44)
            }
            .accessibilityLabel("Start Diskret i \(duration(minutes))")
            .buttonStyle(.bordered)
        }
    }

    private func activate(_ minutes: Int) {
        if DiscreetAlertPeriod.start(minutes: minutes) { started() }
    }
}

/// Displays active alerts and controls individual or global snooze periods.
///
/// Alert state and snooze actions remain in `SnoozeViewModel`. This view owns only presentation and
/// dismissal of the picker used by configurable snooze periods.
struct SnoozeView: View {
    @StateObject private var viewModel: SnoozeViewModel
    @ObservedObject private var mealQuiet = MealQuietManager.shared
    @Environment(\.presentationMode) private var presentationMode: Binding<PresentationMode>
    
    init(viewModel: SnoozeViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }
    
    var body: some View {
        NavigationView {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                contentList(at: context.date)
            }
            .navigationTitle(Texts_HomeView.snoozeButton)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(Texts_Common.Cancel) {
                        presentationMode.wrappedValue.dismiss()
                    }
                    .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    OnlineHelpButton(topic: .snooze)
                }
            }
            .listStyle(.insetGrouped)
            .onAppear {
                viewModel.refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: SelectiveAlarmSilence.changed)) { _ in
                viewModel.refresh()
            }
        }
        .colorScheme(.dark)
        .overlay {
            // Keep the Snooze screen visually behind its duration picker.
            if viewModel.pickerData != nil {
                Color.black.opacity(0.65)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $viewModel.pickerData) { pickerData in
            // Pickers opened from the Snooze screen use the normal in-app presentation.
            StandardSnoozePickerView(pickerData: pickerData)
        }
        .onDisappear {
            UserDefaults.standard.updateSnoozeStatus.toggle()
        }
    }
    
    @ViewBuilder private func contentList(at now: Date) -> some View {
        let silenceUntil = SelectiveAlarmSilence.until()
        List {
            Section {
                DiscreetAlertStatusView(controls: true) { presentationMode.wrappedValue.dismiss() }
            }
            Section {
                // This replaces snoozeAllUISwitchAction(_:) from SnoozeViewController.
                Toggle(Texts_HomeView.snoozeAllTitle, isOn: Binding(
                    get: { viewModel.snoozeAllSwitchIsOn },
                    set: { isOn in
                        viewModel.handleSnoozeAllToggleChanged(isOn: isOn)
                    }
                ))
                .tint(ConstantsAppColors.toolbarDestructiveAction)
                .foregroundStyle(Color(.colorPrimary))
                
                snoozeAllStatusRow()
                    .listRowBackground(snoozeAllStatusBackgroundColor())
            }
            
            if let until = silenceUntil, until > now {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fælles pause til \(until.formatted(date: .omitted, time: .shortened))")
                            .fixedSize(horizontal: false, vertical: true)
                        Text(AlarmPauseScope.group)
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Afslut fælles pause") { viewModel.endSharedPause() }
                            .accessibilityHint("Individuelle pauser fortsætter.")
                            .frame(minHeight: 44)
                            .buttonStyle(.borderless)
                    }
                }
            }

            if let period = mealQuiet.activePeriod(at: now) {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Måltidsro til \(period.until.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(Color(.colorPrimary))
                        Button("Afslut måltidsro") { mealQuiet.end(reason: "Afsluttet af brugeren", at: Date()) }
                            .frame(minHeight: 44)
                            .buttonStyle(.borderless)
                    }
                } footer: {
                    Text("Høj og Højt om lidt er dæmpet, samt Hurtig stigning under højgrænsen. Akut høj og alle lave alarmer fortsætter.")
                }
            } else if let until = mealQuiet.waitingUntil, now < until {
                Section("Måltidsro") {
                    Text(MealQuietManager.waitingDetail)
                    Button(MealQuietManager.stopWaitingTitle) { mealQuiet.end(reason: "Afbrudt af brugeren") }
                        .frame(minHeight: 44)
                }
            }

            if viewModel.showAllSnoozedImage, let end = UserDefaults.standard.snoozeAllAlertsUntilDate {
                ForEach(viewModel.rows) { row in
                    if let until = row.individualUntil, until > max(now, end),
                       until > (row.status(at: now, silenceUntil: silenceUntil).silenceUntil ?? .distantPast) {
                        Text("\(row.sectionTitle) er fortsat på pause til \(formattedDeadline(until, at: now))")
                            .font(.subheadline)
                    }
                }
            } else {
                ForEach(viewModel.rows) { row in
                    let status = row.status(at: now, silenceUntil: silenceUntil)
                    Section(header: alarmSectionHeader(title: row.sectionTitle)) {
                        alarmRow(for: row, status: status, at: now)
                            .listRowBackground(status.isMuted ? ConstantsUI.warningSectionBackgroundColor : Color(.secondarySystemGroupedBackground))
                    }
                }
            }
        }
        .onChange(of: (UserDefaults.standard.snoozeAllAlertsUntilDate ?? .distantPast) > now) { _ in
            viewModel.refresh()
        }
        .onChange(of: (silenceUntil ?? .distantPast) > now) { _ in
            viewModel.refresh()
        }
    }
    
    @ViewBuilder private func snoozeAllStatusRow() -> some View {
        Text(viewModel.bannerText)
            .font(.body.weight(.semibold))
            .foregroundStyle(viewModel.bannerTextColor)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
    }
    
    private func snoozeAllStatusBackgroundColor() -> Color {
        // Match the shared warning tint used elsewhere when everything is snoozed.
        if viewModel.showAllSnoozedImage {
            return ConstantsUI.warningSectionBackgroundColor
        }
        
        return viewModel.bannerBackgroundColor
    }
    
    @ViewBuilder private func alarmRow(for row: SnoozeViewModel.Row, status: SnoozeViewModel.Row.Status, at now: Date) -> some View {
        let inherited = status.inheritedUntil
        let separate = status.silenceUntil != nil || inherited != nil
        VStack(alignment: .leading, spacing: 4) {
            if let shared = status.silenceUntil {
                Text("Fælles pause til \(formattedDeadline(shared, at: now))")
            }
            if let inherited {
                let origin = row.alertKind == .low ? "Meget lav" : "Meget høj"
                Text("Sat på pause med \(origin) til \(formattedDeadline(inherited, at: now))")
            }
            // A shared-only row is a status, never a switch that silently unpauses other alarms.
            if !separate || status.individualUntil != nil {
                Toggle(isOn: Binding(
                    get: { status.individualUntil != nil },
                    set: { viewModel.handleAlertToggleChanged(alertKind: row.alertKind, isOn: $0) }
                )) {
                    if let until = status.individualUntil {
                        let label = separate ? "Individuel pause til" : TextsSnooze.snoozed_until
                        Text("\(label) \(formattedDeadline(until, at: now))")
                            .foregroundStyle(Color(.colorPrimary))
                    } else {
                        Text(TextsSnooze.not_snoozed)
                            .foregroundStyle(Color(.colorTertiary))
                    }
                }
                .tint(.green)
                .accessibilityHint(separate ? "Ændrer kun denne alarm. Den fælles pause fortsætter." : "")
            }
        }
        .padding(.vertical, 6)
    }

    private func formattedDeadline(_ date: Date, at now: Date) -> String {
        date.formatted(date: Calendar.current.isDate(date, inSameDayAs: now) ? .omitted : .numeric, time: .shortened)
    }

    @ViewBuilder private func alarmSectionHeader(title: String) -> some View {
        Text(title)
            .textCase(nil)
            .foregroundStyle(ConstantsUI.sectionHeaderColor)
    }
}

/// Builds active alert rows and applies snooze or unsnooze commands through `AlertManager`.
@MainActor final class SnoozeViewModel: ObservableObject {
    struct Row: Identifiable {
        let alertKind: AlertKind
        let sectionTitle: String
        let individualUntil: Date?
        var inheritedUntil: Date? = nil

        var id: Int { alertKind.rawValue }

        struct Status {
            let individualUntil: Date?
            let silenceUntil: Date?
            var inheritedUntil: Date? = nil
            var effectiveUntil: Date? { [individualUntil, silenceUntil, inheritedUntil].compactMap { $0 }.max() }
            var isMuted: Bool { effectiveUntil != nil }
        }

        func status(at now: Date, silenceUntil: Date?) -> Status {
            let shared = SelectiveAlarmSilence.kinds.contains(alertKind) ? silenceUntil : nil
            return Status(individualUntil: individualUntil.flatMap { $0 > now ? $0 : nil },
                          silenceUntil: shared.flatMap { $0 > now ? $0 : nil },
                          inheritedUntil: inheritedUntil.flatMap { $0 > now ? $0 : nil })
        }
    }
    
    @Published private(set) var rows: [Row] = []
    @Published private(set) var snoozeAllSwitchIsOn = false
    @Published private(set) var bannerText = Texts_HomeView.snoozeAllDisabled
    @Published private(set) var bannerTextColor = ConstantsAlerts.bannerTextColorWhenNotAllSnoozed
    @Published private(set) var bannerBackgroundColor = ConstantsAlerts.bannerBackgroundColorWhenNotAllSnoozed
    @Published private(set) var showAllSnoozedImage = false
    @Published var pickerData: SnoozePickerData?
    
    private let alertManager: AlertManager
    
    init(alertManager: AlertManager) {
        self.alertManager = alertManager
    }
    
    func refresh() {
        // Apply the shared snooze-all banner text and reset rules.
        let snoozeStatus = alertManager.snoozeStatus()
        
        switch snoozeStatus {
        case .allSnoozed:
            if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate {
                // Line 1 confirms all alarms are snoozed. Line 2 shows the remaining time.
                snoozeAllSwitchIsOn = true
                bannerText = Texts_HomeView.snoozeAllSnoozed
                    + "\n"
                    + snoozeAllAlertsUntilDate.daysAndHoursRemaining(appendRemaining: true)
                bannerTextColor = Color(.colorPrimary)
                bannerBackgroundColor = ConstantsUI.warningSectionBackgroundColor
            }
        case .urgent:
            UserDefaults.standard.snoozeAllAlertsFromDate = nil
            snoozeAllSwitchIsOn = false
            bannerText = Texts_HomeView.snoozeUrgentAlarms
            bannerTextColor = .red
            bannerBackgroundColor = ConstantsAlerts.bannerBackgroundColorWhenNotAllSnoozed
        case .inactive, .notUrgent:
            UserDefaults.standard.snoozeAllAlertsFromDate = nil
            snoozeAllSwitchIsOn = false
            bannerText = Texts_HomeView.snoozeAllDisabled
            bannerTextColor = ConstantsAlerts.bannerTextColorWhenNotAllSnoozed
            bannerBackgroundColor = ConstantsAlerts.bannerBackgroundColorWhenNotAllSnoozed
        }
        
        showAllSnoozedImage = snoozeStatus == .allSnoozed
        rows = createRows()
    }
    
    func handleSnoozeAllToggleChanged(isOn: Bool) {
        if isOn {
            presentSnoozeAllPicker()
        } else {
            alertManager.endSnoozeAll()
            refresh()
        }
    }
    
    func endSharedPause() {
        alertManager.endSharedPause()
        refresh()
    }

    func handleAlertToggleChanged(alertKind: AlertKind, isOn: Bool) {
        if isOn {
            pickerData = SnoozePickerData(
                alertManager.createPickerViewData(
                    forAlertKind: alertKind,
                    content: nil,
                    actionHandler: { self.refresh() },
                    cancelHandler: {
                        // Opening the picker changes nothing; cancel must preserve both deadlines.
                        self.refresh()
                    }
                )
            )
        } else {
            // Changing from on to off means user wants to unsnooze.
            alertManager.unSnooze(alertKind: alertKind)
            refresh()
        }
    }
    
    private func createRows() -> [Row] {
        // This replaces the UITableView section/row building from
        // SnoozeViewController.cellForRowAt and titleForHeaderInSection.
        let now = Date()
        func until(_ kind: AlertKind) -> Date? {
            alertManager.getSnoozeParameters(alertKind: kind).activeSnoozeUntil(at: now, clearExpired: false)
        }
        return alertManager.enabledAlertKinds().map { alertKind in
            let inherited: Date?
            switch alertKind {
            case .low: inherited = until(.verylow)
            case .high: inherited = until(.veryhigh)
            default: inherited = nil
            }
            return Row(alertKind: alertKind, sectionTitle: sectionTitle(for: alertKind),
                       individualUntil: until(alertKind), inheritedUntil: inherited)
        }
    }

    private func presentSnoozeAllPicker() {
        // Reused from snoozeAllUISwitchAction(_:) in SnoozeViewController:
        // default to the closest configured Snooze All duration.
        let defaultSnoozeAllPeriodInMinutes = ConstantsAlerts.defaultSnoozeAllPeriodInMinutes
        let snoozeValueMinutes = ConstantsAlerts.snoozeValueMinutes
        var defaultRow = 0
        
        for (index, _) in snoozeValueMinutes.enumerated() {
            if snoozeValueMinutes[index] > defaultSnoozeAllPeriodInMinutes {
                break
            } else {
                defaultRow = index
            }
        }
        
        let picker = PickerViewData(
            withMainTitle: Texts_HomeView.snoozeAllTitle,
            withSubTitle: Texts_Alerts.selectSnoozeTime,
            withData: ConstantsAlerts.snoozeValueStrings,
            selectedRow: defaultRow,
            withPriority: .high,
            actionButtonText: Texts_Alerts.snooze,
            cancelButtonText: Texts_Common.Cancel,
            isFullScreen: true,
            onActionClick: { snoozeIndex in
                // Get the snooze period and apply both timestamps.
                let snoozePeriod = snoozeValueMinutes[snoozeIndex]
                
                UserDefaults.standard.snoozeAllAlertsFromDate = Date()
                UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(Double(snoozePeriod) * 60)
                self.alertManager.refreshSnoozeAllDeadline()
                self.refresh()
            },
            onCancelClick: {
                self.refresh()
            },
            didSelectRowHandler: nil
        )
        picker.pauseScope = "Gælder også Meget lav, Lav og manglende målinger."
        pickerData = SnoozePickerData(picker)
    }
    
    private func sectionTitle(for alertKind: AlertKind) -> String {
        return (alertKind.alertUrgencyType() == .urgent ? "\u{2757}" : "") + alertKind.configurationTitle()
    }
}

/// Value model used to present the shared snooze-duration picker as a SwiftUI sheet.
struct SnoozePickerData: Identifiable {
    let id = UUID()
    let pickerViewData: PickerViewData

    init(_ pickerViewData: PickerViewData) {
        self.pickerViewData = pickerViewData
    }
}

/// Visual scale and action treatment for normal selection and alert handling.
private enum SnoozePickerPresentation {
    case standard
    case standardAlert
    case largeAlert

    var isAlert: Bool {
        self != .standard
    }

    var isLarge: Bool {
        self == .largeAlert
    }

    var iconSize: CGFloat {
        isLarge ? 42 : 28
    }

    var iconWidth: CGFloat {
        isLarge ? 54 : 40
    }

    var titleFont: Font {
        isLarge ? .system(size: 40, weight: .bold) : .title2.weight(.bold)
    }

    var subtitleFont: Font {
        isLarge ? .title2.weight(.semibold) : .body
    }

    var detents: Set<PresentationDetent> {
        // The alert picker needs more room than the standard sheet without obscuring the whole app.
        isLarge ? [.fraction(0.7)] : [.height(390)]
    }
}

/// Shared dark shell that keeps both picker variants structurally identical.
private struct SnoozePickerSheetLayout<Content: View>: View {
    let presentation: SnoozePickerPresentation
    let title: String?
    let subtitle: String?
    let accentColor: Color
    let cancelTitle: String
    let confirmationTitle: String
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let content: Content

    init(
        presentation: SnoozePickerPresentation,
        title: String?,
        subtitle: String?,
        accentColor: Color,
        cancelTitle: String,
        confirmationTitle: String,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.presentation = presentation
        self.title = title
        self.subtitle = subtitle
        self.accentColor = accentColor
        self.cancelTitle = cancelTitle
        self.confirmationTitle = confirmationTitle
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.content = content()
    }

    var body: some View {
        ZStack {
            ConstantsAppColors.homePanelBackground
                .ignoresSafeArea()

            VStack(spacing: 4) {
                HStack(spacing: 14) {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: presentation.iconSize, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: presentation.iconWidth)

                    VStack(alignment: .leading, spacing: presentation.isLarge ? 6 : 3) {
                        if let title, !title.isEmpty {
                            Text(title)
                                .font(presentation.titleFont)
                                .foregroundStyle(ConstantsAppColors.primaryText)
                                .minimumScaleFactor(0.75)
                        }

                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(presentation.subtitleFont)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 8)

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                actionButtons
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)
        }
        .colorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var actionButtons: some View {
        HStack(spacing: 0) {
            if presentation.isAlert {
                // Alert actions retain their red/green meaning at the selected presentation scale.
                Button(action: onCancel) {
                    alertButtonLabel(cancelTitle)
                }
                    .buttonStyle(.borderedProminent)
                    .tint(ConstantsAppColors.urgent)
                    .foregroundStyle(.white)

                Spacer(minLength: 24)

                Button(action: onConfirm) {
                    alertButtonLabel(confirmationTitle)
                }
                    .buttonStyle(.borderedProminent)
                    .tint(ConstantsAppColors.normal)
                    .foregroundStyle(.white)
            } else {
                // In-app snoozing uses normal-sized buttons while preserving the same bottom layout.
                Button(action: onCancel) {
                    Text(cancelTitle)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(ConstantsAppColors.toolbarNeutralAction)

                Spacer(minLength: 24)

                Button(action: onConfirm) {
                    Text(confirmationTitle)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        // The large variant remains prominent through its typography and colors without oversized controls.
        .controlSize(.regular)
    }

    private func alertButtonLabel(_ title: String) -> some View {
        Text(title)
            .font(presentation.isLarge ? .title2.weight(.bold) : .body.weight(.semibold))
            // Increase only the large alert's visible button and tap target without fixed sizing.
            .padding(.horizontal, presentation.isLarge ? 10 : 0)
            .padding(.vertical, presentation.isLarge ? 6 : 0)
    }
}

/// UIKit-backed wheel used only where larger row heights are required for alarm handling.
private struct LargeSnoozeWheelPicker: UIViewRepresentable {
    let data: [String]
    @Binding var selectedRow: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIPickerView {
        let pickerView = UIPickerView()
        pickerView.backgroundColor = .clear
        pickerView.dataSource = context.coordinator
        pickerView.delegate = context.coordinator
        pickerView.selectRow(selectedRow, inComponent: 0, animated: false)
        return pickerView
    }

    func updateUIView(_ pickerView: UIPickerView, context: Context) {
        context.coordinator.parent = self
        pickerView.reloadAllComponents()

        if pickerView.selectedRow(inComponent: 0) != selectedRow {
            pickerView.selectRow(selectedRow, inComponent: 0, animated: false)
        }
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var parent: LargeSnoozeWheelPicker

        init(_ parent: LargeSnoozeWheelPicker) {
            self.parent = parent
        }

        func numberOfComponents(in pickerView: UIPickerView) -> Int {
            1
        }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            parent.data.count
        }

        func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat {
            56
        }

        func pickerView(
            _ pickerView: UIPickerView,
            viewForRow row: Int,
            forComponent component: Int,
            reusing view: UIView?
        ) -> UIView {
            let label = (view as? UILabel) ?? UILabel()
            label.backgroundColor = .clear
            label.adjustsFontForContentSizeCategory = true
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: UIFont.systemFont(ofSize: 36, weight: .bold),
                maximumPointSize: 42
            )
            label.text = parent.data[row]
            label.textAlignment = .center
            label.textColor = .label
            return label
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            parent.selectedRow = row
        }
    }
}

/// Shared snooze selection and callback handling with presentation-specific content.
private struct SnoozePickerPresentationView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @State private var selectedRow: Int
    @State private var actionWasHandled = false

    let pickerData: SnoozePickerData
    let presentation: SnoozePickerPresentation

    init(pickerData: SnoozePickerData, presentation: SnoozePickerPresentation) {
        self.pickerData = pickerData
        self.presentation = presentation
        _selectedRow = State(initialValue: pickerData.pickerViewData.selectedRow)
    }

    var body: some View {
        SnoozePickerSheetLayout(
            presentation: presentation,
            // Both normal-scale variants keep the standard title hierarchy and neutral icon.
            title: presentation.isLarge
                ? pickerData.pickerViewData.largePresentationTitle ?? pickerData.pickerViewData.mainTitle
                : pickerData.pickerViewData.subTitle,
            subtitle: presentation.isLarge
                ? nil
                : pickerData.pickerViewData.mainTitle,
            accentColor: presentation.isLarge
                ? pickerData.pickerViewData.priority == .high
                    ? ConstantsAppColors.urgent
                    : ConstantsAppColors.accent
                : Color(.colorSecondary),
            cancelTitle: pickerData.pickerViewData.cancelTitle ?? Texts_Common.Cancel,
            confirmationTitle: presentation.isAlert
                ? pickerData.pickerViewData.actionTitle ?? Texts_Alerts.snooze
                : Texts_Common.Ok,
            onCancel: cancel,
            onConfirm: confirm
        ) {
            if let scope = pickerData.pickerViewData.pauseScope {
                ViewThatFits(in: .vertical) {
                    Text(scope).fixedSize(horizontal: false, vertical: true)
                    ScrollView { Text(scope).fixedSize(horizontal: false, vertical: true) }
                }
                .font(.subheadline)
                .foregroundStyle(ConstantsAppColors.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            picker
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize || pickerData.pickerViewData.pauseScope != nil
            ? [.large] : presentation.detents)
        .interactiveDismissDisabled(presentation.isLarge)
        .onDisappear(perform: handleInteractiveDismissal)
    }

    @ViewBuilder private var picker: some View {
        if presentation.isLarge {
            // SwiftUI's wheel has a fixed row height, so the alarm variant uses native oversized rows.
            LargeSnoozeWheelPicker(
                data: pickerData.pickerViewData.data,
                selectedRow: $selectedRow
            )
            .frame(maxWidth: .infinity, minHeight: 250)
            .onChange(of: selectedRow, perform: selectionChanged)
        } else {
            Picker("", selection: $selectedRow) {
                ForEach(pickerData.pickerViewData.data.indices, id: \.self) { index in
                    Text(pickerData.pickerViewData.data[index])
                        .tag(index)
                }
            }
            .pickerStyle(.wheel)
            .onChange(of: selectedRow, perform: selectionChanged)
        }
    }

    private func selectionChanged(_ selectedRow: Int) {
        pickerData.pickerViewData.didSelectRowHandler?(selectedRow)
    }

    private func cancel() {
        actionWasHandled = true
        pickerData.pickerViewData.cancelHandler?()
        finish()
    }

    private func confirm() {
        actionWasHandled = true
        pickerData.pickerViewData.actionHandler(selectedRow)
        finish()
    }

    private func handleInteractiveDismissal() {
        // Both normal-scale pickers are swipeable and treat dismissal exactly like Cancel.
        guard !presentation.isLarge, !actionWasHandled else { return }

        actionWasHandled = true
        pickerData.pickerViewData.cancelHandler?()
        UserDefaults.standard.updateSnoozeStatus.toggle()
    }

    private func finish() {
        UserDefaults.standard.updateSnoozeStatus.toggle()
        dismiss()
    }
}

/// Normal-scale snooze picker used by controls inside the app.
struct StandardSnoozePickerView: View {
    let pickerData: SnoozePickerData

    var body: some View {
        SnoozePickerPresentationView(pickerData: pickerData, presentation: .standard)
    }
}

/// Standard picker layout with the same red/green actions as the oversized alert view.
struct StandardAlertSnoozePickerView: View {
    let pickerData: SnoozePickerData

    var body: some View {
        SnoozePickerPresentationView(pickerData: pickerData, presentation: .standardAlert)
    }
}

/// Oversized snooze picker used when an alert demands immediate attention.
struct LargeSnoozePickerView: View {
    let pickerData: SnoozePickerData

    var body: some View {
        SnoozePickerPresentationView(pickerData: pickerData, presentation: .largeAlert)
    }
}
