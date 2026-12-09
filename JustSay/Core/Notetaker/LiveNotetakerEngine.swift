import AppKit
import AVFoundation
import AudioToolbox
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor final class LiveNotetakerEngine: ObservableObject {
    typealias Decoder = @Sendable ([Float], URL, String, String) async throws -> [WhisperSegment]
    enum Phase { case idle, authorizing, recording, finishing }
    @Published private(set) var phase: Phase = .idle
    @Published var session = LiveSession()
    @Published private(set) var sessions: [LiveSession] = []
    @Published private(set) var devices: [LiveInputDevice] = []
    @Published var selectedDevice: UInt32 = 0
    @Published var roomBoost = false { didSet { eq?.bypass = !roomBoost; sink?.setBoost(roomBoost) } }
    @Published private(set) var level: Float = 0
    @Published private(set) var interim = ""
    @Published private(set) var playbackTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isSummarizing = false
    @Published var error: String?
    private let store: LiveSessionStore
    private let decode: Decoder
    private let bridge = WhisperBridge(reuseModel: true)
    private var engine: AVAudioEngine?
    private var eq: AVAudioUnitEQ?
    private var sink: LiveAudioSink?
    private var timer: Timer?
    private var playbackTimer: Timer?
    private var player: AVAudioPlayer?
    private var configurationObserver: NSObjectProtocol?
    private var pending: [LiveSpeechWindow] = []
    private var worker: Task<Void, Never>?
    private var model = URL(fileURLWithPath: "/")
    private var language = "auto"
    private var prompt = ""
    private var merger = LiveTranscriptMerger()
    private var releaseCapture: (() -> Void)?
    private var run = UUID()
    private var exportedSnapshot: LiveSession?
    @Published private(set) var unsaved = false
    var active: Bool { phase != .idle }
    var canStart: Bool { !active && !isSummarizing }
    init(store: LiveSessionStore, decode: Decoder? = nil) {
        self.store = store
        let bridge = self.bridge
        self.decode = decode ?? { samples, model, language, prompt in
            try await bridge.transcribe(samples: samples, model: model, language: language, prompt: prompt)
        }
        do { sessions = try store.load() } catch { self.error = error.localizedDescription }
    }
    func refreshDevices() { devices = LiveInputDevice.available() }
    /// The caller acquires AppState's exclusive capture lease before invoking this.
    /// The lease is released once, after capture, final decoding and persistence finish.
    func start(model: URL, language: String, prompt: String, release: @escaping () -> Void) async {
        guard canStart, prepareToLeaveSession() else { release(); return }
        releaseCapture = release; phase = .authorizing; error = nil
        let token = UUID(); run = token
        do {
            guard FileManager.default.isReadableFile(atPath: model.path) else { throw CocoaError(.fileReadNoSuchFile) }
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            let authorized: Bool
            if status == .authorized { authorized = true }
            else if status == .notDetermined { authorized = await AVCaptureDevice.requestAccess(for: .audio) }
            else { authorized = false }
            guard authorized else { throw LiveCaptureError.permission }
            guard run == token, phase == .authorizing else { return }
            stopPlayback()
            self.model = model; self.language = language; self.prompt = prompt
            try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let next = LiveSession()
            let audio = AVAudioEngine()
            let input = audio.inputNode
            // Set only this AudioUnit's device; never kAudioHardwarePropertyDefaultInputDevice.
            if selectedDevice != 0 {
                guard let unit = input.audioUnit else { throw LiveCaptureError.input }
                var device = selectedDevice
                let result = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<UInt32>.size))
                guard result == noErr else { throw LiveCaptureError.device(result) }
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw LiveCaptureError.input }
            let eq = LiveAudioProcessing.roomEQ(enabled: roomBoost)
            audio.attach(eq)
            audio.connect(input, to: eq, format: format)
            audio.connect(eq, to: audio.mainMixerNode, format: format)
            audio.mainMixerNode.outputVolume = 0
            let sink = try LiveAudioSink(format: format, destination: store.root.appendingPathComponent(next.audioName), boost: roomBoost)
            eq.installTap(onBus: 0, bufferSize: 1600, format: format) { buffer, _ in sink.append(buffer) }
            do { audio.prepare(); try audio.start() }
            catch { eq.removeTap(onBus: 0); audio.stop(); _ = sink.finish(); throw error }
            session = next; exportedSnapshot = nil; unsaved = false; merger = LiveTranscriptMerger(); interim = ""; playbackTime = 0
            self.engine = audio; self.eq = eq; self.sink = sink; phase = .recording
            configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.phase == .recording else { return }
                    self.error = "Microphone configuration changed. Recording saved. / Micro đã thay đổi. Đã lưu bản ghi."
                    await self.stop()
                }
            }
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
        } catch {
            self.error = error.localizedDescription; phase = .idle
            let release = releaseCapture; releaseCapture = nil; release?()
        }
    }
    private func poll() {
        guard phase == .recording, let sink else { return }
        apply(sink.snapshot())
    }
    private func apply(_ snapshot: LiveAudioSnapshot) {
        session.duration = snapshot.duration; session.waveform = snapshot.waveform; level = snapshot.level
        enqueue(snapshot.windows)
        if let failure = snapshot.error {
            error = failure.localizedDescription
            if phase == .recording { Task { await stop() } }
        }
    }
    func enqueue(_ windows: [LiveSpeechWindow]) {
        pending += windows
        if pending.count > 20 {
            error = LiveCaptureError.backlog.localizedDescription
            if phase == .recording { Task { await stop() } }
        }
        guard worker == nil, !pending.isEmpty else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            while !pending.isEmpty {
                let window = pending.removeFirst()
                do {
                    let segments = try await decode(window.samples, model, language, prompt)
                    let text = segments.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    interim = text
                    // Keep a short genuine decoded interim, then lock into the timeline.
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    let duration = Double(window.samples.count) / 16000
                    merger.append(text: text, start: window.start, end: window.start + duration, speaker: window.speaker)
                    session.turns = merger.turns; interim = ""
                } catch { self.error = error.localizedDescription }
            }
            worker = nil
        }
    }
    func finishTranscription() async { await worker?.value }
    func stop() async {
        guard phase == .recording else { return }
        phase = .finishing; timer?.invalidate(); timer = nil
        if let observer = configurationObserver { NotificationCenter.default.removeObserver(observer); configurationObserver = nil }
        eq?.removeTap(onBus: 0); engine?.stop()
        if let sink { apply(sink.finish()) }
        sink = nil; engine = nil; eq = nil; level = 0
        await finishTranscription()
        await bridge.unload()
        save(); phase = .idle
        let release = releaseCapture; releaseCapture = nil; release?()
    }
    @discardableResult func save() -> Bool {
        let existing = sessions.firstIndex(where: { $0.id == session.id })
        if existing.map({ sessions[$0] == session }) == true || (!session.hasContent && existing == nil) {
            unsaved = false
            return true
        }
        do {
            try store.save(session)
            if let existing { sessions[existing] = session }
            else { sessions.insert(session, at: 0) }
            unsaved = false
            return true
        } catch {
            unsaved = exportedSnapshot != session
            self.error = error.localizedDescription
            return false
        }
    }
    func prepareToLeaveSession() -> Bool {
        guard canStart else { return false }
        if save() || exportedSnapshot == session { return true }
        error = "This session was not saved. Export Markdown or fix local storage before leaving."
        return false
    }
    func open(_ saved: LiveSession) {
        guard prepareToLeaveSession() else { return }
        stopPlayback(); session = saved; exportedSnapshot = nil; unsaved = false; merger.turns = saved.turns; playbackTime = 0
    }
    func newSession() {
        guard prepareToLeaveSession() else { return }
        stopPlayback(); session = LiveSession(); exportedSnapshot = nil; unsaved = false; merger = LiveTranscriptMerger(); playbackTime = 0
    }
    func pin(text: String = "") { session.bookmarks.append(LiveBookmark(time: phase == .recording ? session.duration : playbackTime, text: text)); save() }
    func updateNotes(_ value: String) { session.notes = value; save() }
    func rename(speaker: Int, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { session.speakerNames.removeValue(forKey: speaker) }
        else { session.speakerNames[speaker] = name }
        save()
    }
    func summarize(using generate: (String) async throws -> String) async {
        guard !active, !isSummarizing, !session.turns.isEmpty else { return }
        isSummarizing = true; defer { isSummarizing = false }
        do {
            session.summary = try await generate(session.markdown())
            save()
        } catch { self.error = error.localizedDescription }
    }
    func seek(_ time: Double) {
        guard !active else { return }
        do {
            if player == nil { player = try AVAudioPlayer(contentsOf: store.root.appendingPathComponent(session.audioName)) }
            playbackTime = max(0, min(time, session.duration)); player?.currentTime = playbackTime
        } catch { self.error = error.localizedDescription }
    }
    func play(at time: Double? = nil) {
        guard !active else { return }
        seek(time ?? playbackTime)
        guard let player else { return }
        if player.currentTime >= player.duration { player.currentTime = 0 }
        guard player.play() else { return }
        isPlaying = true; playbackTimer?.invalidate()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let player = self.player else { return }
                self.playbackTime = player.currentTime
                if !player.isPlaying { self.isPlaying = false; self.playbackTimer?.invalidate() }
            }
        }
    }
    func stopPlayback() { player?.stop(); player = nil; isPlaying = false; playbackTimer?.invalidate(); playbackTimer = nil }
    func export(vietnamese: Bool) {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "JustSay-\(session.id.uuidString.prefix(8)).md"
        let snapshot = session
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do { try self?.writeExport(to: url, vietnamese: vietnamese, snapshot: snapshot) }
                catch { self?.error = error.localizedDescription }
            }
        }
    }
    func writeExport(to url: URL, vietnamese: Bool, snapshot: LiveSession? = nil) throws {
        let snapshot = snapshot ?? session
        try snapshot.markdown(vietnamese: vietnamese).write(to: url, atomically: true, encoding: .utf8)
        if snapshot == session { exportedSnapshot = snapshot; unsaved = false; error = nil }
    }
}
