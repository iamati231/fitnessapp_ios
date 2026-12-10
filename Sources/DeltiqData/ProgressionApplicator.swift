#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// DEL-052 + DEL-053: Wendet den `ProgressionEvaluator` auf eine
/// abgeschlossene `WorkoutSession` an. Pro Plan-Uebung in der Session:
///
///   1. Logs filtern auf DIESE Uebung
///   2. In `ProgressionInputSet` projizieren (RIR + reps)
///   3. Evaluator-Action holen
///   4. Bei `.increaseWeight` / `.deload` das `Exercise.suggestedWeight`
///      aktualisieren — naechstes Mal startet der User mit dem neuen Ziel.
///   5. UI-Layer bekommt eine Liste `[ProgressionOutcome]` zurueck fuer
///      die Celebration in WorkoutSummary.
///
/// Wird aus `ActiveWorkoutView.finishWorkout()` aufgerufen, NACH dem
/// PR-Sync. Pure side-effects: schreibt Felder, ruft NICHT `save()` — der
/// modelContext-autosave handled das.
public enum ProgressionApplicator {

    /// Resultat pro Uebung — wird vom UI fuer die Celebration-Liste benutzt.
    public struct ProgressionOutcome: Sendable, Identifiable {
        public let id: UUID
        public let exerciseName: String
        public let action: ProgressionAction
        /// Neues Ziel-Gewicht NACH Anwendung der Action (= Wert, der jetzt
        /// in `Exercise.suggestedWeight` steht). Nil wenn die Uebung kein
        /// Gewicht trackt (Cardio / TimeBased) — dann ist die Progression
        /// rein informational.
        public let newSuggestedWeight: Double?

        public init(exerciseName: String, action: ProgressionAction, newSuggestedWeight: Double?) {
            self.id = UUID()
            self.exerciseName = exerciseName
            self.action = action
            self.newSuggestedWeight = newSuggestedWeight
        }
    }

    /// Wendet die Progression-Logik auf alle Plan-Uebungen der `session.day`
    /// an. Returns `[ProgressionOutcome]` fuer UI-Render, gefiltert auf
    /// `.increaseWeight` und `.deload` — `.hold` wird ueberschlagen (nichts
    /// zu feiern, kein Toast).
    ///
    /// DEL-057: liest `session.sessionFeeling` und veto'd jede
    /// `.increaseWeight`-Action zu `.hold`, wenn der User das Workout als
    /// "sehr schwer" oder "zerstoert" markiert hat (Erschoepfungs-Schutz).
    ///
    /// Issue #318: Schwelle = Plan-Override > Ziel-RIR der Uebung > Compound-/Isolation-Standard;
    /// reine Koerpergewicht-Uebungen (alle Saetze ohne Zusatzgewicht) schreiben nie ein Gewicht; das
    /// Abwaerts-Verdikt einer TATSAECHLICH reduzierten Uebung wird im Fenster nach einer Absenz-Reduktion zum
    /// Halten - ausser bei deutlichem oder wiederholtem Versagen (`ComebackAdvisor.holdsDeloadAsReturnNoise`);
    /// eine Reduktion erhoeht nie ein Gewicht. `defaults` ist nur fuer Tests austauschbar (Zeitstempel der
    /// Absenz-Reduktion).
    @discardableResult
    public static func apply(
        to session: WorkoutSession,
        in context: ModelContext,
        defaults: UserDefaults = .standard
    ) -> [ProgressionOutcome] {
        guard let day = session.day else { return [] }
        let gate = SessionGate(session: session, defaults: defaults)
        var outcomes: [ProgressionOutcome] = []

        // `activeExercises` filtert DEL-049-Archive aus.
        for exercise in day.activeExercises {
            guard let evaluation = evaluatedAction(for: exercise, in: session, gate: gate) else { continue }
            let action = evaluation.action

            // Auswirkungen auf das suggestedWeight schreiben. Ein Vorschlag von 0 (im Editor getippt) heisst "keiner"
            // (wie in `AbsenceDeload.apply`) - sonst wuerde aus 10 kg Zusatzgewicht `0 + Schritt` und das Vorbefuellen
            // der naechsten Einheit nahme den niedrigeren Plan-Wert.
            let baseWeight = exercise.suggestedWeight.flatMap { $0 > 0 ? $0 : nil } ?? lastLoggedWeight(in: evaluation.logs)
            var newWeight: Double? = exercise.suggestedWeight
            switch action {
            case .increaseWeight(let by):
                let updated = (baseWeight ?? 0) + by
                exercise.suggestedWeight = updated
                newWeight = updated
            case .deload(let by):
                // Eine Schrittweite weniger, nie unter eine Schrittweite - und NIE mehr als vorher: liegt das
                // Gewicht nicht ueber der Schrittweite, gibt es nichts Niedrigeres (Halten, kein Outcome).
                // Vorher machte `max(by, base - by)` aus 2,0 kg bei Schrittweite 2,5 ein "Deload" auf 2,5 kg.
                // (Reine Koerpergewicht-Uebungen landen seit #318 gar nicht mehr hier -
                // `evaluatedAction(for:in:gate:)` filtert sie.)
                guard let updated = ProgressionEvaluator.weightAfterDeload(from: baseWeight ?? 0, step: by) else { continue }
                exercise.suggestedWeight = updated
                newWeight = updated
            case .hold:
                // Kein Schreibvorgang.
                break
            }

            // Hold-Outcomes sammeln wir nicht — sie generieren kein UI.
            if case .hold = action { continue }
            outcomes.append(
                ProgressionOutcome(
                    exerciseName: exercise.name,
                    action: action,
                    newSuggestedWeight: newWeight
                )
            )
        }

        return outcomes
    }

