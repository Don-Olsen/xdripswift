import Combine
import SwiftUI
import UserNotifications

/// A plan is never a measured workout, a treatment or evidence that insulin was taken.
struct WalkPlan: Codable, Equatable {
    let id: UUID
    let start: Date
    let minutes: Int
    let started: Bool

    init(start: Date, minutes: Int, started: Bool = false) {
        id = UUID()
        self.start = start
        self.minutes = minutes
        self.started = started
    }

    var estimatedEnd: Date { start.addingTimeInterval(Double(minutes) * 60) }
    func needsEndCheck(at now: Date) -> Bool { started && isCurrent(at: now) && now >= estimatedEnd }
    static func pausesSuggestions(known: Bool, plan: WalkPlan?, at now: Date) -> Bool {
        !known || plan?.isCurrent(at: now) == true
    }
    var requestID: String { WalkNotification.prefix + id.uuidString }
    func isCurrent(at now: Date) -> Bool {
        let age = now.timeIntervalSince(start)
        return started ? (0.0...21600.0).contains(age) : (-86400.0...7200.0).contains(age)
    }
}

struct WalkDiary: Codable, Equatable {
    var plan: WalkPlan?
    var recorded: [DateInterval] = []
    var imported: [DateInterval] = []
    var preferredMinutes = 20

    /// A delayed delivery, duplicate tap or replaced notification cannot start another walk.
    mutating func apply(requestID: String, action: String, at now: Date) -> Bool {
        guard let item = plan, !item.started, item.requestID == requestID,
              item.isCurrent(at: now), item.start <= now.addingTimeInterval(60) else { return false }
        switch action {
        case WalkNotification.go:
            plan = WalkPlan(start: now, minutes: item.minutes, started: true)
        case WalkNotification.later:
            plan = WalkPlan(start: now.addingTimeInterval(900), minutes: item.minutes)
        case WalkNotification.cancel:
            plan = nil
        default: return false
        }
        return true
    }

    mutating func finish(at end: Date, now: Date) -> Bool {
        guard let item = plan, item.started, end > item.start, end <= now,
              end.timeIntervalSince(item.start) <= 6 * 3600 else { return false }
        recorded.append(DateInterval(start: item.start, end: end))
        plan = nil
        return true
    }

    /// A historical entry is not a live plan. Reject duplicate intervals before saving.
    mutating func recordPastWalk(start: Date, end: Date, now: Date) -> Bool {
        guard end > start, end <= now, start >= now.addingTimeInterval(-90 * 86400),
              end.timeIntervalSince(start) <= 21600,
              plan?.started != true || end <= (plan?.start ?? .distantPast),
              !(recorded + imported).contains(where: { $0.start < end && start < $0.end }) else { return false }
        recorded.append(DateInterval(start: start, end: end))
        return true
    }

    /// Keep a separately reversible Health history. A manual entry takes priority over an
    /// overlapping imported workout. An empty query is never evidence of inactivity.
    func completed(at now: Date, includeHealth: Bool = UserDefaults.standard.bool(forKey: WalkHealthHistory.walksKey)) -> [DateInterval] {
        let start = now.addingTimeInterval(-90 * 86400)
        var result: [DateInterval] = []
        for interval in recorded + (includeHealth ? imported : []) where interval.duration > 0 && interval.duration <= 21600
            && interval.start >= start && interval.end <= now {
            guard !result.contains(where: { $0.start < interval.end && $0.end > interval.start }) else { continue }
            result.append(interval)
        }
        return result.sorted { $0.start < $1.start }
    }
}

enum WalkNotification {
    static let categoryID = "xdrip.walk"
    static let prefix = "xdrip.walk."
    static let go = "xdrip.walk.start"
    static let later = "xdrip.walk.later"
    static let cancel = "xdrip.walk.cancel"

    static var category: UNNotificationCategory {
        UNNotificationCategory(identifier: categoryID, actions: [
            UNNotificationAction(identifier: go, title: "Jeg går nu", options: [.authenticationRequired]),
            UNNotificationAction(identifier: later, title: "Om 15 minutter", options: []),
            UNNotificationAction(identifier: cancel, title: "Aflys turen", options: [.destructive])
        ], intentIdentifiers: [], options: [])
    }
}

