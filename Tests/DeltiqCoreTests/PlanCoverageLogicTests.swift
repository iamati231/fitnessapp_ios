import XCTest
@testable import DeltiqCore

/// Review PR #317 (P1 "Muskelabdeckung", P2 "zielabhaengige Qualitaetsbewertung"): Generator und Analyzer
/// bewerten die Abdeckung mit EINER Logik (`PlanMuscleCoverage`): direkte Last (Primaermuskel einer
/// Kraftuebung), relevante INDIREKTE Last (Sekundaermuskel einer mehrgelenkigen Uebung aus
/// `ExerciseSecondaryMuscles`) und fehlende Last. Sekundaermuskeln zaehlen nie als vollwertiges direktes
/// Volumen; Aufwaermen, Dehnen, Konditionierung und Cardio sind keine Krafttrainings-Abdeckung.
final class PlanCoverageLogicTests: XCTestCase {

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func catalog(_ names: [String], file: StaticString = #filePath, line: UInt = #line) throws -> [ExerciseTemplateSpec] {
        try names.map { try XCTUnwrap(ExerciseLibraryData.byName[$0], "\($0) fehlt im Katalog", file: file, line: line) }
    }

    // MARK: - Direkt / indirekt / fehlend

    func testSquatRdlAndLegPressLoadTheGlutesIndirectlyNeverAsMissing() throws {
        // Persona 1 und 2 der Testmatrix: Kniebeuge, Rumaenisches Kreuzheben und Beinpresse - das Gesaess ist
        // belastet (indirekt), die App darf es nie als "gar nicht trainiert" melden.
        let coverage = PlanMuscleCoverage(templates: try catalog(["Kniebeuge", "Rumänisches Kreuzheben", "Beinpresse"]))
        XCTAssertEqual(coverage.direct, [.quads, .hamstrings], "direkt = nur die Primaermuskeln")
        XCTAssertEqual(coverage.load(of: .glutes), .indirect)
        XCTAssertEqual(coverage.load(of: .chest), .missing, "ohne Druckuebung ist die Brust nicht belastet")
    }

    func testSecondaryMusclesNeverCountAsDirectVolume() throws {
        let bench = PlanMuscleCoverage(templates: try catalog(["Bankdrücken"]))
        XCTAssertEqual(bench.direct, [.chest])
        XCTAssertFalse(bench.direct.contains(.shoulders), "Schulter und Trizeps laufen beim Bankdruecken mit - als indirekte Last")
        XCTAssertTrue(bench.indirect.contains(.shoulders))
        XCTAssertTrue(bench.indirect.isDisjoint(with: bench.direct), "ein direkt belasteter Muskel ist nie zusaetzlich indirekt")
    }

    func testIsolationExercisesCreateNoIndirectLoad() throws {
        // Der Beinbeuger hat im Sekundaermuskel-Katalog einen Eintrag (Gesaess), ist aber eine Einzelgelenk-Uebung.
        let curl = PlanMuscleCoverage(templates: try catalog(["Beinbeuger liegend"]))
        XCTAssertEqual(curl.direct, [.hamstrings])
        XCTAssertTrue(curl.indirect.isEmpty, "Isolation belastet keine Nachbarmuskeln relevant: \(curl.indirect)")
        let biceps = PlanMuscleCoverage(templates: try catalog(["Bizeps-Curl (LH)", "Seitheben"]))
        XCTAssertTrue(biceps.indirect.isEmpty)
    }

    func testStretchConditioningAndCardioAreNoStrengthCoverage() throws {
        // Burpees haben im Katalog den Primaermuskel Core, Laufband ebenfalls - beides ist keine Core-Kraftuebung.
        for name in ["Oberschenkel-Dehnung", "Burpees", "Seilspringen", "Laufband"] {
            let coverage = PlanMuscleCoverage(templates: try catalog([name]))
            XCTAssertTrue(coverage.direct.isEmpty, "\(name) darf keine direkte Kraftabdeckung liefern: \(coverage.direct)")
            XCTAssertTrue(coverage.indirect.isEmpty, "\(name) darf keine indirekte Kraftabdeckung liefern: \(coverage.indirect)")
        }
        let withPlank = PlanMuscleCoverage(templates: try catalog(["Burpees", "Plank"]))
        XCTAssertEqual(withPlank.direct, [.core], "nur der Plank zaehlt - Burpees nicht")
    }

