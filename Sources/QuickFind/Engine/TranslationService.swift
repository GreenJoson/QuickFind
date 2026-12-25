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

public struct AIProviderPreset: Identifiable, Hashable, Codable, Sendable {
    static let deepSeekHost = "api.deepseek.com"
    static let deepSeekDefaultModel = "deepseek-flash"

    public let id: String
    public let name: String
    public let shortName: String
    public let tagline: String
    public let defaultBaseURL: String
    public let defaultModel: String
    public let recommendedModels: [String]
    public let requiresApiKey: Bool
    public let badgeColorName: String

    public static let all: [AIProviderPreset] = [
        AIProviderPreset(
            id: "groq",
            name: "Groq（超快/免费低价）",
            shortName: "Groq",
            tagline: "LPU 极速推理，GPT OSS 20B/120B、Qwen3 等免费/极低价",
            defaultBaseURL: "https://api.groq.com/openai/v1",
            defaultModel: "openai/gpt-oss-20b",
            recommendedModels: ["openai/gpt-oss-20b", "openai/gpt-oss-120b", "qwen/qwen3-32b", "llama-3.3-70b-versatile"],
            requiresApiKey: true,
            badgeColorName: "orange"
        ),
        AIProviderPreset(
            id: "deepseek",
            name: "DeepSeek（深度求索）",
            shortName: "DeepSeek",
            tagline: "国产高性价比旗舰，中英互译极自然",
            defaultBaseURL: "https://api.deepseek.com",
            defaultModel: deepSeekDefaultModel,
            recommendedModels: [deepSeekDefaultModel, "deepseek-v4-pro"],
            requiresApiKey: true,
            badgeColorName: "indigo"
        ),
        AIProviderPreset(
            id: "siliconflow",
            name: "硅基流动 SiliconFlow",
            shortName: "硅基流动",
            tagline: "国内直连开源模型聚合，Qwen / DeepSeek / GLM 免费与低价模型",
            defaultBaseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "Qwen/Qwen2.5-7B-Instruct",
            recommendedModels: ["Qwen/Qwen2.5-7B-Instruct", "deepseek-ai/DeepSeek-V3", "THUDM/glm-4-9b-chat"],
            requiresApiKey: true,
            badgeColorName: "purple"
        ),
        AIProviderPreset(
            id: "qwen",
            name: "通义千问 DashScope（阿里云）",
            shortName: "通义千问",
            tagline: "阿里云百炼官方 OpenAI 兼容接口，中文语境与技术词汇精准",
            defaultBaseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            defaultModel: "qwen-turbo",
            recommendedModels: ["qwen-turbo", "qwen-plus", "qwen-long"],
            requiresApiKey: true,
            badgeColorName: "blue"
        ),
        AIProviderPreset(
            id: "zhipu",
            name: "智谱清言 GLM（BigModel）",
            shortName: "智谱 GLM",
            tagline: "glm-4-flash 免费高速，国内直连稳定",
            defaultBaseURL: "https://open.bigmodel.cn/api/paas/v4",
            defaultModel: "glm-4-flash",
            recommendedModels: ["glm-4-flash", "glm-4.5-flash", "glm-4-air"],
            requiresApiKey: true,
            badgeColorName: "teal"
        ),
        AIProviderPreset(
            id: "moonshot",
            name: "Kimi 月之暗面 (Moonshot)",
            shortName: "Kimi",
            tagline: "长文本语境翻译自然流畅",
            defaultBaseURL: "https://api.moonshot.cn/v1",
            defaultModel: "moonshot-v1-8k",
            recommendedModels: ["moonshot-v1-8k", "kimi-k2-0711-preview"],
            requiresApiKey: true,
            badgeColorName: "indigo"
        ),
        AIProviderPreset(
            id: "volcengine",
            name: "豆包 火山方舟（字节跳动）",
            shortName: "豆包方舟",
            tagline: "国内超低延迟与超低价模型接口",
            defaultBaseURL: "https://ark.cn-beijing.volces.com/api/v3",
            defaultModel: "doubao-1-5-lite-32k-250115",
            recommendedModels: ["doubao-1-5-lite-32k-250115", "doubao-1-5-pro-32k-250115"],
            requiresApiKey: true,
            badgeColorName: "blue"
        ),
        AIProviderPreset(
            id: "openrouter",
            name: "OpenRouter（海外多模型聚合）",
            shortName: "OpenRouter",
            tagline: "一个 Key 调全球百款免费/低价开源与闭源模型",
            defaultBaseURL: "https://openrouter.ai/api/v1",
            defaultModel: "google/gemini-2.5-flash",
            recommendedModels: ["google/gemini-2.5-flash", "deepseek/deepseek-chat-v3-0324:free", "openai/gpt-4o-mini"],
            requiresApiKey: true,
            badgeColorName: "purple"
        ),
        AIProviderPreset(
            id: "openai",
            name: "OpenAI",
            shortName: "OpenAI",
            tagline: "官方 GPT-4o-mini / GPT-4.1-nano 等低价高速模型",
            defaultBaseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini",
            recommendedModels: ["gpt-4o-mini", "gpt-4.1-mini", "gpt-4.1-nano"],
            requiresApiKey: true,
            badgeColorName: "teal"
        ),
        AIProviderPreset(
            id: "gemini",
            name: "Google Gemini（OpenAI 兼容）",
            shortName: "Gemini",
            tagline: "Gemini 2.5 Flash Lite 免费额度高、多语种优秀",
            defaultBaseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            defaultModel: "gemini-2.5-flash-lite",
            recommendedModels: ["gemini-2.5-flash-lite", "gemini-2.5-flash"],
            requiresApiKey: true,
            badgeColorName: "blue"
        ),
        AIProviderPreset(
            id: "ollama",
            name: "Ollama（本地完全离线开源模型）",
            shortName: "Ollama 本地",
            tagline: "免 API Key，调用本机运行的 Qwen / Llama / Gemma 离线翻译",
            defaultBaseURL: "http://127.0.0.1:11434/v1",
            defaultModel: "qwen2.5:7b",
            recommendedModels: ["qwen2.5:7b", "qwen3:8b", "llama3.2", "gemma3:4b"],
            requiresApiKey: false,
            badgeColorName: "orange"
        ),
        AIProviderPreset(
            id: "custom",
            name: "自定义 OpenAI 兼容接口",
            shortName: "自定义 AI",
            tagline: "任意 OneAPI / NewAPI / 自建中转站与私有模型",
            defaultBaseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini",
            recommendedModels: ["gpt-4o-mini", deepSeekDefaultModel, "qwen-turbo"],
            requiresApiKey: true,
            badgeColorName: "indigo"
        )
    ]

