import Foundation
import ImageIO
import Vision

/// One identified retail product. The package size never represents consumption.
struct FoodPackageProduct: Decodable, Hashable, Sendable {
    enum LookupReason: String, Codable, Sendable {
        case noSource, technical, unknownVariant, unclear, sizeConflict, unitConflict, variantConflict, sizeMissing
        case notSearched, sourceRejected
    }

    enum SourceKind: String, Codable, Sendable {
        case manufacturer, retailer
    }

    private(set) var name: String
    let amount: Double?
    let unit: FoodBasis.Unit?
    let carbsPer100: Double?
    let sourceURL: URL?
    // Absent on the original relay. A URL alone conveys no source classification.
    var lookupReason: LookupReason? = nil
    var sourceKind: SourceKind? = nil
    var sourceName: String? = nil
    var lookupToken: String? = nil
    // V2 keeps what the camera saw separate from a web result and a model estimate.
    // The estimate must never supply a declaration via basis or combining(_:).
    var panel: String? = nil
    var estimatedCarbsPer100: Double? = nil
    var consumedAmount: Double? = nil

    struct Serving: Decodable, Hashable, Sendable {
        enum Kind: String, Decodable, Sendable { case single, multiple, dispense, unclear }
        let kind: Kind
        let amount: Double?
        var packageCount: Int? = nil
    }
    var serving: Serving? = nil
    // Transient discrepancy between a photo value and a product table.
    // No second number is forwarded to the calculator or the meal diary.
    var checkNutrition: Bool? = nil

    /// A retry sends only the one-use token. The relay has no picture or
    /// previous estimate, so reconcile the new table here in this draft.
    func rechecking(_ prior: Self?) -> Self {
        guard let prior, prior.lookupToken != nil, prior.lookupReason == .technical,
              panel == "absent", prior.panel == panel, unit == prior.unit,
              Self.compatibleName(prior.name, name), let basis, basis.amount > 0 else { return self }
        var result = self
        if result.serving == nil { result.serving = prior.serving }
        if let estimate = prior.estimatedCarbsPer100 {
            let density = basis.carbs * 100 / basis.amount
            if abs(density - estimate) > max(4, density * 0.35) { result.checkNutrition = true }
        }
        return result
    }

    static func isBulk(_ net: Double?, unit: FoodBasis.Unit?) -> Bool {
        guard let net, unit == .ml || unit == .g else { return false }
        return net > (unit == .ml ? 500 : 300)
    }

    /// A net amount is a boundary, not a portion. A malformed hint can
    /// never make a shared package a whole/half shortcut.
    func usesServing(size: Double?) -> Bool {
        guard panel != nil else { return false }
        if let serving, serving.kind != .single { return true }
        return Self.isBulk(size, unit: unit)
    }

    func allowsSharedServing(_ quantity: Double, size: Double?) -> Bool {
        guard quantity.rounded() == quantity, unit == .g || unit == .ml,
              quantity > 0, quantity < (size ?? .infinity) else { return false }
        return serving?.kind == .dispense ? quantity <= 60 : !Self.isBulk(quantity, unit: unit)
    }

    func suggestedServing(size: Double?) -> Double? {
        guard let serving, serving.kind == .multiple || serving.kind == .dispense,
              let quantity = serving.amount, allowsSharedServing(quantity, size: size) else { return nil }
        if let count = serving.packageCount {
            guard serving.kind == .multiple, sourceKind == .manufacturer, hasSourceTable,
                  let size, size == amount, (2...99).contains(count), (size / Double(count)).rounded() == quantity
            else { return nil }
        }
        return quantity
    }
    // The nutrition column can describe a single serving, independently of
    // both the package size (amount) and consumption (consumedAmount).
    var referenceBasis: FoodBasis? = nil
    var barcode: String? = nil
    var sourceMarket: String? = nil
    var sourceColumn: String? = nil
    var carbohydrateRow: String? = nil

    private enum CodingKeys: String, CodingKey {
        case name, amount, unit, carbsPer100, sourceURL, lookupReason, sourceKind, sourceName, lookupToken
        case panel, estimatedCarbsPer100, consumedAmount, serving, checkNutrition
        case barcode, sourceMarket, sourceColumn, carbohydrateRow
        case referenceBasis = "basis"
    }

    /// Keep the brand boundary and every variant marker. Danish compounds can
    /// be split across lines, e.g. “Multi Frugtdrik” vs “Multifrugtdrik”.
    private static let compounds: Set<String> = {
        let groups: [String: String] = [
            "drik": "frugt multifrugt havre soja ris mandel mælk protein yoghurt energi sports kakao chokolade",
            "juice": "æble appelsin ananas multi multifrugt frugt tomat gulerods tranebær grape mango",
            "mælk": "chokolade sød kakao skummet let mini kærne",
            "bar": "protein müsli chokolade energi", "vand": "safte mineral soda dansk", "shake": "protein milk"
        ]
        return Set(groups.flatMap { suffix, stems in stems.split(separator: " ").map { String($0) + suffix } })
    }()

    private static func key(_ name: String) -> String {
        let words = name.lowercased().split { $0.isWhitespace || $0 == "-" }
        guard let brand = words.first else { return "" }
        var result = [String(brand)]
        var rest = words.dropFirst()
        while let first = rest.first {
            let count = [3, 2].first { length in
                guard rest.count >= length, compounds.contains(rest.prefix(length).joined()) else { return false }
                let pieces = rest.prefix(length)
                if length == 3 { return pieces.prefix(2).elementsEqual(["multi", "frugt"]) }
                return ["drik", "juice", "mælk", "bar", "vand", "shake", "frugtdrik", "frugtjuice"].contains(String(pieces.last ?? ""))
            } ?? 1
            result.append(count == 1 ? String(first) : rest.prefix(count).joined())
            rest = rest.dropFirst(count)
        }
        return result.joined(separator: " ").replacingOccurrences(of: #"\bfood to go\b"#,
                                                                 with: "food togo", options: .regularExpression)
    }

    // Only the first word identifies the brand. Keep all other words including
    // unrecognized variants. Translation is deliberately limited to known foods.
    fileprivate static let flavours = [
        "vanilla": "vanilje", "vanilje": "vanilje", "chocolate": "chokolade", "chokolade": "chokolade",
        "strawberry": "jordbær", "jordbær": "jordbær", "caramel": "karamel", "karamel": "karamel",
        "blueberry": "blåbær", "blåbær": "blåbær", "banana": "banan", "banan": "banan",
        "peach": "fersken", "fersken": "fersken", "lemon": "citron", "citron": "citron",
        "mango": "mango", "raspberry": "hindbær", "hindbær": "hindbær", "apple": "æble", "æble": "æble",
        "cherry": "kirsebær", "kirsebær": "kirsebær", "citrus": "citrus", "lime": "lime", "appelsin": "appelsin"
    ]
    private static let types = [
        "milk": "mælk", "coffee": "kaffe", "yogurt": "yoghurt", "café": "cafe",
        "muesli": "mysli", "müsli": "mysli", "fruit": "frugt", "nuts": "nødder", "organic": "økologisk",
        "hazelnut": "hasselnød", "almonds": "mandler", "øko": "økologisk", "økologiske": "økologisk",
        "and": "og", "&": "og", "with": "med"
    ]

