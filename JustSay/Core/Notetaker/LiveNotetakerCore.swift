import Foundation

struct LiveTurn: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String
    var speaker: Int
}

/// Labels are pause-based suggestions, not voice identity / diarization.
struct LiveTranscriptMerger: Sendable {
    var turns: [LiveTurn] = []
    mutating func append(text: String, start: Double, end: Double, speaker: Int) {
        let words = text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, start.isFinite, end.isFinite, end >= start else { return }
        var incoming = words
        if let last = turns.last, start <= last.end + 0.6, last.speaker == speaker {
            let previous = last.text.split(whereSeparator: \.isWhitespace).map(String.init)
            let normalize: (String) -> String = { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
            let maxOverlap = min(32, min(previous.count, incoming.count))
            if maxOverlap > 0 {
                for count in stride(from: maxOverlap, through: 1, by: -1) {
                    if previous.suffix(count).map(normalize) == incoming.prefix(count).map(normalize) {
                        incoming.removeFirst(count); break
                    }
                }
            }
            if !incoming.isEmpty { turns[turns.count - 1].text += " " + incoming.joined(separator: " ") }
            turns[turns.count - 1].end = max(last.end, end)
        } else {
            turns.append(LiveTurn(start: max(0, start), end: end, text: incoming.joined(separator: " "), speaker: speaker))
        }
    }
}

enum LiveNoteStamp {
    static func edit(old: String, new: String, time: Double) -> String {
        guard new != old, new.count > old.count else { return new }
        let stamp = "[\(LiveSession.time(time))] "
        if old.isEmpty { return stamp + new.replacingOccurrences(of: "\n", with: "\n" + stamp) }
        // Only new lines at the insertion point are stamped, never existing paragraphs.
        let prefix = zip(old, new).prefix(while: { $0 == $1 }).count
        let oldTail = old.dropFirst(prefix)
        let newTail = new.dropFirst(prefix)
        let insertedCount = max(0, newTail.count - oldTail.count)
        let inserted = String(newTail.prefix(insertedCount))
        guard inserted.contains("\n") else { return new }
        return String(new.prefix(prefix)) + inserted.replacingOccurrences(of: "\n", with: "\n" + stamp) + newTail.dropFirst(insertedCount)
    }
}

struct LiveBookmark: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var time: Double
    var text: String
}

struct LiveSession: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var date = Date()
    var title = ""
    var duration: Double = 0
    var turns: [LiveTurn] = []
    var speakerNames: [Int: String] = [:]
    var notes = ""
    var bookmarks: [LiveBookmark] = []
    var summary = ""
    var waveform: [Float] = []
    var audioName: String { id.uuidString + ".m4a" }
    var hasContent: Bool {
        duration > 0 || !title.isEmpty || !turns.isEmpty || !speakerNames.isEmpty || !notes.isEmpty || !bookmarks.isEmpty || !summary.isEmpty
    }
    static func time(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.isFinite ? seconds : 0))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
    func markdown(vietnamese: Bool = false) -> String {
        let transcript = turns.map { turn in
            let name = speakerNames[turn.speaker] ?? "\(vietnamese ? "Người nói" : "Speaker") \(turn.speaker + 1)"
            return "[\(Self.time(turn.start))] **\(name)**: \(turn.text)"
        }.joined(separator: "\n\n")
        let pins = bookmarks.map { "- [\(Self.time($0.time))] \($0.text)" }.joined(separator: "\n")
        return "# \(title)\n\n## \(vietnamese ? "Tóm tắt" : "Summary")\n\(summary)\n\n## \(vietnamese ? "Bản chép lời" : "Transcript")\n\(transcript)\n\n## \(vietnamese ? "Ghi chú nhanh" : "Scratchpad")\n\(notes)\n\n## \(vietnamese ? "Mốc đánh dấu" : "Bookmarks")\n\(pins)\n"
    }
}

struct LiveSessionStore {
    let root: URL
    init(root: URL) { self.root = root }
    static func forEdition(applicationSupport: URL, company: Bool) -> Self {
        let data = applicationSupport.appendingPathComponent("JustSay", isDirectory: true)
        let edition = company ? data.appendingPathComponent("Company", isDirectory: true) : data
        return Self(root: edition.appendingPathComponent("RealWorldNotes", isDirectory: true))
    }
    func save(_ session: LiveSession) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(session).write(to: root.appendingPathComponent(session.id.uuidString + ".json"), options: .atomic)
    }
    func load() throws -> [LiveSession] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(LiveSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }
}
