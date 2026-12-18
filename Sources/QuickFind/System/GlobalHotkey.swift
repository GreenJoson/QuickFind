import AppKit
import Carbon
import Foundation

public enum LeftCommandTriggerMode: String, Codable, Sendable {
    case doubleTap
    case longPress
}

/// Pure state machine for detecting a clean single-modifier double-tap (e.g. Left Command 55 or Left Option 58)
/// without false triggers when used in combos like ⌘C, ⌘Tab, ⌥T, or ⌘Click.
public final class DoubleTapCommandDetector {
    public static let leftCommandKeyCode: UInt16 = 55
    public static let leftOptionKeyCode: UInt16 = 58

    private let targetKeyCode: UInt16
    private let maxTapDuration: TimeInterval
    private let maxDoubleTapGap: TimeInterval

    private var targetModDown = false
    private var tainted = false
    private var downTime: TimeInterval = 0
    private var lastCleanTapUpTime: TimeInterval = 0

    public init(
        targetKeyCode: UInt16 = DoubleTapCommandDetector.leftCommandKeyCode,
        maxTapDuration: TimeInterval = 0.40,
        maxDoubleTapGap: TimeInterval = 0.45
    ) {
        self.targetKeyCode = targetKeyCode
        self.maxTapDuration = maxTapDuration
        self.maxDoubleTapGap = maxDoubleTapGap
    }

    public func handleFlagsChanged(
        keyCode: UInt16,
        commandPressed: Bool,
        otherModifiersPressed: Bool,
        timestamp: TimeInterval
    ) -> Bool {
        if otherModifiersPressed {
            tainted = true
            lastCleanTapUpTime = 0
            if !commandPressed {
                targetModDown = false
            }
            return false
        }

        guard keyCode == targetKeyCode else {
            tainted = true
            lastCleanTapUpTime = 0
            return false
        }

        if commandPressed {
            if !targetModDown {
                targetModDown = true
                tainted = false
                downTime = timestamp
            }
            return false
        } else {
            defer { targetModDown = false }
            guard targetModDown, !tainted else {
                tainted = false
                lastCleanTapUpTime = 0
                return false
            }
            let holdDuration = timestamp - downTime
            guard holdDuration >= 0 && holdDuration <= maxTapDuration else {
                lastCleanTapUpTime = 0
                return false
            }
            if lastCleanTapUpTime > 0 && (timestamp - lastCleanTapUpTime) <= maxDoubleTapGap {
                lastCleanTapUpTime = 0
                return true
            } else {
                lastCleanTapUpTime = timestamp
                return false
            }
        }
    }

    public func handleInterruptingInput() {
        tainted = true
        lastCleanTapUpTime = 0
    }

    public func reset() {
        targetModDown = false
        tainted = false
        downTime = 0
        lastCleanTapUpTime = 0
    }
}

public final class GlobalHotkeyManager {
    private var bindings: [HotkeyAction: (shortcut: HotkeyPreset, ref: EventHotKeyRef)] = [:]
    var onShortcutDuringRecording: ((HotkeyPreset) -> Void)?
    private var eventHandlerRef: EventHandlerRef?

    // Low-level HID/Session CGEventTap
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    // Belt-and-suspenders NSEvent monitors
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalOtherMonitor: Any?
    private var localOtherMonitor: Any?
    private var trustPollTimer: Timer?

    // Modifier trigger state
    private var longPressWorkItem: DispatchWorkItem?
    private var activeLeftCmdMode: LeftCommandTriggerMode?
    private var activeDoubleLeftOption: Bool = false
    private var leftCmdLongPressActive = false
    private var leftCmdLongPressTainted = false

    private var lastSearchFireUptime: TimeInterval = 0
    private var lastTranslateFireUptime: TimeInterval = 0
    private var lastCaptureFireUptime: TimeInterval = 0
    private var lastRecordFireUptime: TimeInterval = 0

    private let leftCmdDetector = DoubleTapCommandDetector(targetKeyCode: DoubleTapCommandDetector.leftCommandKeyCode)
    private let leftOptDetector = DoubleTapCommandDetector(targetKeyCode: DoubleTapCommandDetector.leftOptionKeyCode)

    private let onTrigger: () -> Void
    var onInputTranslation: (() -> Void)?
    public var onTranslateTrigger: (() -> Void)?
    public var onRegionCaptureTrigger: (() -> Void)?
    public var onFullCaptureTrigger: (() -> Void)?
    public var onScreenRecordTrigger: (() -> Void)?
    public var onAccessibilityStatusChanged: ((Bool) -> Void)?

