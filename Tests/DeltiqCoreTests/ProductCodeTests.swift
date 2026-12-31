import XCTest
@testable import DeltiqCore

/// Review AN1-08: Ein gescannter Strichcode findet den schon importierten Eintrag wieder.
final class ProductCodeTests: XCTestCase {
    func testLeadingZerosDoNotMatter() {
        XCTAssertEqual(ProductCode.normalized("0012345678905"), "12345678905")
        XCTAssertEqual(ProductCode.normalized("012345678905"), "12345678905")
        XCTAssertEqual(ProductCode.normalized(" 4000000000000\n"), "4000000000000")
    }

    func testAnythingElseIsNoProductCode() {
        XCTAssertNil(ProductCode.normalized(""))
        XCTAssertNil(ProductCode.normalized("0000"))
        XCTAssertNil(ProductCode.normalized("3F2504E0-4F89-11D3-9A0C-0305E82C3301"))
    }
}
