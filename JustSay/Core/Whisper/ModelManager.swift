import Foundation
import Combine
import CryptoKit

struct WhisperModelDescriptor: Sendable {
    let filename: String
    let title: String
    let size: Int64
    let sha256: String
    /// Mirrors must serve identical bytes, never a different quantization under the same filename.
    let sources: [URL]
    let license: String
    let preferredLanguage: String
}

@MainActor final class ModelManager: ObservableObject {
    // Official Hugging Face API ?blobs=true / LFS metadata, verified 2026-12-09.
    // Immutable revisions, not mutable /main URLs. See README for provenance/license caveats.
    nonisolated static let models: [WhisperModelDescriptor] = {
        func model(_ name: String, _ title: String, _ repo: String, _ revision: String,
                   _ size: Int64, _ hash: String, _ license: String, _ language: String) -> WhisperModelDescriptor {
            WhisperModelDescriptor(filename: name, title: title, size: size, sha256: hash,
                sources: [URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(name)")!],
                license: license, preferredLanguage: language)
        }
        let official = "5359861c739e955e79d9a303bcbc70fb988958b1"
        return [
            model("ggml-base.en.bin", "Whisper Base English", "ggerganov/whisper.cpp", official, 147964211, "a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002", "MIT", "en"),
            model("ggml-base.bin", "Whisper Base", "ggerganov/whisper.cpp", official, 147951465, "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe", "MIT", "auto"),
            model("ggml-small.bin", "Whisper Small", "ggerganov/whisper.cpp", official, 487601967, "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b", "MIT", "auto"),
            model("ggml-large-v3-turbo-q5_0.bin", "Whisper Large-v3-Turbo Q5_0", "ggerganov/whisper.cpp", official, 574041195, "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", "MIT", "auto"),
            model("ggml-phowhisper-medium-q5_0.bin", "PhoWhisper Medium Q5_0 · Vietnamese", "ben7697/phowhisper-ggml", "f8428dcf139efb71ca8c38015ec3451f11953892", 539212484, "e2cd4ceda28646fc74e48f171fad8ebd75e0ab06817d70349bc42ae2335bfc27", "BSD-3-Clause", "vi"),
            model("ggml-phowhisper-small.bin", "PhoWhisper Small F16 · Vietnamese", "craftmann/phowhisper-ggml", "04090075e10012d4c06e385ca06c255cc2f9fc8c", 487601984, "db8de368e822fce5dcdce7c0c4c80c4b554c27655516dea5ec8c093e22f58785", "BSD-3-Clause (upstream; mirror has no license card)", "vi"),
            model("ggml-phowhisper-small-q5_1.bin", "PhoWhisper Small Q5_1 · Low RAM Vietnamese", "ben7697/phowhisper-ggml", "f8428dcf139efb71ca8c38015ec3451f11953892", 190085504, "c93fb04f6f586de4eb9b82501f371d4b0bdd033e266264a5ab4f787dea25343e", "BSD-3-Clause", "vi"),
            model("ggml-EraX-WoW-Turbo-V1.1-q5_0.bin", "EraX-WoW-Turbo V1.1 Q5_0", "JoaoZaokk/EraX-WoW-Turbo-V1.1-ggml", "1af7ee7fb93d0c325af2289c6e85cc1457a9fea6", 574041195, "2f140355754455e252661a3df3506db02e709aca689c87305a6d5f784b9e227a", "MIT", "vi")
        ]
    }()
    nonisolated static let catalog = models.map(\.filename)
    nonisolated static func preferredLanguage(for name: String) -> String {
        models.first { $0.filename == name }?.preferredLanguage ?? "auto"
    }
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var downloading: Set<String> = []
    let directory: URL
    private let manifest: [String: WhisperModelDescriptor]
    private let session: URLSession
    init(directory: URL, models: [WhisperModelDescriptor] = ModelManager.models, session: URLSession = .shared) {
        self.directory = directory
        self.manifest = Dictionary(uniqueKeysWithValues: models.map { ($0.filename, $0) })
        self.session = session
    }
    func url(for name: String) -> URL { directory.appendingPathComponent(name) }
    func partialURL(for name: String) -> URL { directory.appendingPathComponent(name + ".partial") }
    /// Fast UI availability check. Downloads always SHA256-verify before publishing a file.
    func installed(_ name: String) -> Bool {
        guard let entry = manifest[name],
              let values = try? url(for: name).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) else { return false }
        return values.isRegularFile == true && Int64(values.fileSize ?? 0) == entry.size
    }
    func download(_ name: String) async throws {
        guard let entry = manifest[name] else { throw ModelError.unknownModel }
        guard !downloading.contains(name) else { throw ModelError.alreadyDownloading }
        downloading.insert(name)
        progress[name] = 0
        defer { downloading.remove(name) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var failure: Error = ModelError.httpFailure
        for source in entry.sources {
            do {
                try await fetch(entry, from: source)
                let partial = partialURL(for: name)
                guard try await Self.verify(partial, entry: entry) else {
                    try? FileManager.default.removeItem(at: partial)
                    throw ModelError.checksumMismatch
                }
                try Task.checkCancellation()
                let destination = url(for: name)
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
                } else {
                    try FileManager.default.moveItem(at: partial, to: destination)
                }
                progress[name] = 1
                return
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                failure = error
                // A different mirror must start clean; network errors on the last source
                // retain completed chunks for the next launch. Corrupt bytes are never retained.
                if source != entry.sources.last { try? FileManager.default.removeItem(at: partialURL(for: name)) }
            }
        }
        throw failure
    }
    private func fetch(_ entry: WhisperModelDescriptor, from source: URL) async throws {
        let partial = partialURL(for: entry.filename)
        let fm = FileManager.default
        if !fm.fileExists(atPath: partial.path) { _ = fm.createFile(atPath: partial.path, contents: nil) }
        let file = try FileHandle(forUpdating: partial)
        defer { try? file.close() }
        var offset = Int64(try file.seekToEnd())
        if offset > entry.size { try file.truncate(atOffset: 0); offset = 0 }
        while offset < entry.size {
            try Task.checkCancellation()
            let end = min(offset + 8 * 1024 * 1024 - 1, entry.size - 1)
            var request = URLRequest(url: source)
            request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (temporary, response) = try await session.download(for: request)
            defer { try? fm.removeItem(at: temporary) }
            guard let http = response as? HTTPURLResponse else { throw ModelError.httpFailure }
            let length = Int64((try temporary.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
            if http.statusCode == 206 {
                guard http.value(forHTTPHeaderField: "Content-Range") == "bytes \(offset)-\(end)/\(entry.size)",
                      length == end - offset + 1 else { throw ModelError.invalidRange }
            } else if http.statusCode == 200 {
                // Server ignored Range. Never append a whole response to a partial file.
                guard length == entry.size else { throw ModelError.invalidRange }
                try file.truncate(atOffset: 0)
                try file.seek(toOffset: 0)
                offset = 0
            } else { throw ModelError.httpFailure }
            let input = try FileHandle(forReadingFrom: temporary)
            defer { try? input.close() }
            let committedOffset = offset
            do {
                while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
                    try Task.checkCancellation()
                    try file.write(contentsOf: bytes)
                }
                try file.synchronize()
            } catch {
                try? file.truncate(atOffset: UInt64(committedOffset))
                throw error
            }
            offset += length
            progress[entry.filename] = min(0.99, Double(offset) / Double(entry.size))
        }
    }
    private nonisolated static func verify(_ url: URL, entry: WhisperModelDescriptor) async throws -> Bool {
        let task = Task.detached(priority: .utility) {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var hash = SHA256()
            var size: Int64 = 0
            while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty {
                try Task.checkCancellation()
                size += Int64(data.count)
                hash.update(data: data)
            }
            return size == entry.size && hash.finalize().map { String(format: "%02x", $0) }.joined() == entry.sha256
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    enum ModelError: LocalizedError {
        case unknownModel, alreadyDownloading, httpFailure, checksumMismatch, invalidRange
        var errorDescription: String? {
            switch self {
            case .unknownModel: "Unknown Whisper model."
            case .alreadyDownloading: "This model is already downloading."
            case .httpFailure: "The model server returned an error. Completed chunks are retained for resume."
            case .checksumMismatch: "Model verification failed. Corrupt download discarded."
            case .invalidRange: "The model server returned an invalid byte range."
            }
        }
    }
}
