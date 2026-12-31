#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Absenz-getriggerter Deload — die Rueckfrage beim Trainingsstart.
///
/// **Warum das NICHT `DeloadManager.startDeload` benutzt.** Der Overreaching-
/// Deload sichert Originale in `Exercise.deloadOriginalWeight` und stellt sie
/// nach einer Woche zurueck. Fuer eine Rueckkehr nach Wochen Pause ist das
/// falsch:
///
///   * Das Original ist zwei Monate alt und nachweislich nicht hebbar. Es nach
///     sieben Tagen bedingungslos wieder zu verordnen (`endDeload` schreibt
///     ohne Pruefung, `DeloadManager.swift:77`) wuerde den einzigen frischen
///     Kraftmesswert wegwerfen — und dabei auch jede manuelle Korrektur, die
///     der Nutzer in der Zwischenzeit vorgenommen hat.
///   * `startDeload` ueberspringt Uebungen, deren Snapshot schon belegt ist.
///     Laeuft bereits ein Deload, waere das Ergebnis `adjusted == 0`: die App
///     wuerde eine bestaetigte Rueckfrage stumm ignorieren.
///
/// Deshalb ist die Reduktion hier der NEUE STAND, ohne Snapshot und ohne
/// Timer. Nach oben tragen die Gewichte die normale Progression
/// (`ProgressionApplicator` nach jedem Workout) — genau die Rampe ueber
/// absolvierte Sessions, die `ComebackAdvisor` beschreibt. Damit entfaellt der
/// Streit um den einen Snapshot-Slot vollstaendig.
///
/// Der Preis: es gibt keinen "laeuft"-Zustand, also auch keinen strukturellen
/// Schutz gegen doppeltes Anwenden. Den uebernehmen ein Zeitstempel
/// (`lastAppliedKey`) und die Zahlen-Vorschau in der Rueckfrage.
public enum AbsenceDeload {

    /// Letzte angewendete Absenz-Reduktion (Unix-Zeit). Datenzustand, kein
    /// Preference: gehoert NICHT in die `SettingsPortability`-Whitelist, aber
    /// in die `resetApp`-Loeschliste.
    public static let lastAppliedKey = "deload.absence.lastAppliedAt"

    /// Luecke, bei der der Nutzer zuletzt abgelehnt hat. Verhindert
    /// Nachbohren; erneut gefragt wird erst bei deutlich laengerer Pause.
    public static let suppressedUntilGapKey = "deload.absence.suppressedUntilGapDays"

    /// Wann zuletzt abgelehnt wurde (Unix-Zeit): die Ablehnung gilt nur fuer diese Pause (Review GE2-02). Datenzustand
    /// wie oben, in der `resetApp`-Loeschliste.
    public static let suppressedAtKey = "deload.absence.suppressedAt"

    /// Im Onboarding angegebene Pausenlaenge (`PauseLength.rawValue`) - Grundlage der ersten Rueckfrage, solange es
    /// keine Historie gibt (#318 Punkt 5, `assessDeclaredPause`). Datenzustand wie die beiden Schluessel oben: nicht in
    /// der `SettingsPortability`-Whitelist, aber in der `resetApp`-Loeschliste.
    public static let declaredPauseKey = "deload.absence.declaredPause"

    /// Mindestabstand zwischen zwei Anwendungen. Ohne das koennte der Nutzer
    /// am selben Tag zwei Sessions starten und 0,85 x 0,85 = 0,72 kassieren.
    public static let reapplyCooldownDays = 14

    // MARK: - Bewertung