    public static func preset(for id: String) -> AIProviderPreset? {
        all.first { $0.id == id }
    }
}

public struct AIProviderProfile: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var enabled: Bool
    public var apiKey: String
    public var baseURL: String
    public var model: String
    public var requiresApiKey: Bool

    public init(
        id: String,
        name: String,
        enabled: Bool = false,
        apiKey: String = "",
        baseURL: String,
        model: String,
        requiresApiKey: Bool = true
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.model = model
        self.requiresApiKey = requiresApiKey
    }

    public var isConfigured: Bool {
        !requiresApiKey || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 官方直连接口且仍在用已公告停用的旧模型名。中转站可能自定义同名模型，不改动。
    var usesRetiredDeepSeekModel: Bool {
        id == "deepseek" && ["deepseek-chat", "deepseek-reasoner"].contains(model)
            && URL(string: baseURL)?.host?.lowercased() == AIProviderPreset.deepSeekHost
    }

    public static func defaultProfiles() -> [AIProviderProfile] {
        AIProviderPreset.all.map { preset in
            AIProviderProfile(
                id: preset.id,
                name: preset.shortName,
                enabled: preset.id == "deepseek",
                apiKey: "",
                baseURL: preset.defaultBaseURL,
                model: preset.defaultModel,
                requiresApiKey: preset.requiresApiKey
            )
        }
    }
}

