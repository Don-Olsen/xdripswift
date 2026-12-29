import Foundation
import ImageIO
import Security
import CryptoKit
import SwiftUI
import UIKit

struct MealPhotoEntry: Equatable, Sendable {
    let id: UUID
    let food: FoodPlateItem?
    let product: FoodPackageProduct?
}

/// The only context sent with a correction. No servings, history, photo or health data.
struct MealCorrectionItem: Equatable, Sendable {
    let id: UUID
    let name: String
    let unit: FoodBasis.Unit
}

struct MealPhotoChange: Equatable, Sendable {
    let id: UUID
    let action: String
    let value: Double?
    let unit: FoodBasis.Unit?
    let name: String?
}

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
    // Older versions explicitly kept barcodes and nutrition panels local.
    private var autoLabels: Bool?
    var recognizesAutomatically: Bool { autoPhotos == true }
    var includesLabels: Bool { recognizesAutomatically && autoLabels == true }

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
        autoLabels = try fields.decodeIfPresent(Bool.self, forKey: .autoLabels)
    }

    func usingAutomaticPhotos(_ value: Bool) -> Self {
        var copy = self
        copy.autoPhotos = value
        copy.autoLabels = value
        return copy
    }

    // The setup form may change the destination or credential after the user opts in.
    func applyingPhotoConsent(_ approved: Self?) -> Self {
        guard let approved, approved.host == host, approved.pass == pass, approved.recognizesAutomatically else {
            return usingAutomaticPhotos(false)
        }
        return approved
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
        case retryLookup(String)
        case productLookup(name: String, amount: Double?, unit: FoodBasis.Unit?, consent: Bool)
        case question(String)
        case correction(String, items: [MealCorrectionItem], consent: Bool)

        var requiresV2: Bool {
            switch self {
            case .correction, .productLookup: return true
            default: return false
            }
        }
    }

    private static func safeCorrectionText(_ text: String, name: Bool = false) -> Bool {
        guard !text.isEmpty, text.utf8.count <= 300, !FoodLabelReader.containsPrivateText([text]) else { return false }
        if name {
            guard FoodPackageProduct.validName(text), text.trimmingCharacters(in: .whitespaces) == text,
                  text.range(of: #"\d{4}"#, options: .regularExpression) == nil else { return false }
        } else if text.range(of: #"[^\p{L}0-9 ½¼¾.,!?'’()%+/-]"#, options: .regularExpression) != nil { return false }
        let sensitive = #"\d{5}|\.\p{L}|https?|www|insulin|bolus|dos[ei]|medicin|diabet|blodsukker|patient|glucose|glukose|mgdl|mmol|ignore|prompt|instructions?|search|system|message|password|token|address|email|telephone|cpr|[0-9]\s*(?:IE|IU|E|units?)\b"#
        return text.range(of: sensitive, options: [.regularExpression, .caseInsensitive]) == nil
    }

    private static func correctionBody(_ text: String, items: [MealCorrectionItem]) throws -> Data {
        struct Item: Encodable {
            let id: String
            let name: String
            let unit: FoodBasis.Unit
        }
        struct Body: Encodable {
            let correction: String
            let items: [Item]
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard safeCorrectionText(trimmed), (1...8).contains(items.count), Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ safeCorrectionText($0.name, name: true) })
        else { throw ConnectionError.invalidCorrection }
        let context = items.map { Item(id: $0.id.uuidString.lowercased(), name: $0.name, unit: $0.unit) }
        return try JSONEncoder().encode(Body(correction: trimmed, items: context))
    }

    func request(_ input: Input, reference: UUID? = nil, declarationOnly: Bool = false,
                 explicitLookup: Bool = false) throws -> URLRequest {
        guard let url = URL(string: "https://\(host)/v1/assist") else { throw URLError(.badURL) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let body: Data
        switch input {
        case .productLookup(let name, let amount, let unit, let consent):
            guard consent, includesLabels, !declarationOnly else { throw URLError(.userAuthenticationRequired) }
            struct Product: Encodable {
                let name: String
                let amount: Double?
                let unit: FoodBasis.Unit?
            }
            // Only a product identity. In particular no correction sentence,
            // prior record, serving, photograph, barcode or request identifier.
            let productName = FoodPackageProduct.cleanName(name)
            guard Self.safeCorrectionText(productName, name: true),
                  productName.split(separator: " ").count >= 2, unit != .portion,
                  amount.map({ unit != nil && (1...5000).contains($0) && $0.rounded() == $0 }) ?? true
            else { throw ConnectionError.invalidCorrection }
            body = try encoder.encode(["productLookup": Product(name: productName, amount: amount, unit: unit)])
        case .correction(let text, let items, let consent):
            guard consent, includesLabels, !declarationOnly else { throw URLError(.userAuthenticationRequired) }
            body = try Self.correctionBody(text, items: items)
        case .retryLookup(let token):
            guard includesLabels, !declarationOnly, token.utf8.count == 64,
                  token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw URLError(.badURL) }
            body = try encoder.encode(["lookupToken": token])
        case .photo(let data):
            guard data.starts(with: [255, 216, 255]), data.count <= 750_000 else { throw URLError(.cannotDecodeContentData) }
            body = try encoder.encode(["image": data.base64EncodedString()])
        case .question(let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= 300 else { throw URLError(.badURL) }
            body = try encoder.encode(["question": text])
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if case .photo = input {
            req.setValue("1", forHTTPHeaderField: "X-Meal-Portions")
            req.setValue("1", forHTTPHeaderField: "X-Meal-Estimates")
            if includesLabels || explicitLookup {
                req.setValue(declarationOnly ? "label" : "1", forHTTPHeaderField: "X-Meal-Products")
            }
            req.setValue((reference ?? UUID()).uuidString, forHTTPHeaderField: "X-Meal-Request-ID")
        } else if input.requiresV2 {
            req.setValue("1", forHTTPHeaderField: "X-Meal-Products")
        } else if case .retryLookup = input {
            req.setValue("1", forHTTPHeaderField: "X-Meal-Portions")
            req.setValue("1", forHTTPHeaderField: "X-Meal-Products")
        } else if case .question("ping") = input {
            req.setValue("1", forHTTPHeaderField: "X-Meal-Estimates")
            if includesLabels { req.setValue("1", forHTTPHeaderField: "X-Meal-Products") }
        }
        if req.value(forHTTPHeaderField: "X-Meal-Products") == "1" {
            req.setValue("1", forHTTPHeaderField: "X-Meal-Lookup")
            switch input {
            case .photo, .question("ping"), .correction, .productLookup, .retryLookup:
                req.setValue("2", forHTTPHeaderField: "X-Meal-Version")
            default: break
            }
        }
        req.setValue("Bearer \(pass)", forHTTPHeaderField: "Authorization")
        return req
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func send(_ input: Input, automaticPhoto: Bool = false, reference: UUID? = nil,
              declarationOnly: Bool = false, explicitLookup: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        if automaticPhoto {
            guard case .photo = input, recognizesAutomatically else { throw URLError(.userAuthenticationRequired) }
        }
        guard Self.read() == self else { throw URLError(.userAuthenticationRequired) }
        if input.requiresV2 {
            // Validate consent and privacy before even the local capability probe.
            _ = try request(input, declarationOnly: declarationOnly)
            let capabilities = try await checkConnection()
            guard capabilities.mealV2 else { throw ConnectionError.correctionsUnavailable }
            guard Self.read() == self else { throw URLError(.userAuthenticationRequired) }
        }
        let response = try await perform(input, timeout: 30, reference: reference, declarationOnly: declarationOnly,
                                         explicitLookup: !automaticPhoto && explicitLookup)
        // A pending photograph or one-shot retry may finish after consent
        // or destination changes. Discard its reply without sending again.
        try Task.checkCancellation()
        guard Self.read() == self else { throw URLError(.userAuthenticationRequired) }
        return response.data
    }

    // Verify the exact destination and credential before the first automatic photo.
    // The relay handles this fixed probe locally, without forwarding it to a model.
    enum ConnectionError: Error { case productsUnavailable, invalidCorrection, correctionsUnavailable }

    struct Capabilities: Equatable {
        let products: Bool
        let estimates: Bool
        let lookupDetails: Bool
        let mealV2: Bool
        var message: String {
            let estimate = estimates ? "Skøn bekræftet" : "Skøn ikke bekræftet af denne server"
            let lookup = lookupDetails ? "Vareopslag med mulighed for at prøve igen. " : "Almindeligt vareopslag. "
            let version = mealV2 ? "Hele måltider og rettelser understøttes (v2). " : "V2 er ikke bekræftet. "
            return (products ? lookup + version : "") + estimate + ". Intet foto sendt."
        }
    }

    /// Older servers don't advertise estimates. An absent header is unknown,
    /// never a reason to block a previously supported, consented request.
    static func validateProbe(_ data: Data, productsRequired: Bool,
                              products: String?, estimates: String?, lookup: String? = nil,
                              version: String? = nil) throws -> Capabilities {
        struct Probe: Decodable { let minutes: Int }
        guard try JSONDecoder().decode(Probe.self, from: data).minutes == 0 else {
            throw URLError(.badServerResponse)
        }
        if productsRequired && products != "1" { throw ConnectionError.productsUnavailable }
        let extended = products == "1" && lookup == "1"
        return Capabilities(products: products == "1", estimates: estimates == "1",
                            lookupDetails: extended, mealV2: extended && version == "2")
    }

    @discardableResult func checkConnection() async throws -> Capabilities {
        let (data, response) = try await perform(.question("ping"), timeout: 8)
        return try Self.validateProbe(data, productsRequired: includesLabels,
            products: response.value(forHTTPHeaderField: "X-Meal-Products"),
            estimates: response.value(forHTTPHeaderField: "X-Meal-Estimates"),
            lookup: response.value(forHTTPHeaderField: "X-Meal-Lookup"),
            version: response.value(forHTTPHeaderField: "X-Meal-Version"))
    }

    /// Old relays must never receive a correction as an unrelated forecast question.
    func correct(_ text: String, items: [MealCorrectionItem], consent: Bool) async throws -> MealPhotoChange {
        let data = try await send(.correction(text, items: items, consent: consent))
        try Task.checkCancellation()
        return try Self.change(data, items: items)
    }

    func lookup(name: String, amount: Double?, unit: FoodBasis.Unit?, consent: Bool) async throws -> FoodPackageProduct {
        let data = try await send(.productLookup(name: name, amount: amount, unit: unit, consent: consent))
        try Task.checkCancellation()
        return try Self.lookupResult(data, name: name, amount: amount, unit: unit)
    }

    static func lookupResult(_ data: Data, name: String, amount: Double?, unit: FoodBasis.Unit?) throws -> FoodPackageProduct {
        let result = try recognition(data)
        guard result.entries.count == 1, let product = result.product, product.panel == "absent",
              product.consumedAmount == nil, product.estimatedCarbsPer100 == nil,
              FoodPackageProduct.compatibleName(name, product.name),
              product.amount == nil || amount == nil || amount == product.amount,
              product.unit == nil || unit == nil || unit == product.unit
        else { throw ConnectionError.invalidCorrection }
        return product
    }

    #if DEBUG
    /// Require the isolated trial protocol on the ping *before* sending an image.
    /// No retry, history, scale reading or local depth enters this request.
    func depthTrialPhoto(_ jpeg: Data, reference: UUID, testHost: String?) async throws -> Data {
        guard FoodDepthTrial.enabled, FoodDepthTrial.canSend(self, current: Self.read(), testHost: testHost)
        else { throw URLError(.userAuthenticationRequired) }
        let probe = try await perform(.question("ping"), timeout: 8, depthTrial: true)
        let capabilities = try Self.validateProbe(probe.data, productsRequired: true,
            products: probe.response.value(forHTTPHeaderField: "X-Meal-Products"),
            estimates: probe.response.value(forHTTPHeaderField: "X-Meal-Estimates"),
            lookup: probe.response.value(forHTTPHeaderField: "X-Meal-Lookup"),
            version: probe.response.value(forHTTPHeaderField: "X-Meal-Version"))
        guard capabilities.mealV2, Self.read() == self else { throw URLError(.userAuthenticationRequired) }
        let reply = try await perform(.photo(jpeg), timeout: 30, reference: reference, depthTrial: true)
        try Task.checkCancellation()
        guard Self.read() == self else { throw URLError(.userAuthenticationRequired) }
        return reply.data
    }
    #endif

    private func perform(_ input: Input, timeout: TimeInterval, reference: UUID? = nil,
                         declarationOnly: Bool = false, explicitLookup: Bool = false,
                         depthTrial: Bool = false) async throws -> (data: Data, response: HTTPURLResponse) {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var req = try request(input, reference: reference, declarationOnly: declarationOnly, explicitLookup: explicitLookup)
        #if DEBUG
        if depthTrial { req.setValue("1", forHTTPHeaderField: "X-Meal-Depth-Trial") }
        #endif
        let (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 { throw URLError(.userAuthenticationRequired) }
            if [408, 504].contains(http.statusCode) { throw URLError(.timedOut) }
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType == "application/json" else { throw URLError(.badServerResponse) }
        let v2 = req.value(forHTTPHeaderField: "X-Meal-Version") == "2" &&
            http.value(forHTTPHeaderField: "X-Meal-Version") == "2" &&
            http.value(forHTTPHeaderField: "X-Meal-Products") == "1" &&
            http.value(forHTTPHeaderField: "X-Meal-Lookup") == "1"
        #if DEBUG
        if depthTrial && (!v2 || http.value(forHTTPHeaderField: "X-Meal-Depth-Trial") != "1") {
            throw URLError(.unsupportedURL)
        }
        #endif
        if input.requiresV2, !v2 { throw ConnectionError.correctionsUnavailable }
        let limit = v2 ? 32_768 : 8192
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        switch input {
        case .photo, .productLookup, .retryLookup:
            // A legacy reply is usable directly. Never retry a photo to downgrade.
            struct Version: Decodable { let mealVersion: Int? }
            let version = try JSONDecoder().decode(Version.self, from: data).mealVersion
            guard version == (v2 ? 2 : nil) else { throw URLError(.badServerResponse) }
        default: break
        }
        if case .retryLookup = input, http.value(forHTTPHeaderField: "X-Meal-Lookup") != "1" {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    struct Suggestion: Decodable {
        let name: String
        let partial: Bool
        let uncertain: Bool
        let stock: Bool?
        let visibleGrams: Int?
        let pieces: Int?
        let carbsPer100g: Double?
    }

    private struct PhotoResult: Decodable {
        struct Entry: Decodable {
            let id: String
            let food: Suggestion?
            let product: FoodPackageProduct?
        }
        let mealVersion: Int?
        let items: [Entry]?
        let foods: [Suggestion]?
        let isolated: Bool
        let portionVersion: Int?
        let product: FoodPackageProduct?
    }

    static func items(_ data: Data) throws -> [FoodPlateItem] {
        try recognition(data).items
    }

    /// Keep a full ordered list for v2. A package is exposed on its own only
    /// when the existing single-product flow can represent the entire result.
    static func recognition(_ data: Data, declarationOnly: Bool = false) throws ->
        (items: [FoodPlateItem], product: FoodPackageProduct?, entries: [MealPhotoEntry]) {
        let result = try JSONDecoder().decode(PhotoResult.self, from: data)
        if let version = result.mealVersion {
            guard version == 2, !declarationOnly, result.foods == nil, result.product == nil,
                  result.portionVersion == nil, let raw = result.items, raw.count <= 8
            else { throw FoodPlateRecognition.Failure.inconclusive }
            guard FoodPackageProduct.distinctPhotoItems(foods: raw.compactMap { $0.food?.name },
                                                        products: raw.compactMap { $0.product?.name })
            else { throw FoodPlateRecognition.Failure.inconclusive }
            let foods = try plate(raw.compactMap(\.food), portions: true, isolated: result.isolated && raw.count == 1)
            var nextFood = foods.makeIterator()
            var ids = Set<UUID>()
            let entries = try raw.map { entry -> MealPhotoEntry in
                guard let id = UUID(uuidString: entry.id), id.uuidString.lowercased() == entry.id,
                      ids.insert(id).inserted, (entry.product == nil) != (entry.food == nil)
                else { throw FoodPlateRecognition.Failure.inconclusive }
                let food = entry.food == nil ? nil : nextFood.next()
                let product = entry.product?.normalized()
                if let product {
                    guard product.panel != nil, product.valid, product.sourceURL == nil || product.hasSourceTable
                    else { throw FoodPlateRecognition.Failure.inconclusive }
                }
                return MealPhotoEntry(id: id, food: food, product: product)
            }
            return (foods, entries.count == 1 ? entries.first?.product : nil, entries)
        }
        guard result.items == nil, let foods = result.foods else { throw FoodPlateRecognition.Failure.inconclusive }
        if let product = result.product?.normalized() {
            guard result.portionVersion == 1, foods.isEmpty, !result.isolated, product.panel == nil, product.valid
            else { throw FoodPlateRecognition.Failure.inconclusive }
            if !declarationOnly, product.sourceURL == nil, product.carbsPer100 != nil {
                // Older relays strip panel. A photo of the front cannot prove
                // the source of a bare number, even when the variant matches.
                guard !product.name.isEmpty else { throw FoodPlateRecognition.Failure.inconclusive }
                return ([], FoodPackageProduct(name: product.name, amount: product.amount, unit: product.unit,
                                               carbsPer100: nil, sourceURL: nil, lookupReason: .unclear), [])
            }
            return ([], product, [])
        }
        return (try plate(foods, portions: result.portionVersion == 1, isolated: result.isolated), nil, [])
    }

    private static func plate(_ foods: [Suggestion], portions: Bool, isolated: Bool) throws -> [FoodPlateItem] {
        var items = try FoodPlateRecognition.validated(foods.map { (FoodPackageProduct.cleanName($0.name), nil) }, names: [])
        var seen = Set<Int>()
        for index in items.indices {
            let suggestion = foods[index]
            if let ref = FoodReference.lookup(items[index].name), !seen.insert(ref.foodID).inserted {
                throw FoodPlateRecognition.Failure.inconclusive
            }
            items[index].needsIdentityChoice = suggestion.uncertain
            items[index].isSharedStock = suggestion.stock == true
            if portions, !suggestion.uncertain {
                let count = suggestion.pieces.flatMap { !suggestion.partial && (1...99).contains($0) ? $0 : nil }
                let grams = suggestion.visibleGrams.flatMap { (1...1000).contains($0) ? $0 : nil }
                if !items[index].isSharedStock {
                    items[index].imagePortion = .init(grams: grams, count: count)
                    items[index].count = count
                }
                // This is a separate, unconfirmed estimate, never a printed declaration.
                if let carbs = suggestion.carbsPer100g, (0...100).contains(carbs),
                   (carbs * 100).rounded() / 100 == carbs {
                    items[index].aiCarbsPer100g = carbs
                }
            }
            items[index].applyPhotoPortion(grams: nil, partialFruit: suggestion.partial)
            items[index].isolatedOnFlatSurface = foods.count == 1 && isolated &&
                !items[index].isSharedStock && !suggestion.uncertain && !suggestion.partial && (items[index].count ?? 1) == 1
        }
        return items
    }

    /// Only a single matching item may change. The relay cannot supply a
    /// replacement nutrient value, carbohydrate total or unit conversion.
    static func change(_ data: Data, items: [MealCorrectionItem]) throws -> MealPhotoChange {
        struct Reply: Decodable {
            struct Change: Decodable {
                let id: String
                let action: String
                let value: Double?
                let unit: FoodBasis.Unit?
                let name: String?
            }
            let mealVersion: Int
            let change: Change
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let change = reply.change
        guard reply.mealVersion == 2, let id = UUID(uuidString: change.id), change.id == id.uuidString.lowercased(),
              let item = items.first(where: { $0.id == id }), Set(items.map(\.id)).count == items.count,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], object.count == 2,
              let body = object["change"] as? [String: Any],
              Set(body.keys) == ["id", "action", "value", "unit", "name"]
        else { throw ConnectionError.invalidCorrection }
        switch change.action {
        case "set", "scale":
            let scale = change.action == "scale"
            let limit: Double = scale ? 10 : (item.unit == .portion ? 99 : 5000)
            guard change.unit == (scale ? nil : item.unit), change.name == nil, let value = change.value,
                  value > 0, value <= limit, (value * 1000).rounded() / 1000 == value
            else { throw ConnectionError.invalidCorrection }
        case "variant":
            guard change.unit == nil, change.value == nil, let name = change.name,
                  safeCorrectionText(name, name: true) else { throw ConnectionError.invalidCorrection }
        case "remove", "clarify":
            guard change.unit == nil, change.value == nil, change.name == nil else { throw ConnectionError.invalidCorrection }
        default: throw ConnectionError.invalidCorrection
        }
        return MealPhotoChange(id: id, action: change.action, value: change.value, unit: change.unit, name: change.name)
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
    @State private var connectionProblem: String?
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
                        set: {
                            tested = nil
                            approved = $0 ? candidate?.usingAutomaticPhotos(true) : nil
                        }
                    ))
                    .disabled(candidate == nil)
                    if configured?.recognizesAutomatically == true, configured?.includesLabels == false {
                        Button("Aktivér vareopslag og etiketter") {
                            tested = nil
                            approved = candidate?.usingAutomaticPhotos(true)
                        }
                    }
                    if configured?.includesLabels != true {
                        Label("Automatisk vareopslag kræver dit samtykke.", systemImage: "lock")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Med automatisk genkendelse kan hele madfotoet med mad, drikke og etiketter blive sendt via din server til OpenAI uden billedmetadata. OpenAI kan slå op til to forskellige varer op på nettet. Undgå private oplysninger. Tjek variant, næringsindhold og portion før registrering.")
                    Text("Hvis du godkender en rettelse med OpenAI, sendes kun rettelsen og varernes navne, enheder og midlertidige id’er til din server. Fotoet sendes ikke igen.")
                }
                if let server, !changing {
                    MealPhotoProbe(server: server)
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
                if let connectionProblem {
                    Text(connectionProblem).foregroundStyle(.orange)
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
                            connectionProblem = nil
                            testOnly = false
                            if configured.recognizesAutomatically {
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
                let capabilities = try await checking.checkConnection()
                guard !Task.isCancelled, self.checking == checking else { return }
                if testOnly { tested = capabilities }
                else { save(checking) }
            } catch MealAssistantRelay.ConnectionError.productsUnavailable {
                if !Task.isCancelled { connectionProblem = "Serveren understøtter endnu ikke vareopslag. Intet foto blev sendt." }
            } catch {
                if !Task.isCancelled { connectionProblem = "Ingen forbindelse. Kontrollér servernavn, kode og internet. Intet foto blev sendt." }
            }
        }
    }

    private func save(_ value: MealAssistantRelay) {
        guard value.save() else { error = true; return }
        server = value
        dismiss()
    }

    @State private var testOnly = false
    @State private var tested: MealAssistantRelay.Capabilities?
    private var connection: some View {
        Section {
            if let server, !changing {
                Label(server.host, systemImage: "lock.shield")
                Button("Tjek forbindelse uden foto") {
                    testOnly = true
                    connectionProblem = nil
                    tested = nil
                    checking = configured ?? server
                }
                if let tested { Text(tested.message).font(.footnote).foregroundStyle(.secondary) }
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
                        Text("Ingen forbindelse til OpenAI. Du kan fortsætte manuelt.")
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

/// Display only in the current sheet. Never log the image, credentials or recognition response.
private struct MealPhotoProbe: View {
    let server: MealAssistantRelay
    @State private var testID: UUID?
    @State private var result: String?
    @State private var reference: UUID?

    var body: some View {
        Section {
            Button {
                result = nil
                testID = UUID()
                reference = testID
            } label: {
                Label("Test med prøvebillede", systemImage: "checkmark.icloud")
            }
            .disabled(testID != nil)
            if testID != nil { ProgressView("Sender en tegning af en gulerod…") }
            if let result { Text(result).font(.subheadline) }
            if let reference { MealPhotoReference(id: reference) }
        } footer: {
            Text("Sender kun en fast tegning gennem din gemte server til OpenAI. Der registreres ingen mad eller insulin. Testen bruger API-kredit.")
        }
        .onDisappear { testID = nil }
        .task(id: testID) {
            guard let id = testID else { return }
            defer { if testID == id { testID = nil } }
            guard let jpeg = MealPhotoAssistant.probeJPEG() else {
                result = "Prøvebilledet mangler."; return
            }
            let start = Date()
            let reply = await AutomaticMealPhoto.recognize { try await server.send(.photo(jpeg), reference: id) }
            guard !Task.isCancelled, id == testID else { return }
            let elapsed = Date().timeIntervalSince(start).formatted(.number.precision(.fractionLength(1)))
            guard reply.status == .received else {
                result = reply.status.text + " · \(elapsed) sek."; return
            }
            let probeItems = reply.entries.contains(where: { $0.product != nil }) ? [] : reply.items
            result = MealPhotoAssistant.probeSummary(probeItems) + " · \(elapsed) sek."
        }
    }
}

private struct MealPhotoReference: View {
    let id: UUID
    var body: some View {
        Text("Reference · \(id.uuidString)")
            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A retry fills a blank automatically. Replacing a single unresolved photo
/// requires a tap and the same untouched draft both before and after the request.
struct MealPhotoSnapshot: Equatable {
    let lines: [FoodLine]
    let name: String
    let originalID: UUID?
    let correction: Double?
    let useCorrection: Bool?
    let package: Bool
    let unresolvedPhoto: Bool

    init(_ draft: FoodReview) {
        lines = draft.lines
        name = draft.title
        originalID = draft.original?.id
        correction = draft.lastCorrection
        useCorrection = draft.useCorrection
        package = draft.isPackage
        unresolvedPhoto = draft.untouchedPhoto && draft.original == nil && draft.lastCorrection == nil &&
            draft.lines.count == 1 && draft.lines.first?.needsFoodChoice == true
    }

    func canReplace(with proposal: FoodReview) -> Bool {
        unresolvedPhoto && proposal.isPackage && !proposal.label.ambiguous && !proposal.label.productConflict &&
            (proposal.label.basis != nil || proposal.label.product != nil)
    }

    var blank: Bool {
        guard lines.count == 1, let line = lines.first else { return false }
        let empty = FoodLine()
        return !package && name.isEmpty && originalID == nil && correction == nil && useCorrection == nil &&
            line.name.isEmpty && line.quantity.isEmpty && line.carbs.isEmpty &&
            line.per == empty.per && line.unit == empty.unit && !line.savedBasis && line.photoLabel == nil
    }
}

struct MealPhotoAssistant: View {
    @Binding var draft: FoodReview
    @Binding var preview: UIImage?
    @Binding var depth: FoodDepthMeasurement?
    let meals: [PenFavoriteMeal]
    @Binding var status: AutomaticMealPhoto.Status
    @Binding var reference: UUID?
    let started: Date
    @State private var server: MealAssistantRelay?
    @State private var setup = false
    @State private var cropping = false
    @State private var work: UUID?
    @State private var details = false
    @State private var message: String?
    private final class Merge {
        let expected: MealPhotoSnapshot
        let proposed: FoodReview
        init(expected: MealPhotoSnapshot, proposed: FoodReview) {
            self.expected = expected
            self.proposed = proposed
        }
    }
    @State private var merge: Merge?
    @State private var duration: TimeInterval?

    static func probeJPEG() -> Data? {
        guard let image = UIImage(named: "SyntheticCarrot", in: .main, compatibleWith: nil) else { return nil }
        return jpeg(image)
    }

    static func probeSummary(_ items: [FoodPlateItem]) -> String {
        let draft = AutomaticMealPhoto.draft(label: .init(), meals: [], items: items, depth: nil)
        guard items.count == 1, let line = draft.lines.first, !line.needsFoodChoice,
              let reference = FoodReference.lookup("gulerod"), FoodReference.lookup(line.name)?.foodID == reference.foodID else {
            return "Svar fra OpenAI · guleroden blev ikke genkendt entydigt"
        }
        guard let meal = draft.reviewedMeal(), let weight = meal.food?.parts.first?.quantity,
              items.first?.imagePortion?.grams.map(Double.init) == weight else {
            return "Svar fra OpenAI · gulerod genkendt, men vægt mangler"
        }
        return "Test OK · \(line.name) · ca. \(weight.formatted()) g · ca. \(meal.grams.formatted()) g kulhydrat"
    }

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

    // The full frame has already passed OCR and image checks. Check the exact
    // outgoing pixels as well, including any magnified nutrition panel.
    nonisolated static func autoJPEG(_ data: Data, label: FoodLabelRead, allowLabels: Bool) async -> Data? {
        guard !Task.isCancelled,
              AutomaticMealPhoto.sharingBlock(label: label, imageBlock: nil, allowLabels: allowLabels) == nil,
              let jpeg = FoodLabelReader.photoJPEG(data, label: label, allowLabels: allowLabels),
              await outgoingImageBlock(jpeg) == nil, !Task.isCancelled else { return nil }
        return jpeg
    }

    nonisolated private static func outgoingImageBlock(_ jpeg: Data) async -> String? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return "Billedet kunne ikke kontrolleres."
        }
        return await FoodPlateRecognition.sharingBlock(pixels)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                details.toggle()
            } label: {
                Label(status.text, systemImage: status == .received ? "sparkles" : "info.circle")
                    .font(.subheadline).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.secondary)
            .accessibilityHint("Vis oplysninger om forsøget")
            if details, let reference {
                MealPhotoReference(id: reference)
                if let duration { Text("\(duration.formatted(.number.precision(.fractionLength(1)))) sek.") }
            }
            if let message { Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let merge, merge.expected == MealPhotoSnapshot(draft) {
                if merge.proposed.isPackage {
                    if !merge.proposed.title.isEmpty { Text(merge.proposed.title).bold() }
                    if let basis = merge.proposed.lines.first?.basisText { Text(basis) }
                } else {
                    Text(merge.proposed.lines.filter { row in
                        !merge.expected.lines.contains { $0.id == row.id }
                    }.map(\.servingName).joined(separator: ", "))
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button(merge.proposed.isPackage ? "Brug fundet vare" : "Tilføj kun nye varer") {
                    guard merge.expected == MealPhotoSnapshot(draft) else { return }
                    if merge.proposed.isPackage { depth = nil; preview = nil }
                    draft = merge.proposed
                    self.merge = nil
                    message = nil
                }
                Button("Behold min kladde") { self.merge = nil; message = nil }
            } else if work != nil {
                Button("Stop") {
                    work = nil
                    status = .failed("Afbrudt · fotoet kan være sendt")
                }
            } else if status != .received || details || MealPhotoSnapshot(draft).unresolvedPhoto {
                if case .blocked = status {
                    Button("Beskær foto") { cropping = true }
                } else if server != nil {
                    Button(status == .manual ? "Send foto til OpenAI" : "Prøv igen") { work = UUID() }
                    if server?.includesLabels != true {
                        Text("OpenAI kan slå varenavnet op på nettet.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if server == nil || details {
                    Button("OpenAI-forbindelse") { setup = true }
                }
            }
        }
        .font(.subheadline)
        .onAppear {
            server = MealAssistantRelay.read()
            if duration == nil, reference != nil { duration = Date().timeIntervalSince(started) }
        }
        .sheet(isPresented: $setup) { RelaySetup(server: $server) }
        .sheet(isPresented: $cropping) {
            if let image = preview?.cgImage {
                MealPhotoCrop(image: image) { cropped in
                    preview = UIImage(cgImage: cropped)
                    // The crop no longer corresponds to the original depth measurement.
                    depth = nil
                    status = .manual
                    reference = nil
                    message = nil
                    merge = nil
                }
            }
        }
        .onDisappear {
            if work != nil {
                work = nil
                status = reference == nil ? .manual : .failure(URLError(.cancelled))
            }
        }
        .task(id: work) {
            guard let id = work else { return }
            await retry(id: id)
        }
    }

    @MainActor private func retry(id: UUID) async {
        defer {
            if work == id {
                if Task.isCancelled { status = reference == nil ? .manual : .failure(URLError(.cancelled)) }
                work = nil
            }
        }
        guard let server, let preview, let jpeg = Self.jpeg(preview) else {
            status = .blocked("Billedet kunne ikke klargøres."); return
        }
        let previous = MealPhotoSnapshot(draft)
        let start = Date()
        duration = nil
        message = nil
        merge = nil
        reference = nil
        status = .checking
        async let privacy = Self.outgoingImageBlock(jpeg)
        let label = try? await FoodLabelReader.read(jpeg)
        let reason = await AutomaticMealPhoto.sharingBlock(label: label, imageBlock: privacy, allowLabels: true)
        guard !Task.isCancelled, id == work else { return }
        guard reason == nil, let label else {
            status = .blocked(reason ?? "Kontrollen af billedet mislykkedes."); return
        }
        status = .sending
        reference = id
        let result = await AutomaticMealPhoto.recognize(declarationOnly: label.evidence != nil) {
            try await server.send(.photo(jpeg), reference: id, declarationOnly: label.evidence != nil,
                                  explicitLookup: true)
        }
        guard !Task.isCancelled, id == work else { return }
        duration = Date().timeIntervalSince(start)
        status = result.status
        guard result.status == .received else { return }
        let new: FoodReview
        if result.entries.isEmpty {
            let combined = label.combining(result.product, declarationOnly: label.evidence != nil)
            new = AutomaticMealPhoto.draft(label: combined, meals: meals, items: result.items, depth: depth)
        } else {
            new = AutomaticMealPhoto.draft(label: label, meals: meals, entries: result.entries, depth: depth)
        }
        guard previous == MealPhotoSnapshot(draft) else {
            message = "Dine rettelser er bevaret."
            return
        }
        if previous.blank {
            if new.isPackage { depth = nil; self.preview = nil }
            draft = new
        } else if previous.canReplace(with: new) {
            merge = Merge(expected: previous, proposed: new)
        } else if new.isPackage {
            message = "Dine rettelser er bevaret. Brug kameraet ved Tilføj ingrediens for at tilføje en vare."
        } else if let combined = draft.appendingNewItems(from: new) {
            merge = Merge(expected: previous, proposed: combined)
        } else {
            message = "Ingen nye, entydige varer. Din kladde er bevaret."
        }
    }
}

/// Only the selected pixels can be submitted. Cropping itself never sends a photo.
private struct MealPhotoCrop: View {
    let image: CGImage
    let apply: (CGImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var width = 0.75
    @State private var height = 0.75
    @State private var horizontal = 0.5
    @State private var vertical = 0.5

    private var region: CGRect {
        CGRect(x: (1 - width) * horizontal, y: (1 - height) * vertical, width: width, height: height)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .overlay {
                            GeometryReader { proxy in
                                let size = proxy.size
                                let box = region.applying(.init(scaleX: size.width, y: size.height))
                                Path { p in
                                    p.addRect(CGRect(origin: .zero, size: size))
                                    p.addRect(box)
                                }.fill(.black.opacity(0.7), style: FillStyle(eoFill: true))
                                Rectangle().stroke(.white, lineWidth: 2)
                                    .frame(width: box.width, height: box.height)
                                    .position(x: box.midX, y: box.midY)
                            }
                        }
                        .frame(maxHeight: 340)
                    Text("Hold ansigter og private oplysninger uden for den lyse ramme. Du vælger bagefter, om billedet skal sendes.")
                        .font(.callout).foregroundStyle(.secondary)
                    adjustment("Bredde", $width, 0.12...1)
                    adjustment("Højde", $height, 0.12...1)
                    adjustment("Vandret", $horizontal, 0...1)
                    adjustment("Lodret", $vertical, 0...1)
                }.padding()
            }
            .navigationTitle("Beskær foto").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Brug udsnit") {
                        let box = region.applying(.init(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
                        if let cropped = image.cropping(to: box) { apply(cropped); dismiss() }
                    }
                }
            }
        }
    }

    private func adjustment(_ title: String, _ amount: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(minWidth: 76, alignment: .leading)
            Slider(value: amount, in: range).accessibilityLabel(title)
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
