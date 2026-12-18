import CoreGraphics
import Foundation

public enum AppBrandInfo {
    public static let name = "QuickFind"
    public static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.2.18"
    }
    public static var build: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "22"
    }
    public static var versionDisplay: String {
        "v\(version)"
    }
}

public enum WorkspaceTab: String, CaseIterable, Identifiable, Sendable {
    case search
    case translate
    case viewer
    case capture
    case recorder
    case cleaner
    case settings

    public var id: String { rawValue }

    @MainActor
    public var title: String {
        switch self {
        case .search: return L10n.t("文件搜索")
        case .translate: return L10n.t("即时翻译")
        case .viewer: return L10n.t("看图预览")
        case .capture: return L10n.t("截图与标注")
        case .recorder: return L10n.t("桌面录屏")
        case .cleaner: return L10n.t("磁盘清理")
        case .settings: return L10n.t("偏好设置")
        }
    }

    public var shortTitle: String {
        switch self {
        case .search: return "搜索"
        case .translate: return "翻译"
        case .viewer: return "看图"
        case .capture: return "截图"
        case .recorder: return "录屏"
        case .cleaner: return "清理"
        case .settings: return "设置"
        }
    }

    public var symbolName: String {
        switch self {
        case .search: return "magnifyingglass"
        case .translate: return "character.book.closed"
        case .viewer: return "photo.on.rectangle.angled"
        case .capture: return "camera.viewfinder"
        case .recorder: return "record.circle"
        case .cleaner: return "sparkles"
        case .settings: return "gearshape"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .search: return "⌃1"
        case .translate: return "⌃2"
        case .viewer: return "⌃3"
        case .capture: return "⌃4"
        case .recorder: return "⌃5"
        case .cleaner: return "⌃6"
        case .settings: return "⌘,"
        }
    }

    public static var primaryTabs: [WorkspaceTab] {
        [.search, .translate, .viewer, .capture, .recorder, .cleaner]
    }

    public var preferredWindowSize: CGSize {
        switch self {
        case .search, .translate:
            return CGSize(width: 960, height: 600)
        case .viewer, .capture, .recorder, .cleaner:
            return CGSize(width: 1160, height: 740)
        case .settings:
            return CGSize(width: 980, height: 660)
        }
    }

    /// Quick spotlight tabs auto-dismiss when clicking away; studio/viewer tabs stay pinned so edits/viewing aren't lost.
    public var autoDismissesOnResignKey: Bool {
        switch self {
        case .search, .translate:
            return true
        case .viewer, .capture, .recorder, .cleaner, .settings:
            return false
        }
    }
}
