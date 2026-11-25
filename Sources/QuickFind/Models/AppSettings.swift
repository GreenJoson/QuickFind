import Carbon
import Foundation
import ServiceManagement

public struct HotkeyPreset: Identifiable, Hashable, Codable {
    public let id: String
    public let label: String
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let leftCommandMode: LeftCommandTriggerMode?
    public let isDoubleLeftOption: Bool
    public let isDisabled: Bool

    public var isDoubleLeftCommand: Bool {
        leftCommandMode != nil || isDoubleLeftOption
    }

    public init(
        id: String,
        label: String,
        keyCode: UInt32,
        modifiers: UInt32,
        leftCommandMode: LeftCommandTriggerMode? = nil,
        isDoubleLeftOption: Bool = false,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.label = label
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.leftCommandMode = leftCommandMode
        self.isDoubleLeftOption = isDoubleLeftOption
        self.isDisabled = isDisabled
    }

    public static let doubleLeftCommand = HotkeyPreset(
        id: "double-left-cmd",
        label: "双击左花键 (左 ⌘ × 2)",
        keyCode: 55,
        modifiers: 0,
        leftCommandMode: .doubleTap
    )

    public static let longPressLeftCommand = HotkeyPreset(
        id: "long-press-left-cmd",
        label: "长按左花键 (按住左 ⌘ 0.55秒)",
        keyCode: 55,
        modifiers: 0,
        leftCommandMode: .longPress
    )

    public static let optionF = HotkeyPreset(
        id: "option-f",
        label: "Option + F (⌥ + F)",
        keyCode: UInt32(kVK_ANSI_F),
        modifiers: UInt32(optionKey)
    )

    public static let optionSpace = HotkeyPreset(
        id: "option-space",
        label: "Option + 空格 (⌥ + Space)",
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(optionKey)
    )

