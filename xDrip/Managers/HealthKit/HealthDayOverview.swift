import Combine
import HealthKit
import SwiftUI

/// A display-only summary. No treatment entries, persisted samples or forecast inputs.
struct HealthDayOverview: Sendable {
    let fetchedAt: Date
    let day: Date
    let rest: HealthRestAndTraining.Summary?
    let rows: [HealthDailyQuantities.Row]
    let partial: Bool

    static let enabledKey = "healthDayOverview.readAutomatically"
    static func enable(in defaults: UserDefaults) {
        defaults.set(true, forKey: enabledKey)
        // Respect an earlier explicit opt-out from retaining completed walks.
        if defaults.object(forKey: WalkHealthHistory.walksKey) == nil {
            defaults.set(true, forKey: WalkHealthHistory.walksKey)
        }
    }

    static let readTypes: Set<HKObjectType> =
        HealthDailyQuantities.readTypes.union(HealthRestAndTraining.readTypes)
            .subtracting([HKQuantityType(.insulinDelivery)])
    static let identifiers = Set(readTypes.map(\.identifier))

    var hasValues: Bool {
        !rows.isEmpty || rest?.sleepMinutes != nil || rest?.workoutCount != nil
    }

    static func interval(_ day: Date, now: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let range = calendar.dateInterval(of: .day, for: day), range.start < now else { return nil }
        return DateInterval(start: range.start, end: min(now, range.end))
    }

    // Unknown changes, a new day, and incomplete snapshots require a fresh read.
    static func incrementalTypes(_ changed: Set<String>, previous: Self?, now: Date) -> Set<String>? {
        guard let previous, !previous.partial, previous.fetchedAt <= now,
              previous.day == Calendar.current.startOfDay(for: now),
              !changed.isEmpty, changed.isStrictSubset(of: identifiers) else { return nil }
        return changed
    }

    static func load(store: HKHealthStore, day: Date, now: Date = Date(),
                     previous: Self? = nil, changes: Set<String>? = nil) async throws -> Self {
        guard let range = interval(day, now: now) else { throw CancellationError() }
        async let values = try HealthDailyQuantities.load(store: store, from: range.start, to: range.end,
                                                         changes: changes, prior: previous?.rows ?? [])
        let rest: HealthRestAndTraining.Summary?
        if let changes, changes.isDisjoint(with: HealthRestAndTraining.readTypes.map(\.identifier)) {
            rest = previous?.rest
        } else {
            rest = try? await HealthRestAndTraining.load(store: store, from: range.start, to: range.end)
        }
        let result = try await values
        try Task.checkCancellation()
        return .init(fetchedAt: now, day: range.start, rest: rest, rows: result.rows,
                     partial: result.partial || rest?.partial != false)
    }

    static func needsRefresh(last: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let last, calendar.isDate(last, inSameDayAs: now), now >= last else { return true }
        return now.timeIntervalSince(last) >= 300
    }
}

/// One observer while the app is in use. No background delivery, GPS or workout session.
/// Changes during a refresh window trigger a single trailing refresh. Going inactive
/// cancels pending work. A returning app always catches up without a new permission sheet.
@MainActor
final class HealthDayStore: ObservableObject {
    static let shared = HealthDayStore()
    @Published private(set) var today: HealthDayOverview?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var requesting = false
    private var active = false
    private var health: HKHealthStore?
    private var observer: HKObserverQuery?
    private var query: Task<Void, Never>?
    private var trailing: Task<Void, Never>?
    private var revision = 0
    private var pending = Set<String>()
    private var enabled: Bool { UserDefaults.standard.bool(forKey: HealthDayOverview.enabledKey) }

    private init() {}

    func setActive(_ foreground: Bool) {
        active = foreground
        guard foreground, enabled, HKHealthStore.isHealthDataAvailable() else {
            stop()
            return
        }
        let store = health ?? HKHealthStore()
        health = store
        if observer == nil {
            let descriptors = HealthDayOverview.readTypes.compactMap { type -> HKQueryDescriptor? in
                guard let sample = type as? HKSampleType else { return nil }
                return HKQueryDescriptor(sampleType: sample, predicate: nil)
            }
            let changes = HKObserverQuery(queryDescriptors: descriptors) { [weak self] observer, types, done, error in
                defer { done() }
                guard error == nil else { return }
                let changed = types.map { Set($0.map(\.identifier)) }
                Task { @MainActor in
                    guard let self, self.observer === observer else { return }
                    self.refresh(changed: changed)
                }
            }
            observer = changes
            store.execute(changes)
        }
        refresh()
    }

