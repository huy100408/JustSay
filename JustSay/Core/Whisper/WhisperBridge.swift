import Foundation
import AVFoundation
import Whisper
import Metal

struct WhisperSegment: Codable, Hashable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

actor WhisperBridge {
    private final class ModelContext {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { whisper_free(pointer) }
    }
    private let reuseModel: Bool
    private var cached: (url: URL, handle: ModelContext)?
    init(reuseModel: Bool = false) { self.reuseModel = reuseModel }
    func unload() { cached = nil }
    func transcribe(file: URL, model: URL, language: String, prompt: String) throws -> [WhisperSegment] {
        try withContext(model: model, language: language) { context in
            var offset = 0
            var result: [WhisperSegment] = []
            try AudioPCM.readChunks(file: file, sampleLimit: 16_000 * 120) { chunk in
                let start = Double(offset) / 16_000
                result += try decode(chunk, context: context, language: language, prompt: prompt).map { segment in
                    WhisperSegment(start: start + segment.start, end: start + segment.end, text: segment.text)
                }
                offset += chunk.count
            }
            return result
        }
    }
    func transcribe(samples: [Float], model: URL, language: String, prompt: String) throws -> [WhisperSegment] {
        guard !samples.isEmpty else { return [] }
        guard samples.count <= Int(Int32.max), samples.allSatisfy(\.isFinite) else { throw WhisperError.invalidAudio }
        return try withContext(model: model, language: language) { context in
            try decode(samples, context: context, language: language, prompt: prompt)
        }
    }
    private func withContext<T>(model: URL, language: String, run: (OpaquePointer) throws -> T) throws -> T {
        guard FileManager.default.isReadableFile(atPath: model.path) else { throw WhisperError.modelUnavailable }
        guard language == "auto" || language.withCString({ whisper_lang_id($0) }) >= 0 else { throw WhisperError.invalidLanguage }
        try Task.checkCancellation()
        if let cached, cached.url == model { return try run(cached.handle.pointer) }
        cached = nil
        var contextParameters = whisper_context_default_params()
        #if arch(arm64)
        contextParameters.use_gpu = MTLCreateSystemDefaultDevice() != nil
        #else
        contextParameters.use_gpu = false
        #endif
        let context: OpaquePointer? = model.path.withCString { path in
            if let accelerated = whisper_init_from_file_with_params(path, contextParameters) { return accelerated }
            guard contextParameters.use_gpu else { return nil }
            contextParameters.use_gpu = false
            return whisper_init_from_file_with_params(path, contextParameters)
        }
        guard let context else { throw WhisperError.modelUnavailable }
        if reuseModel {
            cached = (model, ModelContext(context))
            return try run(context)
        }
        defer { whisper_free(context) }
        return try run(context)
    }
    private func decode(_ samples: [Float], context: OpaquePointer, language: String, prompt: String) throws -> [WhisperSegment] {
        let window = 16_000 * 30
        if samples.count > window {
            return try stride(from: 0, to: samples.count, by: window).flatMap { offset in
                try decode(Array(samples[offset..<min(offset + window, samples.count)]), context: context, language: language, prompt: prompt).map {
                    WhisperSegment(start: $0.start + Double(offset) / 16_000,
                                   end: $0.end + Double(offset) / 16_000, text: $0.text)
                }
            }
        }
        guard samples.allSatisfy(\.isFinite) else { throw WhisperError.invalidAudio }
        // Decoder no_speech_thold alone can still emit tokens on digital silence.
        // A very low floor rejects silence without acting as a far-field speech gate.
        guard !samples.isEmpty,
              samples.reduce(0.0, { $0 + Double($1) * Double($1) }) / Double(samples.count) > 1e-10 else { return [] }
        try Task.checkCancellation()
        var parameters = Self.decodingParameters()
        let effectiveLanguage = language == "auto" && whisper_is_multilingual(context) == 0 ? "en" : language
        // whisper's synchronous C callback runs on the calling task; no UI work here.
        parameters.abort_callback = { _ in Task<Never, Never>.isCancelled }
        let result = effectiveLanguage.withCString { languagePointer in
            WhisperDecodingPolicy.initialPrompt(language: language, dictionaryPrompt: prompt).withCString { promptPointer in
                parameters.language = languagePointer
                parameters.initial_prompt = promptPointer
                return samples.withUnsafeBufferPointer { buffer in
                    whisper_full(context, parameters, buffer.baseAddress, Int32(buffer.count))
                }
            }
        }
        try Task.checkCancellation()
        guard result == 0 else { throw WhisperError.inferenceFailed(result) }
        return (0..<whisper_full_n_segments(context)).map { index in
            WhisperSegment(start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                           end: Double(whisper_full_get_segment_t1(context, index)) / 100,
                           text: VietnameseTextNormalizer.normalize(String(cString: whisper_full_get_segment_text(context, index))))
        }
    }
    nonisolated static func decodingParameters() -> whisper_full_params {
        var parameters = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        parameters.n_threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 1)))
        parameters.translate = false
        parameters.print_progress = false
        parameters.print_realtime = false
        parameters.print_timestamps = false
        parameters.print_special = false
        parameters.no_context = true
        // v1.7.6 has no carry_initial_prompt field. decode bounds calls to 30s
        // and seeds every call, never generated text as context.
        parameters.no_speech_thold = WhisperDecodingPolicy.noSpeechThreshold
        parameters.logprob_thold = WhisperDecodingPolicy.logProbabilityThreshold
        parameters.suppress_blank = WhisperDecodingPolicy.suppressBlank
        parameters.single_segment = false
        // detect_language means detect-only, not auto transcription.
        parameters.detect_language = false
        return parameters
    }
    enum WhisperError: LocalizedError {
        case modelUnavailable, invalidAudio, invalidLanguage, inferenceFailed(Int32)
        var errorDescription: String? {
            switch self {
            case .modelUnavailable: "The Whisper model is missing or invalid."
            case .invalidAudio: "Whisper requires finite mono 16 kHz audio samples."
            case .invalidLanguage: "Unsupported transcription language."
            case .inferenceFailed(let code): "Whisper transcription failed (\(code))."
            }
        }
    }
}
