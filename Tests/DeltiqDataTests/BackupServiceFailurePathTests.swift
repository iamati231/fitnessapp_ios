#if canImport(SwiftData)
import XCTest
@testable import DeltiqData

/// Settings-Epic Phase 6 (Befund-Nachtrag "Kein-Equipment"... nein — Punkt 6
/// der Vorgabe: "Offene Phase-5-Fehlerpfade testbar machen"). Nutzt die
/// beiden neuen, gezielten DI-Seams:
///   - `SharedStore.health` (`internal(set)` statt `private(set)`)
///   - `BackupService.backupsDirectoryOverride`
/// um BL-03 (echter Ladefehler vs. "keine Sicherungen"), BL-05 (Löschfehler
/// nicht verschluckt) und "fehlgeschlagene Sicherung" (storeUnhealthy) ohne
/// echten App-Group-Fehler bzw. echte Dateisystem-Berechtigungen zu testen.
@available(iOS 17.0, macOS 14.0, *)
final class BackupServiceFailurePathTests: XCTestCase {

    private func makeBundle() -> DataExportBundle {
        DataExportBundle(data: Data("test".utf8), suggestedFilename: "test.zip", totalRows: 0)
    }

    private func withTempBackupsDirectory(_ body: (URL) throws -> Void) rethrows {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupServiceFailurePathTests-\(UUID().uuidString)", isDirectory: true)
        let original = BackupService.backupsDirectoryOverride
        BackupService.backupsDirectoryOverride = dir
        defer {
            BackupService.backupsDirectoryOverride = original
            try? FileManager.default.removeItem(at: dir)
        }
        try body(dir)
    }

    /// "Fehlgeschlagene Sicherung darf Export/Teilen nicht verhindern, aber
    /// der Teilfehler muss sichtbar bleiben" (Phase-5-Vorgabe) — hier wird
    /// direkt verifiziert, dass `BackupService.store` bei eingefrorenem
    /// Alt-Store abbricht, OHNE einen App-Group-Fehler provozieren zu müssen.
    func testStoreThrowsStoreUnhealthyWhenStoreIsFrozen() throws {
        let originalHealth = SharedStore.health
        defer { SharedStore.health = originalHealth }
        SharedStore.health = .fellBackAfterGroupStoreFailure("test-reason")

        try withTempBackupsDirectory { _ in
            XCTAssertThrowsError(try BackupService.store(bundle: makeBundle(), reason: .manual)) { error in
                guard case BackupService.BackupError.storeUnhealthy(let detail) = error else {
                    return XCTFail("Erwartete .storeUnhealthy, bekam \(error)")
                }
                XCTAssertEqual(detail, "test-reason")
            }
        }
    }

    /// Gegenprobe: bei gesundem Store (Normalfall `.ok`) scheitert `store`
    /// NICHT an der Health-Pruefung — sichert ab, dass der neue DI-Seam das
    /// Verhalten im gesunden Fall nicht veraendert.
    func testStoreSucceedsWhenStoreIsHealthy() throws {
        let originalHealth = SharedStore.health
        defer { SharedStore.health = originalHealth }
        SharedStore.health = .ok

        try withTempBackupsDirectory { _ in
            let generation = try BackupService.store(bundle: makeBundle(), reason: .manual)
            XCTAssertTrue(FileManager.default.fileExists(atPath: generation.url.path))
        }
    }

    /// BL-03: ein echter Lesefehler muss sich von "noch nie gesichert" (leere
    /// Liste) unterscheiden lassen. Simuliert ueber einen Pfad, der auf eine
    /// REGULAERE DATEI statt ein Verzeichnis zeigt — `contentsOfDirectory`
    /// wirft dann einen echten I/O-Fehler, unabhaengig von Unix-Permissions
    /// (die in einer Sandbox/als Root oft gar nicht greifen).
    func testListGenerationsDistinguishesEmptyFromRealLoadError() throws {
        try withTempBackupsDirectory { _ in
            // Fall 1: echtes "noch nie gesichert" -> leeres Array, kein Fehler.
            XCTAssertEqual(try BackupService.listGenerations(), [])
        }

        let fileNotDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupServiceFailurePathTests-file-\(UUID().uuidString)")
        try Data().write(to: fileNotDirectory)
        defer { try? FileManager.default.removeItem(at: fileNotDirectory) }

        let original = BackupService.backupsDirectoryOverride
        BackupService.backupsDirectoryOverride = fileNotDirectory
        defer { BackupService.backupsDirectoryOverride = original }

        // Fall 2: echter Lesefehler -> muss werfen, NICHT leise [] liefern.
        XCTAssertThrowsError(try BackupService.listGenerations())
    }

