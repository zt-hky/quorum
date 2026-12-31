// Part of FluidAudio 0.18.8, Apache License 2.0, changed for Quorum; see NOTICE.
import Accelerate
import CoreML
import CoreVideo

public enum NeuralError: LocalizedError {
    /// A file of the model is not what it should be, or the model answered without this part.
    case missing(String)

    public var errorDescription: String? {
        switch self { case .missing(let what): "The model has no \(what)" }
    }
}

extension MLMultiArray {
    /// The numbers of an array of 16 bits. `withUnsafeMutableBufferPointer(ofType:)` takes `Float16` only from macOS 15 on.
    func withHalves(_ body: (UnsafeMutableBufferPointer<Float16>) -> Void) {
        withUnsafeMutableBytes { bytes, _ in body(bytes.assumingMemoryBound(to: Float16.self)) }
    }
}

/// Cohere Transcribe 2 Nano on the Neural Engine: up to 35 seconds of speech become text. One thread at a time uses it.
public final class CohereNano {
    /// Frames of 10 ms the encoder takes, and moments of 80 ms it makes of them.
    private static let frames = 3500, moments = 438
    /// Size of the decoder's memory: every token, also of the prompt, takes one slot.
    private static let slots = 256, layers = 4, heads = 4, width = 128
    private static let caches = (0..<layers).flatMap { ["k_cache_\($0)", "v_cache_\($0)"] }
    private static let crossed = (0..<layers).flatMap { ["cross_k_\($0)", "cross_v_\($0)"] }
    private static let end = 3, anyLanguage = 21
    private static let languages = ["en": 62, "fr": 69, "de": 76, "es": 169, "it": 97, "pt": 149, "nl": 60, "pl": 148, "el": 77, "ar": 28,
                                    "ja": 98, "zh": 50, "vi": 194, "ko": 110]
    /// Large enough to take a place out of the attention, small enough for 16 bits.
    private static let closed: Float16 = -10_000

    private let encoder: MLModel, cross: MLModel, decoder: MLModel
    private let vocabulary: [Int: String]
    private let mel = LogMel()