@MainActor
final class WalkPlanStore: ObservableObject {
    static let shared = WalkPlanStore()
    static let openRequested = Notification.Name("xDripWalkOpenRequested")
    private var requestedID: String?
    private var scheduling: Task<Void, Never>?
    var hasPendingOpen: Bool { requestedID.map(matches) == true }
    func consumeOpen() { requestedID = nil }
    static var hasOpenWalk: Bool {
        WalkPlan.pausesSuggestions(known: shared.loaded, plan: shared.diary.plan, at: Date())
    }
    @Published private(set) var diary = WalkDiary()
    @Published private(set) var issue: String?
    @Published private(set) var lastAction: String?
    @Published private(set) var loaded = false
    private var unlockObserver: NSObjectProtocol?

    private init() {
        reloadIfNeeded()
        if !loaded {
            unlockObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadIfNeeded() }
            }
        }
    }

    nonisolated private static func file() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: false)
            .appendingPathComponent("WalkDiary", isDirectory: true).appendingPathComponent("history.json")
    }

    nonisolated private static func read() throws -> WalkDiary {
        do { return try JSONDecoder().decode(WalkDiary.self, from: Data(contentsOf: file())) }
        catch CocoaError.fileReadNoSuchFile { return WalkDiary() }
    }

    nonisolated static func completedIntervals() -> [DateInterval] {
        (try? read().completed(at: Date())) ?? []
    }

    func reloadIfNeeded() {
        guard !loaded else { return }
        do {
            diary = try Self.read()
            let retry = issue != nil
            loaded = true
            issue = nil
            if retry { NotificationCenter.default.post(name: Notification.Name("xDripWalkPlanDidChange"), object: nil) }
        } catch { issue = "Aktivitet afventer kontrol. Forslag er sat på pause. Lås telefonen op og prøv igen." }
    }

    @discardableResult private func commit(_ value: WalkDiary) -> Bool {
        guard loaded else { reloadIfNeeded(); return false }
        do {
            let url = try Self.file()
            var directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var resources = URLResourceValues()
            resources.isExcludedFromBackup = true
            try directory.setResourceValues(resources)
            var trimmed = value
            let cutoff = Date().addingTimeInterval(-90 * 86400)
            trimmed.recorded.removeAll { $0.end < cutoff }
            trimmed.imported.removeAll { $0.end < cutoff }
            try JSONEncoder().encode(trimmed).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let previous = diary.plan
            diary = trimmed
            if previous != trimmed.plan {
                requestedID = nil
                issue = nil
                lastAction = nil
                updateReminder(previous)
                NotificationCenter.default.post(name: Notification.Name("xDripWalkPlanDidChange"), object: nil)
            }
            return true
        } catch {
            issue = "Gåturen kunne ikke gemmes. Prøv igen."
            return false
        }
    }

    static func mergeHealthWalks(_ walks: [DateInterval]) {
        let store = shared
        store.reloadIfNeeded()
        var next = store.diary
        let now = Date()
        next.imported = Array(Set(walks.filter { $0.end <= now && $0.duration > 0 && $0.duration <= 21600 }))
            .sorted { $0.start < $1.start }
        guard next.imported != store.diary.imported else { return }
        store.commit(next)
    }

    func setPlan(_ value: WalkPlan?, keepPreferred: Bool = false) {
        var next = diary
        next.plan = value
        if let value, !keepPreferred { next.preferredMinutes = value.minutes }
        if commit(next), value == nil { lastAction = "Turen er fjernet. Dine registreringer er uændrede." }
    }

    func recordPastWalk(start: Date, end: Date) -> Bool {
        var next = diary
        guard next.recordPastWalk(start: start, end: end, now: Date()) else {
            issue = "Vælg en afsluttet tur på højst seks timer inden for de sidste 90 dage, som ikke allerede er registreret."
            return false
        }
        guard commit(next) else { return false }
        issue = nil
        lastAction = "Tidligere gåtur er gemt."
        return true
    }

    func finish(at end: Date) {
        var next = diary
        guard next.finish(at: end, now: Date()) else {
            issue = "Vælg en sluttid efter starten, højst seks timer senere."
            return
        }
        if commit(next) { lastAction = "Gåturen er gemt." }
    }

    func matches(_ identifier: String) -> Bool {
        guard let item = diary.plan else { return false }
        return !item.started && item.requestID == identifier && item.isCurrent(at: Date())
    }

    func respond(to identifier: String, action: String) async {
        reloadIfNeeded()
        if action == UNNotificationDefaultActionIdentifier, matches(identifier) {
            requestedID = identifier
            NotificationCenter.default.post(name: Self.openRequested, object: nil)
            return
        }
        var next = diary
        guard next.apply(requestID: identifier, action: action, at: Date()) else { return }
        guard commit(next) else { return }
        if action == WalkNotification.cancel {
            lastAction = "Turen er aflyst. Dine registreringer er uændrede."
        } else if action == WalkNotification.later {
            await scheduling?.value
        }
    }

    private func updateReminder(_ previous: WalkPlan?) {
        scheduling?.cancel()
        scheduling = nil
        let center = UNUserNotificationCenter.current()
        if let previous {
            center.removePendingNotificationRequests(withIdentifiers: [previous.requestID])
            center.removeDeliveredNotifications(withIdentifiers: [previous.requestID])
        }
        guard let item = diary.plan, !item.started else { return }
        scheduling = Task { @MainActor in
            let settings = await center.notificationSettings()
            guard self.diary.plan == item else { return }
            guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
                self.issue = "Planen er gemt. Slå meddelelser til for at få en påmindelse."
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Er du på vej?"
            content.body = "Gåtur · \(item.minutes) min. Tjek den aktuelle måling inden afgang."
            content.categoryIdentifier = WalkNotification.categoryID
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.start.timeIntervalSinceNow), repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: item.requestID, content: content, trigger: trigger))
                if self.diary.plan != item { center.removePendingNotificationRequests(withIdentifiers: [item.requestID]) }
            } catch {
                if self.diary.plan == item { self.issue = "Planen er gemt, men der kommer ingen påmindelse." }
            }
        }
    }
}

