import AVFoundation
import CoreServices
import Foundation

public enum TranslationTargetLanguage: String, CaseIterable, Identifiable, Sendable, Codable {
    case auto = "auto"
    case zhCN = "zh-CN"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"
    case de = "de"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动 (中↔英)"
        case .zhCN: return "简体中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .fr: return "Français"
        case .de: return "Deutsch"
        }
    }

    public var promptLanguageName: String {
        switch self {
        case .auto: return "Chinese or English"
        case .zhCN: return "Simplified Chinese"
        case .en: return "English"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        case .fr: return "French"
        case .de: return "German"
        }
    }
}

public enum TranslationEngineKind: String, CaseIterable, Identifiable, Sendable {
    case deepseek = "DeepSeek AI"
    case google = "Google 翻译"
    case youdao = "有道词典"
    case myMemory = "MyMemory"
    case systemDict = "系统离线词典"

    public var id: String { rawValue }

    public var badgeColorName: String {
        switch self {
        case .deepseek: return "indigo"
        case .google: return "blue"
        case .youdao: return "red"
        case .myMemory: return "teal"
        case .systemDict: return "orange"
        }
    }
}

public struct TranslationResult: Identifiable, Sendable {
    public let engine: TranslationEngineKind
    public let text: String
    public let detail: String?
    public let detectedSourceLang: String?
    public let targetLang: String
    public let elapsedMs: Double
    public let error: String?
    public let needsApiKey: Bool

    public var id: String { engine.rawValue }

    public init(
        engine: TranslationEngineKind,
        text: String,
        detail: String? = nil,
        detectedSourceLang: String? = nil,
        targetLang: String,
        elapsedMs: Double,
        error: String? = nil,
        needsApiKey: Bool = false
    ) {
        self.engine = engine
        self.text = text
        self.detail = detail
        self.detectedSourceLang = detectedSourceLang
        self.targetLang = targetLang
        self.elapsedMs = elapsedMs
        self.error = error
        self.needsApiKey = needsApiKey
    }
}

public struct TranslationConfig: Sendable {
    public let enableDeepSeek: Bool
    public let deepseekApiKey: String
    public let deepseekBaseURL: String
    public let deepseekModel: String
    public let enableGoogle: Bool
    public let enableYoudao: Bool
    public let enableMyMemory: Bool
    public let enableSystemDict: Bool

    public init(
        enableDeepSeek: Bool,
        deepseekApiKey: String,
        deepseekBaseURL: String,
        deepseekModel: String,
        enableGoogle: Bool,
        enableYoudao: Bool,
        enableMyMemory: Bool,
        enableSystemDict: Bool
    ) {
        self.enableDeepSeek = enableDeepSeek
        self.deepseekApiKey = deepseekApiKey
        self.deepseekBaseURL = deepseekBaseURL
        self.deepseekModel = deepseekModel
        self.enableGoogle = enableGoogle
        self.enableYoudao = enableYoudao
        self.enableMyMemory = enableMyMemory
        self.enableSystemDict = enableSystemDict
    }
}

public final class TranslationService: @unchecked Sendable {
    public static let shared = TranslationService()

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 15
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Prefix & Language Detection

