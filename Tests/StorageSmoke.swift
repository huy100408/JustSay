import Foundation

@main struct StorageSmoke {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LocalStore(root: dir)
        let one = Note(kind: .dictation, text: "Xin chào", source: "TextEdit")
        try store.save([one])
        let loaded = try LocalStore(root: dir).load()
        precondition(loaded == [one], "Unicode history must round trip")
        precondition(store.audioURL(for: "../notes.json") == nil, "Audio reference must not escape its directory")
        precondition(store.audioURL(for: "test.wav")?.deletingLastPathComponent() == store.audio, "Audio reference must be local")
        let meeting = Note(kind: .meeting, text: "Agenda", source: "Meeting", summary: "Summary")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("history.json"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("history.json"), withIntermediateDirectories: false)
        let failed = HistoryWriteResult.persist { try store.save([meeting]) }
        precondition(!failed.isSaved && failed.warning != nil)
        precondition(failed.message(success: "Meeting transcript saved.") != "Meeting transcript saved.",
                     "A failed write must not be reported as a saved meeting")
        precondition(HistoryWriteResult.persist { }.message(success: "Meeting transcript saved.") == "Meeting transcript saved.")
        precondition(meeting.markdown.contains("## Transcript\n\nAgenda"), "Export should retain the raw transcript")
        print("Storage smoke: passed")
    }
}
