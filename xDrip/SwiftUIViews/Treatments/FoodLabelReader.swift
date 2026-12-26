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
    // Generic reason only. Never copy recognized private text into a prompt or log.
    var sharingBlock: String? = nil
    // Transient OCR suggestion. Only a user can confirm tare and edible quantity.
    var scaleGrams: Int? = nil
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
            guard let textRows = text.results, let observations = codes.results else {
                throw CocoaError(.fileReadUnknown)
            }
            let fragments = textRows.compactMap { row -> Fragment? in
                guard let best = row.topCandidates(1).first else { return nil }
                return Fragment(text: best.string, box: row.boundingBox, confidence: best.confidence)
            }
            guard fragments.count == textRows.count else { throw CocoaError(.fileReadUnknown) }
            // Only EAN codes identify products. Do not retain or decode other
            // payloads (for example the QR code on a personal ticket).
            var barcodes = [Fragment]()
            var others = [CGRect]()
            for observation in observations {
                if observation.symbology == .ean8 || observation.symbology == .ean13 {
                    barcodes.append(Fragment(text: observation.payloadStringValue ?? "", box: observation.boundingBox))
                } else {
                    others.append(observation.boundingBox)
                }
            }
            return analyze(fragments: fragments, barcodes: barcodes, otherCodes: others)
        }
        return try await withTaskCancellationHandler(operation: { try await scan.value }, onCancel: { scan.cancel() })
    }

    struct Fragment {
        let text: String
        let box: CGRect
        var confidence: Float = 1
    }

    /// Only use a product code or a nutrition panel when it is a subject of
    /// the photo. Never discard an individual column from a selected label.
    static func analyze(fragments: [Fragment], barcodes: [Fragment], otherCodes: [CGRect] = []) -> FoodLabelRead {
        let rows = lines(from: fragments)
        let center = CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64)
        func prominent(_ box: CGRect) -> Bool {
            return max(box.width, box.height) >= 0.3 ||
                (max(box.width, box.height) >= 0.12 && center.contains(CGPoint(x: box.midX, y: box.midY)))
        }
        let foreground = barcodes.filter { prominent($0.box) }
        let focusOnPanel = fragments.contains { fragment in
            !matches(nutrient, fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)).isEmpty &&
                (fragment.box.width >= 0.3 || (fragment.box.height >= 0.018 && fragment.box.intersects(center)))
        }
        var read = parse(lines: focusOnPanel ? rows : [], barcodes: foreground.map(\.text))
        // Once a label or product is in focus, check *all* codes for conflicts.
        // Never attach an old code to a second label with a different peripheral
        // or undecodable code, nor borrow a barcode from a background package.
        if (focusOnPanel || !foreground.isEmpty) && !barcodes.isEmpty &&
            (read.barcode == nil || barcodes.contains { normalizedBarcode($0.text) != read.barcode }) {
            read = FoodLabelRead(ambiguous: true)
        }
        if barcodes.isEmpty && otherCodes.isEmpty && read.evidence == nil && !read.ambiguous {
            read.scaleGrams = scaleReading(in: fragments)
        }
        if containsPrivateText(rows) {
            read.sharingBlock = "Teksten kan indeholde private oplysninger."
        } else if otherCodes.contains(where: prominent) {
            read.sharingBlock = "En kode på billedet kan indeholde private oplysninger."
        }
        read.preventAutomaticSharing = read.sharingBlock != nil || read.ambiguous ||
            read.barcode != nil || read.evidence != nil || read.basis != nil
        return read
    }

    // Read the full frame for privacy, even when the text is off to one side.
    // The number of recognized rows on a carton is not a privacy signal.
    private static func containsPrivateText(_ rows: [String]) -> Bool {
        let privateTerms = #"\b(?:cpr|personnummer|sundhedskort|journalnummer|patient\w*|recept\w*|insulin\w*|blodsukker|mmol|prescription|diagnos\w*|fødselsdato|adresse|faktura\w*|kontonummer|iban|mitid|password|adgangskode|fortrolig\w*|confidential|xdrip\w*|bolusberegner|sundhedsdata|skærmbillede|screenshot)\b"#
        let identifiers = #"(?:\b\d{6}[\s–-]?\d{4}\b|\b(?:\d[ -]?){15,18}\d\b|[\w.+-]+\s*@\s*[\w-]+\.\w+)"#
        return rows.contains { !matches(privateTerms, $0).isEmpty || !matches(identifiers, $0).isEmpty }
    }

    /// Only an unambiguous integer display in grams, with independent scale
    /// markings. A capacity/resolution inscription never supplies the reading.
    /// Keep separate unit glyphs close to the digit box. Never infer the unit.
    static func scaleReading(in fragments: [Fragment]) -> Int? {
        guard (2...18).contains(fragments.count) else { return nil }
        let package = #"\b(?:netto\w*|indhold|net|portion\w*|serving|pr|per|kcal|kj|protein\w*|fedt|sukker\w*|kulhydrat\w*|carbohydrate\w*|næring\w*|nutrition\w*|ingredien\w*)\b|[℮%]"#
        let marker = #"\b(?:tare|tara|tarer|køkkenvægt|kitchen scale)\b"#
        let imperial = #"(?:max\.?\s*)?\d+\s*lbs?\s*[x×/]\s*\d+(?:[.,]\d+)?\s*oz"#
        let capacity = #"^max\.?\s*:?\s*[1-9]\d?\s*kg\s*[x×/]\s*\d+(?:[.,]\d+)?\s*g"# +
            #"(?:\s*[|/]?\s*"# + imperial + #")?$"#
        var scale = false
        var display: Fragment?
        var unit: Fragment?
        var inlineGram = false
        for fragment in fragments {
            let value = fragment.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard matches(package, value).isEmpty else { return nil }
            if !matches(capacity, value).isEmpty {
                scale = scale || fragment.confidence >= 0.6
                continue
            }
            if !matches("^" + imperial + "$", value).isEmpty { continue }
            if !matches(marker, value).isEmpty, fragment.confidence >= 0.6 { scale = true }
            if value == "g" {
                guard unit == nil, fragment.confidence >= 0.6 else { return nil }
                unit = fragment
            } else if value.contains(where: \.isNumber) {
                guard display == nil, fragment.confidence >= 0.7, fragment.box.height >= 0.018,
                      !matches(#"^[1-9][0-9]{0,3}\s*g?$"#, value).isEmpty else { return nil }
                display = fragment
                inlineGram = value.hasSuffix("g")
            } else if !matches(#"^[+−–—.,-]$|\b(?:ml|kg|lb|lbs|oz|fl)\b"#, value).isEmpty {
                return nil
            }
        }
        guard scale, let display, let grams = Int(display.text.filter(\.isNumber)), grams <= 1000 else { return nil }
        if inlineGram { return unit == nil ? grams : nil }
        guard let unit, unit.box.midX >= display.box.midX,
              unit.box.minX - display.box.maxX <= display.box.height,
              abs(unit.box.midY - display.box.midY) <= display.box.height else { return nil }
        return grams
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