public struct TranslationResult: Identifiable, Sendable {
    public let uniqueId: String
    public let engine: TranslationEngineKind
    public let providerTitle: String?
    public let text: String
    public let detail: String?
    public let detectedSourceLang: String?
    public let targetLang: String
    public let elapsedMs: Double
    public let error: String?
    public let needsApiKey: Bool

    public var id: String { uniqueId }
    var hasUsableText: Bool {
        error == nil && !needsApiKey && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var displayTitle: String { providerTitle ?? engine.rawValue }

    public init(
        engine: TranslationEngineKind,
        providerTitle: String? = nil,
        uniqueId: String? = nil,
        text: String,
        detail: String? = nil,
        detectedSourceLang: String? = nil,
        targetLang: String,
        elapsedMs: Double,
        error: String? = nil,
        needsApiKey: Bool = false
    ) {
        self.engine = engine
        self.providerTitle = providerTitle
        self.uniqueId = uniqueId ?? providerTitle ?? engine.rawValue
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
    public let aiProviders: [AIProviderProfile]
    public let aiFallbackOnly: Bool
    public let enableGoogle: Bool
    public let enableYoudao: Bool
    public let enableMyMemory: Bool
    public let enableSystemDict: Bool

    public init(
        enableDeepSeek: Bool,
        deepseekApiKey: String,
        deepseekBaseURL: String,
        deepseekModel: String,
        aiProviders: [AIProviderProfile] = [],
        aiFallbackOnly: Bool = false,
        enableGoogle: Bool,
        enableYoudao: Bool,
        enableMyMemory: Bool,
        enableSystemDict: Bool
    ) {
        self.enableDeepSeek = enableDeepSeek
        self.deepseekApiKey = deepseekApiKey
        self.deepseekBaseURL = deepseekBaseURL
        self.deepseekModel = deepseekModel
        self.aiProviders = aiProviders
        self.aiFallbackOnly = aiFallbackOnly
        self.enableGoogle = enableGoogle
        self.enableYoudao = enableYoudao
        self.enableMyMemory = enableMyMemory
        self.enableSystemDict = enableSystemDict
    }
}

public final class TranslationService: @unchecked Sendable {
    public static let shared = TranslationService()

    /// 用户选择 AI 优先时，已有免费译文后最多为 AI 等待的时间。
    private static let aiPreferenceWindow: Duration = .seconds(3)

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

    /// Returns true when CJK characters outweigh Latin words, so English articles
    /// containing a few quoted Chinese characters still translate into Chinese,
    /// while Chinese text containing identifiers like "SwiftUI" stays Chinese.
    public static func isPredominantlyChinese(_ text: String) -> Bool {
        var cjkCount = 0
        var latinWordCount = 0
        var inLatinWord = false

        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
                || (0x20000...0x2EBEF).contains(scalar.value) {
                cjkCount += 1
                inLatinWord = false
            } else if (0x41...0x5A).contains(scalar.value)
                || (0x61...0x7A).contains(scalar.value)
                || (0x00C0...0x024F).contains(scalar.value) {
                if !inLatinWord {
                    latinWordCount += 1
                    inLatinWord = true
                }
            } else if scalar.value == 0x27 || scalar.value == 0x2019 {
                // Keep contractions like "I've" / "don't" as a single Latin word.
                continue
            } else {
                inLatinWord = false
            }
        }

        guard cjkCount > 0 else { return false }
        guard latinWordCount > 0 else { return true }
        return cjkCount >= latinWordCount
    }

    static func flippedAutoTargetIfSameLanguage(
        detectedLang: String?,
        currentTarget: TranslationTargetLanguage,
        isAutoMode: Bool
    ) -> TranslationTargetLanguage? {
        guard isAutoMode, let raw = detectedLang?.lowercased(), !raw.isEmpty else {
            return nil
        }
        let detectedIsChinese = raw.hasPrefix("zh")
        let detectedIsEnglish = raw == "en" || raw.hasPrefix("en-")
        if currentTarget == .en && detectedIsEnglish {
            return .zhCN
        }
        if currentTarget == .zhCN && detectedIsChinese {
            return .en
        }
        return nil
    }

    public static func resolveLanguages(text: String, target: TranslationTargetLanguage) -> (source: String, target: TranslationTargetLanguage) {
        let isCN = isPredominantlyChinese(text)
        if target == .auto {
            return isCN ? ("zh-CN", .en) : ("en", .zhCN)
        }
        let src = isCN ? "zh-CN" : "en"
        return (src, target)
    }

    // MARK: - Concurrent Multi-Engine Translation

    public enum Purpose { case comparison, selection, input }

    @discardableResult
    public func translateAll(
        text: String,
        target: TranslationTargetLanguage,
        config: TranslationConfig,
        purpose: Purpose = .comparison,
        onResult: @escaping @Sendable (TranslationResult) -> Void
    ) async -> TranslationResult? {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return nil }

        let resolved = Self.resolveLanguages(text: cleanText, target: target)
        let isSingleShortTerm = !cleanText.contains("\n") && cleanText.split(separator: " ").count <= 3 && cleanText.count <= 40

        guard !Task.isCancelled else { return nil }
        var providers = config.aiProviders.filter(\.enabled)
        if config.aiProviders.isEmpty && config.enableDeepSeek {
            providers.append(AIProviderProfile(
                id: "deepseek", name: "DeepSeek AI", enabled: true,
                apiKey: config.deepseekApiKey, baseURL: config.deepseekBaseURL,
                model: config.deepseekModel, requiresApiKey: true
            ))
        }

        // 快速翻译只取一条结果，免费引擎总是更快。用户关闭「免费翻译优先」即表示要用 AI，此时先等 AI，免费译文留作兜底。
        var pendingAI = providers.filter(\.isConfigured).count
        let prefersAI = purpose != .comparison && !config.aiFallbackOnly
            && providers.contains { $0.requiresApiKey && $0.isConfigured }
        let aiDeadline = ContinuousClock.now + Self.aiPreferenceWindow

        // 免费引擎与本地模型并发，逐条显示结果。等所有候选结束再决定是否调用付费接口。
        let firstResult = await withTaskGroup(of: TranslationResult?.self, returning: TranslationResult?.self) { group in
            for provider in providers where !config.aiFallbackOnly || !provider.requiresApiKey {
                group.addTask {
                    await self.translateWithOpenAICompatible(
                        text: cleanText, target: resolved.target, provider: provider, allowsNotes: purpose != .input
                    )
                }
            }
            if config.enableGoogle {
                group.addTask {
                    await self.translateWithGoogle(text: cleanText, target: resolved.target, autoFlip: target == .auto)
                }
            }
            if purpose != .input && config.enableYoudao && isSingleShortTerm {
                group.addTask {
                    let result = await self.lookupWithYoudao(text: cleanText, target: resolved.target)
                    return result.hasUsableText ? result : nil
                }
            }
            if config.enableMyMemory && cleanText.utf8.count <= 480 {
                group.addTask {
                    await self.translateWithMyMemory(text: cleanText, source: resolved.source, target: resolved.target)
                }
            }
            if purpose != .input && config.enableSystemDict && isSingleShortTerm {
                group.addTask {
                    self.lookupWithSystemDictionary(text: cleanText, target: resolved.target)
                }
            }
            if prefersAI {
                group.addTask {
                    try? await Task.sleep(until: aiDeadline)
                    return nil
                }
            }
            var first: TranslationResult?
            var sentence: TranslationResult?
            for await result in group {
                guard !Task.isCancelled else { continue }
                if let result {
                    let isAI = result.engine == .deepseek
                    if isAI && !result.needsApiKey { pendingAI -= 1 }
                    if result.hasUsableText {
                        if first == nil { first = result }
                        // 快速翻译优先使用整句译文；词典释义可兜底，但不能写回输入框。
                        if purpose != .comparison && result.engine != .systemDict && result.engine != .youdao {
                            if isAI || !prefersAI {
                                group.cancelAll()
                                return result
                            }
                            if sentence == nil { sentence = result }
                        }
                    }
                    onResult(result)
                }
                // AI 全部失败或超过等待窗口，直接采用已到手的免费译文。
                if let sentence, pendingAI <= 0 || ContinuousClock.now >= aiDeadline {
                    group.cancelAll()
                    return sentence
                }
            }
            return first
        }

        guard config.aiFallbackOnly, firstResult == nil else { return firstResult }
        for provider in providers where provider.requiresApiKey {
            guard !Task.isCancelled else { return nil }
            let result = await translateWithOpenAICompatible(
                text: cleanText, target: resolved.target, provider: provider, allowsNotes: purpose != .input
            )
            guard !Task.isCancelled else { return nil }
            onResult(result)
            if result.hasUsableText { return result }
        }
        return nil
    }

