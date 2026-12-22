import SwiftUI
import ImageIO

/// One decision per capture, before the editable draft is shown.
struct AutomaticMealPhoto {
    enum Source: Equatable { case localOnly, interrupted, openAI, fallback }
    private var attempted: UUID?

    mutating func begin(id: UUID, server: MealAssistantRelay?, label: FoodLabelRead?,
                        pendingCode: String?, appleCloud: Bool) -> Bool {
        guard attempted != id, server?.recognizesAutomatically == true, !appleCloud,
              pendingCode == nil, let label, label.barcode == nil, label.evidence == nil,
              label.basis == nil, !label.ambiguous, label.packageAmount == nil,
              !label.preventAutomaticSharing else { return false }
        attempted = id
        return true
    }

    // A valid empty answer means no food. Only a failed request falls back to local guesses.
    static func result(local: [FoodPlateItem], remote: Data?) -> (items: [FoodPlateItem], source: Source) {
        guard let remote, let items = try? MealAssistantRelay.items(remote) else { return (local, .fallback) }
        return (FoodPlateRecognition.combiningAutomaticItems(items, local: local), .openAI)
    }
}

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
    @State private var photoServer: MealAssistantRelay?
    @State private var automatic = AutomaticMealPhoto()
    @State private var photoSource: AutomaticMealPhoto.Source?
    @State private var waitingForServer = false

    private var dishes: [PenFavoriteMeal] { meals?.filter { $0.food?.barcode == nil } ?? [] }

    var body: some View {
        Group {
            if readFailed {
                VStack(spacing: 16) {
                    Text("Favoritmåltider kunne ikke læses.")
                    Button("Luk", action: cancel)
                }
            } else if let review {
                FoodReviewView(review: review, dishes: meals ?? [], preview: preview, assistant: { binding in
                    if let preview, !binding.wrappedValue.isPackage {
                        if let photoSource {
                            return AnyView(sourceLabel(photoSource))
                        }
                        return AnyView(MealPhotoAssistant(draft: binding, preview: preview, depth: depth, meals: meals ?? []))
                    }
                    return AnyView(EmptyView())
                }, cancel: cancel, retake: { code in
                    pendingCode = code
                    // Pick up any dish saved in the previous review.
                    meals = nil
                    useCloudForPhoto = false
                    photoSource = nil
                    waitingForServer = false
                    preview = nil
                    photo = nil
                    depth = nil
                    readingPlate = false
                    self.review = nil
                    request = UUID()
                }, select: select)
                .task(id: request) {
                    // Manual entry can interrupt recognition before it creates the preview.
                    guard let photo, preview == nil, !review.isPackage else { return }
                    let id = request
                    let pixels = await Self.reviewPreview(photo)
                    guard !Task.isCancelled, request == id else { return }
                    preview = pixels.map { UIImage(cgImage: $0) }
                    self.photo = nil
                }
            } else if let photo, let meals {
                let id = request
                VStack(spacing: 24) {
                    ProgressView(waitingForServer ? "Genkender mad med OpenAI…" : readingPlate ?
                                 (useCloudForPhoto ? "Genkender mad…" : "Genkender mad på iPhone…") : "Læser stregkode og etiket…")
                    Button("Indtast selv") {
                        request = UUID()
                        if photoSource == .openAI || photoSource == .fallback { photoSource = .interrupted }
                        waitingForServer = false
                        readingPlate = false
                        if pendingCode != nil { self.photo = nil; depth = nil }
                        review = FoodReview(label: .init(barcode: pendingCode), meals: meals)
                    }
                    Button("Annuller") {
                        request = UUID()
                        self.photo = nil
                        cancel()
                    }
                }
                .task(id: id) {
                    let scan = try? await FoodLabelReader.read(photo)
                    var label = scan ?? FoodLabelRead()
                    guard !Task.isCancelled, id == request else { return }
                    let attachCode = pendingCode != nil && label.barcode == nil && label.basis != nil && !label.ambiguous
                    if attachCode { label.barcode = pendingCode }
                    var items = [FoodPlateItem]()
                    if label.barcode == nil && label.evidence == nil && !label.ambiguous &&
                        label.basis == nil && pendingCode == nil {
                        readingPlate = true
                        let names = dishes.map(\.name)
                        let appleCloud = useCloudForPhoto
                        async let local = try? FoodPlateRecognition.recognize(photo, names: names, useCloud: appleCloud)
                        if !appleCloud, let server = photoServer, server.recognizesAutomatically {
                            if photoSource == nil { photoSource = .localOnly }
                            if automatic.begin(id: id, server: server, label: scan, pendingCode: pendingCode, appleCloud: appleCloud),
                               let pixels = await Self.reviewPreview(photo),
                               await FoodPlateRecognition.isShareablePlate(pixels),
                               !Task.isCancelled, id == request,
                               let jpeg = MealPhotoAssistant.jpeg(UIImage(cgImage: pixels)) {
                                // Cancellation can stop a reply, but cannot undo an upload.
                                photoSource = .interrupted
                                waitingForServer = true
                                let response = try? await server.send(.photo(jpeg), automaticPhoto: true)
                                guard !Task.isCancelled, request == id else { return }
                                waitingForServer = false
                                let result = AutomaticMealPhoto.result(local: await local ?? [], remote: response)
                                guard !Task.isCancelled, request == id else { return }
                                photoSource = result.source
                                items = result.items
                            } else {
                                items = await local ?? []
                            }
                        } else {
                            items = await local ?? []
                        }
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
                    // Retain only the geometric result for a second, explicitly selected review.
                    if draft.isPackage { depth = nil }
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
                }, onCancel: cancel, useCloudForPhoto: $useCloudForPhoto, photoServer: $photoServer)
            }
        }
    }

    @ViewBuilder private func sourceLabel(_ source: AutomaticMealPhoto.Source) -> some View {
        switch source {
        case .openAI:
            Label("Madforslag fra OpenAI · Tjek mængderne", systemImage: "sparkles")
                .font(.subheadline).foregroundStyle(.secondary)
        case .localOnly:
            Label("Kun på iPhone · Fotoet blev ikke delt", systemImage: "iphone")
                .font(.subheadline).foregroundStyle(.secondary)
        case .interrupted:
            Label("Genkendelsen blev afbrudt. Fotoet kan være sendt til OpenAI.", systemImage: "info.circle")
                .font(.subheadline).foregroundStyle(.secondary)
        case .fallback:
            Label("OpenAI var utilgængelig. Tjek iPhones forslag.", systemImage: "wifi.exclamationmark")
                .font(.subheadline).foregroundStyle(.secondary)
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
    var assistant: ((Binding<FoodReview>) -> AnyView)? = nil
    var calculatorInput: String? = nil
    var library = false
    @State var editingFavorite: PenFavoriteMeal? = nil
    var store = PenFavoriteMealStore(defaults: .standard)
    let cancel: () -> Void
    let retake: ((String?) -> Void)?
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @FocusState private var editing: Bool
    @State private var selectingFood: FoodLine?
    @State private var manualLineID: UUID?
    @State private var requestedPortion: UUID?
    @State private var addedIngredientID: UUID?
    @State private var saveFailed = false
    @State private var namingCopy = false
    @State private var copyName = ""
    @State private var confirmDelete = false
    @State private var editedName = ""
    @State private var editedKind = TreatmentMealKind.normal
    @State private var editedSplit: Bool?
    @State private var savedMessage: String?
    @State private var expandedIngredients = Set<UUID>()
    @State private var keepThumbnail = false
    @State private var showFullPhoto = false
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
            .sheet(isPresented: $showFullPhoto) {
                if let preview {
                    NavigationStack {
                        Image(uiImage: preview).resizable().scaledToFit()
                            .accessibilityLabel("Dit madfoto")
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Luk") { showFullPhoto = false }
                                }
                            }
                    }
                }
            }
    }

    private var assistantDraft: Binding<FoodReview> {
        Binding(get: { review }, set: { updated in
            editing = false
            requestedPortion = nil
            manualLineID = nil
            addedIngredientID = nil
            expandedIngredients.removeAll()
            keepThumbnail = false
            savedMessage = nil
            review = updated
        })
    }

    private func photoHeader(_ image: UIImage) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        return Section {
            layout {
                Button {
                    editing = false
                    showFullPhoto = true
                } label: {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 92, height: 92)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold()).foregroundStyle(.white).padding(5)
                                .background(.black.opacity(0.65), in: Circle()).padding(5)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Vis hele madfotoet")
                VStack(alignment: .leading, spacing: 5) {
                    TextField("Navn på retten (valgfrit)", text: $review.title, axis: .vertical)
                        .font(.headline)
                    Text("Tjek madvarer og mængder på billedet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let assistant { assistant(assistantDraft) }
            addIngredientButton
        }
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
                    photoHeader(preview)
                }
                if library { recipeHeader }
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
                    ingredientRows
                    if !review.isPackage || library { ingredientActions }
                    else { Section { saveRecipeButton } }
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
                FoodSearchSheet(line: line, suggestions: adding ? [] : options(for: line), products: dishes,
                                addProduct: { product in
                    if adding, let ingredient = FoodLine(product: product) {
                        review.addIngredient(ingredient)
                        addedIngredientID = ingredient.id
                    } else {
                        addedIngredientID = review.replaceIngredient(lineID: line.id, with: product)
                    }
                    selectingFood = nil
                }, addManually: adding ? { name in
                    var manual = line
                    manual.name = name
                    manual.unit = .g
                    manual.per = "100"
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
                savedMessage = nil
                review.checkIdentity()
            }
            .onChange(of: review.title) { _ in
                if review.original?.name != review.title { savedMessage = nil }
                review.checkIdentity()
            }
            .scrollDismissesKeyboard(.interactively)
            .focused($editing)
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if let editingFavorite, editedName.isEmpty { beginEditing(editingFavorite) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk", action: cancel) }
                if let retake {
                    ToolbarItem(placement: .primaryAction) {
                        Button { retake(nil) } label: { Image(systemName: "camera") }
                            .accessibilityLabel("Nyt foto")
                    }
                } else if library, editingFavorite == nil, let meal = review.original, meal.food != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { beginEditing(meal) } label: { Label("Rediger favorit", systemImage: "pencil") }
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
                    VStack(spacing: 8) {
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            Text("Kulhydrat i alt").font(.headline).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(total)
                                .font(.title2.bold()).monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        Button {
                            editing = false
                            if let editingFavorite {
                                do {
                                    try review.saveRecipe(named: editedName, replacing: editingFavorite,
                                                          kind: editedKind, split: editedSplit, in: store)
                                    cancel()
                                } catch { saveFailed = true }
                                return
                            }
                            var draft = meal
                            if keepThumbnail, !review.isPackage, let preview {
                                draft.draftThumbnail = Self.thumbnail(preview)
                            }
                            select(draft, review.original)
                        } label: {
                            Text(editingFavorite == nil ? "Brug i beregneren" : "Gem ændringer").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .disabled(editingFavorite != nil && MealPlanMetadata.displayName(editedName) == nil)
                        .accessibilityLabel(editingFavorite == nil ? "Brug " + total.lowercased() + " kulhydrat i beregneren" : "Gem ændringer")
                        .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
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
            Button { openFood(FoodLine()) } label: {
                Label("Tilføj ingrediens", systemImage: "plus.circle.fill")
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("food.addIngredient")
        }
    }

    private var screenTitle: String {
        if editingFavorite != nil { return "Rediger favorit" }
        if library { return review.original == nil ? "Ny ret" : "Ret dagens portion" }
        return retake == nil ? "Ingredienser" : (review.isPackage ? "Varen" : "Madfoto")
    }

    private func beginEditing(_ meal: PenFavoriteMeal) {
        editingFavorite = meal
        editedName = meal.name
        editedKind = meal.kind
        editedSplit = meal.splitPreference
    }

    @ViewBuilder private var recipeHeader: some View {
        if editingFavorite != nil {
            Section {
                TextField("Navn på favoritten", text: $editedName).font(.headline)
                Picker("Madtype", selection: Binding(get: { editedKind }, set: { kind in
                    if editedKind != kind { editedSplit = false }
                    editedKind = kind
                })) {
                    ForEach(TreatmentMealKind.allCases, id: \.self) { Text($0.favoriteLabel).tag($0) }
                }
                if editedKind == .slow && PizzaSplitSettings.load().isEnabled {
                    Toggle("Delt forslag og påmindelse", isOn: Binding(
                        get: { editedSplit ?? true }, set: { editedSplit = $0 }))
                }
            } footer: {
                Text("Gem ændringer opdaterer standardportionen i Min mad.")
            }
        } else if let favorite = review.original {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(favorite.name).font(.title2.bold())
                    Text("Din favorit i Min mad er uændret.").font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: favorite.pinned == true ? "star.fill" : "bookmark")
                    .foregroundStyle(favorite.pinned == true ? Color.yellow : Color.accentColor)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } else {
            Section {
                TextField("Navn på retten (valgfrit)", text: $review.title)
                    .font(.headline)
            } footer: {
                if review.title.isEmpty, let name = review.reviewedMeal()?.name { Text("Forslag · " + name) }
            }
        }
    }

    @ViewBuilder private var ingredientRows: some View {
        if library && !review.isPackage {
            Section {
                ForEach($review.lines) { $line in
                    if line.savedBasis && !expandedIngredients.contains(line.id) {
                        compactIngredient($line)
                    } else {
                        foodHeading(line).id(line.id)
                        partFields($line, expanded: true)
                    }
                }
                addIngredientButton
            } header: { Text("Ingredienser") }
        } else {
            ForEach($review.lines) { $line in
                Section {
                    if !review.isPackage, line.savedBasis, line.proposal == nil, !line.isPartialFruit,
                       line.thumbnail == nil, line.unit != .portion, !expandedIngredients.contains(line.id) {
                        compactIngredient($line)
                    } else {
                        if !review.isPackage {
                            foodHeading(line).id(line.id)
                            if !line.savedBasis { choices(for: line) }
                        }
                        partFields($line, expanded: manualLineID == line.id || expandedIngredients.contains(line.id))
                    }
                }
            }
        }
    }

    private func compactIngredient(_ line: Binding<FoodLine>) -> some View {
        let id = line.wrappedValue.id
        return LibraryIngredientRow(line: line, requestedPortion: $requestedPortion,
            replace: { openFood(line.wrappedValue) }, edit: { expandedIngredients.insert(id) },
            remove: review.lines.count > 1 ? { review.removeIngredient(id) } : nil)
            .id(id)
    }

    private func partFields(_ line: Binding<FoodLine>, expanded: Bool) -> some View {
        FoodPartFields(line: line, isPackage: review.isPackage,
                       packageText: $review.packageText, packageUnit: $review.packageUnit,
                       startEditing: expanded, requestedPortion: $requestedPortion)
    }

    @ViewBuilder private var saveRecipeButton: some View {
        if let savedMessage {
            Label(savedMessage, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        } else if review.label.barcode == nil || review.original == nil {
            Button {
                editing = false
                copyName = review.reviewedMeal()?.name ?? ""
                if copyName == review.original?.name { copyName += " (kopi)" }
                namingCopy = true
            } label: {
                Label(review.original == nil ? "Gem i Min mad" : "Gem som ny ret", systemImage: "bookmark")
                    .frame(minHeight: 36)
            }
            .disabled(review.reviewedMeal() == nil)
            .alert("Gem i Min mad", isPresented: $namingCopy) {
                TextField("Navn", text: $copyName)
                Button("Annuller", role: .cancel) {}
                Button("Gem") {
                    do {
                        try review.saveRecipe(named: copyName, in: store)
                        savedMessage = "Gemt i Min mad"
                    } catch { saveFailed = true }
                }.disabled(MealPlanMetadata.displayName(copyName) == nil)
            }
        }
    }

    private var ingredientActions: some View {
        Section {
            if (!library && preview == nil) || (review.isPackage && editingFavorite == nil) { addIngredientButton }
            if !library && preview == nil {
                if review.lines.count > 1 {
                    TextField("Navn på retten (valgfrit)", text: $review.title)
                } else if review.lines.allSatisfy({ $0.name.isEmpty }) && review.portion != nil {
                    TextField("Giv måltidet et navn", text: $review.title)
                } else {
                    DisclosureGroup("Navn i Min mad") {
                        TextField("Måltidets navn (valgfrit)", text: $review.title)
                    }
                }
            }
            if let editingFavorite {
                Button("Slet favorit", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Slet " + editingFavorite.name + " fra Min mad?",
                                        isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Slet favorit", role: .destructive) {
                            do {
                                guard try store.meals().contains(editingFavorite) else { saveFailed = true; return }
                                try store.delete(id: editingFavorite.id)
                                cancel()
                            } catch { saveFailed = true }
                        }
                    }
            } else {
                saveRecipeButton
                if retake != nil { savedDishes }
                if preview != nil && !review.isPackage {
                    Toggle("Gem lille foto ved Log nu", isOn: $keepThumbnail)
                        .font(.subheadline)
                        .accessibilityHint("Kun på denne iPhone, når du logger mad nu.")
                }
            }
        } footer: {
            if library && editingFavorite == nil {
                if review.original == nil {
                    Text("Du kan gemme retten uden at registrere et måltid.")
                }
            } else if retake != nil {
                Text("Kontrollér mængderne og madtypen i beregneren.")
            }
            if review.lines.contains(where: { $0.usesReference }) { FoodReferenceCredit() }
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
            if !library && !review.needsConfirmationOfCode && !review.unresolved {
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
            if !library && !line.savedBasis && !options(for: line).isEmpty {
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
                    review.removeIngredient(line.id)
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
                        .foregroundStyle(.primary)
                }
                if let basis = line.nutritionSummary, !choosing {
                    Text(basis).font(.footnote).foregroundStyle(.secondary)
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
        let saved = dishes.filter { $0.food?.barcode == nil }
        if !saved.isEmpty {
            Menu {
                ForEach(saved) { dish in
                    Button(dish.name + " · " + dish.gramsInput + " g") { review.restore(dish) }
                }
            } label: { Label("Vælg gemt ret", systemImage: "star") }
        }
    }
}

struct FoodSearchField: View {
    @Binding var query: String
    let placeholder: String
    var focusOnAppear = false
    @FocusState private var searching: Bool

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query).focused($searching).autocorrectionDisabled().submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 32, minHeight: 44) }
                    .buttonStyle(.borderless).accessibilityLabel("Ryd søgning")
            }
        }
        .frame(minHeight: 44)
        .onAppear { if focusOnAppear { searching = true } }
    }
}