    func testSatisfactionDependsOnTheGoal() throws {
        let coverage = PlanMuscleCoverage(templates: try catalog(["Kniebeuge", "Rumänisches Kreuzheben", "Beinpresse"]))
        // Gesaess nur indirekt: fuer Kraft genuegt das (Grundlifts), Muskelaufbau und Ausdauer verlangen es direkt.
        XCTAssertTrue(coverage.isSatisfied(.glutes, goal: .strength))
        XCTAssertFalse(coverage.isSatisfied(.glutes, goal: .hypertrophy))
        XCTAssertFalse(coverage.isSatisfied(.glutes, goal: .endurance))
        // Fehlende Last genuegt nie.
        for goal in TrainingGoal.allCases { XCTAssertFalse(coverage.isSatisfied(.chest, goal: goal)) }
        // Direkte Last genuegt immer.
        for goal in TrainingGoal.allCases { XCTAssertTrue(coverage.isSatisfied(.quads, goal: goal)) }
    }

    // MARK: - Qualitaetsanforderungen je Trainingsziel

    private func acceptedPrescriptions(_ goal: TrainingGoal) -> Set<String> {
        var accepted = Set<String>()
        for reps in 3...25 {
            for rest in stride(from: 30, through: 210, by: 15) {
                for rir in stride(from: Float(0), through: 4, by: 0.5)
                where goal.prescriptionProblem(repsMax: reps, restSeconds: rest, targetRir: rir) == nil {
                    accepted.insert("\(reps)/\(rest)/\(rir)")
                }
            }
        }
        return accepted
    }

    func testTrainingGoalsDoNotShareIdenticalQualityRequirements() {
        XCTAssertEqual(TrainingGoal.allCases.count, 6)
        let distinct: [TrainingGoal] = [.strength, .hypertrophy, .weightLoss, .endurance]
        for (index, first) in distinct.enumerated() {
            for second in distinct[(index + 1)...] {
                XCTAssertNotEqual(acceptedPrescriptions(first), acceptedPrescriptions(second),
                                  "\(first) und \(second): identischer Verordnungs-Korridor")
            }
            XCTAssertFalse(acceptedPrescriptions(first).isEmpty, "\(first): leerer Korridor")
        }
        // Direkt verlangte Muskeln: Kraft die Grundlifts, Muskelaufbau alles ausser Core, Ausdauer Beine/Gesaess/Ruecken/Core.
        XCTAssertEqual(TrainingGoal.strength.directlyRequiredMuscles, [.chest, .back, .shoulders, .quads])
        XCTAssertEqual(TrainingGoal.hypertrophy.directlyRequiredMuscles, [.chest, .back, .shoulders, .quads, .hamstrings, .glutes])
        XCTAssertEqual(TrainingGoal.endurance.directlyRequiredMuscles, [.quads, .hamstrings, .glutes, .back, .core])
        XCTAssertEqual(TrainingGoal.weightLoss.directlyRequiredMuscles, [.chest, .back, .quads, .hamstrings])
        XCTAssertNotEqual(TrainingGoal.strength.directlyRequiredMuscles, TrainingGoal.hypertrophy.directlyRequiredMuscles)
        XCTAssertNotEqual(TrainingGoal.hypertrophy.directlyRequiredMuscles, TrainingGoal.endurance.directlyRequiredMuscles)
        XCTAssertNotEqual(TrainingGoal.weightLoss.directlyRequiredMuscles, TrainingGoal.strength.directlyRequiredMuscles)
        // Ausdauer braucht weder Druck- noch vertikale Zugmuster, alle anderen Ziele alle sechs Grundmuster.
        XCTAssertEqual(Set(TrainingGoal.endurance.requiredPatterns), [.horizontalPull, .hipDominant, .kneeDominant])
        for goal in TrainingGoal.allCases where goal != .endurance {
            XCTAssertEqual(goal.requiredPatterns, PlanMovementPattern.fundamentals, "\(goal)")
        }
    }

