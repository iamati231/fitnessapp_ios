import XCTest
@testable import DeltiqCore

/// P0 Evidenzbasierte Trainingsplanung, Phase 1 (Bestandsaufnahme): MISST, was die Plaene der App heute liefern -
/// Arbeitssaetze und Trainingstage je Muskelgruppe und Woche, Wiederholungs-/RIR-/Pausen-Bereiche, harte Tage,
/// Erholungstage, Ausdauerumfang und Tagesdauer. Die Messgroessen sind die der Dosis-Wirkungs-Literatur
/// (docs/TRAININGSPLANUNG_EVIDENZ.md); dieser Test URTEILT nicht, er druckt `P0VOL|...`-Zeilen fuer den
/// Massnahmenplan und prueft nur, dass die MESSUNG stimmt (bekannter Plan -> bekannte Zahlen). Die Regeln, die aus der
/// Messung folgen, stehen in `WeeklyLoadPolicyTests`-aehnlichen Tests der Phase 2 und werden erst nach der Abnahme des
/// Massnahmenplans festgeschrieben.
///
/// Zeilenformat (Muskel: direkte + indirekte Saetze / Trainingstage je Woche; Kuerzel Br=Brust, Ru=Ruecken,
/// Sc=Schulter, Qu=Quadrizeps, Hs=Beinbeuger, Gl=Gesaess, Co=Core, Bi=Bizeps, Tr=Trizeps, Wa=Waden):
/// `P0VOL|<Quelle>|<Plan>|<Tage>|K<Krafttage> A<Ausdauertage> Z<Zeitformat-Tage> E<Erholung>|Br9+3/2 Ru...|`
/// `Wdh a-b|RIR x/y|Pause a-b|Min/Tag a-b|Ausdauer-Min m|harte Folge n|Geraete LH5 KH4 ...` (Uebungen je Geraeteklasse).
final class PlanEvidenceReportTests: XCTestCase {

    private typealias Matrix = OnboardingPlanMatrixTests

    private static let reportedMuscles: [MuscleGroup] = [
        .chest, .back, .shoulders, .quads, .hamstrings, .glutes, .core, .biceps, .triceps, .calves
    ]

    /// Geraeteklassen der Zeile "Geraete": Langhantel, Kurzhantel, Koerpergewicht, Maschine, Kabel, Kettlebell, Band.
    private static func tag(_ equipment: Equipment) -> String {
        switch equipment {
        case .barbell: return "LH"
        case .dumbbell: return "KH"
        case .bodyweight: return "KG"
        case .machine: return "MA"
        case .cable: return "KA"
        case .kettlebell: return "KB"
        case .band: return "BA"
        }
    }

    private static func tag(_ muscle: MuscleGroup) -> String {
        switch muscle {
        case .chest: return "Br"
        case .back: return "Ru"
        case .shoulders: return "Sc"
        case .quads: return "Qu"
        case .hamstrings: return "Hs"
        case .glutes: return "Gl"
        case .core: return "Co"
        case .biceps: return "Bi"
        case .triceps: return "Tr"
        case .calves: return "Wa"
        case .adductors: return "Ad"
        case .abductors: return "Ab"
        }
    }

    // MARK: - Messung

    /// Ein Ausdauertag: Tages- oder Arbeitsuebungs-Kennzeichnung (ein Cardio-Aufwaermen allein macht keinen).
    private static func isSportDay(_ day: DaySpec) -> Bool {
        day.enduranceSportKind != nil
            || day.exercises.contains { $0.isCardio && $0.role == .workingSet && $0.enduranceSportKind != nil }
    }

    private static func isStrengthDay(_ day: DaySpec) -> Bool {
        day.timeFormat == nil && !ActiveRecoveryDay.isRecoveryDay(day) && !isSportDay(day)
            && !Matrix.strengthExercises([day]).isEmpty
    }

    /// Laengste Folge harter Tage (Kraft, Ausdauer, Zeitformat) ohne Erholungstag dazwischen.
    private static func longestHardRun(_ days: [DaySpec]) -> Int {
        var longest = 0
        var current = 0
        for day in days {
            if ActiveRecoveryDay.isRecoveryDay(day) { current = 0 } else { current += 1; longest = max(longest, current) }
        }
        return longest
    }

    private static func range(_ values: [Int]) -> String {
        guard let low = values.min(), let high = values.max() else { return "-" }
        return low == high ? "\(low)" : "\(low)-\(high)"
    }

