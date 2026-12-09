import XCTest
@testable import DeltiqCore

/// P1-Review (Issue #314), Punkt 2: "Der Test mit missing.count <= 113 ist ein
/// Regressions-Ceiling, kein Nachweis vollstaendiger Trainingsplanabdeckung."
/// Die bestehenden Eligibility-Tests (`ExerciseEligibilityGateTests.
/// testStrictModeCoverage_GifMappingGapDoesNotGrow`, `PlanGeneratorTests.
/// testAllHardcodedCardioCandidatesAreEligibleInTheLibrary`,
/// `ProgramTemplatesTests.testNoTemplateReferencesAnExerciseIneligibleInTheLibrary`)
/// rufen `ExerciseEligibilityGate.isEligible` durchweg OHNE
/// `isStrictGateActive: true` auf — sie pruefen also nur den heute produktiven,
/// NICHT-strikten Modus. Diese Datei prueft zusaetzlich explizit, was mit
/// `isStrictGateActive: true` passieren WUERDE, ohne die globale Konstante
/// selbst umzuschalten (bleibt `false`, siehe
/// `ExerciseEligibilityGate.isStrictGateActive`). Jede Ceiling-Zahl wurde am
/// 2026-12-09 unabhaengig gegen den echten Katalogstand verifiziert (Python-
/// Replik von `ExerciseMediaProvider`/`ExerciseLibraryData`, dieselbe Methode
/// wie der bereits verifizierte 113er-Gap-Wert), nicht geschaetzt.
final class StrictModeCoverageTests: XCTestCase {

    // MARK: - Helpers (bewusst lokale Kopien statt Re-Nutzung privater Helper
    // aus PlanGeneratorTests.swift — vermeidet jede Kollision mit dort
    // parallel laufender Arbeit; beide Signaturen sind 1:1 Kopien der echten
    // public Initializer).

    private func selection(
        _ kind: TrainingTypeKind,
        days: Int,
        minutes: Int = 45,
        experience: DifficultyLevel = .intermediate,
        timeFormat: WorkoutTimeFormat? = nil,
        equipmentPool: Set<Equipment>? = nil
    ) -> PlanGeneratorTypeSelection {
        PlanGeneratorTypeSelection(
            kind: kind, daysPerWeek: days, sessionDurationMinutes: minutes, experience: experience,
            timeFormat: timeFormat, equipmentPool: equipmentPool
        )
    }

    private func input(_ selections: [PlanGeneratorTypeSelection]) -> PlanGeneratorInput {
        PlanGeneratorInput(selections: selections, equipmentPreferences: [], usesFixedWeekdays: false, fixedWeekdays: [])
    }

    private func difficultiesAtOrBelow(_ level: DifficultyLevel) -> Set<DifficultyLevel> {
        switch level {
        case .beginner:     return [.beginner]
        case .intermediate: return [.beginner, .intermediate]
        case .advanced:     return [.beginner, .intermediate, .advanced]
        }
    }

    // MARK: - Cardio

