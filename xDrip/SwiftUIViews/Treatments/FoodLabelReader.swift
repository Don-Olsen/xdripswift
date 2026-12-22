import Foundation
import ImageIO
import Vision

struct FoodLabelRead: Sendable {
    var barcode: String? = nil
    var basis: FoodBasis? = nil
    var evidence: String? = nil
    var ambiguous: Bool = false
    var packageAmount: Double? = nil
    var preventAutomaticSharing = false
}

enum FoodLabelReader {
    /// Decode the original orientation, limit the in-memory raster and keep Vision off the UI thread.
    static func read(_ data: Data) async throws -> FoodLabelRead {
        let scan = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }

            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.ean8, .ean13]
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = false
            let supported = (try? text.supportedRecognitionLanguages()) ?? []
            let preferred = ["da-DK", "en-US"].filter { supported.contains($0) }
            if !preferred.isEmpty { text.recognitionLanguages = preferred }
            let requests: [VNRequest] = [codes, text]
            do {
                try VNImageRequestHandler(cgImage: image).perform(requests)
            } catch let error as NSError where error.domain == VNErrorDomain &&
                error.code == VNErrorCode.internalError.rawValue {
                // A failed Vision inference context can discard valid label text.
                // Retry both requests once so barcode conflicts still block reuse.
                try Task.checkCancellation()
                for request in requests {
                    if #available(iOS 17, *) {
                        let devices = try request.supportedComputeStageDevices[.main] ?? []
                        guard let cpu = devices.first(where: {
                            if case .cpu = $0 { return true }
                            return false
                        }) else { throw error }
                        request.setComputeDevice(cpu, for: .main)
                    } else {
                        request.usesCPUOnly = true
                    }
                }
                try VNImageRequestHandler(cgImage: image).perform(requests)
            }
            try Task.checkCancellation()
            let fragments = (text.results ?? []).compactMap { row -> Fragment? in
                guard let best = row.topCandidates(1).first else { return nil }
                return Fragment(text: best.string, box: row.boundingBox)
            }
            let rows = lines(from: fragments)
            var read = parse(lines: rows, barcodes: (codes.results ?? []).compactMap(\.payloadStringValue))
            // Text-heavy frames and even unreadable codes may be labels or private documents.
            read.preventAutomaticSharing = codes.results?.isEmpty != true || text.results == nil || rows.count >= 4
            return read
        }
        return try await withTaskCancellationHandler(operation: { try await scan.value }, onCancel: { scan.cancel() })
    }

    struct Fragment {
        let text: String
        let box: CGRect
    }

    /// Vision often returns the label, per-100 and serving values in three different boxes.
    /// Never borrow a value from the next row, which is often "heraf sukkerarter".
    static func lines(from fragments: [Fragment]) -> [String] {
        var rows = [[Fragment]]()
        for fragment in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
               abs(fragment.box.midY - first.box.midY) <= 0.45 * min(first.box.height, fragment.box.height) {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }

    /// UPC-A appears as EAN-13 with a leading zero in Vision. Retain all other leading zeroes.
    static func normalizedBarcode(_ value: String) -> String? {
        let digits = value.filter { !$0.isWhitespace }
        guard [8, 12, 13].contains(digits.utf8.count), digits.utf8.allSatisfy({ (48...57).contains($0) }),
              digits.contains(where: { $0 != "0" }) else { return nil }
        var sum = 0
        for (index, digit) in digits.utf8.reversed().enumerated() {
            sum += Int(digit - 48) * (index.isMultiple(of: 2) ? 1 : 3)
        }
        guard sum.isMultiple(of: 10) else { return nil }
        return digits.count == 12 ? "0" + digits : digits
    }

    private static let nutrient = #"^(?:kulhydrat(?:er)?|carbohydrates?)\b"#
    private static let header = #"(?:\b(?:pr\.?|per)\s*|/\s*)(100\s*(?:ml|g)\b|(?:1\s*)?(?:portion|serving)\b(?:\s*\(\s*\d+(?:[.,]\d+)?\s*(?:ml|g)\s*\))?)"#
    private static let number = #"([0-9]{1,4}(?:[,.][0-9]{1,2})?)"#

    /// Only accept a complete, ordered row with explicit bases and gram units. For a
    /// two-column label prefer the per-100 value, regardless of which column it is in.
    static func parse(lines: [String], barcodes: [String] = []) -> FoodLabelRead {
        let unique = Set(barcodes.compactMap(normalizedBarcode))
        guard unique.count <= 1 else { return FoodLabelRead(ambiguous: true) }
        var read = FoodLabelRead(barcode: unique.first)
        let lines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rows = lines.indices.filter { !matches(nutrient, lines[$0]).isEmpty }
        guard let index = rows.first else { return read }
        read.ambiguous = true
        let row = lines[index]
        read.evidence = row
        guard rows.count == 1 else { return read }

        let nearby = lines[max(0, index - 12)...index]
        let candidates = nearby.filter { !matches(header, $0).isEmpty }
        // A second column can be recognized on a separate line.
        for line in nearby where matches(header, line).isEmpty {
            guard matches(#"\b(?:pr\.?|per)\s*\d"#, line).isEmpty else { return read }
        }
        guard candidates.count == 1, let heading = candidates.first else { return read }
        read.evidence = heading == row ? row : heading + "\n" + row
        if heading != row {
            // A second, unsupported heading (e.g. "pr. 30 g") can otherwise leave one
            // surviving OCR value attached to the wrong column.
            let rest = heading.lowercased().replacingOccurrences(of: header, with: "", options: .regularExpression)
            guard !rest.contains(where: \.isNumber),
                  matches(#"\b(?:pr|per|portion|serving)\b"#, rest).isEmpty else { return read }
        }
        let bases = matches(header, heading).map { group -> FoodBasis.Unit in
            let basis = group[1].lowercased()
            if basis.hasSuffix("ml") { return .ml }
            if basis.hasSuffix("g") && basis.hasPrefix("100") { return .g }
            return .portion
        }
        guard bases.count == 1 || (bases.count == 2 && bases.filter({ $0 == .portion }).count == 1)
        else { return read }

        let values = row.lowercased()
            .replacingOccurrences(of: nutrient, with: "", options: .regularExpression)
            .replacingOccurrences(of: header, with: "", options: .regularExpression)
        let pattern = number + #"\s*g\b"#
        let grams = matches(pattern, values)
        let remainder = values.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        guard grams.count == bases.count, remainder.allSatisfy({ $0.isWhitespace || ":|".contains($0) }),
              let column = bases.firstIndex(where: { $0 != .portion }) ?? bases.indices.first,
              let carbs = decimal(grams[column][1]), carbs <= (bases[column] == .portion ? 500 : 100)
        else { return read }

        let unit = bases[column]
        read.basis = FoodBasis(carbs: carbs, amount: unit == .portion ? 1 : 100, unit: unit)
        read.ambiguous = false
        let net = #"^(?:netto(?:indhold|vægt)?|indhold|net weight|net volume)\s*:?\s*"# + number + #"\s*(ml|cl|l|g|kg)\s*℮?$"#
        let packages = lines.flatMap { matches(net, $0) }
        if packages.count == 1, let item = packages.first, let amount = decimal(item[1]), amount > 0 {
            switch (unit, item[2].lowercased()) {
            case (.ml, "ml"), (.g, "g"): read.packageAmount = amount
            case (.ml, "cl"): read.packageAmount = amount * 10
            case (.ml, "l"), (.g, "kg"): read.packageAmount = amount * 1000
            default: break
            }
        }
        return read
    }

    private static func decimal(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let string = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map { match in
            (0..<match.numberOfRanges).map { string.substring(with: match.range(at: $0)) }
        }
    }
}