    /// Read-only Variante fuer WorkoutSummary-Replay. Gleicher Algorithmus
    /// wie `apply` (derselbe Kern: `evaluatedAction(for:in:gate:)`), aber OHNE Mutation der
    /// `Exercise.suggestedWeight`. UI nutzt das, um die Celebration auch beim Wiederoeffnen einer frisch
    /// abgeschlossenen Session korrekt zu rendern, ohne den Wert ein zweites Mal weiterzuschieben.
    public static func evaluateOnly(
        for session: WorkoutSession,
        defaults: UserDefaults = .standard
    ) -> [ProgressionOutcome] {
        guard let day = session.day else { return [] }
        let gate = SessionGate(session: session, defaults: defaults)
        var outcomes: [ProgressionOutcome] = []
        for exercise in day.activeExercises {
            guard let evaluation = evaluatedAction(for: exercise, in: session, gate: gate) else { continue }
            if case .hold = evaluation.action { continue }
            outcomes.append(
                ProgressionOutcome(
                    exerciseName: exercise.name,
                    action: evaluation.action,
                    newSuggestedWeight: exercise.suggestedWeight
                )
            )
        }
        return outcomes
    }

    // MARK: - Gemeinsamer Kern

    /// Was fuer die GANZE Session gilt - einmal vor der Schleife ausgewertet.
    private struct SessionGate {
        /// DEL-057: Session-Feeling "sehr schwer"/"zerstoert" verbietet jede Steigerung.
        let feelingVetoesIncrease: Bool
        /// Issue #318: Zeitpunkt der Absenz-Reduktion, WENN die Session in ihrem Fenster liegt - sonst `nil`.
        /// Das Fenster allein haelt nichts fest: ob ein Abwaerts-Verdikt Rueckkehr-Rauschen ist, entscheidet
        /// `isReturnNoise` pro Uebung.
        let returnWindowStart: Date?

        init(session: WorkoutSession, defaults: UserDefaults) {
            if let raw = session.sessionFeeling, let feeling = SessionFeeling(rawValue: raw) {
                feelingVetoesIncrease = feeling.vetoesProgression
            } else {
                feelingVetoesIncrease = false
            }
            let storedAppliedAt = defaults.double(forKey: AbsenceDeload.lastAppliedKey)
            let lastAppliedAt: Date? = storedAppliedAt > 0 ? Date(timeIntervalSince1970: storedAppliedAt) : nil
            let inWindow = ComebackAdvisor.isWithinReturnWindow(
                lastAppliedAt: lastAppliedAt,
                at: session.endTime,
                windowDays: AbsenceDeload.reapplyCooldownDays
            )
            returnWindowStart = inWindow ? lastAppliedAt : nil
        }
    }

