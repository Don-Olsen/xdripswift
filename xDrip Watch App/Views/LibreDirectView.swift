import Combine
import SwiftUI
import UserNotifications
import WatchKit

struct LibreDirectView: View {
    @EnvironmentObject private var watchState: WatchStateModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var collector: LibreWatchDirectCollector
    @State private var displayDate = Date()
    @State private var testingHaptic: Int?

    private let displayTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        // Keep timer-driven redraws, but never use a suspended timer's date as now.
        let _ = displayDate
        let now = Date()
        let presentation = watchState.directLibrePresentation(stage: collector.state.stage, at: now)
        let statusColor = presentation.statusColor

        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: watchState.libreWatchOwnership == .watch ? "applewatch.radiowaves.left.and.right" : "iphone")
                    .font(.title2)
                    .foregroundStyle(statusColor)

                Text(watchState.libreWatchOwnership == .iphone && watchState.phoneReturnCheck?.confirmedAt == nil &&
                     watchState.phoneReturnCheck != nil ? "iPhone forsøger" : Texts_WatchApp.directConnectionTitle(presentation))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(statusColor)

                if watchState.libreWatchOwnership == .watch,
                   watchState.isShowingDirectLibreReading || collector.state.directReading != nil {
                    let isCurrent = watchState.directLibreReadingIsCurrent(at: now)
                    let isRecovering = collector.state.connectionRecoveryIsInProgress
                    let hasFinalReading = watchState.isShowingDirectLibreReading
                    let showsLiveReading = hasFinalReading && isCurrent && !isRecovering && collector.state.stage == .receiving
                    if !hasFinalReading {
                        Text("WAITING FOR MATCHING CALIBRATION")
                            .font(.caption.bold())
                            .foregroundStyle(Color.orange)
                    }

                    if hasFinalReading {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(watchState.bgValueStringInUserChosenUnit())
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                                .minimumScaleFactor(0.7)
                            if isCurrent {
                                Text(watchState.trendArrow())
                                    .font(.title2.bold())
                            }
                        }
                        .foregroundStyle(showsLiveReading ? Color.primary : Color.orange)
                        Text(watchState.bgUnitString())
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if collector.state.directReading != nil {
                        Text("Native sensor: \(collector.nativeGlucoseText(isMgDl: watchState.isMgDl)) \(watchState.bgUnitString())")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if hasFinalReading {
                        Text(Texts_WatchApp.directReadingAge(presentation))
                            .font(.caption2)
                            .foregroundStyle(showsLiveReading ? Color.secondary : Color.orange)
                    }
                }

                if let check = watchState.phoneReturnCheck, watchState.libreWatchOwnership == .iphone {
                    if let date = check.confirmedAt {
                        Text("Ny måling på iPhone kl. \(date.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                        if check.notificationsEnabled != true {
                            Text("Tjek beskedtilladelse på iPhone").font(.caption.bold()).foregroundStyle(.orange)
                        }
                    } else {
                        Text("Ny måling mangler. Tjek Bluetooth og åbn xDrip på iPhone.")
                            .font(.caption.bold()).foregroundStyle(.orange)
                    }
                } else {
                    Text(collector.state.detailText)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                }

                if let issue = watchState.returnIssue, watchState.libreWatchOwnership == .watch {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }

                if let error = watchState.libreWatchTakeoverIssue ?? collector.state.lastBluetoothError {
                    Text(error)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(collector.state.connectionRecoveryIsInProgress ? .orange : .red)
                }

                controls

                if let storageIssue = watchState.libreWatchStorageIssue {
                    Text(storageIssue)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.orange)
                }

                if let warning = watchState.localAlarmReadinessWarning {
                    Text(warning)
                        .font(.caption2.bold())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Alarmadvarsel: \(warning)")
                }

                if watchState.libreWatchOwnership == .watch, WatchMirror.load() != nil {
                    let last = UserDefaults.standard.object(forKey: "watchMirrorLastAccepted") as? Date
                    Text(last.map { now.timeIntervalSince($0) > 180
                         ? "Deling forsinket · senest " + $0.formatted(date: .abbreviated, time: .shortened)
                         : "Sendt til server kl. " + $0.formatted(date: .omitted, time: .shortened) }
                         ?? "Deling afventer første måling")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Label(watchState.localAlarmRoute, systemImage: "bell")
                    .font(.caption.bold())
                if let period = watchState.discreetPeriod, period.active(at: now) {
                    Text("Diskret modtaget · til \(period.until.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                }
                Text(watchState.localAlarmStatus)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if let period = watchState.mealQuietPeriod, period.isActive(at: now) {
                    VStack(spacing: 2) {
                        Text("Måltidsro til \(period.until.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                        Button("Afslut") { watchState.endMealQuiet() }
                            .font(.caption2)
                    }
                    .accessibilityElement(children: .contain)
                }
                if watchState.canRequestLocalAlarmPermission {
                    Button("Tillad Watch-notifikationer") {
                        watchState.requestLocalAlarmPermission()
                    }
                    .font(.caption2)
                }

                WatchLocalNotificationTest()
                NavigationLink("Afprøv vibrationer") {
                    List {
                        Text("Kun en prøve med åben app. Ændrer ingen alarmer.")
                            .font(.caption2).foregroundStyle(.secondary)
                        ForEach([2, 3, 1], id: \.self) { count in
                            Button(count == 1 ? "Høj · 1 signal" : (count == 2 ? "Lav · 2 signaler" : "Meget lav · 3 signaler")) {
                                testingHaptic = count
                            }
                            .disabled(testingHaptic != nil)
                        }
                    }
                    .task(id: testingHaptic) {
                        guard let count = testingHaptic else { return }
                        defer { testingHaptic = nil }
                        for _ in 0..<count {
                            guard scenePhase == .active, !Task.isCancelled else { return }
                            WKInterfaceDevice.current().play(count == 1 ? .notification : .click)
                            do { try await Task.sleep(nanoseconds: 420_000_000) } catch { return }
                        }
                    }
                }
                .font(.caption2)
                if let identity = collector.state.redactedSensorIdentity {
                    Text(identity)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }

                Text("Experimental — do not use for treatment decisions")
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.orange)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 5)
        }
        .navigationTitle("Libre")
        .onAppear {
            displayDate = Date()
            watchState.refreshDirectLibreReadingFreshness(at: displayDate)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { displayDate = Date() }
        }
        .onReceive(displayTimer) { date in
            displayDate = date
            watchState.refreshDirectLibreReadingFreshness(at: date)
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch watchState.libreWatchOwnership {
        case .iphone:
            Button("Tag uret med") {
                collector.takeOverLibre()
            }
            .buttonStyle(.borderedProminent)
            .disabled(watchState.libreWatchDirectSession?.isValid != true)

        case .watch:
            if collector.state.stage == .failed {
                Button("Reconnect") {
                    collector.resumeDirectReceptionIfOwned()
                }
                .buttonStyle(.borderedProminent)
            }

            Button(watchState.returnPreparation != nil ? "Tjekker iPhone …" :
                   (watchState.returnIssue == nil ? "Skift til iPhone" : "Prøv skift igen")) {
                collector.returnLibreToPhone()
            }
            .disabled(watchState.returnPreparation != nil || collector.state.stage == .returningToPhone)

        case .releasingToWatch:
            ProgressView("Releasing iPhone")

        case .releasingToPhone:
            ProgressView("Afventer iPhone")
            Text("Uret er frakoblet. Åbn xDrip på iPhone og tjek målinger og alarmer.")
                .font(.caption).foregroundStyle(.orange)
            Button("Tjek skift igen") {
                collector.returnLibreToPhone()
            }
            .disabled(!watchState.phoneIsReachable)

        case .recovery:
            if watchState.libreWatchPreparationNeedsRecovery {
                Button("Tag uret med") { collector.takeOverLibre() }
                    .buttonStyle(.borderedProminent)
            } else {
                Text("Åbn xDrip på iPhone og kontrollér sensoren under Enheder.")
                    .font(.caption).foregroundStyle(.orange)
                Button("Hent status") { watchState.requestWatchStateUpdate() }
            }
        }
    }
}

