import AppKit
import SwiftUI

struct HotkeyPreferences: View {
    @ObservedObject var settings: AppSettings
    @State private var recording: HotkeyAction?
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        ForEach(HotkeyAction.allCases) { action in
            let current = action.current(in: settings)
            HStack {
                Text("\(action.title)快捷键")
                Spacer()
                Picker(action.title, selection: Binding(
                    get: { current.id },
                    set: { id in
                        if let preset = action.presets.first(where: { $0.id == id }) {
                            apply(preset, to: action)
                        }
                    }
                )) {
                    if !action.presets.contains(current) {
                        Text("自定义 · \(current.label)").tag(current.id)
                    }
                    ForEach(action.presets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .disabled(recording != nil)
                Button(recording == action ? "取消录入" : "自定义…") {
                    if recording == action { stopRecording() } else { startRecording(action) }
                }
                .disabled(recording != nil && recording != action)
                .accessibilityLabel(recording == action ? "取消录入" : "自定义\(action.title)快捷键")
            }
        }
        // 切换标签或窗口时立即释放本地监听，避免拦截其他输入。
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
        if let recording {
            Text("正在录入「\(recording.title)」。按含 ⌘、⌥ 或 ⌃ 的组合键，或 F1–F20。按 Esc 取消。")
                .font(.caption)
        }
        if let message {
            Text(message).font(.caption).foregroundStyle(.orange)
        }
        ForEach(HotkeyAction.allCases.filter { settings.unavailableHotkeys.contains($0) }) { action in
            let kind = action.current(in: settings).isDoubleLeftCommand ? "备用快捷键" : "快捷键"
            Text("「\(action.title)」\(kind)注册失败，请换一个组合。")
                .font(.caption).foregroundStyle(.orange)
        }
        if settings.currentHotkey.leftCommandMode != nil || settings.currentTranslateHotkey.isDoubleLeftOption {
            VStack(alignment: .leading, spacing: 5) {
                if settings.currentHotkey.leftCommandMode != nil && !settings.unavailableHotkeys.contains(.search) {
                    Text("文件搜索备用快捷键为 ⌘⇧空格。")
                }
                if settings.currentTranslateHotkey.isDoubleLeftOption && !settings.unavailableHotkeys.contains(.translate) {
                    Text("直接翻译备用快捷键为 ⌥T。")
                }
                if !settings.hotkeyRegistrationOK {
                    Text("双击或长按修饰键需要输入监控或辅助功能权限。").foregroundStyle(.orange)
                    HStack {
                        Button("打开输入监控设置") { GlobalHotkeyManager.openInputMonitoringSettings() }
                        Button("打开辅助功能设置") { GlobalHotkeyManager.openAccessibilitySettings() }
                    }
                    .controlSize(.small)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func startRecording(_ action: HotkeyAction) {
        stopRecording()
        recording = action
        message = nil
        // 已注册组合会被 Carbon 提前取走，录入期间将它交给同一个冲突检查。
        settings.onShortcutRecordingChanged { preset in
            apply(preset, to: action)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !event.isARepeat else { return nil }
            if event.keyCode == 53 {
                stopRecording()
            } else if let preset = HotkeyPreset.custom(event: event) {
                apply(preset, to: action)
            } else {
                message = "请加上 ⌘、⌥ 或 ⌃，或使用功能键。"
            }
            return nil
        }
    }

    private func stopRecording() {
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        settings.onShortcutRecordingChanged(nil)
        recording = nil
        message = nil
    }

    private func apply(_ preset: HotkeyPreset, to action: HotkeyAction) {
        stopRecording()
        message = settings.applyHotkey(preset, to: action)
    }
}
