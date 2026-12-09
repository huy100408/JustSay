import AppKit
import SwiftUI

@main @MainActor struct JustSayApp: App {
    @NSApplicationDelegateAdaptor(JustSayDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            LocalizationScope { MenuContents(state: delegate.state) { delegate.showWorkspace($0, activate: true) } }
        } label: {
            MenuStatusLabel(state: delegate.state)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor final class JustSayDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var workspace: NSWindow?
    private var pressureMonitor: Any?
    private var forceClickFired = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        pressureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.pressure, .leftMouseUp]) { [weak self] event in
            guard let self, let workspace = self.workspace, event.window === workspace else { return event }
            if event.type == .leftMouseUp || event.stage < 2 { self.forceClickFired = false }
            else if !self.forceClickFired {
                self.forceClickFired = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            return event
        }
        state.start()
        if state.fresh || CommandLine.arguments.contains("--dashboard") { showWorkspace(.dashboard, activate: false) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWorkspace(.dashboard, activate: true)
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        if let pressureMonitor { NSEvent.removeMonitor(pressureMonitor); self.pressureMonitor = nil }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.operation == .idle else { return .terminateCancel }
        guard state.live.prepareToLeaveSession() else {
            showWorkspace(.live, activate: true)
            return .terminateCancel
        }
        return .terminateNow
    }
    func showWorkspace(_ section: MainSection, activate: Bool) {
        state.section = section
        if workspace == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 870, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "JustSay!"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: LocalizationScope { WorkspaceView(state: state) })
            window.contentMinSize = NSSize(width: 790, height: 550)
            let display = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            if let usable = display?.visibleFrame {
                let width = min(870, usable.width), height = min(650, usable.height)
                let frame = NSRect(x: usable.midX - width / 2, y: usable.midY - height / 2, width: width, height: height)
                window.setFrame(frame, display: false)
            } else { window.center() }
            workspace = window
        }
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            workspace?.makeKeyAndOrderFront(nil)
        } else {
            workspace?.orderFront(nil)
        }
    }
    private func installEditMenu() {
        let main = NSApp.mainMenu ?? NSMenu()
        if let existing = main.items.first(where: { $0.title == "Edit" })?.submenu {
            if !existing.items.contains(where: { $0.action == #selector(NSText.paste(_:)) }) {
                existing.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            }
        } else {
            let item = NSMenuItem(); item.title = "Edit"
            item.identifier = NSUserInterfaceItemIdentifier("dev.justsay.edit")
            let menu = NSMenu(title: "Edit")
            menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            item.submenu = menu; main.addItem(item)
        }
        NSApp.mainMenu = main
    }
}

@MainActor private struct MenuStatusLabel: View {
    @ObservedObject var state: AppState
    var body: some View {
        Image(systemName: state.operation == .meeting || state.operation == .liveRecording ? "record.circle.fill" : "waveform.circle.fill")
            .accessibilityLabel("JustSay!")
    }
}

@MainActor private struct MenuContents: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    var show: (MainSection) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill").foregroundStyle(Color.accentColor).font(.title2)
                Text("JustSay!").font(.title3.bold())
                Spacer()
                Text(tr(Edition.name).uppercased()).font(.caption2.monospaced().weight(.semibold)).foregroundStyle(.secondary)
                InterfaceLanguageControl()
            }
            SpeechLanguageControl(language: $state.language).labelsHidden().controlSize(.small)
                .disabled(state.selectedModel.hasSuffix(".en.bin"))
            Divider()
            Button { show(.dashboard) } label: { Label(tr("Open Dashboard"), systemImage: "square.grid.2x2") }
            Button { show(.dashboard); state.toggleVoice(scratchpad: true) } label: {
                Label(state.operation == .scratchpad ? tr("Stop Voice Scratchpad") : tr("Voice Scratchpad"), systemImage: "mic")
            }.disabled(state.operation != .idle && state.operation != .scratchpad)
            Button { state.toggleMeeting() } label: {
                Label(state.operation == .meeting ? tr("Stop Meeting Recording") : tr("Record Meeting"), systemImage: state.operation == .meeting ? "stop.circle" : "record.circle")
            }.disabled(state.operation != .idle && state.operation != .meeting)
            Button { show(.live) } label: { Label(tr("Real-World Notetaker"), systemImage: "mic.and.signal.meter") }
            Button { show(.settings) } label: { Label(tr("Settings…"), systemImage: "gearshape") }
            if !state.message.isEmpty { Text(translatedMessage(state.message)).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            Divider()
            HStack {
                Link(tr(Edition.credit), destination: Edition.repo).font(.caption)
                Spacer(minLength: 10)
                Button(tr("Quit")) { NSApp.terminate(nil) }
                    .disabled(state.operation != .idle)
            }
        }
        .padding(14).frame(width: 326)
        .buttonStyle(.borderless)
        .onAppear { state.start(); state.refreshPermissions() }
    }
}

@MainActor private struct WorkspaceView: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Label("JustSay!", systemImage: "waveform.circle.fill").font(.title2.bold()).padding(.bottom, 15)
                ForEach(MainSection.allCases) { item in
                    Button { state.section = item } label: {
                        Label(tr(item.rawValue), systemImage: item.icon).frame(maxWidth: .infinity, alignment: .leading).padding(7)
                            .background(state.section == item ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).accessibilityAddTraits(state.section == item ? .isSelected : [])
                }
                Spacer()
                Text(tr("ON-DEVICE DICTATION")).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }.padding(16).frame(width: uiLocale.language.languageCode?.identifier == "vi" ? 202 : 182)
                .background(.regularMaterial)
                .background(AuroraSurface(tone: .idle, animate: false))
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    InterfaceLanguageControl()
                }.padding(.horizontal, 20).padding(.vertical, 4)
                    .background(AuroraSurface(tone: workspaceTone,
                                              interval: MotionTheme.refreshInterval(for: NSScreen.main),
                                              animate: workspaceTone != .idle))
                Group {
                    switch state.section {
                    case .dashboard: DashboardView(state: state)
                    case .live: RealWorldNotetakerView(state: state)
                    case .meetings: MeetingsView(state: state)
                    case .dictionary: DictionarySnippetsView(state: state)
                    case .settings: SettingsView(state: state)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let warning = state.historyWarning {
                    Divider()
                    Text(translatedMessage(warning)).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                if !state.message.isEmpty, state.message != state.historyWarning {
                    Divider()
                    Text(translatedMessage(state.message)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
            }
        }
        .frame(minWidth: 790, minHeight: 550)
        .onAppear { state.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in state.refreshPermissions() }
        .sheet(isPresented: $state.fresh) { OnboardingView(state: state) }
    }
    private var workspaceTone: AuroraSurface.Tone {
        switch state.operation {
        case .dictating, .scratchpad, .meeting, .liveRecording: return .recording
        case .working: return .processing
        default: return .idle
        }
    }
}