//
//  AlertsSettingsView.swift
//  xdrip
//
//  Created by Paul Plant on 22/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreData
import os
import SwiftUI
import UserNotifications

/// Scheduling a local notification cannot confirm which device received it.
enum AlertTestStatus: Equatable {
    case idle, requesting, denied, failed
    case submitted(quiet: Bool, lockedScreenDisabled: Bool)

    var message: String {
        switch self {
        case .idle: return "Prøv et almindeligt varsel efter 15 sekunder. Testen ændrer ingen registreringer eller pauser."
        case .requesting: return "Kontrollerer notifikationsindstillinger…"
        case .denied: return "Slå advarsler til i notifikationsindstillingerne."
        case .failed: return "Testen kunne ikke planlægges. Prøv igen."
        case let .submitted(quiet, lockedScreenDisabled):
            var text = "iOS har planlagt en test efter 15 sekunder. Kontrollér selv på iPhone eller ur."
            if quiet { text += " Notifikationslyde er slået fra." }
            if lockedScreenDisabled { text += " Visning på låseskærmen er slået fra." }
            return text
        }
    }
}

/// One visible alarm section backed by the persisted entries for a single AlertKind.
/// Keeping the kind with its rows avoids translating filtered UI positions back into enum raw values.
struct AlertsSettingsSection: Identifiable {
    let alertKind: AlertKind
    let entries: [AlertEntry]

    var id: Int { alertKind.rawValue }
}

// Rules for which alarms and rows are shown are kept with the list model.
@MainActor
final class AlertsSettingsViewModel: ObservableObject {
    @Published var reloadToken = UUID()
    @Published private(set) var highSoonSound: HighSoonAdvisorySound

    private let defaults: UserDefaults
    private let highSoonSoundPlayer: SoundPlayer
    private let coreDataManager: CoreDataManager
    private let alertEntriesAccessor: AlertEntriesAccessor
    private let alertTypesAccessor: AlertTypesAccessor

    /// Keeps the Core Data accessors inside the list model so it can rebuild alarm groups.
    init(coreDataManager: CoreDataManager, defaults: UserDefaults = .standard,
         soundPlayer: SoundPlayer = SoundPlayer()) {
        self.defaults = defaults
        self.highSoonSoundPlayer = soundPlayer
        self.highSoonSound = HighSoonAdvisorySound.load(defaults: defaults)
        self.coreDataManager = coreDataManager
        self.alertEntriesAccessor = AlertEntriesAccessor(coreDataManager: coreDataManager)
        self.alertTypesAccessor = AlertTypesAccessor(coreDataManager: coreDataManager)
    }

    /// Reads every persisted configuration, then exposes only the battery family applicable to the
    /// configured CGM. Inactive family configurations remain stored so their settings survive a
    /// later transmitter change without cluttering this screen.
    var sections: [AlertsSettingsSection] {
        let entriesPerAlertKind = alertEntriesAccessor.getAllEntriesPerAlertKind(alertTypesAccessor: alertTypesAccessor)

        return AlertKind.visibleAlertKinds(for: UserDefaults.standard.cgmTransmitterType).compactMap { alertKind in
            guard alertKind.rawValue < entriesPerAlertKind.count else { return nil }
            return AlertsSettingsSection(alertKind: alertKind, entries: entriesPerAlertKind[alertKind.rawValue])
        }
    }

    /// Refreshes the SwiftUI list after an alarm is added, edited or deleted.
    /// The rows are read again from Core Data through AlertEntriesAccessor.
    func reload() {
        reloadToken = UUID()
    }

    var highSoonSoundTitle: String { title(for: highSoonSound) }

    /// Reuses the normal alert sound catalogue and pushed picker, with its own preview player.
    /// Selecting a row only previews; confirming persists the independent notification preference.
    func highSoonSoundSelection() -> SettingsSelectionListContent {
        let choices = HighSoonAdvisorySound.choices
        return SettingsSelectionListContent(
            title: "Højt om lidt · lyd",
            data: choices.map { title(for: $0) },
            selectedRow: choices.firstIndex(of: highSoonSound),
            actionTitle: Texts_Common.Ok, cancelTitle: Texts_Common.Cancel,
            action: { [weak self] index in
                guard let self else { return }
                self.highSoonSoundPlayer.stopPlaying()
                guard choices.indices.contains(index) else { return }
                let choice = choices[index]
                choice.store(defaults: self.defaults)
                self.highSoonSound = choice
            },
            cancel: { [weak self] in self?.highSoonSoundPlayer.stopPlaying() },
            didSelectRow: { [weak self] index in
                guard let self else { return }
                self.highSoonSoundPlayer.stopPlaying()
                guard choices.indices.contains(index), case .named(let sound) = choices[index] else { return }
                self.highSoonSoundPlayer.playSound(soundFileName: ConstantsSounds.getSoundFile(forSound: sound))
            })
    }

