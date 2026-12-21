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
    // Older entries remain available in the automatic shortlist until the owner chooses.
    var pinned: Bool? = nil
    // Separate the serving recalled by Madfoto from the standard shown in Min mad.
    var lastScan: FoodPortion? = nil
    var scanFood: FoodPortion? {
        guard let lastScan, let food, lastScan.barcode == food.barcode,
              lastScan.parts.count == food.parts.count, lastScan.calculatedGrams != nil else { return food }
        return lastScan
    }
    // Transient hand-off from Madfoto to the pending calculator draft only.
    var draftThumbnail: Data? = nil
    // Keep portion sources and corrections while editing. Never persist draft state.
    var draftIngredients: [FoodLine]? = nil
    private enum CodingKeys: String, CodingKey {
        case id, name, grams, kind, food, splitPreference, pinned, lastScan
    }

    var prefersMealSplit: Bool { kind == .slow && (splitPreference ?? true) }

    var portionSummary: String? {
        guard let food, food.calculatedGrams == grams else { return nil }
        if food.parts.count == 1, let part = food.parts.first {
            let unit = part.basis.unit == .portion ? (part.quantity == 1 ? "portion" : "portioner") : part.basis.unit.rawValue
            return PenDoseDisplayFormatter.profileInput(part.quantity) + " " + unit
        }
        return ingredientSummary
    }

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

extension TreatmentMealKind {
    var favoriteLabel: String {
        switch self {
        case .fast: return "Hurtig"
        case .normal: return "Normal"
        case .slow: return "Langsom"
        }
    }
}

struct FoodLibrary {
    enum Tab: String, CaseIterable {
        case frequent = "Ofte", recipes = "Retter", products = "Varer"
    }

    let meals: [PenFavoriteMeal]
    let recent: [YesterdayMealShortcut]

    // Display only an explicitly retained photo of this exact serving. Never
    // copy it into a favorite or attach it to the next calculator draft.
    func thumbnail(for favorite: PenFavoriteMeal, yesterday: YesterdayMealShortcut? = nil) -> Data? {
        guard let food = favorite.food, food.calculatedGrams == favorite.grams else { return nil }
        func matches(_ meal: YesterdayMealShortcut) -> Bool {
            meal.thumbnail != nil && meal.favoriteID == favorite.id && meal.mealName == favorite.name &&
                meal.grams == favorite.grams && meal.food?.barcode == food.barcode && meal.food?.parts == food.parts
        }
        if let yesterday, matches(yesterday) { return yesterday.thumbnail }
        return recent.first(where: matches)?.thumbnail
    }

    // Alternate keyboard spellings only apply to explicit searches.
    private static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "aa", with: "å")
            .replacingOccurrences(of: "ae", with: "æ").replacingOccurrences(of: "oe", with: "ø")
    }

    static func references(_ query: String) -> [FoodReference] {
        let matches = FoodReference.search(query)
        let alternate = normalized(query)
        return matches.isEmpty && alternate != query.lowercased() ? FoodReference.search(alternate) : matches
    }

    static func matches(_ text: String, name: String, food: FoodPortion?) -> Bool {
        if text.isEmpty { return true }
        let terms = normalized(text).split(whereSeparator: \.isWhitespace)
        let fields = [name, food?.barcode ?? ""] + (food?.parts.map(\.name) ?? [])
        let haystack = normalized(fields.joined(separator: " "))
        return terms.allSatisfy { haystack.contains($0) }
    }

    static func products(_ meals: [PenFavoriteMeal], matching query: String) -> [PenFavoriteMeal] {
        meals.filter { $0.food?.parts.count == 1 && matches(query, name: $0.name, food: $0.food) }
    }

    func favorites(in tab: Tab, query: String) -> [PenFavoriteMeal] {
        if !query.isEmpty { return meals.filter { Self.matches(query, name: $0.name, food: $0.food) } }
        switch tab {
        case .recipes: return meals.filter { $0.food?.parts.count != 1 }
        case .products: return Self.products(meals, matching: "")
        case .frequent:
            let pinned = meals.filter { $0.pinned == true }
            let automatic = meals.filter { $0.pinned == nil }.reversed()
            let ids = recent.compactMap(\.favoriteID)
            let latest = ids.compactMap { id in automatic.first { $0.id == id } }
            let rest = automatic.filter { !ids.contains($0.id) }
            return pinned + Array((latest + rest).prefix(max(0, 5 - pinned.count)))
        }
    }

    static let starters = ["Havregryn", "Rugbrød med frø og kerner", "Skyr, 0.2 % fedt", "Blåbær", "Banan", "Æble"]
        .compactMap(FoodReference.lookup)
}

struct FoodLibraryDraft: Identifiable {
    let id = UUID()
    var review: FoodReview?
    var editing = false
}

