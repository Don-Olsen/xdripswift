import Foundation

/// A declaration and a quantity always share a unit. Never infer density or piece weight.
struct FoodBasis: Codable, Hashable, Sendable {
    enum Unit: String, Codable, CaseIterable, Sendable { case g, ml, portion }
    var carbs: Double
    var amount: Double
    var unit: Unit

    /// Compare like units at their actual reference amounts. A bottle is
    /// not interchangeable with 100 ml at a rounded, reconstructed density.
    func isEquivalent(to other: Self) -> Bool {
        guard unit == other.unit, grams(for: 1) != nil, other.grams(for: 1) != nil else { return false }
        let left = carbs * other.amount, right = other.carbs * amount
        return left == right || abs(left - right) <= max(left.ulp, right.ulp) * 2
    }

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
    /// Only for a structured photo. A package size describes the container;
    /// Part.quantity is the portion submitted for review. No raw OCR or URL.
    struct PhotoItem: Codable, Hashable, Sendable {
        var id: UUID
        var productSource: PackageSource?
        var productSize: Double?
        var frida: Bool
        var sourceKind: FoodPackageProduct.SourceKind? = nil
        var sharedPackage: Bool? = nil
    }

    struct Part: Codable, Hashable, Sendable {
        var name: String
        var basis: FoodBasis
        var quantity: Double {
            didSet { if quantity != oldValue { source = .edited } }
        }
        // Optional for meals, favorites and diary records saved before provenance was recorded.
        var source: FoodLine.Source? = nil
        // Nutrition and serving weight have independent provenance.
        var aiNutrition: Bool? = nil
        var photoItem: PhotoItem? = nil

        /// Preserve older manual favorites without provenance. An estimate
        /// can be reopened, but never becomes the user's portion by repetition.
        var canSuggestQuantity: Bool { aiNutrition != true && source?.isEstimate != true }
    }
    var barcode: String?
    var packageAmount: Double?
    var parts: [Part]
    var correctedGrams: Double?
    // Explicit re-identifications made in the photographed draft, saved only
    // by the existing successful meal log. Older favorites decode without it.
    var photoCorrections: [String: Int]? = nil
    // Recorded per package. A cached URL or raw OCR text is not needed to
    // distinguish the origin of a declaration after reopening a draft.
    enum PackageSource: String, Codable, Sendable {
        case panel, product, manual, saved, estimate

        var title: String {
            switch self {
            case .panel: return "Aflæst på etiketten"
            case .product: return "Fundet ved vareopslag"
            case .manual: return "Egen deklaration"
            case .saved: return "Fra Min mad"
            case .estimate: return "AI-skøn af kulhydrat"
            }
        }
    }
    var packageSource: PackageSource? = nil
    var sourceKind: FoodPackageProduct.SourceKind? = nil
    // Keep serving intent even when the next scan only contains a barcode.
    // Unknown on older favorites. The net amount remains independent.
    var sharedPackage: Bool? = nil

    /// Saving an estimate does not turn it into a measurement. Reuse the
    /// stored origins so older favorites and diary entries behave alike.
    var estimateLabel: String? {
        if packageSource == .estimate || parts.contains(where: {
            $0.aiNutrition == true || $0.photoItem?.productSource == .estimate
        }) { return PackageSource.estimate.title }
        if parts.contains(where: { $0.source == .vision }) { return "AI-skøn af mængden" }
        return parts.contains(where: { $0.source?.isEstimate == true }) ? "Skønnet mængde" : nil
    }

    // Round exactly once after summing all uncorrected contributions.
    static func roundedGrams(_ total: Double) -> Double {
        (total * 100).rounded() / 100
    }

