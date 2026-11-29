import XCTest

/// Audit-Fund (Modul UI-Reste). `statsRow` rief `DeltiqSection("")` statt
/// `DeltiqSection { ... }` - `DeltiqSection.init(_ title: String? = nil, ...)`
/// rendert Header+Divider bei JEDEM non-nil `title`, auch bei einem leeren
/// String (`Optional("")` ist non-nil). Dieselbe Pitfall-Klasse wie die in
/// derselben Datei bereits gefixte `DeltiqHeader.eyebrow` (Issue #45).
///
/// Kein ViewInspector/XCUITest-Harness vorhanden - folgt dem etablierten
/// Source-Inspection-Muster (siehe `WorkoutSummarySetRowLiveModelCrashTests`).
final class MuscleGroupDetailViewEmptySectionHeaderTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift"),
                encoding: .utf8
            )
        }
    }

    /// Strips `//`-comments before any `.contains()` check, so an
    /// explanatory comment quoting the old pattern can't false-positive
    /// the check (Modul-19-Pitfall).
    private func stripComments(_ text: Substring) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let commentRange = line.range(of: "//") else { return line }
                return line[line.startIndex..<commentRange.lowerBound]
            }
            .joined(separator: "\n")
    }

    func testStatsRowDoesNotPassEmptyStringToDeltiqSection() throws {
        let text = stripComments(try source[...])
        XCTAssertFalse(text.contains("DeltiqSection(\"\")"),
                        "DeltiqSection(\"\") renders an empty header + divider, since \"\" is still non-nil; omit the title argument instead")
    }
}
