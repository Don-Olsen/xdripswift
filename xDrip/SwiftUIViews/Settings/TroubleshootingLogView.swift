import Combine
import SwiftUI
import UIKit

/// Main-actor bridge between the queue-confined store and SwiftUI.
///
/// The store posts only after a useful record changes. Observing on the main queue gives an already
/// open screen live updates without exposing the store's mutable cache or file queue to the view.
@MainActor
final class TroubleshootingLogViewModel: ObservableObject {
    @Published private(set) var report: TroubleshootingLogReportBuilder?
    @Published private(set) var isExporting = false
    private let reportQueue = DispatchQueue(label: "xdrip.troubleshooting-report", qos: .userInitiated)
    private var reloadInProgress = false
    private var reloadRequested = false
    @Published private(set) var deliveryStatus = WatchDeliveryEvidenceTransfer.shared.status

    private let store: TroubleshootingLogStore
    private let appInfoProvider: () -> TroubleshootingLogAppInfo
    private var changeObserver: NSObjectProtocol?
    private var deliveryObserver: NSObjectProtocol?

    init(
        store: TroubleshootingLogStore = .shared,
        appInfoProvider: @escaping () -> TroubleshootingLogAppInfo = { .current() }
    ) {
        self.store = store
        self.appInfoProvider = appInfoProvider
        reload()
        changeObserver = NotificationCenter.default.addObserver(
            forName: .troubleshootingLogDidChange,
            object: store,
            queue: .main
        ) { [weak self] _ in
            // NotificationCenter's closure is not actor-annotated even when its delivery queue is
            // `.main`. Make the actor hop explicit so future strict-concurrency builds preserve the
            // same guarantee rather than relying on an implementation detail of the callback queue.
            Task { @MainActor [weak self] in
                self?.reload()
            }
        }
        deliveryObserver = NotificationCenter.default.addObserver(forName: .watchDeliveryEvidenceChanged,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.deliveryStatus = WatchDeliveryEvidenceTransfer.shared.status
                }
            }
    }

    deinit {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
        if let deliveryObserver { NotificationCenter.default.removeObserver(deliveryObserver) }
    }

    func reload() {
        guard !reloadInProgress else {
            reloadRequested = true
            return
        }
        reloadInProgress = true
        // Only configuration uses the main Core Data context. Wait for store writes elsewhere.
        let store = store
        let info = appInfoProvider()
        let usesMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let timeZone = TimeZone.current
        reportQueue.async(execute: DispatchWorkItem { [weak self] in
            let snapshot = TroubleshootingLogReportBuilder(
                entries: store.snapshot(), usesMgDl: usesMgDl, appInfo: info,
                generatedAt: Date(), timeZone: timeZone)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.report = snapshot
                self.reloadInProgress = false
                if self.reloadRequested {
                    self.reloadRequested = false
                    self.reload()
                }
            }
        })
    }

    /// Copy and Share use the complete snapshot visible at the tap. Avoid formatting a full
    /// export on every incoming sensor or Watch event when nobody requested one.
    func exportReport(_ completion: @escaping @MainActor (String) -> Void) {
        guard let report, !isExporting else { return }
        isExporting = true
        reportQueue.async(execute: DispatchWorkItem { [weak self] in
            let text = report.reportText
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isExporting = false
                completion(text)
            }
        })
    }
}

/// Consumer-facing view of the safe activity history.
///
/// Every retained troubleshooting entry is available, with an optional presentation-only text
/// filter over the same controlled sentence shown in each row. The typed query is applied only when
/// the user submits Search so the keyboard can be dismissed before they read the results. Copy and
/// Share deliberately retain the complete report so a temporary screen filter cannot silently
/// produce incomplete support information. App and device information remains export-only, and
/// developer trace attachments remain on the parent Troubleshooting screen and are never read here.
struct TroubleshootingLogView: View {
    @StateObject private var viewModel: TroubleshootingLogViewModel
    @State private var copied = false
    @State private var filterText = ""
    @State private var appliedFilterText = ""
    @FocusState private var filterFieldIsFocused: Bool
    @State private var evidenceURL: URL?
    @State private var sharingEvidence = false
    @State private var evidenceExportFailed = false
    @State private var reportShareItem: TroubleshootingLogShareItem?
    @State private var hasAppeared = false