    func connect() async {
        guard !requesting, HKHealthStore.isHealthDataAvailable() else { return }
        requesting = true
        defer { requesting = false }
        do {
            // The existing therapy permission coordinator also requests write access.
            // Keep this authorization independent of the user's chosen treatment source.
            try await HKHealthStore().requestAuthorization(toShare: [], read: HealthDayOverview.readTypes)
            HealthDayOverview.enable(in: .standard)
            today = nil
            message = nil
            if active { setActive(true) }
        } catch {
            message = "Adgangen kunne ikke åbnes. Prøv igen, når telefonen er låst op."
        }
    }

    func disable() {
        UserDefaults.standard.set(false, forKey: HealthDayOverview.enabledKey)
        stop()
        today = nil
        message = nil
    }

    private func stop() {
        if let observer { health?.stop(observer) }
        observer = nil
        trailing?.cancel()
        trailing = nil
        query?.cancel()
        query = nil
        pending.removeAll()
        revision &+= 1
        busy = false
    }

    func invalidateSnapshot() {
        today = nil
        stop()
        if active { setActive(true) }
    }

    func refresh(force: Bool = false, changed: Set<String>? = nil) {
        guard enabled, active else { return }
        if let changed, !changed.isEmpty {
            pending.formUnion(changed)
        } else {
            pending = HealthDayOverview.identifiers
        }
        drain(force: force)
    }

    private func drain(force: Bool = false) {
        guard enabled, active, let health else { return }
        let now = Date()
        guard query == nil, !pending.isEmpty else { return }
        if !force && !HealthDayOverview.needsRefresh(last: today?.fetchedAt, now: now) {
            if trailing == nil {
                let delay = max(1, min(300, (today?.fetchedAt ?? now).addingTimeInterval(300).timeIntervalSince(now)))
                trailing = Task { [weak self] in
                    do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    catch { return }
                    self?.trailing = nil
                    self?.drain()
                }
            }
            return
        }
        trailing?.cancel()
        trailing = nil
        let generation = revision
        busy = true
        if today?.day != Calendar.current.startOfDay(for: now) { today = nil }
        let previous = today
        let changes = HealthDayOverview.incrementalTypes(pending, previous: previous, now: now)
        pending.removeAll()
        query = Task { [weak self] in
            if changes?.contains(HKObjectType.workoutType().identifier) != false {
                await WalkHealthHistory.refreshWalksIfEnabled()
            }
            guard !Task.isCancelled else { return }
            let result = try? await HealthDayOverview.load(store: health, day: now, now: now,
                                                          previous: previous, changes: changes)
            guard let self, !Task.isCancelled, self.revision == generation, self.active, self.enabled else { return }
            self.today = result
            self.message = result == nil ? "Kunne ikke hente dagens data." : nil
            self.busy = false
            self.query = nil
            self.drain()
        }
    }
}

struct HealthDayLink: View {
    @ObservedObject private var store = HealthDayStore.shared
    @AppStorage(HealthDayOverview.enabledKey) private var enabled = false

    var body: some View {
        NavigationLink {
            WalkHealthHistoryView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple Sundhed").font(.body.weight(.medium)).foregroundStyle(.primary)
                    if enabled, let today = store.today, Calendar.current.isDateInToday(today.day) {
                        let text = Self.summary(today)
                        if !text.isEmpty {
                            Text(text).font(.footnote).foregroundStyle(.secondary).privacySensitive()
                        }
                    } else if !enabled {
                        Text("Søvn, aktivitet og dagens målinger").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
        }
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) t" : "\(minutes / 60) t \(minutes % 60) min"
    }

    private static func summary(_ snapshot: HealthDayOverview) -> String {
        var items = [String]()
        if let sleep = snapshot.rest?.sleepMinutes { items.append("Søvn \(duration(sleep))") }
        if let steps = snapshot.rows.first(where: { $0.id == HKQuantityTypeIdentifier.stepCount.rawValue }) {
            items.append("\(steps.value) skridt")
        }
        if let minutes = snapshot.rest?.workoutMinutes { items.append("Træning \(duration(minutes))") }
        return items.joined(separator: " · ")
    }
}

struct HealthDaySections: View {
    let refreshID: Int
    @ObservedObject private var store = HealthDayStore.shared
    @AppStorage(HealthDayOverview.enabledKey) private var enabled = false
    @Environment(\.scenePhase) private var phase
    @State private var date: Date?
    @State private var historical: HealthDayOverview?
    @State private var failed = false
    private struct SelectedDay: Equatable {
        let day: Date
        let refresh: Int
    }

