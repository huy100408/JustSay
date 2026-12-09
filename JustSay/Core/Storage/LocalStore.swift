import Foundation

struct Note: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case dictation, meeting, scratchpad }
    var id = UUID()
    var date = Date()
    var kind: Kind
    var text: String
    var source: String
    var summary: String? = nil
    var audioName: String? = nil
    var title: String {
        let content = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return content.isEmpty ? kind.rawValue.capitalized : String(content.prefix(86))
    }
    var markdown: String {
        var output = "# \(kind.rawValue.capitalized) · \(date.formatted(date: .abbreviated, time: .shortened))\n\n"
        if let summary, !summary.isEmpty { output += summary + "\n\n" }
        return output + "## Transcript\n\n\(text)\n"
    }
}

enum HistoryWriteResult {
    case saved, inMemory(reason: String)
    static func persist(_ write: () throws -> Void) -> Self {
        do { try write(); return .saved }
        catch { return .inMemory(reason: error.localizedDescription) }
    }
    var isSaved: Bool { warning == nil }
    var warning: String? {
        guard case let .inMemory(reason) = self else { return nil }
        return "Some history is only in memory. Copy or export it before quitting. \(reason)"
    }
    func message(success: String) -> String { warning ?? success }
}

struct LocalStore {
    let root: URL
    var audio: URL { root.appendingPathComponent("Audio", isDirectory: true) }
    var models: URL { root.appendingPathComponent("Models", isDirectory: true) }
    private var notes: URL { root.appendingPathComponent("history.json") }

    init(root: URL) throws {
        self.root = root
        for directory in [root, audio, models] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }
    func load() throws -> [Note] {
        do { return try JSONDecoder().decode([Note].self, from: Data(contentsOf: notes)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }
    func save(_ entries: [Note]) throws {
        try JSONEncoder().encode(entries).write(to: notes, options: .atomic)
    }
    func audioURL(for filename: String) -> URL? {
        guard !filename.isEmpty, filename == (filename as NSString).lastPathComponent,
              !filename.hasPrefix("."), ["m4a", "wav"].contains((filename as NSString).pathExtension.lowercased()) else { return nil }
        let url = audio.appendingPathComponent(filename, isDirectory: false)
        guard url.resolvingSymlinksInPath().deletingLastPathComponent() == audio.resolvingSymlinksInPath() else { return nil }
        return url
    }
}
