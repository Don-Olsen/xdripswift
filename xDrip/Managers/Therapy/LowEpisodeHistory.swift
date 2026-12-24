import CoreData
import SwiftUI

/// A retrospective, local snapshot. There is deliberately no path from these
/// comparisons to a prediction, dosing decision, reminder or treatment draft.
struct LowEpisodeHistory: Identifiable, Sendable {
    struct Point: Sendable {
        let date: Date
        let mgdl: Double
        let sensor: String
    }

    enum Trend: String, Sendable {
        case lower = "faldende", level = "uændret", higher = "stigende"
    }

    let date: Date
    let grams: Double
    let startMgdl: Double?
    let trend: Trend?
    let iob: Double?
    let walking: Bool
    let extraCarbs: Bool
    let extraInsulin: Bool
    let ongoing: Bool
    let gap: Bool
    let firstAbove: Date?
    let renewedLow: Date?
    var id: Date { date }
    static let duration: TimeInterval = 3600
    var startedLow: Bool { startMgdl.map { $0 < CarbohydrateAdvice.currentLowMgdl } == true }
    var usable: Bool { startedLow && trend != nil && !ongoing && !gap && !extraCarbs && !extraInsulin }

    /// Descriptive grouping only. Do not equate missing insulin/activity with zero.
    func resembles(_ latest: Self) -> Bool {
        guard usable, date < latest.date, latest.startedLow,
              let startMgdl, let other = latest.startMgdl,
              abs(startMgdl - other) <= 9, trend == latest.trend,
              abs(grams - latest.grams) <= 5, walking == latest.walking else { return false }
        if let iob, let otherIOB = latest.iob { return abs(iob - otherIOB) <= 1 }
        return iob == nil && latest.iob == nil
    }

    /// Treat further rescues in the same window as extra intake, not independent outcomes.
    static func anchors(_ dates: [Date]) -> [Date] {
        var result: [Date] = []
        for date in dates.sorted() {
            if let prior = result.last, date.timeIntervalSince(prior) <= duration { continue }
            result.append(date)
        }
        return Array(result.suffix(12).reversed())
    }

    static func evaluate(date: Date, grams: Double, now: Date, points: [Point],
                         iob: Double?, walks: [DateInterval], extraCarbs: Bool,
                         extraInsulin: Bool) -> Self {
        let end = date.addingTimeInterval(duration)
        let until = min(now, end)
        let maxAge = GlucoseForecastEngine.maximumGlucoseAge
        let readings = points.filter {
            $0.date >= date.addingTimeInterval(-15 * 60) && $0.date <= until &&
                (20...600).contains($0.mgdl) && !$0.sensor.isEmpty
        }.sorted { $0.date < $1.date }
        let start = readings.last { $0.date <= date && date.timeIntervalSince($0.date) <= maxAge }
        let before = readings.last { item in
            guard let start else { return false }
            return item.sensor == start.sensor && (4 * 60...9 * 60).contains(start.date.timeIntervalSince(item.date))
        }
        var trend: Trend?
        if let start, let before {
            let recent = readings.filter { before.date <= $0.date && $0.date <= start.date }
            if recent.allSatisfy({ $0.sensor == start.sensor }),
               zip(recent, recent.dropFirst()).allSatisfy({ a, b in
                   b.date.timeIntervalSince(a.date) <= maxAge && (a.date != b.date || a.mgdl == b.mgdl)
               }) {
                trend = start.mgdl == before.mgdl ? .level : start.mgdl < before.mgdl ? .lower : .higher
            }
        }
        let limit = CarbohydrateAdvice.currentLowMgdl
        var recovered: Date?
        var relapsed: Date?
        var gap = start == nil
        if let start {
            var previous = start
            for reading in readings where reading.date >= start.date {
                guard reading.sensor == start.sensor,
                      reading.date.timeIntervalSince(previous.date) <= maxAge,
                      reading.date != previous.date || reading.mgdl == previous.mgdl else {
                    gap = true
                    break
                }
                previous = reading
                guard start.mgdl < limit, reading.date > date else { continue }
                if recovered == nil, reading.mgdl >= limit { recovered = reading.date }
                if recovered != nil, relapsed == nil, reading.mgdl < limit { relapsed = reading.date }
            }
            if until.timeIntervalSince(previous.date) > maxAge { gap = true }
        }
        let walking = walks.contains {
            $0.end <= now && $0.start < date && $0.end > date.addingTimeInterval(-duration)
        }
        return Self(date: date, grams: grams, startMgdl: start?.mgdl, trend: trend,
                    iob: iob, walking: walking, extraCarbs: extraCarbs, extraInsulin: extraInsulin,
                    ongoing: end > now, gap: gap, firstAbove: gap ? nil : recovered, renewedLow: gap ? nil : relapsed)
    }

