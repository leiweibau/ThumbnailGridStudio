import XCTest
@testable import ThumbnailGridStudio

final class AppResourceBundleTests: XCTestCase {
    func testFindsPackagedImagesAndLocalizations() {
        let bundle = AppResourceBundle.bundle

        XCTAssertNotNil(bundle.url(forResource: "prev_background_dark", withExtension: "png"))
        XCTAssertNotNil(bundle.url(forResource: "prev_background_light", withExtension: "png"))
        XCTAssertNotNil(bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en"))
        XCTAssertNotNil(bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "de"))
    }
}
