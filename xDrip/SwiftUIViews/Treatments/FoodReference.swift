import Foundation

/// Local, editable starting points for a photo draft. No image-model item count
/// enters the calculation. The starter weights are UI defaults for the whole
/// serving, not measured weights, dietary guidance or data supplied by DTU.
struct FoodReference: Hashable, Sendable {
    let name: String
    let carbsPer100g: Double
    let standardGrams: Double
    let gramsPerMilliliter: Double?
    let foodID: Int
    var catalogOnly = false
    // A cooked bulk density includes spaces between pieces. A solid tissue
    // density or a dry ingredient table cannot stand in for it.
    var cookedBulk = false

    var usesPeeledCitrusWeight: Bool {
        [70, 560, 1856, 1585, 21, 464].contains(foodID)
    }

    /// Only compare against the existing single-slice / single-roll defaults.
    /// A count must never multiply an estimated total, or pieces of a cut food.
    func breadComparison(_ count: Int?) -> (label: String, grams: Double)? {
        guard let count, (1...8).contains(count), !catalogOnly else { return nil }
        let noun: String
        switch foodID {
        case 646, 1670, 1671, 413: noun = count == 1 ? "skive" : "skiver"
        case 838, 1014, 1047, 1063: noun = "stk."
        default: return nil
        }
        return ("\(count) \(noun)", standardGrams * Double(count))
    }

    // Adapted from M. Langwagen, J. Jakobsen, T. Christensen and A. Poulsen,
    // The Danish Food Composition Database, Frida 5.5 (November 2025),
    // National Food Institute, DTU. https://doi.org/10.11583/DTU.29500682
    // Frida_5.5_Dataset.xlsx, Data_Table, parameter 318 (available carbohydrate,
    // labelling), g per 100 g edible part. Selected rows, shortened names and
    // values rounded to one decimal. https://creativecommons.org/licenses/by/4.0/
    static let attribution = "© DTU Fødevareinstituttet · Frida 5.5 · Uddrag, afrundet · CC BY 4.0"
    static let sourceURL = URL(string: "https://doi.org/10.11583/DTU.29500682")

    /// Exact matches only. Never turn e.g. "gulerodskage" into raw carrots
    /// or use an uncooked value for cooked starch, a sauce or a composite dish.
    static func lookup(_ name: String) -> FoodReference? {
        let k = key(name)
        if isSparklingWaterName(k) { return sparklingWater }
        return catalog[k] ?? FoodReferenceCatalog.lookup(aliases[k] ?? biscuitName(k) ?? name)
    }

    // Frida 81 spells “dansk vand” in two words. Match only a complete plain
    // water description, never a brand, flavour or a drink containing water.
    private static let sparklingWater = FoodReferenceCatalog.lookup("Mineralvand, dansk vand o.lign. (pr. 100 g)")
    private static let sparklingWaterNames: Set<String> = [
        "danskvand", "dansk vand", "danskvand med brus", "danskvand uden smag", "almindelig danskvand",
        "danskvand naturel", "neutral danskvand", "danskvand med kulsyre",
        "mineralvand", "mineralvand med brus", "naturligt mineralvand med brus",
        "mineralvand med mild brus", "naturligt mineralvand med mild brus",
        "danskvand med brus", "danskvand med mild brus", "vand med brus", "vand med kulsyre",
        "sparkling water", "sparkling mineral water", "carbonated water"
    ]

    static func isSparklingWaterName(_ name: String) -> Bool { sparklingWaterNames.contains(key(name)) }

    /// Additional whole-label equivalents for the camera only. Leave existing
    /// matches intact, especially cut fruit whose wording affects portion review.
    static func photoEquivalent(_ name: String) -> FoodReference? {
        guard lookup(name) == nil else { return nil }
        return photoAliases[key(name)].flatMap(lookup)
    }

    private static let photoAliases: [String: String] = {
        var names = [
            "ristede løg": "Løg, ristede", "icebergsalat": "Salat, Iceberg, rå",
            "frisk dild": "Dild, rå", "frisk purløg": "Purløg, rå",
            "makrel i tomat": "Makrel i tomat, konserves"
        ]
        let peppers = ["rød peberfrugt", "grøn peberfrugt", "gul peberfrugt"]
        let rye = ["mørkt rugbrød", "lyst rugbrød", "fuldkornsrugbrød", "rugbrød med kerner", "kernerugbrød"]
        for food in ["agurk", "tomat", "gulerod"] + peppers + rye {
            names["skiver af " + food] = food
            names["skive af " + food] = food
            names[food + " i skiver"] = food
        }
        for food in peppers {
            names["strimler af " + food] = food
            names[food + " i strimler"] = food
        }
        for fruit in ["mandarin", "appelsin", "banan", "pære"] {
            names["hel " + fruit] = fruit
            names["en hel " + fruit] = fruit
        }
        return names
    }()

