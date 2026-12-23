import HealthKit
import SwiftUI

/// Optional history only. No observer, workout session, treatment import or write authorization.
/// The walk store receives completed intervals. Pulse, steps and medications stay in this view.
@MainActor
enum WalkHealthHistory {
    nonisolated static let walksKey = "walkHistory.readCompletedWalks"
    nonisolated static let medicationsKey = "walkHistory.readMedicationEvents"
    nonisolated static let days = 90

    struct Walk: Identifiable {
        let id: UUID
        let interval: DateInterval
        let minutes: Int
        let details: [String]
    }

    struct MedicationEntry: Identifiable {
        let id: UUID
        let name: String
        let time: Date
        let status: String
    }

    static var workoutReadTypes: Set<HKObjectType> {
        [HKObjectType.workoutType(), HKQuantityType(.heartRate),
         HKQuantityType(.stepCount), HKQuantityType(.distanceWalkingRunning)]
    }

    static func refreshWalksIfEnabled() async {
        guard HKHealthStore.isHealthDataAvailable(),
              UserDefaults.standard.bool(forKey: walksKey) else { return }
        // A temporary query failure must never be treated as an empty replacement.
        _ = try? await loadWalks(store: HKHealthStore())
    }

    static func loadWalks(store: HKHealthStore) async throws -> [Walk] {
        guard UserDefaults.standard.bool(forKey: walksKey) else { return [] }
        if let loadingWalks { return try await loadingWalks.value }
        let token = UUID()
        loadingID = token
        let task = Task { try await queryWalks(store: store) }
        loadingWalks = task
        defer { if loadingID == token { loadingWalks = nil } }
        return try await task.value
    }

    private static var loadingWalks: Task<[Walk], Error>?
    private static var loadingID: UUID?