    /// `Identifiable` fuer `sheet(item:)` — die Luecke identifiziert die
    /// Bewertung eindeutig genug, es gibt nie zwei gleichzeitig.
    public struct Assessment: Sendable, Equatable, Identifiable {
        public var id: Int { gapDays }
        /// Tage seit dem letzten Training MIT Kraftanteil.
        public let gapDays: Int
        /// Empfohlener Faktor fuer Verbund-Uebungen (0,85 = minus 15 %).
        public let recommendedFactor: Double
        /// Ab einem halben Jahr Pause empfiehlt der Advisor einen Wiedertest
        /// statt einer geschaetzten Reduktion.
        public let needsRetest: Bool
        /// #318 Punkt 5: `gapDays` ist keine gemessene Luecke, sondern die Untergrenze der Onboarding-Antwort - die
        /// Rueckfrage formuliert es so ("mindestens N Tage") statt "vor N Tagen".
        public let isDeclaredPause: Bool
    }

    /// Soll beim Trainingsstart gefragt werden — und mit welcher Empfehlung?
    ///
    /// `nil` = nicht fragen. Gruende dafuer, alle absichtlich:
    ///   * Luecke unter der Schwelle (14 Tage, bzw. persoenlich hoeher).
    ///   * Weniger als drei Kraft-Sessions vor der Pause: ohne etablierte Last
    ///     gibt es nichts, wovon man reduzieren koennte.
    ///   * Es laeuft schon ein Deload (Overreaching-Pfad) — dann waere eine
    ///     zweite Reduktion eine Verdopplung.
    ///   * In den letzten 14 Tagen wurde schon eine Absenz-Reduktion
    ///     angewendet.
    ///   * Der Nutzer hat bei dieser oder einer laengeren Luecke abgelehnt.
    /// `@MainActor`, weil diese Funktion `DeloadManager.isActive(in:)` aufruft
    /// und `DeloadManager` main-actor-isoliert ist — von aussen waere der
    /// Aufruf implizit asynchron und damit hier ein Fehler.
    ///
    /// Bewusst nur diese Funktion und nicht der ganze Typ: eine Annotation am
    /// Enum wuerde auch das verschachtelte `Assessment` isolieren, das als
    /// `Sendable` in SwiftUI-`@State` liegt und ueber eine Sheet-Grenze
    /// gereicht wird. `preview`, `apply` und `remember` brauchen die Isolation
    /// nicht: sie rufen nichts Isoliertes auf.
    @MainActor
    public static func assess(
        in context: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> Assessment? {
        // Ein laufender Overreaching-Deload hat Vorrang: die Gewichte sind
        // schon reduziert.
        guard !DeloadManager.isActive(in: context) else { return nil }

        let storedApplied = defaults.double(forKey: lastAppliedKey)
        let applied = storedApplied > 0 ? Date(timeIntervalSince1970: storedApplied) : nil
        if let applied {
            let days = calendar.dateComponents([.day], from: applied, to: now).day ?? 0
            // Negative Werte (Uhr verstellt) gelten als "gerade erst" — lieber
            // eine Frage zu wenig als eine doppelte Reduktion.
            if days < reapplyCooldownDays { return nil }
        }

        let sessions = allRealSessions(in: context)
        let strengthSessions = sessions
            .filter(\.containsStrengthWork)
            .sorted { $0.endTime < $1.endTime }
        guard let last = strengthSessions.last else { return nil }

        let gapDays = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: last.endTime),
            to: calendar.startOfDay(for: now)
        ).day ?? 0

        // Persoenliche Norm: Median-Abstand der letzten Kraft-Sessions.
        let median = medianGapDays(of: strengthSessions, calendar: calendar)

        // GESAMTE Historie, nicht ein Fenster vor der Pause. Die
        // erste Fassung zaehlte die 28 Tage vor der letzten Kraft-Session und
        // hat damit jeden ausgeschlossen, der vor der Pause einen ruhigen
        // Monat hatte — also gerade den Rueckkehrer. Aufgefallen an echten
        // Daten: eine Kraft-Session, danach nur Laeufe, 20 Tage Luecke, keine
        // Frage.
        let priorStrengthSessions = strengthSessions.count

