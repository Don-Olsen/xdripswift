import Foundation
import CoreGraphics
import Vision

/// A weight is a visual estimate for the entire visible amount of one food.
/// The optional food vocabulary stays on device.
struct FoodPlateItem: Hashable, Sendable {
    var name: String
    var count: Int?
    var matchedName: String?
    var isolatedOnFlatSurface = false
    var estimatedGrams: Double? = nil
    var alternativeNames: [String] = []
    var needsIdentityChoice = false
    var thumbnail: Data? = nil
    var isPartialFruit = false
    var isSharedStock = false
    // Missing a count is weaker evidence than actually seeing cut fruit.
    private(set) var missingCitrusCount = false
    // Grams cover all pieces together. Count is context, never a multiplier.
    struct ImagePortion: Hashable, Sendable {
        let grams: Int?
        let count: Int?

        func disagrees(with local: Double?) -> Bool {
            guard let grams, (1...1000).contains(grams), let local else { return false }
            let weight = Double(grams)
            return abs(weight - local) > max(5, min(weight, local) * 0.6)
        }
    }
    var imagePortion: ImagePortion?
    var portionDisagreement = false
    var possibleExtra = false
    // For ordinary food with no matched declaration. Never a package reading.
    var aiCarbsPer100g: Double? = nil

    /// Keep a cut portion distinct even when the model uses the whole fruit's name.
    mutating func applyPhotoPortion(grams: Int?, partialFruit: Bool) {
        estimatedGrams = FoodPlateRecognition.photoWeight(grams)
        let pieces = partialFruit || FoodReference.namesFruitPieces(name)
        missingCitrusCount = !pieces && count == nil && (FoodReference.lookup(name)?.usesPeeledCitrusWeight == true ||
            FoodReference.isCitrusChoice(name))
        isPartialFruit = pieces || missingCitrusCount
        if isPartialFruit { count = nil }
    }
}

enum FoodPlateRecognition {
    enum Failure: Error { case inconclusive }

    /// The Vision results are used strictly to prevent sharing a private image.
    /// No label from this check is used as a food name, portion or fallback.
    static func sharingBlock(_ image: CGImage) async -> String? {
        guard !Task.isCancelled, hasVisibleDetail(image) else {
            return "Billedet er for utydeligt."
        }
        return privacyBlock { try FoodLabelReader.performVision($0, on: image) }
    }

    static func privacyBlock(perform: ([VNRequest]) throws -> Void) -> String? {
        let faces = VNDetectFaceRectanglesRequest()
        let documents = VNClassifyImageRequest()
        do {
            try perform([faces, documents])
        } catch { return unavailable }
        guard !Task.isCancelled, let results = documents.results, !results.isEmpty else { return unavailable }
        let possibleDocument = results.contains {
            isPrivateDocument(identifier: $0.identifier, confidence: $0.confidence)
        }
        return sharingBlock(faceCount: faces.results?.count, possibleDocument: possibleDocument)
    }

    private static let unavailable = "Billedet kunne ikke kontrolleres for private oplysninger."

    static func isPrivateDocument(identifier: String, confidence: Float) -> Bool {
        guard confidence >= 0.6 else { return false }
        let label = identifier.lowercased().filter(\.isLetter)
        return ["document", "screenshot", "receipt", "passport", "identitycard", "creditcard"].contains(label)
    }

    static func sharingBlock(faceCount: Int?, possibleDocument: Bool) -> String? {
        guard let faceCount else { return unavailable }
        if faceCount > 0 { return "Der kan være et ansigt på billedet." }
        if possibleDocument { return "Der kan være et privat dokument på billedet." }
        return nil
    }

    static func hasVisibleDetail(_ image: CGImage) -> Bool {
        let side = 16
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return false }
        let values = withExtendedLifetime(context) {
            UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: side * side).sorted()
        }
        return values[values.count - 5] - values[4] >= 8
    }

    /// Discard an implausible estimate rather than clamping it into a usable portion.
    static func photoWeight(_ grams: Int?) -> Double? {
        guard let grams, (5...1000).contains(grams) else { return nil }
        return (Double(grams) / 5).rounded() * 5
    }

    private static func validName(_ name: String) -> Bool {
        let letters = CharacterSet.letters
        let allowed = letters.union(.nonBaseCharacters).union(CharacterSet(charactersIn: " -’'&"))
        return (1...48).contains(name.count) && name.rangeOfCharacter(from: letters) != nil &&
            name.rangeOfCharacter(from: allowed.inverted) == nil
    }

    /// Do not let a duplicate library name pick an arbitrary product or favorite ID.
    static func candidates(_ names: [String]) -> [String] {
        let groups = Dictionary(grouping: names, by: { $0.lowercased() })
        return Array(names.lazy.filter {
            validName($0) && groups[$0.lowercased()]?.count == 1
        }.prefix(32))
    }

    static func validated(_ labels: [(String, Int?)], names: [String]) throws -> [FoodPlateItem] {
        guard labels.count <= 8 else { throw Failure.inconclusive }
        let foods = candidates(names)
        var seen = Set<String>()
        return try labels.map { rawName, count in
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = name.lowercased()
            // Reject the complete result if dropping a malformed component would hide it.
            let knownLabel = name.contains(", ") && validName(name.replacingOccurrences(of: ", ", with: " ")) &&
                FoodReference.lookup(name) != nil
            guard validName(name) || knownLabel else { throw Failure.inconclusive }
            let normalized = FoodReference.photoEquivalent(name)?.name ?? name
            guard seen.insert(normalized.lowercased()).inserted else { throw Failure.inconclusive }
            return FoodPlateItem(name: normalized, count: count.flatMap { (1...24).contains($0) ? $0 : nil },
                                 matchedName: foods.first { $0.lowercased() == key })
        }
    }
}