    /// Cardio-Kandidaten werden von `PlanGenerator.cardioCandidates`/
    /// `timedCardioCandidates` NIE durchs Gate gefiltert (eigener Datei-
    /// Kommentar dort: "GIF-Bedingungen bleiben hier bewusst aussen vor").
    /// Sie wuerden also auch nach Aktivierung von `isStrictGateActive`
    /// unveraendert weiter generiert — dieser Test dokumentiert trotzdem,
    /// welche davon HEUTE kein GIF-Mapping haben, weil andere Call-Sites
    /// (z. B. `ExerciseAlternativeFinder`, UI-Platzhalter) sehr wohl strikt
    /// pruefen.
    func testStrictMode_CardioCandidateNamesGifGapDoesNotGrow() {
        var selections: [PlanGeneratorTypeSelection] = [
            selection(.running, days: 3),
            selection(.cycling, days: 3),
        ]
        for format: WorkoutTimeFormat in [.amrap, .emom, .forTime] {
            selections.append(selection(.running, days: 1, timeFormat: format))
            selections.append(selection(.cycling, days: 1, timeFormat: format))
        }
        let result = PlanGenerator.generate(from: input(selections))
        let cardioNames = Set(result.days.flatMap { $0.spec.exercises }.filter(\.isCardio).map(\.name))
        XCTAssertFalse(cardioNames.isEmpty, "Testaufbau fehlerhaft -- keine Cardio-Uebungen erzeugt")

        let missing = cardioNames.filter { name in
            guard let spec = ExerciseLibraryData.byName[name] else { return false }
            return !ExerciseEligibilityGate.isEligible(spec, equipmentProfile: nil, allowedDifficulties: nil, isStrictGateActive: true)
        }
        // Verifiziert 2026-12-09: "Radfahren (outdoor)" (Radfahren ohne
        // Zeitformat) hat kein GIF-Mapping, die 5 Lauf-/Intervall-Namen schon.
        let knownGapCeiling = 1
        XCTAssertLessThanOrEqual(
            missing.count, knownGapCeiling,
            "Cardio-Kandidaten ohne GIF-Mapping unter striktem Gate ist auf \(missing.count) gewachsen (Ceiling \(knownGapCeiling)): \(missing.sorted())"
        )
    }

    // MARK: - Templates

    /// Siehe `ProgramTemplatesTests.testNoTemplateReferencesAnExerciseIneligibleInTheLibrary`
    /// fuer dieselbe Enumeration (days/equipmentVariants/slots) im NICHT-
    /// strikten Modus. Hier zusaetzlich mit `isStrictGateActive: true` --
    /// deaktivierte/Cardio-Treffer werden ausgeklammert (vom anderen Test
    /// bereits abgedeckt bzw. nie strikt betroffen), gezaehlt wird nur der
    /// GIF-spezifische Effekt.
    func testStrictMode_TemplateReferencedExerciseNamesGifGapDoesNotGrow() {
        var referencedNames: Set<String> = []
        for template in ProgramTemplates.all {
            for day in template.days {
                for exercise in day.exercises { referencedNames.insert(exercise.name) }
            }
            for variant in template.equipmentVariants ?? [] {
                for day in variant.days {
                    for exercise in day.exercises { referencedNames.insert(exercise.name) }
                }
            }
            for slotDay in template.slots ?? [] {
                for slot in slotDay {
                    referencedNames.insert(slot.defaultExerciseName)
                    for alternative in slot.reviewedAlternatives { referencedNames.insert(alternative) }
                }
            }
        }

        let missing = referencedNames.filter { name in
            guard let spec = ExerciseLibraryData.byName[name], !spec.isCardio, !spec.isDeactivated else { return false }
            return !ExerciseEligibilityGate.isEligible(spec, equipmentProfile: nil, allowedDifficulties: nil, isStrictGateActive: true)
        }
        // Verifiziert 2026-12-09, u.a. "Beinpresse" (8 Templates; nach der
        // Review-Nachbesserung wieder die aktive Uebung statt der vorbereiteten,
        // noch GIF-losen "Smith Machine Leg Press", die in keiner Vorlage mehr
        // referenziert wird -- Name getauscht, Anzahl unveraendert) und
        // "Glute Bridge (auf Bank)" (8 Templates).
        let knownGapCeiling = 9
        XCTAssertLessThanOrEqual(
            missing.count, knownGapCeiling,
            "Template-referenzierte Uebungen ohne GIF-Mapping unter striktem Gate ist auf \(missing.count) gewachsen (Ceiling \(knownGapCeiling)): \(missing.sorted())"
        )
    }

    // MARK: - Strength candidate buckets (Equipment x Muskelgruppe x Erfahrungsstufe)