    /// Alles, was die Zeile ab "K..." ausmacht - fuer Vorlagen wie fuer generierte Plaene identisch gemessen.
    private static func measurement(_ days: [DaySpec]) -> String {
        let volume = PlanMuscleVolume(days: days)
        let work = Matrix.strengthExercises(days)
        let timed = work.filter(\.isTimeBased)
        let repBased = work.filter { !$0.isTimeBased }
        let strengthDays = days.filter(isStrengthDay)
        let sportDays = days.filter(isSportDay)
        let timeFormatDays = days.filter { $0.timeFormat != nil && !isSportDay($0) }
        let recoveryDays = days.filter(ActiveRecoveryDay.isRecoveryDay)
        let rirs = Set(work.map(\.targetRir)).sorted().map { String(format: "%.1f", Double($0)) }.joined(separator: "/")
        let minutes = strengthDays.compactMap { PlanTimeEstimate.seconds(of: $0) }.map { ($0 + 30) / 60 }
        let enduranceMinutes = sportDays.compactMap { PlanTimeEstimate.seconds(of: $0) }.reduce(0, +) / 60
        let perMuscle = reportedMuscles.map {
            "\(tag($0))\(volume.direct($0))+\(volume.indirect($0))/\(volume.frequency(of: $0))"
        }.joined(separator: " ")
        let equipmentMix = Equipment.allCases.map { equipment in
            "\(tag(equipment))\(work.filter { ExerciseLibraryData.byName[$0.name]?.equipment == equipment }.count)"
        }.joined(separator: " ")
        return "K\(strengthDays.count) A\(sportDays.count) Z\(timeFormatDays.count) E\(recoveryDays.count)|"
            + perMuscle + "|Wdh \(range(repBased.flatMap { [$0.repsMin, $0.repsMax] }))"
            + (timed.isEmpty ? "" : " (+\(timed.count) Halteuebungen)")
            + "|RIR \(rirs.isEmpty ? "-" : rirs)|Pause \(range(work.map(\.restSeconds)))"
            + "|Min/Tag \(range(minutes))|Ausdauer-Min \(enduranceMinutes)|harte Folge \(longestHardRun(days))"
            + "|Geraete \(equipmentMix)"
    }

    // MARK: - Vorlagen (wie geschrieben)

    func testReportWeeklyVolumePerMuscleOfEveryCuratedTemplate() {
        print("=== P0VOL Vorlagen (wie im Katalog geschrieben, vor Geraete-Aufloesung): \(ProgramTemplates.all.count) Plaene")
        for template in ProgramTemplates.all {
            let goals = template.targetGoals.map(\.rawValue).joined(separator: ",")
            let experience = template.targetExperience.map(\.rawValue).joined(separator: ",")
            print("P0VOL|vorlage|\(template.id)|\(template.daysPerWeek)d|\(goals)|\(experience)|\(Self.measurement(template.days))")
        }
        XCTAssertFalse(ProgramTemplates.all.isEmpty)
    }

    // MARK: - Empfohlene Plaene der Onboarding-Matrix

    /// Die Antwortkombinationen: jedes der sechs Ziele x 1-7 Tage x Anfaenger/Wiedereinsteiger/Erfahren (zwei Stufen) am
    /// Standard-Ort, dazu die beiden anderen Orte fuer Anfaenger und Erfahrene.
    private static func scenarios() -> [Matrix.Scenario] {
        var result: [Matrix.Scenario] = []
        for goal in TrainingGoal.allCases {
            for days in 1...7 {
                result.append(Matrix.scenario(goal, .beginner, days: days, shape: Matrix.gymAssumption))
                result.append(Matrix.scenario(goal, .beginner, days: days, shape: Matrix.gymAssumption, track: .returner))
                result.append(Matrix.scenario(goal, .intermediate, days: days, shape: Matrix.gymAssumption))
                result.append(Matrix.scenario(goal, .advanced, days: days, shape: Matrix.gymAssumption))
                for shape in [Matrix.homeGym, Matrix.noEquipment] {
                    result.append(Matrix.scenario(goal, .beginner, days: days, shape: shape))
                    result.append(Matrix.scenario(goal, .intermediate, days: days, shape: shape))
                }
            }
        }
        return result
    }

