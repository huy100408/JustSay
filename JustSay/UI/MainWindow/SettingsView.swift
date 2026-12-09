import AppKit
import SwiftUI

@MainActor struct SettingsView: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                SectionHeading(title: tr("Settings"), details: tr("Choose what runs on this Mac and what can leave it."))
                InterfaceLanguageControl()
            }
            TabView {
                ModelSettings(state: state, models: state.models).tabItem { Label(tr("Models"), systemImage: "cpu") }
                ShortcutSettings(state: state).tabItem { Label(tr("Shortcuts"), systemImage: "keyboard") }
                ProviderSettings(state: state).tabItem { Label(tr("AI Providers"), systemImage: "sparkles") }
                AboutSettings().tabItem { Label(tr("About"), systemImage: "info.circle") }
            }
        }.padding(22)
    }
}

@MainActor private struct ModelSettings: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    @ObservedObject var models: ModelManager
    @State private var downloading: String?
    @State private var status = ""
    var body: some View {
        Form {
            Picker(tr("Dictation language"), selection: $state.language) {
                Text(tr("Auto-detect")).tag("auto")
                Text(tr("English")).tag("en")
                Text(tr("Vietnamese")).tag("vi")
                Text(tr("Spanish")).tag("es")
                Text(tr("French")).tag("fr")
                Text(tr("Mandarin")).tag("zh")
                Text(tr("Japanese")).tag("ja")
            }.disabled(state.selectedModel.hasSuffix(".en.bin"))
            Toggle(tr("Keep audio for future voice notes and dictations"), isOn: $state.rememberAudio)
            Text(tr("Models download once from Hugging Face. Transcription then runs on this Mac.")).foregroundStyle(.secondary)
            ForEach(ModelManager.models, id: \.filename) { descriptor in
                let name = descriptor.filename
                HStack {
                    VStack(alignment: .leading) {
                        Text(descriptor.title.components(separatedBy: " · ").first ?? name).font(.callout.weight(.medium))
                        let language = descriptor.preferredLanguage == "vi" ? tr("Vietnamese") : descriptor.preferredLanguage == "en" ? tr("English only") : tr("Multilingual")
                        Text("\(language) · \(ByteCountFormatter.string(fromByteCount: descriptor.size, countStyle: .file)) · \(descriptor.license.components(separatedBy: " (").first ?? descriptor.license)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if downloading == name {
                        ProgressView(value: models.progress[name] ?? 0).controlSize(.small).frame(width: 100)
                            .accessibilityLabel(tr("Downloading ") + name)
                    }
                    else if models.installed(name) {
                        if state.selectedModel == name { Label(tr("Selected"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                        else { Button(tr("Use")) { state.selectModel(name) }.disabled(state.operation != .idle) }
                    } else {
                        Button(tr("Download")) {
                            downloading = name; status = ""
                            Task {
                                defer { downloading = nil }
                                do { try await models.download(name); if state.operation == .idle { state.selectModel(name) }; status = "Model downloaded." }
                                catch { status = "Download failed: \(error.localizedDescription)" }
                            }
                        }.disabled(downloading != nil || state.operation != .idle)
                    }
                }
            }
            if !status.isEmpty { Text(translatedMessage(status)).foregroundStyle(.secondary).textSelection(.enabled) }
        }.formStyle(.grouped)
    }
}

@MainActor private struct ShortcutSettings: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    @State private var recording: Slot?
    @State private var feedback = ""
    private enum Slot { case hold, toggle }
    var body: some View {
        Form {
            captureRow(tr("Push to talk"), binding: state.hold, slot: .hold)
            captureRow(tr("Hands-free toggle"), binding: state.toggle, slot: .toggle)
            if recording != nil {
                ShortcutCapture { binding in
                    if let binding, let recording {
                        let other = recording == .hold ? state.toggle : state.hold
                        if binding == other { feedback = "Choose different shortcuts for hold and toggle." }
                        else if recording == .toggle && binding == .fn { feedback = "Use a key combination for hands-free mode." }
                        else if recording == .hold { state.hold = binding }
                        else { state.toggle = binding }
                    }
                    finish()
                }.frame(height: 1).accessibilityHidden(true)
                Button(tr("Cancel Shortcut Capture")) { finish() }
            }
            if !feedback.isEmpty { Text(translatedMessage(feedback)).foregroundStyle(.secondary) }
            Button(tr("Restore Defaults")) { finish(); state.hold = .fn; state.toggle = .optionSpace }.disabled(state.operation != .idle)
            if !state.axAllowed { Button(tr("Enable Accessibility")) { state.requestAccessibility() } }
            Text(tr("Hold Fn to speak, then release. Option–Space starts and stops hands-free dictation. Custom shortcuts require a modifier; Escape cancels shortcut capture."))
                .foregroundStyle(.secondary)
        }.formStyle(.grouped).onDisappear { if recording != nil { finish() } }
    }
    private func captureRow(_ title: String, binding: HotkeyBinding, slot: Slot) -> some View {
        HStack {
            Text(title); Spacer()
            Text(label(binding)).font(.callout.monospaced()).foregroundStyle(.secondary)
            Button(recording == slot ? tr("Press Shortcut…") : tr("Change…")) {
                feedback = ""; state.learningShortcut = true; state.refreshPermissions(); recording = slot
            }.disabled(recording != nil || state.operation != .idle)
        }
    }
    private func finish() { recording = nil; state.learningShortcut = false; state.refreshPermissions() }
    private func label(_ binding: HotkeyBinding) -> String {
        if binding == .fn { return "Fn" }; if binding == .optionSpace { return UIStrings.pair("⌥ Space", "⌥ Dấu cách", locale: uiLocale) }
        let modifiers = CGEventFlags(rawValue: binding.modifiers)
        let labels: [(CGEventFlags, String)] = [(.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
        return labels.compactMap { modifiers.contains($0.0) ? $0.1 : nil }.joined() + tr(" Key ") + String(binding.keyCode)
    }
}

private struct ShortcutCapture: NSViewRepresentable {
    let captured: (HotkeyBinding?) -> Void
    func makeNSView(context: Context) -> Input {
        let view = Input(); view.captured = captured
        DispatchQueue.main.async { [weak view] in if let view { view.window?.makeFirstResponder(view) } }
        return view
    }
    func updateNSView(_ nsView: Input, context: Context) { nsView.captured = captured }
    final class Input: NSView {
        var captured: ((HotkeyBinding?) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { consume(event) }
        override func keyDown(with event: NSEvent) { if !consume(event) { NSSound.beep() } }
        override func flagsChanged(with event: NSEvent) {
            if event.keyCode == 63 && event.modifierFlags.contains(.function) { captured?(.fn) }
        }
        private func consume(_ event: NSEvent) -> Bool {
            if event.keyCode == 53 { captured?(nil); return true }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard !flags.isEmpty else { return false }
            captured?(HotkeyBinding(keyCode: event.keyCode, modifiers: UInt64(flags.rawValue))); return true
        }
    }
}

@MainActor private struct ProviderSettings: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    @State private var name = ""
    @State private var endpoint = ""
    @State private var model = ""
    @State private var key = ""
    @State private var known: [String] = []
    @State private var local: [ProviderConfig] = []
    @State private var status = ""
    @State private var busy = false
    @State private var didLoad = false
    var body: some View {
        Form {
            Toggle(tr("Enable AI cleanup and meeting summaries"), isOn: $state.aiEnabled)
                .disabled(state.operation != .idle)
            Text(tr("Transcription never leaves this Mac. If AI is enabled, the active provider receives transcript text to format or summarize. Cloud providers may charge their own fees."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(tr("Active provider: ") + (state.provider.model.isEmpty ? tr("None") : tr(state.provider.name) + " · " + state.provider.model))
                .font(.callout).foregroundStyle(.secondary)
            if Edition.policyLocked { Label(tr("Company policy: loopback and the managed gateway only"), systemImage: "lock.fill") }
            Group {
                Button(tr("Find Local Models")) { Task { local = await state.ai.discover(); if local.isEmpty { status = "No models found on Ollama or LM Studio." } } }.disabled(busy)
                ForEach(Array(local.enumerated()), id: \.offset) { _, config in
                    Button("\(tr("Use")) \(config.name) · \(config.model)") { load(config); Task { await probe() } }.disabled(busy || state.operation != .idle)
                }
                TextField(tr("Provider name"), text: $name)
                TextField(tr("Base URL or endpoint"), text: $endpoint).onChange(of: endpoint) { _ in known = [] }
                HStack {
                    SecureField(tr("API key (stored in Keychain)"), text: $key)
                    Button(tr("Paste Key")) { key = NSPasteboard.general.string(forType: .string) ?? "" }
                }
                HStack {
                    TextField(tr("Model name"), text: $model)
                    if !known.isEmpty {
                        Menu(tr("Models")) { ForEach(known, id: \.self) { item in Button(item) { model = item } } }
                    }
                }
                HStack {
                    Button(tr("List Models")) { Task { await queryModels() } }.disabled(endpoint.isEmpty || busy)
                    Button(tr("Test & Auto-Detect")) { Task { await probe() } }
                        .buttonStyle(.borderedProminent).disabled(endpoint.isEmpty || model.isEmpty || busy || state.operation != .idle)
                    Button(tr("Forget Saved Key")) {
                        do { try Edition.credentials.remove(endpoint); key = ""; status = "Key removed from Keychain." }
                        catch { status = error.localizedDescription }
                    }.disabled(endpoint.isEmpty || busy)
                    if busy { ProgressView().controlSize(.small) }
                }
            }.disabled(busy || state.operation != .idle)
            Text(tr("For OpenAI, enter https://api.openai.com/v1 and an API-platform key. Test sends a small synthetic request, not your transcript; a provider may bill it. A successful test saves the provider."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(translatedMessage(status)).textSelection(.enabled) }
        }.formStyle(.grouped)
            .task {
                if !didLoad { didLoad = true; load(state.provider) }
                local = await state.ai.discover()
            }
    }
    private func load(_ config: ProviderConfig) { name = config.name; endpoint = config.endpoint; model = config.model; key = ""; known = [] }
    private var draft: ProviderConfig {
        let kind = endpoint == state.provider.endpoint ? state.provider.kind : local.first(where: { $0.endpoint == endpoint })?.kind
        return ProviderConfig(name: name.isEmpty ? "Custom provider" : name, endpoint: endpoint, model: model, kind: kind)
    }
    private func queryModels() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do {
            let config = draft
            known = try await state.ai.models(config, key: try effectiveKey(), allowedEndpoint: Edition.allowedEndpoint)
            if model.isEmpty, let first = known.first { model = first }
            status = known.isEmpty ? "No model catalog returned. Enter a model ID manually." : "Fetched model IDs."
        } catch { status = error.localizedDescription }
    }
    private func effectiveKey() throws -> String {
        let input = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return input.isEmpty ? try Edition.credentials.read(endpoint) : input
    }
    private func probe() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do {
            let config = draft
            let candidate = try effectiveKey()
            let detected = try await state.ai.detect(config, key: candidate, allowedEndpoint: Edition.allowedEndpoint)
            guard state.operation == .idle else { status = "Test passed. Repeat after the current recording or transcription to save this provider."; return }
            if !key.isEmpty && !candidate.isEmpty { try Edition.credentials.save(candidate, endpoint: detected.endpoint) }
            state.provider = detected
            load(detected)
            status = "Provider saved."
        } catch { status = error.localizedDescription }
    }
}

private struct AboutSettings: LocalizedView {
    @Environment(\.locale) var uiLocale
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.circle.fill").font(.system(size: 52)).foregroundStyle(Color.accentColor)
            Text("JustSay!").font(.largeTitle.bold())
            Text("\(tr(Edition.name)) · \(tr("Native macOS voice tools"))").foregroundStyle(.secondary)
            Link(tr(Edition.credit), destination: Edition.repo)
            Text(tr("No accounts or telemetry. Transcription by whisper.cpp.")).font(.caption).foregroundStyle(.secondary)
        }.padding(25).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}