    var unroundedGrams: Double? {
        guard (1...24).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let g = part.basis.grams(for: part.quantity) else { return nil }
            total += g
        }
        guard total <= 500 else { return nil }
        return total
    }

    var calculatedGrams: Double? {
        guard let total = unroundedGrams else { return nil }
        let rounded = Self.roundedGrams(total)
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

/// Transient comparison for one intact apple. The camera estimates exterior
/// volume, whereas the food reference describes a portion with the core removed.
struct WholeAppleEstimate: Hashable {
    let wholeGrams: Double
    let edibleGrams: Double

    init?(item: FoodPlateItem, moundML: Double?, wholeFruitML: Double?) {
        guard item.count == 1, item.isolatedOnFlatSurface, !item.needsIdentityChoice,
              let moundML, (15...1500).contains(moundML),
              let wholeFruitML, (15...moundML).contains(wholeFruitML) else { return nil }
        // The same Frida record is used for wedges. A generic record ID alone
        // cannot establish that the camera saw an intact apple.
        let label = item.name.lowercased().split { $0.isWhitespace || $0 == "," }.joined(separator: " ")
        guard ["æble", "æble råt", "råt æble", "helt æble", "et æble"].contains(label) else { return nil }
        // Hydrostatic measurements of whole apples: doi:10.1007/s10341-016-0316-4.
        // DTU, Næringsstofindhold i frugter, appendix C1: about 10% core/stem loss.
        let whole = wholeFruitML * 0.83
        guard (10...1000).contains(whole) else { return nil }
        wholeGrams = (whole / 5).rounded() * 5
        edibleGrams = (whole * 0.90 / 5).rounded() * 5
    }
}

/// User-selected examples, never image measurements. The nutrient basis remains Frida.
/// DTU Fødevareinstituttet, Mål, vægt og portionsstørrelser på fødevarer,
/// PDF pages 16, 47 and 49 (g per piece, not per photographed serving).
/// https://backend.orbit.dtu.dk/ws/portalfiles/portal/54035130/maal_vaegt_portionsstoerrelser_marts_13.pdf
struct FoodPieceGuide {
    let title: String
    let weights: [Int]
    var generalCookie = false
    private static let variants = [174: "Finskbrød", 320: "Vaniljekrans", 1573: "Dansk småkage",
                                   1575: "Havreflage", 1576: "Brunkage", 1579: "Småkage med lavt sukkerindhold",
                                   1580: "Kokossmåkage"]

    static func guide(for id: Int) -> Self? {
        switch id {
        case 1173: return Self(title: "Småkage", weights: [3, 9, 15])
        case 1574: return Self(title: "Cookie", weights: [10, 20, 65])
        case 1577: return Self(title: "Pebernød", weights: [2])
        case 967: return Self(title: "Mariekiks", weights: [4])
        case 1115: return Self(title: "Digestivekiks", weights: [15])
        case 1122: return Self(title: "Ostekiks", weights: [10])
        case 1748: return Self(title: "Riskiks", weights: [3, 7, 10])
        case 330: return Self(title: "Flødebolle", weights: [10, 20, 45])
        // DTU lists no individual weight for these variants. Explicitly label the
        // generic comparison and keep the selected variant's own nutrient basis.
        default:
            guard let title = variants[id] else { return nil }
            return Self(title: title, weights: [3, 9, 15], generalCookie: true)
        }
    }

    func label(for grams: Int) -> String {
        guard weights.count == 3, let index = weights.firstIndex(of: grams) else { return "1 stk." }
        return ["Lille", "Mellem", "Stor"][index]
    }
}

struct FoodWeighing: Codable, Hashable {
    let foodID: Int
    let count: Int?
    let grams: Double
    let estimate: Double?

    struct Summary: Hashable {
        let typical: Double?
        let meanError: Double?
        let comparisons: Int
    }

    static func summary(_ samples: [Self], id: Int, count: Int?) -> Summary? {
        let same = samples.filter { $0.foodID == id && $0.count == count && (1...1000).contains($0.grams) }
        guard same.count >= 2 else { return nil }
        let sorted = same.map(\.grams).sorted()
        let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        let errors = same.compactMap { sample -> Double? in
            guard let estimate = sample.estimate, (1...1000).contains(estimate) else { return nil }
            return abs(estimate - sample.grams)
        }
        // Widely varying servings are useful for evaluation, not for autofill.
        let stable = same.allSatisfy { abs($0.grams - median) <= median * 0.25 }
        return Summary(typical: stable ? median : nil,
                       meanError: errors.count >= 2 ? errors.reduce(0, +) / Double(errors.count) : nil,
                       comparisons: errors.count)
    }
}

/// Keep incomplete text as-is until the user has checked the whole draft.
struct FoodLine: Identifiable, Hashable {
    private(set) var id = UUID()
    private(set) var photoItem: FoodPortion.PhotoItem?
    // Transient only. A durable meal stores the origin, not the web address.
    private(set) var mealSourceURL: URL?
    // Private to this draft. No server token or URL goes into the diary.
    private(set) var productEvidence: FoodPackageProduct?
    fileprivate(set) var revisedProduct = false

    fileprivate mutating func keepPackage(_ origin: FoodPortion.PackageSource?, size: Double?,
                                         kind: FoodPackageProduct.SourceKind?, shared: Bool,
                                         evidence: FoodPackageProduct? = nil) {
        if evidence?.checkNutrition == true { productEvidence = evidence }
        guard photoItem == nil, let origin else { return }
        photoItem = .init(id: id, productSource: origin, productSize: size, frida: false,
                          sourceKind: kind, sharedPackage: shared ? true : nil)
    }
    private(set) var needsVariant = false
    var isProduct: Bool { photoItem?.productSource != nil }
    var productSize: Double? { photoItem?.productSize }
    var servingOnly: Bool {
        photoItem?.sharedPackage == true || productEvidence?.usesServing(size: productSize) == true ||
            FoodPackageProduct.isBulk(productSize, unit: unit)
    }
    var isMealEstimate: Bool { aiNutrition == true || isEstimatedPortion }
    var mealSourceTitle: String {
        if needsVariant { return "Tjek varianten" }
        if aiProposal?.carbs == 0 { return "AI-skøn · Afventer bekræftelse" }
        guard declaration != nil else { return "Mangler kulhydrat" }
        let verifiedSource = photoItem?.sourceKind == .manufacturer && photoItem?.productSource == .product
            ? "Fra producenten" : photoItem?.productSource?.title
        let basis = aiNutrition == true ? FoodPortion.PackageSource.estimate.title :
            (verifiedSource ?? (matchesReference ? "DTU Frida" : "Egen deklaration"))
        if isProduct, let productSize, let amount = Self.number(quantity),
           (portionSource ?? savedSource) == .standard {
            if productSize == amount { return basis + " · hele pakken foreslået" }
            if productSize / 2 == amount { return basis + " · halv pakke" }
        }
        if isEstimatedPortion, let origin = portionSource ?? savedSource {
            if aiNutrition == true, origin == .vision { return "AI-skøn af mængde og kulhydrat" }
            return basis + " · " + origin.rawValue
        }
        return basis
    }
    var name = ""
    var quantity = "" {
        didSet {
            if oldValue != quantity { savedSource = .edited }
            portionSource = nil
            pieceSelection = nil
            selectedServing = nil
            confirmedWeight = false
        }
    }
    var carbs = ""
    var per = "1" {
        didSet {
            if isProduct, Self.number(oldValue) != Self.number(per), aiNutrition != true {
                photoItem?.productSource = .manual
                photoItem?.sourceKind = nil
                productEvidence = nil
                mealSourceURL = nil
            }
        }
    }
    var unit = FoodBasis.Unit.portion
    var savedBasis = false
    private(set) var aiNutrition: Bool?
    private(set) var proposedCarbsPer100g: Double?
    // Historical weights retain their origin but never count as a new weighing.
    private(set) var savedSource: Source?
    enum Source: String, Codable, Sendable {
        case weighed = "Vejet"
        case edited = "Rettet"
        case depth = "LiDAR-skøn"
        case photo = "Fotoskøn"
        case vision = "AI-skøn"
        case usual = "Din typiske portion"
        case previous = "Din seneste portion"
        case standard = "Standardportion"
        case piece = "Stykvægt fra DTU"

        var isEstimate: Bool {
            switch self {
            case .weighed, .edited: return false
            case .photo, .vision, .depth, .usual, .previous, .standard, .piece: return true
            }
        }
    }
    /// Origin of the currently selected weight. Typing a weight replaces its origin,
    /// while the original full-portion proposal stays available for the fraction buttons.
    private(set) var portionSource: Source?
    /// An inherited photo estimate remains approximate without becoming a new observation.
    var isEstimatedPortion: Bool {
        (portionSource ?? savedSource)?.isEstimate == true
    }
    private(set) var confirmedWeight = false
    private(set) var scaleGrams: Int?
    private(set) var visibleCount: Int?
    private(set) var weightConflict = false
    private(set) var alternateAIGrams: Double?
    private(set) var selectedServing: String?
    private(set) var possibleExtra = false
    private(set) var history: FoodWeighing.Summary?
    private var measuredReferenceID: Int?
    private var initialEstimate: Double?

    var canConfirmWeight: Bool {
        guard unit == .g, portionSource == nil, !confirmedWeight, let part,
              (1...1000).contains(part.quantity), let measuredReferenceID,
              let ref = FoodReference.lookup(name), ref.foodID == measuredReferenceID else { return false }
        return part.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g)
    }

    mutating func confirmTypedWeight() {
        if canConfirmWeight { confirmedWeight = true }
    }

    mutating func confirmScaleWeight() {
        guard let scaleGrams, unit == .g, savedBasis, (1...1000).contains(scaleGrams),
              declaration?.grams(for: Double(scaleGrams)) != nil else { return }
        quantity = String(scaleGrams)
        confirmedWeight = true
    }

    var weighing: FoodWeighing? {
        guard confirmedWeight, !isPartialFruit, let measuredReferenceID, let part,
              (1...1000).contains(part.quantity), let ref = FoodReference.lookup(name),
              ref.foodID == measuredReferenceID,
              part.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g) else { return nil }
        return FoodWeighing(foodID: measuredReferenceID, count: visibleCount,
                            grams: part.quantity, estimate: initialEstimate)
    }

    /// Keep a proposed mass distinct from nutrition, piece count and user edits.
    /// Numeric guesses stay in the review. Unresolved conflicts have no total.
    fileprivate mutating func preparePhoto(_ item: FoodPlateItem, scale: Int?, samples: [FoodWeighing]) {
        guard !item.needsIdentityChoice, usesReference, let ref = FoodReference.lookup(name),
              unit == .g, let declaration, ref.foodID == FoodReference.lookup(item.name)?.foodID,
              declaration == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g) else { return }
        measuredReferenceID = ref.foodID
        visibleCount = isPartialFruit ? nil : (item.imagePortion?.count ?? item.count)
        if !isPartialFruit {
            history = FoodWeighing.summary(samples, id: ref.foodID, count: visibleCount)
        }
        let local = (source == .depth || source == .photo) ? fullGrams : nil
        if let vision = item.imagePortion {
            let weight = vision.grams.flatMap { (1...1000).contains($0) ? Double($0) : nil }
            weightConflict = item.portionDisagreement
            if vision.disagrees(with: local) {
                weightConflict = true
                if source == .depth { alternateAIGrams = weight }
            }
            if let weight, source != .depth {
                source = .vision
                fullGrams = weight
            }
            if let weight = fullGrams, source == .vision || source == .depth || source == .photo {
                if let guide = pieceGuide, let count = visibleCount,
                   let low = guide.weights.min(), let high = guide.weights.max() {
                    let single = weight / Double(count)
                    if single < Double(low) * 0.5 || single > Double(high) * 1.75 { weightConflict = true }
                }
                if isPartialFruit || weightConflict || declaration.grams(for: weight) == nil {
                    quantity = ""
                } else {
                    chooseFraction(1)
                }
            }
        }
        // Check the selected estimate, which can come from depth even if
        // vision supplied no grams. Only compare stable, explicitly weighed
        // portions with the same known count. A current scale takes priority.
        let validScale = scale.flatMap { value in
            (1...1000).contains(value) && declaration.grams(for: Double(value)) != nil ? value : nil
        }
        if source == .vision || source == .depth, validScale == nil, !item.isSharedStock,
           let visibleCount, visibleCount > 0, let typical = history?.typical,
           let fullGrams, let grams = Int(exactly: fullGrams),
           FoodPlateItem.ImagePortion(grams: grams, count: visibleCount).disagrees(with: typical) {
            weightConflict = true
            quantity = ""
        }
        // Citrus shortcuts are for peeled fruit. A single fruit must not
        // stand in for several. Keep the existing whole-serving defaults
        // for other local-only rows, e.g. a portion of sliced vegetables.
        possibleExtra = item.possibleExtra
        if possibleExtra { quantity = "" }
        let needsTotal = (visibleCount ?? 0) > 1 && (item.imagePortion != nil || ref.usesPeeledCitrusWeight)
            || (item.imagePortion != nil && visibleCount != nil && ref.breadComparison(1) != nil)
        if source != .vision, source != .depth, source != .photo,
           possibleExtra || weightConflict || needsTotal {
            quantity = ""
            source = nil
            fullGrams = nil
        }
        // For one identified intact fruit, replace the generic starter only.
        // Never scale a photo estimate by count or label a standard as measured.
        if source == .standard, !isPartialFruit, !weightConflict, visibleCount == 1,
           let edible = Self.mediumCitrusGrams(ref.foodID) {
            fullGrams = edible
            chooseFraction(1)
        }
        if source == .vision || source == .photo || source == .depth { initialEstimate = fullGrams }
        if let scale = validScale {
            scaleGrams = scale
            quantity = ""
        }
    }

    mutating func useTypicalPortion() {
        guard let grams = history?.typical, unit == .g, declaration?.grams(for: grams) != nil else { return }
        quantity = PenDoseDisplayFormatter.profileInput(grams)
        portionSource = .usual
    }

    mutating func chooseAIWeight() {
        guard let grams = alternateAIGrams, weightConflict, unit == .g,
              declaration?.grams(for: grams) != nil else { return }
        quantity = PenDoseDisplayFormatter.profileInput(grams)
        portionSource = .vision
    }
    struct PieceSelection: Hashable {
        let grams: Int
        let count: Int
    }
    private(set) var pieceSelection: PieceSelection?

    // Keep the full Frida key for matching, attribution and saved ingredients.
    var servingName: String { pieceGuide?.title ?? name }

    var pieceGuide: FoodPieceGuide? {
        guard usesReference, !isPartialFruit, unit == .g, Self.number(per) == 100,
              let reference = FoodReference.lookup(name),
              Self.number(carbs) == reference.carbsPer100g else { return nil }
        return FoodPieceGuide.guide(for: reference.foodID)
    }

    // Both size and number come from an explicit tap. A photo estimate or a
    // remembered portion is already a total and must never be multiplied.
    mutating func choosePieces(grams: Int, count: Int) {
        guard (1...99).contains(count), pieceGuide?.weights.contains(grams) == true,
              declaration?.grams(for: Double(grams * count)) != nil else { return }
        quantity = String(grams * count)
        pieceSelection = .init(grams: grams, count: count)
        portionSource = .piece
    }
    // Only the reviewed food and quantity may enter the existing library after Log.
    var proposal: (source: Source, fullGrams: Double)? {
        guard let source, let fullGrams, unit == .g else { return nil }
        return (source, fullGrams)
    }
    var highlightsPortionComparison: Bool {
        guard portionSource == .photo, pieceLabel != nil, let fullGrams, let comparison,
              Self.number(quantity) == fullGrams else { return false }
        return fullGrams > comparison * 1.75 || fullGrams < comparison * 0.5
    }
    private var source: Source?
    private var fullGrams: Double?
    private(set) var comparison: Double?
    private(set) var comparisonIsPrior = false
    private(set) var pieceLabel: String?
    private(set) var usesReference = false
    fileprivate(set) var wholeAppleEstimate: WholeAppleEstimate?
    fileprivate(set) var visualChoices = [FoodReference]()
    fileprivate(set) var thumbnail: Data?
    fileprivate(set) var photoLabel: String?
    fileprivate var chosenFoodID: Int?
    fileprivate var addedByHand = false

    init(reference: FoodReference, prior: FoodPortion.Part? = nil, volumeML: Double? = nil,
         estimatedGrams: Double? = nil, count: Int? = nil, savedAlternative: Double? = nil) {
        var weight: Double? = FoodReferenceCatalog.isCatalogOnly(reference) ? nil : reference.standardGrams
        var origin = Source.standard
        // A matching recipe keeps its identity independently of whether its
        // old mass is eligible. A repeated manual selection is still only a
        // choice here, and a past model guess is never a new weight.
        if let prior, prior.canSuggestQuantity || prior.source == .previous,
           prior.basis.unit == .g, prior.basis.grams(for: prior.quantity) != nil {
            weight = prior.quantity
            origin = .previous
        }
        let pieces = reference.breadComparison(count)
        let saved = origin == .previous ? weight : savedAlternative
        if let estimatedGrams, (5...1000).contains(estimatedGrams) {
            weight = estimatedGrams
            origin = .photo
        }
        if let volumeML, let density = reference.gramsPerMilliliter ?? FoodDensity.gramsPerML(for: reference.foodID) {
            let grams = volumeML * density
            if grams.isFinite, (10...1000).contains(grams) {
                weight = (grams / 5).rounded() * 5
                origin = .depth
            }
        }
        self.init(name: prior?.name ?? reference.name,
                  basis: prior?.basis ?? FoodBasis(carbs: reference.carbsPer100g, amount: 100, unit: .g),
                  quantity: weight)
        source = weight == nil ? nil : origin
        portionSource = source
        usesReference = true
        fullGrams = weight
        pieceLabel = pieces?.label
        // An earlier serving can belong to another plate or a different piece count.
        // Offer it as a shortcut only, without changing this photo's grams or meal ID.
        if let saved, saved.isFinite, saved > 0, saved != weight,
           pieces.map({ (0.5...1.75).contains(saved / $0.grams) }) ?? true {
            comparison = saved
            comparisonIsPrior = true
        } else if let weight, !reference.catalogOnly {
            let baseline = pieces?.grams ?? reference.standardGrams
            if weight > baseline * 1.75 || weight < baseline * 0.5 ||
               (pieces != nil && weight != baseline && origin == .standard) {
                comparison = baseline
            }
        }
        // A single small biscuit and a plate of biscuits have the same name.
        // Show existing evidence as a choice, not a confirmed serving.
        if origin == .previous || FoodPieceGuide.guide(for: reference.foodID) != nil {
            quantity = ""
            portionSource = nil
        }
    }

    /// Keep the visible portion editable even if its nutrition still needs a match.
    /// Never use an item count as a mass or treat missing carbs as zero.
    init(unmatched item: FoodPlateItem) {
        if !item.needsIdentityChoice, let amount = item.imagePortion?.grams, (1...1000).contains(amount) {
            self.init(name: item.name)
            unit = .g
            per = "100"
            source = .vision
            fullGrams = Double(amount)
            visibleCount = item.imagePortion?.count
            weightConflict = item.portionDisagreement
            if !item.isPartialFruit, !weightConflict { chooseFraction(1) }
        } else if let weight = item.estimatedGrams, (5...1000).contains(weight) {
            self.init(name: item.name, quantity: weight)
            unit = .g
            per = "100"
            source = .photo
            portionSource = .photo
            fullGrams = weight
        } else {
            self.init(name: item.name, quantity: item.count.map(Double.init))
        }
        // An approximate nutrient density is a proposal only. Keep the actual
        // declaration empty until this particular line is explicitly reviewed.
        if !item.needsIdentityChoice, !item.isPartialFruit, !item.possibleExtra,
           !item.portionDisagreement, item.alternativeNames.isEmpty,
           let value = item.aiCarbsPer100g, value.isFinite, value > 0, value <= 100,
           (value * 100).rounded() / 100 == value,
           FoodReference.lookup(item.name) == nil {
            proposedCarbsPer100g = value
        }
    }

    var aiProposal: FoodBasis? {
        guard let value = proposedCarbsPer100g, !savedBasis, carbs.isEmpty,
              !isPartialFruit, !possibleExtra, !weightConflict, visualChoices.isEmpty,
              !name.isEmpty, photoLabel == name else { return nil }
        return FoodBasis(carbs: value, amount: 100, unit: .g)
    }

    var proposedFoodGrams: Double? {
        unit == .g && aiProposal != nil ? Self.number(quantity) : nil
    }

    var matchesReference: Bool {
        guard usesReference, let ref = FoodReference.lookup(name) else { return false }
        return declaration == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g)
    }

    mutating func editCarbohydrate(_ value: String) {
        if Self.number(value) != Self.number(carbs) {
            aiNutrition = nil
            proposedCarbsPer100g = nil
            if isProduct {
                photoItem?.productSource = .manual
                photoItem?.sourceKind = nil
                productEvidence = nil
            }
            mealSourceURL = nil
            if Self.number(value) != nil { needsVariant = false }
        }
        carbs = value
    }

    mutating func acceptAIProposal() {
        guard let basis = aiProposal else { return }
        if unit != .g { quantity = "" }
        unit = .g
        per = "100"
        carbs = PenDoseDisplayFormatter.profileInput(basis.carbs)
        savedBasis = true
        aiNutrition = true
        proposedCarbsPer100g = nil
    }

    var basisText: String? {
        guard let amount = Self.number(per), let total = Self.number(carbs), amount > 0 else { return nil }
        return PenDoseDisplayFormatter.carbs(total) + " g pr. " + PenDoseDisplayFormatter.carbs(amount) + " " + unit.rawValue
    }

    private(set) var isPartialFruit = false

    /// A photo of pieces cannot supply a whole-fruit default, a previous
    /// serving, or a weight inferred from the geometry of an intact fruit.
    fileprivate mutating func reviewFruitPieces() {
        isPartialFruit = true
        quantity = ""
        unit = .g
        per = "100"
        if source != .photo && source != .vision {
            source = nil
            fullGrams = nil
        }
        if !comparisonIsPrior { comparison = nil }
    }

    mutating func clearEstimate() {
        productEvidence = nil
        revisedProduct = false
        if let item = photoItem { photoItem = .init(id: item.id, frida: false) }
        mealSourceURL = nil
        needsVariant = false
        proposedCarbsPer100g = nil
        aiNutrition = nil
        savedSource = nil
        measuredReferenceID = nil
        initialEstimate = nil
        history = nil
        scaleGrams = nil
        confirmedWeight = false
        weightConflict = false
        alternateAIGrams = nil
        selectedServing = nil
        visibleCount = nil
        isPartialFruit = false
        pieceSelection = nil
        wholeAppleEstimate = nil
        source = nil
        portionSource = nil
        fullGrams = nil
        comparison = nil
        comparisonIsPrior = false
        pieceLabel = nil
        usesReference = false
        visualChoices = []
    }

    // An estimated amount belongs to its identified food, including a more
    // specific preparation offered for the same label (e.g. citrus → mandarin).
    func acceptsPhotoWeight(for reference: FoodReference) -> Bool {
        if let original = FoodReference.lookup(name) {
            return original.foodID == reference.foodID ||
                (original.usesPeeledCitrusWeight && reference.usesPeeledCitrusWeight) ||
                (original.breadComparison(1) != nil && reference.breadComparison(1) != nil)
        }
        return FoodReference.ingredientChoices(name).contains { $0.foodID == reference.foodID }
    }

    /// Only replace the selected ingredient. Keep any portion the user edited.
    mutating func useReference(_ reference: FoodReference) {
        let lineID = id
        let structured = photoItem != nil
        defer { if structured, usesReference { photoItem = .init(id: lineID, frida: true) } }
        if addedByHand {
            let weight = unit == .g ? quantity : ""
            self = FoodLine(ingredient: reference)
            id = lineID
            quantity = weight
            return
        }
        let photographedArea = thumbnail
        let firstLabel = photoLabel
        if (source == .photo || source == .vision), !acceptsPhotoWeight(for: reference) {
            // Neither the old food's mass nor a new default can confirm a
            // corrected portion. A separately typed weight is still usable.
            if portionSource != nil { quantity = "" }
            clearEstimate()
            name = reference.name
            carbs = PenDoseDisplayFormatter.profileInput(reference.carbsPer100g)
            per = "100"
            unit = .g
            savedBasis = true
            usesReference = true
            chosenFoodID = reference.foodID
            return
        }
        // A depth estimate uses the original food's density. A standard or
        // recalled serving also belongs to that food. Keep a photo portion or
        // a separately entered mass when the user corrects this same item.
        let keptPhotoEstimate = portionSource == .photo || portionSource == .vision
        let previousSource = source
        let priorVision = source == .vision ? fullGrams : nil
        let priorConflict = weightConflict
        let priorCount = visibleCount
        let current = unit == .g && !quantity.isEmpty && (portionSource == nil || keptPhotoEstimate)
            ? quantity : nil
        let estimate = proposal?.source == .photo ? proposal?.fullGrams : nil
        let pieces = isPartialFruit
        self = FoodLine(reference: reference, estimatedGrams: estimate)
        if let priorVision {
            source = .vision
            fullGrams = priorVision
            weightConflict = priorConflict
            visibleCount = priorCount
            quantity = ""
        }
        if pieces { reviewFruitPieces() }
        id = lineID
        thumbnail = photographedArea
        photoLabel = firstLabel
        chosenFoodID = reference.foodID
        if let current {
            quantity = current
            if keptPhotoEstimate { portionSource = previousSource }
        }
    }

    mutating func chooseFraction(_ fraction: Double) {
        guard let proposal, [0.25, 0.5, 0.75, 1.0].contains(fraction) else { return }
        quantity = PenDoseDisplayFormatter.profileInput(proposal.fullGrams * fraction)
        portionSource = proposal.source
    }

    mutating func chooseComparedWeight() {
        guard let comparison else { return }
        quantity = PenDoseDisplayFormatter.profileInput(comparison)
        portionSource = comparisonIsPrior ? .previous : .standard
    }

    mutating func useAppleEstimate() {
        guard let estimate = wholeAppleEstimate, unit == .g else { return }
        source = .depth
        fullGrams = estimate.edibleGrams
        chooseFraction(1)
    }

    mutating func compareAppleDepth(_ estimate: WholeAppleEstimate?, image: FoodPlateItem.ImagePortion?) {
        wholeAppleEstimate = estimate
        guard let estimate, let image, image.disagrees(with: estimate.edibleGrams),
              scaleGrams == nil, !confirmedWeight, portionSource == .vision else { return }
        // Two independent estimates differ substantially. Keep both choices
        // but require the person reviewing the photo to choose the quantity.
        weightConflict = true
        quantity = ""
    }

    mutating func editName(_ newName: String) {
        if name != newName { visualChoices = []; photoLabel = nil; chosenFoodID = nil }
        if (source != nil || usesReference || (isProduct && declaration != nil) || savedBasis && !name.isEmpty) && name != newName {
            // A new food must not retain the old declaration or geometry.
            clearEstimate()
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
        if let item = part.photoItem {
            id = item.id
            photoItem = item
            usesReference = item.frida
        }
        savedSource = part.source
        aiNutrition = part.aiNutrition
    }

    /// The draft is still unapproved. Keep the model's density marked separately
    /// from the weight, even after the user edits or accepts the portion.
    fileprivate mutating func prepareMealItem(id: UUID, zeroCandidate item: FoodPlateItem?) {
        self.id = id
        photoItem = .init(id: id, frida: matchesReference)
        if aiProposal != nil { acceptAIProposal() }
        // An explicit model zero on a visible side dish is a question, not
        // a declaration. It may never complete an otherwise partial total
        // until the user checks this particular ingredient.
        if let item, item.aiCarbsPer100g == 0, !item.needsIdentityChoice,
           !item.isSharedStock, !item.isPartialFruit, !item.possibleExtra,
           !item.portionDisagreement, item.alternativeNames.isEmpty,
           source == .vision, !savedBasis, declaration == nil, !weightConflict,
           unit == .g, Self.number(quantity) != nil, photoLabel == item.name,
           FoodReference.lookup(item.name) == nil {
            proposedCarbsPer100g = 0
        }
    }

    fileprivate init(photoID: UUID, product name: String, basis: FoodBasis?, unit: FoodBasis.Unit?,
                     origin: FoodPortion.PackageSource, size: Double?, visible: Double?, variant: Bool = false,
                     evidence: FoodPackageProduct? = nil, sharedPackage: Bool = false) {
        self.init(name: name, basis: basis)
        id = photoID
        needsVariant = variant
        photoItem = .init(id: id, productSource: origin, productSize: size, frida: false)
        if basis == nil {
            self.unit = unit ?? .g
            per = "100"
        }
        productEvidence = evidence
        if origin == .product { photoItem?.sourceKind = evidence?.sourceKind }
        if origin == .estimate { aiNutrition = true }
        if origin == .product, let evidence, evidence.valid, evidence.sourceKind != nil,
           evidence.name == name, evidence.basis == basis { mealSourceURL = evidence.sourceURL }
        let shared = sharedPackage || servingOnly
        if shared { photoItem?.sharedPackage = true }
        // Also check the independent photo estimate against the net size
        // resolved here from OCR or a saved item. The relay may not know it.
        if shared, let visible, evidence?.allowsSharedServing(visible, size: size) != true { return }
        let proposed = visible ?? (shared ? evidence?.suggestedServing(size: size) : size)
        if let proposed, let basis, basis.grams(for: proposed) != nil {
            let fromPack = evidence?.serving?.packageCount != nil && visible == nil
            chooseProductAmount(proposed, source: fromPack || (!shared && visible == nil) ? .standard : .vision)
        }
    }

    mutating func chooseProductAmount(_ value: Double, source: Source?) {
        quantity = PenDoseDisplayFormatter.profileInput(value)
        portionSource = source
    }

    fileprivate mutating func changeMealPortion(to amount: Double, relative: Bool) {
        let prior = portionSource ?? savedSource
        quantity = PenDoseDisplayFormatter.profileInput(amount)
        if relative, let prior, prior != .weighed, prior != .edited { portionSource = prior }
    }

    fileprivate mutating func carryPortion(from previous: FoodLine) {
        quantity = previous.quantity
        portionSource = previous.portionSource
        savedSource = previous.savedSource
    }

    /// An ingredient without a measured or photographed serving.
    init(ingredient: FoodReference, addedByHand: Bool = true) {
        self.init(name: ingredient.name, basis: FoodBasis(carbs: ingredient.carbsPer100g, amount: 100, unit: .g))
        usesReference = true
        self.addedByHand = addedByHand
    }

    // Use the declaration only. Choosing a product never weighs it or
    // assigns its barcode, thumbnail or last serving to a mixed dish.
    init?(product: PenFavoriteMeal) {
        guard let food = product.food, food.parts.count == 1, let part = food.parts.first,
              food.calculatedGrams != nil, product.isValid else { return nil }
        self.init(name: product.name, basis: part.basis)
        aiNutrition = part.aiNutrition
        if part.photoItem?.productSource != nil {
            photoItem = .init(id: id, productSource: aiNutrition == true ? .estimate : .saved,
                              productSize: part.photoItem?.productSize, frida: false,
                              sharedPackage: part.photoItem?.sharedPackage ?? food.sharedPackage)
        }
        addedByHand = true
    }

    var servingChoices: [(String, Double)] {
        if unit == .portion { return [("½ portion", 0.5), ("1 portion", 1), ("2 portioner", 2)] }
        guard unit == .g, let reference = FoodReference.lookup(name),
              Self.number(per) == 100, Self.number(carbs) == reference.carbsPer100g,
              let single = reference.breadComparison(1), let pair = reference.breadComparison(2) else { return [] }
        let grams = estimatedSingleGrams ?? single.grams
        return [(single.label == "1 skive" ? "½ skive" : "½ stk.", (grams * 50).rounded() / 100),
                (single.label, (grams * 100).rounded() / 100), (pair.label, (grams * 200).rounded() / 100)]
    }

    // Both camera sources describe the entire serving. Divide once by the
    // observed count before translating an explicit new count into grams.
    private var estimatedSingleGrams: Double? {
        guard !weightConflict, scaleGrams == nil, let count = visibleCount, count > 0,
              let proposal, proposal.source == .vision || proposal.source == .depth else { return nil }
        return proposal.fullGrams / Double(count)
    }

    var countChoices: [(String, Double)] {
        guard unit == .g, !isPartialFruit, let grams = estimatedSingleGrams,
              let visibleCount, (1...99).contains(visibleCount) else { return [] }
        let reference = FoodReference.lookup(name)
        let counts = Set(Array(1...8) + [visibleCount]).sorted()
        return counts.compactMap { count in
            let total = (grams * Double(count) * 100).rounded() / 100
            guard (1...1000).contains(total), declaration?.grams(for: total) != nil else { return nil }
            return (reference?.breadComparison(count)?.label ?? "\(count) stk.", total)
        }
    }

    var servingLabel: String? {
        if let selectedServing { return selectedServing }
        if let pieceSelection { return "\(pieceSelection.count) stk." }
        guard let count = visibleCount, count > 0,
              quantity.isEmpty || (portionSource == proposal?.source && Self.number(quantity) == proposal?.fullGrams)
        else { return nil }
        return FoodReference.lookup(name)?.breadComparison(count)?.label ?? "\(count) stk."
    }

    // Edible weights for a medium fruit from DTU, Mål, vægt og
    // portionsstørrelser, pp. 35–37.
    private static func mediumCitrusGrams(_ id: Int) -> Double? {
        switch id {
        case 560: return 50
        case 70: return 160
        case 1856: return 140
        default: return nil
        }
    }

    // A cut fruit is never assigned a whole-fruit weight without a user choice.
    var citrusChoices: [(String, Double)] {
        guard quantity.isEmpty, scaleGrams == nil, !weightConflict, proposal == nil,
              usesReference, unit == .g, let ref = FoodReference.lookup(name),
              declaration == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g),
              let whole = Self.mediumCitrusGrams(ref.foodID) else { return [] }
        return [("½ frugt", whole / 2), ("1 frugt", whole), ("2 frugter", whole * 2)]
    }

    var photoSearchTerm: String {
        guard needsFoodChoice, let label = photoLabel, label != "Vælg madvare",
              name == label else { return "" }
        return label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func chooseServing(_ amount: Double) {
        guard let selected = (servingChoices + citrusChoices + countChoices).first(where: { $0.1 == amount }),
              declaration?.grams(for: amount) != nil else { return }
        quantity = PenDoseDisplayFormatter.profileInput(amount)
        selectedServing = selected.0
        if unit == .g { portionSource = estimatedSingleGrams == nil ? .standard : source }
    }

    static func number(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 24, value.range(of: #"^[0-9]+([.,][0-9]+)?$"#,
            options: .regularExpression) != nil else { return nil }
        return Double(value.replacingOccurrences(of: ",", with: "."))
    }

    var needsFoodChoice: Bool { !savedBasis && (carbs.isEmpty || !visualChoices.isEmpty) }

    var declaration: FoodBasis? {
        guard let amount = Self.number(per), let carbs = Self.number(carbs) else { return nil }
        return FoodBasis(carbs: carbs, amount: amount, unit: unit)
    }

    /// Only offer a single known label, never silently substitute its contents.
    func matchingProduct(in meals: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        guard let photoLabel, measuredReferenceID != nil || source == .vision, unit == .g,
              !isPartialFruit, !confirmedWeight, quantity.isEmpty || portionSource != nil else { return nil }
        let tokens = photoLabel.lowercased().split(whereSeparator: { !$0.isLetter })
        guard let first = tokens.first, first.count >= 3 else { return nil }
        let matches = meals.filter { meal in
            guard let food = meal.food, food.barcode != nil, food.parts.count == 1,
                  food.parts.first?.aiNutrition != true, meal.lastScan?.parts.first?.aiNutrition != true,
                  food.parts.first?.basis.unit == .g, food.correctedGrams == nil,
                  food.calculatedGrams == meal.grams, meal.isValid else { return false }
            let words = meal.name.lowercased().split(whereSeparator: { !$0.isLetter })
            return words == tokens || (words.count == tokens.count + 1 && Array(words.dropFirst()) == tokens)
        }
        return matches.count == 1 ? matches.first : nil
    }

    fileprivate mutating func copyVisiblePortion(from prior: Self) {
        guard unit == .g, prior.unit == .g else { return }
        scaleGrams = prior.scaleGrams
        // A previous serving, a standard and a density conversion all belong
        // to the previous food. Only the visible photo total is reusable.
        guard prior.portionSource == .vision || prior.portionSource == .photo,
              let amount = Self.number(prior.quantity), declaration?.grams(for: amount) != nil else { return }
        quantity = prior.quantity
        source = prior.portionSource
        portionSource = source
        fullGrams = amount
        visibleCount = prior.visibleCount
    }

    var part: FoodPortion.Part? {
        guard !needsVariant, let quantity = Self.number(quantity), let basis = declaration else { return nil }
        guard basis.grams(for: quantity) != nil else { return nil }
        if let size = productSize, quantity > size { return nil }
        let origin = confirmedWeight ? Source.weighed : (portionSource ?? savedSource)
        var metadata = photoItem
        metadata?.frida = matchesReference
        return .init(name: String(name.prefix(90)), basis: basis, quantity: quantity, source: origin,
                     aiNutrition: aiNutrition, photoItem: metadata)
    }

    static func portion(_ lines: [Self], code: String? = nil, package: Double? = nil) -> FoodPortion? {
        let parts = lines.compactMap(\.part)
        guard parts.count == lines.count, code == nil || (parts.count == 1 &&
            FoodLabelReader.normalizedBarcode(code ?? "") == code) else { return nil }
        var result = FoodPortion(barcode: code, packageAmount: package, parts: parts)
        var choices = [String: Set<Int>]()
        for line in lines {
            guard let label = line.photoLabel, let selected = line.chosenFoodID,
                  let ref = FoodReference.lookup(line.name), selected == ref.foodID,
                  line.part?.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g) else { continue }
            choices[label.lowercased(), default: []].insert(selected)
        }
        let unique = choices.compactMapValues { $0.count == 1 ? $0.first : nil }
        if !unique.isEmpty { result.photoCorrections = unique }
        return result.calculatedGrams == nil ? nil : result
    }
}

