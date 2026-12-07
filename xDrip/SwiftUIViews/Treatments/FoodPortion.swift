import Foundation

/// A declaration and a quantity always share a unit. Never infer density or piece weight.
struct FoodBasis: Codable, Hashable, Sendable {
    enum Unit: String, Codable, CaseIterable, Sendable { case g, ml, portion }
    var carbs: Double
    var amount: Double
    var unit: Unit

    func grams(for quantity: Double) -> Double? {
        guard amount.isFinite, amount > 0, amount <= 100_000,
              carbs.isFinite, carbs >= 0, carbs <= 100_000,
              unit != .g || carbs <= amount,
              quantity.isFinite, quantity > 0, quantity <= 100_000 else { return nil }
        let value = carbs * quantity / amount
        return (0...500).contains(value) ? value : nil
    }
}

struct FoodPortion: Codable, Hashable, Sendable {
    struct Part: Codable, Hashable, Sendable {
        var name: String
        var basis: FoodBasis
        var quantity: Double
    }
    var barcode: String?
    var packageAmount: Double?
    var parts: [Part]
    var correctedGrams: Double?

    var calculatedGrams: Double? {
        guard (1...24).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let g = part.basis.grams(for: part.quantity) else { return nil }
            total += g
        }
        guard total <= 500 else { return nil }
        let rounded = (total * 100).rounded() / 100
        return rounded > 0 ? rounded : nil
    }

    static func product(_ code: String?, in meals: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        guard let code, let key = FoodLabelReader.normalizedBarcode(code) else { return nil }
        let matches = meals.filter { $0.food?.barcode == key }
        guard matches.count == 1, let meal = matches.first,
              meal.food?.parts.count == 1, meal.food?.calculatedGrams != nil else { return nil }
        return meal
    }
}

/// Keep incomplete text as-is until the user has checked the whole draft.
struct FoodLine: Identifiable, Equatable {
    let id = UUID()
    var name = ""
    var quantity = ""
    var carbs = ""
    var per = "1"
    var unit = FoodBasis.Unit.portion
    var savedBasis = false
    enum Source: String {
        case depth = "LiDAR-skøn"
        case previous = "Din seneste portion"
        case standard = "Standardportion"
    }
    // Only the reviewed food and quantity may enter the existing library after Log.
    var proposal: (source: Source, fullGrams: Double)? {
        guard let source, let fullGrams, unit == .g else { return nil }
        return (source, fullGrams)
    }
    private var source: Source?
    private var fullGrams: Double?

    init(reference: FoodReference, prior: FoodPortion.Part? = nil, volumeML: Double? = nil) {
        var weight = reference.standardGrams
        var origin = Source.standard
        if let prior, prior.basis.unit == .g, prior.basis.grams(for: prior.quantity) != nil {
            weight = prior.quantity
            origin = .previous
        }
        if let volumeML, let density = reference.gramsPerMilliliter {
            let grams = volumeML * density
            if grams.isFinite, (10...1000).contains(grams) {
                weight = (grams / 5).rounded() * 5
                origin = .depth
            }
        }
        self.init(name: prior?.name ?? reference.name,
                  basis: prior?.basis ?? FoodBasis(carbs: reference.carbsPer100g, amount: 100, unit: .g),
                  quantity: weight)
        source = origin
        fullGrams = weight
    }

    mutating func chooseFraction(_ fraction: Double) {
        guard let proposal, [0.5, 0.75, 1.0].contains(fraction) else { return }
        quantity = PenDoseDisplayFormatter.profileInput(proposal.fullGrams * fraction)
    }

    mutating func editName(_ newName: String) {
        if source != nil && name != newName {
            // A new food must not retain the old declaration or geometry.
            source = nil
            fullGrams = nil
            savedBasis = false
            carbs = ""
            quantity = ""
        }
        name = newName
    }

    init(name: String = "", basis: FoodBasis? = nil, quantity: Double? = nil) {
        self.name = name
        if let basis {
            savedBasis = true
            carbs = PenDoseDisplayFormatter.profileInput(basis.carbs)
            per = PenDoseDisplayFormatter.profileInput(basis.amount)
            unit = basis.unit
        }
        if let quantity { self.quantity = PenDoseDisplayFormatter.profileInput(quantity) }
    }

    init(_ part: FoodPortion.Part) {
        self.init(name: part.name, basis: part.basis, quantity: part.quantity)
    }

    static func number(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 24, value.range(of: #"^[0-9]+([.,][0-9]+)?$"#,
            options: .regularExpression) != nil else { return nil }
        return Double(value.replacingOccurrences(of: ",", with: "."))
    }

