#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Bridges the value-type `PRDetector` (Core) to the persistent
/// `PersonalRecordEntry` table. Two flavors:
///
///   - **`recordPRs(for:in:)`** — incremental, called from
///     `SessionCompletion`. Detects PRs for a single just-
///     completed session against all earlier completed sessions and inserts
///     `PersonalRecordEntry` rows.
///
///   - **`rebuild(in:)`** — destructive, manual one-shot. Wipes all existing
///     `PersonalRecordEntry` rows and walks every completed session in
///     chronological order, re-running detection. Powers the "Aus History
///     neu berechnen" toolbar button in `PRHistoryView` and the implicit
///     first-time backfill (Trophy Room is empty + history isn't).
///
/// Both helpers DO NOT call `save()` — the caller's modelContext save policy
/// (autosave or explicit) decides when changes hit disk.
public enum PersonalRecordSync {

    /// Sentinel fuer die `exerciseTemplateID`-Vorfilterung in
    /// `fetchHistoricalLifts` (sowohl auf `ExerciseLog.exerciseTemplateIDSnapshot`
    /// als auch auf `Exercise.exerciseTemplateID`): ein Platzhalter, den kein
    /// echtes `exerciseTemplateID` je annimmt. Macht aus
    /// `optionalField == capturedValue` ein reines `??`-dann-Gleichheits-
    /// Predicate (`(field ?? sentinel) == id`) — bewusst KEIN direkter
    /// Optional-zu-Nicht-Optional-Vergleich und KEIN Force-Unwrap innerhalb
    /// eines `#Predicate` (beides in diesem Modul bislang ungetestet).
    private static let nilTemplateIDSentinel = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    // MARK: - Incremental (forward-save from finishWorkout)

    /// Detects PRs for `session` against all OTHER completed sessions in the
    /// store and inserts a `PersonalRecordEntry` per detected record. No-op if
    /// the session isn't yet marked completed (defensive — caller controls
    /// ordering, but a misuse here would silently produce nothing).
    ///
    /// History is fetched via `FetchDescriptor` so this works without a
    /// `@Query` host view (we're called from `finishWorkout`, not a body).
    ///
    /// Returns the detected PRs as value-types so callers can drive UI
    /// celebrations (notifications, live-activity headlines) without re-fetching.
    @discardableResult
    public static func recordPRs(
        for session: WorkoutSession,
        in context: ModelContext
    ) -> [PersonalRecord] {
        guard session.isCompleted else { return [] }

        let sessionLifts = liftAttempts(from: session.logs)
        let history = fetchHistoricalLifts(for: sessionLifts, excluding: session, in: context)

        let prs = PRDetector.detectPRs(sessionLifts: sessionLifts, history: history)
        for record in prs {
            let entry = PersonalRecordEntry(record: record, session: session)
            context.insert(entry)
        }
        return prs
    }

    // MARK: - Zeitformate (README 2.9: AMRAP/EMOM/Auf Zeit)

    /// Analog zu `recordPRs(for:in:)`, aber fuer den Session-weiten
    /// AMRAP/Auf-Zeit-Ergebnispfad statt Set-basierter `ExerciseLog`s.
    /// Kein-op fuer EMOM-Sessions (kein PR-Kind, siehe `PRDetector`) oder
    /// wenn `session.timeFormatSnapshot == nil` (normale Krafteinheit).
    @discardableResult
    public static func recordTimedFormatPR(
        for session: WorkoutSession,
        in context: ModelContext
    ) -> PersonalRecord? {
        guard session.isCompleted,
              let format = session.timeFormatSnapshot,
              let wodName = session.dayName
        else { return nil }

        let attempt = TimedWorkoutAttempt(
            wodName: wodName,
            format: format,
            date: session.startTime,
            roundsCompleted: session.roundsCompleted,
            partialReps: session.partialReps,
            finishTimeSeconds: session.finishTimeSeconds,
            completedTarget: session.completedTarget
        )
        let history = fetchHistoricalTimedAttempts(excluding: session, in: context)

        guard let record = PRDetector.detectTimedFormatPR(session: attempt, history: history) else {
            return nil
        }
        context.insert(PersonalRecordEntry(record: record, session: session))
        return record
    }