        // Review GE2-03: in dieser Pause schon gesenkt - kein zweites Mal auf die gesenkten Gewichte. Der Wiedertest-
        // Hinweis aendert keine Gewichte und bleibt moeglich.
        if ComebackAdvisor.isSamePause(decidedAt: applied, lastStrengthEnd: last.endTime),
           !ComebackAdvisor.prescription(forGapDays: gapDays).needsRetest {
            return nil
        }

        // Review GE2-02: eine Ablehnung endet mit der naechsten Kraft-Einheit.
        let storedDeclined = defaults.double(forKey: suppressedAtKey)
        let declinedAt = storedDeclined > 0 ? Date(timeIntervalSince1970: storedDeclined) : nil
        let declinedInThisPause = ComebackAdvisor.isSamePause(decidedAt: declinedAt, lastStrengthEnd: last.endTime)
        let suppressedRaw = declinedInThisPause ? defaults.integer(forKey: suppressedUntilGapKey) : 0
        let suppressed = suppressedRaw > 0 ? suppressedRaw : nil

        guard ComebackAdvisor.shouldSuggest(
            gapDays: gapDays,
            medianGap: median,
            priorStrengthSessionCount: priorStrengthSessions,
            suppressedUntilGapDays: suppressed
        ) else { return nil }

