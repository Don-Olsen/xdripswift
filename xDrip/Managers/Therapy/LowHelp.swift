import Combine
import SwiftUI

/// Independent of the prediction, the pen profile and the age of a gram estimate.
/// Compare the measured value before formatting. 70 and 71 mg/dL can both read 3.9.
struct LowHelpReading: Equatable {
    let date: Date
    let mgdl: Double
    let manual: Bool

    var low: Bool { mgdl < LowSoonAlertPolicy.currentMinimumMgdl }
    func fresh(at now: Date) -> Bool {
        (20...600).contains(mgdl) && (0...GlucoseForecastEngine.maximumGlucoseAge).contains(now.timeIntervalSince(date))
    }
    init(date: Date, mgdl: Double, manual: Bool) {
        self.date = date
        self.mgdl = mgdl
        self.manual = manual
    }
    init(_ record: ManualDoseGlucoseRecord) {
        self.init(date: record.measuredAt, mgdl: record.valueMgdl, manual: true)
    }
}

struct LowHelpFacts: Equatable {
    let reading: LowHelpReading?
    let conflicting: Bool
    let due: Date?
    let unavailable: Bool
    var low: Bool { reading?.low == true }
    var priority: Bool { low || due != nil || unavailable }

    init(sensor: LowHelpReading?, manual: LowHelpReading?, due: Date?, unavailable: Bool, now: Date) {
        let cgm = sensor.flatMap { $0.fresh(at: now) ? $0 : nil }
        let check = manual.flatMap { $0.fresh(at: now) ? $0 : nil }
        self.due = due
        self.unavailable = unavailable
        if let cgm, let check {
            conflicting = cgm.low != check.low
            reading = conflicting ? (cgm.low ? cgm : check) : (check.date >= cgm.date ? check : cgm)
        } else {
            conflicting = false
            reading = cgm ?? check
        }
    }
}

/// One monitor for the local therapy session only. The optional Watch Internet
/// display never enters this path. No polling, second CGM or additional alarm.
@MainActor final class LowHelpMonitor: ObservableObject {
    static let shared = LowHelpMonitor()
    private weak var core: CoreDataManager?
    private var observation: AnyCancellable?
    private var sensor: LowHelpReading?
    private var expiry: Task<Void, Never>?
    private var lastPriority = false
    private var lastDue: Date?
    @Published private(set) var revision: UInt = 0

    func monitors(_ store: CoreDataManager) -> Bool { core === store }

    func configure(_ core: CoreDataManager) {
        self.core = core
        observation = LowFollowUpStore.shared.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.changed() }
        }
        refresh(core)
    }

    func refresh(_ core: CoreDataManager) {
        guard monitors(core) else { return }
        let accessor = BgReadingsAccessor(coreDataManager: core)
        let latest = RootApplicationCoordinator.latestLowSoonReading(using: accessor)
        receive(date: latest?.timeStamp, mgdl: latest?.finalValue, sensorID: latest?.sensor?.id)
        LowFollowUpStore.shared.refresh(core)
        changed()
    }

    func receive(date: Date?, mgdl: Double?, sensorID: String?) {
        guard core != nil else { return }
        var fresh: LowHelpReading?
        if let date, let mgdl, let sensorID, !sensorID.isEmpty, UserDefaults.standard.isMaster {
            let item = LowHelpReading(date: date, mgdl: mgdl, manual: false)
            if item.fresh(at: .now) { fresh = item }
        }
        let previous = sensor
        sensor = fresh
        if let fresh {
            LowFollowUpStore.shared.observeReading(measuredAt: fresh.date, glucoseMgdl: fresh.mgdl, now: .now)
        } else {
            LowFollowUpStore.shared.invalidateReading()
        }
        if previous != sensor, previous?.low == true || fresh?.low == true || facts().priority || lastPriority {
            changed()
        }
    }

    func facts(manual: ManualDoseGlucoseRecord? = nil, now: Date = .now) -> LowHelpFacts {
        let store = LowFollowUpStore.shared
        let saved = store.manualCheck.map(LowHelpReading.init)
        var check = saved
        if let manual {
            let explicit = LowHelpReading(manual)
            if explicit.fresh(at: now) && (explicit.low || saved?.low != true || saved?.fresh(at: now) != true) {
                check = explicit
            }
        }
        return LowHelpFacts(sensor: sensor, manual: check, due: store.pending?.dueAt,
                            unavailable: store.unavailable, now: now)
    }

    private func changed() {
        let now = Date()
        let current = facts(now: now)
        let transition = current.priority != lastPriority || current.due != lastDue
        lastPriority = current.priority
        lastDue = current.due
        revision &+= 1
        if transition {
            LiveActivityManager.shared.lowHelpChanged()
            NotificationCenter.default.post(name: LowFollowUpStore.changed, object: self)
        }
        expiry?.cancel()
        let manual = LowFollowUpStore.shared.manualCheck.map(LowHelpReading.init)
        guard current.priority, let first = [sensor, manual].compactMap({ $0 }).filter({ $0.fresh(at: now) })
                .map(\.date).min() else { return }
        let delay = first.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 0.1).timeIntervalSince(now)
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.1, delay))) } catch { return }
            self?.changed()
        }
    }
}

