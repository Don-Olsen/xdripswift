import SwiftUI

/// These are shortcuts to actual meals, never inferred portions or insulin recommendations.
enum MealSuggestionRanking {
    static let windowSeconds = 3 * 3600

    static func clockDistance(_ meal: Date, from now: Date, calendar: Calendar) -> Int {
        let difference = abs(YesterdayMealShortcut.clockSeconds(meal, calendar: calendar) -
                             YesterdayMealShortcut.clockSeconds(now, calendar: calendar))
        return min(difference, 86400 - difference)
    }

    static func suggestions(from meals: [YesterdayMealShortcut], at now: Date, calendar: Calendar,
                            excluding yesterday: YesterdayMealShortcut?) -> [YesterdayMealShortcut] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -90, to: today) else { return [] }
        let weekend = calendar.isDateInWeekend(now)
        let excludedName = MealPlanMetadata.displayName(yesterday?.mealName)?.lowercased()
        var groups: [String: (score: Double, latest: YesterdayMealShortcut)] = [:]
        for meal in meals {
            guard meal.date >= start, meal.date < today, meal.kind != .fast,
                  meal.originalDurationMinutes > TreatmentMealKind.fast.durationMinutes,
                  meal.grams.isFinite, meal.grams > 0, meal.grams <= 500,
                  let name = MealPlanMetadata.displayName(meal.mealName)?.lowercased(),
                  name != excludedName, meal.objectID != yesterday?.objectID,
                  meal.favoriteID == nil || meal.favoriteID != yesterday?.favoriteID else { continue }
            let distance = clockDistance(meal.date, from: now, calendar: calendar)
            guard distance <= windowSeconds else { continue }
            // Repeat occurrences add weight. Halve it after 30 days or across a weekend
            // boundary, and favour a similar clock time even when it crosses midnight.
            let ageInDays = now.timeIntervalSince(meal.date) / 86400
            let similarity = 1 - 0.75 * Double(distance) / Double(windowSeconds)
            let dayWeight = calendar.isDateInWeekend(meal.date) == weekend ? 1.0 : 0.5
            let weight = similarity * dayWeight * pow(0.5, ageInDays / 30)
            var group = groups[name] ?? (score: 0.0, latest: meal)
            group.score += weight
            if meal.date > group.latest.date { group.latest = meal }
            groups[name] = group
        }
        let ranked = groups.sorted {
            if $0.value.score != $1.value.score { return $0.value.score > $1.value.score }
            if $0.value.latest.date != $1.value.latest.date { return $0.value.latest.date > $1.value.latest.date }
            return $0.key < $1.key
        }
        var seenFavorites = Set<UUID>()
        var results = [YesterdayMealShortcut]()
        for (_, group) in ranked {
            if let id = group.latest.favoriteID, !seenFavorites.insert(id).inserted { continue }
            results.append(group.latest)
            if results.count == 3 { break }
        }
        return results
    }
}

struct PenFavoriteMeal: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var grams: Double
    var kind: TreatmentMealKind
    var food: FoodPortion? = nil
    // Older slow favorites used the global pizza setting; keep that choice on upgrade.
    var splitPreference: Bool? = nil
    // Transient hand-off from Madfoto to the pending calculator draft only.
    var draftThumbnail: Data? = nil
    // Keep portion sources and corrections while editing. Never persist draft state.
    var draftIngredients: [FoodLine]? = nil
    private enum CodingKeys: String, CodingKey {
        case id, name, grams, kind, food, splitPreference
    }

    var prefersMealSplit: Bool { kind == .slow && (splitPreference ?? true) }

    /// A later logged portion can differ from the favorite's default total.
    /// Only show the breakdown next to the total it actually describes.
    var ingredientSummary: String? {
        guard let food, food.parts.count > 1, food.calculatedGrams == grams,
              food.parts.allSatisfy({ !$0.name.isEmpty }) else { return nil }
        return food.parts.map { part in
            let unit = part.basis.unit == .portion ? (part.quantity == 1 ? " portion" : " portioner") : " " + part.basis.unit.rawValue
            return PenDoseDisplayFormatter.profileInput(part.quantity) + unit + " " + part.name
        }.joined(separator: " · ")
    }

    var gramsInput: String {
        let formatted = PenDoseDisplayFormatter.profileInput(grams)
        if Double(formatted.replacingOccurrences(of: ",", with: ".")) == grams { return formatted }
        return String(grams).replacingOccurrences(of: ".", with: ",")
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            grams.isFinite && grams > 0 && grams <= 500
    }
}