    /// Extracts translation payload if user typed a shortcut prefix like `fy 苹果`, `t hello`, `tr world`, `翻译 你好`.
    public static func extractTranslationPrefix(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["fy ", "tr ", "t ", "f ", "翻译 ", "译 "]
        let lower = trimmed.lowercased()
        for prefix in prefixes {
            if lower.hasPrefix(prefix) {
                let idx = trimmed.index(trimmed.startIndex, offsetBy: prefix.count)
                return String(trimmed[idx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    public static func containsChinese(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value) {
                return true
            }
        }
        return false
    }

    public static func resolveLanguages(text: String, target: TranslationTargetLanguage) -> (source: String, target: TranslationTargetLanguage) {
        let hasCN = containsChinese(text)
        if target == .auto {
            return hasCN ? ("zh-CN", .en) : ("en", .zhCN)
        }
        let src = hasCN ? "zh-CN" : "en"
        return (src, target)
    }

    // MARK: - Concurrent Multi-Engine Translation

    public func translateAll(
        text: String,
        target: TranslationTargetLanguage,
        config: TranslationConfig,
        onResult: @escaping @Sendable (TranslationResult) -> Void
    ) async {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }

        let resolved = Self.resolveLanguages(text: cleanText, target: target)
        let isSingleShortTerm = !cleanText.contains("\n") && cleanText.split(separator: " ").count <= 3 && cleanText.count <= 40

        await withTaskGroup(of: Void.self) { group in
            if config.enableDeepSeek {
                group.addTask {
                    let result = await self.translateWithDeepSeek(
                        text: cleanText,
                        target: resolved.target,
                        apiKey: config.deepseekApiKey,
                        baseURL: config.deepseekBaseURL,
                        model: config.deepseekModel
                    )
                    onResult(result)
                }
            }

            if config.enableGoogle {
                group.addTask {
                    let result = await self.translateWithGoogle(text: cleanText, target: resolved.target)
                    onResult(result)
                }
            }

            if config.enableYoudao && isSingleShortTerm {
                group.addTask {
                    let result = await self.lookupWithYoudao(text: cleanText, target: resolved.target)
                    if result.error == nil || !result.text.isEmpty {
                        onResult(result)
                    }
                }
            }

            if config.enableMyMemory && cleanText.utf8.count <= 480 {
                group.addTask {
                    let result = await self.translateWithMyMemory(
                        text: cleanText,
                        source: resolved.source,
                        target: resolved.target
                    )
                    onResult(result)
                }
            }

            if config.enableSystemDict && isSingleShortTerm {
                group.addTask {
                    if let result = self.lookupWithSystemDictionary(text: cleanText, target: resolved.target) {
                        onResult(result)
                    }
                }
            }
        }
    }

    // MARK: - Engine 1: DeepSeek API (OpenAI-Compatible)

    private func translateWithDeepSeek(
        text: String,
        target: TranslationTargetLanguage,
        apiKey: String,
        baseURL: String,
        model: String
    ) async -> TranslationResult {
        let start = CFAbsoluteTimeGetCurrent()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return TranslationResult(
                engine: .deepseek,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: 0,
                error: "尚未配置 DeepSeek API Key，点击右侧按钮前往设置填写即可启用 AI 高质量翻译。",
                needsApiKey: true
            )
        }

        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase.isEmpty ? "https://api.deepseek.com" : trimmedBase)/chat/completions"

        guard let url = URL(string: endpointString) else {
            return TranslationResult(
                engine: .deepseek,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: 0,
                error: "DeepSeek Base URL 格式无效"
            )
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let isShortTerm = !text.contains("\n") && text.split(separator: " ").count <= 3 && text.count <= 36
        let systemPrompt: String
        if isShortTerm {
            systemPrompt = """
            You are a concise, accurate translator. Translate the user's input into \(target.promptLanguageName).
            Rules:
            - Output the natural, idiomatic translation on the first line.
            - Optionally add 1 brief line of part-of-speech / alternate meanings in Chinese.
            - Do not add filler phrases like "Here is the translation:".
            """
        } else {
            systemPrompt = """
            You are an expert translator. Translate the user's entire text into \(target.promptLanguageName) naturally and accurately.
            Rules:
            - Preserve all original paragraph breaks and structure.
            - Output ONLY the translated text with no introductory or concluding remarks.
            """
        }

        let body: [String: Any] = [
            "model": model.isEmpty ? "deepseek-chat" : model,
            "temperature": 0.2,
            "max_tokens": 4096,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text]
            ]
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await session.data(for: request)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let errMsg = Self.parseOpenAIError(data) ?? "HTTP \(http.statusCode)"
                return TranslationResult(
                    engine: .deepseek,
                    text: "",
                    targetLang: target.rawValue,
                    elapsedMs: elapsed,
                    error: "DeepSeek 请求失败：\(errMsg)"
                )
            }