struct PenFavoriteMealPicker: View {
    let draftGrams: String
    let draftKind: TreatmentMealKind
    let draftSplit: Bool
    let selectPortion: (PenFavoriteMeal, PenFavoriteMeal?) -> Bool
    let selectFood: (PenFavoriteMeal, PenFavoriteMeal?) -> Bool
    let favoritesDidChange: ([PenFavoriteMeal]) -> Void
    let yesterdayMeal: YesterdayMealShortcut?
    let useYesterday: () -> Bool
    let recentMeals: () -> [YesterdayMealShortcut]
    let useRecent: (YesterdayMealShortcut) -> Bool
    var store = PenFavoriteMealStore(defaults: .standard)

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var meals = [PenFavoriteMeal]()
    @State private var recent = [YesterdayMealShortcut]()
    @State private var editorPath = [PenFavoriteMeal]()
    @State private var showsError = false
    @State private var scanning = false
    @State private var closeAfterSelection = false
    @State private var unavailableMeal: YesterdayMealShortcut?
    @State private var draft: FoodLibraryDraft?
    @State private var tab = FoodLibrary.Tab.frequent
    @State private var search = ""
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack(path: $editorPath) {
            List {
                Section {
                    FoodSearchField(query: $search, placeholder: "Søg efter mad eller retter")
                        .padding(.horizontal, 12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    if query.isEmpty {
                        Picker("Vis mad", selection: $tab) {
                            ForEach(FoodLibrary.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                librarySections
                Section {
                    Button {
                        editorPath.append(PenFavoriteMeal(name: "", grams: 0, kind: draftKind, splitPreference: draftSplit, pinned: true))
                    } label: {
                        Label("Ny favorit med kulhydrattal", systemImage: "plus.circle").frame(minHeight: 36)
                    }
                } footer: {
                    Text("Gem et navn og gram kulhydrat uden ingredienser.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Min mad")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { scanning = true } label: { Label("Madfoto", systemImage: "camera.fill") }
                        .accessibilityIdentifier("calculator.scanFood")
                        .accessibilityHint("Scan mad eller vælg foto")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { draft = FoodLibraryDraft() } label: {
                    Label("Ny ret", systemImage: "plus").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
                .accessibilityIdentifier("food.newRecipe")
                .padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
            }
            .navigationDestination(for: PenFavoriteMeal.self) { meal in
                let existing = meals.contains { $0.id == meal.id }
                PenFavoriteMealEditor(meal: meal, initialGrams: existing ? meal.gramsInput : draftGrams,
                    existing: existing, save: { updated in
                        update { try store.save(updated) }
                    }, delete: {
                        update { try store.delete(id: meal.id) }
                    })
            }
        }
        .sheet(item: $draft, onDismiss: finishReview) { item in
            LibraryPortionSheet(draft: item, meals: meals, store: store, cancel: { draft = nil }) { meal, original in
                if selectPortion(meal, original) {
                    closeAfterSelection = true
                    draft = nil
                }
            }
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: finishReview) {
            FoodScanView(meals: meals, cancel: { scanning = false }) { meal, original in
                if selectFood(meal, original) {
                    closeAfterSelection = true
                    scanning = false
                }
            }
        }
        .onAppear { reload() }
        .alert("Kunne ikke åbne eller gemme maden", isPresented: $showsError) {
            Button("OK") {}
        }
    }

    @ViewBuilder private var librarySections: some View {
        let library = FoodLibrary(meals: meals, recent: recent)
        let favorites = library.favorites(in: tab, query: query)
        let references = !query.isEmpty ? FoodLibrary.references(query) : (tab == .products ? FoodLibrary.starters : [])
        let recents = recent.filter { meal in
            if !query.isEmpty { return FoodLibrary.matches(query, name: meal.mealName ?? "", food: meal.food) }
            return tab == .frequent && meal.objectID != yesterdayMeal?.objectID &&
                (meal.originalMealUUID == nil || meal.originalMealUUID != yesterdayMeal?.originalMealUUID)
        }
        if !favorites.isEmpty {
            let splitEnabled = PizzaSplitSettings.load().isEnabled
            Section {
                ForEach(favorites) { meal in
                    favoriteRow(meal, thumbnail: library.thumbnail(for: meal, yesterday: yesterdayMeal), splitEnabled: splitEnabled)
                }
            } header: {
                HStack {
                    Text(query.isEmpty && tab == .products ? "Mine varer" : "Favoritter")
                    Spacer()
                    Text("Kulhydrat").font(.caption)
                }
            } footer: {
                Text("Tryk på maden for at rette dagens portion. Brug blyanten til at ændre favoritten.")
            }
        }
        if tab == .frequent, query.isEmpty, let yesterdayMeal, yesterdayMeal != unavailableMeal {
            Section("Omkring dette tidspunkt") {
                Button {
                    if useYesterday() { dismiss() } else { unavailableMeal = yesterdayMeal; reload() }
                } label: { MealRepeatRow(meal: yesterdayMeal, showPortion: true) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calculator.repeatFromFavorites")
            }
        }
        if !recents.isEmpty {
            Section("Senest spist") {
                ForEach(recents.prefix(query.isEmpty ? 3 : 6), id: \.objectID) { meal in
                    Button {
                        if useRecent(meal) { dismiss() } else { unavailableMeal = meal; reload() }
                    } label: { MealRepeatRow(meal: meal, isSuggestion: true, showPortion: true) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Brug den registrerede portion som kladde")
                }
            }
        }
        if unavailableMeal != nil {
            Text("Måltidet er ændret. Vælg igen.").foregroundStyle(.secondary)
        }
        if !references.isEmpty {
            Section {
                ForEach(references, id: \.foodID) { ref in
                    Button {
                        var review = FoodReview(label: .init(), meals: [])
                        review.addIngredient(FoodLine(ingredient: ref))
                        draft = FoodLibraryDraft(review: review)
                    } label: { FoodChoiceLabel(reference: ref) }
                }
            } header: { Text(query.isEmpty ? "Fra Frida · søg efter flere" : "Fra Frida") }
              footer: { FoodReferenceCredit() }
        }
        if favorites.isEmpty && references.isEmpty && recents.isEmpty && !(yesterdayMeal != nil && query.isEmpty && tab == .frequent) {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(query.isEmpty ? "Tilføj en ret" : "Ingen resultater", systemImage: "fork.knife")
                        .font(.headline)
                    Text(query.isEmpty ? "Start med Ny ret, søg efter en vare eller brug kameraet." :
                         "Prøv et andet navn, eller vælg Ny ret og indtast varen selv.")
                        .foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }
        }
    }

    private func favoriteRow(_ meal: PenFavoriteMeal, thumbnail: Data?, splitEnabled: Bool) -> some View {
        let layout = typeSize >= .xxxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return HStack(spacing: 0) {
            Button {
                var updated = meal
                updated.pinned = meal.pinned != true
                update {
                    guard try store.meals().contains(meal) else { throw CocoaError(.coderInvalidValue) }
                    return try store.save(updated)
                }
            } label: {
                Image(systemName: meal.pinned == true ? "star.fill" : "star")
                    .foregroundStyle(meal.pinned == true ? Color.yellow : Color.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel((meal.pinned == true ? "Fjern fastgørelse af " : "Fastgør under Ofte, ") + meal.name)
            .buttonStyle(.borderless)
            Button { open(meal) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    layout {
                        if let thumbnail { MealThumbnail(data: thumbnail) }
                        Text(meal.name).font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(meal.gramsInput + " g").font(.headline.monospacedDigit())
                            .foregroundStyle(Color.accentColor).layoutPriority(1)
                            .accessibilityLabel(meal.gramsInput + " gram kulhydrat")
                    }
                    if let summary = meal.portionSummary {
                        Text(verbatim: summary).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    }
                    if meal.kind != .normal || meal.portionSummary == nil {
                        Text(meal.kind.favoriteLabel + " optagelse").font(.caption).foregroundStyle(.secondary)
                    }
                    if splitEnabled && meal.prefersMealSplit {
                        Label("Delt forslag", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Ret dagens portion uden at ændre favoritten")
            Button { open(meal, editing: true) } label: {
                Image(systemName: "pencil").frame(width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel("Rediger favorit, " + meal.name)
        }.listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 8, trailing: 2))
    }

    private func open(_ meal: PenFavoriteMeal, editing: Bool = false) {
        if editing, meal.food == nil {
            editorPath.append(meal)
        } else if let review = FoodReview(libraryMeal: meal) {
            draft = FoodLibraryDraft(review: review, editing: editing)
        } else { showsError = true }
    }

    private func finishReview() {
        if closeAfterSelection { dismiss() } else { reload() }
    }

    private func reload() {
        do {
            let loaded = try store.meals()
            if loaded != meals {
                meals = loaded
                favoritesDidChange(loaded)
            }
            recent = recentMeals()
        } catch { showsError = true }
    }

    private func update(_ change: () throws -> [PenFavoriteMeal]) {
        do {
            meals = try change()
            favoritesDidChange(meals)
            recent = recentMeals()
            editorPath.removeAll()
        } catch { showsError = true }
    }
}

private struct LibraryPortionSheet: View {
    @State var draft: FoodLibraryDraft
    let meals: [PenFavoriteMeal]
    let store: PenFavoriteMealStore
    let cancel: () -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void

    var body: some View {
        if let review = draft.review {
            FoodReviewView(review: review, dishes: meals, library: true,
                           editingFavorite: draft.editing ? review.original : nil,
                           store: store, cancel: cancel, retake: nil, select: select)
        } else {
            FoodSearchSheet(line: FoodLine(), suggestions: FoodLibrary.starters, products: meals,
                            addProduct: { product in
                if let line = FoodLine(product: product) { start(with: line) }
            }, addManually: { name in
                var line = FoodLine(name: name)
                line.unit = .g
                line.per = "100"
                start(with: line)
            }) { start(with: FoodLine(ingredient: $0)) }
        }
    }

    private func start(with line: FoodLine) {
        var review = FoodReview(label: .init(), meals: [])
        review.addIngredient(line)
        draft.review = review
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