    @MainActor static func load(core: CoreDataManager, now: Date = .now,
                                walks: [DateInterval]) async throws -> [Self] {
        guard let coordinator = core.privateManagedObjectContext.persistentStoreCoordinator,
              !coordinator.persistentStores.isEmpty else { throw CocoaError(.persistentStoreOpen) }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        let settings = TherapyModelSettings(defaults: .standard)
        return try await context.perform {
            let rescues = TreatmentEntry.fetchRequest()
            rescues.predicate = NSPredicate(format: """
                (treatmentdeleted == NO OR treatmentdeleted == nil) AND treatmentType == %d
                AND notes == %@ AND date >= %@ AND date <= %@
                """, TreatmentType.Carbs.rawValue, TherapyTreatment.rescueMarker,
                now.addingTimeInterval(-90 * 86400) as NSDate, now as NSDate)
            let entries = try context.fetch(rescues).filter {
                TherapyMetricsManager.isRescueCarbohydrate($0) && $0.value.isFinite && $0.value > 0
            }
            var result: [Self] = []
            for date in anchors(entries.map(\.date)) {
                try Task.checkCancellation()
                guard let anchor = entries.first(where: { $0.date == date }) else { continue }
                let until = min(now, date.addingTimeInterval(duration))
                let request = BgReading.fetchRequest()
                request.predicate = NSPredicate(format: "timeStamp >= %@ AND timeStamp <= %@",
                    date.addingTimeInterval(-15 * 60) as NSDate, until as NSDate)
                request.relationshipKeyPathsForPrefetching = ["sensor"]
                let points = try context.fetch(request).compactMap { row -> Point? in
                    guard row.isValidForDownstream, !row.isSuppressedByFiveMinuteCadence,
                          let id = row.sensor?.id else { return nil }
                    return Point(date: row.timeStamp, mgdl: row.finalValue, sensor: id)
                }
                let relevant = TreatmentEntry.fetchRequest()
                relevant.predicate = NSPredicate(format: """
                    (treatmentdeleted == NO OR treatmentdeleted == nil) AND date >= %@ AND date <= %@
                    AND treatmentType IN %@
                    """, date.addingTimeInterval(-settings.insulinDuration * 60) as NSDate, until as NSDate,
                    [TreatmentType.Carbs.rawValue, TreatmentType.Insulin.rawValue])
                let rows = try context.fetch(relevant).filter { $0.value.isFinite && $0.value > 0 }
                let insulin = rows.filter { $0.treatmentType == .Insulin }
                let prior = insulin.filter { $0.date < date }
                var iob: Double?
                if settings.validInsulin, !prior.isEmpty, prior.allSatisfy(\.isAppLocalTreatment) {
                    let amount = prior.reduce(0.0) { total, row in
                        total + TherapyCalculations.insulinRemaining(units: row.value,
                            minutes: date.timeIntervalSince(row.date) / 60,
                            duration: settings.insulinDuration, peak: settings.insulinPeak)
                    }
                    if amount.isFinite { iob = amount }
                }
                result.append(evaluate(date: date, grams: anchor.value, now: now, points: points,
                    iob: iob, walks: walks,
                    extraCarbs: rows.contains { $0.date >= date && $0.isConfirmedMeal && $0.objectID != anchor.objectID },
                    extraInsulin: insulin.contains { $0.date >= date }))
            }
            return result
        }
    }
}

struct LowHistoryButton: View {
    let core: CoreDataManager
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label("Tidligere følinger", systemImage: "clock.arrow.circlepath")
                .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("low.history")
        .sheet(isPresented: $showing) { LowHistorySheet(core: core) }
    }
}