struct HomeLowHelp: View {
    @ObservedObject private var monitor = LowHelpMonitor.shared
    let canOpenCalculator: Bool
    let open: () -> Void
    var body: some View {
        let info = monitor.facts()
        if info.priority {
            Button(action: { if canOpenCalculator { open() } }) {
                HStack(spacing: 10) {
                    Image(systemName: info.low ? "exclamationmark.triangle.fill" : "clock.badge.exclamationmark")
                        .foregroundStyle(info.low ? Color.red : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.low ? "Lavt blodsukker" : "Kontrol af blodsukker").font(.headline)
                        if let due = info.due {
                            TimelineView(.explicit([Date.distantPast, due])) { _ in
                                Text(Date() >= due ? "Mål nu" : "Kontrol kl. \(due.formatted(date: .omitted, time: .shortened))")
                            }
                        } else {
                            Text(info.unavailable ? "Tjek registreringerne" :
                                    (canOpenCalculator ? "Åbn hjælp ved føling" : "Kontrollér med fingerprik og følg din plan ved føling."))
                        }
                    }.font(.subheadline)
                    Spacer()
                    if canOpenCalculator { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading).padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain).disabled(!canOpenCalculator).privacySensitive().accessibilityIdentifier("home.lowHelp")
        }
    }
}

/// Keep the editor mounted while the glucose changes. Saving a finger check
/// can itself resolve a follow-up, and must not discard the meal underneath.
struct LowHelpPanel: View {
    let core: CoreDataManager
    @ObservedObject var model: PenDoseCalculatorViewModel
    @ObservedObject private var store = LowFollowUpStore.shared
    private enum Editor: Identifiable {
        case finger, intake, existing(TreatmentSnapshot)
        var id: String {
            switch self {
            case .finger: return "finger"
            case .intake: return "intake"
            case .existing: return "existing"
            }
        }
    }
    @State private var editor: Editor?
    @State private var showFailure = false
    @State private var verifyAdditional = false

