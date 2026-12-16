import AppKit
import IOKit.hidsystem
import XCTest
@testable import WhisprStream

final class HotKeyMonitorTests: XCTestCase {
    func testRejectedTapStartRetriesOnNextPressWithoutStopping() throws {
        let monitor = HotKeyMonitor(key: .rightOption, mode: .tap)
        var attempts = 0
        var stops = 0
        monitor.onStart = {
            attempts += 1
            return attempts > 1
        }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))
        monitor.handle(try optionEvent(isDown: true))

        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(stops, 0)
    }

    func testRejectedHoldStartDoesNotStopOnRelease() throws {
        let monitor = HotKeyMonitor(key: .rightOption, mode: .hold)
        var stops = 0
        monitor.onStart = { false }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))

        XCTAssertEqual(stops, 0)
    }

    func testExternalTimeoutMakesNextTapStartImmediately() throws {
        let monitor = HotKeyMonitor(key: .rightOption, mode: .tap)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))
        XCTAssertEqual(starts, 1)

        monitor.cancelActiveDictation()

        monitor.handle(try optionEvent(isDown: true))
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 0)
    }

    func testExternalTimeoutSuppressesLaterHoldRelease() throws {
        let monitor = HotKeyMonitor(key: .rightOption, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.cancelActiveDictation()
        monitor.handle(try optionEvent(isDown: false))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 0)
    }

    func testLegacyRightOptionHoldStartsAndStopsOnEdges() throws {
        let monitor = HotKeyMonitor(shortcut: .modifierOnly(.rightOption), mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    func testLegacyModifierTapAlternatesOnlyOnPressEdges() throws {
        let monitor = HotKeyMonitor(shortcut: .modifierOnly(.rightOption), mode: .tap)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))
        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    func testCustomChordHoldMatchesExactModifiers() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    func testCustomChordTapOnlyTogglesOnKeyDown() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .tap)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    func testCustomChordRejectsMissingExtraAndCapsLockModifiers() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        monitor.onStart = { starts += 1; return true }

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option]))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift, .command]
        ))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift, .capsLock]
        ))

        XCTAssertEqual(starts, 1)
    }

    func testRepeatedChordKeyDownDoesNotDuplicateStart() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        monitor.onStart = { starts += 1; return true }

        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift],
            isARepeat: false
        ))
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift],
            isARepeat: true
        ))

        XCTAssertEqual(starts, 1)
    }

    func testReleasingRequiredModifierStopsHoldOnlyOnce() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))
        monitor.handle(try modifierFlagsEvent(
            modifiers: [.control, .shift],
            keyCode: TriggerKey.leftOption.keyCode
        ))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: [.control, .shift]))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    func testExtraModifierPressedAfterActivationDoesNotStopHold() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var stops = 0
        monitor.onStart = { true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift]
        ))
        monitor.handle(try modifierFlagsEvent(
            modifiers: [.control, .option, .shift, .command],
            keyCode: TriggerKey.rightCommand.keyCode
        ))
        XCTAssertEqual(stops, 0)

        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))
        XCTAssertEqual(stops, 1)
    }

    func testUnmodifiedF12WorksAsHoldAndTapShortcut() throws {
        let shortcut = TriggerShortcut(
            keyCode: 111,
            modifiers: [],
            key: .function(number: 12)
        )
        let hold = HotKeyMonitor(shortcut: shortcut, mode: .hold)
        var holdStarts = 0
        var holdStops = 0
        hold.onStart = { holdStarts += 1; return true }
        hold.onStop = { holdStops += 1 }
        hold.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 111))
        hold.handle(try primaryEvent(type: .keyUp, modifiers: [], keyCode: 111))
        XCTAssertEqual(holdStarts, 1)
        XCTAssertEqual(holdStops, 1)

        let tap = HotKeyMonitor(shortcut: shortcut, mode: .tap)
        var tapStarts = 0
        var tapStops = 0
        tap.onStart = { tapStarts += 1; return true }
        tap.onStop = { tapStops += 1 }
        tap.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 111))
        tap.handle(try primaryEvent(type: .keyUp, modifiers: [], keyCode: 111))
        tap.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 111))
        XCTAssertEqual(tapStarts, 1)
        XCTAssertEqual(tapStops, 1)
    }

    func testEscapeTapConsumesOnlyAcceptedPressAndMatchingEvents() {
        let tap = DictationKeyTap()
        var canCancel = false
        var requests = 0
        tap.onEscape = { requests += 1; return canCancel }

        XCTAssertFalse(tap.consumeEscape(type: .keyDown, isRepeat: false))
        canCancel = true
        XCTAssertFalse(tap.consumeEscape(type: .keyDown, isRepeat: true))
        XCTAssertFalse(tap.consumeEscape(type: .keyUp, isRepeat: false))

        XCTAssertTrue(tap.consumeEscape(type: .keyDown, isRepeat: false))
        canCancel = false
        XCTAssertTrue(tap.consumeEscape(type: .keyDown, isRepeat: true))
        XCTAssertTrue(tap.consumeEscape(type: .keyUp, isRepeat: false))
        XCTAssertFalse(tap.consumeEscape(type: .keyDown, isRepeat: false))
        XCTAssertEqual(requests, 3)
    }

    func testEscapeCancelIsSeparateFromTriggerRelease() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var stops = 0
        var cancels = 0
        monitor.onStart = { true }
        monitor.onStop = { stops += 1 }
        monitor.onCancel = {
            cancels += 1
            monitor.cancelActiveDictation()
        }
        defer { monitor.onCancel = nil }

        let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift]
        let escape = try primaryEvent(type: .keyDown, modifiers: modifiers, keyCode: 53)
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: modifiers))
        monitor.handle(escape)
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: modifiers))
        XCTAssertEqual(cancels, 1)
        XCTAssertEqual(stops, 0)

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: modifiers))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: modifiers))
        XCTAssertEqual(stops, 1)
        monitor.handle(escape)
        monitor.handle(try primaryEvent(
            type: .keyDown, modifiers: modifiers, keyCode: 53, isARepeat: true
        ))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: modifiers, keyCode: 53))
        XCTAssertEqual(cancels, 2)
    }

    func testCustomCancelShortcutMatchesModifiersInBothActivationModes() throws {
        let cancel = TriggerShortcut(keyCode: 111, modifiers: [.control], key: .function(number: 12))
        for mode in [ActivationMode.hold, .tap] {
            let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: mode, cancelShortcut: cancel)
            var starts = 0
            var stops = 0
            var cancels = 0
            monitor.onStart = { starts += 1; return true }
            monitor.onStop = { stops += 1 }
            monitor.onCancel = { [weak monitor] in
                cancels += 1
                monitor?.cancelActiveDictation()
            }

            let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift]
            monitor.handle(try primaryEvent(type: .keyDown, modifiers: modifiers))
            if mode == .tap {
                monitor.handle(try primaryEvent(type: .keyUp, modifiers: modifiers))
            }
            monitor.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 53))
            monitor.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: cancel.keyCode))
            XCTAssertEqual(cancels, 0)
            let cancelModifiers: NSEvent.ModifierFlags = mode == .hold ? modifiers : [.control]
            monitor.handle(try primaryEvent(type: .keyDown, modifiers: cancelModifiers, keyCode: cancel.keyCode))
            monitor.handle(try primaryEvent(type: .keyUp, modifiers: modifiers))
            XCTAssertEqual(cancels, 1)
            XCTAssertEqual(stops, 0)
            monitor.handle(try primaryEvent(type: .keyDown, modifiers: modifiers))
            XCTAssertEqual(starts, 2)
        }
    }

    func testModifierOnlyCancelShortcutFiresOnPress() throws {
        let key = TriggerKey.rightControl
        let monitor = HotKeyMonitor(
            shortcut: semicolonShortcut, mode: .tap, cancelShortcut: .modifierOnly(key)
        )
        var cancels = 0
        monitor.onCancel = { cancels += 1 }
        monitor.handle(try modifierFlagsEvent(modifiers: key.flag, keyCode: key.keyCode))
        monitor.handle(try modifierFlagsEvent(modifiers: [], keyCode: key.keyCode))
        XCTAssertEqual(cancels, 1)
    }

    func testChordTimeoutSuppressesLaterHoldRelease() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var stops = 0
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))
        monitor.cancelActiveDictation()
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))

        XCTAssertEqual(stops, 0)
    }

    func testChordTimeoutAllowsNextTapAfterPhysicalRelease() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .tap)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift]
        ))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: []))
        monitor.cancelActiveDictation()
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift]
        ))

        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 0)
    }

    func testUnrelatedEventsDoNotChangeMonitorState() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.command],
            keyCode: 40,
            characters: "k"
        ))
        monitor.handle(try primaryEvent(
            type: .keyUp,
            modifiers: [],
            keyCode: 40,
            characters: "k"
        ))
        monitor.handle(try modifierFlagsEvent(
            modifiers: [.option],
            keyCode: TriggerKey.rightOption.keyCode
        ))

        XCTAssertEqual(starts, 0)
        XCTAssertEqual(stops, 0)
    }

    func testWhisprGeneratedEventsCannotTriggerMatchingShortcut() throws {
        let shortcut = TriggerShortcut(
            keyCode: 9,
            modifiers: [.command],
            key: .printable(fallbackLabel: "V")
        )
        let monitor = HotKeyMonitor(shortcut: shortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try markedEvent(type: .keyDown, keyCode: 9, flags: .maskCommand))
        monitor.handle(try markedEvent(type: .keyUp, keyCode: 9, flags: .maskCommand))

        XCTAssertEqual(starts, 0)
        XCTAssertEqual(stops, 0)
    }

    func testInitialRecorderStateKeepsMonitorSuspendedUntilCaptureEnds() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        monitor.onStart = { starts += 1; return true }

        monitor.setSuspendedForShortcutCapture(true)
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift]
        ))
        XCTAssertEqual(starts, 0)

        monitor.setSuspendedForShortcutCapture(false)
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift]
        ))
        XCTAssertEqual(starts, 1)
        monitor.stop()
    }

    func testRebindEndsActiveDictationExactlyOnce() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.control, .option, .shift]
        ))
        monitor.rebind(
            shortcut: TriggerShortcut(
                keyCode: 40,
                modifiers: [.command],
                key: .printable(fallbackLabel: "K")
            ),
            mode: .hold
        )
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)

        monitor.handle(try primaryEvent(
            type: .keyUp,
            modifiers: [],
            keyCode: semicolonShortcut.keyCode
        ))
        XCTAssertEqual(stops, 1)
    }

    func testSuspendStopsOnceIgnoresEventsAndResumeUsesReboundShortcut() throws {
        let monitor = HotKeyMonitor(shortcut: semicolonShortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))
        monitor.suspend()
        monitor.suspend()
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control, .option, .shift]))

        let rebound = TriggerShortcut(
            keyCode: 40,
            modifiers: [.command],
            key: .printable(fallbackLabel: "K")
        )
        monitor.rebind(shortcut: rebound, mode: .hold)
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.command],
            keyCode: rebound.keyCode,
            characters: "k"
        ))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)

        monitor.resume()
        monitor.handle(try primaryEvent(
            type: .keyDown,
            modifiers: [.command],
            keyCode: rebound.keyCode,
            characters: "k"
        ))
        monitor.handle(try primaryEvent(
            type: .keyUp,
            modifiers: [],
            keyCode: rebound.keyCode,
            characters: "k"
        ))
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 2)
    }

    func testHoldReleaseBelongsToStartingChord() throws {
        let alternate = TriggerShortcut(keyCode: 111, modifiers: [.control], key: .function(number: 12))
        let monitor = HotKeyMonitor(shortcuts: [semicolonShortcut, alternate], mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift]
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: modifiers))
        monitor.handle(try modifierFlagsEvent(modifiers: [.control], keyCode: 56))
        XCTAssertEqual(stops, 1)

        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.control], keyCode: alternate.keyCode))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: [.control]))
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 1)

        // Press and release the other binding while the alternate owns the hold.
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: modifiers))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: modifiers))
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 1)
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: [.control], keyCode: alternate.keyCode))
        XCTAssertEqual(stops, 2)
    }

    func testReleasingRightOptionWhileLeftOptionIsDownEndsItsHold() throws {
        let right = TriggerShortcut.modifierOnly(.rightOption)
        let left = TriggerShortcut.modifierOnly(.leftOption)
        let monitor = HotKeyMonitor(shortcuts: [right, left], mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        let rightSide = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK))
        let leftSide = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK))
        monitor.handle(try modifierFlagsEvent(modifiers: [.option, rightSide], keyCode: right.keyCode))
        monitor.handle(try modifierFlagsEvent(modifiers: [.option, rightSide, leftSide], keyCode: left.keyCode))
        monitor.handle(try modifierFlagsEvent(modifiers: [.option, leftSide], keyCode: right.keyCode))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)

        monitor.handle(try modifierFlagsEvent(modifiers: [], keyCode: left.keyCode))
        monitor.handle(try modifierFlagsEvent(modifiers: [.option, leftSide], keyCode: left.keyCode))
        XCTAssertEqual(starts, 2)
    }

    func testAlternateRecordingChordDoesNotBecomeCancelWhileHolding() throws {
        let alternate = TriggerShortcut(keyCode: 111, modifiers: [.option], key: .function(number: 12))
        let cancel = TriggerShortcut(keyCode: 111, modifiers: [], key: .function(number: 12))
        let monitor = HotKeyMonitor(
            shortcuts: [.modifierOnly(.rightOption), alternate], mode: .hold, cancelShortcut: cancel
        )
        var stops = 0
        var cancels = 0
        monitor.onStart = { true }
        monitor.onStop = { stops += 1 }
        monitor.onCancel = { cancels += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [.option], keyCode: alternate.keyCode))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: [.option], keyCode: alternate.keyCode))
        XCTAssertEqual(stops, 0)
        XCTAssertEqual(cancels, 0)

        monitor.handle(try optionEvent(isDown: false))
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: cancel.keyCode))
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(cancels, 1)
    }

    func testTapCanStartWithOneShortcutAndStopWithAnother() throws {
        let alternate = TriggerShortcut(keyCode: 111, modifiers: [], key: .function(number: 12))
        let monitor = HotKeyMonitor(shortcuts: [.modifierOnly(.rightOption), alternate], mode: .tap)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.handle(try optionEvent(isDown: true))
        monitor.handle(try optionEvent(isDown: false))
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: alternate.keyCode))
        monitor.handle(try primaryEvent(type: .keyDown, modifiers: [], keyCode: alternate.keyCode, isARepeat: true))
        monitor.handle(try primaryEvent(type: .keyUp, modifiers: [], keyCode: alternate.keyCode))

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    private func optionEvent(isDown: Bool) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: isDown ? .option : [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: TriggerKey.rightOption.keyCode
        ))
    }

    func testConsumeBareF10ThroughRelease() throws {
        let shortcut = TriggerShortcut(keyCode: 109, modifiers: [], key: .function(number: 10))
        let monitor = HotKeyMonitor(shortcut: shortcut, mode: .hold)
        var actions = [String]()
        monitor.onStart = { actions.append("start"); return true }
        monitor.onStop = { actions.append("stop") }
        XCTAssertFalse(monitor.shouldConsume(try primaryEvent(type: .keyDown, modifiers: .shift, keyCode: 109)))
        XCTAssertFalse(monitor.shouldConsume(try primaryEvent(type: .keyUp, modifiers: [], keyCode: 109)))
        XCTAssertFalse(monitor.shouldConsume(try markedEvent(type: .keyDown, keyCode: 109, flags: [])))
        XCTAssertFalse(monitor.shouldConsume(try primaryEvent(type: .keyDown, modifiers: [])))
        for event in [
            try primaryEvent(type: .keyDown, modifiers: .function, keyCode: 109),
            try primaryEvent(type: .keyDown, modifiers: .function, keyCode: 109, isARepeat: true),
            try primaryEvent(type: .keyUp, modifiers: .shift, keyCode: 109)
        ] {
            XCTAssertTrue(monitor.shouldConsume(event))
            monitor.handle(event)
        }
        XCTAssertEqual(actions, ["start", "stop"])
        monitor.suspend()
        XCTAssertFalse(monitor.shouldConsume(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 109)))
    }

    func testEnqueuedTapEventsDeliverUntilGenerationChanges() throws {
        let shortcut = TriggerShortcut(keyCode: 109, modifiers: [], key: .function(number: 10))
        let monitor = HotKeyMonitor(shortcut: shortcut, mode: .hold)
        var starts = 0
        var stops = 0
        monitor.onStart = { starts += 1; return true }
        monitor.onStop = { stops += 1 }

        monitor.enqueueTapEvent(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 109))
        monitor.enqueueTapEvent(try primaryEvent(type: .keyUp, modifiers: [], keyCode: 109))

        let delivered = expectation(description: "queued tap events delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)

        monitor.enqueueTapEvent(try primaryEvent(type: .keyDown, modifiers: [], keyCode: 109))
        monitor.stop()

        let dropped = expectation(description: "stale tap event dropped after stop")
        DispatchQueue.main.async { dropped.fulfill() }
        wait(for: [dropped], timeout: 1)

        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
    }

    private var semicolonShortcut: TriggerShortcut {
        TriggerShortcut(
            keyCode: 41,
            modifiers: [.control, .option, .shift],
            key: .printable(fallbackLabel: ";")
        )
    }

    private func primaryEvent(
        type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16? = nil,
        characters: String = ";",
        isARepeat: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isARepeat,
            keyCode: keyCode ?? semicolonShortcut.keyCode
        ))
    }

    private func modifierFlagsEvent(
        modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    private func markedEvent(
        type: CGEventType,
        keyCode: CGKeyCode,
        flags: CGEventFlags
    ) throws -> NSEvent {
        let source = try XCTUnwrap(CGEventSource(stateID: .privateState))
        let event = try XCTUnwrap(CGEvent(
            keyboardEventSource: source,
            virtualKey: keyCode,
            keyDown: type == .keyDown
        ))
        event.flags = flags
        SyntheticInputEvent.mark(event)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }
}
