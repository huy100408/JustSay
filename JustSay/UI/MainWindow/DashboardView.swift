import SwiftUI

@MainActor struct DashboardView: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    @State private var search = ""
    @State private var draft = ""
    @State private var selection: Note.ID?

    private var visible: [Note] {
        state.notes.filter { $0.kind != .meeting && (search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) || $0.source.localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: tr("Dashboard"), details: tr("Dictate anywhere. Revisit what you said here."))
            HStack {
                let total = state.notes.filter { $0.kind == .dictation }.count
                Label(UIStrings.pair("\(total) dictations", "\(total) bản chép lời", locale: uiLocale), systemImage: "mic")
                Spacer()
                TextField(tr("Search local history"), text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 230)
            }
            DisclosureGroup(tr("Quick scratchpad")) {
                TextEditor(text: $draft).font(.body).frame(height: 66).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
                HStack {
                    Button(tr("Save Text")) { state.addScratchpad(draft); draft = "" }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(state.operation == .scratchpad ? tr("Stop & Transcribe") : tr("Record Voice Note")) { state.toggleVoice(scratchpad: true) }
                        .disabled(state.operation != .idle && state.operation != .scratchpad)
                }.padding(.top, 4)
            }
            NoteList(state: state, notes: visible, selection: $selection, empty: tr("No matching dictations or scratchpad notes."))
        }.padding(22)
    }
}

struct SectionHeading: View {
    var title: String
    var details: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.bold())
            Text(details).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor struct NoteList: View {
    @ObservedObject var state: AppState
    var notes: [Note]
    @Binding var selection: UUID?
    var empty: String
    var body: some View {
        if notes.isEmpty {
            Spacer()
            Text(empty).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            Spacer()
        } else {
            HSplitView {
                List(selection: $selection) {
                    ForEach(notes) { note in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(note.title).lineLimit(1)
                            Text(note.date, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 3).tactileCard().tag(note.id)
                    }
                }.frame(minWidth: 155, idealWidth: 190)
                if let note = notes.first(where: { $0.id == selection }) ?? notes.first {
                    NoteDetails(state: state, note: note).frame(minWidth: 270)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

@MainActor private struct NoteDetails: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    var note: Note
    @State private var tab = 0
    var body: some View {
        VStack(alignment: .leading) {
            if note.summary != nil {
                Picker(tr("Content"), selection: $tab) { Text(tr("Transcript")).tag(0); Text(tr("AI Notes")).tag(1) }.pickerStyle(.segmented)
            }
            ScrollView {
                Text(tab == 1 && note.summary != nil ? note.summary! : note.text.isEmpty ? tr("Recording saved. No transcript yet.") : note.text)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(tr("Copy")) { state.copy(tab == 1 ? note.summary ?? note.text : note.text) }.disabled(note.text.isEmpty)
                Button(tr("Export…")) { state.export(note) }
                if note.audioName != nil {
                    Button { state.play(note) } label: { Image(systemName: "play.fill") }.help(tr("Play recording")).accessibilityLabel(tr("Play recording"))
                    Button { state.stopPlayback() } label: { Image(systemName: "stop.fill") }.help(tr("Stop playback")).accessibilityLabel(tr("Stop playback"))
                }
                Menu(tr("More")) {
                    Button(tr("Generate AI Notes")) { state.resummarize(note) }.disabled(!state.aiEnabled || state.operation != .idle || note.text.isEmpty)
                    if note.kind == .meeting && note.audioName != nil {
                        Button(tr("Transcribe Recording")) { state.retry(note) }.disabled(state.operation != .idle)
                    }
                }
            }
        }.padding(7)
    }
}