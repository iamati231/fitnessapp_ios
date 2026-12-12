import XCTest
@testable import DeltiqCore

/// Austausch einer Uebung im laufenden Workout - reine Core-Anteile: das additive Snapshot-Feld
/// `replacesInstanceID` (Rueckwaertskompatibilitaet), die Scope-Semantik und die Entscheidungshilfe fuer den Dialog
/// (ausschliessbare Geraete, Ersatzkandidaten mit hypothetischem Ausschluss). Die SwiftData-Seite steht in
/// `SessionExerciseReplacerTests` (DeltiqDataTests).
final class ExerciseReplacementTests: XCTestCase {

    // MARK: - Snapshot-Vertrag (additives Feld)

    private func makeEntry(replacesInstanceID: UUID?) -> TrainingDayContentSnapshot.ExerciseEntry {
        TrainingDayContentSnapshot.ExerciseEntry(
            orderIndex: 2, instanceID: UUID(), exerciseTemplateID: nil, nameSnapshot: "Kniebeuge", customNameSnapshot: nil,
            role: .workingSet, supersetId: nil, isCardio: false, isTimeBased: false, cardioEquipment: .none,
            sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120, targetRir: 2,
            targetDistanceKm: nil, targetDurationMinutes: nil, replacesInstanceID: replacesInstanceID
        )
    }

    private func makeSnapshot(_ entries: [TrainingDayContentSnapshot.ExerciseEntry]) -> TrainingDayContentSnapshot {
        TrainingDayContentSnapshot(
            dayNameSnapshot: "Beine", dayCustomNameSnapshot: nil, dayLocalizationKeySnapshot: nil, weekday: 2,
            dayType: .legs, timeFormat: nil, timeCapMinutes: nil, circuitRounds: nil, circuitRestSeconds: nil,
            circuitMode: nil, exercises: entries
        )
    }

