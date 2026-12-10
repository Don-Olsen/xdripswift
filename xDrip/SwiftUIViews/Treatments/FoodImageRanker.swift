import Accelerate
import CoreGraphics
import CoreML
import Vision

/// One instance per photo. The model loads only if the scan needs a second
/// opinion, and only the fixed, local name suggestions leave this actor.
actor FoodImageRanker {
    private static let width = 768
    private var assets: (model: MLModel, vocabulary: Vocabulary)?
    private var triedLoading = false

    func candidates(for image: CGImage) async -> [String] {
        guard #available(iOS 18.0, macOS 15.0, *), !Task.isCancelled else { return [] }
        return (try? predict(image)) ?? []
    }

    /// The throwing path also lets tests distinguish a rejected image from
    /// missing bundle assets or an incompatible Core ML input.
    func predict(_ image: CGImage, bundle: Bundle = .main) throws -> [String] {
        try Task.checkCancellation()
        if !triedLoading {
            triedLoading = true
            guard let url = bundle.url(forResource: "FoodRegionEncoder", withExtension: "mlmodelc"),
                  let vocabularyURL = bundle.url(forResource: "FoodVisualVocabulary", withExtension: "json",
                                                 subdirectory: "FoodVisualData") else { throw Failure.unavailable }
            let configuration = MLModelConfiguration()
            // This encoder must emit a unit vector. On iOS the GPU path can
            // finish successfully with an all-zero result for different images.
            configuration.computeUnits = .cpuOnly
            assets = (try MLModel(contentsOf: url, configuration: configuration), try Vocabulary(url: vocabularyURL))
        }
        guard let assets else { throw Failure.unavailable }
        let feature = try MLFeatureValue(cgImage: image, pixelsWide: 256, pixelsHigh: 256,
                                         pixelFormatType: kCVPixelFormatType_32BGRA,
                                         options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue])
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": feature])
        try Task.checkCancellation()
        let output = try assets.model.prediction(from: input)
        guard let embedding = output.featureValue(for: "embedding")?.multiArrayValue,
              embedding.count == Self.width else { throw Failure.invalid }
        let query = (0..<Self.width).map { embedding[$0].floatValue }
        let squaredLength = vDSP.sumOfSquares(query)
        guard (0.95...1.05).contains(squaredLength) else { throw Failure.invalid }
        try Task.checkCancellation()
        var scores = [Float](repeating: 0, count: assets.vocabulary.names.count)
        vDSP_mmul(assets.vocabulary.vectors, 1, query, 1, &scores, 1,
                  vDSP_Length(scores.count), 1, vDSP_Length(Self.width))
        return Self.rankedNames(assets.vocabulary.names, scores: scores)
    }

    /// Empty labels deliberately represent unsupported dishes and nonfood.
    /// Similarities rank optional choices. They are not probabilities.
    static func rankedNames(_ names: [String], scores: [Float]) -> [String] {
        guard names.count == scores.count, scores.allSatisfy(\.isFinite),
              let reject = scores.indices.filter({ names[$0].isEmpty }).map({ scores[$0] }).max() else { return [] }
        var bestByName = [String: Float]()
        for (name, score) in zip(names, scores) where !name.isEmpty {
            bestByName[name] = max(score, bestByName[name] ?? -.infinity)
        }
        guard let best = bestByName.values.max() else { return [] }
        let lowerBound = max(0.125, best - 0.015)
        return bestByName.filter { $0.value >= lowerBound && $0.value > reject + 0.003 }
            .sorted { lhs, rhs in lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value }
            .prefix(2).map(\.key)
    }

    private struct Vocabulary {
        let names: [String]
        let vectors: [Float]

        init(url: URL) throws {
            struct File: Decodable {
                let labels: [String]
                let vectors: Data
            }
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            guard (2...1000).contains(file.labels.count),
                  file.vectors.count == file.labels.count * FoodImageRanker.width * 2 else { throw Failure.invalid }
            let decoded = file.vectors.withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: 2).map { offset -> Float in
                    let bits = bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
                    return Float(Float16(bitPattern: UInt16(littleEndian: bits)))
                }
            }
            guard decoded.allSatisfy(\.isFinite) else { throw Failure.invalid }
            names = file.labels
            vectors = decoded
        }
    }

    private enum Failure: Error { case unavailable, invalid }
}
