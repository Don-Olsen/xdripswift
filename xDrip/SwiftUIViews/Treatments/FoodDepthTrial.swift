#if DEBUG
import SwiftUI

/// A development-only paired observation. Neither arm can edit, save or submit
/// a meal. A disagreement is an observation, never a choice on the user's behalf.
struct FoodDepthTrial {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-MadfotoDybdeproeve")

    static func canSend(_ server: MealAssistantRelay, current: MealAssistantRelay?, testHost: String?) -> Bool {
        server.includesLabels && server.host == testHost && current == server
    }

    static func canCompare(_ label: FoodLabelRead) -> Bool {
        !label.isPackage && label.scaleGrams == nil && !label.hasProminentText &&
            label.sharingBlock == nil && !label.preventAutomaticSharing
    }

    enum Scene: String {
        case single, mound, mixed, vessel, obstructed, unknown
    }

    /// The reference is deliberately not an input. An independent model estimate
    /// is the returned visible mass, never a fallback, kitchen scale or prior.
    struct Arm {
        let mass: Double?
        let carbs: Double?
        var usesDepth = false
        var conflict = false

        func error(weighed: String) -> Double? {
            guard let mass, let reference = Reference.weight(weighed) else { return nil }
            return abs(mass - reference)
        }

        func differences(from reference: Reference) -> (food: Double?, carbs: Double?) {
            let food = mass.flatMap { value in reference.mass.map { value - $0 } }
            let carbs = self.carbs.flatMap { value in reference.carbs.map { value - $0 } }
            return (food, carbs)
        }
    }

    struct Reference {
        let mass: Double?
        let carbs: Double?
        let derived: Bool

        static func weight(_ text: String) -> Double? {
            FoodLine.number(text).flatMap { (0.1...8000).contains($0) ? $0 : nil }
        }
    }

    let names: [String]
    let without: Arm
    let lidar: Arm?
    let with: Arm
    let reason: String
    private let basis: FoodBasis?

    // The usual, audited Swift decoder validates all item IDs, portions and flags.
    // Unknown or absent trial metadata can never authorize a volume measurement.
    init?(label: FoodLabelRead, reply: Data, depth: FoodDepthMeasurement?, issue: String? = nil) {
        struct Metadata: Decodable { let mealVersion: Int; let depthScene: String? }
        guard let meta = try? JSONDecoder().decode(Metadata.self, from: reply), meta.mealVersion == 2,
              let answer = try? MealAssistantRelay.recognition(reply) else { return nil }
        self.init(label: label, entries: answer.entries, depth: depth,
                  scene: meta.depthScene.flatMap(Scene.init(rawValue:)) ?? .unknown, issue: issue)
    }

