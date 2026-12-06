import Accelerate
import CoreML
import Foundation
import Vision

/// Apple's MobileCLIP-S0 (github.com/apple/ml-mobileclip): turns pictures and sentences into
/// vectors in the same space, so "red car in the snow" can be compared with every indexed image.
/// The two Core ML encoders and the tokenizer files are downloaded once into `directory`.
final class CLIPModel: @unchecked Sendable {
    static let files = ["mobileclip_s0_image.mlmodelc", "mobileclip_s0_text.mlmodelc", "clip-vocab.json", "clip-merges.txt"]

    private let directory: URL
    /// Each half is loaded the first time it's needed, and only that half: indexing pictures needs
    /// just the image encoder (~23 MB), a search just the text encoder and tokenizer (~85 MB plus
    /// its tables). Loading all three for every batch of Recall pictures was a ~180 MB spike every
    /// ten minutes.
    private var imageEncoder: MLModel?
    private var textEncoder: MLModel?
    private var tokenizer: CLIPTokenizer?
    /// Core ML models aren't guaranteed to be safe to call from several threads at once.
    private let lock = NSLock()

    /// Loads nothing yet (the files are only checked for). `eager` loads both encoders and the
    /// tokenizer at once, to prove a fresh download works.
    init(directory: URL, eager: Bool = false) throws {
        self.directory = directory
        for file in Self.files where !FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path) {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: file])
        }
        if eager {
            try lock.withLock {
                _ = try loadedImageEncoder()
                _ = try loadedTextEncoder()
            }
        }
    }

    /// The Neural Engine and CPU, not the GPU: on the GPU, Core ML compiles Metal programs for the
    /// model too (several MB more, kept while it's loaded) for no gain at this size.
    private static var configuration: MLModelConfiguration {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        return config
    }

    /// Lock held.
    private func loadedImageEncoder() throws -> MLModel {
        if let imageEncoder { return imageEncoder }
        do {
            let model = try MLModel(contentsOf: directory.appendingPathComponent(Self.files[0]), configuration: Self.configuration)
            imageEncoder = model
            return model
        } catch {
            VisualSearch.loadFailed(error)
            throw error
        }
    }

    /// Lock held.
    private func loadedTextEncoder() throws -> (MLModel, CLIPTokenizer) {
        if let textEncoder, let tokenizer { return (textEncoder, tokenizer) }
        do {
            let model = try MLModel(contentsOf: directory.appendingPathComponent(Self.files[1]), configuration: Self.configuration)
            let words = try CLIPTokenizer(vocab: directory.appendingPathComponent(Self.files[2]),
                                          merges: directory.appendingPathComponent(Self.files[3]))
            textEncoder = model
            tokenizer = words
            return (model, words)
        } catch {
            VisualSearch.loadFailed(error)
            throw error
        }
    }

    /// Whether a search can embed words without loading anything first.
    var isTextReady: Bool { lock.withLock { textEncoder != nil && tokenizer != nil } }

    /// Loads the text half ahead of a search (off the main thread).
    func prepareText() {
        lock.withLock { _ = try? loadedTextEncoder() }
    }

    /// A unit-length vector for a picture (center-cropped to the model's 256×256).
    func embed(image: CGImage) throws -> [Float] {
        try lock.withLock {
            let encoder = try loadedImageEncoder()
            let constraint = encoder.modelDescription.inputDescriptionsByName["image"]!.imageConstraint!
            let input = try MLFeatureValue(cgImage: image, constraint: constraint,
                                           options: [.cropAndScale: VNImageCropAndScaleOption.centerCrop.rawValue])
            let provider = try MLDictionaryFeatureProvider(dictionary: ["image": input])
            return try Self.vector(encoder.prediction(from: provider))
        }
    }

    /// A unit-length vector for a sentence.
    func embed(text: String) throws -> [Float] {
        try lock.withLock {
            let (encoder, tokenizer) = try loadedTextEncoder()
            let ids = tokenizer.encode(text)
            let array = try MLMultiArray(shape: [1, NSNumber(value: CLIPTokenizer.contextLength)], dataType: .int32)
            for (i, id) in ids.enumerated() { array[i] = NSNumber(value: id) }
            let provider = try MLDictionaryFeatureProvider(dictionary: ["text": array])
            return try Self.vector(encoder.prediction(from: provider))
        }
    }

    /// Cosine similarity of two unit-length vectors.
    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        return vDSP.dot(a, b)
    }

    private static func vector(_ output: MLFeatureProvider) throws -> [Float] {
        guard let array = output.featureValue(for: "final_emb_1")?.multiArrayValue else {
            throw CocoaError(.coderReadCorrupt)
        }
        let values = (0..<array.count).map { array[$0].floatValue }
        let norm = sqrt(vDSP.sumOfSquares(values))
        return norm > 0 ? vDSP.divide(values, norm) : values
    }
}

