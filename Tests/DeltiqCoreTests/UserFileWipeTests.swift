import XCTest
@testable import DeltiqCore

/// Audit S3-07: „Alles löschen, auch Sicherungen“ muss alle Dateien mit
/// Nutzerdaten entfernen, und nur diese.
final class UserFileWipeTests: XCTestCase {
    private var root: URL!
    private var documents: URL { root.appendingPathComponent("Documents", isDirectory: true) }
    private var caches: URL { root.appendingPathComponent("Caches", isDirectory: true) }
    private var support: URL { root.appendingPathComponent("Support", isDirectory: true) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func touch(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func userFiles() -> [URL] {
        [
            documents.appendingPathComponent("Backups/deltiq-backup.zip"),
            documents.appendingPathComponent("custom_exercise_media/clip.mp4"),
            documents.appendingPathComponent("strength_p0_diag.json"),
            documents.appendingPathComponent("timed_workout_bg_p0_diag.json"),
            caches.appendingPathComponent("exports/export.zip"),
            caches.appendingPathComponent("imports/import.zip"),
            caches.appendingPathComponent("import-errors.csv"),
            support.appendingPathComponent("Backups/alt.zip"),
            support.appendingPathComponent("custom_exercise_media/clip.mp4"),
        ]
    }

    private func storeCopy() -> [URL] {
        ["default.store", "default.store-shm", "default.store-wal"].map { support.appendingPathComponent($0) }
    }

    func testRemovesBackupsExportsMediaDiagnosticsAndTheOldStoreCopy() throws {
        let untouched = [
            documents.appendingPathComponent("eigenes-dokument.pdf"),
            caches.appendingPathComponent("fremd/cache.bin"),
            support.appendingPathComponent("anderes.sqlite"),
        ]
        for url in userFiles() + storeCopy() + untouched { try touch(url) }

        try UserFileWipe.remove(
            documents: documents, caches: caches, applicationSupport: support, removingOldStore: true)

        for url in userFiles() + storeCopy() { XCTAssertFalse(exists(url), url.lastPathComponent) }
        for url in untouched { XCTAssertTrue(exists(url), url.lastPathComponent) }
    }

    func testStoreCopyStaysWhileItMayStillBeTheDatabase() throws {
        for url in storeCopy() { try touch(url) }

        try UserFileWipe.remove(
            documents: documents, caches: caches, applicationSupport: support, removingOldStore: false)

        for url in storeCopy() { XCTAssertTrue(exists(url), url.lastPathComponent) }
    }

    func testMissingFilesAreNotAnError() {
        XCTAssertNoThrow(try UserFileWipe.remove(
            documents: documents, caches: caches, applicationSupport: support, removingOldStore: true))
    }
}