    init?(label: FoodLabelRead, entries: [MealPhotoEntry], depth: FoodDepthMeasurement?,
          scene: Scene = .single, issue: String? = nil) {
        let foods = entries.compactMap(\.food)
        guard Self.canCompare(label), (1...8).contains(entries.count), foods.count == entries.count,
              Set(entries.map(\.id)).count == entries.count, entries.allSatisfy({ $0.product == nil }),
              let first = foods.first else { return nil }
        names = foods.map(\.name)
        let rows = AutomaticMealPhoto.draft(label: label, meals: [], entries: entries, depth: nil).lines
        guard rows.count == foods.count, zip(rows, foods).allSatisfy({ $0.photoLabel == $1.name }) else { return nil }
        var weights = [Double]()
        var nutrients = [Double]()
        for (row, food) in zip(rows, foods) {
            guard !food.needsIdentityChoice, !food.isSharedStock, !food.possibleExtra,
                  let raw = food.imagePortion?.grams, (1...1000).contains(raw) else { continue }
            let g = Double(raw)
            weights.append(g)
            if let source = row.declaration, source.unit == .g, let kh = source.grams(for: g) {
                nutrients.append(kh)
            }
        }
        let total = nutrients.reduce(0, +)
        let ai = Arm(mass: weights.count == foods.count ? weights.reduce(0, +) : nil,
                     carbs: nutrients.count == foods.count && total <= 500 ? total : nil)
        without = ai
        // Only a single, identified food can use its reference concentration
        // for the optional, explicitly conditional portion-error calculation.
        let ref = FoodReference.lookup(first.name)
        let known = ref.map { FoodBasis(carbs: $0.carbsPer100g, amount: 100, unit: .g) }
        basis = foods.count == 1 && scene != .mixed && !first.needsIdentityChoice && !first.isSharedStock &&
                !first.possibleExtra && rows[0].usesReference && rows[0].declaration == known ? known : nil
        let observation = Self.measure(foods: foods, scene: scene, reference: ref, depth: depth, issue: issue)
        let conflict = rows.contains { $0.weightConflict } || foods.contains { $0.portionDisagreement }
        guard let g = observation.mass, let basis else {
            lidar = nil
            let blocked = conflict || foods.contains { $0.isPartialFruit || $0.possibleExtra || $0.needsIdentityChoice }
            with = blocked ? Arm(mass: nil, carbs: nil, conflict: conflict) : ai
            reason = observation.reason ?? "Usikkert næringsgrundlag."
            return
        }
        let measurement = Arm(mass: g, carbs: basis.grams(for: g), usesDepth: true)
        lidar = measurement
        if conflict || first.imagePortion?.disagrees(with: g) == true {
            with = Arm(mass: nil, carbs: nil, conflict: true)
            reason = "Vægtskønnene er for forskellige. Ingen samlet vurdering."
        } else if ai.mass == nil || ai.carbs == nil || measurement.carbs == nil {
            with = Arm(mass: nil, carbs: nil)
            reason = "Der mangler et sammenligneligt AI-skøn eller en kulhydratværdi."
        } else if let alternative = observation.reason {
            with = ai
            reason = alternative
        } else {
            // Test the existing depth-first choice with the same disagreement
            // threshold. No unvalidated averaging and no treatment draft.
            with = measurement
            reason = "Prøven valgte LiDAR og brugte AI som kontrol."
        }
    }

    private static func measure(foods: [FoodPlateItem], scene: Scene, reference: FoodReference?,
                                depth: FoodDepthMeasurement?, issue: String?) -> (mass: Double?, reason: String?) {
        guard foods.count == 1, let food = foods.first else {
            return (nil, "Flere ingredienser. Der er ingen separat dybdemåling for hver del.")
        }
        switch scene {
        case .mixed: return (nil, "Flere ingredienser. Der er ingen separat dybdemåling for hver del.")
        case .vessel: return (nil, "Tallerkenkant eller beholder. Prøv på ét plant underlag.")
        case .obstructed: return (nil, "Portionen er dækket eller ikke helt med på billedet.")
        case .unknown: return (nil, "Serveren kunne ikke bekræfte én fri portion på et plant underlag.")
        case .single, .mound: break
        }
        guard !food.needsIdentityChoice, !food.isPartialFruit, !food.isSharedStock, !food.possibleExtra,
              !food.missingCitrusCount,
              scene == .mound ? (!food.isolatedOnFlatSurface && food.count == nil)
                              : (food.isolatedOnFlatSurface && (food.count ?? 1) == 1)
        else { return (nil, "Portionen er ikke entydig eller fuldt synlig.") }
        if let issue { return (nil, issue) }
        guard let depth, (15...1500).contains(depth.moundML) else { return (nil, "Ingen brugbar dybde fra fotoet.") }
        guard let reference, reference.cookedBulk == (scene == .mound) else {
            return (nil, "Ingen sikker massefylde for denne tilberedning og form.")
        }
        if scene == .single, let whole = WholeAppleEstimate(item: food, moundML: depth.moundML,
                                                           wholeFruitML: depth.wholeFruitML) {
            return (whole.edibleGrams, "Den spiselige del er kun et alternativt skøn.")
        }
        // Never set isolatedOnFlatSurface on a pile. Only use the existing
        // mass conversion with a documented density for this form.
        guard reference.gramsPerMilliliter != nil else {
            return (nil, "Ingen sikker massefylde for denne madvare.")
        }
        let line = FoodLine(reference: reference, volumeML: depth.moundML)
        guard let value = line.proposal, value.source == .depth else {
            return (nil, "Den beregnede vægt er uden for måleområdet.")
        }
        return (value.fullGrams, nil)
    }

