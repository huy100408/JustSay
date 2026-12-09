import Foundation

@main struct NotetakerCoreTests {
    static func main() throws {
        var timeline = LiveTranscriptMerger()
        timeline.append(text: "Xin chào cả lớp", start: 0, end: 3, speaker: 0)
        timeline.append(text: "cả lớp hôm nay học Swift", start: 2.5, end: 5.5, speaker: 0)
        precondition(timeline.turns.map(\.text).joined(separator: " ") == "Xin chào cả lớp hôm nay học Swift")
        timeline.append(text: "Swift", start: 5, end: 6, speaker: 0)
        precondition(timeline.turns.count == 1)
        timeline.append(text: "Cảm ơn", start: 8, end: 9, speaker: 1)
        precondition(timeline.turns.count == 2)
        var gate = LiveSpeechWindows()
        let voice = (0..<32000).map { Float(sin(Double($0) * 2 * .pi * 220 / 16000)) * 0.08 }
        precondition(gate.append(Array(repeating: 0, count: 16000)).isEmpty)
        var chunks = gate.append(voice)
        chunks += gate.append(Array(repeating: 0, count: 20800))
        precondition(chunks.count == 1 && chunks[0].speaker == 0)
        precondition(abs(chunks[0].start - 1) < 0.03)
        chunks += gate.append(voice)
        chunks += gate.finish()
        precondition(chunks.count == 2 && chunks[1].speaker == 1)
        precondition(chunks.allSatisfy { $0.samples.count <= 48000 })
        var long = LiveSpeechWindows()
        let windows = long.append(voice + voice + voice) + long.finish()
        precondition(windows.count >= 2 && windows.allSatisfy { $0.samples.count <= 48000 })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LiveSessionStore(root: root)
        var session = LiveSession()
        session.turns = timeline.turns
        session.notes = "[00:02] ghi chú"
        session.bookmarks = [LiveBookmark(time: 2, text: "Ý chính")]
        try store.save(session)
        let loaded = try store.load()
        precondition(loaded == [session])
        precondition(session.markdown(vietnamese: true).contains("Người nói 1"))
        precondition(LiveNoteStamp.edit(old: "", new: "Ghi chú", time: 165) == "[02:45] Ghi chú")
        precondition(LiveNoteStamp.edit(old: "[00:01] One", new: "[00:01] One\n", time: 7) == "[00:01] One\n[00:07] ")
        print("PASS: merge, VAD silence, pause turns, bounded windows, persistence, Vietnamese export, automatic note timestamps")
    }
}
