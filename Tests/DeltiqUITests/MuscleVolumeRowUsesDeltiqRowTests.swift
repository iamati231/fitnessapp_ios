import XCTest

/// Bug-Fund: MuscleVolumeProgressView.muscleListSection hand-rolled each row
/// (Text/Spacer/Text/Image, .padding(.vertical, 2), no horizontal padding, no
/// divider, no 44pt min-height) instead of reusing the shared DeltiqRow
/// component every other list in the app uses (DeltiqRow: 14pt horizontal /
/// 12pt vertical padding, 44pt min-height, inter-row divider). Nutzer-Report:
/// "warum sind die Muskelgruppen so schlecht dargestellt". Liest den
/// Produktionscode direkt von Disk (wie StrengthProgressExerciseRowTapTargetTests),
/// kein SwiftUI-Import noetig.
final class MuscleVolumeRowUsesDeltiqRowTests: XCTestCase {

    private var sourceFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
    }

    func testMuscleListSectionUsesSharedDeltiqRowComponent() throws {
        let contents = try String(contentsOf: sourceFile, encoding: .utf8)

        guard let sectionRange = contents.range(
            of: "private func muscleListSection(_ ranking: [(muscle: MuscleGroup, totalSets: Int)]) -> some View {"
        ) else {
            XCTFail("muscleListSection nicht gefunden - hat sich MuscleVolumeProgressView.swift strukturell geaendert?")
            return
        }
        let sectionBody = contents[sectionRange.upperBound...]

        XCTAssertTrue(
            sectionBody.contains("DeltiqRow("),
            "muscleListSection must reuse the shared DeltiqRow component (consistent padding/divider/"
                + "min-height) instead of a hand-rolled row."
        )
        XCTAssertFalse(
            sectionBody.contains(".padding(.vertical, 2)"),
            "muscleListSection must not regress to the old hand-rolled row's 2pt padding anti-pattern."
        )
    }
}
