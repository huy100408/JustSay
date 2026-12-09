import Foundation

@main struct LocalizationSmoke {
    static func main() {
        let vi = Locale(identifier: "vi_VN"), en = Locale(identifier: "en_US")
        precondition(UIStrings.text("Push to talk", locale: vi) == "Nhấn giữ để nói")
        precondition(UIStrings.text("Hands-free toggle", locale: vi) == "Chế độ rảnh tay")
        precondition(UIStrings.text("Push to talk", locale: en) == "Push to talk")
        precondition(UIStrings.pair("Listening", "Đang nghe", locale: vi) == "Đang nghe")
        print("Localization tests passed: English and Vietnamese lookups")
    }
}
