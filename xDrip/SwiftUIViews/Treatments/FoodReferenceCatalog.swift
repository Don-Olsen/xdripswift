import Foundation

/// Local index of the Danish DTU Frida 5.5 names. Only a complete, unique
/// match supplies a declaration. Shorter names only open explicit choices.
enum FoodReferenceCatalog {
    static func lookup(_ name: String) -> FoodReference? {
        let key = normalize(name)
        guard !key.isEmpty, let rows = index.exact[key], rows.count == 1 else { return nil }
        return rows.first
    }

    static func isCatalogOnly(_ ref: FoodReference) -> Bool { ref.catalogOnly }

    // Interactive, user-confirmed search. Allow a partial word at any position
    // so "kogt ris" also finds a name written as "Ris, ... kogt".
    static func search(_ query: String) -> [FoodReference] {
        let key = normalize(query)
        guard key.count >= 2, key.count <= 90 else { return [] }
        let words = key.split(separator: " ")
        let direct: [FoodReference] = index.searchRows.lazy.filter { row in
            words.allSatisfy { word in row.words.contains { $0.hasPrefix(word) } }
        }.prefix(24).map(\.reference)
        // Allow Danish compounds such as æblejuice in manual search only.
        // Exact automatic matching and the ranking of prefix hits stay intact.
        guard direct.count < 24, words.contains(where: { $0.count >= 4 }) else { return direct }
        let seen = Set(direct.map(\.foodID))
        let compounds = index.searchRows.lazy.filter { row in
            !seen.contains(row.reference.foodID) && words.allSatisfy { word in
                row.words.contains { $0.hasPrefix(word) || (word.count >= 4 && $0.hasSuffix(word)) }
            }
        }.prefix(24 - direct.count).map(\.reference)
        return Array(direct) + Array(compounds)
    }

    static func choices(_ name: String) -> [FoodReference] {
        let key = normalize(name)
        guard key.count >= 2, key.count <= 90, let first = key.split(separator: " ").first else { return [] }
        // Match tokens only, never "ris" to "risstivelse" or "tun" to "tunsalat".
        let terms = key.split(separator: " ")
        let head = first == "kartofler" ? "kartoffel" : String(first)
        let candidates = index.byFirstWord[head] ?? []
        var result = [FoodReference]()
        for candidate in candidates {
            let parts = candidate.key.split(separator: " ")
            guard candidate.key != key, terms.count < parts.count,
                  terms.dropFirst().allSatisfy({ parts.dropFirst().contains($0) }),
                  let reference = FoodReference.lookup(candidate.ref.name),
                  reference.foodID == candidate.ref.foodID else { continue }
            result.append(reference)
            if result.count == 4 { break }
        }
        return result
    }

    private static func normalize(_ name: String) -> String {
        // Preserve decimal digits and formulation markers such as 40+, 1.5 % and <.
        name.lowercased().split(whereSeparator: {
            !$0.isLetter && !$0.isNumber && !"%+<>".contains($0)
        }).joined(separator: " ")
    }

    private struct Index {
        var exact = [String: [FoodReference]]()
        var byFirstWord = [String: [(key: String, ref: FoodReference)]]()
        var searchRows = [(words: [Substring], reference: FoodReference)]()
    }

    private static let index: Index = {
        var result = Index()
        for row in data.split(separator: "\n") {
            let fields = row.split(separator: "\t")
            guard fields.count == 3, let id = Int(fields[0]), let carbs = Double(fields[1]),
                  (0...100).contains(carbs) else { continue }
            let name = String(fields[2])
            let key = normalize(name)
            guard !key.isEmpty, name.count <= 90 else { continue }
            // 100 g is the declaration basis. It is not a suggested serving.
            let ref = FoodReference(name: name, carbsPer100g: carbs, standardGrams: 100,
                                    gramsPerMilliliter: nil, foodID: id, catalogOnly: true)
            result.exact[key, default: []].append(ref)
        }
        for (key, refs) in result.exact where refs.count == 1 {
            guard let first = key.split(separator: " ").first, let ref = refs.first else { continue }
            result.byFirstWord[String(first), default: []].append((key, ref))
            result.searchRows.append((key.split(separator: " "), ref))
        }
        result.searchRows.sort { ($0.reference.name.count, $0.reference.foodID) < ($1.reference.name.count, $1.reference.foodID) }
        for key in Array(result.byFirstWord.keys) {
            result.byFirstWord[key]?.sort {
                let a = $0.ref, b = $1.ref
                return (a.name.count, a.foodID) < (b.name.count, b.foodID)
            }
        }
        return result
    }()

