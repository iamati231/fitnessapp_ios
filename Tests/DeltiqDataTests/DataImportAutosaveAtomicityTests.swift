import XCTest

/// Audit-Fund: `runImport` verspricht, dass genau EIN `commit(context)` am Ende
/// von `mergeImport` Wipe und Merge atomisch committet ("schlaegt irgendetwas davor fehl, ist auf
/// der Platte nach wie vor der alte Stand") - das gilt aber nur, wenn SwiftData
/// zwischendurch nicht von selbst autosaved. `ModelContext.autosaveEnabled` ist
/// standardmaessig `true`, und `context` ist nachweislich der geteilte
/// App-weite mainContext (siehe DataImportView/BackupListView), den
/// `BackupService.runAutomaticBackupIfDue` bei jedem Hintergrund-Wechsel
/// beruehrt - ein Autosave im mehrsekuendigen Wipe+Merge-Fenster koennte einen
/// Zwischenstand committen, bevor `runImport` selbst speichert.
///
/// `runImport` ist `@MainActor private static` ohne DI-Seam fuer einen echten
/// nebenlaeufigen Autosave-Trigger (gleiches Problem wie bei
/// `DataImportSettingsAtomicityTests`), daher Quelltext-Pruefung der
/// Reihenfolge statt eines echten Nebenlaeufigkeits-Tests.
final class DataImportAutosaveAtomicityTests: XCTestCase {
    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // this file
                .deletingLastPathComponent() // DeltiqDataTests
                .deletingLastPathComponent() // Tests
                .appendingPathComponent("Sources/DeltiqData/Export/DataImportService.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testAutosaveIsDisabledBeforeWipeAndRestoredAfterwards() throws {
        let source = try source
        guard let signatureRange = source.range(of: "private static func runImport(") else {
            return XCTFail("runImport signature not found")
        }
        guard let disableRange = source.range(
            of: "context.autosaveEnabled = false",
            range: signatureRange.upperBound..<source.endIndex
        ) else {
            return XCTFail("context.autosaveEnabled must be set to false inside runImport")
        }
        guard let deferRange = source.range(
            of: "defer { context.autosaveEnabled = wasAutosaveEnabled }",
            range: disableRange.upperBound..<source.endIndex
        ) else {
            return XCTFail("a defer must restore the original autosaveEnabled value right after disabling it")
        }
        // Wipe und Merge stehen in `mergeImport`; der Aufruf liegt im Fenster ohne Autosave.
        guard let mergeCallRange = source.range(
            of: "try await mergeImport(",
            range: deferRange.upperBound..<source.endIndex
        ) else {
            return XCTFail("mergeImport must be called after the autosave guard")
        }
        guard let wipeCallRange = source.range(
            of: "try wipeAllUserData(context: context)",
            range: mergeCallRange.upperBound..<source.endIndex
        ) else {
            return XCTFail("the wipeAllUserData call was not found in mergeImport")
        }
        guard let saveRange = source.range(
            of: "\n        try commit(context)\n",
            range: wipeCallRange.upperBound..<source.endIndex
        ) else {
            return XCTFail("the final commit was not found after the wipe")
        }
        XCTAssertTrue(
            disableRange.lowerBound < deferRange.lowerBound
                && deferRange.upperBound < mergeCallRange.lowerBound
                && wipeCallRange.upperBound < saveRange.lowerBound,
            "autosave must be disabled (and its restore deferred) BEFORE the wipe, so that the whole "
                + "wipe+merge window up to the final save is covered - not just the .replace branch"
        )
    }
}
