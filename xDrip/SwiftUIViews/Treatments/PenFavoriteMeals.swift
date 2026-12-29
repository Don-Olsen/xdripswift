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
    // Small local sample attached to its owner in Min mad. No images, dates,
    // treatment IDs or glucose data. Deleting the entry removes its samples.
    var weighings: [FoodWeighing]? = nil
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
        case id, name, grams, kind, food, splitPreference, pinned, lastScan, weighings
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
    static let storageKey = "penDose.favoriteMeals.v1"

    func meals() throws -> [PenFavoriteMeal] {
        guard let value = defaults.object(forKey: Self.storageKey) else { return [] }
        return try Self.decode(value)
    }

    private static func decode(_ value: Any) throws -> [PenFavoriteMeal] {
        guard let data = value as? Data else { throw CocoaError(.coderReadCorrupt) }
        let meals = try JSONDecoder().decode([PenFavoriteMeal].self, from: data)
        guard meals.allSatisfy(\.isValid), Set(meals.map(\.id)).count == meals.count else {
            throw CocoaError(.coderReadCorrupt)
        }
        return meals
    }

    /// Legacy archives do not date individual edits. Keep the destination
    /// on conflicts, including rescans of the same barcode under another ID.
    func restoreMissing(from value: Any) throws {
        let local = try meals()
        let incoming = try Self.decode(value)
        let ids = Set(local.map(\.id))
        let codes = Set(local.compactMap { $0.food?.barcode })
        let missing = incoming.filter { meal in
            !ids.contains(meal.id) && !(meal.food?.barcode.map(codes.contains) ?? false)
        }
        guard !missing.isEmpty else { return }
        // Newer local entries stay last for the library's newest-first display.
        defaults.set(try JSONEncoder().encode(missing + local), forKey: Self.storageKey)
    }

    @discardableResult func save(_ meal: PenFavoriteMeal) throws -> [PenFavoriteMeal] {
        guard meal.isValid else { throw CocoaError(.coderInvalidValue) }
        var entries = try meals()
        if let index = entries.firstIndex(where: { $0.id == meal.id }) { entries[index] = meal }
        else { entries.append(meal) }
        defaults.set(try JSONEncoder().encode(entries), forKey: Self.storageKey)
        return entries
    }

    @discardableResult func delete(id: UUID) throws -> [PenFavoriteMeal] {
        let entries = try meals().filter { $0.id != id }
        defaults.set(try JSONEncoder().encode(entries), forKey: Self.storageKey)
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
        case frequent = "Overblik", recipes = "Retter", products = "Varer"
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
        // A meal can be found by its ingredients in any order, including
        // familiar descriptions such as “A + B” or “A med B”.
        let tokens = normalized(text).split { $0.isWhitespace || "+,;&/".contains($0) }
        let ingredients = tokens.filter { $0 != "med" && $0 != "og" }
        let terms = ingredients.count > 1 ? ingredients : tokens
        guard !terms.isEmpty else { return false }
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
            // A favorite can be reused with several different portions. The
            // saved row always opens the standard, never a logged variation.
            var seen = Set<UUID>()
            let latest = recent.compactMap { meal -> PenFavoriteMeal? in
                guard let id = meal.favoriteID, seen.insert(id).inserted else { return nil }
                return automatic.first { $0.id == id }
            }
            return pinned + latest + automatic.filter { !seen.contains($0.id) }
        }
    }

    // Keep distinct servings, including unnamed meals. Only hide the exact
    // registration when it is already shown as yesterday's shortcut.
    func recentPortions(in tab: Tab, query: String, excluding shown: YesterdayMealShortcut?) -> [YesterdayMealShortcut] {
        guard tab == .frequent || !query.isEmpty else { return [] }
        var objectIDs = Set([shown?.objectID].compactMap { $0 })
        var mealIDs = Set([shown?.originalMealUUID].compactMap { $0 })
        return recent.filter { meal in
            guard Self.matches(query, name: meal.mealName ?? "", food: meal.food),
                  objectIDs.insert(meal.objectID).inserted else { return false }
            if let uuid = meal.originalMealUUID { return mealIDs.insert(uuid).inserted }
            return true
        }
    }

    static let starters = ["Havregryn", "Rugbrød med frø og kerner", "Skyr, 0.2 % fedt", "Blåbær", "Banan", "Æble"]
        .compactMap(FoodReference.lookup)
}

struct FoodLibraryDraft: Identifiable {
    let id = UUID()
    var review: FoodReview?
    var editing = false