    static func search(_ query: String) -> [FoodReference] {
        let term = searchTerm(query)
        guard (2...90).contains(term.count) else { return [] }
        let exact = lookup(term).map { [$0] } ?? []
        let words = term.split(separator: " ")
        let shortNames = catalog.filter { entry in
            let tokens = entry.key.split(separator: " ")
            return words.allSatisfy { word in tokens.contains { $0.hasPrefix(word) } }
        }.values.sorted { ($0.name.count, $0.foodID) < ($1.name.count, $1.foodID) }
        let catalogTerm = exact.first?.foodID == 1173 ? "småkage" : term
        let catalogMatches = FoodReferenceCatalog.search(catalogTerm).compactMap { row -> FoodReference? in
            guard let reference = lookup(row.name), reference.foodID == row.foodID else { return nil }
            return reference
        }
        var seen = Set<Int>()
        var matches = [FoodReference]()
        let preferred: [FoodReference]
        if term.count >= 4, sparklingWaterNames.contains(where: { $0.hasPrefix(term) }), let sparklingWater {
            preferred = [sparklingWater]
        } else {
            preferred = biscuitChoices(term, exact: exact.first)
        }
        for ref in exact + preferred + shortNames + catalogMatches where seen.insert(ref.foodID).inserted {
            matches.append(ref)
            if matches.count == 24 { break }
        }
        return matches
    }

    // Spellings used in photos for the same preparation in the Danish table.
    private static let aliases = [
        "rå spinat": "Spinat, rå", "rå grønne bønner": "Grønne bønner, rå", "hørfrø": "Hørfrø, rå",
        "mandler": "Mandel, rå", "rå mandler": "Mandel, rå", "rå mandel": "Mandel, rå",
        "friske grønne ærter": "Grønne ærter, rå", "rå grønne ærter": "Grønne ærter, rå",
        "cornflakes": "Cornflakes, uspec.", "frosted flakes": "Cornflakes, frosted",
        "rice krispies": "Morgenmadsprodukt, Rice Krispies",
        "kartoffelchips": "Kartoffel, chips (franske kartofler)",
        "kogte røde kidneybønner": "Bønner, røde kidney, tørret og kogt",
        "kogte kidneybønner": "Bønner, røde kidney, tørret og kogt",
        "rugmel": "Rugmel, uspec.", "mannagryn": "Hvedegryn, mannagryn",
        "grahamsmel": "Grahamsmel, fuldkornshvedemel",
        "færdig tomatsuppe": "Tomatsuppe, spiseklar", "fiskefrikadeller": "Fiskefrikadelle"
    ]