    /// Pullt alle ANDEREN abgeschlossenen Sessions mit einem Zeitformat-
    /// Ergebnis. Breiter Fetch + In-Memory-Filter (gleiches Muster wie
    /// `fetchHistoricalLifts`) statt eines `#Predicate` auf dem optionalen
    /// Enum-Feld — SwiftData-Predicates auf optionalen Codable-RawValue-
    /// Enums sind unzuverlaessig.
    ///
    /// Filterte vorher nur die ID der aktuellen Session raus,
    /// nicht das Datum — analog zum bereits gefixten `fetchHistoricalLifts`
    /// (siehe dort) zaehlte so auch eine SPAETERE Session als "Historie".
    private static func fetchHistoricalTimedAttempts(
        excluding session: WorkoutSession,
        in context: ModelContext
    ) -> [TimedWorkoutAttempt] {
        let thisID = session.persistentModelID
        let sessionStart = session.startTime
        let descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.isCompleted == true && $0.isRestDay == false },
            sortBy: [SortDescriptor(\.startTime, order: .forward)]
        )
        let sessions = (try? context.fetch(descriptor)) ?? []
        return sessions.compactMap { other -> TimedWorkoutAttempt? in
            guard other.persistentModelID != thisID,
                  other.startTime < sessionStart,
                  let format = other.timeFormatSnapshot,
                  let wodName = other.dayName
            else { return nil }
            return TimedWorkoutAttempt(
                wodName: wodName,
                format: format,
                date: other.startTime,
                roundsCompleted: other.roundsCompleted,
                partialReps: other.partialReps,
                finishTimeSeconds: other.finishTimeSeconds,
                completedTarget: other.completedTarget
            )
        }
    }

    // MARK: - Full rebuild (Trophy-Room manual button + first-run backfill)

    /// Wipes every `PersonalRecordEntry` in the store and re-detects PRs for
    /// every completed session in chronological order. Each session sees only
    /// the sessions BEFORE it as history, matching the live save-hook semantics.
    ///
    /// `keepingRecordsWithoutSession`: rows without a session (imported records) cannot be detected again. The
    /// rebuilds that run on their own after an edit keep them; only the button in the record collection wipes all.
    ///
    /// Returns the number of PR rows produced (useful for a confirmation toast).
    @discardableResult
    public static func rebuild(in context: ModelContext, keepingRecordsWithoutSession: Bool = false) -> Int {
        // 1) Pull every REAL completed session (no rest-day-markers), oldest-
        //    first — BEFORE staging any deletion. A `(try? ...) ?? []` here
        //    would turn "fetch failed" into "no history", and the caller's
        //    very next save would then commit an empty Trophy Room with
        //    nothing rebuilt to replace it. Bail out first, wipe nothing.
        var sessionDescriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.isCompleted == true && $0.isRestDay == false },
            sortBy: [SortDescriptor(\.startTime, order: .forward)]
        )
        sessionDescriptor.relationshipKeyPathsForPrefetching = [\.logs]
        guard let sessions = try? context.fetch(sessionDescriptor) else { return 0 }

        // 2) Only now wipe existing PR rows — the sessions needed to rebuild
        //    them are already in hand.
        guard let existing = try? context.fetch(FetchDescriptor<PersonalRecordEntry>()) else { return 0 }
        for row in existing where !(keepingRecordsWithoutSession && row.session == nil) { context.delete(row) }

        // 3) Walk chronologically, accumulating history-as-we-go.
        var history = PRDetector.History()
        // Zeitformat-Sessions (AMRAP/EMOM/Auf Zeit) schreiben
        // nie `ExerciseLog`s, `sessionLifts` ist fuer sie also immer leer -
        // ohne diesen zweiten Akkumulator erkannte ein Rebuild ihre PRs nie
        // erneut, waehrend Schritt 1) oben alle bestehenden Zeilen (auch die
        // bereits korrekt erkannten WOD-Bestleistungen) zuerst geloescht hat.
        // "Aus History neu berechnen" hat also jede WOD-PR unwiderruflich
        // vernichtet. Paralleler Erkennungspfad, analog zu
        // `recordTimedFormatPR`/`fetchHistoricalTimedAttempts` oben.
        var historyTimedAttempts: [TimedWorkoutAttempt] = []
        var inserted = 0

        for session in sessions {
            let sessionLifts = liftAttempts(from: session.logs)
            let prs = PRDetector.detectPRs(sessionLifts: sessionLifts, history: history.matching(sessionLifts))
            for record in prs {
                let entry = PersonalRecordEntry(record: record, session: session)
                context.insert(entry)
                inserted += 1
            }
            // Append AFTER detection — the current session shouldn't be its
            // own history (matches the strict-greater-than contract).
            history.add(sessionLifts)

            if let format = session.timeFormatSnapshot, let wodName = session.dayName {
                let attempt = TimedWorkoutAttempt(
                    wodName: wodName,
                    format: format,
                    date: session.startTime,
                    roundsCompleted: session.roundsCompleted,
                    partialReps: session.partialReps,
                    finishTimeSeconds: session.finishTimeSeconds,
                    completedTarget: session.completedTarget
                )
                if let record = PRDetector.detectTimedFormatPR(session: attempt, history: historyTimedAttempts) {
                    context.insert(PersonalRecordEntry(record: record, session: session))
                    inserted += 1
                }
                historyTimedAttempts.append(attempt)
            }
        }
        return inserted
    }

    // MARK: - Internals

    /// Maps `ExerciseLog` to `LiftAttempt`, snapshot-first. Logs
    /// ohne Snapshot UND ohne Live-Exercise (sehr alte Orphans) werden
    /// uebersprungen, sonst nutzen wir entweder den persistierten Snapshot
    /// oder fallbacken auf die noch-lebende Exercise-Referenz.
    /// Warmup-/Cooldown-Saetze duerfen nie einen PR setzen oder
    /// verdecken (dieselbe Rollen-Pruefung wie `MuscleSetExtractor`, #79).
    private static func liftAttempts(from logs: [ExerciseLog]) -> [LiftAttempt] {
        logs.compactMap { log -> LiftAttempt? in
            guard let name = log.resolvedExerciseName, log.resolvedIsWorkingSet else { return nil }
            return LiftAttempt(
                exerciseName: name,
                // Stabile ID durchreichen,
                // damit PRDetector ueber Umbenennen hinweg korrekt gruppiert.
                exerciseTemplateID: log.resolvedExerciseTemplateID,
                weightKg: log.weight,
                reps: log.reps,
                date: log.date,
                isCardio: log.resolvedIsCardio,
                isTimeBased: log.resolvedIsTimeBased,
                // Cardio-Felder mit-mappen, sodass der PRDetector
                // distance/pace-PRs detecten kann.
                distanceKm: log.distanceKm,
                durationSeconds: log.durationSeconds,
                // Equipment fuer die PR-Gruppierung pro Modalitaet.
                cardioEquipment: log.resolvedCardioEquipment,
                sessionStart: log.session?.startTime
            )
        }
    }

    /// Pulls every log from completed sessions BEFORE `session`.
    /// Wichtig: vorher hatte ein `.cascade`-Delete der Plan-Uebung den
    /// `log.exercise`-Pointer mit-genommen → Historie verschwand aus PR-
    /// Detection. Jetzt nutzen wir die Snapshot-Felder, sodass auch
    /// orphan-Logs (Plan-Uebung geloescht) als historische Lifts in die
    /// PR-Berechnung eingehen.
    ///
    /// Filterte vorher nur die ID der aktuellen Session raus,
    /// nicht das Datum — jede andere abgeschlossene Session zaehlte als
    /// "Historie", auch eine mit SPAETEREM `startTime` (z.B. nachtraeglich
    /// rueckdatierter Workout-Log). `rebuild(in:)` lief chronologisch und sah
    /// pro Session nur Lifts STRIKT DAVOR — bei rueckdatierten Sessions
    /// konnten die beiden Pfade dadurch unterschiedliche PRs erkennen. Der
    /// `startTime`-Vergleich macht `recordPRs` und `rebuild` deckungsgleich.
    ///
    /// Perf (Audit): fetchte vorher JEDEN `ExerciseLog` im Store — bei
    /// mehrjaehriger Nutzung zehntausende Zeilen bei JEDEM `finishWorkout()`,
    /// obwohl `PRDetector.detectPRs` History-Eintraege ohnehin sofort wieder
    /// per `GroupKey` (Identitaet) wegfiltert: ein Log, dessen Identitaet in
    /// keinem `sessionLifts`-Eintrag vorkommt, wird dort NIE gelesen (siehe
    /// `history.filter { GroupKey($0) == key }` in PRDetector.swift). Diese
    /// Vorfilterung liefert deshalb nachweislich dieselben PRs, nur ohne den
    /// Rest der Historie erst zu laden.
    ///
    /// Bewusst KEIN `#Predicate` mit Set-`contains`/Force-Unwrap (in diesem
    /// Modul bislang nirgends verwendet, SwiftData-Predicates auf optionalen
    /// Feldern sind laut bestehenden Kommentaren hier unzuverlaessig) —
    /// stattdessen pro relevanter Identitaet ein einzelner, einfacher
    /// Gleichheits-Fetch (`== name` / `== id`), exakt das bereits an anderer
    /// Stelle (`ExternalWorkoutImportService`, `ExerciseEditorView`)
    /// verwendete Predicate-Muster.
    ///
    /// **Alt-Logs ohne Snapshot** (`exerciseNameSnapshot == nil`, vor DEL-051
    /// angelegt oder ein Backfill-Fall ohne Treffer) brauchen eine zweite
    /// Strategie, weil ihre Identitaet nicht in einem gespeicherten Feld
    /// steht, sondern erst ueber die LEBENDE `exercise`-Relationship aufgeloest
    /// wird (`resolvedExerciseName`/`resolvedExerciseTemplateID` fallen in
    /// genau diesem Fall darauf zurueck). Zwei Unterfaelle:
    ///   - `exercise == nil` UND `exerciseNameSnapshot == nil` (vollstaendig
    ///     verwaist, kein Snapshot, keine lebende Referenz mehr): liefert
    ///     `resolvedExerciseName == nil` und wird vom `compactMap`-Filter
    ///     unten ohnehin verworfen — so ein Log kann NIE zu einem Treffer
    ///     werden, ein Fetch dafuer waere reine Verschwendung. Bewusst NICHT
    ///     gefetcht.
    ///   - `exercise != nil` (noch lebend verlinkt): die Identitaet IST die
    ///     der lebenden `Exercise` (`.name`/`.exerciseTemplateID`) — genau
    ///     diese Objekte lassen sich ueber dieselben Gleichheits-Predicates
    ///     wie oben finden, nur auf der (viel kleineren, nicht mit der
    ///     Trainingshistorie wachsenden) `Exercise`-Tabelle statt auf
    ///     `ExerciseLog`. `exerciseTemplateID` wird laut Exercise.swift
    ///     "von mehreren Instanzen geteilt" (dieselbe Uebung kann als
    ///     mehrere separate `Exercise`-Zeilen in verschiedenen Plaenen
    ///     existieren) — deshalb reicht die `Exercise`-Zeile dieser Session
    ///     allein nicht; Treffer per Name UND per ID werden gebraucht, genau
    ///     wie bei den Snapshot-Predicates oben. Pro Treffer liefert
    ///     `.logs` (lebende Relationship, bereits auf GENAU diese Uebung
    ///     beschraenkt) dann in-memory nur dessen Alt-Logs
    ///     (`exerciseNameSnapshot == nil`) — keine weitere SwiftData-
    ///     Abfrage noetig.
    /// Damit bleibt kein ungefilterter Fetch der gesamten `exerciseNameSnapshot
    /// == nil`-Gruppe uebrig: jeder potenziell relevante Alt-Log ist entweder
    /// ueber eine passende `Exercise`-Zeile erreichbar, oder er ist beweisbar
    /// irrelevant (keine aufloesbare Identitaet).
    ///
    /// Ergebnis wird am Ende nach Datum sortiert, um die vorherige
    /// Reihenfolge exakt zu erhalten.
    ///
    /// Dieselbe `resolvedIsWorkingSet`-Pruefung wie in
    /// `liftAttempts(from:)` - sonst zaehlt ein schwerer Warmup-/Cooldown-Satz
    /// als Historie und verdeckt einen spaeteren echten Arbeitssatz-PR.
    private static func fetchHistoricalLifts(
        for sessionLifts: [LiftAttempt],
        excluding session: WorkoutSession,
        in context: ModelContext
    ) -> [LiftAttempt] {
        guard !sessionLifts.isEmpty else { return [] }
        let sessionStart = session.startTime

        let relevantNames = Set(sessionLifts.map(\.exerciseName))
        let relevantTemplateIDs = Set(sessionLifts.compactMap(\.exerciseTemplateID))

        var seenIDs = Set<PersistentIdentifier>()
        var logs: [ExerciseLog] = []
        func appendUnique(_ fetched: [ExerciseLog]) {
            for log in fetched where seenIDs.insert(log.persistentModelID).inserted {
                logs.append(log)
            }
        }

        for name in relevantNames {
            let descriptor = FetchDescriptor<ExerciseLog>(
                predicate: #Predicate<ExerciseLog> { ($0.exerciseNameSnapshot ?? "") == name }
            )
            appendUnique((try? context.fetch(descriptor)) ?? [])
        }
        for id in relevantTemplateIDs {
            let sentinel = Self.nilTemplateIDSentinel
            let descriptor = FetchDescriptor<ExerciseLog>(
                predicate: #Predicate<ExerciseLog> { ($0.exerciseTemplateIDSnapshot ?? sentinel) == id }
            )
            appendUnique((try? context.fetch(descriptor)) ?? [])
        }

        // Alt-Logs ohne Snapshot, aber noch lebend an eine relevante
        // `Exercise` verlinkt (siehe Doku oben) — gefunden ueber dieselbe
        // Identitaet, diesmal auf `Exercise` statt `ExerciseLog`.
        var seenExerciseIDs = Set<PersistentIdentifier>()
        var relevantExercises: [Exercise] = []
        func appendUniqueExercise(_ fetched: [Exercise]) {
            for exercise in fetched where seenExerciseIDs.insert(exercise.persistentModelID).inserted {
                relevantExercises.append(exercise)
            }
        }
        for name in relevantNames {
            let descriptor = FetchDescriptor<Exercise>(
                predicate: #Predicate<Exercise> { $0.name == name }
            )
            appendUniqueExercise((try? context.fetch(descriptor)) ?? [])
        }
        for id in relevantTemplateIDs {
            let sentinel = Self.nilTemplateIDSentinel
            let descriptor = FetchDescriptor<Exercise>(
                predicate: #Predicate<Exercise> { ($0.exerciseTemplateID ?? sentinel) == id }
            )
            appendUniqueExercise((try? context.fetch(descriptor)) ?? [])
        }
        for exercise in relevantExercises {
            appendUnique(exercise.logs.filter { $0.exerciseNameSnapshot == nil })
        }

        return logs
            .sorted { $0.date < $1.date }
            .compactMap { log -> LiftAttempt? in
                // Reverted (code review): `log.session` is nullify-on-delete, so
                // discarding an in-progress workout (`ActiveWorkoutView.
                // discardWorkout`) orphans its logs (`session == nil`) instead
                // of deleting them. Treating an orphaned log as implicitly
                // PR-eligible sounded like a fix for a good set becoming
                // invisible, but it cuts the other way for a typo'd/bad set:
                // "Verwerfen" is the user's only undo for an in-progress
                // workout, there's no UI anywhere that lists or edits an
                // orphaned log (it has no session to show up under in
                // History), so a mis-logged weight discarded this way would
                // silently and permanently suppress a legitimate future PR
                // with no way for the user to ever find or remove it — worse
                // than the original gap. Requiring a live, completed session
                // stays the safer default; the right fix (keep good sets,
                // drop discarded ones) needs its own explicit User-Entscheidung
                // (e.g. deleting the orphan, or discard removing its logs too),
                // not a silent PR-eligibility change.
                guard let logSession = log.session,
                      logSession.isCompleted,
                      log.resolvedIsWorkingSet,
                      let name = log.resolvedExerciseName,
                      logSession.startTime < sessionStart
                else { return nil }
                return LiftAttempt(
                    exerciseName: name,
                    exerciseTemplateID: log.resolvedExerciseTemplateID,
                    weightKg: log.weight,
                    reps: log.reps,
                    date: log.date,
                    isCardio: log.resolvedIsCardio,
                    isTimeBased: log.resolvedIsTimeBased,
                    distanceKm: log.distanceKm,
                    durationSeconds: log.durationSeconds,
                    // Equipment fuer die PR-Gruppierung pro Modalitaet.
                    cardioEquipment: log.resolvedCardioEquipment,
                    sessionStart: logSession.startTime
                )
            }
    }
}
#endif