struct FoodReferenceCredit: View {
    var body: some View {
        if let url = FoodReference.sourceURL {
            Link(FoodReference.attribution, destination: url).font(.caption)
        }
    }
}

struct FoodSearchSheet: View {
    let line: FoodLine
    let suggestions: [FoodReference]
    var products: [PenFavoriteMeal] = []
    var addProduct: ((PenFavoriteMeal) -> Void)? = nil
    let addManually: ((String) -> Void)?
    let select: (FoodReference) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                FoodSearchField(query: $query, placeholder: "Søg efter en vare",
                                focusOnAppear: line.savedBasis || suggestions.isEmpty)
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = term.isEmpty ? suggestions : FoodLibrary.references(term)
                let matches = FoodLibrary.products(products, matching: term)
                if let addManually {
                    Button { addManually(term) } label: { Label("Indtast selv", systemImage: "square.and.pencil") }
                }
                if let addProduct, !matches.isEmpty {
                    Section("Mine varer") {
                        ForEach(matches) { meal in
                            if let text = FoodLine(product: meal)?.basisText {
                                Button { addProduct(meal) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(meal.name)
                                        Text("Kulhydrat · " + text).font(.subheadline).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }
                            }
                        }
                    }
                }
                if !results.isEmpty {
                    Section {
                        ForEach(results, id: \.foodID) { result in
                            Button { select(result) } label: { FoodChoiceLabel(reference: result) }
                        }
                    } header: { Text(term.isEmpty ? "Forslag" : "Fra Frida") }
                      footer: { FoodReferenceCredit() }
                } else if !term.isEmpty && matches.isEmpty {
                    Text("Ingen madvarer fundet").foregroundStyle(.secondary)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(line.name.isEmpty ? "Vælg madvare" : "Ret madvare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
        }
    }
}

