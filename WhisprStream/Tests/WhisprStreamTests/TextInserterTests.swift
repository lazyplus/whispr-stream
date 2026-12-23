import XCTest
@testable import WhisprStream

final class TextInserterTests: XCTestCase {
    func testScreenSharingDelivery() {
        for mode in ["send", "fallback", "clipboardChanged", "focusLost"] {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.setString("old", forType: .string)
            var events = [String]()
            var active = true
            let done = expectation(description: mode)
            let transport = TextInserter.Transport(pasteboard: board, pressPaste: { _ in
                XCTAssertEqual(board.string(forType: .string), "你好 Mac")
                events.append("paste")
            }, remoteSession: { _ in
                .init(active: { active }, send: {
                    events.append("send")
                    XCTAssertEqual(board.string(forType: .string), "你好 Mac")
                    if mode == "clipboardChanged" {
                        board.clearContents()
                        board.setString("new", forType: .string)
                    }
                    if mode == "focusLost" { active = false }
                    return mode != "fallback"
                })
            })
            TextInserter.deliver("你好 Mac", insertAtCursor: true, copyToClipboard: false,
                                 transport: transport) { done.fulfill() }
            wait(for: [done], timeout: 4)
            XCTAssertEqual(events, ["send", "fallback"].contains(mode) ? ["send", "paste"] : ["send"])
            XCTAssertEqual(board.string(forType: .string), mode == "clipboardChanged" ? "new" : "old")
        }
    }

