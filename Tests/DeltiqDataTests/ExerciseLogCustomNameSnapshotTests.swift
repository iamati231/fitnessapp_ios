#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Qualitaetsaudit (Modul Workout-Session/Log-Persistenz): `exerciseNameSnapshot`
/// wurde bisher nur aus `exercise?.name` (System-Name) gezogen, nie aus
/// `exercise?.customName` (Nutzer-Override, gewinnt laut `Exercise.customName`-
/// Doku "vor dem System-Namen in jedem Display-Pfad"). Nach einem Exercise-
/// Delete (DEL-051 `.nullify`) war ein vom Nutzer vergebener Custom-Name damit
/// dauerhaft verloren - `resolvedExerciseName` lieferte dann den generischen
/// System-Namen. Exakt dieselbe Bug-Klasse wie bei
/// `exerciseEnduranceSportKindSnapshot` (siehe ExerciseLogEnduranceSportKindTests).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class ExerciseLogCustomNameSnapshotTests: XCTestCase {

    var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func makeExercise(customName: String?) -> Exercise {
        let day = TrainingDay(name: "Push", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Bankdruecken", customName: customName, day: day)
        context.insert(exercise)
        day.exercises.append(exercise)
        return exercise
    }

    func testSnapshotPrefersCustomNameOverSystemNameAtLogCreationTime() {
        let exercise = makeExercise(customName: "Mein Bankdruecken-Variant")
        let log = ExerciseLog(setIndex: 0, weight: 80, reps: 5, rir: 2, exercise: exercise)
        context.insert(log)
        XCTAssertEqual(log.exerciseNameSnapshot, "Mein Bankdruecken-Variant")
        XCTAssertEqual(log.resolvedExerciseName, "Mein Bankdruecken-Variant")
    }

    func testSnapshotFallsBackToSystemNameWhenNoCustomNameIsSet() {
        let exercise = makeExercise(customName: nil)
        let log = ExerciseLog(setIndex: 0, weight: 80, reps: 5, rir: 2, exercise: exercise)
        context.insert(log)
        XCTAssertEqual(log.exerciseNameSnapshot, "Bankdruecken")
    }

    /// Zentraler Fund: nach dem Loeschen der `Exercise` muss der vom Nutzer
    /// vergebene Custom-Name erhalten bleiben, nicht auf den System-Namen
    /// zurueckfallen.
    func testResolvedExerciseNameSurvivesExerciseDeletionWithCustomName() throws {
        let exercise = makeExercise(customName: "Mein Bankdruecken-Variant")
        let log = ExerciseLog(setIndex: 0, weight: 80, reps: 5, rir: 2, exercise: exercise)
        context.insert(log)
        try context.save()

        context.delete(exercise)
        try context.save()

        XCTAssertNil(log.exercise, "Nullify-Regel: die Live-Referenz ist weg")
        XCTAssertEqual(log.resolvedExerciseName, "Mein Bankdruecken-Variant", "der Custom-Name muss trotz geloeschter Exercise erhalten bleiben")
    }

    /// Legacy-Randfall: ein Log ganz ohne Snapshot (vor DEL-051) faellt beim
    /// Live-Fallback ebenfalls zuerst auf `customName` zurueck, nicht direkt
    /// auf den System-Namen.
    func testLegacyLogWithoutSnapshotFallsBackToLiveCustomNameBeforeSystemName() {
        let exercise = makeExercise(customName: "Mein Bankdruecken-Variant")
        let log = ExerciseLog(setIndex: 0, weight: 80, reps: 5, rir: 2, exercise: exercise)
        context.insert(log)
        log.exerciseNameSnapshot = nil

        XCTAssertEqual(log.resolvedExerciseName, "Mein Bankdruecken-Variant")
    }
}
#endif