    // MARK: - Engine 1: OpenAI-Compatible Multi-Provider AI (Groq, DeepSeek, SiliconFlow, Qwen, GLM, Kimi, OpenRouter, Ollama...)

    private func translateWithOpenAICompatible(
        text: String,
        target: TranslationTargetLanguage,
        provider: AIProviderProfile,
        allowsNotes: Bool
    ) async -> TranslationResult {
        let start = CFAbsoluteTimeGetCurrent()
        let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelShort = provider.model.split(separator: "/").last.map(String.init) ?? provider.model
        let badgeTitle = modelShort.isEmpty ? provider.name : "\(provider.name) · \(modelShort)"
        let uid = "ai.\(provider.id)"

        if provider.requiresApiKey && key.isEmpty {
            return TranslationResult(
                engine: .deepseek,
                providerTitle: provider.name,
                uniqueId: uid,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: 0,
                error: "尚未配置 \(provider.name) API Key，点击右侧前往偏好设置填写即可启用 AI 翻译（也可切换 Groq / 硅基流动 / Ollama 等）。",
                needsApiKey: true
            )
        }

        let rawBase = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // Never silently fall back an empty Base URL to any preset (users can explicitly click "恢复默认" in Preferences!)
        guard !rawBase.isEmpty else {
            return TranslationResult(
                engine: .deepseek,
                providerTitle: badgeTitle,
                uniqueId: uid,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: 0,
                error: "请先在偏好设置填写 \(provider.name) 的 Base URL（或点击「恢复默认」）"
            )
        }
        let resolvedBase = rawBase

        let endpointString = resolvedBase.hasSuffix("/chat/completions")
            ? resolvedBase
            : "\(resolvedBase)/chat/completions"

        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return TranslationResult(
                engine: .deepseek,
                providerTitle: badgeTitle,
                uniqueId: uid,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: 0,
                error: "\(provider.name) Base URL 格式无效"
            )
        }

