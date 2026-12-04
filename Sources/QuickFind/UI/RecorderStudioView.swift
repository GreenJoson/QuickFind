import AppKit
import AVKit
import SwiftUI

struct RecorderStudioView: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider().opacity(0.6)

            if let err = viewModel.errorMessage {
                errorBanner(err)
            }

            if let url = viewModel.loadedVideoURL, let meta = viewModel.metadata {
                editorContent(url: url, meta: meta)
            } else {
                emptyRecorderState
            }

            Divider().opacity(0.6)
            bottomExportBar
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 10) {
            if viewModel.isRecording {
                Button {
                    viewModel.stopRecording()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 8, height: 8)
                        Text("停止录制 (\(viewModel.formattedElapsed))")
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)

                Text(viewModel.recordingResolutionText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    viewModel.startFullscreenRecording()
                } label: {
                    Label("全屏录屏", systemImage: "record.circle")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .help("开始全屏桌面录制（快捷键：\(viewModel.settings.currentScreenRecordHotkey.label)）")

                Button {
                    viewModel.startRegionRecording()
                } label: {
                    Label("区域录屏", systemImage: "rectangle.dashed")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    viewModel.openLocalVideo()
                } label: {
                    Label("打开视频", systemImage: "film")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider().frame(height: 18)

            // Recording configuration pills
            Menu {
                Button("24 FPS（省体积）") { viewModel.fps = 24 }
                Button("30 FPS（推荐）") { viewModel.fps = 30 }
                Button("60 FPS（高帧率）") { viewModel.fps = 60 }
            } label: {
                Text("\(viewModel.fps) FPS")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(viewModel.isRecording)

            Toggle("系统声音", isOn: $viewModel.captureSystemAudio)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .disabled(viewModel.isRecording)

            if #available(macOS 15.0, *) {
                Toggle("麦克风", isOn: $viewModel.captureMicrophone)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .disabled(viewModel.isRecording)
            }

            Spacer()

            if let status = viewModel.statusMessage {
                Text(status)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Video Editor & Trim Timeline

    private func editorContent(url: URL, meta: VideoMetadata) -> some View {
        VStack(spacing: 12) {
            // Video player preview
            HStack(spacing: 12) {
                if let player = viewModel.player {
                    VideoPlayerHostView(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Right recent recordings list if multiple
                if viewModel.recentRecordings.count > 1 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("最近录屏")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(viewModel.recentRecordings, id: \.self) { recURL in
                                    Button {
                                        Task { await viewModel.loadVideo(url: recURL) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(recURL.lastPathComponent)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text("MP4")
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(7)
                                        .background(
                                            recURL == url
                                                ? Color.accentColor.opacity(0.18)
                                                : Color.primary.opacity(0.04)
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(width: 156)
                }
            }
            .frame(maxHeight: .infinity)

            // Video info & Trim controls card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Label(url.lastPathComponent, systemImage: "film.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(meta.width)×\(meta.height)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Text("原片 \(meta.formattedSize)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)

                    if meta.hasAudio {
                        Label("含音轨", systemImage: "speaker.wave.2.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        viewModel.playTrimmedPreview()
                    } label: {
                        Label("试播裁剪片段", systemImage: "play.fill")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("重置裁剪") {
                        viewModel.resetTrimRange()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!viewModel.isTrimmed)
                }

                // Visual Filmstrip + Dual Trim Handle Bar
                TrimTimelineBar(
                    duration: max(0.1, meta.durationSeconds),
                    thumbnails: viewModel.thumbnails,
                    trimStart: $viewModel.trimStart,
                    trimEnd: $viewModel.trimEnd,
                    onScrub: { sec in
                        viewModel.seekPreview(to: sec)
                    }
                )
                .frame(height: 52)

                HStack {
                    Text("起点：\(VideoMetadata.formatTime(viewModel.trimStart))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("已选片段：\(VideoMetadata.formatTime(viewModel.trimmedDuration)) / 总长 \(meta.formattedDuration)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(viewModel.isTrimmed ? Color.accentColor : .primary)

                    Spacer()

                    Text("终点：\(VideoMetadata.formatTime(viewModel.trimEnd))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.09), lineWidth: 1)
            )
        }
        .padding(14)
    }

    // MARK: - Empty State

    private var emptyRecorderState: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Image(systemName: "record.circle")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.red)
                Text("桌面录屏与 MP4 剪辑压缩")
                    .font(.system(size: 17, weight: .semibold))
                Text("基于 Apple ScreenCaptureKit 硬件编码直出标准 MP4，录完即可裁剪首尾、压缩体积")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                recorderQuickCard(
                    title: "全屏录屏",
                    subtitle: viewModel.settings.currentScreenRecordHotkey.label,
                    icon: "display",
                    accent: .red
                ) {
                    viewModel.startFullscreenRecording()
                }

                recorderQuickCard(
                    title: "自定义区域录屏",
                    subtitle: "拖拽选区 · 实时红框指示",
                    icon: "rectangle.dashed",
                    accent: .orange
                ) {
                    viewModel.startRegionRecording()
                }

                recorderQuickCard(
                    title: "导入已有视频",
                    subtitle: "裁剪 / 压缩 MP4 & MOV",
                    icon: "film",
                    accent: .blue
                ) {
                    viewModel.openLocalVideo()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func recorderQuickCard(
        title: String,
        subtitle: String,
        icon: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 175, height: 126)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Export & Compression Bar

    private var bottomExportBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Text("导出画质")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Picker("", selection: $viewModel.exportPreset) {
                    ForEach(VideoExportPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 460)

                Text(viewModel.exportPreset.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()
            }

            HStack(spacing: 8) {
                if viewModel.isExporting {
                    ProgressView(value: viewModel.exportProgress)
                        .frame(width: 180)
                    Text("正在导出 MP4… \(Int(viewModel.exportProgress * 100))%")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                } else if let outURL = viewModel.lastExportedURL, let size = viewModel.lastExportedSizeBytes {
                    let sizeStr = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("已导出：\(outURL.lastPathComponent)（\(sizeStr)）")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Button("Finder 中查看") {
                        viewModel.revealInFinder(outURL)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                    Button("复制路径") {
                        viewModel.copyPath(outURL)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                } else if let current = viewModel.loadedVideoURL {
                    Button("在 Finder 中查看原片") {
                        viewModel.revealInFinder(current)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                } else {
                    Text("默认导出路径：\(viewModel.settings.captureSaveDirectory)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Button {
                    viewModel.exportSaveAs()
                } label: {
                    Label("另存为 MP4…", systemImage: "square.and.arrow.down.on.square")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.loadedVideoURL == nil || viewModel.isExporting)

                Button {
                    viewModel.exportToDefaultFolder()
                } label: {
                    Label("导出 MP4", systemImage: "arrow.down.doc.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.loadedVideoURL == nil || viewModel.isExporting)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .lineLimit(2)
            Spacer()
            if message.contains("屏幕录制") {
                Button("打开屏幕录制设置") {
                    ScreenCaptureService.openScreenRecordingSettings()
                }
                .controlSize(.small)
            }
            Button {
                viewModel.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.12))
    }
}

// MARK: - Native AVPlayerView Wrapper

private struct VideoPlayerHostView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

// MARK: - Visual Filmstrip Dual-Handle Trim Bar

private struct TrimTimelineBar: View {
    let duration: Double
    let thumbnails: [CGImage]
    @Binding var trimStart: Double
    @Binding var trimEnd: Double
    var onScrub: (Double) -> Void

    private let handleWidth: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let usableW = max(1, geo.size.width - handleWidth * 2)
            let startFrac = max(0, min(1, trimStart / max(0.01, duration)))
            let endFrac = max(startFrac, min(1, trimEnd / max(0.01, duration)))
            let startX = handleWidth + usableW * startFrac
            let endX = handleWidth + usableW * endFrac

            ZStack(alignment: .leading) {
                // Thumbnail strip background
                HStack(spacing: 0) {
                    if thumbnails.isEmpty {
                        Rectangle().fill(Color.primary.opacity(0.08))
                    } else {
                        ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, cg in
                            Image(decorative: cg, scale: 1.0)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                        }
                    }
                }
                .padding(.horizontal, handleWidth)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                // Left dimmed excluded region
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: max(0, startX - handleWidth))
                    .offset(x: handleWidth)

                // Right dimmed excluded region
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: max(0, (geo.size.width - handleWidth) - endX))
                    .offset(x: endX)

                // Active trim highlight border (top & bottom bars)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Color.yellow, lineWidth: 2.5)
                    .frame(width: max(4, endX - startX), height: geo.size.height - 2)
                    .offset(x: startX)

                // Start handle (using named timeline coordinate space so drag math is exact)
                trimHandle(isStart: true)
                    .frame(width: handleWidth, height: geo.size.height)
                    .offset(x: startX - handleWidth)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("trimTimeline"))
                            .onChanged { value in
                                let x = value.location.x - handleWidth
                                let frac = max(0, min(1, x / usableW))
                                let minGap = min(0.25, duration * 0.05)
                                let clamped = min(frac * duration, max(0, trimEnd - minGap))
                                trimStart = max(0, clamped)
                                onScrub(trimStart)
                            }
                    )

                // End handle
                trimHandle(isStart: false)
                    .frame(width: handleWidth, height: geo.size.height)
                    .offset(x: endX)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("trimTimeline"))
                            .onChanged { value in
                                let x = value.location.x - handleWidth
                                let frac = max(0, min(1, x / usableW))
                                let minGap = min(0.25, duration * 0.05)
                                let clamped = max(frac * duration, min(duration, trimStart + minGap))
                                trimEnd = min(duration, clamped)
                                onScrub(trimEnd)
                            }
                    )
            }
            .coordinateSpace(name: "trimTimeline")
        }
    }

    private func trimHandle(isStart: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.yellow)
            Image(systemName: isStart ? "chevron.compact.left" : "chevron.compact.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black)
        }
        .contentShape(Rectangle())
    }
}
