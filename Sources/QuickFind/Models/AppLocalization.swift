import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"
    case zhHant = "zh-Hant"
    case ja = "ja"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "跟随系统 / Follow System"
        case .zhHans: return "简体中文"
        case .en: return "English"
        case .zhHant: return "繁體中文"
        case .ja: return "日本語"
        }
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        guard self == .system else { return self }
        let first = (preferredLanguages.first ?? "zh-Hans").lowercased()
        if first.hasPrefix("zh-hant") || first.hasPrefix("zh-tw") || first.hasPrefix("zh-hk") || first.hasPrefix("zh-mo") {
            return .zhHant
        }
        if first.hasPrefix("zh") {
            return .zhHans
        }
        if first.hasPrefix("ja") {
            return .ja
        }
        return .en
    }
}

/// Lightweight live-switching localization catalog (Simplified Chinese / English / Traditional Chinese / Japanese).
/// Works seamlessly across SwiftPM test bundles and packaged `.app` bundles with zero restart required.
public enum L10n {
    @MainActor
    public static var currentLanguage: AppLanguage {
        AppSettings.shared.appLanguage.resolved()
    }

    @MainActor
    public static func t(_ zhHans: String) -> String {
        translate(zhHans, to: currentLanguage)
    }

    public static func translate(_ zhHans: String, to language: AppLanguage) -> String {
        let resolved = language.resolved()
        guard resolved != .zhHans else { return zhHans }
        guard let entry = table[zhHans] else { return zhHans }
        switch resolved {
        case .en: return entry.en
        case .zhHant: return entry.zhHant ?? zhHans
        case .ja: return entry.ja ?? entry.en
        case .zhHans, .system: return zhHans
        }
    }

    private struct Entry {
        let en: String
        let zhHant: String?
        let ja: String?
    }

