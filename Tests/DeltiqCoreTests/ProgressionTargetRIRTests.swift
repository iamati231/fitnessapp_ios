import XCTest
@testable import DeltiqCore

/// Issue #318 (Produktentscheidung): die Progressionsschwelle folgt dem Ziel-RIR.
/// Prioritaet: 1. ausdruecklicher Plan-Override, 2. Ziel-RIR der Uebung, 3. Compound-/Isolation-Standard (2/1).
/// Dazu die Fenster-Regel gegen die Doppelreduktion nach einem Absenz-Deload.
final class ProgressionTargetRIRTests: XCTestCase {

    private func evaluate(
        rir: Float, reps: Int = 8, isCompound: Bool = true,
        override: Float? = nil, target: Float? = nil
    ) -> ProgressionAction {
        let sets = (0..<3).map { ProgressionInputSet(setIndex: $0, reps: reps, rir: rir) }
        return ProgressionEvaluator.evaluate(
            loggedSets: sets, targetRepsRange: 5...8, targetSetCount: 3,
            isCompound: isCompound, incrementStep: 2.5,
            targetRIROverride: override, exerciseTargetRIR: target
        )
    }

    // MARK: - Schwelle

    /// Akzeptanzkriterium: Kraftplan (Ziel-RIR 1) steigert einen Compound bei Obergrenze und RIR >= 1.
    func testStrengthPlanWithTargetRirOneProgressesACompoundAtRirOne() {
        XCTAssertEqual(evaluate(rir: 1, target: 1), .increaseWeight(by: 2.5))
        XCTAssertEqual(evaluate(rir: 0.5, target: 1), .hold, "RIR 0,5 liegt unter der Schwelle 1")
        // Vorher: das Ziel-RIR wurde ignoriert, die feste Compound-Schwelle 2 hielt den Kraftplan fest.
        XCTAssertEqual(evaluate(rir: 1, target: nil), .hold)
    }

    /// Akzeptanzkriterium: ein Abnehmen-Plan (Ziel-RIR 3) verlangt RIR >= 3.
    func testWeightLossPlanWithTargetRirThreeNeedsRirThree() {
        XCTAssertEqual(evaluate(rir: 2, target: 3), .hold, "vorher steigerte schon RIR 2")
        XCTAssertEqual(evaluate(rir: 3, target: 3), .increaseWeight(by: 2.5))
        XCTAssertEqual(evaluate(rir: 3.5, target: 3.5), .increaseWeight(by: 2.5), "halbe RIR-Werte der Generator-Plaene")
        XCTAssertEqual(evaluate(rir: 3, target: 3.5), .hold)
    }

    /// Akzeptanzkriterium: der Plan-Override schlaegt beides - in beide Richtungen.
    func testPlanOverrideBeatsTheExerciseTargetRir() {
        XCTAssertEqual(evaluate(rir: 1, override: 1, target: 3), .increaseWeight(by: 2.5))
        XCTAssertEqual(evaluate(rir: 2, override: 3, target: 1), .hold)
    }

    /// Ohne Ziel-RIR bleiben die bisherigen Standardwerte (Compound 2, Isolation 1).
    func testWithoutAnyTargetTheCompoundAndIsolationDefaultsApply() {
        XCTAssertEqual(evaluate(rir: 1, isCompound: true), .hold)
        XCTAssertEqual(evaluate(rir: 2, isCompound: true), .increaseWeight(by: 2.5))
        XCTAssertEqual(evaluate(rir: 0, isCompound: false), .hold)
        XCTAssertEqual(evaluate(rir: 1, isCompound: false), .increaseWeight(by: 2.5))
    }

    func testRequiredRirResolvesInThePromisedPriority() {
        XCTAssertEqual(ProgressionEvaluator.requiredRIR(planOverride: 3, exerciseTargetRIR: 1, isCompound: true), 3)
        XCTAssertEqual(ProgressionEvaluator.requiredRIR(planOverride: 0, exerciseTargetRIR: 3, isCompound: true), 0,
                       "ein Override von 0 ist ein echter Wert, kein 'nicht gesetzt'")
        XCTAssertEqual(ProgressionEvaluator.requiredRIR(planOverride: nil, exerciseTargetRIR: 1.5, isCompound: true), 1.5)
        XCTAssertEqual(ProgressionEvaluator.requiredRIR(planOverride: nil, exerciseTargetRIR: nil, isCompound: true),
                       ProgressionEvaluator.defaultRIRForCompound)
        XCTAssertEqual(ProgressionEvaluator.requiredRIR(planOverride: nil, exerciseTargetRIR: nil, isCompound: false),
                       ProgressionEvaluator.defaultRIRForIsolation)
    }