    /// Reuse a complete, unmodified serving directly in an empty meal.
    /// A corrected total still needs the existing explicit choice in review.
    static func readyPortion(_ meal: PenFavoriteMeal, currentGrams: String) -> PenFavoriteMeal? {
        guard currentGrams.isEmpty, let food = meal.food, food.correctedGrams == nil,
              food.estimateLabel == nil,
              food.calculatedGrams == meal.grams,
              let review = FoodReview(libraryMeal: meal),
              let draft = review.reviewedMeal(forCalculator: true),
              draft.id == meal.id, draft.grams == meal.grams,
              draft.food?.parts == food.parts else { return nil }
        return draft
    }

    static func ingredient(_ line: FoodLine) -> Self {
        var review = FoodReview(label: .init(), meals: [])
        review.addIngredient(line)
        return Self(review: review)
    }

    static func manual(_ query: String) -> Self {
        var line = FoodLine(name: MealPlanMetadata.displayName(query) ?? "")
        line.unit = .g
        line.per = "100"
        return ingredient(line)
    }
}

struct PenFavoriteMealPicker: View {
    let draftGrams: String
    let draftKind: TreatmentMealKind
    let draftSplit: Bool
    let calculator: PenDoseCalculatorViewModel
    let favoritesDidChange: ([PenFavoriteMeal]) -> Void
    let yesterdayMeal: YesterdayMealShortcut?
    let useYesterday: () -> Bool
    let recentMeals: () -> [YesterdayMealShortcut]
    let useRecent: (YesterdayMealShortcut) -> Bool
    var logPortion: ((PenFavoriteMeal, PenFavoriteMeal?) -> Bool)? = nil
    var logPhoto: ((PenFavoriteMeal, PenFavoriteMeal?) -> Bool)? = nil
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
    @State private var pendingRepeat: PenDoseCalculatorViewModel.MealTransfer?
    @State private var draft: FoodLibraryDraft?
    @State private var tab = FoodLibrary.Tab.frequent
    @State private var search = ""
    @State private var showsAllRecent = false
    @State private var showsAllSaved = false
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var yesterday: YesterdayMealShortcut? {
        guard let meal = yesterdayMeal, meal != unavailableMeal,
              tab == .frequent || !query.isEmpty,
              FoodLibrary.matches(query, name: meal.mealName ?? "", food: meal.food) else { return nil }
        return meal
    }