    private static let table: [String: Entry] = [
        // Primary Workspace Tabs & Sidebar
        "文件搜索": Entry(en: "File Search", zhHant: "檔案搜尋", ja: "ファイル検索"),
        "即时翻译": Entry(en: "Translate", zhHant: "即時翻譯", ja: "即時翻訳"),
        "看图预览": Entry(en: "Image Viewer", zhHant: "看圖預覽", ja: "画像ビューア"),
        "截图与标注": Entry(en: "Capture & Annotate", zhHant: "截圖與標註", ja: "スクショ・注釈"),
        "桌面录屏": Entry(en: "Screen Recorder", zhHant: "桌面錄影", ja: "画面録画"),
        "停止录屏": Entry(en: "Stop Recording", zhHant: "停止錄影", ja: "録画停止"),
        "磁盘清理": Entry(en: "Disk Cleaner", zhHant: "磁碟清理", ja: "ディスク掃除"),
        "偏好设置": Entry(en: "Preferences", zhHant: "偏好設定", ja: "環境設定"),
        "快捷操作": Entry(en: "QUICK ACTIONS", zhHant: "快捷操作", ja: "クイック操作"),
        "局部截图": Entry(en: "Region Capture", zhHant: "局部截圖", ja: "範囲スクショ"),
        "全屏截图": Entry(en: "Fullscreen Capture", zhHant: "全螢幕截圖", ja: "全画面スクショ"),
        "本地极速搜索": Entry(en: "Instant Local Search", zhHant: "本機極速搜尋", ja: "高速ローカル検索"),
        "应用": Entry(en: "App", zhHant: "應用", ja: "アプリ"),
        "应用程序": Entry(en: "Application", zhHant: "應用程式", ja: "アプリ"),
        "文件夹": Entry(en: "Folder", zhHant: "資料夾", ja: "フォルダ"),
        "全部": Entry(en: "All", zhHant: "全部", ja: "すべて"),
        "文件": Entry(en: "Files", zhHant: "檔案", ja: "ファイル"),

        // Settings Tabs & Core Labels
        "常规": Entry(en: "General", zhHant: "一般", ja: "一般"),
        "索引目录": Entry(en: "Folders", zhHant: "索引目錄", ja: "インデックス"),
        "过滤排除": Entry(en: "Exclusions", zhHant: "過濾排除", ja: "除外設定"),
        "翻译": Entry(en: "Translation", zhHant: "翻譯", ja: "翻訳"),
        "截图与录屏": Entry(en: "Capture & Record", zhHant: "截圖與錄影", ja: "スクショ・録画"),
        "关于 QuickFind": Entry(en: "About QuickFind", zhHant: "關於 QuickFind", ja: "QuickFind について"),
        "界面语言": Entry(en: "Interface Language", zhHant: "介面語言", ja: "表示言語"),
        "全局快捷键": Entry(en: "Global Shortcuts", zhHant: "全域快捷鍵", ja: "グローバルショートカット"),
        "系统与性能": Entry(en: "System & Performance", zhHant: "系統與效能", ja: "システムと性能"),
        "当前索引状态": Entry(en: "Index Status", zhHant: "目前索引狀態", ja: "インデックス状態"),
        "开机自动启动": Entry(en: "Launch at Login", zhHant: "開機自動啟動", ja: "ログイン時に起動"),
        "立即重建索引": Entry(en: "Rebuild Index", zhHant: "立即重建索引", ja: "今すぐ再構築"),
        "扫描中…": Entry(en: "Scanning…", zhHant: "掃描中…", ja: "スキャン中…"),
        "多厂商 AI 翻译（支持国内外开源/低价模型与 OpenAI 兼容接口）": Entry(
            en: "Multi-Provider AI Translation (OpenAI-Compatible Models)",
            zhHant: "多廠商 AI 翻譯（支援國內外開源/低價模型與 OpenAI 相容介面）",
            ja: "マルチプロバイダ AI 翻訳（OpenAI 互換モデル対応）"
        ),
        "免费免 Key 翻译引擎（并发对照）": Entry(
            en: "Free No-Key Engines (Parallel Comparison)",
            zhHant: "免費免 Key 翻譯引擎（並發對照）",
            ja: "無料・APIキー不要の翻訳エンジン（並列比較）"
        ),

        // Image Viewer & Batch Toolbox
        "打开图片": Entry(en: "Open Image", zhHant: "開啟圖片", ja: "画像を開く"),
        "轮播": Entry(en: "Slideshow", zhHant: "輪播", ja: "スライドショー"),
        "轮播中": Entry(en: "Playing", zhHant: "輪播中", ja: "再生中"),
        "调色": Entry(en: "Color", zhHant: "調色", ja: "色調補正"),
        "缩放/压缩/转格式": Entry(en: "Resize / Compress", zhHant: "縮放/壓縮/轉格式", ja: "リサイズ/圧縮"),
        "裁剪": Entry(en: "Crop", zhHant: "裁剪", ja: "トリミング"),
        "标注": Entry(en: "Annotate", zhHant: "標註", ja: "注釈"),
        "批量处理": Entry(en: "Batch", zhHant: "批次處理", ja: "一括処理"),
        "背景": Entry(en: "BG", zhHant: "背景", ja: "背景"),
        "关联格式": Entry(en: "File Types", zhHant: "關聯格式", ja: "関連付け"),
        "图片批量工具箱": Entry(en: "Batch Image Toolbox", zhHant: "圖片批次工具箱", ja: "画像一括処理ツール"),
        "批量重命名": Entry(en: "Batch Rename", zhHant: "批次重新命名", ja: "一括リネーム"),
        "批量改尺寸 / 智能压缩": Entry(en: "Batch Resize & Smart Compress", zhHant: "批次改尺寸 / 智慧壓縮", ja: "一括リサイズ / 最適圧縮"),

        // Cleaner & Menu Bar
        "一键缓存清理": Entry(en: "Junk Cleaner", zhHant: "一鍵快取清理", ja: "キャッシュ削除"),
        "软件连根卸载": Entry(en: "App Uninstaller", zhHant: "軟體連根卸載", ja: "アプリ完全削除"),
        "大文件雷达": Entry(en: "Large Files", zhHant: "大檔案雷達", ja: "大容量ファイル"),
        "重新扫描": Entry(en: "Rescan", zhHant: "重新掃描", ja: "再スキャン"),
        "显示主界面": Entry(en: "Show QuickFind", zhHant: "顯示主介面", ja: "メイン画面を表示"),
        "退出 QuickFind": Entry(en: "Quit QuickFind", zhHant: "結束 QuickFind", ja: "QuickFind を終了")
    ]
}
