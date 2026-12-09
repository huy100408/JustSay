import Foundation
import CryptoKit

@main struct VietnameseModelTests {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let server = CommandLine.arguments[2]
        let payload = Data(String(repeating: "Vietnamese model fixture. ", count: 400_000).utf8)
        let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        func descriptor(_ name: String, _ paths: [String]) -> WhisperModelDescriptor {
            WhisperModelDescriptor(filename: name, title: name, size: Int64(payload.count), sha256: hash,
                                   sources: paths.map { URL(string: server + $0)! }, license: "test", preferredLanguage: "vi")
        }
        let resume = descriptor("resume.bin", ["/range"])
        let ignored = descriptor("ignored.bin", ["/ignore"])
        let fallback = descriptor("fallback.bin", ["/corrupt", "/range"])
        let failure = descriptor("failure.bin", ["/bad-range"])
        let interruption = descriptor("interruption.bin", ["/interrupt"])
        let manager = ModelManager(directory: root, models: [resume, ignored, fallback, failure, interruption])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for model in [resume, ignored, failure] {
            try payload.prefix(73).write(to: manager.partialURL(for: model.filename))
        }
        for model in [resume, ignored, fallback] {
            try await manager.download(model.filename)
            let actual = try Data(contentsOf: manager.url(for: model.filename))
            precondition(actual == payload)
            precondition(manager.installed(model.filename))
            precondition(!FileManager.default.fileExists(atPath: manager.partialURL(for: model.filename).path))
        }
        let corruptReplacement = ModelManager(directory: root, models: [descriptor(resume.filename, ["/corrupt"])])
        do { try await corruptReplacement.download(resume.filename); fatalError("accepted corrupt replacement") }
        catch { precondition(corruptReplacement.installed(resume.filename)) }
        let unchanged = try Data(contentsOf: manager.url(for: resume.filename))
        precondition(unchanged == payload)
        precondition(!FileManager.default.fileExists(atPath: manager.partialURL(for: resume.filename).path))
        do { try await manager.download(failure.filename); fatalError("accepted bad Content-Range") }
        catch { precondition(!manager.installed(failure.filename)) }
        do { try await manager.download(interruption.filename); fatalError("accepted interrupted download") }
        catch { precondition(!manager.installed(interruption.filename)) }
        let retained = try Data(contentsOf: manager.partialURL(for: interruption.filename))
        precondition(retained.count == 8 * 1024 * 1024)
        let relaunched = ModelManager(directory: root, models: [interruption])
        try await relaunched.download(interruption.filename)
        let resumed = try Data(contentsOf: relaunched.url(for: interruption.filename))
        precondition(resumed == payload)
        precondition(ModelManager.preferredLanguage(for: "ggml-phowhisper-medium-q5_0.bin") == "vi")
        precondition(ModelManager.preferredLanguage(for: "ggml-base.en.bin") == "en")
        precondition(ModelManager.preferredLanguage(for: "ggml-large-v3-turbo-q5_0.bin") == "auto")
        precondition(!ModelManager.catalog.contains("ggml-phowhisper-medium.bin"))
        print("PASS model manifest, exact-artifact fallback, Range resume, ignored Range restart, malformed Range rejection, SHA256")
    }
}