private extension WalkPlan {
    var summary: String {
        if !isCurrent(at: Date()) {
            return (started ? "Vælg sluttid · " : "Udløbet · ") + start.formatted(date: .abbreviated, time: .shortened)
        }
        if started { return "Gåtur fra " + start.formatted(date: .omitted, time: .shortened) }
        return "Gåtur kl. " + start.formatted(date: .omitted, time: .shortened) + " · \(minutes) min"
    }
}

struct WalkPlanRow: View {
    var onHome = false
    @ObservedObject private var store = WalkPlanStore.shared
    @State private var opened = false
    var body: some View {
        Button { opened = true } label: {
            if onHome {
                Image(systemName: "figure.walk")
                    .font(.headline)
                    .foregroundStyle(store.diary.plan == nil ? Color.primary : Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(ConstantsAppColors.homePanelBackground, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Gåtur")
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "figure.walk")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.diary.plan?.summary ?? "Gåtur senere").font(.body.weight(.medium))
                        Text(store.diary.plan == nil ? "Vælg tid og varighed" :
                            WalkPlanStore.hasOpenWalk ? "Insulinforslag er sat på pause" : "Gennemgå den tidligere tur")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(onHome ? "home.walk" : "meal.walk")
        .sheet(isPresented: $opened, onDismiss: MealPlanReminderCoordinator.presentationFinished) {
            WalkEditor()
        }
    }
}

struct WalkHomeStatus: View {
    @ObservedObject private var store = WalkPlanStore.shared
    @State private var opened = false
    var body: some View {
        if !store.loaded {
            Button("Aktivitet afventer kontrol · Prøv igen") { store.reloadIfNeeded() }
                .foregroundStyle(.orange).font(.subheadline)
        } else if let plan = store.diary.plan {
            Button { opened = true } label: {
                HStack {
                    TimelineView(.everyMinute) { tick in
                        Label(plan.needsEndCheck(at: tick.date) ? "Er gåturen slut?" : plan.summary, systemImage: "figure.walk")
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44).padding(.horizontal, 12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            }
            .sheet(isPresented: $opened, onDismiss: MealPlanReminderCoordinator.presentationFinished) {
                WalkEditor()
            }
        }
    }
}

struct WalkEditor: View {
    @ObservedObject private var store = WalkPlanStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var length = 20
    @State private var delay = 30
    @State private var adjusting = false
    @State private var correctEnd = false
    @State private var addingPastWalk = false
    @State private var pastStart = Date().addingTimeInterval(-1200)
    @State private var pastEnd = Date()
    @State private var end = Date()
    @State private var confirmDiscard = false
    @State private var snapshot: PenDoseInputSnapshot?
    @State private var revision = 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                TimelineView(.everyMinute) { tick in
                    status(at: tick.date)
                }
                if let issue = store.issue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if let last = store.lastAction, store.diary.plan == nil {
                    Text(last).font(.subheadline)
                }
                if !store.loaded {
                    Button("Prøv igen") { store.reloadIfNeeded() }
                } else if let plan = store.diary.plan, plan.started {
                    running(plan)
                } else if let plan = store.diary.plan, !adjusting {
                    pending(plan)
                } else {
                    options
                }
                Section {
                    if store.loaded {
                        DisclosureGroup("Registrér tidligere gåtur", isExpanded: $addingPastWalk) {
                            DatePicker("Start", selection: $pastStart, in: ...Date())
                            DatePicker("Slut", selection: $pastEnd, in: ...Date())
                            Text("Kun historik. Ændrer ingen plan eller forslag.").font(.footnote).foregroundStyle(.secondary)
                            Button("Gem gåtur") {
                                if store.recordPastWalk(start: pastStart, end: pastEnd) { addingPastWalk = false }
                            }.disabled(pastEnd <= pastStart)
                        }
                    }
                    HealthDayLink()
                    let walks = store.diary.completed(at: Date())
                    if !walks.isEmpty {
                        DisclosureGroup("Seneste gåture") {
                            ForEach(walks.suffix(7).reversed(), id: \.start) { walk in
                                LabeledContent(walk.start.formatted(date: .abbreviated, time: .shortened),
                                    value: "\(Int(walk.duration / 60)) min i alt")
                            }
                        }
                    }
                } footer: {
                    Text("En planlagt eller aktiv tur sætter insulinforslag på pause. Varigheden er et skøn. Afslut turen selv. Efter seks timer udløber pausen. Dine glukosealarmer fortsætter.")
                }
            }
            .navigationTitle("Gåtur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .onAppear {
            store.reloadIfNeeded()
            length = store.diary.preferredMinutes
        }
        .task { await WalkHealthHistory.refreshWalksIfEnabled() }
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)
            .receive(on: RunLoop.main)) { _ in revision &+= 1 }
        .onChange(of: phase) { value in
            if value == .active { store.reloadIfNeeded(); revision &+= 1 } else { snapshot = nil }
        }
        .onChange(of: store.diary.plan) { _ in
            adjusting = false
            correctEnd = false
            revision &+= 1
        }
        .task(id: revision) {
            guard phase == .active else { return }
            snapshot = nil
            let result = await TherapyMetricsManager.shared.penDoseSnapshot()
            guard !Task.isCancelled, phase == .active else { return }
            snapshot = try? result.get()
        }
    }

