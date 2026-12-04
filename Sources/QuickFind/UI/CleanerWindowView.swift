import AppKit
import SwiftUI

struct CleanerWindowView: View {
    @ObservedObject var viewModel: CleanerViewModel
    @State private var confirmCleanJunk = false
    @State private var confirmResetApp = false
    @State private var confirmUninstallApp = false
    @State private var confirmCleanOrphans = false
    @State private var confirmCleanLarge = false

    var body: some View {
        VStack(spacing: 0) {
            topDiskBanner
            if !viewModel.hasFullDiskAccess {
                fullDiskAccessBanner
            }
            if let err = viewModel.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.system(size: 12))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        viewModel.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Color.red.opacity(0.12))
            }
            Divider()
            tabSelectorBar
            Divider()
            mainContent
            Divider()
            bottomFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            viewModel.onAppear()
        }
        .onChange(of: viewModel.activeTab) { _, tab in
            switch tab {
            case .junkScan:
                if viewModel.junkItems.isEmpty { viewModel.scanJunk() }
            case .appUninstaller:
                viewModel.scanAppsIfNeeded()
            case .largeFiles:
                if viewModel.largeFiles.isEmpty { viewModel.scanLargeFiles() }
            }
        }
    }

    // MARK: - Top Disk Usage Banner

    private var fullDiskAccessBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 16))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("未开启「完全磁盘访问权限」· 当前已自动跳过沙盒容器与废纸篓以避免反复弹窗")
                    .font(.system(size: 12, weight: .semibold))
                Text("只需在系统设置中勾选一次 QuickFind，即可深度扫描微信/应用沙盒/孤儿残留，且永久不再弹出“允许访问”提示。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("一键去开启") {
                viewModel.openFullDiskAccessSettings()
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)

            Button("已开启，重新扫描") {
                viewModel.recheckFullDiskAccessAndRescan()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.11))
    }

    private var topDiskBanner: some View {
        HStack(spacing: 16) {
            Image(systemName: "internaldrive.fill")
                .font(.system(size: 28))
                .foregroundStyle(viewModel.diskSpace.usedFraction > 0.90 ? .red : Color.accentColor)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("本机磁盘空间")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Text("可用 \(CleanerByteFormatter.string(viewModel.diskSpace.availableBytes)) / 总计 \(CleanerByteFormatter.string(viewModel.diskSpace.totalBytes))")
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(viewModel.diskSpace.usedFraction > 0.90 ? .red : .secondary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.09))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(viewModel.diskSpace.usedFraction > 0.90 ? Color.red : Color.accentColor)
                            .frame(width: max(6, geo.size.width * viewModel.diskSpace.usedFraction))
                    }
                }
                .frame(height: 8)
            }

            Divider().frame(height: 34)

            Picker("清理方式", selection: $viewModel.permanentDelete) {
                Text("直接永久删除（立即腾空间）").tag(true)
                Text("移入废纸篓（可恢复）").tag(false)
            }
            .pickerStyle(.menu)
            .frame(width: 245)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.025))
    }

    // MARK: - Tab Bar

    private var tabSelectorBar: some View {
        HStack(spacing: 10) {
            ForEach(CleanerTab.allCases) { tab in
                Button {
                    viewModel.activeTab = tab
                } label: {
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .font(.system(size: 13, weight: viewModel.activeTab == tab ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(viewModel.activeTab == tab ? Color.accentColor.opacity(0.18) : Color.clear)
                        .foregroundStyle(viewModel.activeTab == tab ? Color.accentColor : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                switch viewModel.activeTab {
                case .junkScan: viewModel.scanJunk()
                case .appUninstaller: viewModel.scanAppsIfNeeded(force: true)
                case .largeFiles: viewModel.scanLargeFiles()
                }
            } label: {
                Label("重新扫描", systemImage: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .controlSize(.small)
            .disabled(viewModel.isScanningJunk || viewModel.isScanningApps || viewModel.isScanningLargeFiles || viewModel.isCleaning)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        switch viewModel.activeTab {
        case .junkScan:
            junkScanView
        case .appUninstaller:
            appUninstallerView
        case .largeFiles:
            largeFilesView
        }
    }

    // MARK: - Tab 1: Junk & Cache View

    private var junkScanView: some View {
        HStack(spacing: 0) {
            // Category Sidebar
            VStack(alignment: .leading, spacing: 4) {
                ForEach(CleanCategory.allCases) { cat in
                    let catBytes = cat == .all
                        ? viewModel.junkItems.reduce(0) { $0 + $1.sizeBytes }
                        : viewModel.junkItems.filter { $0.category == cat }.reduce(0) { $0 + $1.sizeBytes }

                    Button {
                        viewModel.selectedCategory = cat
                    } label: {
                        HStack {
                            Image(systemName: cat.symbolName)
                                .frame(width: 18)
                            Text(cat.rawValue)
                                .font(.system(size: 12.5))
                            Spacer()
                            if catBytes > 0 {
                                Text(CleanerByteFormatter.string(catBytes))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(viewModel.selectedCategory == cat ? Color.accentColor.opacity(0.16) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                VStack(alignment: .leading, spacing: 6) {
                    Button("全选安全纯缓存") { viewModel.selectAllSafeJunk() }
                        .controlSize(.small)
                    Button("全部取消勾选") { viewModel.deselectAllJunk() }
                        .controlSize(.small)
                }
                .padding(8)
            }
            .frame(width: 220)
            .padding(10)
            .background(Color.primary.opacity(0.02))

            Divider()

            // Rules List
            if viewModel.isScanningJunk {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在扫描 AI 工具、开发缓存与日常软件垃圾…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredJunkItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.green)
                    Text("该分类下非常干净！")
                        .font(.system(size: 14, weight: .medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.filteredJunkItems) { item in
                            junkRow(item)
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func junkRow(_ item: CleanRuleItem) -> some View {
        let idx = viewModel.junkItems.firstIndex(where: { $0.id == item.id })
        return HStack(alignment: .top, spacing: 12) {
            if let idx = idx {
                Toggle("", isOn: $viewModel.junkItems[idx].isSelected)
                    .labelsHidden()
                    .padding(.top, 2)
            }

            Image(systemName: item.iconSymbol)
                .font(.system(size: 20))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))

                    Text(item.safety.rawValue)
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(item.safety == .safeCache ? Color.green.opacity(0.16) : Color.orange.opacity(0.16))
                        .foregroundStyle(item.safety == .safeCache ? Color.green : Color.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Text(item.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text(item.matchedPaths.prefix(2).joined(separator: "  ·  "))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            HStack(spacing: 10) {
                Text(CleanerByteFormatter.string(item.sizeBytes))
                    .font(.system(size: 13.5, weight: .bold, design: .monospaced))

                if let firstPath = item.matchedPaths.first {
                    Button {
                        viewModel.revealInFinder(firstPath)
                    } label: {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("在 Finder 中查看目录")
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Tab 2: App Deep Uninstaller & Orphans

    private var appUninstallerView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $viewModel.uninstallerSubmode) {
                    ForEach(UninstallerSubmode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)

                if viewModel.uninstallerSubmode == .installedApps {
                    TextField("搜索已装软件名称或 Bundle ID…", text: $viewModel.appSearchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            if viewModel.isScanningApps {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在深度检索所有软件的沙盒容器、偏好设置、缓存与开机自启项…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.uninstallerSubmode == .installedApps {
                installedAppsSplitView
            } else {
                orphanResidualsListView
            }
        }
    }

    private var installedAppsSplitView: some View {
        HStack(spacing: 0) {
            // Left: Apps list
            List(selection: $viewModel.selectedAppId) {
                ForEach(viewModel.filteredApps) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.appPath))
                            .resizable()
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text("\(app.residuals.count) 处关联项")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(CleanerByteFormatter.string(app.totalSizeBytes))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .tag(app.id)
                }
            }
            .frame(width: 300)

            Divider()

            // Right: Selected App Anatomy
            if let app = viewModel.selectedApp {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.appPath))
                            .resizable()
                            .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(app.name)
                                    .font(.system(size: 16, weight: .bold))
                                if !app.version.isEmpty {
                                    Text("v\(app.version)")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(app.bundleId)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 4) {
                            Text("总占用 \(CleanerByteFormatter.string(app.totalSizeBytes))")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            HStack(spacing: 8) {
                                Button("重置 \(app.name)（保留软件）") {
                                    confirmResetApp = true
                                }
                                .controlSize(.small)
                                .help("仅针对 \(app.name) 一款软件：保留 .app 本体，清空下方勾选的数据与容器")

                                Button("彻底卸载 \(app.name)", role: .destructive) {
                                    confirmUninstallApp = true
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)

                    Divider()

                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(app.residuals) { res in
                                HStack(spacing: 10) {
                                    Toggle("", isOn: Binding(
                                        get: { res.isSelected },
                                        set: { _ in viewModel.toggleAppResidual(appId: app.id, residualPath: res.path) }
                                    ))
                                    .labelsHidden()

                                    Text(res.kindLabel)
                                        .font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(res.isAppBundle ? Color.red.opacity(0.14) : Color.accentColor.opacity(0.14))
                                        .foregroundStyle(res.isAppBundle ? .red : Color.accentColor)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))

                                    Text(res.path)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    Spacer()

                                    Text(CleanerByteFormatter.string(res.sizeBytes))
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)

                                    Button {
                                        viewModel.revealInFinder(res.path)
                                    } label: {
                                        Image(systemName: "folder")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.03))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }
                .alert("确认重置「\(app.name)」的本地数据？", isPresented: $confirmResetApp) {
                    Button("取消", role: .cancel) {}
                    Button("确认重置 \(app.name)", role: .destructive) {
                        viewModel.uninstallApp(appId: app.id, keepAppBundle: true)
                    }
                } message: {
                    let nonAppBytes = app.residuals.filter { $0.isSelected && !$0.isAppBundle }.reduce(0) { $0 + $1.sizeBytes }
                    Text("仅清理「\(app.name)」一款软件下方勾选的数据目录（共 \(CleanerByteFormatter.string(nonAppBytes))），不会触碰任何其他软件。\n\n注意：重置相当于将「\(app.name)」恢复出厂状态（可能清空该软件自身的登录态或本地记录）。若只想无损清缓存，请用「一键缓存清理」页。")
                }
                .alert("确认连根卸载「\(app.name)」？", isPresented: $confirmUninstallApp) {
                    Button("取消", role: .cancel) {}
                    Button("确认连根卸载", role: .destructive) {
                        viewModel.uninstallApp(appId: app.id, keepAppBundle: false)
                    }
                } message: {
                    Text("仅针对「\(app.name)」：将清理下方勾选的 \(app.residuals.filter(\.isSelected).count) 处文件（共 \(CleanerByteFormatter.string(app.selectedSizeBytes))）。")
                }
            } else {
                Text("请从左侧选择一款软件查看其所有关联目录")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var orphanResidualsListView: some View {
        Group {
            if viewModel.orphanGroups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.green)
                    Text("未发现超过 5MB 的已卸载软件孤儿残留")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.orphanGroups.indices, id: \.self) { idx in
                            let grp = viewModel.orphanGroups[idx]
                            HStack(alignment: .top, spacing: 10) {
                                Toggle("", isOn: $viewModel.orphanGroups[idx].isSelected)
                                    .labelsHidden()

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(grp.bundleId)
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    ForEach(grp.items) { it in
                                        Text("[\(it.kindLabel)] \(it.path)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }

                                Spacer()

                                Text(CleanerByteFormatter.string(grp.totalSizeBytes))
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))

                                if let first = grp.items.first {
                                    Button {
                                        viewModel.revealInFinder(first.path)
                                    } label: {
                                        Image(systemName: "folder")
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(12)
                            .background(Color.primary.opacity(0.035))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    // MARK: - Tab 3: Large Files Radar

    private var largeFilesView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("大小门槛", selection: $viewModel.largeFilesMinMB) {
                    Text("≥ 100 MB").tag(100)
                    Text("≥ 500 MB").tag(500)
                    Text("≥ 1 GB").tag(1000)
                }
                .frame(width: 170)

                Picker("文件类型", selection: $viewModel.largeFileCategory) {
                    ForEach(LargeFileCategory.allCases) { cat in
                        Text(cat.rawValue).tag(cat)
                    }
                }
                .frame(width: 260)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            if viewModel.isScanningLargeFiles {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在雷达扫描用户目录下的大文件…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredLargeFiles.isEmpty {
                Text("未找到符合条件的大文件")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.filteredLargeFiles) { file in
                            if let idx = viewModel.largeFiles.firstIndex(where: { $0.id == file.id }) {
                                HStack(spacing: 10) {
                                    Toggle("", isOn: $viewModel.largeFiles[idx].isSelected)
                                        .labelsHidden()

                                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                                        .resizable()
                                        .frame(width: 24, height: 24)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(file.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Text(file.parentPath)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.head)
                                    }

                                    Spacer()

                                    Text(file.formattedSize)
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))

                                    Button {
                                        viewModel.revealInFinder(file.path)
                                    } label: {
                                        Image(systemName: "folder")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("在 Finder 中显示")
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.03))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    // MARK: - Bottom Action Footer

    private var bottomFooter: some View {
        HStack {
            if viewModel.isCleaning {
                ProgressView().controlSize(.small)
            }
            Text(viewModel.statusMessage ?? "就绪")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            switch viewModel.activeTab {
            case .junkScan:
                Button {
                    if viewModel.permanentDelete {
                        confirmCleanJunk = true
                    } else {
                        viewModel.cleanSelectedJunk()
                    }
                } label: {
                    Text("立即清理选中 (\(CleanerByteFormatter.string(viewModel.selectedJunkBytes)))")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.selectedJunkCount == 0 || viewModel.isCleaning)
                .alert("确认永久删除选中的 \(viewModel.selectedJunkCount) 项缓存？", isPresented: $confirmCleanJunk) {
                    Button("取消", role: .cancel) {}
                    Button("立即清理释放空间", role: .destructive) {
                        viewModel.cleanSelectedJunk()
                    }
                } message: {
                    Text("预计释放 \(CleanerByteFormatter.string(viewModel.selectedJunkBytes)) 空间。")
                }

            case .appUninstaller:
                if viewModel.uninstallerSubmode == .orphanResiduals {
                    Button("清理勾选的孤儿残留 (\(CleanerByteFormatter.string(viewModel.selectedOrphanBytes)))") {
                        confirmCleanOrphans = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(viewModel.selectedOrphanBytes == 0 || viewModel.isCleaning)
                    .alert("确认清理勾选的未匹配残留目录？", isPresented: $confirmCleanOrphans) {
                        Button("取消", role: .cancel) {}
                        Button(viewModel.permanentDelete ? "确认永久删除" : "确认移入废纸篓", role: .destructive) {
                            viewModel.cleanSelectedOrphans()
                        }
                    } message: {
                        Text("预计清理 \(CleanerByteFormatter.string(viewModel.selectedOrphanBytes))。若对应应用安装在外接盘或下载目录，请先取消勾选。")
                    }
                }

            case .largeFiles:
                Button {
                    if viewModel.permanentDelete {
                        confirmCleanLarge = true
                    } else {
                        viewModel.cleanSelectedLargeFiles()
                    }
                } label: {
                    Text("清理选中大文件 (\(CleanerByteFormatter.string(viewModel.selectedLargeFilesBytes)))")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(viewModel.selectedLargeFilesBytes == 0 || viewModel.isCleaning)
                .alert("确认永久删除选中的大文件？", isPresented: $confirmCleanLarge) {
                    Button("取消", role: .cancel) {}
                    Button("确认删除", role: .destructive) {
                        viewModel.cleanSelectedLargeFiles()
                    }
                } message: {
                    Text("共 \(CleanerByteFormatter.string(viewModel.selectedLargeFilesBytes))，删除后不可恢复（若需后悔请在右上角切换为移入废纸篓）。")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }
}