            guard let content = Self.parseOpenAIChatContent(data), !content.isEmpty else {
                return TranslationResult(
                    engine: .deepseek,
                    text: "",
                    targetLang: target.rawValue,
                    elapsedMs: elapsed,
                    error: "DeepSeek 返回内容为空"
                )
            }

            if isShortTerm {
                let lines = content.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                let primary = lines.first ?? content
                let detail = lines.count > 1 ? lines.dropFirst().joined(separator: "\n") : nil
                return TranslationResult(
                    engine: .deepseek,
                    text: primary,
                    detail: detail,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            } else {
                return TranslationResult(
                    engine: .deepseek,
                    text: content,
                    detail: nil,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            }
        } catch {
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return TranslationResult(
                engine: .deepseek,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "网络错误：\(error.localizedDescription)"
            )
        }
    }

    // MARK: - Engine 2: Google Translate (Free, POST for Long Articles)

    private func translateWithGoogle(text: String, target: TranslationTargetLanguage) async -> TranslationResult {
        let start = CFAbsoluteTimeGetCurrent()

        // Primary endpoint: POST clients5.google.com/translate_a/t so multi-page articles never hit URL length limits
        var components = URLComponents(string: "https://clients5.google.com/translate_a/t")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "dict-chrome-ex"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: target.rawValue)
        ]

        do {
            var req = URLRequest(url: components.url!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")

            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "+&=")
            let encodedQ = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
            req.httpBody = "q=\(encodedQ)".data(using: .utf8)

            let (data, response) = try await session.data(for: req)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
               let parsed = Self.parseGoogleDictChromeResponse(data) {
                return TranslationResult(
                    engine: .google,
                    text: parsed.translated,
                    detectedSourceLang: parsed.detectedLang,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            }
        } catch {
            // Fall through to fallback endpoint
        }

        // Fallback endpoint: translate.googleapis.com/translate_a/single
        var fallback = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        fallback.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: target.rawValue),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]

        do {
            var req = URLRequest(url: fallback.url!)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await session.data(for: req)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            if let parsed = Self.parseGoogleSingleResponse(data) {
                return TranslationResult(
                    engine: .google,
                    text: parsed.translated,
                    detectedSourceLang: parsed.detectedLang,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            }
            return TranslationResult(
                engine: .google,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "Google 翻译暂时受限或无法连接"
            )
        } catch {
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return TranslationResult(
                engine: .google,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "Google 连接失败：\(error.localizedDescription)"
            )
        }
    }

    // MARK: - Engine 3: Youdao Dictionary (Free, Fast Word/Phrase Lookup)

    private func lookupWithYoudao(text: String, target: TranslationTargetLanguage) async -> TranslationResult {
        let start = CFAbsoluteTimeGetCurrent()
        var components = URLComponents(string: "https://dict.youdao.com/suggest")!
        components.queryItems = [
            URLQueryItem(name: "num", value: "4"),
            URLQueryItem(name: "doctype", value: "json"),
            URLQueryItem(name: "q", value: text)
        ]

        do {
            let (data, _) = try await session.data(from: components.url!)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            if let parsed = Self.parseYoudaoSuggestResponse(data) {
                return TranslationResult(
                    engine: .youdao,
                    text: parsed.primary,
                    detail: parsed.detail,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            }
            return TranslationResult(
                engine: .youdao,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "未查到词条"
            )
        } catch {
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return TranslationResult(
                engine: .youdao,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: error.localizedDescription
            )
        }
    }

    // MARK: - Engine 4: MyMemory (Free Multilingual)

    private func translateWithMyMemory(
        text: String,
        source: String,
        target: TranslationTargetLanguage
    ) async -> TranslationResult {
        let start = CFAbsoluteTimeGetCurrent()
        let langPair = "\(source)|\(target.rawValue)"

        var components = URLComponents(string: "https://api.mymemory.translated.net/get")!
        components.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: langPair)
        ]

        do {
            let (data, _) = try await session.data(from: components.url!)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            if let translated = Self.parseMyMemoryResponse(data) {
                return TranslationResult(
                    engine: .myMemory,
                    text: translated,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            }
            return TranslationResult(
                engine: .myMemory,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "MyMemory 未返回译文"
            )
        } catch {
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return TranslationResult(
                engine: .myMemory,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "MyMemory 请求失败：\(error.localizedDescription)"
            )
        }
    }

    // MARK: - Engine 5: macOS Built-in Offline Dictionary (Zero Latency)

    private func lookupWithSystemDictionary(text: String, target: TranslationTargetLanguage) -> TranslationResult? {
        let start = CFAbsoluteTimeGetCurrent()
        let cfText = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cfText))
        guard let rawDef = DCSCopyTextDefinition(nil, cfText, range)?.takeRetainedValue() as String? else {
            return nil
        }
        let cleaned = rawDef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let compact = cleaned.replacingOccurrences(of: "\n", with: " ")
        let truncated = compact.count > 220 ? String(compact.prefix(220)) + "…" : compact

        return TranslationResult(
            engine: .systemDict,
            text: truncated,
            targetLang: target.rawValue,
            elapsedMs: elapsed
        )
    }

    // MARK: - Response Parsers (Internal for Unit Testing)

    static func parseGoogleDictChromeResponse(_ data: Data) -> (translated: String, detectedLang: String?)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let outer = obj as? [[Any]], let first = outer.first, let translated = first.first as? String {
            let lang = first.count > 1 ? first[1] as? String : nil
            return (translated, lang)
        }
        if let strings = obj as? [String], let first = strings.first, !first.isEmpty {
            return (first, nil)
        }
        return nil
    }

    static func parseGoogleSingleResponse(_ data: Data) -> (translated: String, detectedLang: String?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [Any] else {
            return nil
        }
        var combined = ""
        for seg in segments {
            if let arr = seg as? [Any], let piece = arr.first as? String {
                combined += piece
            }
        }
        guard !combined.isEmpty else { return nil }
        let lang = root.count > 2 ? root[2] as? String : nil
        return (combined, lang)
    }

    static func parseYoudaoSuggestResponse(_ data: Data) -> (primary: String, detail: String?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = root["data"] as? [String: Any],
              let entries = dataDict["entries"] as? [[String: Any]],
              !entries.isEmpty else {
            return nil
        }
        let firstExplain = (entries[0]["explain"] as? String) ?? ""
        guard !firstExplain.isEmpty else { return nil }

        var extras: [String] = []
        for item in entries.dropFirst().prefix(3) {
            if let word = item["entry"] as? String, let exp = item["explain"] as? String {
                extras.append("\(word)：\(exp)")
            }
        }
        return (firstExplain, extras.isEmpty ? nil : extras.joined(separator: "\n"))
    }

    static func parseMyMemoryResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseData = root["responseData"] as? [String: Any],
              let translated = responseData["translatedText"] as? String else {
            return nil
        }
        let trimmed = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.uppercased().hasPrefix("MYMEMORY WARNING") else {
            return nil
        }
        return trimmed
    }

    static func parseOpenAIChatContent(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return nil
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseOpenAIError(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let err = root["error"] as? [String: Any],
              let msg = err["message"] as? String else {
            return nil
        }
        return msg
    }
}

@MainActor
public final class SpeechSpeaker {
    public static let shared = SpeechSpeaker()
    private let synthesizer = AVSpeechSynthesizer()

    public func speak(_ text: String, languageCode: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: languageCode)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }
}
