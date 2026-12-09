// Permission-free core regression/integration runner. Compile with the core sources.
import Foundation
import AVFoundation

@main struct AudioCoreTests {
    @MainActor static func main() async throws {
        let segment = WhisperSegment(start: 0.25, end: 1.5, text: "hello")
        let encoded = try JSONEncoder().encode(segment)
        let decoded = try JSONDecoder().decode(WhisperSegment.self, from: encoded)
        precondition(decoded == segment)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let models = ModelManager(directory: root)
        precondition(ModelManager.catalog.contains("ggml-base.en.bin"))
        precondition(!models.installed("ggml-base.en.bin"))
        precondition(models.url(for: "ggml-base.en.bin").lastPathComponent == "ggml-base.en.bin")
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let input = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 48000)!
        input.frameLength = 48000
        for channel in 0..<2 {
            for i in 0..<48000 { input.floatChannelData![channel][i] = 0.25 }
        }
        let resampler = try AudioResampler(format: stereo)
        let output = try resampler.convert(input)
        print("Resampled frames:", output.count)
        precondition(abs(output.count - 16000) < 100)
        precondition(output.allSatisfy(\.isFinite))
        let wav = root.appendingPathComponent("test.wav")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try AudioPCM.write(samples: output, to: wav)
        let roundTrip = try AudioPCM.read(file: wav)
        precondition(roundTrip.count == output.count)
        var slices: [[Float]] = []
        try AudioPCM.readChunks(file: wav, sampleLimit: 4096) { slices.append($0) }
        precondition(slices.count > 1 && slices.allSatisfy { $0.count <= 4096 })
        precondition(slices.dropLast().allSatisfy { $0.count == 4096 })
        precondition(slices.flatMap { $0 } == roundTrip)
        precondition(abs(roundTrip[1000] - 0.25) < 0.01)
        let systemWav = root.appendingPathComponent("system.wav")
        let mixedWav = root.appendingPathComponent("mixed.wav")
        try AudioPCM.write(samples: [Float](repeating: 0.5, count: 8000), to: systemWav)
        try MeetingAudioMixer.mix(microphone: wav, system: systemWav, to: mixedWav)
        let mixed = try AudioPCM.read(file: mixedWav)
        precondition(mixed.count == output.count)
        precondition(abs(mixed[1000] - 0.375) < 0.01)
        precondition(abs(mixed[12000] - 0.125) < 0.01)
        let capture = AudioCaptureManager()
        precondition(capture.stop().isEmpty)
        let recorder = MeetingAudioRecorder()
        do { _ = try await recorder.stop(); fatalError("idle stop should fail") } catch {}
        let bridge = WhisperBridge()
        do {
            _ = try await bridge.transcribe(samples: [0], model: root.appendingPathComponent("missing.bin"), language: "en", prompt: "")
            fatalError("missing model should fail")
        } catch {}
        let invalidModel = root.appendingPathComponent("invalid.bin")
        try Data([0]).write(to: invalidModel)
        do {
            _ = try await bridge.transcribe(samples: [.nan], model: invalidModel, language: "en", prompt: "")
            fatalError("nonfinite audio should fail")
        } catch WhisperBridge.WhisperError.invalidAudio {}
        do {
            _ = try await bridge.transcribe(samples: [0], model: invalidModel, language: "not-a-language", prompt: "")
            fatalError("unknown language should fail")
        } catch WhisperBridge.WhisperError.invalidLanguage {}
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            do { try capture.start { _ in }; fatalError("unauthorized capture should fail") } catch AudioError.microphonePermission {}
            do { try await recorder.start(in: root); fatalError("unauthorized recorder should fail") } catch AudioError.microphonePermission {}
        }
        print("PASS: Codable, catalog, resampling, WAV round-trip, unequal-track mix, validation, permission-free lifecycle")
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--integration" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let manager = ModelManager(directory: directory)
            let name = "ggml-base.en.bin"
            if !manager.installed(name) { try await manager.download(name) }
            precondition(manager.installed(name))
            let file = URL(fileURLWithPath: CommandLine.arguments[3])
            let segments = try await bridge.transcribe(file: file, model: manager.url(for: name), language: "en", prompt: "")
            let text = segments.map(\.text).joined(separator: " ")
            print("INFERENCE:", text)
            precondition(text.lowercased().contains("ask not"))
            precondition(segments.allSatisfy { $0.start >= 0 && $0.end >= $0.start })
            let samples = try AudioPCM.read(file: file)
            let direct = try await bridge.transcribe(samples: samples, model: manager.url(for: name), language: "en", prompt: "")
            precondition(direct.map(\.text).joined(separator: " ").lowercased().contains("ask not"))
            let auto = try await bridge.transcribe(samples: samples, model: manager.url(for: name), language: "auto", prompt: "")
            precondition(auto.map(\.text).joined(separator: " ").lowercased().contains("ask not"))
            print("PASS: native official-model download, SHA-256, file + sample + auto-language inference")
        }
    }
}
