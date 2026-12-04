import AppKit
import SwiftUI

@MainActor
public final class WorkspaceState: ObservableObject {
    @Published public var activeTab: WorkspaceTab = .search {
        didSet {
            if activeTab != oldValue {
                onTabChanged?(activeTab)
            }
        }
    }

    @Published public var isSidebarCollapsed: Bool {
        didSet {
            AppSettings.shared.sidebarCollapsed = isSidebarCollapsed
        }
    }

    @Published public var focusToken: Int = 0
    public var onTabChanged: ((WorkspaceTab) -> Void)?
    public var onRequestHideWindow: (() -> Void)?
    public var onRequestMinimizeWindow: (() -> Void)?
    public var onRequestZoomWindow: (() -> Void)?

    public init() {
        self.isSidebarCollapsed = AppSettings.shared.sidebarCollapsed
    }

    public func bumpFocus() {
        focusToken &+= 1
    }

    public func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.16)) {
            isSidebarCollapsed.toggle()
        }
    }
}

struct MainWorkspaceView: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var searchViewModel: SearchViewModel
    @ObservedObject var imageViewerViewModel: ImageViewerViewModel
    @ObservedObject var captureViewModel: CaptureViewModel
    @ObservedObject var recorderViewModel: RecorderViewModel
    @ObservedObject var cleanerViewModel: CleanerViewModel
    @ObservedObject var settings: AppSettings

    @State private var hoverTrafficLights: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            unifiedTitlebar
            Divider().opacity(0.65)
            HStack(spacing: 0) {
                sidebar
                Divider().opacity(0.65)
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffectBackground(material: .popover, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    // MARK: - Unified macOS Titlebar (Traffic Lights + Sidebar Toggle + Full Brand & Version)

    private var unifiedTitlebar: some View {
        ZStack {
            WindowDragHandle()

            HStack(spacing: 12) {
                // Classic macOS Red / Yellow / Green Traffic Lights
                HStack(spacing: 7) {
                    trafficLightDot(
                        color: Color(red: 1.0, green: 0.37, blue: 0.34),
                        symbol: "xmark",
                        tooltip: "关闭窗口并自动收起到顶部状态栏 (⌘W)"
                    ) {
                        workspace.onRequestHideWindow?()
                    }

                    trafficLightDot(
                        color: Color(red: 1.0, green: 0.74, blue: 0.18),
                        symbol: "minus",
                        tooltip: "缩小窗口 / 收起到顶部状态栏"
                    ) {
                        workspace.onRequestMinimizeWindow?()
                    }

                    trafficLightDot(
                        color: Color(red: 0.16, green: 0.79, blue: 0.26),
                        symbol: "plus",
                        tooltip: "放大铺满屏幕 / 还原默认尺寸"
                    ) {
                        workspace.onRequestZoomWindow?()
                    }
                }
                .onHover { hovering in
                    hoverTrafficLights = hovering
                }

                Button {
                    workspace.toggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 24)
                        .background(Color.primary.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(workspace.isSidebarCollapsed ? "展开侧边栏 (⌘\\)" : "折叠侧边栏 (⌘\\)")

                // Full Brand Identity + Version Badge (never truncated!)
                HStack(spacing: 7) {
                    QuickFindBrandEmblem(size: 20)
                    Text(AppBrandInfo.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.primary)
                        .fixedSize()
                    Text(AppBrandInfo.versionDisplay)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                        .fixedSize()
                }

                Divider()
                    .frame(height: 14)
                    .opacity(0.5)

                Text(activeSubtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                if recorderViewModel.isRecording {
                    Button {
                        workspace.activeTab = .recorder
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Color.red).frame(width: 7, height: 7)
                            Text("录制中 \(recorderViewModel.formattedElapsed)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.red)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.red.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 38)
        .background(Color.primary.opacity(0.025))
    }

    private func trafficLightDot(
        color: Color,
        symbol: String,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 12.5, height: 12.5)
                    .overlay(
                        Circle()
                            .stroke(Color.black.opacity(0.14), lineWidth: 0.6)
                    )
                if hoverTrafficLights {
                    Image(systemName: symbol)
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(Color.black.opacity(0.62))
                }
            }
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    private var activeSubtitle: String {
        switch workspace.activeTab {
        case .viewer:
            if let url = imageViewerViewModel.currentURL {
                return "\(workspace.activeTab.title) · \(url.lastPathComponent) (\(imageViewerViewModel.counterText))"
            }
            return workspace.activeTab.title
        default:
            return workspace.activeTab.title
        }
    }

    // MARK: - Collapsible Left Sidebar

    private var sidebar: some View {
        let collapsed = workspace.isSidebarCollapsed
        return VStack(spacing: 0) {
            // Primary Navigation Tabs
            VStack(spacing: 4) {
                ForEach(WorkspaceTab.primaryTabs) { tab in
                    sidebarRow(tab: tab, collapsed: collapsed)
                }
            }
            .padding(.horizontal, collapsed ? 8 : 10)
            .padding(.top, 10)

            // Quick Action Mini-Buttons when expanded
            if !collapsed {
                Divider()
                    .opacity(0.4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                VStack(spacing: 5) {
                    Text("快捷操作")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)

                    quickSidebarAction(
                        title: "局部截图",
                        shortcut: "⌥A",
                        icon: "crop",
                        tint: .blue
                    ) {
                        captureViewModel.startRegionCapture()
                    }

                    quickSidebarAction(
                        title: "全屏截图",
                        shortcut: "⌥⇧A",
                        icon: "macwindow",
                        tint: .purple
                    ) {
                        captureViewModel.startFullscreenCapture()
                    }

                    quickSidebarAction(
                        title: recorderViewModel.isRecording ? "停止录屏" : "桌面录屏",
                        shortcut: "⌥R",
                        icon: recorderViewModel.isRecording ? "stop.circle.fill" : "record.circle",
                        tint: .red
                    ) {
                        recorderViewModel.toggleRecording()
                    }

                    Toggle(isOn: $settings.captureHideMainWindow) {
                        Text("截图时隐藏自身")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.top, 2)
                    .help("关闭时（默认）可直接截取 QuickFind 自身窗口；开启时截图前会自动退到后台")
                }
                .padding(.horizontal, 10)
            }

            Spacer()

            // Live Index Status Pill
            if !collapsed {
                HStack(spacing: 5) {
                    Circle()
                        .fill(searchViewModel.isIndexing ? Color.orange : Color.green)
                        .frame(width: 6, height: 6)
                    Text(searchViewModel.isIndexing
                        ? "索引中 \(compactCount(searchViewModel.indexedCount))"
                        : "已索引 \(compactCount(searchViewModel.indexedCount))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }

            Divider().opacity(0.45)

            // Bottom Pinned Settings Row
            sidebarRow(tab: .settings, collapsed: collapsed)
                .padding(.horizontal, collapsed ? 8 : 10)
                .padding(.vertical, 8)
        }
        .frame(width: collapsed ? 58 : 186)
        .background(Color.primary.opacity(0.032))
    }

    private func sidebarRow(tab: WorkspaceTab, collapsed: Bool) -> some View {
        let isActive = workspace.activeTab == tab
        return Button {
            workspace.activeTab = tab
        } label: {
            HStack(spacing: 9) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tab.symbolName)
                        .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? Color.accentColor : (tab == .recorder && recorderViewModel.isRecording ? .red : .secondary))
                        .frame(width: 22, height: 22)

                    if tab == .recorder && recorderViewModel.isRecording {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 6, height: 6)
                            .offset(x: 2, y: -1)
                    }
                }

                if !collapsed {
                    Text(tab.title)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(tab.shortcutHint)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .padding(.horizontal, collapsed ? 6 : 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isActive ? Color.accentColor.opacity(0.28) : Color.clear, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tab.title) (\(tab.shortcutHint))")
    }

    private func quickSidebarAction(
        title: String,
        shortcut: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text(shortcut)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Content Area

    @ViewBuilder
    private var detailPane: some View {
        switch workspace.activeTab {
        case .search, .translate:
            SearchView(viewModel: searchViewModel, focusToken: $workspace.focusToken)
        case .viewer:
            ImageViewerView(viewModel: imageViewerViewModel)
        case .capture:
            CaptureStudioView(viewModel: captureViewModel)
        case .recorder:
            RecorderStudioView(viewModel: recorderViewModel)
        case .cleaner:
            CleanerWindowView(viewModel: cleanerViewModel)
        case .settings:
            SettingsView(settings: settings, viewModel: searchViewModel)
        }
    }

    private func compactCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.0fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }
}

/// Consistent warm cream-gold QuickFind brand emblem matching AppIcon.icns.
struct QuickFindBrandEmblem: View {
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.97, green: 0.94, blue: 0.85),
                            Color(red: 0.88, green: 0.81, blue: 0.63)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .stroke(Color(red: 0.65, green: 0.52, blue: 0.22).opacity(0.4), lineWidth: 0.8)
                )
            Image(systemName: "magnifyingglass")
                .font(.system(size: size * 0.54, weight: .bold))
                .foregroundStyle(Color(red: 0.24, green: 0.20, blue: 0.13))
        }
        .frame(width: size, height: size)
    }
}

/// Native AppKit drag region for the top titlebar so users can drag the window smoothly on any tab
/// while keeping canvas drawing & trim handles completely protected from window dragging.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowDragNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            (window as? FloatingSearchPanel)?.toggleZoomWorkspace()
            return
        }
        window?.performDrag(with: event)
    }
}