    private func title(for sound: HighSoonAdvisorySound) -> String {
        switch sound {
        case .systemDefault: return "Standardlyd"
        case .silent: return "Ingen lyd"
        case .named(let sound): return ConstantsSounds.getSoundName(forSound: sound)
        }
    }

    /// Returns the visible alarm rows for a section.
    /// If the first alarm for a kind is disabled, only its disabled summary row is shown.
    func rows(for section: AlertsSettingsSection) -> [AlertEntry] {
        if let firstEntry = section.entries.first, firstEntry.isDisabled {
            return Array(section.entries.prefix(1))
        }

        return section.entries
    }

    /// Returns the section title for an alert kind.
    /// Urgent alert kinds include an exclamation marker in the section header.
    func title(for alertKind: AlertKind) -> String {
        (alertKind.alertUrgencyType() == .urgent ? "\u{2757}" : "") + alertKind.configurationTitle()
    }

    /// Builds the edit request for the selected alarm row.
    /// Adjacent alarms define the allowed start-time range.
    func editData(section: AlertsSettingsSection, row: Int) -> AlertEntryEditRequest {
        var minimumStart: Int16 = 0
        if row > 0 {
            minimumStart = section.entries[row - 1].start + 1
        }

        var maximumStart: Int16 = 24 * 60 - 1
        if row < section.entries.count - 1 {
            maximumStart = section.entries[row + 1].start - 1
        }

        return AlertEntryEditRequest(
            alertEntry: section.entries[row],
            minimumStart: minimumStart,
            maximumStart: maximumStart
        )
    }
}

struct AlertEntryEditRequest {
    let alertEntry: AlertEntry
    let minimumStart: Int16
    let maximumStart: Int16
}

private struct PhoneAlarmTest: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("xDrip.phoneAlarmTestDue") private var due: Double = 0
    @State private var testResult = AlertTestStatus.idle
    @State private var delivery = AlarmProbeDelivery.scheduled
    @State private var feltTest: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Test fra iPhone") {
                guard testResult != .requesting else { return }
                testResult = .requesting
                due = 0
                feltTest = nil
                delivery = .scheduled
                Task { await schedule() }
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .disabled(testResult == .requesting || (due > 0 && delivery == .scheduled))
            if (due > 0 || feltTest != nil) && delivery != .scheduled {
                Text(delivery.message)
                if let feltTest {
                    Text(feltTest ? "Du har bekræftet et prik." : "Intet prik mærket. Tjek haptik og Fokus.")
                } else {
                    Text("Mærkede du et prik?").font(.headline)
                    HStack {
                        Button("Ja") { feltTest = true; due = 0 }
                        Button("Nej") { feltTest = false; due = 0 }
                    }.buttonStyle(.bordered)
                }
            } else {
                Text(due > 0 && testResult == .idle ? delivery.message : testResult.message)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .task(id: scenePhase == .active ? due : 0) {
            let deadline = due
            guard scenePhase == .active, deadline > 0, delivery != .delivered else { return }
            let checked = await AlarmProbeDelivery.check(
                identifier: ForecastAlertDeliveryTest.settingsIdentifier, deadline: deadline)
            guard !Task.isCancelled, due == deadline else { return }
            if let checked, checked != .scheduled {
                delivery = checked
            } else {
                due = 0
                testResult = .idle
            }
        }
    }

    @MainActor private func schedule() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
            testResult = .denied
            return
        }
        do {
            center.removeDeliveredNotifications(withIdentifiers: [ForecastAlertDeliveryTest.settingsIdentifier])
            let deadline = Date().timeIntervalSince1970 + 15
            try await center.add(ForecastAlertDeliveryTest.settingsRequest())
            due = deadline
            testResult = .submitted(quiet: settings.soundSetting == .disabled,
                                    lockedScreenDisabled: settings.lockScreenSetting == .disabled)
        } catch { testResult = .failed }
    }
}

struct AlertsSettingsView: View {
    @ObservedObject var viewModel: AlertsSettingsViewModel
    @AppStorage(HighSoonAdvisoryPolicy.enabledKey) private var highSoonAdvisoryEnabled = true
    @ObservedObject private var mealQuiet = MealQuietManager.shared
    @AppStorage(SelectiveAlarmSilence.durationKey) private var silenceDuration = SelectiveAlarmSilence.defaultDurationMinutes
    @State private var settingsSelection: SettingsSelectionListContent?

    let openAlertEntry: (AlertEntryEditRequest) -> Void

