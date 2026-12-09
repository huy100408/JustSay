import SwiftUI

@MainActor struct OnboardingView: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "waveform.circle.fill").font(.system(size: 46)).foregroundStyle(Color.accentColor)
                Spacer(); InterfaceLanguageControl()
            }
            SectionHeading(title: tr("Welcome to JustSay!"), details: tr("Speak into any editable app or record a meeting. Transcription stays on this Mac."))
            permission(tr("Microphone"), tr("Required to record your voice."), state.micAllowed) { Task { _ = await state.requestMicrophone() } }
            permission(tr("Accessibility"), tr("Enables global shortcuts and inserting text at the cursor."), state.axAllowed) { state.requestAccessibility() }
            permission(tr("Screen Recording"), tr("Optional. Needed to record system audio in meetings."), state.screenAllowed) { state.requestScreen() }
            Divider()
            HStack {
                Link(tr(Edition.credit), destination: Edition.repo)
                Spacer()
                Button(tr("Open Models")) { state.section = .settings; state.finishWelcome() }.buttonStyle(.borderedProminent)
            }
        }.padding(26).frame(width: 530)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in state.refreshPermissions() }
    }
    private func permission(_ title: String, _ details: String, _ granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.headline); Text(details).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            if granted { Label(tr("Granted"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else { Button(tr("Enable"), action: action).accessibilityLabel("\(tr("Enable")): \(title)") }
        }
    }
}