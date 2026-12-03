import XCTest
@testable import WhaleSong

final class AudioFormatSupportTests: XCTestCase {
    func testFallbackKeepsBaselineAndExcludesOgg() {
        XCTAssertTrue(AudioFormatSupport.fallbackExtensions.contains("mp3"))
        XCTAssertTrue(AudioFormatSupport.fallbackExtensions.contains("flac"))
        XCTAssertFalse(AudioFormatSupport.fallbackExtensions.contains("ogg"))
    }

    func testSupportedExtensionsAlwaysIncludeFallback() {
        XCTAssertTrue(AudioFormatSupport.supportedExtensions.isSuperset(of: AudioFormatSupport.fallbackExtensions))
    }

    func testRefreshReturnsFallbackOrSystemFormats() {
        let formats = AudioFormatSupport.refresh()
        XCTAssertTrue(formats.isSuperset(of: AudioFormatSupport.fallbackExtensions))
    }
}
