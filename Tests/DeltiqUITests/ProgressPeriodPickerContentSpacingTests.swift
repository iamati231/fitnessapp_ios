import XCTest

/// Crash-/UI-Fix: `periodPicker` sass in allen 4 Progress-Screens mit 0pt
/// Abstand direkt ueber der ersten `DeltiqSection`-Karte (VStack(spacing: 0)),
/// waehrend die jeweiligen Empty-State-Branches bereits `.padding(.top, 18)`
/// hatten. Ergebnis: Picker-Schatten und Karten-Hintergrund beruehrten sich,
/// vom Nutzer gemeldet als "Zeitachsenauswahl ueberlappt den Block darunter".
/// Liest den Produktionscode direkt vom Disk (wie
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

    /// Asserts that every occurrence of ".padding(.bottom, 32)" in the file is
    /// immediately preceded by ".padding(.top, 18)" - i.e. every data-bearing
    /// content VStack right below periodPicker reserves a top gap, not just
    /// the empty-state branches.
    private func assertAllBottomPaddingsHaveMatchingTopPadding(
        relativePath: String, expectedCount: Int, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let contents = try String(contentsOf: sourceFile(relativePath), encoding: .utf8)
        // Whitespace-tolerant: only the two modifiers being directly adjacent (applied to the
        // same VStack, in this order) matters - not the exact indentation.
        let pattern = "\\.padding\\(\\.top, 18\\)\\s*\\.padding\\(\\.bottom, 32\\)"
        let regex = try NSRegularExpression(pattern: pattern)
        let count = regex.numberOfMatches(
            in: contents, range: NSRange(contents.startIndex..., in: contents))

        XCTAssertEqual(
            count, expectedCount,
            "\(relativePath): expected \(expectedCount) content VStack(s) with .padding(.top, 18) "
                + "directly before .padding(.bottom, 32) - periodPicker must not sit flush against "
                + "the first content card.",
            file: file, line: line
        )
    }

    func testStrengthProgressViewDataBranchHasTopPadding() throws {
        try assertAllBottomPaddingsHaveMatchingTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/StrengthProgressView.swift", expectedCount: 1)
    }

    func testCardioProgressViewHasRunDataBranchHasTopPadding() throws {
        try assertAllBottomPaddingsHaveMatchingTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/CardioProgressView.swift", expectedCount: 1)
    }

    func testMuscleVolumeProgressViewDataBranchesHaveTopPadding() throws {
        // Two branches: !hasMuscleData (overview + empty-muscle state) and the full-data branch.
        try assertAllBottomPaddingsHaveMatchingTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift", expectedCount: 2)
    }

    func testMuscleGroupDetailViewHasTopPadding() throws {
        try assertAllBottomPaddingsHaveMatchingTopPadding(
            relativePath: "Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift", expectedCount: 1)
    }
}