    var body: some View {
        List {
            Section("Diskret") {
                AlertAccessAction()
                DiscreetAlertStatusView(controls: true)
            }
            Section {
                PhoneAlarmTest()
            } footer: {
                Text("iPhone fordeler prøven efter 15 sekunder. Prøv uret separat under Libre → Test direkte på ur.")
            }
            Section("Pause for valgte alarmer") {
                SettingsStaticRowView(title: "Varighed",
                    detail: "\(SelectiveAlarmSilence.durationMinutes()) minutter",
                    isEnabled: true, showsDisclosure: true,
                    action: presentSilenceDurationSelection)
                Text(AlarmPauseScope.group).font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Automatisk måltidsro", isOn: Binding(
                    get: { mealQuiet.configured },
                    set: { enabled in
                        if enabled && mealQuiet.durationMinutes == nil {
                            settingsSelection = Self.mealQuietDurationSelection(mealQuiet, activating: true)
                        } else {
                            mealQuiet.setEnabled(enabled)
                        }
                    }
                ))
                if mealQuiet.configured, let duration = mealQuiet.durationMinutes {
                    SettingsStaticRowView(title: "Varighed", detail: "\(duration) minutter",
                        isEnabled: true, showsDisclosure: true,
                        action: { settingsSelection = Self.mealQuietDurationSelection(mealQuiet, activating: false) })
                }
                switch mealQuiet.displayStatus(at: .now) {
                case let .active(until):
                    TimelineView(.explicit([Date(), until])) { context in
                        if context.date < until {
                            Text("Aktiv nu til \(until.formatted(date: .omitted, time: .shortened))")
                                .accessibilityIdentifier("mealQuiet.active")
                        } else {
                            Text("Slået til · Ingen aktiv måltidsro")
                                .accessibilityIdentifier("mealQuiet.ready")
                        }
                    }
                case .assessing:
                    Text("Afventer vurdering · Ingen alarmer er dæmpet af Måltidsro.")
                        .accessibilityIdentifier("mealQuiet.assessing")
                case .waiting:
                    Text(MealQuietManager.waitingDetail)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mealQuiet.waiting")
                    Button(MealQuietManager.stopWaitingTitle) { mealQuiet.end(reason: "Afbrudt af brugeren") }
                case .ready, .disabled:
                    if mealQuiet.configured {
                        Text("Slået til · Ingen aktiv måltidsro")
                            .accessibilityIdentifier("mealQuiet.ready")
                    }
                    if let explanation = mealQuiet.latestExplanation {
                        Text(explanation)
                            .font(.footnote)
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("mealQuiet.latestExplanation")
                    }
                }
            } header: {
                Text("Måltidsro")
            } footer: {
                Text("Starter automatisk efter en gemt registrering med både kulhydrat og bolus, når sikkerhedskontrollerne er opfyldt. Dæmper Høj og Højt om lidt samt Hurtig stigning under højgrænsen. Akut høj og alle lave alarmer fortsætter. En registrering fra et offline Watch starter ikke Måltidsro.")
            }
            ForEach(viewModel.sections) { section in
                Section(viewModel.title(for: section.alertKind)) {
                    let rows = viewModel.rows(for: section)
                    ForEach(Array(rows.enumerated()), id: \.element.objectID) { row, alertEntry in
                        AlertEntrySummaryRow(
                            alertEntry: alertEntry,
                            action: {
                                openAlertEntry(viewModel.editData(section: section, row: row))
                            }
                        )
                    }
                }
            }
            Section {
                Toggle("Højt om lidt", isOn: $highSoonAdvisoryEnabled)
                if highSoonAdvisoryEnabled {
                    SettingsStaticRowView(title: "Lyd",
                        detail: viewModel.highSoonSoundTitle, isEnabled: true, showsDisclosure: true,
                        action: { settingsSelection = viewModel.highSoonSoundSelection() })
                        .accessibilityIdentifier("highSoon.sound")
                }
            } footer: {
                Text("Bruger grænsen og tidsplanen for Høj. Varsler ved en stigende prognose over grænsen inden for 30 minutter, når en bekræftet doseringsprofil giver et positivt, kontrolleret forslag i beregneren. Tryk åbner en ny beregning; beskeden indeholder ingen dosis.")
            }
        }
        .onChange(of: highSoonAdvisoryEnabled) { isEnabled in
            AlertManager.highSoonSettingDidChange(isEnabled: isEnabled)
        }
        .id(viewModel.reloadToken)
        .settingsPushPresentation(selectionList: $settingsSelection)
        .settingsListStyle(title: Texts_Alerts.alertsScreenTitle, titleDisplayMode: .inline)
    }

    private func presentSilenceDurationSelection() {
        let choices = SelectiveAlarmSilence.durationChoices
        settingsSelection = SettingsSelectionListContent(
            title: "Pause for valgte alarmer · varighed", data: choices.map { "\($0) minutter" },
            selectedRow: choices.firstIndex(of: SelectiveAlarmSilence.durationMinutes()),
            actionTitle: Texts_Common.Ok, cancelTitle: Texts_Common.Cancel,
            action: { index in
                guard choices.indices.contains(index) else { return }
                silenceDuration = choices[index]
            }, cancel: nil, didSelectRow: nil)
    }

    @MainActor static func mealQuietDurationSelection(_ mealQuiet: MealQuietManager,
                                                       activating: Bool) -> SettingsSelectionListContent {
        let choices = MealQuietManager.validDurationMinutes
        return SettingsSelectionListContent(
            title: "Måltidsro · varighed",
            data: choices.map { "\($0) minutter" },
            // The shared picker disables OK for the initial row. Start without a valid
            // selection so even the first duration can be explicitly confirmed.
            selectedRow: mealQuiet.durationMinutes.flatMap { choices.firstIndex(of: $0) } ?? -1,
            actionTitle: Texts_Common.Ok, cancelTitle: Texts_Common.Cancel,
            action: { index in
                guard choices.indices.contains(index) else { return }
                mealQuiet.confirmDuration(choices[index], activating: activating)
            }, cancel: nil, didSelectRow: nil)
    }
}

