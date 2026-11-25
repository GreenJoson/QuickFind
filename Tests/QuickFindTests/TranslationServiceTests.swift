import XCTest
@testable import QuickFind

final class TranslationServiceTests: XCTestCase {
    func testPrefixExtraction() {
        XCTAssertEqual(TranslationService.extractTranslationPrefix("fy 苹果"), "苹果")
        XCTAssertEqual(TranslationService.extractTranslationPrefix("t hello world"), "hello world")
        XCTAssertEqual(TranslationService.extractTranslationPrefix("翻译 今天天气不错"), "今天天气不错")
        XCTAssertNil(TranslationService.extractTranslationPrefix("xx.txt"))
        XCTAssertNil(TranslationService.extractTranslationPrefix("README.md"))
    }

    func testAutoLanguageDetection() {
        let cn = TranslationService.resolveLanguages(text: "海贼王山治", target: .auto)
        XCTAssertEqual(cn.source, "zh-CN")
        XCTAssertEqual(cn.target, .en)

        let en = TranslationService.resolveLanguages(text: "hello world", target: .auto)
        XCTAssertEqual(en.source, "en")
        XCTAssertEqual(en.target, .zhCN)
    }

    func testResponseParsers() {
        let googleData = Data(#"[["The weather is so nice today","zh-CN"]]"#.utf8)
        let googleParsed = TranslationService.parseGoogleDictChromeResponse(googleData)
        XCTAssertEqual(googleParsed?.translated, "The weather is so nice today")
        XCTAssertEqual(googleParsed?.detectedLang, "zh-CN")

        let youdaoData = Data(#"{"result":{"code":200},"data":{"entries":[{"entry":"apple","explain":"n. 苹果"}]}}"#.utf8)
        let youdaoParsed = TranslationService.parseYoudaoSuggestResponse(youdaoData)
        XCTAssertEqual(youdaoParsed?.primary, "n. 苹果")

        let myMemoryData = Data(#"{"responseData":{"translatedText":"你好"}}"#.utf8)
        XCTAssertEqual(TranslationService.parseMyMemoryResponse(myMemoryData), "你好")

        let deepSeekData = Data(#"{"choices":[{"message":{"content":"Apple\nn. 苹果"}}]}"#.utf8)
        XCTAssertEqual(TranslationService.parseOpenAIChatContent(deepSeekData), "Apple\nn. 苹果")
    }
}
