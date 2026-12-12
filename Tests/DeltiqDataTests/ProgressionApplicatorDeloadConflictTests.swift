#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// F08 (docs/specifications/04_TESTS_UND_ABNAHME.md, Kernabnahme Dok. 03 §5:
/// "nicht dieselbe Übung gleichzeitig steigern und reduzieren") — deckt das
/// Zusammenspiel von `ProgressionApplicator` (laufende Übungsprogression)
/// und `DeloadManager` (Overreaching-Deload) ab, die bisher unabhängig
/// voneinander auf dasselbe `Exercise.suggestedWeight` schreiben.
///
/// **Gefundener Konflikt:** `DeloadManager.startDeload` halbiert bewusst das
/// Arbeitsgewicht und sichert das Original in `deloadOriginalWeight`, damit
/// `endDeload` es später wiederherstellen kann. Weil das reduzierte Gewicht
/// leichter ist, trifft der Nutzer in der Deload-Woche die obere
/// Wiederholungsgrenze mit sicherem RIR besonders leicht — `ProgressionApplicator`
/// kannte `deloadOriginalWeight` bisher nicht und schrieb `.increaseWeight`
/// trotzdem direkt auf `suggestedWeight`. Zwei Folgen, beide ein echter
/// Verstoß gegen Dok. 03 §5:
///   1. Dieselbe Übung wird in derselben Woche gleichzeitig reduziert
///      (Deload) und gesteigert (Progression) — ein widersprüchlicher
///      Vorschlag.
///   2. Der während der Deload-Woche erarbeitete Fortschritt geht beim
///      nächsten `endDeload()` stillschweigend verloren, weil dieser
///      unverändert den VOR dem Deload eingefrorenen `deloadOriginalWeight`
///      zurückschreibt — eine echte Datenverlust-Regression, kein reiner
///      Anzeige-Fehler.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class ProgressionApplicatorDeloadConflictTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    // MARK: - DeloadManager.startDeload factor validation (DEL-Audit)

    /// factor >= 1 wuerde Gewichte ERHOEHEN — guard muss das stumm ablehnen.
    func testStartDeloadWithFactorAboveOneChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 100, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        try context.save()

        let adjusted = try DeloadManager.startDeload(in: context, factor: 1.5)
        XCTAssertEqual(adjusted, 0, "factor > 1 darf keine Uebungen veraendern")
        XCTAssertEqual(squat.suggestedWeight, 100, "Gewicht muss unveraendert bleiben")
        XCTAssertNil(squat.deloadOriginalWeight, "kein Snapshot bei ungueltigem Faktor")
    }

    func testStartDeloadWithFactorOneChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 80, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        try context.save()

        let adjusted = try DeloadManager.startDeload(in: context, factor: 1.0)
        XCTAssertEqual(adjusted, 0, "factor == 1 ist keine Reduktion")
        XCTAssertNil(squat.deloadOriginalWeight)
    }

    func testStartDeloadWithZeroFactorChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 60, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        try context.save()

        let adjusted = try DeloadManager.startDeload(in: context, factor: 0)
        XCTAssertEqual(adjusted, 0, "factor == 0 waere Nullgewicht — Guard muss ablehnen")
        XCTAssertNil(squat.deloadOriginalWeight)
    }

    func testStartDeloadWithNaNChangesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 60, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        try context.save()

        let adjusted = try DeloadManager.startDeload(in: context, factor: .nan)
        XCTAssertEqual(adjusted, 0, "NaN darf keine Uebungen veraendern")
        XCTAssertNil(squat.deloadOriginalWeight)
    }

    /// Gegenprobe: der Standard-Faktor 0.5 laeuft weiterhin durch.
    func testStartDeloadWithDefaultFactorReducesWeight() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 100, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        try context.save()

        let adjusted = try DeloadManager.startDeload(in: context)
        XCTAssertEqual(adjusted, 1)
        XCTAssertEqual(squat.suggestedWeight, 50)
        XCTAssertEqual(squat.deloadOriginalWeight, 100)
    }

    /// Review PR #320: das Minimum 2,5 kg machte aus Gewichten bis 2,5 kg ein "reduziertes" Gewicht UEBER dem
    /// Original - und fror dafuer sogar einen Snapshot ein. Eine Reduktion erhoeht nie.
    func testStartDeloadNeverRaisesAWeightAtOrBelowTheSmallestStep() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        func lift(_ name: String, _ weight: Double) -> Exercise {
            let exercise = Exercise(
                name: name, exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
                suggestedWeight: weight, orderIndex: 0, targetRir: 2, isCompound: false, day: day
            )
            context.insert(exercise)
            return exercise
        }
        let light = lift("Fliegende", 2.0)
        let exactlyOneStep = lift("Lateral Raise", 2.5)
        let heavy = lift("Back Squat", 100)
        try context.save()

        let adjusted = try DeloadManager.startDeload(in: context)

        XCTAssertEqual(adjusted, 1, "nur die Uebung, die sich wirklich senken laesst")
        XCTAssertEqual(light.suggestedWeight, 2.0, "vorher: 2,5 kg - ein 'Deload', der das Gewicht erhoehte")
        XCTAssertNil(light.deloadOriginalWeight, "kein Snapshot fuer eine unveraenderte Uebung")
        XCTAssertEqual(exactlyOneStep.suggestedWeight, 2.5)
        XCTAssertNil(exactlyOneStep.deloadOriginalWeight)
        XCTAssertEqual(heavy.suggestedWeight, 50)
        XCTAssertEqual(heavy.deloadOriginalWeight, 100)
    }

    func testIncreaseWeightIsVetoedToHoldWhileAnExerciseHasAPendingDeloadSnapshot() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 50, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)

        // Aktiver Deload: `startDeload` haette hier `deloadOriginalWeight = 100`
        // gesetzt und `suggestedWeight` auf 50 halbiert — direkt konstruiert,
        // um `DeloadManager` nicht ein zweites Mal zu testen.
        squat.deloadOriginalWeight = 100
        squat.suggestedWeight = 50

        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: true, day: day)
        context.insert(session)

        // Obere Wiederholungsgrenze (10) mit sicherem RIR (>= 2) getroffen —
        // das leichtere Deload-Gewicht macht genau das wahrscheinlich.
        let log = ExerciseLog(setIndex: 0, weight: 50, reps: 10, rir: 3, exercise: squat, session: session)
        context.insert(log)
        try context.save()

        let outcomes = ProgressionApplicator.apply(to: session, in: context)

        XCTAssertTrue(
            outcomes.isEmpty,
            "waehrend eine Uebung auf ihre Deload-Rueckstellung wartet, darf Progression keine Steigerung feiern: \(outcomes)"
        )
        XCTAssertEqual(
            squat.suggestedWeight, 50,
            "das reduzierte Deload-Gewicht darf nicht durch eine gleichzeitige Progressions-Steigerung ueberschrieben werden"
        )
        XCTAssertEqual(squat.deloadOriginalWeight, 100, "der eingefrorene Originalwert bleibt fuer endDeload unveraendert")
    }

    /// Gegenprobe: ohne aktiven Deload (Normalfall) bleibt die Steigerung
    /// unveraendert moeglich — kein pauschales Veto, nur fuer Uebungen mit
    /// tatsaechlich offenem Deload-Snapshot.
    func testIncreaseWeightStillAppliesNormallyWithoutAnActiveDeload() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 100, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: true, day: day)
        context.insert(session)
        let log = ExerciseLog(setIndex: 0, weight: 100, reps: 10, rir: 3, exercise: squat, session: session)
        context.insert(log)
        try context.save()

        let outcomes = ProgressionApplicator.apply(to: session, in: context)

        XCTAssertEqual(outcomes.count, 1)
        guard case .increaseWeight = outcomes.first?.action else {
            return XCTFail("ohne Deload-Konflikt muss die normale Steigerung weiterhin greifen: \(outcomes)")
        }
        XCTAssertEqual(squat.suggestedWeight, 102.5)
    }

    /// Bug-Fix #225: ein Abwaerts-Verdikt darf nie auf 0 (oder darunter) fallen - ein Arbeitsgewicht von 0 kg
    /// ist fuer Strength-Uebungen keine sinnvolle Vorgabe. Damals wurde bei 2 kg und Schrittweite 2,5 auf die
    /// Schrittweite "geflootet" (also auf 2,5 kg). Das war eine ERHOEHUNG im Namen einer Reduktion; seit dem
    /// Review von PR #320 gilt: Liegt das Gewicht nicht ueber der Schrittweite, gibt es nichts Niedrigeres -
    /// die Vorgabe bleibt, es gibt keinen Abwaerts-Hinweis. Der Boden bei einer Schrittweite gilt weiter, wenn
    /// sich noch etwas senken laesst (4 kg -> 2,5 kg: `ProgressionApplicatorTargetRIRTests`).
    func testDeloadBelowTheStepSizeKeepsTheWeightInsteadOfZeroingOrRaisingIt() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let curl = Exercise(
            name: "Curl", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 2, orderIndex: 0, targetRir: 2, isCompound: false, day: day
        )
        context.insert(curl)
        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: true, day: day)
        context.insert(session)

        // Untere Rep-Grenze (8) klar verfehlt UND rir <= 0 -> catastrophicFail -> .deload.
        let log = ExerciseLog(setIndex: 0, weight: 2, reps: 5, rir: 0, exercise: curl, session: session)
        context.insert(log)
        try context.save()

        let outcomes = ProgressionApplicator.apply(to: session, in: context)

        XCTAssertTrue(outcomes.isEmpty, "nichts Niedrigeres moeglich: Halten statt Pseudo-Deload: \(outcomes)")
        XCTAssertEqual(
            curl.suggestedWeight, 2,
            "2 kg - 2,5 kg Schrittweite waere negativ: weder auf 0 fallen noch auf 2,5 kg steigen"
        )
    }

    /// `evaluateOnly` (WorkoutSummary-Replay) muss dieselbe Vetoregel zeigen
    /// wie `apply` — sonst wuerde die Celebration-Anzeige einen Erfolg
    /// feiern, den `apply` tatsaechlich gar nicht geschrieben hat.
    func testEvaluateOnlyMirrorsTheSameDeloadVetoAsApply() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Push A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let squat = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), sets: 1, repsMin: 8, repsMax: 10,
            suggestedWeight: 50, orderIndex: 0, targetRir: 2, isCompound: true, day: day
        )
        context.insert(squat)
        squat.deloadOriginalWeight = 100
        let session = WorkoutSession(startTime: Date(), endTime: Date(), isCompleted: true, day: day)
        context.insert(session)
        let log = ExerciseLog(setIndex: 0, weight: 50, reps: 10, rir: 3, exercise: squat, session: session)
        context.insert(log)
        try context.save()

        let outcomes = ProgressionApplicator.evaluateOnly(for: session)
        XCTAssertTrue(outcomes.isEmpty, "Replay-Anzeige darf keine Steigerung zeigen, die `apply` ebenfalls verweigert: \(outcomes)")
    }
}
#endif
