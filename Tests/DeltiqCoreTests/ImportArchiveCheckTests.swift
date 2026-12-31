import XCTest
@testable import DeltiqCore

/// Review DA-11: das Import-ZIP wurde ohne Grenze entpackt, und zwei Dateien
/// gleichen Namens aus verschiedenen Ordnern ueberschrieben sich.
final class ImportArchiveCheckTests: XCTestCase {

    private func problem(_ entries: [(String, UInt64)]) -> ImportArchiveCheck.Problem? {
        ImportArchiveCheck.problem(in: entries.map { (path: $0.0, size: $0.1) })
    }

    func testAnExportWithinTheLimitsIsAccepted() {
        XCTAssertNil(problem([("meta.json", 200), ("workouts.csv", 1_000), ("profile.csv", 500)]))
    }

    func testARepackedFolderWithMacMetadataIsAccepted() {
        XCTAssertNil(problem([
            ("export/meta.json", 200),
            ("export/workouts.csv", 1_000),
            ("__MACOSX/export/workouts.csv", 100),
            ("export/.backup/workouts.csv", 100),
        ]))
    }

    func testTheSameTableInTwoFoldersIsRejected() {
        XCTAssertEqual(problem([("a/workouts.csv", 10), ("b/workouts.csv", 10)]),
                       .duplicateName("workouts.csv"))
    }

    func testOtherFilesWithTheSameNameDoNotMatter() {
        XCTAssertNil(problem([("a/readme.txt", 10), ("b/readme.txt", 10)]))
    }

    func testOneOversizedFileIsRejected() {
        XCTAssertEqual(problem([("workouts.csv", ImportArchiveCheck.maxFileSize + 1)]), .tooLarge)
        XCTAssertEqual(problem([("workouts.csv", UInt64.max)]), .tooLarge)
    }

    func testTooMuchInTotalIsRejected() {
        let entries = (0..<4).map { ("\($0).csv", ImportArchiveCheck.maxFileSize) }

        XCTAssertEqual(problem(entries), .tooLarge)
    }
}
