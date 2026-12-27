import SwiftUI
import ImageIO

/// Each capture has exactly one automatic attempt. Only an explicit retry can send it again.
struct AutomaticMealPhoto {
    enum Status: Equatable {
        case checking, manual, blocked(String), sending, received, noMatch, failed(String)

        var text: String {
            switch self {
            case .checking: return "Tjekker billedet…"
            case .manual: return "Ikke sendt"
            case .blocked(let reason): return "Ikke sendt · " + reason
            case .sending: return "Sender madfoto til OpenAI…"
            case .received: return "Svar fra OpenAI"
            case .noMatch: return "Ingen sikre forslag"
            case .failed(let reason): return reason
            }
        }

        static func failure(_ error: Error) -> Self {
            if error is CancellationError { return .failed("Afbrudt · fotoet kan være sendt") }
            switch (error as? URLError)?.code {
            case .timedOut: return .failed("Intet svar modtaget")
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost:
                return .failed("Ingen forbindelse til serveren")
            case .userAuthenticationRequired: return .failed("Kontrollér forbindelsen i indstillingerne")
            case .badServerResponse: return .failed("Serveren kunne ikke behandle billedet")
            case .cancelled: return .failed("Afbrudt · fotoet kan være sendt")
            default: return .failed("Ugyldigt svar fra serveren")
            }
        }
    }

    private var attempted: UUID?

    static func sharingBlock(label: FoodLabelRead?, imageBlock: String?, allowLabels: Bool = false) -> String? {
        if let imageBlock { return imageBlock }
        guard let label else { return "Billedet kunne ikke kontrolleres." }
        if let reason = label.sharingBlock { return reason }
        if label.isPackage {
            guard allowLabels, !label.ambiguous || label.uncertainPanel,
                  label.barcode.map({ FoodLabelReader.normalizedBarcode($0) == $0 }) ?? true,
                  label.evidence == nil || label.basis != nil || label.uncertainPanel else { return "Etiketten læses på din iPhone." }
            return nil
        }
        if label.preventAutomaticSharing { return "Billedet kan indeholde private oplysninger." }
        return nil
    }

    mutating func begin(id: UUID, server: MealAssistantRelay?, label: FoodLabelRead?,
                        pendingCode: String?, imageBlock: String?) -> Bool {
        guard attempted != id, let server, server.recognizesAutomatically,
              pendingCode == nil || (server.includesLabels && label?.isDeclarationRetake == true),
              Self.sharingBlock(label: label, imageBlock: imageBlock, allowLabels: server.includesLabels) == nil else { return false }
        attempted = id
        return true
    }

    /// The relay is the only source of food names. Never map invalid or empty replies to a local guess.
    static func recognize(send: () async throws -> Data) async -> (items: [FoodPlateItem], status: Status, product: FoodPackageProduct?) {
        do {
            try Task.checkCancellation()
            let response = try await send()
            try Task.checkCancellation()
            guard !response.isEmpty else { return ([], .failed("Intet svar modtaget"), nil) }
            let result = try MealAssistantRelay.recognition(response)
            let empty = result.items.isEmpty && result.product == nil
            return (result.items, empty ? .noMatch : .received, result.product)
        } catch { return ([], .failure(error), nil) }
    }

    static func manualDraft(label: FoodLabelRead, meals: [PenFavoriteMeal], followUp: FoodLabelFollowUp?) -> FoodReview {
        followUp?.draft(read: label, meals: meals) ?? FoodReview(label: label, meals: meals)
    }

    static func draft(label: FoodLabelRead, meals: [PenFavoriteMeal], items: [FoodPlateItem],
                      depth: FoodDepthMeasurement?) -> FoodReview {
        let single = items.count == 1 && items[0].isolatedOnFlatSurface &&
            !items[0].needsIdentityChoice && !items[0].isPartialFruit &&
            (items[0].count ?? 1) == 1
        let usable = single && depth.map { $0.moundML.isFinite && $0.moundML > 0 } == true
        return FoodReview(label: label, meals: meals, items: items,
                          volumeML: usable ? depth?.moundML : nil,
                          wholeFruitML: usable ? depth?.wholeFruitML : nil)
    }
}

/// Only a reviewed draft leaves this view. The original photo is never retained.
/// A shortcut into the existing review/transfer pipeline, never a registration.
/// A saved portion is not a pack size. Only an unambiguous, confirmed package
/// can bypass the network, and neither of its serving options is preselected.
struct ConfirmedPackageDraft {
    let original: PenFavoriteMeal
    let review: FoodReview
    let whole: PenFavoriteMeal
    let half: PenFavoriteMeal

    enum Serving: CaseIterable {
        case whole, half
        var title: String { self == .whole ? "Hel" : "Halv" }
    }

    init?(label: FoodLabelRead, meals: [PenFavoriteMeal], imageBlock: String?, followUp: Bool) {
        guard imageBlock == nil, label.sharingBlock == nil, !followUp, !label.isDeclarationRetake,
              !label.ambiguous, !label.productConflict, label.scaleGrams == nil,
              label.evidence == nil || label.basis != nil,
              let code = label.barcode, FoodLabelReader.normalizedBarcode(code) == code,
              meals.filter({ FoodLabelReader.normalizedBarcode($0.food?.barcode ?? "") == code }).count == 1,
              let known = FoodPortion.product(code, in: meals), known.isValid,
              !known.name.hasPrefix("Vare · "), known.name != "Vare fra etiket",
              let saved = known.food, saved.calculatedGrams == known.grams,
              saved.correctedGrams == nil, let size = saved.packageAmount, (1...100_000).contains(size),
              let part = saved.parts.first, part.aiNutrition != true, part.basis.unit != .portion,
              part.basis.carbs <= part.basis.amount, !label.contradicts(known) else { return nil }
        if let product = label.product {
            guard product.valid, product.name.isEmpty ||
                FoodPackageProduct.sameName(product.name, known.name) else { return nil }
        }
        if let latest = known.lastScan {
            guard latest.barcode == code, latest.correctedGrams == nil, latest.calculatedGrams != nil,
                  latest.packageAmount == size, latest.parts.count == 1,
                  latest.parts[0].name == part.name, latest.parts[0].basis == part.basis,
                  latest.parts[0].aiNutrition != true else { return nil }
        }
        let draft = FoodReview(label: label, meals: meals)
        guard draft.original == known, !draft.unresolved, !draft.needsConfirmationOfCode,
              draft.package == size, draft.lines.count == 1, draft.lines[0].declaration == part.basis else { return nil }
        func choice(_ quantity: Double) -> PenFavoriteMeal? {
            var copy = draft
            copy.lines[0].quantity = PenDoseDisplayFormatter.profileInput(quantity)
            guard let meal = copy.reviewedMeal(forCalculator: true),
                  meal.food?.parts.first?.quantity == quantity,
                  meal.food?.calculatedGrams == meal.grams else { return nil }
            return meal
        }
        guard let full = choice(size), let split = choice(size / 2) else { return nil }
        original = known
        review = draft
        whole = full
        half = split
    }

    func meal(for serving: Serving, checking current: [PenFavoriteMeal]) -> PenFavoriteMeal? {
        guard let refreshed = Self(label: review.label, meals: current, imageBlock: nil, followUp: false),
              refreshed.original == original else { return nil }
        return serving == .whole ? refreshed.whole : refreshed.half
    }
}

struct KnownPackageChoices: View {
    let match: ConfirmedPackageDraft
    let cancel: () -> Void
    let edit: () -> Void
    let choose: (ConfirmedPackageDraft.Serving) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Fra Min mad · stregkode", systemImage: "barcode.viewfinder")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(match.original.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Åbner en kladde i Bolus. Intet registreres.")
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(ConfirmedPackageDraft.Serving.allCases, id: \.self) { serving in
                        let meal = serving == .whole ? match.whole : match.half
                        let amount = meal.portionSummary ?? ""
                        Button { choose(serving) } label: {
                            ViewThatFits(in: .horizontal) {
                                Text(serving.title + " · " + amount + " · " + meal.gramsInput + " g KH")
                                    .fixedSize()
                                VStack(spacing: 2) {
                                    Text(serving.title + " · " + amount)
                                    Text(meal.gramsInput + " g KH")
                                }
                            }
                            .font(.headline).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .accessibilityLabel(serving.title + ", " + amount + ", " + meal.gramsInput + " gram kulhydrat")
                        .accessibilityHint("Åbner en redigerbar kladde")
                        .accessibilityIdentifier(serving == .whole ? "food.whole" : "food.half")
                        .buttonStyle(.bordered)
                    }
                    Button(action: edit) {
                        Text("Anden mængde eller ret vare").fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                        .accessibilityIdentifier("food.editPackage")
                }.padding()
            }
            .navigationTitle("Vælg portion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk", action: cancel) } }
        }
    }
}

struct FoodFrontChoices: View {
    let choice: FoodFrontChoice
    let cancel: () -> Void
    let reject: () -> Void
    let scanPanel: () -> Void
    var edit: (() -> Void)? = nil
    let choose: (Double, Bool) -> Void
    @State private var checked = false
    @State private var custom = false
    @State private var amount = ""
    @FocusState private var entering: Bool

    private var unit: String { choice.basis.unit.rawValue }

