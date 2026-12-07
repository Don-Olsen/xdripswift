/// Approximate mass per visible mL for an isolated serving on a flat support.
/// Frida 5.5 IDs (https://doi.org/10.11583/DTU.29500682) select the food and
/// preparation. Density values come from the FAO/INFOODS Density Database v2:
/// https://www.fao.org/fileadmin/templates/food_composition/documents/density_DB_v2_0_01.pdf
/// The grain, nut and legume entries are bulk densities of loose servings,
/// including the air between the pieces. Never apply them to a vessel or bag.
enum FoodDensity {
    static func gramsPerML(for foodID: Int) -> Double? {
        switch foodID {
        // Cereals and cereal products. Retain the preparation in each match.
        case 701: return 0.29  // White bread, sliced, prepacked (FNDDS 4.1)
        case 192: return 0.45  // Breadcrumbs (RC)
        case 263: return 0.12  // Rice Krispies (FNDDS 4.1)
        case 395: return 0.10  // Corn flakes (RC)
        case 436: return 0.18  // Frosted flakes (FNDDS 4.1)
        case 59, 444, 480: return 0.34  // Rolled oats, midpoint of 0.30–0.38 (ASI)
        case 61: return 0.55   // Wholemeal wheat flour (RC)
        case 617: return 0.18  // Wheat bran (TB)
        case 67: return 0.625  // Buckwheat, whole, midpoint of 0.59–0.66 (ASI)
        case 385: return 0.64  // Millet, whole grain (ASI, TB)
        case 1198: return 0.66 // Buckwheat flour (ASI)
        case 1252: return 0.82 // Rice, white, raw (RC)
        case 1294: return 0.61 // Barley flour (ASI)
        case 1311: return 0.78 // Semolina, raw (RC)
        case 1727: return 0.67 // Rye flour (ASI), not a baked loaf

        // Nuts, vegetables, pulses and snacks.
        case 35: return 0.46   // Almonds (ASI)
        case 50: return 0.08   // Spinach leaves, raw (RC)
        case 55: return 0.73   // Fresh green peas (KEN)
        case 58: return 0.79   // Green gram (mung beans), raw (KEN)
        case 149: return 0.70  // Flaxseed (ASI)
        case 764: return 0.53  // French green beans (KEN)
        case 801: return 0.59  // Potato, English, boiled, bulk serving (KEN)
        case 808: return 0.50  // Chili, green or red (KEN)
        case 1217: return 0.74 // Soybeans, dry (ASI)
        case 1802: return 0.75 // Kidney beans, dry, raw (KEN)
        case 1816: return 0.79 // Kidney beans, dry, boiled (KEN)
        case 839: return 0.09  // Potato chips (RC)

        // Dry powders only. Never apply these to prepared drinks or sauces.
        case 158, 511: return 0.56 // Milk, nonfat dry or powdered whole (ASI)
        case 650: return 0.32  // Garlic powder (ASI)
        default: return nil    // Includes rye loaves, seeded bread and buns.
        }
    }
}