    private func status(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot, let sample = snapshot.glucose.last,
               !RootHomeGlucoseState.isStale(sample.date, now: now),
               sample.date <= now.addingTimeInterval(30), now.timeIntervalSince(snapshot.capturedAt) < 120,
               snapshot.capturedAt <= now.addingTimeInterval(60) {
                let mg = UserDefaults.standard.bloodGlucoseUnitIsMgDl
                HStack {
                    Text(PenDoseDisplayFormatter.glucose(sample.glucoseMgdl, mgdl: mg))
                        .font(.title2.bold())
                    Spacer()
                    Text(sample.date, style: .time).foregroundStyle(.secondary)
                }
                if let delta = PenBolusCalculator.twentyMinuteChange(snapshot.glucose, at: sample.date) {
                    Text("Ændring ca. 20 min · \(delta > 0 ? "+" : "")\(PenDoseDisplayFormatter.glucose(delta, mgdl: mg))")
                        .font(.subheadline)
                }
                LabeledContent("Aktiv insulin", value: "\(PenDoseDisplayFormatter.insulin(snapshot.iobUnits)) E")
                ForEach([true, false], id: \.self) { bolus in
                    if let item = snapshot.treatments.filter({ !$0.isDeletedCurrentRevision && $0.isIOB == bolus && $0.date <= now })
                        .max(by: { $0.date < $1.date }) {
                        LabeledContent(bolus ? "Seneste bolus" : "Seneste kulhydrat") {
                            Text(item.date.formatted(date: Calendar.current.isDate(item.date, inSameDayAs: now) ? .omitted : .abbreviated,
                                                     time: .shortened))
                        }.font(.subheadline)
                    }
                }
            } else {
                Label("Tjek den aktuelle måling på Hjem", systemImage: "info.circle")
                    .font(.subheadline)
            }
            Button("Opdater") { revision &+= 1 }.font(.subheadline).buttonStyle(.borderless)
        }.padding(.vertical, 4)
    }

    private var options: some View {
        Section {
            Button { start() } label: { Label("Jeg går nu", systemImage: "figure.walk") }
            Picker("Start", selection: $delay) {
                ForEach([15, 30, 60], id: \.self) { Text("Om \($0) min").tag($0) }
            }
            Picker("Varighed", selection: $length) {
                ForEach([10, 20, 30, 45, 60], id: \.self) { Text("\($0) min").tag($0) }
            }
            Button("Planlæg om \(delay) min") { schedule(after: delay) }
            if adjusting { Button("Fortryd") { length = store.diary.preferredMinutes; adjusting = false } }
        } footer: {
            Text("Du får en påmindelse ved turstart, hvis meddelelser er slået til. Planen gemmes uafhængigt af mad og insulin.")
        }
    }

    private func pending(_ plan: WalkPlan) -> some View {
        Section {
            Button { start() } label: { Label("Jeg går nu", systemImage: "figure.walk") }
            Button("Om 15 minutter") { schedule(after: 15) }
            Button("Ret tidspunkt og varighed") { adjusting = true }
            Button("Aflys turen", role: .destructive) { store.setPlan(nil) }
        } header: {
            Text(plan.summary)
        } footer: {
            Text("Hvis du ændrer planen, bliver allerede registreret mad og insulin stående.")
        }
    }

    private func running(_ plan: WalkPlan) -> some View {
        Section {
            TimelineView(.everyMinute) { tick in
                if plan.isCurrent(at: tick.date) {
                    if plan.needsEndCheck(at: tick.date) {
                        Text("Er du færdig?").font(.headline)
                        Button("Fortsæt 15 min mere") {
                            let now = Date()
                            guard store.diary.plan == plan, plan.needsEndCheck(at: now) else { return }
                            let duration = min(360, Int(ceil(now.timeIntervalSince(plan.start) / 60)) + 15)
                            store.setPlan(WalkPlan(start: plan.start, minutes: duration, started: true), keepPreferred: true)
                        }.buttonStyle(.borderless)
                    }
                    Button("Afslut tur nu") {
                        if store.diary.plan == plan { store.finish(at: Date()) }
                    }.buttonStyle(.borderless)
                }
            }
            if correctEnd {
                DatePicker("Slut", selection: $end, displayedComponents: [.date, .hourAndMinute])
                Button("Gem sluttid") { store.finish(at: end) }
            } else {
                Button("Vælg sluttid") {
                    end = min(Date(), plan.start.addingTimeInterval(6 * 3600))
                    correctEnd = true
                }
            }
            Button("Fjern tur", role: .destructive) { confirmDiscard = true }
                .confirmationDialog("Fjern turen uden at gemme den?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Fjern tur", role: .destructive) { store.setPlan(nil) }
                }
        } header: { Text(plan.summary) }
    }

    private func start() {
        store.setPlan(WalkPlan(start: Date(), minutes: length, started: true))
    }

    private func schedule(after minutes: Int) {
        store.setPlan(WalkPlan(start: Date().addingTimeInterval(Double(minutes) * 60), minutes: length))
    }
}
