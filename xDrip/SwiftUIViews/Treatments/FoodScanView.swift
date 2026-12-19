import SwiftUI
import ImageIO

/// Only a reviewed draft leaves this view. The original photo is never retained.
struct FoodScanView: View {
    // “Min mad” already has the library. Direct camera entry needs it only after capture.
    @State var meals: [PenFavoriteMeal]? = nil
    var preparation: FoodCameraPreparation? = nil
    let cancel: () -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @State private var readFailed = false
    @State private var photo: Data?
    @State private var depth: FoodDepthMeasurement?
    @State private var request = UUID()
    @State private var review: FoodReview?
    @State private var preview: UIImage?
    @State private var pendingCode: String?
    @State private var readingPlate = false
    @State private var useCloudForPhoto = false

    private var dishes: [PenFavoriteMeal] { meals?.filter { $0.food?.barcode == nil } ?? [] }

    var body: some View {
        Group {
            if readFailed {
                VStack(spacing: 16) {
                    Text("Favoritmåltider kunne ikke læses.")
                    Button("Luk", action: cancel)
                }
            } else if let review {
                FoodReviewView(review: review, dishes: dishes, preview: preview, cancel: cancel,
                               retake: { code in
                    pendingCode = code
                    // Pick up any dish saved in the previous review.
                    meals = nil
                    useCloudForPhoto = false
                    preview = nil
                    photo = nil
                    depth = nil
                    readingPlate = false
                    self.review = nil
                    request = UUID()
                }, select: select)
            } else if let photo, let meals {
                let id = request
                VStack(spacing: 24) {
                    ProgressView(readingPlate ? (useCloudForPhoto ? "Genkender mad…" : "Genkender mad på iPhone…") : "Læser stregkode og etiket…")
                    Button("Indtast selv") {
                        request = UUID()
                        review = FoodReview(label: .init(barcode: pendingCode), meals: meals)
                    }
                    Button("Annuller", action: cancel)
                }
                .task(id: id) {
                    var label = (try? await FoodLabelReader.read(photo)) ?? FoodLabelRead()
                    guard !Task.isCancelled, id == request else { return }
                    let attachCode = pendingCode != nil && label.barcode == nil && label.basis != nil && !label.ambiguous
                    if attachCode { label.barcode = pendingCode }
                    var items = [FoodPlateItem]()
                    if label.barcode == nil && label.evidence == nil && !label.ambiguous &&
                        label.basis == nil && pendingCode == nil {
                        readingPlate = true
                        items = (try? await FoodPlateRecognition.recognize(photo, names: dishes.map(\.name),
                                                                          useCloud: useCloudForPhoto)) ?? []
                    }
                    guard !Task.isCancelled, id == request else { return }
                    var draft = FoodReview(label: label, meals: meals, items: items,
                                           volumeML: depth?.moundML, wholeFruitML: depth?.wholeFruitML)
                    if !draft.isPackage {
                        let pixels = await Self.reviewPreview(photo)
                        guard !Task.isCancelled, id == request else { return }
                        preview = pixels.map { UIImage(cgImage: $0) }
                    }
                    if let pendingCode, let new = label.barcode, new != pendingCode {
                        draft.replacedCode = pendingCode
                    }
                    draft.needsConfirmationOfCode = attachCode || draft.replacedCode != nil
                    self.photo = nil
                    depth = nil
                    readingPlate = false
                    self.review = draft
                }
            } else {
                FoodCaptureView(preparation: preparation, onCapture: { data, measurement in
                    if meals == nil {
                        do { meals = try PenFavoriteMealStore(defaults: .standard).meals() }
                        catch { readFailed = true; return }
                    }
                    depth = measurement
                    photo = data
                }, onCancel: cancel, useCloudForPhoto: $useCloudForPhoto)
            }
        }
    }

    nonisolated private static func reviewPreview(_ data: Data) async -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720
        ] as CFDictionary)
    }
}

