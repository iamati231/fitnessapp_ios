import XCTest

/// Review GE2-01: "Deload anwenden" aenderte ohne Gewichte nichts und sagte auch nichts.
final class DeloadNothingToReduceTests: XCTestCase {

    func testBothDeloadButtonsSayWhenThereWasNothingToReduce() throws {
        for path in ["DashboardView.swift", "FourWeekReviewView.swift"] {
            let source = try UISourceScan.contents(of: path)
            let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func applyDeload()", in: source), path)
            XCTAssertTrue(body.contains("showsNothingToReduce = true"), path)
            XCTAssertTrue(source.contains("isPresented: $showsNothingToReduce"), path)
            XCTAssertTrue(source.contains("deload.nothing.message"), path)
        }
    }

    /// Ein fehlgeschlagener Speicherversuch ist nicht "nichts zu reduzieren".
    func testAFailedSaveIsNotReportedAsNothingToReduce() throws {
        let source = try UISourceScan.contents(of: "FourWeekReviewView.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func applyDeload()", in: source))
        XCTAssertFalse(body.contains("?? 0"), body)
    }
}