    public static let controlSpace = HotkeyPreset(
        id: "control-space",
        label: "Control + 空格 (⌃ + Space)",
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey)
    )

    public static let commandShiftSpace = HotkeyPreset(
        id: "cmd-shift-space",
        label: "Command + Shift + 空格 (⌘ + ⇧ + Space)",
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(cmdKey | shiftKey)
    )

    public static let commandOptionSpace = HotkeyPreset(
        id: "cmd-option-space",
        label: "Command + Option + 空格 (⌘ + ⌥ + Space)",
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(cmdKey | optionKey)
    )

    public static let optionS = HotkeyPreset(
        id: "option-s",
        label: "Option + S (⌥ + S)",
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: UInt32(optionKey)
    )

    // --- Direct Translation Presets ---

    public static let optionT = HotkeyPreset(
        id: "option-t",
        label: "Option + T (⌥ + T)",
        keyCode: UInt32(kVK_ANSI_T),
        modifiers: UInt32(optionKey)
    )

    public static let doubleLeftOption = HotkeyPreset(
        id: "double-left-opt",
        label: "双击左 Option (左 ⌥ × 2)",
        keyCode: 58,
        modifiers: 0,
        isDoubleLeftOption: true
    )

    public static let commandOptionT = HotkeyPreset(
        id: "cmd-option-t",
        label: "Command + Option + T (⌘ + ⌥ + T)",
        keyCode: UInt32(kVK_ANSI_T),
        modifiers: UInt32(cmdKey | optionKey)
    )

    public static let controlT = HotkeyPreset(
        id: "control-t",
        label: "Control + T (⌃ + T)",
        keyCode: UInt32(kVK_ANSI_T),
        modifiers: UInt32(controlKey)
    )

    public static let disabledTranslateHotkey = HotkeyPreset(
        id: "translate-disabled",
        label: "关闭独立翻译快捷键",
        keyCode: 0,
        modifiers: 0,
        isDisabled: true
    )

    public static let allPresets: [HotkeyPreset] = [
        .doubleLeftCommand,
        .longPressLeftCommand,
        .optionF,
        .optionS,
        .commandOptionSpace,
        .commandShiftSpace,
        .controlSpace,
        .optionSpace
    ]

    public static let allTranslatePresets: [HotkeyPreset] = [
        .optionT,
        .doubleLeftOption,
        .commandOptionT,
        .controlT,
        .disabledTranslateHotkey
    ]
}

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let indexedPaths = "qf.indexedPaths"
        static let excludedNames = "qf.excludedNames"
        static let excludedSubpaths = "qf.excludedSubpaths"
        static let includeHiddenFiles = "qf.includeHiddenFiles"
        static let hotkeyPresetId = "qf.hotkeyPresetId"
        static let translateHotkeyPresetId = "qf.translateHotkeyPresetId"
        static let maxResults = "qf.maxResults"
        static let recentPaths = "qf.recentPaths"
        static let autoReindexMinutes = "qf.autoReindexMinutes"
        static let enableDeepSeek = "qf.tr.enableDeepSeek"
        static let deepseekApiKey = "qf.tr.deepseekApiKey"
        static let deepseekBaseURL = "qf.tr.deepseekBaseURL"
        static let deepseekModel = "qf.tr.deepseekModel"
        static let enableGoogle = "qf.tr.enableGoogle"
        static let enableYoudao = "qf.tr.enableYoudao"
        static let enableMyMemory = "qf.tr.enableMyMemory"
        static let enableSystemDict = "qf.tr.enableSystemDict"
        static let defaultsVersion = "qf.defaultsVersion"
    }

    public static let defaultExcludedNames: [String] = [
        ".Trash",
        ".git",
        "node_modules",
        "Pods",
        "vendor",
        "asset-db",
        "DerivedData",
        ".build",
        ".cache",
        ".cargo",
        ".rustup",
        ".gradle",
        ".m2",
        ".npm",
        ".pnpm-store",
        ".bun",
        ".cocoapods",
        ".pub-cache",
        ".nvm",
        ".venv",
        "venv",
        "__pycache__",
        ".next",
        ".nuxt",
        ".turbo",
        ".DS_Store"
    ]

    public static let defaultExcludedSubpaths: [String] = [
        "Library/Caches",
        "Library/Containers",
        "Library/Group Containers",
        "Library/Daemon Containers",
        "Library/Saved Application State",
        "Library/Logs",
        "Library/Metadata",
        "Library/Developer",
        "Library/Android",
        "Library/Application Support",
        "Library/CloudStorage",
        "Library/Mobile Documents",
        "Library/Mail",
        "Library/Messages",
        "Library/Safari",
        "Movies/CapCut/User Data/Cache",
        "go/pkg",
        "Parallels"
    ]

    @Published public var indexedPaths: [String] {
        didSet { defaults.set(indexedPaths, forKey: Keys.indexedPaths) }
    }

    @Published public var excludedNames: [String] {
        didSet { defaults.set(excludedNames, forKey: Keys.excludedNames) }
    }

    @Published public var excludedSubpaths: [String] {
        didSet { defaults.set(excludedSubpaths, forKey: Keys.excludedSubpaths) }
    }

    @Published public var includeHiddenFiles: Bool {
        didSet { defaults.set(includeHiddenFiles, forKey: Keys.includeHiddenFiles) }
    }

    @Published public var hotkeyPresetId: String {
        didSet {
            defaults.set(hotkeyPresetId, forKey: Keys.hotkeyPresetId)
            onHotkeyChanged?(currentHotkey)
        }
    }

    @Published public var translateHotkeyPresetId: String {
        didSet {
            defaults.set(translateHotkeyPresetId, forKey: Keys.translateHotkeyPresetId)
            onTranslateHotkeyChanged?(currentTranslateHotkey)
        }
    }

    @Published public var maxResults: Int {
        didSet { defaults.set(maxResults, forKey: Keys.maxResults) }
    }

    @Published public var recentPaths: [String] {
        didSet { defaults.set(recentPaths, forKey: Keys.recentPaths) }
    }

    /// 0 means disabled; otherwise periodic background full reindex interval in minutes
    @Published public var autoReindexMinutes: Int {
        didSet {
            defaults.set(autoReindexMinutes, forKey: Keys.autoReindexMinutes)
            onAutoReindexIntervalChanged?(autoReindexMinutes)
        }
    }

    // MARK: - Translation Settings

    @Published public var enableDeepSeek: Bool {
        didSet { defaults.set(enableDeepSeek, forKey: Keys.enableDeepSeek) }
    }

    @Published public var deepseekApiKey: String {
        didSet { defaults.set(deepseekApiKey, forKey: Keys.deepseekApiKey) }
    }

    @Published public var deepseekBaseURL: String {
        didSet { defaults.set(deepseekBaseURL, forKey: Keys.deepseekBaseURL) }
    }

    @Published public var deepseekModel: String {
        didSet { defaults.set(deepseekModel, forKey: Keys.deepseekModel) }
    }

    @Published public var enableGoogle: Bool {
        didSet { defaults.set(enableGoogle, forKey: Keys.enableGoogle) }
    }

    @Published public var enableYoudao: Bool {
        didSet { defaults.set(enableYoudao, forKey: Keys.enableYoudao) }
    }

    @Published public var enableMyMemory: Bool {
        didSet { defaults.set(enableMyMemory, forKey: Keys.enableMyMemory) }
    }

    @Published public var enableSystemDict: Bool {
        didSet { defaults.set(enableSystemDict, forKey: Keys.enableSystemDict) }
    }

    @Published public var hotkeyRegistrationOK: Bool = true

    public var onHotkeyChanged: ((HotkeyPreset) -> Void)?
    public var onTranslateHotkeyChanged: ((HotkeyPreset) -> Void)?
    public var onAutoReindexIntervalChanged: ((Int) -> Void)?

    public var currentHotkey: HotkeyPreset {
        HotkeyPreset.allPresets.first { $0.id == hotkeyPresetId } ?? .doubleLeftCommand
    }

    public var currentTranslateHotkey: HotkeyPreset {
        HotkeyPreset.allTranslatePresets.first { $0.id == translateHotkeyPresetId } ?? .optionT
    }

    public var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let savedVersion = defaults.integer(forKey: Keys.defaultsVersion)
        if savedVersion < 3 {
            // Upgrade exclusions & hidden-file default so massive hidden tool caches (.gemini/.dartServer/.codex/venv) don't stall indexing
            defaults.set(Self.defaultExcludedNames, forKey: Keys.excludedNames)
            defaults.set(Self.defaultExcludedSubpaths, forKey: Keys.excludedSubpaths)
            defaults.set(false, forKey: Keys.includeHiddenFiles)
            defaults.set(3, forKey: Keys.defaultsVersion)
        }

        self.indexedPaths = defaults.stringArray(forKey: Keys.indexedPaths) ?? [home]
        self.excludedNames = defaults.stringArray(forKey: Keys.excludedNames) ?? Self.defaultExcludedNames
        self.excludedSubpaths = defaults.stringArray(forKey: Keys.excludedSubpaths) ?? Self.defaultExcludedSubpaths
        self.includeHiddenFiles = defaults.object(forKey: Keys.includeHiddenFiles) as? Bool ?? false
        self.hotkeyPresetId = defaults.string(forKey: Keys.hotkeyPresetId) ?? HotkeyPreset.doubleLeftCommand.id
        self.translateHotkeyPresetId = defaults.string(forKey: Keys.translateHotkeyPresetId) ?? HotkeyPreset.optionT.id
        let savedMax = defaults.integer(forKey: Keys.maxResults)
        self.maxResults = savedMax > 0 ? savedMax : 250
        self.recentPaths = defaults.stringArray(forKey: Keys.recentPaths) ?? []
        if defaults.object(forKey: Keys.autoReindexMinutes) != nil {
            self.autoReindexMinutes = defaults.integer(forKey: Keys.autoReindexMinutes)
        } else {
            self.autoReindexMinutes = 30
        }

        self.enableDeepSeek = defaults.object(forKey: Keys.enableDeepSeek) as? Bool ?? true
        self.deepseekApiKey = defaults.string(forKey: Keys.deepseekApiKey) ?? ""
        self.deepseekBaseURL = defaults.string(forKey: Keys.deepseekBaseURL) ?? "https://api.deepseek.com"
        self.deepseekModel = defaults.string(forKey: Keys.deepseekModel) ?? "deepseek-chat"
        self.enableGoogle = defaults.object(forKey: Keys.enableGoogle) as? Bool ?? true
        self.enableYoudao = defaults.object(forKey: Keys.enableYoudao) as? Bool ?? true
        self.enableMyMemory = defaults.object(forKey: Keys.enableMyMemory) as? Bool ?? true
        self.enableSystemDict = defaults.object(forKey: Keys.enableSystemDict) as? Bool ?? true
    }

    public func snapshotTranslationConfig() -> TranslationConfig {
        TranslationConfig(
            enableDeepSeek: enableDeepSeek,
            deepseekApiKey: deepseekApiKey,
            deepseekBaseURL: deepseekBaseURL,
            deepseekModel: deepseekModel,
            enableGoogle: enableGoogle,
            enableYoudao: enableYoudao,
            enableMyMemory: enableMyMemory,
            enableSystemDict: enableSystemDict
        )
    }

    public func recordRecentOpen(_ path: String) {
        var updated = recentPaths.filter { $0 != path }
        updated.insert(path, at: 0)
        if updated.count > 12 {
            updated = Array(updated.prefix(12))
        }
        recentPaths = updated
    }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        objectWillChange.send()
    }

    public func snapshotConfig() -> IndexConfig {
        IndexConfig(
            roots: indexedPaths,
            excludedNames: Set(excludedNames),
            excludedSubpaths: excludedSubpaths,
            includeHiddenFiles: includeHiddenFiles
        )
    }
}

public struct IndexConfig: Sendable, Equatable {
    public let roots: [String]
    public let excludedNames: Set<String>
    public let excludedSubpaths: [String]
    public let includeHiddenFiles: Bool

    public init(
        roots: [String],
        excludedNames: Set<String>,
        excludedSubpaths: [String],
        includeHiddenFiles: Bool
    ) {
        self.roots = roots
        self.excludedNames = excludedNames
        self.excludedSubpaths = excludedSubpaths
        self.includeHiddenFiles = includeHiddenFiles
    }
}