private struct AlertEntrySummaryRow: View {
    let alertEntry: AlertEntry
    let action: () -> Void

    var body: some View {
        SettingsStaticRowView(
            title: title,
            detail: nil,
            isEnabled: true,
            showsDisclosure: true,
            titleColor: alertEntry.isDisabled ? ConstantsAppColors.tertiaryText : nil,
            action: action
        )
    }

    /// Builds the summary text shown in the alarm list.
    /// Combines start time, values, trigger values and alert type name into one title.
    private var title: String {
        guard !alertEntry.isDisabled else {
            return ConstantsAlerts.disabledAlertSymbol + " " + Texts_Common.disabled
        }

        guard let alertKind = AlertKind(rawValue: Int(alertEntry.alertkind)) else {
            return ""
        }

        let separator = " \u{00B7} "
        var text = ""

        if alertKind.supportsAlertSchedules() {
            text = Int(alertEntry.start).convertMinutesToTimeAsString()
            text += separator
        }

        if alertEntry.alertType.enabled && alertKind.needsAlertValue() {
            if alertKind.valueIsABgValue() {
                text += Double(alertEntry.value).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
            } else if alertKind.isTransmitterBatteryAlert {
                // Show Dexcom values in real mV, but keep the compact list row free of the repeated
                // mV suffix. The editor still names the unit where it matters while changing the
                // threshold. Percentage batteries retain their familiar % suffix.
                text += alertKind.displayedAlertValue(fromStoredValue: Int(alertEntry.value)).description
                if alertKind == .batterylow {
                    let unit = alertKind.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType)
                    if !unit.isEmpty {
                        text += " " + unit
                    }
                }
            } else {
                text += alertEntry.value.description
            }

            if alertKind.needsAlertTriggerValue() {
                switch alertKind {
                case .fastdrop:
                    text += " (<"
                case .fastrise:
                    text += " (>"
                default:
                    break
                }

                text += alertKind.valueIsABgValue()
                    ? Double(alertEntry.triggerValue).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
                    : alertEntry.triggerValue.description
                text += ")"
            }

            text += separator
        }

        text += alertEntry.alertType.name + (alertEntry.alertType.enabled ? "" : ConstantsAlerts.disabledAlertSymbolStringToAppend)

        return text
    }
}

enum AlertEntryEditorSetting: Int, CaseIterable {
    case isDisabled
    case start
    case alertType
    case value
    case triggerValue
}

@MainActor
final class AlertEntryEditorViewModel: ObservableObject {
    @Published var isDisabled: Bool
    @Published var start: Int16
    @Published var value: Int16
    @Published var triggerValue: Int16
    @Published var alertKind: Int16
    @Published var alertType: AlertType
    @Published var textEntry: SettingsTextEntryContent?
    @Published var selectionList: SettingsSelectionListContent?
    @Published var datePicker: SettingsDatePickerContent?
    @Published var confirmation: SettingsConfirmationContent?

    let minimumStart: Int16
    let maximumStart: Int16
    let mode: AlertEntryEditorMode

