import AppKit
import Carbon.HIToolbox

/// Consumes Escape when it cancels dictation and ⌥S while recording.
final class DictationKeyTap {
    var onToggle: (() -> Void)?
    var onEscape: (() -> Bool)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// The keyUp matching a swallowed keyDown must be swallowed too, even if
    /// Option was released first.
    private var isSwallowingKeyUp = false
    private var isSwallowingEscape = false
    private var isSourceToggleEnabled = false

    deinit {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
    }

    func start() {
        if tap == nil { install() }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    func setSourceToggleEnabled(_ enabled: Bool) {
        isSourceToggleEnabled = enabled
        if enabled { start() }
        if !enabled { isSwallowingKeyUp = false }
    }

    /// Consume the full press even if cancellation has already ended dictation.
    func consumeEscape(type: CGEventType, isRepeat: Bool) -> Bool {
        if type == .keyUp {
            let consumed = isSwallowingEscape
            isSwallowingEscape = false
            return consumed
        }
        if !isRepeat { isSwallowingEscape = onEscape?() ?? false }
        return isSwallowingEscape
    }

    private func install() {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<DictationKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
                return owner.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.write("dictation key tap unavailable (Accessibility not granted?)")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .keyDown, .keyUp:
            break
        default:
            return Unmanaged.passUnretained(event)
        }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == Int64(kVK_Escape), !SyntheticInputEvent.wasGeneratedByWhisprStream(event) {
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            return consumeEscape(type: type, isRepeat: isRepeat) ? nil : Unmanaged.passUnretained(event)
        }
        guard isSourceToggleEnabled, keyCode == Int64(kVK_ANSI_S)
        else { return Unmanaged.passUnretained(event) }

        if type == .keyUp {
            guard isSwallowingKeyUp else { return Unmanaged.passUnretained(event) }
            isSwallowingKeyUp = false
            return nil
        }

        let flags = event.flags
        guard flags.contains(.maskAlternate),
              !flags.contains(.maskCommand),
              !flags.contains(.maskControl)
        else { return Unmanaged.passUnretained(event) }

        isSwallowingKeyUp = true
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            DispatchQueue.main.async { [weak self] in self?.onToggle?() }
        }
        return nil
    }
}