    private static let signature: OSType = 0x5146_484B // "QFHK"
    public init(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
        installEventHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    public static func isGlobalMonitorTrusted(prompt: Bool = false) -> Bool {
        let listenTrusted = CGPreflightListenEventAccess()
        if prompt && !listenTrusted {
            _ = CGRequestListenEventAccess()
        }
        let axTrusted: Bool
        if prompt && !listenTrusted && !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let opts = [key: true] as CFDictionary
            axTrusted = AXIsProcessTrustedWithOptions(opts)
        } else {
            axTrusted = AXIsProcessTrusted()
        }
        return listenTrusted || axTrusted
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    // 先注册再释放旧组合。若新组合被占用，原快捷键和修饰键监听都保持不变。
    func register(_ action: HotkeyAction, preset: HotkeyPreset, prompt: Bool = false) -> Bool {
        guard eventHandlerRef != nil else { return false }
        let previous = bindings[action]
        if let shortcut = preset.carbonShortcut {
            if previous?.shortcut.matches(shortcut) != true {
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
                let status = RegisterEventHotKey(
                    shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(),
                    OptionBits(kEventHotKeyExclusive), &ref
                )
                guard status == noErr, let ref else {
                    // 冷启动时备用键冲突不应连带禁用原有的双击、长按监听。
                    if previous == nil && preset.isDoubleLeftCommand {
                        configureModifier(action, preset: preset, prompt: prompt)
                    }
                    return false
                }
                bindings[action] = (shortcut, ref)
                if let previous { UnregisterEventHotKey(previous.ref) }
            }
        } else if let previous = bindings.removeValue(forKey: action) {
            UnregisterEventHotKey(previous.ref)
        }

        configureModifier(action, preset: preset, prompt: prompt)
        return true
    }

    private func configureModifier(_ action: HotkeyAction, preset: HotkeyPreset, prompt: Bool) {
        switch action {
        case .search:
            activeLeftCmdMode = preset.leftCommandMode
            leftCmdDetector.reset()
            cancelLongPress()
        case .translate:
            activeDoubleLeftOption = preset.isDoubleLeftOption
            leftOptDetector.reset()
        default: return
        }
        if preset.isDoubleLeftCommand {
            _ = ensureModifierMonitors(promptAccessibilityIfNeeded: prompt)
        } else {
            refreshModifierMonitorsLifecycle()
        }
    }

    public func unregisterAll() {
        for binding in bindings.values { UnregisterEventHotKey(binding.ref) }
        bindings.removeAll()
        removeCGEventTap()
        removeNSEventFallbackMonitors()
        cancelLongPress()
        trustPollTimer?.invalidate()
        trustPollTimer = nil
        activeLeftCmdMode = nil
        activeDoubleLeftOption = false
        leftCmdDetector.reset()
        leftOptDetector.reset()
    }

    private var needsModifierMonitors: Bool {
        activeLeftCmdMode != nil || activeDoubleLeftOption
    }

    private func ensureModifierMonitors(promptAccessibilityIfNeeded: Bool) -> Bool {
        if eventTap != nil {
            onAccessibilityStatusChanged?(true)
            return true
        }
        if installCGEventTap() {
            removeNSEventFallbackMonitors()
            onAccessibilityStatusChanged?(true)
            return true
        }
        _ = Self.isGlobalMonitorTrusted(prompt: promptAccessibilityIfNeeded)
        installNSEventFallbackMonitors()
        onAccessibilityStatusChanged?(false)
        startPermissionPolling()
        return false
    }

    private func refreshModifierMonitorsLifecycle() {
        if !needsModifierMonitors {
            removeCGEventTap()
            removeNSEventFallbackMonitors()
            trustPollTimer?.invalidate()
            trustPollTimer = nil
        }
    }

    private func fireSearchDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard onShortcutDuringRecording == nil, (now - lastSearchFireUptime) > 0.22 else { return }
        lastSearchFireUptime = now
        onTrigger()
    }

