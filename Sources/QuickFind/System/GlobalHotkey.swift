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
    private var hotKeyRef: EventHotKeyRef?
    private var backupHotKeyRef: EventHotKeyRef?
    private var translateHotKeyRef: EventHotKeyRef?
    private var regionCaptureHotKeyRef: EventHotKeyRef?
    private var fullCaptureHotKeyRef: EventHotKeyRef?
    private var screenRecordHotKeyRef: EventHotKeyRef?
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
    public var onTranslateTrigger: (() -> Void)?
    public var onRegionCaptureTrigger: (() -> Void)?
    public var onFullCaptureTrigger: (() -> Void)?
    public var onScreenRecordTrigger: (() -> Void)?
    public var onAccessibilityStatusChanged: ((Bool) -> Void)?

    private static let signature: OSType = 0x5146_484B // "QFHK"
    private static let primaryHotKeyId: UInt32 = 1
    private static let backupHotKeyId: UInt32 = 2
    private static let translateHotKeyId: UInt32 = 3
    private static let regionCaptureHotKeyId: UInt32 = 4
    private static let fullCaptureHotKeyId: UInt32 = 5
    private static let screenRecordHotKeyId: UInt32 = 6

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

    @discardableResult
    public func register(preset: HotkeyPreset, promptAccessibilityIfNeeded: Bool = false) -> Bool {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
        if let backup = backupHotKeyRef { UnregisterEventHotKey(backup); backupHotKeyRef = nil }
        activeLeftCmdMode = nil
        leftCmdDetector.reset()
        cancelLongPress()

        if let mode = preset.leftCommandMode {
            activeLeftCmdMode = mode

            // Zero-permission WindowServer backup hotkey (⌘ + ⇧ + Space)
            let backupId = EventHotKeyID(signature: Self.signature, id: Self.backupHotKeyId)
            RegisterEventHotKey(
                UInt32(kVK_Space),
                UInt32(cmdKey | shiftKey),
                backupId,
                GetApplicationEventTarget(),
                0,
                &backupHotKeyRef
            )

            return ensureModifierMonitors(promptAccessibilityIfNeeded: promptAccessibilityIfNeeded)
        }

        refreshModifierMonitorsLifecycle()

        let id = EventHotKeyID(signature: Self.signature, id: Self.primaryHotKeyId)
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        return status == noErr
    }

    @discardableResult
    public func registerTranslate(preset: HotkeyPreset, promptAccessibilityIfNeeded: Bool = false) -> Bool {
        if let ref = translateHotKeyRef {
            UnregisterEventHotKey(ref)
            translateHotKeyRef = nil
        }
        activeDoubleLeftOption = false
        leftOptDetector.reset()

        guard !preset.isDisabled else {
            refreshModifierMonitorsLifecycle()
            return true
        }

        if preset.isDoubleLeftOption {
            activeDoubleLeftOption = true
            // Also keep Option + T registered as zero-permission instant backup!
            let trId = EventHotKeyID(signature: Self.signature, id: Self.translateHotKeyId)
            RegisterEventHotKey(
                UInt32(kVK_ANSI_T),
                UInt32(optionKey),
                trId,
                GetApplicationEventTarget(),
                0,
                &translateHotKeyRef
            )
            return ensureModifierMonitors(promptAccessibilityIfNeeded: promptAccessibilityIfNeeded)
        }

        refreshModifierMonitorsLifecycle()

        let trId = EventHotKeyID(signature: Self.signature, id: Self.translateHotKeyId)
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            trId,
            GetApplicationEventTarget(),
            0,
            &translateHotKeyRef
        )
        return status == noErr
    }

    @discardableResult
    public func registerRegionCapture(preset: HotkeyPreset) -> Bool {
        if let ref = regionCaptureHotKeyRef {
            UnregisterEventHotKey(ref)
            regionCaptureHotKeyRef = nil
        }
        guard !preset.isDisabled else { return true }
        let hkId = EventHotKeyID(signature: Self.signature, id: Self.regionCaptureHotKeyId)
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            hkId,
            GetApplicationEventTarget(),
            0,
            &regionCaptureHotKeyRef
        )
        return status == noErr
    }

    @discardableResult
    public func registerFullCapture(preset: HotkeyPreset) -> Bool {
        if let ref = fullCaptureHotKeyRef {
            UnregisterEventHotKey(ref)
            fullCaptureHotKeyRef = nil
        }
        guard !preset.isDisabled else { return true }
        let hkId = EventHotKeyID(signature: Self.signature, id: Self.fullCaptureHotKeyId)
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            hkId,
            GetApplicationEventTarget(),
            0,
            &fullCaptureHotKeyRef
        )
        return status == noErr
    }

    @discardableResult
    public func registerScreenRecord(preset: HotkeyPreset) -> Bool {
        if let ref = screenRecordHotKeyRef {
            UnregisterEventHotKey(ref)
            screenRecordHotKeyRef = nil
        }
        guard !preset.isDisabled else { return true }
        let hkId = EventHotKeyID(signature: Self.signature, id: Self.screenRecordHotKeyId)
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.modifiers,
            hkId,
            GetApplicationEventTarget(),
            0,
            &screenRecordHotKeyRef
        )
        return status == noErr
    }

    public func unregisterAll() {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
        if let backup = backupHotKeyRef { UnregisterEventHotKey(backup); backupHotKeyRef = nil }
        if let tr = translateHotKeyRef { UnregisterEventHotKey(tr); translateHotKeyRef = nil }
        if let rc = regionCaptureHotKeyRef { UnregisterEventHotKey(rc); regionCaptureHotKeyRef = nil }
        if let fc = fullCaptureHotKeyRef { UnregisterEventHotKey(fc); fullCaptureHotKeyRef = nil }
        if let sr = screenRecordHotKeyRef { UnregisterEventHotKey(sr); screenRecordHotKeyRef = nil }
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
        guard (now - lastSearchFireUptime) > 0.22 else { return }
        lastSearchFireUptime = now
        onTrigger()
    }

    private func fireTranslateDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastTranslateFireUptime) > 0.22 else { return }
        lastTranslateFireUptime = now
        onTranslateTrigger?()
    }

    private func fireRegionCaptureDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastCaptureFireUptime) > 0.30 else { return }
        lastCaptureFireUptime = now
        onRegionCaptureTrigger?()
    }

    private func fireFullCaptureDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastCaptureFireUptime) > 0.30 else { return }
        lastCaptureFireUptime = now
        onFullCaptureTrigger?()
    }

    private func fireScreenRecordDebounced() {
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastRecordFireUptime) > 0.35 else { return }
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
                    switch idVal {
                    case GlobalHotkeyManager.translateHotKeyId:
                        manager.fireTranslateDebounced()
                    case GlobalHotkeyManager.regionCaptureHotKeyId:
                        manager.fireRegionCaptureDebounced()
                    case GlobalHotkeyManager.fullCaptureHotKeyId:
                        manager.fireFullCaptureDebounced()
                    case GlobalHotkeyManager.screenRecordHotKeyId:
                        manager.fireScreenRecordDebounced()
                    default:
                        manager.fireSearchDebounced()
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