    private static func queryWalks(store: HKHealthStore) async throws -> [Walk] {
        try await replaceWalkHistory(fetch: {
            let now = Date()
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                historyWindow(now), HKQuery.predicateForWorkouts(with: .walking)
            ])
            let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)],
                sortDescriptors: [SortDescriptor(\HKWorkout.startDate, order: .reverse)])
            return try await query.result(for: store).compactMap { summarize($0, now: now) }
        }, merge: { WalkPlanStore.mergeHealthWalks($0) })
    }

    private static var revision = 0

    static func disableWalks() {
        loadingWalks?.cancel()
        loadingWalks = nil
        loadingID = nil
        revision &+= 1
        UserDefaults.standard.set(false, forKey: walksKey)
        WalkPlanStore.mergeHealthWalks([])
    }

    /// Check consent again after the query in case the user disabled reads while it ran.
    static func replaceWalkHistory(defaults: UserDefaults = .standard,
                                   fetch: () async throws -> [Walk],
                                   merge: ([DateInterval]) -> Void) async throws -> [Walk] {
        guard defaults.bool(forKey: walksKey) else { return [] }
        revision &+= 1
        let thisRevision = revision
        let walks = try await fetch()
        try Task.checkCancellation()
        guard thisRevision == revision, defaults.bool(forKey: walksKey) else { return [] }
        merge(walks.map(\.interval))
        return walks
    }

    private static func historyWindow(_ now: Date) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-Double(days) * 86400),
                                    end: now, options: [.strictStartDate, .strictEndDate])
    }

    static func walkInterval(activity: HKWorkoutActivityType, start: Date, end: Date,
                             duration: TimeInterval, now: Date) -> DateInterval? {
        // The technical Libre session is .other. Never treat it, inferred steps or future
        // workouts as a completed walk. Use elapsed timestamps for matching across sources.
        guard activity == .walking, start < end, end <= now,
              start >= now.addingTimeInterval(-Double(days) * 86400),
              duration.isFinite, duration > 0, duration <= end.timeIntervalSince(start) + 1
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func summarize(_ workout: HKWorkout, now: Date) -> Walk? {
        guard let interval = walkInterval(activity: workout.workoutActivityType,
            start: workout.startDate, end: workout.endDate, duration: workout.duration, now: now)
        else { return nil }
        let heart = HKQuantityType(.heartRate)
        let pulse = workout.statistics(for: heart)?.averageQuantity()?
            .doubleValue(for: .count().unitDivided(by: .minute()))
        let steps = workout.statistics(for: HKQuantityType(.stepCount))?.sumQuantity()?.doubleValue(for: .count())
        let metres = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
        var details = metrics(metres: metres, steps: steps, pulse: pulse)
        if #available(iOS 27, *), let zones = workout.zoneGroup(for: heart),
           let longest = zones.zoneDurations.max(by: { $0.duration < $1.duration }),
           longest.duration.isFinite, longest.duration > 0,
           let offset = zones.configuration.zones.firstIndex(where: { $0.index == longest.zone.index }) {
            details.append("Mest tid i pulszone \(offset + 1)")
        }
        return Walk(id: workout.uuid, interval: interval,
                    minutes: max(1, Int((workout.duration / 60).rounded())), details: details)
    }

    static func metrics(metres: Double?, steps: Double?, pulse: Double?) -> [String] {
        var summary: [String] = []
        if let metres, metres.isFinite, metres > 0 {
            let distance = Measurement(value: metres, unit: UnitLength.meters)
            summary.append(distance.formatted(.measurement(width: .abbreviated, usage: .road)))
        }
        if let steps, steps.isFinite, steps > 0 {
            summary.append("\(steps.formatted(.number.precision(.fractionLength(0)))) skridt")
        }
        if let pulse, pulse.isFinite, pulse > 0 {
            summary.append("Gns. puls \(pulse.formatted(.number.precision(.fractionLength(0))))")
        }
        return summary
    }

    @available(iOS 26, *)
    static func statusText(_ status: HKMedicationDoseEvent.LogStatus) -> String {
        switch status {
        case .taken: return "Indtaget"
        case .skipped: return "Sprunget over"
        case .snoozed: return "Påmindelse udsat"
        case .notificationNotSent, .notInteracted, .notLogged: return "Ingen registrering"
        @unknown default: return "Ukendt status"
        }
    }

    @available(iOS 26, *)
    static func medications(store: HKHealthStore) async throws -> [MedicationEntry] {
        let medications = try await HKUserAnnotatedMedicationQueryDescriptor().result(for: store)
        var names: [HKHealthConceptIdentifier: String] = [:]
        for item in medications {
            names[item.medication.identifier] = item.medication.displayText
        }
        guard !names.isEmpty else { return [] }
        let now = Date()
        let query = HKSampleQueryDescriptor(predicates: [.sample(
            type: HKObjectType.medicationDoseEventType(), predicate: historyWindow(now))],
            sortDescriptors: [SortDescriptor(\HKSample.startDate, order: .reverse)])
        return try await query.result(for: store).compactMap { sample in
            guard let event = sample as? HKMedicationDoseEvent, event.startDate <= now,
                  let name = names[event.medicationConceptIdentifier] else { return nil }
            return MedicationEntry(id: event.uuid, name: name, time: event.startDate,
                                   status: statusText(event.logStatus))
        }
    }
}

@MainActor
struct WalkHealthHistoryView: View {
    @AppStorage(WalkHealthHistory.walksKey) private var readsWalks = false
    @AppStorage(WalkHealthHistory.medicationsKey) private var readsMedications = false
    @State private var walks: [WalkHealthHistory.Walk] = []
    @State private var medications: [WalkHealthHistory.MedicationEntry] = []
    @State private var walkError: String?
    @State private var medicationError: String?
    @State private var busy = false
    @State private var refreshID = 0
    @Environment(\.scenePhase) private var phase

    private enum Request { case refresh, walks, medications }