extension PenFavoriteMealStore {
    /// Called only after the normal treatment transaction succeeded. A concurrent edit
    /// or deletion wins. Updating a portion must never rewrite a favorite's default.
    func rememberFood(_ reviewed: PenFavoriteMeal, original: PenFavoriteMeal?, loggedGrams: Double, loggedKind: TreatmentMealKind,
                      splitPreference: Bool? = nil) throws {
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
        if let previous = original?.scanFood?.photoCorrections {
            let present = Set(food.parts.compactMap { FoodReference.lookup($0.name)?.foodID })
            let combined = previous.filter { present.contains($0.value) }.merging(food.photoCorrections ?? [:]) { _, new in new }
            food.photoCorrections = combined.isEmpty ? nil : combined
        }
        var saved = original ?? reviewed
        if original == nil {
            saved.grams = loggedGrams
            saved.kind = loggedKind
            // Recording a scan teaches portion recall. Only the star pins it.
            saved.pinned = false
        }
        if saved.kind == .slow, let splitPreference { saved.splitPreference = splitPreference }
        if let standard = original?.food {
            // Retain the identity of an explicitly selected library product in
            // its history. Do not invent a scanned barcode on the incoming photo.
            if food.barcode == nil, food.packageSource == .saved, let code = standard.barcode,
               standard.packageAmount == food.packageAmount, standard.parts.count == 1, food.parts.count == 1,
               standard.parts[0].name == food.parts[0].name, standard.parts[0].basis == food.parts[0].basis {
                food.barcode = code
            }
            saved.lastScan = standard == food ? nil : food
        } else {
            saved.food = food
        }
        if food.correctedGrams == nil, let lines = reviewed.draftIngredients,
           lines.compactMap(\.part) == food.parts, lines.count == food.parts.count {
            let new = lines.compactMap(\.weighing)
            if !new.isEmpty {
                saved.weighings = Array(((original?.weighings ?? []) + new).suffix(24))
            }
        }
        try save(saved)
    }
}

