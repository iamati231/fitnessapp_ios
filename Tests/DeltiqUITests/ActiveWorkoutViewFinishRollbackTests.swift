import XCTest

/// Audit-Fund (Modul 19, aktives Training). Der Abschluss mutierte `session.isCompleted`/Timing/Totals/
/// `Exercise.suggestedWeight` und fuegte `PersonalRecordEntry`-Zeilen ein, BEVOR `save()` lief. Schlug der Save fehl,
/// blieb all das im Speicher stehen. Der Abschluss liegt jetzt in `SessionCompletion` (Review TR3-04); das Verhalten
/// prueft `SessionCompletionTests` (nur in der CI), hier steht die Quelltext-Pruefung.
///
/// Kein ViewInspector/XCUITest-Harness vorhanden - folgt dem etablierten
/// Source-Inspection-Muster (siehe RootViewAppTourTimingTests).
final class ActiveWorkoutViewFinishRollbackTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent(path),
            encoding: .utf8
        )
    }

    private var completeBody: Substring {
        get throws {
            let text = try source("Sources/DeltiqData/SessionCompletion.swift")
            let start = try XCTUnwrap(text.range(of: "public static func complete("), "complete() not found")
            let end = try XCTUnwrap(text.range(of: "\n    }", range: start.upperBound..<text.endIndex))
            return text[start.upperBound..<end.lowerBound]
        }
    }

    func testPreMutationStateIsSnapshottedBeforeAnyMutation() throws {
        let body = try completeBody
        let snapshot = try XCTUnwrap(body.range(of: "let priorInsertedIDs"))
        let firstMutation = try XCTUnwrap(body.range(of: "session.finalizeTiming("))
        XCTAssertTrue(snapshot.lowerBound < firstMutation.lowerBound,
                      "the rollback snapshot must be taken before the session changes")
        XCTAssertTrue(try XCTUnwrap(body.range(of: "try save(context)")).lowerBound > firstMutation.lowerBound)
    }

    func testCatchBlockRestoresSessionFieldsAndIsCompleted() throws {
        let body = try completeBody
        let catchRange = try XCTUnwrap(body.range(of: "} catch {"), "a catch block must surround the save")
        let catchBody = body[catchRange.upperBound...]

        for restored in [
            "session.isCompleted = false", "session.startTime = priorStartTime", "session.endTime = priorEndTime",
            "session.durationMinutes = priorDurationMinutes", "session.totalSets = priorTotalSets",
            "session.totalVolumeKg = priorTotalVolumeKg", "session.exerciseCount = priorExerciseCount",
            "session.sessionFeeling = priorSessionFeeling", "session.gear = priorSessionGear",
            "gear.currentDistanceKm = priorGearKm", "throw error",
        ] {
            XCTAssertTrue(catchBody.contains(restored), restored)
        }
    }

    func testCatchBlockRestoresSuggestedWeightsAndDeletesNewlyInsertedModels() throws {
        let body = try completeBody
        let catchRange = try XCTUnwrap(body.range(of: "} catch {"))
        let catchBody = body[catchRange.upperBound...]

        XCTAssertTrue(catchBody.contains("exercise.suggestedWeight = weight"),
                      "Exercise.suggestedWeight changes from ProgressionApplicator.apply must be reverted on a failed save")
        XCTAssertTrue(catchBody.contains("context.delete(inserted)"),
                      "PersonalRecordEntry rows inserted by PersonalRecordSync.recordPRs must be deleted on a failed save")
        XCTAssertFalse(catchBody.contains("context.rollback()"),
                       "must not use a blanket rollback() - it would also discard independent, unrelated pending changes elsewhere in the shared context (repo convention)")
    }

    func testTheViewUsesTheSharedCompletionAndStopsOnFailure() throws {
        let text = try source("Sources/DeltiqUI/Workout/ActiveWorkoutView.swift")
        let start = try XCTUnwrap(text.range(of: "private func finishWorkout(gear: Gear?, feeling: Int) {"))
        let end = try XCTUnwrap(text.range(of: "\n    }", range: start.upperBound..<text.endIndex))
        let body = text[start.upperBound..<end.lowerBound]

        XCTAssertTrue(body.contains("try SessionCompletion.complete("))
        let catchRange = try XCTUnwrap(body.range(of: "} catch {"))
        let catchEnd = try XCTUnwrap(body.range(of: "\n        }", range: catchRange.upperBound..<body.endIndex))
        XCTAssertTrue(body[catchRange.upperBound..<catchEnd.lowerBound].contains("return"))
    }
}
