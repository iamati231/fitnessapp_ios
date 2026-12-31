import Foundation
import Observation
#if os(iOS)
import ActivityKit
#endif

/// Why an activity might end. The skipped/completed split exists so the widget can
/// display a brief "Pause vorbei"-state on natural completion (lingering 8 seconds
/// before dismissal) versus disappearing instantly when the user opens the next set.
public enum RestTimerEndReason: Sendable {
    case skipped    // user moved on early — dismiss immediately
    case completed  // timer hit 0 naturally — let widget linger briefly
}

/// `@MainActor`-bound facade that the SwiftUI layer drives. On non-Apple platforms
/// (Windows-CI tests) every method is a no-op and `isAvailable` reports false.
///
/// Lifecycle from ActiveWorkoutView's POV (seit der Session-weiten Activity):
///   1. View erscheint → `beginSession(...)` requestet die Activity (Logging-Phase)
///      oder adoptiert eine schon laufende (z.B. nach "Fortsetzen").
///   2. User speichert einen Satz → `startRestTimer(...)` schaltet auf Resting um.
///   3. Pause endet, Session laeuft weiter → `switchToLogging(...)` schaltet zurueck.
///   4. User finisht/verwirft das Workout → `endRestTimer(...)`/`endRestTimerWithPR(...)`.
@MainActor
@Observable
public final class RestTimerActivityController {

    /// True when ActivityKit is present AND the user has Live Activities enabled
    /// in iOS settings. Reads via `ActivityAuthorizationInfo`.
    public private(set) var isAvailable: Bool = false
    public private(set) var lastError: (any Error)?

    #if os(iOS)
    /// Currently-running activity, nil wenn keine Session-Activity laeuft.
    private var current: Activity<RestTimerAttributes>?
    #endif

    /// Alle oeffentlichen Methoden sind `async` und die UI feuert sie aus
    /// separaten, un-awaited `Task { }`-Bloecken (z.B. Satz speichern →
    /// Resting-Umschaltung direkt gefolgt von einer weiteren Aktion). Ohne
    /// Serialisierung koennte ein spaeterer Aufruf vor einem frueheren
    /// anlaufen und `current` falsch ueberschreiben. Gleiches
    /// `SerialTaskQueue`-Pattern wie `TimedWorkoutActivityController`.
    private var queueTail: Task<Void, Never>?

    public init() {
        refreshAvailability()
    }

    /// Pulls the current "are activities enabled" flag. Cheap; safe to call from
    /// `.task` blocks on view appearance.
    public func refreshAvailability() {
        #if os(iOS)
        isAvailable = ActivityAuthorizationInfo().areActivitiesEnabled
        #else
        isAvailable = false
        #endif
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        SerialTaskQueue.chain(&queueTail, operation)
    }

    // MARK: - Session-Start (Logging-Phase)

    /// Requestet die Session-weite Live Activity in der Logging-Phase, oder
    /// adoptiert eine schon laufende (gleich in welcher Phase).
    ///
    /// Aufgerufen aus `ActiveWorkoutView.onAppear`. **Idempotent:**
    /// "Fortsetzen" baut die View neu auf und ruft `.onAppear` erneut - eine
    /// schon laufende, zu `sessionKey` passende Activity wird nur adoptiert,
    /// NIE inhaltlich angefasst. Sonst wuerde ein gerade laufender Pausen-
    /// Countdown beim Zurueckkehren auf die Logging-Anzeige zurueckspringen.
    ///
    /// Eine laufende Activity mit ANDEREM `sessionKey` ist verwaist (Crash/
    /// Force-Quit einer frueheren Session, die nie sauber beendet wurde) und
    /// wird vor dem eigenen Request aufgeraeumt - das deckt zugleich einen
    /// Teil des Orphan-Risikos ab, das die Session-weite Laufzeit sonst
    /// vergroessert.
    public func beginSession(
        sessionKey: String,
        workoutStartDate: Date,
        exerciseName: String,
        setNumber: Int,
        totalSets: Int,
        texts: RestTimerLiveTexts
    ) {
        enqueue { [self] in
            await performBeginSession(
                sessionKey: sessionKey, workoutStartDate: workoutStartDate,
                exerciseName: exerciseName, setNumber: setNumber, totalSets: totalSets, texts: texts
            )
        }
    }

