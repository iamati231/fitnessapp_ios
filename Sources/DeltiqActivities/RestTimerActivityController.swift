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
/// Lifecycle from ActiveWorkoutView's POV:
///   1. User taps "Satz speichern" → `startRestTimer(...)` requests a new Live Activity.
///   2. Bar's skip/timer-zero → `endRestTimer(reason:)` ends + dismisses.
///   3. User finishes/discards the workout → `endRestTimer(reason: .skipped)`.
@MainActor
@Observable
public final class RestTimerActivityController {

    /// True when ActivityKit is present AND the user has Live Activities enabled
    /// in iOS settings. Reads via `ActivityAuthorizationInfo`.
    public private(set) var isAvailable: Bool = false
    public private(set) var lastError: (any Error)?

    #if os(iOS)
    /// Currently-running activity, nil between sets.
    private var current: Activity<RestTimerAttributes>?
    #endif

    /// `startRestTimer`/`endRestTimer` are `async`, and the UI
    /// fires them from separate, un-awaited `Task { }` blocks (set-save →
    /// end-then-start back to back). Without serialization, `endRestTimer`'s
    /// first `await` can suspend, let `startRestTimer` run and set `current`,
    /// and then resume and overwrite it with `nil` — the next "Pause vorbei"
    /// banner then falls back to `setNumber ?? 1, totalSets ?? 1`, a 1/1
    /// regression of the bug DEL-112 already fixed once. Same `SerialTaskQueue`
    /// pattern as `TimedWorkoutActivityController`, which has the identical
    /// race on the same ActivityKit calls (see Audit-Fund: extracted into one
    /// shared helper, also used by `ReminderScheduler.CallQueue`).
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

    /// Startet einen Rest-Timer-Activity ODER updatet eine existierende.
    ///
    /// **DEL-044 — Singleton-Garantie:** vor dem (Neu-)Request killen wir alle
    /// stale Activities mit `.immediate`-Dismissal. Sonst koennten Geister-
    /// Activities aus App-Crash/Restart parallel zur neuen weiterlaufen.
    ///
    /// **DEL-112 — Update-statt-Respawn:** wenn schon eine Activity fuer
    /// **dieselbe** `exerciseName` noch NICHT beendet wurde (z.B. der User
    /// speichert den naechsten Satz, waehrend der vorige Timer noch laeuft/
    /// er ihn geskippt hat), updaten wir nur den ContentState statt eine
    /// zweite Instanz zu spawnen. Frueher loeste der End+Request-Tanz den
    /// Endless-Spinner-Bug in der Dynamic Island aus, weil iOS in der
    /// Uebergangs-Phase die Activity-Identitaet verlor.
    ///
    /// Audit-Korrektur: der 8s-Linger nach `.completed` (`dismissalPolicy:
    /// .after(...)`) zaehlt NICHT mehr als wiederverwendbar — ActivityKit
    /// setzt `activityState` auf `.ended`, sobald `end(...)` aufgerufen wird,
    /// unabhaengig von der Dismissal-Policy (die steuert nur, WANN das OS die
    /// bereits beendete Activity visuell entfernt). Dieser Zweig greift also
    /// nur, wenn der User den naechsten Satz speichert, BEVOR irgendein
    /// `endRestTimer(...)` fuer die laufende Activity ueberhaupt aufgerufen
    /// wurde — nicht danach, egal wie kurz der Linger noch laeuft.
    ///
    /// Uebungswechsel mid-Pause (seltener Edge-Case) loest weiterhin
    /// End+Respawn aus — dort akzeptieren wir das geringe Spinner-Restrisiko.
    public func startRestTimer(
        exerciseName: String,
        setNumber: Int,
        totalSets: Int,
        endDate: Date,
        originalSeconds: Int,
        texts: RestTimerLiveTexts
    ) {
        enqueue { [self] in
            await performStartRestTimer(
                exerciseName: exerciseName, setNumber: setNumber, totalSets: totalSets,
                endDate: endDate, originalSeconds: originalSeconds, texts: texts
            )
        }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        SerialTaskQueue.chain(&queueTail, operation)
    }

    private func performStartRestTimer(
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

        let newState = RestTimerAttributes.ContentState(
            endDate: endDate,
            originalSeconds: originalSeconds,
            setNumber: setNumber,
            totalSets: totalSets,
            texts: texts
        )
        // staleDate leicht hinter endDate — iOS rendert den "vorbei"-State
        // kurz weiter, selbst wenn wir vor dem expliziten End-Call crashen.
        let newContent = ActivityContent(
            state: newState,
            staleDate: endDate.addingTimeInterval(60)
        )

        // Wiederverwendbare Activity finden — gleicher exerciseName,
        // noch nicht im ended-State (d.h. fuer sie wurde noch kein `end(...)`
        // aufgerufen). Ein Linger NACH einem bereits erfolgten `.completed`-
        // End zaehlt NICHT mehr dazu, da `activityState` sofort auf `.ended`
        // springt, sobald `end(...)` faellt — unabhaengig von der Dismissal-
        // Policy (siehe Doku oben).
        let allActivities = Activity<RestTimerAttributes>.activities
        if let reusable = allActivities.first(where: {
            $0.attributes.exerciseName == exerciseName && $0.activityState != .ended
        }) {
            await reusable.update(newContent)
            current = reusable
            // Stale Activities anderer Uebungen sind in dem Pfad sehr
            // unwahrscheinlich, aber defensiv aufraeumen.
            for stale in allActivities where stale.id != reusable.id {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
            lastError = nil
        } else {
            for stale in allActivities {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
            current = nil

            let attributes = RestTimerAttributes(exerciseName: exerciseName)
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
    /// from the activity's own last-known state via `activity.update(content:)`,
    /// same no-respawn path `performStartRestTimer`'s reuse branch already
    /// takes, just without needing those fields passed back in from the
    /// SwiftUI layer. No-op if no activity is running — the in-app bar still
    /// adjusts via `restTimerEnd`; this call only keeps the Live Activity synced.
    public func adjustRestTimer(endDate: Date, originalSeconds: Int) {
        enqueue { [self] in
            await performAdjustRestTimer(endDate: endDate, originalSeconds: originalSeconds)
        }
    }

    private func performAdjustRestTimer(endDate: Date, originalSeconds: Int) async {
        #if os(iOS)
        guard let current, current.activityState != .ended else { return }
        let lastState = current.content.state
        let newState = RestTimerAttributes.ContentState(
            endDate: endDate,
            originalSeconds: originalSeconds,
            setNumber: lastState.setNumber,
            totalSets: lastState.totalSets,
            texts: lastState.texts
        )
        let newContent = ActivityContent(
            state: newState,
            staleDate: endDate.addingTimeInterval(60)
        )
        await current.update(newContent)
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
            // setNumber/totalSets aus dem letzten bekannten State
            // ziehen, damit der Counter im "Pause vorbei"-Banner nicht
            // visuell auf 1/1 zurueckspringt.
            let lastState = current?.content.state
            let finalState = RestTimerAttributes.ContentState(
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
