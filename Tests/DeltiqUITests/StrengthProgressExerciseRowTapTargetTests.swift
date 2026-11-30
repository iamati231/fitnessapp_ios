import XCTest

/// Bug-Fund: StrengthProgressView.exercisesSection's row Button had no
/// .contentShape(Rectangle()), so its hit-test area was only the union of
/// its drawn sub-views (name/count text, optional 1RM text, chevron) - not
/// the full padded row. Tapping the Spacer gap, or the row of any exercise
/// without a recorded 1RM yet, did nothing: no crash, no navigation. Nutzer-
/// Report: "die datensätze kann man immer noch nicht öffnen". Matches the
/// already-correct pattern in DeltiqRow.rowBody and
/// MuscleVolumeProgressView.muscleListSection. Liest den Produktionscode
/// direkt von Disk (wie DeltiqPeriodPickerScalesDownInsteadOfWrappingTests),
/// kein SwiftUI-Import noetig.
final class StrengthProgressExerciseRowTapTargetTests: XCTestCase {

    private var sourceFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
    }

    func testExercisesSectionRowButtonCoversItsFullPaddedArea() throws {
        let contents = try String(contentsOf: sourceFile, encoding: .utf8)

        guard let sectionRange = contents.range(
            of: "private func exercisesSection(_ summaries: [StrengthProgressCalculator.ExerciseSummary]) -> some View {"
        ) else {
            XCTFail("exercisesSection nicht gefunden - hat sich StrengthProgressView.swift strukturell geaendert?")
            return
        }
        guard let buttonStyleRange = contents[sectionRange.upperBound...].range(of: ".buttonStyle(.plain)") else {
            XCTFail(".buttonStyle(.plain) nach exercisesSection nicht gefunden")
            return
        }
        let rowButtonText = contents[sectionRange.upperBound..<buttonStyleRange.lowerBound]

        XCTAssertTrue(
            rowButtonText.contains(".contentShape(Rectangle())"),
            "exercisesSection's row Button must apply .contentShape(Rectangle()) so its full "
                + "padded area (including the Spacer gap and the row without a 1RM badge) is "
                + "tappable, not just the union of its drawn sub-views."
        )
    }
}