    private func performBeginSession(
        sessionKey: String,
        workoutStartDate: Date,
        exerciseName: String,
        setNumber: Int,
        totalSets: Int,
        texts: RestTimerLiveTexts
    ) async {
        #if os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            isAvailable = false
            return
        }
        isAvailable = true

        let allActivities = Activity<RestTimerAttributes>.activities
        if let mine = allActivities.first(where: {
            $0.attributes.sessionKey == sessionKey
                && $0.activityState != .ended && $0.activityState != .dismissed
        }) {
            current = mine
            lastError = nil
            // Review TR1-05: lief die Pause ab, waehrend App oder Ansicht weg waren, nicht stehen lassen.
            let state = mine.content.state
            if state.phase == .resting, !state.isFinished, state.endDate <= Date() {
                await performSwitchToLogging(
                    exerciseName: state.exerciseName, setNumber: state.setNumber,
                    totalSets: state.totalSets, texts: state.texts
                )
            }
            return
        }

        // Alles andere ist verwaist (andere/fruehere Session) - aufraeumen,
        // bevor die eigene startet.
        for stale in allActivities {
            await stale.end(nil, dismissalPolicy: .immediate)
        }

        let newState = RestTimerAttributes.ContentState(
            phase: .logging,
            exerciseName: exerciseName,
            endDate: Date(),
            originalSeconds: 0,
            setNumber: setNumber,
            totalSets: totalSets,
            texts: texts
        )
        let newContent = ActivityContent(state: newState, staleDate: nil)
        let attributes = RestTimerAttributes(sessionKey: sessionKey, workoutStartDate: workoutStartDate)
        do {
            current = try Activity.request(attributes: attributes, content: newContent, pushType: nil)
            lastError = nil
        } catch {
            lastError = error
        }
        #endif
    }

    // MARK: - Zurueck zur Logging-Phase (Pause endet, Session laeuft weiter)

    /// Schaltet die laufende Activity zurueck auf die Logging-Anzeige, wenn
    /// eine Pause endet, aber die Session weiterlaeuft (Bar-Skip, Overlay-
    /// Skip, Wechsel auf einen Timed-Hold-Satz). Updatet nur den
    /// ContentState - beendet NICHTS, damit die Activity fuer den Rest der
    /// Session sichtbar bleibt. No-op ohne laufende Activity.
    public func switchToLogging(
        exerciseName: String,
        setNumber: Int,
        totalSets: Int,
        texts: RestTimerLiveTexts
    ) {
        enqueue { [self] in
            await performSwitchToLogging(
                exerciseName: exerciseName, setNumber: setNumber, totalSets: totalSets, texts: texts
            )
        }
    }

    private func performSwitchToLogging(
        exerciseName: String, setNumber: Int, totalSets: Int, texts: RestTimerLiveTexts
    ) async {
        #if os(iOS)
        guard let current, current.activityState != .ended else { return }
        let newState = RestTimerAttributes.ContentState(
            phase: .logging,
            exerciseName: exerciseName,
            endDate: Date(),
            originalSeconds: 0,
            setNumber: setNumber,
            totalSets: totalSets,
            texts: texts
        )
        await current.update(ActivityContent(state: newState, staleDate: nil))
        #endif
    }

    // MARK: - Pause starten (Resting-Phase)

    /// Startet einen Rest-Timer ODER updatet die laufende Session-Activity
    /// auf die Resting-Phase.
    ///
    /// **DEL-044 — Singleton-Garantie:** vor einem (Neu-)Request killen wir alle
    /// stale Activities mit `.immediate`-Dismissal. Sonst koennten Geister-
    /// Activities aus App-Crash/Restart parallel zur neuen weiterlaufen.
    ///
    /// **DEL-112 — Update-statt-Respawn:** die Session-Activity existiert ab
    /// `beginSession` praktisch immer schon - hier wird i.d.R. nur noch der
    /// ContentState umgeschaltet, nie eine zweite Instanz gespawnt. Frueher
    /// loeste der End+Request-Tanz den Endless-Spinner-Bug in der Dynamic
    /// Island aus, weil iOS in der Uebergangs-Phase die Activity-Identitaet
    /// verlor. Reuse ist jetzt NICHT mehr an `exerciseName` gebunden (die
    /// Activity ueberlebt Uebungswechsel) - jede noch nicht beendete Activity
    /// zaehlt als wiederverwendbar.
    ///
    /// `sessionKey`/`workoutStartDate` werden nur im seltenen Fall gebraucht,
    /// dass `beginSession` keine Activity anlegen konnte (z.B. Live
    /// Activities waren beim Workout-Start noch deaktiviert und wurden erst
    /// mid-Session in den Einstellungen aktiviert) - dann legt dieser Aufruf
    /// sie alternativ an.
    public func startRestTimer(
        sessionKey: String,
        workoutStartDate: Date,
        exerciseName: String,
        setNumber: Int,
        totalSets: Int,
        endDate: Date,
        originalSeconds: Int,
        texts: RestTimerLiveTexts
    ) {
        enqueue { [self] in
            await performStartRestTimer(
                sessionKey: sessionKey, workoutStartDate: workoutStartDate,
                exerciseName: exerciseName, setNumber: setNumber, totalSets: totalSets,
                endDate: endDate, originalSeconds: originalSeconds, texts: texts
            )
        }
    }

    private func performStartRestTimer(
        sessionKey: String,
        workoutStartDate: Date,
        exerciseName: String,
        setNumber: Int,
        totalSets: Int,
        endDate: Date,
        originalSeconds: Int,
        texts: RestTimerLiveTexts
    ) async {
        #if os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            isAvailable = false
            return
        }
        isAvailable = true
        // Crash-Schutz: siehe performAdjustRestTimer - ein endDate <= jetzt
        // wuerde das Widget mit Date()...endDate crashen lassen.
        guard endDate > Date() else { return }

        let newState = RestTimerAttributes.ContentState(
            phase: .resting,
            exerciseName: exerciseName,
            endDate: endDate,
            originalSeconds: originalSeconds,
            setNumber: setNumber,
            totalSets: totalSets,
            texts: texts
        )
        // Review TR1-05: veraltet ab dem Pausenende - dann zeichnet iOS neu und das Widget
        // zeigt "Pause vorbei", auch wenn die App nichts mehr meldet.
        let newContent = ActivityContent(state: newState, staleDate: endDate)

        let allActivities = Activity<RestTimerAttributes>.activities
        if let reusable = current ?? allActivities.first(where: { $0.activityState != .ended }) {
            await reusable.update(newContent)
            current = reusable
            // Stale Activities (z.B. verwaist) sind in dem Pfad sehr
            // unwahrscheinlich, aber defensiv aufraeumen.
            for stale in allActivities where stale.id != reusable.id {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
            lastError = nil
        } else {
            for stale in allActivities {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
            let attributes = RestTimerAttributes(sessionKey: sessionKey, workoutStartDate: workoutStartDate)
            do {
                current = try Activity.request(
                    attributes: attributes,
                    content: newContent,
                    pushType: nil
                )
                lastError = nil
            } catch {
                lastError = error
            }
        }
        #endif
    }

    /// Adjusts the running activity's timing in place (+15s/-15s buttons in
    /// `RestTimerBar`) — reuses `exerciseName`/`setNumber`/`totalSets`/`texts`
    /// from the activity's own last-known state via `activity.update(content:)`.
    /// No-op if no activity is running — the in-app bar still adjusts via
    /// `restTimerEnd`; this call only keeps the Live Activity synced.
    public func adjustRestTimer(endDate: Date, originalSeconds: Int) {
        enqueue { [self] in
            await performAdjustRestTimer(endDate: endDate, originalSeconds: originalSeconds)
        }
    }

    private func performAdjustRestTimer(endDate: Date, originalSeconds: Int) async {
        #if os(iOS)
        guard let current, current.activityState != .ended else { return }
        // Crash-Schutz: ein "-15s"-Druck mit < 15s Restzeit kann `endDate`
        // auf <= jetzt klemmen. Das Widget baut daraus `Date()...endDate`
        // fuer die Live-Anzeige - bei `lower > upper` crasht die Widget-
        // Extension. Kein Push in diesem Fall: der normale, Tick-getriebene
        // Completion-Pfad (`RestTimerBar` -> `endRestTimer(.completed)`)
        // uebernimmt ohnehin binnen des naechsten halben Sekundentakts.
        guard endDate > Date() else { return }
        let lastState = current.content.state
        let newState = RestTimerAttributes.ContentState(
            phase: lastState.phase,
            exerciseName: lastState.exerciseName,
            endDate: endDate,
            originalSeconds: originalSeconds,
            setNumber: lastState.setNumber,
            totalSets: lastState.totalSets,
            texts: lastState.texts
        )
        await current.update(ActivityContent(state: newState, staleDate: endDate))
        #endif
    }

    /// Ends the current activity with a dismissal-policy that depends on the reason.
    /// Defensiv auch fuer Skip — alle stale Activities aufraeumen,
    /// damit kein Geister-Timer auf dem Lock-Screen weiterlaeuft.
    public func endRestTimer(reason: RestTimerEndReason = .skipped) {
        enqueue { [self] in
            await performEndRestTimer(reason: reason)
        }
    }

    private func performEndRestTimer(reason: RestTimerEndReason) async {
        #if os(iOS)
        switch reason {
        case .skipped:
            // Skip cleant ALLE stale Activities — sonst koennte eine
            // Geister-Activity vom App-Crash zurueckbleiben.
            for stale in Activity<RestTimerAttributes>.activities {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
        case .completed:
            // Felder aus dem letzten bekannten State ziehen, damit der
            // Counter im "Pause vorbei"-Banner nicht visuell auf 1/1
            // zurueckspringt bzw. der Uebungsname verschwindet.
            let lastState = current?.content.state
            let finalState = RestTimerAttributes.ContentState(
                phase: lastState?.phase ?? .resting,
                exerciseName: lastState?.exerciseName ?? "",
                endDate: Date(),
                originalSeconds: 0,
                setNumber: lastState?.setNumber ?? 1,
                totalSets: lastState?.totalSets ?? 1,
                isFinished: true,
                texts: lastState?.texts ?? .empty
            )
            let finalContent = ActivityContent(
                state: finalState,
                staleDate: Date().addingTimeInterval(30)
            )
            for stale in Activity<RestTimerAttributes>.activities {
                if stale.id == current?.id {
                    await stale.end(
                        finalContent,
                        dismissalPolicy: .after(Date().addingTimeInterval(8))
                    )
                } else {
                    await stale.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
        self.current = nil
        #endif
    }

    /// Review TR1-07: Nach einem Neustart steht sonst die Anzeige eines Trainings, das es nicht mehr
    /// offen gibt. `openSessionKeys`: die `sessionKey` aller offenen Trainings.
    public func endOrphans(openSessionKeys: Set<String>) {
        enqueue { [self] in
            await performEndOrphans(openSessionKeys: openSessionKeys)
        }
    }

    private func performEndOrphans(openSessionKeys: Set<String>) async {
        #if os(iOS)
        for activity in Activity<RestTimerAttributes>.activities
        where !openSessionKeys.contains(activity.attributes.sessionKey) {
            await activity.end(nil, dismissalPolicy: .immediate)
            if current?.id == activity.id { current = nil }
        }
        #endif
    }

    /// Posts a one-shot PR-celebration as the final state of the running activity,
    /// then dismisses ~8 seconds later. Use when the workout finished with at
    /// least one new personal record — the headline (e.g. "🏆 100 kg Bankdrücken")
    /// replaces the timer surface in both the Lock-Screen and Dynamic-Island
    /// renderings.
    ///
    /// No-op when no activity is running — finishing a workout without a timer
    /// in flight just means the celebration only goes via local notification.
    /// Stale activities werden hard-killt, nur die getrackte
    /// `current` bekommt den Celebration-Linger.
    public func endRestTimerWithPR(prMessage: String) {
        enqueue { [self] in
            await performEndRestTimerWithPR(prMessage: prMessage)
        }
    }

    private func performEndRestTimerWithPR(prMessage: String) async {
        #if os(iOS)
        let lastState = current?.content.state
        let celebrationState = RestTimerAttributes.ContentState(
            phase: lastState?.phase ?? .resting,
            exerciseName: lastState?.exerciseName ?? "",
            endDate: Date(),                // already "over"
            originalSeconds: 0,
            setNumber: lastState?.setNumber ?? 1,
            totalSets: lastState?.totalSets ?? 1,
            isFinished: true,
            prMessage: prMessage,
            texts: lastState?.texts ?? .empty
        )
        let celebrationContent = ActivityContent(
            state: celebrationState,
            staleDate: Date().addingTimeInterval(30)
        )
        for stale in Activity<RestTimerAttributes>.activities {
            if stale.id == current?.id {
                await stale.end(
                    celebrationContent,
                    dismissalPolicy: .after(Date().addingTimeInterval(8))
                )
            } else {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
        }
        self.current = nil
        #endif
    }
}
