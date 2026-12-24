import XCTest
@testable import WhisprStream

@MainActor
final class FirstPreviewSettingsTests: XCTestCase {
    func testDefaultAndPersistence() {
        let suite = "WhisprStreamTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        XCTAssertEqual(settings.firstPreviewMS, 1000)
        settings.firstPreviewMS = 1700
        XCTAssertEqual(Settings(defaults: defaults).firstPreviewMS, 1700)
        defaults.set(-1, forKey: "firstPreviewMS")
        XCTAssertEqual(Settings(defaults: defaults).firstPreviewMS, 1000)
    }
}
