import SwiftUI

@MainActor struct DictionarySnippetsView: LocalizedView {
    @Environment(\.locale) var uiLocale
    @ObservedObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: tr("Dictionary & Snippets"), details: tr("Teach the transcriber your vocabulary and expand phrases before pasting."))
            Text(tr("Vocabulary")).font(.headline)
            Text(tr("One entry per line. Use a name or term by itself, or write what Whisper hears followed by => and your preferred spelling.")).foregroundStyle(.secondary)
            TextEditor(text: $state.vocabulary).font(.body.monospaced()).accessibilityLabel(tr("Custom vocabulary"))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
            Text(tr("Voice snippets")).font(.headline)
            Text(tr("One trigger => replacement per line, for example: insert my github => https://github.com/huy100408")).foregroundStyle(.secondary)
            TextEditor(text: $state.snippets).font(.body.monospaced()).accessibilityLabel(tr("Voice snippets"))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
            Text(tr("Changes are saved immediately on this Mac.")).font(.caption).foregroundStyle(.secondary)
        }.padding(22)
    }
}