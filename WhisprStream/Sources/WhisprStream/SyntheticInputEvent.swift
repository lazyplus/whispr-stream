import AppKit

/// Tags keyboard events emitted by WhisprStream itself. The global shortcut
/// monitor receives CGEvents posted by this process just like physical input;
/// without a marker, a user-selected shortcut such as Command-V can trigger a
/// second dictation while the app is inserting the first transcript.
enum SyntheticInputEvent {
    private static let marker: Int64 = 0x5748_4953_5052_5354 // "WHISPRST"

    static func mark(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
    }

    static func wasGeneratedByWhisprStream(_ event: NSEvent) -> Bool {
        guard let cgEvent = event.cgEvent else { return false }
        return wasGeneratedByWhisprStream(cgEvent)
    }

    static func wasGeneratedByWhisprStream(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}
