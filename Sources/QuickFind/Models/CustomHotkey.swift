import AppKit
import Carbon

enum HotkeyAction: UInt32, CaseIterable, Identifiable {
    case search = 1, translate = 3, region, full, record, inputTranslation

    var id: UInt32 { rawValue }

    var title: String {
        switch self {
        case .search: return "文件搜索"
        case .translate: return "直接翻译"
        case .region: return "局部截图"
        case .full: return "全屏截图"
        case .record: return "桌面录屏"
        case .inputTranslation: return "输入翻译"
        }
    }

    var presets: [HotkeyPreset] {
        switch self {
        case .search: return HotkeyPreset.allPresets
        case .translate: return HotkeyPreset.allTranslatePresets
        case .region: return HotkeyPreset.allRegionCapturePresets
        case .full: return HotkeyPreset.allFullCapturePresets
        case .record: return HotkeyPreset.allScreenRecordPresets
        case .inputTranslation: return [.optionReturn, .disabledInputTranslation]
        }
    }

    @MainActor
    func current(in settings: AppSettings) -> HotkeyPreset {
        switch self {
        case .search: return settings.currentHotkey
        case .translate: return settings.currentTranslateHotkey
        case .region: return settings.currentRegionCaptureHotkey
        case .full: return settings.currentFullCaptureHotkey
        case .record: return settings.currentScreenRecordHotkey
        case .inputTranslation: return settings.currentInputHotkey
        }
    }
}

extension HotkeyPreset {
    static let optionReturn = HotkeyPreset(id: "option-return", label: "⌥ + 回车", keyCode: UInt32(kVK_Return), modifiers: UInt32(optionKey))
    static let disabledInputTranslation = HotkeyPreset(id: "input-off", label: "关闭输入翻译快捷键", keyCode: 0, modifiers: 0, isDisabled: true)

    // 双击和长按模式也会占用一个无需输入监控权限的备用组合。
    var carbonShortcut: HotkeyPreset? {
        if isDisabled { return nil }
        if leftCommandMode != nil { return .commandShiftSpace }
        if isDoubleLeftOption { return .optionT }
        return self
    }

    func matches(_ other: HotkeyPreset) -> Bool {
        guard let a = carbonShortcut, let b = other.carbonShortcut else { return false }
        return a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    // 按物理键位保存，不依赖录入时的输入法、大小写或 Option 生成的特殊字符。
    private static let keyNames: [UInt32: String] = [
        0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V",
        10:"§", 11:"B", 12:"Q", 13:"W", 14:"E", 15:"R", 16:"Y", 17:"T",
        18:"1", 19:"2", 20:"3", 21:"4", 22:"6", 23:"5", 24:"=", 25:"9",
        26:"7", 27:"-", 28:"8", 29:"0", 30:"]", 31:"O", 32:"U", 33:"[",
        34:"I", 35:"P", 36:"↩", 37:"L", 38:"J", 39:"'", 40:"K", 41:";",
        42:"\\", 43:",", 44:"/", 45:"N", 46:"M", 47:".", 48:"⇥", 49:"空格", 50:"`", 51:"⌫",
        64:"F17", 65:"Num.", 67:"Num*", 69:"Num+", 71:"Clear", 75:"Num/", 76:"Num↩",
        78:"Num-", 79:"F18", 80:"F19", 81:"Num=", 82:"Num0", 83:"Num1", 84:"Num2",
        85:"Num3", 86:"Num4", 87:"Num5", 88:"Num6", 89:"Num7", 90:"F20", 91:"Num8", 92:"Num9",
        96:"F5", 97:"F6", 98:"F7", 99:"F3", 100:"F8", 101:"F9", 103:"F11",
        105:"F13", 106:"F16", 107:"F14", 109:"F10", 111:"F12", 113:"F15",
        114:"Help", 115:"↖", 116:"⇞", 117:"⌦", 118:"F4", 119:"↘", 120:"F2",
        121:"⇟", 122:"F1", 123:"←", 124:"→", 125:"↓", 126:"↑"
    ]

    var compactLabel: String {
        guard !isDisabled else { return "" }
        guard let name = Self.keyNames[keyCode] else { return label }
        return Self.modifierKeys.filter { modifiers & $0.mask != 0 }.map(\.symbol).joined() + name
    }

    private static let modifierKeys: [(flag: NSEvent.ModifierFlags, mask: UInt32, symbol: String)] = [
        (.control, UInt32(controlKey), "⌃"), (.option, UInt32(optionKey), "⌥"),
        (.shift, UInt32(shiftKey), "⇧"), (.command, UInt32(cmdKey), "⌘")
    ]

    static func custom(event: NSEvent) -> HotkeyPreset? {
        let mask = modifierKeys.reduce(UInt32(0)) { $0 | (event.modifierFlags.contains($1.flag) ? $1.mask : 0) }
        return custom(code: UInt32(event.keyCode), mask: mask)
    }

    static func custom(id: String) -> HotkeyPreset? {
        guard id.hasPrefix("custom:") else { return nil }
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, let code = UInt32(parts[1]), let mask = UInt32(parts[2]) else { return nil }
        return custom(code: code, mask: mask)
    }

    private static func custom(code: UInt32, mask: UInt32) -> HotkeyPreset? {
        guard let name = keyNames[code],
              mask & ~UInt32(cmdKey | controlKey | optionKey | shiftKey) == 0,
              mask & UInt32(cmdKey | controlKey | optionKey) != 0 || (name.first == "F" && name.count > 1)
        else { return nil }
        let prefix = modifierKeys.filter { mask & $0.mask != 0 }.map(\.symbol).joined()
        return HotkeyPreset(id: "custom:\(code):\(mask)", label: prefix + name, keyCode: code, modifiers: mask)
    }
}
