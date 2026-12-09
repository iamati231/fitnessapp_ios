import XCTest
@testable import DeltiqCore

/// Issue #318 (Punkt 3), Review von PR #320: der Doppelreduktions-Schutz haelt nicht mehr pauschal jedes
/// Abwaerts-Verdikt im Fenster nach einer Absenz-Reduktion fest.
///   * nur eine Uebung, die TATSAECHLICH reduziert wurde (Last unter dem Vor-Pausen-Niveau)
///   * nur knapp verfehltes, erstmaliges Versagen (normale Wiedereinstiegsschwaeche)
///   * deutliches oder wiederholtes Versagen ist echte Ueberlastung - die Reduktion bleibt moeglich
/// Dazu: eine Reduktion erhoeht nie ein Gewicht, auch nicht unterhalb der Schrittweite.
final class ReturnWindowDeloadTests: XCTestCase {

    /// Saetze einer Session; `rir` 0 = bis zum Versagen.
    private func sets(_ reps: [Int], rir: Float = 0) -> [ProgressionInputSet] {
        reps.enumerated().map { ProgressionInputSet(setIndex: $0.offset, reps: $0.element, rir: rir) }
    }

    /// Standardfall: Fenster, reduzierte Uebung (85 statt vorher 100 kg), 5er-Untergrenze, knapp verfehlt.
    private func holds(
        inWindow: Bool = true,
        lifted: Double = 85,
        before: Double? = 100,
        sessionSets: [ProgressionInputSet]? = nil,
        lowerReps: Int = 5,
        missedEarlier: Bool = false
    ) -> Bool {
        ComebackAdvisor.holdsDeloadAsReturnNoise(
            inReturnWindow: inWindow,
            liftedWeight: lifted,
            weightBeforeAbsence: before,
            sessionSets: sessionSets ?? sets([3, 3, 3]),
            lowerReps: lowerReps,
            missedMinimumInEarlierSession: missedEarlier
        )
    }

    // MARK: - Rueckkehr-Rauschen

    /// Das Ticket-Szenario: reduzierte Uebung, erste Session, knapp verfehlt - die Comeback-Last ist der neue Stand.
    func testAKnappMissOnAReducedExerciseInsideTheWindowIsReturnNoise() {
        XCTAssertTrue(holds())
    }

    func testOutsideTheWindowNothingIsHeld() {
        XCTAssertFalse(holds(inWindow: false), "ohne Fenster laeuft die normale Progression")
    }

    // MARK: - Nur reduzierte Uebungen

    /// Review PR #320: vorher hielt das Fenster auch Uebungen fest, die nie reduziert wurden.
    func testAnExerciseThatWasNotReducedIsNeverHeld() {
        XCTAssertFalse(holds(before: nil), "keine Vor-Pausen-Historie: die Uebung wurde nicht reduziert")
        XCTAssertFalse(holds(lifted: 100, before: 100), "gleiche Last wie vor der Pause: die Reduktion griff nicht")
        XCTAssertFalse(holds(lifted: 105, before: 100), "wieder ueber dem alten Niveau: kein Rueckkehr-Rauschen mehr")
        XCTAssertFalse(holds(before: 0), "ein Koerpergewicht-Niveau vor der Pause ist keine Referenz")
    }

    func testAnExerciseJustBelowItsOldLoadCountsAsReduced() {
        XCTAssertTrue(holds(lifted: 97.5, before: 100), "auch eine kleine Reduktion ist eine Reduktion")
    }

    // MARK: - Echte Ueberlastung

    /// Review PR #320: deutliches Versagen (hoechstens die Haelfte der Mindestwiederholungen) wird nicht gehalten.
    func testAClearFailureIsRealOverloadEvenOnAReducedExercise() {
        XCTAssertFalse(holds(sessionSets: sets([2, 5, 5])), "2 von mindestens 5: hoechstens die Haelfte")
        XCTAssertFalse(holds(sessionSets: sets([4, 4, 4]), lowerReps: 8), "4 von mindestens 8: genau die Haelfte")
        XCTAssertTrue(holds(sessionSets: sets([5, 5, 5]), lowerReps: 8), "5 von mindestens 8 ist knapp verfehlt")
        XCTAssertTrue(holds(sessionSets: sets([3, 3, 3])), "3 von mindestens 5 ist knapp verfehlt")
    }

    /// Review PR #320: wiederholtes Versagen seit der Reduktion ist keine Rueckkehr-Schwaeche mehr.
    func testARepeatedMissSinceTheReductionIsRealOverload() {
        XCTAssertFalse(holds(missedEarlier: true))
    }

    func testClearFailureNeedsFailureAndAtMostHalfTheMinimum() {
        func clear(_ reps: Int, rir: Float, lower: Int) -> Bool {
            ComebackAdvisor.isClearFailure(ProgressionInputSet(setIndex: 0, reps: reps, rir: rir), lowerReps: lower)
        }
        XCTAssertTrue(clear(4, rir: 0, lower: 8))
        XCTAssertFalse(clear(5, rir: 0, lower: 8), "mehr als die Haelfte")
        XCTAssertFalse(clear(2, rir: 1, lower: 5), "freiwillig abgebrochen (RIR > 0) ist kein Versagen")
        XCTAssertFalse(clear(2, rir: 0.5, lower: 5), "RIR 0,5 ist noch kein Versagen")
        XCTAssertTrue(clear(0, rir: 0, lower: 1), "keine einzige Wiederholung bei Untergrenze 1")
        XCTAssertFalse(clear(8, rir: 0, lower: 8), "Untergrenze erreicht: gar kein Verfehlen")
    }

