import SwiftUI

/// Load the same local library as “Min mad” once, without presenting the picker.
struct DirectFoodScan: View {
    let cancel: () -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @State private var meals: [PenFavoriteMeal]?
    @State private var readFailed = false

    var body: some View {
        if let meals {
            FoodScanView(meals: meals, cancel: cancel, select: select)
        } else if readFailed {
            VStack(spacing: 16) {
                Text("Favoritmåltider kunne ikke læses.")
                Button("Luk", action: cancel)
            }
        } else {
            ProgressView().task {
                do { meals = try PenFavoriteMealStore(defaults: .standard).meals() }
                catch { readFailed = true }
            }
        }
    }
}

/// The only exit to the calculator is the reviewed draft. No photo is retained on disk.
struct FoodScanView: View {
    let meals: [PenFavoriteMeal]
    let cancel: () -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @State private var photo: Data?
    @State private var request = UUID()
    @State private var review: FoodReview?
    @State private var pendingCode: String?
    @State private var readingPlate = false

    private var dishes: [PenFavoriteMeal] { meals.filter { $0.food?.barcode == nil } }

    var body: some View {
        Group {
            if let review {
                FoodReviewView(review: review, dishes: dishes, cancel: cancel,
                               retake: { code in
                    pendingCode = code
                    photo = nil
                    self.review = nil
                    request = UUID()
                }, select: select)
            } else if let photo {
                let id = request
                VStack(spacing: 24) {
                    ProgressView(readingPlate ? "Genkender mad på iPhone…" : "Læser stregkode og etiket…")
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
                        label.basis == nil && pendingCode == nil && FoodPlateRecognition.available {
                        readingPlate = true
                        items = (try? await FoodPlateRecognition.recognize(photo, names: dishes.map(\.name))) ?? []
                    }
                    guard !Task.isCancelled, id == request else { return }
                    var draft = FoodReview(label: label, meals: meals, items: items)
                    if let pendingCode, let new = label.barcode, new != pendingCode {
                        draft.replacedCode = pendingCode
                    }
                    draft.needsConfirmationOfCode = attachCode || draft.replacedCode != nil
                    self.photo = nil
                    readingPlate = false
                    self.review = draft
                }
            } else {
                FoodCaptureView(onCapture: { photo = $0 }, onCancel: cancel)
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct FoodReviewView: View {
    @State var review: FoodReview
    let dishes: [PenFavoriteMeal]
    let cancel: () -> Void
    let retake: (String?) -> Void
    let select: (PenFavoriteMeal, PenFavoriteMeal?) -> Void
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                if review.isPackage { productHeader }
                else { plateHeader }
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
                                HStack {
                                    TextField("Madens navn", text: $line.name)
                                    if review.lines.count > 1 {
                                        Button(role: .destructive) {
                                            review.lines.removeAll { $0.id == line.id }
                                        } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                                        .buttonStyle(.borderless).accessibilityLabel("Fjern " + line.name)
                                    }
                                }
                            }
                            FoodPartFields(line: $line, isPackage: review.isPackage,
                                           packageText: $review.packageText, packageUnit: $review.packageUnit)
                        }
                    }
                    if !review.isPackage && review.lines.count < 24 {
                        Button { review.lines.append(FoodLine()) } label: {
                            Label("Tilføj mad", systemImage: "plus")
                        }
                    }
                    Section {
                        TextField(review.label.barcode == nil && review.lines.allSatisfy({ $0.name.isEmpty })
                                  ? "Giv måltidet et navn" : "Navn i Min mad (valgfrit)", text: $review.title)
                    } footer: {
                        Text("Portionen huskes efter Log ved mad nu. Madtype i beregneren · " +
                             (review.original?.kind == .slow ? "Langsom" : review.original?.kind == .fast ? "Hurtig" : "Normal"))
                    }
                }
            }
            .onChange(of: review.lines) { _ in review.useCorrection = nil }
            .scrollDismissesKeyboard(.interactively)
            .focused($editing)
            .navigationTitle(review.isPackage ? "Varen" : "Din tallerken")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk", action: cancel) }
                ToolbarItem(placement: .primaryAction) {
                    Button { retake(nil) } label: { Image(systemName: "camera") }
                        .accessibilityLabel("Nyt foto")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { editing = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                let meal = review.reviewedMeal()
                Button {
                    if let meal {
                        editing = false
                        select(meal, review.original)
                    }
                } label: {
                    Text(meal.map { "Brug " + $0.gramsInput + " g i beregneren" }
                         ?? review.missingInputTitle)
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(meal == nil).padding().background(.regularMaterial)
            }
        }
    }

    private var productHeader: some View {
        Section {
            if let original = review.original {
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
            if review.label.barcode != nil && review.label.basis == nil {
                Button("Fotografér næringsdeklarationen") { retake(review.label.barcode) }
            }
        }
    }

    private var plateHeader: some View {
        Section {
            if review.fromPhoto {
                Text("Forslag fra foto · Kontrollér indhold og antal. Brug kendte portioner eller vægt.")
            } else {
                Text("Vælg en gemt ret, eller indtast det, du har spist.")
            }
            ForEach(dishes.filter { review.suggestions.contains($0.id) }) { dish in
                Button("Hent " + dish.name + " · " + PenDoseDisplayFormatter.carbs(dish.food?.calculatedGrams ?? dish.grams) + " g") { review.restore(dish) }
            }
            if !dishes.isEmpty {
                Menu("Vælg en anden gemt ret") {
                    ForEach(dishes) { dish in
                        Button(dish.name + " · " + dish.gramsInput + " g") { review.restore(dish) }
                    }
                }
            }
        }
    }
}

