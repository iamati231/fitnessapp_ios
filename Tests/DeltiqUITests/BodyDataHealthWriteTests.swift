import XCTest

/// Review ES-21: ein im Koerperdaten-Editor erfasstes Gewicht geht auch nach Apple Health.
final class BodyDataHealthWriteTests: XCTestCase {
    func testANewWeightIsWrittenToHealthOnlyAfterTheSaveSucceeded() throws {
        let source = try UISourceScan.code(of: "Settings/BodyDataEditorView.swift")
        let save = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func save()", in: source))
        let failure = try XCTUnwrap(save.range(of: "saveErrorMessage = "))
        let write = try XCTUnwrap(save.range(of: "saveMeasurement("))
        XCTAssertLessThan(failure.upperBound, write.lowerBound)
        XCTAssertTrue(save.contains("let measurement = insertedMeasurement"))
        // Reine Gewichtseingabe: keine geschaetzten Werte nach Health.
        XCTAssertTrue(save.contains("bodyFatPct: nil, fatFreeMassKg: nil"))
    }
}
