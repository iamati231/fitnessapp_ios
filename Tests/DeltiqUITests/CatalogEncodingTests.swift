import XCTest

/// App-Review UI2-10: doppelt kodierte Zeichen im Katalog erscheinen in der App als Zeichensalat.
final class CatalogEncodingTests: XCTestCase {
    func testNoDoubleEncodedCharactersInTheCatalog() throws {
        let catalog = try UISourceScan.contents(of: "Resources/Localizable.xcstrings")
        for marker in ["ðŸ", "Ã¤", "Ã¶", "Ã¼", "â€"] {
            XCTAssertFalse(catalog.contains(marker), marker)
        }
    }
}
