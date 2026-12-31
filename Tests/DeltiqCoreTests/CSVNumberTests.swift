import XCTest
import DeltiqCore

/// Review DA-03: Zahlen aus einer bearbeiteten Datei duerfen die App nicht zum
/// Absturz bringen (`Int(...)` auf `inf` oder `1e30` bricht ab).
final class CSVNumberTests: XCTestCase {

    private func row(_ value: String) -> CSVRow {
        CSVRow(lineNumber: 2, fields: ["v": value])
    }

    func testNonFiniteAndAbsurdNumbersCountAsMissing() {
        for value in ["inf", "-inf", "infinity", "nan", "1e30", "-1e30", "1e999", "1000000001"] {
            XCTAssertNil(row(value).double("v"), value)
        }
        for value in ["1000000001", "-1000000001", "9223372036854775807", "-9223372036854775808"] {
            XCTAssertNil(row(value).int("v"), value)
        }
    }

    func testOrdinaryNumbersStillParse() {
        XCTAssertEqual(row("72.5").double("v"), 72.5)
        XCTAssertEqual(row("-12").double("v"), -12)
        XCTAssertEqual(row("2500000.25").double("v"), 2_500_000.25)
        XCTAssertEqual(row("0").int("v"), 0)
        XCTAssertEqual(row("-7").int("v"), -7)
        XCTAssertNil(row("").double("v"))
        XCTAssertNil(row("").int("v"))
        XCTAssertNil(row("12.5").int("v"))
    }
}