    init(
        store: TroubleshootingLogStore = .shared,
        coreDataManager: CoreDataManager? = nil
    ) {
        // Reuse the production cadence detector instead of guessing from a source name. This
        // manager instance is read-only in this view: the report asks it only for recent cadence,
        // so opening Activity Log cannot reprocess or otherwise modify glucose history.
        let bgPostProcessingManager = coreDataManager.map {
            BgPostProcessingManager(coreDataManager: $0, nightscoutSyncManager: nil, healthKitManager: nil)
        }
        _viewModel = StateObject(wrappedValue: TroubleshootingLogViewModel(
            store: store,
            appInfoProvider: {
                // Read the complete active Dexcom context for each report snapshot. Both channel
                // accessors apply their default in memory without materializing it merely by
                // opening this view. G6 has no disposable sensor code, while G7-family sensors add
                // the scanned code that was used for Primary authentication.
                let dexcomContext = coreDataManager.flatMap { coreDataManager in
                    let activePeripheral = BLEPeripheralAccessor(coreDataManager: coreDataManager)
                        .getBLEPeripherals()
                        .first(where: { $0.shouldconnect && ($0.dexcomG5 != nil || $0.dexcomG7 != nil) })

                    if let dexcomG5 = activePeripheral?.dexcomG5 {
                        return TroubleshootingDexcomContext(
                            useOtherApp: dexcomG5.useOtherApp,
                            bluetoothChannel: TroubleshootingDexcomBluetoothChannel(
                                dexcomG5.effectiveDexcomG6BluetoothSlot()
                            ),
                            sensorCode: nil,
                            voltageA: Int(dexcomG5.voltageA),
                            voltageB: Int(dexcomG5.voltageB),
                            batteryFamily: .g5
                        )
                    }
                    if let dexcomG7 = activePeripheral?.dexcomG7 {
                        return TroubleshootingDexcomContext(
                            useOtherApp: dexcomG7.useOtherApp,
                            bluetoothChannel: TroubleshootingDexcomBluetoothChannel(
                                dexcomG7.effectiveDexcomG7BluetoothSlot()
                            ),
                            sensorCode: dexcomG7.sensorCode,
                            voltageA: Int(dexcomG7.voltageA),
                            voltageB: Int(dexcomG7.voltageB),
                            batteryFamily: .g7
                        )
                    }
                    return nil
                }
                return .current(
                    currentSourceCanUseFiveMinuteReadings: bgPostProcessingManager?.currentSourceCanUseFiveMinuteReadings(),
                    dexcomContext: dexcomContext
                )
            }
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            filterField

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    deliveryEvidenceSection
                    if let report = viewModel.report {
                        let visibleDayGroups = dayGroups(for: report)
                        if report.entries.isEmpty {
                            emptyState
                        } else if visibleDayGroups.isEmpty {
                            noResultsState
                        } else {
                            ForEach(visibleDayGroups) { group in
                                daySection(group, report: report)
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(ConstantsUI.listBackGroundColor.ignoresSafeArea())
        // The parent destination is already named Troubleshooting. Naming the viewer Activity Log
        // preserves that hierarchy instead of repeating "Troubleshooting" on consecutive screens.
        .navigationTitle(Texts_SettingsView.activityLogSectionTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                OnlineHelpButton(topic: .activityLog)

                Button(action: copyReport) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel(copied ? "Copied" : "Copy Troubleshooting Log")
                .disabled(viewModel.report == nil || viewModel.isExporting)

                Button {
                    viewModel.exportReport { reportShareItem = TroubleshootingLogShareItem(text: $0) }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel("Share Troubleshooting Log")
                .disabled(viewModel.report == nil || viewModel.isExporting)
            }
        }
        .onAppear {
            // StateObject requests the first snapshot during initialization. Avoid immediately
            // loading the same bounded file and Core Data context a second time on the first frame.
            if hasAppeared {
                viewModel.reload()
            } else {
                hasAppeared = true
            }
        }
        .sheet(isPresented: $sharingEvidence) {
            if let evidenceURL { WatchDeliveryEvidenceShareSheet(url: evidenceURL) }
        }
        .sheet(item: $reportShareItem) { item in
            TroubleshootingLogTextShareSheet(text: item.text)
        }
    }

    private var deliveryEvidenceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("Hent lokal Watch-log") {
                WatchDeliveryEvidenceTransfer.shared.requestFromWatch()
            }
            Text(viewModel.deliveryStatus)
                .font(.caption)
                .foregroundStyle(ConstantsAppColors.secondaryText)
            Button("Del leveringslog") {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("WatchDeliveryEvidence.json")
                do {
                    try WatchDeliveryEvidenceTransfer.shared.supportData().write(to: url, options: .atomic)
                    evidenceURL = url
                    evidenceExportFailed = false
                    sharingEvidence = true
                } catch { evidenceExportFailed = true }
            }
            if evidenceExportFailed {
                Text("Leveringsloggen kunne ikke klargøres til deling.").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// Lives outside the `ScrollView` so the user can always refine or clear the query, including
    /// when the submitted text matches no entries. Editing does not repeatedly rebuild a covered
    /// list. The keyboard Search action applies the completed query and then reveals the results.
    private var filterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .accessibilityHidden(true)

            TextField(Texts_SettingsView.activityLogFilterPlaceholder, text: $filterText)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.search)
                .focused($filterFieldIsFocused)
                .onSubmit(applyFilter)
                .onChange(of: filterText) { newValue in
                    // Clearing the field has only one useful interpretation, so restore the complete
                    // list immediately instead of requiring Search to submit an empty query.
                    if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        appliedFilterText = ""
                    }
                }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func applyFilter() {
        appliedFilterText = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        filterFieldIsFocused = false
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.page")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(ConstantsAppColors.tertiaryText)

            Text("No troubleshooting information was recorded during the previous 24 hours.")
                .multilineTextAlignment(.center)
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }

    /// Distinguishes a valid search with no matches from an Activity Log that has no retained history.
    /// Keep this intentionally brief and visually consistent with native unavailable-content states.
    private var noResultsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(ConstantsAppColors.tertiaryText)

            Text(Texts_SettingsView.activityLogNoResults)
                .multilineTextAlignment(.center)
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }

    /// Groups the newest-first visible entries without changing their order inside each local day.
    private func dayGroups(for report: TroubleshootingLogReportBuilder) -> [TroubleshootingLogDayGroup] {
        var groups = [TroubleshootingLogDayGroup]()
        let calendar = report.calendar

        for entry in report.entries(matching: appliedFilterText) {
            let day = calendar.startOfDay(for: entry.timestamp)
            if groups.last?.day == day {
                groups[groups.count - 1].entries.append(entry)
            } else {
                groups.append(TroubleshootingLogDayGroup(day: day, entries: [entry]))
            }
        }
        return groups
    }

    private func daySection(_ group: TroubleshootingLogDayGroup, report: TroubleshootingLogReportBuilder) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = group.entries.first {
                Text(report.dayText(for: first))
                    .font(.headline)
                    .foregroundStyle(ConstantsAppColors.primaryText)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 8)
            }

            // This can contain thousands of long Watch diagnostics in a single day. The outer
            // LazyVStack only defers whole days; keep the rows lazy as well.
            LazyVStack(spacing: 0) {
                ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                    troubleshootingRow(entry, reportBuilder: report)
                    if index < group.entries.count - 1 {
                        Divider().padding(.leading, 8)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func troubleshootingRow(_ entry: TroubleshootingLogEntry, reportBuilder: TroubleshootingLogReportBuilder) -> some View {
        let time = reportBuilder.timeText(for: entry)
        let message = reportBuilder.message(for: entry)
        // These items deliberately use SwiftUI's standard HStack spacing. Fixed icon and timestamp
        // columns introduced invisible trailing space inside both views, which made the row appear
        // to have several unrelated gaps even though its declared stack spacing was small.
        return HStack(alignment: .firstTextBaseline) {
            // Temporarily hide the semantic row symbol while evaluating the denser text-first layout.
            // Keep the mapping below intact so restoring the symbols after device testing is trivial.
//            Image(systemName: symbol(for: entry))
//                .font(compactRowFont.weight(.semibold))
//                .foregroundStyle(color(for: entry))

            Text(time)
                .font(compactRowFont.monospacedDigit())
                .foregroundStyle(ConstantsAppColors.secondaryText)

            Text(message)
                .font(compactRowFont)
                .foregroundStyle(ConstantsAppColors.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        // VoiceOver receives the same controlled sentence as Copy and Share, with the visual columns
        // combined into one natural utterance.
        .accessibilityLabel("\(time), \(message)")
    }

    /// A semantic caption keeps the visible timestamp and message compact while continuing to follow
    /// the user's Dynamic Type setting. No fixed widths are imposed, so scaling cannot create
    /// artificial whitespace. The hidden symbol uses this same font when enabled again.
    private var compactRowFont: Font { .caption }

    private func symbol(for entry: TroubleshootingLogEntry) -> String {
        switch entry.kind {
        case .glucoseAccepted: return "drop.fill"
        case .watchDiagnostic: return "applewatch"
        case let .bluetooth(activity):
            switch activity {
            case .connectionFailed, .connectionTimedOut, .poweredOff, .unauthorized, .pairingFailed:
                return "antenna.radiowaves.left.and.right.slash"
            case .scanning, .connecting, .connected, .connectionRestored, .disconnected,
                 .pairingRequested, .pairingSucceeded:
                return "antenna.radiowaves.left.and.right"
            }
        case .bluetoothDevice: return "antenna.radiowaves.left.and.right"
        case .cgm: return "sensor.tag.radiowaves.forward.fill"
        case let .follower(_, activity):
            switch activity {
            case .loginStarted: return "person.crop.circle"
            case .loginSucceeded, .recovered: return "person.crop.circle.badge.checkmark"
            case .loginFailed: return "person.crop.circle.badge.xmark"
            case .loggedOut: return "rectangle.portrait.and.arrow.right"
            case .sessionExpired: return "person.crop.circle.badge.clock"
            case .downloadStarted, .downloadSucceeded, .downloadFailed, .noReadings, .retryScheduled:
                return "network"
            }
        case .sensor: return "sensor.tag.radiowaves.forward.fill"
        case .sensorLabelScan: return "barcode.viewfinder"
        case .sensorNoise: return "waveform.path.ecg"
        case .sensorHealthAlert: return "exclamationmark.triangle.fill"
        case .transmitterReadSuccess, .sensorCoverage: return "antenna.radiowaves.left.and.right"
        case let .dexcomBattery(_, status, _, _):
            return dexcomBatterySystemName(status: status)
        case .calibrationAccepted, .transmitterCalibration: return "scope"
        case let .alert(_, activity):
            return activity == .notificationsDenied || activity == .suppressedBySnooze || activity == .notificationDismissed || activity == .disabled ? "bell.slash.fill" : "bell.fill"
        case let .integration(.watch, activity):
            switch activity {
            case .failed, .permissionDenied:
                return "exclamationmark.applewatch"
            case .succeeded, .recovered:
                // The checked Watch symbol requires iOS 17. The event text still describes success on iOS 16.
                if #available(iOS 17.0, *) {
                    return "checkmark.applewatch"
                }
                return "applewatch"
            case .started, .noData, .restarted, .ended:
                return "applewatch"
            }
        case let .integration(name, _):
            switch name {
            case .nightscout, .nightscoutImport, .nightscoutBackfill, .nightscoutGlucose,
                 .nightscoutCalibration, .nightscoutTreatments, .nightscoutDeviceStatus,
                 .nightscoutProfile, .nightscoutAuth: return "cloud.fill"
            case .healthKit: return "heart.text.square.fill"
            case .liveActivity: return "iphone"
            case .calendar: return "calendar"
            case .contactImage: return "person.crop.circle"
            case .osAid: return "arrow.left.arrow.right"
            case .watch, .watchStatus, .watchConnectivity: return "applewatch"
            }
        case .heartbeatReceived: return "heart.circle.fill"
        case let .configuration(activity):
            switch activity {
            case .modeChanged: return "person.2.fill"
            case .followerSourceChanged: return "arrow.triangle.branch"
            case .cgmSourceChanged, .cgmSourceDisconnected: return "sensor.tag.radiowaves.forward.fill"
            case .keepAliveChanged: return "gearshape.2.fill"
            case .dexcomConnectionModeChanged: return "person.2.fill"
            case .dexcomBluetoothChannelChanged: return "antenna.radiowaves.left.and.right"
            case .therapySourceChanged: return "cross.case.fill"
            case .liveActivityChanged: return "iphone"
            case .aidFollowerChanged: return "waveform.path.ecg"
            case .patientAliasChanged: return "person.text.rectangle.fill"
            case .credentialChanged: return "key.fill"
            case .followerVersionChanged: return "number.circle.fill"
            case .postProcessingSettings: return "waveform.path.ecg.rectangle"
            case .heartbeatSubscriptionsChanged: return "antenna.radiowaves.left.and.right"
            }
        case let .dataManagement(activity):
            switch activity {
            case .deletionCompleted, .cleanupCompleted: return "trash.fill"
            case .automaticCleanupChanged, .retentionChanged, .backupCreated, .backupRestored: return "externaldrive.fill"
            case .operationFailed: return "externaldrive.badge.exclamationmark"
            }
        case let .glucoseManagement(activity):
            switch activity {
            case .changed: return "pencil"
            case .deleted: return "trash.fill"
            }
        case let .treatment(activity):
            switch activity {
            case .added: return "plus.circle.fill"
            case .edited: return "pencil"
            case .deleted: return "trash.fill"
            }
        case .app: return "text.document"
        }
    }

    /// Uses the same modern battery symbols as the device details view while retaining its existing
    /// fallback names for iOS 16. This keeps older supported phones readable instead of requesting
    /// an SF Symbol that did not exist on their system version.
    private func dexcomBatterySystemName(status: DexcomBatteryStatus) -> String {
        if #available(iOS 17.0, *) {
            switch status {
            case .unknown, .red: return "battery.0percent"
            case .yellow: return "battery.25percent"
            case .green: return "battery.100percent"
            }
        }

        switch status {
        case .unknown, .red: return "minus.plus.batteryblock.slash"
        case .yellow: return "minus.plus.batteryblock"
        case .green: return "minus.plus.batteryblock.fill"
        }
    }

    private func color(for entry: TroubleshootingLogEntry) -> Color {
        switch entry.kind {
        case let .bluetooth(activity) where [.connectionFailed, .connectionTimedOut, .poweredOff, .unauthorized, .pairingFailed].contains(activity):
            return .orange
        case let .cgm(_, activity) where [.nfcScanFailed, .nfcScanTimedOut, .nfcUnavailable].contains(activity):
            return .orange
        case let .follower(_, activity) where activity == .loginFailed || activity == .downloadFailed:
            return .orange
        case let .integration(_, activity) where activity == .failed || activity == .permissionDenied:
            return .orange
        case .sensorLabelScan(.failed):
            return .orange
        case let .alert(_, activity) where activity == .notificationsDenied:
            return .orange
        case .dataManagement(.operationFailed):
            return .orange
        case let .calibrationAccepted(_, readiness):
            switch readiness?.overall {
            case .good: return ConstantsAppColors.normal
            case .caution: return ConstantsAppColors.caution
            case .bad: return ConstantsAppColors.urgent
            case nil: return ConstantsAppColors.navigationTint
            }
        case let .transmitterCalibration(activity):
            switch activity {
            case .processing, .completedHigh: return ConstantsAppColors.normal
            case .completedLow: return ConstantsAppColors.caution
            case .rejected, .notPermitted: return ConstantsAppColors.urgent
            }
        case let .dexcomBattery(_, status, _, _):
            switch status {
            case .unknown: return ConstantsAppColors.navigationTint
            case .green: return ConstantsAppColors.normal
            case .yellow: return ConstantsAppColors.caution
            case .red: return ConstantsAppColors.urgent
            }
        default:
            return ConstantsAppColors.navigationTint
        }
    }

    private func copyReport() {
        viewModel.exportReport { text in
            UIPasteboard.general.string = text
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                copied = false
            }
        }
    }
}

private struct TroubleshootingLogShareItem: Identifiable {
    let id = UUID()
    let text: String
}

private struct TroubleshootingLogTextShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Lightweight presentation grouping only. It is never persisted as a second history format.
private struct TroubleshootingLogDayGroup: Identifiable {
    let day: Date
    var entries: [TroubleshootingLogEntry]

    var id: Date { day }
}

private struct WatchDeliveryEvidenceShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