    func testGeneratorVolumesStayInsideTheirOwnGoalCorridorForEveryLevelAndTrack() {
        var problems: [String] = []
        for goal in TrainingGoal.allCases {
            for level in DifficultyLevel.allCases {
                for track in [nil] + ExperienceTrack.allCases.map(Optional.some) {
                    let volume = PlanGenerator.strengthVolume(for: level, goal: goal, track: track)
                    if let problem = goal.prescriptionProblem(repsMax: volume.repsMax, restSeconds: volume.restSeconds, targetRir: volume.targetRir) {
                        problems.append("\(goal)/\(level)/\(track.map(\.rawValue) ?? "-"): \(problem)")
                    }
                }
            }
        }
        XCTAssertTrue(problems.isEmpty, "Generator-Volumen ausserhalb des Ziel-Korridors:\n" + problems.joined(separator: "\n"))
    }

    func testPrescriptionCorridorCatchesAMiswiredGoal() {
        XCTAssertNil(TrainingGoal.strength.prescriptionProblem(repsMax: 6, restSeconds: 150, targetRir: 1))
        XCTAssertNotNil(TrainingGoal.strength.prescriptionProblem(repsMax: 15, restSeconds: 150, targetRir: 1), "Kraftplan mit 15er-Saetzen")
        XCTAssertNotNil(TrainingGoal.strength.prescriptionProblem(repsMax: 6, restSeconds: 45, targetRir: 1), "Kraftplan mit 45 s Pause")
        XCTAssertNil(TrainingGoal.endurance.prescriptionProblem(repsMax: 20, restSeconds: 45, targetRir: 3.5))
        XCTAssertNotNil(TrainingGoal.endurance.prescriptionProblem(repsMax: 8, restSeconds: 120, targetRir: 1), "Ausdauerplan mit schweren Saetzen")
    }

    // MARK: - Vorlagen-Pfad (Analyzer)

