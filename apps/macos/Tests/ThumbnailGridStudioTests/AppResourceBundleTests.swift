import XCTest
@testable import ThumbnailGridStudio
@testable import ThumbnailGridStudioLocalization

final class AppResourceBundleTests: XCTestCase {
    func testFindsPackagedImages() {
        let bundle = AppResourceBundle.bundle

        XCTAssertNotNil(bundle.url(forResource: "prev_background_dark", withExtension: "png"))
        XCTAssertNotNil(bundle.url(forResource: "prev_background_light", withExtension: "png"))
    }

    func testAllLanguagesHaveMatchingKeysAndFormatArguments() throws {
        let languages = ["ar", "bn", "de", "en", "es", "fr", "hi", "ja", "ko", "pt", "ru", "tr", "zh-hans"]
        XCTAssertEqual(Set(Localization.availableLanguages.map { $0.lowercased() }), Set(languages))
        let reference = try translations(for: "en")

        for language in Localization.availableLanguages {
            let values = try translations(for: language)
            XCTAssertEqual(Set(values.keys), Set(reference.keys), language)
            let localization = Localization(preferredLanguages: [language])
            XCTAssertEqual(localization.language.lowercased(), language.lowercased())

            for (key, translation) in values {
                XCTAssertFalse(translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language): \(key)")
                XCTAssertEqual(localization.text(key), translation, "\(language): \(key)")
                if let original = reference[key] {
                    XCTAssertEqual(formatArguments(in: translation), formatArguments(in: original), "\(language): \(key)")
                }
            }
        }
    }

    func testRegionalLanguageSelectionAndArabicMirroring() {
        let chinese = Localization(preferredLanguages: ["zh_CN"])
        XCTAssertEqual(chinese.language.lowercased(), "zh-hans")
        XCTAssertEqual(chinese.text("cli.help.usage"), "用法：")
        let unsupported = Localization(preferredLanguages: ["sv-SE"])
        XCTAssertEqual(unsupported.language, "en")
        XCTAssertEqual(unsupported.text("cli.help.usage"), "Usage:")

        let arabic = Localization(preferredLanguages: ["ar-SA"])
        XCTAssertTrue(arabic.isRightToLeft)
        let bounds = CGRect(x: 10, y: 0, width: 400, height: 100)
        let tile = CGRect(x: 30, y: 15, width: 120, height: 60)
        let rtl = ContactSheetDirection(isRightToLeft: arabic.isRightToLeft)
        XCTAssertEqual(rtl.position(tile, in: bounds), CGRect(x: 270, y: 15, width: 120, height: 60))
        XCTAssertEqual(rtl.textStyle().baseWritingDirection, .rightToLeft)
        let ltr = ContactSheetDirection(isRightToLeft: chinese.isRightToLeft)
        XCTAssertEqual(ltr.position(tile, in: bounds), tile)
    }

    private func translations(for language: String) throws -> [String: String] {
        let url = try XCTUnwrap(Localization.resources.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
        let data = try Data(contentsOf: url)
        let table = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(table as? [String: String])
    }

    private func formatArguments(in text: String) -> [Int: [String]] {
        let pattern = /%(?:([1-9][0-9]*)\$)?(?:\.[0-9]+)?([@df])/
        var arguments: [Int: [String]] = [:]
        for (index, match) in text.matches(of: pattern).enumerated() {
            let position = (match.1.flatMap { Int($0) }) ?? index + 1
            arguments[position, default: []].append(String(match.2))
        }
        return arguments
    }
}