    func compare(weight: String, knownCarbs: String) -> Reference {
        guard let mass = Reference.weight(weight) else { return .init(mass: nil, carbs: nil, derived: false) }
        if !knownCarbs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let value = FoodLine.number(knownCarbs).flatMap { (0...min(500, mass)).contains($0) ? $0 : nil }
            return .init(mass: mass, carbs: value, derived: false)
        }
        let derived = basis?.grams(for: mass)
        return .init(mass: mass, carbs: derived, derived: derived != nil)
    }

    static func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// No reference to a treatment editor, log, favorites store, or approval callback.
/// Neither a reference weighing nor a depth map ever enters the photo request.
struct FoodDepthTrialView: View {
    let preparation: FoodCameraPreparation?
    let close: () -> Void
    @State private var server: MealAssistantRelay?
    @State private var gate = AutomaticMealPhoto()
    @State private var shot: Shot?
    @State private var depthIssue: String?
    @State private var failure: String?
    @State private var result: FoodDepthTrial?
    private let testHost = ProcessInfo.processInfo.environment["XDRIP_MEAL_TRIAL_HOST"]
    private struct Shot {
        let id = UUID()
        let data: Data
        let depth: FoodDepthMeasurement?
        let issue: String?
    }

    var body: some View {
        if let result {
            FoodDepthTrialResult(result: result, retry: { self.result = nil }, close: close)
        } else if let failure {
            VStack(spacing: 16) {
                Text(failure)
                Button("Nyt foto") { self.failure = nil }
                Button("Luk", action: close)
            }.padding()
        } else if let shot {
            VStack {
                ProgressView("Kontrollerer foto…")
                Button("Annuller", action: close)
            }.task(id: shot.id) { await compare(shot) }
        } else {
            FoodCaptureView(preparation: preparation, onCapture: { data, depth, _ in
                shot = Shot(data: data, depth: depth, issue: depthIssue)
                depthIssue = nil
            }, onCancel: close, photoServer: $server, onDepthIssue: { depthIssue = $0 })
        }
    }

    @MainActor private func compare(_ shot: Shot) async {
        defer { if self.shot?.id == shot.id { self.shot = nil } }
        guard let server, server.includesLabels else {
            failure = "Måleprøven kræver eksisterende samtykke til automatisk genkendelse og vareopslag."
            return
        }
        async let read = try? FoodLabelReader.read(shot.data, savedNames: [])
        let image = await FoodScanView.reviewPreview(shot.data)
        let block = await FoodScanView.imageBlock(image)
        guard !Task.isCancelled, let label = await read, FoodDepthTrial.canCompare(label),
              gate.begin(id: shot.id, server: server, label: label, pendingCode: nil, imageBlock: block),
              let jpeg = await MealPhotoAssistant.autoJPEG(shot.data, label: label, allowLabels: server.includesLabels) else {
            failure = "Brug et tydeligt foto af mad uden emballage, personer eller tekst."
            return
        }
        guard FoodDepthTrial.canSend(server, current: MealAssistantRelay.read(), testHost: testHost) else {
            failure = "Kontrollér testserveren og samtykket. Fotoet blev ikke sendt."
            return
        }
        guard !Task.isCancelled, self.shot?.id == shot.id else { return }
        do {
            let answer = try await server.depthTrialPhoto(jpeg, reference: shot.id, testHost: testHost)
            guard !Task.isCancelled, self.shot?.id == shot.id else { return }
            result = FoodDepthTrial(label: label, reply: answer, depth: shot.depth, issue: shot.issue)
            if result == nil { failure = "Ingen sammenlignelig portion. Prøv uden emballage." }
        } catch {
            guard !Task.isCancelled, self.shot?.id == shot.id else { return }
            failure = "Prøven kunne ikke gennemføres. Kontrollér testserveren og forbindelsen. Intet foto gensendes."
        }
    }
}