        let isLoopbackHost = (host == "127.0.0.1" || host == "localhost" || host == "::1")
        if scheme != "https" && !(scheme == "http" && isLoopbackHost) {
            return TranslationResult(
                engine: .deepseek,
                providerTitle: badgeTitle,
                uniqueId: uid,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: 0,
                error: "为保护 API Key 安全，远程接口必须使用 HTTPS（仅本机 127.0.0.1 / localhost 允许 HTTP）"
            )
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if provider.id == "openrouter" {
            request.setValue("QuickFind", forHTTPHeaderField: "X-Title")
        }

        let isShortTerm = allowsNotes && !text.contains("\n") && text.split(separator: " ").count <= 3 && text.count <= 36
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

        var body: [String: Any] = [
            "model": provider.model.isEmpty ? AIProviderPreset.deepSeekDefaultModel : provider.model,
            "temperature": 0.2,
            "max_tokens": 4096,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text]
            ]
        ]

        // DeepSeek 新模型默认开启思考，翻译不需要，关闭后才能快速返回。其他厂商不认识该字段，不发送。
        if host == AIProviderPreset.deepSeekHost {
            body["thinking"] = ["type": "disabled"]
        }

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            try Task.checkCancellation()
            let (data, response) = try await session.data(for: request)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let errMsg = Self.parseOpenAIError(data) ?? "HTTP \(http.statusCode)"
                return TranslationResult(
                    engine: .deepseek,
                    providerTitle: badgeTitle,
                    uniqueId: uid,
                    text: "",
                    targetLang: target.rawValue,
                    elapsedMs: elapsed,
                    error: "\(provider.name) 请求失败：\(errMsg)"
                )
            }

            guard let content = Self.parseOpenAIChatContent(data), !content.isEmpty else {
                return TranslationResult(
                    engine: .deepseek,
                    providerTitle: badgeTitle,
                    uniqueId: uid,
                    text: "",
                    targetLang: target.rawValue,
                    elapsedMs: elapsed,
                    error: "\(provider.name) 返回内容为空"
                )
            }

            if isShortTerm {
                let lines = content.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                let primary = lines.first ?? content
                let detail = lines.count > 1 ? lines.dropFirst().joined(separator: "\n") : nil
                return TranslationResult(
                    engine: .deepseek,
                    providerTitle: badgeTitle,
                    uniqueId: uid,
                    text: primary,
                    detail: detail,
                    targetLang: target.rawValue,
                    elapsedMs: elapsed
                )
            } else {
                return TranslationResult(
                    engine: .deepseek,
                    providerTitle: badgeTitle,
                    uniqueId: uid,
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
                providerTitle: badgeTitle,
                uniqueId: uid,
                text: "",
                targetLang: target.rawValue,
                elapsedMs: elapsed,
                error: "\(provider.name) 网络错误：\(error.localizedDescription)"
            )
        }
    }

    // MARK: - Engine 2: Google Translate (Free, POST for Long Articles)

    private func translateWithGoogle(
        text: String,
        target: TranslationTargetLanguage,
        autoFlip: Bool = false
    ) async -> TranslationResult {
        let first = await requestGoogle(text: text, target: target)
        guard first.hasUsableText,
              let flipped = Self.flippedAutoTargetIfSameLanguage(
                  detectedLang: first.detectedSourceLang,
                  currentTarget: target,
                  isAutoMode: autoFlip
              ),
              !Task.isCancelled else {
            return first
        }
        let retried = await requestGoogle(text: text, target: flipped)
        return retried.hasUsableText ? retried : first
    }

    private func requestGoogle(text: String, target: TranslationTargetLanguage) async -> TranslationResult {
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
            try Task.checkCancellation()
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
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
            try Task.checkCancellation()
            let (data, response) = try await session.data(from: components.url!)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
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
            try Task.checkCancellation()
            let (data, response) = try await session.data(from: components.url!)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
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
        if let outer = obj as? [[Any]], let first = outer.first, let translated = first.first as? String,
           !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lang = first.count > 1 ? first[1] as? String : nil
            return (translated, lang)
        }
        if let strings = obj as? [String], let first = strings.first, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        guard !combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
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
        if let result = root["result"] as? [String: Any], let code = result["code"],
           String(describing: code) != "200" { return nil }
        let firstExplain = (entries[0]["explain"] as? String) ?? ""
        guard !firstExplain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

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
        if let status = root["responseStatus"], String(describing: status) != "200" { return nil }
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