/// A second photo supplies only its own declaration. It may keep the front's
/// editable name, never its serving, guessed EAN, size or nutrient values.
extension FoodPackageProduct.LookupReason {
    var explanation: String {
        switch self {
        case .noSource: return "Der mangler en kilde til kulhydrat."
        case .notSearched: return "Der blev ikke søgt efter varen."
        case .sourceRejected: return "Kilden kunne ikke bekræftes."
        case .technical: return "Vareopslaget svarede ikke."
        case .unknownVariant: return "Hvilken variant er det? Tjek fx sukkerfri eller almindelig på pakken."
        case .variantConflict: return "Varianterne er forskellige. Tjek den aktuelle pakke."
        case .sizeConflict: return "Størrelserne er forskellige. Tjek mængden på pakken."
        case .unitConflict: return "Gram og milliliter stemmer ikke overens. Tjek enheden på etiketten."
        case .unclear: return "Oplysningerne peger på forskellige varer. Tjek etiketten."
        case .sizeMissing: return "Pakkens størrelse kunne ikke bekræftes."
        }
    }
}

/// Small, dated offline references for an older relay that can return a name only.
/// A record is a candidate, never proof of a variant or a barcode observation.
struct FoodFrontListing {
    let names: [String]
    let barcode: String
    let size: Double
    let totalPer100ML: Double
    let url: String
    let kind: FoodPackageProduct.SourceKind
    let checkPanel: Bool

    // Reviewed 2026-12-27. Prej's visible table uses ml, its structured data uses g.
    // Never use that reference without a separate check of the actual label.
    static let references = [
        Self(names: ["Kingsway Multi Frugtdrik", "Kingsway Multifrugtjuice"],
             barcode: "5712876486080", size: 250, totalPer100ML: 9.2,
             url: "https://prej.dk/produkt/kingsway-multifrugtjuice-14565", kind: .retailer, checkPanel: true),
        Self(names: ["Arla Protein Food To Go Chocolate Caramel", "Arla Protein Food To Go Chocolate Caramel Flavour"],
             barcode: "5711953183980", size: 500, totalPer100ML: 7.3,
             url: "https://www.arla.dk/produkter/arla-protein/food-to-go-chocolate-caramel-flavour-598008/",
             kind: .manufacturer, checkPanel: false)
    ]

    static func find(_ name: String) -> Self? {
        let matches = references.filter { entry in entry.names.contains { FoodPackageProduct.sameName(name, $0) } }
        return matches.count == 1 ? matches.first : nil
    }
}

/// Only a deliberate selection may leave this review. A failed or rejected
/// suggestion never populates the manual form.
struct FoodFrontChoice {
    let front: FoodLabelRead
    let draft: FoodReview
    let basis: FoodBasis
    let size: Double?
    let source: URL?
    let sourceName: String?
    let checkPanel: Bool

    static func conflict(_ label: FoodLabelRead, meals: [PenFavoriteMeal]) -> FoodPackageProduct.LookupReason? {
        if let conflict = label.frontConflict { return conflict }
        guard let name = label.product?.name ?? label.savedFrontName else { return nil }
        if label.product?.panel == nil, let record = FoodFrontListing.find(name) {
            if let code = label.barcode, code != record.barcode { return .unclear }
            if let unit = label.suggestedPack?.unit ?? label.product?.unit, unit != .ml { return .unitConflict }
            if let size = label.suggestedPack?.amount ?? label.product?.amount, size != record.size { return .sizeConflict }
        }
        let same = meals.filter { $0.food?.packageAmount != nil && FoodPackageProduct.compatibleName($0.name, name) }
        if same.count == 1 { return label.conflict(with: same[0]) }
        return nil
    }

    init?(front: FoodLabelRead, meals: [PenFavoriteMeal]) {
        guard !front.isDeclarationRetake, front.sharingBlock == nil, !front.ambiguous, !front.productConflict,
              front.evidence == nil, front.scaleGrams == nil, front.product?.valid != false,
              front.product?.lookupReason != .unclear, Self.conflict(front, meals: meals) == nil,
              let name = front.product?.name ?? front.savedFrontName, !name.isEmpty else { return nil }
        self.front = front
        var draft = FoodReview(label: front, meals: [])
        if let saved = front.savedFrontMatch(in: meals), let food = saved.food, let part = food.parts.first {
            draft.restore(saved)
            draft.useSavedDeclaration()
            draft.lines[0].name = part.name
            size = food.packageAmount
            basis = part.basis
            source = nil
            sourceName = nil
            checkPanel = front.product?.checkNutrition == true
        } else {
            // A conflicting, ambiguous or stale local record needs normal review.
            guard !meals.contains(where: {
                ($0.food?.packageAmount != nil && FoodPackageProduct.compatibleName($0.name, name)) ||
                (front.barcode != nil && $0.food?.barcode == front.barcode)
            }) else { return nil }
            if let product = front.product, front.basis == nil,
               let value = product.estimatedCarbsPer100, value > 0, let unit = product.unit,
               product.consumedAmount == nil, product.lookupToken == nil {
                // Keep a model estimate out of the verified declaration path.
                let proposal = FoodReview(label: front, meals: [], entries: [
                    .init(id: UUID(), food: nil, product: product)
                ], depth: nil)
                let estimate = FoodBasis(carbs: value, amount: 100, unit: unit)
                guard proposal.lines.count == 1, proposal.lines[0].aiNutrition == true,
                      proposal.lines[0].declaration == estimate else { return nil }
                self.basis = estimate
                size = proposal.lines[0].productSize
                source = nil
                sourceName = nil
                checkPanel = false
                draft = proposal
                draft.title = name
                self.draft = draft
                return
            }
            // Legacy servers could return a name only. Never let a historic
            // hard-coded listing fill a gap or override fresh v2 evidence.
            let listing = front.product?.panel == nil ? FoodFrontListing.find(name) : nil
            var candidate = front
            let knownPage = listing.map { page in
                front.product?.sourceKind == nil && front.product?.sourceURL?.absoluteString == page.url &&
                front.basis == FoodBasis(carbs: page.totalPer100ML, amount: 100, unit: .ml)
            } ?? false
            if front.basis == nil || knownPage {
                guard let listing, front.product?.lookupReason != .technical,
                      let url = URL(string: listing.url) else { return nil }
                let product = FoodPackageProduct(name: name, amount: listing.size, unit: .ml,
                    carbsPer100: listing.totalPer100ML, sourceURL: url, sourceKind: listing.kind,
                    sourceName: listing.kind == .retailer ? listing.names.last : nil)
                candidate = front.combining(product)
            }
            guard let product = candidate.product, product.valid,
                  product.sourceKind != nil || product.sourceURL == nil,
                  let basis = product.basis, candidate.basis == basis,
                  basis.carbs > 0, candidate.frontConflict == nil, !candidate.ambiguous else { return nil }
            self.basis = basis
            size = candidate.packageAmount ?? candidate.suggestedPack?.amount
            source = product.sourceURL
            sourceName = product.sourceName
            checkPanel = product.checkNutrition == true || (listing?.checkPanel == true && product.sourceKind == .retailer)
            draft = FoodReview(label: .init(isDeclarationRetake: true), meals: [])
            draft.label = candidate
            draft.title = name
            draft.useLabel()
            if let size, draft.package == nil { draft.packageText = PenDoseDisplayFormatter.profileInput(size) }
        }
        guard draft.isPackage, !draft.unresolved, !draft.needsConfirmationOfCode,
              draft.lines.count == 1, draft.lines[0].declaration == basis else { return nil }
        self.draft = draft
    }

    var usesServing: Bool {
        draft.prefersServing || front.product?.usesServing(size: size) == true ||
            (size == nil && basis.amount == 100 && previousAmount != nil)
    }
    var servingEstimate: Double? { front.product?.suggestedServing(size: size) }
    var pieceCount: Int? { servingEstimate == nil ? nil : front.product?.serving?.packageCount }
    var isEstimate: Bool { draft.lines.first?.aiNutrition == true }
    var suggestedSize: Bool {
        guard size != nil, front.packMarks.isEmpty, draft.original == nil else { return false }
        return isEstimate || front.product?.lookupReason == .sizeMissing
    }
    var sourceTitle: String {
        if isEstimate { return "AI-skøn" }
        if draft.original != nil { return "Fra Min mad" }
        if source == nil { return "Fra etiketten" }
        return draft.label.product?.sourceKind == .manufacturer ? "Fra producenten" : "Fra vareopslag"
    }
    var previousAmount: Double? {
        guard front.product?.serving?.kind != .unclear,
              let food = draft.original?.scanFood, food.parts.count == 1, let part = food.parts.first,
              food.correctedGrams == nil, part.canSuggestQuantity,
              part.basis.isEquivalent(to: basis), food.packageAmount == size,
              part.quantity > 0, part.quantity <= (size ?? 5000) else { return nil }
        if let size, part.quantity == size, draft.prefersServing || front.product?.usesServing(size: size) == true {
            return nil
        }
        return part.quantity
    }

    func meal(quantity: Double, panelConfirmed: Bool, checking meals: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        guard quantity > 0, quantity <= (size ?? 5000),
              !checkPanel || panelConfirmed, let current = Self(front: front, meals: meals),
              current.draft.original == draft.original, current.basis == basis, current.size == size,
              current.source == source, current.checkPanel == checkPanel else { return nil }
        var copy = current.draft
        let suggested = current.servingEstimate == quantity && current.previousAmount != quantity
        let estimateSource: FoodLine.Source = current.pieceCount == nil ? .vision : .standard
        copy.lines[0].chooseProductAmount(quantity, source: suggested ? estimateSource : nil)
        if panelConfirmed, let check = copy.pendingNutrition { copy.confirmNutrition(check) }
        guard let meal = copy.reviewedMeal(forCalculator: true),
              meal.food?.parts.first?.quantity == quantity, meal.food?.calculatedGrams == meal.grams else { return nil }
        return meal
    }
}

extension FoodLabelRead {
    var retryToken: String? {
        guard !isDeclarationRetake, sharingBlock == nil, !ambiguous, !productConflict, frontConflict == nil,
              basis == nil, evidence == nil, let product, product.valid, product.lookupReason == .technical
        else { return nil }
        return product.lookupToken
    }

    func afterRetry(_ answer: FoodPackageProduct?) -> Self {
        var fallback = self
        fallback.product?.lookupToken = nil
        guard retryToken != nil, let previous = product, var answer, answer.valid,
              FoodPackageProduct.sameName(previous.name, answer.name),
              answer.basis == nil || (answer.sourceURL != nil && answer.sourceKind != nil)
        else { return fallback }
        answer.lookupToken = nil
        if let pack = suggestedPack { fallback.packMarks.insert(pack) }
        if let unit = previous.unit, let next = answer.unit, next != unit {
            fallback.detectedConflict = .unitConflict
            return fallback
        }
        return fallback.combining(answer.rechecking(previous))
    }

    func checkingFront(in meals: [PenFavoriteMeal]) -> Self {
        guard !isDeclarationRetake, evidence == nil, product != nil || savedFrontName != nil else { return self }
        var reason = FoodFrontChoice.conflict(self, meals: meals)
        if let product, product.panel == nil, let host = product.sourceURL?.host?.lowercased(),
           (host == "prej.dk" || host == "www.prej.dk"),
           FoodFrontListing.find(product.name)?.checkPanel == true {
            reason = reason ?? .unitConflict
        }
        guard let conflict = reason else { return self }
        var blocked = self
        blocked.detectedConflict = conflict
        blocked.productConflict = true
        blocked.ambiguous = true
        blocked.basis = nil
        blocked.packageAmount = nil
        return blocked
    }
}

struct FoodLabelFollowUp {
    let name: String
    let code: String?
    var pack: FoodLabelRead.PackMark? = nil

    func draft(read: FoodLabelRead, meals: [PenFavoriteMeal]) -> FoodReview {
        var label = read
        label.isDeclarationRetake = true
        let codeChanged = code != nil && label.barcode != nil && label.barcode != code
        if let pack, !codeChanged, !label.ambiguous {
            label.packMarks.insert(pack)
            if let conflict = label.frontConflict {
                label.detectedConflict = conflict
                label.packageAmount = nil
            } else if label.basis?.unit == pack.unit {
                label.packageAmount = pack.amount
            }
        }
        let attach = code != nil && label.barcode == nil && label.basis != nil && !label.ambiguous && label.frontConflict == nil
        if attach { label.barcode = code }
        var result = FoodReview(label: label, meals: meals)
        if let code, let new = label.barcode, new != code { result.replacedCode = code }
        result.needsConfirmationOfCode = attach || result.replacedCode != nil
        if result.original == nil, !label.ambiguous || label.uncertainPanel, result.replacedCode == nil, !name.isEmpty {
            result.title = name
            if code == nil, label.barcode != nil { result.needsConfirmationOfCode = true }
        }
        return result
    }
}