        return makeAssessment(gapDays: gapDays, isDeclaredPause: false, in: context)
    }

    /// #318 Punkt 5: die erste Rueckfrage nach einer langen Pause, wenn es noch KEINE Historie gibt - dann misst
    /// `assess` nichts (es verlangt eine Kraft-Session und drei fuer die Last). Grundlage ist die Onboarding-Antwort
    /// bei ihrer Untergrenze (`PauseLength.lowerBoundGapDays`), durch dieselbe Stufentabelle wie jede echte Pause -
    /// "3-12 Monate" ergibt die Stufe ab 90 Tagen, nie mehr. Die Rueckfrage wirkt auf Gewichte, die der Plan vor der
    /// ersten Einheit schon traegt (der Generator schreibt keine); bei "ueber 1 Jahr" ist der Wiedertest-Hinweis
    /// selbst der Zweck und braucht keine.
    ///
    /// Nur solange es keine einzige Kraft-Session gibt - mit der ersten uebernimmt die gemessene Luecke - und nur
    /// einmal: wurde reduziert (`lastAppliedKey`) oder abgelehnt (`suppressedUntilGapKey`), ist die Antwort abgegolten.
    /// Sonst koennte ein abgebrochener erster Start eine zweite Reduktion ausloesen. Bewusst eine eigene Funktion und
    /// kein Zweig von `assess`: der Rueckblick (`FourWeekReviewAssembler`) soll nur GEMESSENE Pausen als Comeback melden.
    /// Aufrufer am Trainingsstart: `assess(in:) ?? assessDeclaredPause(in:)`.
    @MainActor
    public static func assessDeclaredPause(
        in context: ModelContext,
        defaults: UserDefaults = .standard
    ) -> Assessment? {
        guard let raw = defaults.string(forKey: declaredPauseKey), let pause = PauseLength(rawValue: raw) else { return nil }
        guard !DeloadManager.isActive(in: context) else { return nil }
        guard defaults.double(forKey: lastAppliedKey) <= 0 else { return nil }
        guard !allRealSessions(in: context).contains(where: \.containsStrengthWork) else { return nil }

        let gapDays = pause.lowerBoundGapDays
        let declined = defaults.integer(forKey: suppressedUntilGapKey)
        if declined > 0, ComebackAdvisor.isSuppressed(gapDays: gapDays, declinedAtGapDays: declined) { return nil }

        return makeAssessment(gapDays: gapDays, isDeclaredPause: true, in: context)
    }

    /// Haelt die Onboarding-Antwort fest (`nil` = keine lange Pause angegeben: eine fruehere Antwort verfaellt).
    public static func declarePause(_ pause: PauseLength?, defaults: UserDefaults = .standard) {
        if let pause {
            defaults.set(pause.rawValue, forKey: declaredPauseKey)
        } else {
            defaults.removeObject(forKey: declaredPauseKey)
        }
    }

    /// Der gemeinsame Abschluss beider Pfade: Stufe aus der Tabelle, und nicht fragen, wenn die Antwort nichts
    /// bewirken kann.
    private static func makeAssessment(
        gapDays: Int,
        isDeclaredPause: Bool,
        in context: ModelContext
    ) -> Assessment? {
        let prescription = ComebackAdvisor.prescription(forGapDays: gapDays)

        // Nicht fragen, wenn die Antwort nichts bewirken kann. Geprueft
        // wird mit der GROESSTEN waehlbaren Stufe: bliebe selbst dort alles
        // beim Alten (keine Arbeitsgewichte im Plan, oder alles schon am
        // relativen Boden), waere die Rueckfrage eine leere Zeremonie.
        // Bei `needsRetest` gibt es ohnehin keinen Faktor — dort ist der
        // Hinweis selbst der Zweck.
        if !prescription.needsRetest {
            let largest = ComebackAdvisor.selectableReductions.max() ?? 0.3
            guard !preview(in: context, factor: 1.0 - largest).isEmpty else { return nil }
        }

        return Assessment(
            gapDays: gapDays,
            recommendedFactor: prescription.compoundFactor,
            needsRetest: prescription.needsRetest,
            isDeclaredPause: isDeclaredPause
        )
    }

    // MARK: - Anwenden

    /// Vorschau: welche Uebungen aendern sich, und wie?
    ///
    /// Die Rueckfrage zeigt echte Zahlen statt einer Prozentangabe. Das ist der
    /// Ersatz fuer den fehlenden "laeuft"-Zustand: der Nutzer sieht, ob die
    /// Reduktion ueberhaupt greift, und erkennt eine versehentliche
    /// Doppelanwendung an den Zahlen.
    public struct Change: Sendable, Equatable {
        public let exerciseName: String
        public let from: Double
        public let to: Double
    }

    public static func preview(in context: ModelContext, factor: Double) -> [Change] {
        adjustableExercises(in: context).compactMap { exercise in
            guard let current = exercise.reductionBase else { return nil }
            let reduced = ComebackAdvisor.reducedWeight(
                current: current,
                // Isolations-Uebungen werden milder reduziert. Die
                // Vorschau zeigt das mit echten Zahlen, damit der Nutzer nicht
                // raetselt, warum nicht ueberall dasselbe abgezogen wird.
                factor: ComebackAdvisor.factor(
                    forCompoundFactor: factor,
                    isCompound: exercise.isCompound
                ),
                increment: increment(for: exercise)
            )
            guard reduced < current else { return nil }
            return Change(exerciseName: exercise.name, from: current, to: reduced)
        }
    }

    /// Wendet die Reduktion an. Liefert die Anzahl geaenderter Uebungen.
    ///
    /// Schreibt bewusst NICHT `deloadOriginalWeight` und setzt keinen Timer —
    /// siehe Typ-Doku. Der Zeitstempel verhindert die Doppelanwendung.
    @discardableResult
    public static func apply(
        in context: ModelContext,
        factor: Double,
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) throws -> Int {
        guard factor < 1.0 else { return 0 }
        var changed: [(exercise: Exercise, original: Double?)] = []
        for exercise in adjustableExercises(in: context) {
            guard let current = exercise.reductionBase else { continue }
            let reduced = ComebackAdvisor.reducedWeight(
                current: current,
                // Derselbe Faktor-Ableiter wie in `preview` — die
                // Vorschau muss zeigen, was hier auch passiert.
                factor: ComebackAdvisor.factor(
                    forCompoundFactor: factor,
                    isCompound: exercise.isCompound
                ),
                increment: increment(for: exercise)
            )
            guard reduced < current else { continue }
            changed.append((exercise, exercise.suggestedWeight))
            exercise.suggestedWeight = reduced
        }
        guard !changed.isEmpty else { return 0 }
        do {
            try context.save()
        } catch {
            // `resolveComeback` schluckt diesen throw bewusst
            // (Trainingsstart darf nicht blockieren) - in der Annahme, der
            // User sehe dann "seine unveraenderten Gewichte". Ohne Rollback
            // stimmt das nicht: die obigen Mutationen blieben live im
            // ModelContext und koennten durch einen spaeteren, unabhaengigen
            // Autosave doch noch persistiert werden, dann sogar OHNE den
            // schuetzenden `lastAppliedKey`-Zeitstempel (Doppelreduktion beim
            // naechsten Workout-Start).
            for change in changed {
                change.exercise.suggestedWeight = change.original
            }
            throw error
        }
        defaults.set(now.timeIntervalSince1970, forKey: lastAppliedKey)
        // Eine angenommene Reduktion loescht eine fruehere Ablehnung —
        // sonst blockiert sie den naechsten Fall mit.
        defaults.removeObject(forKey: suppressedUntilGapKey)
        defaults.removeObject(forKey: suppressedAtKey)
        return changed.count
    }

    /// Merkt die Ablehnung. Erneut gefragt wird erst bei deutlich laengerer
    /// Pause (`ComebackAdvisor.shouldSuggest` vergleicht dagegen).
    public static func remember(
        declinedAtGapDays gapDays: Int,
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        defaults.set(gapDays, forKey: suppressedUntilGapKey)
        defaults.set(now.timeIntervalSince1970, forKey: suppressedAtKey)
    }

    // MARK: - Intern

    /// Dieselben Filter wie `DeloadManager.startDeload`: nur Arbeitssaetze des
    /// aktiven Plans, kein Cardio, kein TimeBased.
    private static func adjustableExercises(in context: ModelContext) -> [Exercise] {
        let plans = (try? context.fetch(
            FetchDescriptor<TrainingPlan>(predicate: #Predicate { $0.isActive == true })
        )) ?? []
        return plans.flatMap(\.days).flatMap(\.activeExercises).filter {
            !$0.isCardio && !$0.isTimeBased && $0.role == .workingSet
        }
    }

    /// Scheiben-Schrittweite der Uebung. `progressionStep` ist das, was der
    /// Nutzer beim Steigern zulegt — dieselbe Rasterung beim Reduzieren ist
    /// konsistent und plattengerecht. Fallback 2,5 kg.
    private static func increment(for exercise: Exercise) -> Double {
        exercise.progressionStep > 0 ? exercise.progressionStep : 2.5
    }

    private static func allRealSessions(in context: ModelContext) -> [WorkoutSession] {
        let all = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        return all.filter { $0.isCompleted && !$0.isRestDay }
    }

    /// Median-Abstand zwischen aufeinanderfolgenden Kraft-Sessions, ueber die
    /// letzten acht. `nil` bei weniger als zwei Sessions.
    private static func medianGapDays(
        of sorted: [WorkoutSession],
        calendar: Calendar
    ) -> Double? {
        let recent = Array(sorted.suffix(9))
        guard recent.count >= 2 else { return nil }
        var gaps: [Double] = []
        for (a, b) in zip(recent, recent.dropFirst()) {
            let days = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: a.endTime),
                to: calendar.startOfDay(for: b.endTime)
            ).day ?? 0
            if days > 0 { gaps.append(Double(days)) }
        }
        guard !gaps.isEmpty else { return nil }
        gaps.sort()
        let mid = gaps.count / 2
        return gaps.count.isMultiple(of: 2) ? (gaps[mid - 1] + gaps[mid]) / 2 : gaps[mid]
    }
}
#endif