    /// Die Auswertung einer Plan-Uebung nach allen Filtern und Vetos - der EINE Kern von `apply` und
    /// `evaluateOnly` (die beiden mussten vorher von Hand gleich gehalten werden; so fehlte dem Replay
    /// z. B. der Warm-up-/Cool-down-Filter). `nil` = die Uebung wird nicht ausgewertet.
    private static func evaluatedAction(
        for exercise: Exercise,
        in session: WorkoutSession,
        gate: SessionGate
    ) -> (action: ProgressionAction, logs: [ExerciseLog])? {
        // Opt-In Toggle pro Uebung — DEL-052 Akzeptanzkriterium 1.
        guard exercise.smartProgressionEnabled else { return nil }
        // Cardio + TimeBased: kein Gewichts-Tracking. Skip.
        guard !exercise.isCardio, !exercise.isTimeBased else { return nil }
        // DEL-087: Warmup + Cooldown haben semantisch keinen Progressions-
        // Reiz — sie sind Vorbereitung bzw. Recovery, nicht Hypertrophie.
        guard !exercise.role.skipsProgression else { return nil }

        // Saetze dieser Uebung aus der Session-Liste filtern. Snapshot-
        // first (DEL-051) damit auch nullify'd-Logs gefasst werden.
        let exerciseLogs = session.logs.filter { log in
            // Ein Satz gehoert der Zeile, auf die er zeigt: gleichnamige Zeilen am selben Tag (Hauptsatz +
            // Back-off) sind gewollt (`ExerciseLog.exerciseOrderIndexSnapshot`) - der Namensvergleich darf ihre
            // Saetze nicht vermischen, sonst wertet jede Zeile auch die der anderen aus.
            if let owner = log.exercise { return owner.persistentModelID == exercise.persistentModelID }
            // Fallback fuer den Fall, dass der Backref mid-session genullt wurde: Snapshot-Name, mit der
            // Position beim Loggen (wie `ExerciseLogGrouping`), wenn sie bekannt ist.
            guard log.resolvedExerciseName == exercise.name else { return false }
            return log.exerciseOrderIndexSnapshot.map { $0 == exercise.orderIndex } ?? true
        }
        guard !exerciseLogs.isEmpty else { return nil }
        // Issue #318 (Koerpergewicht-Guard): ohne Zusatzgewicht in irgendeinem Satz gibt es kein Gewicht
        // zu steigern - sonst wuerde bei der Obergrenze `0 + Schritt` als Vorgabe fuer Liegestuetze stehen.
        guard exerciseLogs.contains(where: { $0.weight > 0 }) else { return nil }

        let inputSets = exerciseLogs.map { log in
            ProgressionInputSet(setIndex: log.setIndex, reps: log.reps, rir: log.rir)
        }

        var action = ProgressionEvaluator.evaluate(
            loggedSets: inputSets,
            targetRepsRange: exercise.repsMin...max(exercise.repsMin, exercise.repsMax),
            targetSetCount: exercise.sets,
            isCompound: exercise.isCompound,
            incrementStep: exercise.progressionStep,
            // User-Override vom Plan (kann nil sein) vor dem Ziel-RIR der Uebung.
            targetRIROverride: exercise.day?.plan?.progressionTargetRIROverride,
            exerciseTargetRIR: exercise.targetRir
        )

        // DEL-057 Erschoepfungs-Veto. Deload bleibt erlaubt (Sicherheits-
        // Netz), nur `.increaseWeight` wird zu `.hold` umgebogen.
        if gate.feelingVetoesIncrease, case .increaseWeight = action {
            action = .hold
        }

        // F08-Fund (Dok. 03 §5: "nicht dieselbe Uebung gleichzeitig
        // steigern und reduzieren"): waehrend `DeloadManager` ein
        // reduziertes Gewicht fuer diese Uebung eingefroren haelt
        // (`deloadOriginalWeight != nil`), darf Progression es nicht
        // ueberschreiben — sonst wird der Deload sofort unterlaufen UND
        // `endDeload()` wuerde den waehrenddessen erarbeiteten
        // Fortschritt beim Zurueckschreiben des alten Originals wieder
        // verwerfen. Deload selbst bleibt erlaubt (Sicherheitsnetz).
        if exercise.deloadOriginalWeight != nil, case .increaseWeight = action {
            action = .hold
        }

        if case .deload(let step) = action {
            let liftedWeight = lastLoggedWeight(in: exerciseLogs) ?? 0
            if ProgressionEvaluator.weightAfterDeload(from: liftedWeight, step: step) == nil {
                // Nichts Niedrigeres moeglich (Last <= Schrittweite): ein Abwaerts-Verdikt darf nie ein Gewicht
                // ERHOEHEN. Aus den Logs entschieden (nicht aus `suggestedWeight`), damit das Replay nach `apply`
                // dasselbe sagt.
                action = .hold
            } else if let windowStart = gate.returnWindowStart,
                      isReturnNoise(exercise, in: session, windowStart: windowStart,
                                    sessionSets: inputSets, liftedWeight: liftedWeight) {
                // Issue #318 (Doppelreduktion): die Comeback-Last ist schon der reduzierte neue Stand - ein knapp
                // verfehlter Satz einer tatsaechlich reduzierten Uebung ist Rueckkehr-Rauschen: Halten statt
                // zweitem Abzug. Aufwaerts-Verdikte bleiben moeglich, ebenso die Reduktion bei echter Ueberlastung.
                action = .hold
            }
        }

        return (action, exerciseLogs)
    }