extension WaterFront {
    /// Only for a single, otherwise unresolved front. A scanned panel, a
    /// saved product or conflicting evidence always follows the normal review.
    static func suggestion(for label: FoodLabelRead, items: [FoodPlateItem], meals: [PenFavoriteMeal]) -> Self? {
        guard !label.isDeclarationRetake, label.sharingBlock == nil, !label.ambiguous, !label.productConflict,
              label.basis == nil, label.evidence == nil, label.scaleGrams == nil, label.barcode == nil,
              label.detectedConflict == nil, label.variantMarks.isEmpty, !label.otherDrinkMark,
              label.savedFrontName == nil, label.packMarks.count <= 1, label.packMarks.first?.unit != .g,
              items.count <= 1 else { return nil }
        let name: String
        let uncertain: Bool
        if let product = label.product {
            guard items.isEmpty, product.valid, product.unit != .g, product.basis == nil,
                  (product.estimatedCarbsPer100 ?? 0) == 0,
                  product.lookupReason == nil || product.lookupReason == .noSource ||
                    product.lookupReason == .notSearched || product.lookupReason == .unknownVariant,
                  label.packMarks.first.map({ product.amount == nil || product.amount == $0.amount }) ?? true
            else { return nil }
            name = product.name
            uncertain = product.lookupReason == .unknownVariant
        } else if let item = items.first {
            guard !item.needsIdentityChoice, item.alternativeNames.isEmpty, !item.possibleExtra,
                  (item.aiCarbsPer100g ?? 0) == 0 else { return nil }
            name = item.name
            uncertain = false
        } else {
            guard let mark = label.waterMark else { return nil }
            return mark
        }
        guard let kind = identify(name), !meals.contains(where: { FoodPackageProduct.sameName(name, $0.name) })
        else { return nil }
        if let local = label.waterMark, local != kind, local != .brand, kind != .brand { return nil }
        if uncertain && kind != .brand { return .unspecified }
        return kind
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
    private(set) var waterFront: WaterFront?
    var lastCorrection: Double?
    var needsConfirmationOfCode = false
    var replacedCode: String?
    var useCorrection: Bool?
    private(set) var previousPackagePortion: FoodPortion.Part?
    private var recalledDeclaration: FoodBasis?
    private var reopenedDeclaration: FoodBasis?
    private var reopenedSource: FoodPortion.PackageSource?
    private var reopenedKind: FoodPackageProduct.SourceKind?
    private var reopenedShared = false
    var prefersServing: Bool {
        guard lines.count == 1, let line = lines.first, isPackage || line.isProduct else { return false }
        let net = isPackage ? package : line.productSize
        if line.servingOnly || isPackage && label.product?.usesServing(size: net) == true { return true }
        if isPackage && (reopenedShared || original?.food?.sharedPackage == true ||
            original?.scanFood?.sharedPackage == true) { return true }
        return FoodPackageProduct.isBulk(net, unit: line.unit)
    }
    var packageSource: FoodPortion.PackageSource? {
        guard isPackage, !unresolved, !needsConfirmationOfCode,
              let basis = lines.first?.declaration else { return nil }
        if lines.first?.aiNutrition == true { return .estimate }
        if usedSavedDeclaration { return .saved }
        if basis == reopenedDeclaration { return reopenedSource }
        if basis == label.basis { return label.product?.sourceURL == nil ? .panel : .product }
        if original?.food?.parts.first?.basis == basis { return .saved }
        return .manual
    }
    var usedSavedDeclaration: Bool {
        isPackage && !unresolved && recalledDeclaration != nil && lines.first?.declaration == recalledDeclaration
    }

    /// With a barcode alone there may be two different approved declarations.
    /// Offer the last one separately, without treating it as the favorite.
    var previousDeclaration: FoodBasis? {
        guard unresolved, label.basis == nil, !label.ambiguous,
              let saved = original?.food, let recent = original?.scanFood, let part = recent.parts.first,
              part.aiNutrition != true,
              part.basis != saved.parts.first?.basis || recent.packageAmount != saved.packageAmount else { return nil }
        return part.basis
    }
    // Keep a label only while composing this dish. The dish itself must
    // never acquire a component's barcode or package size.
    private var ingredientLabels = [UUID: (name: String, basis: FoodBasis, code: String?, size: Double?)]()

    var canAddIngredient: Bool {
        guard !unresolved, !needsConfirmationOfCode, lines.count < 24 else { return false }
        return !isPackage || (lines.count == 1 && (packageText.isEmpty || package != nil))
    }

    /// Shortcuts only. A matching meal can suggest a *name*, never a previous
    /// weight, corrected total, or a new declaration for the food on screen.
    func companionFoods(in meals: [PenFavoriteMeal]) -> [FoodReference] {
        guard canAddIngredient, !lines.isEmpty else { return [] }
        func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var current = [String: FoodBasis]()
        for line in lines {
            let name = isPackage && !key(title).isEmpty ? key(title) : key(line.name)
            guard !name.isEmpty, line.savedBasis, let part = line.part, current[name] == nil else { return [] }
            current[name] = part.basis
        }
        var frequency = [FoodReference: Int]()
        for meal in meals {
            guard let food = meal.food, food.parts.count > current.count, !food.parts.contains(where: { $0.aiNutrition == true }),
                  food.correctedGrams == nil, food.calculatedGrams == meal.grams,
                  current.allSatisfy({ name, basis in
                      food.parts.contains { key($0.name) == name && $0.basis == basis }
                  }) else { continue }
            var seen = Set<Int>()
            for part in food.parts where current[key(part.name)] == nil {
                guard let ref = FoodReference.lookup(part.name),
                      part.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g),
                      seen.insert(ref.foodID).inserted else { continue }
                frequency[ref, default: 0] += 1
            }
        }
        return frequency.sorted {
            $0.value == $1.value ? $0.key.foodID < $1.key.foodID : $0.value > $1.value
        }.prefix(3).map(\.key)
    }

    /// Only detach after the user picks an ingredient. A scan of the same barcode
    /// must continue to recall the single product, never its toppings.
    mutating func addIngredient(_ ingredient: FoodLine, fromScan: Bool = false) {
        guard canAddIngredient, !lines.contains(where: { $0.id == ingredient.id }) else { return }
        if !isPackage, lines.count == 1, lines[0].isProduct {
            // A scanned code belongs to its product, never to the resulting meal.
            if let basis = lines[0].declaration {
                ingredientLabels[lines[0].id] = (lines[0].name, basis, label.barcode, lines[0].productSize)
            }
            label = .init()
        }
        if isPackage {
            var product = lines[0]
            let enteredName = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !enteredName.isEmpty { product.name = enteredName }
            if product.name.isEmpty { product.name = "Vare fra etiket" }
            let code = label.barcode
            let size = package
            // Expanding a single label into several rows must not clear an
            // outstanding discrepancy or ask twice for the same evidence.
            let confirmed = confirmedNutrition[product.id]
            let kind = packageSource == .product ? reopenedKind ?? label.product?.sourceKind : nil
            product.keepPackage(packageSource, size: size, kind: kind, shared: prefersServing, evidence: label.product)
            self = FoodReview(label: .init(), meals: [])
            confirmedNutrition[product.id] = confirmed
            if let basis = product.declaration {
                ingredientLabels[product.id] = (product.name, basis, code, size)
            }
            lines = [product]
        } else if lines.count == 1, lines[0].name.isEmpty, lines[0].quantity.isEmpty,
                  lines[0].carbs.isEmpty, !lines[0].savedBasis, lines[0].visualChoices.isEmpty {
            lines.removeAll()
        } else if original == nil, title == ingredientNames {
            title = ""
        }
        var added = ingredient
        if !fromScan { added.addedByHand = true }
        lines.append(added)
        useCorrection = nil
        suggestions.removeAll()
        checkIdentity()
    }

    enum PhotoAddIssue: String, Identifiable {
        case duplicate = "Varen findes allerede i måltidet. Ret mængden i stedet, eller tag kun et foto af det nye."
        case correction = "Måltidet har en rettet total. Vælg den beregnede sum, før du tilføjer et foto."
        case invalid = "Tjek navn og mængde på hver vare. Der er plads til højst 24 ingredienser."
        var id: String { rawValue }
    }

    private static func ingredientKey(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return FoodReference.lookup(trimmed).map { "frida:\($0.foodID)" } ?? trimmed.lowercased()
    }

    /// Filter a newly captured photo before asking for portions. Do not remove
    /// ambiguous, unmatched rows or reinterpret an edited or labelled product.
    mutating func separateExisting(_ existing: [FoodLine]) -> [String] {
        guard untouchedPhoto, !existing.isEmpty else { return [] }
        let names = Set(existing.map { Self.ingredientKey($0.name) })
        let duplicates = lines.filter { !$0.needsFoodChoice && names.contains(Self.ingredientKey($0.name)) }
        guard !duplicates.isEmpty else { return [] }
        let ids = Set(duplicates.map(\.id))
        lines.removeAll { ids.contains($0.id) }
        detachRecipe()
        singlePhotoItem = nil
        singleVolumeML = nil
        originalPhotoLines = nil
        return duplicates.map(\.servingName)
    }

    /// Append the reviewed portion as a single transaction. Never count the same
    /// food twice when the camera also picked up items already on the plate.
    func appendingNewItems(from incoming: FoodReview) -> FoodReview? {
        var newRows = incoming
        if !isPackage { _ = newRows.separateExisting(lines) }
        guard let meal = newRows.reviewedMeal(forCalculator: true) else { return nil }
        return appendingNewItems(from: meal)
    }

    /// Make a proposal only. The caller must display the new ingredients and
    /// wait for acceptance before replacing the open draft.
    func appendingNewItems(from meal: PenFavoriteMeal) -> FoodReview? {
        var proposed = self
        guard proposed.appendPhoto(meal, onlyNew: true) == nil else { return nil }
        return proposed
    }

    mutating func appendPhoto(_ meal: PenFavoriteMeal, onlyNew: Bool = false) -> PhotoAddIssue? {
        guard canAddIngredient, meal.isValid, let food = meal.food, let total = food.calculatedGrams,
              food.barcode == nil || food.parts.count == 1 else { return .invalid }
        let adjusted = useCorrection == true ? previousGrams : nil
        guard onlyNew || meal.grams == total,
              previousGrams == nil || useCorrection == false || (onlyNew && adjusted != nil)
        else { return .correction }
        if food.parts.count == 1, food.packageAmount != nil,
           (isPackage && FoodPackageProduct.sameName(title, meal.name)) ||
            lines.contains(where: { FoodPackageProduct.sameName($0.name, meal.name) }) {
            return .duplicate
        }
        if let code = food.barcode, code == label.barcode || ingredientLabels.values.contains(where: { $0.code == code }) {
            return .duplicate
        }
        let incoming = meal.draftIngredients ?? food.parts.map(FoodLine.init)
        guard incoming.count == food.parts.count, incoming.compactMap(\.part) == food.parts else { return .invalid }
        var names = Set(lines.map { Self.ingredientKey($0.name) })
        if isPackage { names.insert(Self.ingredientKey(title)) }
        let alreadyPresent = names
        var draft = self
        var inserted = false
        for var line in incoming {
            if food.parts.count == 1 && (line.name.isEmpty || food.barcode != nil) { line.name = meal.name }
            let name = Self.ingredientKey(line.name)
            guard !name.isEmpty, name != "vælg madvare" else { return .invalid }
            if food.parts.count == 1 {
                line.keepPackage(food.packageSource, size: food.packageAmount, kind: food.sourceKind, shared: food.sharedPackage == true)
            }
            // Distinct packages in one photo have separate stable IDs. Do
            // not re-add either of them to an existing matching draft.
            let separatePack = line.isProduct && !alreadyPresent.contains(name) &&
                incoming.allSatisfy { Self.ingredientKey($0.name) != name || $0.isProduct }
            guard (names.insert(name).inserted || separatePack), !draft.lines.contains(where: { $0.id == line.id }) else {
                // A manual total cannot be distributed over a subset of its rows.
                if onlyNew, meal.grams == total { continue }
                return .duplicate
            }
            guard draft.canAddIngredient else { return .invalid }
            draft.addIngredient(line, fromScan: true)
            inserted = true
            if let code = food.barcode, let part = line.part {
                draft.ingredientLabels[line.id] = (line.name, part.basis, code, food.packageAmount)
            }
        }
        guard inserted else { return .duplicate }
        guard !draft.lines.allSatisfy({ $0.part != nil }) || draft.portion != nil else { return .invalid }
        if adjusted != nil || meal.grams != total {
            guard let before = portion?.unroundedGrams else { return .invalid }
            // A manual total overrides exactly its own side. Sum the actual
            // appended rows rather than subtracting two rounded totals.
            let added = FoodPortion(parts: draft.lines.dropFirst(lines.count).compactMap(\.part))
            guard let raw = added.unroundedGrams else { return .invalid }
            let combined = (adjusted ?? before) + (meal.grams == total ? raw : meal.grams)
            guard combined <= 500, draft.correctTotal(PenDoseDisplayFormatter.profileInput(
                FoodPortion.roundedGrams(combined))) else { return .invalid }
        }
        self = draft
        return nil
    }

    /// Only a complete, named ingredient may become a separate product.
    /// Recheck against the live library at save time. Never associate a
    /// changed declaration or a replacement with an earlier label.
    func separateProduct(_ id: UUID, excluding meals: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        guard !isPackage, !unresolved, !needsConfirmationOfCode, lines.count > 1,
              let line = lines.first(where: { $0.id == id }), let part = line.part,
              let name = MealPlanMetadata.displayName(part.name), name != "Vælg madvare",
              name != "Vare fra etiket", !line.needsFoodChoice, pendingNutrition(for: line) == nil else { return nil }
        var food = FoodPortion(parts: [part])
        food.packageAmount = line.productSize
        food.packageSource = line.photoItem?.productSource
        food.sourceKind = line.photoItem?.sourceKind
        if line.servingOnly { food.sharedPackage = true }
        if let source = ingredientLabels[id] {
            guard source.name == line.name, source.basis == part.basis else { return nil }
            if let code = source.code {
                guard FoodLabelReader.normalizedBarcode(code) == code,
                      !meals.contains(where: { $0.food?.barcode == code }) else { return nil }
                food.barcode = code
            }
            food.packageAmount = source.size
        }
        guard let grams = food.calculatedGrams,
              !meals.contains(where: { $0.food?.parts.count == 1 && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame })
        else { return nil }
        return PenFavoriteMeal(name: name, grams: grams, kind: .normal, food: food, pinned: true)
    }

    @MainActor func saveSeparateProduct(_ id: UUID, in store: PenFavoriteMealStore) throws -> PenFavoriteMeal {
        guard let product = separateProduct(id, excluding: try store.meals()) else {
            throw CocoaError(.coderInvalidValue)
        }
        try store.save(product)
        return product
    }

    @discardableResult mutating func replaceIngredient(lineID: UUID, with product: PenFavoriteMeal) -> UUID? {
        guard !isPackage, !unresolved, !needsConfirmationOfCode,
              let index = lines.firstIndex(where: { $0.id == lineID }),
              let replacement = FoodLine(product: product) else { return nil }
        ingredientLabels.removeValue(forKey: lineID)
        lines[index] = replacement
        detachRecipe()
        return replacement.id
    }

    mutating func choosePhotoProduct(lineID: UUID, in meals: [PenFavoriteMeal]) {
        guard let line = lines.first(where: { $0.id == lineID }),
              let product = line.matchingProduct(in: meals),
              let id = replaceIngredient(lineID: lineID, with: product),
              let index = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[index].copyVisiblePortion(from: line)
    }

    mutating func removeIngredient(_ id: UUID) {
        guard !isPackage, lines.count > 1, let index = lines.firstIndex(where: { $0.id == id }) else { return }
        ingredientLabels.removeValue(forKey: id)
        lines.remove(at: index)
        detachRecipe()
    }

    private mutating func detachRecipe() {
        if title == original?.name { title = "" }
        original = nil
        autoMatchedNames = nil
        lastCorrection = nil
        useCorrection = nil
        suggestions.removeAll()
    }

    init?(libraryMeal meal: PenFavoriteMeal) {
        guard meal.isValid else { return nil }
        if meal.food != nil {
            self.init(editing: meal, original: meal, calculatorGrams: meal.grams)
        } else {
            self.init(label: .init(), meals: [])
            restore(meal)
        }
    }

