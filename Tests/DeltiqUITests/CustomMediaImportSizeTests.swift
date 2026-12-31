import XCTest

/// Review ES-18: ein Video aus der Fotoauswahl wird als Datei uebernommen und zuerst die Groesse
/// geprueft, nicht erst nachdem es als `Data` im Speicher liegt.
final class CustomMediaImportSizeTests: XCTestCase {
    func testThePhotosVideoIsNeverLoadedAsData() throws {
        let sheet = try UISourceScan.code(of: "Settings/ExerciseLibraryEditorSheet.swift")
        XCTAssertFalse(sheet.contains("loadTransferable(type: Data.self)"))
        XCTAssertTrue(sheet.contains("loadTransferable(type: PickedVideo.self)"))
        XCTAssertTrue(sheet.contains("FileRepresentation(contentType: .movie)"))
    }

    func testTheSizeIsCheckedBeforeTheFileIsTakenOver() throws {
        let store = try UISourceScan.code(of: "Workout/CustomExerciseMediaStore.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "static func importFile(at url: URL)", in: store))
        let sizeCheck = try XCTUnwrap(body.range(of: "fileTooLarge"))
        let copy = try XCTUnwrap(body.range(of: "copyItem(at:"))
        XCTAssertLessThan(sizeCheck.lowerBound, copy.lowerBound)
        XCTAssertFalse(store.contains("Data(contentsOf:"))
    }
}
