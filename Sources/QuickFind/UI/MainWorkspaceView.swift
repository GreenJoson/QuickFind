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
    @ObservedObject var captureViewModel: CaptureViewModel
    @ObservedObject var recorderViewModel: RecorderViewModel
    @ObservedObject var cleanerViewModel: CleanerViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().opacity(0.65)
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffectBackground(material: .popover, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    // MARK: - Collapsible Left Sidebar

    private var sidebar: some View {
        let collapsed = workspace.isSidebarCollapsed
        return VStack(spacing: 0) {
            // Top Brand & Window Controls (draggable region for moving window even on Studio tabs)
            ZStack {
                WindowDragHandle()
                if collapsed {
                    VStack(spacing: 6) {
                        Button {
                            workspace.onRequestHideWindow?()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 22)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("关闭窗口并最小化到顶部状态栏 (⌘W)")

                        Button {
                            workspace.toggleSidebar()
                        } label: {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 24)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("展开侧边栏 (⌘\\)")
                    }
                    .padding(.vertical, 8)
                } else {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.18))
                                    .frame(width: 24, height: 24)
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text("QuickFind")
                                .font(.system(size: 13.5, weight: .bold))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)

                        Button {
                            workspace.toggleSidebar()
                        } label: {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("折叠侧边栏 (⌘\\)")

                        Button {
                            workspace.onRequestHideWindow?()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("关闭窗口并最小化到顶部状态栏 (⌘W)")
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }
            }
            .frame(height: collapsed ? 68 : 48)

            Divider().opacity(0.45)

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
                }
                .padding(.horizontal, 10)
            }

            Spacer()

            // Live Status Pill
            if recorderViewModel.isRecording {
                Button {
                    workspace.activeTab = .recorder
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 8, height: 8)
                        if !collapsed {
                            Text("录制中 \(recorderViewModel.formattedElapsed)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.red)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .background(Color.red.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, collapsed ? 8 : 10)
                .padding(.bottom, 6)
            } else if !collapsed {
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
        .frame(width: collapsed ? 58 : 172)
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

/// Native AppKit drag region so users can smoothly drag the window by its sidebar header
/// even on Studio tabs where `isMovableByWindowBackground` is disabled to protect canvas drawing.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowDragNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