struct FoodChoiceLabel: View {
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

    // A user can edit the declaration after matching a reference.
    fileprivate var nutritionSummary: String? {
        guard let basisText else { return nil }
        if usesReference, unit == .g, Self.number(per) == 100,
           let ref = FoodReference.lookup(name), Self.number(carbs) == ref.carbsPer100g {
            return "Frida · " + basisText
        }
        return "Kulhydrat · " + basisText
    }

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

private struct LibraryIngredientRow: View {
    @Binding var line: FoodLine
    @Binding var requestedPortion: UUID?
    let replace: () -> Void
    let edit: () -> Void
    let remove: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool

    private var quantityUnit: String {
        if line.unit == .portion { return FoodLine.number(line.quantity) == 1 ? "portion" : "portioner" }
        return line.unit.rawValue
    }

    var body: some View {
        let stack = typeSize >= .xxxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(spacing: 10))
        stack {
            Menu {
                ForEach(line.servingChoices, id: \.0) { choice in
                    let amount = PenDoseDisplayFormatter.profileInput(choice.1)
                    Button(choice.0 + (line.unit == .g ? " · ca. " + amount + " g" : "")) { line.quantity = amount }
                }
                Button(action: replace) { Label("Skift vare", systemImage: "arrow.triangle.2.circlepath") }
                Button(action: edit) { Label("Ret næringsindhold", systemImage: "pencil") }
                if let remove {
                    Button(role: .destructive, action: remove) { Label("Fjern ingrediens", systemImage: "trash") }
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(line.name.isEmpty ? "Vare" : line.name).font(.headline).foregroundStyle(.primary)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Color.accentColor)
                    }
                    if let basis = line.nutritionSummary {
                        Text(basis).font(.footnote).foregroundStyle(.secondary)
                    }
                    if line.unit == .g && FoodReference.lookup(line.name)?.usesPeeledCitrusWeight == true {
                        Text("Uden skræl").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Ret, udskift eller fjern ingrediensen")
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 4) {
                    TextField("Angiv", text: $line.quantity)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .focused($focused)
                        .accessibilityLabel("Mængde af " + line.name + " i " + quantityUnit)
                    Text(quantityUnit).foregroundStyle(.secondary)
                }
                .font(.body.weight(.medium).monospacedDigit()).padding(.horizontal, 10).frame(minHeight: 44)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if focused { RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor) }
                }
                if let part = line.part, let carbs = part.basis.grams(for: part.quantity) {
                    Text(PenDoseDisplayFormatter.carbs((carbs * 100).rounded() / 100) + " g kulhydrat")
                        .font(.footnote.weight(.medium).monospacedDigit()).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: typeSize >= .xxxLarge ? nil : (line.unit == .portion ? 144 : 120))
        }
        .padding(.vertical, 4)
        .task(id: requestedPortion) {
            if requestedPortion == line.id { focused = true; requestedPortion = nil }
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
