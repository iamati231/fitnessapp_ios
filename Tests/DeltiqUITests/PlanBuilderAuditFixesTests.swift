#if canImport(SwiftUI) && canImport(UIKit)
import XCTest

/// Issue #312 (Phase 5), Audit C5/C6/C7/C8/C9 - die Entscheidungslogik steht in Core und ist dort getestet
/// (`PlanDraftTests`, `ExerciseAlternativeFinderTests`); diese Tests pinnen nur die Verdrahtung im Builder.
final class PlanBuilderAuditFixesTests: XCTestCase {

    private func body(of marker: String) throws -> String {
        let source = try UISourceScan.contents(of: "Workout/PlanBuilderView.swift")
        return try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), "\(marker) nicht gefunden")
    }

    func testExerciseAlternativeOnAContentFixedDayShowsAToastInsteadOfDoingNothing() throws {
        let presented = try body(of: "private func presentExerciseAlternatives(")
        XCTAssertTrue(presented.contains("isContentFixed"), "C5: der fixierte Tag wird erkannt, bevor der Dialog oeffnet")
        XCTAssertTrue(presented.contains("planBuilder.result.exerciseAlternatives.contentFixed.toast"))
    }

    func testExerciseAlternativesAreOfferedAndAdjustedAlongsideTheDaysOwnExercises() throws {
        XCTAssertTrue(try body(of: "private func presentExerciseAlternatives(").contains("alongside:"), "C6: keine Dublette im Tag")
        let applied = try body(of: "private func applyExerciseAlternative(")
        XCTAssertTrue(applied.contains("alongside:"), "C7: Wiederholungsbereich der uebrigen Uebungen")
        XCTAssertTrue(applied.contains("experience: experience"), "C7: erfahrungsabhaengige Haltezeit")
    }

    func testRedistributePairsLoadLevelsOverThePoolThatWasActuallyUsed() throws {
        let redistribute = try body(of: "private func redistributeWeek(")
        XCTAssertTrue(redistribute.contains("redistributionPoolIndices(forNewDayTypes:"))
        XCTAssertTrue(redistribute.contains("sortedBySequence[poolIndex].loadLevel"))
        XCTAssertFalse(redistribute.contains("zip(affectedIDsInOrder, sortedBySequence)"), "C8: Paarung ueber die Position verschiebt die Ladestufen")
    }

    func testEveryManualEditDropsTheGeneratorsExplanation() throws {
        for marker in [
            "private func moveDraftDays(", "private func moveDraftDay(",
            "private func applyAlternative(", "private func applyExerciseAlternative(",
        ] {
            XCTAssertTrue(try body(of: marker).contains("explanationKey = nil"), "C9: \(marker) laesst die Generator-Begruendung stehen")
        }
    }
}
#endif