    /// A calculator draft may differ from the stored favorite, including when
    /// it is a completely new scan. Keep the saved snapshot for the Log guard.
    init?(editing meal: PenFavoriteMeal, original: PenFavoriteMeal?, calculatorGrams: Double? = nil) {
        guard let food = meal.food, food.calculatedGrams != nil,
              food.barcode == nil || food.parts.count == 1,
              original == nil || original?.id == meal.id else { return nil }
        self.init(label: .init(barcode: food.barcode), meals: [])
        if (food.packageAmount != nil || food.packageSource != nil), food.parts.count == 1 { isPackage = true }
        if food.parts.first?.photoItem != nil { isPackage = false }
        restore(meal)
        if isPackage {
            reopenedDeclaration = food.parts.first?.basis
            reopenedSource = food.packageSource ?? (original == nil ? nil : .saved)
            reopenedKind = food.sourceKind
            reopenedShared = food.sharedPackage == true
        }
        if let draft = meal.draftIngredients, draft.count == food.parts.count,
           draft.compactMap(\.part) == food.parts {
            lines = draft
        }
        self.original = original
        if original == nil { autoMatchedNames = nil }
        lastCorrection = nil
        // A diary copy has no library original. Offer the existing total only
        // while the same ingredients and quantities are still on screen.
        if let calculatorGrams, let portion, let total = portion.calculatedGrams,
           abs(calculatorGrams - total) > 0.000001 {
            editedParts = portion.parts
            lastCorrection = calculatorGrams
        }
    }

    // A changed serving may be saved as a copy. A barcode, however, has a
    // single library entry. Pinning it must leave the standard serving intact.
    var favoriteToPin: PenFavoriteMeal? {
        guard let original, let current = reviewedMeal() else { return nil }
        if let code = label.barcode, original.food?.barcode == code { return original }
        guard current.name == original.name, current.grams == original.grams,
              current.food?.parts == original.food?.parts else { return nil }
        return original
    }

    @MainActor mutating func toggleFavorite(in store: PenFavoriteMealStore) throws {
        guard var favorite = favoriteToPin, try store.meals().contains(favorite) else {
            throw CocoaError(.coderInvalidValue)
        }
        favorite.pinned = favorite.pinned != true
        try store.save(favorite)
        original = favorite
    }

    /// Saving a recipe is an explicit library-only action. Photo corrections
    /// still require a confirmed treatment, even after saving this draft.
    @MainActor mutating func saveDish(in store: PenFavoriteMealStore) throws {
        guard !isPackage, original == nil, lines.count > 1, let meal = reviewedMeal() else {
            throw CocoaError(.coderInvalidValue)
        }
        try saveRecipe(named: meal.name, in: store)
    }

    /// Only an explicit edit supplies a snapshot to replace. A copy always
    /// receives its own identity, even when only the quantities have changed.
    @MainActor mutating func saveRecipe(named name: String, replacing snapshot: PenFavoriteMeal? = nil,
                                       kind: TreatmentMealKind? = nil, split: Bool? = nil,
                                       in store: PenFavoriteMealStore) throws {
        guard let name = MealPlanMetadata.displayName(name) else { throw CocoaError(.coderInvalidValue) }
        guard var meal = reviewedMeal(), var food = meal.food else { throw CocoaError(.coderInvalidValue) }
        meal.name = name
        let current = try store.meals()
        if let snapshot {
            guard current.first(where: { $0.id == snapshot.id }) == snapshot,
                  snapshot.food?.barcode == food.barcode else { throw CocoaError(.coderInvalidValue) }
            meal.id = snapshot.id
        } else {
            meal.id = UUID()
            if let code = food.barcode, current.contains(where: { $0.food?.barcode == code }) {
                throw CocoaError(.coderInvalidValue)
            }
        }
        meal.kind = kind ?? snapshot?.kind ?? original?.kind ?? meal.kind
        meal.pinned = snapshot == nil ? true : snapshot?.pinned
        meal.splitPreference = split ?? snapshot?.splitPreference ?? original?.splitPreference
        if snapshot?.food?.parts == food.parts { meal.weighings = snapshot?.weighings }
        food.correctedGrams = food.calculatedGrams == meal.grams ? nil : meal.grams
        food.photoCorrections = snapshot?.food?.parts == food.parts ? snapshot?.food?.photoCorrections : nil
        // Renaming the favorite keeps the last logged portion separate from
        // the standard. Never carry it over to a different recipe or size.
        if let snapshot, let standard = snapshot.food, standard.parts == food.parts,
           standard.packageAmount == food.packageAmount, standard.correctedGrams == food.correctedGrams {
            meal.lastScan = snapshot.lastScan
        }
        meal.food = food
        try store.save(meal)
        original = meal
        title = name
        autoMatchedNames = isPackage ? nil : lines.map(\.name).sorted()
        lastCorrection = food.correctedGrams
        editedParts = nil
        useCorrection = lastCorrection == nil ? nil : true
    }

    var previousGrams: Double? {
        guard let previous = lastCorrection, previous > 0, previous <= 500,
              let portion, let prior = editedParts ?? original?.food?.parts else { return nil }
        if autoMatchedNames != nil {
            guard portion.parts.count == prior.count, Set(portion.parts) == Set(prior) else { return nil }
        } else if portion.parts != prior { return nil }
        return previous
    }

    static func validTotal(_ text: String) -> Bool {
        guard let value = FoodLine.number(text), (0.01...500).contains(value) else { return false }
        return (value * 100).rounded() / 100 == value
    }

    /// A manual correction belongs only to the exact reviewed ingredients.
    /// Changing even one quantity invalidates it through previousGrams.
    @discardableResult
    mutating func correctTotal(_ text: String) -> Bool {
        guard let portion, let calculated = portion.calculatedGrams,
              Self.validTotal(text), let value = FoodLine.number(text) else { return false }
        editedParts = portion.parts
        lastCorrection = value == calculated ? nil : value
        useCorrection = lastCorrection == nil ? nil : true
        return true
    }

    var mealCorrectionItems: [MealCorrectionItem] {
        guard !unresolved, !needsConfirmationOfCode else { return [] }
        return lines.map { line in
            let name = isPackage && line.name.isEmpty ? title : line.name
            return MealCorrectionItem(id: line.id, name: name, unit: line.unit)
        }
    }

    /// Validate again against the current draft. The relay can describe one
    /// change, but cannot supply a new declaration, a total or an insulin dose.
    @discardableResult
    mutating func applyMealChange(_ change: MealPhotoChange) -> Bool {
        guard !unresolved, !needsConfirmationOfCode,
              lines.filter({ $0.id == change.id }).count == 1,
              let index = lines.firstIndex(where: { $0.id == change.id }) else { return false }
        let line = lines[index]
        switch change.action {
        case "remove":
            guard !isPackage, lines.count > 1, change.value == nil,
                  change.unit == nil, change.name == nil else { return false }
            removeIngredient(change.id)
            return true
        case "variant":
            guard change.value == nil, change.unit == nil, let name = change.name,
                  FoodPackageProduct.validName(name), !FoodPackageProduct.sameName(name, line.name),
                  !isPackage || !FoodPackageProduct.sameName(name, title) else { return false }
            var replacement = FoodLine(photoID: line.id, product: name, basis: nil, unit: line.unit,
                                       origin: .manual, size: nil, visible: nil)
            replacement.revisedProduct = isPackage || line.isProduct
            if isPackage || lines.count == 1 {
                self = FoodReview(label: .init(), meals: [])
                fromPhoto = true
                title = ""
            }
            lines[index] = replacement
            ingredientLabels.removeValue(forKey: line.id)
            detachRecipe()
            return true
        case "set", "scale":
            let relative = change.action == "scale"
            let limit: Double = line.unit == .portion ? 99 : 5000
            guard let value = change.value, value.isFinite, value > 0, value <= (relative ? 10 : limit),
                  (value * 1000).rounded() / 1000 == value, change.name == nil,
                  change.unit == (relative ? nil : line.unit),
                  !line.confirmedWeight, !line.needsVariant, let basis = line.declaration else { return false }
            let useNet = isPackage ? !prefersServing : !line.servingOnly
            let current = FoodLine.number(line.quantity) ?? (useNet ? (isPackage ? package : line.productSize) : nil)
            let amount = relative ? (current ?? 0) * value : value
            guard amount > 0, amount <= limit, amount <= ((isPackage ? package : line.productSize) ?? limit),
                  basis.grams(for: amount) != nil else { return false }
            var candidate = self
            candidate.lines[index].changeMealPortion(to: amount, relative: relative)
            guard candidate.lines[index].part != nil,
                  !candidate.lines.allSatisfy({ $0.part != nil }) || candidate.portion != nil else { return false }
            candidate.useCorrection = nil
            candidate.lastCorrection = nil
            candidate.editedParts = nil
            self = candidate
            return true
        default: return false
        }
    }

    // Handle a small set of unambiguous corrections locally. Dictation is a
    // keyboard input method; this parser never records or transmits anything.
    @discardableResult
    mutating func correctFood(_ text: String) -> Bool {
        guard !unresolved, !needsConfirmationOfCode else { return false }
        var words = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
            .split(whereSeparator: \.isWhitespace).map(String.init)
        let drinking = words.starts(with: ["jeg", "drikker"])
        if drinking || words.starts(with: ["jeg", "spiser"]) { words.removeFirst(2) }
        let variants = lines.compactMap { line -> MealPhotoChange? in
            guard line.isProduct || isPackage, let name = FoodPackageProduct.variantName(
                isPackage ? (label.product?.name ?? title) : line.name, replacingWith: text) else { return nil }
            return .init(id: line.id, action: "variant", value: nil, unit: nil, name: name)
        }
        if variants.count == 1, let variant = variants.first { return applyMealChange(variant) }
        if words.starts(with: ["det", "er"]) { words.removeFirst(2) }
        if words.first == "kun" { words.removeFirst() }
        let describesWeight = words.starts(with: ["den", "vejer"]) || words.starts(with: ["det", "vejer"])
        if describesWeight {
            guard lines.count == 1, !isPackage, !lines[0].isProduct, lines[0].matchesReference,
                  !lines[0].isPartialFruit else { return false }
            words.removeFirst(2)
        }
        // Dictation and typed entries can place the unit next to the number.
        if let token = words.first, let suffix = ["gram", "ml", "g"].first(where: { token.hasSuffix($0) }) {
            let number = String(token.dropLast(suffix.count))
            if FoodLine.number(number) != nil { words.replaceSubrange(0..<1, with: [number, suffix]) }
        }
        if describesWeight && (words.count != 2 || !["g", "gram"].contains(words[1])) { return false }
        let half = words.first == "halvdelen" || words.first == "½"
        let explicit = words.count >= 2 && ["gram", "g", "ml"].contains(words[1])
        if half || explicit {
            let prefix = half ? (words.dropFirst().first == "af" ? 2 : 1) : 2
            let target = words.dropFirst(prefix).joined(separator: " ")
            let matches = mealCorrectionItems.filter { item in
                if drinking && item.unit != .ml { return false }
                if explicit && item.unit != (words[1] == "ml" ? .ml : .g) { return false }
                if target.isEmpty { return true }
                if FoodPackageProduct.sameName(item.name, target) { return true }
                let names = item.name.lowercased().split { !$0.isLetter }
                if ["juicen", "juice"].contains(target), names.contains(where: { $0.hasSuffix("juice") }) { return true }
                guard let ref = FoodReference.lookup(target) else { return false }
                return FoodReference.lookup(item.name)?.foodID == ref.foodID
            }
            guard matches.count == 1, let match = matches.first else { return false }
            let unit: FoodBasis.Unit? = half ? nil : (words[1] == "ml" ? .ml : .g)
            return applyMealChange(.init(id: match.id, action: half ? "scale" : "set",
                                         value: half ? 0.5 : FoodLine.number(words[0]), unit: unit, name: nil))
        }
        guard !isPackage else { return false }
        let selection: String
        switch words {
        case ["en", "skive"], ["én", "skive"], ["1", "skive"]: selection = "1 skive"
        case ["to", "skiver"], ["2", "skiver"]: selection = "2 skiver"
        default: return false
        }
        let matches = lines.indices.filter { index in
            lines[index].servingChoices.contains { $0.0 == selection }
        }
        guard matches.count == 1, let index = matches.first, !lines[index].weightConflict,
              !lines[index].confirmedWeight, lines[index].scaleGrams == nil,
              let choice = lines[index].servingChoices.first(where: { $0.0 == selection }) else { return false }
        lines[index].chooseServing(choice.1)
        return lines[index].selectedServing == selection
    }

    private var editedParts: [FoodPortion.Part]?
    private var autoMatchedNames: [String]?
    private var originalPhotoLines: [FoodLine]?
    private var singlePhotoItem: FoodPlateItem?
    private var singleVolumeML: Double?

    var untouchedPhoto: Bool {
        fromPhoto && !isPackage && useCorrection == nil && originalPhotoLines == lines &&
            title == (original?.name ?? "")
    }

    /// One reversible change. Keep the two drafts off the SwiftUI view's stack.
    /// Typing several digits into the same field is a single edit.
    final class EditHistory {
        private let current: FoodReview
        let previous: FoodReview?
        private let typingID: UUID?

        init(_ current: FoodReview, previous: FoodReview? = nil, typingID: UUID? = nil) {
            self.current = current
            self.previous = previous
            self.typingID = typingID
        }

        func recording(_ next: FoodReview, typing: Bool) -> EditHistory {
            guard current.lines != next.lines || current.title != next.title ||
                current.useCorrection != next.useCorrection || current.lastCorrection != next.lastCorrection
            else { return self }
            var field: UUID?
            if typing, current.lines.map(\.id) == next.lines.map(\.id) {
                let changed = next.lines.indices.filter { current.lines[$0].quantity != next.lines[$0].quantity }
                if changed.count == 1, let index = changed.first { field = next.lines[index].id }
            }
            let before = field != nil && field == typingID ? previous : current
            return EditHistory(next, previous: before, typingID: field)
        }

        func finishedTyping() -> EditHistory {
            typingID == nil ? self : EditHistory(current, previous: previous)
        }
    }

    /// Ephemeral undo for a deliberate switch to a saved serving. Never undo
    /// over a later edit or carry a suggestion into an unrelated draft.
    final class PhotoSwap {
        private let photo: FoodReview
        let saved: FoodReview

        init?(photo: FoodReview, dish: PenFavoriteMeal) {
            guard photo.untouchedPhoto, dish.food?.barcode == nil,
                  let saved = FoodReview(libraryMeal: dish) else { return nil }
            self.photo = photo
            self.saved = saved
        }

        func undo(from current: FoodReview) -> FoodReview? {
            guard current.original == saved.original, current.lines == saved.lines,
                  current.title == saved.title, current.useCorrection == saved.useCorrection else { return nil }
            return photo
        }
    }

    var photoAlternatives: [FoodReference] {
        guard untouchedPhoto, original == nil, lines.count <= 2 else { return [] }
        return FoodReference.alternatives(for: lines.map(\.name))
    }

