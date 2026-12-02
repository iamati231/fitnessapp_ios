import XCTest

/// Audit-Fund (ponytail-audit UI, Save-Fehler in Live-Workouts): dieselbe Bug-Klasse
/// wie `TimedWorkoutPlayerSaveErrorHandlingTests`, hier fuer `CircuitWorkoutPlayerView.swift`
/// (4 Checkpoints) und `EnduranceIntervalPlayerView.swift` (4 Checkpoints) - je ein fuenfter,
/// `finishPreroll`, delegiert seit dem Vorlauf-Dedup-Fix an die geteilte
/// `finishTimedWorkoutPreroll` (siehe `TimedWorkoutPrerollSaveDedupTests`) statt einen eigenen
/// do/catch-Block zu haben. Beide rufen die geteilten `finishTimedSession`/
/// `discardTimedSession` aus `TimedWorkoutPlayerView.swift` auf - deren eigene Korrektheit ist
/// dort separat getestet, hier nur, dass beide Dateien den `Bool`-Rueckgabewert auswerten und
/// keinen `try?`/`modelContext.rollback()` mehr haben.
final class CircuitEnduranceSaveErrorHandlingTests: XCTestCase {
    private var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI")
    }

    private func source(_ file: String) throws -> String {
        try String(contentsOf: sourcesRoot.appendingPathComponent("Workout/\(file)"), encoding: .utf8)
    }

    private func stripLineComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let commentRange = line.range(of: "//") else { return line }
                return line[line.startIndex..<commentRange.lowerBound]
            }
            .joined(separator: "\n")
    }

    func testCircuitPlayerHasNoTryQuestionMarkSaveAndFourDoCatchCheckpoints() throws {
        let text = try source("CircuitWorkoutPlayerView.swift")
        XCTAssertFalse(text.contains("try? modelContext.save()"))
        XCTAssertFalse(stripLineComments(text).contains("modelContext.rollback()"))
        // 4 audit-named checkpoints: toggleExerciseChecked, completeCurrentRound,
        // beginRest, endRest. finishPreroll delegates to the shared
        // `finishTimedWorkoutPreroll` (Dedup-Fix) instead of its own do/catch -
        // see `TimedWorkoutPrerollSaveDedupTests`.
        XCTAssertEqual(text.components(separatedBy: "} catch {").count - 1, 4)
        XCTAssertTrue(text.contains("if !discardTimedSession(session, modelContext: modelContext, dismiss: dismiss) {"))
        XCTAssertTrue(text.contains("if !finishTimedSession("))
    }

    func testEndurancePlayerHasNoTryQuestionMarkSaveAndFourDoCatchCheckpoints() throws {
        let text = try source("EnduranceIntervalPlayerView.swift")
        XCTAssertFalse(text.contains("try? modelContext.save()"))
        XCTAssertFalse(stripLineComments(text).contains("modelContext.rollback()"))
        // 4 audit-named checkpoints: beginPhase, advancePhase(.work), pausePhase,
        // resumePhase. finishPreroll delegates to the shared
        // `finishTimedWorkoutPreroll` (Dedup-Fix) instead of its own do/catch -
        // see `TimedWorkoutPrerollSaveDedupTests`.
        XCTAssertEqual(text.components(separatedBy: "} catch {").count - 1, 4)
        XCTAssertTrue(text.contains("if !discardTimedSession(session, modelContext: modelContext, dismiss: dismiss) {"))
        XCTAssertTrue(text.contains("if !finishTimedSession("))
    }
}