struct FoodReviewView: View {
    @State var review: FoodReview
    let dishes: [PenFavoriteMeal]
    var preview: UIImage? = nil
    var calculatorInput: String? = nil
    let cancel: () -> Void
    let retake: ((String?) -> Void)?
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @FocusState private var editing: Bool
    @State private var selectingFood: FoodLine?
    @State private var manualLineID: UUID?
    @State private var requestedPortion: UUID?
    @State private var addedIngredientID: UUID?
    @State private var saveFailed = false
    @State private var keepThumbnail = false
    @Environment(\.dynamicTypeSize) private var typeSize

    static func thumbnail(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = min(1, 160 / max(size.width, size.height))
        let target = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.72) { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    var body: some View {
        NavigationStack { reviewForm }
    }

    private var reviewForm: some View {
        ScrollViewReader { reader in
            Form {
                if review.previousGrams == nil, let calculatorInput, let prior = FoodLine.number(calculatorInput),
                   let total = review.portion?.calculatedGrams, prior != total {
                    Section {
                        Text("Brug i beregneren erstatter de \(calculatorInput) g kulhydrat med summen af ingredienserne.")
                            .font(.subheadline)
                    }
                }
                if let preview, !review.isPackage {
                    Section {
                        Image(uiImage: preview)
                            .resizable().scaledToFit()
                            .frame(maxWidth: .infinity)
                            .frame(height: typeSize.isAccessibilitySize ? 144 : 218)
                            .accessibilityLabel("Dit madfoto")
                            .listRowInsets(EdgeInsets())
                        Toggle("Gem lille foto ved Log nu", isOn: $keepThumbnail)
                            .font(.subheadline)
                            .accessibilityHint("Kun på denne iPhone, når du logger mad nu.")
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if review.isPackage { productHeader }
                else if review.lines.count == 2, let combined = review.photoAlternatives.first {
                    Section {
                        Button("Kun " + combined.name.lowercased()) {
                            review.choosePhotoAlternative(combined, meals: dishes)
                        }
                    } header: { Text("Er det én samlet madvare?") }
                }
                if !review.unresolved && !review.needsConfirmationOfCode {
                    if let prior = review.previousGrams, let calculated = review.portion?.calculatedGrams {
                        Section("Sidst rettede du totalen") {
                            Button("Brug rettelsen · " + PenDoseDisplayFormatter.carbs(prior) + " g") {
                                review.useCorrection = true
                            }
                            Button("Brug beregnet · " + PenDoseDisplayFormatter.carbs(calculated) + " g") {
                                review.useCorrection = false
                            }
                        }
                    }
                    ForEach($review.lines) { $line in
                        Section {
                            if !review.isPackage {
                                foodHeading(line).id(line.id)
                                if !line.savedBasis { choices(for: line) }
                            }
                            FoodPartFields(line: $line, isPackage: review.isPackage,
                                           packageText: $review.packageText, packageUnit: $review.packageUnit,
                                           startEditing: manualLineID == line.id, requestedPortion: $requestedPortion)
                        }
                    }
                    if !review.isPackage { ingredientActions }
                }
            }
            .alert("Retten kunne ikke gemmes i Min mad.", isPresented: $saveFailed) { Button("OK") {} }
            .sheet(item: $selectingFood, onDismiss: {
                guard let id = addedIngredientID else { return }
                addedIngredientID = nil
                reader.scrollTo(id, anchor: .center)
                requestedPortion = id
            }) { line in
                let adding = !review.lines.contains { $0.id == line.id }
                FoodSearchSheet(line: line, suggestions: adding ? [] : options(for: line), addManually: adding ? { name in
                    var manual = line
                    manual.name = name
                    manualLineID = manual.id
                    review.addIngredient(manual)
                    addedIngredientID = manual.id
                    selectingFood = nil
                } : nil) { reference in
                    if adding {
                        let ingredient = FoodLine(ingredient: reference)
                        review.addIngredient(ingredient)
                        addedIngredientID = ingredient.id
                    } else { selectFood(reference, for: line.id) }
                    selectingFood = nil
                }
            }
            .onChange(of: review.lines) { _ in
                review.useCorrection = nil
                review.checkIdentity()
            }
            .onChange(of: review.title) { _ in review.checkIdentity() }
            .scrollDismissesKeyboard(.interactively)
            .focused($editing)
            .navigationTitle(retake == nil ? "Ingredienser" : (review.isPackage ? "Varen" : "Madfoto"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk", action: cancel) }
                if let retake {
                    ToolbarItem(placement: .primaryAction) {
                        Button { retake(nil) } label: { Image(systemName: "camera") }
                            .accessibilityLabel("Nyt foto")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { editing = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let meal = review.reviewedMeal(forCalculator: true) {
                    let total = review.hasEstimate && review.useCorrection != true
                        ? Self.estimatedCarbsText(meal.grams) : meal.gramsInput + " g"
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Kulhydrat i alt").font(.caption).foregroundStyle(.secondary)
                            Text(total)
                                .font(.title3.weight(.semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            editing = false
                            var draft = meal
                            if keepThumbnail, !review.isPackage, let preview {
                                draft.draftThumbnail = Self.thumbnail(preview)
                            }
                            select(draft, review.original)
                        } label: {
                            Text("Brug i beregneren").font(.headline)
                                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 34)
                        }
                        .accessibilityLabel("Brug " + total.lowercased() + " kulhydrat i beregneren")
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    .padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
                } else if let missing = review.pendingPhotoInput {
                    Button {
                        if missing.needsFoodChoice {
                            openFood(missing)
                        } else {
                            requestedPortion = missing.id
                            reader.scrollTo(missing.id, anchor: .center)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Label(missing.photoInputTitle, systemImage: missing.needsFoodChoice ? "magnifyingglass" : "pencil")
                                .font(.headline)
                            if review.lines.count > 1, !missing.name.isEmpty, missing.name != "Vælg madvare" {
                                Text(missing.name).font(.subheadline)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
                } else {
                    Text(review.missingInputTitle)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding().background(.regularMaterial)
                }
            }
        }
    }

    @ViewBuilder private var addIngredientButton: some View {
        if review.canAddIngredient {
            Button { openFood(FoodLine()) } label: { Label("Tilføj ingrediens", systemImage: "plus") }
        }
    }

    private var ingredientActions: some View {
        Section {
            addIngredientButton
            if review.lines.count > 1 {
                TextField("Navn på retten (valgfrit)", text: $review.title)
                if review.original == nil {
                    Button {
                        editing = false
                        do { try review.saveDish(in: PenFavoriteMealStore(defaults: .standard)) }
                        catch { saveFailed = true }
                    } label: { Label("Gem i Min mad", systemImage: "star") }
                    .disabled(review.reviewedMeal() == nil)
                } else if review.original?.food?.parts == review.portion?.parts {
                    Label("Gemt i Min mad", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
            } else if review.lines.allSatisfy({ $0.name.isEmpty }) && review.portion != nil {
                TextField("Giv måltidet et navn", text: $review.title)
            } else {
                DisclosureGroup("Navn i Min mad") {
                    TextField("Måltidets navn (valgfrit)", text: $review.title)
                }
            }
            savedDishes
        } footer: {
            if review.lines.contains(where: { $0.usesReference }),
               let url = FoodReference.sourceURL {
                Link(FoodReference.attribution, destination: url)
            }
            if review.lines.count > 1 {
                Text("Du kan gemme retten uden at logge. Giv den et nyt navn for at gemme en variant.")
            } else if retake != nil {
                Text("Portionen huskes efter Log ved mad nu. Madtype i beregneren · " +
                     (review.original?.kind == .slow ? "Langsom" : review.original?.kind == .fast ? "Hurtig" : "Normal"))
            }
        }
    }

    private var productHeader: some View {
        Section {
            if let original = review.original, review.needsConfirmationOfCode || review.unresolved {
                Label(original.name, systemImage: "barcode").font(.headline)
            }
            if let code = review.label.barcode {
                Text("Stregkode · " + code).font(.subheadline.monospacedDigit()).textSelection(.enabled)
            }
            if let evidence = review.label.evidence { Text(evidence).font(.callout) }
            if review.needsConfirmationOfCode {
                if let prior = review.replacedCode {
                    Text("Anden stregkode end før (\(prior)). Kontrollér varianten.").foregroundStyle(.orange)
                }
                Button("Bekræft den viste stregkode og etiket") { review.needsConfirmationOfCode = false }
            } else if review.unresolved {
                Text("Tjek varen. Etiketten er uklar eller afviger fra det gemte.").foregroundStyle(.orange)
                if let old = review.original?.food?.parts.first?.basis {
                    Button("Brug gemt · " + old.descriptionText) { review.unresolved = false }
                }
                if let new = review.label.basis {
                    Button("Brug etiket · " + new.descriptionText) { review.useLabel() }
                }
            } else if review.label.ambiguous {
                Text("Aflæsningen er usikker. Kontrollér kulhydrat og enhed.").foregroundStyle(.orange)
            }
            if let retake, review.label.barcode != nil && review.label.basis == nil {
                Button("Fotografér næringsdeklarationen") { retake(review.label.barcode) }
            }
            if !review.needsConfirmationOfCode && !review.unresolved {
                TextField("Navn på varen (valgfrit)", text: $review.title)
                    .font(.headline)
                addIngredientButton
            }
        }
    }

    private func openFood(_ line: FoodLine) {
        editing = false
        selectingFood = line
    }

    static func estimatedCarbsText(_ grams: Double) -> String {
        if grams > 0 && grams < 1 { return "Under 1 g" }
        return "Ca. " + PenDoseDisplayFormatter.carbs(grams.rounded()) + " g"
    }

    private func foodHeading(_ line: FoodLine) -> some View {
        let contribution = line.part.flatMap { $0.basis.grams(for: $0.quantity) }.map {
            (line.portionSource == nil ? PenDoseDisplayFormatter.carbs(($0 * 100).rounded() / 100) + " g" : Self.estimatedCarbsText($0)) + " kulhydrat"
        }
        return HStack(spacing: 8) {
            if !line.savedBasis && !options(for: line).isEmpty {
                headingLabel(line, contribution: contribution, choosing: true)
            } else {
                Button { openFood(line) } label: {
                    HStack(spacing: 8) {
                        headingLabel(line, contribution: contribution, choosing: false)
                        if !line.name.isEmpty { Text("Ret").font(.subheadline).foregroundStyle(Color.accentColor) }
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(line.name.isEmpty ? "Vælg madvare" : "Ret madvare, " + line.name)
                .accessibilityValue(contribution ?? "")
            }
            if review.lines.count > 1 {
                Button(role: .destructive) {
                    review.lines.removeAll { $0.id == line.id }
                } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                .buttonStyle(.borderless).accessibilityLabel("Fjern " + line.name)
            }
        }
    }

    private func headingLabel(_ line: FoodLine, contribution: String?, choosing: Bool) -> some View {
        let placeholder = line.name.isEmpty || line.name == "Vælg madvare" || (choosing && !line.visualChoices.isEmpty)
        return HStack(spacing: 10) {
            if let data = line.thumbnail, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(placeholder ? (choosing ? "På billedet" : "Vælg madvare") : line.name)
                    .font(.headline)
                    .foregroundStyle(placeholder && !choosing ? Color.accentColor : Color(uiColor: .label))
                if let contribution {
                    Text(contribution).font(.subheadline.weight(.medium)).monospacedDigit()
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                } else if line.isPartialFruit, let basis = line.basisText {
                    Text("Kulhydrat · " + basis).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func options(for line: FoodLine) -> [FoodReference] {
        let whole = review.lines.count == 1 ? review.photoAlternatives : []
        let exact = FoodReference.lookup(line.name).map { [$0] } ?? []
        return FoodReview.rankedChoices(line.visualChoices + whole + exact + FoodReference.ingredientChoices(line.name),
                                        label: line.photoLabel, dishes: dishes)
    }

    private func selectFood(_ ref: FoodReference, for id: UUID) {
        if review.lines.count == 1, review.lines.first?.id == id, review.photoAlternatives.contains(ref) {
            review.choosePhotoAlternative(ref, meals: dishes)
        } else {
            review.replaceFood(lineID: id, with: ref)
        }
    }

    @ViewBuilder private func choices(for line: FoodLine) -> some View {
        let choices = options(for: line)
        if !choices.isEmpty {
            ForEach(Array(choices.prefix(2)), id: \.foodID) { ref in
                choose(ref, line: line)
            }
            more(line)
        }
    }

    private func choose(_ ref: FoodReference, line: FoodLine) -> some View {
        Button { selectFood(ref, for: line.id) } label: {
            FoodChoiceLabel(reference: ref)
        }
        .buttonStyle(.borderless)
    }

    private func more(_ line: FoodLine) -> some View {
        Button("Andre") { openFood(line) }
            .buttonStyle(.borderless)
            .accessibilityLabel("Vælg en anden madvare")
    }

    @ViewBuilder private var savedDishes: some View {
        ForEach(dishes.filter { review.suggestions.contains($0.id) }) { dish in
            Button("Hent " + dish.name + " · " + PenDoseDisplayFormatter.carbs(dish.food?.calculatedGrams ?? dish.grams) + " g") {
                review.restore(dish)
            }
        }
        if !dishes.isEmpty {
            Menu {
                ForEach(dishes) { dish in
                    Button(dish.name + " · " + dish.gramsInput + " g") { review.restore(dish) }
                }
            } label: { Label("Vælg gemt ret", systemImage: "star") }
        }
    }
}

struct FoodSearchSheet: View {
    let line: FoodLine
    let suggestions: [FoodReference]
    let addManually: ((String) -> Void)?
    let select: (FoodReference) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        NavigationStack {
            List {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Søg fx rugbrød", text: $query).focused($searching).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).accessibilityLabel("Ryd søgning")
                    }
                }
                let results = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? suggestions : FoodReference.search(query)
                if !results.isEmpty {
                    Section(query.isEmpty ? "Forslag" : "Fødevarer") {
                        ForEach(results, id: \.foodID) { result in
                            Button { select(result) } label: {
                                FoodChoiceLabel(reference: result)
                            }
                        }
                    }
                } else if !query.isEmpty {
                    Text("Ingen madvarer fundet").foregroundStyle(.secondary)
                }
                if let addManually {
                    Button("Indtast selv") { addManually(query.trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
            }
            .navigationTitle(line.name.isEmpty ? "Vælg madvare" : "Ret madvare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
            .onAppear { searching = line.savedBasis || suggestions.isEmpty }
        }
    }

}

private struct FoodChoiceLabel: View {
    let reference: FoodReference

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reference.name)
            Text(PenDoseDisplayFormatter.carbs(reference.carbsPer100g) + " g kulhydrat pr. 100 g")
                .font(.subheadline).foregroundStyle(Color(uiColor: .secondaryLabel))
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private extension FoodBasis {
    var descriptionText: String {
        PenDoseDisplayFormatter.carbs(carbs) + " g pr. " + PenDoseDisplayFormatter.carbs(amount) + " " + unit.rawValue
    }
}

extension FoodReview {
    fileprivate var hasEstimate: Bool { lines.contains { $0.portionSource != nil } }

    // Only guide the next edit. Transfer still requires a fully reviewed meal.
    var pendingPhotoInput: FoodLine? {
        guard !isPackage, !unresolved, !needsConfirmationOfCode,
              let line = lines.first(where: { $0.part == nil }),
              line.needsFoodChoice || line.basisText != nil else { return nil }
        return line
    }
}

extension FoodLine {
    var needsFoodChoice: Bool { !savedBasis && (carbs.isEmpty || !visualChoices.isEmpty) }

    var photoInputTitle: String {
        if needsFoodChoice { return "Vælg madvare" }
        switch unit {
        case .portion: return "Angiv antal"
        case .ml: return "Angiv mængde"
        case .g:
            return usesReference && FoodReference.lookup(name)?.usesPeeledCitrusWeight == true
                ? "Angiv vægt uden skræl" : "Angiv vægt"
        }
    }
}

private struct FoodPartFields: View {
    @Binding var line: FoodLine
    let isPackage: Bool
    @Binding var packageText: String
    @Binding var packageUnit: FoodBasis.Unit?
    let startEditing: Bool
    @Binding var requestedPortion: UUID?
    @FocusState private var portionFocused: Bool
    @State private var expanded = false
    @State private var editingPortion = false
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if isPackage {
            declaration
            field("Hele pakken", $packageText, line.unit.rawValue, placeholder: "Valgfrit")
            if let size = FoodLine.number(packageText), size > 0, size <= 100_000, packageUnit == line.unit {
                HStack(spacing: 12) {
                    Button("Hel") { line.quantity = PenDoseDisplayFormatter.profileInput(size) }
                    Button("Halv") { line.quantity = PenDoseDisplayFormatter.profileInput(size / 2) }
                }.buttonStyle(.bordered).controlSize(.large)
            }
            field("Min mængde", $line.quantity, line.unit.rawValue)
            if let part = line.part, let grams = part.basis.grams(for: part.quantity) {
                Text(PenDoseDisplayFormatter.carbs(grams) + " g kulhydrat")
                    .font(.subheadline.weight(.semibold))
            }
        } else {
            // Ask for identity before showing a mass attributed to a disputed item.
            if line.isPartialFruit, line.savedBasis, line.unit == .g {
                let peeled = FoodReference.lookup(line.name)?.usesPeeledCitrusWeight == true
                field(peeled ? "Vægt uden skræl" : "Spist vægt", $line.quantity, "g", portion: true)
                if line.quantity.isEmpty {
                    if let weight = line.comparison, line.comparisonIsPrior {
                        portionAlternative(weight)
                    }
                    if let proposal = line.proposal {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Fotoskøn · ca. " + PenDoseDisplayFormatter.carbs(proposal.fullGrams) + " g")
                                .font(.subheadline).foregroundStyle(.secondary)
                            portionFractions
                        }
                    }
                }
            } else if let proposal = line.proposal, line.visualChoices.isEmpty || expanded {
                let peeled = line.usesReference && FoodReference.lookup(line.name)?.usesPeeledCitrusWeight == true
                DisclosureGroup(isExpanded: $editingPortion) {
                    field(peeled ? "Vægt uden skræl" : "Spist vægt", $line.quantity, "g", portion: true)
                    portionFractions
                    if !line.highlightsPortionComparison, let weight = line.comparison {
                        portionAlternative(weight)
                    }
                    if FoodLine.number(line.quantity) != proposal.fullGrams {
                        Text(proposal.source.rawValue + " for hel portion · " + PenDoseDisplayFormatter.carbs(proposal.fullGrams) + " g")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } label: {
                    LabeledContent {
                        Text(portionSummary(proposal.fullGrams)).foregroundStyle(.primary)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peeled ? "Jeg spiser uden skræl" : "Jeg spiser")
                            if FoodLine.number(line.quantity) != nil {
                                Text(line.portionSource?.rawValue ?? "Indtastet vægt")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 34)
                }
                if let apple = line.wholeAppleEstimate {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Helt æble · LiDAR ca. " + PenDoseDisplayFormatter.carbs(apple.wholeGrams) + " g")
                            .font(.caption).foregroundStyle(.secondary)
                        if line.portionSource != .depth {
                            Button("Brug ca. " + PenDoseDisplayFormatter.carbs(apple.edibleGrams) + " g uden kernehus") {
                                line.useAppleEstimate()
                            }
                            .buttonStyle(.borderless).font(.subheadline)
                            .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                }
                if line.highlightsPortionComparison, let weight = line.comparison {
                    portionAlternative(weight)
                }
            } else if line.savedBasis || (!line.quantity.isEmpty && line.visualChoices.isEmpty) || expanded {
                if line.unit == .portion {
                    HStack {
                        Text("Antal")
                        quantityInput("Ukendt", value: $line.quantity, label: "Antal portioner")
                        if let n = FoodLine.number(line.quantity), n.rounded() == n, (1...99).contains(n) {
                            Stepper("Antal", value: Binding(get: { Int(n) },
                                set: { line.quantity = String($0) }), in: 1...99).labelsHidden()
                        }
                    }
                } else {
                    let peeled = line.usesReference && FoodReference.lookup(line.name)?.usesPeeledCitrusWeight == true
                    field(peeled ? "Vægt uden skræl" : "Jeg spiser", $line.quantity, line.unit.rawValue, portion: true)
                }
            }
            DisclosureGroup(isExpanded: $expanded) {
                TextField("Madens navn", text: Binding(get: { line.name }, set: { line.editName($0) }))
                declaration
            } label: {
                Text(line.savedBasis ? "Næringsindhold" : "Indtast selv").font(.subheadline)
            }
            .onAppear { if startEditing { expanded = true } }
            .task(id: requestedPortion) {
                guard requestedPortion == line.id else { return }
                if line.proposal != nil { editingPortion = true }
                if !line.savedBasis { expanded = true }
            }
        }
    }

    private func portionAlternative(_ weight: Double) -> some View {
        let basis = line.comparisonIsPrior ? "gemt portion" :
            line.pieceLabel.map { "standard for " + $0 } ?? "standardportion"
        return Button("Brug " + PenDoseDisplayFormatter.carbs(weight) + " g · " + basis) {
            line.chooseComparedWeight()
        }
        .buttonStyle(.borderless).font(.subheadline)
        .frame(minHeight: 44, alignment: .leading)
    }

    private func portionSummary(_ fullGrams: Double) -> String {
        guard let grams = FoodLine.number(line.quantity) else { return "Angiv vægt" }
        let mass = PenDoseDisplayFormatter.carbs(grams) + " g"
        if grams == fullGrams, !line.highlightsPortionComparison, let pieces = line.pieceLabel, line.portionSource == .photo {
            return pieces + " · ca. " + mass
        }
        return line.portionSource != nil ? "ca. " + mass : mass
    }

    private var portionFractions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 8) {
                fractionButton("¼", label: "Kvart portion", fraction: 0.25)
                fractionButton("½", label: "Halv portion", fraction: 0.5)
            }
            HStack(spacing: 8) {
                fractionButton("¾", label: "Trekvart portion", fraction: 0.75)
                fractionButton(typeSize.isAccessibilitySize ? "1" : "Hele", label: "Hele portionen", fraction: 1)
            }
        }
    }

    private func fractionButton(_ title: String, label: String, fraction: Double) -> some View {
        let chosen = line.proposal.map { line.portionSource == $0.source && FoodLine.number(line.quantity) == $0.fullGrams * fraction } ?? false
        return Button {
            line.chooseFraction(fraction)
        } label: {
            Text(title).foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .tint(chosen ? Color.accentColor : .secondary)
        .accessibilityLabel(label)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var declaration: some View {
        let selectedUnit = Binding(get: { line.unit }, set: { newUnit in
            guard newUnit != line.unit else { return }
            line.unit = newUnit
            line.clearEstimate()
            line.carbs = ""
            line.quantity = ""
            line.per = newUnit == .portion ? "1" : "100"
            packageText = ""
            packageUnit = newUnit
        })
        Picker("Enhed", selection: selectedUnit) {
            ForEach(FoodBasis.Unit.allCases, id: \.self) { unit in
                Text(unit == .portion ? "Portion" : unit.rawValue).tag(unit)
            }
        }
        .pickerStyle(.segmented)

        field("Kulhydrat", $line.carbs, "g")
        field("Pr.", $line.per, line.unit.rawValue)
    }

    // A row outside the visible part of the Form mounts only after scrollTo.
    private func quantityInput(_ placeholder: String, value: Binding<String>, label: String) -> some View {
        TextField(placeholder, text: value).keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing).accessibilityLabel(label)
            .focused($portionFocused)
            .task(id: requestedPortion) {
                guard requestedPortion == line.id else { return }
                portionFocused = true
                requestedPortion = nil
            }
    }

    private func field(_ label: String, _ value: Binding<String>, _ unit: String,
                       placeholder: String = "Ukendt", portion: Bool = false) -> some View {
        LabeledContent {
            HStack {
                if portion {
                    quantityInput(placeholder, value: value, label: label)
                } else {
                    TextField(placeholder, text: value).keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing).accessibilityLabel(label)
                }
                Text(unit).foregroundStyle(.secondary)
            }
        } label: { Text(label) }
    }
}