    // M. Langwagen, J. Jakobsen, T. Christensen and A. Poulsen, National Food
    // Institute, DTU. Danish Food Composition Database, Frida 5.5, November 2025.
    // https://doi.org/10.11583/DTU.29500682 · https://creativecommons.org/licenses/by/4.0/
    // Frida_5.5_Dataset.xlsx, MD5 b553eed6805e3cd8856663421de0f1fe.
    // Data_Table columns C, M (parameter 318), A. Values rounded to 0.1 g of
    // available carbohydrate for labelling per 100 g edible part. Drink labels in
    // group 105 show the mass basis where it fits the 90-character name limit.
    private static let data = """
    1	6.1	Jordbær, rå
    2	11.3	Æble, uspec., råt
    3	19.7	Banan, rå
    4	17.9	Kartoffel, uspec., rå
    6	4.6	Sødmælk, konventionel (ikke-økologisk)
    8	1.2	Persille, rå
    9	10.6	Pære, rå
    10	1.9	Rabarber, rå
    11	9.8	Solbær, rå
    12	3.6	Yoghurt naturel, sødmælk
    13	1.9	Bladselleri, rå
    14	1.9	Blomkål, uspecificeret, rå
    17	2.1	Broccoli, rå
    20	3.5	Voksbønner, rå
    21	3.1	Citron, rå
    22	4.9	Dild, rå
    23	2.0	Grønkål, rå
    24	6.2	Gulerod, uspec., rå
    25	0.0	Hornfisk, rå
    26	4.4	Hvidkål, rå
    27	14.1	Hyben, rå
    28	6.5	Hyldebær, rå
    30	0.0	Laks, atlantisk, vild, rå
    31	23.7	Majskolbe, rå
    32	3.7	Kærnemælk
    33	4.7	Letmælk, konventionel (ikke-økologisk)
    34	0.0	Makrel, rå
    35	6.6	Mandel, rå
    36	6.5	Vandmelon, rå
    37	2.6	Peberfrugt, grøn, rå
    38	5.2	Peberfrugt, rød, rå
    39	1.3	Radise, rå
    40	7.1	Ribs, rå
    41	4.2	Rosenkål, uspec., rå
    43	9.7	Rødbede, rå
    44	3.9	Rødkål, rå
    45	0.0	Rødspætte, rå
    46	2.1	Selleri, rod, rå
    47	20.9	Sild, marineret
    48	0.0	Sild, rå
    49	0.8	Spidskål, rå
    50	0.2	Spinat, rå
    51	3.0	Stikkelsbær, rå
    52	3.2	Tomat, uspec., rå
    54	15.3	Vindrue, rå
    55	6.5	Grønne ærter, rå
    56	2.2	Squash, rå
    57	2.6	Artiskok, rå
    58	47.2	Mungbønner, tørrede, rå
    59	58.9	Havregryn, uspec.
    60	54.8	Rugmel, groft, fuldkornsrugmel
    61	46.8	Grahamsmel, fuldkornshvedemel
    62	8.1	Ingefær, rod, rå
    63	3.0	Okra, rå
    64	2.0	Asparges, grønne, rå
    65	2.2	Fennikel, knold, rå
    66	0.0	Mørksej, rå
    67	48.0	Boghvede, hel, rå
    69	2.4	Aubergine, rå
    70	8.2	Appelsin, rå
    71	0.0	Lammekød, kølle, uspec., rå
    72	0.0	Torsk, filet, rå
    73	0.2	Feta, 40+
    74	0.0	Grisekød, nakkekam med svær, rå
    76	76.3	Risengryn, grødris, brune, rå
    77	99.9	Sukker, stødt melis (sakkarose)
    78	0.0	Grisefedt, afsmeltet, Raffinol
    79	0.0	Grisefedt, afsmeltet
    81	0.0	Mineralvand, dansk vand o.lign. (pr. 100 g)
    85	0.0	Fiskeolie, hydrogeneret
    87	0.0	Gås, kød og skind, rå
    88	3.7	Kokosnød, rå
    89	60.0	Snacks, ekspanderet, kartoffelbasis
    90	2.5	Salat, mayonnaise-, makrel-
    92	7.0	Soja sauce
    94	0.0	Ost, fast, 40+, alle typer
    95	3.3	Ylette naturel
    97	0.0	Mozzarella, 45+
    98	0.4	Smelteost, 45+
    101	0.0	And, kød og skind, rå
    102	65.4	Sigtemel
    103	86.5	Buddingpulver
    108	0.0	Havarti, 30+
    109	0.0	Danbo, 45+
    110	0.0	Rullepølse, lammekød, pålæg
    114	20.3	Løg, ristede
    115	0.0	Te, drikkeklar, uspec. (pr. 100 g)
    116	33.9	Kastanje, ægte, rå
    117	0.0	Kaffe, instant, drikkeklar (pr. 100 g)
    118	0.0	Esrom, 45+
    131	0.0	Elbo, 40+
    132	57.2	Kartoffelchips, grove
    136	0.1	Roquefort, 50+
    137	0.0	Kaffe, instant, decaffeinated, drikkeklar (pr. 100 g)
    138	0.0	Danablu 50+
    139	0.0	Brie, 60+
    141	0.0	Bacon, kogestykke, rå
    142	0.0	Kaffe, drikkeklar (pr. 100 g)
    143	58.2	Rugkerner, hele/knækkede
    144	5.0	Leverpølse, pålæg
    146	2.4	Creme fraiche 50 %
    148	0.1	Ost, fast, 45+, alle typer
    149	1.6	Hørfrø, rå
    150	8.1	Jordnød, tørret
    152	2.4	Fløde 50 %
    153	42.4	Peber, hvid
    154	15.4	Sojamel
    156	68.9	Ris, brune, rå
    158	49.5	Skummetmælkspulver
    161	0.0	Havarti, 45+
    162	29.5	Hyben pulver, tørret
    163	4.2	Østers, rå
    164	0.2	Hvidvin, tør (pr. 100 g)
    165	5.4	Fiskeboller, konserves
    166	71.6	Rugbrød, revet, med brunt sukker, uspec.
    167	2.6	Hvidvin, uspec. (pr. 100 g)
    168	2.9	Hvidvin, Rhinskvin (pr. 100 g)
    169	37.6	Tomat, soltørret
    170	3.4	Ymer naturel
    171	3.5	Rødvin, rosévin, uden alkohol (pr. 100 g)
    173	2.4	Hvidvin, medium (pr. 100 g)
    174	57.4	Småkage, finsk brød
    175	5.5	Hvidvin, uden alkohol (pr. 100 g)
    176	62.2	Byggryn, rå
    179	85.0	Risstivelse
    180	66.2	Lakridskonfekt
    181	33.0	Wienerbrød, spandauer
    182	5.0	Dressing, fransk
    183	0.1	Danablu 60+
    184	0.0	Fynbo, 45+
    187	1.0	Æg, høne, æggehvide, pasteuriseret
    188	0.0	Stenbider, røget
    189	61.9	Hvedekerner, hele/knækkede
    192	69.8	Rasp
    194	10.2	Æblemost, uspec. (pr. 100 g)
    199	87.2	Sagogryn (kartoffelstivelse)
    203	0.0	Maribo, 45+
    204	10.8	Sennep, brun, færdiglavet
    205	16.3	Hvidløg, rå
    206	1.4	Rosévin (pr. 100 g)
    208	4.2	Millionbøf, uspec.
    209	0.0	Samsø, 45+
    211	58.0	Spædbørnsmad, modermælkserstatning, lavt jernindhold, pulver
    212	3.4	Sherry, medium (pr. 100 g)
    213	0.3	Rødvin, uspec. (pr. 100 g)
    214	0.0	Cheshire, 50+
    215	1.0	Æg, høne, æggehvide, rå
    216	0.0	Bacon, stegestykke, rå
    217	5.2	Vermouth, tør (pr. 100 g)
    220	14.5	Vermouth, sød (pr. 100 g)
    221	48.3	Sveske, rå
    222	38.8	Tamarind, rå
    223	41.7	Croissant
    225	5.4	Æg, høne, æggehvide, tørret
    226	0.6	Eddike
    228	10.0	Madeira (pr. 100 g)
    229	20.0	Campari (pr. 100 g)
    230	41.3	Tebirkes
    231	0.1	Ost, blå- og hvidskimmel, 70+
    232	5.9	Hvidvin, sød (pr. 100 g)
    235	0.1	Bitter, uspec. (pr. 100 g)
    236	39.3	Peber, sort
    240	0.0	Bitter, Gammel Dansk Bitter Dram (pr. 100 g)
    245	0.0	Cognac (pr. 100 g)
    246	1.4	Hvidvin, mousserende, champagne (pr. 100 g)
    248	0.0	Svenbo, 45+
    249	0.0	Snaps, krydder-, uspec. (pr. 100 g)
    250	1.3	Sherry, tør (pr. 100 g)
    251	0.0	Oliven, sorte, uden sten, i saltlage
    257	0.0	Spirituosa, gennemsnitlige værdier (pr. 100 g)
    258	0.0	Vodka (pr. 100 g)
    259	54.1	Skærekage, citronkage
    260	1.0	Bitter, krabask bitter (pr. 100 g)
    261	0.0	Emmentaler, 45+
    263	80.4	Morgenmadsprodukt, Rice Krispies
    264	0.0	Snaps, 40 % vol., uspec. (pr. 100 g)
    266	20.8	Ispind, jordbær
    268	1.6	Citronsaft, friskpresset
    270	0.0	Esrom, 60+
    271	12.0	Flødeyoghurt med frugt, 9 % fedt
    272	0.2	Tofu, sojabønneost
    273	11.1	Portvin (pr. 100 g)
    276	49.3	Skærekage, chokoladekage/-pie
    277	0.2	Bouillon, hønsekød, spiseklar
    279	39.2	Wienerbrød, kanelsnegl
    280	43.1	Wienerbrød, uspec.
    281	53.1	Skærekage, formkage, uspec.
    282	57.9	Pop corn, traditionelle
    283	45.5	Bulgur, parboiled, rå
    285	19.1	Linsespirer, rå
    286	0.0	Whisky (pr. 100 g)
    287	0.0	Spegepølse, oksekød
    291	0.0	Havarti, 60+
    300	3.2	Syrnet fløde 9 % (Fraiche 9%)
    301	0.0	Pølse, tepølse
    302	3.3	Hasselnød, tørret
    303	4.2	Fløde 9 %
    305	73.9	Pasta, rå
    307	3.7	Kvark, 5+
    308	0.0	Grana, 32+
    309	0.0	Parmesan, 32+
    313	0.0	Gin (pr. 100 g)
    317	0.5	Agurk, syltet, uden tilsat sukker
    319	0.0	Bagegær, presset, rå
    320	61.5	Småkage, vanillekranse
    321	0.0	Cheddar, 50+
    324	11.6	Fiskefars, rå
    325	0.0	Rom (pr. 100 g)
    328	8.1	Pistacienød, tørret
    330	63.1	Flødeboller, skumboller
    331	71.9	Hirseflager
    333	3.5	Rygeost, 1 % fedt
    335	1.0	Torsk, lever, konserves
    337	58.5	Snacks, ekspanderet, majsbasis
    340	33.1	Myseost, 33+
    341	0.0	Gruyere, 45+
    342	2.1	Rødkål, konserves, uden tilsat sukker
    343	38.2	Wienerbrød, kringle/stang
    344	6.5	Sherry, sød (pr. 100 g)
    348	54.0	Figen, tørret
    350	4.0	Tranebær, rå
    351	40.1	Tørkage, linse
    352	53.7	Pop Corn (poppede majskærner)
    356	38.1	Wienerbrød, julekage
    358	0.0	Spegepølse
    359	48.7	Skærekage, sandkage
    364	6.3	Kvæde, rå
    366	3.3	Græskar, rå
    367	9.8	Dressing, blue cheese
    368	2.9	Kinaradise, japanræddike, rå
    370	1.4	Sesamfrø, hele
    371	0.5	Oliven, grønne, marinerede, konserves
    372	0.0	Tang, agar, tørret
    375	60.4	Knækbrød, rug-, groft
    377	63.5	Makaroni, spaghetti, fuldkorns-, rå
    379	40.2	Rugbrød, fuldkorn, importeret
    380	19.5	Pære, konserves
    381	3.8	Majroe, rå
    383	18.0	Bitter, sød, uspec. (pr. 100 g)
    384	18.8	Bønnespirer, adzuki, rå
    385	64.3	Hirse, hele korn
    386	52.2	Pop corn, mikroovn
    387	3.7	Musling, rå
    388	1.6	Agurk, rå
    389	6.3	Loquat, japansk mispel, rå
    390	28.5	Cashewnød, olieristet
    392	41.7	Wienerbrød, smørkrans
    393	57.3	Nøddepasta med cacao, smørepålæg
    395	82.2	Cornflakes, uspec.
    396	56.0	Müsli, uspec.
    398	5.5	Forloren skildpadde, uspec.
    403	14.9	Abrikos, konserves, let sukkerlage
    404	11.1	Agurk, syltet
    406	3.9	Kødpølse, fedtreduceret, pålæg
    407	15.0	Druesaft (pr. 100 g)
    408	1.2	Krebs, rå
    409	86.8	Majsstivelse
    410	4.1	Gulerod, konserves
    412	62.5	Kartoffelmos, pulver med tørmælk
    413	40.2	Rugbrød, lyst
    416	14.0	Bitter, jägermeister (pr. 100 g)
    417	0.0	Salt, bordsalt (jodberiget)
    418	32.7	Pumpernikkel
    419	13.8	Forårsrulle, dybfrost
    421	5.3	Abrikos, konserves, uden tilsat sukker
    422	23.0	Græskar, konserves
    423	3.7	Ananas, konserves
    424	5.7	Løg, hakkede, dybfrost
    425	37.1	Flødeskumskage, lagkagesnitte
    426	72.3	Krydder
    427	75.6	Tvebakker
    428	2.8	Cayote, Kayote, rå
    432	56.4	Knækbrød, rug-, fint
    433	20.2	Sennep, gul, færdiglavet
    434	16.2	Fersken, konserves
    435	29.0	Likør, uspec. (pr. 100 g)
    436	82.9	Cornflakes, frosted
    438	3.6	Solsikkefrø, afskallede, tørrede
    439	13.1	Sauce, gravad laks
    443	52.3	Snacks, ekstruderet, majsbasis
    444	58.9	Havregryn, beriget
    447	3.8	Netmelon, rå
    451	3.2	Tomat, dansk, rå
    452	14.0	Mandarin, konserves
    454	18.5	Rødspætte, filet, paneret, dybfrost
    458	56.2	Abrikos, tørret
    459	35.8	Sauce, barbeque
    460	61.8	Müsli med tilsat sukker.
    461	61.8	Müsli uden tilsat sukker.
    462	41.6	Bondebrød, industrifremstillet
    464	1.7	Lime, rå
    465	5.8	Paradisæble, rå
    467	4.5	Hyldebærsaft, sur, koncentreret (pr. 100 g)
    468	3.7	Fløde 13 % (UHT)
    469	0.0	Frølår, dybfrost
    470	5.1	Peber, chili, konserves
    471	1.8	Sesamfrø, afskallede
    472	5.5	Jordbærsaft, sur, koncentreret (pr. 100 g)
    473	5.5	Hindbærsaft, sur, koncentreret (pr. 100 g)
    474	0.0	Knude, rå
    475	0.0	Kulmule, rå
    476	32.3	Flødeskumskage, jordbærkage
    477	12.3	Dressing, mayonnaise, kalorielet
    478	26.9	Likør, Curacao (pr. 100 g)
    479	2.2	Salat, Iceberg, rå
    480	58.9	Havregryn, ikke beriget
    481	5.5	Ribssaft, sur, koncentreret (pr. 100 g)
    482	19.0	Jordbær, dybfrost, sukrede
    483	4.0	Fløde 13 %
    486	0.0	Sakkarin
    489	0.8	Salami
    490	2.9	Ræddike, rå
    491	7.9	Cantaloupe (melon), rå
    492	9.7	Rødbede, konserves, uden tilsat sukker
    493	2.9	Kødboller, konserves
    495	1.5	Blæksprutte, rå
    496	11.0	Peberrod, rå
    497	20.1	Jordbær i sukkerlage, konserves
    498	2.0	Grisekød i karrysovs, dybfrost
    500	7.0	Solbærsaft, sur, koncentreret (pr. 100 g)
    501	2.0	Vinbjergssnegle, rå
    502	3.9	Gulerod, dybfrost
    503	2.5	Peberfrugt, konserves
    504	37.7	Tørkage, kokosmakroner
    505	20.0	Ispind, vanille
    508	15.9	Vindrue, grønne, rå
    510	7.4	Papaya, rå
    511	37.0	Sødmælkspulver
    512	23.1	Pizza romana, dybfrost
    513	8.5	Kirsebærsaft, sur, koncentreret (pr. 100 g)
    514	30.8	Tyttebær, syltede
    515	5.8	Pecannød, tørret
    517	2.5	Hytteost, 20+
    518	0.0	Reje, dybvands-, kogt, dybfrost
    519	4.2	Kålrabi (kålroe), rå
    520	7.3	Frugtkvark
    525	2.7	Torsk, rogn, konserves
    526	5.1	Valle
    527	0.8	Reje, dybvands-, konserves
    529	56.8	Hybensaft, sød, koncentreret (pr. 100 g)
    533	64.2	Daddel, tørret
    534	0.2	Bouillon, oksekød, terning, spiseklar
    535	19.5	Is, tre-farvet
    537	3.0	Te, blade (pr. 100 g)
    538	1.9	Rabarber, dybfrost
    540	1.8	Drueagurk (sylteagurk), rå
    541	0.0	Rødtunge, rå
    542	12.7	Asier, syltede
    544	1.5	Julesalat, rå
    546	0.0	Ising, rå
    547	0.2	Nyre, kalv, rå
    548	12.1	Torsk, filet, paneret, rå
    549	0.0	Sortmund, blåhvilling, filet, rå
    550	6.9	Lever, gris, i flødesovs, dybfrost
    551	53.7	Tørkage, uspec.
    553	0.0	Hvilling, rå
    556	0.0	Salt, havsalt (ikke jodberiget)
    558	50.8	Havreklid, dansk
    559	4.4	Gulerod, dansk, rå
    560	8.3	Mandarin, rå
    561	0.0	Aborre, rå
    562	0.0	Torsk, filet, kogt
    564	0.0	Havkat, rå
    566	1.8	Hjerte, kalv, råt
    569	0.9	Nyre, okse, rå
    570	0.0	Brosme, rå
    571	0.0	Torsk, filet, røget, med skind
    572	9.7	Kaktusfigen, rå
    573	1.9	Kinakål, rå
    574	1.1	Nyre, gris, rå
    575	0.0	Sperling, kød, rå
    577	49.2	Tørkage, mazariner
    578	11.5	Figen, rå
    579	6.8	Stjernefrugt, rå
    581	0.0	Pighvarre, rå
    582	0.0	Kuller, rå
    583	11.7	Leverpostej, fedtreduceret
    584	0.0	Skrubbe, rå
    585	1.1	Salat, endivie, bredbladet (escarole), rå
    587	0.0	Lyssej, rå
    588	58.5	Skærekage, mazarinkage
    589	0.0	Kaviar, uægte (stenbiderrogn)
    590	21.9	Pizza napolitana, dybfrost
    591	1.6	Salat, egeløv, rå
    592	41.8	Gule ærter (flækærter), rå
    593	15.2	Kakifrugt (Sharon), rå
    594	0.0	Lange, filet, rå
    595	0.0	Søtunge, rå
    596	2.3	Tomat, flået, konserves
    597	6.0	Kødboller, uspec.
    598	9.2	Fiskefrikadelle
    599	1.6	Salat, endivie, kruset (frisee), rå
    600	1.4	Salat, Romaine, romersk, rå
    601	0.5	Sandart, rå
    602	70.6	Kartoffelmos, pulver uden tørmælk
    603	0.0	Rødfisk, rå
    604	18.0	Forårsrulle med hakket oksekød og hvidkål, friturestegt, fastfood
    606	3.8	Gulerod, importeret, rå
    607	1.0	Torsk, lever, røget
    608	1.0	Torsk, lever, rå
    610	8.2	Nektarin, rå
    611	0.0	Gedde, rå
    612	9.2	Dressing, olie-eddike, kalorielet
    614	2.2	Squash, alle typer, rå
    615	41.0	Hvedebrød, groft, kærnebrød
    616	1.1	Avocado, rå
    617	24.5	Hvedeklid
    621	12.0	Rødbede, konserves
    622	45.7	Brune linser, tørrede, rå
    624	3.2	Tomat, importeret, rå
    625	0.3	Hummer, kogt
    626	0.3	Hummer, konserves
    627	2.2	Salat, hovedsalat, rå
    628	0.0	Margarine, 70 %, bordbrug, blød, vegetabilsk fedt
    629	5.1	Rødkål, konserves
    630	15.2	Litchi, rå
    631	23.8	Pizza, dybfrost, uspec.
    632	13.7	Granatæble, rå
    633	3.9	Guavabær, rå
    634	0.0	Havkat, plettet, rå
    635	1.1	Musling, konserves
    636	7.2	Ananaskirsebær, rå
    637	2.8	Rygeost, 10 % fedt
    639	0.0	Brasen, rå
    641	0.7	Hjerte, okse, råt
    643	1.9	Pak choi (bok choy), rå
    644	0.4	Hjerte, gris, råt
    646	33.2	Rugbrød med fedtrige frø og kerner, industrifremstillet
    647	2.8	Valnød, tørret
    649	1.2	Asparges, konserves
    650	63.7	Hvidløg, tørret, pulver
    651	23.6	Pizza med broccoli, dybfrost
    652	1.6	Salat, Radicchio rosso, rå
    653	0.6	Æg, høne, tørret
    654	0.8	Hummer, rå
    655	0.8	Jomfruhummer, rå
    656	61.1	Knækbrød, hvede-, grahamstype
    657	2.8	Karry, pulver
    658	0.0	Rødfisk, lille, filet, rå
    659	44.9	Kartoffel, chips, fedtreducerede
    660	3.8	Tungepølse, pålæg
    661	0.0	Sej, filet, dybfrost
    662	3.9	Fløde 18 %
    663	4.1	Voksbønner, konserves
    665	37.4	Hvedebrød, groft, fiberbrød
    666	0.0	Skinke, kogt, konserves
    667	46.9	Surbrød
    668	0.4	Æg, høne, langæg, kogt, dybfrost
    669	49.0	Brombær, syltede
    670	46.0	Mangomarmelade
    671	2.8	Creme fraiche 18 %
    672	45.5	Grahamsbrød
    673	6.3	Lever, gåse, rå
    674	0.0	Salt kød, pålæg
    675	62.4	Chokolade, fløde
    676	45.8	Sigtebrød
    677	48.1	Hvedebrød, italiensk, store, industrifremstillet
    679	17.7	Miso, sojapasta
    680	3.6	Grønne bønner, konserves
    681	53.2	Linser, tørrede, rå
    682	0.0	Kråse, kylling, rå
    683	3.0	Knudekål, glaskål, rå
    685	0.7	Brøndkarse, rå
    686	6.5	Dressing, creme fraiche, kalorielet
    687	0.2	Æg, høne, blomme, tørret
    688	50.4	Flûte, fint, industrifremstillet
    691	11.3	Kartoffel, konserves
    692	2.9	Paranød, tørret, rå
    693	0.0	Skinke, kogt, skiveskåret
    694	0.0	Bækforel, rå
    695	9.0	Kødboller, dybfrost
    696	0.4	Æg, høne, pasteuriseret
    698	4.6	Lever, kalv, rå
    699	0.0	Kalvekød, helt magert, råt
    700	0.0	Helleflynder, røget
    701	47.8	Hvedebrød, toastbrød, fint, industrifremstillet
    702	0.0	Grisespæk, rygspæk, råt
    703	5.6	Brombær, dybfrost, usukrede
    704	5.3	Kokosmel
    707	0.0	Brissel, lam, rå
    708	0.0	Høne, kød, rå
    709	58.7	Ribsgele
    711	0.0	Helleflynder, rå
    712	1.1	Lever, kylling, rå
    713	0.0	Ørred, hav-, rå
    714	16.9	Batat, sød kartoffel, rå
    715	2.9	Bladbede, sølvbede, rå
    716	5.4	Løg, rå
    718	50.0	Jordbær, syltede
    719	15.5	Sapodille (chiku), rå
    720	11.0	Kaffe, instant, pulver (pr. 100 g)
    721	0.1	Parmesan, revet
    722	43.2	Hvedebrød, bolle, grov, industrifremstillet
    724	0.0	Grisekød, skinke af inderlår, helt afpudset, rå
    726	32.0	Kirsebær, syltede
    727	0.0	Torsk, filet, stegt
    728	0.0	And, kød, rå
    729	0.0	Kalkun, bryst (filet), kogt/røget, pålæg
    730	25.9	Pizza med tunfisk, dybfrost
    731	55.0	Flødeskumskage, kartoffelkage
    732	0.0	Kalkun, kød, rå
    734	0.0	Grisekød, skinkemignon af lårtunge, helt afpudset, rå
    735	7.7	Loganbær, frosne
    736	34.8	Rugbrød, med sigtet mel (soft) og fedtrige frø, industrifremstillet
    737	0.0	Stenbider, rå
    738	0.0	And, brystkød, rå
    739	0.0	Grisekød, filet, helt afpudset, rå
    740	3.0	Forårsløg, rå
    742	5.0	Lever, okse, rå
    743	0.0	Grisefilet, røget, pålæg
    744	52.7	Tørkage, napoleonshatte
    745	46.3	Hvedebrød, toastbrød, groft, industrifremstillet
    746	0.0	Grisekød, skinke af yderlår, helt afpudset, råt
    747	3.5	Lever, ande, rå
    748	52.0	Marcipanprodukt, m/chokolade, uspec.
    749	0.0	Hamburgerryg, røget
    750	0.0	Hamburgerryg, kogt
    751	5.1	Tun i tomat, konserves
    752	2.9	Savoykål, rå
    753	1.2	Asparges, uspec., rå
    754	0.0	Kylling, bryst (filet), kogt, pålæg
    756	5.4	Citronskal, rå
    757	9.1	Pistacienød, tørristet med salt
    760	41.0	Kirsebærsaft, sød, koncentreret (pr. 100 g)
    761	41.0	Ribssaft, sød, koncentreret (pr. 100 g)
    762	41.0	Hindbærsaft, sød, koncentreret (pr. 100 g)
    763	41.0	Jordbærsaft, sød, koncentreret (pr. 100 g)
    764	5.7	Grønne bønner, rå
    765	42.2	Dild, tørret
    766	43.9	Pølsebrød
    767	4.1	Selleri, blade, rå
    768	0.0	Helt, rå
    769	7.1	Tyttebær, rå
    770	0.0	Oksekød, inderlår uden kappe, rå
    771	0.0	Grisekød, mørbrad, afpudset, rå
    772	62.6	Knækbrød, hvede-, fint
    773	0.0	Harekød, uspec., råt
    774	0.0	Ørred, regnbue-, rå
    775	10.5	Koriander, frø
    776	0.7	Hjerte, høne (kylling), råt
    777	0.0	Grisekød, uspec., magert, råt
    778	1.5	Torsk, rogn, rå
    781	3.0	Lever, gris, rå
    783	0.0	Krabbekløer, rå
    784	1.1	Krabbekløer, konserves
    785	0.0	Kalkun, kød og skind, rå
    786	42.8	Grovfranskbrød
    787	42.0	Marcipan
    789	0.0	Grisekød, bov, helt afpudset, rå
    790	45.0	Hvedebrød, kastanjebrød
    791	43.0	Hyldebærsaft, sød, koncentreret (pr. 100 g)
    793	12.5	Fennikel, frø
    794	66.2	Marmelade, engelsk type
    795	0.0	Kylling, kød, rå
    796	0.0	Lammekød, kølle, afpudset, rå
    797	0.0	Hvalkød, råt
    798	0.0	Kalvekød, magert, råt
    799	2.0	Blomkål, dansk, rå
    800	0.5	Krabbe, kogt
    801	17.5	Kartoffel, kogt
    802	0.0	Rype, kød, rå
    803	49.0	Abrikosmarmelade
    804	42.9	Chokolade, fløde, med nødder
    805	0.0	Oksekød, tykstegsfilet uden kappe, rå
    806	9.8	Pinjekerner, tørret
    807	0.0	Kaninkød, uspec., råt
    808	5.3	Peber, chili, rå
    812	0.0	Sælkød, råt
    813	48.6	Flûte, groft, industrifremstillet
    815	29.4	Cashewnød, tørristet
    816	49.3	Hvedebrød, bolle, italiensk type, industrifremstillet
    818	0.0	Oksekød, uspec., helt magert, råt
    819	0.0	Oksekød, klump uden kappe, rå
    821	5.7	Kaviar, uægte (lodderogn)
    823	78.1	Morgenmadsprodukt, Guldkorn
    824	3.7	Porre, rå
    825	0.0	Tun i vand, konserves
    827	24.9	Flødeskumskage, walesbolle/-kringle
    828	0.0	Roastbeef, pålæg
    830	29.6	Flødeskumskage, uspec.
    831	0.0	Oksekød, mørbrad, afpudset, rå
    832	0.0	Fårekød, kølle, rå
    833	32.2	Frugtpålæg, figen
    835	41.5	Koriander, blade, tørrede
    836	44.9	Hvedebrød, trekornsbrød
    837	37.1	Bondebrød med fedtrige frø, industrifremstillet
    838	51.0	Hvedebrød, bolle, fin, industrifremstillet
    839	44.9	Kartoffel, chips (franske kartofler)
    840	47.0	Appelsinmarmelade
    841	0.0	Grisekød, bagskank uden svær, rå
    842	0.0	Ørred, dam-, sø-, rå
    843	0.2	Spinat, hakket, dybfrost
    844	0.0	Fasan, kød, rå
    845	23.8	Yams, rå
    846	16.1	Kartoffel, ny (maj til september), rå
    847	20.0	Bøfsandwich med salat og dressing, fastfood
    848	0.9	Æg, and, rå
    854	0.0	Grisekød, tunge, rå
    855	47.0	Kiwimarmelade
    856	0.0	Tunge, gris, saltet
    859	56.7	Frugtpålæg, uspec.
    860	0.0	Due, vildt, kød, rå
    861	47.1	Franskbrød
    862	47.0	Solbærsaft, sød, koncentreret (pr. 100 g)
    863	47.3	Hvedebrød, valnøddebrød
    864	8.1	Peanuts, (jordnød, ristet og saltet)
    866	0.0	Brisling, rå
    867	1.2	Koriander, blade, friske
    868	0.7	Bambusskud, konserves, saltet
    869	0.7	Bambusskud, konserves, usaltet
    870	0.0	Oksekød, skank (osso buco), rå
    871	0.0	Oksekød, højrebsfilet, afpudset, rå
    872	1.1	Syre (krydderplante), rå
    874	3.6	Kvark, 45+
    875	0.9	Æg, gås, rå
    876	94.0	Sukker, brun farin
    877	4.0	Kaffe, instant, decaffeinated, pulver (pr. 100 g)
    878	2.0	Asparges, hvide, rå
    879	0.0	Oksekød, yderlår, råt
    880	69.0	Rosin uden kerner
    881	49.0	Solbær, syltede
    882	0.0	Kylling, ben, kød og skind, rå
    884	48.0	Solbærmarmelade
    886	0.0	Kylling, lår, kød og skind, rå
    887	49.3	Flûte med fedtrige frø, industrifremstillet
    888	0.1	Grønkål, frossent
    889	0.0	Kørvel, hakket, dybfrost
    891	0.0	Oksekød, lårtunge, rå
    892	29.6	Melbanan, plantain, rå
    894	68.3	Tyggegummi, med sukker, uspec.
    895	16.1	Cherimoya, rå
    896	0.0	Hellefisk, gravad
    897	0.0	Hellefisk, rå
    898	68.0	Knækbrød, fladbrød
    899	45.1	Hvedebrød, sandwich/toastbrød med fedtrige frø, industrifremstillet
    900	0.6	Wienerpølse, konserves
    902	0.0	Kongeål (pighaj), rå
    903	69.4	Bolcher, blandede
    904	0.0	Tun, rå
    905	0.0	Kalkunkød, hakket, 0-5% fedt, råt
    906	20.0	Likør, kaffe med fløde (pr. 100 g)
    907	0.0	Kylling, bryst, kød og skind, rå
    908	47.0	Nougat
    909	0.0	Oksekød, uspec., magert, råt
    911	0.4	Oksekød, tunge, rå
    913	0.9	Tunge, kalv, saltet
    914	2.8	Broccoli, kogt
    915	50.0	Marmelade, uspec.
    916	50.0	Kirsebærmarmelade
    917	14.7	Sild, paneret, stegt, i lage
    921	0.0	Laks, atlantisk, vild, konserves
    922	0.8	Tomatketchup, stærk
    923	0.6	Hestekød, råt
    924	2.8	Sardin, i tomat, konserves
    925	1.9	Kyllingepølse, pålæg
    927	0.1	Champignon, konserves
    929	44.3	Hvedebrød, solsikkebrød
    930	1.3	Purløg, rå
    932	6.5	Kumquat, guldorange, dværgappelsin, rå
    933	0.9	Kalvekød, Tunge, rå
    935	0.0	Grisekød, skinkeculotte af yderlår, ca. 2 mm spæk, rå
    936	4.6	Krydderskinke, udbenet
    937	9.8	Pastinak, rå
    938	17.7	Kartoffel, efterår (oktober til januar), rå
    939	36.8	Maniok, kassava, rå
    940	0.0	Oksekød, inderlår med kappe, rå
    942	0.0	Oksekød, hakket, 10-15% fedt, rå
    943	2.4	Tyggegummi, uden sukker, uspec.
    944	0.0	Oksekød, mellemskært, råt
    945	0.0	Grisekød, hakket, 5-10% fedt, råt
    946	17.1	Kartoffel, gammel (februar - juni), rå
    948	0.0	Klipfisk, rå
    949	0.0	Grisekød, nakkefilet, helt afpudset (Nakkekotelet), rå
    950	12.4	Jordskok, rå
    952	46.8	Likør, kaffe (pr. 100 g)
    955	0.0	Gås, kød, rå
    956	53.8	Rundstykke, spansk
    957	1.0	Grønkål, konserves
    958	0.5	Spinat, konserves
    959	0.0	Kylling, kød og skind, rå
    960	3.7	Makrel i tomat, konserves
    961	0.1	Champignon, rå
    962	61.3	Roulade, abrikos
    966	0.0	Oksekød, tykstegsfilet med kappe, rå
    967	72.5	Kiks, Marie
    969	0.2	Karse, frisk
    970	4.0	Bønnespirer, mung, rå
    971	42.7	Lakrids, sød
    972	46.0	Hindbærmarmelade
    973	0.0	Grisekød, skinkesteg af yderlår, med svær, rå
    975	0.0	Gaffelbidder
    976	7.3	Persillerod, rå
    977	74.5	Vallepulver, tørret
    978	4.0	Bønnespirer, uspec., rå
    979	0.4	Minarine, 30 %, vegetabilsk fedt
    980	0.0	Oksekød, tykbov (marvpibebov), rå
    981	0.1	Torsk, rogn, røget
    982	4.7	Medisterpølse, rå
    984	0.0	Kalvekød, middelfedt, råt
    985	0.0	Grisekød, bov med svær, rå
    986	0.5	Smørbart blandingsprodukt, 80% fedt
    987	79.0	Skumfiduser, uspec.
    988	0.0	Grisekød, uspec., ca. 10 % fedt, råt
    989	0.2	Sylte
    990	0.0	Kylling, vinge, kød og skind, rå
    991	40.0	Hvedebrød med fedtrige frø, store, industrifremstillet
    993	0.5	Brisling (sardin), i tomat, konserves
    994	0.0	Lammekød, bov, rå
    995	0.0	Fasan, kød og skind, rå
    997	58.0	Jordbærmarmelade
    998	0.0	Laks, atlantisk, vild, koldrøget
    1001	87.9	Pastiller, sukkerfri, uspec.
    1002	0.0	Hellefisk, røget
    1003	0.0	Grisekød, kam uden svær, ca. 3 mm spæk, rå
    1005	1.9	Blomkål, importeret, rå
    1006	95.0	Fruktose
    1007	0.0	Salt, stensalt, køkkensalt
    1008	67.7	Karameller, blandede
    1010	4.7	Leverpostej
    1011	59.0	Æblegele
    1013	59.0	Solbærgele
    1014	45.7	Grovbolle
    1015	0.6	Smør, usaltet
    1016	0.0	Gåsefedt
    1017	0.0	Lammekød, kølle, med fedt, rå
    1018	0.0	Plantemargarine, 80%, stege/bage
    1019	0.0	Oksekød, tykkam, rå
    1020	0.0	Margarine, 80 %, bordbrug, blød, vegetabilsk fedt
    1021	0.0	Skinke, røget, kogt
    1022	59.6	Chokolade, mørk
    1023	9.0	Tomatsuppe, spiseklar
    1024	11.0	Sild, marineret, kryddersild
    1025	3.9	Kødrand, dybfrost
    1026	0.0	Sild, røget
    1029	0.0	Grisekød, skinkeculotte af yderlår, ca. 5 mm spæk, råt
    1031	2.8	Laks, atlantisk, vild, gravad
    1032	0.0	Margarine, 80 %, bordbrug, vegetabilsk fedt
    1034	10.0	Ansjos, marineret, konserves
    1035	0.0	Brisling (ansjovis), marineret, konserves
    1036	0.1	Margarine, 80 %, stegning/bagning, animalsk og vegetabilsk fedt
    1037	0.0	Høne, kød og skind, rå
    1038	0.0	Margarine, 80 %, bordbrug, animalsk og vegetabilsk fedt
    1040	0.0	Oksekød, spidsbryst, råt
    1041	0.0	Poulard, kød og skind, rå
    1042	0.0	Oksekød, tyndbov + mellembov, rå
    1043	3.8	Skinkepølse, pålæg
    1044	0.6	Margarine, gennemsnit
    1045	36.6	Flødeskumskage, gåsebryst
    1047	46.2	Hvedebrød, bolle, grov, med fedtrige frø, industrifremstillet
    1048	4.8	Skummetmælk, økologisk
    1049	4.8	Skummetmælk
    1051	3.8	Bambusskud, rå
    1052	0.6	Smør, saltet
    1053	0.0	Oksekød, uspec., middelfedt, råt
    1054	8.0	Sild, marineret, i madeirasauce
    1055	7.3	Passionsfrugt, rå
    1056	3.8	Pølse, bierwurst
    1057	65.7	Syltetøj, uspec.
    1058	0.0	Grisekød, rullesteg af slag, råt
    1059	56.9	Roulade, hindbær
    1060	0.0	Bayonneskinke, udbenet
    1061	3.5	Sukkerært (mangetout), rå
    1062	60.0	Roulade, uspec.
    1063	51.5	Rundstykke
    1064	0.0	Oksekød, culotte, rå
    1065	83.3	Lakrids, uspec.
    1066	4.8	Minimælk, 0.5 % fedt
    1067	0.0	Oksekød, hakket, 15-20% fedt, rå
    1068	7.5	Kærnemælk med citronsaft
    1069	0.0	Oksekød, tyndsteg med mørbrad, rå
    1070	0.0	Kalv- og svinekød, hakket kalv og flæsk, 15-20% fedt, råt
    1071	38.8	Flødeskumskage, medalje
    1074	0.9	Jagtpølse, pålæg
    1075	28.5	Kaffebønne, ristet, formalet (pr. 100 g)
    1076	0.0	Grisekød, hakket, 15-20% fedt, råt
    1077	0.0	Grisekød, kogestykke af bryst uden svær, ca. 2 mm spæk, rå
    1078	14.3	Sild, marineret, i karrysauce
    1079	73.6	Kakao, instant, med mælk, pulver (pr. 100 g)
    1080	17.0	Rødspætte, filet, paneret, friturestegt
    1081	28.7	Risklid
    1082	0.0	Oksekød, tyndstegsfilet med fedtkant, rå
    1083	57.7	Tørkage, kransekage
    1084	41.8	Hvedekim, rå
    1087	1.2	Kuller, paneret, stegt
    1088	0.0	Tun i olie, konserves
    1089	10.5	Skorzonerrod, rå
    1090	0.0	Fårekød, bov, rå
    1091	0.0	Kylling, kød og skind, grillstegt
    1092	59.6	Chokolade, koge-
    1093	4.3	Wienerpølse, kogt, fastfood
    1094	32.0	Flødeskumskage, napoleonskage
    1095	2.1	Mælkebøtte, blade, rå
    1096	24.4	Kanel, stang
    1098	76.7	Sirup
    1099	1.2	Paté, pålæg
    1100	0.7	Kantarel, rå
    1101	0.8	Kødpølse, pålæg
    1102	26.4	Sapote, stor sapodil, rå
    1103	0.0	Flæskesvær, snacks
    1104	3.8	Malakoffpølse, pålæg
    1105	0.0	Makrel, filet, naturel, konserves
    1106	24.4	Ribbensstegssandwich
    1107	9.3	Cacaoskummetmælk
    1108	9.3	Cacaoskummetmælk (UHT)
    1109	0.0	Oksekød, højrebsfilet med kappe, rå
    1110	0.1	Camembert, 30+
    1111	0.3	Lucernespirer, rå
    1112	0.0	Grisekød, uspec., ca. 20 % fedt, råt
    1114	75.3	Lakrids, salt
    1115	66.5	Kiks, 20-30% fuldkorn, digestivetype
    1117	0.0	Grisekød, mellemkam med svær, rå
    1118	74.4	Vingummi
    1120	0.0	Brisling (sardin), i olie, konserves
    1121	0.0	Sardin, i olie, konserves
    1122	64.2	Kiks til ost, Cream Crackers
    1124	0.0	Grisekød, kogestykke af bryst med svær, rå
    1125	6.6	Modermælk, colostrum
    1126	56.4	Morgenmadsprodukt, Havrefras
    1128	3.8	Pølse, cervelatpølse, pålæg
    1131	57.0	Mintgele
    1132	0.0	Sild, høstsild, fedsild, rå
    1134	7.5	Spædbørnsmad, modermælkserstatning, lavt jernindhold, drikkeklar
    1135	52.4	Vekao
    1136	4.1	Medisterpølse, røget
    1137	0.0	Bacon i skiver, rå
    1138	34.5	Sandwich med skinke og ost, toasted, fastfood (Parisertoast)
    1142	6.7	Lucerne, alfalfa, frø
    1143	4.3	Wienerpølse
    1147	12.5	Dressing, mayonnaise
    1148	73.5	Rugsigtemel (udmalingsgrad ca. 70 %)
    1149	0.0	Oksekød, entrecote med kappe, rå
    1150	0.0	Kippers i olie, konserves
    1152	0.0	Spegesild
    1153	3.8	Letmælkskefir
    1154	4.6	Letmælk, økologisk
    1156	7.8	Dressing, olie-eddike
    1157	4.0	Muskatnød, hel
    1158	0.0	Rullepølse, pålæg
    1159	4.4	Rosenkål, vinter (januar til april), rå
    1160	0.9	Kørvel, rå
    1161	0.6	Pølse, bratwurst, thüringer
    1162	12.2	Jordnøddesmør
    1163	0.0	Pølse, krakowpølse
    1164	16.1	Majs, kerner, konserves
    1166	41.0	Æble, tørret
    1167	6.9	Modermælk, overgangsmælk (10. dag efter fødslen)
    1169	10.5	Yoghurt, med frugt, 1.5 % fedt
    1171	0.0	Kalvekød, fedt, råt
    1172	0.0	Sprængt nakke, grisekød
    1173	61.9	Småkage, uspec.
    1174	3.0	Fløde 38 %, piskefløde
    1176	75.1	Honning
    1178	3.1	Sojadrik, kommercielt tilberedt, ikke beriget
    1180	7.2	Modermælk, moden
    1181	2.2	Creme fraiche 38 %
    1182	0.0	Laks, atlantisk, vild, saltet
    1184	18.0	Blodpølse, kogt
    1187	0.3	Æg, høne, blomme, saltet, pasteuriseret
    1188	0.0	Bækforel, filet, røget
    1189	9.4	Cacaomælk (UHT)
    1190	0.0	Gelatine
    1191	0.4	Minarine, gennemsnit
    1192	4.3	Wienerpølse, ristet, fastfood
    1193	4.3	Pekannød, olieristet
    1194	4.3	Pecannød, tørristet
    1195	0.4	Minarine, 40 %, vegetabilsk fedt
    1196	4.4	Rosenkål, efterår (oktober til december), rå
    1198	48.8	Boghvedemel
    1199	14.3	Gær, tørret
    1200	0.0	Due, vildt, kød og skind, rå
    1201	0.0	Grisekød, stegestykke af bryst, uden svær, ca. 2 mm spæk, rå
    1202	1.0	Smelteost, 20+
    1203	0.0	Danbo, 20+
    1204	20.1	Tang, kombu, tørret
    1205	8.8	Cacaomælk
    1206	73.6	Kakao, instant, uden mælk, pulver (pr. 100 g)
    1207	1.6	Gærekstrakt, marmite
    1209	27.4	Pommes frites, friturestegt, fastfood
    1210	10.3	Æg, blomme, tilsat sukker, pasteuriseret, dybfrost
    1211	0.0	Ost, fast, 20+, alle typer
    1215	2.1	Flødeost, 60+
    1216	14.5	Tomatpure, koncentreret
    1217	10.9	Sojabønner, tørrede, rå
    1218	10.9	Kødekstrakt, terning
    1220	0.0	Makrel, røget
    1221	0.0	Kogt oksebryst, pålæg
    1224	66.4	Kammerjunkere
    1225	78.1	Risengryn, grødris, polerede, rå
    1226	0.0	Skinke, røget
    1227	0.4	Smelteost, 30+
    1228	0.1	Brie, 45+
    1229	8.5	Kylling, kød og skind, paneret, friturestegt
    1230	0.2	Æg, høne, blomme, rå
    1232	0.0	Oksekød, uspec., fedt, råt
    1233	0.0	Oksekød, tyndbryst, råt
    1234	0.0	Lammekød, uspec., råt
    1235	0.1	Camembert, 45+
    1236	0.0	Kylling, kød og skind, friturestegt
    1237	0.0	Oksekød, tykbryst, råt
    1238	0.2	Sildepostej
    1240	76.4	Boghvedegryn, rå
    1243	0.2	Feta, 50+
    1244	0.1	Skummetmælksost, max. 5+
    1246	8.6	Tomatpure
    1248	0.0	Ål, rå
    1249	0.0	Grisekød, stegestykke af bryst med svær, rå
    1251	0.0	Oksekød, tværreb, råt
    1252	78.1	Ris, polerede, rå
    1253	16.0	Bouillon, oksekød, koncentreret, terning
    1255	78.1	Rismel
    1256	10.5	Kakao, pulver (pr. 100 g)
    1257	1.8	Oliven, sorte, saltede, i olie
    1258	67.0	Rugmel, halvsigtet (udmalingsgrad ca. 85 %)
    1259	0.0	Danbo, 30+
    1261	0.0	Oksekød, slag, råt
    1262	18.4	Tomatketchup
    1265	4.6	Sødmælk (UHT)
    1266	4.4	Sødmælk, økologisk
    1268	0.0	Lammekød, rygstykke, råt
    1269	0.0	Grisekød, uspec., fedt, råt
    1270	10.6	Yoghurt med jordbær
    1271	78.1	Ris, parboiled, rå
    1272	84.2	Kartoffelmel
    1273	10.6	Yoghurt med skovbær
    1274	0.0	Ost, fast, 30+, alle typer
    1275	56.7	Spædbørnsmad, modermælkserstatning, højt jernindhold, pulver
    1276	51.1	Fersken, tørret
    1277	0.1	Camembert, 50+
    1284	10.7	Yoghurt med peach melba
    1286	10.3	Yoghurt, sødmælk, med frugt
    1288	0.0	Maribo, 30+
    1289	10.3	Yoghurt med pære og banan
    1290	10.3	Yoghurt med kirsebær
    1291	3.5	A38, acidophilus tykmælk af sødmælk, 3,5% fedt
    1292	3.0	Birkes, frø
    1294	56.0	Bygmel
    1295	84.1	Pastiller, med sukker, uspec.
    1296	26.9	Pasta, kogt
    1297	88.3	Majsmel
    1299	0.0	Mozzarella, 30+
    1301	56.5	Hvedemel
    1302	0.0	Ål, røget
    1304	2.2	Flødeost, 70+
    1305	9.3	Yoghurt med müsli
    1308	72.1	Hvedemel, bagerimel
    1311	75.0	Hvedegryn, mannagryn
    1312	37.8	Bagepulver
    1313	0.1	Brie, 50+
    1314	8.1	Grønne ærter, konserves
    1315	0.0	Lammekød, slag, råt
    1316	0.0	Lammekød, bryst, råt
    1317	4.5	Bønnespirer, soja, rå
    1318	0.0	Samsø, 30+
    1320	4.4	Gedemælk
    1323	0.0	Tidselolie
    1333	0.0	Majskimolie
    1334	48.7	Theboller o.l. (bløddejsboller)
    1335	0.0	Hvedekimolie
    1345	0.0	Bomuldsfrøolie
    1351	100.0	Sorbitol
    1355	0.0	Palmeolie
    1364	0.0	Kakaosmør
    1369	6.8	Sennep, pulver
    1377	0.0	Palmekerneolie
    1380	0.0	Jordnøddeolie
    1382	0.0	Solsikkeolie
    1384	0.0	Valnøddeolie
    1390	7.2	Rødbede, dansk, rå
    1391	1.4	Grønkål, dansk, rå
    1394	1.8	Salat, Iceberg, dansk, rå
    1396	0.0	Torsk, levertran
    1406	13.4	Melboller, dybfrost
    1412	0.0	Sesamolie
    1413	2.2	Salat, Iceberg, importeret, rå
    1414	99.3	Sukker, brunt rørsukker
    1415	0.0	Majsolie
    1418	0.0	Hørfrøolie
    1420	39.9	Rugbrød, soft, uden fedtrige frø, uden kerner, industrifremstillet
    1427	49.9	Hvedebrød, italiensk type, stort, detailbageri
    1429	0.0	Vindruekerneolie
    1440	0.0	Kokosolie
    1454	0.0	Levertran (Sej)
    1455	0.0	Oksetalg
    1461	0.0	Sojaolie
    1465	20.7	Fiskefilet, paneret, friturestegt, fastfood
    1467	0.0	Olivenolie
    1483	0.0	Rapsolie
    1485	1.6	Selleri, rod, dansk, rå
    1492	0.0	Rucola, rå
    1507	2.0	Græskarkerner, tørret
    1512	46.8	Hvedemel, durum
    1521	47.4	Hvedebrød, fint, store, industrifremstillet
    1522	50.1	Hvedebrød, fint, store, detailbageri
    1523	43.9	Hvedebrød, groft, store, industrifremstillet
    1524	46.9	Hvedebrød, groft, store, detailbageri
    1548	0.0	Tigerreje, opdræt, rå, dybfrost
    1549	0.0	Reje, sort tiger-, opdræt, kogt, dybfrost
    1552	0.0	Laks, atlantisk, opdræt, koldrøget
    1553	0.0	Laks, atlantisk, opdræt, varmrøget
    1570	59.3	Hvid hvede, melmix
    1573	61.7	Småkage, hvede, traditionelle danske, industrifremstillet
    1574	58.4	Småkage, cookie (amerikansk type), industrifremstillet
    1575	61.2	Småkage, havreflager, industrifremstillet
    1576	66.0	Småkage, brunkage, industrifremstillet
    1577	67.2	Småkage, pebernød, industrifremstillet
    1578	49.2	Småkage, klejne, industrifremstillet
    1579	47.1	Småkage, med lavt sukkerindhold (sukkerfri, light) industrifremstillet
    1580	48.6	Småkage, kokoskager, industrifremstillet
    1581	58.1	Kage, trøffelprodukt / koldprodukt, industrifremstillet
    1582	59.9	Kransekage, industrifremstillet
    1584	3.7	Babymajs, rå
    1585	7.8	Pomelo, rå
    1586	63.7	Kiks, rug
    1587	59.2	Kiks, hvede, sød, med tyk chokolade
    1588	66.1	Kiks, dobbelte, hvede, søde
    1589	57.9	Kiks, havre, søde
    1590	58.0	Kiks, havre, søde, med chokolade
    1591	57.8	Müslibar
    1592	63.0	Vaffelrør
    1595	61.8	Kiks, grov med frugt eller grønt
    1596	4.6	Skummetmælk, 0.1 % fedt
    1597	3.5	Yoghurt naturel, 1.5 % fedt
    1598	3.8	Yoghurt naturel, 0.1 % fedt
    1607	44.0	Hvid hvede brød, groft, store, detailbageri
    1608	41.5	Hvid hvede bolle, grov, industrifremstillet
    1609	40.1	Hvid hvede brød, groft, store, industrifremstillet
    1610	0.0	Sild, Østersø, uspecificeret, rå
    1611	0.0	Oksekød, hakket, 5-10% fedt, rå
    1612	0.0	Grisekød, hakket, 10-15% fedt, råt
    1613	0.0	Kalkunkød, hakket, 5-10% fedt, råt
    1615	22.5	Burger med lille bøf, salat og dressing, fastfood
    1616	12.5	Burger med medium bøf, salat og dressing, fastfood
    1617	15.0	Burger med stor bøf, salat og dressing, fastfood
    1618	19.2	Burger med bøf og bacon, salat og dressing, fastfood
    1619	12.7	Burger med bøf og ost, salat og dressing, fastfood
    1620	8.9	Burger med bøf, bacon og ost, salat og dressing, fastfood
    1621	14.3	Burger med kylling, salat og dressing, fastfood
    1622	28.9	Sandwich med kylling, salat og dressing, fastfood
    1623	13.1	Sandwich med kylling og bacon, salat og dressing, fastfood
    1624	26.1	Sandwich med skinke og ost, salat og dressing, fastfood
    1625	24.1	Sandwich med æg / rejer, salat og dressing, fastfood
    1626	24.8	Sandwich med fisk, salat og dressing, fastfood
    1627	23.7	Sandwich med kebab, salat og dressing, fastfood
    1628	20.1	Sandwich med ribbenssteg, rødkål og agurk, fastfood
    1629	19.9	Trekantsandwich med kylling og bacon, salat og dressing, fastfood
    1630	21.1	Trekantsandwich med skinke og ost, salat og dressing, fastfood
    1631	20.4	Trekantsandwich med æg, salat og dressing, fastfood
    1632	23.9	Sandwich med frikadelle, salat og dressing, fastfood
    1633	12.2	Pitasandwich med kebab, salat og dressing, fastfood
    1634	18.0	Pitasandwich med kylling, salat og dressing, fastfood
    1635	15.1	Pitasandwich med rejer, salat og dressing, fastfood
    1636	14.8	Pitasandwich med falafel, salat og dressing, fastfood
    1637	19.6	Pitasandwich med salat og dressing, fastfood
    1638	11.6	Dürumrulle med kebab, salat og dressing, fastfood
    1639	4.0	Pølse med bacon, ristet, fastfood
    1640	18.0	Fransk hot dog, fastfood
    1641	20.8	Hot dog, almindelig, fastfood
    1642	26.9	Pølsemix med pommes frites, fastfood
    1643	23.4	Kebabmix med pommes frites, friturestegt, fastfood
    1644	0.0	Kylling, grillstegt, fastfood
    1645	19.1	Kyllingenuggets, friturestegt, fastfood
    1646	28.3	Pizza med tomat og ost, fastfood
    1647	26.7	Pizza med fisk, tomat og ost, fastfood
    1648	25.4	Pizza med salami, tomat og ost, fastfood
    1649	26.8	Pizza med grønt og frugt, tomat og ost, fastfood
    1650	29.5	Pizza med kød, tomat og ost, fastfood
    1651	22.4	Pizza med kød og fisk, tomat og ost, fastfood
    1652	20.7	Fiskefilet, paneret, stegt, delikatesse
    1653	0.0	Tun, gulfinnet, rå
    1654	0.0	Reje, dybvands, kogt, i lage
    1655	1.3	Laks, atlantisk, opdræt, gravad
    1656	20.2	Skrubbe, filet, paneret, rå, dybfrost
    1657	13.8	Fiskepinde, panerede, dybfrost
    1658	0.0	Laks, atlantisk, opdræt, rå
    1659	0.0	Laks, Stillehavs-, vild, rå
    1660	0.0	Hajmalle, rå, dybfrost
    1661	4.1	Blåmusling, kogt
    1662	0.4	Æg, høne, burhøns, rå
    1663	0.4	Æg, høne, frilands høns, rå
    1664	0.4	Æg, høne, skrabehøns, rå
    1665	0.4	Æg, høne, økologisk drift, rå
    1666	0.4	Æg, høne, kogt, dybfrost
    1667	0.6	Æg, høne, blomme, pasteuriseret
    1668	0.4	Æg, høne, røræg, industrifremstillet
    1669	0.4	Æg, høne, røræg mix, industrifremstillet
    1670	35.7	Rugbrød, mørkt, industrifremstillet
    1671	36.5	Rugbrød, fuldkorn, industrifremstillet
    1672	45.7	Hvedebrød, groft, med fedtrige frø, stort, detailbageri
    1673	41.0	Rugbrød, kun groft rugmel, detailbageri
    1674	41.1	Rugbrød, kun groft rugmel, med hele kerner, detailbageri
    1675	34.0	Rugbrød, kun groft rugmel, med fedtrige frø, detailbageri
    1676	33.0	Rugbrød, med sigtet mel (soft) og fedtrige frø, detailbageri
    1677	5.0	Yoghurt, med frugt, 0.1 % fedt, uden tilsat sukker
    1678	2.6	Hytteost, 10+
    1679	2.2	Hytteost, 5+
    1680	93.5	Lactose, pulver
    1681	12.6	Yoghurt med frugt, 0.4 % fedt
    1682	9.4	Koldskål
    1683	11.2	Milkshake
    1684	0.9	Smørbart blandingsprodukt, 75% fedt
    1685	0.4	Smørbart blandingsprodukt, let, 57% fedt
    1686	0.0	Grisekød, skinkeklump, helt afpudset, rå
    1687	0.0	Grisekød, bryst med svær, rå
    1688	0.0	Grisekød, filet, 0-1 mm fedtkant, rå
    1689	0.0	Grisekød, kæbe, afpudset, rå
    1690	6.6	Havredrik, ikke beriget
    1691	8.4	Risdrik, ikke beriget
    1692	3.7	Mandeldrik, ikke beriget
    1693	4.0	Skyr, 0.2 % fedt
    1694	6.9	Galia melon, rå
    1695	34.3	Flødeskumskage, chokoladebolle
    1697	11.9	Kommen, rå
    1698	26.3	Spidskommen, rå
    1699	1.4	Tahin, lys
    1700	9.1	Risdrik, tilsat calcium
    1701	5.6	Havredrik, tilsat calcium
    1702	2.4	Sojadrik, tilsat calcium
    1703	47.7	Hvedebrød, bolle, italiensk type, detailbageri
    1704	49.6	Hvedebrød, pitabrød, fint
    1705	47.1	Hvedebrød, pitabrød, groft
    1707	48.1	Morgenmadsprodukt, med klid
    1708	2.2	Havtorn, rå
    1712	0.0	Kalvekød, culotte, rå
    1721	3.8	Peberfrugt, gul, rå
    1722	50.6	Speltmel, sigtet
    1723	47.7	Speltmel, fuldkorn
    1724	44.8	Quinoa, hvid, rå
    1725	52.8	Quinoa, rød, rå
    1726	42.3	Quinoa, sort, rå
    1727	37.0	Rugmel, uspec.
    1728	1.8	Chiafrø
    1729	39.8	Perlespelt
    1730	46.5	Perlebyg
    1731	0.0	Flydende olie margarine
    1732	0.0	Flydende olie margarine, beriget med A- og D-vitamin
    1733	0.0	Plantemargarine, 80%, stege/bage, beriget med A- og D-vitamin
    1734	0.0	Plantemargarine, 80%, stege/bage, beriget med A-vitamin
    1735	0.0	Plantemargarine, 75%, stege/bage, beriget med A-vitamin
    1736	0.0	Plantemargarine, 60%, bordbrug, blød, beriget med A-vitamin
    1737	0.0	Minarine, 40%, bordbrug, blød, beriget med A- og D-vitamin
    1739	0.0	Oksekød, hakket, 8-12% fedt, rå
    1740	0.0	Kyllingekød, hakket, 3-10% fedt, rå
    1741	0.1	Babyspinat, rå
    1743	1.1	Salat, hjerte, rå
    1744	6.4	Græskar, hokkaido, dansk, rå
    1745	8.1	Græskar, butternut squash, rå
    1747	11.5	Valle protein pulver
    1748	80.1	Riskiks/riskage, poppede brune ris
    1749	0.2	Spinat, helbladet, dybfrost
    1750	3.6	Rødkål, dansk, rå
    1751	2.9	Spidskål, dansk, rå
    1752	9.7	Pastinak, dansk, rå
    1753	0.0	Kalvekød, cuvette, rå
    1754	0.0	Kalvekød, Wienerschnitzel af inderlår, afpudset, rå
    1755	0.0	Kalvekød, tykstegsfilet, rå
    1756	0.0	Kalvekød, tyndstegsfilet, rå
    1758	0.0	Oksekød, cuvette, rå
    1759	0.0	Oksekød, flanksteak, rå
    1760	4.0	Gulerødder, importeret, uden skræl, rå
    1761	4.5	Gulerødder, dansk, uden skræl, rå
    1762	10.9	Pastinak, importeret, rå
    1763	1.7	Selleri, rod, importeret, rå
    1764	3.7	Flødeyoghurt naturel, 10% fedt (Græsk og Tyrkisk stil)
    1765	3.4	Flødeyoghurt naturel, 2% fedt (Græsk og Tyrkisk stil)
    1766	3.3	A38, acidophilus tykmælk af letmælk, 1,5% fedt
    1767	3.4	A38, acidophilus tykmælk af minimælk, 0,5% fedt
    1768	8.1	Pizza topping (Revet ost, Mozzarella)
    1769	1.9	Skinkeost 30+ (Smelteost med skinke)
    1770	3.7	Rejeost, let, 8% fedt, (Smelteost med rejer)
    1771	0.0	Feta, 5% (Salat-tern)
    1772	2.9	Flødeost, 30-40+
    1773	2.9	Flødeost, 45-55+
    1774	0.1	Brie, 11%
    1775	0.8	Gedeost, blød, 45-55+
    1776	0.0	Gedeost, i saltlage, 20-25%
    1777	0.0	Gedeost, fast, 45+
    1778	0.0	Skæreost, 6%/10+
    1779	0.2	Ost, fast, 45+, Dansk
    1780	0.0	Ost, fast, 50+, Dansk
    1781	0.0	Kalvekød, bryst, rå
    1782	0.0	Oksekød, bryst, rå
    1783	12.1	Pålæg i skiver, med hvedeprotein
    1784	4.0	Seitan
    1785	0.7	Hakket, med mycoprotein
    1786	3.3	Hakket, med sojaprotein
    1787	1.1	Hakket bolle, med sojaprotein
    1788	1.0	Stykker, med sojaprotein
    1789	3.9	Pålæg i skiver, med soja- og ærteprotein
    1790	3.8	Hakket, med ærteprotein
    1791	2.5	Pølse, med ærteprotein
    1792	1.2	Pålæg i skiver, med æggehvide
    1793	1.5	Stykker, med mycoprotein
    1794	1.1	Pølse, med sojaprotein
    1795	0.0	Oksekød, filet, marmoreret, rå
    1796	8.8	Surbær (Aroniabær)
    1797	11.5	Havredrik, tilsat calcium og vitaminer
    1798	1.7	Mandeldrik, tilsat calcium
    1799	31.9	Linser, røde, tørrede, rå
    1800	29.2	Linser, grønne, tørrede, rå
    1801	20.5	Bønner, hvide, tørrede, rå
    1802	22.1	Bønner, røde kidney, tørrede, rå
    1803	25.9	Kikærter, tørrede, rå
    1804	27.9	Le Puy linser (delikatesse linser), tørrede, rå
    1805	30.5	Linser, beluga, tørrede, rå
    1806	2.2	Edamamebønner (Sojabønner), pillede, frosne
    1807	3.6	Linser, grønne, kogte, konserves
    1808	6.0	Baked beans (hvide bønner i tomatsauce)
    1809	5.7	Chilibønner (røde kidneybønner i chilisauce)
    1810	6.6	Bønner, røde kidney, kogte, konserves
    1811	4.5	Bønner, røde kidney, kogte, spiseklare
    1812	8.2	Kikærter, lyse, kogte, konserves
    1813	8.0	Kikærter, lyse, dampede, spiseklare
    1814	4.3	Bønner, sorte, kogte, konserves
    1815	10.5	Hvide bønner, tørrede og kogt
    1816	6.2	Bønner, røde kidney, tørret og kogt
    1817	9.0	Blåbær, dybfrost
    1818	6.3	Hindbær, dybfrost
    1819	5.7	Jordbær, dybfrost
    1820	11.6	Majs, dybfrost
    1821	6.0	Ærter, grønne, dybfrost
    1822	1.8	Grønne bønner (haricots verts), dybfrost
    1823	0.9	Blomkål, dybfrost
    1824	0.8	Broccoli, dybfrost
    1825	2.8	Rosenkål, dybfrost
    1826	3.3	Supperurter, dybfrost
    1827	4.6	Rodfrugter, dybfrost
    1828	10.7	Mango, dybfrost
    1829	11.4	Granatæblekerner, dybfrost
    1830	11.6	Ananas, dybfrost
    1831	7.6	Bærmix, dybfrost
    1832	3.0	Baby gulerødder, dybfrost
    1833	3.4	Porrer, dybfrost
    1834	0.1	Avocado, dybfrost
    1835	3.1	Wokmix, økologisk, dybfrost
    1836	2.9	Wokmix, dybfrost
    1837	2.5	Perleløg, dybfrost
    1838	5.4	Bønnemix, dybfrost
    1839	11.9	Rodfrugtfritter, dybfrost
    1840	20.1	Søde kartoffel fritter, dybfrost
    1841	15.1	Kartoffelbåde, dybfrost
    1842	11.1	Halve kartofler, dybfrost
    1843	21.0	Kartoffel spiraler (Curly fries), dybfrost
    1844	16.5	Kartoffel røsti, dybfrost
    1845	20.5	Kartoffel kroketter, dybfrost
    1846	14.3	Steak fries (tykke pommes frites med skræl), dybfrost
    1847	17.1	Pommes frites, bølgeskårne, dybfrost
    1848	10.5	Blåbær, rå
    1849	5.3	Brombær, rå
    1850	4.4	Hindbær, rå
    1851	6.6	Abrikos, rå
    1852	7.8	Blomme, rå
    1853	8.3	Fersken, rå
    1854	11.5	Kirsebær, rå
    1855	10.1	Ananas, rå
    1856	7.3	Grapefrugt, rå
    1857	7.0	Honningmelon, rå
    1858	8.6	Kiwi, rå
    1859	10.6	Mango, rå
    1860	0.0	Vand, postevand (pr. 100 g)
    1861	49.7	Lollandske rosiner (beige-brun ært), tørret
    1862	10.8	Ananasjuice (pr. 100 g)
    1863	8.3	Appelsinjuice (pr. 100 g)
    1864	7.5	Grapefrugtjuice (pr. 100 g)
    1865	9.3	Sveskejuice (pr. 100 g)
    1866	9.5	Æblejuice (pr. 100 g)
    1867	9.5	Blandet frugtjuice (pr. 100 g)
    1868	6.2	Gulerodsjuice (pr. 100 g)
    1869	2.5	Tomatjuice (pr. 100 g)
    1870	3.8	Blandet grøntsagsjuice (pr. 100 g)
    1871	9.0	Blandet frugt- og grøntsagsjuice (pr. 100 g)
    1872	11.3	Frugt smoothie (pr. 100 g)
    1873	11.9	Frugt- og grøntsag smoothie (pr. 100 g)
    1874	38.7	Koncentreret blandet frugt- og bærsaft, tilsat sukker, fortyndes 1+4 (pr. 100 g)
    1875	41.0	Koncentreret blandet frugt- og bærsaft, tilsat sukker, fortyndes 1+5 (pr. 100 g)
    1876	3.8	Koncentreret tranebærsaft, tilsat kunstig sødestof, fortyndes 1+4 (pr. 100 g)
    1877	9.1	Koncentreret blandet frugt- og bærsaft, tilsat kunstig sødestof, fortyndes 1+4 (pr. 100 g)
    1878	11.8	Koncentreret blandet frugt- og bærsaft, tilsat sukker og kunstig sødestof, fortyndes 1+4
    1879	11.0	Frugtnektar, tilsat sukker (pr. 100 g)
    1880	4.8	Frugtnektar, tilsat kunstig sødestof (pr. 100 g)
    1881	9.3	Pærecider, tilsat sukker, alkohol<0,7% (pr. 100 g)
    1882	8.8	Æblecider, tilsat sukker, alkohol<0,7% (pr. 100 g)
    1883	1.2	Pærecider, tilsat kunstig sødestof, alkohol<0,7% (pr. 100 g)
    1884	7.3	Fersken iste, tilsat sukker (pr. 100 g)
    1885	7.4	Citron iste, tilsat sukker (pr. 100 g)
    1886	0.0	Fersken iste, tilsat kunstig sødestof (pr. 100 g)
    1887	4.4	Fersken iste, tilsat sukker og kunstig sødestof (pr. 100 g)
    1888	93.3	Citron iste, tilsat sukker, pulver (pr. 100 g)
    1889	9.7	Sodavand, tilsat sukker (pr. 100 g)
    1890	0.2	Sodavand, tilsat kunstig sødestof (pr. 100 g)
    1891	0.8	Sodavand, tilsat sukker og kunstig sødestof (pr. 100 g)
    1893	10.1	Læskedrik, tilsat sukker, drikkeklar (pr. 100 g)
    1894	41.7	Koncentreret læskedrik, tilsat sukker, fortyndes 1+3 (pr. 100 g)
    1895	39.4	Koncentreret læskedrik, tilsat sukker, fortyndes 1+4 (pr. 100 g)
    1896	40.9	Koncentreret læskedrik, tilsat sukker, fortyndes 1+5 (pr. 100 g)
    1897	47.6	Koncentreret læskedrik, tilsat sukker, fortyndes 1+7 (pr. 100 g)
    1898	61.1	Koncentreret læskedrik, tilsat sukker, fortyndes 1+9 (pr. 100 g)
    1899	1.9	Koncentreret læskedrik, tilsat kunstig sødestof, fortyndes 1+4 (pr. 100 g)
    1900	2.7	Koncentreret læskedrik, tilsat kunstig sødestof, fortyndes 1+5 (pr. 100 g)
    1901	0.7	Koncentreret læskedrik, tilsat kunstig sødestof, fortyndes 1+9 (pr. 100 g)
    1902	0.5	Koncentreret læskedrik, tilsat kunstig sødestof, fortyndes 1+11 (pr. 100 g)
    1903	23.2	Koncentreret læskedrik, tilsat sukker og kunstig sødestof, fortyndes 1+7 (pr. 100 g)
    1904	4.4	Koncentreret læskedrik, tilsat sukker og kunstig sødestof, fortyndes 1+11 (pr. 100 g)
    1905	0.0	Pilsner, almindelig, 4-5 % vol. (pr. 100 g)
    1906	0.0	Pilsner, Classic (Wienerøl), 4-5 % alk. vol. (pr. 100 g)
    1907	0.0	Pilsner, Guldøl, 5-6 % alk. vol. (pr. 100 g)
    1908	0.0	Lagerøl, stærk, 7-8 % alk. vol. (pr. 100 g)
    1909	0.0	Pilsner, let, 2-3 % alk. vol. (pr. 100 g)
    1910	0.7	Pilsner, alkoholfri (pr. 100 g)
    1911	7.0	Mørk hvidtøl, 1-2 % alk. vol. (pr. 100 g)
    1912	0.0	Ale, Mørk, 5-7 % alk. vol. (pr. 100 g)
    1913	0.0	Ale, Lys (blonde), 6-7 % alk. vol. (pr. 100 g)
    1914	0.0	Hvedeøl, lys, tysk weissbier stil, 4-6 % alk. vol. (pr. 100 g)
    1915	0.0	Hvedeøl, belgisk witbier stil, 5-6 % alk. vol. (pr. 100 g)
    1916	0.0	Porter/Stout, 8 % alk. vol. (pr. 100 g)
    1917	0.3	Julebryg, 5-6% alk. vol. (pr. 100 g)
    1918	0.3	Tørret skinke, Serrano
    1919	0.8	Tørret skinke, Schwarzwalder
    1920	0.0	Grisekød, kam uden svær, krogmodnet
    1921	22.0	Chokoladeis af mælk/fløde
    1922	12.2	Chokoladeis, sukkerfri
    1923	19.8	Chokolade is, vegansk
    1924	22.9	Jordbæris af mælk/fløde
    1925	23.9	Karamelis af mælk/fløde
    1926	23.0	Nougatis af mælk/fløde
    1927	23.4	Sorbetis, hindbær
    1928	24.9	Stracciatella is af mælk/fløde
    1929	19.3	Vanilje is, <50% fløde
    1930	18.3	Vanilje is, >50% fløde
    1931	20.6	Vanilje is, uden fløde
    1932	20.5	Vanilje is, vegansk
    1933	18.6	Pindeis, Limonade
    1934	18.3	Pindeis, Limonade m. overtræk
    1935	26.8	Pindeis, vanilje m. choko overtræk
    1936	26.7	Pindeis, vanilje m. choko overtræk og mandler
    1937	18.6	Pindeis, vanilje m. limonade overtræk
    1938	28.0	Pindeis, Vanilje m. solbær og choko overtræk
    1939	25.0	Isbåd, vaffel vaniljeis med jordbærsauce og choko overtræk
    1940	28.6	Vaffelis, vanilje med choko overtræk og nødder
    1941	2.0	Hønsesalat, light
    1942	1.6	Hønsesalat
    1943	2.7	Skinkesalat, light
    1944	2.4	Skinkesalat
    1945	2.9	Tunsalat
    1946	3.1	Italiensk salat
    1947	1.8	Æggesalat
    1948	0.6	Kylling & bacon salat
    1949	14.9	Peberrodssalat
    1950	7.8	Karrysalat
    1951	2.8	Skaldyrssalat
    1952	11.8	Salatdressing, Thousand Island
    1953	6.5	Salatdressing, creme fraiche
    1954	8.8	Salatdressing, hvidløg
    1955	12.6	Fastfood dressing, burger
    1956	6.7	Pesto, peberfrugt
    1957	1.3	Aioli
    1958	5.1	Pesto, basilikum
    1959	6.9	Pesto, tomat (Rød pesto)
    1961	3.8	Salatdressing, Cæsar
    1962	16.4	Salatdressing, Italiensk
    1963	13.5	Salatdressing, Honning/Sennep
    1964	0.3	Mayonnaise
    1965	4.2	Mayonnaise, fedtreduceret
    1966	6.8	Mayonnaise, chili
    1967	3.4	Mayonnaise, vegansk
    1968	13.6	Remoulade
    1969	15.9	Remoulade, fedtreduceret
    1970	23.1	Pizza med skinke og ananas, fastfood
    1971	13.9	Pizza med kebab, salat og dressing, fastfood
    1972	22.1	Forårsrulle med grøntsager, friturestegt, fastfood
    1973	28.5	Ris, kogte
    1974	2.8	Shawarma kebabkød, takeaway
    1975	15.6	Sushi, takeaway
    1976	9.5	Wakame tangsalat med sesamfrø, takeaway
    1977	5.2	Butter chicken, takeaway
    1978	1.0	Salat med kylling, takeaway
    1979	18.1	Pad Thai med rejer, takeaway
    1980	4.9	Kylling i rød karry, takeaway
    1981	4.7	Wokret med oksekød, takeaway
    2384	9.9	Energidrik, tilsat sukker (pr. 100 g)
    2385	0.0	Energidrik, sukkerfri (pr. 100 g)
    2386	5.8	Energidrik, tilsat sukker og kunstig sødestof (pr. 100 g)
    """
}