    private func fireTranslateDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard onShortcutDuringRecording == nil, (now - lastTranslateFireUptime) > 0.22 else { return }
        lastTranslateFireUptime = now
        onTranslateTrigger?()
    }

    private func fireRegionCaptureDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard onShortcutDuringRecording == nil, (now - lastCaptureFireUptime) > 0.30 else { return }
        lastCaptureFireUptime = now
        onRegionCaptureTrigger?()
    }

    private func fireFullCaptureDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard onShortcutDuringRecording == nil, (now - lastCaptureFireUptime) > 0.30 else { return }
        lastCaptureFireUptime = now
        onFullCaptureTrigger?()
    }

    private func fireScreenRecordDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard onShortcutDuringRecording == nil, (now - lastRecordFireUptime) > 0.35 else { return }
        lastRecordFireUptime = now
        onScreenRecordTrigger?()
    }

    // MARK: - Low-Level CGEventTap

    private func installCGEventTap() -> Bool {
        removeCGEventTap()

        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo = userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = manager.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }

            manager.handleCGEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let candidateTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        )

        guard let tap = candidateTap else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    private func removeCGEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) {
        switch type {
        case .flagsChanged:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            let cmdPressed = flags.contains(.maskCommand)
            let optPressed = flags.contains(.maskAlternate)
            let shiftPressed = flags.contains(.maskShift)
            let ctrlPressed = flags.contains(.maskControl)
            let now = ProcessInfo.processInfo.systemUptime

            processModifierFlags(
                keyCode: keyCode,
                cmdPressed: cmdPressed,
                optPressed: optPressed,
                shiftPressed: shiftPressed,
                ctrlPressed: ctrlPressed,
                timestamp: now
            )

        case .keyDown, .leftMouseDown, .rightMouseDown:
            handleInterrupt()

        default:
            break
        }
    }

    private func processModifierFlags(
        keyCode: UInt16,
        cmdPressed: Bool,
        optPressed: Bool,
        shiftPressed: Bool,
        ctrlPressed: Bool,
        timestamp: TimeInterval
    ) {
        // 1) Left Command trigger (File Search)
        if let mode = activeLeftCmdMode {
            let otherMods = optPressed || shiftPressed || ctrlPressed
            switch mode {
            case .doubleTap:
                if leftCmdDetector.handleFlagsChanged(
                    keyCode: keyCode,
                    commandPressed: cmdPressed,
                    otherModifiersPressed: otherMods,
                    timestamp: timestamp
                ) {
                    DispatchQueue.main.async { [weak self] in
                        self?.fireSearchDebounced()
                    }
                }
            case .longPress:
                if otherMods || keyCode != DoubleTapCommandDetector.leftCommandKeyCode {
                    leftCmdLongPressTainted = true
                    cancelLongPress()
                    if !cmdPressed { leftCmdLongPressActive = false }
                } else if cmdPressed {
                    if !leftCmdLongPressActive {
                        leftCmdLongPressActive = true
                        leftCmdLongPressTainted = false
                        cancelLongPress()
                        let work = DispatchWorkItem { [weak self] in
                            guard let self = self, self.leftCmdLongPressActive, !self.leftCmdLongPressTainted else { return }
                            self.leftCmdLongPressTainted = true
                            self.fireSearchDebounced()
                        }
                        longPressWorkItem = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
                    }
                } else {
                    leftCmdLongPressActive = false
                    cancelLongPress()
                }
            }
        }

        // 2) Left Option double-tap trigger (Direct Translation)
        if activeDoubleLeftOption {
            let otherModsForOpt = cmdPressed || shiftPressed || ctrlPressed
            if leftOptDetector.handleFlagsChanged(
                keyCode: keyCode,
                commandPressed: optPressed,
                otherModifiersPressed: otherModsForOpt,
                timestamp: timestamp
            ) {
                DispatchQueue.main.async { [weak self] in
                    self?.fireTranslateDebounced()
                }
            }
        }
    }

    private func handleInterrupt() {
        leftCmdDetector.handleInterruptingInput()
        leftOptDetector.handleInterruptingInput()
        leftCmdLongPressTainted = true
        cancelLongPress()
    }

    private func cancelLongPress() {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
    }

    // MARK: - NSEvent Fallback & Auto-Retry Polling

    private func installNSEventFallbackMonitors() {
        removeNSEventFallbackMonitors()
        let handleNSFlags: (NSEvent) -> Void = { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            self?.processModifierFlags(
                keyCode: event.keyCode,
                cmdPressed: flags.contains(.command),
                optPressed: flags.contains(.option),
                shiftPressed: flags.contains(.shift),
                ctrlPressed: flags.contains(.control),
                timestamp: ProcessInfo.processInfo.systemUptime
            )
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handleNSFlags)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleNSFlags(event)
            return event
        }
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown]
        globalOtherMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.handleInterrupt()
        }
        localOtherMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleInterrupt()
            return event
        }
    }

    private func removeNSEventFallbackMonitors() {
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }
        if let m = globalOtherMonitor { NSEvent.removeMonitor(m); globalOtherMonitor = nil }
        if let m = localOtherMonitor { NSEvent.removeMonitor(m); localOtherMonitor = nil }
    }

    private func startPermissionPolling() {
        trustPollTimer?.invalidate()
        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }
            if self.installCGEventTap() {
                timer.invalidate()
                self.trustPollTimer = nil
                self.removeNSEventFallbackMonitors()
                self.onAccessibilityStatusChanged?(true)
            }
        }
    }

    // MARK: - WindowServer Carbon Combo Hotkey

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData = userData, let event = event else { return noErr }
            var hkId = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkId
            )
            if err == noErr && hkId.signature == GlobalHotkeyManager.signature {
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let idVal = hkId.id
                DispatchQueue.main.async {
                    guard let action = HotkeyAction(rawValue: idVal),
                          let binding = manager.bindings[action] else { return }
                    if let record = manager.onShortcutDuringRecording {
                        record(binding.shortcut)
                        return
                    }
                    switch action {
                    case .search: manager.fireSearchDebounced()
                    case .translate: manager.fireTranslateDebounced()
                    case .region: manager.fireRegionCaptureDebounced()
                    case .full: manager.fireFullCaptureDebounced()
                    case .record: manager.fireScreenRecordDebounced()
                    case .inputTranslation: manager.onInputTranslation?()
                    }
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
    }
}