    private let original: AlertEntrySnapshot
    private let coreDataManager: CoreDataManager
    private let scheduleDefaults: UserDefaults
    private let close: () -> Void
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataAlertEntries)

    init(
        mode: AlertEntryEditorMode,
        coreDataManager: CoreDataManager,
        scheduleDefaults: UserDefaults = .standard,
        close: @escaping () -> Void
    ) {
        // Copy the selected alarm into editable SwiftUI state. The Core Data object
        // is left untouched until Save, which keeps Cancel/back behaviour predictable.
        self.mode = mode
        self.coreDataManager = coreDataManager
        self.scheduleDefaults = scheduleDefaults
        self.close = close

        switch mode {
        case let .edit(alertEntry, minimumStart, maximumStart):
            self.isDisabled = alertEntry.isDisabled
            self.start = alertEntry.start
            self.value = alertEntry.value
            self.triggerValue = alertEntry.triggerValue
            self.alertKind = alertEntry.alertkind
            self.alertType = alertEntry.alertType
            self.minimumStart = minimumStart
            self.maximumStart = maximumStart
            self.original = AlertEntrySnapshot(
                isDisabled: alertEntry.isDisabled,
                start: alertEntry.start,
                value: alertEntry.value,
                triggerValue: alertEntry.triggerValue,
                alertKind: alertEntry.alertkind,
                alertTypeID: alertEntry.alertType.objectID
            )

        case let .new(alertKind, minimumStart, maximumStart):
            let defaultAlertType = AlertTypesAccessor(coreDataManager: coreDataManager).getDefaultAlertType()

            self.isDisabled = false
            self.start = minimumStart
            self.value = Int16(alertKind.defaultAlertValue())
            self.triggerValue = Int16(alertKind.defaultAlertTriggerValue())
            self.alertKind = Int16(alertKind.rawValue)
            self.alertType = defaultAlertType
            self.minimumStart = minimumStart
            self.maximumStart = maximumStart
            self.original = AlertEntrySnapshot(
                isDisabled: false,
                start: minimumStart,
                value: Int16(alertKind.defaultAlertValue()),
                triggerValue: Int16(alertKind.defaultAlertTriggerValue()),
                alertKind: Int16(alertKind.rawValue),
                alertTypeID: defaultAlertType.objectID
            )
        }
    }

    /// Returns the rows that should be visible for the current alarm state.
    /// Disabled alarms show only the enabled switch. Trigger rows appear only where required.
    var rows: [AlertEntryEditorSetting] {
        if isDisabled {
            return [.isDisabled]
        }

        if !alertKindValue.supportsAlertSchedules() {
            return [.isDisabled, .alertType]
        }

        if alertKindValue.needsAlertValue() || alertType.enabled {
            if alertKindValue.needsAlertTriggerValue() {
                return AlertEntryEditorSetting.allCases
            }

            return [.isDisabled, .start, .alertType, .value]
        }

        return [.isDisabled, .start, .alertType]
    }

    /// Returns the navigation title for the editor.
    /// Existing alarms use just the alert name. New alarms include the Add prefix.
    var title: String {
        switch mode {
        case .edit:
            return alertKindValue.configurationTitle()
        case .new:
            return Texts_Common.add + " " + alertKindValue.configurationTitle()
        }
    }

    /// Save is only enabled for edited alarms when something has changed.
    var canSave: Bool {
        switch mode {
        case .edit:
            return hasChanges
        case .new:
            return true
        }
    }

    /// Existing alarms can only be deleted when they are not the midnight base row
    /// and there are no unsaved edits.
    var canDelete: Bool {
        guard case .edit = mode else { return false }

        guard alertKindValue.supportsAlertSchedules() else { return false }

        return start != 0 && !hasChanges
    }

    /// Allows adding another alarm after the current one only when the current
    /// editor has no unsaved changes.
    var canAdd: Bool {
        guard case .edit = mode else { return false }

        guard alertKindValue.supportsAlertSchedules() else { return false }

        return !hasChanges
    }

    /// Event-driven alarms always have one all-day entry, so schedule add/delete controls are hidden.
    var showsScheduleActions: Bool {
        return alertKindValue.supportsAlertSchedules()
    }

    /// Writes the editor values back to Core Data or creates a new AlertEntry.
    /// Missed-reading alarms still toggle the existing UserDefaults flag used by
    /// the rest of the app.
    func save() {
        switch mode {
        case let .edit(alertEntry, _, _):
            updateAllEntriesForCurrentKindDisabledState()

            alertEntry.alertkind = alertKind
            alertEntry.alertType = alertType
            alertEntry.start = start
            alertEntry.value = value
            alertEntry.triggerValue = triggerValue

        case .new:
            _ = AlertEntry(
                isDisabled: isDisabled,
                value: Int(value),
                triggerValue: Int(triggerValue),
                alertKind: alertKindValue,
                start: Int(start),
                alertType: alertType,
                nsManagedObjectContext: coreDataManager.mainManagedObjectContext
            )
        }

        saveSchedule(for: alertKind)
        close()
    }

    /// Adding or removing a period can change a pending alarm even during a sensor outage.
    private func saveSchedule(for kind: Int16) {
        guard coreDataManager.saveChanges() else { return }
        if kind == AlertKind.missedreading.rawValue {
            scheduleDefaults.missedReadingAlertChanged = true
        } else if kind == AlertKind.notlooping.rawValue {
            scheduleDefaults.notLoopingAlertChanged = true
        }
    }

    /// Shows the delete confirmation before removing an existing alarm entry.
    func requestDelete() {
        guard case let .edit(alertEntry, _, _) = mode else {
            close()
            return
        }

        confirmation = SettingsConfirmationContent(
            title: Texts_Alerts.confirmDeletionAlert,
            message: nil,
            action: { [weak self] in
                guard let self else { return }

                let deletedAlertKind = alertEntry.alertkind
                self.coreDataManager.mainManagedObjectContext.delete(alertEntry)
                self.saveSchedule(for: deletedAlertKind)
                self.close()
            },
            cancel: nil
        )
    }

    /// Creates the editor mode for adding a new alarm after the current start time.
    /// The caller pushes a second editor so the add flow slides in like the edit flow.
    func newAlertMode() -> AlertEntryEditorMode? {
        guard case .edit = mode else { return nil }

        guard let alertKind = AlertKind(rawValue: Int(alertKind)) else { return nil }

        return .new(
            alertKind: alertKind,
            minimumStart: start + 1,
            maximumStart: maximumStart
        )
    }

    /// Opens the pushed editor for rows that need extra input, such as the start
    /// time, value, trigger value or alert type.
    func select(_ setting: AlertEntryEditorSetting) {
        switch setting {
        case .isDisabled:
            break

        case .start:
            guard start != 0 else { return }

            let midnight = Date().toMidnight()
            datePicker = SettingsDatePickerContent(
                title: alertKindValue.alertTitle(),
                subtitle: Texts_Alerts.alertStart,
                mode: .time,
                date: Date(timeInterval: TimeInterval(Double(start) * 60.0), since: midnight),
                minimumDate: Date(timeInterval: TimeInterval(Double(minimumStart) * 60.0), since: midnight),
                maximumDate: Date(timeInterval: TimeInterval(Double(maximumStart) * 60.0), since: midnight),
                okTitle: Texts_Common.Ok,
                cancelTitle: Texts_Common.Cancel,
                ok: { [weak self] date in
                    self?.start = Int16(date.minutesSinceMidNightLocalTime())
                },
                cancel: nil
            )

        case .value:
            textEntry = makeValueTextEntry(
                title: alertKindValue.alertTitle(),
                message: Texts_Alerts.changeAlertValue,
                currentValue: value,
                update: { [weak self] newValue in
                    self?.value = newValue
                },
                isTriggerValue: false
            )

        case .triggerValue:
            textEntry = makeValueTextEntry(
                title: alertKindValue.alertTitle(),
                message: triggerValueText,
                currentValue: triggerValue,
                update: { [weak self] newValue in
                    self?.triggerValue = newValue
                },
                isTriggerValue: true
            )

        case .alertType:
            showAlertTypeSelection()
        }
    }

    /// Returns the localized row title for the current editor setting.
    func title(for setting: AlertEntryEditorSetting) -> String {
        switch setting {
        case .isDisabled:
            return Texts_Common.enabled
        case .start:
            return Texts_Alerts.alertStart
        case .alertType:
            return Texts_Alerts.alerttype
        case .value:
            return Texts_Alerts.alertValue + alertKindValue.configurationFamilySuffix()
        case .triggerValue:
            return triggerValueText
        }
    }

    /// Returns the right-hand detail text for rows that show the current alarm value.
    func detail(for setting: AlertEntryEditorSetting) -> String? {
        switch setting {
        case .isDisabled:
            return nil
        case .start:
            return Int(start).convertMinutesToTimeAsString()
        case .alertType:
            return format(alertType: alertType)
        case .value:
            return formatted(value: value)
        case .triggerValue:
            return formatted(value: triggerValue)
        }
    }

    private var alertKindValue: AlertKind {
        guard let alertKindValue = AlertKind(rawValue: Int(alertKind)) else {
            fatalError("AlertEntryEditorState could not create AlertKind from the stored value")
        }

        return alertKindValue
    }

    /// Compares the current editor state with the original alarm so toolbar buttons
    /// can apply the enable and disable rules and Back can protect unsaved edits.
    var hasChanges: Bool {
        isDisabled != original.isDisabled ||
            start != original.start ||
            value != original.value ||
            triggerValue != original.triggerValue ||
            alertKind != original.alertKind ||
            alertType.objectID != original.alertTypeID
    }

    /// Returns the correct trigger value label for fast drop and fast rise alarms.
    private var triggerValueText: String {
        switch alertKindValue {
        case .fastdrop:
            return Texts_Alerts.alertWhenBelowValue
        case .fastrise:
            return Texts_Alerts.alertWhenAboveValue
        default:
            return ""
        }
    }

    /// Applies the enabled/disabled state to all alarms of the same kind.
    /// This setting applies to the complete alarm group.
    private func updateAllEntriesForCurrentKindDisabledState() {
        let context = coreDataManager.mainManagedObjectContext
        let fetchRequest: NSFetchRequest<AlertEntry> = AlertEntry.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "alertkind = %i", alertKind)

        do {
            let entries = try context.fetch(fetchRequest)
            for entry in entries {
                entry.isDisabled = isDisabled
            }
        } catch {
            trace("in updateAllEntriesForCurrentKindDisabledState, failed to fetch AlertEntries: %{public}@", log: log, category: ConstantsLog.categoryApplicationDataAlertEntries, type: .error, error.localizedDescription)
        }
    }

    /// Builds the text editor for alarm values and trigger values.
    /// Converts glucose values to mg/dL and Dexcom voltage values to their raw 10 mV unit before
    /// storing because alert evaluation compares the native persisted units.
    private func makeValueTextEntry(
        title: String,
        message: String,
        currentValue: Int16,
        update: @escaping (Int16) -> Void,
        isTriggerValue: Bool
    ) -> SettingsTextEntryContent {
        let valueIsBg = alertKindValue.valueIsABgValue()
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let keyboardType: SettingsKeyboardType = valueIsBg && !isMgDl ? .decimalPad : .numberPad

        let displayedCurrentValue = alertKindValue.displayedAlertValue(fromStoredValue: Int(currentValue))

        return SettingsTextEntryContent(
            title: title,
            message: message,
            keyboardType: keyboardType,
            text: valueIsBg
                ? Double(currentValue).mgDlToMmolAndToString(mgDl: isMgDl)
                : displayedCurrentValue.description,
            placeholder: nil,
            fieldTitle: nil,
            unitText: alertKindValue.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType).toNilIfLength0(),
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            action: { [weak self] text in
                guard var newValue = text.toDouble() else { return }

                var newValueIsValid = true
                if valueIsBg {
                    newValue = newValue.mmolToMgdl(mgDl: isMgDl)
                    newValueIsValid = isTriggerValue
                        ? newValue > ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue && newValue < ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue
                        : newValue > 0.0 && newValue < ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue
                }

                guard newValue < 32767.0, newValueIsValid,
                      let storedValue = self?.alertKindValue.storedAlertValue(fromDisplayedValue: newValue),
                      storedValue < 32767 else { return }

                update(Int16(storedValue))
            },
            cancel: nil,
            validator: nil
        )
    }

    /// Opens the alert type picker and stores the selected AlertType object.
    /// Disabled alert types remain visible with their disabled marker.
    private func showAlertTypeSelection() {
        let allAlertTypes = AlertTypesAccessor(coreDataManager: coreDataManager).getAllAlertTypes()
        let names = allAlertTypes.map(format(alertType:))
        let selectedRow = names.firstIndex(of: format(alertType: alertType)) ?? 0

        selectionList = SettingsSelectionListContent(
            title: Texts_Alerts.alerttype,
            data: names,
            selectedRow: selectedRow,
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            action: { [weak self] index in
                self?.alertType = allAlertTypes[index]
            },
            cancel: {},
            didSelectRow: nil
        )
    }

    /// Formats alert type names for rows and pickers, including the disabled marker
    /// used by Settings rows and pickers.
    private func format(alertType: AlertType) -> String {
        alertType.name + (alertType.enabled ? "" : ConstantsAlerts.disabledAlertSymbolStringToAppend)
    }

    /// Formats alarm values with the correct unit text and glucose unit conversion.
    private func formatted(value: Int16) -> String {
        let unitText = alertKindValue.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType)

        if !unitText.isEmpty {
            if alertKindValue.valueIsABgValue() {
                return Double(value).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl) + " " + unitText
            }

            return alertKindValue.displayedAlertValue(fromStoredValue: Int(value)).description + " " + unitText
        }

        return value.description
    }
}

