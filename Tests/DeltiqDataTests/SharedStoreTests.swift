#if canImport(SwiftData)
import XCTest
@testable import DeltiqData

/// Audit-Fund (Modul Nutrition/Body/Library-Rest): `migrateDefaultStoreIfNeeded`
/// kopierte die Haupt-Store-Datei bisher mit `try?` — ein Kopierfehlschlag
/// blieb unbemerkt, `makeAppContainer()` legte danach klaglos einen neuen
/// LEEREN Store an `groupURL` an, und der `fileExists`-Gate blockierte beim
/// naechsten Start jede weitere Migration: dauerhafter, unsichtbarer Verlust
/// der kompletten Nutzerhistorie. `migrateStore(from:to:)` ist der DI-Seam,
/// der das mit echten (kontrollierten) Temp-URLs reproduzierbar macht.
@available(iOS 17.0, macOS 14.0, *)
final class SharedStoreTests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSuccessfulMigrationCopiesMainStoreFile() throws {
        let fm = FileManager.default
        let tempDir = try makeTempDir()
        defer { try? fm.removeItem(at: tempDir) }

        let oldURL = tempDir.appendingPathComponent("old.store")
        try Data("fake-store-data".utf8).write(to: oldURL)
        let groupURL = tempDir.appendingPathComponent("group").appendingPathComponent("default.store")

        let result = SharedStore.migrateStore(from: oldURL, to: groupURL)

        XCTAssertTrue(result)
        XCTAssertTrue(fm.fileExists(atPath: groupURL.path))
    }

    func testNoLegacyStoreIsTreatedAsSuccessfulNoOp() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let oldURL = tempDir.appendingPathComponent("does-not-exist.store")
        let groupURL = tempDir.appendingPathComponent("group").appendingPathComponent("default.store")

        XCTAssertTrue(SharedStore.migrateStore(from: oldURL, to: groupURL),
                      "Frische Installation ohne Alt-Store ist kein Fehler")
    }

    func testFailedCopyLeavesNoPartialStoreAndReportsFailure() throws {
        let fm = FileManager.default
        let tempDir = try makeTempDir()
        defer { try? fm.removeItem(at: tempDir) }

        let oldURL = tempDir.appendingPathComponent("old.store")
        try Data("fake-store-data".utf8).write(to: oldURL)

        // `groupURL`s Elternverzeichnis ist absichtlich eine DATEI statt eines
        // Verzeichnisses — erzwingt einen echten, deterministischen
        // Kopierfehlschlag ohne Sonderrechte/Mocking.
        let blockerFile = tempDir.appendingPathComponent("blocker")
        try Data().write(to: blockerFile)
        let groupURL = blockerFile.appendingPathComponent("default.store")

        let result = SharedStore.migrateStore(from: oldURL, to: groupURL)

        XCTAssertFalse(result, "Kopierfehlschlag muss als solcher erkannt werden")
        XCTAssertFalse(fm.fileExists(atPath: groupURL.path),
                       "Keine (partielle) Zieldatei darf zurueckbleiben - sonst blockiert der fileExists-Gate jeden weiteren Versuch")
    }

    /// Review OB-06: ohne Kennung waere die Sperre fuer das Widget wirkungslos.
    func testSchemaFingerprintCoversEveryModelAndIsStable() throws {
        let fingerprint = try XCTUnwrap(SharedStore.schemaFingerprint)

        for type in AppSchema.types {
            XCTAssertTrue(fingerprint.contains("\(String(describing: type))="))
        }
        XCTAssertEqual(SharedStore.schemaFingerprint, fingerprint)
    }

    /// Review DA-09: ohne `-wal` fehlten die juengsten Aenderungen.
    func testFailedSidecarCopyKeepsTheOldStore() throws {
        let fm = FileManager.default
        let tempDir = try makeTempDir()
        defer { try? fm.removeItem(at: tempDir) }

        let oldURL = tempDir.appendingPathComponent("old.store")
        try Data("fake-store-data".utf8).write(to: oldURL)
        let walPath = oldURL.path + "-wal"
        try Data("fake-wal".utf8).write(to: URL(fileURLWithPath: walPath))
        // Ohne Leserecht scheitert die Kopie.
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: walPath)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: walPath) }
        let groupURL = tempDir.appendingPathComponent("group").appendingPathComponent("default.store")

        XCTAssertFalse(SharedStore.migrateStore(from: oldURL, to: groupURL))
        XCTAssertFalse(fm.fileExists(atPath: groupURL.path))
    }
}
#endif
