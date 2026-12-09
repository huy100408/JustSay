import Foundation

@main struct VietnameseOfflineTests {
    @MainActor static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        let modelName = "ggml-phowhisper-small-q5_1.bin"
        let manager = ModelManager(directory: directory)
        if CommandLine.arguments[1] == "--prepare" {
            if !manager.installed(modelName) { try await manager.download(modelName) }
            print("Prepared verified PhoWhisper Small Q5_1")
            return
        }
        let parameters = WhisperBridge.decodingParameters()
        precondition(parameters.no_speech_thold == 0.65)
        precondition(parameters.logprob_thold == -1.0)
        precondition(parameters.suppress_blank)
        precondition(!parameters.detect_language && !parameters.translate && parameters.no_context)
        let bridge = WhisperBridge()
        let modelURL = CommandLine.arguments.count > 4 ? URL(fileURLWithPath: CommandLine.arguments[4]) : manager.url(for: modelName)
        let segments = try await bridge.transcribe(file: URL(fileURLWithPath: CommandLine.arguments[3]),
                                                  model: modelURL, language: "vi", prompt: "Việt Nam, Hà Nội")
        let text = segments.map(\.text).joined(separator: " ")
        precondition(!text.isEmpty, "empty Vietnamese inference")
        precondition(text == text.precomposedStringWithCanonicalMapping, "non-NFC transcript")
        if CommandLine.arguments.count <= 4 {
            precondition(text.lowercased().contains("việt nam"), "Vietnamese fixture not recognized: \(text)")
        }
        precondition(segments.allSatisfy { $0.start >= 0 && $0.end >= $0.start })
        let silence = try await bridge.transcribe(samples: [Float](repeating: 0, count: 16_000 * 3),
                                                 model: modelURL, language: "vi", prompt: "")
        precondition(silence.allSatisfy { $0.text.isEmpty }, "silence hallucination: \(silence)")
        if CommandLine.arguments.count > 4 {
            print("PASS converted GGML load/inference/NFC/silence smoke only (NOT accuracy): \(text)")
        } else {
            print("PASS truly offline Vietnamese inference + NFC + timestamps + silence: \(text)")
        }
    }
}