    private var quickActions: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button { scanning = true } label: {
                Label("Kamera", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("calculator.scanFood")
            .accessibilityHint("Scan mad eller vælg foto")
            Button { draft = FoodLibraryDraft() } label: {
                Label("Nyt måltid", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("food.newRecipe")
            .accessibilityHint("Søg efter en vare, indtast selv eller sammensæt en ret")
        }
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .font(.headline)
    }

    private var categories: some View {
        let picker = Picker("Vis mad", selection: $tab) {
            ForEach(FoodLibrary.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        return Group {
            if typeSize >= .xxLarge {
                picker.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                picker.pickerStyle(.segmented)
            }
        }
    }

    var body: some View {
        NavigationStack(path: $editorPath) {
            List {
                Section {
                    FoodSearchField(query: $search, placeholder: "Søg efter mad eller retter")
                        .padding(.horizontal, 12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    if query.isEmpty {
                        quickActions
                        categories
                    }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                librarySections
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Min mad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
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
            CalculatorMealReview(calculator: calculator, photo: false, accepted: {
                closeAfterSelection = true
                draft = nil
            }) { select in
                LibraryPortionSheet(draft: item, meals: meals, store: store,
                                    logFoodOnly: item.editing || logPortion == nil ? nil : logLibraryPortion,
                                    cancel: { draft = nil }, select: select)
            }
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: finishReview) {
            CalculatorMealReview(calculator: calculator, photo: true, accepted: {
                closeAfterSelection = true
                scanning = false
            }) { select in
                FoodScanView(meals: meals, logFoodOnly: logPhoto == nil ? nil : logLibraryPhoto,
                             cancel: { scanning = false }, select: select)
            }
        }
        .modifier(MealTransferPrompt(pending: $pendingRepeat) { request, choice in
            if calculator.applyMealTransfer(request, choice: choice) { dismiss() }
            else { showsError = true; reload() }
        })
        .onAppear { reload() }
        .alert("Kunne ikke åbne eller gemme maden", isPresented: $showsError) {
            Button("OK") {}
        }
    }

    @ViewBuilder private var librarySections: some View {
        let library = FoodLibrary(meals: meals, recent: recent)
        let favorites = library.favorites(in: tab, query: query)
        let references = !query.isEmpty ? FoodLibrary.references(query) : (tab == .products ? FoodLibrary.starters : [])
        let recents = library.recentPortions(in: tab, query: query, excluding: yesterday)
        let empty = favorites.isEmpty && references.isEmpty && recents.isEmpty && yesterday == nil
        if unavailableMeal != nil {
            Text("Måltidet er ændret. Vælg igen.").foregroundStyle(.secondary)
        }
        if !favorites.isEmpty {
            let splitEnabled = PizzaSplitSettings.load().isEnabled
            let compactOverview = tab == .frequent && query.isEmpty && favorites.count > 3
            Section {
                ForEach(favorites.prefix(compactOverview && !showsAllSaved ? 3 : favorites.count)) { meal in
                    favoriteRow(meal, thumbnail: library.thumbnail(for: meal, yesterday: yesterdayMeal), splitEnabled: splitEnabled)
                }
                if compactOverview {
                    Button { showsAllSaved.toggle() } label: {
                        Label(showsAllSaved ? "Vis færre" : "Vis alle gemte (\(favorites.count))",
                              systemImage: showsAllSaved ? "chevron.up" : "chevron.down")
                            .frame(minHeight: 44)
                    }
                }
            } header: {
                Text(!query.isEmpty ? "Min mad" : tab == .frequent ? "Favoritter" : tab == .products ? "Mine varer" : "Mine retter")
            } footer: {
                Text("Vælg en portion til i dag. Blyanten retter det gemte.")
            }
        }
        if yesterday != nil || !recents.isEmpty {
            recentSection(recents)
        }
        if !query.isEmpty {
            Section {
                Button { draft = .manual(query) } label: {
                    Label("Opret »" + query + "« som vare", systemImage: "plus.circle")
                        .lineLimit(2).frame(minHeight: 44)
                }
                .accessibilityHint("Indtast mængde og næringsindhold fra etiketten")
                .accessibilityIdentifier("food.createFromSearch")
            } header: {
                if empty { Text("Ingen resultater") }
            }
        }
        if !references.isEmpty {
            Section {
                ForEach(references, id: \.foodID) { ref in
                    Button { draft = .ingredient(FoodLine(ingredient: ref)) } label: { FoodChoiceLabel(reference: ref) }
                }
            } header: { Text(query.isEmpty ? "Fra Frida · søg efter flere" : "Fra Frida") }
              footer: { FoodReferenceCredit() }
        }
        if empty && query.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if meals.isEmpty {
                        Label("Dit første måltid", systemImage: "fork.knife").font(.headline)
                        Text("Tag et foto, søg efter en vare eller sammensæt en ny ret.")
                            .foregroundStyle(.secondary)
                    } else if tab == .frequent {
                        Label("Fastgør dine favoritter", systemImage: "star").font(.headline)
                        Text("Tryk på stjernen under Retter eller Varer for at vise maden her.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Vælg Nyt måltid for at kombinere dine varer.").foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 6)
            }
        }
        if query.isEmpty || empty {
            Section {
                Button {
                    editorPath.append(PenFavoriteMeal(name: MealPlanMetadata.displayName(query) ?? "", grams: 0,
                                                       kind: draftKind, splitPreference: draftSplit, pinned: true))
                } label: {
                    Label("Gem navn og kulhydrat", systemImage: "number.circle").frame(minHeight: 44)
                }
                .accessibilityHint("Opret en favorit med navn og gram kulhydrat uden ingredienser")
                .accessibilityIdentifier("food.newCarbsOnly")
            }
        }
    }

    private func selectPrevious(_ meal: YesterdayMealShortcut, isYesterday: Bool) {
        if calculator.hasMealDraft {
            pendingRepeat = calculator.prepareRepeatTransfer(meal, isYesterday: isYesterday)
            if pendingRepeat == nil { showsError = true }
        } else if (isYesterday ? useYesterday() : useRecent(meal)) {
            dismiss()
        } else {
            unavailableMeal = meal
            reload()
        }
    }

    private func recentSection(_ recents: [YesterdayMealShortcut]) -> some View {
        let limit = yesterday == nil ? 3 : 2
        return Section("Senest spist") {
            if let yesterday {
                Button {
                    selectPrevious(yesterday, isYesterday: true)
                } label: { MealRepeatRow(meal: yesterday, showPortion: true) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calculator.repeatFromFavorites")
                .accessibilityHint("Brug den registrerede portion som kladde")
            }
            ForEach(recents.prefix(showsAllRecent || !query.isEmpty ? recents.count : limit), id: \.objectID) { meal in
                Button {
                    selectPrevious(meal, isYesterday: false)
                } label: { MealRepeatRow(meal: meal, isSuggestion: true, showPortion: true) }
                .buttonStyle(.plain)
                .accessibilityHint("Brug den registrerede portion som kladde")
            }
            if recents.count > limit && query.isEmpty {
                Button {
                    showsAllRecent.toggle()
                } label: {
                    Label(showsAllRecent ? "Vis færre" : "Vis flere (\(recents.count - limit))",
                          systemImage: showsAllRecent ? "chevron.up" : "chevron.down")
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func favoriteRow(_ meal: PenFavoriteMeal, thumbnail: Data?, splitEnabled: Bool) -> some View {
        let pin = Button {
            var updated = meal
            updated.pinned = meal.pinned != true
            update {
                guard try store.meals().contains(meal) else { throw CocoaError(.coderInvalidValue) }
                return try store.save(updated)
            }
        } label: {
            Image(systemName: meal.pinned == true ? "star.fill" : "star")
                .foregroundStyle(meal.pinned == true ? Color.orange : Color.secondary)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel((meal.pinned == true ? "Fjern fastgørelse af " : "Fastgør under Overblik, ") + meal.name)
        .buttonStyle(.borderless)
        let portion = Button {
            // From Mad, show the same editable meal as a photo. When adding to
            // an open calculator, keep the direct selection and all typed fields.
            guard logPortion == nil, !calculator.hasMealDraft,
                  let draft = FoodLibraryDraft.readyPortion(meal, currentGrams: draftGrams) else {
                open(meal)
                return
            }
            do {
                guard try store.meals().contains(meal),
                      let transfer = calculator.prepareMealTransfer(draft, original: meal, photo: false),
                      calculator.applyMealTransfer(transfer, choice: .replace) else {
                    reload()
                    showsError = true
                    return
                }
                dismiss()
            } catch { showsError = true }
        } label: {
            SavedMealLabel(meal: meal, thumbnail: thumbnail, splitEnabled: splitEnabled)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Tilpas dagens portion uden at ændre favoritten")
        let edit = Button { open(meal, editing: true) } label: {
            Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
        }.buttonStyle(.borderless).accessibilityLabel("Rediger favorit, " + meal.name)

        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    portion
                    HStack { pin; Spacer(); edit }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
            } else {
                HStack(spacing: 0) { pin; portion; edit }
                    .listRowInsets(EdgeInsets(top: 12, leading: 2, bottom: 12, trailing: 2))
            }
        }
    }

    private func open(_ meal: PenFavoriteMeal, editing: Bool = false) {
        if editing, meal.food == nil {
            editorPath.append(meal)
        } else if let review = FoodReview(libraryMeal: meal) {
            draft = FoodLibraryDraft(review: review, editing: editing)
        } else { showsError = true }
    }

    private func logLibraryPortion(_ meal: PenFavoriteMeal, _ original: PenFavoriteMeal?) -> Bool {
        guard logPortion?(meal, original) == true else { return false }
        closeAfterSelection = true
        draft = nil
        return true
    }

    private func logLibraryPhoto(_ meal: PenFavoriteMeal, _ original: PenFavoriteMeal?) -> Bool {
        guard logPhoto?(meal, original) == true else { return false }
        closeAfterSelection = true
        scanning = false
        return true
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

struct MealCarbBadge: View {
    let grams: String

    var body: some View {
        Text("\(grams) g kulhydrat")
            .font(.subheadline.weight(.semibold)).monospacedDigit()
            .foregroundStyle(.primary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(grams + " gram kulhydrat")
    }
}

struct SavedMealLabel: View {
    let meal: PenFavoriteMeal
    let thumbnail: Data?
    let splitEnabled: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let heading = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 6) {
            heading {
                if let thumbnail { MealThumbnail(data: thumbnail) }
                Text(verbatim: meal.name).font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let summary = meal.portionSummary {
                Text(verbatim: meal.food?.parts.count == 1 ? "Portion · " + summary : summary)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MealCarbBadge(grams: meal.gramsInput)
            if let estimate = meal.food?.estimateLabel {
                Text(verbatim: estimate).font(.footnote.weight(.medium)).foregroundStyle(.orange)
            }
            if meal.kind != .normal {
                Text(meal.kind.favoriteLabel + " optagelse").font(.caption).foregroundStyle(.secondary)
            }
            if splitEnabled && meal.prefersMealSplit {
                Label("Delt forslag", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct LibraryPortionSheet: View {
    @State var draft: FoodLibraryDraft
    let meals: [PenFavoriteMeal]
    let store: PenFavoriteMealStore
    let logFoodOnly: ((PenFavoriteMeal, PenFavoriteMeal?) -> Bool)?
    let cancel: () -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void

    var body: some View {
        if let review = draft.review {
            FoodReviewView(review: review, dishes: meals, library: true,
                           editingFavorite: draft.editing ? review.original : nil,
                           store: store, logFoodOnly: logFoodOnly, cancel: cancel, retake: nil, select: select)
        } else {
            FoodSearchSheet(line: FoodLine(), suggestions: FoodLibrary.starters, products: meals,
                            addProduct: { product in
                if let line = FoodLine(product: product) { draft = .ingredient(line) }
            }, addManually: { draft = .manual($0) }) { draft = .ingredient(FoodLine(ingredient: $0)) }
        }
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