    /// Kernfrage aus Vorgabe Punkt 2: fuer welche (Geraeteart, Muskelgruppe,
    /// Erfahrungsstufe)-Kombination ist der Kandidaten-Pool HEUTE nicht leer,
    /// wuerde aber unter striktem Gate (GIF-Pflicht) komplett leerlaufen?
    /// Genau das wuerde `PlanGenerator.strengthCandidates` UND
    /// `ExerciseAlternativeFinder.alternatives`/`findAccessibleAlternative`
    /// fuer echte Nutzer treffen — beide filtern denselben Katalog-Pool ueber
    /// dasselbe gemeinsame Gate. `equipmentProfile: nil` ist bewusst der
    /// wohlwollendste Fall (kein zusaetzlicher Equipment-Item-Ausschluss) --
    /// der strukturelle Boden, unabhaengig vom individuellen Nutzerprofil.
    func testStrictMode_StrengthCandidateBucketsThatWouldGoToZeroDoesNotGrow() {
        let active = ExerciseLibraryData.all.filter { !$0.isCardio && !$0.isDeactivated }
        var zeroedOutBuckets: [String] = []

        for equipment in Equipment.allCases {
            for muscle in MuscleGroup.allCases {
                let byMuscleAndEquipment = active.filter { $0.equipment == equipment && $0.primaryMuscle == muscle }
                guard !byMuscleAndEquipment.isEmpty else { continue }
                for experience in DifficultyLevel.allCases {
                    let allowed = difficultiesAtOrBelow(experience)
                    let tierPool = byMuscleAndEquipment.filter { allowed.contains($0.difficultyLevel) }
                    guard !tierPool.isEmpty else { continue }
                    let strictPool = tierPool.filter {
                        ExerciseEligibilityGate.isEligible($0, equipmentProfile: nil, allowedDifficulties: nil, isStrictGateActive: true)
                    }
                    if strictPool.isEmpty {
                        zeroedOutBuckets.append(
                            "\(equipment.rawValue)/\(muscle.rawValue)/<=\(experience.rawValue): \(tierPool.map(\.name).sorted())"
                        )
                    }
                }
            }
        }

        // Verifiziert 2026-12-09: 15 distinkte (Equipment, Muskelgruppe)-Paare
        // ueber bis zu 3 Erfahrungsstufen, Schwerpunkt `.band` (6 von 10
        // Muskelgruppen betroffen — nur 4 von 15 aktiven Band-Uebungen haben
        // ueberhaupt ein GIF-Mapping).
        let knownGapCeiling = 38
        XCTAssertLessThanOrEqual(
            zeroedOutBuckets.count, knownGapCeiling,
            "Anzahl (Equipment, Muskelgruppe, Erfahrungsstufe)-Buckets, die unter striktem Gate auf 0 Kandidaten faellt, ist auf \(zeroedOutBuckets.count) gewachsen (Ceiling \(knownGapCeiling)):\n\(zeroedOutBuckets.sorted().joined(separator: "\n"))"
        )
    }

    // MARK: - Curated substitution rules (ExerciseSubstitutionEngine)

    /// `ExerciseSubstitutionEngine.adapt` ersetzt NUR ueber kuratierte Regeln
    /// (`ReviewedSubstitutionCatalog.all`), nicht ueber einen offenen
    /// Katalog-Suchlauf — die Menge moeglicher strikt-brechender Ziele ist
    /// deshalb klein und heute bereits bei 0. Bewusst eine harte Assertion
    /// (keine Ceiling): jedes neue Regel-Ziel ohne GIF-Mapping ist ab sofort
    /// ein echter Regressions-Fund (die Regel wuerde unter striktem Gate
    /// stillschweigend nie mehr feuern, siehe `adapt`s `guard ... continue`),
    /// kein hinzunehmender Bestand.
    func testStrictMode_CuratedSubstitutionRuleTargetsAllHaveGifMappingsToday() {
        for rule in ReviewedSubstitutionCatalog.all {
            guard let targetSpec = ExerciseLibraryData.byName[rule.targetExerciseName] else {
                XCTFail("Regel \(rule.id): Ziel '\(rule.targetExerciseName)' ist kein Library-Treffer")
                continue
            }
            XCTAssertTrue(
                ExerciseEligibilityGate.isEligible(targetSpec, equipmentProfile: nil, allowedDifficulties: nil, isStrictGateActive: true),
                "Regel \(rule.id): Ziel '\(rule.targetExerciseName)' hat kein GIF-Mapping -- wuerde unter striktem Gate stillschweigend nie mehr feuern"
            )
        }
    }
}
