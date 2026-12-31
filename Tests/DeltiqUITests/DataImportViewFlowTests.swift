import XCTest

/// Review ES-14 und ES-20: Dateiauswahl und Kopie im Cache im Datenimport.
final class DataImportViewFlowTests: XCTestCase {
    private func view() throws -> String {
        try UISourceScan.code(of: "Settings/DataImportView.swift")
    }

    private func slice(_ text: String, from start: String, to end: String) throws -> String {
        let lower = try XCTUnwrap(text.range(of: start), "\(start) nicht gefunden")
        let upper = try XCTUnwrap(
            text.range(of: end, range: lower.upperBound..<text.endIndex), "\(end) nicht gefunden")
        return String(text[lower.lowerBound..<upper.lowerBound])
    }

    func testAPickedFileCanBeReplaced() throws {
        let picked = try slice(try view(), from: "case .picked(let filename):", to: "case .importing:")
        XCTAssertTrue(picked.contains("showFilePicker = true"))
    }

    func testTheCachedCopyIsDeletedOnceItIsNoLongerNeeded() throws {
        let source = try view()
        XCTAssertTrue(source.contains("deinit { try? FileManager.default.removeItem(at:"))
        let afterReading = try slice(source, from: "try Data(contentsOf: url) }.value", to: "performImport(")
        XCTAssertTrue(afterReading.contains("pickedCopy = nil"))
    }
}