    var body: some View {
        List {
            if HKHealthStore.isHealthDataAvailable() {
                HealthDaySections(refreshID: refreshID)
                access
                if readsWalks { walkList.privacySensitive() }
                if readsMedications { medicationList.privacySensitive() }
            } else {
                Text("Sundhed er ikke tilgængelig på denne enhed.")
            }
        }
        .navigationTitle("Apple Sundhed")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            refreshID &+= 1
            HealthDayStore.shared.refresh(force: true)
            await load(.refresh)
        }
        .onChange(of: readsWalks) { enabled in
            if enabled { Task { await load(.refresh) } }
        }
        .task(id: phase) {
            if phase == .active { await load(.refresh) }
        }
    }

    private var access: some View {
        Section {
            Toggle("Gåture fra Sundhed", isOn: Binding(get: { readsWalks }, set: { enabled in
                if enabled {
                    Task { await load(.walks) }
                } else {
                    WalkHealthHistory.disableWalks()
                    walks = []
                    walkError = nil
                }
            }))
            if #available(iOS 26, *) {
                Toggle("Medicin fra Sundhed", isOn: Binding(get: { readsMedications }, set: { enabled in
                    if enabled {
                        Task { await load(.medications) }
                    } else {
                        readsMedications = false
                        medications = []
                        medicationError = nil
                    }
                }))
                if readsMedications {
                    Button("Vælg medicin") { Task { await load(.medications) } }
                }
            }
            if busy { ProgressView("Henter historik…") }
            if let walkError { Text(walkError).foregroundStyle(.secondary) }
            if let medicationError { Text(medicationError).foregroundStyle(.secondary) }
        } header: {
            Text("Gåture og medicin")
        } footer: {
            Text("De seneste \(WalkHealthHistory.days) dage. xDrip gemmer kun gåturenes start og slut til prognosekontrol og måltidshistorik. Slå gåture fra for at fjerne de hentede ture. Medicin vises kun her. Der ændres ingen doser eller påmindelser.")
        }
        .disabled(busy)
    }

    private var walkList: some View {
        Section("Registrerede gåture") {
            if walks.isEmpty && !busy && walkError == nil {
                Text("Ingen synlige gåture. Se træningspas og adgang i Sundhed.").foregroundStyle(.secondary)
            }
            ForEach(walks) { walk in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(walk.minutes) min · \(walk.interval.start.formatted(date: .abbreviated, time: .shortened))")
                    if !walk.details.isEmpty {
                        Text(walk.details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var medicationList: some View {
        Section("Medicin i Sundhed") {
            if medications.isEmpty && !busy && medicationError == nil {
                Text("Ingen synlige registreringer. Tjek dit valg i Sundhed.").foregroundStyle(.secondary)
            }
            ForEach(medications) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name)
                    Text("\(entry.status) · \(entry.time.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.privacySensitive()
            }
        }
    }

    private func load(_ request: Request) async {
        guard !busy, HKHealthStore.isHealthDataAvailable(),
              request != .refresh || readsWalks || readsMedications else { return }
        busy = true
        defer { busy = false }
        let store = HKHealthStore()
        if request == .walks || (request == .refresh && readsWalks) {
            walkError = nil
            do {
                if request == .walks {
                    try await store.requestAuthorization(toShare: [], read: WalkHealthHistory.workoutReadTypes)
                    readsWalks = true
                }
                walks = try await WalkHealthHistory.loadWalks(store: store)
            } catch {
                if Task.isCancelled { return }
                walks = []
                walkError = "Kunne ikke hente gåture. Tjek adgang i Sundhed og prøv igen."
            }
        }
        if #available(iOS 26, *), request == .medications || (request == .refresh && readsMedications) {
            medicationError = nil
            do {
                if request == .medications {
                    try await store.requestPerObjectReadAuthorization(
                        for: HKObjectType.userAnnotatedMedicationType(), predicate: nil)
                    readsMedications = true
                }
                medications = try await WalkHealthHistory.medications(store: store)
            } catch {
                if Task.isCancelled { return }
                medications = []
                medicationError = "Kunne ikke hente medicin. Tjek adgang i Sundhed og prøv igen."
            }
        }
    }
}
