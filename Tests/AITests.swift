import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

@main struct AITests {
    static func main() async throws {
        let text = DictionarySnippetEngine.apply("helo HELLO cat concatenate brb", vocabulary: "helo => Hello\ncat => Cat", snippets: "brb => be right back\nHello => changed")
        expect(text == "Hello changed Cat concatenate be right back", "whole-token, case-insensitive, simultaneous rules")
        expect(DictionarySnippetEngine.apply("foo", vocabulary: "foo => bar", snippets: "bar => baz") == "bar", "non recursive")
        expect(DictionarySnippetEngine.apply("abc", vocabulary: "", snippets: " => bad\ninvalid\nabc => a => b") == "a => b", "parse first separator only")
        expect(DictionarySnippetEngine.prompt(vocabulary: "Hermes\nhelo => Hello").contains("Hello"), "dictionary prompt")
        expect(PromptTemplates.cleanup("synthetic input", bundleID: "com.test").contains("synthetic input"), "cleanup includes source")
        expect(PromptTemplates.cleanup("input", bundleID: "x").contains("Preserve"), "cleanup meaning safety")
        expect(PromptTemplates.meeting("synthetic meeting").contains("unknown"), "meeting owner safety")
        expect(PromptTemplates.meeting("source", template: "Decisions only").contains("Decisions only"), "meeting custom template")
        print("AI text tests passed")
    }
}