    private var selection: SelectedDay? {
        guard phase == .active, let date else { return nil }
        return .init(day: date, refresh: refreshID)
    }

    var body: some View {
        if enabled {
            Section {
                HStack {
                    DatePicker("Dag", selection: Binding(get: { date ?? Date() }, set: {
                        date = Calendar.current.isDateInToday($0) ? nil : Calendar.current.startOfDay(for: $0)
                    }), in: ...Date(), displayedComponents: .date)
                    if date != nil { Button("I dag") { date = nil }.buttonStyle(.borderless) }
                }
                if let data = date == nil ? store.today : historical,
                   date.map({ $0 == data.day }) ?? Calendar.current.isDateInToday(data.day) {
                    if data.hasValues {
                        if let minutes = data.rest?.sleepMinutes {
                            LabeledContent("Søvn", value: HealthDayLink.duration(minutes))
                        }
                        if let count = data.rest?.workoutCount {
                            DisclosureGroup {
                                ForEach(Array((data.rest?.details ?? []).enumerated()), id: \.offset) { _, detail in
                                    Text(detail).font(.subheadline)
                                }
                            } label: {
                                LabeledContent("Træning", value: data.rest?.workoutMinutes.map(HealthDayLink.duration) ?? "\(count) pas")
                            }
                        }
                        let groups = Dictionary(grouping: data.rows, by: \.group)
                        let titles = data.rows.reduce(into: [String]()) { keys, row in
                            if !keys.contains(row.group) { keys.append(row.group) }
                        }
                        ForEach(titles, id: \.self) { title in
                            if let rows = groups[title] {
                                if rows.count == 1, let row = rows.first {
                                    metric(row)
                                } else {
                                    DisclosureGroup(title) {
                                        ForEach(rows) { row in metric(row) }
                                    }
                                }
                            }
                        }
                    } else if !data.partial {
                        Text("Ingen synlige data for dagen. Du kan vælge, hvad du deler i Sundhed.")
                            .foregroundStyle(.secondary)
                    }
                    if data.partial {
                        Text("Nogle oplysninger kunne ikke hentes.").foregroundStyle(.secondary)
                    }
                    Text("Hentet \(data.fetchedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if failed || (store.message != nil && date == nil) {
                    Text(store.message ?? "Kunne ikke hente denne dag.").foregroundStyle(.secondary)
                } else {
                    ProgressView("Henter fra Sundhed…")
                }
            } header: {
                Text(date == nil ? "I dag" : "Dagsoversigt")
            } footer: {
                Text("Fra midnat til midnat i lokal tid. Blodsukker er et dagsgennemsnit. Oversigten opretter ingen behandlinger og ændrer ingen beregninger.")
            }
            .privacySensitive()
            .task(id: selection) { await loadDay() }
            Section {
                Button("Slå automatisk dagsoversigt fra") {
                    date = nil
                    historical = nil
                    store.disable()
                }
            } footer: {
                Text("Opdateres, mens appen er åben. Adgang til hver datatype styres i Sundhed. Gåture og medicin slås fra separat nedenfor.")
            }
        } else {
            Section {
                Button {
                    Task { await store.connect() }
                } label: {
                    Label("Hent automatisk fra Sundhed", systemImage: "heart.fill")
                        .font(.headline).frame(minHeight: 44)
                }
                .disabled(store.requesting)
                if let message = store.message { Text(message).foregroundStyle(.secondary) }
            } header: {
                Text("Dagsoversigt")
            } footer: {
                Text("Vælg én gang, hvad du vil dele om søvn, motion, puls, krop, blodsukker, mad og drikke. Insulin og medicin er udeladt.")
                if UserDefaults.standard.object(forKey: WalkHealthHistory.walksKey) == nil {
                    Text("Du slår også gåture til. xDrip gemmer start og slut på telefonen i op til 90 dage til prognosekontrol og måltidshistorik. Du kan slå gåture fra separat nedenfor.")
                }
            }
        }
    }

    private func metric(_ row: HealthDailyQuantities.Row) -> some View {
        LabeledContent(row.title, value: row.value).monospacedDigit()
    }

    private func loadDay() async {
        historical = nil
        failed = false
        guard let day = date, enabled, phase == .active else { return }
        let result = try? await HealthDayOverview.load(store: HKHealthStore(), day: day)
        guard !Task.isCancelled, date == day, enabled, phase == .active else { return }
        historical = result
        failed = result == nil
    }
}
