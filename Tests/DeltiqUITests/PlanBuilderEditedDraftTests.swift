import XCTest

/// Review PL1-05: Zurück zu Schritt 2 und "Weiter" ersetzte den bearbeiteten Wochenentwurf ohne Rückfrage.
/// Die Logik, wann ein Neubau nötig ist, prüft `PlanInputAuditFixesTests` in DeltiqCore.
final class PlanBuilderEditedDraftTests: XCTestCase {
    func testAnEditedDraftIsNotReplacedWithoutAsking() throws {
        let code = try UISourceScan.code(of: "Workout/PlanBuilderView.swift")
        let next = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func goToNextStep()", in: code))
        let question = try XCTUnwrap(next.range(of: "showingFreshProposalConfirm = true"))
        let rebuild = try XCTUnwrap(next.range(of: "generatePreviewIfNeeded()"))
        XCTAssertLessThan(question.lowerBound, rebuild.lowerBound)
        XCTAssertTrue(next.contains("draft != generatedDraft"))

        let generate = try XCTUnwrap(
            UISourceScan.functionBody(startingAt: "private func generatePreviewIfNeeded()", in: code))
        XCTAssertTrue(generate.contains("generatedDraft = newDraft"),
                      "without the generated state every later edit would go unnoticed")
    }
}