private struct WatchLocalNotificationTest: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("libreWatchLocalTestDue") private var due: Double = 0
    @State private var delivery = AlarmProbeDelivery.scheduled
    @State private var sound = false
    @State private var requesting = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 5) {
            if due > 0 && delivery == .scheduled {
                Text("Prøven er planlagt. watchOS styrer levering i baggrunden.")
            } else if due > 0 {
                Text(delivery.message)
                Text("Mærkede du et prik?").bold()
                HStack {
                    Button("Ja") { answer(true) }
                    Button("Nej") { answer(false) }
                }
            } else {
                if let message { Text(message).foregroundStyle(.secondary) }
                Toggle("Lyd i prøven", isOn: $sound).disabled(requesting)
                Button("Test direkte på ur") {
                    requesting = true
                    Task { await schedule() }
                }.disabled(requesting)
                Text("Lokalt varsel om 15 sekunder. Ændrer ingen alarmer. Uden lyd kan en åben app give ét prik.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption2)
        .task(id: scenePhase == .active ? due : 0) {
            let deadline = due
            guard scenePhase == .active, deadline > 0, delivery != .delivered else { return }
            let checked = await AlarmProbeDelivery.check(identifier: LibreWatchAlarmTest.identifier, deadline: deadline)
            guard !Task.isCancelled, due == deadline else { return }
            if let checked, checked != .scheduled { delivery = checked }
            else { due = 0 }
        }
    }

    @MainActor private func schedule() async {
        defer { requesting = false }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
            message = "Prøven kræver tilladelse til varsler på uret."
            return
        }
        do {
            center.removeDeliveredNotifications(withIdentifiers: [LibreWatchAlarmTest.identifier])
            let deadline = Date().timeIntervalSince1970 + LibreWatchAlarmTest.delay
            try await center.add(LibreWatchAlarmTest.request(sound: sound))
            delivery = .scheduled
            due = deadline
        } catch {
            message = "Uret kunne ikke planlægge prøven. Prøv igen."
        }
    }

    private func answer(_ felt: Bool) {
        due = 0
        message = felt ? "Du mærkede prøven på uret." : "Tjek Fokus og haptisk feedback på uret. Prøv med appen åben."
    }
}

extension LibreWatchConnectionPresentation {
    var statusColor: Color {
        switch emphasis {
        case .neutral: return .primary
        case .healthy: return .green
        case .attention: return .orange
        case .failure: return .red
        }
    }
}

#Preview {
    LibreDirectView(collector: LibreWatchDirectCollector())
        .environmentObject(WatchStateModel())
}