    var part: FoodPortion.Part? {
        guard let quantity = Self.number(quantity), let amount = Self.number(per),
              let carbs = Self.number(carbs) else { return nil }
        let basis = FoodBasis(carbs: carbs, amount: amount, unit: unit)
        guard basis.grams(for: quantity) != nil else { return nil }
        return .init(name: String(name.prefix(90)), basis: basis, quantity: quantity)
    }

    static func portion(_ lines: [Self], code: String? = nil, package: Double? = nil) -> FoodPortion? {
        let parts = lines.compactMap(\.part)
        guard parts.count == lines.count, code == nil || (parts.count == 1 &&
            FoodLabelReader.normalizedBarcode(code ?? "") == code) else { return nil }
        let result = FoodPortion(barcode: code, packageAmount: package, parts: parts)
        return result.calculatedGrams == nil ? nil : result
    }
}

extension PenFavoriteMealStore {
    /// Called only after the normal treatment transaction succeeded. A concurrent edit
    /// or deletion wins. Updating a portion must never rewrite a favorite's default.
    func rememberFood(_ reviewed: PenFavoriteMeal, original: PenFavoriteMeal?, loggedGrams: Double, loggedKind: TreatmentMealKind) throws {
        guard var food = reviewed.food, let calculated = food.calculatedGrams,
              loggedGrams.isFinite, loggedGrams > 0, loggedGrams <= 500 else { return }
        let library = try meals()
        guard library.first(where: { $0.id == reviewed.id }) == original,
              original == nil || original?.id == reviewed.id else { return }
        if let code = food.barcode {
            guard FoodLabelReader.normalizedBarcode(code) == code,
                  !library.contains(where: { $0.id != reviewed.id && $0.food?.barcode == code })
            else { return }
        }
        food.correctedGrams = abs(calculated - loggedGrams) > 0.000001 ? loggedGrams : nil
        var saved = original ?? reviewed
        if original == nil { saved.grams = loggedGrams; saved.kind = loggedKind }
        saved.food = food
        try save(saved)
    }
}

struct FoodReview {
    var label: FoodLabelRead
    var original: PenFavoriteMeal?
    var title = ""
    var lines = [FoodLine]()
    var packageText = ""
    var packageUnit: FoodBasis.Unit?
    var unresolved = false
    var suggestions = Set<UUID>()
    var fromPhoto = false
    var isPackage: Bool
    var lastCorrection: Double?
    var needsConfirmationOfCode = false
    var replacedCode: String?
    var useCorrection: Bool?

    var previousGrams: Double? {
        guard let previous = lastCorrection, previous > 0, previous <= 500,
              let portion, let prior = original?.food?.parts else { return nil }
        if autoMatchedNames != nil {
            guard portion.parts.count == prior.count, Set(portion.parts) == Set(prior) else { return nil }
        } else if portion.parts != prior { return nil }
        return previous
    }

    private var autoMatchedNames: [String]?

