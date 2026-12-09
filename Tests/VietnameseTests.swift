import Foundation

@main struct VietnameseTests {
    static func main() async throws {
        let input = "  xin cha\u{0300}o , ba\u{0323}n ! hôm nay tốt . cảm ơn ?  "
        let output = VietnameseTextNormalizer.normalize(input)
        precondition(output == "Xin chào, bạn! Hôm nay tốt. Cảm ơn?", output)
        precondition(output == output.precomposedStringWithCanonicalMapping)
        precondition(VietnameseTextNormalizer.nfc("e\u{0302}\u{0301}") == "ế")
        precondition(VietnameseTextNormalizer.normalize("phiên bản 1.5 và example.com") == "Phiên bản 1.5 và example.com")
        let prompt = WhisperDecodingPolicy.initialPrompt(language: "vi", dictionaryPrompt: "JustSay, Nguyễn Thái Huy")
        precondition(prompt.contains("Xin chào, đây là bản ghi âm tiếng Việt chuẩn chính tả, đầy đủ dấu câu và dấu thanh."))
        precondition(prompt.contains("JustSay, Nguyễn Thái Huy"))
        precondition(WhisperDecodingPolicy.initialPrompt(language: "en", dictionaryPrompt: "API") == "API")
        precondition(WhisperDecodingPolicy.noSpeechThreshold == 0.65)
        precondition(WhisperDecodingPolicy.logProbabilityThreshold == -1)
        precondition(WhisperDecodingPolicy.suppressBlank)
        print("PASS Vietnamese NFC, punctuation, capitalization, prompt and decoding policy")
    }
}