private extension FoodBasis {
    var descriptionText: String {
        PenDoseDisplayFormatter.carbs(carbs) + " g pr. " + PenDoseDisplayFormatter.carbs(amount) + " " + unit.rawValue
    }
}

private struct FoodPartFields: View {
    @Binding var line: FoodLine
    let isPackage: Bool
    @Binding var packageText: String
    @Binding var packageUnit: FoodBasis.Unit?
    @State private var expanded = false
    private var startedWithBasis: Bool { line.savedBasis }

    var body: some View {
        if isPackage || expanded || !startedWithBasis {
            declaration
        } else {
            Button {
                expanded = true
            } label: {
                HStack {
                    Text(line.part?.basis.descriptionText ?? "Kontrollér kulhydrat")
                    Spacer()
                    Image(systemName: "pencil")
                }
                .font(.subheadline)
                .frame(minHeight: 38)
            }
            .buttonStyle(.borderless)
        }
        if isPackage {
            field("Hele pakken", $packageText, line.unit.rawValue, placeholder: "Valgfrit")
            if let size = FoodLine.number(packageText), size > 0, size <= 100_000, packageUnit == line.unit {
                HStack(spacing: 12) {
                    Button("Hel") { line.quantity = PenDoseDisplayFormatter.profileInput(size) }
                    Button("Halv") { line.quantity = PenDoseDisplayFormatter.profileInput(size / 2) }
                }.buttonStyle(.bordered).controlSize(.large)
            }
        }
        if !isPackage && line.unit == .portion {
            HStack {
                Text("Antal").foregroundStyle(.secondary)
                TextField("Antal", text: $line.quantity).keyboardType(.decimalPad)
                    .accessibilityLabel("Antal portioner")
                if let n = FoodLine.number(line.quantity), n.rounded() == n, (1...99).contains(n) {
                    Stepper("Antal", value: Binding(get: { Int(n) },
                        set: { line.quantity = String($0) }), in: 1...99).labelsHidden()
                }
            }
        } else {
            field("Min mængde", $line.quantity, line.unit.rawValue)
        }
        if let part = line.part, let grams = part.basis.grams(for: part.quantity) {
            Text("\(PenDoseDisplayFormatter.carbs(grams)) g kulhydrat")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
        } else {
            Text("Mangler oplysninger").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var declaration: some View {
        Picker("Enhed", selection: $line.unit) {
            ForEach(FoodBasis.Unit.allCases, id: \.self) { unit in
                Text(unit == .portion ? "Portion" : unit.rawValue).tag(unit)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: line.unit) { newUnit in
            line.carbs = ""
            line.quantity = ""
            line.per = newUnit == .portion ? "1" : "100"
            packageText = ""
            packageUnit = newUnit
        }

        field("Kulhydrat", $line.carbs, "g")
        field("Pr.", $line.per, line.unit.rawValue)
    }

    private func field(_ label: String, _ value: Binding<String>, _ unit: String,
                       placeholder: String = "Ukendt") -> some View {
        LabeledContent {
            HStack {
                TextField(placeholder, text: value).keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing).accessibilityLabel(label)
                Text(unit).foregroundStyle(.secondary)
            }
        } label: { Text(label) }
    }
}
