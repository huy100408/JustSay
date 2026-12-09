import Foundation

/// Deliberately conservative: does not invent missing Vietnamese accents or rewrite names.
enum VietnameseTextNormalizer {
    /// Call again AFTER custom-dictionary replacements and optional AI polishing, before paste/storage.
    static func nfc(_ text: String) -> String { text.precomposedStringWithCanonicalMapping }

    static func normalize(_ text: String) -> String {
        let spaced = nfc(text)
            .replacingOccurrences(of: "[\\t ]+([,.?!:;])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var capitalizeNext = true
        var result = ""
        let characters = Array(spaced)
        for (index, character) in characters.enumerated() {
            if character.isLetter {
                result += capitalizeNext ? String(character).uppercased(with: Locale(identifier: "vi_VN")) : String(character)
                capitalizeNext = false
            } else {
                result.append(character)
            }
            // Do not damage decimals, URLs or abbreviations without a following word boundary.
            if ".!?".contains(character), index + 1 == characters.count || characters[index + 1].isWhitespace {
                capitalizeNext = true
            }
        }
        return nfc(result)
    }
}

enum WhisperDecodingPolicy {
    static let vietnamesePrompt = "Xin chào, đây là bản ghi âm tiếng Việt chuẩn chính tả, đầy đủ dấu câu và dấu thanh."
    static let noSpeechThreshold: Float = 0.65
    static let logProbabilityThreshold: Float = -1.0
    static let suppressBlank = true
    static func initialPrompt(language: String, dictionaryPrompt: String) -> String {
        let dictionary = VietnameseTextNormalizer.nfc(dictionaryPrompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard language == "vi" else { return dictionary }
        if dictionary.hasPrefix(vietnamesePrompt) { return dictionary }
        return dictionary.isEmpty ? vietnamesePrompt : vietnamesePrompt + " " + dictionary
    }
}