    /// `folder` holds the three compiled models and the vocabulary. The very first time macOS translates them for the chip, which takes
    /// half a minute; after that a second.
    public init(folder: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        func load(_ name: String) throws -> MLModel { try MLModel(contentsOf: folder.appending(path: "\(name).mlmodelc"), configuration: config) }
        encoder = try load("cohere_encoder_v3")
        cross = try load("cohere_cross_kv")
        decoder = try load("cohere_decoder_cache_external_v5_int8")
        let words = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: "vocab.json")))
        vocabulary = Dictionary(uniqueKeysWithValues: words.compactMap { key, word in Int(key).map { ($0, word) } })
    }

    /// 16 kHz mono. Without a language the model finds it by itself. What is longer than 35 seconds is not heard.
    public func transcribe(_ samples: [Int16], language: String? = nil, isCancelled: () -> Bool = { false }) throws -> String {
        let heard = min(samples.count / LogMel.hop, Self.frames)
        guard heard > 0 else { return "" }
        return try autoreleasepool {
            let spoken = try encode(samples, heard)
            // The encoder halves the frames three times.
            let moments = (0..<3).reduce(heard) { n, _ in (n - 1) / 2 + 1 }
            return Self.text(try decode(spoken, moments, language.flatMap { Self.languages[$0] } ?? Self.anyLanguage, isCancelled), vocabulary)
        }
    }

    // MARK: Encoder

    private func encode(_ samples: [Int16], _ heard: Int) throws -> MLFeatureValue {
        let bands = mel(samples, frames: 0..<heard)
        let input = try MLMultiArray(shape: [1, LogMel.bands as NSNumber, Self.frames as NSNumber], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            target.update(repeating: 0)
            for band in 0..<LogMel.bands {
                let row = target.baseAddress! + band * Self.frames, count = vDSP_Length(heard)
                bands.withUnsafeBufferPointer { vDSP_mmov($0.baseAddress! + band, row, 1, count, vDSP_Length(LogMel.bands), 1) }
                guard heard > 1 else { continue }
                // Every band around zero, and equally lively.
                var mean: Float = 0, squares: Float = 0
                vDSP_meanv(row, 1, &mean, count)
                var minus = -mean
                vDSP_vsadd(row, 1, &minus, row, 1, count)
                vDSP_svesq(row, 1, &squares, count)
                var scale = 1 / ((squares / Float(heard - 1)).squareRoot() + 1e-5)
                vDSP_vsmul(row, 1, &scale, row, 1, count)
            }
        }
        let length = try MLMultiArray([Int32(heard)])
        let result = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_features": input, "feature_length": length]))
        guard let spoken = result.featureValue(for: "hidden_states") else { throw NeuralError.missing("hidden_states") }
        return spoken
    }

    // MARK: Decoder

    private func decode(_ spoken: MLFeatureValue, _ moments: Int, _ language: Int, _ isCancelled: () -> Bool) throws -> [Int] {
        // ▁ <|startofcontext|> <|startoftranscript|> <|pnc|> <|verbatim|> and the language
        let prompt = [13764, 7, 4, 5, 221, language]
        let token = try MLMultiArray(shape: [1, 1], dataType: .int32), position = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let past = try Self.mask(Self.slots, open: 0)
        var inputs = ["input_id": token, "position_id": position, "attention_mask": past, "cross_attention_mask": try Self.mask(Self.moments, open: moments)]
            .mapValues(MLFeatureValue.init(multiArray:))
        let meaning = try cross.prediction(from: MLDictionaryFeatureProvider(dictionary: ["encoder_hidden_states": spoken]))
        for name in Self.crossed { inputs[name] = meaning.featureValue(for: name) }
        // The decoder reads its memory from one bank and writes it to the other, so that nothing is allocated for a token.
        let banks = try [Self.bank(), Self.bank()]
        for (name, array) in zip(Self.caches, banks[0]) { inputs[name] = MLFeatureValue(multiArray: array) }
        let targets = [banks[1], banks[0]].map { bank in
            let options = MLPredictionOptions()
            options.outputBackings = Dictionary(uniqueKeysWithValues: zip(Self.caches.map { "\($0)_out" }, bank))
            return options
        }

        var out: [Int] = [], next = prompt[0]
        for step in 0..<Self.slots {
            if isCancelled() { throw CancellationError() }
            if step < prompt.count { next = prompt[step] }
            token[0] = next as NSNumber
            position[0] = step as NSNumber
            past.withHalves { $0[step] = 0 }
            // Whatever Core ML hands out for a token is let go with it; kept longer, it uses up the memory shared with the chip.
            next = try autoreleasepool {
                let result = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs), options: targets[step & 1])
                // The bank, or an array of Core ML's own when it could not write there.
                for name in Self.caches {
                    guard let memory = result.featureValue(for: "\(name)_out") else { throw NeuralError.missing(name) }
                    inputs[name] = memory
                }
                guard step >= prompt.count - 1 else { return next }
                guard let scores = result.featureValue(for: "logits")?.multiArrayValue else { throw NeuralError.missing("logits") }
                return scores.withUnsafeBufferPointer(ofType: Float.self) { Int(vDSP.indexOfMaximum($0).0) }
            }
            guard step >= prompt.count - 1 else { continue }
            if next == Self.end { break }
            out.append(next)
        }
        return out
    }

    /// The first `open` places may be attended to.
    private static func mask(_ count: Int, open: Int) throws -> MLMultiArray {
        let mask = try MLMultiArray(shape: [1, 1, 1, count as NSNumber], dataType: .float16)
        mask.withHalves { mask in for i in 0..<count { mask[i] = i < open ? 0 : closed } }
        return mask
    }

    /// Empty memory of the decoder in a form that the chip reads and writes in place.
    private static func bank() throws -> [MLMultiArray] {
        try caches.map { name in
            var buffer: CVPixelBuffer?
            let height = heads * slots, wish = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_OneComponent16Half, wish, &buffer)
            // Emptied before it becomes an array: an array that was looked into is no longer written in place.
            guard let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw NeuralError.missing(name) }
            memset(CVPixelBufferGetBaseAddress(buffer)!, 0, CVPixelBufferGetBytesPerRow(buffer) * height)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return MLMultiArray(pixelBuffer: buffer, shape: [1, heads as NSNumber, slots as NSNumber, width as NSNumber])
        }
    }

    // MARK: Text

    /// Characters that are not in the vocabulary come as their bytes, "<0xE1>" and so on.
    static func text(_ tokens: [Int], _ vocabulary: [Int: String]) -> String {
        var out = "", bytes: [UInt8] = []
        func spell() {
            out += String(decoding: bytes, as: UTF8.self)
            bytes = []
        }
        for token in tokens where token > 4 {
            guard let piece = vocabulary[token], !piece.hasPrefix("<|") else { continue }
            if piece.count == 6, piece.hasPrefix("<0x"), let byte = UInt8(piece.dropFirst(3).prefix(2), radix: 16) {
                bytes.append(byte)
            } else {
                spell()
                out += piece
            }
        }
        spell()
        return out.replacing("\u{2581}", with: " ").trimmingCharacters(in: .whitespaces)
    }
}
