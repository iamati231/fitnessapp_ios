#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// P5.1 (docs/NEUE_SPEZIFIKATION_P0_AUDIT.md): beweist END-TO-END (echter
/// `ModelContext`), dass `PlanEquipmentAdaptationApplier` dieselbe
/// `PlanEquipmentChecker`/`ExerciseSubstitutionEngine`-Logik, die
/// `TemplatePreviewView` bereits VOR der Instanziierung nutzt, jetzt auch auf
/// einen bereits existierenden, live gespeicherten `TrainingPlan` anwenden
/// kann — die Luecke, die P5.1 schliesst (vorher gab es dafuer ueberhaupt
/// keinen Pfad, siehe Datei-Dokumentation des Typs).
///
/// Linux-Hinweis: wie jeder `DeltiqDataTests`-Test (SwiftData) in diesem
/// Projekt nur kompiliert, nicht lokal ausgefuehrt — laeuft auf dem naechsten
/// Codemagic-Build (macOS).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class PlanEquipmentAdaptationApplierTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    @discardableResult
    private func makePlan(exercises: [(name: String, repsMax: Int)]) -> TrainingPlan {
        let plan = TrainingPlan(name: "Test", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Tag 1", weekday: 2, type: .legs, plan: plan)
        day.generatorSequenceIndex = 1
        context.insert(day)
        for (index, item) in exercises.enumerated() {
            let exercise = Exercise(
                name: item.name, sets: 3, repsMin: 8, repsMax: item.repsMax,
                restSeconds: 90, orderIndex: index, day: day
            )
            context.insert(exercise)
        }
        return plan
    }

    private var kettlebellOnlyProfile: UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        profile.availability[.kettlebell] = .available
        profile.confirmRemainingAsUnavailable()
        return profile
    }

    /// Review PL2-19: Vorlagenplaene haben keinen Tages-Index - die Reihenfolge folgt dann dem Wochentag.
    func testDaysWithoutAnIndexAreOrderedByWeekday() {
        let plan = TrainingPlan(name: "Test", isActive: true)
        context.insert(plan)
        for (name, weekday) in [("Sonntag", 1), ("Freitag", 6), ("Montag", 2)] {
            context.insert(TrainingDay(name: name, weekday: weekday, type: .legs, plan: plan))
        }

        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)
        )

        XCTAssertEqual(draft.adaptedDays.map(\.name), ["Montag", "Freitag", "Sonntag"])
    }

    // MARK: - check(plan:against:)

    func testCheckReturnsAvailableWhenProfileSupportsEveryExercise() {
        let plan = makePlan(exercises: [(name: "Goblet Squat", repsMax: 12)])
        let status = PlanEquipmentAdaptationApplier.check(plan: plan, against: kettlebellOnlyProfile)
        XCTAssertTrue(status.isAvailable)
    }

    func testCheckReturnsUnavailableWhenAnExerciseIsMissingRequiredEquipment() {
        let plan = makePlan(exercises: [(name: "Back Squat", repsMax: 12)])
        let status = PlanEquipmentAdaptationApplier.check(plan: plan, against: kettlebellOnlyProfile)
        XCTAssertTrue(status.isUnavailable)
    }

    // MARK: - preview(...) + apply(...)

    /// Kernfall: "Back Squat" (Langhantel) passt nicht zum Kettlebell-only-
    /// Profil, hat aber eine reviewte Regel ("Back Squat" -> "Goblet Squat" bei
    /// Nicht-Kraft-Ziel + repsMax >= 10) — `apply` muss sie TATSAECHLICH im
    /// `ModelContext` archivieren + ersetzen, nicht nur in einer Vorschau.
    func testApplyArchivesTheOriginalAndInsertsAReviewedReplacement() throws {
        let plan = makePlan(exercises: [(name: "Back Squat", repsMax: 12)])
        let profile = kettlebellOnlyProfile
        let context_ = SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)

        let draft = PlanEquipmentAdaptationApplier.preview(plan: plan, against: profile, context: context_)
        XCTAssertFalse(draft.replacements.isEmpty, "Vorbedingung: die Regel muss hier tatsaechlich greifen")

        let applied = PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)
        XCTAssertEqual(applied, 1)

        let day = try XCTUnwrap(plan.days.first)
        let original = try XCTUnwrap(day.exercises.first { $0.name == "Back Squat" })
        XCTAssertTrue(original.isArchived, "Original darf NICHT geloescht, nur archiviert werden (Historie bleibt dran)")

        let replacement = try XCTUnwrap(day.activeExercises.first { $0.name == "Goblet Squat" })
        XCTAssertTrue(replacement.swappedFromOriginal === original)
        XCTAssertEqual(replacement.orderIndex, original.orderIndex, "Anzeige-Reihenfolge muss erhalten bleiben")
        XCTAssertEqual(day.activeExercises.count, 1, "Die archivierte Original-Uebung darf nicht mehr als aktiv zaehlen")
    }

    /// Review PL2-04: was der Nutzer an der Uebung eingestellt hat, wandert auf den Ersatz (wie beim Ortswechsel).
    func testTheReplacementKeepsSupersetNotesAndProgressionSettings() throws {
        let plan = makePlan(exercises: [(name: "Back Squat", repsMax: 12), (name: "Kettlebell Swing", repsMax: 12)])
        let day = try XCTUnwrap(plan.days.first)
        let original = try XCTUnwrap(day.exercises.first { $0.name == "Back Squat" })
        let superset = UUID()
        day.exercises.forEach { $0.supersetId = superset }
        original.notes = "Langsam ablassen"
        original.smartProgressionEnabled = false
        original.progressionStep = 1.25
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))

        XCTAssertEqual(PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context), 1)

        let replacement = try XCTUnwrap(day.activeExercises.first { $0.swappedFromOriginal === original })
        XCTAssertEqual(replacement.supersetId, superset)
        XCTAssertEqual(replacement.notes, "Langsam ablassen")
        XCTAssertFalse(replacement.smartProgressionEnabled)
        XCTAssertEqual(replacement.progressionStep, 1.25)
    }

    /// P3.3-Prinzip ("Vorschau und Instanziierung duerfen nie auseinander-
    /// laufen") uebertragen auf P5.1: `apply` darf AUSSCHLIESSLICH die in
    /// `draft.replacements` benannten Slots anfassen — jede andere Uebung
    /// (inkl. einer bereits individuell editierten) bleibt exakt dasselbe
    /// Objekt.
    func testApplyLeavesUnrelatedExercisesUntouched() throws {
        let plan = makePlan(exercises: [
            (name: "Back Squat", repsMax: 12),
            (name: "Goblet Squat", repsMax: 12)
        ])
        let profile = kettlebellOnlyProfile
        let context_ = SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)

        let day = try XCTUnwrap(plan.days.first)
        let untouchedOriginal = try XCTUnwrap(day.exercises.first { $0.name == "Goblet Squat" })

        let draft = PlanEquipmentAdaptationApplier.preview(plan: plan, against: profile, context: context_)
        PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)

        let stillThere = try XCTUnwrap(day.activeExercises.first { $0.name == "Goblet Squat" && $0.persistentModelID == untouchedOriginal.persistentModelID })
        XCTAssertFalse(stillThere.isArchived)
        XCTAssertNil(stillThere.swappedFromOriginal, "Die bereits kompatible Uebung darf nie als 'ersetzt' markiert werden")
    }

    // MARK: - archiveUnresolved(...)

    /// Mehrere Luecken am selben Tag: jede wird ausgeblendet, nicht nur die erste, und ein passender
    /// Ortswechsel holt alles zurueck.
    func testEveryUnresolvedExerciseOfADayIsHiddenAndCanComeBack() throws {
        let names = ["Leg Extension", "Back Squat", "Leg Press", "Cable Pulldown"]
        let plan = makePlan(exercises: names.map { (name: $0, repsMax: 12) })
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))

        PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)
        let hidden = PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: context)

        XCTAssertEqual(hidden, ["Leg Extension", "Leg Press", "Cable Pulldown"])
        let day = try XCTUnwrap(plan.days.first)
        XCTAssertEqual(day.activeExercises.map(\.name), ["Goblet Squat"])

        PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }.map(\.name), names)
    }

    /// Was die Anpassung ausgeblendet hat, kommt auf seinen Platz zurueck, auch wenn inzwischen umsortiert wurde.
    func testAHiddenExerciseComesBackBetweenReorderedOnes() throws {
        let plan = makePlan(exercises: ["Leg Press", "Goblet Squat", "Kettlebell Swing"].map { (name: $0, repsMax: 12) })
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))
        PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)
        PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: context)
        try context.save()
        let day = try XCTUnwrap(plan.days.first)
        XCTAssertEqual(day.activeExercises.map(\.name).sorted(), ["Goblet Squat", "Kettlebell Swing"], "Vorbedingung")
        // Wie ein Zug im Tageseditor: die sichtbaren Zeilen werden ab 0 neu nummeriert.
        try XCTUnwrap(day.activeExercises.first { $0.name == "Kettlebell Swing" }).orderIndex = 0
        try XCTUnwrap(day.activeExercises.first { $0.name == "Goblet Squat" }).orderIndex = 1

        PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        let rows = day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }
        XCTAssertEqual(rows.map(\.name), ["Leg Press", "Kettlebell Swing", "Goblet Squat"])
        XCTAssertEqual(rows.map(\.orderIndex), [0, 1, 2])
    }

    /// Frueher ausgeblendet, von Hand neu angelegt und erneut ersetzt: zurueck kommt eine, nicht beide Zeilen.
    func testReplacingAReaddedExerciseForgetsTheOlderHiddenCopy() throws {
        try assertOnlyOneCopyReturns("Back Squat", expectedActive: ["Goblet Squat"]) { plan, draft in
            PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)
        }
    }

    /// Dasselbe, wenn es fuer die neue Zeile keinen Ersatz gibt.
    func testHidingAReaddedExerciseForgetsTheOlderHiddenCopy() throws {
        try assertOnlyOneCopyReturns("Leg Press", expectedActive: []) { plan, draft in
            PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: context)
        }
    }

    /// Die aeltere Zeile steht hinter einem Ersatz statt ausgeblendet: auch dann kommt nur eine zurueck.
    func testReplacingAReaddedCopyOfASubstitutedExerciseKeepsOne() throws {
        try assertOneCopyAfterReadding("Back Squat") { plan, draft in
            PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)
        }
    }

    func testHidingAReaddedCopyOfASubstitutedExerciseKeepsOne() throws {
        try assertOneCopyAfterReadding("Leg Press") { plan, draft in
            PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: context)
        }
    }

    /// Ersetzen und Ausblenden sind eine Aktion: ein doppelt angelegtes Paar, von dem eines ersetzt und eines
    /// ausgeblendet wird, kommt vollstaendig zurueck.
    func testReplacingAndHidingAreOneActionForAPair() throws {
        let plan = makePlan(exercises: [(name: "Back Squat", repsMax: 12), (name: "Back Squat", repsMax: 12)])
        let day = try XCTUnwrap(plan.days.first)
        let preview = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))
        let first = try XCTUnwrap(preview.replacements.first { $0.slot.exerciseIndex == 0 })
        let draft = PlanAdaptationDraft(
            sourceVariant: preview.sourceVariant, adaptedDays: preview.adaptedDays, replacements: [first],
            unresolved: [UnresolvedExercise(slot: ExerciseSlot(dayIndex: 0, exerciseIndex: 1),
                                            exerciseName: "Back Squat", reason: .noApprovedSubstitute)],
            finalEquipmentStatus: preview.finalEquipmentStatus, validatorBlockers: [])

        XCTAssertEqual(PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context), 1)
        _ = PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: context)
        try context.save()
        PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.map(\.name), ["Back Squat", "Back Squat"])
    }

    private func assertOneCopyAfterReadding(_ name: String, adapt: (TrainingPlan, PlanAdaptationDraft) -> Void) throws {
        let plan = makePlan(exercises: [(name: name, repsMax: 12)])
        let day = try XCTUnwrap(plan.days.first)
        let older = try XCTUnwrap(day.exercises.first)
        older.isArchived = true
        context.insert(Exercise(name: "Goblet Squat", orderIndex: 0, swappedFromOriginal: older, day: day))
        context.insert(Exercise(name: name, sets: 3, repsMin: 8, repsMax: 12, orderIndex: 1, day: day))
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))

        adapt(plan, draft)
        try context.save()
        PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.filter { $0.name == name }.count, 1)
    }

    private func assertOnlyOneCopyReturns(
        _ name: String, expectedActive: [String], adapt: (TrainingPlan, PlanAdaptationDraft) -> Void
    ) throws {
        let plan = makePlan(exercises: [(name: name, repsMax: 12)])
        let day = try XCTUnwrap(plan.days.first)
        let older = try XCTUnwrap(day.exercises.first)
        older.isArchived = true
        older.archivedByEnvironmentChange = true
        context.insert(Exercise(name: name, sets: 3, repsMin: 8, repsMax: 12, orderIndex: 0, day: day))
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))

        adapt(plan, draft)
        XCTAssertEqual(day.activeExercises.map(\.name), expectedActive)
        try context.save()
        PlanEnvironmentMigrator.restoreOriginals(plan: plan, toEnvironment: .gym, modelContext: context)
        try context.save()

        XCTAssertEqual(day.activeExercises.map(\.name), [name])
    }

    /// Nach dem Zurueckholen koennen zwei Zeilen dieselbe Reihenfolge-Nummer tragen: auch dann verschwindet, was
    /// als "wird ausgeblendet" gelistet war.
    func testTiedOrderNumbersDoNotLeaveAListedExerciseVisible() throws {
        let plan = makePlan(exercises: [(name: "Back Squat", repsMax: 12), (name: "Leg Press", repsMax: 12)])
        let day = try XCTUnwrap(plan.days.first)
        day.exercises.forEach { $0.orderIndex = 0 }
        let draft = PlanEquipmentAdaptationApplier.preview(
            plan: plan, against: kettlebellOnlyProfile,
            context: SubstitutionContext(goal: .hypertrophy, experienceTrack: nil))

        XCTAssertEqual(PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context), 1)
        let hidden = PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: context)

        XCTAssertEqual(hidden, ["Leg Press"])
        XCTAssertEqual(day.activeExercises.map(\.name), ["Goblet Squat"])
    }

    func testApplyDoesNothingWhenEverythingIsAlreadyAvailable() throws {
        let plan = makePlan(exercises: [(name: "Goblet Squat", repsMax: 12)])
        let profile = kettlebellOnlyProfile
        let context_ = SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)

        let draft = PlanEquipmentAdaptationApplier.preview(plan: plan, against: profile, context: context_)
        XCTAssertTrue(draft.replacements.isEmpty)

        let applied = PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: context)
        XCTAssertEqual(applied, 0)

        let day = try XCTUnwrap(plan.days.first)
        XCTAssertEqual(day.exercises.count, 1, "Keine neue Uebung darf ohne echten Replacement-Eintrag entstehen")
    }
}
#endif