    func testReplacesInstanceIDSurvivesAnEncodeDecodeRoundtrip() throws {
        let replaced = UUID()
        let json = try XCTUnwrap(makeSnapshot([makeEntry(replacesInstanceID: replaced)]).encodedJSON())
        guard case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("der Snapshot muss lesbar bleiben")
        }
        XCTAssertEqual(decoded.exercises.first?.replacesInstanceID, replaced)
    }

    /// Altbestand: ein Snapshot ohne den Key bleibt lesbar, gilt als "nie ersetzt" und braucht keinen
    /// Schemaversions-Sprung (gleiches Muster wie `instanceID`).
    func testSnapshotWithoutTheKeyDecodesAsNeverReplacedAndKeepsTheSchemaVersion() throws {
        let json = try XCTUnwrap(makeSnapshot([makeEntry(replacesInstanceID: nil)]).encodedJSON())
        XCTAssertFalse(json.contains("replacesInstanceID"), "nil wird nicht geschrieben - exakt das Format des Altbestands")
        guard case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("der Snapshot muss lesbar bleiben")
        }
        XCTAssertNil(decoded.exercises.first?.replacesInstanceID)
        XCTAssertEqual(decoded.schemaVersion, TrainingDayContentSnapshot.currentSchemaVersion)
    }

    func testEntryPlanSpecCarriesTheFrozenPrescription() {
        let spec = makeEntry(replacesInstanceID: nil).planSpec
        XCTAssertEqual(spec.name, "Kniebeuge")
        XCTAssertEqual(spec.sets, 4)
        XCTAssertEqual(spec.repsMin, 6)
        XCTAssertEqual(spec.repsMax, 8)
        XCTAssertEqual(spec.restSeconds, 120)
        XCTAssertEqual(spec.targetRir, 2)
        XCTAssertEqual(spec.role, .workingSet)
        XCTAssertFalse(spec.isCardio)
        XCTAssertFalse(spec.isTimeBased)
    }

    // MARK: - Scope

    func testOnlyTheSessionOnlyScopeLeavesThePlanAlone() {
        XCTAssertFalse(ExerciseReplacementScope.thisSessionOnly.changesPlan)
        XCTAssertTrue(ExerciseReplacementScope.permanentInPlan.changesPlan)
        XCTAssertTrue(ExerciseReplacementScope.permanentAndExcludeEquipment(.barbell).changesPlan)
    }

    func testOnlyTheExcludeScopeNamesAnEquipmentItem() {
        XCTAssertNil(ExerciseReplacementScope.thisSessionOnly.excludedEquipment)
        XCTAssertNil(ExerciseReplacementScope.permanentInPlan.excludedEquipment)
        XCTAssertEqual(ExerciseReplacementScope.permanentAndExcludeEquipment(.kettlebell).excludedEquipment, .kettlebell)
    }

    // MARK: - Ausschliessbare Geraete

    func testExcludableItemsAreTheRequiredItemsNotAlreadyUnavailable() throws {
        let required = try XCTUnwrap(ExerciseLibraryData.byName["Goblet Squat"]?.equipmentRequirement?.referencedItems)
        XCTAssertEqual(required, [.kettlebell, .dumbbell], "Vorbedingung: Goblet Squat braucht Kettlebell ODER Kurzhantel")

        XCTAssertEqual(
            Set(ExerciseReplacementAdvisor.excludableItems(forExerciseNamed: "Goblet Squat", in: UserEquipmentProfile())),
            required, "ohne Angaben kann der Nutzer jedes der beiden Geraete melden"
        )

        var noDumbbell = UserEquipmentProfile()
        noDumbbell.availability[.dumbbell] = .unavailable
        XCTAssertEqual(
            ExerciseReplacementAdvisor.excludableItems(forExerciseNamed: "Goblet Squat", in: noDumbbell), [.kettlebell],
            "ein schon ausgeschlossenes Geraet wird nicht noch einmal angeboten"
        )
    }

    func testNothingIsExcludableForBodyweightAndUnknownExercises() throws {
        let bodyweight = try XCTUnwrap(
            ExerciseLibraryData.all.first { ($0.equipmentRequirement?.referencedItems ?? []).isEmpty },
            "Vorbedingung: der Katalog enthaelt eine Uebung ohne Geraete-Anforderung"
        )
        XCTAssertEqual(ExerciseReplacementAdvisor.excludableItems(forExerciseNamed: bodyweight.name, in: UserEquipmentProfile()), [])
        XCTAssertEqual(ExerciseReplacementAdvisor.excludableItems(forExerciseNamed: "Gibt es nicht", in: UserEquipmentProfile()), [])
    }

    // MARK: - Ersatzkandidaten

    private func spec(of template: ExerciseTemplateSpec) -> ExerciseSpec {
        ExerciseSpec(name: template.name, sets: 3, repsMin: 8, repsMax: 12)
    }

    /// Option 3 rechnet den Ausschluss schon in die Kandidatenliste ein: der gewaehlte Ersatz darf das gemeldete Geraet
    /// nie brauchen - sonst waere er nach dem Ausschluss selbst nicht mehr planbar.
    func testCandidatesNeverNeedTheItemThatIsBeingExcluded() throws {
        let profile = UserEquipmentProfile.gymFull
        let original = try XCTUnwrap(
            ExerciseLibraryData.all.first { template in
                template.equipment == .barbell && !template.isCardio
                    && ExerciseReplacementAdvisor.candidates(replacing: spec(of: template), siblings: [], profile: profile)
                        .contains { $0.equipment == .barbell }
            },
            "Vorbedingung: eine Langhantel-Uebung mit mindestens einer Langhantel-Alternative"
        )

        let withoutBarbell = ExerciseReplacementAdvisor.candidates(
            replacing: spec(of: original), siblings: [], profile: profile, excluding: .barbell
        )
        XCTAssertFalse(withoutBarbell.isEmpty)
        XCTAssertFalse(withoutBarbell.contains { $0.equipment == .barbell }, "kein Kandidat darf die Langhantel brauchen")
        var hypothetical = profile
        hypothetical.availability[.barbell] = .unavailable
        XCTAssertTrue(
            withoutBarbell.allSatisfy { $0.equipmentRequirement?.evaluate(against: hypothetical).isSatisfied == true },
            "jeder Kandidat muss auch OHNE Langhantel definitiv planbar sein"
        )
    }

    func testCandidatesAreEmptyForUnknownExercises() {
        XCTAssertEqual(
            ExerciseReplacementAdvisor.candidates(
                replacing: ExerciseSpec(name: "Gibt es nicht", sets: 3, repsMin: 8, repsMax: 12),
                siblings: [], profile: .gymFull
            ), []
        )
    }

    /// Ein Ersatz ist nie schwerer als die Plan-Vorgabe (die Erfahrungsgrenze ist die Schwierigkeit des Originals).
    func testCandidatesAreNeverHarderThanTheOriginal() throws {
        func rank(_ level: DifficultyLevel) -> Int {
            switch level {
            case .beginner: return 0
            case .intermediate: return 1
            case .advanced: return 2
            }
        }
        let original = try XCTUnwrap(ExerciseLibraryData.byName["Goblet Squat"])
        XCTAssertEqual(original.difficultyLevel, .beginner, "Vorbedingung: Goblet Squat ist eine Einsteiger-Uebung")
        let candidates = ExerciseReplacementAdvisor.candidates(replacing: spec(of: original), siblings: [], profile: .gymFull)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertTrue(candidates.allSatisfy { rank($0.difficultyLevel) <= rank(original.difficultyLevel) })
    }

    func testCandidatesSkipExercisesTheDayAlreadyHas() throws {
        let original = try XCTUnwrap(ExerciseLibraryData.byName["Goblet Squat"])
        let all = ExerciseReplacementAdvisor.candidates(replacing: spec(of: original), siblings: [], profile: .gymFull)
        let taken = try XCTUnwrap(all.first)
        let rest = ExerciseReplacementAdvisor.candidates(
            replacing: spec(of: original), siblings: [spec(of: taken)], profile: .gymFull
        )
        XCTAssertFalse(rest.contains { $0.name == taken.name }, "was der Tag schon traegt, wird nicht noch einmal angeboten")
    }
}