    @ViewBuilder private func button(_ title: String, _ quantity: Double) -> some View {
        if let carbs = choice.basis.grams(for: quantity), carbs >= 0.005 {
            let value = PenDoseDisplayFormatter.carbs((carbs * 100).rounded() / 100) + " g KH"
            let portion = title + " · " + PenDoseDisplayFormatter.profileInput(quantity) + " " + unit
            Button { choose(quantity, checked) } label: {
                ViewThatFits(in: .horizontal) {
                    HStack { Text(portion).fixedSize(); Spacer(); Text(value).bold().fixedSize() }
                    VStack { Text(portion); Text(value).bold() }
                }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel(portion + ", " + value)
            .accessibilityHint("Bekræfter varen og åbner en redigerbar kladde")
            .buttonStyle(.bordered)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Muligt match", systemImage: "questionmark.circle")
                        .foregroundStyle(.secondary).font(.subheadline)
                    Text(choice.sourceName ?? choice.draft.title)
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let other = choice.sourceName, !FoodPackageProduct.sameName(other, choice.draft.title) {
                        Text("På forsiden står der “" + choice.draft.title + "”.")
                    }
                    if let size = choice.size {
                        Text("Er det denne vare på " + PenDoseDisplayFormatter.profileInput(size) + " " + unit + "?")
                    }
                    if let url = choice.source, let host = url.host {
                        Link(destination: url) {
                            Label(host + " · " + choice.basis.descriptionText, systemImage: "arrow.up.right.square")
                        }
                    } else {
                        let saved = choice.draft.original != nil
                        Label((saved ? "Min mad · " : "Etiketten · ") + choice.basis.descriptionText,
                              systemImage: saved ? "books.vertical" : "text.viewfinder")
                            .foregroundStyle(.secondary)
                    }
                    if choice.checkPanel {
                        Text("Kilden viser både g og ml. Tjek kulhydrat på din pakke.")
                            .foregroundStyle(.orange)
                        Toggle("På pakken står der " + choice.basis.descriptionText, isOn: $checked)
                    }
                    if !choice.checkPanel || checked {
                        Text("Dit valg bekræfter varen og åbner Bolus. Intet registreres.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let size = choice.size, !custom {
                            button("Hel", size)
                            button("Halv", size / 2)
                            Button("Anden mængde") { custom = true; entering = true }.frame(minHeight: 44)
                        } else {
                            HStack {
                                TextField("Din portion", text: $amount)
                                    .textFieldStyle(.roundedBorder).keyboardType(.decimalPad).focused($entering)
                                Text(unit)
                            }
                            if let quantity = FoodLine.number(amount), quantity > 0 {
                                button("Brug", quantity)
                            }
                            if choice.size != nil {
                                Button("Vis hel og halv") { custom = false; entering = false }.frame(minHeight: 44)
                            }
                        }
                    }
                    Button("Anden vare", action: reject).frame(minHeight: 44)
                    Divider()
                    if let edit, !choice.checkPanel || checked {
                        Button("Ret vare eller log kun mad", action: edit).frame(minHeight: 44)
                    }
                    Button(action: scanPanel) {
                        Label("Scan bagsiden", systemImage: "text.viewfinder").frame(minHeight: 44)
                    }
                }
                .fixedSize(horizontal: false, vertical: true).padding()
            }
            .navigationTitle("Vælg portion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk", action: cancel) } }
        }
    }
}

struct FoodScanView: View {
    // “Min mad” already has the library. Direct camera entry needs it only after capture.
    @State var meals: [PenFavoriteMeal]? = nil
    var preparation: FoodCameraPreparation? = nil
    var logFoodOnly: ((PenFavoriteMeal, PenFavoriteMeal?) -> Bool)? = nil
    var addingFromCamera = false
    var existingIngredients: [FoodLine] = []
    var allowsQuickDraft = false
    let cancel: () -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @State private var readFailed = false
    @State private var photo: Data?
    @State private var depth: FoodDepthMeasurement?
    @State private var request = UUID()
    @State private var review: FoodReview?
    @State private var quick: ConfirmedPackageDraft?
    @State private var suggestion: FoodFrontChoice?
    @State private var retryFront: FoodLabelRead?
    @State private var retrying = false
    @State private var localLabel: FoodLabelRead?
    @State private var manualRequested = false
    @State private var preview: UIImage?
    @State private var followUp: FoodLabelFollowUp?
    // Keep an editable front until a second capture succeeds or is cancelled.
    private final class Front {
        let draft: FoodReview
        var suggestion: FoodFrontChoice?
        let image: UIImage?
        let meals: [PenFavoriteMeal]
        let status: AutomaticMealPhoto.Status
        let reference: UUID?
        let depth: FoodDepthMeasurement?
        init(_ draft: FoodReview, meals: [PenFavoriteMeal], image: UIImage?, status: AutomaticMealPhoto.Status,
             reference: UUID?, depth: FoodDepthMeasurement?) {
            self.draft = draft
            self.meals = meals
            self.image = image
            self.status = status
            self.reference = reference
            self.depth = depth
        }
    }
    @State private var front: Front?
    @State private var photoServer: MealAssistantRelay?
    @State private var setupProducts = false
    @State private var automatic = AutomaticMealPhoto()
    @State private var status = AutomaticMealPhoto.Status.checking
    @State private var reference: UUID?
    @State private var started = Date()