@MainActor struct PenFavoriteMealStore {
    let defaults: UserDefaults
    private let key = "penDose.favoriteMeals.v1"

    func meals() throws -> [PenFavoriteMeal] {
        guard let value = defaults.object(forKey: key) else { return [] }
        guard let data = value as? Data else { throw CocoaError(.coderReadCorrupt) }
        let meals = try JSONDecoder().decode([PenFavoriteMeal].self, from: data)
        guard meals.allSatisfy(\.isValid), Set(meals.map(\.id)).count == meals.count else {
            throw CocoaError(.coderReadCorrupt)
        }
        return meals
    }

    @discardableResult func save(_ meal: PenFavoriteMeal) throws -> [PenFavoriteMeal] {
        guard meal.isValid else { throw CocoaError(.coderInvalidValue) }
        var entries = try meals()
        if let index = entries.firstIndex(where: { $0.id == meal.id }) { entries[index] = meal }
        else { entries.append(meal) }
        defaults.set(try JSONEncoder().encode(entries), forKey: key)
        return entries
    }

    @discardableResult func delete(id: UUID) throws -> [PenFavoriteMeal] {
        let entries = try meals().filter { $0.id != id }
        defaults.set(try JSONEncoder().encode(entries), forKey: key)
        return entries
    }
}

private extension TreatmentMealKind {
    var favoriteLabel: String {
        switch self {
        case .fast: return "Hurtig"
        case .normal: return "Normal"
        case .slow: return "Langsom"
        }
    }
}

struct PenFavoriteMealPicker: View {
    let draftGrams: String
    let draftKind: TreatmentMealKind
    let draftSplit: Bool
    let select: (PenFavoriteMeal) -> Bool
    let selectFood: (PenFavoriteMeal, PenFavoriteMeal?) -> Bool
    let favoritesDidChange: ([PenFavoriteMeal]) -> Void
    let yesterdayMeal: YesterdayMealShortcut?
    let useYesterday: () -> Bool
    let recentFavorites: () -> [UUID: Date]
    @State private var recentlyEaten: [UUID: Date] = [:]

    @Environment(\.dismiss) private var dismiss
    @State private var meals = [PenFavoriteMeal]()
    @State private var editorPath = [PenFavoriteMeal]()
    @State private var showsError = false
    @State private var scanning = false
    @State private var closeAfterScan = false
    @State private var unavailableMeal: YesterdayMealShortcut?
    private let store = PenFavoriteMealStore(defaults: .standard)

    @ViewBuilder private var foodActions: some View {
        Button { scanning = true } label: {
            Label("Madfoto", systemImage: "camera").frame(minHeight: 44)
        }
        .accessibilityIdentifier("calculator.scanFood")
        .accessibilityHint("Scan mad eller vælg foto")
        Button {
            editorPath.append(PenFavoriteMeal(name: "", grams: 0, kind: draftKind, splitPreference: draftSplit))
        } label: {
            Label("Tilføj favorit", systemImage: "plus").frame(minHeight: 44)
        }
    }

