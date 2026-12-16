import AppKit
import IOKit.hidsystem

/// Watches configured modifier-only shortcuts and key chords globally.
///
/// Modifier-only presets arrive as `.flagsChanged`; ordinary chords and
/// function keys arrive as `.keyDown`/`.keyUp`. The monitor keeps those input
/// paths separate but feeds both into the same activation state machine.
final class HotKeyMonitor {
    private var shortcuts: [TriggerShortcut]
    private var mode: ActivationMode
    private var cancelShortcut: TriggerShortcut?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapGeneration: UInt64 = 0
    private var consumedKeys = Set<UInt16>()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pressedShortcuts: Set<TriggerShortcut> = []
    private var holdOwner: TriggerShortcut?
    private var isActive = false
    private var isSuspended = false

    /// Begin capturing. Return true only when recording actually started. The
    /// monitor commits its active state after this callback succeeds, so a
    /// rejected startup or permission attempt can be retried on the next press.
    var onStart: (() -> Bool)?
    /// Stop capturing and transcribe.
    var onStop: (() -> Void)?
    /// Escape can also cancel while the app is waiting for the final result.
    var onCancel: (() -> Void)?

    init(shortcuts: [TriggerShortcut], mode: ActivationMode, cancelShortcut: TriggerShortcut? = nil) {
        self.shortcuts = shortcuts
        self.mode = mode
        self.cancelShortcut = cancelShortcut
    }

    convenience init(shortcut: TriggerShortcut, mode: ActivationMode, cancelShortcut: TriggerShortcut? = nil) {
        self.init(shortcuts: [shortcut], mode: mode, cancelShortcut: cancelShortcut)
    }

    /// Backwards-compatible construction for callers/tests that still name a
    /// legacy modifier preset directly.
    convenience init(key: TriggerKey, mode: ActivationMode) {
        self.init(shortcut: .modifierOnly(key), mode: mode)
    }

