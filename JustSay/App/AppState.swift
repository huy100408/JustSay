import AppKit
import AVFoundation
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class AppState: ObservableObject {
    enum Operation: Equatable { case idle, authorizing, dictating, scratchpad, meetingStarting, meeting, liveRecording, working }
    enum Fault: LocalizedError {
        case noModel, noMicrophone, noStorage, noSpeech, noProvider, busy
        var errorDescription: String? {
            switch self {
            case .noModel: return "Download and select a Whisper model in Settings → Models."
            case .noMicrophone: return "Grant microphone access in System Settings → Privacy & Security."
            case .noStorage: return "Local storage could not be opened. Check Application Support permissions."
            case .noSpeech: return "No speech was recognized."
            case .noProvider: return "Enable AI and configure a provider in Settings → AI Providers."
            case .busy: return "Finish the current recording or transcription first."
            }
        }
    }
    @Published private(set) var operation: Operation = .idle
    @Published private(set) var notes: [Note] = []
    @Published private(set) var message = ""
    @Published private(set) var historyWarning: String?
    @Published private(set) var micAllowed = false
    @Published private(set) var axAllowed = false
    @Published private(set) var screenAllowed = false
    @Published var section: MainSection = .dashboard
    @Published var fresh = !UserDefaults.standard.bool(forKey: "welcomed")
    @Published var selectedModel = UserDefaults.standard.string(forKey: "model") ?? "ggml-base.bin" {
        didSet { UserDefaults.standard.set(selectedModel, forKey: "model") }
    }
    @Published var language = UserDefaults.standard.string(forKey: "language") ?? "auto" {
        didSet { UserDefaults.standard.set(language, forKey: "language"); hud.model.language = language }
    }
    @Published var vocabulary = UserDefaults.standard.string(forKey: "vocabulary") ?? Edition.companyValue("Vocabulary") {
        didSet { UserDefaults.standard.set(vocabulary, forKey: "vocabulary") }
    }
    @Published var snippets = UserDefaults.standard.string(forKey: "snippets") ?? "" {
        didSet { UserDefaults.standard.set(snippets, forKey: "snippets") }
    }
    @Published var rememberAudio = UserDefaults.standard.bool(forKey: "rememberAudio") {
        didSet { UserDefaults.standard.set(rememberAudio, forKey: "rememberAudio") }
    }
    @Published var aiEnabled = UserDefaults.standard.bool(forKey: "aiEnabled") {
        didSet { UserDefaults.standard.set(aiEnabled, forKey: "aiEnabled") }
    }
    @Published var provider: ProviderConfig {
        didSet { encode(provider, key: "provider") }
    }
    @Published var hold: HotkeyBinding {
        didSet { encode(hold, key: "hold"); refreshPermissions() }
    }
    @Published var toggle: HotkeyBinding {
        didSet { encode(toggle, key: "toggle"); refreshPermissions() }
    }
    let models: ModelManager
    let ai = AIProviderManager()
    let live = LiveNotetakerEngine(store: .forEdition(
        applicationSupport: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
        company: Edition.company
    ))
    private let mic = AudioCaptureManager()
    private let meeting = MeetingAudioRecorder()
    private let whisper = WhisperBridge()
    private let hotkeys = GlobalHotkeyManager()
    private let hud = FloatingNotchHUD()
    private let store: LocalStore?
    var learningShortcut = false
    private var awaitingHoldRelease = false
    private var player: AVAudioPlayer?
    private var armedHold = false
    private var session = UUID()
    private var target: TextInjector.Target?
    private var started = false
    private var permissionObservation: NSObjectProtocol?
    private var hudDismiss: Task<Void, Never>?

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JustSay", isDirectory: true)
        let dataRoot = Edition.company ? root.appendingPathComponent("Company", isDirectory: true) : root
        store = try? LocalStore(root: dataRoot)
        models = ModelManager(directory: root.appendingPathComponent("Models", isDirectory: true))
        let endpoint = Edition.companyValue("Endpoint")
        provider = Self.decode(ProviderConfig.self, key: "provider") ?? ProviderConfig(
            name: endpoint.isEmpty ? "Custom provider" : "Company gateway", endpoint: endpoint,
            model: Edition.companyValue("Model"), kind: endpoint.isEmpty ? nil : .anthropic)
        hold = Self.decode(HotkeyBinding.self, key: "hold") ?? .fn
        toggle = Self.decode(HotkeyBinding.self, key: "toggle") ?? .optionSpace
        if store == nil { historyWarning = Fault.noStorage.localizedDescription }
        do { notes = try store?.load() ?? [] }
        catch {
            storageReadFailed = true
            historyWarning = "Local history could not be read and will not be overwritten: \(error.localizedDescription)"
        }
    }
    private var storageReadFailed = false
    private static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    private func encode<T: Encodable>(_ value: T, key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    func start() {
        if started { return }; started = true
        hud.model.language = language
        hud.model.onSpeechLanguage = { [weak self] in self?.language = $0 }
        refreshPermissions()
        permissionObservation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissions() }
        }
    }
    func finishWelcome() { fresh = false; UserDefaults.standard.set(true, forKey: "welcomed") }
    func refreshPermissions() {
        micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        axAllowed = AXIsProcessTrusted()
        screenAllowed = CGPreflightScreenCaptureAccess()
        guard operation == .idle else { return }
        hotkeys.stop()
        guard axAllowed, !learningShortcut else { return }
        do {
            try hotkeys.install(hold: hold, toggle: toggle, onHold: { [weak self] pressed in
                guard let self else { return }
                self.armedHold = pressed
                if pressed { self.beginVoice(scratchpad: false, pushToTalk: true) }
                else if self.awaitingHoldRelease, self.operation == .dictating { self.stopVoice() }
            }, onToggle: { [weak self] in self?.toggleVoice(scratchpad: false) })
        } catch { message = error.localizedDescription }
    }
    func requestMicrophone() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        let granted = status == .authorized ? true : (status == .notDetermined ? await AVCaptureDevice.requestAccess(for: .audio) : false)
        micAllowed = granted
        return granted
    }
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options); refreshPermissions()
    }
    func requestScreen() {
        _ = CGRequestScreenCaptureAccess(); refreshPermissions()
    }
    /// The room recorder shares a single capture lease with dictation and online meetings.
    func beginLiveCapture() -> Bool {
        guard operation == .idle else { return false }
        operation = .liveRecording
        return true
    }
    func endLiveCapture() {
        if operation == .liveRecording { operation = .idle }
        refreshPermissions()
    }
    func summarizeLive(_ text: String) async throws -> String {
        let template = Edition.companyValue("Template")
        let rules = "Write in the dominant language of the supplied spoken transcript. Use four sections: Summary, Key Takeaways, Action Items, Bookmarks (Vietnamese: Tóm tắt, Ý chính, Việc cần làm, Mốc đánh dấu). Preserve timestamps, avoid invented commitments, and mark unknown owners or due dates."
        guard operation == .idle || operation == .liveRecording else { throw Fault.busy }
        let ownsWork = operation == .idle
        if ownsWork { operation = .working }
        defer { if ownsWork { operation = .idle } }
        return try await meetingSummary(text, template: [rules, template].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
    private func activeModel() throws -> URL {
        guard models.installed(selectedModel) else { throw Fault.noModel }
        return models.url(for: selectedModel)
    }
    var languageForModel: String { selectedModel.hasSuffix(".en.bin") ? "en" : language }
    func selectModel(_ name: String) {
        selectedModel = name
        let preferred = ModelManager.preferredLanguage(for: name)
        if preferred == "vi" || preferred == "en" { language = preferred }
    }
    private func notify(_ message: String) { self.message = message }
    private func flash(_ phase: HUDPhase) {
        hudDismiss?.cancel(); hud.show(phase)
        hudDismiss = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { self?.hud.hide() }
        }
    }
    private func fail(_ error: Error, useHUD: Bool = true) {
        operation = .idle
        notify(error.localizedDescription)
        if useHUD { flash(.error(error.localizedDescription)) }
    }
    @discardableResult private func insert(_ note: Note) -> HistoryWriteResult {
        notes.insert(note, at: 0)
        return save()
    }
    private func save() -> HistoryWriteResult {
        let result: HistoryWriteResult
        if storageReadFailed { result = .inMemory(reason: "Unrecognized or unreadable history was left untouched.") }
        else if let store { result = .persist { try store.save(notes) } }
        else { result = .inMemory(reason: Fault.noStorage.localizedDescription) }
        historyWarning = result.warning
        return result
    }
    private func replace(_ note: Note) -> HistoryWriteResult {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return insert(note) }
        notes[index] = note
        return save()
    }
    func addScratchpad(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }; insert(Note(kind: .scratchpad, text: trimmed, source: "Scratchpad"))
    }
    func toggleVoice(scratchpad: Bool) {
        if operation == .dictating || operation == .scratchpad { stopVoice() }
        else { beginVoice(scratchpad: scratchpad, pushToTalk: false) }
    }
    private func beginVoice(scratchpad: Bool, pushToTalk: Bool) {
        guard operation == .idle else { return }
        hudDismiss?.cancel()
        do { _ = try activeModel() } catch { fail(error); return }
        operation = .authorizing
        awaitingHoldRelease = pushToTalk
        target = scratchpad ? nil : TextInjector.capture()
        let run = UUID(); session = run
        Task { [weak self] in await self?.startVoice(run: run, scratchpad: scratchpad) }
    }
    private func startVoice(run: UUID, scratchpad: Bool) async {
        guard await requestMicrophone() else { fail(Fault.noMicrophone); return }
        guard !awaitingHoldRelease || armedHold else { operation = .idle; hud.hide(); return }
        do {
            try mic.start(meter: { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.session == run, self.operation == .dictating || self.operation == .scratchpad else { return }
                    self.hud.update(level: level)
                }
            }, spectrum: { [weak self] spectrum in
                Task { @MainActor [weak self] in
                    guard let self, self.session == run, self.operation == .dictating || self.operation == .scratchpad else { return }
                    self.hud.update(spectrum: spectrum)
                }
            })
            operation = scratchpad ? .scratchpad : .dictating
            notify(""); hud.show(.listening)
        } catch { fail(error) }
    }
    private func stopVoice() {
        let scratch = operation == .scratchpad
        let samples = mic.stop()
        let microphoneError = mic.lastError
        let target = self.target
        self.target = nil
        awaitingHoldRelease = false
        operation = .working; hud.show(.transcribing)
        Task {
            do {
                if samples.isEmpty, let microphoneError { throw microphoneError }
                let segments = try await whisper.transcribe(samples: samples, model: activeModel(), language: languageForModel,
                    prompt: DictionarySnippetEngine.prompt(vocabulary: vocabulary))
                let raw = Self.join(segments)
                guard !raw.isEmpty else { throw Fault.noSpeech }
                var text = raw
                var warnings: [String] = []
                if let microphoneError { warnings.append("Audio capture was interrupted: \(microphoneError.localizedDescription)") }
                if aiEnabled {
                    hud.show(.polishing)
                    do { text = try await generate(PromptTemplates.cleanup(raw, bundleID: target?.bundleID ?? "")) }
                    catch { warnings.append("AI cleanup failed; kept the local transcript. \(error.localizedDescription)") }
                }
                text = VietnameseTextNormalizer.nfc(DictionarySnippetEngine.apply(text, vocabulary: vocabulary, snippets: snippets))
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = raw }
                var entry = Note(kind: scratch ? .scratchpad : .dictation, text: text, source: target?.bundleID ?? "JustSay!")
                if rememberAudio, let dir = store?.audio {
                    do { entry.audioName = try Self.writeVoice(samples, directory: dir).lastPathComponent }
                    catch { warnings.append("Audio could not be saved: \(error.localizedDescription)") }
                }
                let persistence = insert(entry)
                if let warning = persistence.warning { warnings.append(warning) }
                if !scratch {
                    if let target {
                        do { try await TextInjector.inject(text, into: target) }
                        catch { warnings.append("Not pasted. Copy the dictation from History. \(error.localizedDescription)") }
                    } else { warnings.append("No editable destination was captured. Copy the dictation from History.") }
                }
                operation = .idle
                if !warnings.isEmpty { notify(warnings.joined(separator: " ")) }
                if warnings.isEmpty { flash(scratch ? .saved : .done) }
                else { flash(.error(persistence.isSaved ? "Saved to History" : "History is in memory only")) }
            } catch { fail(error) }
        }
    }
    func toggleMeeting() {
        if operation == .meeting {
            operation = .working
            Task {
                do {
                    let audio = try await meeting.stop()
                    let entry = Note(kind: .meeting, text: "", source: "Meeting", audioName: audio.lastPathComponent)
                    insert(entry)
                    let warning = meeting.lastWarning
                    await transcribeMeeting(entry, audio: audio)
                    if let warning { notify("\(message) Recording was interrupted: \(warning)") }
                } catch { fail(error, useHUD: false) }
            }
        } else if operation == .idle {
            guard let store else { fail(Fault.noStorage, useHUD: false); return }
            operation = .meetingStarting
            Task {
                guard await requestMicrophone() else { fail(Fault.noMicrophone, useHUD: false); return }
                do { try await meeting.start(in: store.audio); operation = .meeting; notify("Recording microphone and system audio…") }
                catch { fail(error, useHUD: false) }
                refreshPermissions()
            }
        }
    }
    private func transcribeMeeting(_ entry: Note, audio: URL) async {
        notify("Transcribing meeting on this Mac…")
        do {
            var updated = entry
            let segments = try await whisper.transcribe(file: audio, model: activeModel(), language: languageForModel,
                prompt: DictionarySnippetEngine.prompt(vocabulary: vocabulary))
            updated.text = segments.map { "[\(Self.timeCode($0.start))] \(VietnameseTextNormalizer.nfc(DictionarySnippetEngine.apply($0.text, vocabulary: vocabulary, snippets: "")))" }.joined(separator: "\n")
            guard !updated.text.isEmpty else { throw Fault.noSpeech }
            updated.summary = nil
            let persisted = replace(updated)
            notify(persisted.message(success: "Meeting transcript saved."))
            if aiEnabled { await summarize(updated) }
            operation = .idle
        } catch { fail(error, useHUD: false) }
    }
    func retry(_ entry: Note) {
        guard operation == .idle, let name = entry.audioName, let audio = store?.audioURL(for: name) else { return }
        operation = .working; Task { await transcribeMeeting(entry, audio: audio) }
    }
    func resummarize(_ entry: Note) {
        guard operation == .idle, !entry.text.isEmpty else { return }
        operation = .working
        Task { await summarize(entry); operation = .idle }
    }
    private func summarize(_ entry: Note) async {
        notify("Generating notes…")
        do {
            let summary = try await meetingSummary(entry.text, template: Edition.companyValue("Template"))
            var updated = entry; updated.summary = summary
            notify(replace(updated).message(success: "Notes saved."))
        } catch { notify(error.localizedDescription) }
    }
    private func meetingSummary(_ text: String, template: String) async throws -> String {
        func pieces(_ s: String, limit: Int = 6_000) -> [String] {
            var result: [String] = []
            var remaining = s[...]
            while !remaining.isEmpty {
                let prefix = remaining.prefix(limit)
                let boundary = prefix.lastIndex(of: "\n")
                let end = remaining.prefix(limit + 1).count > limit && boundary.map({ prefix.distance(from: prefix.startIndex, to: $0) > limit / 2 }) == true
                    ? remaining.index(after: boundary!) : prefix.endIndex
                result.append(String(remaining[..<end])); remaining = remaining[end...]
            }
            return result
        }
        var sections = pieces(text)
        if sections.count > 1 {
            var partials: [String] = []
            for part in sections { partials.append(String(try await generate(PromptTemplates.meeting(part)).prefix(1_400))) }
            sections = partials
            while sections.count > 4 {
                var reduced: [String] = []
                for start in stride(from: 0, to: sections.count, by: 4) {
                    let group = sections[start..<min(start + 4, sections.count)].joined(separator: "\n\n")
                    reduced.append(String(try await generate(PromptTemplates.meeting(group)).prefix(1_400)))
                }
                sections = reduced
            }
        }
        return try await generate(PromptTemplates.meeting(sections.joined(separator: "\n\n"), template: template))
    }
    private func generate(_ prompt: String) async throws -> String {
        let configuration = provider
        guard aiEnabled, !configuration.endpoint.isEmpty, !configuration.model.isEmpty else { throw Fault.noProvider }
        let key = try Edition.credentials.read(configuration.endpoint)
        let result = try await ai.complete(prompt, config: configuration, key: key, allowedEndpoint: Edition.allowedEndpoint)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw Fault.noSpeech }
        return result
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        notify("Copied to clipboard.")
    }
    func export(_ note: Note) {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "JustSay-\(note.kind.rawValue)-\(note.date.formatted(.iso8601.year().month().day())).md"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try note.markdown.write(to: url, atomically: true, encoding: .utf8); self?.notify("Markdown exported.") }
            catch { self?.notify(error.localizedDescription) }
        }
    }
    func play(_ note: Note) {
        guard let name = note.audioName, let url = store?.audioURL(for: name) else { return }
        do {
            player?.stop(); player = try AVAudioPlayer(contentsOf: url)
            if player?.play() != true { notify("Playback could not start.") }
        } catch { notify(error.localizedDescription) }
    }
    func stopPlayback() { player?.stop() }
    private static func timeCode(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        return String(format: "%02d:%02d:%02d", total / 3_600, total / 60 % 60, total % 60)
    }
    private static func join(_ segments: [WhisperSegment]) -> String {
        segments.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
    private static func writeVoice(_ samples: [Float], directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("\(UUID().uuidString).wav")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1), !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw Fault.noSpeech }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { if let pointer = $0.baseAddress { channel.update(from: pointer, count: $0.count) } }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }
}

enum MainSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard", live = "Real-World Notetaker", meetings = "Meetings", dictionary = "Dictionary", settings = "Settings"
    var id: Self { self }
    var icon: String {
        switch self { case .dashboard: return "square.grid.2x2"; case .live: return "mic.and.signal.meter"; case .meetings: return "waveform"; case .dictionary: return "character.book.closed"; case .settings: return "gearshape" }
    }
}