    func testScreenSharingUsesRemotePasteKeystroke() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("old", forType: .string)
        var events = [String]()
        let done = expectation(description: "remote paste")
        let transport = TextInserter.Transport(pasteboard: board, pressPaste: { _ in
            events.append("local")
        }, remoteSession: { _ in
            .init(active: { true }, send: { events.append("send"); return true }, paste: {
                XCTAssertEqual(board.string(forType: .string), "hello")
                events.append("remote")
            })
        })
        TextInserter.deliver("hello", insertAtCursor: true, copyToClipboard: false,
                             transport: transport) { done.fulfill() }
        wait(for: [done], timeout: 4)
        XCTAssertEqual(events, ["send", "remote"])
        XCTAssertEqual(board.string(forType: .string), "old")
    }

    func testEmptyTranscriptReleasesDeliveryActivity() {
        var completions = 0
        TextInserter.deliver("", insertAtCursor: true, copyToClipboard: true) {
            completions += 1
        }
        XCTAssertEqual(completions, 1)
    }

    func testDisabledOutputReleasesDeliveryActivity() {
        var completions = 0
        TextInserter.deliver("Transcript", insertAtCursor: false, copyToClipboard: false) {
            completions += 1
        }
        XCTAssertEqual(completions, 1)
    }

    func testEmptyInsertionReleasesDeliveryActivity() {
        var completions = 0
        TextInserter.deliver("Transcript", insertionText: "", insertAtCursor: true, copyToClipboard: false) {
            completions += 1
        }
        XCTAssertEqual(completions, 1)
    }

    func testLiteralShortcutDeliveryWaitsForCursorProbeToSettle() {
        var gate = TranscriptDeliveryGate()
        let shortcut = DeferredTranscriptDelivery(
            text: "Literal Shortcut Output",
            adjustForCursor: false
        )

        XCTAssertNil(
            gate.submit(shortcut, whileContextIsResolving: true)
        )
        XCTAssertEqual(gate.pending, shortcut)
        XCTAssertEqual(gate.takePending(), shortcut)
        XCTAssertNil(gate.pending)
    }

    func testDeliveryWithoutCursorProbeIsImmediate() {
        var gate = TranscriptDeliveryGate()
        let transcript = DeferredTranscriptDelivery(
            text: "Regular transcript",
            adjustForCursor: true
        )

        XCTAssertEqual(
            gate.submit(transcript, whileContextIsResolving: false),
            transcript
        )
        XCTAssertNil(gate.pending)
    }

    func testReadableCursorContextWinsOverStartSnapshot() {
        XCTAssertEqual(
            TextInserter.preferredTextBeforeCursor(
                readableText: "Current text ",
                fallback: "Earlier text "
            ),
            "Current text "
        )
    }

    func testStartSnapshotIsUsedWhenCursorContextBecomesUnreadable() {
        XCTAssertEqual(
            TextInserter.preferredTextBeforeCursor(
                readableText: nil,
                fallback: "Earlier text "
            ),
            "Earlier text "
        )
    }

    func testEmptyReadableContextDoesNotReuseStaleStartSnapshot() {
        XCTAssertEqual(
            TextInserter.preferredTextBeforeCursor(
                readableText: "",
                fallback: "Earlier text "
            ),
            ""
        )
    }

    func testUnknownCursorContextRemainsUnknown() {
        XCTAssertNil(
            TextInserter.preferredTextBeforeCursor(
                readableText: nil,
                fallback: nil
            )
        )
    }

    func testSuccessfulKeyboardCopyCollapsesSelectionBackToCaret() {
        XCTAssertTrue(
            TextInserter.shouldCollapseKeyboardSelection(
                pasteboardChanged: true
            )
        )
    }

    func testUnavailableKeyboardCopyDoesNotAdvanceEmptyLineCaret() {
        XCTAssertFalse(
            TextInserter.shouldCollapseKeyboardSelection(
                pasteboardChanged: false
            )
        )
    }
    func testElectronUsesManualAccessibility() {
        XCTAssertEqual(
            TextInserter.webAccessibilityAttribute(manualSettable: true, enhancedSettable: true),
            TextInserter.manualAccessibilityAttribute
        )
    }

    func testChromiumFallsBackToEnhancedUserInterface() {
        // Chrome and the ChatGPT desktop app report AXManualAccessibility as
        // unsupported; without this fallback their composer is never found.
        XCTAssertEqual(
            TextInserter.webAccessibilityAttribute(manualSettable: false, enhancedSettable: true),
            TextInserter.enhancedUserInterfaceAttribute
        )
    }

    func testNoWebAccessibilitySwitchWhenNeitherIsSettable() {
        XCTAssertNil(TextInserter.webAccessibilityAttribute(manualSettable: false, enhancedSettable: false))
    }

    private func privatePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("WhisprStreamTests.\(UUID().uuidString)"))
    }

    func testInsertionWritesThePasteboardOnceAndKeepsWhatWasPasted() {
        let pasteboard = privatePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("previous", forType: .string)
        let before = pasteboard.changeCount
        var pastes = 0
        let delivered = expectation(description: "delivered")
        TextInserter.deliver(
            "Hello world", insertionText: " Hello world", insertAtCursor: true, copyToClipboard: true,
            transport: .init(pasteboard: pasteboard, pressPaste: { _ in pastes += 1 })
        ) { delivered.fulfill() }
        wait(for: [delivered], timeout: 3)
        XCTAssertEqual(pastes, 1)
        XCTAssertEqual(pasteboard.changeCount - before, 1, "clipboard history must see one entry")
        XCTAssertEqual(pasteboard.string(forType: .string), " Hello world")
    }

    func testRetainedInsertionCompletesOnlyAfterThePasteSettles() {
        let pasteboard = privatePasteboard()
        defer { pasteboard.releaseGlobally() }
        var pastedAt: Date?
        var completedAt: Date?
        let delivered = expectation(description: "delivered")
        TextInserter.deliver(
            "Hello world", insertionText: "Hello world ", insertAtCursor: true, copyToClipboard: true,
            transport: .init(pasteboard: pasteboard, pressPaste: { _ in pastedAt = Date() })
        ) {
            completedAt = Date()
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 3)
        let pasted = try? XCTUnwrap(pastedAt)
        let completed = try? XCTUnwrap(completedAt)
        XCTAssertNotNil(pasted)
        XCTAssertNotNil(completed)
        if let pasted, let completed {
            // A cursor probe started on completion must not clear the
            // pasteboard while the destination is still reading the paste.
            XCTAssertGreaterThanOrEqual(completed.timeIntervalSince(pasted),
                                        TextInserter.pasteSettleDelay - 0.05)
        }
    }

    func testInsertionRestoresThePreviousClipboardWhenRetentionIsOff() {
        let pasteboard = privatePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("previous", forType: .string)
        let before = pasteboard.changeCount
        let delivered = expectation(description: "delivered")
        TextInserter.deliver(
            "Hello world", insertionText: "Hello world ", insertAtCursor: true, copyToClipboard: false,
            transport: .init(pasteboard: pasteboard, pressPaste: { _ in })
        ) { delivered.fulfill() }
        wait(for: [delivered], timeout: 3)
        XCTAssertEqual(pasteboard.changeCount - before, 2, "one write for the paste, one restore")
        XCTAssertEqual(pasteboard.string(forType: .string), "previous")
    }
}