    init(label: FoodLabelRead, meals: [PenFavoriteMeal], items: [FoodPlateItem] = [],
         volumeML: Double? = nil) {
        self.label = label
        isPackage = label.barcode != nil || label.basis != nil || label.ambiguous || label.evidence != nil
        if let known = FoodPortion.product(label.barcode, in: meals), let food = known.food,
           let first = food.parts.first {
            restore(known)
            unresolved = label.ambiguous || (label.basis.map { $0 != first.basis } ?? false) ||
                (label.packageAmount.map { amount in food.packageAmount.map { $0 != amount } ?? false } ?? false)
            if food.packageAmount == nil, let amount = label.packageAmount, label.basis?.unit == first.basis.unit {
                packageText = PenDoseDisplayFormatter.profileInput(amount)
            }
        } else if isPackage {
            useLabel()
        } else {
            fromPhoto = !items.isEmpty
            // An ingredient match must not replace a mixed plate with a single food.
            let names = items.map { $0.name.lowercased() }.sorted()
            for meal in meals where !items.isEmpty && meal.food?.barcode == nil {
                let parts = meal.food?.parts.map { $0.name.lowercased() }.sorted()
                if (items.count == 1 && items.first?.matchedName == meal.name) || parts == names {
                    suggestions.insert(meal.id)
                }
            }
            let references = items.map { FoodReference.lookup($0.name) }
            let keys = references.compactMap { $0?.name }
            let distinct = Set(keys)
            // Match the entire plate once, never graft a favorite onto one ingredient.
            // Keep a previously corrected declaration behind the explicit saved-dish button.
            if !items.isEmpty, distinct.count == items.count {
                let matches = meals.filter { meal in
                    guard let food = meal.food, food.barcode == nil, food.calculatedGrams != nil,
                          food.parts.count == items.count else { return false }
                    return food.parts.compactMap { FoodReference.lookup($0.name)?.name }.sorted() == keys.sorted()
                }
                suggestions.formUnion(matches.map(\.id))
                if matches.count == 1, let meal = matches.first, let food = meal.food,
                   food.parts.allSatisfy({ part in
                       guard let ref = FoodReference.lookup(part.name) else { return false }
                       return part.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g)
                   }) {
                    original = meal
                    title = meal.name
                    lastCorrection = food.correctedGrams
                    autoMatchedNames = food.parts.map(\.name).sorted()
                    suggestions.remove(meal.id)
                }
            }
            let priorParts = original?.food?.parts ?? []
            lines = zip(items, references).map { item, ref in
                guard let ref, keys.filter({ $0 == ref.name }).count == 1 else {
                    return FoodLine(name: item.name, quantity: ref == nil ? item.count.map(Double.init) : nil)
                }
                let prior = priorParts.first { FoodReference.lookup($0.name)?.name == ref.name }
                return FoodLine(reference: ref, prior: prior,
                                volumeML: items.count == 1 && item.isolatedOnFlatSurface ? volumeML : nil)
            }
            if lines.isEmpty { lines = [FoodLine()] }
        }
    }

    mutating func restore(_ meal: PenFavoriteMeal) {
        autoMatchedNames = nil
        original = meal
        useCorrection = nil
        title = meal.name
        lastCorrection = meal.food?.correctedGrams
        if let food = meal.food, food.calculatedGrams != nil {
            lines = food.parts.map(FoodLine.init)
            packageUnit = food.parts.first?.basis.unit
            packageText = food.packageAmount.map(PenDoseDisplayFormatter.profileInput) ?? ""
        } else {
            lines = [FoodLine(name: meal.name, basis: .init(carbs: meal.grams, amount: 1, unit: .portion), quantity: 1)]
        }
        suggestions = []
    }

    mutating func checkIdentity() {
        guard let autoMatchedNames, let original,
              lines.map(\.name).sorted() != autoMatchedNames || title != original.name else { return }
        if title == original.name { title = "" }
        self.original = nil
        self.autoMatchedNames = nil
        lastCorrection = nil
        useCorrection = nil
    }

    mutating func useLabel() {
        // A different declaration must never inherit a prior portion or its units.
        let basis = label.basis
        var line = FoodLine(basis: basis)
        if basis == nil { line.unit = .g; line.per = "100" }
        lines = [line]
        packageUnit = line.unit
        packageText = label.packageAmount.map(PenDoseDisplayFormatter.profileInput) ?? ""
        lastCorrection = nil
        unresolved = false
    }

    var package: Double? {
        guard isPackage, let unit = lines.first?.unit, unit == packageUnit,
              let value = FoodLine.number(packageText), value > 0, value <= 100_000 else { return nil }
        return value
    }

    var portion: FoodPortion? {
        guard !unresolved, !needsConfirmationOfCode,
              !isPackage || packageText.isEmpty || package != nil else { return nil }
        return FoodLine.portion(lines, code: label.barcode, package: package)
    }

    var missingInputTitle: String {
        if previousGrams != nil && useCorrection == nil { return "Vælg total" }
        return portion == nil ? "Kontrollér mængderne" : "Angiv navn"
    }

    func reviewedMeal() -> PenFavoriteMeal? {
        if let autoMatchedNames, lines.map(\.name).sorted() != autoMatchedNames || title != original?.name {
            var copy = self
            copy.checkIdentity()
            guard copy.autoMatchedNames == nil else { return nil }
            return copy.reviewedMeal()
        }
        guard let portion, var grams = portion.calculatedGrams else { return nil }
        if let previous = previousGrams {
            guard let useCorrection else { return nil }
            if useCorrection { grams = previous }
        }
        let custom = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = lines.map(\.name).filter { !$0.isEmpty }.joined(separator: ", ")
        let fallback = label.barcode.map { "Vare · " + $0 } ?? names
        let name = String((custom.isEmpty ? fallback : custom).prefix(90))
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return PenFavoriteMeal(id: original?.id ?? UUID(), name: name, grams: grams, kind: original?.kind ?? .normal, food: portion)
    }
}
