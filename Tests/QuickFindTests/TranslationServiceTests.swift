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

        // English article quoting a few Chinese characters should still translate to Chinese
        let mixedEnglish = "Finally, learning another language helps. I learned english and am now trying to learn chinese. Learning the “internals” of the language is the goal (for example the difference between 哪里 and 哪儿). Understanding english has opened a lot of doors for me."
        let mixedEnResolved = TranslationService.resolveLanguages(text: mixedEnglish, target: .auto)
        XCTAssertEqual(mixedEnResolved.source, "en")
        XCTAssertEqual(mixedEnResolved.target, .zhCN)

        // Chinese tech text with English identifiers/filenames should still translate to English
        let mixedCN1 = TranslationService.resolveLanguages(text: "我今天用 SwiftUI 修了一个 NSWindow 的 bug", target: .auto)
        XCTAssertEqual(mixedCN1.source, "zh-CN")
        XCTAssertEqual(mixedCN1.target, .en)

        let mixedCN2 = TranslationService.resolveLanguages(text: "使用 SwiftUI 开发 macOS 应用", target: .auto)
        XCTAssertEqual(mixedCN2.source, "zh-CN")
        XCTAssertEqual(mixedCN2.target, .en)

        let mixedCN3 = TranslationService.resolveLanguages(text: "请帮我检查 TranslationService.swift 和 QuickTranslationController.swift", target: .auto)
        XCTAssertEqual(mixedCN3.source, "zh-CN")
        XCTAssertEqual(mixedCN3.target, .en)

        let mixedCN4 = TranslationService.resolveLanguages(text: "API 文档", target: .auto)
        XCTAssertEqual(mixedCN4.source, "zh-CN")
        XCTAssertEqual(mixedCN4.target, .en)

        // Contractions should count as one Latin word, not two
        let contractionMix = TranslationService.resolveLanguages(text: "I’m checking 哪里", target: .auto)
        XCTAssertEqual(contractionMix.source, "zh-CN")
        XCTAssertEqual(contractionMix.target, .en)
        XCTAssertTrue(TranslationService.containsChinese(mixedEnglish))
    }

    func testFlippedAutoTargetIfSameLanguage() {
        XCTAssertEqual(
            TranslationService.flippedAutoTargetIfSameLanguage(detectedLang: "en", currentTarget: .en, isAutoMode: true),
            .zhCN
        )
        XCTAssertEqual(
            TranslationService.flippedAutoTargetIfSameLanguage(detectedLang: "zh-CN", currentTarget: .zhCN, isAutoMode: true),
            .en
        )
        XCTAssertNil(
            TranslationService.flippedAutoTargetIfSameLanguage(detectedLang: "en", currentTarget: .zhCN, isAutoMode: true)
        )
        XCTAssertNil(
            TranslationService.flippedAutoTargetIfSameLanguage(detectedLang: "ja", currentTarget: .zhCN, isAutoMode: true)
        )
        XCTAssertNil(
            TranslationService.flippedAutoTargetIfSameLanguage(detectedLang: "en", currentTarget: .en, isAutoMode: false)
        )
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
