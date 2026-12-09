import AppKit
import SwiftUI

enum HUDPhase: Equatable {
    case listening, transcribing, polishing, done, saved, error(String)
    var title: String {
        switch self {
        case .listening: return "Listening"
        case .transcribing: return "Transcribing"
        case .polishing: return "Polishing"
        case .done: return "Done"
        case .saved: return "Saved locally"
        case .error(let message): return message
        }
    }
    var symbol: String {
        switch self {
        case .listening: return "waveform"
        case .transcribing: return "text.bubble"
        case .polishing: return "sparkles"
        case .done, .saved: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }
}

@MainActor final class HUDModel: ObservableObject {
    @Published var phase: HUDPhase = .listening
    @Published var level: Float = 0
    @Published var spectrum = Array(repeating: Float(0), count: 24)
    @Published var language = "auto"
    @Published var interval = 1.0 / 60
    var onSpeechLanguage: ((String) -> Void)?
}

private final class NonactivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var acceptsFirstResponder: Bool { false }
}

@MainActor final class FloatingNotchHUD {
    let panel: NSPanel
    let model = HUDModel()
    init() {
        panel = NonactivatingHUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: LocalizationScope { NotchHUDView(model: model) })
        panel.setAccessibilityLabel("JustSay dictation status")
    }
    static func frame(in screen: NSRect, topInset: CGFloat) -> NSRect {
        NSRect(x: screen.midX - 180, y: screen.maxY - max(topInset, 0) - 8 - 103, width: 360, height: 103)
    }
    func show(_ phase: HUDPhase) {
        model.phase = phase
        panel.ignoresMouseEvents = phase != .listening || model.onSpeechLanguage == nil
        if phase != .listening { model.level = 0; model.spectrum = Array(repeating: 0, count: 24) }
        // Follow the user's active (pointer) display without taking focus from the editor.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        model.interval = MotionTheme.refreshInterval(for: screen)
        if let screen { panel.setFrame(Self.frame(in: screen.frame, topInset: screen.safeAreaInsets.top), display: false) }
        panel.orderFrontRegardless()
    }
    func update(level: Float) { model.level = level.isFinite ? min(1, max(0, level)) : 0 }
    func update(spectrum: [Float]) { if spectrum.count == 24 { model.spectrum = spectrum } }
    func hide() {
        panel.orderOut(nil); model.level = 0; model.spectrum = Array(repeating: 0, count: 24)
        panel.ignoresMouseEvents = true
    }
}

@MainActor private struct NotchHUDView: LocalizedView {
    @ObservedObject var model: HUDModel
    @Environment(\.locale) var uiLocale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var outline
    @State private var check: CGFloat = 0
    private var listening: Bool { model.phase == .listening }
    private var complete: Bool { model.phase == .done || model.phase == .saved }
    private var tone: AuroraSurface.Tone { listening ? .recording : model.phase == .transcribing || model.phase == .polishing ? .processing : .idle }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 11) {
                Group {
                    if complete {
                        Path { p in p.move(to: CGPoint(x: 2, y: 11)); p.addLine(to: CGPoint(x: 8, y: 17)); p.addLine(to: CGPoint(x: 20, y: 5)) }
                            .trim(from: 0, to: check).stroke(.mint, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: model.phase.symbol).font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(toneColor)
                    }
                }.accessibilityHidden(true)
                Text(model.phase == .done ? tr("Text inserted") : translatedMessage(model.phase.title))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 3)
                if listening {
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(model.spectrum.indices, id: \.self) { index in
                            Capsule().fill(.mint.opacity(0.86)).frame(width: 2.6, height: 2 + CGFloat(model.spectrum[index]) * 23)
                        }
                    }.frame(height: 25)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: model.spectrum)
                        .accessibilityLabel(tr("Microphone level"))
                        .accessibilityValue("\(Int(model.level * 100))%")
                }
            }
            if listening && model.onSpeechLanguage != nil {
                SpeechLanguageControl(language: Binding(get: { model.language }, set: { model.onSpeechLanguage?($0) }))
                    .labelsHidden().controlSize(.mini)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 10)
        .frame(width: listening ? 358 : 297)
        .background {
            let capsule = RoundedRectangle(cornerRadius: listening ? 22 : 18)
            capsule.fill(.black.opacity(0.93))
                .overlay(AuroraSurface(tone: tone, interval: model.interval).clipShape(capsule))
                .overlay(capsule.stroke(toneColor.opacity(0.32), lineWidth: 1))
                .matchedGeometryEffect(id: "pill", in: outline, properties: .frame)
        }
        .frame(width: 360, height: 103, alignment: .top)
        .animation(reduceMotion ? nil : MotionTheme.spring, value: model.phase)
        .onChange(of: model.phase) { phase in
            check = 0
            if phase == .done || phase == .saved { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.26)) { check = 1 } }
        }
        .environment(\.colorScheme, .dark)
    }
    private var toneColor: Color { if case .error = model.phase { return .orange }; return tone == .processing ? .purple : .mint }
}