    static func cleanName(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"[\u2010-\u2014]"#, with: "-", options: .regularExpression)
            .replacingOccurrences(of: "’", with: "'")
            .split { $0.isWhitespace && !$0.isNewline }.joined(separator: " ")
            // Same word boundary as the relay. Keep both flavours, never
            // convert units, fractions or a URL into a valid product name.
            .replacingOccurrences(of: #"(\p{L}{3}) */ *(?=\p{L}{3})"#, with: "$1 ", options: .regularExpression)
    }

    func normalized() -> Self {
        var product = self
        product.name = Self.cleanName(name)
        product.sourceName = sourceName.map(Self.cleanName)
        return product
    }

    fileprivate static func normalizedClaims(_ text: String) -> String {
        text.replacingOccurrences(of: #"\b(?:no added sugar[s]?|(?:ikke|uden) tilsat sukker)\b"#, with: "noaddedsugar", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:sugar free|sugarfree|sukker fri|uden sukker|no sugar|zero sugar)\b"#, with: "sukkerfri", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:med sukker|regular|almindelig|sukkerholdig)\b"#, with: "regular", options: .regularExpression)
    }

    private static func identity(_ text: String, omitClaim: Bool, joinType: Bool = false) -> [String] {
        let words = normalizedClaims(key(cleanName(text)))
            .replacingOccurrences(of: #"(%(?: fedt)?), (?=\p{L})"#, with: "$1 ", options: .regularExpression)
            .replacingOccurrences(of: #"(\d)\.(\d{1,2})(?=\s*%)"#, with: "$1,$2", options: .regularExpression)
            .replacingOccurrences(of: #"(\d)\s*%(?: fedt\b)?"#, with: "$1%", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\p{L}) (?:og|and|&) (?=\p{L})"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\bgluten (?:free|fri)\b"#, with: "glutenfri", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:lactose free|laktose fri)\b"#, with: "laktosefri", options: .regularExpression)
            .split(separator: " ").map(String.init)
        guard let brand = words.first else { return [] }
        var rest = words.dropFirst().map { flavours[$0] ?? types[$0] ?? $0 }
        if rest.contains(where: { flavours[$0] != nil }) { rest.removeAll { $0 == "flavour" || $0 == "flavor" } }
        if omitClaim && rest.count > 1 && !rest.contains(where: { ["sukkerfri", "regular", "light", "zero"].contains($0) }) {
            rest.removeAll { $0 == "noaddedsugar" }
        }
        if joinType {
            let other = Set(["noaddedsugar", "sukkerfri", "regular", "light", "zero"])
            let types = rest.filter { flavours[$0] == nil && !other.contains($0) }
            guard !types.isEmpty, types.allSatisfy({ $0.count >= 3 && $0.allSatisfy(\.isLetter) }) else { return [] }
            return [brand, types.joined()] + rest.filter { flavours[$0] != nil || other.contains($0) }.sorted()
        }
        return [brand] + rest.sorted()
    }

    static func sameName(_ first: String, _ second: String) -> Bool {
        let lhs = identity(first, omitClaim: false)
        return !lhs.isEmpty && lhs == identity(second, omitClaim: false)
    }

    static func compatibleName(_ first: String, _ second: String) -> Bool {
        let lhs = identity(first, omitClaim: true)
        if !lhs.isEmpty && lhs == identity(second, omitClaim: true) { return true }
        let joined = identity(first, omitClaim: true, joinType: true)
        return !joined.isEmpty && joined == identity(second, omitClaim: true, joinType: true)
    }

    // Only one identified flavour can be changed this way. Do not send
    // arbitrary speech, the old nutrition, or an ambiguous compound flavour.
    static func variantName(_ name: String, replacingWith value: String) -> String? {
        let flavour = cleanName(value).lowercased()
            .replacingOccurrences(of: #"^(?:det er |den er |med )"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?"))
        guard let to = flavours[flavour] else { return nil }
        var words = cleanName(name).split(separator: " ").map(String.init)
        let matches = words.indices.dropFirst().filter { flavours[words[$0].lowercased()] != nil }
        guard matches.count == 1, let index = matches.first, flavours[words[index].lowercased()] != to else { return nil }
        words[index] = flavour.capitalized
        return words.joined(separator: " ")
    }

    /// A named wrapper and its loose contents, or a dish and one of its
    /// listed components, must not both contribute to the same total.
    static func distinctPhotoItems(foods: [String], products: [String]) -> Bool {
        let loose = foods.map { key(cleanName($0)) }, packaged = products.map { key(cleanName($0)) }
        let names = Set(loose + packaged)
        // Two separate packages can have the same name. The v2 decoder
        // requires a distinct id for each visible item.
        guard Set(loose).count == loose.count, Set(loose).isDisjoint(with: packaged) else { return false }
        return loose.allSatisfy { food in
            let parts = food.components(separatedBy: " med ")
            return (parts.count == 1 || names.isDisjoint(with: parts)) &&
                !packaged.contains(where: { $0.hasSuffix(" " + food) })
        }
    }

    fileprivate func agreesWithVisibleName(_ visible: String) -> Bool {
        Self.compatibleName(name, visible)
    }

    static func validName(_ name: String) -> Bool {
        (2...80).contains(name.count) && name.contains(where: \.isLetter) &&
            name.allSatisfy { $0.isLetter || $0.isNumber || " .,'’&+%()-·".contains($0) }
    }

    /// A strictly limited lookup alias may be presented for comparison. It
    /// never equates two local products or verifies the user's selection.
    fileprivate var compatibleSourceName: Bool {
        guard let sourceName, !Self.compatibleName(name, sourceName) else { return true }
        let front = Self.key(name), source = Self.key(sourceName)
        let drink = " multifrugtdrik", juice = " multifrugtjuice"
        return (front.hasSuffix(drink) && source.hasSuffix(juice) &&
            front.dropLast(drink.count) == source.dropLast(juice.count)) ||
            (front.hasSuffix(juice) && source.hasSuffix(drink) &&
            front.dropLast(juice.count) == source.dropLast(drink.count))
    }

    var basis: FoodBasis? {
        guard validPhotoEvidence else { return nil }
        if let referenceBasis { return referenceBasis }
        guard let carbsPer100, let unit else { return nil }
        return FoodBasis(carbs: carbsPer100, amount: 100, unit: unit)
    }

    /// The relay emits a canonical, single-column extract. Keep this check
    /// independent of the more permissive parser used on real OCR fragments.
    var hasSourceTable: Bool {
        guard panel == "absent", sourceMarket == "DK", let url = sourceURL, let unit, let sourceName,
              Self.compatibleName(name, sourceName), url.query == nil, url.fragment == nil,
              url.path.range(of: #"^/(?!(?:dk|da|da-dk)(?:/|$))[a-z]{2}(?:[-_][a-z]{2})?(?:/|$)"#,
                             options: [.regularExpression, .caseInsensitive]) == nil,
              let amount = Int(exactly: referenceBasis?.amount ?? 100),
              sourceColumn == "pr. \(amount) \(unit.rawValue)",
              let carbs = referenceBasis?.carbs ?? carbsPer100, let carbohydrateRow, carbohydrateRow.utf8.count <= 64,
              carbohydrateRow.range(of: #"^Kulhydrat [0-9]{1,4}(?:[.,][0-9]{1,2})? g$"#, options: .regularExpression) != nil
        else { return false }
        let value = carbohydrateRow.dropFirst("Kulhydrat ".count).dropLast(2)
        return Double(value.replacingOccurrences(of: ",", with: ".")) == carbs
    }

    private var validPhotoEvidence: Bool {
        guard let panel else {
            return serving == nil && checkNutrition == nil && estimatedCarbsPer100 == nil && consumedAmount == nil && referenceBasis == nil &&
                sourceMarket == nil && sourceColumn == nil && carbohydrateRow == nil && barcode == nil
        }
        if let barcode {
            guard barcode.allSatisfy(\.isNumber), FoodLabelReader.normalizedBarcode(barcode) != nil else { return false }
        }
        let measured = carbsPer100 != nil || referenceBasis != nil
        if let referenceBasis {
            guard carbsPer100 == nil, referenceBasis.unit == unit, unit != .portion,
                  (1...5000).contains(referenceBasis.amount), referenceBasis.amount.rounded() == referenceBasis.amount,
                  (0...min(500, referenceBasis.amount)).contains(referenceBasis.carbs),
                  (referenceBasis.carbs * 100).rounded() / 100 == referenceBasis.carbs else { return false }
        }
        if sourceMarket != nil || sourceColumn != nil || carbohydrateRow != nil ||
            (referenceBasis != nil && sourceURL != nil) {
            guard hasSourceTable else { return false }
        }
        if let consumedAmount {
            guard unit != nil, (1...5000).contains(consumedAmount), consumedAmount.rounded() == consumedAmount,
                  consumedAmount <= (amount ?? 5000) else { return false }
        }
        if let estimate = estimatedCarbsPer100 {
            guard panel == "absent", unit != nil, !measured, sourceURL == nil,
                  (0...100).contains(estimate), (estimate * 100).rounded() / 100 == estimate,
                  let lookupReason, [.noSource, .notSearched, .sourceRejected, .technical, .sizeMissing].contains(lookupReason)
            else { return false }
        }
        switch panel {
        case "readable": return measured && sourceURL == nil && lookupReason == nil
        case "unclear": return !measured && lookupReason == .unclear
        case "unknownVariant": return !measured && lookupReason == .unknownVariant
        case "absent":
            guard measured else { return lookupReason != nil }
            return sourceURL != nil && sourceKind != nil && compatibleSourceName
        default: return false
        }
    }

    var valid: Bool {
        let unnamedPanel = name.isEmpty && (carbsPer100 != nil || referenceBasis != nil) && sourceURL == nil
        guard validPhotoEvidence, unnamedPanel || Self.validName(name), unit != .portion,
              amount.map({ unit != nil && (1...5000).contains($0) && $0.rounded() == $0 }) ?? true,
              carbsPer100.map({ unit != nil && (0...100).contains($0) && ($0 * 100).rounded() / 100 == $0 }) ?? true else { return false }
        if let lookupToken {
            guard lookupReason == .technical, lookupToken.utf8.count == 64,
                  lookupToken.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return false }
        }
        guard let url = sourceURL else {
            return sourceKind == nil && sourceName == nil && (lookupReason == nil || basis == nil)
        }
        guard lookupReason == nil || lookupReason == .sizeMissing,
              sourceName.map(Self.validName) ?? true, basis != nil else { return false }
        guard let host = url.host, url.scheme == "https", host.contains("."),
              url.user == nil, url.password == nil, url.port == nil,
              host.last?.isLetter == true, url.absoluteString.utf8.count <= 2048,
              ![".local", ".localhost", ".internal", ".invalid", ".home", ".test", ".onion"].contains(where: host.hasSuffix),
              url.path.count > 1 else { return false }
        guard let sourceKind else { return sourceName == nil && lookupReason == nil }
        let hostName = host.lowercased()
        let domain = hostName.hasPrefix("www.") ? String(hostName.dropFirst(4)) : hostName
        switch sourceKind {
        case .retailer:
            return domain == "prej.dk" && url.path.range(of: #"^/produkt/[^/]+/?$"#, options: .regularExpression) != nil
        case .manufacturer:
            let brand = Self.key(name).split(separator: " ").first.map(String.init) ?? ""
            switch domain {
            case "arla.dk": return ["arla", "cheasy", "matilde", "cocio"].contains(brand)
            case "cocio.dk": return brand == "cocio"
            case "bodylab.dk": return brand == "bodylab"
            case "naturli-foods.dk": return brand == "naturli"
            case "rynkeby.dk": return brand == "rynkeby"
            default:
                // New producers can be admitted on the relay without an app
                // update. Require matching brand, market and complete table
                // evidence in addition to the HTTPS host.
                guard sourceMarket == "DK", let sourceName, Self.compatibleName(name, sourceName),
                      (2...24).contains(brand.count),
                      url.query == nil && url.fragment == nil else { return false }
                if brand.range(of: #"^[a-zæøå]+$"#, options: .regularExpression) != nil {
                    let owner = brand.replacingOccurrences(of: "æ", with: "ae")
                        .replacingOccurrences(of: "ø", with: "oe").replacingOccurrences(of: "å", with: "aa")
                    if owner.count <= 24, domain == owner + ".dk" { return true }
                }
                guard brand.utf8.allSatisfy({ (97...122).contains($0) }) else { return false }
                let danishMarket = url.path.hasPrefix("/dk/da/") || url.path.hasPrefix("/da-dk/")
                if (domain == brand + ".com" || domain == brand + ".eu") &&
                    danishMarket { return true }
                // A reviewed two-word producer domain must match the full
                // brand on both sides. International sites need a Danish URL.
                let words = Self.key(name).split(separator: " ")
                guard words.count >= 3, (2...24).contains(words[1].count),
                      words[1].utf8.allSatisfy({ (97...122).contains($0) }) else { return false }
                let owner = brand + "-" + words[1]
                return domain == owner + ".dk" || (danishMarket &&
                    (domain == owner + ".com" || domain == owner + ".eu"))
            }
        }
    }
}

/// A front can suggest a *question* about plain water. This is never a
/// declaration, a package size or evidence for the calculator.
enum WaterFront: Equatable, Sendable {
    case brand, unspecified, sparkling, mineral

    var needsConfirmation: Bool { self == .brand || self == .unspecified }

    static func identify(_ text: String) -> Self? {
        let name = text.lowercased().split { $0.isWhitespace || $0 == "," || $0 == "-" }.joined(separator: " ")
        // Royal Unibrew also sells Egekilde Juicy. A logo alone can't identify
        // the recipe. Require a whole description, never a substring match.
        if name == "egekilde" { return .brand }
        let branded = name.hasPrefix("egekilde ")
        let type = branded ? String(name.dropFirst("egekilde ".count)) : name
        if branded && ["med brus", "med mild brus"].contains(type) { return .sparkling }
        if branded && type == "uden brus" { return .mineral }
        if ["mineralvand", "naturligt mineralvand", "mineralvand uden brus"].contains(type) { return .mineral }
        return FoodReference.isSparklingWaterName(type) ? .sparkling : nil
    }
}

struct FoodLabelRead: Sendable {
    var barcode: String? = nil
    var basis: FoodBasis? = nil
    var evidence: String? = nil
    var ambiguous: Bool = false
    var packageAmount: Double? = nil
    var preventAutomaticSharing = false
    // Generic reason only. Never copy recognized private text into a prompt or log.
    var sharingBlock: String? = nil
    // Transient OCR suggestion. Only a user can confirm tare and edible quantity.
    var scaleGrams: Int? = nil
    // Product suggestions never imply a consumed quantity or a scanned barcode.
    var product: FoodPackageProduct? = nil
    var isDeclarationRetake = false
    var productConflict = false
    // Transient geometry only. The crop uses top-left coordinates after rotation.
    var hasProminentText = false
    var panelCrop: CGRect?
    // Local evidence only. Never infer a declaration/serving from the front,
    // retain the raw OCR rows, or put these hints in the relay request.
    struct PackMark: Hashable, Sendable {
        let amount: Double
        let unit: FoodBasis.Unit
    }
    var packMarks = Set<PackMark>()
    var variantMarks = Set<String>()
    var savedFrontName: String?
    var waterMark: WaterFront?
    var otherDrinkMark = false
    var detectedConflict: FoodPackageProduct.LookupReason?

    /// Only a size visibly read on this front can carry over to another photo.
    /// Never reuse a size supplied solely by a web result.
    var suggestedPack: PackMark? {
        guard !ambiguous, sharingBlock == nil, frontConflict == nil else { return nil }
        if packMarks.count == 1 { return packMarks.first }
        guard let product, product.valid, product.sourceURL == nil,
              let amount = product.amount, let unit = product.unit else { return nil }
        return PackMark(amount: amount, unit: unit)
    }

    var frontConflict: FoodPackageProduct.LookupReason? {
        if let detectedConflict { return detectedConflict }
        if let reason = product?.lookupReason,
           [.unknownVariant, .variantConflict, .sizeConflict, .unitConflict].contains(reason) { return reason }
        let units = Set(packMarks.map(\.unit) + [basis?.unit, product?.unit].compactMap { $0 })
        if units.count > 1 { return .unitConflict }
        let sizes = Set(packMarks.map(\.amount) + [packageAmount, product?.amount].compactMap { $0 })
        if sizes.count > 1 { return .sizeConflict }
        if let product {
            if !product.compatibleSourceName { return .variantConflict }
            if let barcode, let code = product.barcode,
               FoodLabelReader.normalizedBarcode(code) != FoodLabelReader.normalizedBarcode(barcode) { return .unclear }
            if !product.name.isEmpty {
                if let savedFrontName, !product.agreesWithVisibleName(savedFrontName) { return .variantConflict }
                if !FoodLabelReader.agrees(variantMarks, with: FoodLabelReader.variants(product.name)) { return .variantConflict }
            }
            if let basis, let other = product.basis, !other.isEquivalent(to: basis) { return .unclear }
        }
        return productConflict ? .unclear : nil
    }

    func conflict(with meal: PenFavoriteMeal) -> FoodPackageProduct.LookupReason? {
        if let frontConflict { return frontConflict }
        guard let food = meal.food, let part = food.parts.first else { return .unclear }
        if let barcode, let code = food.barcode, code != barcode { return .unclear }
        if let sourceCode = product?.barcode, let code = food.barcode,
           FoodLabelReader.normalizedBarcode(sourceCode) != code { return .unclear }
        if let unit = basis?.unit ?? product?.unit ?? packMarks.first?.unit, unit != part.basis.unit { return .unitConflict }
        if let size = packageAmount ?? product?.amount ?? packMarks.first?.amount,
           let amount = food.packageAmount, size != amount { return .sizeConflict }
        if let declaration = basis ?? product?.basis, !declaration.isEquivalent(to: part.basis) { return .unclear }
        let saved = FoodLabelReader.variants(meal.name + " " + part.name)
        if !FoodLabelReader.agrees(variantMarks, with: saved) { return .variantConflict }
        if let name = product?.name, !name.isEmpty, !FoodLabelReader.agrees(FoodLabelReader.variants(name), with: saved) {
            return .variantConflict
        }
        return nil
    }

    func contradicts(_ meal: PenFavoriteMeal) -> Bool {
        conflict(with: meal) != nil
    }

    /// A unique suggestion, never a scan result. Preserve the observed barcode
    /// (including nil), and require an explicit choice of product and portion.
    func savedFrontMatch(in meals: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        guard !isDeclarationRetake, sharingBlock == nil, !ambiguous, !productConflict,
              scaleGrams == nil, evidence == nil || basis != nil, frontConflict == nil,
              product?.valid != false, product?.lookupReason != .unclear,
              let name = product?.name ?? savedFrontName, FoodPackageProduct.validName(name),
              let brand = name.lowercased().split(whereSeparator: \.isWhitespace).first,
              name.split(whereSeparator: \.isWhitespace).count >= 2,
              brand.count >= 2, brand.contains(where: \.isLetter), brand != "vare" else { return nil }
        if let barcode, FoodLabelReader.normalizedBarcode(barcode) != barcode { return nil }
        let matches = meals.filter { meal in
            guard FoodPackageProduct.compatibleName(name, meal.name), let food = meal.food,
                  barcode == nil || food.barcode == nil || food.barcode == barcode else { return false }
            // Only a size actually seen on the package can disambiguate two
            // favorites with the same name. Don't pick one by its web result.
            if let pack = suggestedPack, let size = food.packageAmount, size != pack.amount { return false }
            return true
        }
        guard matches.count == 1, let meal = matches.first, meal.isValid,
              let food = meal.food, food.parts.count == 1, let part = food.parts.first,
              food.correctedGrams == nil, food.calculatedGrams == meal.grams,
              part.aiNutrition != true, part.basis.unit != .portion, part.basis.carbs <= part.basis.amount,
              !contradicts(meal) else { return nil }
        if let size = food.packageAmount {
            guard (1...100_000).contains(size) else { return nil }
        } else {
            // Without a known pack, a name alone is not enough. A new
            // matching producer table can recall an edited serving only.
            guard food.packageSource != nil, let product, product.sourceKind == .manufacturer,
                  product.hasSourceTable, product.amount == nil, suggestedPack == nil,
                  product.basis == part.basis,
                  part.name.isEmpty || FoodPackageProduct.compatibleName(part.name, meal.name) else { return nil }
        }
        if let code = food.barcode {
            guard FoodLabelReader.normalizedBarcode(code) == code,
                  meals.filter({ FoodLabelReader.normalizedBarcode($0.food?.barcode ?? "") == code }).count == 1
            else { return nil }
        }
        if let last = meal.lastScan {
            guard last.barcode == food.barcode, last.packageAmount == food.packageAmount, last.correctedGrams == nil,
                  last.calculatedGrams != nil, last.parts.count == 1, let recent = last.parts.first,
                  recent.name == part.name, recent.basis == part.basis, recent.aiNutrition != true else { return nil }
        }
        return meal
    }

    var isPackage: Bool {
        barcode != nil || basis != nil || evidence != nil || ambiguous || isDeclarationRetake ||
            product != nil || savedFrontName != nil
    }

    // A visible nutrient row can be split across Vision text boxes. Ambiguous
    // barcodes, unlike a split row, have no retained evidence.
    var uncertainPanel: Bool {
        ambiguous && evidence != nil && basis == nil && !productConflict
    }

    var panelToConfirm: FoodBasis? {
        guard uncertainPanel, frontConflict == nil, let product, product.sourceURL == nil else { return nil }
        return product.basis
    }

    /// Keep a directly read declaration intact. An uncertain label, an inconsistent
    /// size or a different unit needs a fresh check, never a silent substitution.
    func combining(_ suggestion: FoodPackageProduct?, declarationOnly: Bool = false) -> Self {
        guard let suggestion, suggestion.valid, sharingBlock == nil else { return self }
        var merged = self
        if ambiguous {
            if uncertainPanel, suggestion.sourceURL == nil, suggestion.basis != nil {
                merged.product = suggestion
            }
            return merged
        }
        if declarationOnly, suggestion.sourceURL != nil { return self }
        merged.product = suggestion
        merged.scaleGrams = nil
        if let basis {
            if let other = suggestion.basis, !other.isEquivalent(to: basis) { merged.productConflict = true }
            if let unit = suggestion.unit, unit != basis.unit { merged.productConflict = true }
            if let packageAmount, let size = suggestion.amount, size != packageAmount { merged.productConflict = true }
            if !merged.productConflict, suggestion.unit == basis.unit, suggestion.sourceURL == nil {
                merged.packageAmount = packageAmount ?? suggestion.amount
            }
        } else if evidence == nil {
            merged.basis = suggestion.basis
            merged.packageAmount = suggestion.amount
        }
        if let conflict = merged.frontConflict, conflict != .unknownVariant {
            merged.detectedConflict = conflict
            merged.productConflict = true
            merged.basis = nil
            merged.packageAmount = nil
            merged.ambiguous = true
        }
        return merged
    }
}

enum FoodLabelReader {
    /// If Vision cannot create its inference context, retry the entire group
    /// once on CPU. Never omit a barcode, face or document check to recover.
    static func performVision(_ requests: [VNRequest], on image: CGImage) throws {
        try Task.checkCancellation()
        do {
            try VNImageRequestHandler(cgImage: image).perform(requests)
        } catch let error as NSError {
            var retryOnCPU = error.domain == VNErrorDomain && error.code == VNErrorCode.internalError.rawValue
            #if targetEnvironment(simulator)
            // CoreML reports this as an OSStatus error in the simulator.
            retryOnCPU = retryOnCPU || (error.domain == NSOSStatusErrorDomain && error.code == -1)
            #endif
            guard retryOnCPU else { throw error }
            try Task.checkCancellation()
            for request in requests {
                if #available(iOS 17, *) {
                    let devices = try request.supportedComputeStageDevices[.main] ?? []
                    guard let cpu = devices.first(where: {
                        if case .cpu = $0 { return true }
                        return false
                    }) else { throw error }
                    request.setComputeDevice(cpu, for: .main)
                } else {
                    request.usesCPUOnly = true
                }
            }
            try VNImageRequestHandler(cgImage: image).perform(requests)
        }
        try Task.checkCancellation()
    }

    /// Decode the original orientation, limit the in-memory raster and keep Vision off the UI thread.
    static func read(_ data: Data, savedNames: [String] = []) async throws -> FoodLabelRead {
        let scan = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }

            let codes = VNDetectBarcodesRequest()
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = false
            let supported = (try? text.supportedRecognitionLanguages()) ?? []
            let preferred = ["da-DK", "en-US"].filter { supported.contains($0) }
            if !preferred.isEmpty { text.recognitionLanguages = preferred }
            try performVision([codes, text], on: image)
            guard let textRows = text.results, let observations = codes.results else {
                throw CocoaError(.fileReadUnknown)
            }
            let fragments = textRows.compactMap { row -> Fragment? in
                guard let best = row.topCandidates(1).first else { return nil }
                return Fragment(text: best.string, box: row.boundingBox, confidence: best.confidence)
            }
            guard fragments.count == textRows.count else { throw CocoaError(.fileReadUnknown) }
            // Only EAN codes identify products. Do not retain or decode other
            // payloads (for example the QR code on a personal ticket).
            var barcodes = [Fragment]()
            var others = [CGRect]()
            for observation in observations {
                if observation.symbology == .ean8 || observation.symbology == .ean13 {
                    barcodes.append(Fragment(text: observation.payloadStringValue ?? "", box: observation.boundingBox))
                } else {
                    others.append(observation.boundingBox)
                }
            }
            return analyze(fragments: fragments, barcodes: barcodes, otherCodes: others, savedNames: savedNames)
        }
        return try await withTaskCancellationHandler(operation: { try await scan.value }, onCancel: { scan.cancel() })
    }

    struct Fragment {
        let text: String
        let box: CGRect
        var confidence: Float = 1
    }

    /// Only use a product code or a nutrition panel when it is a subject of
    /// the photo. Never discard an individual column from a selected label.
    static func analyze(fragments: [Fragment], barcodes: [Fragment], otherCodes: [CGRect] = [],
                        savedNames: [String] = []) -> FoodLabelRead {
        let rows = lines(from: fragments)
        let center = CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64)
        func prominent(_ box: CGRect) -> Bool {
            return max(box.width, box.height) >= 0.3 ||
                (max(box.width, box.height) >= 0.12 && center.contains(CGPoint(x: box.midX, y: box.midY)))
        }
        let foreground = barcodes.filter { prominent($0.box) }
        let focusOnPanel = fragments.contains { fragment in
            !matches(nutrient, fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)).isEmpty &&
                (fragment.box.width >= 0.3 || (fragment.box.height >= 0.018 && fragment.box.intersects(center)))
        }
        var read = parse(lines: focusOnPanel ? rows : [], barcodes: foreground.map(\.text))
        // Once a label or product is in focus, check *all* codes for conflicts.
        // Never attach an old code to a second label with a different peripheral
        // or undecodable code, nor borrow a barcode from a background package.
        if (focusOnPanel || !foreground.isEmpty) && !barcodes.isEmpty &&
            (read.barcode == nil || barcodes.contains { normalizedBarcode($0.text) != read.barcode }) {
            read = FoodLabelRead(ambiguous: true)
        }
        if barcodes.isEmpty && otherCodes.isEmpty && read.evidence == nil && !read.ambiguous {
            read.scaleGrams = scaleReading(in: fragments)
        }
        if containsPrivateText(rows) {
            read.sharingBlock = "Teksten kan indeholde private oplysninger."
        } else if otherCodes.contains(where: prominent) {
            read.sharingBlock = "En kode på billedet kan indeholde private oplysninger."
        }
        if read.sharingBlock == nil, !read.ambiguous, read.scaleGrams == nil {
            // A central brand, variant or “ZERO” badge can be smaller than the
            // main product line. Do not lose it by filtering each word by size.
            let subject = fragments.filter { center.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
            if read.barcode != nil {
                read.packMarks = Set(rows.compactMap(packMark))
            } else if !focusOnPanel, subject.contains(where: { prominent($0.box) }) {
                // Sizes are often printed near the bottom edge. Keep only a
                // complete row, never digits reconstructed after filtering it.
                read.packMarks = Set(groupedRows(fragments).compactMap { row -> FoodLabelRead.PackMark? in
                    guard row.allSatisfy({ $0.confidence >= 0.5 && (center.minX...center.maxX).contains($0.box.midX) })
                    else { return nil }
                    let value = row.map(\.text).joined(separator: " ")
                    guard let pack = packMark(value) else { return nil }
                    // A plain gram claim on a protein drink is not net weight.
                    if pack.unit == .g, value.first?.isNumber == true, !value.contains("℮"),
                       rows.contains(where: { $0.localizedCaseInsensitiveContains("protein") }) { return nil }
                    return pack
                })
                let centerRows = lines(from: subject)
                // Vision can split or join this packaging phrase. It must still be
                // present in the exact full name, with the brand and variant intact.
                let hasFood = subject.contains { $0.confidence >= 0.8 && $0.text.lowercased() == "food" }
                if subject.allSatisfy({ row in
                    row.confidence >= 0.5 || (hasFood && row.confidence >= 0.3 &&
                        ["to go", "togo"].contains(row.text.lowercased()))
                }) {
                    if barcodes.isEmpty, otherCodes.isEmpty, !savedNames.isEmpty,
                       subject.contains(where: { $0.confidence >= 0.8 }) {
                        let name = centerRows.filter { packMark($0) == nil }.joined(separator: " ")
                        // Retain only the matching local name. A partial brand,
                        // a missing variant or additional text is not a match.
                        if FoodPackageProduct.validName(name), name.split(whereSeparator: \.isWhitespace).count >= 2 {
                            // Aliases and a saved copy can have the same identity.
                            // Defer ambiguity between actual records to savedFrontMatch.
                            read.savedFrontName = savedNames.first { FoodPackageProduct.compatibleName(name, $0) }
                        }
                    }
                }
            }
            if read.barcode != nil || !focusOnPanel {
                read.variantMarks = variants(fragments.filter { $0.confidence >= 0.5 }
                    .map(\.text).joined(separator: " "))
            }
            if !focusOnPanel, otherCodes.isEmpty {
                // Keep only a category, not raw OCR. Never change which images
                // may be shared or turn a water hint into a saved product match.
                let words = rows.joined(separator: " ").lowercased().split { !$0.isLetter }
                let variants: Set<Substring> = ["juicy", "juice", "tonic", "plus", "lemon", "lime", "citrus",
                    "hyldeblomst", "rabarber", "blodappelsin", "sukker", "soda", "saft", "elektrolytter"]
                read.otherDrinkMark = !variants.isDisjoint(with: words) || words.contains { $0.hasSuffix("juice") }
                if barcodes.isEmpty, !read.otherDrinkMark, read.variantMarks.isEmpty,
                   subject.contains(where: { prominent($0.box) && $0.confidence >= 0.8 }),
                   subject.allSatisfy({ $0.confidence >= 0.5 }) {
                    let front = lines(from: subject).filter { packMark($0) == nil }.joined(separator: " ")
                    read.waterMark = WaterFront.identify(front)
                    // A logo is often surrounded by origin text and packaging
                    // slogans. Only offer the question, never assume a variant.
                    if read.waterMark == nil, subject.contains(where: {
                        prominent($0.box) && $0.confidence >= 0.8 && WaterFront.identify($0.text) == .brand
                    }) {
                        read.waterMark = .brand
                    }
                }
            }
        }
        read.preventAutomaticSharing = read.sharingBlock != nil || read.isPackage
        read.hasProminentText = fragments.contains { prominent($0.box) }
        // Keep every column, the headings and package markings together. Never
        // crop ordinary plates (the full frame must match the depth measurement).
        if focusOnPanel, read.evidence != nil, read.sharingBlock == nil, otherCodes.isEmpty {
            let labels = (fragments + barcodes).map(\.box)
            let bounds = labels.reduce(CGRect.null) { $0.union($1) }
            let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            let padded = bounds.insetBy(dx: -0.10, dy: -0.10).intersection(frame)
            if frame.contains(bounds), padded.width * padded.height < 0.80 {
                read.panelCrop = CGRect(x: padded.minX, y: 1 - padded.maxY,
                                        width: padded.width, height: padded.height)
            }
        }
        return read
    }

    /// Begin from the camera data, never upscale the review thumbnail. Rendering
    /// to a fresh RGB buffer drops metadata, location, depth and extra frames.
    static func photoJPEG(_ data: Data, label: FoodLabelRead, allowLabels: Bool) -> Data? {
        guard label.sharingBlock == nil, allowLabels || !label.isPackage,
              let input = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let detailed = allowLabels && (label.isPackage || label.hasProminentText)
        let crop = allowLabels && label.evidence != nil ? label.panelCrop : nil
        let target = detailed ? 1600 : (allowLabels ? 1024 : 720)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: crop == nil ? target : 2400
        ]
        guard let full = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary) else { return nil }
        let image: CGImage
        if let crop {
            let box = crop.applying(.init(scaleX: CGFloat(full.width), y: CGFloat(full.height))).integral
            guard let clipped = full.cropping(to: box) else { return nil }
            image = clipped
        } else { image = full }
        for limit in [target, 960, 720] where limit <= target {
            guard !Task.isCancelled else { return nil }
            let ratio = min(1.0, Double(limit) / Double(max(image.width, image.height)))
            let w = max(1, Int((Double(image.width) * ratio).rounded()))
            let h = max(1, Int((Double(image.height) * ratio).rounded()))
            guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            canvas.interpolationQuality = .high
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = NSMutableData()
            guard let pixels = canvas.makeImage(),
                  let writer = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(writer, pixels, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { return nil }
            if bytes.length <= 750_000 { return bytes as Data }
        }
        return nil
    }

    // Read the full frame for privacy, even when the text is off to one side.
    // The number of recognized rows on a carton is not a privacy signal.
    static func containsPrivateText(_ rows: [String]) -> Bool {
        let privateTerms = #"\b(?:cpr|personnummer|sundhedskort|journalnummer|patient\w*|recept\w*|insulin\w*|blodsukker|mmol|prescription|diagnos\w*|fødselsdato|adresse|faktura\w*|kontonummer|iban|mitid|password|adgangskode|fortrolig\w*|confidential|xdrip\w*|bolusberegner|sundhedsdata|skærmbillede|screenshot)\b"#
        let identifiers = #"(?:\b\d{6}[\s–-]?\d{4}\b|\b(?:\d[ -]?){15,18}\d\b|[\w.+-]+\s*@\s*[\w-]+\.\w+)"#
        return rows.contains { !matches(privateTerms, $0).isEmpty || !matches(identifiers, $0).isEmpty }
    }

    /// Only an unambiguous integer display in grams, with independent scale
    /// markings. A capacity/resolution inscription never supplies the reading.
    /// Keep separate unit glyphs close to the digit box. Never infer the unit.
    static func scaleReading(in fragments: [Fragment]) -> Int? {
        guard (2...18).contains(fragments.count) else { return nil }
        let package = #"\b(?:netto\w*|indhold|net|portion\w*|serving|pr|per|kcal|kj|protein\w*|fedt|sukker\w*|kulhydrat\w*|carbohydrate\w*|næring\w*|nutrition\w*|ingredien\w*)\b|[℮%]"#
        let marker = #"\b(?:tare|tara|tarer|køkkenvægt|kitchen scale)\b"#
        let imperial = #"(?:max\.?\s*)?\d+\s*lbs?\s*[x×/]\s*\d+(?:[.,]\d+)?\s*oz"#
        let capacity = #"^max\.?\s*:?\s*[1-9]\d?\s*kg\s*[x×/]\s*\d+(?:[.,]\d+)?\s*g"# +
            #"(?:\s*[|/]?\s*"# + imperial + #")?$"#
        var scale = false
        var display: Fragment?
        var unit: Fragment?
        var inlineGram = false
        for fragment in fragments {
            let value = fragment.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard matches(package, value).isEmpty else { return nil }
            if !matches(capacity, value).isEmpty {
                scale = scale || fragment.confidence >= 0.6
                continue
            }
            if !matches("^" + imperial + "$", value).isEmpty { continue }
            if !matches(marker, value).isEmpty, fragment.confidence >= 0.6 { scale = true }
            if value == "g" {
                guard unit == nil, fragment.confidence >= 0.6 else { return nil }
                unit = fragment
            } else if value.contains(where: \.isNumber) {
                guard display == nil, fragment.confidence >= 0.7, fragment.box.height >= 0.018,
                      !matches(#"^[1-9][0-9]{0,3}\s*g?$"#, value).isEmpty else { return nil }
                display = fragment
                inlineGram = value.hasSuffix("g")
            } else if !matches(#"^[+−–—.,-]$|\b(?:ml|kg|lb|lbs|oz|fl)\b"#, value).isEmpty {
                return nil
            }
        }
        guard scale, let display, let grams = Int(display.text.filter(\.isNumber)), grams <= 1000 else { return nil }
        if inlineGram { return unit == nil ? grams : nil }
        guard let unit, unit.box.midX >= display.box.midX,
              unit.box.minX - display.box.maxX <= display.box.height,
              abs(unit.box.midY - display.box.midY) <= display.box.height else { return nil }
        return grams
    }

    /// Vision often returns the label, per-100 and serving values in three different boxes.
    /// Never borrow a value from the next row, which is often "heraf sukkerarter".
    static func lines(from fragments: [Fragment]) -> [String] {
        groupedRows(fragments).map { $0.map(\.text).joined(separator: " ") }
    }

    private static func groupedRows(_ fragments: [Fragment]) -> [[Fragment]] {
        var rows = [[Fragment]]()
        for fragment in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
               abs(fragment.box.midY - first.box.midY) <= 0.45 * min(first.box.height, fragment.box.height) {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// UPC-A appears as EAN-13 with a leading zero in Vision. Retain all other leading zeroes.
    static func normalizedBarcode(_ value: String) -> String? {
        let digits = value.filter { !$0.isWhitespace }
        guard [8, 12, 13, 14].contains(digits.utf8.count), digits.utf8.allSatisfy({ (48...57).contains($0) }),
              digits.contains(where: { $0 != "0" }) else { return nil }
        var sum = 0
        for (index, digit) in digits.utf8.reversed().enumerated() {
            sum += Int(digit - 48) * (index.isMultiple(of: 2) ? 1 : 3)
        }
        guard sum.isMultiple(of: 10) else { return nil }
        return digits.count == 12 ? "0" + digits : digits
    }

    private static let nutrient = #"^(?:kulhydrat(?:er)?|carbohydrates?)\b"#
    private static let header = #"(?:\b(?:pr\.?|per)\s*|/\s*)([1-9]\d{0,3}\s*(?:ml|g)\b|(?:1\s*)?(?:portion|serving)\b(?:\s*\(\s*\d+(?:[.,]\d+)?\s*(?:ml|g)\s*\))?)"#
    private static let number = #"([0-9]{1,4}(?:[,.][0-9]{1,2})?)"#

    fileprivate static func variants(_ text: String) -> Set<String> {
        let tokens = text.lowercased().split { !$0.isLetter }.joined(separator: " ")
        let words = FoodPackageProduct.normalizedClaims(tokens).split(separator: " ").map { word in
            FoodPackageProduct.flavours[String(word)] ?? String(word)
        }
        let variants = Set(["light", "zero", "sukkerfri", "original", "classic", "regular", "orange", "appelsin",
                            "multifrugt", "max", "noaddedsugar"]).union(FoodPackageProduct.flavours.values)
        var result = variants.intersection(words)
        let joined = words.joined()
        for marker in ["multifrugt", "sukkerfri", "æble", "appelsin", "chokolade", "jordbær", "vanilje"] where joined.contains(marker) {
            result.insert(marker)
        }
        return result
    }

    fileprivate static func agrees(_ observed: Set<String>, with expected: Set<String>) -> Bool {
        // Missing “no added sugar” is common in abbreviated names. It is
        // not interchangeable with zero sugar or an explicit regular variant.
        if observed.contains("noaddedsugar") && !expected.contains("noaddedsugar") &&
            !expected.isDisjoint(with: ["sukkerfri", "zero", "regular", "light"]) { return false }
        return observed.subtracting(["noaddedsugar"]).isSubset(of: expected)
    }

    private static func packMark(_ row: String) -> FoodLabelRead.PackMark? {
        let pattern = #"^\s*(?:(?:netto(?:indhold|vægt)?|indhold|net weight|net volume)\s*:?\s*)?"#
            + number + #"\s*(ml|cl|l|g|kg)\s*℮?\s*$"#
        guard let match = matches(pattern, row).first, let amount = decimal(match[1]) else { return nil }
        let unit = match[2].lowercased()
        let factor = ["l", "kg"].contains(unit) ? 1000.0 : (unit == "cl" ? 10.0 : 1.0)
        let size = amount * factor
        guard (1...5000).contains(size), abs(size - size.rounded()) < 0.00001 else { return nil }
        return .init(amount: size.rounded(), unit: unit.hasSuffix("g") ? .g : .ml)
    }

    /// Only accept complete, ordered rows. When a measured serving column
    /// agrees with a rounded per-100 display, keep the direct serving number.
    static func parse(lines: [String], barcodes: [String] = []) -> FoodLabelRead {
        let unique = Set(barcodes.compactMap(normalizedBarcode))
        guard unique.count <= 1 else { return FoodLabelRead(ambiguous: true) }
        var read = FoodLabelRead(barcode: unique.first)
        let lines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rows = lines.indices.filter { !matches(nutrient, lines[$0]).isEmpty }
        guard let index = rows.first else { return read }
        read.ambiguous = true
        let row = lines[index]
        read.evidence = row
        guard rows.count == 1 else { return read }

        let nearby = lines[max(0, index - 12)...index]
        let headings = nearby.dropLast().filter { !matches(header, $0).isEmpty }
        // A slash between two gram values is a column separator when
        // the column headings are already on a separate line.
        let candidates = headings.isEmpty && !matches(header, row).isEmpty ? [row] : headings
        // A second column can be recognized on a separate line.
        for line in nearby where matches(header, line).isEmpty {
            guard matches(#"\b(?:pr\.?|per)\s*\d"#, line).isEmpty else { return read }
        }
        guard candidates.count == 1, let heading = candidates.first else { return read }
        read.evidence = heading == row ? row : heading + "\n" + row
        if heading != row {
            // A second, unsupported heading (e.g. "pr. 30 g") can otherwise leave one
            // surviving OCR value attached to the wrong column.
            let rest = heading.lowercased().replacingOccurrences(of: header, with: "", options: .regularExpression)
            guard !rest.contains(where: \.isNumber),
                  matches(#"\b(?:pr|per|portion|serving)\b"#, rest).isEmpty else { return read }
        }
        let bases = matches(header, heading).map { group -> (unit: FoodBasis.Unit, amount: Double) in
            let basis = group[1].lowercased()
            let amount = Double(basis.prefix(while: \.isNumber)) ?? 1
            if basis.hasSuffix("ml") { return (.ml, amount) }
            if basis.hasSuffix("g") { return (.g, amount) }
            return (.portion, 1)
        }
        // A serving column may be given as e.g. 330 ml. It is not
        // evidence of the bottle's size, and never changes the unit.
        guard bases.allSatisfy({ $0.amount <= 5000 }),
              bases.count == 1 || (bases.count == 2 &&
                  (bases.filter({ $0.unit == .portion }).count == 1 ||
                   bases.filter({ $0.amount == 100 }).count == 1))
        else { return read }

        var values = row.lowercased().replacingOccurrences(of: nutrient, with: "", options: .regularExpression)
        if heading == row {
            values = values.replacingOccurrences(of: header, with: "", options: .regularExpression)
        }
        let pattern = number + #"\s*g\b"#
        let grams = matches(pattern, values)
        let remainder = values.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        let allowed = bases.count == 2 ? ":|/" : ":|"
        guard grams.count == bases.count, remainder.allSatisfy({ $0.isWhitespace || allowed.contains($0) })
        else { return read }
        var columns: [FoodBasis] = []
        for (index, base) in bases.enumerated() {
            guard let carbs = decimal(grams[index][1]), carbs <= (base.unit == .portion ? 500 : min(500, base.amount))
            else { return read }
            columns.append(.init(carbs: carbs, amount: base.amount, unit: base.unit))
        }
        let net = #"^(?:netto(?:indhold|vægt)?|indhold|net weight|net volume)\s*:?\s*"# + number + #"\s*(ml|cl|l|g|kg)\s*℮?$"#
        let packages = lines.filter { !matches(net, $0).isEmpty }
        let pack = packages.count == 1 ? packMark(packages[0]) : nil
        var selected = columns.first(where: { $0.unit != .portion }) ?? columns[0]
        if columns.count == 2, !columns.contains(where: { $0.unit == .portion }),
           let per100 = columns.firstIndex(where: { $0.amount == 100 }) {
            let serving = columns[1 - per100]
            if serving.unit == columns[per100].unit {
                let display = grams[per100][1].replacingOccurrences(of: ",", with: ".")
                let scale = display.contains(".") ? (display.split(separator: ".").last?.count == 1 ? 10.0 : 100.0) : 1.0
                guard let density = serving.grams(for: 100), (density == 0) == (columns[per100].carbs == 0),
                      (density * scale).rounded() / scale == columns[per100].carbs else { return read }
                selected = serving
            } else {
                // A distinct mass column is never a substitute for volume.
                // Use a mixed table only with an explicit, identical net mark.
                guard let pack, let exact = columns.first(where: { $0.unit == pack.unit && $0.amount == pack.amount })
                else { return read }
                selected = exact
            }
        }
        read.basis = selected
        read.ambiguous = false
        if let pack, pack.unit == selected.unit { read.packageAmount = pack.amount }
        return read
    }

    private static func decimal(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let string = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map { match in
            (0..<match.numberOfRanges).map { string.substring(with: match.range(at: $0)) }
        }
    }
}