    /// Baseline "hoch" in allen Bereichen: der Test prueft die Abdeckung, nicht die Baseline-Einstufung.
    private static let unrestrictedBands = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)

    private func analyze(_ days: [[ExerciseSpec]], goal: TrainingGoal?) -> PlanQualityReport {
        let specs = days.enumerated().map { index, exercises in
            DaySpec(name: "Tag \(index + 1)", type: .fullBody, sequenceIndex: index + 1, exercises: exercises)
        }
        let selection = ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: specs, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test", equipmentSnapshot: .gymFull
        )
        return PlanQualityAnalyzer.analyze(
            resolved: selection, requestedDays: specs.count, profile: .gymFull, bands: Self.unrestrictedBands, goal: goal
        )
    }

    private static func lift(_ name: String, role: ExerciseRole = .workingSet) -> ExerciseSpec {
        ExerciseSpec(name: name, sets: 3, repsMin: 8, repsMax: 10, restSeconds: 120, targetRir: 2, role: role)
    }

    /// Alle sechs Grundmuster und alle Hauptmuskeln direkt - AUSSER dem Gesaess (nur ueber Kniebeuge,
    /// Kreuzheben und Beinpresse indirekt belastet).
    private static let glutesOnlyIndirect: [[ExerciseSpec]] = [
        [lift("Kniebeuge"), lift("Bankdrücken"), lift("Rudern vorgebeugt"),
         ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45, restSeconds: 60, targetRir: 3)],
        [lift("Rumänisches Kreuzheben"), lift("Schulterdrücken (stehend)"), lift("Latzug (Kabel)"), lift("Beinpresse")]
    ]

    func testTemplateWithGlutesOnlyIndirectIsAConflictForGoalsThatNeedThemDirectly() {
        for goal in [TrainingGoal.hypertrophy, .endurance] {
            let report = analyze(Self.glutesOnlyIndirect, goal: goal)
            XCTAssertTrue(report.issues.isEmpty, "\(goal): \(report.issues.map(\.code))")
            XCTAssertEqual(report.limitations.map(\.code), ["templateIndirectOnlyMuscle"], "\(goal): \(report.limitations)")
            XCTAssertEqual(report.limitations.first?.subject, .muscle(.glutes))
            XCTAssertEqual(report.verdict, .conflict)
            // Die Meldung ist KEIN "nicht trainiert": das Gesaess steht als indirekt belastet im Bericht.
            XCTAssertTrue(report.indirectMajorMuscles.contains(.glutes))
            XCTAssertFalse(report.coveredMajorMuscles.contains(.glutes))
        }
    }

    func testTemplateWithGlutesOnlyIndirectPassesForGoalsThatDoNot() {
        for goal in [TrainingGoal.strength, .weightLoss, .functional, .hybrid] {
            let report = analyze(Self.glutesOnlyIndirect, goal: goal)
            XCTAssertTrue(report.issues.isEmpty, "\(goal): \(report.issues.map(\.code))")
            XCTAssertTrue(report.limitations.isEmpty, "\(goal): \(report.limitations)")
        }
        XCTAssertTrue(analyze(Self.glutesOnlyIndirect, goal: nil).limitations.isEmpty, "ohne Ziel genuegt indirekte Last")
    }

    func testWarmupAndCooldownEntriesDoNotCountAsStrengthCoverage() {
        for role in [ExerciseRole.warmup, .cooldown] {
            var days = Self.glutesOnlyIndirect
            days[0].append(Self.lift("Glute Bridge (auf Bank)", role: role))
            let report = analyze(days, goal: .hypertrophy)
            XCTAssertFalse(report.coveredMajorMuscles.contains(.glutes), "\(role): ein Aufwaerm-/Ausklangsatz ist keine Gesaess-Abdeckung")
            XCTAssertEqual(report.limitations.map(\.code), ["templateIndirectOnlyMuscle"], "\(role)")
        }
        // Dieselbe Uebung als Arbeitssatz deckt das Gesaess direkt.
        var working = Self.glutesOnlyIndirect
        working[0].append(Self.lift("Glute Bridge (auf Bank)"))
        let report = analyze(working, goal: .hypertrophy)
        XCTAssertTrue(report.coveredMajorMuscles.contains(.glutes))
        XCTAssertTrue(report.limitations.isEmpty, "\(report.limitations)")
    }

    func testStretchConditioningAndCardioEntriesDoNotCoverTheCore() {
        // Ein Plan ohne Plank: Burpees (Primaermuskel Core im Katalog), Dehnung und Laufband duerfen den Core
        // nicht als direkt trainiert erscheinen lassen. Die Kniebeuge belastet ihn indirekt.
        var days = Self.glutesOnlyIndirect
        days[0].removeLast()
        days[0].append(ExerciseSpec(name: "Burpees", sets: 3, repsMin: 8, repsMax: 10, restSeconds: 60, targetRir: 2, isTimeBased: false))
        days[0].append(ExerciseSpec(name: "Oberschenkel-Dehnung", sets: 2, repsMin: 30, repsMax: 30, restSeconds: 30, targetRir: 4))
        days[0].append(ExerciseSpec(name: "Laufband", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, targetRir: 3, isCardio: true, targetDurationMinutes: 10))
        let report = analyze(days, goal: .endurance)
        XCTAssertFalse(report.coveredMajorMuscles.contains(.core), "Burpees/Dehnung/Cardio sind keine Core-Kraftuebung: \(report.coveredMajorMuscles)")
        XCTAssertTrue(report.indirectMajorMuscles.contains(.core), "die Kniebeuge belastet den Core indirekt")
        XCTAssertTrue(report.limitations.contains { $0.code == "templateIndirectOnlyMuscle" && $0.subject == .muscle(.core) },
                      "Ausdauer verlangt den Core direkt: \(report.limitations)")
    }

    func testPlanWithoutAnyLowerBodyCompoundStillReportsTheGlutesAsMissing() {
        // Gegenprobe: ohne Kniebeuge/Kreuzheben/Beinpresse ist das Gesaess WIRKLICH nicht belastet.
        let upperOnly: [[ExerciseSpec]] = [[Self.lift("Bankdrücken"), Self.lift("Rudern vorgebeugt"), Self.lift("Schulterdrücken (stehend)")]]
        let report = analyze(upperOnly, goal: .hypertrophy)
        XCTAssertTrue(report.limitations.contains { $0.code == "templateLacksMuscle" && $0.subject == .muscle(.glutes) })
    }

    // MARK: - Muster-Reparatur durch Tausch im selben Muskel

    /// Der reale Einzeltag-Plan (Muskelaufbau, Anfaenger, 1 Tag, Gym), dem das vertikale Druecken fehlte: jede
    /// grosse Muskelgruppe und jedes vorhandene Grundmuster steht genau einmal - keine Uebung ist "entbehrlich".
    private static let singleDayPlanMissingVerticalPush = [[
        "Flyes flach (KH)", "Banded Squats", "Beinbeuger liegend", "Dip (assistiert)", "Glute Bridge (BW)",
        "Handtuch-Rudern (Türrahmen)", "Klimmzug (assistiert)", "Shrug (LH)", "Plank"
    ]]

    func testSameMuscleSwapFreesTheLoneIsolationOfAMuscleButNeverASoleFundamentalPattern() {
        let names = Self.singleDayPlanMissingVerticalPush
        XCTAssertNil(PlanGenerator.replaceablePosition(in: names, goal: .hypertrophy),
                     "ohne Ersatz-Muskel ist nichts entbehrlich: jede Gruppe und jedes Muster steht einmal")
        let shrug = PlanGenerator.replaceablePosition(in: names, goal: .hypertrophy, keeping: .shoulders)
        XCTAssertEqual(shrug?.day, 0)
        XCTAssertEqual(shrug.map { names[$0.day][$0.index] }, "Shrug (LH)",
                       "Schulter-Isolation darf einem Schulterdruecken weichen - die Schulter bleibt direkt belastet")
        // Die beiden Ruecken-Uebungen sind je EINZIGER Traeger ihres Zugmusters: auch ein Rueckenmuskel-Ersatz
        // darf keines von beiden verdraengen (er wuerde sonst horizontales oder vertikales Ziehen verlieren).
        XCTAssertNil(PlanGenerator.replaceablePosition(in: names, goal: .hypertrophy, keeping: .back))
        // Ein Ersatz fuer einen Muskel, der im Plan gar nicht vorkommt, schafft keine Ausnahme.
        XCTAssertNil(PlanGenerator.replaceablePosition(in: names, goal: .hypertrophy, keeping: .biceps))
    }

    func testHybridBalancedTrainsTheGlutesDirectlyInEveryEquipmentVariant() throws {
        // Ausdauer verlangt direkte Gesaess-Last; die leichte Beineinheit hatte Kniebeuge und RDL, aber keinen
        // Gesaess-Satz (nur indirekt). Der Slot "Glute Bridge (auf Bank)" braucht kein Geraet - jede Variante hat ihn.
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.id == "hybrid_balanced" })
        let variants = [("Basis", template.days)] + (template.equipmentVariants ?? []).map { ("\($0.profile)", $0.days) }
        XCTAssertEqual(variants.count, 3, "Basis plus Kurzhantel- und Kettlebell-Variante")
        for (name, days) in variants {
            let working = days.flatMap(\.exercises).filter { !$0.isCardio && $0.role == .workingSet }
            let coverage = PlanMuscleCoverage(templates: working.compactMap { ExerciseLibraryData.byName[$0.name] })
            XCTAssertTrue(coverage.direct.contains(.glutes), "\(name): Gesaess nur \(coverage.load(of: .glutes))")
            XCTAssertTrue(coverage.isSatisfied(.glutes, goal: .endurance), name)
        }
    }

    // MARK: - Eine Implementierung fuer Generator, Analyzer und Matchmaker

    func testGeneratorAnalyzerAndMatchmakerShareOneCoverageAndOneTimeImplementation() throws {
        let generator = try Self.source("Sources/DeltiqCore/Programs/PlanGenerator.swift")
        let analyzer = try Self.source("Sources/DeltiqCore/Programs/PlanQualityAnalyzer.swift")
        let matchmaker = try Self.source("Sources/DeltiqCore/Programs/PlanMatchmaker.swift")
        for (name, source) in [("PlanGenerator", generator), ("PlanQualityAnalyzer", analyzer)] {
            XCTAssertTrue(source.contains("PlanMuscleCoverage("), "\(name): Abdeckung nicht ueber PlanMuscleCoverage")
            XCTAssertTrue(source.contains("PlanTimeEstimate."), "\(name): Zeit nicht ueber PlanTimeEstimate")
        }
        XCTAssertTrue(matchmaker.contains("PlanTimeEstimate.seconds"), "PlanMatchmaker: Zeitbudget nicht ueber PlanTimeEstimate")
        XCTAssertTrue(analyzer.contains("PlanGenerator.repairableGaps"), "der Analyzer prueft Luecken mit derselben Reparatur-Logik wie der Generator")
        // Keine zweite Kopie der alten Formel.
        for (name, source) in [("PlanGenerator", generator), ("PlanQualityAnalyzer", analyzer), ("PlanMatchmaker", matchmaker)] {
            XCTAssertFalse(source.contains("estimatedSessionSeconds"), "\(name): alte Zeitformel ist noch vorhanden")
        }
    }
}
