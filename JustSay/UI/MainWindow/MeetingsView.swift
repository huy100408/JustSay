import SwiftUI

@MainActor struct MeetingsView: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    @State private var selection: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: tr("Meetings"), details: tr("Record meeting audio, transcribe it on this Mac, and export your notes."))
            HStack {
                Button { state.toggleMeeting() } label: {
                    Label(state.operation == .meeting ? tr("Stop Recording") : tr("Record Meeting"), systemImage: state.operation == .meeting ? "stop.circle.fill" : "record.circle")
                }.buttonStyle(.borderedProminent).tint(state.operation == .meeting ? .red : .accentColor)
                    .disabled(state.operation != .idle && state.operation != .meeting)
                if state.operation == .meetingStarting || state.operation == .working { ProgressView().controlSize(.small) }
                Spacer()
                if !state.screenAllowed {
                    Button(tr("Grant Screen Recording Access")) { state.requestScreen() }
                }
            }
            Text(tr("Tell participants before recording. JustSay! saves the microphone and system audio locally, not video."))
                .font(.callout).foregroundStyle(.secondary)
            NoteList(state: state, notes: state.notes.filter { $0.kind == .meeting }, selection: $selection, empty: tr("No recordings yet."))
        }.padding(22)
    }
}