    private static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).joined(separator: " ")
    }

    // Resolve only whole labels to the original Frida rows. Keep catalogOnly
    // so the 100 g declaration never becomes a default serving.
    private static func biscuitName(_ term: String) -> String? {
        switch term {
        case "småkage", "småkager", "smaakage", "smaakager":
            return "Småkage, uspec."
        case "cookie", "cookies", "amerikansk cookie", "amerikansk cookies", "amerikanske cookies":
            return "Småkage, cookie (amerikansk type), industrifremstillet"
        case "pebernød", "pebernødder": return "Småkage, pebernød, industrifremstillet"
        case "brunkage", "brunkager": return "Småkage, brunkage, industrifremstillet"
        case "klejne", "klejner": return "Småkage, klejne, industrifremstillet"
        case "vaniljekrans", "vaniljekranse", "vanillekrans", "vanillekranse", "vanilekrans", "vanilekranse":
            return "Småkage, vanillekranse"
        case "finskbrød", "finsk brød": return "Småkage, finsk brød"
        case "mariekiks", "marie kiks": return "Kiks, Marie"
        case "digestivekiks", "digestive kiks": return "Kiks, 20-30% fuldkorn, digestivetype"
        case "riskiks": return "Riskiks/riskage, poppede brune ris"
        default: return nil
        }
    }

    // A chocolate chip recipe has no exact row. Both photo review and manual
    // search may offer an American cookie, but only the user can choose it.
    private static func biscuitChoices(_ term: String, exact: FoodReference?) -> [FoodReference] {
        switch term {
        case "chocolate chip cookie", "chocolate chip cookies", "chokoladecookie", "chokoladecookies",
             "chokolade cookie", "chokolade cookies",
             "cookie med chokolade", "cookies med chokolade", "småkage med chokolade", "småkager med chokolade",
             "chokoladesmåkage", "chokoladesmåkager", "småkage med chokoladestykker",
             "småkager med chokoladestykker", "cookie med chokoladestykker", "cookies med chokoladestykker":
            return ["cookie"].compactMap(lookup)
        case "kiks":
            let common = ["mariekiks", "digestivekiks"].compactMap(lookup)
            return common + FoodReferenceCatalog.choices(term).filter { !common.contains($0) }.prefix(2)
        default:
            guard exact?.foodID == 1173 else { return [] }
            return ["småkage", "cookie", "finskbrød", "vaniljekrans"].compactMap(lookup)
        }
    }

    static func namesFruitPieces(_ name: String) -> Bool {
        let label = key(name)
        return ["mandarinbåd", "mandarinbåde", "mandarin i både", "mandarin segments",
                "klementinbåde", "appelsinbåde", "appelsinskiver", "orange segments", "orange slices",
                "æblebåde", "skiver af æble", "pærebåde", "bananskiver", "kiwiskiver",
                "vandmelonstykker", "vandmelonskiver", "avocadoskiver"].contains(label)
    }

    // Frida has no separate raw clementine or satsuma in this extract.
    // Surface mandarin for an explicit choice without changing exact lookup.
    private static let mandarinAlternatives: Set<String> = [
        "klementin", "klementiner", "klementinbåde", "skrællet klementin",
        "clementin", "clementiner", "clementine", "clementines", "skrællet clementin",
        "satsuma", "satsumaer", "satsumas", "skrællet satsuma"
    ]

    static func isCitrusChoice(_ name: String) -> Bool {
        let label = key(name)
        return mandarinAlternatives.contains(label) ||
            ["citrusfrugt", "citrusfrugter", "citrus", "citrus fruit", "citrus fruits"].contains(label)
    }

    private static func searchTerm(_ name: String) -> String {
        let term = key(name)
        if mandarinAlternatives.contains(term) { return "mandarin rå" }
        return ["frits", "fries", "french fries", "pomfritter"].contains(term) ? "pommes frites" : term
    }

    /// A bread base is only one part of an open sandwich. Keep it separate
    /// from whole-food matches so the weight of the toppings cannot follow it.
    static func baseChoices(for dish: String) -> [FoodReference] {
        let label = key(dish)
        let dishes = ["smørrebrød", "håndmad", "håndmadder", "rugbrødsmad", "rugbrødsmadder"]
        guard label == "rugbrød med pålæg" ||
            dishes.contains(where: { label == $0 || label.hasPrefix($0 + " med ") }) else { return [] }
        return alternatives(for: ["rugbrød"])
    }

    /// A suggestion is a choice, never evidence that separate food can be dropped.
    static func alternatives(for labels: [String]) -> [FoodReference] {
        let names = labels.map(key)
        let seeded = "Rugbrød med frø og kerner"
        let rye = [seeded, "Mørkt rugbrød", "Fuldkornsrugbrød", "Lyst rugbrød"]
        let rolls = ["Grovbolle med frø", "Grovbolle", "Fin hvedebolle", "Rundstykke"]
        let bread = ["brød", "brødskive", "skive brød", "rugbrød", "rugbrødsskive",
                     "skive rugbrød", "en skive rugbrød", "kernebrød", "brød med kerner"]
        if names.count == 2 {
            let seeds = ["nødder", "kerner", "frø", "solsikkekerner", "solsikkefrø"]
            guard names.contains(where: seeds.contains) else { return [] }
            if names.contains(where: { bread.contains($0) || lookup($0)?.foodID == 646 }) {
                return [seeded].compactMap(lookup)
            }
            if names.contains("bolle") { return [rolls[0]].compactMap(lookup) }
            return []
        }
        guard names.count == 1, let first = names.first else { return [] }
        // The model may give only the family. Require a choice before using any basis.
        if mandarinAlternatives.contains(first) { return ["Mandarin, rå"].compactMap(lookup) }
        if isCitrusChoice(first) {
            return ["Appelsin, rå", "Mandarin, rå", "Grapefrugt, rå", "Citron, rå",
                    "Lime, rå", "Pomelo, rå"].compactMap(lookup)
        }
        if bread.contains(first) { return rye.compactMap(lookup) }
        if ["bolle", "boller", "kernebolle"].contains(first) { return rolls.compactMap(lookup) }
        if ["pizza", "pizzastykke", "pizzaslice"].contains(first) {
            return ["Pizza med tomat og ost", "Pizza med salami, tomat og ost",
                    "Pizza med skinke og ananas"].compactMap(lookup)
        }
        if ["ris", "hvide ris"].contains(first) { return ["Kogte ris"].compactMap(lookup) }
        if ["pasta", "spaghetti"].contains(first) { return ["Kogt pasta"].compactMap(lookup) }
        if ["yoghurt", "yogurt", "skyr", "syrnet mælk"].contains(first) {
            let common = ["Skyr, 0.2 % fedt", "Yoghurt naturel, sødmælk"].compactMap(lookup)
            return common + FoodReferenceCatalog.choices("yoghurt").filter { !common.contains($0) }
        }
        if ["kartoffel", "kartofler"].contains(first) { return ["Kogte kartofler"].compactMap(lookup) }
        let exact = lookup(first)
        let biscuits = biscuitChoices(first, exact: exact)
        if !biscuits.isEmpty { return biscuits }
        guard exact == nil else { return [] }
        return FoodReferenceCatalog.choices(searchTerm(first))
    }

    /// No single nut is a proxy for an entire serving of unspecified nuts.
    /// Keep these on the ingredient itself, separate from the whole-dish shortcut.
    static func ingredientChoices(_ name: String) -> [FoodReference] {
        if key(name) == "nødder" {
            return ["Rå mandler", "Hasselnød, tørret", "Valnød, tørret", "Jordnød, tørret"].compactMap(lookup)
        }
        return alternatives(for: [name])
    }

    private static let catalog: [String: FoodReference] = {
        var entries = [String: FoodReference]()
        func add(_ id: Int, _ name: String, _ carbohydrate: Double, _ aliases: [String],
                 starter: Double = 100, density: Double? = nil, cookedBulk: Bool = false) {
            let reference = FoodReference(name: name, carbsPer100g: carbohydrate,
                standardGrams: starter, gramsPerMilliliter: density, foodID: id, cookedBulk: cookedBulk)
            for alias in [name] + aliases {
                entries[key(alias)] = reference
            }
        }

        // True carrot tissue density, not the bulk volume of a bag or a pile.
        // Jahanbakhshi et al. 2018, table 1. https://doi.org/10.1002/fsn3.760
        add(24, "Gulerod, rå", 6.2, ["gulerod", "gulerødder", "rå gulerod", "rå gulerødder",
            "gulerødder rå", "gulerodsstykker", "gulerodsstave", "rå gulerodsstave",
            "gulerod i stykker", "gulerødder i stykker", "gulerødder i stave",
            "gulerodsskiver", "gulerødder i skiver", "skrællede gulerødder"], density: 1.04)
        // Bulk densities for cooked food only. FAO/INFOODS Density Database v2,
        // “Rice, boiled” and “Pasta/ noodles, boiled” (KEN).
        // https://www.fao.org/fileadmin/templates/food_composition/documents/density_DB_v2_0_01.pdf
        add(1973, "Kogte ris", 28.5, ["ris kogte", "kogte hvide ris", "hvide kogte ris"],
            starter: 150, density: 0.73, cookedBulk: true)
        add(1296, "Kogt pasta", 26.9, ["pasta kogt", "kogt spaghetti", "kogte pastaskruer"],
            starter: 150, density: 0.59, cookedBulk: true)
        add(801, "Kogte kartofler", 17.5, ["kartofler kogte", "kogt kartoffel", "kartoffel kogt"], starter: 150)
        add(59, "Havregryn", 58.9, ["rå havregryn", "tørre havregryn"], starter: 40)
        add(1671, "Fuldkornsrugbrød", 36.5, ["rugbrød fuldkorn"], starter: 50)
        add(1670, "Mørkt rugbrød", 35.7, ["rugbrød mørkt"], starter: 50)
        add(413, "Lyst rugbrød", 40.2, ["rugbrød lyst"], starter: 50)
        // Frida 646: industrial rye bread with oil-rich seeds and kernels.
        // Plain "brød" and "rugbrød" need a choice of variety first.
        add(646, "Rugbrød med frø og kerner", 33.2, [
            "rugbrød med kerner", "rugbrød med frø", "kernerugbrød", "solsikkerugbrød",
            "rugbrød med solsikkekerner", "rugbrød med kerner og frø", "rugbrød med solsikkefrø",
            "en skive rugbrød med kerner", "mørkt rugbrød med kerner", "rugbrød med fedtrige frø og kerner"
        ], starter: 50)
        add(1014, "Grovbolle", 45.7, ["grovboller", "grov bolle"], starter: 70)
        add(838, "Fin hvedebolle", 51.0, ["lys hvedebolle", "fine hvedeboller"], starter: 70)
        add(1047, "Grovbolle med frø", 46.2, ["grovboller med frø", "grovbolle med kerner"], starter: 70)
        add(1063, "Rundstykke", 51.5, ["rundstykker"], starter: 60)
        add(1646, "Pizza med tomat og ost", 28.3, ["pizza med ost og tomat", "pizza margherita"])
        add(1648, "Pizza med salami, tomat og ost", 25.4, [
            "pizza med tomat ost og salami", "pizza med salami ost og tomat", "pizza med tomat salami og ost"
        ])
        add(1970, "Pizza med skinke og ananas", 23.1, ["pizza med ananas og skinke", "pizza hawaii"])
        add(17, "Broccoli, rå", 2.1, ["rå broccoli"])
        add(914, "Kogt broccoli", 2.8, ["broccoli kogt"])
        add(14, "Blomkål, rå", 1.9, ["rå blomkål"])
        add(388, "Agurk, rå", 1.6, ["agurk", "agurker", "agurkeskiver", "agurkestave", "rå agurk"])
        add(52, "Tomat, rå", 3.2, ["tomat", "tomater", "rå tomat", "rå tomater", "tomatskiver"])
        add(37, "Grøn peberfrugt, rå", 2.6, ["grøn peberfrugt", "grønne peberfrugter"])
        add(38, "Rød peberfrugt, rå", 5.2, ["rød peberfrugt", "røde peberfrugter"])
        add(1721, "Gul peberfrugt, rå", 3.8, ["gul peberfrugt", "gule peberfrugter"])
        add(1, "Jordbær, rå", 6.1, ["jordbær", "friske jordbær"])
        add(2, "Æble, råt", 11.3, ["æble", "et æble", "helt æble", "æbler", "æblebåde", "skiver af æble", "råt æble"])
        add(3, "Banan, rå", 19.7, ["banan", "bananer", "bananskiver", "rå banan"])
        add(9, "Pære, rå", 10.6, ["pære", "pærer", "pærebåde", "rå pære"])
        add(36, "Vandmelon, rå", 6.5, ["vandmelon", "vandmelonstykker", "vandmelonskiver"])
        add(54, "Vindrue, rå", 15.3, ["vindrue", "vindruer", "druer"])
        add(70, "Appelsin, rå", 8.2, ["appelsin", "appelsiner", "appelsinbåde", "appelsinskiver",
            "en appelsin", "rå appelsin", "skrællet appelsin", "orange", "oranges",
            "an orange", "raw orange", "peeled orange", "orange slices", "orange segments"])
        add(560, "Mandarin, rå", 8.3, ["mandarin", "mandariner", "mandarinbåd", "mandarinbåde", "mandarin i både",
            "skrællet mandarin", "skrællede mandariner", "rå mandarin", "en mandarin",
            "mandarin uden skræl", "peeled mandarin", "mandarin segments"])
        add(616, "Avocado, rå", 1.1, ["avocado", "avokado", "avocadoskiver"])
        add(1848, "Blåbær, rå", 10.5, ["blåbær", "friske blåbær"])
        add(1849, "Brombær, rå", 5.3, ["brombær", "friske brombær"])
        add(1850, "Hindbær, rå", 4.4, ["hindbær", "friske hindbær"])
        add(1851, "Abrikos, rå", 6.6, ["abrikos", "abrikoser", "friske abrikoser"])
        add(1852, "Blomme, rå", 7.8, ["blomme", "blommer"])
        add(1853, "Fersken, rå", 8.3, ["fersken", "ferskner"])
        add(1854, "Kirsebær, rå", 11.5, ["kirsebær", "friske kirsebær"])
        add(1855, "Ananas, rå", 10.1, ["frisk ananas", "friske ananasstykker"])
        add(1858, "Kiwi, rå", 8.6, ["kiwi", "kiwifrugt", "kiwiskiver"])
        add(1859, "Mango, rå", 10.6, ["mango", "frisk mango", "mangostykker"])
        return entries
    }()
}