    /// Das Abwaerts-Verdikt und die Rueckkehr-Regel teilen sich EINE Definition von "verfehlt".
    func testTheEvaluatorAndTheReturnRuleShareOneMissDefinition() {
        let missed = ProgressionInputSet(setIndex: 0, reps: 3, rir: 0)
        XCTAssertTrue(ProgressionEvaluator.missedMinimumAtFailure(missed, lowerReps: 5))
        XCTAssertEqual(
            ProgressionEvaluator.evaluate(
                loggedSets: [missed], targetRepsRange: 5...8, targetSetCount: 1, isCompound: true, incrementStep: 2.5
            ),
            .deload(by: 2.5)
        )
        let withReserve = ProgressionInputSet(setIndex: 0, reps: 3, rir: 1)
        XCTAssertFalse(ProgressionEvaluator.missedMinimumAtFailure(withReserve, lowerReps: 5))
        XCTAssertEqual(
            ProgressionEvaluator.evaluate(
                loggedSets: [withReserve], targetRepsRange: 5...8, targetSetCount: 1, isCompound: true, incrementStep: 2.5
            ),
            .hold
        )
    }

    // MARK: - Eine Reduktion erhoeht nie ein Gewicht

    func testWeightAfterDeloadExamples() {
        XCTAssertEqual(ProgressionEvaluator.weightAfterDeload(from: 100, step: 2.5), 97.5)
        XCTAssertEqual(ProgressionEvaluator.weightAfterDeload(from: 4, step: 2.5), 2.5, "nie unter eine Schrittweite")
        XCTAssertNil(ProgressionEvaluator.weightAfterDeload(from: 2.5, step: 2.5), "genau eine Schrittweite: nichts Niedrigeres")
        XCTAssertNil(ProgressionEvaluator.weightAfterDeload(from: 2.0, step: 2.5),
                     "vorher: max(2,5, 2,0 - 2,5) = 2,5 - ein 'Deload' ERHOEHTE das Gewicht")
        XCTAssertNil(ProgressionEvaluator.weightAfterDeload(from: 0, step: 2.5))
        XCTAssertNil(ProgressionEvaluator.weightAfterDeload(from: 100, step: 0), "ohne gueltige Schrittweite gibt es keinen Abzug")
        XCTAssertNil(ProgressionEvaluator.weightAfterDeload(from: 100, step: -2.5))
    }

    /// Eigenschaft ueber ein dichtes Raster: das Ergebnis liegt immer UNTER dem Ausgangsgewicht und nie unter einer Schrittweite.
    func testAWeightAfterDeloadIsAlwaysBelowTheStartAndNeverBelowOneStep() {
        for step in [1.25, 2.5, 5.0] {
            for base in stride(from: 0.25, through: 40.0, by: 0.25) {
                if let reduced = ProgressionEvaluator.weightAfterDeload(from: base, step: step) {
                    XCTAssertLessThan(reduced, base, "base \(base), Schritt \(step)")
                    XCTAssertGreaterThanOrEqual(reduced, step, "base \(base), Schritt \(step)")
                } else {
                    XCTAssertLessThanOrEqual(base, step, "nur ein Gewicht bis zur Schrittweite hat keine Reduktion (base \(base), Schritt \(step))")
                }
            }
        }
    }

    /// Auch die Comeback-Rechnung erhoeht nie: bei einem Gewicht unter einer Schrittweite war der Boden
    /// `increment` HOEHER als das Gewicht (1,25 kg bei Schrittweite 2,5 -> 2,5 kg).
    func testTheComebackReductionNeverRaisesAWeight() {
        XCTAssertEqual(ComebackAdvisor.reducedWeight(current: 1.25, factor: 0.85, increment: 2.5), 1.25)
        XCTAssertEqual(ComebackAdvisor.reducedWeight(current: 2.0, factor: 0.5, increment: 2.5), 2.0)
        for increment in [1.25, 2.5, 5.0] {
            for factor in ComebackAdvisor.selectableReductions.map({ 1.0 - $0 }) {
                for current in stride(from: 0.25, through: 40.0, by: 0.25) {
                    XCTAssertLessThanOrEqual(
                        ComebackAdvisor.reducedWeight(current: current, factor: factor, increment: increment), current,
                        "current \(current), Faktor \(factor), Schritt \(increment)"
                    )
                }
            }
        }
    }

    // MARK: - Verdrahtung (die Data-Tests laufen im GitHub-CI, dieser Quelltext-Scan zusaetzlich auf jeder Plattform)

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    func testTheApplicatorUsesTheSharedRulesAndNoLongerHoldsTheWholeWindow() throws {
        let applicator = try Self.source("Sources/DeltiqData/ProgressionApplicator.swift")
        XCTAssertTrue(applicator.contains("ComebackAdvisor.holdsDeloadAsReturnNoise("), "die Entscheidung pro Uebung")
        XCTAssertTrue(applicator.contains("ProgressionEvaluator.weightAfterDeload("), "kein eigenes max(by, base - by) mehr")
        XCTAssertFalse(applicator.contains("gate.inReturnWindow"), "kein pauschales Halten im ganzen Fenster")
        XCTAssertFalse(applicator.contains("max(by, (baseWeight ?? 0) - by)"))

        let deload = try Self.source("Sources/DeltiqData/DeloadManager.swift")
        XCTAssertTrue(deload.contains("guard reduced < original else { continue }"), "startDeload erhoeht nie ein Gewicht")
    }
}