    // Both the inline buttons and the search sheet must take the same path.
    // Frida's long name can differ from our short name for the very same food.
    mutating func selectFood(_ ref: FoodReference, lineID: UUID, meals: [PenFavoriteMeal]) {
        if lines.count == 1, lines.first?.id == lineID, let option = photoAlternatives.first(where: {
            $0.foodID == ref.foodID && $0.carbsPer100g == ref.carbsPer100g
        }) {
            choosePhotoAlternative(option, meals: meals)
        } else {
            replaceFood(lineID: lineID, with: ref)
        }
    }

    mutating func replaceFood(lineID: UUID, with reference: FoodReference) {
        guard !isPackage, let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        let before = lines[index]
        // Selecting the current item again must not discard an edited portion.
        if before.savedBasis, before.usesReference, before.name == reference.name,
           before.declaration == FoodBasis(carbs: reference.carbsPer100g, amount: 100, unit: .g) { return }
        lines[index].useReference(reference)
        if before.name != lines[index].name || before.part?.basis != lines[index].part?.basis {
            detachRecipe()
        }
    }

    func breadOptions(for line: FoodLine) -> [FoodReference] {
        guard fromPhoto, !isPackage, line.needsFoodChoice, line.photoLabel == line.name,
              !lines.contains(where: { other in
                  other.id != line.id && (FoodReference.lookup(other.name)?.breadComparison(1) != nil ||
                      !FoodReference.baseChoices(for: other.name).isEmpty ||
                      FoodReference.ingredientChoices(other.name).contains { $0.breadComparison(1) != nil })
              }) else { return [] }
        return FoodReference.baseChoices(for: line.name)
    }

