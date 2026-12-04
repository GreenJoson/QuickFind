import CoreGraphics
import Foundation

public enum WorkspaceTab: String, CaseIterable, Identifiable, Sendable {
    case search
    case translate
    case capture
    case recorder
    case cleaner
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .search: return "文件搜索"
        case .translate: return "即时翻译"
        case .capture: return "截图与标注"
        case .recorder: return "桌面录屏"
        case .cleaner: return "磁盘清理"
        case .settings: return "偏好设置"
        }
    }

    public var shortTitle: String {
        switch self {
        case .search: return "搜索"
        case .translate: return "翻译"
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
        case .capture: return "⌃3"
        case .recorder: return "⌃4"
        case .cleaner: return "⌃5"
        case .settings: return "⌘,"
        }
    }

    public static var primaryTabs: [WorkspaceTab] {
        [.search, .translate, .capture, .recorder, .cleaner]
    }

    public var preferredWindowSize: CGSize {
        switch self {
        case .search, .translate:
            return CGSize(width: 920, height: 580)
        case .capture, .recorder, .cleaner:
            return CGSize(width: 1120, height: 720)
        case .settings:
            return CGSize(width: 960, height: 640)
        }
    }

    /// Quick spotlight tabs auto-dismiss when clicking away; studio/editor tabs stay pinned so edits aren't lost.
    public var autoDismissesOnResignKey: Bool {
        switch self {
        case .search, .translate:
            return true
        case .capture, .recorder, .cleaner, .settings:
            return false
        }
    }
}
