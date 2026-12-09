import Foundation
import AVFoundation

@main struct NotetakerEngineTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = LiveNotetakerEngine(store: LiveSessionStore(root: root), decode: { samples, _, _, _ in
            precondition(samples.count <= 48000)
            return [WhisperSegment(start: 0, end: 1, text: "Xin chào")]
        })
        var releases = 0
        await engine.start(model: root.appendingPathComponent("missing.bin"), language: "vi", prompt: "", release: { releases += 1 })
        precondition(releases == 1 && engine.canStart)
        precondition(engine.error != nil)
        engine.error = nil
        engine.enqueue([LiveSpeechWindow(samples: Array(repeating: 0.1, count: 16000), start: 2, speaker: 0)])
        await engine.finishTranscription()
        precondition(engine.session.turns.first?.text == "Xin chào")
        precondition(engine.session.turns.first?.start == 2)
        enum SummaryFailure: Error { case unavailable }
        engine.session.summary = "Keep this summary"
        await engine.summarize { _ in throw SummaryFailure.unavailable }
        precondition(engine.session.summary == "Keep this summary")
        precondition(engine.session.turns.first?.text == "Xin chào")
        precondition(!engine.isSummarizing)
        await engine.summarize { text in
            precondition(text.contains("Xin chào"))
            return "## Tóm tắt\nXin chào"
        }
        precondition(engine.session.summary.contains("Tóm tắt"))
        engine.pin(text: "Ý chính")
        engine.save()
        let stored = try LiveSessionStore(root: root).load()
        precondition(stored.first?.bookmarks.count == 1)
        let eq = LiveAudioProcessing.roomEQ(enabled: true)
        precondition(eq.bands.count == 1 && eq.bands[0].filterType == .highPass)
        precondition(eq.bands[0].frequency == 80 && !eq.bands[0].bypass && !eq.bypass)
        precondition(LiveAudioProcessing.roomEQ(enabled: false).bypass)
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let audio = root.appendingPathComponent("fixture.m4a")
        let sink = try LiveAudioSink(format: format, destination: audio, boost: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000)!
        buffer.frameLength = 16000
        for i in 0..<16000 { buffer.floatChannelData![0][i] = Float(sin(Double(i) * 2 * .pi * 220 / 16000)) * 0.04 }
        sink.append(buffer)
        let snapshot = sink.finish()
        precondition(snapshot.error == nil && snapshot.duration > 0.9)
        precondition(snapshot.windows.first?.samples.map(abs).max() ?? 0 > 0.04)
        precondition(snapshot.windows.allSatisfy { $0.samples.allSatisfy { abs($0) <= 0.98 } })
        let file = try AVAudioFile(forReading: audio)
        precondition(file.fileFormat.channelCount == 1 && file.fileFormat.sampleRate == 16000)
        precondition(file.length > 0)
        let publicStore = LiveSessionStore.forEdition(applicationSupport: root, company: false)
        let companyStore = LiveSessionStore.forEdition(applicationSupport: root, company: true)
        try companyStore.save(engine.session)
        try FileManager.default.copyItem(at: audio, to: companyStore.root.appendingPathComponent(engine.session.audioName))
        let publicSessions = try publicStore.load()
        precondition(publicSessions.isEmpty && !FileManager.default.fileExists(atPath: publicStore.root.appendingPathComponent(engine.session.audioName).path))
        let blockedPath = root.appendingPathComponent("not-a-directory")
        try Data().write(to: blockedPath)
        let blocked = LiveNotetakerEngine(store: LiveSessionStore(root: blockedPath))
        blocked.updateNotes("Keep these unsaved notes")
        let originalID = blocked.session.id
        blocked.newSession()
        blocked.open(LiveSession(title: "Other session"))
        precondition(blocked.session.id == originalID && blocked.session.notes == "Keep these unsaved notes")
        precondition(!blocked.prepareToLeaveSession())
        let export = root.appendingPathComponent("recovered.md")
        try blocked.writeExport(to: export, vietnamese: false)
        precondition(blocked.prepareToLeaveSession())
        blocked.newSession()
        precondition(blocked.session.id != originalID)
        print("PASS: async engine decode, absolute timestamps, bookmarks, local persistence, real AAC fixture write")
    }
}
