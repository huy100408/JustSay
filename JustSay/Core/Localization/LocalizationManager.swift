import SwiftUI

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case english = "en", vietnamese = "vi"
    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }
    var shortLabel: String { rawValue.uppercased() }
    var name: String { self == .english ? "English" : "Tiếng Việt" }
}

@MainActor final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()
    @AppStorage("justsay.ui.language") private var preference = InterfaceLanguage.english.rawValue
    @Published private(set) var language: InterfaceLanguage = .english
    private init() { language = InterfaceLanguage(rawValue: preference) ?? .english }
    func select(_ value: InterfaceLanguage) {
        guard value != language else { return }
        preference = value.rawValue
        language = value
    }
}

@MainActor struct LocalizationScope<Content: View>: View {
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fading = false
    @State private var renderedLanguage: InterfaceLanguage?
    private let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        content.environment(\.locale, localization.language.locale)
            .opacity(fading ? 0.76 : 1)
            .task(id: localization.language) {
                let current = localization.language
                defer { if !Task.isCancelled { renderedLanguage = current } }
                guard renderedLanguage != nil, !reduceMotion else { fading = false; return }
                fading = true
                do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }
                withAnimation(.easeOut(duration: 0.2)) { fading = false }
            }
    }
}

@MainActor protocol LocalizedView: View {
    var uiLocale: Locale { get }
}
extension LocalizedView {
    func tr(_ english: String) -> String { UIStrings.text(english, locale: uiLocale) }
    func translatedMessage(_ message: String) -> String { UIStrings.message(message, locale: uiLocale) }
}

@MainActor struct InterfaceLanguageControl: View {
    @ObservedObject private var localization = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection
    var body: some View {
        HStack(spacing: 2) {
            ForEach(InterfaceLanguage.allCases) { item in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { localization.select(item) }
                } label: {
                    Text(item.shortLabel).font(.caption2.monospaced().weight(.semibold))
                        .frame(minWidth: 29, minHeight: 23)
                        .contentShape(Capsule())
                        .background {
                            if localization.language == item {
                                Capsule().fill(Color.accentColor.opacity(0.22)).matchedGeometryEffect(id: "ui-language", in: selection)
                            }
                        }
                }.buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(localization.language == item ? .isSelected : [])
            }
        }.padding(2).background(.secondary.opacity(0.12), in: Capsule())
    }
}

struct SpeechLanguageControl: View {
    @Binding var language: String
    @Environment(\.locale) private var locale
    var body: some View {
        Picker(UIStrings.text("Dictation language", locale: locale), selection: $language) {
            Text(UIStrings.text("Auto-detect", locale: locale)).tag("auto")
            Text("Tiếng Việt (VI)").tag("vi")
            Text("English (EN)").tag("en")
            if !["auto", "vi", "en"].contains(language) { Text(language.uppercased()).tag(language) }
        }.pickerStyle(.segmented)
    }
}