    /// An open sandwich has no single Frida entry. Replace only this line,
    /// discarding the weight of the entire dish, even if it was manually typed.
    mutating func chooseBread(lineID: UUID, reference: FoodReference, slices: Int) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }),
              breadOptions(for: lines[index]).contains(reference),
              (1...2).contains(slices), let serving = reference.breadComparison(slices) else { return }
        var bread = FoodLine(ingredient: reference)
        bread.chooseServing(serving.grams)
        guard bread.part != nil else { return }
        let dishName = lines[index].name
        detachRecipe()
        if title.isEmpty { title = dishName.prefix(1).uppercased() + dishName.dropFirst() }
        ingredientLabels.removeValue(forKey: lineID)
        lines[index] = bread
    }

    /// Reuse the same matching and portion recall as a correctly recognized photo.
    /// A user's clarification is never a new measurement or a log operation.
    mutating func choosePhotoAlternative(_ reference: FoodReference, meals: [PenFavoriteMeal]) {
        guard photoAlternatives.contains(reference) else { return }
        // Preserve the original shot across a variant choice. Two labels merged
        // by the user have no reliable joint mass, so discard both estimates.
        let firstLabel = singlePhotoItem?.name
        var item = singlePhotoItem ?? FoodPlateItem(name: reference.name)
        if lines.count != 1 || !lines[0].acceptsPhotoWeight(for: reference) {
            item.imagePortion = nil
            item.portionDisagreement = false
        }
        if let prior = FoodReference.lookup(item.name), prior.foodID != reference.foodID,
           FoodPieceGuide.guide(for: prior.foodID) != nil || FoodPieceGuide.guide(for: reference.foodID) != nil {
            item.estimatedGrams = nil
            item.count = nil
            item.isolatedOnFlatSurface = false
        }
        item.name = reference.name
        item.needsIdentityChoice = false
        item.alternativeNames = []
        item.matchedName = nil
        self = FoodReview(label: label, meals: meals, items: [item], volumeML: singleVolumeML)
        if let firstLabel, firstLabel != reference.name {
            lines[0].photoLabel = firstLabel
            lines[0].chosenFoodID = reference.foodID
        }
    }

    /// Recall can reorder actual candidates, never invent a candidate or supply grams.
    static func rankedChoices(_ options: [FoodReference], label: String?, dishes: [PenFavoriteMeal]) -> [FoodReference] {
        var seen = Set<Int>()
        var unique = options.filter { seen.insert($0.foodID).inserted }
        guard unique.count > 1, let label else { return unique }
        let saved = Set(dishes.compactMap { $0.scanFood?.photoCorrections?[label.lowercased()] })
        guard saved.count == 1, let index = unique.firstIndex(where: { saved.contains($0.foodID) }) else { return unique }
        let preferred = unique.remove(at: index)
        unique.insert(preferred, at: 0)
        return unique
    }

    /// A named front without a code may suggest a serving only when the new
    /// declaration, unit and pack size already agree with one local product.
    /// A name alone never supplies nutrition or links a different barcode.
    private static func matchingPackage(_ label: FoodLabelRead, in meals: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        if let code = label.barcode { return FoodPortion.product(code, in: meals) }
        guard !label.ambiguous, !label.isDeclarationRetake, let product = label.product, product.valid,
              product.name.split(whereSeparator: \.isWhitespace).count >= 2,
              let basis = label.basis, product.basis == basis, let amount = label.packageAmount else { return nil }
        let matches = meals.filter { meal in
            guard meal.isValid, FoodPackageProduct.sameName(meal.name, product.name),
                  let food = meal.food, food.barcode == nil, food.packageAmount == amount,
                  food.parts.count == 1, food.parts.first?.basis == basis, food.correctedGrams == nil,
                  food.calculatedGrams == meal.grams,
                  let latest = meal.scanFood, latest.parts.first?.basis == basis,
                  latest.packageAmount == amount, latest.correctedGrams == nil else { return false }
            return true
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// Only the sole isolated food is eligible for a depth measurement.
    /// A declaration read from a mixed photo cannot identify one of several
    /// packages by position. In particular, never attach it to the whole dish.
    init(label input: FoodLabelRead, meals: [PenFavoriteMeal], entries: [MealPhotoEntry], depth: FoodDepthMeasurement?) {
        let foods = entries.compactMap(\.food)
        let products = entries.compactMap(\.product)
        guard (1...8).contains(entries.count), Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ ($0.food == nil) != ($0.product == nil) && $0.product?.valid != false }),
              input.sharingBlock == nil else {
            self.init(label: .init(), meals: [])
            return
        }
        let isolated = entries.count == 1 && foods.first?.isolatedOnFlatSurface == true &&
            foods.first?.needsIdentityChoice == false && foods.first?.isPartialFruit == false &&
            (foods.first?.count ?? 1) == 1
        let measured = isolated && depth.map { $0.moundML.isFinite && $0.moundML > 0 } == true
        let plateOnly = products.isEmpty
        self.init(label: plateOnly ? input : .init(), meals: meals, items: foods,
                  volumeML: measured ? depth?.moundML : nil, wholeFruitML: measured ? depth?.wholeFruitML : nil,
                  matchWholeMeal: plateOnly)
        guard !isPackage else { return }
        // Verify the legacy plate mapper retained a one-to-one relationship
        // before restoring the response order and assigning correction IDs.
        guard foods.isEmpty || (lines.count == foods.count && zip(lines, foods).allSatisfy({ row, food in
            row.photoLabel == food.name || (food.name == "Vælg madvare" && row.name == food.name)
        })) else {
            self = FoodReview(label: .init(), meals: [])
            return
        }
        let foodLines = lines
        lines = []
        fromPhoto = true
        var index = 0
        for entry in entries {
            if let product = entry.product {
                let local = products.count == 1 ? input : FoodLabelRead()
                let front = local.combining(product).checkingFront(in: meals)
                let unique = products.filter { FoodPackageProduct.compatibleName($0.name, product.name) }.count == 1
                let item = Self.reviewProduct(product, id: entry.id, front: front, meals: meals, suggestPrevious: unique)
                lines.append(item.line)
                if entries.count == 1 {
                    label = front
                    if let saved = item.saved {
                        original = saved
                        title = saved.name
                        autoMatchedNames = [item.line.name]
                    }
                }
            } else {
                var line = foodLines[index]
                line.prepareMealItem(id: entry.id, zeroCandidate: entries.count > 1 ? entry.food : nil)
                lines.append(line)
                index += 1
            }
        }
        originalPhotoLines = lines
    }

    private static func reviewProduct(_ product: FoodPackageProduct, id: UUID,
                                      front: FoodLabelRead, meals: [PenFavoriteMeal], suggestPrevious: Bool = false)
        -> (line: FoodLine, saved: PenFavoriteMeal?) {
        let name = product.name.isEmpty ? "Vare fra etiket" : product.name
        let conflict = front.frontConflict
        let variant = conflict == .unknownVariant || conflict == .variantConflict
        guard product.panel != nil, !front.ambiguous, !front.productConflict, conflict == nil,
              product.lookupReason != .unclear else {
            return (.init(photoID: id, product: name, basis: nil, unit: product.unit,
                          origin: .manual, size: nil, visible: nil, variant: variant), nil)
        }
        let saved = front.savedFrontMatch(in: meals)
        let size = front.suggestedPack?.amount ?? product.amount ?? saved?.food?.packageAmount
        let basis: FoodBasis?
        let origin: FoodPortion.PackageSource
        if let confirmed = saved?.food?.parts.first?.basis {
            basis = confirmed
            origin = .saved
        } else if let read = front.basis {
            basis = read
            origin = product.sourceURL == nil || front.evidence != nil ? .panel : .product
        } else if let estimate = product.estimatedCarbsPer100, let unit = product.unit,
                  front.evidence == nil, product.panel == "absent" {
            basis = FoodBasis(carbs: estimate, amount: 100, unit: unit)
            origin = .estimate
        } else {
            basis = nil
            origin = .manual
        }
        var line = FoodLine(photoID: id, product: name, basis: basis, unit: product.unit, origin: origin,
                            size: size, visible: product.consumedAmount, evidence: product,
                            sharedPackage: saved?.food?.sharedPackage == true || saved?.scanFood?.sharedPackage == true)
        // Legacy mixed replies have no serving context. Keep their visible
        // choice and do not silently substitute a saved amount.
        if suggestPrevious, let kind = product.serving?.kind, kind != .unclear,
           product.consumedAmount == nil, let size, let basis,
           let food = saved?.scanFood, food.parts.count == 1, food.packageAmount == size,
           let recent = food.parts.first, recent.canSuggestQuantity, food.correctedGrams == nil,
           recent.basis.isEquivalent(to: basis), recent.quantity > 0, recent.quantity <= size,
           !line.servingOnly || recent.quantity < size {
            line.chooseProductAmount(recent.quantity, source: .previous)
        }
        return (line, saved)
    }

    /// Only a new variant or a one-use retry may replace an existing product.
    /// No re-interpretation of an old barcode, serving or previous approval.
    mutating func resolveLookup(id: UUID, product: FoodPackageProduct, meals: [PenFavoriteMeal]) -> Bool {
        guard let index = lines.firstIndex(where: { $0.id == id }), product.valid, product.panel == "absent",
              product.consumedAmount == nil, product.estimatedCarbsPer100 == nil else { return false }
        let old = lines[index]
        guard old.isProduct, old.revisedProduct || old.productEvidence?.lookupToken != nil,
              FoodPackageProduct.compatibleName(old.name, product.name),
              product.unit == old.unit || old.declaration == nil && old.productSize == nil,
              old.productSize == nil || product.amount == nil || product.amount == old.productSize,
              product.sourceURL != nil && product.sourceKind != nil && product.basis != nil else { return false }
        let product = product.rechecking(old.revisedProduct ? nil : old.productEvidence)
        var front = FoodLabelRead()
        if let size = old.productSize { front.packMarks.insert(.init(amount: size, unit: old.unit)) }
        if !old.revisedProduct, lines.count == 1 {
            front.barcode = label.barcode
            front.variantMarks = label.variantMarks
        }
        front = front.combining(product).checkingFront(in: meals)
        guard front.frontConflict == nil, !front.ambiguous, !front.productConflict else { return false }
        var item = Self.reviewProduct(product, id: id, front: front, meals: meals)
        guard let basis = item.line.declaration else { return false }
        if let amount = FoodLine.number(old.quantity) {
            guard basis.unit == old.unit, amount <= (item.line.productSize ?? 5000),
                  basis.grams(for: amount) != nil else { return false }
            item.line.carryPortion(from: old)
        }
        detachRecipe()
        lines[index] = item.line
        if lines.count == 1 {
            label = front
            original = item.saved
            title = item.saved?.name ?? product.name
        }
        return true
    }

    /// A second photograph contributes only this row's verified declaration.
    /// Do not transfer a different unit, variant or any meal-level barcode.
    @discardableResult
    mutating func resolveProduct(id: UUID, label read: FoodLabelRead) -> Bool {
        guard let index = lines.firstIndex(where: { $0.id == id }), lines[index].isProduct,
              !read.ambiguous, !read.productConflict, read.frontConflict == nil,
              read.product?.sourceURL == nil, read.product?.valid != false,
              let basis = read.basis, basis.unit != .portion, basis.amount == 100,
              (0...100).contains(basis.carbs) else { return false }
        let old = lines[index]
        if let name = read.product?.name, !name.isEmpty, !FoodPackageProduct.sameName(name, old.name) { return false }
        if let known = old.productSize, let incoming = read.packageAmount, known != incoming { return false }
        if old.declaration != nil || old.productSize != nil || !old.quantity.isEmpty, basis.unit != old.unit { return false }
        if let code = label.barcode, let scanned = read.barcode, code != scanned { return false }
        let size = read.packageAmount ?? old.productSize
        var replacement = FoodLine(photoID: id, product: old.name, basis: basis, unit: basis.unit,
                                   origin: .panel, size: size, visible: nil, sharedPackage: old.servingOnly)
        if !old.quantity.isEmpty {
            guard let amount = FoodLine.number(old.quantity), basis.grams(for: amount) != nil,
                  size.map({ amount <= $0 }) ?? true else { return false }
            replacement.carryPortion(from: old)
        }
        lines[index] = replacement
        if lines.count == 1 {
            // A second photo must not introduce another barcode implicitly.
            let verifiedCode = label.barcode == read.barcode ? read.barcode : nil
            label = read
            label.barcode = verifiedCode
        }
        ingredientLabels.removeValue(forKey: id)
        detachRecipe()
        return true
    }

    init(label input: FoodLabelRead, meals: [PenFavoriteMeal], items: [FoodPlateItem] = [],
         volumeML: Double? = nil, wholeFruitML: Double? = nil, matchWholeMeal: Bool = true) {
        waterFront = WaterFront.suggestion(for: input, items: items, meals: meals)
        let label = input.checkingFront(in: meals)
        self.label = label
        isPackage = label.isPackage
        if let known = Self.matchingPackage(label, in: meals), let saved = known.food,
           let first = saved.parts.first, first.aiNutrition != true,
           let latest = known.scanFood, let recent = latest.parts.first, recent.aiNutrition != true {
            // The displayed favorite is always the baseline. A prior scan may
            // contribute a serving shortcut only for a compatible declaration.
            restore(known)
            lines[0].quantity = ""
            lastCorrection = nil
            let sameBasis = recent.basis.isEquivalent(to: first.basis)
            let sameSize = latest.packageAmount == saved.packageAmount
            let currentUnit = label.basis?.unit ?? label.product?.unit
            unresolved = label.ambiguous || label.productConflict || label.contradicts(known) ||
                (label.basis.map { !$0.isEquivalent(to: first.basis) } ?? false) ||
                (currentUnit.map { $0 != first.basis.unit } ?? false) ||
                (label.packageAmount.map { amount in saved.packageAmount.map { $0 != amount } ?? false } ?? false) ||
                (!sameBasis && label.basis == nil) || (!sameSize && label.packageAmount == nil)
            if !unresolved, saved.packageAmount == nil, let amount = label.packageAmount, currentUnit == first.basis.unit {
                packageText = PenDoseDisplayFormatter.profileInput(amount)
            }
            // An explicit choice in the editor may recall the amount, then
            // ask which total to use. Quick actions still exclude corrections.
            if !unresolved, sameBasis, sameSize, recent.canSuggestQuantity,
               !prefersServing || recent.quantity < (saved.packageAmount ?? .infinity) {
                previousPackagePortion = recent
                lastCorrection = latest.correctedGrams
                editedParts = latest.parts
            }
            if label.basis == nil { recalledDeclaration = first.basis }
        } else if isPackage {
            title = label.product?.name ?? label.savedFrontName ?? ""
            useLabel()
        } else {
            fromPhoto = !items.isEmpty
            if items.count == 1 {
                singlePhotoItem = items.first
                singleVolumeML = items.first?.isolatedOnFlatSurface == true ? volumeML : nil
            }
            // An ingredient match must not replace a mixed plate with a single food.
            let names = items.map { $0.name.lowercased() }.sorted()
            for meal in meals where matchWholeMeal && !items.isEmpty && meal.food?.barcode == nil {
                let parts = meal.food?.parts.map { $0.name.lowercased() }.sorted()
                if (items.count == 1 && (items.first?.matchedName == meal.name || names.first == meal.name.lowercased())) ||
                    parts == names {
                    suggestions.insert(meal.id)
                }
            }
            let references = items.map { item -> FoodReference? in
                guard !item.needsIdentityChoice else { return nil }
                // A plain-water alias must not silently supply a zero line in
                // a mixed meal when the photo also suggests a different drink.
                if FoodReference.isSparklingWaterName(item.name),
                   label.otherDrinkMark || !label.variantMarks.isEmpty || item.possibleExtra ||
                   !item.alternativeNames.isEmpty || (item.aiCarbsPer100g ?? 0) != 0 { return nil }
                return FoodReference.lookup(item.name)
            }
            // Frida's short and full labels may have different spellings.
            // Identity is the food ID. Reuse still requires the exact basis.
            let keys = references.compactMap { $0?.foodID }
            let distinct = Set(keys)
            // Match the entire plate once, never graft a favorite onto one ingredient.
            // Keep a previously corrected declaration behind the explicit saved-dish button.
            if matchWholeMeal, !items.isEmpty, distinct.count == items.count {
                let matches = meals.filter { meal in
                    guard let food = meal.scanFood, food.barcode == nil, food.calculatedGrams != nil,
                          food.parts.count == items.count else { return false }
                    return food.parts.compactMap { FoodReference.lookup($0.name)?.foodID }.sorted() == keys.sorted()
                }
                suggestions.formUnion(matches.map(\.id))
                if matches.count == 1, let meal = matches.first, let food = meal.scanFood,
                   food.parts.allSatisfy({ part in
                       guard part.aiNutrition != true, let ref = FoodReference.lookup(part.name) else { return false }
                       return part.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g)
                   }) {
                    original = meal
                    title = meal.name
                    lastCorrection = food.correctedGrams
                    editedParts = food.parts
                    autoMatchedNames = food.parts.map(\.name).sorted()
                    suggestions.remove(meal.id)
                }
            }
            let priorParts = original?.scanFood?.parts ?? []
            // A saved ingredient may reappear with different sides. Reuse only
            // an unambiguous quantity with the exact same preparation and basis.
            var savedWeights = [Int: Set<Double>]()
            if original == nil, !keys.isEmpty {
                for meal in meals {
                    guard let food = meal.scanFood, food.barcode == nil, food.correctedGrams == nil,
                          food.calculatedGrams != nil else { continue }
                    for part in food.parts where part.canSuggestQuantity && part.photoItem?.productSource == nil {
                        guard let ref = FoodReference.lookup(part.name), distinct.contains(ref.foodID),
                              part.basis == FoodBasis(carbs: ref.carbsPer100g, amount: 100, unit: .g),
                              (1...1000).contains(part.quantity) else { continue }
                        savedWeights[ref.foodID, default: []].insert(part.quantity)
                    }
                }
            }
            lines = zip(items, references).map { item, ref in
                guard let ref else { return FoodLine(unmatched: item) }
                guard keys.filter({ $0 == ref.foodID }).count == 1 else { return FoodLine(name: item.name) }
                if item.isSharedStock { return FoodLine(ingredient: ref, addedByHand: false) }
                let prior = priorParts.first { FoodReference.lookup($0.name)?.foodID == ref.foodID }
                let weights = savedWeights[ref.foodID]
                // Only a comparison, never a default for a partly visible item.
                let comparison = item.isPartialFruit && prior?.source == .photo ? prior?.quantity : nil
                // The trial's bulk densities are not validated for normal meal suggestions.
                let isolated = items.count == 1 && item.isolatedOnFlatSurface && !ref.cookedBulk
                return FoodLine(reference: ref, prior: prior,
                                volumeML: isolated ? volumeML : nil,
                                estimatedGrams: item.estimatedGrams, count: item.count,
                                savedAlternative: weights?.count == 1 ? weights?.first : comparison)
            }
            let samples = meals.flatMap { $0.weighings ?? [] }
            for (index, item) in items.enumerated() {
                if item.isPartialFruit { lines[index].reviewFruitPieces() }
                if !item.isSharedStock {
                    lines[index].preparePhoto(item, scale: items.count == 1 ? label.scaleGrams : nil, samples: samples)
                }
                if items.count == 1, references[index]?.foodID == 2 {
                    let apple = WholeAppleEstimate(item: item, moundML: volumeML, wholeFruitML: wholeFruitML)
                    lines[index].compareAppleDepth(apple, image: item.imagePortion)
                }
                lines[index].thumbnail = item.thumbnail
                if item.name != "Vælg madvare" { lines[index].photoLabel = item.name }
                var ids = Set<Int>()
                lines[index].visualChoices = item.alternativeNames.compactMap(FoodReference.lookup).filter {
                    ids.insert($0.foodID).inserted && $0.foodID != references[index]?.foodID
                }
            }
            if lines.isEmpty { lines = [FoodLine()] }
            if fromPhoto { originalPhotoLines = lines }
        }
    }

    mutating func restore(_ meal: PenFavoriteMeal) {
        previousPackagePortion = nil
        recalledDeclaration = nil
        ingredientLabels.removeAll()
        editedParts = nil
        originalPhotoLines = nil
        singlePhotoItem = nil
        singleVolumeML = nil
        autoMatchedNames = nil
        original = meal
        useCorrection = nil
        title = meal.name
        lastCorrection = meal.food?.correctedGrams
        if let food = meal.food, food.calculatedGrams != nil {
            lines = food.parts.map(FoodLine.init)
            // A label without an EAN formerly kept its name only on the meal.
            if food.barcode == nil, lines.count == 1, lines[0].name.isEmpty { lines[0].name = meal.name }
            packageUnit = food.parts.first?.basis.unit
            packageText = food.packageAmount.map(PenDoseDisplayFormatter.profileInput) ?? ""
        } else {
            lines = [FoodLine(name: meal.name, basis: .init(carbs: meal.grams, amount: 1, unit: .portion), quantity: 1)]
        }
        if !isPackage { autoMatchedNames = lines.map(\.name).sorted() }
        suggestions = []
    }

    /// Only the product-identity field calls this. Naming a favorite or
    /// describing a previously anonymous label must not discard its contents.
    mutating func editPackageName(_ value: String) {
        let clean = FoodPackageProduct.cleanName(value)
        if isPackage, !title.isEmpty, !unresolved, !needsConfirmationOfCode,
           clean.caseInsensitiveCompare(FoodPackageProduct.cleanName(title)) != .orderedSame,
           original != nil || label.product != nil || label.savedFrontName != nil || reopenedDeclaration != nil {
            let unit = lines.first?.unit
            self = FoodReview(label: .init(), meals: [])
            isPackage = true
            selectDeclaration(nil, size: nil, saved: false)
            if let unit { lines[0].unit = unit; packageUnit = unit }
        }
        title = value
    }

    mutating func checkIdentity() {
        guard let autoMatchedNames, let original,
              lines.map(\.name).sorted() != autoMatchedNames || title != original.name else { return }
        detachRecipe()
    }

    mutating func choosePreviousPackagePortion() {
        guard let previousPackagePortion, isPackage, !unresolved, !needsConfirmationOfCode,
              lines.count == 1, lines[0].quantity.isEmpty,
              lines[0].declaration == previousPackagePortion.basis else { return }
        lines[0] = FoodLine(previousPackagePortion)
    }

    mutating func confirmPanel() {
        guard !needsConfirmationOfCode, let proposal = label.panelToConfirm else { return }
        label.basis = proposal
        label.packageAmount = label.product?.amount
        label.ambiguous = false
        useLabel()
    }

    mutating func useSavedDeclaration() {
        guard isPackage, !needsConfirmationOfCode, let saved = original?.food,
              saved.parts.count == 1, let part = saved.parts.first, part.aiNutrition != true else { return }
        selectDeclaration(part.basis, size: saved.packageAmount, saved: true)
    }

    mutating func usePreviousDeclaration() {
        guard isPackage, !needsConfirmationOfCode, let basis = previousDeclaration else { return }
        selectDeclaration(basis, size: original?.scanFood?.packageAmount, saved: true)
    }

    mutating func useLabel() {
        selectDeclaration(label.basis, size: label.packageAmount, saved: false)
    }

    private mutating func selectDeclaration(_ basis: FoodBasis?, size: Double?, saved: Bool) {
        previousPackagePortion = nil
        reopenedDeclaration = nil
        reopenedSource = nil
        reopenedKind = nil
        reopenedShared = false
        recalledDeclaration = saved ? basis : nil
        // A different declaration must never inherit a prior portion, unit or total.
        var line = FoodLine(basis: basis)
        if basis == nil { line.unit = label.ambiguous ? .g : (label.product?.unit ?? .g); line.per = "100" }
        lines = [line]
        packageUnit = line.unit
        packageText = size.map(PenDoseDisplayFormatter.profileInput) ?? ""
        lastCorrection = nil
        editedParts = nil
        useCorrection = nil
        unresolved = false
    }

    var package: Double? {
        guard isPackage, let unit = lines.first?.unit, unit == packageUnit,
              let value = FoodLine.number(packageText), value > 0, value <= 100_000 else { return nil }
        return value
    }

    /// A disagreement follows the evidence, including in an expanded meal.
    /// A correction, another photo or a re-lookup cannot borrow the check.
    struct NutritionCheck: Equatable {
        let id: UUID
        let evidence: FoodPackageProduct
        let basis: FoodBasis
    }
    private var confirmedNutrition = [UUID: NutritionCheck]()
    private func pendingNutrition(for line: FoodLine) -> NutritionCheck? {
        guard let evidence = line.productEvidence ?? (isPackage ? label.product : nil),
              evidence.checkNutrition == true, let basis = line.declaration, let table = evidence.basis,
              basis.isEquivalent(to: table) else { return nil }
        let check = NutritionCheck(id: line.id, evidence: evidence, basis: basis)
        return confirmedNutrition[check.id] == check ? nil : check
    }
    var pendingNutrition: NutritionCheck? {
        for line in lines {
            if let check = pendingNutrition(for: line) { return check }
        }
        return nil
    }

    mutating func confirmNutrition(_ check: NutritionCheck) {
        guard pendingNutrition == check else { return }
        confirmedNutrition[check.id] = check
    }

    var portion: FoodPortion? {
        guard !unresolved, !needsConfirmationOfCode, pendingNutrition == nil,
              !isPackage || packageText.isEmpty || package != nil else { return nil }
        let code = isPackage || (lines.count == 1 && lines[0].isProduct && lines[0].photoItem?.productSource != .manual)
            ? label.barcode : nil
        var result = FoodLine.portion(lines, code: code, package: package)
        if prefersServing { result?.sharedPackage = true }
        result?.packageSource = packageSource
        if packageSource == .product { result?.sourceKind = reopenedKind ?? label.product?.sourceKind }
        if !isPackage, lines.count == 1, let line = lines.first, line.isProduct {
            result?.packageAmount = line.productSize
            result?.packageSource = line.photoItem?.productSource
            result?.sourceKind = line.photoItem?.sourceKind
        }
        return result
    }

    var missingInputTitle: String {
        if previousGrams != nil && useCorrection == nil { return "Vælg total" }
        return portion == nil ? "Kontrollér mængderne" : "Angiv navn"
    }

    private var ingredientNames: String {
        lines.map(\.servingName).filter { !$0.isEmpty }.joined(separator: lines.count == 2 ? " + " : ", ")
    }

    func reviewedMeal(forCalculator: Bool = false) -> PenFavoriteMeal? {
        if let autoMatchedNames, lines.map(\.name).sorted() != autoMatchedNames || title != original?.name {
            var copy = self
            copy.checkIdentity()
            guard copy.autoMatchedNames == nil else { return nil }
            return copy.reviewedMeal(forCalculator: forCalculator)
        }
        guard let portion, var grams = portion.calculatedGrams else { return nil }
        if let previous = previousGrams {
            guard let useCorrection else { return nil }
            if useCorrection { grams = previous }
        }
        let custom = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = !isPackage && lines.first?.isProduct == true && !ingredientNames.isEmpty
            ? ingredientNames
            : label.barcode.map { "Vare · " + $0 } ?? (isPackage && ingredientNames.isEmpty ? "Vare fra etiket" : ingredientNames)
        let name = String((custom.isEmpty ? fallback : custom).prefix(90))
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var meal = PenFavoriteMeal(id: original?.id ?? UUID(), name: name, grams: grams, kind: original?.kind ?? .normal,
                                   food: portion, splitPreference: original?.splitPreference)
        if forCalculator, !isPackage {
            meal.draftIngredients = lines.map { line in
                var draft = line
                draft.thumbnail = nil
                return draft
            }
        }
        return meal
    }
}