    var body: some View {
        NavigationStack(path: $editorPath) {
            List {
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 28) { foodActions }.fixedSize()
                        VStack(alignment: .leading, spacing: 4) { foodActions }
                    }
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.borderless)
                }
                // Use the calculator's already validated suggestion. Before applying it,
                // the calculator checks the original committed portion once more.
                if let yesterdayMeal, yesterdayMeal != unavailableMeal {
                    Section("Omkring dette tidspunkt") {
                        Button {
                            if useYesterday() { dismiss() }
                            else { unavailableMeal = yesterdayMeal }
                        } label: {
                            MealRepeatRow(meal: yesterdayMeal)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("calculator.repeatFromFavorites")
                    }
                }
                if !meals.isEmpty {
                    let splitEnabled = PizzaSplitSettings.load().isEnabled
                    let recent = meals.filter { recentlyEaten[$0.id] != nil }.sorted {
                        recentlyEaten[$0.id, default: .distantPast] > recentlyEaten[$1.id, default: .distantPast]
                    }.prefix(3)
                    if !recent.isEmpty {
                        Section("Senest spist · favoritter") {
                            ForEach(recent) { meal in
                                favoriteRow(meal, splitEnabled: splitEnabled)
                            }
                        }
                    }
                    let rest = meals.filter { meal in !recent.contains { $0.id == meal.id } }
                    if !rest.isEmpty {
                        Section(recent.isEmpty ? "Favoritter" : "Andre favoritter") {
                            ForEach(rest) { meal in
                                favoriteRow(meal, splitEnabled: splitEnabled)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Min mad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .navigationDestination(for: PenFavoriteMeal.self) { meal in
                let existing = meals.contains { $0.id == meal.id }
                PenFavoriteMealEditor(meal: meal, initialGrams: existing
                    ? meal.gramsInput : draftGrams,
                    existing: existing, save: { updated in
                        update { try store.save(updated) }
                    }, delete: {
                        update { try store.delete(id: meal.id) }
                    })
            }
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            if closeAfterScan { dismiss(); return }
            // A dish can be saved without sending it to the calculator.
            do { meals = try store.meals() }
            catch { showsError = true }
        }) {
            FoodScanView(meals: meals, cancel: { scanning = false }) { meal, original in
                if selectFood(meal, original) {
                    scanning = false
                    closeAfterScan = true
                }
            }
        }
        .onAppear {
            do {
                meals = try store.meals()
                if !meals.isEmpty { recentlyEaten = recentFavorites() }
            }
            catch { showsError = true }
        }
        .alert("Favoritmåltider kunne ikke læses eller gemmes.", isPresented: $showsError) {
            Button("OK") {}
        }
    }

    private func favoriteRow(_ meal: PenFavoriteMeal, splitEnabled: Bool) -> some View {
        HStack {
            Button {
                if select(meal) { dismiss() }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(meal.name).font(.headline)
                    if let summary = meal.ingredientSummary {
                        Text(verbatim: summary).font(.subheadline).lineLimit(2)
                    }
                    Text("\(meal.gramsInput) g kulhydrat · \(meal.kind.favoriteLabel) optagelse")
                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    if let date = recentlyEaten[meal.id] {
                        Text("Sidst \(date.formatted(.dateTime.weekday(.wide).hour().minute())) · Standardportion")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if splitEnabled && meal.prefersMealSplit {
                        Label("Delt forslag", systemImage: "clock")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Udfylder måltidet i beregneren")
            Button { editorPath.append(meal) } label: {
                Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Rediger \(meal.name)")
            .buttonStyle(.borderless)
        }
    }

    private func update(_ change: () throws -> [PenFavoriteMeal]) {
        do {
            meals = try change()
            favoritesDidChange(meals)
            editorPath.removeAll()
        } catch { showsError = true }
    }
}

private struct PenFavoriteMealEditor: View {
    @State private var meal: PenFavoriteMeal
    @State private var grams: String
    let existing: Bool
    let save: (PenFavoriteMeal) -> Void
    let delete: () -> Void

    init(meal: PenFavoriteMeal, initialGrams: String, existing: Bool,
         save: @escaping (PenFavoriteMeal) -> Void, delete: @escaping () -> Void) {
        _meal = State(initialValue: meal)
        _grams = State(initialValue: initialGrams)
        self.existing = existing
        self.save = save
        self.delete = delete
    }

    private var editedMeal: PenFavoriteMeal? {
        var edited = meal
        edited.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = grams.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text) else { return nil }
        edited.grams = value
        return edited.isValid ? edited : nil
    }

    var body: some View {
        Form {
            TextField("Navn", text: $meal.name)
            HStack {
                Text("Kulhydrater")
                TextField("0", text: $grams).multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad).accessibilityLabel("Kulhydrater, gram")
                Text("g").foregroundStyle(.secondary)
            }
            Picker("Madtype", selection: Binding(get: { meal.kind }, set: { newKind in
                if meal.kind != newKind { meal.splitPreference = false }
                meal.kind = newKind
            })) {
                ForEach(TreatmentMealKind.allCases, id: \.self) { Text($0.favoriteLabel).tag($0) }
            }
            if meal.kind == .slow && PizzaSplitSettings.load().isEnabled {
                Toggle("Delt forslag og påmindelse", isOn: Binding(
                    get: { meal.prefersMealSplit }, set: { meal.splitPreference = $0 }))
            }
            if existing { Button("Slet favorit", role: .destructive, action: delete) }
        }
        .navigationTitle(existing ? "Rediger favorit" : "Ny favorit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Gem") { if let editedMeal { save(editedMeal) } }.disabled(editedMeal == nil)
            }
        }
    }
}
