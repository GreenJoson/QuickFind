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

    // --- Screenshot & Screen Recording Presets ---

    public static let optionA = HotkeyPreset(
        id: "option-a",
        label: "Option + A (⌥ + A)",
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: UInt32(optionKey)
    )

    public static let commandOptionA = HotkeyPreset(
        id: "cmd-option-a",
        label: "Command + Option + A (⌘ + ⌥ + A)",
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: UInt32(cmdKey | optionKey)
    )

    public static let controlShiftA = HotkeyPreset(
        id: "ctrl-shift-a",
        label: "Control + Shift + A (⌃ + ⇧ + A)",
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: UInt32(controlKey | shiftKey)
    )

    public static let disabledRegionCapture = HotkeyPreset(
        id: "region-capture-disabled",
        label: "关闭局部截图快捷键",
        keyCode: 0,
        modifiers: 0,
        isDisabled: true
    )

    public static let optionShiftA = HotkeyPreset(
        id: "option-shift-a",
        label: "Option + Shift + A (⌥ + ⇧ + A)",
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: UInt32(optionKey | shiftKey)
    )

    public static let commandOptionS = HotkeyPreset(
        id: "cmd-option-s",
        label: "Command + Option + S (⌘ + ⌥ + S)",
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: UInt32(cmdKey | optionKey)
    )

    public static let controlShiftS = HotkeyPreset(
        id: "ctrl-shift-s",
        label: "Control + Shift + S (⌃ + ⇧ + S)",
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: UInt32(controlKey | shiftKey)
    )

    public static let disabledFullCapture = HotkeyPreset(
        id: "full-capture-disabled",
        label: "关闭全屏截图快捷键",
        keyCode: 0,
        modifiers: 0,
        isDisabled: true
    )

    public static let optionR = HotkeyPreset(
        id: "option-r",
        label: "Option + R (⌥ + R)",
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(optionKey)
    )

    public static let commandOptionR = HotkeyPreset(
        id: "cmd-option-r",
        label: "Command + Option + R (⌘ + ⌥ + R)",
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(cmdKey | optionKey)
    )

    public static let controlShiftR = HotkeyPreset(
        id: "ctrl-shift-r",
        label: "Control + Shift + R (⌃ + ⇧ + R)",
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(controlKey | shiftKey)
    )

    public static let disabledScreenRecord = HotkeyPreset(
        id: "screen-record-disabled",
        label: "关闭桌面录屏快捷键",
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

    public static let allRegionCapturePresets: [HotkeyPreset] = [
        .optionA,
        .commandOptionA,
        .controlShiftA,
        .disabledRegionCapture
    ]

    public static let allFullCapturePresets: [HotkeyPreset] = [
        .optionShiftA,
        .commandOptionS,
        .controlShiftS,
        .disabledFullCapture
    ]

    public static let allScreenRecordPresets: [HotkeyPreset] = [
        .optionR,
        .commandOptionR,
        .controlShiftR,
        .disabledScreenRecord
    ]
}

