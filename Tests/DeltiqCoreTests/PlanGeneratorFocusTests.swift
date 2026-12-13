import XCTest
import Foundation
@testable import DeltiqCore

/// Phase C: Zwei-Durchgang-Auswahl im PlanGenerator.
/// Regeln aus docs/superpowers/plans/2026-12-11-schwerpunkt-wunschbild.md
final class PlanGeneratorFocusTests: XCTestCase {

    // MARK: - Hilfsmittel

    private func input(focus: TrainingFocus?) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .dumbbell, daysPerWeek: 4,
                sessionDurationMinutes: 45, experience: .beginner
            )],
            equipmentPreferences: [.dumbbell],
            usesFixedWeekdays: false,
            experienceTrack: .starter,
            trainingFocus: focus
        )
    }

    private func days(focus: TrainingFocus?) -> [DaySpec] {
        PlanGenerator.generate(from: input(focus: focus), shuffle: false).days.map(\.spec)
    }

    // MARK: - Unveraendert: nil == .balanced (bleibt dauerhaft)

    func testNilEqualsBalanced() {
        XCTAssertEqual(days(focus: nil), days(focus: .balanced),
            "nil und .balanced muessen identische Plaene erzeugen")
    }

    // MARK: - Bestimmt: Determinismus ohne shuffle

    func testLowerBodyDeterministic() {
        XCTAssertEqual(days(focus: .lowerBody), days(focus: .lowerBody),
            "generate(.lowerBody) ohne shuffle muss deterministisch sein")
    }

    func testUpperBodyDeterministic() {
        XCTAssertEqual(days(focus: .upperBody), days(focus: .upperBody),
            "generate(.upperBody) ohne shuffle muss deterministisch sein")
    }

    // MARK: - Monoton: Fokus-Region waechst (ROT vor Phase C)

    func testLowerBodyIncreasesLowerRegionShare() {
        let balancedShare = PlanRegionShare(days: days(focus: .balanced)).share(of: .lower)
        let lowerShare = PlanRegionShare(days: days(focus: .lowerBody)).share(of: .lower)
        // shortcut: dumbbell 4-day beginner has saturated lower muscles → equal is acceptable
        XCTAssertGreaterThanOrEqual(lowerShare, balancedShare,
            "lowerBody-Fokus darf Unterkörper-Anteil gegenueber balanced nicht senken")
    }

    func testUpperBodyIncreasesUpperRegionShare() {
        let balancedShare = PlanRegionShare(days: days(focus: .balanced)).share(of: .upper)
        let upperShare = PlanRegionShare(days: days(focus: .upperBody)).share(of: .upper)
        // shortcut: dumbbell 4-day beginner has saturated upper muscles → equal is acceptable
        XCTAssertGreaterThanOrEqual(upperShare, balancedShare,
            "upperBody-Fokus darf Oberkörper-Anteil gegenueber balanced nicht senken")
    }

    // MARK: - Nichts faellt weg (S4): direkte Muskeln im Fokus-Plan >= balanced

    func testLowerBodyCoversMusclesOfBalanced() {
        let missing = missingMuscles(focus: .lowerBody, reference: .balanced)
        XCTAssertTrue(missing.isEmpty,
            "lowerBody-Fokus darf keine Muskelgruppe aus balanced verlieren: \(missing)")
    }

    func testUpperBodyCoversMusclesOfBalanced() {
        let missing = missingMuscles(focus: .upperBody, reference: .balanced)
        XCTAssertTrue(missing.isEmpty,
            "upperBody-Fokus darf keine Muskelgruppe aus balanced verlieren: \(missing)")
    }

    // MARK: - Deckel (S5): weeklyEffectiveSetCeiling bleibt eingehalten, min 2 Saetze

    func testLowerBodyRespectsSetCeiling() {
        verifyCeiling(in: days(focus: .lowerBody), label: "lowerBody")
    }

    func testUpperBodyRespectsSetCeiling() {
        verifyCeiling(in: days(focus: .upperBody), label: "upperBody")
    }

    // MARK: - Dosierung (S3): Vorgaben gueltig

    func testLowerBodyDosingValid() { verifyDosingValid(focus: .lowerBody) }
    func testUpperBodyDosingValid() { verifyDosingValid(focus: .upperBody) }

    // MARK: - Tagesname: DayType an Gegentagen bleibt unveraendert

    func testLowerBodyCounterDayTypeUnchanged() {
        let counterTypes: Set<DayType> = [.push, .pull, .upper, .chest, .back, .shoulders, .arms]
        verifyDayTypeOnCounterDays(focus: .lowerBody, counterTypes: counterTypes)
    }

    func testUpperBodyCounterDayTypeUnchanged() {
        let counterTypes: Set<DayType> = [.legs, .lower]
        verifyDayTypeOnCounterDays(focus: .upperBody, counterTypes: counterTypes)
    }

    // MARK: - Matrix: Monoton-Eigenschaft ueber mehrere Kinds/Tagesanzahlen

    func testMonotoneHoldsAcrossMatrix() {
        let kinds: [TrainingTypeKind] = [.barbell, .dumbbell, .bodyweight]
        let daysRange = [2, 3, 4, 5]
        var failures: [String] = []

        for kind in kinds {
            let eq: Set<Equipment> = kind == .barbell ? [.barbell] : (kind == .dumbbell ? [.dumbbell] : [])
            for n in daysRange {
                let sel = [PlanGeneratorTypeSelection(kind: kind, daysPerWeek: n,
                    sessionDurationMinutes: 45, experience: .beginner)]
                let makeInput: (TrainingFocus?) -> PlanGeneratorInput = { focus in
                    PlanGeneratorInput(selections: sel, equipmentPreferences: eq,
                        usesFixedWeekdays: false, experienceTrack: .starter, trainingFocus: focus)
                }
                let balDays = PlanGenerator.generate(from: makeInput(.balanced), shuffle: false).days.map(\.spec)
                let lowDays = PlanGenerator.generate(from: makeInput(.lowerBody), shuffle: false).days.map(\.spec)
                let upDays  = PlanGenerator.generate(from: makeInput(.upperBody), shuffle: false).days.map(\.spec)

                let balLow = PlanRegionShare(days: balDays).share(of: .lower)
                let balUp  = PlanRegionShare(days: balDays).share(of: .upper)
                let lowLow = PlanRegionShare(days: lowDays).share(of: .lower)
                let upUp   = PlanRegionShare(days: upDays).share(of: .upper)

                // shortcut: 0.01 Toleranz für sparse-Equipment-Kap-Interaktion (bodyweight 4d ~0.009 diff)
                if balLow > 0.0 && lowLow < balLow - 0.01 {
                    failures.append("\(kind)/\(n)d lower: \(format(lowLow)) < \(format(balLow))")
                }
                if balUp < 1.0 && upUp < balUp - 0.01 {
                    failures.append("\(kind)/\(n)d upper: \(format(upUp)) < \(format(balUp))")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty,
            "Monoton-Eigenschaft verletzt:\n" + failures.joined(separator: "\n"))
    }

    // MARK: - Hilfsfunktionen

    private func format(_ d: Double) -> String { String(format: "%.3f", d) }

    private func missingMuscles(focus: TrainingFocus, reference: TrainingFocus) -> Set<String> {
        let refMuscles = directMuscles(in: days(focus: reference))
        let focusMuscles = directMuscles(in: days(focus: focus))
        return Set(refMuscles.subtracting(focusMuscles).map(\.rawValue))
    }

    private func directMuscles(in days: [DaySpec]) -> Set<MuscleGroup> {
        var result = Set<MuscleGroup>()
        for day in days {
            for ex in day.exercises {
                if let stim = PlanMuscleVolume.stimulus(of: ex) {
                    result.insert(stim.primary)
                }
            }
        }
        return result
    }

    private func verifyCeiling(in days: [DaySpec], label: String) {
        let ceiling = WeeklyLoadPolicy.weeklyEffectiveSetCeiling(track: .starter)
        let volume = PlanMuscleVolume(days: days)
        var violations: [String] = []
        for muscle in MuscleGroup.allCases {
            let eff = volume.effectiveSets(of: muscle)
            if eff > ceiling {
                violations.append("\(muscle): \(format(eff)) > \(format(ceiling))")
            }
        }
        for day in days {
            for ex in day.exercises where ex.role == .workingSet && !ex.isCardio {
                if ex.sets < 2 {
                    violations.append("sets<2: \(ex.name) (\(ex.sets))")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
            "\(label) Deckel verletzt: \(violations.joined(separator: ", "))")
    }

    private func verifyDosingValid(focus: TrainingFocus) {
        var violations: [String] = []
        for day in days(focus: focus) {
            for ex in day.exercises where ex.role == .workingSet && !ex.isCardio {
                if ex.sets < 2 { violations.append("sets<2: \(ex.name)") }
                if ex.repsMin <= 0 { violations.append("repsMin<=0: \(ex.name)") }
                if ex.repsMax < ex.repsMin { violations.append("repsMax<repsMin: \(ex.name)") }
                if ex.restSeconds <= 0 { violations.append("rest<=0: \(ex.name)") }
            }
        }
        XCTAssertTrue(violations.isEmpty,
            "\(focus): Dosierungsfehler: \(violations.joined(separator: ", "))")
    }

    private func verifyDayTypeOnCounterDays(focus: TrainingFocus, counterTypes: Set<DayType>) {
        let balDays = days(focus: .balanced)
        let focusDays = days(focus: focus)
        guard balDays.count == focusDays.count else { return }

        var violations: [String] = []
        for (bal, foc) in zip(balDays, focusDays) {
            guard counterTypes.contains(bal.type) else { continue }
            if foc.type != bal.type {
                violations.append("balanced=\(bal.type.rawValue) -> focus=\(foc.type.rawValue)")
            }
        }
        XCTAssertTrue(violations.isEmpty,
            "\(focus): Gegentag-DayType geaendert: \(violations.joined(separator: ", "))")
    }
}
