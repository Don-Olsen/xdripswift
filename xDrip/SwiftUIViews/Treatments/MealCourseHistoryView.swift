import Charts
import SwiftUI

/// Read history only while this row is open. No dose action or transfer back to the draft.
struct SimilarMealHistoryRow: View {
    let meal: PenFavoriteMeal
    @State private var expanded = false
    @State private var previous: MealCourseHistory.PreviousMeal?
    @State private var revision = TherapyMetricsManager.shared.treatmentChangeRevision
    @State private var loaded: Request?
    @State private var failed = false

    private struct Request: Equatable {
        let id: UUID
        let revision: Int
    }

    var body: some View {
        let request = Request(id: meal.id, revision: revision)
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    if loaded != request {
                        ProgressView("Henter sidste måltid…")
                    } else if let previous {
                        PreviousServingView(previous: previous)
                    } else {
                        Text(failed ? "Historikken kunne ikke læses." : "Ingen tidligere registrering af denne ret.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                .task(id: request) {
                    do {
                        let result = try await TherapyMetricsManager.shared.previousMeal(for: request.id)
                        guard !Task.isCancelled else { return }
                        previous = result
                        failed = false
                    } catch {
                        guard !Task.isCancelled else { return }
                        previous = nil
                        failed = true
                    }
                    loaded = request
                }
            }
        } label: {
            Label("Hvordan gik det sidst?", systemImage: "chart.xyaxis.line")
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("food.previousMeal")
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { _ in
            revision = TherapyMetricsManager.shared.treatmentChangeRevision
        }
    }
}

private struct PreviousServingView: View {
    let previous: MealCourseHistory.PreviousMeal
    @ObservedObject private var walks = WalkPlanStore.shared
    @AppStorage(WalkHealthHistory.walksKey) private var includeHealth = false