    func start() {
        guard !isSuspended else { return }
        removeMonitors()
        if shortcuts.contains(where: { shortcut in
            if case .modifier = shortcut.key { return false }
            return true
        }) {
            if installTap() { return }
            NSLog("Whispr Stream cannot intercept shortcuts. Check Accessibility permission. Using observation only.")
        }
        let eventMask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]
        let handler: (NSEvent) -> Void = { [weak self] event in self?.handle(event) }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: eventMask,
            handler: handler
        )
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { event in
            handler(event)
            return event
        }
    }

    func stop() {
        removeMonitors()
        pressedShortcuts.removeAll()
        holdOwner = nil
        isActive = false
    }

    /// Apply new settings. A mode or shortcut change ends any in-flight
    /// recording, then installs the new configuration unless capture is
    /// currently suspended for the local recorder.
    func rebind(shortcut: TriggerShortcut, mode: ActivationMode, cancelShortcut: TriggerShortcut? = nil) {
        rebind(shortcuts: [shortcut], mode: mode, cancelShortcut: cancelShortcut)
    }

    func rebind(shortcuts: [TriggerShortcut], mode: ActivationMode, cancelShortcut: TriggerShortcut? = nil) {
        if isActive {
            isActive = false
            onStop?()
        }
        pressedShortcuts.removeAll()
        holdOwner = nil
        self.shortcuts = shortcuts
        self.mode = mode
        self.cancelShortcut = cancelShortcut
        guard !isSuspended else { return }
        start()
    }

    /// Temporarily gets out of the way while the Settings/onboarding window
    /// records a replacement shortcut.
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        if isActive {
            isActive = false
            onStop?()
        }
        removeMonitors()
        pressedShortcuts.removeAll()
        holdOwner = nil
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        pressedShortcuts.removeAll()
        holdOwner = nil
        start()
    }

    /// Applies the recorder's complete current state, rather than assuming a
    /// transition callback was observed. This matters when the speech engine
    /// finishes starting while a recorder sheet is already open.
    func setSuspendedForShortcutCapture(_ shouldSuspend: Bool) {
        if shouldSuspend {
            suspend()
        } else if isSuspended {
            resume()
        } else {
            start()
        }
    }

    /// Synchronize the monitor after dictation is stopped by something other
    /// than the trigger key, such as the recording time limit. In tap mode this
    /// makes the very next complete press start again instead of acting like a
    /// stale stop.
    func cancelActiveDictation() {
        isActive = false
        holdOwner = nil
    }

    /// Internal so both event paths can be exercised without installing global
    /// event monitors in the test process.
    func handle(_ event: NSEvent) {
        guard !isSuspended,
              !SyntheticInputEvent.wasGeneratedByWhisprStream(event) else { return }

        if matchesCancellation(event) {
            onCancel?()
            return
        }

        for shortcut in shortcuts {
            if case let .modifier(key) = shortcut.key {
                guard event.type == .flagsChanged, event.keyCode == key.keyCode else { continue }
                if isModifierDown(key, in: event) {
                    press(shortcut)
                } else {
                    release(shortcut)
                }
            } else {
                handleChordEvent(event, shortcut: shortcut)
            }
        }
    }

    private func matchesCancellation(_ event: NSEvent) -> Bool {
        guard let cancelShortcut else {
            return event.type == .keyDown && event.keyCode == 53 && !event.isARepeat
        }
        guard event.keyCode == cancelShortcut.keyCode else { return false }
        if case let .modifier(key) = cancelShortcut.key {
            return event.type == .flagsChanged && isModifierDown(key, in: event)
        }
        guard event.type == .keyDown, !event.isARepeat else { return false }

        let modifiers = TriggerModifiers(event.modifierFlags)
        if modifiers == cancelShortcut.modifiers { return true }
        if let shortcut = holdOwner {
            // A separately configured recording chord takes precedence over
            // a cancel shortcut that only matches after stripping modifiers.
            guard !shortcuts.contains(where: {
                $0.keyCode == event.keyCode && $0.modifiers == modifiers
            }) else { return false }
            // The user may still be holding the recording shortcut's modifiers.
            let recordingModifiers: TriggerModifiers
            if case let .modifier(key) = shortcut.key {
                recordingModifiers = TriggerModifiers(key.flag)
            } else {
                recordingModifiers = shortcut.modifiers
            }
            return modifiers.subtracting(recordingModifiers.subtracting(cancelShortcut.modifiers))
                == cancelShortcut.modifiers
        }
        return false
    }

    private func isModifierDown(_ key: TriggerKey, in event: NSEvent) -> Bool {
        // AppKit's device-independent flags combine both sides. Hardware
        // events also carry side-specific bits in the low word.
        let side: Int32
        let opposite: Int32
        switch key {
        case .leftOption: (side, opposite) = (NX_DEVICELALTKEYMASK, NX_DEVICERALTKEYMASK)
        case .rightOption: (side, opposite) = (NX_DEVICERALTKEYMASK, NX_DEVICELALTKEYMASK)
        case .rightCommand: (side, opposite) = (NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK)
        case .rightControl: (side, opposite) = (NX_DEVICERCTLKEYMASK, NX_DEVICELCTLKEYMASK)
        case .function: return event.modifierFlags.contains(key.flag)
        }
        let flags = event.modifierFlags.rawValue
        return flags & UInt(side | opposite) != 0
            ? flags & UInt(side) != 0
            : event.modifierFlags.contains(key.flag)
    }

    private func handleChordEvent(_ event: NSEvent, shortcut: TriggerShortcut) {
        switch event.type {
        case .keyDown:
            guard event.keyCode == shortcut.keyCode, !event.isARepeat,
                  TriggerModifiers(event.modifierFlags) == shortcut.modifiers else { return }
            press(shortcut)

        case .keyUp:
            guard event.keyCode == shortcut.keyCode else { return }
            release(shortcut)

        case .flagsChanged:
            // Releasing a required modifier ends a hold even when the
            // primary key is still down.
            guard mode == .hold, !shortcut.modifiers.isEmpty,
                  !TriggerModifiers(event.modifierFlags).isSuperset(of: shortcut.modifiers)
            else { return }
            release(shortcut)

        default:
            break
        }
    }

    private func press(_ shortcut: TriggerShortcut) {
        guard pressedShortcuts.insert(shortcut).inserted else { return }
        switch mode {
        case .hold:
            guard !isActive, onStart?() == true else { return }
            isActive = true
            holdOwner = shortcut

        case .tap:
            if isActive {
                isActive = false
                onStop?()
            } else {
                isActive = onStart?() ?? false
            }
        }
    }

    private func release(_ shortcut: TriggerShortcut) {
        guard pressedShortcuts.remove(shortcut) != nil, holdOwner == shortcut else { return }
        holdOwner = nil
        isActive = false
        onStop?()
    }

    // Match on the initial press. Keep ownership through repeats and release,
    // even if the user releases a chord modifier first.
    func shouldConsume(_ event: NSEvent) -> Bool {
        guard !isSuspended, !SyntheticInputEvent.wasGeneratedByWhisprStream(event) else { return false }
        switch event.type {
        case .keyDown:
            if event.isARepeat { return consumedKeys.contains(event.keyCode) }
            let modifiers = TriggerModifiers(event.modifierFlags)
            guard shortcuts.contains(where: {
                if case .modifier = $0.key { return false }
                return $0.keyCode == event.keyCode && $0.modifiers == modifiers
            }) else { return false }
            consumedKeys.insert(event.keyCode)
            return true
        case .keyUp:
            return consumedKeys.remove(event.keyCode) != nil
        default:
            return false
        }
    }

    private func installTap() -> Bool {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                let original = Unmanaged.passUnretained(event)
                guard let context else { return original }
                let monitor = Unmanaged<HotKeyMonitor>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port = monitor.tap { CGEvent.tapEnable(tap: port, enable: true) }
                    return original
                }
                guard let input = NSEvent(cgEvent: event) else { return original }
                let consume = monitor.shouldConsume(input)
                // Keep audio startup and transcription off the tap callback.
                monitor.enqueueTapEvent(input)
                return consume ? nil : original
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        tapGeneration &+= 1
        tap = port
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func enqueueTapEvent(_ event: NSEvent) {
        let generation = tapGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.tapGeneration == generation else { return }
            self.handle(event)
        }
    }

    deinit { removeMonitors() }

    private func removeMonitors() {
        tapGeneration &+= 1
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        consumedKeys.removeAll()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    /// Prompts for Accessibility on first launch; returns current trust state.
    @discardableResult
    static func ensureAccessibility(prompt: Bool = true) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }
}