    var body: some View {
        let facts = model.lowHelp
        Group {
            if facts.priority || editor != nil {
                VStack(alignment: .leading, spacing: 12) {
                    if facts.priority {
                        header(facts)
                        if let event = store.pending {
                            followUp(event)
                        } else if let recent = store.recentFast, facts.low, !facts.unavailable,
                                  Date().timeIntervalSince(recent.date) <= CarbohydrateAdvice.recentFastCarbohydrateInterval {
                            clarify(recent)
                        }
                        if facts.unavailable {
                            Text("Kunne ikke kontrollere indtag. Tjek Historik, før du registrerer igen.")
                        }
                        if model.canLogLowIntake {
                            Button("Registrér fingerprik") { editor = .finger }
                                .buttonStyle(.borderedProminent).accessibilityIdentifier("lowHelp.finger")
                            if !facts.unavailable {
                                Button("Registrér nyt indtag mod lavt blodsukker") {
                                    if store.pending != nil || store.recentFast != nil { verifyAdditional = true }
                                    else { editor = .intake }
                                }
                                    .confirmationDialog("Har du taget flere hurtige kulhydrater?", isPresented: $verifyAdditional,
                                                        titleVisibility: .visible) {
                                        Button("Ja, registrér ekstra indtag") { editor = .intake }
                                        Button("Annuller", role: .cancel) {}
                                    } message: { Text("Registrér kun det, du har taget ud over det, der allerede er gemt.") }
                                    .accessibilityIdentifier("lowHelp.intake")
                            }
                        }
                        if facts.low || facts.due != nil {
                            Text("Reagér straks ved forværring. Ring 112 ved svær forvirring eller bevidstløshed. Giv intet gennem munden, hvis personen ikke kan synke sikkert.")
                                .font(.footnote)
                        }
                        LowHistoryButton(core: core)
                    }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .padding().background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 18))
                .privacySensitive()
                .sheet(item: $editor) { choice in
                    switch choice {
                    case .finger:
                        NavigationStack {
                            TreatmentEditorScreen(coreDataManager: core, treatmentToEdit: nil, initialType: .BgCheck,
                                                  onSave: finished, onCancel: { editor = nil })
                        }
                    case .intake: entry(.quickCarbs(0))
                    case .existing(let item): entry(.edit(item))
                    }
                }
                .alert("Tjek registreringen i Historik", isPresented: $showFailure) {
                    Button("OK", role: .cancel) {}
                } message: { Text("Kunne ikke bekræfte posten. Kontrollér den, før du prøver igen.") }
            }
        }
    }

    private func entry(_ state: TreatmentEditorState) -> some View {
        TreatmentEditorContainerView(coreDataManager: core, editorState: state,
                                     onSave: finished, onCancel: { editor = nil })
    }
    private func finished() {
        editor = nil
        LowHelpMonitor.shared.refresh(core)
        model.scheduleCalculation(debounce: false)
    }

    @ViewBuilder private func header(_ facts: LowHelpFacts) -> some View {
        Label(facts.low ? "Lavt blodsukker" : "Kontrol af blodsukker",
              systemImage: facts.low ? "exclamationmark.triangle.fill" : "clock")
            .font(.headline).foregroundStyle(facts.low ? Color.red : Color.orange)
        if let reading = facts.reading {
            let value = PenDoseDisplayFormatter.glucose(reading.mgdl, mgdl: model.glucoseUnitIsMgdl)
            let source = reading.manual ? "Fingerprik" : "Sensor"
            Text("\(value) \(model.glucoseUnitIsMgdl ? "mg/dL" : "mmol/L") · \(source) kl. \(time(reading.date))")
                .font(.headline).monospacedDigit()
        } else {
            Text("Ingen frisk måling. Kontrollér med fingerprik.")
        }
        if facts.conflicting {
            Text("Sensor og fingerprik er uenige. Kontrollér med fingerprik.")
        } else if facts.low {
            Text("Hvis du ikke har behandlet følingen og kan synke sikkert, så tag hurtige kulhydrater nu. Kontrollér med fingerprik, hvis symptomer og sensor ikke stemmer.")
        }
        Text("Insulinforslag sat på pause").font(.subheadline.bold())
    }

    @ViewBuilder private func followUp(_ event: LowFollowUp) -> some View {
        Text("\(PenDoseDisplayFormatter.carbs(event.grams)) g mod lavt blodsukker kl. \(time(event.takenAt))")
        TimelineView(.explicit([Date.distantPast, event.dueAt])) { _ in
            if Date() >= event.dueAt {
                Text("Mål nu · kontrol kl. \(time(event.dueAt))").font(.title3.bold())
                Text("Er blodsukkeret stadig lavt, så følg din plan for ny behandling og mål igen.")
            } else {
                Text("Mål igen kl. \(time(event.dueAt)) · \(event.dueAt, style: .timer)").font(.headline)
            }
        }
        if let issue = store.notificationIssue { Text(issue).font(.footnote) }
        if store.possibleDuplicate { Text("Mulig dobbeltregistrering. Tjek Historik.").bold() }
        if model.canLogLowIntake {
            Button("Ret indtag eller tidspunkt") {
                store.refresh(core)
                guard store.pending == event, let row = store.editablePendingEntry(in: core) else {
                    showFailure = true
                    return
                }
                editor = .existing(TreatmentSnapshot(treatmentEntry: row))
            }
        }
    }

    @ViewBuilder private func clarify(_ item: CarbohydrateAdviceResult.FastCarbohydrates) -> some View {
        Text("Tog du de registrerede \(PenDoseDisplayFormatter.carbs(item.grams)) g kl. \(time(item.date)) mod lavt blodsukker?")
        if model.canLogLowIntake {
            Button("Ja, bekræft indtaget") {
                store.refresh(core)
                guard store.pending == nil, let row = store.editableFastEntry(for: item, in: core),
                      row.notes?.isEmpty != false, row.value == item.grams, row.date == item.date else {
                    showFailure = true
                    return
                }
                let change = TreatmentEditorViewModel(coreDataManager: core, treatmentToEdit: row)
                change.forLowGlucose = true
                guard change.isRescueEntry, change.enteredValue.toDouble() == item.grams,
                      change.saveTreatment() else { showFailure = true; return }
                finished()
            }.buttonStyle(.bordered).accessibilityIdentifier("lowHelp.confirm")
            Button("Nej, eller ret registreringen") {
                store.refresh(core)
                guard let row = store.editableFastEntry(for: item, in: core) else { showFailure = true; return }
                editor = .existing(TreatmentSnapshot(treatmentEntry: row))
            }
        }
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
