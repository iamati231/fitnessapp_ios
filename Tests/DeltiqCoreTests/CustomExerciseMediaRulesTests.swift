import XCTest
@testable import DeltiqCore

/// Audit S3-03: Dateiname und Link eigener Übungsmedien wandern durch die
/// Sicherung. Ein Import darf dabei nur Namen übernehmen, die die App selbst
/// vergibt, und nur die Links, die auch der Editor annimmt.
final class CustomExerciseMediaRulesTests: XCTestCase {

    func testAcceptsAppGeneratedFilenames() {
        for ext in ["mp4", "mov", "gif", "MOV", "m4v"] {
            let name = "\(UUID().uuidString).\(ext)"
            XCTAssertTrue(CustomExerciseMediaRules.isValidFilename(name), name)
        }
    }

    func testRejectsPathsAndForeignNames() {
        let uuid = UUID().uuidString
        for name in ["", "video.mp4", uuid, "\(uuid).", "../\(uuid).mp4", "a/\(uuid).mp4",
                     "\(uuid).mp4/..", "..\\\(uuid).mp4", "\(uuid).m p4", "\(uuid).mp4.exe.zipzipzip"] {
            XCTAssertFalse(CustomExerciseMediaRules.isValidFilename(name), name)
        }
    }

    // Review PL2-15: die Dateien lagen in `Documents`, in der Dateien-App sichtbar und loeschbar.
    func testMovingKeepsEveryFileAndRemovesOnlyTheEmptyOldFolder() throws {
        let (legacy, target) = try folders()
        try Data("a".utf8).write(to: legacy.appendingPathComponent("a.mp4"))
        try Data("b".utf8).write(to: legacy.appendingPathComponent("b.gif"))

        CustomExerciseMediaRules.moveFiles(from: legacy, to: target)

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted(), ["a.mp4", "b.gif"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testMovingNeverOverwritesOrDropsAFile() throws {
        let (legacy, target) = try folders()
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.appendingPathComponent("a.mp4"))
        try Data("new".utf8).write(to: target.appendingPathComponent("a.mp4"))

        CustomExerciseMediaRules.moveFiles(from: legacy, to: target)

        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("a.mp4")), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("a.mp4")), Data("old".utf8),
                       "a file that could not be moved must stay where it is")
    }

    func testMovingWithoutAnOldFolderDoesNothing() throws {
        let (legacy, target) = try folders()
        try FileManager.default.removeItem(at: legacy)

        CustomExerciseMediaRules.moveFiles(from: legacy, to: target)

        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    private func folders() throws -> (legacy: URL, target: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("Documents/custom_exercise_media", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        return (legacy, root.appendingPathComponent("Support/custom_exercise_media", isDirectory: true))
    }

    func testOnlyYouTubeShortsLinksAreSupported() {
        for link in ["https://youtube.com/shorts/abc123", "https://www.youtube.com/shorts/abc123",
                     "https://m.youtube.com/shorts/abc123"] {
            XCTAssertTrue(CustomExerciseMediaRules.isSupportedYouTubeURL(link), link)
        }
        for link in ["", "https://youtube.com/watch?v=abc", "https://youtu.be/abc",
                     "https://example.org/shorts/abc", "javascript:alert(1)"] {
            XCTAssertFalse(CustomExerciseMediaRules.isSupportedYouTubeURL(link), link)
        }
    }
}
