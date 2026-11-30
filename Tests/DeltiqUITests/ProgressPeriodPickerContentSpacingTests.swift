import XCTest

/// Bug-Fund: periodPicker-zu-Inhalt-Abstand war **30pt statt 12pt** (2.5x so
/// viel Leerraum wie im Rest der App). Ursache: #268 fuegte `.padding(.top,
/// 18)` hinzu, als DeltiqHeader+periodPicker+Inhalt noch gemeinsam in EINEM
/// `.deltiqScreen()` steckten - dessen eigenes `.padding(.top, 12)` griff
/// damals nur einmal ganz oben, vor dem Header. #269 entkoppelte Header+
/// Picker als fixe Geschwister ausserhalb von `.deltiqScreen()` (siehe dessen
/// Doc-Kommentar: 12pt zwischen Kopf/fixem Element und erstem Inhalt, wie bei
/// WorkoutHistoryView/PRHistoryView) - dabei blieb das alte #268-Padding
/// unveraendert stehen und griff nun ZUSAETZLICH zu `.deltiqScreen()`s
/// eigenem 12pt direkt zwischen Picker und Inhalt: 18+12=30pt. Nutzer-Report:
/// "Es sollte nicht so viel Leerraum geben, sieht nicht gut aus". Fix: das
/// jetzt doppelte `.padding(.top, 18)` entfernt - der Abstand kommt nur noch
/// aus `.deltiqScreen()`s dokumentierten 12pt, wie bei jedem anderen Screen
/// in der App (z.B. StrengthExerciseDetailView im selben File, das nie ein
/// Top-Padding hatte, weil es keinen Picker ueber sich hat). Liest den
/// Produktionscode direkt von Disk (wie
/// DeltiqPeriodPickerScalesDownInsteadOfWrappingTests), kein SwiftUI-Import
/// noetig.
final class ProgressPeriodPickerContentSpacingTests: XCTestCase {

    private func sourceFile(_ relativePath: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent(relativePath)
    }

    /// The picker-to-content gap must come solely from `.deltiqScreen()`'s own
    /// documented 12pt - any screen-local `.padding(.top, 18)` duplicates it.
    private func assertNoRedundantTopPadding(
        relativePath: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let contents = try String(contentsOf: sourceFile(relativePath), encoding: .utf8)
        XCTAssertFalse(
            contents.contains(".padding(.top, 18)"),
            "\(relativePath): must not apply .padding(.top, 18) anywhere - .deltiqScreen() already "
                + "provides its own documented 12pt top padding, so a screen-local top padding here "
                + "doubles the picker-to-content gap (was 30pt instead of 12pt).",
            file: file, line: line
        )
    }

    func testStrengthProgressViewHasNoRedundantTopPadding() throws {
        try assertNoRedundantTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/StrengthProgressView.swift")
    }

    func testCardioProgressViewHasNoRedundantTopPadding() throws {
        try assertNoRedundantTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/CardioProgressView.swift")
    }

    func testMuscleVolumeProgressViewHasNoRedundantTopPadding() throws {
        try assertNoRedundantTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
    }

    func testMuscleGroupDetailViewHasNoRedundantTopPadding() throws {
        try assertNoRedundantTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
    }
}
