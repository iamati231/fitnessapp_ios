import XCTest

/// Audit PF-02: Im Swift-5-Modus laeuft eine nicht isolierte async-Funktion auf dem Thread-Pool, auch
/// wenn der Aufrufer der MainActor ist. Export und Sicherung lesen den Haupt-Kontext.
/// DeltiqData kompiliert nur in der Apple-CI, deshalb eine Quelltext-Pruefung.
final class MainContextReadScanTests: XCTestCase {

    func testAsyncExportEntryPointsRunOnTheMainActor() throws {
        for (file, signature) in [
            ("../DeltiqData/Export/DataExportService.swift", "public static func makeExportAsync("),
            ("../DeltiqData/Export/BackupService.swift", "public static func createBackupAsync(")
        ] {
            let code = try UISourceScan.code(of: file)
            let head = try XCTUnwrap(code.range(of: signature), signature)
            let attributes = code[..<head.lowerBound]
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .suffix(2)
            XCTAssertTrue(attributes.contains { $0.hasPrefix("@MainActor") }, signature)
        }
    }
}
