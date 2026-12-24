import Foundation
import Security
import CryptoKit
import SwiftUI
import UIKit

/// A personal, narrowly scoped relay. An OpenAI secret is never accepted on the phone.
struct MealAssistantRelay: Codable, Equatable, Sendable {
    let host: String
    private let pass: String
    // Provisioning capability is scoped to the private mirror. No meal token goes to the Watch.
    var watchInvitation: String {
        WatchMirror.hex(HMAC<SHA256>.authenticationCode(for: Data("xdrip-watch-v1".utf8),
                                                        using: SymmetricKey(data: Data(pass.utf8))))
    }
    // Missing in older Keychain records. A manual connection never implies consent.
    private var autoPhotos: Bool?
    var recognizesAutomatically: Bool { autoPhotos == true }

    init?(host: String, pass: String) {
        let domain = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let token = pass.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, domain.utf8.count <= 253,
              parts.allSatisfy({ part in
                  (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
                  part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }), parts.last?.allSatisfy(\.isLetter) == true,
              token.utf8.count == 64, token.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        self.host = domain
        self.pass = token
    }

    init?(setupCode: String) {
        let code = setupCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = code.split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2, !code.contains(where: \.isWhitespace) else { return nil }
        self.init(host: String(parts[0]), pass: String(parts[1]))
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let host = try fields.decode(String.self, forKey: .host)
        let pass = try fields.decode(String.self, forKey: .pass)
        guard let relay = Self(host: host, pass: pass) else {
            throw DecodingError.dataCorruptedError(forKey: .host, in: fields, debugDescription: "Invalid relay")
        }
        self = relay
        autoPhotos = try fields.decodeIfPresent(Bool.self, forKey: .autoPhotos)
    }

    func usingAutomaticPhotos(_ value: Bool) -> Self {
        var copy = self
        copy.autoPhotos = value
        return copy
    }

    // The setup form may change the destination or credential after the user opts in.
    func applyingPhotoConsent(_ approved: Self?) -> Self {
        usingAutomaticPhotos(approved == usingAutomaticPhotos(true))
    }

    private static var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "xdrip") + ".meal-assistant",
         kSecAttrAccount as String: "private-relay"]
    }

    static func read() -> Self? {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        let attributes = [kSecValueData as String: data as Any,
                          kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as Any]
        let result = SecItemUpdate(Self.key as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            let item = Self.key.merging(attributes) { _, rhs in rhs }
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return result == errSecSuccess
    }

    static func remove() -> Bool {
        let status = SecItemDelete(key as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    enum Input {
        case photo(Data)
        case question(String)
    }

    func request(_ input: Input) throws -> URLRequest {
        guard let url = URL(string: "https://\(host)/v1/assist") else { throw URLError(.badURL) }
        var body: [String: String]
        switch input {
        case .photo(let data):
            guard data.starts(with: [255, 216, 255]), data.count <= 750_000 else { throw URLError(.cannotDecodeContentData) }
            body = ["image": data.base64EncodedString()]
        case .question(let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= 300 else { throw URLError(.badURL) }
            body = ["question": text]
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 25)
        req.httpMethod = "POST"
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if case .photo = input { req.setValue("1", forHTTPHeaderField: "X-Meal-Portions") }
        req.setValue("Bearer \(pass)", forHTTPHeaderField: "Authorization")
        return req
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func send(_ input: Input, automaticPhoto: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        if automaticPhoto {
            guard case .photo = input, recognizesAutomatically else { throw URLError(.userAuthenticationRequired) }
        }
        guard Self.read() == self else { throw URLError(.userAuthenticationRequired) }
        return try await perform(input, timeout: automaticPhoto ? 15 : 30)
    }

    // Verify the exact destination and credential before the first automatic photo.
    // The relay handles this fixed probe locally, without forwarding it to a model.
    func checkConnection() async throws {
        let data = try await perform(.question("ping"), timeout: 8)
        struct Probe: Decodable { let minutes: Int }
        guard try JSONDecoder().decode(Probe.self, from: data).minutes == 0 else {
            throw URLError(.badServerResponse)
        }
    }

    private func perform(_ input: Input, timeout: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request(input))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.mimeType == "application/json" else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 8192 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }

    struct Suggestion: Decodable {
        let name: String
        let partial: Bool
        let uncertain: Bool
        let visibleGrams: Int?
        let pieces: Int?
    }

    struct PhotoResult: Decodable {
        let foods: [Suggestion]
        let isolated: Bool
        let portionVersion: Int?
    }

    /// Only the negotiated schema may supply a visible total. Nutrients are always local.
    static func items(_ data: Data) throws -> [FoodPlateItem] {
        let result = try JSONDecoder().decode(PhotoResult.self, from: data)
        var items = try FoodPlateRecognition.validated(result.foods.map { ($0.name, nil) }, names: [])
        var seen = Set<Int>()
        for index in items.indices {
            let suggestion = result.foods[index]
            if let ref = FoodReference.lookup(items[index].name), !seen.insert(ref.foodID).inserted {
                throw FoodPlateRecognition.Failure.inconclusive
            }
            items[index].needsIdentityChoice = suggestion.uncertain
            if result.portionVersion == 1, !suggestion.uncertain {
                let count = suggestion.pieces.flatMap { !suggestion.partial && (1...99).contains($0) ? $0 : nil }
                let grams = suggestion.visibleGrams.flatMap { (1...1000).contains($0) ? $0 : nil }
                items[index].imagePortion = .init(grams: grams, count: count)
                items[index].count = count
            }
            items[index].applyPhotoPortion(grams: nil, partialFruit: suggestion.partial)
            items[index].isolatedOnFlatSurface = result.foods.count == 1 && result.isolated &&
                !suggestion.uncertain && !suggestion.partial && (items[index].count ?? 1) == 1
        }
        return items
    }

    static func horizon(_ data: Data) throws -> Int? {
        struct Intent: Decodable { let minutes: Int }
        let minutes = try JSONDecoder().decode(Intent.self, from: data).minutes
        return [30, 60, 120].contains(minutes) ? minutes : nil
    }
}

struct RelaySetup: View {
    @Binding var server: MealAssistantRelay?
    @State private var approved: MealAssistantRelay?
    @State private var changing = false
    @State private var manual = false
    @State private var address = ""
    @State private var pass = ""
    @State private var error = false
    @State private var checking: MealAssistantRelay?
    @State private var connectionFailed = false
    @Environment(\.dismiss) private var dismiss

    init(server: Binding<MealAssistantRelay?>) {
        _server = server
        _approved = State(initialValue: server.wrappedValue)
    }

    private var candidate: MealAssistantRelay? {
        if let server, !changing { return server }
        return manual ? MealAssistantRelay(host: address, pass: pass) : MealAssistantRelay(setupCode: pass)
    }

    private var configured: MealAssistantRelay? { candidate?.applyingPhotoConsent(approved) }

    var body: some View {
        NavigationStack {
            Form {
                connection
                Section {
                    Toggle("Genkend mad automatisk", isOn: Binding(
                        get: { configured?.recognizesAutomatically == true },
                        set: { approved = $0 ? candidate?.usingAutomaticPhotos(true) : nil }
                    ))
                    .disabled(candidate == nil)
                } footer: {
                    Text("Når du slår det til, sender Madfoto automatisk de måltidsbilleder, du tager eller vælger, via din server til OpenAI. Undgå private oplysninger i billedet. Kun billedet deles, uden metadata. Du tjekker selv kladden før logning.")
                }
                Section {
                    Link("OpenAIs behandling af data", destination: URL(string: "https://developers.openai.com/api/docs/guides/your-data")!)
                } footer: {
                    Text("Din server og OpenAI kan se det, du deler. API-forbrug kan koste penge. Uden automatisk genkendelse deler du kun fotos ved tryk på Send. Prognosespørgsmål sendes altid manuelt.")
                }
                if let server, !changing {
                    Section {
                        Button("Fjern \(server.host)", role: .destructive) {
                            if MealAssistantRelay.remove() { self.server = nil; dismiss() }
                            else { error = true }
                        }
                    }
                }
                if error { Text("Kunne ikke opdatere forbindelsen i nøgleringen.").foregroundStyle(.orange) }
                if connectionFailed {
                    Text("Ingen forbindelse. Kontrollér servernavn, kode og internet. Intet foto blev sendt.")
                        .foregroundStyle(.orange)
                }
            }
            .disabled(checking != nil)
            .navigationTitle("OpenAI-forbindelse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuller") { checking = nil; dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if checking != nil {
                        ProgressView().accessibilityLabel("Tjekker forbindelse")
                    } else {
                        Button("Gem") {
                            guard let configured else { return }
                            error = false
                            connectionFailed = false
                            if configured.recognizesAutomatically && configured != server {
                                checking = configured
                            } else {
                                save(configured)
                            }
                        }.disabled(configured == nil)
                    }
                }
            }
        }
        .task(id: checking) {
            guard let checking else { return }
            defer { if self.checking == checking { self.checking = nil } }
            do {
                try await checking.checkConnection()
                guard !Task.isCancelled, self.checking == checking else { return }
                save(checking)
            } catch {
                if !Task.isCancelled { connectionFailed = true }
            }
        }
    }

    private func save(_ value: MealAssistantRelay) {
        guard value.save() else { error = true; return }
        server = value
        dismiss()
    }

    private var connection: some View {
        Section {
            if let server, !changing {
                Label(server.host, systemImage: "lock.shield")
                Button("Skift forbindelse") {
                    changing = true
                    approved = nil
                }
            } else {
                if manual {
                    TextField("Serverens værtsnavn", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                SecureField(manual ? "Adgangskode til serveren" : "Indsæt opsætningskode", text: $pass)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let candidate {
                    Label(candidate.host, systemImage: "server.rack")
                } else if !pass.isEmpty {
                    Text("Kontrollér servernavnet og koden på 64 tegn.").foregroundStyle(.orange)
                }
                Button(manual ? "Brug opsætningskode" : "Indtast server og kode separat") {
                    pass = ""
                    approved = nil
                    manual.toggle()
                }
            }
        } footer: {
            if server == nil || changing {
                Text("Brug kun din egen server. OpenAI-nøglen skal blive på serveren.")
            }
        }
    }
}

/// Opens on explicit tap only, never on a new glucose measurement.
private struct RelayPanel<Content: View>: View {
    let title: String
    @ViewBuilder var content: (MealAssistantRelay?) -> Content
    @State private var setup = false
    @State private var server: MealAssistantRelay?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                content(server)
                Section {
                    Button { setup = true } label: {
                        Label(server == nil ? "Opsæt privat forbindelse" : "Administrer forbindelse", systemImage: "lock.shield")
                    }
                } footer: {
                    if let server {
                        Text("Kun ved tryk på Send deles indholdet ovenfor med OpenAI via \(server.host). API-forbrug kan koste penge.")
                    } else {
                        Text("Ingen forbindelse til OpenAI. Alt fungerer fortsat lokalt.")
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .onAppear { server = MealAssistantRelay.read() }
        .sheet(isPresented: $setup) { RelaySetup(server: $server) }
    }
}

struct MealPhotoAssistant: View {
    @Binding var draft: FoodReview
    let preview: UIImage
    let depth: FoodDepthMeasurement?
    let meals: [PenFavoriteMeal]
    @State private var show = false
    @State private var busy = false
    @State private var task: Task<Void, Never>?
    @State private var result: [FoodPlateItem] = []
    @State private var message = ""
    @State private var applied = false

    // Re-render pixels. Do not copy EXIF, location, depth or the original image attachment.
    static func jpeg(_ image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1.0, 1024 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.84) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    var body: some View {
        Button {
            message = ""
            result = []
            show = true
        } label: {
            Label(applied ? "Tjek igen med OpenAI" : "Få forslag fra OpenAI", systemImage: "sparkles")
                .frame(minHeight: 44)
        }
        .sheet(isPresented: $show, onDismiss: stop) {
            RelayPanel(title: "Madfoto med OpenAI") { server in
                Section {
                    Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 210)
                        .frame(maxWidth: .infinity).accessibilityLabel("Det valgte madfoto")
                    Text("Kun det viste foto uden metadata sendes. Din madliste, dybdemåling og sensorhistorik bliver på telefonen.")
                        .font(.subheadline)
                    if busy {
                        ProgressView("Finder madvarer…")
                    } else if let server, result.isEmpty {
                        Button("Send foto til OpenAI") { analyze(server) }
                    }
                    if !message.isEmpty { Text(message).font(.subheadline) }
                }
                if !result.isEmpty {
                    Section {
                        ForEach(result, id: \.name) { item in
                            Text(item.name)
                            if item.needsIdentityChoice { Text("Vælg den rigtige vare i kladden.").font(.caption) }
                        }
                    } header: { Text("Forslag til madvarer") }
                    Section {
                        Text("Dit nuværende udkast erstattes. Kontrollér navnene og vægten på hver vare. Der bliver ikke logget noget.")
                        Button("Erstat kladden med forslaget") {
                            guard !draft.isPackage, !draft.needsConfirmationOfCode, !draft.unresolved else { return }
                            draft = FoodReview(label: .init(scaleGrams: draft.label.scaleGrams), meals: meals, items: result,
                                               volumeML: depth?.moundML, wholeFruitML: depth?.wholeFruitML)
                            applied = true
                            show = false
                        }
                    }
                }
            }
        }
        .onDisappear(perform: stop)
    }

    private func stop() {
        task?.cancel()
        task = nil
        busy = false
    }

    private func analyze(_ server: MealAssistantRelay) {
        guard !busy, let data = Self.jpeg(preview) else { return }
        busy = true
        message = ""
        task = Task { @MainActor in
            do {
                let response = try await server.send(.photo(data))
                let items = try MealAssistantRelay.items(response)
                guard !Task.isCancelled, show else { return }
                result = items
                if items.isEmpty { message = "Ingen sikre forslag. Du kan fortsætte med din kladde." }
            } catch {
                guard !Task.isCancelled, show else { return }
                message = "Billedet kunne ikke analyseres. Din kladde er bevaret."
            }
            busy = false
        }
    }
}

struct ForecastQuestionView: View {
    let answer: (Int) -> String?
    @State private var show = false
    @State private var question = ""
    @State private var minutes: Int?
    @State private var busy = false
    @State private var message = ""
    @State private var task: Task<Void, Never>?

    var body: some View {
        Button {
            question = ""
            minutes = nil
            message = ""
            show = true
        } label: {
            Label("Spørg om prognosen", systemImage: "text.bubble").frame(minHeight: 44)
        }
        .sheet(isPresented: $show, onDismiss: stop) {
            RelayPanel(title: "Spørg om prognosen") { server in
                Section {
                    ForEach([30, 60, 120], id: \.self) { time in
                        if answer(time) != nil {
                            Button("Hvad viser kurven om \(time) min.?") {
                                minutes = time
                                message = ""
                            }.disabled(busy)
                        }
                    }
                    if let minutes {
                        if let value = answer(minutes) {
                            Text(value).font(.headline).monospacedDigit()
                            Text("Skøn fra kurven på din iPhone.").font(.footnote).foregroundStyle(.secondary)
                        } else { Text("Ingen aktuel prognose for det tidspunkt.") }
                    }
                } header: { Text("På din iPhone") }
                Section {
                    Text("Skriv fx »Hvad forventer kurven om en time?«. Kun din tekst sendes til OpenAI. Undlad personlige oplysninger og målinger.")
                        .font(.subheadline)
                    TextField("Dit spørgsmål", text: $question, axis: .vertical)
                        .lineLimit(1...4).disabled(busy)
                        .onChange(of: question) { _ in minutes = nil; message = "" }
                    if busy {
                        ProgressView("Finder tidspunkt…")
                    } else if let server {
                        Button("Send spørgsmål til OpenAI") { ask(server) }
                            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || question.utf8.count > 300)
                    }
                    if question.utf8.count > 300 { Text("Forkort spørgsmålet.").font(.footnote) }
                    if !message.isEmpty { Text(message).font(.footnote) }
                } header: { Text("Spørg med dine egne ord") }
            }
        }
        .onDisappear(perform: stop)
    }

    private func stop() {
        task?.cancel()
        task = nil
        busy = false
        question = ""
    }

    private func ask(_ server: MealAssistantRelay) {
        guard !busy else { return }
        busy = true
        minutes = nil
        message = ""
        let text = question
        task = Task { @MainActor in
            do {
                let data = try await server.send(.question(text))
                guard !Task.isCancelled, show else { return }
                minutes = try MealAssistantRelay.horizon(data)
                if minutes == nil { message = "Spørg om 30, 60 eller 120 minutter. Der gives ingen behandlingsråd." }
            } catch {
                guard !Task.isCancelled, show else { return }
                message = "Kunne ikke kontakte OpenAI. Brug et af de lokale spørgsmål."
            }
            busy = false
        }
    }
}