    func testReportWeeklyVolumePerMuscleOfTheRecommendedPlans() {
        let scenarios = Self.scenarios()
        var recommended = 0
        var worstMuscleSets: [(sets: Int, label: String)] = []
        for scenario in scenarios {
            let outcome = Matrix.recommended(scenario)
            let label = "\(scenario.goal.rawValue)|\(scenario.track.rawValue)/\(scenario.level.rawValue)|\(scenario.shape.name)|\(scenario.days)d"
            guard outcome.kind != .conflict else {
                print("P0VOL|empfohlen|\(label)|\(outcome.path)|-")
                continue
            }
            recommended += 1
            print("P0VOL|empfohlen|\(label)|\(outcome.kind.rawValue)|\(Self.measurement(outcome.days))")
            let volume = PlanMuscleVolume(days: outcome.days)
            let top = PlanMuscleCoverage.majorMuscles.map { volume.direct($0) }.max() ?? 0
            worstMuscleSets.append((top, label))
        }
        let highest = worstMuscleSets.sorted { $0.sets > $1.sets }.prefix(15)
        print("=== P0VOL Hoechste Wochensaetze EINES Hauptmuskels (direkt) unter den empfohlenen Plaenen:")
        for entry in highest { print("P0VOL|hoechste|\(entry.sets)|\(entry.label)") }
        print("=== P0VOL \(scenarios.count) Szenarien, \(recommended) mit Plan")
        XCTAssertGreaterThan(recommended, 300, "die Messung muss den Grossteil der Szenarien erreichen")
    }

    // MARK: - Pruefung der Messung selbst

    func testVolumeMeasurementCountsSetsAndTrainingDaysPerMuscle() throws {
        let compound = try XCTUnwrap(ExerciseLibraryData.all.first {
            PlanMuscleCoverage.isStrengthStimulus($0) && !$0.isTimeBased && !$0.isCardio && $0.planPattern.isMultiJoint
                && !ExerciseSecondaryMuscles.filtered(
                    for: ExerciseMediaProvider.normalizedKey(for: $0.name), excluding: $0.primaryMuscle
                ).isEmpty
        })
        let secondary = ExerciseSecondaryMuscles.filtered(
            for: ExerciseMediaProvider.normalizedKey(for: compound.name), excluding: compound.primaryMuscle
        )
        func day(_ index: Int, sets: Int, role: ExerciseRole = .workingSet) -> DaySpec {
            DaySpec(
                name: "Tag \(index)", type: .fullBody, sequenceIndex: index,
                exercises: [ExerciseSpec(name: compound.name, sets: sets, repsMin: 8, repsMax: 12, role: role)]
            )
        }
        let volume = PlanMuscleVolume(days: [day(1, sets: 3), day(2, sets: 4), day(3, sets: 5, role: .warmup)])
        XCTAssertEqual(volume.direct(compound.primaryMuscle), 7, "3 + 4 Arbeitssaetze; Aufwaermsaetze zaehlen nicht")
        XCTAssertEqual(volume.frequency(of: compound.primaryMuscle), 2, "Tage mit mindestens einem Arbeitssatz")
        for muscle in secondary {
            XCTAssertEqual(volume.indirect(muscle), 7, "\(muscle.rawValue): indirekte Saetze der mehrgelenkigen Uebung")
            XCTAssertEqual(volume.effectiveSets(of: muscle), 3.5, accuracy: 0.0001, "indirekt zaehlt halb (fractional)")
            XCTAssertEqual(volume.frequency(of: muscle), 0, "Haeufigkeit zaehlt nur direkte Saetze")
        }
        XCTAssertEqual(volume.effectiveSets(of: compound.primaryMuscle), 7, accuracy: 0.0001)
    }

    func testVolumeMeasurementIgnoresRecoveryDaysAndTimeFormatDays() throws {
        let compound = try XCTUnwrap(ExerciseLibraryData.all.first {
            PlanMuscleCoverage.isStrengthStimulus($0) && !$0.isTimeBased && !$0.isCardio
        })
        let recovery = ActiveRecoveryDay.spec(sequenceIndex: 2)
        let timed = DaySpec(
            name: "AMRAP", type: .custom, sequenceIndex: 3,
            exercises: [ExerciseSpec(name: compound.name, sets: 3, repsMin: 8, repsMax: 12)],
            timeFormat: .amrap, timeCapMinutes: 10
        )
        let volume = PlanMuscleVolume(days: [recovery, timed])
        XCTAssertEqual(PlanMuscleCoverage.majorMuscles.map { volume.direct($0) }.reduce(0, +), 0)
        XCTAssertEqual(PlanMuscleCoverage.majorMuscles.map { volume.frequency(of: $0) }.reduce(0, +), 0)
    }
}