enum AlertEntryEditorMode {
    case edit(alertEntry: AlertEntry, minimumStart: Int16, maximumStart: Int16)
    case new(alertKind: AlertKind, minimumStart: Int16, maximumStart: Int16)
}

private struct AlertEntrySnapshot {
    let isDisabled: Bool
    let start: Int16
    let value: Int16
    let triggerValue: Int16
    let alertKind: Int16
    // Compare the selected type itself, since different types can share a name.
    let alertTypeID: NSManagedObjectID
}

struct AlertEntryEditorView: View {
    @StateObject private var viewModel: AlertEntryEditorViewModel
    @State private var showsUnsavedChanges = false

    let close: () -> Void

    let openNewAlert: (AlertEntryEditorMode) -> Void

    init(
        mode: AlertEntryEditorMode,
        coreDataManager: CoreDataManager,
        close: @escaping () -> Void,
        openNewAlert: @escaping (AlertEntryEditorMode) -> Void
    ) {
        // The pushed editor owns its view model so local edits survive while child
        // pickers and text-entry screens are pushed on top.
        _viewModel = StateObject(wrappedValue: AlertEntryEditorViewModel(
            mode: mode,
            coreDataManager: coreDataManager,
            close: close
        ))
        self.openNewAlert = openNewAlert
        self.close = close
    }