private struct LowHistorySheet: View {
    let core: CoreDataManager
    @Environment(\.dismiss) private var dismiss
    @State private var history: [LowEpisodeHistory]?
    @State private var failed = false
    private let mg = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    var body: some View {
        NavigationStack {
            List {
                if failed {
                    Text("Historikken kunne ikke læses.")
                } else if let history, let latest = history.first {
                    let comparable = history.filter { $0.resembles(latest) }
                    let tolerance = mg ? "9 mg/dL" : "0,5 mmol/L"
                    Section {
                        Text("Seneste registrering").font(.headline)
                        detail(latest)
                    } footer: {
                        Text("Her ser du gemte målinger i timen efter indtag. Historikken ændrer ingen forslag.")
                    }
                    Section {
                        Text("\(history.dropFirst().filter(\.usable).count) af \(history.count - 1) tidligere forløb har tilstrækkelige data uden ekstra behandling.")
                        if comparable.isEmpty {
                            Text("Ingen tidligere forløb kan matches med det seneste.")
                        } else {
                            Text("\(comparable.count) ligner det seneste. Nyt fald efter bedring blev målt i \(comparable.filter { $0.renewedLow != nil }.count) af dem.")
                            ForEach(comparable) { detail($0) }
                        }
                    } header: {
                        Text("Sammenligning")
                    } footer: {
                        Text("Vi sammenligner startværdi (±\(tolerance)), retning, indtag (±5 g), registreret gåtur og aktiv insulin (±1 E). Hvis insulin mangler i begge forløb, sammenlignes de øvrige forhold.")
                    }
                    let others = history.dropFirst().filter { !$0.resembles(latest) }
                    if !others.isEmpty {
                        Section("Øvrige forløb") {
                            ForEach(others) { detail($0) }
                        }
                    }
                    Text("Op til 12 forløb fra de sidste 90 dage. Aktiv insulin er et skøn ud fra lokale bolusregistreringer med den nuværende insulinprofil. Manglende registrering betyder ikke, at du var inaktiv eller uden insulin.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if history != nil {
                    Text("Ingen registrerede indtag mod lavt blodsukker de sidste 90 dage.")
                } else {
                    ProgressView("Henter historik…")
                }
            }
            .navigationTitle("Tidligere følinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
            .task {
                do {
                    let now = Date()
                    let walks = WalkPlanStore.shared.diary.completed(at: now)
                    history = try await LowEpisodeHistory.load(core: core, now: now, walks: walks)
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
    }

    private func detail(_ event: LowEpisodeHistory) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
            Text("Registreret dengang · \(PenDoseDisplayFormatter.profileInput(event.grams)) g")
            if let start = event.startMgdl {
                let value = start.mgDlToMmolAndToString(mgDl: mg)
                Text("Start \(value) \(mg ? "mg/dL" : "mmol/L") · \(event.trend?.rawValue ?? "retning ukendt")")
            } else {
                Text("Startmåling mangler")
            }
            if event.gap {
                Text("Hul i målingerne · forløbet kan ikke vurderes")
            } else if !event.startedLow {
                Text("Ingen lav startmåling")
            } else if let first = event.firstAbove {
                Text("Første måling over eller på grænsen efter \(minutes(first, event.date)) min.")
                if let again = event.renewedLow {
                    Text("Lav igen \(minutes(again, event.date)) min. efter indtag")
                }
            } else if !event.ongoing {
                Text("Ingen måling på eller over grænsen i perioden")
            }
            if event.ongoing { Text("Den første time er endnu ikke gået") }
            if event.extraCarbs { Text("Yderligere kulhydrat registreret") }
            if event.extraInsulin { Text("Insulin registreret i perioden") }
            Group {
                Text(event.iob.map { "Aktiv insulin ved start · ca. \(PenDoseDisplayFormatter.insulin($0)) E" } ?? "Aktiv insulin ukendt")
                Text(event.walking ? "Gåtur i timen før indtag" : "Ingen registreret gåtur i timen før")
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func minutes(_ date: Date, _ start: Date) -> Int {
        Int(ceil(date.timeIntervalSince(start) / 60))
    }
}