    /// Issue #318 (Punkt 3): Rueckkehr-Rauschen oder echte Ueberlastung? Die Antwort steckt in der eigenen
    /// Historie der Uebung - es braucht keinen zusaetzlichen Zustand (die Entscheidungsregel steht in
    /// `ComebackAdvisor.holdsDeloadAsReturnNoise`):
    ///   * Last vor der Absenz = hoechstes Gewicht der Uebung in der letzten Session VOR der Reduktion.
    ///   * frueheres Versagen = in einer Session seit der Reduktion (vor dieser) wurde die Untergrenze schon
    ///     bis zum Versagen verfehlt.
    /// Nur die Logs der Uebung werden gelesen, und nur im seltenen Fall eines Abwaerts-Verdikts im Fenster.
    private static func isReturnNoise(
        _ exercise: Exercise,
        in session: WorkoutSession,
        windowStart: Date,
        sessionSets: [ProgressionInputSet],
        liftedWeight: Double
    ) -> Bool {
        var latestEnd: Date?
        var weightBeforeAbsence: Double?
        var missedMinimumEarlier = false
        for log in exercise.logs {
            guard let other = log.session, other.isCompleted, !other.isRestDay,
                  other.persistentModelID != session.persistentModelID else { continue }
            if other.endTime < windowStart {
                // Die Logs einer Session teilen sich ihr `endTime`: das hoechste Gewicht der LETZTEN Vor-Pausen-Session.
                if let end = latestEnd, other.endTime < end { continue }
                if other.endTime == latestEnd {
                    weightBeforeAbsence = max(weightBeforeAbsence ?? 0, log.weight)
                } else {
                    latestEnd = other.endTime
                    weightBeforeAbsence = log.weight
                }
            } else if other.endTime < session.endTime,
                      ProgressionEvaluator.missedMinimumAtFailure(
                          ProgressionInputSet(setIndex: log.setIndex, reps: log.reps, rir: log.rir),
                          lowerReps: exercise.repsMin
                      ) {
                missedMinimumEarlier = true
            }
        }
        return ComebackAdvisor.holdsDeloadAsReturnNoise(
            inReturnWindow: true,
            liftedWeight: liftedWeight,
            weightBeforeAbsence: weightBeforeAbsence,
            sessionSets: sessionSets,
            lowerReps: exercise.repsMin,
            missedMinimumInEarlierSession: missedMinimumEarlier
        )
    }

    /// Wenn `suggestedWeight` nicht gesetzt war, nehmen wir das hoechste
    /// Gewicht aus den geloggten Saetzen als Basis fuer die +/- step-
    /// Rechnung. So funktioniert die Progression auch beim allerersten
    /// Logging einer neuen Uebung.
    private static func lastLoggedWeight(in logs: [ExerciseLog]) -> Double? {
        logs.map(\.weight).max()
    }
}
#endif