    var body: some View {
        List {
            Section {
                ForEach(viewModel.rows, id: \.rawValue) { setting in
                    row(for: setting)
                }
            }
        }
        .settingsListStyle(title: viewModel.title, titleDisplayMode: .inline)
        // Only replace Back while the draft differs from the original. Hiding the native
        // button also prevents a swipe or its history menu from silently discarding edits.
        // Child pickers keep their normal navigation and return to this same draft.
        .navigationBarBackButtonHidden(viewModel.hasChanges)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if viewModel.showsScheduleActions {
                    Button {
                        if let mode = viewModel.newAlertMode() {
                            openNewAlert(mode)
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .tint(ConstantsAppColors.toolbarAction)
                    .disabled(!viewModel.canAdd)
                }

                Button(Texts_Common.Ok, action: viewModel.save)
                    .tint(ConstantsAppColors.toolbarAction)
                    .disabled(!viewModel.canSave)
            }

            ToolbarItemGroup(placement: .navigationBarLeading) {
                if viewModel.hasChanges {
                    Button {
                        showsUnsavedChanges = true
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(Texts_Common.back)
                    // Specify both alert buttons explicitly so SwiftUI does not add Cancel
                    // alongside the destructive action. Keep this separate from the delete alert.
                    .alert(isPresented: $showsUnsavedChanges) {
                        Alert(
                            title: Text(Texts_Common.unsavedChanges),
                            primaryButton: .default(Text(Texts_Common.save), action: viewModel.save),
                            secondaryButton: .destructive(Text(Texts_Common.discardChanges), action: close)
                        )
                    }
                }

                if viewModel.showsScheduleActions {
                    Button(role: .destructive, action: viewModel.requestDelete) {
                        Image(systemName: "trash")
                    }
                    .tint(ConstantsAppColors.toolbarDestructiveAction)
                    .disabled(!viewModel.canDelete)
                }
            }
        }
        .settingsPushPresentation(
            textEntry: $viewModel.textEntry,
            selectionList: $viewModel.selectionList,
            datePicker: $viewModel.datePicker
        )
        .alert(item: $viewModel.confirmation) { confirmation in
            Alert(
                title: Text(confirmation.title ?? ""),
                message: confirmation.message.map { Text($0) },
                primaryButton: .destructive(Text(Texts_Common.delete), action: confirmation.action),
                secondaryButton: .cancel(Text(Texts_Common.Cancel)) {
                    confirmation.cancel?()
                }
            )
        }
    }

    /// Builds the SwiftUI row for each alarm editor setting.
    /// Toggle rows update editor state directly. Value rows open the pushed
    /// shared Settings editors.
    @ViewBuilder
    private func row(for setting: AlertEntryEditorSetting) -> some View {
        switch setting {
        case .isDisabled:
            Toggle(isOn: Binding(
                get: { !viewModel.isDisabled },
                set: { viewModel.isDisabled = !$0 }
            )) {
                SettingsRowTextView(title: viewModel.title(for: setting), detail: viewModel.detail(for: setting), isEnabled: true)
            }
            .tint(.green)

        case .start:
            SettingsStaticRowView(
                title: viewModel.title(for: setting),
                detail: viewModel.detail(for: setting),
                isEnabled: viewModel.start != 0,
                showsDisclosure: viewModel.start != 0,
                action: { viewModel.select(setting) }
            )

        case .alertType, .value, .triggerValue:
            SettingsStaticRowView(
                title: viewModel.title(for: setting),
                detail: viewModel.detail(for: setting),
                isEnabled: true,
                showsDisclosure: true,
                action: { viewModel.select(setting) }
            )
        }
    }
}