struct FoodDepthTrialResult: View {
    let result: FoodDepthTrial
    let retry: () -> Void
    let close: () -> Void
    @State var reference = ""
    @State private var knownCarbs = ""
    @FocusState private var editing: Bool
    private var truth: FoodDepthTrial.Reference { result.compare(weight: reference, knownCarbs: knownCarbs) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(result.names.joined(separator: " · ")).font(.headline)
                    VStack(alignment: .leading, spacing: 5) {
                        Label(result.with.usesDepth ? "LiDAR indgik" : "LiDAR indgik ikke",
                              systemImage: result.with.usesDepth ? "checkmark.circle" : "info.circle")
                            .font(.subheadline.bold())
                        Text(result.reason).font(.subheadline)
                    }
                    arm("AI-skøn", result.without)
                    arm("LiDAR-skøn", result.lidar)
                    arm(result.with.usesDepth || result.with.mass == nil ? "Kombineret" : "Samlet · kun AI", result.with)
                } footer: {
                    Text("Samme foto og AI-svar. Plus betyder for højt, minus betyder for lavt.")
                }
                Section {
                    entry("Vejet mad", $reference)
                    if !reference.isEmpty && truth.mass == nil {
                        Text("Skriv en vægt mellem 0,1 og 8.000 g.")
                    }
                    entry("Kendt kulhydrat (valgfrit)", $knownCarbs)
                    if let carbs = truth.carbs, truth.derived {
                        Text(FoodDepthTrial.text(carbs) + " g kulhydrat beregnet fra vægten med samme Frida-værdi. Viser kun portionsfejlen.")
                    } else if truth.mass != nil && truth.carbs == nil {
                        Text(knownCarbs.isEmpty ? "Angiv kendt kulhydrat for hele måltidet for at se kulhydratafvigelsen." :
                             "Kontrollér mængden af kulhydrat. Skriv gram for hele portionen.")
                    }
                } header: {
                    Text("Din måling")
                } footer: {
                    Text("Vej kun maden. Intet registreres. Brug ikke prøven til dosering.")
                }
                Button("Nyt foto", action: retry)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Måleprøve")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk", action: close) }
                ToolbarItem(placement: .keyboard) { Button("Færdig") { editing = false } }
            }
        }
    }

    private func entry(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("—", text: text)
                    .focused($editing)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title + " i gram")
                    .frame(minWidth: 75, maxWidth: 115)
                Text("g")
            }
        }
    }

    private func arm(_ title: String, _ arm: FoodDepthTrial.Arm?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            if let arm, let mass = arm.mass {
                Text(FoodDepthTrial.text(mass) + " g mad · " + amount(arm.carbs) + " kulhydrat").bold()
                if truth.mass != nil {
                    let delta = arm.differences(from: truth)
                    Text("Afvigelse " + amount(delta.food, signed: true) + " mad · " +
                         amount(delta.carbs, signed: true) + " kulhydrat").font(.footnote)
                }
            } else {
                Text("Intet gyldigt skøn")
            }
        }.accessibilityElement(children: .combine)
    }

    private func amount(_ value: Double?, signed: Bool = false) -> String {
        guard let value else { return "—" }
        let rounded = (value * 100).rounded() / 100
        return (signed && rounded > 0 ? "+" : "") + FoodDepthTrial.text(rounded == 0 ? 0 : rounded) + " g"
    }
}
#endif
