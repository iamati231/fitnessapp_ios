import XCTest
@testable import DeltiqCore

/// Review DA-02: "Ersetzen" darf nur laufen, wenn die Sicherung vollstaendig und lesbar ist.
final class ReplaceImportPreflightTests: XCTestCase {

    private func csv(_ text: String) -> Data { Data(text.utf8) }

    func testCompleteReadableArchiveIsAccepted() {
        let files = ["meta.json": csv("{}"), "water_log.csv": csv("id,date,amount_ml\r\nW,x,500\r\n")]

        XCTAssertNil(ReplaceImportPreflight.problem(declaredFiles: ["water_log.csv"], files: files))
    }

    func testHeaderOnlyTableOfAnEmptyStoreIsAccepted() {
        let files = ["workouts.csv": csv("id,start_time\r\n")]

        XCTAssertNil(ReplaceImportPreflight.problem(declaredFiles: ["workouts.csv"], files: files))
    }

    func testOlderBackupWithoutFileListIsAccepted() {
        let files = ["profile.csv": csv("id,height_cm\r\nP,172\r\n")]

        XCTAssertNil(ReplaceImportPreflight.problem(declaredFiles: nil, files: files))
    }

    func testFileNamedInTheListButAbsentIsReported() {
        let files = ["water_log.csv": csv("id\r\nW\r\n")]

        XCTAssertEqual(
            ReplaceImportPreflight.problem(declaredFiles: ["workouts.csv", "water_log.csv", "plans.csv"], files: files),
            .missingFiles(["plans.csv", "workouts.csv"])
        )
    }

    func testFileThatIsNotUTF8IsReported() {
        let files = ["workouts.csv": Data([0xFF, 0xFE, 0x00])]

        XCTAssertEqual(
            ReplaceImportPreflight.problem(declaredFiles: nil, files: files),
            .unreadableFile("workouts.csv")
        )
    }

    func testZeroByteTableIsReported() {
        // Der Export schreibt jeder Tabelle mindestens die Kopfzeile.
        let files = ["workouts.csv": Data()]

        XCTAssertEqual(
            ReplaceImportPreflight.problem(declaredFiles: nil, files: files),
            .unreadableFile("workouts.csv")
        )
    }

    func testHiddenCompanionFilesOfARezippedBackupAreIgnored() {
        // Am Mac neu gezippt: neben jeder Datei liegt eine binaere "._"-Begleitdatei.
        let files = ["profile.csv": csv("id\r\nP\r\n"), "._profile.csv": Data([0x00, 0x05, 0x16, 0x07, 0xFF])]

        XCTAssertNil(ReplaceImportPreflight.problem(declaredFiles: ["profile.csv"], files: files))
    }

    func testRejectedProfileRowCountsAsLostProfile() {
        let profile = csv("id,height_cm\r\nP,500\r\n")

        XCTAssertTrue(ReplaceImportPreflight.profileWasLost(profileCSV: profile, importedProfiles: 0))
        XCTAssertFalse(ReplaceImportPreflight.profileWasLost(profileCSV: profile, importedProfiles: 1))
    }

    func testBackupWithoutAProfileRowDoesNotCountAsLostProfile() {
        XCTAssertFalse(ReplaceImportPreflight.profileWasLost(profileCSV: csv("id,height_cm\r\n"), importedProfiles: 0))
        XCTAssertFalse(ReplaceImportPreflight.profileWasLost(profileCSV: nil, importedProfiles: 0))
    }
}