/// CLIP's byte-pair tokenizer, after the MIT-licensed Swift port in Apple's MobileCLIP demo app
/// (itself from Hugging Face's swift-coreml-transformers).
final class CLIPTokenizer: @unchecked Sendable {
    static let contextLength = 77

    private let encoder: [String: Int]
    private let ranks: [Pair: Int]
    private var cache: [String: [String]] = [:]
    private let lock = NSLock()

    private struct Pair: Hashable {
        let a: String
        let b: String
    }

    /// GPT-2's map from bytes to printable characters, so BPE never sees whitespace or control bytes.
    private static let byteEncoder: [UInt8: String] = {
        var bytes = Array(33...126) + Array(161...172) + Array(174...255)
        var chars = bytes
        var extra = 0
        for b in 0..<256 where !bytes.contains(b) {
            bytes.append(b)
            chars.append(256 + extra)
            extra += 1
        }
        return Dictionary(uniqueKeysWithValues: zip(bytes, chars).map { (UInt8($0), String(UnicodeScalar(UInt32($1))!)) })
    }()

    private static let pattern = try! NSRegularExpression(
        pattern: "<\\|startoftext\\|>|<\\|endoftext\\|>|'s|'t|'re|'ve|'m|'ll|'d|[\\p{L}]+|[\\p{N}]|[^\\s\\p{L}\\p{N}]+")

    init(vocab: URL, merges: URL) throws {
        encoder = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: vocab))
        let lines = try String(contentsOf: merges, encoding: .utf8).split(separator: "\n").dropFirst()
        var ranks: [Pair: Int] = [:]
        for (i, line) in lines.enumerated() {
            let parts = line.split(separator: " ")
            if parts.count == 2 { ranks[Pair(a: String(parts[0]), b: String(parts[1]))] = i }
        }
        self.ranks = ranks
    }

    /// Start token, the text's tokens (cut to fit), end token, then zeros up to 77.
    func encode(_ text: String) -> [Int] {
        let cleaned = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let range = NSRange(cleaned.startIndex..., in: cleaned)
        var ids: [Int] = []
        for match in Self.pattern.matches(in: cleaned, range: range) {
            guard let r = Range(match.range, in: cleaned) else { continue }
            let word = cleaned[r].utf8.map { Self.byteEncoder[$0]! }.joined()
            ids += bpe(word).compactMap { encoder[$0] }
        }
        let start = encoder["<|startoftext|>"]!, end = encoder["<|endoftext|>"]!
        let body = Array(ids.prefix(Self.contextLength - 2))
        return [start] + body + [end] + Array(repeating: 0, count: Self.contextLength - body.count - 2)
    }

    /// Merges the word's characters pair by pair, lowest-ranked merge first.
    private func bpe(_ token: String) -> [String] {
        if let cached = lock.withLock({ cache[token] }) { return cached }
        var word = token.map(String.init)
        word[word.count - 1] += "</w>"
        while word.count > 1 {
            var best: (rank: Int, index: Int)?
            for i in 0..<(word.count - 1) {
                if let rank = ranks[Pair(a: word[i], b: word[i + 1])], rank < best?.rank ?? .max { best = (rank, i) }
            }
            guard let best else { break }
            let first = word[best.index], second = word[best.index + 1]
            var merged: [String] = []
            var i = 0
            while i < word.count {
                if i < word.count - 1, word[i] == first, word[i + 1] == second {
                    merged.append(first + second)
                    i += 2
                } else {
                    merged.append(word[i])
                    i += 1
                }
            }
            word = merged
        }
        lock.withLock { cache[token] = word }
        return word
    }
}
