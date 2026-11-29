import XCTest

/// Audit-Fund (Modul DeltiqHealth+DeltiqActivities): `startRestTimer(for:entry:setIndex:)`
/// rief vor jedem `restTimerActivity.startRestTimer(...)` zusaetzlich
/// `restTimerActivity.endRestTimer(reason: .skipped)` auf — redundant, da
/// `RestTimerActivityController.startRestTimer` sein eigenes Cleanup
/// (reuse-oder-respawn je nach `exerciseName`) bereits selbst macht, und
/// dieser Vorab-Call den DEL-112-Reuse-Pfad fuer JEDEN Aufruf unerreichbar
/// machte (die Activity war durch ihn immer schon `.ended`, bevor
/// `startRestTimer` ueberhaupt nachsah).
///
/// Kein ViewInspector/XCUITest-Harness vorhanden - folgt dem etablierten
/// Source-Inspection-Muster (siehe ActiveWorkoutViewLocalizedUnitsTests).
final class ActiveWorkoutViewRestTimerReuseTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/Workout/ActiveWorkoutView.swift"),
                encoding: .utf8
            )
        }
    }

    private func body(of signature: String, in text: String) throws -> Substring {
        guard let start = text.range(of: signature) else {
            XCTFail("\(signature) not found at the expected signature")
            return Substring("")
        }
        guard let end = text.range(of: "\n    }", range: start.upperBound..<text.endIndex) else {
            XCTFail("end of \(signature) not found")
            return Substring("")
        }
        return text[start.upperBound..<end.lowerBound]
    }

    func testStartRestTimerDoesNotRedundantlyEndTheActivityFirst() throws {
        let text = try source
        let b = try body(
            of: "private func startRestTimer(for exercise: Exercise, entry: TrainingDayContentSnapshot.ExerciseEntry, setIndex: Int) {",
            in: text
        )
        XCTAssertFalse(
            b.contains("restTimerActivity.endRestTimer"),
            "startRestTimer must not pre-emptively end the Live Activity — RestTimerActivityController.startRestTimer already handles reuse-or-respawn itself, and an extra end-call here defeats DEL-112's reuse path on every invocation"
        )
        XCTAssertTrue(
            b.contains("restTimerActivity.startRestTimer("),
            "startRestTimer must still request/update the Live Activity"
        )
    }
}
