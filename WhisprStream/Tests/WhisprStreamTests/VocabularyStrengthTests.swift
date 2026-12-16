import XCTest
@testable import WhisprStream

@MainActor
final class VocabularyStrengthTests: XCTestCase {
    func testPersistenceAndFallback() {
        let suite = "WhisprStreamTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        XCTAssertFalse(settings.cohereBeamSearch)
        settings.cohereBeamSearch = true
        XCTAssertTrue(Settings(defaults: defaults).cohereBeamSearch)
        settings.cohereBeamSearch = false
        XCTAssertFalse(Settings(defaults: defaults).cohereBeamSearch)
        XCTAssertEqual(settings.vocabularyStrength, .conservative)
        for level in [Settings.VocabularyStrength.balanced, .strong, .conservative] {
            settings.vocabularyStrength = level
            XCTAssertEqual(Settings(defaults: defaults).vocabularyStrength, level)
        }
        defaults.set("invalid", forKey: "cohereVocabularyStrength")
        XCTAssertEqual(Settings(defaults: defaults).vocabularyStrength, .conservative)
    }
}