    var body: some View {
        Group {
            if readFailed {
                VStack(spacing: 16) {
                    Text("Favoritmåltider kunne ikke læses.")
                    Button("Luk", action: cancel)
                }
            } else if let suggestion {
                FoodFrontChoices(choice: suggestion, cancel: cancel, reject: {
                    review = FoodReview(label: .init(isDeclarationRetake: true), meals: [])
                    self.suggestion = nil
                    front = nil
                    localLabel = nil
                    status = .manual
                }, scanPanel: {
                    let label = suggestion.front
                    let saved = Front(FoodReview(label: label, meals: meals ?? []), meals: meals ?? [],
                                      image: nil, status: status, reference: reference, depth: nil)
                    saved.suggestion = suggestion
                    front = saved
                    self.suggestion = nil
                    retake(.init(name: suggestion.draft.title, code: label.barcode, pack: label.suggestedPack))
                }, edit: {
                    do {
                        let current = try PenFavoriteMealStore(defaults: .standard).meals()
                        meals = current
                        if let updated = FoodFrontChoice(front: suggestion.front, meals: current),
                           updated.draft.original == suggestion.draft.original, updated.basis == suggestion.basis {
                            review = updated.draft
                        } else {
                            review = FoodReview(label: .init(isDeclarationRetake: true), meals: [])
                            status = .failed("Varen er ændret. Tjek etiketten igen.")
                        }
                        self.suggestion = nil
                    } catch { readFailed = true }
                }, choose: { amount, checked in
                    do {
                        let current = try PenFavoriteMealStore(defaults: .standard).meals()
                        guard let meal = suggestion.meal(quantity: amount, panelConfirmed: checked, checking: current) else {
                            self.suggestion = nil
                            meals = current
                            review = FoodReview(label: .init(isDeclarationRetake: true), meals: [])
                            status = .failed("Varen er ændret. Tjek etiketten igen.")
                            return
                        }
                        select(meal, suggestion.draft.original)
                    } catch { readFailed = true }
                })
            } else if let retryFront {
                VStack(spacing: 16) {
                    Text(retryFront.product?.name ?? "").font(.title2.bold())
                    if retrying {
                        ProgressView("Slår varen op…")
                    } else {
                        Text("Vareopslaget svarede ikke. Du kan prøve én gang uden at sende fotoet igen.")
                        Button("Prøv opslag igen") { retrying = true }.buttonStyle(.borderedProminent)
                    }
                    Button("Fortsæt uden opslag") {
                        request = UUID()
                        self.retryFront = nil
                        retrying = false
                        review = FoodReview(label: retryFront, meals: meals ?? [])
                    }
                    Button("Luk", action: cancel)
                }.padding().task(id: retrying) {
                    if retrying { await retry(retryFront, id: request) }
                }
            } else if let quick {
                KnownPackageChoices(match: quick, cancel: cancel, edit: { self.quick = nil }) { serving in
                    do {
                        let current = try PenFavoriteMealStore(defaults: .standard).meals()
                        guard let meal = quick.meal(for: serving, checking: current) else {
                            meals = current
                            review = FoodReview(label: quick.review.label, meals: current)
                            self.quick = nil
                            return
                        }
                        select(meal, quick.original)
                    } catch { readFailed = true }
                }
            } else if let review {
                FoodReviewView(review: review, dishes: meals ?? [], preview: preview, assistant: { binding in
                    if preview != nil, !binding.wrappedValue.isPackage {
                        return AnyView(MealPhotoAssistant(draft: binding, preview: $preview, depth: $depth,
                                                          meals: meals ?? [], status: $status,
                                                          reference: $reference, started: started))
                    }
                    if binding.wrappedValue.isPackage, photoServer?.includesLabels != true,
                       binding.wrappedValue.label.sharingBlock == nil, reference == nil {
                        return AnyView(Button("Aktivér vareopslag og etiketter") { setupProducts = true }
                            .font(.subheadline)
                            .sheet(isPresented: $setupProducts) { RelaySetup(server: $photoServer) })
                    }
                    switch status {
                    case .blocked, .failed:
                        return AnyView(Text(status.text).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true))
                    default: return AnyView(EmptyView())
                    }
                }, preserveFront: { draft in
                    front = Front(draft, meals: meals ?? [], image: preview, status: status,
                                  reference: reference, depth: depth)
                }, logFoodOnly: logFoodOnly, addingFromCamera: addingFromCamera,
                existingIngredients: existingIngredients, cancel: cancel, retake: retake, select: select)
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
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit()
                            .frame(maxHeight: 245).clipShape(RoundedRectangle(cornerRadius: 18))
                            .accessibilityLabel("Dit madfoto")
                    }
                    ProgressView(status.text)
                    Button(manualRequested ? "Beholder aflæste felter…" : "Indtast selv") {
                        guard id == request, review == nil else { return }
                        manualRequested = true
                        if let localLabel { openManual(label: localLabel, meals: meals) }
                    }
                    .disabled(manualRequested)
                    Button("Annuller") {
                        request = UUID()
                        self.photo = nil
                        cancelCapture()
                    }
                }
                .padding()
                .task(id: id) { await scan(photo, meals: meals, id: id) }
            } else {
                FoodCaptureView(preparation: preparation, onCapture: { data, measurement, shutterTime in
                    if meals == nil {
                        do { meals = try PenFavoriteMealStore(defaults: .standard).meals() }
                        catch { readFailed = true; return }
                    }
                    manualRequested = false
                    localLabel = nil
                    started = shutterTime
                    depth = measurement
                    photo = data
                }, onCancel: cancelCapture, photoServer: $photoServer)
            }
        }
    }

    private func retake(_ next: FoodLabelFollowUp?) {
        followUp = next
        if next == nil { front = nil }
        // Pick up any dish saved in the previous review.
        meals = nil
        status = .checking
        reference = nil
        preview = nil
        photo = nil
        depth = nil
        review = nil
        request = UUID()
    }

    private func cancelCapture() {
        guard let front, followUp != nil else { cancel(); return }
        request = UUID()
        followUp = nil
        review = front.draft
        suggestion = front.suggestion
        if meals == nil { meals = front.meals }
        preview = front.image
        depth = front.depth
        reference = front.reference
        status = front.status
        self.front = nil
    }

    @MainActor private func openManual(label: FoodLabelRead, meals: [PenFavoriteMeal]) {
        request = UUID()
        photo = nil
        if followUp != nil || label.isPackage { preview = nil; depth = nil }
        status = status == .sending ? .failed("Afbrudt · fotoet kan være sendt") : .manual
        review = AutomaticMealPhoto.manualDraft(label: label, meals: meals, followUp: followUp)
    }

    @MainActor private func scan(_ data: Data, meals: [PenFavoriteMeal], id: UUID) async {
        let server = photoServer
        let next = followUp
        let names = next == nil ? meals.filter { $0.food?.packageAmount != nil }.map(\.name)
            + FoodFrontListing.references.flatMap(\.names) : []
        async let reading = try? FoodLabelReader.read(data, savedNames: names)
        let pixels = await Self.reviewPreview(data)
        guard !Task.isCancelled, id == request else { return }
        preview = pixels.map { UIImage(cgImage: $0) }
        async let privacy = Self.imageBlock(pixels)
        var scan = await reading
        scan?.isDeclarationRetake = next != nil
        let block = await privacy
        guard !Task.isCancelled, id == request else { return }
        var label = scan ?? FoodLabelRead()
        localLabel = label
        if manualRequested { openManual(label: label, meals: meals); return }
        if !addingFromCamera, existingIngredients.isEmpty,
           let match = ConfirmedPackageDraft(label: label, meals: meals, imageBlock: block, followUp: next != nil) {
            status = .manual
            photo = nil
            preview = nil
            depth = nil
            review = match.review
            if allowsQuickDraft { quick = match }
            return
        }
        if next == nil, block == nil, allowsQuickDraft, !addingFromCamera, existingIngredients.isEmpty,
           label.savedFrontMatch(in: meals) != nil, let candidate = FoodFrontChoice(front: label, meals: meals) {
            photo = nil
            preview = nil
            depth = nil
            status = .manual
            suggestion = candidate
            return
        }
        var items = [FoodPlateItem]()
        if let reason = AutomaticMealPhoto.sharingBlock(label: scan, imageBlock: block,
                                                       allowLabels: server?.includesLabels == true) {
            status = .blocked(reason)
        } else if let server, preview != nil, server.recognizesAutomatically {
            guard automatic.begin(id: id, server: server, label: scan, pendingCode: next?.code,
                                  imageBlock: block) else {
                // A reappearing view may have lost its task after transmission.
                // Keep the photo available, but never start a second request.
                status = .failure(URLError(.cancelled))
                photo = nil
                review = next?.draft(read: label, meals: meals) ?? FoodReview(label: label, meals: meals)
                return
            }
            if let jpeg = await MealPhotoAssistant.autoJPEG(data, label: label, allowLabels: server.includesLabels) {
                guard !Task.isCancelled, id == request, review == nil else { return }
                let trace = UUID()
                reference = trace
                status = .sending
                let declarationOnly = next != nil || label.evidence != nil
                let result = await AutomaticMealPhoto.recognize {
                    try await server.send(.photo(jpeg), automaticPhoto: true, reference: trace, declarationOnly: declarationOnly)
                }
                guard !Task.isCancelled, id == request, review == nil else { return }
                status = result.status
                items = result.items
                label = label.combining(result.product, declarationOnly: declarationOnly)
            } else { status = .blocked("Billedet kunne ikke klargøres.") }
        } else { status = .manual }
        guard !Task.isCancelled, id == request, review == nil else { return }
        photo = nil
        if label.isPackage || next != nil {
            preview = nil
            depth = nil
            if next == nil, block == nil, allowsQuickDraft, !addingFromCamera, existingIngredients.isEmpty {
                if label.retryToken != nil, server?.includesLabels == true {
                    retryFront = label
                    return
                }
                if let choice = FoodFrontChoice(front: label, meals: meals) {
                    suggestion = choice
                    return
                }
            }
            review = next?.draft(read: label, meals: meals) ?? FoodReview(label: label, meals: meals)
            return
        }
        review = AutomaticMealPhoto.draft(label: label, meals: meals, items: items, depth: depth)
    }

    @MainActor private func retry(_ front: FoodLabelRead, id: UUID) async {
        guard let token = front.retryToken, let server = photoServer, server.includesLabels else {
            retrying = false
            retryFront = nil
            review = FoodReview(label: front, meals: meals ?? [])
            return
        }
        let result = await AutomaticMealPhoto.recognize {
            try await server.send(.retryLookup(token), reference: UUID())
        }
        guard !Task.isCancelled, id == request, retrying else { return }
        let current = meals ?? []
        let updated = front.afterRetry(result.product)
        retrying = false
        retryFront = nil
        status = result.status
        if let choice = FoodFrontChoice(front: updated, meals: current) {
            suggestion = choice
        } else {
            review = FoodReview(label: updated, meals: current)
        }
    }

    nonisolated private static func imageBlock(_ image: CGImage?) async -> String? {
        guard let image else { return "Billedet kunne ikke læses." }
        return await FoodPlateRecognition.sharingBlock(image)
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
    var preserveFront: ((FoodReview) -> Void)? = nil
    var calculatorInput: String? = nil
    var startsAddingIngredient = false
    var library = false
    @State var editingFavorite: PenFavoriteMeal? = nil
    var store = PenFavoriteMealStore(defaults: .standard)
    var logFoodOnly: ((PenFavoriteMeal, PenFavoriteMeal?) -> Bool)? = nil
    var addingFromCamera = false
    var existingIngredients: [FoodLine] = []
    @State private var alreadyIncluded = [String]()
    let cancel: () -> Void
    let retake: ((FoodLabelFollowUp?) -> Void)?
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @FocusState private var editing: Bool
    @State private var selectingFood: FoodLine?
    @State private var manualLineID: UUID?
    @State private var manualDeclaration = false
    @State private var showExtras = false
    @State private var requestedPortion: UUID?
    @State private var addedIngredientID: UUID?
    @State private var saveFailed = false
    @State private var logFailed = false
    @State private var logging = false
    @State private var ingredientCamera = false
    @State private var capturedIngredient: PenFavoriteMeal?
    @State private var photoAddIssue: FoodReview.PhotoAddIssue?
    private final class PhotoAddition {
        let draft: FoodReview
        init(_ draft: FoodReview) { self.draft = draft }
    }
    @State private var addition: PhotoAddition?
    @State private var editHistory: FoodReview.EditHistory?
    @State private var editingTotal = false
    @State private var totalText = ""
    @State private var dictating = false
    @State private var correctionText = ""
    @State private var correctionFailed = false
    @State private var confirmRetake = false
    @State private var namingCopy = false
    @State private var copyName = ""
    @State private var confirmDelete = false
    @State private var editedName = ""
    @State private var editedKind = TreatmentMealKind.normal
    @State private var editedSplit: Bool?
    @State private var savedMessage: String?
    @State private var savedProducts = [PenFavoriteMeal]()
    @State private var expandedIngredients = Set<UUID>()
    @State private var showFullPhoto = false
    @State private var presentedFirstAdd = false
    @State private var returnToCalculatorOnCancel = false
    @State private var replacement: PenFavoriteMeal?
    @State private var photoSwap: FoodReview.PhotoSwap?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize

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
            .disabled(logging)
            .alert("Kunne ikke bekræfte registreringen", isPresented: $logFailed) {
                Button("OK") {}
            } message: { Text("Tjek Historik, før du prøver igen.") }
            .alert(item: $photoAddIssue) { issue in
                Alert(title: Text("Fotoet blev ikke tilføjet"), message: Text(issue.rawValue))
            }
            .sheet(isPresented: $ingredientCamera, onDismiss: {
                // Report conflicts only after the nested camera is out of the way.
                guard let capturedIngredient else { return }
                self.capturedIngredient = nil
                if let issue = review.appendPhoto(capturedIngredient) {
                    if let proposed = review.appendingNewItems(from: capturedIngredient) {
                        addition = PhotoAddition(proposed)
                    } else {
                        photoAddIssue = issue
                    }
                }
            }) {
                // Keep the nested camera out of the parent review's view type.
                AnyView(FoodScanView(addingFromCamera: true, existingIngredients: review.lines,
                                     cancel: { ingredientCamera = false }) { meal, _ in
                    guard ingredientCamera else { return }
                    capturedIngredient = meal
                    ingredientCamera = false
                })
            }
            .confirmationDialog("Tilføj kun nye varer?", isPresented: Binding(
                get: { addition != nil }, set: { if !$0 { addition = nil } }
            ), titleVisibility: .visible, presenting: addition) { proposed in
                Button("Tilføj kun nye varer") { assistantDraft.wrappedValue = proposed.draft }
                Button("Annuller", role: .cancel) {}
            } message: { proposed in
                let names = proposed.draft.lines.filter { row in !review.lines.contains { $0.id == row.id } }
                    .map(\.servingName).joined(separator: ", ")
                Text("Tilføj \(names). Dine øvrige varer og mængder bevares.")
            }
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
            manualDeclaration = false
            addedIngredientID = nil
            expandedIngredients.removeAll()
            photoSwap = nil
            savedMessage = nil
            var next = updated
            if addingFromCamera, next.untouchedPhoto {
                alreadyIncluded = next.separateExisting(existingIngredients)
            }
            review = next
        })
    }

    // Keep only the most recent change, and only while this review is open.
    // All editing paths (keyboard, picker, dictation and retry) share it.
    private func rememberEdit() {
        editHistory = editHistory?.recording(review, typing: editing) ?? FoodReview.EditHistory(review)
    }

    private func undo() {
        guard let previous = editHistory?.previous else { return }
        editHistory = FoodReview.EditHistory(previous)
        assistantDraft.wrappedValue = previous
    }

    private var mealNameField: some View {
        let proposed = review.reviewedMeal()?.name ?? review.photoHeading
        return TextField("Navn på måltidet", text: $review.title,
                         prompt: Text(proposed ?? "Navn (valgfrit)")
                            .foregroundColor(proposed == nil ? .secondary : .primary), axis: .vertical)
            .font(.title3.bold()).lineLimit(1...3).frame(minHeight: 44)
            .accessibilityLabel("Navn på måltidet")
            .accessibilityIdentifier("food.mealName")
    }

    private var mealHeader: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        return Section {
            layout {
                if let preview {
                    Button {
                        editing = false
                        showFullPhoto = true
                    } label: {
                        Image(uiImage: preview).resizable().scaledToFill()
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.bold()).foregroundStyle(.white).padding(5)
                                    .background(.black.opacity(0.65), in: Circle()).padding(5)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Vis hele madfotoet")
                }
                VStack(alignment: .leading, spacing: 4) {
                    // Renaming a matched recipe inline would detach its nutrition
                    // correction and meal type. A deliberate copy can still be named.
                    if let favorite = review.original, !review.isPackage || library {
                        Text(verbatim: favorite.name).font(.title3.bold())
                        if library {
                            Text("Du retter kun dagens portion.").font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        mealNameField
                    }
                    if preview != nil, !review.fromPhoto, review.original != nil, !review.isPackage {
                        Label("Fra Min mad", systemImage: "star").font(.subheadline).foregroundStyle(.secondary)
                    } else if let assistant {
                        assistant(assistantDraft).buttonStyle(.borderless)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                if !addingFromCamera { favoriteButton }
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
    }

    // At large sizes a fixed bar above the keyboard can cover the entire form.
    private var inlineSummary: Bool { typeSize.isAccessibilitySize || verticalSize == .compact }

    private var reviewForm: some View {
        ScrollViewReader { reader in
            Form {
                if review.previousGrams == nil, let calculatorInput, let prior = FoodLine.number(calculatorInput),
                   let total = review.portion?.calculatedGrams, prior != total {
                    Section {
                        Text("Der står \(calculatorInput) g kulhydrat i Bolus. Tjek den nye total, før du fortsætter.")
                            .font(.subheadline)
                    }
                }
                if editingFavorite != nil { recipeHeader }
                else if !review.isPackage { mealHeader }
                else if library, let favorite = review.original {
                    Text(favorite.name).font(.headline)
                }
                if review.isPackage { productHeader }
                else if !alreadyIncluded.isEmpty {
                    Label("Allerede i måltidet · " + alreadyIncluded.joined(separator: ", "), systemImage: "checkmark.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                else if review.lines.count == 2, let combined = review.photoAlternatives.first {
                    Section {
                        Button("Kun " + combined.name.lowercased()) {
                            review.choosePhotoAlternative(combined, meals: dishes)
                        }
                    } header: { Text("Er det én samlet madvare?") }
                }
                if let retake, preview != nil, !review.isPackage, review.lines.count == 1,
                   let line = review.lines.first, line.part == nil, !line.savedBasis {
                    Section {
                        Button {
                            let name = review.title.isEmpty ? line.photoSearchTerm : review.title
                            preserveFront?(review)
                            retake(.init(name: name, code: nil))
                        } label: {
                            Label("Scan bagsiden", systemImage: "text.viewfinder")
                        }
                    }
                }
                if !review.unresolved && !review.needsConfirmationOfCode && !awaitingLabel {
                    if retake != nil, preview != nil, !addingFromCamera, !review.isPackage {
                        photoDishShortcuts
                    }
                    if review.useCorrection == nil, let prior = review.previousGrams, let calculated = review.portion?.calculatedGrams {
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
                    additionalActions
                }
                if inlineSummary {
                    reviewSummary(reader)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .alert("Kunne ikke gemme i Min mad.", isPresented: $saveFailed) { Button("OK") {} }
            .confirmationDialog("Erstat måltidet?", isPresented: Binding(
                get: { replacement != nil }, set: { if !$0 { replacement = nil } }
            ), titleVisibility: .visible, presenting: replacement) { dish in
                Button("Brug " + dish.name) {
                    if let restored = FoodReview(libraryMeal: dish) {
                        assistantDraft.wrappedValue = restored
                    }
                }
                Button("Annuller", role: .cancel) {}
            } message: { _ in
                Text("Dine nuværende ingredienser og mængder bliver erstattet.")
            }
            .sheet(item: $selectingFood, onDismiss: {
                let directAdd = returnToCalculatorOnCancel
                returnToCalculatorOnCancel = false
                guard let id = addedIngredientID else {
                    if directAdd { cancel() }
                    return
                }
                addedIngredientID = nil
                reader.scrollTo(id, anchor: .center)
                if let line = review.lines.first(where: { $0.id == id }), line.part == nil,
                   !line.hasPortionShortcut { requestedPortion = id }
            }) { line in
                let adding = !review.lines.contains { $0.id == line.id }
                FoodSearchSheet(line: line, suggestions: adding ? FoodLibrary.starters : options(for: line),
                                companions: adding ? review.companionFoods(in: dishes) : [], products: dishes + savedProducts,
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
                    } else {
                        selectFood(reference, for: line.id)
                        addedIngredientID = review.lines.first(where: { $0.id == line.id })?.id ??
                            (review.lines.count == 1 ? review.lines.first?.id : nil)
                    }
                    selectingFood = nil
                }
            }
            .onChange(of: review.lines) { _ in
                if review.previousGrams == nil { review.useCorrection = nil }
                savedMessage = nil
                review.checkIdentity()
                rememberEdit()
            }
            .onChange(of: review.title) { _ in
                if review.original?.name != review.title { savedMessage = nil }
                review.checkIdentity()
                rememberEdit()
            }
            .onChange(of: review.useCorrection) { _ in rememberEdit() }
            .onChange(of: editing) { if !$0 { editHistory = editHistory?.finishedTyping() } }
            .scrollDismissesKeyboard(.interactively)
            .focused($editing)
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if editHistory == nil {
                    if addingFromCamera { alreadyIncluded = review.separateExisting(existingIngredients) }
                    editHistory = FoodReview.EditHistory(review)
                }
                if let editingFavorite, editedName.isEmpty { beginEditing(editingFavorite) }
                if startsAddingIngredient, !presentedFirstAdd, review.canAddIngredient {
                    presentedFirstAdd = true
                    returnToCalculatorOnCancel = true
                    openFood(FoodLine())
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk", action: cancel) }
                if editHistory?.previous != nil, editingFavorite == nil, photoSwap?.undo(from: review) == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: undo) { Label("Fortryd", systemImage: "arrow.uturn.backward") }
                            .accessibilityIdentifier("food.undo")
                    }
                }
                if let retake {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            if review.lines.contains(where: { $0.part != nil }) { confirmRetake = true }
                            else { retake(nil) }
                        } label: { Image(systemName: "camera.rotate") }
                        .accessibilityLabel("Erstat med nyt foto")
                        .confirmationDialog("Erstat måltidet med et nyt foto?", isPresented: $confirmRetake,
                                            titleVisibility: .visible) {
                            Button("Erstat med nyt foto", role: .destructive) { retake(nil) }
                            Button("Annuller", role: .cancel) {}
                        }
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
                if !inlineSummary {
                    reviewSummary(reader).padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
                }
            }
        }
    }

    private var awaitingLabel: Bool {
        review.isPackage && !manualDeclaration && retake != nil && !library &&
        editingFavorite == nil && !review.unresolved && !review.needsConfirmationOfCode &&
        review.original == nil && review.label.basis == nil && review.lines.first?.savedBasis == false &&
        review.lines.first?.declaration == nil
    }

    @ViewBuilder private var additionalActions: some View {
        let compact = retake != nil && !library && !addingFromCamera && editingFavorite == nil
        if compact {
            Section {
                Button {
                    showExtras.toggle()
                } label: {
                    Label(showExtras ? "Skjul flere valg" : "Flere valg",
                          systemImage: showExtras ? "chevron.up" : "ellipsis.circle")
                }
                if showExtras, review.isPackage { favoriteButton }
            }
        }
        if !compact || showExtras {
            if editingFavorite == nil, !addingFromCamera, let original = review.original {
                Section { SimilarMealHistoryRow(meal: original).id(original.id) }
            }
            if showsBolusAction, review.reviewedMeal() != nil { Section { WalkPlanRow() } }
            ingredientActions
        } else if review.lines.contains(where: \.usesReference) {
            Section { FoodReferenceCredit() }.listRowBackground(Color.clear)
        }
    }

    private var showsBolusAction: Bool {
        logFoodOnly != nil && editingFavorite == nil && !addingFromCamera
    }

    private func openBolus(_ meal: PenFavoriteMeal, total: String) -> some View {
        Button {
            editing = false
            select(meal, review.original)
        } label: {
            Text("Åbn Bolus med " + total.lowercased()).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
        .accessibilityHint("Åbner beregneren uden at registrere noget")
        .accessibilityIdentifier("food.openCalculator")
    }

    private var actionTitle: String {
        if editingFavorite != nil { return "Gem ændringer" }
        if addingFromCamera { return alreadyIncluded.isEmpty ? "Tilføj til måltid" : "Tilføj kun nye varer" }
        return logFoodOnly == nil ? "Gennemse måltid" : "Registrér kun mad"
    }

    private var actionHint: String {
        if editingFavorite != nil { return "Opdaterer den gemte standardportion" }
        if addingFromCamera { return "Føjer ingredienserne til dit åbne måltid" }
        return logFoodOnly == nil ? "Åbner en kladde uden at registrere måltidet" : "Registrerer mad nu uden insulin"
    }

    private func totalButton(_ meal: PenFavoriteMeal, total: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 10))
        return Button {
            editing = false
            totalText = meal.gramsInput
            editingTotal = true
        } label: {
            layout {
                Text(review.useCorrection == true ? "Rettet total" : "Kulhydrat i alt")
                    .font(.headline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(total).font(.title2.bold()).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "pencil").foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ret kulhydrat i alt, " + total.lowercased())
        .accessibilityIdentifier("food.editTotal")
        .alert("Ret kulhydrat i alt", isPresented: $editingTotal) {
            TextField("Gram kulhydrat", text: $totalText).keyboardType(.decimalPad)
            Button("Brug total") {
                review.correctTotal(totalText)
                savedMessage = nil
                rememberEdit()
            }
            .disabled(!FoodReview.validTotal(totalText))
            if review.useCorrection == true, let calculated = review.portion?.calculatedGrams {
                Button("Brug beregnet · " + PenDoseDisplayFormatter.carbs(calculated) + " g") {
                    review.useCorrection = false
                }
            }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("En rettelse gælder kun, så længe varer og mængder er uændrede.")
        }
    }

    @ViewBuilder private func reviewSummary(_ reader: ScrollViewProxy) -> some View {
        if awaitingLabel, let retake {
            Button {
                preserveFront?(review)
                retake(.init(name: review.title, code: review.label.barcode, pack: review.label.suggestedPack))
            } label: {
                Label("Scan bagsiden", systemImage: "text.viewfinder").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
            .accessibilityIdentifier("food.scanBack")
        } else if review.confirmedZeroPackage {
            VStack(spacing: 6) {
                Text("0 g kulhydrat").font(.title2.bold())
                Button("Luk", action: cancel).buttonStyle(.bordered).frame(minHeight: 44)
            }
        } else if let meal = review.reviewedMeal(forCalculator: true) {
            let total = review.displayTotal(meal)
            VStack(spacing: 4) {
                if let source = review.sourceSummary {
                    Text(verbatim: source).font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                totalButton(meal, total: total)
                if showsBolusAction { openBolus(meal, total: total) }
                let action = Button {
                    editing = false
                    if let editingFavorite {
                        do {
                            try review.saveRecipe(named: editedName, replacing: editingFavorite,
                                                  kind: editedKind, split: editedSplit, in: store)
                            cancel()
                        } catch { saveFailed = true }
                        return
                    }
                    if let logFoodOnly, !addingFromCamera {
                        guard !logging else { return }
                        logging = true
                        if !logFoodOnly(meal, review.original) {
                            logging = false
                            logFailed = true
                        }
                    } else {
                        select(meal, review.original)
                    }
                } label: {
                    Text(actionTitle).font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .disabled(editingFavorite != nil && MealPlanMetadata.displayName(editedName) == nil)
                .accessibilityLabel(actionTitle + ", " + total.lowercased() + " kulhydrat")
                .accessibilityHint(actionHint)
                .accessibilityIdentifier("food.reviewAction")
                if showsBolusAction {
                    action.buttonStyle(.borderless).frame(minHeight: 44)
                } else {
                    action.buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
                }
            }
        } else if review.lines.isEmpty, !alreadyIncluded.isEmpty {
            Button("Tilbage til måltidet", action: cancel)
                .buttonStyle(.bordered).frame(maxWidth: .infinity, minHeight: 44)
        } else if let missing = review.pendingPhotoInput, missing.aiProposal != nil, manualLineID != missing.id {
            Button {
                withAnimation { reader.scrollTo(missing.id, anchor: .center) }
            } label: {
                Label("Tjek AI-skøn for " + missing.name, systemImage: "eye")
                    .frame(minHeight: 44)
            }
        } else if let missing = review.pendingPhotoInput {
            let choices = showsPhotoChoices(missing) ? options(for: missing) : []
            let bread = showsPhotoChoices(missing) && !review.breadOptions(for: missing).isEmpty
            if !bread, choices.count == 1, let choice = choices.first {
                Button { selectFood(choice, for: missing.id) } label: {
                    Text("Brug " + choice.name).font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
            } else if bread || !choices.isEmpty {
                Button {
                    editing = false
                    withAnimation { reader.scrollTo(missing.id, anchor: .center) }
                } label: {
                    let remaining = review.lines.filter { $0.part == nil }.count
                    HStack {
                        if review.lines.count > 1 {
                            Text("\(remaining) af \(review.lines.count) mangler").foregroundStyle(Color(uiColor: .secondaryLabel))
                            Spacer(minLength: 4)
                        }
                        Label(bread ? "Vælg antal skiver" : "Vælg " + missing.name.lowercased(),
                              systemImage: "list.bullet")
                    }
                    .frame(minHeight: 44).font(.subheadline)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Gå til valgene i måltidet")
            } else {
                Button {
                    if missing.needsFoodChoice {
                        openFood(missing)
                    } else {
                        requestedPortion = missing.id
                        reader.scrollTo(missing.id, anchor: .center)
                    }
                } label: {
                    VStack(spacing: 2) {
                        Label(missing.citrusChoices.isEmpty ? missing.photoInputTitle : "Skriv præcis vægt",
                              systemImage: missing.needsFoodChoice ? "magnifyingglass" : "pencil")
                            .font(.headline)
                        if review.lines.count > 1, !missing.name.isEmpty, missing.name != "Vælg madvare" {
                            Text(missing.name).font(.subheadline)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
            }
        } else {
            Text(review.nextStep)
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    @ViewBuilder private var addIngredientButton: some View {
        if review.canAddIngredient {
            HStack(spacing: 12) {
                Button { openFood(FoodLine()) } label: {
                    Label("Tilføj vare", systemImage: "plus.circle.fill")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("food.addIngredient")
                if offersSpeechCorrection, !typeSize.isAccessibilitySize {
                    speechCorrection
                }
                if !addingFromCamera, editingFavorite == nil {
                    Button {
                        editing = false
                        ingredientCamera = true
                    } label: {
                        Image(systemName: "camera").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Tilføj fra kamera")
                    .accessibilityIdentifier("food.addPhoto")
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private var screenTitle: String {
        if editingFavorite != nil { return "Rediger favorit" }
        if addingFromCamera { return "Tilføj fra kamera" }
        if logFoodOnly != nil { return "Måltid" }
        if library { return review.original == nil ? "Nyt måltid" : "Ret dagens portion" }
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
        }
    }

    private var offersSpeechCorrection: Bool {
        !review.isPackage && review.lines.contains {
            $0.unit == .g && $0.savedBasis && FoodReference.lookup($0.name) != nil
        }
    }

    private var speechCorrection: some View {
        Button {
            editing = false
            correctionText = ""
            dictating = true
        } label: {
            if typeSize.isAccessibilitySize || !review.canAddIngredient {
                Label("Ret med stemmen", systemImage: "mic")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            } else {
                Image(systemName: "mic")
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("Ret med stemmen")
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("food.dictate")
        .alert("Ret med stemmen", isPresented: $dictating) {
            TextField("Ret mængden", text: $correctionText)
            Button("Ret") { correctionFailed = !review.correctFood(correctionText) }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Tryk på mikrofonen på tastaturet, og sig fx “Kun én skive” eller “80 gram banan”. Du kan også skrive det.")
        }
        .alert("Ingen ændring", isPresented: $correctionFailed) {
            Button("OK") {}
        } message: {
            Text("Jeg kunne ikke finde ét sikkert match. Tryk på varen for at rette mængden.")
        }
    }

    private var ingredientRows: some View {
        Section {
            ForEach($review.lines) { $line in
                if review.isPackage {
                    partFields($line, expanded: false)
                    if let previous = review.previousPackagePortion, line.quantity.isEmpty,
                       line.declaration == previous.basis {
                        Button("Brug seneste portion · " + PenDoseDisplayFormatter.profileInput(previous.quantity) +
                               " " + previous.basis.unit.rawValue) { review.choosePreviousPackagePortion() }
                    }
                } else if line.savedBasis && !expandedIngredients.contains(line.id) {
                    compactIngredient($line)
                } else if showsPhotoChoices(line) {
                    if let proposal = line.aiProposal {
                        nutritionOffer($line, proposal: proposal)
                    }
                    photoChoices(line).id(line.id)
                } else {
                    foodHeading(line).id(line.id)
                    if !line.savedBasis && manualLineID != line.id { choices(for: line) }
                    partFields($line, expanded: library || manualLineID == line.id || expandedIngredients.contains(line.id))
                    if line.savedBasis && expandedIngredients.contains(line.id) {
                        Button("Skjul detaljer") {
                            editing = false
                            expandedIngredients.remove(line.id)
                        }
                    }
                }
                if !review.isPackage, let product = line.matchingProduct(in: dishes) {
                    Button {
                        review.choosePhotoProduct(lineID: line.id, in: dishes)
                    } label: {
                        Label("Brug varen fra Min mad · " + product.name, systemImage: "barcode")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                }
            }
            if !review.isPackage || (editingFavorite == nil && (showExtras || retake == nil || library)) {
                addIngredientButton
            }
            if offersSpeechCorrection, typeSize.isAccessibilitySize || !review.canAddIngredient {
                speechCorrection
            }
        } header: {
            if review.isPackage { Text(review.lines.first?.unit == .ml ? "Hvor meget drikker du?" : "Hvor meget spiser du?") }
            else if preview == nil { Text("Ingredienser") }
        }
    }

    private func nutritionOffer(_ line: Binding<FoodLine>, proposal: FoodBasis) -> some View {
        let amount = line.wrappedValue.proposedFoodGrams
        let grams = amount.flatMap { proposal.grams(for: $0) }
        return VStack(alignment: .leading, spacing: 6) {
            Label("AI-skøn · " + line.wrappedValue.name, systemImage: "sparkles").font(.headline)
            Text("Tjek skønnet · " + proposal.descriptionText).font(.subheadline)
            if let amount, let grams {
                Text(PenDoseDisplayFormatter.profileInput(amount) + " g mad giver ca. " +
                     PenDoseDisplayFormatter.carbs((grams * 100).rounded() / 100) + " g kulhydrat")
                    .font(.subheadline.weight(.semibold))
            }
            Button("Brug dette skøn") { line.wrappedValue.acceptAIProposal() }
                .buttonStyle(.bordered).accessibilityIdentifier("food.acceptNutritionEstimate")
        }.padding(.vertical, 4)
    }

    private func compactIngredient(_ line: Binding<FoodLine>) -> some View {
        let id = line.wrappedValue.id
        return MealIngredientRow(line: line, requestedPortion: $requestedPortion,
            replace: { openFood(line.wrappedValue) }, edit: { expandedIngredients.insert(id) },
            remove: review.lines.count > 1 ? { review.removeIngredient(id) } : nil)
            .id(id)
    }

    private func showsPhotoChoices(_ line: FoodLine) -> Bool {
        review.fromPhoto && line.needsFoodChoice && manualLineID != line.id &&
            !expandedIngredients.contains(line.id)
    }

    private func photoChoices(_ line: FoodLine) -> some View {
        PhotoIngredientChoices(line: line, references: options(for: line), breads: review.breadOptions(for: line),
            select: { ref in selectFood(ref, for: line.id) },
            chooseBread: { bread, slices in review.chooseBread(lineID: line.id, reference: bread, slices: slices) },
            search: { openFood(line) },
            manual: { manualLineID = line.id },
            remove: review.lines.count > 1 ? { review.removeIngredient(line.id) } : nil)
    }

    private func partFields(_ line: Binding<FoodLine>, expanded: Bool) -> some View {
        FoodPartFields(line: line, isPackage: review.isPackage,
                       packageText: $review.packageText, packageUnit: $review.packageUnit,
                       startEditing: expanded, requestedPortion: $requestedPortion)
    }

    private func saveMeal(named name: String) {
        do {
            try review.saveRecipe(named: name, in: store)
            editHistory = FoodReview.EditHistory(review)
            if let meal = review.original {
                if meal.food?.parts.count == 1 { savedProducts.append(meal) }
                savedMessage = meal.name + " er gemt i Min mad"
            }
        } catch { saveFailed = true }
    }

    private var favoriteButton: some View {
        let existing = review.favoriteToPin
        let pinned = existing?.pinned == true
        let label = pinned ? "Fjern fra favoritter" : (review.original != nil && existing == nil
            ? "Gem som ny favorit" : "Gem som favorit")
        return Button {
            editing = false
            guard let meal = review.reviewedMeal() else { return }
            if existing != nil {
                do {
                    try review.toggleFavorite(in: store)
                    editHistory = FoodReview.EditHistory(review)
                    savedMessage = pinned ? "Fjernet fra favoritter. Findes stadig i Min mad." : "Gemt i favoritter"
                } catch { saveFailed = true }
                return
            }
            if review.original == nil, !meal.name.hasPrefix("Vare · "),
               !(dishes + savedProducts).contains(where: { $0.name.localizedCaseInsensitiveCompare(meal.name) == .orderedSame }) {
                saveMeal(named: meal.name)
                return
            }
            copyName = meal.name.hasPrefix("Vare · ") ? "" : String(meal.name.prefix(83)) + " (kopi)"
            namingCopy = true
        } label: {
            Image(systemName: pinned ? "star.fill" : "star")
                .font(.title3).foregroundStyle(pinned ? Color.orange : Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityHint("Ændrer kun Min mad. Dagens måltid logges ikke.")
        .accessibilityIdentifier("food.saveToLibrary")
        .disabled(review.reviewedMeal() == nil)
        .alert("Gem i Min mad", isPresented: $namingCopy) {
            TextField("Navn", text: $copyName)
            Button("Annuller", role: .cancel) {}
            Button("Gem") { saveMeal(named: copyName) }
                .disabled(MealPlanMetadata.displayName(copyName) == nil)
        }
    }

    @ViewBuilder private var ingredientSaveMenu: some View {
        if review.lines.count > 1 {
            let known = dishes + savedProducts
            let eligible = review.lines.filter { review.separateProduct($0.id, excluding: known) != nil }
            if !eligible.isEmpty {
                Menu {
                    ForEach(eligible) { line in
                        Button(line.name + " · " + line.quantity + " " + line.unit.rawValue) {
                            do {
                                let product = try review.saveSeparateProduct(line.id, in: store)
                                savedProducts.append(product)
                            } catch { saveFailed = true }
                        }
                    }
                } label: {
                    Label("Gem en ingrediens som vare", systemImage: "basket")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("food.saveIngredient")
            }
            if let last = savedProducts.last, review.lines.contains(where: { $0.name == last.name }) {
                Label(last.name + " er gemt under Varer", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var ingredientActions: some View {
        Section {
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
                if let savedMessage {
                    Label(savedMessage, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                }
                if !addingFromCamera { ingredientSaveMenu }
                if preview != nil && !review.isPackage && !addingFromCamera {
                    if retake != nil { savedDishes }
                }
            }
        } footer: {
            if review.lines.contains(where: { $0.usesReference }) {
                FoodReferenceCredit()
            }
        }
        .listRowBackground(preview == nil ? Color(.secondarySystemGroupedBackground) : Color.clear)
    }

    private func choiceText(_ basis: FoodBasis, package: Double?) -> String {
        guard let package else { return basis.descriptionText }
        return basis.descriptionText + " · " + PenDoseDisplayFormatter.profileInput(package) + " " + basis.unit.rawValue
    }

    @ViewBuilder private var declarationChoices: some View {
        if review.needsConfirmationOfCode {
            if let prior = review.replacedCode {
                Text("Anden stregkode end før (\(prior)). Kontrollér varianten.").foregroundStyle(.orange)
            }
            Button("Bekræft den viste stregkode og etiket") { review.needsConfirmationOfCode = false }
        } else if review.unresolved {
            Text("Der er forskellige eller uklare oplysninger. Vælg den rigtige deklaration.")
                .foregroundStyle(.orange)
            if let current = review.label.basis {
                let title = review.label.product?.sourceURL == nil ? "Brug etiket" : "Brug vareopslag"
                Button(title + " · " + choiceText(current, package: review.label.packageAmount)) { review.useLabel() }
            }
            if let food = review.original?.food, let old = food.parts.first?.basis {
                Button("Brug gemt · " + choiceText(old, package: food.packageAmount)) { review.useSavedDeclaration() }
                    .accessibilityIdentifier("food.useSavedDeclaration")
            }
            if let recent = review.previousDeclaration {
                Button("Brug seneste · " + choiceText(recent, package: review.original?.lastScan?.packageAmount)) {
                    review.usePreviousDeclaration()
                }
            }
        } else if review.label.productConflict && !review.usedSavedDeclaration {
            Text("Aflæsningerne er forskellige. Tjek etiketten, eller scan den igen.").foregroundStyle(.orange)
        } else if review.label.ambiguous && !review.usedSavedDeclaration {
            Text("Tjek kulhydrat og enhed på etiketten.").foregroundStyle(.orange)
        }
        if let proposal = review.label.panelToConfirm, !review.needsConfirmationOfCode,
           review.unresolved || (review.original == nil && review.lines.first?.declaration == nil) {
            Button("Brug OpenAIs aflæsning · " + proposal.descriptionText) { review.confirmPanel() }
        }
    }

    @ViewBuilder private var productDetails: some View {
        if let code = review.label.barcode {
            Text("Stregkode · " + code).font(.subheadline.monospacedDigit()).textSelection(.enabled)
        }
        if let evidence = review.label.evidence { Text(evidence).font(.callout) }
    }

    private var productHeader: some View {
        Section {
            if let original = review.original, review.needsConfirmationOfCode || review.unresolved {
                Label(original.name, systemImage: "barcode").font(.headline)
            } else if !library {
                TextField("Navn på varen", text: $review.title, axis: .vertical)
                    .font(.title3.bold()).lineLimit(1...4).frame(minHeight: 44)
            }
            if let assistant { assistant(assistantDraft).buttonStyle(.borderless) }
            if review.needsConfirmationOfCode || review.unresolved {
                productDetails
            }
            if let reason = review.label.frontConflict ?? review.label.product?.lookupReason,
               !review.usedSavedDeclaration, !manualDeclaration {
                Text(reason == .unclear && review.label.barcode != nil
                     ? "Stregkoden eller oplysningerne passer ikke til forslaget. Tjek etiketten."
                     : reason.explanation).foregroundStyle(.orange)
            }
            declarationChoices
            if !review.usedSavedDeclaration, let product = review.label.product,
               !review.label.ambiguous, review.label.basis == product.basis,
               review.unresolved || review.lines.first?.declaration == product.basis,
               let url = product.sourceURL, let host = url.host, product.basis != nil {
                Link(destination: url) {
                    Label("Tjek variant og næringsindhold hos " + host, systemImage: "arrow.up.right.square")
                }.font(.subheadline)
            }
            if awaitingLabel {
                Text("Vend pakken, og få både kulhydrat og pr. 100 g eller 100 ml med på billedet.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Indtast selv") { manualDeclaration = true }
            } else if let retake, !review.needsConfirmationOfCode,
                      review.unresolved || manualDeclaration || showExtras {
                Button {
                    preserveFront?(review)
                    retake(.init(name: review.title, code: review.label.barcode, pack: review.label.suggestedPack))
                } label: { Label("Scan bagsiden", systemImage: "text.viewfinder") }
            }
            if !review.needsConfirmationOfCode && !review.unresolved {
                if showExtras { productDetails }
                if !addingFromCamera, editingFavorite == nil, library || retake == nil {
                    HStack { Text("Favorit"); Spacer(); favoriteButton }
                }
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
            (!line.isEstimatedPortion && line.aiNutrition != true ? PenDoseDisplayFormatter.carbs(($0 * 100).rounded() / 100) + " g" : Self.estimatedCarbsText($0)) + " kulhydrat"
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
        let matches = line.visualChoices + whole + exact + FoodReference.ingredientChoices(line.name)
        let fallback = matches.isEmpty && !line.photoSearchTerm.isEmpty
            ? FoodLibrary.references(line.photoSearchTerm) : []
        return FoodReview.rankedChoices(matches + fallback, label: line.photoLabel, dishes: dishes)
    }

    private func selectFood(_ ref: FoodReference, for id: UUID) {
        editing = false
        if manualLineID == id { manualLineID = nil }
        expandedIngredients.remove(id)
        review.selectFood(ref, lineID: id, meals: dishes)
        if selectingFood == nil,
           let line = review.lines.first(where: { $0.id == id }) ?? (review.lines.count == 1 ? review.lines.first : nil),
           line.savedBasis, line.part == nil, !line.hasPortionShortcut {
            requestedPortion = line.id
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
        Button("Søg efter en anden vare") { openFood(line) }
            .buttonStyle(.borderless)
            .accessibilityLabel("Vælg en anden madvare")
    }

    private func useSavedDish(_ dish: PenFavoriteMeal) {
        if let swap = FoodReview.PhotoSwap(photo: review, dish: dish) {
            assistantDraft.wrappedValue = swap.saved
            photoSwap = swap
        } else {
            replacement = dish
        }
    }

    @ViewBuilder private var photoDishShortcuts: some View {
        if let photo = photoSwap?.undo(from: review) {
            Button { assistantDraft.wrappedValue = photo } label: {
                Label("Fortryd · tilbage til madfoto", systemImage: "arrow.uturn.backward")
            }
        } else if review.untouchedPhoto {
            let suggested = dishes.filter { dish in
                dish.food?.barcode == nil && (review.suggestions.contains(dish.id) ||
                    (dish.id == review.original?.id && review.pendingPhotoInput != nil))
            }
            if !suggested.isEmpty {
                Section("Fra Min mad") {
                    ForEach(suggested.prefix(2)) { dish in
                        Button { useSavedDish(dish) } label: {
                            Label("Brug " + dish.name + " · " + dish.gramsInput + " g kulhydrat", systemImage: "star")
                                .frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var savedDishes: some View {
        let saved = dishes.filter { $0.food?.barcode == nil }
        if !saved.isEmpty {
            Menu {
                ForEach(saved) { dish in
                    Button(dish.name + " · " + dish.gramsInput + " g kulhydrat") { useSavedDish(dish) }
                }
            } label: { Label("Erstat med en gemt ret", systemImage: "arrow.triangle.2.circlepath") }
        }
    }
}

/// Resolve the photographed item in place. Only searching for a different
/// product needs a sheet. A choice applies to exactly one line.
private struct PhotoIngredientChoices: View {
    let line: FoodLine
    let references: [FoodReference]
    let breads: [FoodReference]
    let select: (FoodReference) -> Void
    let chooseBread: (FoodReference, Int) -> Void
    let search: () -> Void
    let manual: () -> Void
    let remove: (() -> Void)?
    @State private var selectedBreadID: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let data = line.thumbnail, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name == "Vælg madvare" || line.name.isEmpty ? "Hvad er det?" :
                         line.name.prefix(1).uppercased() + line.name.dropFirst())
                        .font(.headline)
                    if let source = line.portionSource, line.unit == .g, !line.quantity.isEmpty {
                        Text(source.rawValue + " · ca. " + line.quantity + " g i alt")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Button(action: search) { Label("Søg efter en anden vare", systemImage: "magnifyingglass") }
                    Button(action: manual) { Label("Indtast selv", systemImage: "pencil") }
                    if let remove {
                        Button(role: .destructive, action: remove) { Label("Fjern ingrediens", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Ret " + line.name)
            }
            if let bread = breads.first(where: { $0.foodID == selectedBreadID }) ?? breads.first {
                breadChoices(bread)
            } else if references.isEmpty {
                Text("Mangler næringsindhold. Søg efter en ingrediens, eller indtast selv.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(action: search) { Label("Find ingrediens", systemImage: "magnifyingglass").frame(minHeight: 44) }
                Button("Indtast selv", action: manual).frame(minHeight: 44)
            } else {
                ForEach(references.prefix(3), id: \.foodID) { ref in
                    Button { select(ref) } label: {
                        HStack(spacing: 8) {
                            Text(FoodPieceGuide.guide(for: ref.foodID)?.title ?? ref.name)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if let amount = FoodLine.number(line.quantity), line.unit == .g,
                               line.acceptsPhotoWeight(for: ref), !line.weightConflict, !line.isPartialFruit {
                                Text(FoodReviewView.estimatedCarbsText(amount * ref.carbsPer100g / 100) + " kulhydrat")
                                    .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)).multilineTextAlignment(.trailing)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityIdentifier("food.photoChoice.\(ref.foodID)")
                }
                if references.count > 3 { Button("Flere varianter", action: search).frame(minHeight: 44) }
            }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private func breadChoices(_ bread: FoodReference) -> some View {
        Text("Vælg brødet her. Husk at tjekke pålægget.")
            .font(.subheadline).foregroundStyle(.secondary)
        Menu {
            ForEach(breads, id: \.foodID) { ref in
                Button(ref.name) { selectedBreadID = ref.foodID }
            }
        } label: {
            HStack { Text(bread.name); Image(systemName: "chevron.down").font(.caption.bold()) }
                .frame(minHeight: 44)
        }.accessibilityLabel("Skift brød, " + bread.name)
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(1...2, id: \.self) { count in
                if let serving = bread.breadComparison(count) {
                    Button { chooseBread(bread, count) } label: {
                        VStack(spacing: 3) {
                            Text(serving.label).font(.subheadline.weight(.semibold))
                            Text("Ca. " + PenDoseDisplayFormatter.carbs(serving.grams) + " g brød")
                                .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityIdentifier("food.breadSlices.\(count)")
                }
            }
        }
    }
}

struct FoodSearchField: View {
    @Binding var query: String
    let placeholder: String
    @FocusState private var searching: Bool

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query).focused($searching).autocorrectionDisabled().submitLabel(.search)
            if !query.isEmpty {
                Button { query = ""; searching = true } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 32, minHeight: 44) }
                    .buttonStyle(.borderless).accessibilityLabel("Ryd søgning")
            }
        }
        .frame(minHeight: 44)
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
    var companions: [FoodReference] = []
    var products: [PenFavoriteMeal] = []
    var addProduct: ((PenFavoriteMeal) -> Void)? = nil
    let addManually: ((String) -> Void)?
    let select: (FoodReference) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editedQuery: String?

    // Keep a deliberate clear distinct from the very first presentation.
    private var query: String { editedQuery ?? line.photoSearchTerm }

    var body: some View {
        NavigationStack {
            List {
                // Present choices first. Never start the keyboard during the sheet transition.
                FoodSearchField(query: Binding(get: { query }, set: { editedQuery = $0 }),
                                placeholder: "Søg efter en vare")
                    .accessibilityIdentifier("food.ingredientSearch")
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = line.searchResults(term, suggestions: suggestions, companions: companions)
                let matches = FoodLibrary.products(products, matching: term)
                if let addManually, results.isEmpty && matches.isEmpty {
                    Button { addManually(term) } label: {
                        Label(term.isEmpty ? "Indtast selv" : "Opret »" + term + "«", systemImage: "square.and.pencil")
                            .frame(minHeight: 44)
                    }
                }
                if term.isEmpty && !companions.isEmpty {
                    Section("Tidligere valgt sammen") {
                        ForEach(companions, id: \.foodID) { ref in
                            Button { select(ref) } label: { FoodChoiceLabel(reference: ref) }
                        }
                    }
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
                } else if !term.isEmpty && matches.isEmpty && addManually == nil {
                    Text("Ingen præcis vare. Prøv en ingrediens eller et kortere navn.")
                        .foregroundStyle(.secondary)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(addManually != nil ? "Tilføj ingrediens" : "Vælg madvare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                if let addManually {
                    ToolbarItem(placement: .primaryAction) {
                        Button { addManually(query.trimmingCharacters(in: .whitespacesAndNewlines)) } label: {
                            Label("Indtast selv", systemImage: "square.and.pencil")
                        }
                    }
                }
            }
        }
    }
}

struct FoodChoiceLabel: View {
    let reference: FoodReference

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(FoodPieceGuide.guide(for: reference.foodID)?.title ?? reference.name)
            if let guide = FoodPieceGuide.guide(for: reference.foodID) {
                let sizes = guide.weights.map(String.init).joined(separator: " / ")
                Text((guide.generalCookie ? "Småkage" : "1 stk.") + " · ca. " + sizes + " g")
                    .font(.subheadline.weight(.medium))
            }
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
    var hasEstimate: Bool { useCorrection != true && lines.contains(where: \.isEstimatedPortion) }

    // Keep the actual displayed total identical to the hand-off, including sub-gram portions.
    func displayTotal(_ meal: PenFavoriteMeal) -> String {
        let approximate = hasEstimate || lines.contains { $0.aiNutrition == true }
        return (approximate ? "Ca. " : "") + meal.gramsInput + " g"
    }

    var confirmedZeroPackage: Bool {
        guard isPackage, !unresolved, !needsConfirmationOfCode, !label.ambiguous,
              !label.productConflict, let basis = label.basis, basis.carbs == 0,
              lines.count == 1, lines[0].declaration == basis else { return false }
        return basis.grams(for: basis.amount) == 0
    }

    var sourceSummary: String? {
        if lines.contains(where: { $0.aiNutrition == true }) {
            return "AI-skøn af kulhydrat · tjek før brug"
        }
        guard useCorrection != true else { return nil }
        if isPackage { return packageSource?.title }
        if lines.allSatisfy({ $0.matchesReference }) && !lines.isEmpty {
            if lines.count == 1, let source = lines.first?.portionSource {
                return "DTU Frida · " + source.rawValue
            }
            return hasEstimate ? "DTU Frida · anslået portion" : "DTU Frida"
        }
        if hasEstimate { return "Anslået portion" }
        return original == nil ? nil : "Fra Min mad"
    }

    var photoHeading: String? {
        guard fromPhoto, let first = lines.first, !first.name.isEmpty, first.name != "Vælg madvare" else { return nil }
        let name = first.servingName
        let heading = name.prefix(1).uppercased() + name.dropFirst()
        return lines.count == 1 || !FoodReference.baseChoices(for: name).isEmpty
            ? heading : heading + " + " + String(lines.count - 1)
    }

    var nextStep: String {
        if needsConfirmationOfCode { return "Bekræft stregkoden og etiketten" }
        if unresolved { return "Vælg deklaration for varen" }
        if isPackage {
            if !packageText.isEmpty && package == nil { return "Tjek pakkens størrelse og enhed" }
            if lines.first?.basisText == nil { return "Udfyld næringsindholdet fra etiketten" }
            if lines.first?.part == nil { return package == nil ? "Skriv din mængde" : "Vælg eller skriv din mængde" }
        }
        if !lines.isEmpty, lines.allSatisfy({ $0.part != nil }), portion == nil {
            return "Tjek den samlede mængde kulhydrat"
        }
        return missingInputTitle
    }

    // Only guide the next edit. Transfer still requires a fully reviewed meal.
    var pendingPhotoInput: FoodLine? {
        guard !isPackage, !unresolved, !needsConfirmationOfCode,
              let line = lines.first(where: { $0.part == nil }),
              line.needsFoodChoice || line.basisText != nil else { return nil }
        return line
    }
}

extension FoodLine {
    func searchResults(_ term: String, suggestions: [FoodReference], companions: [FoodReference]) -> [FoodReference] {
        if term.isEmpty { return suggestions.filter { !companions.contains($0) } }
        let matches = FoodLibrary.references(term)
        guard term == photoSearchTerm else { return matches }
        let ids = Set(suggestions.map(\.foodID))
        return suggestions + matches.filter { !ids.contains($0.foodID) }
    }

    var hasPortionShortcut: Bool {
        scaleGrams != nil || proposal != nil || history?.typical != nil || pieceGuide != nil ||
            !citrusChoices.isEmpty || !servingChoices.isEmpty
    }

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

/// Piece examples are a one-tap alternative to entering the total weight.
/// The stepper only edits a size selected by the user, never a photo total.
private struct FoodPieceChoices: View {
    @Binding var line: FoodLine
    let guide: FoodPieceGuide
    let selected: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        VStack(alignment: .leading, spacing: 8) {
            if guide.generalCookie || line.pieceSelection == nil {
                Text(guide.generalCookie ? "Som en almindelig småkage · DTU" : "Vægt pr. stk. · DTU")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            layout {
                ForEach(guide.weights, id: \.self) { grams in
                    let active = line.pieceSelection?.grams == grams
                    Button {
                        line.choosePieces(grams: grams, count: line.pieceSelection?.count ?? line.visibleCount ?? 1)
                        selected()
                    } label: {
                        VStack(spacing: 2) {
                            Text(guide.label(for: grams)).font(.subheadline.weight(.medium))
                            Text("ca. \(grams) g").font(.footnote.monospacedDigit())
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.accentColor.opacity(active ? 0.21 : 0.09), in: RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            if active { RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor) }
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("food.piece.\(grams)")
                }
            }
            if let piece = line.pieceSelection {
                Stepper(value: Binding(get: { line.pieceSelection?.count ?? 1 }, set: {
                    line.choosePieces(grams: piece.grams, count: $0)
                }), in: 1...99) {
                    Text("\(piece.count) stk. à ca. \(piece.grams) g")
                        .font(.subheadline.monospacedDigit())
                }
                .accessibilityIdentifier("food.pieceCount")
            }
        }
        .padding(.bottom, 6)
    }
}

private struct FoodWeightReview: View {
    @Binding var line: FoodLine
    let done: () -> Void

    var body: some View {
        if line.quantity.isEmpty {
            if let scale = line.scaleGrams {
                Button {
                    line.confirmScaleWeight()
                    done()
                } label: {
                    Label("Ja, \(scale) g er kun maden", systemImage: "scalemass")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                Text("Tjek vægtens display. Er skålen medregnet, så skriv madens vægt selv.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if line.weightConflict {
                Label("Vælg et skøn eller skriv samlet vægt.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.orange)
            }
            if let grams = line.alternateAIGrams {
                Button("Brug AI-skøn · ca. " + PenDoseDisplayFormatter.carbs(grams) + " g i alt") {
                    line.chooseAIWeight()
                    done()
                }
                .buttonStyle(.borderless)
            }
            if let proposal = line.proposal, proposal.source == .previous, line.scaleGrams == nil {
                Button("Brug seneste portion · " + PenDoseDisplayFormatter.carbs(proposal.fullGrams) + " g") {
                    line.chooseFraction(1)
                    done()
                }
                .buttonStyle(.borderless)
            }
            if let proposal = line.proposal,
               [.photo, .vision, .depth].contains(proposal.source),
               line.possibleExtra || line.pieceGuide != nil || line.weightConflict || line.isPartialFruit || line.scaleGrams != nil {
                Button {
                    line.chooseFraction(1)
                    done()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Brug " + proposal.source.rawValue + " · ca. " +
                             PenDoseDisplayFormatter.carbs(proposal.fullGrams) + " g i alt")
                        if let carbs = line.declaration?.grams(for: proposal.fullGrams) {
                            Text(FoodReviewView.estimatedCarbsText(carbs) + " kulhydrat")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
            }
        } else if line.canConfirmWeight {
            Button {
                line.confirmTypedWeight()
                done()
            } label: {
                Label("Jeg har vejet portionen", systemImage: "scalemass")
                    .font(.subheadline).frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
        }
        if let history = line.history {
            if let usual = history.typical, !line.confirmedWeight, line.scaleGrams == nil,
               line.quantity.isEmpty || line.portionSource != nil, FoodLine.number(line.quantity) != usual {
                Button("Brug din typiske portion · " + PenDoseDisplayFormatter.carbs(usual) + " g") {
                    line.useTypicalPortion()
                    done()
                }
                .buttonStyle(.borderless)
            }
            if let error = history.meanError {
                Text("Gennemsnitlig afvigelse fra vægten · " + PenDoseDisplayFormatter.carbs((error * 10).rounded() / 10) +
                     " g ved \(history.comparisons) sammenligninger")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MealIngredientRow: View {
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
        let stack = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(spacing: 10))
        stack {
            Menu {
                if let proposal = line.proposal {
                    Section(proposal.source.rawValue + " · ca. " + PenDoseDisplayFormatter.carbs(proposal.fullGrams) + " g") {
                        ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { fraction in
                            let grams = PenDoseDisplayFormatter.carbs(proposal.fullGrams * fraction)
                            let label = fraction == 1 ? "Hele" : (fraction == 0.5 ? "½" : (fraction == 0.25 ? "¼" : "¾"))
                            Button(label + " · ca. " + grams + " g") { line.chooseFraction(fraction) }
                        }
                    }
                }
                if let weight = line.comparison, !line.highlightsPortionComparison {
                    portionAlternative(weight)
                }
                if !line.countChoices.isEmpty {
                    Menu("Skift antal") {
                        ForEach(line.countChoices, id: \.0) { choice in
                            Button(choice.0 + " · ca. " + PenDoseDisplayFormatter.profileInput(choice.1) + " g i alt") {
                                line.chooseServing(choice.1)
                            }
                        }
                    }
                }
                ForEach(line.servingChoices, id: \.0) { choice in
                    let amount = PenDoseDisplayFormatter.profileInput(choice.1)
                    Button(choice.0 + (line.unit == .g ? " · ca. " + amount + " g" : "")) { line.chooseServing(choice.1) }
                }
                Button(action: replace) { Label("Skift vare", systemImage: "arrow.triangle.2.circlepath") }
                Button(action: edit) { Label("Næringsindhold", systemImage: "info.circle") }
                if let remove {
                    Button(role: .destructive, action: remove) { Label("Fjern ingrediens", systemImage: "trash") }
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if let data = line.thumbnail, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                        }
                        Text(line.name.isEmpty ? "Vare" : line.servingName).font(.headline).foregroundStyle(.primary)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Color.accentColor)
                    }
                    if line.confirmedWeight {
                        Label("Vejet", systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.secondary)
                    } else if let source = line.portionSource {
                        Text([line.servingLabel, source.rawValue].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let origin = line.savedSource, origin != .edited, line.part != nil {
                        Text("Gemt portion · \(origin.rawValue)").font(.footnote).foregroundStyle(.secondary)
                    } else if (line.proposal != nil || line.pieceGuide != nil) && line.part != nil {
                        Text("Indtastet vægt").font(.footnote).foregroundStyle(.secondary)
                    } else if line.quantity.isEmpty {
                        Text(line.servingLabel.map { $0 + " · angiv samlet vægt" } ?? (line.pieceGuide != nil ? "Vælg størrelse eller skriv gram" :
                             (line.unit == .portion ? "Angiv antal" : "Angiv mængde")))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if line.unit == .g && line.citrusChoices.isEmpty && FoodReference.lookup(line.name)?.usesPeeledCitrusWeight == true {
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
                    if line.isEstimatedPortion {
                        Text("ca.").font(.footnote).foregroundStyle(.secondary)
                    }
                    TextField("—", text: $line.quantity)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("food.ingredientAmount")
                        .focused($focused)
                        .accessibilityLabel("Mængde af " + line.name + " i " + quantityUnit)
                    Text(quantityUnit).foregroundStyle(.secondary)
                }
                .font(.body.weight(.medium).monospacedDigit()).padding(.horizontal, 10).frame(minHeight: 44)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if focused { RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor).allowsHitTesting(false) }
                }
                if let part = line.part, let carbs = part.basis.grams(for: part.quantity) {
                    let contribution = !line.isEstimatedPortion && line.aiNutrition != true
                        ? PenDoseDisplayFormatter.carbs((carbs * 100).rounded() / 100) + " g"
                        : FoodReviewView.estimatedCarbsText(carbs)
                    Text(contribution + " kulhydrat")
                        .font(.footnote.weight(.medium).monospacedDigit()).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: typeSize >= .xxLarge ? nil : (line.unit == .portion ? 144 : 120))
        }
        .padding(.vertical, 4)
        .task(id: requestedPortion) {
            if requestedPortion == line.id { focused = true; requestedPortion = nil }
        }
        if line.possibleExtra, line.quantity.isEmpty, let remove {
            HStack {
                Text("Er den også med?").font(.subheadline)
                Spacer()
                Button("Nej, fjern", action: remove)
                    .frame(minHeight: 44)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Fjern " + line.name)
            }
        }
        FoodWeightReview(line: $line) { focused = false }
        if line.quantity.isEmpty, !line.citrusChoices.isEmpty || !line.servingChoices.isEmpty {
            let citrus = !line.citrusChoices.isEmpty
            let options = citrus ? line.citrusChoices : line.servingChoices
            VStack(alignment: .leading, spacing: 8) {
                if citrus {
                    Text("Uden skræl · typiske størrelser fra DTU")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    ForEach(options, id: \.0) { choice in
                        Button {
                            line.chooseServing(choice.1)
                            focused = false
                        } label: {
                            VStack(spacing: 2) {
                                Text(choice.0).font(.subheadline.weight(.semibold))
                                if line.unit == .g {
                                    Text("Ca. " + PenDoseDisplayFormatter.carbs(choice.1) + " g")
                                        .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        if line.quantity.isEmpty, !line.isPartialFruit, line.scaleGrams == nil {
            if line.comparisonIsPrior, let weight = line.comparison, line.history?.typical == nil {
                portionAlternative(weight)
            }
        }
        if let guide = line.pieceGuide,
           (line.quantity.isEmpty && line.scaleGrams == nil) || line.pieceSelection != nil {
            FoodPieceChoices(line: $line, guide: guide) { focused = false }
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
    }

    private func portionAlternative(_ weight: Double) -> some View {
        let basis = line.comparisonIsPrior ? "gemt portion" :
            line.pieceLabel.map { "standard for " + $0 } ?? "standardportion"
        return Button("Brug " + PenDoseDisplayFormatter.carbs(weight) + " g · " + basis) {
            line.chooseComparedWeight()
            focused = false
        }
        .buttonStyle(.borderless).font(.subheadline)
        .frame(minHeight: 44, alignment: .leading)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    private func servingButton(_ title: String, amount: Double, carbs: Double) -> some View {
        let value = PenDoseDisplayFormatter.profileInput(amount)
        return Button {
            portionFocused = false
            line.quantity = value
        } label: {
            VStack(spacing: 4) {
                Text(title + " · " + value + " " + line.unit.rawValue).font(.subheadline.weight(.semibold))
                Text(PenDoseDisplayFormatter.carbs((carbs * 100).rounded() / 100) + " g kulhydrat")
                    .font(.footnote)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(FoodLine.number(line.quantity) == amount ? Color.accentColor : Color.secondary)
        .accessibilityAddTraits(FoodLine.number(line.quantity) == amount ? .isSelected : [])
    }

    var body: some View {
        if isPackage {
            if let size = FoodLine.number(packageText), packageUnit == line.unit,
               let basis = line.declaration, let full = basis.grams(for: size), let half = basis.grams(for: size / 2) {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    servingButton("Hel", amount: size, carbs: full)
                    servingButton("Halv", amount: size / 2, carbs: half)
                }
            }
            field(packageText.isEmpty || !line.quantity.isEmpty ? "Min portion" : "Anden mængde",
                  $line.quantity, line.unit.rawValue, portion: true)
            if line.savedBasis {
                DisclosureGroup(isExpanded: $expanded) {
                    declaration
                    field("Hele pakken", $packageText, line.unit.rawValue, placeholder: "Valgfrit")
                } label: {
                    Text(line.basisText.map { "Kulhydrat · " + $0 } ?? "Ret næringsindhold")
                        .font(.subheadline)
                }
            } else {
                declaration
                field("Hele pakken", $packageText, line.unit.rawValue, placeholder: "Valgfrit")
            }
        } else {
            // Ask for identity before showing a mass attributed to a disputed item.
            if line.savedBasis || (!line.quantity.isEmpty && line.visualChoices.isEmpty) || expanded {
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
                if !line.savedBasis { expanded = true }
            }
        }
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

        field("Kulhydrat", Binding(get: { line.carbs }, set: { line.editCarbohydrate($0) }), "g")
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