    /// Das Ziel-RIR betrifft NUR die Steigerungs-Schwelle: Obergrenze und Abwaerts-Verdikt bleiben unberuehrt.
    func testTargetRirChangesNeitherTheRepGateNorTheDeloadVerdict() {
        for target: Float in [0, 1, 3] {
            XCTAssertEqual(evaluate(rir: 3, reps: 7, target: target), .hold, "Obergrenze nicht erreicht -> Halten (Ziel-RIR \(target))")
            XCTAssertEqual(evaluate(rir: 0, reps: 3, target: target), .deload(by: 2.5), "Versagen unter der Untergrenze -> Abwaerts-Verdikt (Ziel-RIR \(target))")
        }
    }

    // MARK: - Fenster nach einer Absenz-Reduktion (Doppelreduktion) - nur die Zeit-Bedingung;
    // die Entscheidung pro Uebung (reduziert? knapp oder deutlich? wiederholt?) steht in ReturnWindowDeloadTests.

    private let applied = Date(timeIntervalSince1970: 1_700_000_000)
    private let day: TimeInterval = 86_400

    func testReturnWindowCoversExactlyTheDaysAfterTheReduction() {
        func inWindow(_ lastApplied: Date?, at date: Date, days: Int = 14) -> Bool {
            ComebackAdvisor.isWithinReturnWindow(lastAppliedAt: lastApplied, at: date, windowDays: days)
        }
        XCTAssertTrue(inWindow(applied, at: applied), "die erste Session direkt nach der Rueckfrage")
        XCTAssertTrue(inWindow(applied, at: applied.addingTimeInterval(13 * day)))
        XCTAssertFalse(inWindow(applied, at: applied.addingTimeInterval(14 * day)), "danach laeuft die normale Progression")
        XCTAssertFalse(inWindow(applied, at: applied.addingTimeInterval(-1)), "eine Session VOR der Reduktion ist nicht betroffen")
        XCTAssertFalse(inWindow(nil, at: applied), "ohne Absenz-Reduktion aendert sich nichts")
        XCTAssertFalse(inWindow(applied, at: applied, days: 0))
    }

    // MARK: - Verdrahtung (die UI-Tests laufen im GitHub-CI nicht - dieser Quelltext-Scan schon)

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Die Auswertung bekommt das Ziel-RIR der Uebung, und `apply` und `evaluateOnly` teilen sich EINEN
    /// Kern - sonst zeigt das Replay in der Zusammenfassung etwas anderes als `apply` geschrieben hat.
    func testApplicatorPassesTheExerciseTargetRirAndSharesOneCoreBetweenApplyAndReplay() throws {
        let applicator = try Self.source("Sources/DeltiqData/ProgressionApplicator.swift")
        XCTAssertTrue(applicator.contains("exerciseTargetRIR: exercise.targetRir"))
        XCTAssertEqual(applicator.components(separatedBy: "= evaluatedAction(for: exercise, in: session, gate: gate)").count - 1, 2,
                       "apply UND evaluateOnly rufen denselben Kern")
        XCTAssertEqual(applicator.components(separatedBy: "ProgressionEvaluator.evaluate(").count - 1, 1,
                       "es gibt genau EINEN Aufruf des Evaluators - kein zweiter Pfad mit eigener Schwelle")
    }

    /// Der Footer im Uebungseditor nennt die effektive Schwelle (Aufloesung wie in der Auswertung) und
    /// beide Texte existieren in allen drei Sprachen mit dem Platzhalter.
    func testExerciseEditorFooterNamesTheEffectiveThresholdInAllLanguages() throws {
        let editor = try Self.source("Sources/DeltiqUI/Workout/ExerciseEditorView.swift")
        XCTAssertTrue(editor.contains("ProgressionEvaluator.requiredRIR("), "derselbe Resolver wie die Auswertung")
        XCTAssertFalse(editor.contains("smartProgressionFooterCompound") || editor.contains("smartProgressionFooterIsolation"),
                       "die festen 2/1-Texte sind ersetzt")

        let catalog = try Self.source("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        for key in ["editor.exercise.smartProgressionFooter", "editor.exercise.smartProgressionFooterPlanOverride"] {
            XCTAssertTrue(editor.contains("\"\(key)\""), "\(key) wird im Editor benutzt")
            let localizations = try XCTUnwrap((strings[key] as? [String: Any])?["localizations"] as? [String: Any], "\(key) fehlt im Katalog")
            for language in ["de", "en", "tr"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = try XCTUnwrap(unit?["value"] as? String, "\(key)/\(language) fehlt")
                XCTAssertTrue(value.contains("%@"), "\(key)/\(language): der Platzhalter fuer die Schwelle fehlt")
            }
        }
    }
}