public enum DockVisibilityMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case whenWindowOpen = "whenWindowOpen"
    case always = "always"
    case menuBarOnly = "menuBarOnly"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .whenWindowOpen: return "打开窗口时显示（推荐）"
        case .always: return "始终常驻程序坞"
        case .menuBarOnly: return "仅顶部状态栏隐藏"
        }
    }

    public func shouldShowInDockAndSwitcher(windowVisible: Bool) -> Bool {
        switch self {
        case .whenWindowOpen: return windowVisible
        case .always: return true
        case .menuBarOnly: return false
        }
    }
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
        static let aiProvidersJSON = "qf.tr.aiProvidersJSON"
        static let inputHotkey = "qf.tr.inputHotkey"
        // 沿用旧版存储键，升级后保留开关状态。
        static let repeatedSpaceTranslation = "qf.tr.tripleSpace"
        static let webSelection = "qf.tr.webSelection"
        static let aiFallbackOnly = "qf.tr.aiFallbackOnly"
        static let enableGoogle = "qf.tr.enableGoogle"
        static let enableYoudao = "qf.tr.enableYoudao"
        static let enableMyMemory = "qf.tr.enableMyMemory"
        static let enableSystemDict = "qf.tr.enableSystemDict"
        static let defaultsVersion = "qf.defaultsVersion"
        static let appLanguage = "qf.ui.appLanguage"
        static let dockVisibilityMode = "qf.ui.dockVisibilityMode"
        static let sidebarCollapsed = "qf.ui.sidebarCollapsed"
        static let regionCaptureHotkeyPresetId = "qf.cap.regionHotkeyPresetId"
        static let fullCaptureHotkeyPresetId = "qf.cap.fullHotkeyPresetId"
        static let screenRecordHotkeyPresetId = "qf.rec.hotkeyPresetId"
        static let captureSaveDirectory = "qf.cap.saveDirectory"
        static let captureDefaultFormat = "qf.cap.defaultFormat"
        static let captureAutoCopyToClipboard = "qf.cap.autoCopyClipboard"
        static let captureAutoSaveToFolder = "qf.cap.autoSaveFolder"
        static let captureHideMainWindow = "qf.cap.hideMainWindow"
        static let captureCompressionEnabled = "qf.cap.compressionEnabled"
        static let captureCompressionQuality = "qf.cap.compressionQuality"
        static let captureCompressionScale = "qf.cap.compressionScale"
        static let captureWatermarkText = "qf.cap.watermarkText"
        static let recordingFPS = "qf.rec.fps"
        static let recordingCaptureSystemAudio = "qf.rec.captureSystemAudio"
        static let recordingCaptureMicrophone = "qf.rec.captureMicrophone"
        static let recordingExportPreset = "qf.rec.exportPreset"
        static let viewerBackgroundHex = "qf.viewer.bgHex"
        static let viewerUseCheckerboard = "qf.viewer.checkerboard"
        static let viewerSlideshowSeconds = "qf.viewer.slideshowSec"
        static let viewerThumbnailDisplayMode = "qf.viewer.thumbDisplayMode"
        static let viewerGalleryLayoutStyle = "qf.viewer.galleryLayoutStyle"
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
        "Library/pnpm",
        "Library/Python",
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

    @Published public private(set) var hotkeyPresetId: String {
        didSet {
            defaults.set(hotkeyPresetId, forKey: Keys.hotkeyPresetId)
        }
    }

    @Published public private(set) var translateHotkeyPresetId: String {
        didSet {
            defaults.set(translateHotkeyPresetId, forKey: Keys.translateHotkeyPresetId)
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
        didSet {
            // Never write API keys to plaintext UserDefaults; persist strictly in macOS Keychain!
            if !AIKeychainStore.saveKey(deepseekApiKey, for: "deepseek") {
                keychainSaveError = "无法将 DeepSeek API Key 写入系统钥匙串，请检查钥匙串权限"
            } else {
                defaults.removeObject(forKey: Keys.deepseekApiKey)
            }
        }
    }

    @Published public var keychainSaveError: String?

    @Published public var deepseekBaseURL: String {
        didSet { defaults.set(deepseekBaseURL, forKey: Keys.deepseekBaseURL) }
    }

    @Published public var deepseekModel: String {
        didSet { defaults.set(deepseekModel, forKey: Keys.deepseekModel) }
    }

    @Published public var aiProviders: [AIProviderProfile] {
        didSet {
            // Store API keys exclusively in macOS Keychain; strip keys ONLY when Keychain persistence succeeds
            // so a transient Keychain failure never drops a user's key silently!
            var sanitized: [AIProviderProfile] = []
            sanitized.reserveCapacity(aiProviders.count)
            var failedNames: [String] = []
            for p in aiProviders {
                var copy = p
                if AIKeychainStore.saveKey(p.apiKey, for: p.id) {
                    copy.apiKey = ""
                } else {
                    failedNames.append(p.name)
                }
                sanitized.append(copy)
            }
            keychainSaveError = failedNames.isEmpty ? nil : "以下厂商的 API Key 写入系统钥匙串失败：\(failedNames.joined(separator: "、"))"
            if let data = try? JSONEncoder().encode(sanitized) {
                defaults.set(data, forKey: Keys.aiProvidersJSON)
            }
        }
    }

    static let spaceTapInterval: TimeInterval = 0.45
    static let minimumSpaceTaps = 4
    /// 达到次数后等待连按结束的时间。比两次按键的最大间隔短，之后再补按的空格会并入同一轮重新触发。
    static let spaceSettleDelay: TimeInterval = 0.2
    @Published var repeatedSpaceTranslation: Bool {
        didSet {
            defaults.set(repeatedSpaceTranslation, forKey: Keys.repeatedSpaceTranslation)
            onRepeatedSpaceChanged?(repeatedSpaceTranslation)
        }
    }
    var onRepeatedSpaceChanged: ((Bool) -> Void)?

    @Published var webSelection: Bool {
        didSet {
            defaults.set(webSelection, forKey: Keys.webSelection)
            onWebSelectionChanged?(webSelection)
        }
    }
    var onWebSelectionChanged: ((Bool) -> Void)?

    @Published private(set) var inputHotkeyID: String {
        didSet { defaults.set(inputHotkeyID, forKey: Keys.inputHotkey) }
    }

    var currentInputHotkey: HotkeyPreset {
        HotkeyPreset.custom(id: inputHotkeyID)
            ?? HotkeyAction.inputTranslation.presets.first { $0.id == inputHotkeyID }
            ?? .optionReturn
    }

    @Published public var aiFallbackOnly: Bool {
        didSet { defaults.set(aiFallbackOnly, forKey: Keys.aiFallbackOnly) }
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

    // MARK: - Sidebar, Capture & Screen Recording Settings

    @Published public var appLanguage: AppLanguage {
        didSet { defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage) }
    }

    @Published public var sidebarCollapsed: Bool {
        didSet { defaults.set(sidebarCollapsed, forKey: Keys.sidebarCollapsed) }
    }

    @Published public private(set) var regionCaptureHotkeyPresetId: String {
        didSet {
            defaults.set(regionCaptureHotkeyPresetId, forKey: Keys.regionCaptureHotkeyPresetId)
        }
    }

    @Published public private(set) var fullCaptureHotkeyPresetId: String {
        didSet {
            defaults.set(fullCaptureHotkeyPresetId, forKey: Keys.fullCaptureHotkeyPresetId)
        }
    }

    @Published public private(set) var screenRecordHotkeyPresetId: String {
        didSet {
            defaults.set(screenRecordHotkeyPresetId, forKey: Keys.screenRecordHotkeyPresetId)
        }
    }

    @Published public var captureSaveDirectory: String {
        didSet { defaults.set(captureSaveDirectory, forKey: Keys.captureSaveDirectory) }
    }

    /// Raw value of ImageExportFormat: "png", "jpg", "webp", "heic"
    @Published public var captureDefaultFormat: String {
        didSet { defaults.set(captureDefaultFormat, forKey: Keys.captureDefaultFormat) }
    }

    @Published public var captureAutoCopyToClipboard: Bool {
        didSet { defaults.set(captureAutoCopyToClipboard, forKey: Keys.captureAutoCopyToClipboard) }
    }

    @Published public var captureAutoSaveToFolder: Bool {
        didSet { defaults.set(captureAutoSaveToFolder, forKey: Keys.captureAutoSaveToFolder) }
    }

    @Published public var captureHideMainWindow: Bool {
        didSet { defaults.set(captureHideMainWindow, forKey: Keys.captureHideMainWindow) }
    }

    @Published public var captureCompressionEnabled: Bool {
        didSet { defaults.set(captureCompressionEnabled, forKey: Keys.captureCompressionEnabled) }
    }

    @Published public var captureCompressionQuality: Double {
        didSet { defaults.set(captureCompressionQuality, forKey: Keys.captureCompressionQuality) }
    }

    @Published public var captureCompressionScale: Double {
        didSet { defaults.set(captureCompressionScale, forKey: Keys.captureCompressionScale) }
    }

    @Published public var captureWatermarkText: String {
        didSet { defaults.set(captureWatermarkText, forKey: Keys.captureWatermarkText) }
    }

    @Published public var recordingFPS: Int {
        didSet { defaults.set(recordingFPS, forKey: Keys.recordingFPS) }
    }

    @Published public var recordingCaptureSystemAudio: Bool {
        didSet { defaults.set(recordingCaptureSystemAudio, forKey: Keys.recordingCaptureSystemAudio) }
    }

    @Published public var recordingCaptureMicrophone: Bool {
        didSet { defaults.set(recordingCaptureMicrophone, forKey: Keys.recordingCaptureMicrophone) }
    }

    /// Raw value of VideoExportPreset: "original", "balanced", "compact", "ultraCompact"
    @Published public var recordingExportPreset: String {
        didSet { defaults.set(recordingExportPreset, forKey: Keys.recordingExportPreset) }
    }

    // MARK: - Image Viewer Settings

    /// Hex string e.g. "#000000" (default pure black)
    @Published public var viewerBackgroundHex: String {
        didSet { defaults.set(viewerBackgroundHex, forKey: Keys.viewerBackgroundHex) }
    }

    @Published public var viewerUseCheckerboard: Bool {
        didSet { defaults.set(viewerUseCheckerboard, forKey: Keys.viewerUseCheckerboard) }
    }

    @Published public var viewerSlideshowSeconds: Double {
        didSet { defaults.set(viewerSlideshowSeconds, forKey: Keys.viewerSlideshowSeconds) }
    }

    /// Plain UserDefaults-backed setting (intentionally NOT @Published so switching gallery sizes never triggers MainWorkspaceView redraws).
    public var viewerThumbnailDisplayMode: String {
        didSet { defaults.set(viewerThumbnailDisplayMode, forKey: Keys.viewerThumbnailDisplayMode) }
    }

    /// Raw value of ImageGalleryLayoutStyle: "square" or "waterfall" (intentionally NOT @Published).
    public var viewerGalleryLayoutStyle: String {
        didSet { defaults.set(viewerGalleryLayoutStyle, forKey: Keys.viewerGalleryLayoutStyle) }
    }

    @Published public var dockVisibilityMode: DockVisibilityMode {
        didSet {
            defaults.set(dockVisibilityMode.rawValue, forKey: Keys.dockVisibilityMode)
            onDockVisibilityModeChanged?(dockVisibilityMode)
        }
    }

    @Published public var hotkeyRegistrationOK: Bool = true

    @Published var unavailableHotkeys: Set<HotkeyAction> = []
    var registerHotkey: ((HotkeyAction, HotkeyPreset) -> Bool)?
    var onHotkeyChanged: (() -> Void)?
    var onShortcutRecordingChanged: (((HotkeyPreset) -> Void)?) -> Void = { _ in }

    func applyHotkey(_ preset: HotkeyPreset, to action: HotkeyAction) -> String? {
        if let conflict = HotkeyAction.allCases.first(where: {
            $0 != action && $0.current(in: self).matches(preset)
        }) {
            return "该组合已用于「\(conflict.title)」或其备用快捷键，请换一个。"
        }
        guard registerHotkey?(action, preset) == true else {
            return "无法注册「\(preset.label)」，可能已被系统或其他应用占用。原设置已保留。"
        }
        unavailableHotkeys.remove(action)
        switch action {
        case .search: hotkeyPresetId = preset.id
        case .translate: translateHotkeyPresetId = preset.id
        case .region: regionCaptureHotkeyPresetId = preset.id
        case .full: fullCaptureHotkeyPresetId = preset.id
        case .record: screenRecordHotkeyPresetId = preset.id
        case .inputTranslation: inputHotkeyID = preset.id
        }
        onHotkeyChanged?()
        return nil
    }

    public var onAutoReindexIntervalChanged: ((Int) -> Void)?
    public var onDockVisibilityModeChanged: ((DockVisibilityMode) -> Void)?

    public var currentHotkey: HotkeyPreset {
        HotkeyPreset.custom(id: hotkeyPresetId) ?? HotkeyPreset.allPresets.first { $0.id == hotkeyPresetId } ?? .doubleLeftCommand
    }

    public var currentTranslateHotkey: HotkeyPreset {
        HotkeyPreset.custom(id: translateHotkeyPresetId) ?? HotkeyPreset.allTranslatePresets.first { $0.id == translateHotkeyPresetId } ?? .optionT
    }

    public var currentRegionCaptureHotkey: HotkeyPreset {
        HotkeyPreset.custom(id: regionCaptureHotkeyPresetId) ?? HotkeyPreset.allRegionCapturePresets.first { $0.id == regionCaptureHotkeyPresetId } ?? .optionA
    }

    public var currentFullCaptureHotkey: HotkeyPreset {
        HotkeyPreset.custom(id: fullCaptureHotkeyPresetId) ?? HotkeyPreset.allFullCapturePresets.first { $0.id == fullCaptureHotkeyPresetId } ?? .optionShiftA
    }

    public var currentScreenRecordHotkey: HotkeyPreset {
        HotkeyPreset.custom(id: screenRecordHotkeyPresetId) ?? HotkeyPreset.allScreenRecordPresets.first { $0.id == screenRecordHotkeyPresetId } ?? .optionR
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
        if savedVersion < 4 {
            // Only apply the new non-hiding default when the user has not explicitly configured it
            if defaults.object(forKey: Keys.captureHideMainWindow) == nil {
                defaults.set(false, forKey: Keys.captureHideMainWindow)
            }
            defaults.set(4, forKey: Keys.defaultsVersion)
        }
        if savedVersion < 5 {
            var subs = defaults.stringArray(forKey: Keys.excludedSubpaths) ?? Self.defaultExcludedSubpaths
            for extra in ["Library/pnpm", "Library/Python"] where !subs.contains(extra) {
                subs.append(extra)
            }
            defaults.set(subs, forKey: Keys.excludedSubpaths)
            defaults.set(5, forKey: Keys.defaultsVersion)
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
            self.autoReindexMinutes = IndexConfig.defaultReindexMinutes
        }

        let initEnableDeepSeek = defaults.object(forKey: Keys.enableDeepSeek) as? Bool ?? true
        let initLegacyDeepSeekKey = defaults.string(forKey: Keys.deepseekApiKey) ?? ""
        let hasExplicitLegacyBaseURL = defaults.object(forKey: Keys.deepseekBaseURL) != nil
        let initDeepSeekBaseURL = defaults.string(forKey: Keys.deepseekBaseURL) ?? "https://api.deepseek.com"
        let initDeepSeekModel = defaults.string(forKey: Keys.deepseekModel) ?? AIProviderPreset.deepSeekDefaultModel
        let migrationResult = Self.loadOrMigrateAIProviders(
            defaults: defaults,
            legacyEnableDeepSeek: initEnableDeepSeek,
            legacyKey: initLegacyDeepSeekKey,
            hasExplicitLegacyBaseURL: hasExplicitLegacyBaseURL,
            legacyBaseURL: initDeepSeekBaseURL,
            legacyModel: initDeepSeekModel
        )
        self.enableDeepSeek = initEnableDeepSeek
        self.deepseekApiKey = migrationResult.providers.first(where: { $0.id == "deepseek" })?.apiKey ?? initLegacyDeepSeekKey
        self.keychainSaveError = migrationResult.error
        self.deepseekBaseURL = initDeepSeekBaseURL
        self.deepseekModel = initDeepSeekModel
        self.aiProviders = migrationResult.providers
        self.repeatedSpaceTranslation = defaults.bool(forKey: Keys.repeatedSpaceTranslation)
        self.webSelection = defaults.bool(forKey: Keys.webSelection)
        self.inputHotkeyID = defaults.string(forKey: Keys.inputHotkey) ?? HotkeyPreset.optionReturn.id
        self.aiFallbackOnly = defaults.bool(forKey: Keys.aiFallbackOnly)
        self.enableGoogle = defaults.object(forKey: Keys.enableGoogle) as? Bool ?? true
        self.enableYoudao = defaults.object(forKey: Keys.enableYoudao) as? Bool ?? true
        self.enableMyMemory = defaults.object(forKey: Keys.enableMyMemory) as? Bool ?? true
        self.enableSystemDict = defaults.object(forKey: Keys.enableSystemDict) as? Bool ?? true

        let defaultCaptureDir = (home as NSString).appendingPathComponent("Pictures/QuickFind")
        self.appLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.appLanguage) ?? "") ?? .system
        self.dockVisibilityMode = DockVisibilityMode(rawValue: defaults.string(forKey: Keys.dockVisibilityMode) ?? "") ?? .whenWindowOpen
        self.sidebarCollapsed = defaults.object(forKey: Keys.sidebarCollapsed) as? Bool ?? false
        self.regionCaptureHotkeyPresetId = defaults.string(forKey: Keys.regionCaptureHotkeyPresetId) ?? HotkeyPreset.optionA.id
        self.fullCaptureHotkeyPresetId = defaults.string(forKey: Keys.fullCaptureHotkeyPresetId) ?? HotkeyPreset.optionShiftA.id
        self.screenRecordHotkeyPresetId = defaults.string(forKey: Keys.screenRecordHotkeyPresetId) ?? HotkeyPreset.optionR.id
        self.captureSaveDirectory = defaults.string(forKey: Keys.captureSaveDirectory) ?? defaultCaptureDir
        self.captureDefaultFormat = defaults.string(forKey: Keys.captureDefaultFormat) ?? "png"
        self.captureAutoCopyToClipboard = defaults.object(forKey: Keys.captureAutoCopyToClipboard) as? Bool ?? true
        self.captureAutoSaveToFolder = defaults.object(forKey: Keys.captureAutoSaveToFolder) as? Bool ?? false
        self.captureHideMainWindow = defaults.object(forKey: Keys.captureHideMainWindow) as? Bool ?? false
        self.captureCompressionEnabled = defaults.object(forKey: Keys.captureCompressionEnabled) as? Bool ?? false
        let savedQuality = defaults.double(forKey: Keys.captureCompressionQuality)
        self.captureCompressionQuality = savedQuality > 0.05 ? savedQuality : 0.82
        let savedScale = defaults.double(forKey: Keys.captureCompressionScale)
        self.captureCompressionScale = savedScale > 0.1 ? savedScale : 1.0
        self.captureWatermarkText = defaults.string(forKey: Keys.captureWatermarkText) ?? "QuickFind"
        let savedFPS = defaults.integer(forKey: Keys.recordingFPS)
        self.recordingFPS = savedFPS > 0 ? savedFPS : 30
        self.recordingCaptureSystemAudio = defaults.object(forKey: Keys.recordingCaptureSystemAudio) as? Bool ?? true
        self.recordingCaptureMicrophone = defaults.object(forKey: Keys.recordingCaptureMicrophone) as? Bool ?? false
        self.recordingExportPreset = defaults.string(forKey: Keys.recordingExportPreset) ?? "balanced"
        self.viewerBackgroundHex = defaults.string(forKey: Keys.viewerBackgroundHex) ?? "#000000"
        self.viewerUseCheckerboard = defaults.object(forKey: Keys.viewerUseCheckerboard) as? Bool ?? false
        let savedSlide = defaults.double(forKey: Keys.viewerSlideshowSeconds)
        self.viewerSlideshowSeconds = savedSlide >= 1.0 ? savedSlide : 3.0
        self.viewerThumbnailDisplayMode = defaults.string(forKey: Keys.viewerThumbnailDisplayMode) ?? ImageThumbnailDisplayMode.medium.rawValue
        self.viewerGalleryLayoutStyle = defaults.string(forKey: Keys.viewerGalleryLayoutStyle) ?? ImageGalleryLayoutStyle.square.rawValue
    }

    public func ensureCaptureSaveDirectoryExists() -> URL {
        let expanded = (captureSaveDirectory as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func loadOrMigrateAIProviders(
        defaults: UserDefaults,
        legacyEnableDeepSeek: Bool,
        legacyKey: String,
        hasExplicitLegacyBaseURL: Bool,
        legacyBaseURL: String,
        legacyModel: String
    ) -> (providers: [AIProviderProfile], error: String?) {
        let defaultsList = AIProviderProfile.defaultProfiles()
        var merged: [AIProviderProfile] = []
        var jsonToResave: [AIProviderProfile] = []
        var anyJsonChanged = false
        var failedNames: [String] = []

        if let raw = defaults.data(forKey: Keys.aiProvidersJSON),
           let saved = try? JSONDecoder().decode([AIProviderProfile].self, from: raw),
           !saved.isEmpty {
            let savedById = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0) })
            for preset in defaultsList {
                var item = savedById[preset.id] ?? preset
                if item.usesRetiredDeepSeekModel {
                    item.model = AIProviderPreset.deepSeekDefaultModel
                    anyJsonChanged = true
                }
                var persistCopy = item
                let plain = item.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if !plain.isEmpty {
                    // Scrub THIS provider's plaintext key ONLY if Keychain save succeeded for THIS provider!
                    if AIKeychainStore.saveKey(plain, for: item.id) {
                        persistCopy.apiKey = ""
                        anyJsonChanged = true
                    } else {
                        failedNames.append(item.name)
                    }
                } else if let kcKey = AIKeychainStore.loadKey(for: item.id) {
                    item.apiKey = kcKey
                    persistCopy.apiKey = ""
                }
                merged.append(item)
                jsonToResave.append(persistCopy)
            }
        } else {
            for profile in defaultsList {
                var item = profile
                var persistCopy = profile
                if item.id == "deepseek" {
                    item.enabled = legacyEnableDeepSeek
                    persistCopy.enabled = legacyEnableDeepSeek
                    // Preserve explicit empty legacy Base URL so request-time empty-URL validation still catches it!
                    if hasExplicitLegacyBaseURL {
                        item.baseURL = legacyBaseURL
                        persistCopy.baseURL = legacyBaseURL
                    }
                    if !legacyModel.isEmpty {
                        item.model = legacyModel
                        persistCopy.model = legacyModel
                    }
                    let trimmedLegacy = legacyKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedLegacy.isEmpty {
                        item.apiKey = trimmedLegacy
                        if AIKeychainStore.saveKey(trimmedLegacy, for: "deepseek") {
                            defaults.removeObject(forKey: Keys.deepseekApiKey)
                            persistCopy.apiKey = ""
                            anyJsonChanged = true
                        } else {
                            persistCopy.apiKey = trimmedLegacy
                            failedNames.append(item.name)
                        }
                    }
                }
                if item.apiKey.isEmpty, let kcKey = AIKeychainStore.loadKey(for: item.id) {
                    item.apiKey = kcKey
                }
                merged.append(item)
                jsonToResave.append(persistCopy)
            }
        }

        if anyJsonChanged, let data = try? JSONEncoder().encode(jsonToResave) {
            defaults.set(data, forKey: Keys.aiProvidersJSON)
        }
        let errMsg = failedNames.isEmpty ? nil : "启动迁移以下厂商 API Key 到系统钥匙串失败：\(failedNames.joined(separator: "、"))"
        return (merged, errMsg)
    }

    public func snapshotTranslationConfig() -> TranslationConfig {
        TranslationConfig(
            enableDeepSeek: enableDeepSeek,
            deepseekApiKey: deepseekApiKey,
            deepseekBaseURL: deepseekBaseURL,
            deepseekModel: deepseekModel,
            aiProviders: aiProviders,
            aiFallbackOnly: aiFallbackOnly,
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
    public static let defaultReindexMinutes = 360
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
