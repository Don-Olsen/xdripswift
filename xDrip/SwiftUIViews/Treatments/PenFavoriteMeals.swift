import SwiftUI

struct PenFavoriteMeal: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var grams: Double
    var kind: TreatmentMealKind
    var food: FoodPortion? = nil
    // Older slow favorites used the global pizza setting; keep that choice on upgrade.
    var splitPreference: Bool? = nil

    var prefersMealSplit: Bool { kind == .slow && (splitPreference ?? true) }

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
        case .fast: return "🍭 Hurtig"
        case .normal: return "🌮 Normal"
        case .slow: return "🍕 Langsom"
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

    @Environment(\.dismiss) private var dismiss
    @State private var meals = [PenFavoriteMeal]()
    @State private var editorPath = [PenFavoriteMeal]()
    @State private var showsError = false
    @State private var scanning = false
    @State private var closeAfterScan = false
    private let store = PenFavoriteMealStore(defaults: .standard)

    var body: some View {
        NavigationStack(path: $editorPath) {
            List {
                Section {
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
                let splitEnabled = PizzaSplitSettings.load().isEnabled
                ForEach(meals) { meal in
                    HStack {
                        Button {
                            if select(meal) { dismiss() }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(meal.name).font(.headline)
                                Text("\(meal.gramsInput) g · \(meal.kind.favoriteLabel)")
                                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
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
                        Button { editorPath.append(meal) } label: {
                            Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Rediger \(meal.name)")
                        .buttonStyle(.borderless)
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
            if closeAfterScan { dismiss() }
        }) {
            FoodScanView(meals: meals, cancel: { scanning = false }) { meal, original in
                if selectFood(meal, original) {
                    scanning = false
                    closeAfterScan = true
                }
            }
        }
        .onAppear {
            do { meals = try store.meals() }
            catch { showsError = true }
        }
        .alert("Favoritmåltider kunne ikke læses eller gemmes.", isPresented: $showsError) {
            Button("OK") {}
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