    var body: some View {
        let course = previous.history
        VStack(alignment: .leading, spacing: 8) {
            if let portion = previous.portion {
                Text(portion).font(.subheadline.weight(.medium))
            }
            if let iob = previous.priorIOB {
                Label("Aktiv insulin før bolus dengang · " + PenDoseDisplayFormatter.insulin(iob) + " E",
                      systemImage: "clock")
            }
            if let minutes = previous.walkingMinutes(walks.diary.completed(at: .now, includeHealth: includeHealth)) {
                Label("Gåtur · " + String(minutes) + " min. i de første 2 timer", systemImage: "figure.walk")
            }
            MealCourseHistoryChart(title: previous.name ?? "Sidste registrering", history: course,
                                   usesMgdl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
            Text("Historikken viser, hvad der skete dengang. Dagens portion og aktivitet kan være anderledes.")
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
    }
}

struct MealCourseHistoryView: View {
    enum Source: Hashable {
        case reminder(String)
        case favorite(UUID)

        var title: String {
            switch self {
            case .reminder: return "Siden måltidet"
            case .favorite: return "Hvordan gik det sidst?"
            }
        }
    }

    let source: Source
    let coreDataManager: CoreDataManager
    let usesMgdl: Bool
    @State private var history: MealCourseHistory?
    @State private var failed = false
    @State private var revision = TherapyMetricsManager.shared.treatmentChangeRevision
    @State private var comparesForecasts = false
    @AppStorage("favoriteMealForecastComparisonStart") private var comparisonStart = 0.0

    @State private var loaded: Request?

    private struct Request: Equatable {
        let source: Source
        let revision: Int
        let period: MealCourseHistory.ComparisonPeriod?
    }

    private var period: MealCourseHistory.ComparisonPeriod? {
        guard case .favorite = source, comparesForecasts else { return nil }
        return comparisonStart > 0 ? .since(Date(timeIntervalSince1970: comparisonStart)) : .all
    }

    var body: some View {
        let request = Request(source: source, revision: revision, period: period)
        VStack(alignment: .leading, spacing: 0) {
            if let history, loaded?.source == source {
                MealCourseHistoryChart(title: source.title, history: history, usesMgdl: usesMgdl)
                if case .favorite = source {
                    DisclosureGroup("Prognosens timing", isExpanded: $comparesForecasts) {
                        comparison(loaded == request ? history.timingSummary : nil)
                    }
                    .padding(.top, 8)
                }
            } else if failed, loaded?.source == source {
                Text("Måltidshistorikken kunne ikke læses.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task(id: request) { await load(request) }
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { _ in
            revision = TherapyMetricsManager.shared.treatmentChangeRevision
        }
    }

    @ViewBuilder private func comparison(_ summary: MealCourseHistory.TimingSummary?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Fra behandlingsskift", isOn: Binding(get: { comparisonStart > 0 }, set: {
                comparisonStart = $0 ? Date.now.timeIntervalSince1970 : 0
            }))
            if comparisonStart > 0 {
                DatePicker("Fra", selection: Binding(
                    get: { Date(timeIntervalSince1970: comparisonStart) },
                    set: { comparisonStart = $0.timeIntervalSince1970 }
                ), in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
            }
            if let summary, summary.period == period {
                if let median = summary.medianMinutesEarly {
                    let timing = median == 0 ? "samtidig med sensorens" : "\(abs(median)) min. \(median > 0 ? "før" : "efter") sensorens"
                    Text(summary.pairedMinutes.count == 1
                         ? "Ved dette måltid kom prognosens stigning \(timing)."
                         : "Prognosens stigning kom \(timing) (median).")
                        .font(.subheadline.weight(.semibold))
                    Text("Stigning i begge kurver ved \(summary.pairedMinutes.count) af \(summary.reviewed) måltider i perioden.")
                } else if summary.reviewed == 0 {
                    Text("Ingen registrerede måltider med denne portion i perioden.")
                } else {
                    Text("Ingen sammenlignelige stigninger blandt \(summary.reviewed) måltider i perioden.")
                }
                if summary.forecastOnly + summary.sensorOnly > 0 {
                    Text("Kun stigning i prognosen: \(summary.forecastOnly) · Kun i målingerne: \(summary.sensorOnly)")
                }
                if summary.neither > 0 {
                    Text("Ingen af kurverne nåede stigningen ved \(summary.neither) måltider.")
                }
                if summary.laterTreatment + summary.missing > 0 {
                    Text("Udeladt med senere mad eller insulin: \(summary.laterTreatment) · Mangelfulde data: \(summary.missing)")
                }
                let rise = usesMgdl ? "18 mg/dL" : "1 mmol/L"
                Text("Første stigning på \(rise) inden for den gemte prognoses 1–2 timer. Op til ti seneste portioner af samme størrelse og madtype.")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .font(.footnote)
        .padding(.top, 4)
    }

    @MainActor private func load(_ request: Request) async {
        do {
            let uuids: [String]
            let favoriteID: UUID?
            switch request.source {
            case .reminder(let id):
                uuids = [id]
                favoriteID = nil
            case .favorite(let id):
                favoriteID = id
                uuids = try MealPlanReminderCoordinator.recentFavoriteMeals(favoriteID: id, coreDataManager: coreDataManager)
            }
            var result: MealCourseHistory?
            if let uuid = uuids.first {
                result = try await MealCourseHistory.load(mealUUID: uuid, coreDataManager: coreDataManager,
                                                          favoriteID: favoriteID, previousMealIDs: Array(uuids.dropFirst()),
                                                          comparisonPeriod: request.period)
            }
            try Task.checkCancellation()
            loaded = request
            history = result
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            loaded = request
            history = nil
            failed = true
        }
    }
}

struct MealCourseHistoryChart: View {
    let title: String
    let history: MealCourseHistory
    let usesMgdl: Bool
    @ScaledMetric(relativeTo: .caption) private var chartHeight = 120.0

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            Text(history.mealDate, format: .dateTime.day().month(.wide).year().hour().minute())
                .font(.subheadline).foregroundStyle(.secondary)
            if !history.glucoseSegments.isEmpty || !history.forecast.isEmpty {
                chart
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { legend }
                    VStack(alignment: .leading, spacing: 4) { legend }
                }
                .font(.caption)
            }
            if let summary = history.favoriteSummary { favoriteResults(summary) }
            if history.glucoseSegments.isEmpty {
                Text("Ingen sensormålinger i perioden.").font(.footnote).foregroundStyle(.secondary)
            } else if history.hasGlucoseGaps {
                Text("Der mangler sensormålinger i dele af perioden.").font(.footnote).foregroundStyle(.secondary)
            }
            if history.forecast.isEmpty {
                Text("Ingen gemt prognose fra måltidet.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(eventGroups, id: \.key) { minute, events in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(minute, format: .dateTime.hour().minute()).monospacedDigit()
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(events) { event in
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                eventIcon(event).accessibilityHidden(true)
                                Text(eventLabel(event))
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(event.date, format: .dateTime.hour().minute()), \(eventLabel(event))"))
                        }
                    }
                }
                .font(.subheadline)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityIdentifier("calculator.mealCourseHistory")
    }

    private func favoriteResults(_ summary: MealCourseHistory.FavoriteSummary) -> some View {
        let low = PenDoseDisplayFormatter.glucose(GlucoseReportClinicalConstants.timeInRangeLowMgDl, mgdl: usesMgdl)
        let high = PenDoseDisplayFormatter.glucose(GlucoseReportClinicalConstants.timeInRangeHighMgDl, mgdl: usesMgdl)
        let minimum = PenDoseDisplayFormatter.glucose(summary.lastMinimumMgdl, mgdl: usesMgdl)
        let peak = PenDoseDisplayFormatter.glucose(summary.lastMaximumMgdl, mgdl: usesMgdl)
        return VStack(alignment: .leading, spacing: 4) {
            Text("De første 5 timer").fontWeight(.semibold)
            Text("Lavest \(minimum) · Højest \(peak) efter \(summary.lastPeakMinutes) min.")
            if summary.count > 1 {
                Divider().padding(.vertical, 3)
                Text("\(summary.count) lignende måltider").fontWeight(.semibold)
                Text("Højeste måling efter \(summary.medianPeakMinutes) min. (median)")
                Text("Under \(low) ved \(summary.mealsBelowRange) af \(summary.count) · Over \(high) ved \(summary.mealsAboveRange) af \(summary.count)")
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        Chart {
            ForEach(history.glucoseSegments.indices, id: \.self) { i in
                let segment = history.glucoseSegments[i]
                if segment.count == 1, let point = segment.first {
                    PointMark(x: .value("Tid", point.date), y: .value(unit, value(point.glucoseMgdl)))
                        .foregroundStyle(ConstantsAppColors.accent)
                } else {
                    ForEach(segment, id: \.date) { point in
                        LineMark(x: .value("Tid", point.date), y: .value(unit, value(point.glucoseMgdl)),
                                 series: .value("Kurve", "Sensor \(i)"))
                            .foregroundStyle(ConstantsAppColors.accent)
                    }
                }
            }
            ForEach(history.forecast, id: \.date) { point in
                LineMark(x: .value("Tid", point.date), y: .value(unit, value(point.glucoseMgdl)),
                         series: .value("Kurve", "Gemt prognose"))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4])).foregroundStyle(Color(.secondaryLabel))
            }
            ForEach(history.events, id: \.id) { event in
                RuleMark(x: .value("Registrering", event.date))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .annotation(position: .overlay, alignment: event.kind == .insulin ? .bottom : .top) {
                        eventIcon(event).font(.caption2)
                    }
                    .accessibilityLabel(eventLabel(event))
            }
        }
        .chartXScale(domain: history.startDate...end,
                     range: .plotDimension(startPadding: 10, endPadding: 10))
        .chartYScale(domain: valueRange)
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
        .chartXAxis {
            let ticks = timeTicks
            AxisMarks(values: ticks) { mark in
                AxisValueLabel(anchor: mark.index == 0 ? .topLeading : mark.index == ticks.count - 1 ? .topTrailing : .top) {
                    if let date = mark.as(Date.self) {
                        if history.showsElapsedTime {
                            Text(verbatim: elapsedLabel(at: date))
                        } else {
                            Text(date, format: .dateTime.hour().minute())
                        }
                    }
                }
            }
        }
        .frame(height: min(chartHeight, 180))
        .accessibilityLabel("Måltidets glukoseforløb, \(unit)")
    }

    @ViewBuilder private var legend: some View {
        legendItem("Sensor · \(unit)", color: ConstantsAppColors.accent, dash: [])
        if !history.forecast.isEmpty {
            legendItem("Gemt prognose", color: Color(.secondaryLabel), dash: [5, 4])
        }
    }

    private func legendItem(_ label: String, color: Color, dash: [CGFloat]) -> some View {
        HStack(spacing: 5) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 1))
                p.addLine(to: CGPoint(x: 19, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash))
            .frame(width: 19, height: 2).accessibilityHidden(true)
            Text(label)
        }
    }

    /// The markers keep their recorded instants. Only the list shares the visible clock minute.
    var eventGroups: [(key: Date, value: [MealCourseHistory.Event])] {
        Dictionary(grouping: history.events) { event in
            Calendar.current.dateInterval(of: .minute, for: event.date)?.start ?? event.date
        }.sorted { $0.key < $1.key }
    }

    var timeTicks: [Date] {
        guard history.showsElapsedTime else { return [history.startDate, end] }
        let meal = history.mealDate
        let elapsed = history.endDate.timeIntervalSince(meal)
        // The zero is eating time, even when the displayed insulin predates the meal.
        guard elapsed >= 60 else { return [meal] }
        if elapsed >= 3 * 3600 {
            return [meal, meal.addingTimeInterval(2 * 3600), history.endDate]
        }
        return [meal, history.endDate]
    }

    func elapsedLabel(at date: Date) -> String {
        let minutes = Int(date.timeIntervalSince(history.mealDate) / 60)
        if minutes == 0 { return "Måltid" }
        if minutes < 60 { return "+\(minutes) min" }
        let remainder = minutes % 60
        return remainder == 0 ? "+\(minutes / 60) t" : "+\(minutes / 60) t \(remainder) min"
    }

    private var end: Date { max(history.endDate, history.startDate.addingTimeInterval(60)) }

    private var valueRange: ClosedRange<Double> {
        let values = history.glucoseSegments.flatMap { $0.map(\.glucoseMgdl) } + history.forecast.map(\.glucoseMgdl)
        let low = values.min() ?? 80, high = values.max() ?? 180
        let margin = max(8, (36 - (high - low)) / 2)
        return value(max(0, low - margin))...value(high + margin)
    }

    private var unit: String { usesMgdl ? "mg/dL" : "mmol/L" }

    private func value(_ mgdl: Double) -> Double { usesMgdl ? mgdl : mgdl / PenBolusCalculator.mgdlPerMmol }

    private func eventIcon(_ event: MealCourseHistory.Event) -> some View {
        Image(systemName: event.kind == .insulin ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill")
            .foregroundStyle(event.kind == .insulin ? Color.blue : Color.orange)
    }

    private func eventLabel(_ event: MealCourseHistory.Event) -> String {
        switch event.kind {
        case .meal: return "Måltid · \(PenDoseDisplayFormatter.carbs(event.amount)) g"
        case .carbohydrates: return "Senere mad · \(PenDoseDisplayFormatter.carbs(event.amount)) g"
        case .insulin: return "Registreret insulin · \(PenDoseDisplayFormatter.insulin(event.amount)) E"
        }
    }
}
