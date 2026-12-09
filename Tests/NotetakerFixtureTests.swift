import Foundation

/// Optional real whisper.cpp inference on a local speech fixture; no microphone calls.
@main struct NotetakerFixtureTests {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else {
            print("Usage: NotetakerFixtureTests model.bin fixture.wav"); return
        }
        let model = URL(fileURLWithPath: CommandLine.arguments[1])
        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        let samples = try AudioPCM.read(file: fixture)
        var pipeline = LiveSpeechWindows()
        var windows: [LiveSpeechWindow] = []
        for start in stride(from: 0, to: samples.count, by: 1600) {
            windows += pipeline.append(Array(samples[start..<min(start + 1600, samples.count)]))
        }
        windows += pipeline.finish()
        precondition(!windows.isEmpty && windows.allSatisfy { $0.samples.count <= 48000 })
        let bridge = WhisperBridge(reuseModel: true)
        var merger = LiveTranscriptMerger()
        for window in windows {
            let segments = try await bridge.transcribe(samples: window.samples, model: model, language: "en", prompt: "")
            merger.append(text: segments.map(\.text).joined(separator: " "), start: window.start, end: window.start + Double(window.samples.count) / 16000, speaker: window.speaker)
        }
        let text = merger.turns.map(\.text).joined(separator: " ")
        print("NATIVE LIVE FIXTURE:", text)
        precondition(text.lowercased().contains("country"))
        precondition(merger.turns.allSatisfy { $0.start >= 0 && $0.end >= $0.start })
        print("PASS: real fixture → 20ms VAD → bounded 3s overlap windows → native whisper.cpp → timestamped merged transcript")
    }
}
