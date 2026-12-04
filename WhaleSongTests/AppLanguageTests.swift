import XCTest
@testable import WhaleSong

final class AppLanguageTests: XCTestCase {
    override func tearDown() {
        AppLanguage.reset()
        super.tearDown()
    }

    /// 只看 App 自己的持久化域：`UserDefaults.standard` 会回落到系统全局的 AppleLanguages
    private var appDomainAppleLanguages: [String]? {
        let domain = Bundle.main.bundleIdentifier ?? "local.whalesong"
        return UserDefaults.standard.persistentDomain(forName: domain)?["AppleLanguages"] as? [String]
    }

    func testLanguageCodes() {
        XCTAssertNil(AppLanguage.system.languageCode)
        XCTAssertEqual(AppLanguage.chinese.languageCode, "zh-Hans")
        XCTAssertEqual(AppLanguage.traditionalChinese.languageCode, "zh-Hant")
        XCTAssertEqual(AppLanguage.japanese.languageCode, "ja")
        XCTAssertEqual(AppLanguage.german.languageCode, "de")
        XCTAssertEqual(AppLanguage.french.languageCode, "fr")
        XCTAssertEqual(AppLanguage.spanish.languageCode, "es")
        XCTAssertEqual(AppLanguage.korean.languageCode, "ko")
        XCTAssertEqual(AppLanguage.english.languageCode, "en")
    }

    func testDefaultIsFollowSystem() {
        AppLanguage.reset()
        XCTAssertEqual(AppLanguage.stored, .system)
        XCTAssertNil(appDomainAppleLanguages)
    }

    func testSelectingEnglishWritesAppleLanguages() {
        AppLanguage.select(.english)
        XCTAssertEqual(AppLanguage.stored, .english)
        XCTAssertEqual(appDomainAppleLanguages, ["en"])
    }

    func testSelectingChineseWritesAppleLanguages() {
        AppLanguage.select(.chinese)
        XCTAssertEqual(AppLanguage.stored, .chinese)
        XCTAssertEqual(appDomainAppleLanguages, ["zh-Hans"])
    }

    func testSelectingTraditionalChineseWritesAppleLanguages() {
        AppLanguage.select(.traditionalChinese)
        XCTAssertEqual(AppLanguage.stored, .traditionalChinese)
        XCTAssertEqual(appDomainAppleLanguages, ["zh-Hant"])
    }

    func testSelectingJapaneseWritesAppleLanguages() {
        AppLanguage.select(.japanese)
        XCTAssertEqual(AppLanguage.stored, .japanese)
        XCTAssertEqual(appDomainAppleLanguages, ["ja"])
    }

    func testSelectingGermanWritesAppleLanguages() {
        AppLanguage.select(.german)
        XCTAssertEqual(AppLanguage.stored, .german)
        XCTAssertEqual(appDomainAppleLanguages, ["de"])
    }

    func testSelectingFrenchWritesAppleLanguages() {
        AppLanguage.select(.french)
        XCTAssertEqual(AppLanguage.stored, .french)
        XCTAssertEqual(appDomainAppleLanguages, ["fr"])
    }

    func testSelectingSpanishWritesAppleLanguages() {
        AppLanguage.select(.spanish)
        XCTAssertEqual(AppLanguage.stored, .spanish)
        XCTAssertEqual(appDomainAppleLanguages, ["es"])
    }

    func testSelectingKoreanWritesAppleLanguages() {
        AppLanguage.select(.korean)
        XCTAssertEqual(AppLanguage.stored, .korean)
        XCTAssertEqual(appDomainAppleLanguages, ["ko"])
    }

    func testSelectingSystemRemovesOverride() {
        AppLanguage.select(.english)
        XCTAssertNotNil(UserDefaults.standard.stringArray(forKey: AppLanguage.appleLanguagesKey))

        AppLanguage.select(.system)
        XCTAssertEqual(AppLanguage.stored, .system)
        XCTAssertNil(appDomainAppleLanguages)
    }

    func testAllCasesHaveDistinctTitles() {
        let titles = AppLanguage.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, AppLanguage.allCases.count)
    }
}
