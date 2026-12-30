#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Issue #318: die Applicator-Seite der Progressions-Regeln.
///   * Schwelle = Plan-Override > Ziel-RIR der Uebung > Compound-/Isolation-Standard
///   * Koerpergewicht-Guard: ohne Zusatzgewicht wird nie ein Gewicht geschrieben
///   * Doppelreduktion: im Fenster nach einer Absenz-Reduktion wird das Abwaerts-Verdikt einer TATSAECHLICH
///     reduzierten Uebung bei knappem Verfehlen zum Halten - nicht bei deutlichem oder wiederholtem Versagen
///   * eine Reduktion erhoeht nie ein Gewicht (auch nicht unterhalb der Schrittweite)
/// Jede Regel gilt fuer `apply` UND das Replay `evaluateOnly` - beide teilen sich einen Kern.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class ProgressionApplicatorTargetRIRTests: XCTestCase {

    private typealias LogSpec = (weight: Double, reps: Int, rir: Float)

    private struct Scene {
        let container: ModelContainer
        let context: ModelContext
        let day: TrainingDay
        let session: WorkoutSession
    }

    private func makeScene(sessionEnd: Date = Date(), planOverride: Float? = nil) throws -> Scene {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let plan = TrainingPlan(name: "P", programType: "custom", isActive: true)
        plan.progressionTargetRIROverride = planOverride
        context.insert(plan)
        let day = TrainingDay(name: "A", weekday: 2, type: .chest, plan: plan)
        context.insert(day)
        let session = WorkoutSession(
            startTime: sessionEnd.addingTimeInterval(-3600), endTime: sessionEnd, isCompleted: true, day: day
        )
        context.insert(session)
        return Scene(container: container, context: context, day: day, session: session)
    }

    /// Eine Plan-Uebung (5-8 Wdh., so viele Saetze wie `logs`) mit den geloggten Saetzen der Session.
    @discardableResult
    private func addExercise(
        _ scene: Scene, name: String = "Back Squat", suggestedWeight: Double?, targetRir: Float,
        isCompound: Bool = true, role: ExerciseRole = .workingSet, orderIndex: Int = 0, logs: [LogSpec]
    ) throws -> Exercise {
        let exercise = Exercise(
            name: name, exerciseTemplateID: UUID(), sets: logs.count, repsMin: 5, repsMax: 8,
            suggestedWeight: suggestedWeight, orderIndex: orderIndex, targetRir: targetRir,
            isCompound: isCompound, role: role, day: scene.day
        )
        scene.context.insert(exercise)
        for (index, log) in logs.enumerated() {
            scene.context.insert(ExerciseLog(
                setIndex: index, weight: log.weight, reps: log.reps, rir: log.rir,
                exercise: exercise, session: scene.session
            ))
        }
        try scene.context.save()
        return exercise
    }

    private func sets(_ count: Int = 3, weight: Double, reps: Int, rir: Float) -> [LogSpec] {
        Array(repeating: (weight: weight, reps: reps, rir: rir), count: count)
    }

    /// Eine FRUEHERE, abgeschlossene Session derselben Uebung - die Historie, aus der die Doppelreduktions-Regel
    /// liest (Last vor der Pause, fruehere Fehlversuche seit der Reduktion).
    private func addEarlierSession(
        _ scene: Scene, for exercise: Exercise, endedAt end: Date, logs: [LogSpec]
    ) throws {
        let earlier = WorkoutSession(
            startTime: end.addingTimeInterval(-3600), endTime: end, isCompleted: true, day: scene.day
        )
        scene.context.insert(earlier)
        for (index, log) in logs.enumerated() {
            scene.context.insert(ExerciseLog(
                setIndex: index, weight: log.weight, reps: log.reps, rir: log.rir,
                exercise: exercise, session: earlier
            ))
        }
        try scene.context.save()
    }

    /// Ein eigener, leerer UserDefaults-Suite (Zeitstempel der Absenz-Reduktion optional gesetzt) - nie `.standard`.
    private func makeDefaults(lastAppliedAt: Date? = nil) -> UserDefaults {
        let suite = "ProgressionApplicatorTargetRIRTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        if let lastAppliedAt {
            defaults.set(lastAppliedAt.timeIntervalSince1970, forKey: AbsenceDeload.lastAppliedKey)
        }
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    // MARK: - Schwelle

    /// Akzeptanzkriterium: Kraftplan (Ziel-RIR 1) steigert einen Compound bei Obergrenze und RIR >= 1.
    func testStrengthPlanTargetRirOneProgressesACompoundAtRirOne() throws {
        let scene = try makeScene()
        let squat = try addExercise(scene, suggestedWeight: 100, targetRir: 1, logs: sets(weight: 100, reps: 8, rir: 1))
        let defaults = makeDefaults()

        let replay = ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults)
        let outcomes = ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults)

        XCTAssertEqual(outcomes.map(\.action), [.increaseWeight(by: 2.5)], "vorher hielt die feste Schwelle 2 den Kraftplan fest")
        XCTAssertEqual(squat.suggestedWeight, 102.5)
        XCTAssertEqual(replay.map(\.action), outcomes.map(\.action), "das Replay zeigt, was apply schreibt")
    }

    /// Akzeptanzkriterium: ein Abnehmen-Plan (Ziel-RIR 3) verlangt RIR >= 3.
    func testWeightLossPlanTargetRirThreeNeedsRirThree() throws {
        let tooEasyToTrust = try makeScene()
        let held = try addExercise(tooEasyToTrust, suggestedWeight: 100, targetRir: 3, logs: sets(weight: 100, reps: 8, rir: 2))
        XCTAssertTrue(ProgressionApplicator.apply(to: tooEasyToTrust.session, in: tooEasyToTrust.context, defaults: makeDefaults()).isEmpty,
                      "RIR 2 liegt unter der Schwelle 3 - vorher steigerte genau das schon")
        XCTAssertEqual(held.suggestedWeight, 100)
        XCTAssertTrue(ProgressionApplicator.evaluateOnly(for: tooEasyToTrust.session, defaults: makeDefaults()).isEmpty)

        let enoughReserve = try makeScene()
        let raised = try addExercise(enoughReserve, suggestedWeight: 100, targetRir: 3, logs: sets(weight: 100, reps: 8, rir: 3))
        XCTAssertEqual(ProgressionApplicator.apply(to: enoughReserve.session, in: enoughReserve.context, defaults: makeDefaults()).count, 1)
        XCTAssertEqual(raised.suggestedWeight, 102.5)
    }

    /// Akzeptanzkriterium: der Plan-Override schlaegt das Ziel-RIR der Uebung - in beide Richtungen.
    func testPlanOverrideBeatsTheExerciseTargetRir() throws {
        let stricter = try makeScene(planOverride: 3)
        let held = try addExercise(stricter, suggestedWeight: 100, targetRir: 1, logs: sets(weight: 100, reps: 8, rir: 1))
        XCTAssertTrue(ProgressionApplicator.apply(to: stricter.session, in: stricter.context, defaults: makeDefaults()).isEmpty,
                      "Override 3 verlangt RIR 3, obwohl die Uebung Ziel-RIR 1 traegt")
        XCTAssertEqual(held.suggestedWeight, 100)

        let looser = try makeScene(planOverride: 1)
        let raised = try addExercise(looser, suggestedWeight: 100, targetRir: 3, logs: sets(weight: 100, reps: 8, rir: 1))
        XCTAssertEqual(ProgressionApplicator.apply(to: looser.session, in: looser.context, defaults: makeDefaults()).count, 1,
                       "Override 1 reicht, obwohl die Uebung Ziel-RIR 3 traegt")
        XCTAssertEqual(raised.suggestedWeight, 102.5)
    }

    // MARK: - Koerpergewicht-Guard

    /// Akzeptanzkriterium: eine Uebung mit allen Logs bei Gewicht 0 erzeugt nie `suggestedWeight > 0`.
    func testBodyweightExerciseNeverGetsASuggestedWeight() throws {
        let scene = try makeScene()
        let pushUp = try addExercise(scene, name: "Push-Up", suggestedWeight: nil, targetRir: 2,
                                     logs: sets(weight: 0, reps: 8, rir: 3))
        let defaults = makeDefaults()

        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).isEmpty,
                      "vorher: bei der Obergrenze wurde `0 + 2,5` als Vorgabe geschrieben")
        XCTAssertNil(pushUp.suggestedWeight)
        XCTAssertTrue(ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults).isEmpty, "auch kein Feier-Hinweis im Replay")
    }

    func testBodyweightFailureDoesNotWriteAWeightEither() throws {
        let scene = try makeScene()
        // Untere Grenze verfehlt UND Versagen: bei Zusatzgewicht ein Abwaerts-Verdikt, hier gibt es nichts zu senken.
        let pullUp = try addExercise(scene, name: "Pull-Up", suggestedWeight: nil, targetRir: 2,
                                     logs: sets(weight: 0, reps: 3, rir: 0))
        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).isEmpty)
        XCTAssertNil(pullUp.suggestedWeight, "vorher: `max(2,5, 0 - 2,5)` schrieb 2,5 kg als Vorgabe")
    }

    /// Gegenprobe: mit Zusatzgewicht (Gewichtsweste, Dip-Guertel) bleibt die Progression erhalten.
    func testWeightedBodyweightExerciseStillProgresses() throws {
        let scene = try makeScene()
        let dip = try addExercise(scene, name: "Dips", suggestedWeight: 10, targetRir: 2, logs: sets(weight: 10, reps: 8, rir: 3))
        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).count, 1)
        XCTAssertEqual(dip.suggestedWeight, 12.5)
    }

    /// Ein im Editor getippter Vorschlag "0" heisst "keiner": die Steigerung rechnet vom geloggten Zusatzgewicht, nicht
    /// von 0. Vorher: 0 + 2,5 = 2,5 kg - und die naechste Einheit wurde mit 2,5 statt 10 kg vorbefuellt.
    func testAZeroSuggestedWeightIsTreatedAsNoSuggestion() throws {
        let scene = try makeScene()
        let dip = try addExercise(scene, name: "Dips", suggestedWeight: 0, targetRir: 2, logs: sets(weight: 10, reps: 8, rir: 3))
        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).count, 1)
        XCTAssertEqual(dip.suggestedWeight, 12.5)
    }

    // MARK: - Doppelreduktion nach einem Absenz-Deload

    /// Ticket-Szenario 1: Rueckkehr nach 30 Tagen, die Uebung wurde tatsaechlich reduziert (100 -> 85 kg), in
    /// Session 1 knapp zu wenig Wiederholungen: KEIN zweiter Abzug auf das schon reduzierte Gewicht.
    func testAMildMissOnAnExerciseTheAbsenceDeloadReducedBecomesHold() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-33 * 86_400),
                              logs: sets(weight: 100, reps: 6, rir: 2))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-3 * 86_400))

        XCTAssertTrue(ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults).isEmpty)
        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).isEmpty)
        XCTAssertEqual(squat.suggestedWeight, 85, "die Comeback-Last ist der neue Stand, kein zweiter Abzug")
    }

    /// Review PR #320: das Fenster schuetzt nur Uebungen, die TATSAECHLICH reduziert wurden. Vorher hielt es
    /// jedes Abwaerts-Verdikt aller Uebungen fest - auch das einer Uebung, die die Absenz-Reduktion nie beruehrt hat.
    func testAnExerciseTheAbsenceDeloadDidNotReduceKeepsItsDownwardVerdict() throws {
        let end = Date()
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-3 * 86_400))

        // (a) keine Historie vor der Pause - z. B. eine neu in den Plan genommene Uebung
        let fresh = try makeScene(sessionEnd: end)
        let newLift = try addExercise(fresh, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        XCTAssertEqual(ProgressionApplicator.apply(to: fresh.session, in: fresh.context, defaults: defaults).map(\.action),
                       [.deload(by: 2.5)])
        XCTAssertEqual(newLift.suggestedWeight, 82.5)

        // (b) dasselbe Gewicht wie vor der Pause: die Reduktion hat diese Uebung nicht beruehrt
        let unchanged = try makeScene(sessionEnd: end)
        let sameLoad = try addExercise(unchanged, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        try addEarlierSession(unchanged, for: sameLoad, endedAt: end.addingTimeInterval(-33 * 86_400),
                              logs: sets(weight: 85, reps: 6, rir: 2))
        XCTAssertEqual(ProgressionApplicator.apply(to: unchanged.session, in: unchanged.context, defaults: defaults).map(\.action),
                       [.deload(by: 2.5)])
        XCTAssertEqual(sameLoad.suggestedWeight, 82.5)
    }

    /// Dieselbe Session, zwei Uebungen: die reduzierte wird gehalten, die nicht reduzierte wird gesenkt.
    func testTheGuardDecidesPerExerciseInTheSameSession() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, name: "Back Squat", suggestedWeight: 85, targetRir: 2,
                                    logs: sets(weight: 85, reps: 3, rir: 0))
        let bench = try addExercise(scene, name: "Bench Press", suggestedWeight: 60, targetRir: 2,
                                    logs: sets(weight: 60, reps: 3, rir: 0))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-33 * 86_400),
                              logs: sets(weight: 100, reps: 6, rir: 2))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-3 * 86_400))

        let outcomes = ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults)

        XCTAssertEqual(outcomes.map(\.exerciseName), ["Bench Press"])
        XCTAssertEqual(outcomes.map(\.action), [.deload(by: 2.5)])
        XCTAssertEqual(squat.suggestedWeight, 85, "reduziert und knapp verfehlt: Rueckkehr-Schwaeche, gehalten")
        XCTAssertEqual(bench.suggestedWeight, 57.5, "nicht reduziert: das normale Abwaerts-Verdikt")
    }

    /// Review PR #320: deutliches Versagen (hoechstens die Haelfte der Mindestwiederholungen) ist echte
    /// Ueberlastung - die Reduktion bleibt auch fuer eine reduzierte Uebung im Fenster moeglich.
    func testAClearFailureInsideTheWindowStillLowersAReducedExercise() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 2, rir: 0))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-33 * 86_400),
                              logs: sets(weight: 100, reps: 6, rir: 2))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-3 * 86_400))

        let replay = ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults)
        let outcomes = ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults)

        XCTAssertEqual(outcomes.map(\.action), [.deload(by: 2.5)], "2 Wiederholungen bei mindestens 5 und Versagen: keine Rueckkehr-Schwaeche mehr")
        XCTAssertEqual(squat.suggestedWeight, 82.5)
        XCTAssertEqual(replay.map(\.action), outcomes.map(\.action), "das Replay zeigt, was apply schreibt")
        XCTAssertEqual(ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults).map(\.action), outcomes.map(\.action),
                       "auch nach apply sagt das Replay dasselbe - die Entscheidung haengt an den Logs, nicht am geaenderten Gewicht")
    }

    /// Review PR #320: wiederholtes Versagen seit der Reduktion ist echte Ueberlastung. Das erste knappe Verfehlen
    /// bleibt Rueckkehr-Schwaeche (Halten, siehe oben) - erst das zweite senkt.
    func testARepeatedMissSinceTheReductionLowersTheExerciseAgain() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-36 * 86_400),
                              logs: sets(weight: 100, reps: 6, rir: 2))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-3 * 86_400),
                              logs: sets(weight: 85, reps: 3, rir: 0))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-6 * 86_400))

        let outcomes = ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults)

        XCTAssertEqual(outcomes.map(\.action), [.deload(by: 2.5)], "zweites Verfehlen seit der Reduktion: echte Ueberlastung")
        XCTAssertEqual(squat.suggestedWeight, 82.5)
    }

    /// Gegenprobe: eine fruehere Session im Fenster OHNE Fehlversuch macht das heutige Verfehlen nicht zum "wiederholten".
    func testAnEarlierSessionWithoutAMissDoesNotCountAsRepeatedFailure() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-36 * 86_400),
                              logs: sets(weight: 100, reps: 6, rir: 2))
        try addEarlierSession(scene, for: squat, endedAt: end.addingTimeInterval(-3 * 86_400),
                              logs: sets(weight: 85, reps: 6, rir: 1))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-6 * 86_400))

        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).isEmpty)
        XCTAssertEqual(squat.suggestedWeight, 85)
    }

    /// Ticket-Szenario 2: schafft der Nutzer nach der Rueckkehr die volle Wiederholungszahl, bleibt ein Aufwaerts-Verdikt moeglich.
    func testUpwardVerdictInsideTheWindowStillApplies() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 8, rir: 2))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-3 * 86_400))

        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).count, 1)
        XCTAssertEqual(squat.suggestedWeight, 87.5)
    }

    /// Ticket-Szenario 3: ohne Absenz-Deload bleibt das normale Abwaerts-Verdikt erhalten (kein uebermaessiger Schutz).
    func testDownwardVerdictWithoutAnAbsenceDeloadIsUnchanged() throws {
        let scene = try makeScene()
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))

        let outcomes = ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults())
        XCTAssertEqual(outcomes.map(\.action), [.deload(by: 2.5)])
        XCTAssertEqual(squat.suggestedWeight, 82.5)
    }

    /// Nach dem Fenster (14 Tage) laeuft wieder die normale Progression - auch ein echtes Ueberlast-Signal wird gesenkt.
    func testDownwardVerdictAfterTheWindowAppliesAgain() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-20 * 86_400))

        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).count, 1)
        XCTAssertEqual(squat.suggestedWeight, 82.5)
    }

    /// Eine Session VOR der Absenz-Reduktion (z. B. ein Replay) liegt nicht im Fenster.
    func testASessionBeforeTheAbsenceDeloadIsNotAffected() throws {
        let end = Date()
        let scene = try makeScene(sessionEnd: end)
        let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2, logs: sets(weight: 85, reps: 3, rir: 0))
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(2 * 86_400))

        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).count, 1)
        XCTAssertEqual(squat.suggestedWeight, 82.5)
    }

    // MARK: - Basis ist das gehobene Gewicht (Review TR3-01)

    /// Vorschlag, gehobenes Gewicht, Wiederholungen (5-8), RIR und der Vorschlag danach.
    func testTheNextSuggestionStartsFromTheLiftedWeight() throws {
        let cases: [(stored: Double, lifted: Double, reps: Int, rir: Float, expected: Double)] = [
            (50, 60, 8, 2, 62.5),   // Obergrenze geschafft, schwerer als vorgeschlagen
            (80, 60, 8, 2, 80),     // Obergrenze geschafft, leichter: ein Erfolg senkt nie
            (80, 60, 3, 0, 57.5),   // verfehlt, leichter
            (80, 90, 3, 0, 87.5),   // verfehlt, schwerer
            (50, 60, 6, 2, 60),     // gehalten, schwerer: sonst stuenden 50 vorausgefuellt
            (80, 60, 6, 2, 80)      // gehalten, leichter: der Vorschlag bleibt
        ]
        for c in cases {
            let scene = try makeScene()
            let squat = try addExercise(scene, suggestedWeight: c.stored, targetRir: 2,
                                        logs: sets(weight: c.lifted, reps: c.reps, rir: c.rir))
            ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults())
            XCTAssertEqual(squat.suggestedWeight, c.expected, "\(c)")
        }
    }

    /// Direkt nach der Deload-Woche sind die Satzfelder noch mit dem Deload-Gewicht vorausgefuellt: ein Erfolg
    /// damit darf den alten Vorschlag weder ueberschreiben noch als Steigerung gefeiert werden. Das Replay nach
    /// `apply` sagt dasselbe wie `apply` selbst.
    func testASuccessBelowTheSuggestionKeepsItAndReportsNothing() throws {
        let scene = try makeScene()
        let squat = try addExercise(scene, suggestedWeight: 100, targetRir: 2,
                                    logs: sets(weight: 50, reps: 8, rir: 2))
        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).isEmpty)
        XCTAssertTrue(ProgressionApplicator.evaluateOnly(for: scene.session, defaults: makeDefaults()).isEmpty)
        XCTAssertEqual(squat.suggestedWeight, 100)
    }

    func testTheReplayStillReportsAnIncreaseAfterApply() throws {
        let scene = try makeScene()
        try addExercise(scene, suggestedWeight: 80, targetRir: 2, logs: sets(weight: 90, reps: 8, rir: 2))
        ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults())
        XCTAssertEqual(
            ProgressionApplicator.evaluateOnly(for: scene.session, defaults: makeDefaults()).map(\.newSuggestedWeight),
            [92.5]
        )
    }

    func testInsideTheReturnWindowTheStoredSuggestionStaysTheBase() throws {
        let end = Date()
        let defaults = makeDefaults(lastAppliedAt: end.addingTimeInterval(-3 * 86_400))
        for (reps, expected) in [(6, 85.0), (8, 87.5)] {
            let scene = try makeScene(sessionEnd: end)
            let squat = try addExercise(scene, suggestedWeight: 85, targetRir: 2,
                                        logs: sets(weight: 90, reps: reps, rir: 2))
            ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults)
            XCTAssertEqual(squat.suggestedWeight, expected, "\(reps) Wdh.")
        }
    }

    // MARK: - Eine Reduktion erhoeht nie ein Gewicht

    /// Review PR #320: `max(Schritt, Gewicht - Schritt)` machte aus 2,0 kg bei Schrittweite 2,5 ein "Deload" auf 2,5 kg.
    func testADeloadNeverRaisesAWeightBelowTheProgressionStep() throws {
        let scene = try makeScene()
        let fly = try addExercise(scene, name: "Fliegende", suggestedWeight: 2, targetRir: 2, isCompound: false,
                                  logs: sets(weight: 2, reps: 3, rir: 0))
        let defaults = makeDefaults()

        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).isEmpty,
                      "nichts Niedrigeres moeglich: Halten statt Pseudo-Deload")
        XCTAssertEqual(fly.suggestedWeight, 2, "vorher: 2,5 kg - ein 'Deload', der das Gewicht erhoehte")
        XCTAssertTrue(ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults).isEmpty,
                      "auch im Replay kein Abwaerts-Hinweis")
    }

    func testADeloadAtExactlyOneStepStaysPut() throws {
        let scene = try makeScene()
        let raise = try addExercise(scene, name: "Lateral Raise", suggestedWeight: 2.5, targetRir: 2, isCompound: false,
                                    logs: sets(weight: 2.5, reps: 3, rir: 0))
        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).isEmpty)
        XCTAssertEqual(raise.suggestedWeight, 2.5)
    }

    /// Gegenprobe: knapp ueber einer Schrittweite wird weiter gesenkt - bis auf eine Schrittweite, nie darunter.
    func testADeloadJustAboveTheStepStillLowersTheWeightToOneStep() throws {
        let scene = try makeScene()
        let curl = try addExercise(scene, name: "Curl", suggestedWeight: 4, targetRir: 2, isCompound: false,
                                   logs: sets(weight: 4, reps: 3, rir: 0))
        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).map(\.action),
                       [.deload(by: 2.5)])
        XCTAssertEqual(curl.suggestedWeight, 2.5)
    }

    /// Die Schrittweite ist die der Uebung: bei 1,25 kg liegt 2,0 kg ueber der Schrittweite und wird auf 1,25 gesenkt.
    func testTheFloorFollowsTheExercisesOwnProgressionStep() throws {
        let scene = try makeScene()
        let lateral = try addExercise(scene, name: "Seitheben Kabel", suggestedWeight: 2, targetRir: 2, isCompound: false,
                                      logs: sets(weight: 2, reps: 3, rir: 0))
        lateral.progressionStep = 1.25

        XCTAssertEqual(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults()).map(\.action),
                       [.deload(by: 1.25)])
        XCTAssertEqual(lateral.suggestedWeight, 1.25)
    }

    // MARK: - Replay und apply bleiben gleich

    /// Warm-up/Cool-down haben keinen Progressions-Reiz: `apply` ueberspringt sie, das Replay feierte sie bisher.
    func testReplayIgnoresWarmupAndCooldownLikeApplyDoes() throws {
        let scene = try makeScene()
        try addExercise(scene, name: "Aufwärmen", suggestedWeight: 40, targetRir: 2, isCompound: false,
                        role: .warmup, logs: sets(weight: 40, reps: 8, rir: 3))
        let defaults = makeDefaults()

        XCTAssertTrue(ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults).isEmpty)
        XCTAssertTrue(ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults).isEmpty)
    }

    // MARK: - Gleichnamige Zeilen am selben Tag

    /// Hauptsatz (3 x 4 Wdh. am Versagen) + Back-off (2 x 8 Wdh. mit Reserve) derselben Uebung - gewollt, siehe
    /// `ExerciseLog.exerciseOrderIndexSnapshot`. Die Reihenfolge von `activeExercises` ist nicht garantiert,
    /// darum wird pro Zeile geprueft, nicht pro Outcome-Position.
    private func addMainAndBackOffRows(_ scene: Scene) throws -> (main: Exercise, backOff: Exercise) {
        let main = try addExercise(scene, name: "Bankdruecken", suggestedWeight: 100, targetRir: 1,
                                   logs: sets(weight: 100, reps: 4, rir: 0))
        let backOff = try addExercise(scene, name: "Bankdruecken", suggestedWeight: 80, targetRir: 1, orderIndex: 1,
                                      logs: sets(2, weight: 80, reps: 8, rir: 3))
        return (main, backOff)
    }

    /// Jede Zeile wird nur an ihren EIGENEN Saetzen gemessen. Vorher fing der Namensvergleich auch die Saetze der
    /// anderen Zeile: das Versagen des Hauptsatzes senkte das saubere Back-off auf 77,5 statt es auf 82,5 zu heben.
    func testSameNamedRowsOfOneDayAreJudgedOnTheirOwnSets() throws {
        let scene = try makeScene()
        let rows = try addMainAndBackOffRows(scene)
        let defaults = makeDefaults()

        let replay = ProgressionApplicator.evaluateOnly(for: scene.session, defaults: defaults)
        let outcomes = ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: defaults)

        XCTAssertEqual(rows.main.suggestedWeight, 97.5, "der Hauptsatz verfehlte die Untergrenze am Versagen")
        XCTAssertEqual(rows.backOff.suggestedWeight, 82.5, "das Back-off schaffte die Obergrenze mit Reserve")
        XCTAssertEqual(outcomes.map(\.action.weightDelta).sorted(), [-2.5, 2.5])
        XCTAssertEqual(replay.map(\.action.weightDelta).sorted(), outcomes.map(\.action.weightDelta).sorted(),
                       "das Replay zeigt, was apply schreibt")
    }

    /// Der Namens-Fallback bleibt fuer verwaiste Saetze (Backref mid-session genullt) - mit der Position beim Loggen,
    /// damit auch hier gleichnamige Zeilen getrennt bleiben.
    func testOrphanedSetsStayWithTheRowTheyWereLoggedOn() throws {
        let scene = try makeScene()
        let rows = try addMainAndBackOffRows(scene)
        for log in scene.session.logs { log.exercise = nil }
        try scene.context.save()

        ProgressionApplicator.apply(to: scene.session, in: scene.context, defaults: makeDefaults())

        XCTAssertEqual(rows.main.suggestedWeight, 97.5)
        XCTAssertEqual(rows.backOff.suggestedWeight, 82.5)
    }
}
#endif