    /// BL-05: Löschfehler dürfen nicht verschluckt werden. `delete` zeigt auf
    /// eine nicht-existente Datei — ein echter, umgebungsunabhängiger Fehler.
    func testDeletePropagatesRealIOErrorInsteadOfSwallowing() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupServiceFailurePathTests-missing-\(UUID().uuidString).zip")
        let generation = BackupService.Generation(
            url: missing, createdAt: Date(), byteCount: 0, rowCount: 0, reason: .manual
        )
        XCTAssertThrowsError(try BackupService.delete(generation))
    }

    /// Modul-6-Audit: dokumentiert den Mechanismus hinter dem Restore-Bug in
    /// `BackupListView.restore()`. `store()` rotiert bei jedem Aufruf auf
    /// `maxGenerations` je Anlass — ist das Kontingent eines Anlasses voll,
    /// faellt bei der naechsten Buchung desselben Anlasses automatisch die
    /// AELTESTE Generation raus. Ein Caller, der eine bestimmte Generation
    /// noch lesen will, MUSS das vor einem weiteren `store()`-Aufruf tun,
    /// sonst kann genau diese Generation darunter verschwinden.
    func testStoringANewGenerationAtRotationLimitDeletesTheOldestFile() throws {
        try withTempBackupsDirectory { _ in
            var oldest: BackupService.Generation?
            for i in 0..<BackupService.maxGenerations {
                let generation = try BackupService.store(
                    bundle: makeBundle(),
                    reason: .preImport,
                    now: Date(timeIntervalSince1970: Double(i) * 100)
                )
                if i == 0 { oldest = generation }
            }
            guard let oldest else { return XCTFail("expected the first stored generation to be captured") }
            XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.url.path),
                           "sanity check: the oldest generation must exist right after the rotation fills up")

            // Eine weitere Buchung desselben Anlasses (z.B. die preImport-
            // Sicherung vor einem Restore) bei bereits vollem Kontingent.
            _ = try BackupService.store(
                bundle: makeBundle(),
                reason: .preImport,
                now: Date(timeIntervalSince1970: Double(BackupService.maxGenerations) * 100)
            )

            XCTAssertFalse(
                FileManager.default.fileExists(atPath: oldest.url.path),
                "die aelteste Generation faellt aus der Rotation, sobald eine weitere Buchung am Limit dazukommt - "
                    + "ein Caller darf eine Zielgeneration also nie ERST NACH einer solchen Buchung lesen"
            )
        }
    }

    /// Review DA-05/ES-05: die Sicherung von vor einem Reset und die automatischen
    /// ueberleben beliebig viele neuere Sicherungen anderer Anlaesse.
    func testNewerBackupsOfOtherReasonsKeepTheOlderOnes() throws {
        try withTempBackupsDirectory { _ in
            let preReset = try BackupService.store(
                bundle: makeBundle(), reason: .preReset, now: Date(timeIntervalSince1970: 100))
            let automatic = try BackupService.store(
                bundle: makeBundle(), reason: .automatic, now: Date(timeIntervalSince1970: 200))
            for i in 0..<(BackupService.maxGenerations * 2) {
                _ = try BackupService.store(
                    bundle: makeBundle(), reason: i % 2 == 0 ? .manual : .preImport,
                    now: Date(timeIntervalSince1970: Double(300 + i * 100)))
            }

            XCTAssertTrue(FileManager.default.fileExists(atPath: preReset.url.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: automatic.url.path))
        }
    }

    /// Qualitaetsaudit (Modul Export/Import/Backup): `store()` schrieb die
    /// Generation bereits erfolgreich auf die Platte (Zeile ~215), bevor es
    /// `pruneOldGenerations` aufruft (Zeile ~222). Schlaegt NUR das
    /// anschliessende Aufraeumen fehl (z.B. ein transienter Lesefehler beim
    /// Verzeichnis-Listing in `listGenerations`), darf das ein bereits
    /// erfolgreiches Backup nicht nachtraeglich als Fehlschlag melden - das
    /// Housekeeping muss `try?`, nicht `try` sein. Ein echter Fehlschlag des
    /// Prune-Schritts laesst sich in der Sandbox nicht zuverlaessig behavioral
    /// erzwingen (Permissions greifen hier oft nicht, siehe Kommentar oben bei
    /// `testListGenerationsDistinguishesEmptyFromRealLoadError`), deshalb
    /// Source-Inspection analog zu anderen schwer isolierbaren Fehlerpfaden
    /// in dieser Codebase.
    func testStoreTreatsPruneFailureAsBestEffort() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqDataTests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqData/Export/BackupService.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        guard let storeRange = source.range(of: "public static func store(") else {
            return XCTFail("store() nicht gefunden")
        }
        guard let returnRange = source.range(of: "return Generation(", range: storeRange.upperBound..<source.endIndex) else {
            return XCTFail("Ende von store() nicht gefunden")
        }
        let body = source[storeRange.upperBound..<returnRange.lowerBound]

        XCTAssertTrue(
            body.contains("try? pruneOldGenerations(keeping:"),
            "store() muss pruneOldGenerations per try? aufrufen, sonst macht ein Housekeeping-Fehlschlag "
                + "ein bereits erfolgreich geschriebenes Backup faelschlich zum Fehlschlag"
        )
        XCTAssertFalse(
            body.contains("try pruneOldGenerations(keeping:"),
            "store() darf pruneOldGenerations nicht mehr mit einem bare try aufrufen"
        )
    }
}
#endif
