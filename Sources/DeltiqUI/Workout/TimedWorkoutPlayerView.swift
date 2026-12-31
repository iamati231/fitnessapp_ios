#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Combine
import DeltiqCore
import DeltiqData
import DeltiqActivities
import DeltiqHealth

/// Player fuer AMRAP/EMOM/Auf-Zeit-Tage (README 2.9, Nachtrag 6. August).
/// "Ein Player mit drei Zeitbloecken, nicht drei Screens" - Kopfzone,
/// Kontextzeile, Zeitblock mit Akzent-Kante, Arbeitskarte und feste Leiste
/// unten sind bei allen drei Formaten gleich, nur der Zeitblock und die
/// Leiste unterscheiden sich.
///
/// Peer zu `ActiveWorkoutView`, nicht ein Modus darin: `WorkoutRootView`
/// waehlt anhand `session.day?.timeFormat`, welcher der beiden Player
/// gerendert wird, bevor irgendeine Seite ueberhaupt entsteht.
@available(iOS 17.0, macOS 14.0, *)
public struct TimedWorkoutPlayerView: View {
    @Bindable public var session: WorkoutSession
    @Environment(\.dismiss) private var dismiss

    public init(session: WorkoutSession) {
        self.session = session
    }

    /// Gleiche Loeschungs-Race wie PlanEditorView/DayEditorView
    /// - `session` wird im init eingesammelt und in `body`
    /// ungeprueft gelesen (bereits der Routing-Read `session.contentSnapshotTimeFormat`
    /// unten). Anders als dort leitet der init hier kein `@State` aus `session`
    /// ab, daher genuegt der body-Split ohne Aenderung am init.
    internal var isSessionStillValid: Bool { session.modelContext != nil }

    public var body: some View {
        if isSessionStillValid {
            validBody
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    // CI-Fix: `body` bekommt `@ViewBuilder` automatisch vom `View`-Protokoll,
    // eine herausgeloeste Property wie `validBody` nicht - ohne das explizite
    // Attribut haette der blanke `switch` unten verlangt, dass alle Cases
    // denselben konkreten Typ liefern (daher "branches have mismatching
    // types" fuer AMRAPPlayerView/EMOMPlayerView/etc. vs. EmptyView).
    @ViewBuilder
    private var validBody: some View {
        // P8 Stufe-2-Nachbesserung (Geräteabnahme Block D): dieselbe
        // eingefrorene Quelle wie `WorkoutRootView`s Routing-Entscheidung —
        // sonst könnte ein externer Formatwechsel (z. B. Circuit -> AMRAP)
        // bei offener Session den falschen Unterspieler zeigen, obwohl
        // `WorkoutRootView` korrekt beim Zeitformat-Player geblieben ist.
        switch session.contentSnapshotTimeFormat {
        case .amrap:   AMRAPPlayerView(session: session)
        case .emom:    EMOMPlayerView(session: session)
        case .forTime: ForTimePlayerView(session: session)
        case .circuit: CircuitPlayerView(session: session)
        case .enduranceIntervals: EnduranceIntervalPlayerView(session: session)
        case nil:      EmptyView()   // WorkoutRootView routet hierher nur mit gesetztem Format.
        }
    }
}

// MARK: - Gemeinsamer Finish-/Discard-Pfad

/// Analog zu `ActiveWorkoutView.finishWorkout()`, aber reduziert auf das,
/// was fuer einen Zeitformat-Tag Sinn ergibt: kein `ProgressionApplicator`
/// (keine Ziel-Gewichte bei AMRAP/EMOM/Auf Zeit), kein Ad-Hoc-/Interference-
/// Handling (Zeitformat-Tage sind reine Plan-Tage, kein Rest-Timer). PR-
/// Detection, HealthKit-Push und Summary-Navigation bleiben gleich. Caller
/// setzt das format-spezifische Ergebnisfeld + `timeFormatSnapshot` auf
/// `session`, BEVOR diese Funktion aufgerufen wird.
/// Gibt zurueck, ob der Abschluss
/// tatsaechlich persistiert wurde. Bei `false` NAVIGIERT diese Funktion
/// bewusst NICHT zur Summary - ein Caller, der trotzdem weiterspringt,
/// wuerde einen Abschluss zeigen, der nie gespeichert wurde (dieselbe
/// Falle wie `PRHistoryView.rebuild()` vor dessen Audit-Fix). Jeder der
/// fuenf Caller (AMRAP/EMOM/ForTime/Circuit/Endurance) zeigt bei `false`
/// stattdessen seinen eigenen Fehler-Toast und bleibt auf dem Player -
/// ein erneuter Tap auf "Speichern" versucht es wieder.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
@discardableResult
func finishTimedSession(
    _ session: WorkoutSession,
    modelContext: ModelContext,
    healthKit: HealthKitController,
    prNotifications: PRNotificationCenter,
    navigation: AppNavigation,
    prCelebrationsEnabled: Bool,
    // Fix 2 (Review, Live-Activity-Pause-Feature): die rohe Wanduhr-Differenz
    // zaehlt jede Live-Activity-Pause mit, obwohl die aktive Trainingszeit
    // kuerzer war - vor diesem Branch gab es bei AMRAP/EMOM/ForTime/Circuit
    // ueberhaupt kein Pausen-Konzept, Wanduhr-Zeit war also immer schon aktive
    // Zeit. Caller uebergeben `pauseOffset` (Summe aller BEENDETEN Pausen) PLUS
    // eine evtl. noch laufende Pause (`pauseStart` != nil - Speichern WAEHREND
    // einer Pause ist moeglich, siehe je Player-`saveNow()`), nicht nur
    // `pauseOffset` allein.
    pausedSeconds: TimeInterval = 0,
    // Nachgeholtes Ende eines Intervall-Laufs (gesperrter Bildschirm): sonst zaehlte die Zeit danach mit.
    endTime: Date = Date()
) -> Bool {
    DeltiqHaptics.timerNotify(.success)

    // Sonst bleibt's beim init-Default 0 - ActiveWorkoutView.finishWorkout()
    // setzt das analog aus der Plan-Uebungsliste (siehe dort), Zeitformat-
    // Tage haben aber nie ExerciseLogs, aus denen es sich sonst herleiten liesse.
    // P8 Stufe-2: aus dem eingefrorenen Snapshot (aufgelöst gegen die noch
    // existierenden Live-Objekte), NICHT mehr aus dem ggf. zwischenzeitlich
    // extern veränderten Live-Tag — gleiches Prinzip wie
    // `ActiveWorkoutView.finishWorkout`s `resolvedExercises.count`.
    let exerciseCount: Int = {
        guard let day = session.liveDay else { return 0 }
        switch session.contentSnapshotState {
        case .available(let snapshot):
            return SessionContentResolver.resolve(snapshot: snapshot, liveExercises: day.activeExercises)
                .filter { if case .live = $0 { return true } else { return false } }
                .count
        case .notCaptured, .unreadable:
            return day.activeExercises.count
        }
    }()

    // TestingBot-Regressionscheck (Block B, Deltiq-Abnahme): dieselbe
    // Luecke wie bei den Live-Fortschritts-Schreibstellen (siehe
    // `completeRound()`-Doku) - ohne explizites Save ueberstehen weder der
    // Abschluss-Zustand noch ein schneller Kill direkt danach einen
    // echten Kaltstart. Der gemeinsame Abschluss speichert und nimmt bei
    // einem Fehler Abschluss und Rekord zurueck (Review TR3-07).
    // P8 Stufe-2: kein erneuter capture-Aufruf, siehe
    // ActiveWorkoutView.finishWorkout.
    let detectedPR: PersonalRecord?
    do {
        detectedPR = try SessionCompletion.completeTimed(
            session, endingAt: endTime, pausedSeconds: pausedSeconds, exerciseCount: exerciseCount, in: modelContext
        )
    } catch {
        return false
    }
    WorkoutPauseStore.clear(sessionStart: session.startTime)

    // README 2.16 (28c): gleiche Tonlage-Kopplung wie ActiveWorkoutView.finishWorkout()
    // - hier ohne @Query, da finishTimedSession eine freie Funktion ist.
    let tone = (try? modelContext.fetch(FetchDescriptor<UserBodyProfile>()))?.first?.coachingTone ?? .analytical
    let celebration = prCelebrationsEnabled
        ? PRCelebration.make(from: detectedPR.map { [$0] } ?? [], tone: tone, texts: .localized)
        : nil

    // pushLive/Celebration sind externe, nicht
    // wiederholbare Seiteneffekte - muessen NACH dem erfolgreichen Save
    // laufen, sonst loest ein erneuter "Speichern"-Tap nach einem
    // fehlgeschlagenen ersten Save (siehe Kommentar oben) HealthKit-Push
    // und PR-Celebration ein zweites Mal aus.
    HealthWorkoutWriter.pushLive(session: session, healthKit: healthKit, context: modelContext)
    if let celebration {
        Task {
            await prNotifications.scheduleCelebration(title: celebration.title, body: celebration.body)
        }
    }

    navigation.workoutPath.append(SummaryRoute(session: session))
    return true
}

/// Loescht eine noch nicht abgeschlossene Zeitformat-Session (Abbrechen-Pfad
/// im Ellipsis-Menu). Frueher (vor README 2.35) waren Zeitformat-Tage immer
/// reine Plan-Tage - ein Discard durfte nur die Session loeschen, nie den
/// Tag (der gehoert weiter zum Plan). Seit dem Ad-Hoc-Zeitformat-Start
/// (`DashboardView.beginTimedAdHocWorkout` legt den Tag an,
/// `DayEditorView.actuallyStartNewSession` die Session, 43b) gibt es aber
/// auch ephemere, planlose `TrainingDay`s hier - ohne dieses Mit-Loeschen
/// wuerde ein verworfener Ad-Hoc-Start einen verwaisten Tag fuer immer im
/// Store zuruecklassen, exakt das Problem, das `ActiveWorkoutView`s
/// `sweepEmptyAdHocSession()` bzw. `DayEditorView`s
/// `sweepAbandonedAdHocDayIfNeeded()` fuer die jeweils anderen Ad-Hoc-Pfade
/// schon loesen. `session.day` wird VOR dem Session-Delete gesichert statt
/// danach gelesen, weil die Beziehung ohne Inverse nullified (Task #115).
///
/// Gibt zurueck, ob das Loeschen
/// tatsaechlich persistiert wurde. Bei `false` wird NICHT `dismiss()`
/// aufgerufen - gleiches Prinzip wie `DayEditorView.discardOpenSession-
/// AndStartNew()` (Audit-Fix dieser Session): der User soll nicht
/// verlassen, waehrend die (in-memory bereits vorgemerkte) Loeschung noch
/// nicht sicher ist. Kein Rollback der bereits vorgemerkten Deletes - ein
/// erneuter "Verwerfen"-Tap versucht denselben Save einfach noch einmal.
@MainActor
@discardableResult
func discardTimedSession(_ session: WorkoutSession, modelContext: ModelContext, dismiss: DismissAction) -> Bool {
    let orphanedAdHocDay = session.isAdHoc ? session.liveDay : nil
    let sessionStart = session.startTime
    modelContext.delete(session)
    if let orphanedAdHocDay {
        modelContext.delete(orphanedAdHocDay)
    }
    // TestingBot-Regressionscheck (Block B, Deltiq-Abnahme): wie bei
    // `PlansListView.deletePlans` - ohne explizites Save kann ein
    // Kaltstart kurz nach dem Verwerfen die geloeschte Session
    // (und den verwaisten Ad-Hoc-Tag) wieder zurueckbringen.
    do {
        try modelContext.save()
    } catch {
        return false
    }
    WorkoutPauseStore.clear(sessionStart: sessionStart)
    dismiss()
    return true
}

// MARK: - Gemeinsamer Vorlauf-Start-Pfad

/// Der Uebergang von Vorlauf in den
/// echten Lauf war in allen fuenf Timer-Screens (AMRAP/EMOM/ForTime hier,
/// `CircuitPlayerView`/`EnduranceIntervalPlayerView` je eigene Datei) fast
/// identisch kopiert - `session.startTime` setzen, einen format-eigenen
/// "jetzt gestartet"-Marker setzen und SOFORT sichtbar speichern. Das Save
/// ist kein Stil-Detail: ohne es faellt der Marker nach einem Kaltstart VOR
/// dem ersten Fortschritt wieder auf seinen Vorwert zurueck und der Vorlauf
/// wuerde faelschlich neu starten (TestingBot-Regressionscheck Block B,
/// Deltiq-Abnahme) - genau dieser Fix musste dadurch 5x unabhaengig
/// nachgezogen werden statt 1x zu gelten. `markStarted`/`afterSave` bleiben
/// Closures, weil Marker-Feld(er) und Hintergrund-Start sich pro Format
/// wirklich unterscheiden (EMOM wertet zusaetzlich `scheduleBackgroundSignals
/// (audioRunning:)` aus, Endurance ruft zusaetzlich `beginPhase(.warmup)`).
/// `prerollRemaining = 0` bleibt beim Caller - reines View-`@State`, nicht
/// Teil des Kaltstart-Risikos.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
func finishTimedWorkoutPreroll(
    session: WorkoutSession,
    modelContext: ModelContext,
    timerSoundEnabled: Bool,
    saveErrorMessage: Binding<String?>,
    markStarted: () -> Void,
    afterSave: () -> Void
) {
    session.startTime = Date()
    markStarted()
    do {
        try modelContext.save()
    } catch {
        showTimedWorkoutSaveErrorToast(saveErrorMessage)
    }
    playPrerollTone(remaining: 0, enabled: timerSoundEnabled)
    afterSave()
}

/// Gegenstueck fuer Vorlauf "Aus" (`finishPreroll` laeuft dann nie): nur den "schon gestartet"-Marker setzen
/// und speichern. `startTime` bleibt stehen - sie ist der Schluessel im `WorkoutPauseStore`, und ein laufendes
/// Training darf seine Uhr nicht verlieren.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
func storeTimedWorkoutStartMarker(
    modelContext: ModelContext,
    saveErrorMessage: Binding<String?>,
    markStarted: () -> Void
) {
    markStarted()
    do {
        try modelContext.save()
    } catch {
        showTimedWorkoutSaveErrorToast(saveErrorMessage)
    }
}

/// Gemeinsamer Toast-Helper fuer
/// AMRAP/EMOM/ForTime (diese Datei) - `CircuitPlayerView`/
/// `EnduranceIntervalPlayerView` haben je ihr eigenes, identisches Pendant
/// in ihrer eigenen Datei (siehe Ticket: "gemeinsame private Helper pro
/// Datei"). Gleiches Toast-Muster wie `WorkoutSummaryView.showSaveErrorToast`.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
func showTimedWorkoutSaveErrorToast(_ message: Binding<String?>) {
    withAnimation(.easeOut(duration: 0.2)) {
        message.wrappedValue = String(localized: "day.editor.save.failed", bundle: .module)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
        withAnimation(.easeIn(duration: 0.2)) {
            message.wrappedValue = nil
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
@ViewBuilder
func timedWorkoutSaveErrorOverlay(_ message: String?) -> some View {
    if let message {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.Deltiq.error)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

@available(iOS 17.0, macOS 14.0, *)
func timedWorkoutHintRow(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 12))
        .foregroundStyle(Color.Deltiq.textSecondary)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
}

/// "N Wdh." fuer normale Zirkel-Uebungen, "N Sek." fuer `isTimeBased`
/// (z.B. Plank in einem EMOM-Zirkel, README 2.9 Phase 6) - `repsMin` wird
/// bei Zeitformaten als "Wdh./Sek. pro Runde" reused (siehe DaySpec/
/// TrainingDay-Kommentar), keine neuen Felder dafuer noetig.
///
/// Primitive Fassung ohne `Exercise`-Abhaengigkeit: `ExerciseSpec` (Core,
/// Pre-Instanziierung in `TemplatePreviewView`) hat kein `isTimeBased`-Feld
/// (der `ProgramInstantiator` leitet das erst per Namens-Lookup gegen
/// `ExerciseLibraryData` her) - Aufrufer, die noch keine materialisierte
/// `Exercise` haben, machen diesen Lookup selbst und uebergeben das Ergebnis
/// hier rein. Geteilt zwischen allen drei Playern, WorkoutSummaryView,
/// TemplatePreviewView und DayEditorView (interne, nicht `private`
/// Sichtbarkeit).
func timedFormatTargetLabel(repsMin: Int, isTimeBased: Bool) -> String {
    isTimeBased
        ? "\(repsMin) " + String(localized: "unit.seconds.short", bundle: .module)
        : "\(repsMin) " + String(localized: "unit.reps.short", bundle: .module)
}

@available(iOS 17.0, macOS 14.0, *)
func timedFormatTargetLabel(_ exercise: Exercise) -> String {
    timedFormatTargetLabel(repsMin: exercise.repsMin, isTimeBased: exercise.isTimeBased)
}

/// Fuer Auf-Zeit: Rundenzahl × Ziel pro Runde (z.B. "5× 30 Wdh."). AMRAP/EMOM
/// zeigen nur das Ziel - der Zirkel wiederholt sich, bis die Zeit um ist,
/// es gibt keine feste Rundenzahl im Voraus.
func timedFormatCircuitLabel(repsMin: Int, isTimeBased: Bool, sets: Int, format: WorkoutTimeFormat) -> String {
    let target = timedFormatTargetLabel(repsMin: repsMin, isTimeBased: isTimeBased)
    switch format {
    case .amrap, .emom:
        return target
    case .forTime, .circuit, .enduranceIntervals:
        // Zirkel-Tage spiegeln `TrainingDay.circuitRounds` redundant in
        // `ExerciseSpec.sets` (gleiche Konvention wie Auf-Zeit, das ebenso
        // kein eigenes Tages-Rundenfeld hat) - so braucht diese rein
        // anzeigende Funktion keinen dritten Parameter fuer die Rundenzahl.
        // Paket 2: `.enduranceIntervals`-Exercises existieren noch nicht
        // (keine Editor-UI), dieser Zweig ist fuer dieses Format aktuell
        // unerreichbar.
        return "\(max(sets, 1))× \(target)"
    }
}

/// Anzeigename des Formats - dieselben Werte, die die Player schon als
/// Eyebrow/Pill-Label nutzen (AMRAP/EMOM sind Akronyme, unveraendert in
/// DE/EN/TR). Fuer die Format-Kapsel ausserhalb des Players (README 2.10),
/// damit dort kein zweiter Satz Strings entsteht.
func timedFormatDisplayName(_ format: WorkoutTimeFormat) -> String {
    switch format {
    case .amrap:   return "AMRAP"
    case .emom:    return "EMOM"
    case .forTime: return String(localized: "timedWorkout.forTime.pillLabel", bundle: .module)
    case .circuit: return String(localized: "timedWorkout.circuit.pillLabel", bundle: .module)
    case .enduranceIntervals: return String(localized: "timedWorkout.enduranceIntervals.pillLabel", bundle: .module)
    }
}

/// Loc-Key fuer den "keine festen Pausen"-Fusshinweis ausserhalb des
/// Players (README 2.10/19c-19d, TemplatePreviewView + DayEditorView) - dort
/// steht statt einer (erfundenen) Pausen-Angabe eine ehrliche Erklaerung,
/// was das Format bedeutet. Zirkel hat tatsaechlich feste Pausen (anders als
/// die anderen drei Formate) - der Hint erklaert stattdessen, dass die Pause
/// per Konfiguration kommt, nicht als erfundener Wert.
func timedFormatHintKey(for format: WorkoutTimeFormat) -> String {
    switch format {
    case .amrap:   return "day.editor.timedFormat.hintAmrap"
    case .emom:    return "day.editor.timedFormat.hintEmom"
    case .forTime: return "day.editor.timedFormat.hintForTime"
    case .circuit: return "day.editor.timedFormat.hintCircuit"
    case .enduranceIntervals: return "day.editor.timedFormat.hintEnduranceIntervals"
    }
}

/// Vorschlagswert fuer einen Dauer-Stepper/neu angelegten Zeitformat-Tag,
/// solange `timeCapMinutes` noch nil ist - identisch zum Fallback, den die
/// Player selbst benutzen (`AMRAPPlayerView.capSeconds`/
/// `EMOMPlayerView.totalMinutes`, beide `?? 15`/`?? 12`). Geteilt zwischen
/// `DayEditorView`s Stepper und `DashboardView`s Ad-Hoc-Zeitformat-Start
/// (README 2.35, 43b), damit beide Stellen densel­ben Vorschlag machen.
/// `.forTime` braucht keinen Default, das Cap ist dort optional. `.circuit`
/// hat gar kein Minuten-Dauer-Konzept (Runden + Pause statt Uhr) - der
/// Rueckgabewert wird fuer dieses Format nirgends gelesen, siehe stattdessen
/// `defaultCircuitRounds()`/`defaultCircuitRestSeconds()` (DeltiqCore -
/// werden auch von `DayAnalyzer` in DeltiqData gebraucht, muessen also
/// unterhalb von UI liegen).
func defaultTimedFormatDurationMinutes(for format: WorkoutTimeFormat) -> Int {
    switch format {
    case .amrap: return 15
    case .emom: return 12
    case .forTime: return 0
    case .circuit: return 0
    case .enduranceIntervals: return 0
    }
}

// MARK: - Vorlauf-Phase (README 2.15/23b-23c)
//
// Eigene Phase vor dem eigentlichen Lauf, gleich fuer alle drei Formate:
// Ring von n auf 0, Uebungsliste sichtbar aber gedimmt, "Jetzt starten"
// ueberspringt den Rest, Zurueck-Chevron bleibt aktiv (die Kopfzone aendert
// sich nicht - es laeuft ja noch nichts). Laenge ist eine globale
// Einstellung neben dem Timer-Ton (0 = deaktiviert, verhaelt sich exakt wie
// bisher).

/// `object(forKey:)` statt `integer(forKey:)`, damit ein fehlender Eintrag
/// (Erstinstallation) den dokumentierten Default 10 bekommt statt der
/// UserDefaults-Fallback-0 fuer fehlende Int-Keys (gleiches Muster wie
/// `DeltiqHaptics.isEnabled`). Direkter `UserDefaults`-Zugriff statt
/// `@AppStorage`, weil der Wert schon beim ersten Frame feststehen muss -
/// die Player lesen ihn im eigenen `init`, um den Countdown-State korrekt
/// vorzubelegen (kein Flackern zwischen "laeuft schon" und "Vorlauf").
/// Nicht mehr `private` - `CircuitPlayerView` (eigene Datei) braucht
/// denselben Vorlauf-Mechanismus.
func storedPrerollSeconds() -> Int {
    UserDefaults.standard.object(forKey: "pref_preroll_seconds") as? Int ?? 10
}

/// Tonschema (Nutzerwunsch): jede Sekunde des Vorlaufs piept kurz, GO bei
/// Erreichen von 0 bekommt weiterhin den langen Ton - identisch fuer alle
/// drei Formate und an denselben Schalter `pref_timer_sound` gekoppelt wie
/// die EMOM-Minutentoene. Gilt unveraendert fuer alle drei einstellbaren
/// Vorlauf-Laengen (5/10/15s, siehe SettingsView.prerollSeconds-Picker).
@MainActor
func playPrerollTone(remaining: Int, enabled: Bool) {
    guard enabled else { return }
    if remaining > 0 {
        TimerSoundPlayer.shared.playShort()
    } else {
        TimerSoundPlayer.shared.playLong()
    }
}

/// Gemeinsamer Zeitblock waehrend des Vorlaufs - dieselbe Ring-Geometrie
/// wie der EMOM-Minutenring, ohne Uebungsname darunter (es hat ja noch
/// keine begonnen).
@available(iOS 17.0, macOS 14.0, *)
func timedWorkoutPrerollCard(remaining: Int, total: Int) -> some View {
    DeltiqCard(accentEdge: true) {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.Deltiq.fill, lineWidth: 11)
                Circle()
                    .trim(from: 0, to: total > 0 ? CGFloat(remaining) / CGFloat(total) : 0)
                    .stroke(Color.deltiqOrange, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(remaining)")
                    .font(.system(size: 56, weight: .heavy))
                    .fitnessNumberStyle()
                    .foregroundStyle(Color.primary)
            }
            .frame(width: 200, height: 200)
            Text("timedWorkout.preroll.label", bundle: .module)
                // HIG-Fix (apple-design-Skill-Audit): 10pt lag 1pt unter
                // Apples iOS-Minimum von 11pt (typography.md).
                .font(.system(size: 11, weight: .heavy))
                .tracking(1.0)
                .foregroundStyle(Color.Deltiq.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Uebungsliste waehrend des Vorlaufs - sichtbar aber gedimmt und nicht
/// interaktiv. Zeigt immer ALLE Uebungen des Tages statt nur "aktuell/
/// naechste" wie EMOMs laufende Anzeige, weil waehrend des Vorlaufs noch
/// keine "aktuell" ist.
@available(iOS 17.0, macOS 14.0, *)
func timedWorkoutPrerollExerciseList(_ exercises: [Exercise]) -> some View {
    DeltiqSection {
        ForEach(Array(exercises.enumerated()), id: \.element.persistentModelID) { index, exercise in
            DeltiqRow(
                label: exercise.displayName,
                value: timedFormatTargetLabel(exercise),
                showsDivider: index != exercises.count - 1
            )
        }
    }
    .opacity(0.4)
    .allowsHitTesting(false)
}

/// Feste Leiste waehrend des Vorlaufs - einziger Knopf, ueberspringt den
/// Rest des Countdowns.
@available(iOS 17.0, macOS 14.0, *)
func timedWorkoutPrerollStartBar(onStart: @escaping () -> Void) -> some View {
    Button(action: onStart) {
        Text("timedWorkout.preroll.startNow", bundle: .module)
            .frame(maxWidth: .infinity)
    }
    .buttonStyle(.plain)
    .deltiqButtonStyle()
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
}

// MARK: - Live-Activity-Pause-Feature: In-App-Resume (Review-Fix 1 + 3)

/// Review-Fix 3: `.task { for await cmd in WorkoutIntentRelay.shared.subscribe() {
/// handleIntentCommand(cmd) } }` wird von SwiftUI abgebrochen, sobald `onDisappear`
/// feuert - bei einem reinen Tab-Wechsel (die Session laeuft laut `onDisappear`-Guard
/// dort bewusst weiter, siehe `background`) blieb die Live-Activity-Bedienung dadurch
/// unbemerkt tot: ein Pause-/Weiter-/Ueberspringen-Tipp kam nie mehr an, sobald der
/// User nicht mehr auf dem Tab war, der den Player hostet.
///
/// Dieser Typ loest die Relay-Anmeldung von der View-Sichtbarkeit: sein eigener `Task`
/// laeuft unabhaengig von `onAppear`/`onDisappear` weiter (gehalten als `@State`, wie
/// `TimedWorkoutBackgroundRun`), und wird erst beim ECHTEN Session-Ende abgebrochen
/// (`stop()`, in `onDisappear` direkt neben `background.end()` gerufen - nicht bei
/// jedem Tab-Wechsel).
///
/// `[weak self]` im Task ist kein Stil-Detail: ein starkes `self`-Capture wuerde diese
/// Bridge am Leben halten, selbst wenn die View verschwindet UND DANACH zerstoert wird,
/// ohne dass `onDisappear` ein zweites Mal laeuft (z.B. "Verwerfen & starten", waehrend
/// die View auf einem anderen Tab unsichtbar ist - siehe `TimedWorkoutBackgroundRun`s
/// Doku zu genau diesem Fall). Kommandos laufen ueber ein `PassthroughSubject`, das
/// jede View per `.onReceive` konsumiert - dasselbe Grundmuster wie der bestehende
/// `tick`-Timer (`Timer.publish(...).autoconnect()` + `.onReceive(tick)`), der aus
/// demselben Grund schon heute ueber einen Tab-Wechsel hinweg weiterlaeuft.
@available(iOS 17.0, macOS 14.0, *)
final class WorkoutIntentRelayBridge {
    let commands = PassthroughSubject<WorkoutIntentRelay.Command, Never>()
    private var task: Task<Void, Never>?

    /// No-op, wenn schon angemeldet - `onAppear` ruft das bei JEDER Rueckkehr auf
    /// den Tab erneut auf (siehe Player-`body`), nicht nur beim allerersten Mount.
    @MainActor
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            for await cmd in WorkoutIntentRelay.shared.subscribe() {
                self?.commands.send(cmd)
            }
            // Stream endete, OHNE abgebrochen zu werden (eine neuere
            // `subscribe()`-Anmeldung - z.B. "Training fortsetzen" - hat diese hier
            // ueberholt): `task` muss trotzdem leer werden, sonst haelt der Guard
            // oben eine spaetere Rueckkehr auf den Tab faelschlich fuer "noch
            // angemeldet" und meldet nie neu an. Nur wenn DIESER Task selbst nicht
            // abgebrochen wurde: `stop()` setzt `task` schon synchron auf nil und
            // ruft `cancel()` - laeuft diese Closure danach noch bis hierher
            // (kooperatives Cancellation, kein Sofort-Stopp) UND hat ein
            // zwischenzeitliches `start()` bereits einen neuen Task eingetragen,
            // wuerde ein bedingungsloses `self?.task = nil` diesen neueren,
            // weiterhin laufenden Task faelschlich "vergessen".
            if !Task.isCancelled {
                self?.task = nil
            }
        }
    }

    @MainActor
    func stop() {
        task?.cancel()
        task = nil
    }

    deinit {
        task?.cancel()
    }
}

/// Review-Fix 1: der Pause-Knopf der Live Activity ist die EINZIGE Stelle, die
/// bisher `.resume` ausloeste - wird die Live Activity weggewischt (oder ist (kein
/// Dynamic Island) gar nicht sichtbar, waehrend die App vorne ist), gab es keinen
/// In-App-Weg mehr zurueck: das Training blieb bis zum Verwerfen/vorzeitigen
/// Speichern eingefroren. Banner statt Bar-Ersatz (siehe Aufrufer): die
/// bestehenden In-App-Bedienelemente (Haekchen, "Runde beenden", "Speichern" je
/// nach Format) bleiben waehrend einer Live-Activity-Pause laut bestehendem Design
/// weiter bedienbar (siehe z.B. `CircuitPlayerView.completeCurrentRound()`s
/// Kommentar) - ein Ersatz der jeweiligen Bar haette das fuer den Pausen-Zeitraum
/// stillschweigend wieder eingeschraenkt.
/// Ab den Bedienungshilfe-Schriftgroessen steht der Button unter dem Label
/// (HIG, `typography.md` "Supporting Dynamic Type": gestapeltes Layout statt
/// Quetschen/Silbentrennung in der schmalen Zeile), sonst nebeneinander wie
/// gewohnt.
@available(iOS 17.0, macOS 14.0, *)
struct TimedWorkoutPausedBanner: View {
    let onResume: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    label
                    resumeButton
                }
            } else {
                HStack(spacing: 12) {
                    label
                    Spacer()
                    resumeButton
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.Deltiq.surface)
        .accessibilityIdentifier("timedWorkout.pausedBanner")
    }

    private var label: some View {
        Label {
            Text("timedWorkout.enduranceIntervals.paused", bundle: .module)
        } icon: {
            Image(systemName: "pause.circle.fill")
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(Color.Deltiq.textSecondary)
        .accessibilityIdentifier("timedWorkout.pausedBanner.label")
    }

    private var resumeButton: some View {
        Button(action: onResume) {
            Text("timedWorkout.enduranceIntervals.resume", bundle: .module)
                .font(.subheadline.weight(.bold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.deltiqOnOrange)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.Deltiq.primaryGradient, in: Capsule())
        .accessibilityIdentifier("timedWorkout.pausedBanner.resume")
    }
}

// MARK: - AMRAP

@available(iOS 17.0, macOS 14.0, *)
private struct AMRAPPlayerView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation
    @Environment(HealthKitController.self) private var healthKit
    @Environment(PRNotificationCenter.self) private var prNotifications
    @AppStorage("pref_pr_celebrations") private var prCelebrationsEnabled: Bool = true
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    /// Nutzer-Feedback: der Timer muss auch dann korrekt weiterlaufen, wenn
    /// die App im Hintergrund war. `scenePhase` allein loest hier schon einen
    /// Re-Render aus (der die computed `elapsedSeconds` frisch aus `Date()`
    /// liest); der `.onChange` unten prueft zusaetzlich SOFORT beim
    /// Ruecksprung, ob der Deckel waehrend des Hintergrunds schon
    /// ueberschritten wurde, statt bis zum naechsten Tick zu warten.
    @Environment(\.scenePhase) private var scenePhase

    @State private var roundsCompleted = 0
    /// Nutzer-Feedback (13. August, zweite Runde): Wiederholungen der
    /// angebrochenen Runde sind wieder eingebbar - anders als vor Ticket A
    /// ("Teil-Wiederholungen entfernt") aber NICHT mehr durchgehend
    /// waehrend des Laufens, sondern nur noch als letzter Schritt in
    /// `finishBar`, nachdem der Deckel erreicht wurde (siehe
    /// `checkCapReached()`). Default 0 deckt genau den Fall ab, dass die
    /// Runde ueberhaupt nicht begonnen wurde.
    @State private var partialReps = 0
    /// Welche Uebung `partialReps` gerade meint - nur relevant/sichtbar,
    /// wenn der Zirkel mehr als eine Uebung hat (`partialRepsExercisePickerRow`).
    /// Wird in `checkCapReached()` auf die erste Uebung vorbelegt, damit
    /// `partialRepsExercise` nie ins generische Leere faellt, sobald
    /// `finishBar` erscheint.
    @State private var partialRepsExerciseID: PersistentIdentifier?
    @State private var isFinished = false
    @State private var hasFiredLastMinuteWarning = false
    @State private var showingDiscardConfirm = false
    @State private var saveErrorMessage: String?
    /// Live-Activity-Pause-Feature: `pauseStart` != nil waehrend eine manuelle
    /// Pause laeuft (Live-Activity-Button), `pauseOffset` summiert die Dauer
    /// ALLER bereits BEENDETEN Pausen dieser Session. Beide zusammen verschieben
    /// den wirksamen Start-Anker (`effectiveStart`) nach vorne, sodass "verstrichene
    /// Zeit" die Pausen nie mitzaehlt - ohne das wuerde der Deckel nach einer Pause
    /// zu frueh erreicht und die Live Activity liefe der In-App-Anzeige voraus.
    @State private var pauseOffset: TimeInterval = 0
    @State private var pauseStart: Date?
    /// Audit Z4-01: nach dem Speichern liegt die Summary ueber dem Player - Takt, App-Status
    /// und Live-Activity-Knoepfe duerfen dann nichts mehr veraendern.
    @State private var hasSaved = false
    /// Review-Fix 3: eigenes Objekt statt eines rohen `.task {}`, siehe
    /// `WorkoutIntentRelayBridge`-Doku - haengt wie `background` an der
    /// Lebensdauer des Players, nicht an der Sichtbarkeit.
    @State private var relayBridge = WorkoutIntentRelayBridge()
    /// Hintergrund-Lauf (stilles Audio + Live Activity), siehe
    /// `TimedWorkoutBackground`. Haengt an der Lebensdauer des Players: Wird er
    /// zerstoert, waehrend er nicht sichtbar ist (anderer Tab, dann App-Reset oder
    /// "Verwerfen & starten"), ruft kein `onDisappear` mehr `end()` - der Deinit des
    /// Handles raeumt dann auf.
    @State private var background = TimedWorkoutBackgroundRun()
    /// README 2.15/23b-23c: Vorlauf-Countdown vor dem eigentlichen Lauf -
    /// `prerollTotal` ist die Einstellung zum Mount-Zeitpunkt (unveraenderlich
    /// waehrend die View lebt), `prerollRemaining` zaehlt runter. 0
    /// ueberspringt die Phase komplett (Einstellung war deaktiviert).
    @State private var prerollRemaining: Int
    private let prerollTotal: Int
    /// README 2.26 (Nutzer-Feedback, Screenshot Cindy/AMRAP): bleibt als
    /// `@State` (siehe Historie unten), dient aber nur noch dem Deckel-Check
    /// und der Vorlauf-Dekrementierung - die Live-ANZEIGE (Uhr, Leiste,
    /// Verstrichen-Zeile) haengt seit diesem Fix an `TimelineView` statt an
    /// einem erzwungenen State-Schreiben pro Tick (siehe `body`). Vorher
    /// schrieb der Handler bei JEDEM Tick unbedingt `displayTick += 1`, nur
    /// um ein Redraw zu erzwingen - das trieb `.onReceive` dazu, seine
    /// Combine-Anmeldung bei JEDER Rekonstruktion neu aufzubauen (Timer-
    /// Publisher sind nicht `Equatable`, SwiftUI kann "dieselbe Anmeldung
    /// wie eben" also nicht billig feststellen). `.autoconnect()` bindet die
    /// Lebensdauer des zugrundeliegenden Timers an genau DIESE Anmeldung,
    /// nicht an den Publisher selbst - eine Anmeldung, die vor Ablauf der
    /// eigenen Sekunde schon wieder verworfen und neu aufgebaut wird, kommt
    /// nie zum Fertig-Ticken. Ohne den unbedingten Pro-Tick-Schreibzwang
    /// bleibt die Anmeldung jetzt so lange stabil, wie tatsaechlich nichts
    /// anderes im View schreibt.
    /// Aeltere Historie: als einfaches `let` wurde der Publisher bei JEDER
    /// Rekonstruktion komplett neu ERZEUGT (noch vor jeder Anmeldungsfrage) -
    /// ein reiner Stored-`let` mit Default-Ausdruck wird von SwiftUI nicht
    /// ueber Rekonstruktionen hinweg festgehalten, nur `@State` ist das.
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// "Training fortsetzen" (z.B.
    /// `DayEditorView.resumeOpenSession`) haengt eine NEUE
    /// `ActiveSessionRoute` an den Navigationspfad, wodurch SwiftUI eine
    /// KOMPLETT NEUE `AMRAPPlayerView`-Instanz fuer dieselbe, bereits
    /// laufende `session` erzeugt - jedes `@State` (inkl. `roundsCompleted`
    /// und `prerollRemaining`) faellt dabei auf seinen Default zurueck, der
    /// Vorlauf fing deshalb von neuem an UND `finishPreroll()` haette
    /// `session.startTime` ein zweites Mal auf "jetzt" gesetzt (die bereits
    /// verstrichene Cap-Zeit waere verschluckt worden).
    /// `session.roundsCompleted` ist `nil` bis zum ALLERERSTEN echten Start
    /// (`finishPreroll`, bei Vorlauf "Aus" `startWithoutPrerollIfNeeded`) - ein
    /// Nicht-nil-Wert beweist also zuverlaessig "diese Session hat schon
    /// begonnen", ganz ohne neues Schema-Feld. Vorlauf wird in diesem
    /// Fall komplett uebersprungen, `roundsCompleted` aus der Session
    /// wiederhergestellt.
    init(session: WorkoutSession) {
        self.session = session
        let isValid = session.modelContext != nil
        guard isValid else {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            return
        }
        // Vorlauf "Aus" auch ohne Marker: Sessions von vor `startWithoutPrerollIfNeeded` haben keinen.
        if session.roundsCompleted != nil || storedPrerollSeconds() == 0 {
            // Audit S6-01: ohne den gespeicherten Stand zaehlten beendete Pausen wieder mit.
            let pause = WorkoutPauseStore.load(sessionStart: session.startTime)
            _pauseOffset = State(initialValue: pause.offset)
            _pauseStart = State(initialValue: pause.since)
        }
        if let existingRounds = session.roundsCompleted {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            _roundsCompleted = State(initialValue: existingRounds)
        } else {
            let stored = storedPrerollSeconds()
            prerollTotal = stored
            _prerollRemaining = State(initialValue: stored)
        }
    }

    /// Audit S6-01: nach jeder Aenderung an `pauseStart`/`pauseOffset` rufen, sonst geht der
    /// Pausenstand mit dem Player verloren.
    private func storePause() {
        WorkoutPauseStore.save(.init(offset: pauseOffset, since: pauseStart), sessionStart: session.startTime)
    }

    private var isSessionStillValid: Bool { session.modelContext != nil }

    /// P8 Stufe-2 (Resume-Isolation): Mitgliedschaft/Reihenfolge/Identität
    /// kommen aus dem eingefrorenen Snapshot dieser Session, aufgelöst
    /// gegen die aktuell noch existierenden Live-Objekte
    /// (`SessionContentResolver`) — eine externe Änderung am Tag seit
    /// Session-Start (Übung hinzugefügt/entfernt/umsortiert) darf weder
    /// die Zirkel-Liste noch die Rundenlogik (`currentExercise`/
    /// `exercises.count`) beeinflussen. Entfernte Übungen (kein Live-
    /// Gegenstück mehr) werden hier stillschweigend ausgelassen — anders
    /// als `ActiveWorkoutView` erzeugt AMRAP keine `ExerciseLog`s pro
    /// Übung, es gibt also keinen "neu loggen"-Fall, der eine sichtbare
    /// Markierung bräuchte.
    private var resolvedExercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)] {
        guard let day = session.liveDay else { return [] }
        switch session.contentSnapshotState {
        case .available(let snapshot):
            return SessionContentResolver.resolve(snapshot: snapshot, liveExercises: day.activeExercises)
                .compactMap { item -> (TrainingDayContentSnapshot.ExerciseEntry, Exercise)? in
                    guard case .live(let entry, let exercise) = item else { return nil }
                    return (entry, exercise)
                }
        case .notCaptured, .unreadable:
            return day.activeExercises
                .sorted { $0.orderIndex < $1.orderIndex }
                .map { (TrainingDayContentSnapshotWriter.snapshotEntry(for: $0), $0) }
        }
    }
    private var exercises: [Exercise] { resolvedExercises.map(\.exercise) }
    private func entry(for exercise: Exercise) -> TrainingDayContentSnapshot.ExerciseEntry {
        resolvedExercises.first { $0.exercise.persistentModelID == exercise.persistentModelID }?.entry
            ?? TrainingDayContentSnapshotWriter.snapshotEntry(for: exercise)
    }
    // Feature (Dauer konfigurierbar): 15 Min. ist der Default, den auch der
    // Stepper in DayEditorView anbietet, wenn `timeCapMinutes` noch nil ist.
    // P8 Stufe-2: snapshot-first — steuert die tatsächliche Timer-Logik, nicht nur die Anzeige.
    private var capSeconds: Int { max(1, (session.contentSnapshotTimeCapMinutes ?? 15)) * 60 }

    /// Live-Activity-Pause-Feature: `session.startTime`, um die Summe aller
    /// bereits beendeten Pausen (`pauseOffset`) nach vorne verschoben - "jetzt
    /// minus effectiveStart" ergibt direkt die verstrichene AKTIVE Zeit, ganz
    /// ohne Pausen. Ersetzt `session.startTime` an jeder Stelle, die bisher
    /// direkt gegen die Wanduhr gerechnet hat (Live-ANZEIGE hier, Live-Activity-
    /// Anker in `syncBackground()`), damit beide dieselbe Rechnung teilen statt
    /// nach einer Pause auseinanderzulaufen.
    private var effectiveStart: Date { session.startTime.addingTimeInterval(pauseOffset) }

    /// Nutzer-Feedback: aus der Wanduhr abgeleitet statt Tick-fuer-Tick
    /// hochgezaehlt - `Timer.publish` pausiert komplett, sobald die App
    /// backgrounded wird (iOS haelt RunLoop-Timer fuer suspendierte Apps
    /// an), ein reiner Akkumulator wuerde die Hintergrund-Sekunden also
    /// stillschweigend verschlucken. `session.startTime` ist ohnehin schon
    /// der um den Vorlauf bereinigte Anker (`finishPreroll()`), also reicht
    /// die Differenz zu `Date()` - waehrend des Vorlaufs selbst (noch kein
    /// echter Start) liefert das 0.
    ///
    /// Live-Activity-Pause-Feature: parametrisiert wie `EMOMPlayerView.
    /// totalElapsedSeconds(at:)`, damit `TimelineView` unten dieselbe Formel
    /// mit `context.date` aufrufen kann - EINE Quelle der Wahrheit statt
    /// zweier parallel berechneter Werte (vorher rechnete die TimelineView
    /// `liveElapsed` komplett eigenstaendig, ohne je die Pause zu sehen).
    /// Waehrend einer laufenden Pause (`pauseStart` != nil) wird `pauseStart`
    /// selbst statt `now` eingesetzt - das friert den Rueckgabewert exakt auf
    /// dem Stand ein, den er beim Start der Pause hatte, unabhaengig davon wie
    /// viel reale Zeit seither vergangen ist.
    private func elapsedSeconds(at now: Date) -> Int {
        guard prerollRemaining == 0 else { return 0 }
        let effective = pauseStart ?? now
        return max(0, Int(effective.timeIntervalSince(effectiveStart)))
    }
    private var elapsedSeconds: Int { elapsedSeconds(at: Date()) }

    private var roundsContextText: String {
        let suffix = roundsCompleted == 1 ? "one" : "other"
        let key = String.LocalizationValue(stringLiteral: "timedWorkout.amrap.rounds.\(suffix)")
        let roundsPart = String(localized: key, bundle: .module)
            .replacingOccurrences(of: "%lld", with: "\(roundsCompleted)")
        guard partialReps > 0 else { return roundsPart.uppercased(with: .current) }
        let repsPart = "\(partialReps) " + String(localized: "unit.reps.short", bundle: .module)
        return (roundsPart + " + " + repsPart).uppercased(with: .current)
    }

    /// Faellt auf die erste Uebung zurueck, wenn `partialRepsExerciseID`
    /// noch nicht gesetzt ist (kann nur der Fall sein, bevor `finishBar`
    /// je gerendert wurde) oder auf eine inzwischen entfernte Uebung
    /// zeigt.
    private var partialRepsExercise: Exercise? {
        if let partialRepsExerciseID, let match = exercises.first(where: { $0.persistentModelID == partialRepsExerciseID }) {
            return match
        }
        return exercises.first
    }

    var body: some View {
        if isSessionStillValid {
            validBody
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private var validBody: some View {
        // `exercises` re-invokes SessionContentResolver.resolve(...)
        // on every access; the ForEach below additionally re-read
        // `exercises.count` inside its own row closure (N+1 re-walks for N
        // exercises). Snapshot once, matching the pattern ActiveWorkoutView
        // already uses for the same resolver call.
        let exercises = self.exercises
        return VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: "AMRAP",
                title: session.displayDayName,
                onBack: { dismiss() },
                actions: [sessionMenuAction]
            )

            VStack(alignment: .leading, spacing: 18) {
                if prerollRemaining > 0 {
                    timedWorkoutPrerollCard(remaining: prerollRemaining, total: prerollTotal)
                    timedWorkoutPrerollExerciseList(exercises)
                } else {
                    // README 2.26 (Nutzer-Feedback): dritte Kapsel "LÄUFT" -
                    // eine stehende Uhr war von einer laufenden nicht zu
                    // unterscheiden, waehrend der Vorlauf mit "STARTET GLEICH"
                    // (timedWorkoutPrerollCard) schon einen Zustandshinweis
                    // trug. Nur solange die Session noch wirklich laeuft -
                    // nach `isFinished` steht die Uhr echt (Deckel erreicht,
                    // `finishBar` wartet auf die letzte Wiederholungs-Eingabe
                    // + "Speichern"), "LÄUFT" waere dann selbst die
                    // Falschmeldung.
                    DeltiqContextRow(
                        (isFinished ? [] : [DeltiqContextItem(String(localized: pauseStart != nil ? "timedWorkout.enduranceIntervals.paused" : "timedWorkout.running.label", bundle: .module), style: .accent)]) + [
                        DeltiqContextItem(roundsContextText, style: .accent),
                        DeltiqContextItem(
                            String(format: String(localized: "timedWorkout.amrap.capContext", bundle: .module), (session.contentSnapshotTimeCapMinutes ?? 15)).uppercased(with: .current),
                            style: .neutral
                        )
                    ])

                    // README 2.26 (Nutzer-Feedback): Uhr, Leiste und
                    // Verstrichen-Zeile bekommen ihren Takt jetzt von
                    // `TimelineView` statt von einem erzwungenen State-
                    // Schreiben pro Tick (siehe Kommentar bei `tick` oben) -
                    // der Zeitpunkt ist eine sichtbare Eingabe (`context.date`),
                    // kein Nebeneffekt, und es gibt keine Combine-Anmeldung
                    // mehr, die vorzeitig abreissen kann.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let liveElapsed = elapsedSeconds(at: context.date)
                        DeltiqCard(accentEdge: true) {
                            VStack(spacing: 8) {
                                Text(PaceCalculator.formatDuration(max(0, capSeconds - liveElapsed)))
                                    .font(.system(size: 64, weight: .heavy))
                                    .fitnessNumberStyle()
                                    .foregroundStyle(Color.primary)
                                ProgressView(value: Double(min(liveElapsed, capSeconds)), total: Double(capSeconds))
                                    .tint(Color.deltiqOrange)
                                Text(
                                    String(
                                        format: String(localized: "timedWorkout.elapsed", bundle: .module),
                                        // README 2.26 (Kleinigkeit): "—" ist fuer
                                        // einen FEHLENDEN Wert richtig, fuer eine
                                        // echte Null falsch - gleiche Unterscheidung
                                        // wie die Pausen-Zeile in ExerciseCard.swift
                                        // (`restSeconds == 0`). Aufrufstelle
                                        // entscheidet, nicht `PaceCalculator`.
                                        liveElapsed > 0 ? PaceCalculator.formatDuration(liveElapsed) : "0:00"
                                    )
                                )
                                .font(.system(size: 12))
                                .foregroundStyle(Color.Deltiq.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    DeltiqSection {
                        ForEach(Array(exercises.enumerated()), id: \.element.persistentModelID) { index, exercise in
                            DeltiqRow(
                                label: exercise.displayName,
                                value: timedFormatTargetLabel(repsMin: entry(for: exercise).repsMin, isTimeBased: entry(for: exercise).isTimeBased),
                                showsDivider: index != exercises.count - 1
                            )
                        }
                        timedWorkoutHintRow(String(localized: "timedWorkout.amrap.circuitHint", bundle: .module))
                    }
                }
            }
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) also disables the swipe-back
        // gesture; re-enable it. See deltiqSwipeBackEnabled() in Theme.swift.
        .deltiqSwipeBackEnabled()
        .onAppear {
            guard !hasSaved else { return }
            relayBridge.start()
            if prerollRemaining > 0 {
                playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                background.beginPreroll(soundEnabled: timerSoundEnabled)
            } else {
                startWithoutPrerollIfNeeded()
                startBackground()
            }
        }
        // Muss in JEDEM Ausstiegspfad laufen (Speichern, Verwerfen, Zurueck-Chevron):
        // sonst laeuft das stille Audio weiter und die Live Activity bleibt stehen.
        // Ausnahme Tab-Wechsel: Der Player lebt dann weiter (Uhr, Toene, Zaehlung) und
        // der Lauf geht unveraendert weiter - Plan ist der Tab des Workout-Stapels, ein
        // anderer Tab bedeutet "weggeschaltet", nicht "verlassen". Speichern (Summary
        // ueberdeckt den Player) und Pop passieren dagegen immer auf dem Plan-Tab.
        .onDisappear {
            guard navigation.selectedTab == .plan else { return }
            background.end()
            relayBridge.stop()
        }
        // Live-Activity-Pause-Feature (Review-Fix 3): `.onReceive` statt eines
        // rohen `.task {}` - ueberlebt einen Tab-Wechsel wie der bestehende
        // `tick`-Timer (siehe `WorkoutIntentRelayBridge`-Doku).
        .onReceive(relayBridge.commands) { cmd in
            handleIntentCommand(cmd)
        }
        .onReceive(tick) { _ in
            guard !hasSaved else { return }
            if prerollRemaining > 0 {
                prerollRemaining -= 1
                if prerollRemaining == 0 {
                    finishPreroll()
                } else {
                    playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                }
                return
            }
            // Live-Activity-Pause-Feature: waehrend der Pause steht die Uhr -
            // kein Deckel-/Warn-Check, kein Resend. `elapsedSeconds` friert zwar
            // schon selbst ein, aber ohne diesen Guard liefe `syncBackground()`
            // trotzdem jede Sekunde unnoetig mit.
            guard pauseStart == nil else { return }
            guard !isFinished else { return }
            checkLastMinuteWarning()
            checkCapReached()
            syncBackground()
        }
        // Nutzer-Feedback: sobald die App wieder aktiv wird, sofort pruefen
        // statt bis zum naechsten Tick zu warten - `elapsedSeconds` selbst
        // ist schon korrekt (Wanduhr-basiert), es geht nur darum, `isFinished`
        // nicht erst mit bis zu 1s Verzoegerung nachzuziehen.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, !hasSaved else { return }
            // Live-Activity-Pause-Feature: die Checks bleiben waehrend der
            // Pause aus (sie koennten sonst faelschlich "fertig" auswerten,
            // siehe `onReceive(tick)`) - der Resend selbst bleibt aber immer
            // noetig, damit eine evtl. im Hintergrund gescheiterte Live
            // Activity korrekt den eingefrorenen Stand nachholt.
            if pauseStart == nil {
                checkLastMinuteWarning()
                checkCapReached()
            }
            syncBackground(resend: true)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if pauseStart != nil {
                    TimedWorkoutPausedBanner { handleIntentCommand(.resume) }
                }
                if prerollRemaining > 0 {
                    timedWorkoutPrerollStartBar { finishPreroll() }
                } else if isFinished {
                    finishBar
                } else {
                    roundBar
                }
            }
        }
        .confirmationDialog(
            String(localized: "timedWorkout.discard.confirmTitle", bundle: .module),
            isPresented: $showingDiscardConfirm,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if !discardTimedSession(session, modelContext: modelContext, dismiss: dismiss) {
                    showTimedWorkoutSaveErrorToast($saveErrorMessage)
                }
            } label: {
                Text("timedWorkout.discard.confirmButton", bundle: .module)
            }
        }
        .overlay(alignment: .bottom) {
            timedWorkoutSaveErrorOverlay(saveErrorMessage)
        }
    }

    private var sessionMenuAction: DeltiqHeaderAction {
        DeltiqHeaderAction(systemImage: "ellipsis", accessibilityLabel: String(localized: "common.moreOptions", bundle: .module), menu: {
            Button {
                saveNow()
            } label: {
                Label {
                    Text("timedWorkout.finish.save", bundle: .module)
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
            }
            Button(role: .destructive) {
                showingDiscardConfirm = true
            } label: {
                Label {
                    Text("timedWorkout.discard.menu", bundle: .module)
                } icon: {
                    Image(systemName: "xmark.circle")
                }
            }
        })
    }

    /// Gemeinsamer Speicherpfad fuer den Menue-Eintrag UND den Knopf in
    /// `finishBar` — `completedTarget` spiegelt exakt, ob `isFinished` zum
    /// Zeitpunkt des Aufrufs schon (regulaer, Deckel erreicht) oder noch
    /// nicht (vorzeitig ueber das Menue) erreicht war. Das Menue bleibt
    /// bewusst der ungefragte Sofort-Pfad ("ohne Rueckfrage", README 2.10/
    /// 19e) - `partialReps`/`partialRepsExerciseID` haben dort noch ihren
    /// Default (0/nil), weil `finishBar` in diesem Pfad nie sichtbar wird.
    private func saveNow() {
        // Audit-Fix Modul 20: das Menu ist auch waehrend des Vorlaufs aktiv,
        // finishPreroll() hat den echten Start dann aber noch nicht gesetzt.
        guard prerollRemaining == 0 else { return }
        guard !hasSaved else { return }
        session.roundsCompleted = roundsCompleted
        session.partialReps = partialReps
        session.partialRepsExerciseName = partialReps > 0 ? partialRepsExercise?.displayName : nil
        session.partialRepsExerciseIndex = partialReps > 0 ? partialRepsExercise?.orderIndex : nil
        session.completedTarget = isFinished
        session.timeFormatSnapshot = .amrap
        let paused = pauseOffset + (pauseStart.map { Date().timeIntervalSince($0) } ?? 0)
        if !finishTimedSession(
            session, modelContext: modelContext, healthKit: healthKit,
            prNotifications: prNotifications, navigation: navigation,
            prCelebrationsEnabled: prCelebrationsEnabled,
            pausedSeconds: paused,
            // Review TR1-02: die Dauer endet mit dem Lauf, nicht beim Tipp auf "Speichern".
            endTime: PlayerTiming.runEnd(
                start: session.startTime, pausedSeconds: paused, activeLimit: capSeconds
            )
        ) {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        } else {
            hasSaved = true
        }
    }

    /// README 2.15/23b-23c: Uebergang von Vorlauf in den echten Lauf - egal
    /// ob durch Ablauf des Countdowns oder "Jetzt starten". Setzt `startTime`
    /// neu auf jetzt, sonst zaehlten die Vorlauf-Sekunden in Dauer/HealthKit
    /// mit (`finishTimedSession` liest `session.startTime`). Laeuft nur beim
    /// ALLERERSTEN echten Start (ein Resume ueberspringt den Vorlauf
    /// komplett, siehe `init`) - `session.roundsCompleted = 0` markiert hier
    /// zuverlaessig "diese Session hat jetzt begonnen", der Wert war bis
    /// hierher `nil`.
    private func finishPreroll() {
        prerollRemaining = 0
        finishTimedWorkoutPreroll(
            session: session, modelContext: modelContext, timerSoundEnabled: timerSoundEnabled,
            saveErrorMessage: $saveErrorMessage,
            markStarted: { session.roundsCompleted = 0 },
            afterSave: { startBackground() }
        )
    }

    private func startWithoutPrerollIfNeeded() {
        guard session.roundsCompleted == nil else { return }
        storeTimedWorkoutStartMarker(
            modelContext: modelContext, saveErrorMessage: $saveErrorMessage,
            markStarted: { session.roundsCompleted = 0 }
        )
    }

    /// Hintergrund-Lauf (stilles Audio + Live Activity) starten bzw. beim
    /// Wiederaufnehmen ("Training fortsetzen") wieder aufnehmen - erst, wenn die Uhr
    /// laeuft: `session.startTime` ist erst nach dem Vorlauf der Anker.
    private func startBackground() {
        background.begin(for: session, format: .amrap, soundEnabled: timerSoundEnabled)
        syncBackground()
    }

    /// Billig genug fuer jeden Tick: `TimedLiveContent` ist bei unveraendertem
    /// Zustand gleich, dann geht nichts an die Live Activity.
    ///
    /// Live-Activity-Pause-Feature: `handleIntentCommand(.pause)` laesst sich
    /// nur anstossen, solange `!isFinished` gilt (siehe dort) - fuer AMRAP gibt
    /// es keinen In-App-Pfad, der `isFinished` waehrend einer laufenden Pause
    /// doch noch setzen koennte (`checkCapReached()` ist in `onReceive(tick)`/
    /// `onChange(scenePhase)` selbst pausen-gegated), `pauseStart` und
    /// `isFinished` schliessen sich hier also gegenseitig aus - anders als bei
    /// `ForTimePlayerView.toggleRound()`, das auch waehrend einer Pause
    /// abschliessen kann (dortiger Kommentar).
    private func syncBackground(resend: Bool = false) {
        if pauseStart != nil {
            background.sync(
                TimedLiveContent(
                    phase: .paused,
                    clock: .frozen(seconds: max(0, capSeconds - elapsedSeconds)),
                    runStart: session.startTime,
                    runEnd: effectiveStart.addingTimeInterval(TimeInterval(capSeconds)),
                    counter: roundsCompleted
                ),
                resend: resend,
                pausedSince: pauseStart
            )
            return
        }
        background.sync(
            TimedLiveContent.amrap(
                anchor: effectiveStart,
                capSeconds: capSeconds,
                roundsCompleted: roundsCompleted,
                now: Date()
            ),
            resend: resend
        )
    }

    /// Live-Activity-Pause-Feature: einziger Empfaenger von
    /// `WorkoutIntentRelay`-Kommandos (siehe `.task` oben). `.pause`/`.resume`
    /// spiegeln sich 1:1 in `EMOMPlayerView`/`ForTimePlayerView`/
    /// `CircuitPlayerView` - gemeinsamer Code waere hier eine Abstraktion ueber
    /// vier formatspezifische `syncBackground()`-Implementierungen, die sich
    /// nicht lohnt (siehe Datei-Kopfkommentar zu "kein gemeinsamer Code" beim
    /// Hintergrund-Start).
    @MainActor
    private func handleIntentCommand(_ cmd: WorkoutIntentRelay.Command) {
        guard !hasSaved else { return }
        switch cmd {
        case .pause:
            // Waehrend des Vorlaufs gibt es noch keinen `session.startTime`-
            // Lauf, der pausiert werden koennte; nach `isFinished` zeigt
            // `finishBar` schon die Wiederholungs-Erfassung - ein Pause-Button
            // sollte dort laut Widget-Design (Task 4) gar nicht mehr erscheinen.
            guard pauseStart == nil, prerollRemaining == 0, !isFinished else { return }
            pauseStart = Date()
            storePause()
            syncBackground()
        case .resume:
            guard let start = pauseStart else { return }
            pauseOffset += Date().timeIntervalSince(start)
            pauseStart = nil
            storePause()
            syncBackground()
        case .skipPhase:
            break   // Kein Phasenwechsel bei AMRAP - nur der Zirkel-Player kennt das.
        }
    }

    /// Nutzer-Feedback: `elapsedSeconds` ist Wanduhr-basiert, prueft sich
    /// also von selbst korrekt nach - dieser Check muss nur EXISTIEREN,
    /// nicht selbst die Zeit fortschreiben. Gerufen vom Tick (Normalfall,
    /// waehrend die App vorne ist) UND vom Ruecksprung aus dem Hintergrund
    /// (damit der Deckel-Ablauf nicht erst mit Verzoegerung ankommt).
    /// Nutzer-Feedback (13. August, zweite Runde): speichert nicht mehr
    /// automatisch - der Deckel kann mitten in einer Runde erreicht werden,
    /// die angebrochene Runde verdient noch einen Wert, bevor die Session
    /// tatsaechlich abgeschlossen wird (`finishBar` uebernimmt das, inkl.
    /// eigenem "Speichern"-Knopf, der `saveNow()` ruft). Vorbelegung von
    /// `partialRepsExerciseID` auf die erste Uebung passiert genau hier,
    /// nicht schon im `init` - erst ab jetzt gibt es ueberhaupt eine Stelle,
    /// die den Wert liest (`partialRepsExercise`/`finishBar`).
    private func checkCapReached() {
        guard !isFinished, elapsedSeconds >= capSeconds else { return }
        isFinished = true
        partialRepsExerciseID = exercises.first?.persistentModelID
        // Review TR1-06: wer erst spaeter zurueckkehrt, bekommt kein nachgeholtes Signal.
        if PlayerTiming.isSignalDue(overshootSeconds: elapsedSeconds - capSeconds) {
            DeltiqHaptics.timerNotify(.success)
        }
        // Das Signal bei gesperrtem Bildschirm: ohne den Ton kaeme die App
        // ueber das Ende nur per Haptik (im Hintergrund wirkungslos) davon.
        playTimeUpTone(overshootSeconds: elapsedSeconds - capSeconds, enabled: timerSoundEnabled)
        syncBackground()
    }

    /// Feature (Nutzerwunsch): akustischer + haptischer Hinweis beim Eintritt
    /// in die letzte Minute vor Ablauf des Zeit-Caps. Wanduhr-basiert wie
    /// `checkCapReached()` (kein Pro-Tick-Akkumulator) und aus demselben
    /// Grund an ZWEI Stellen gerufen (Tick UND Ruecksprung aus dem
    /// Hintergrund) - sonst wuerde ein Hintergrund-Ausflug, der die
    /// 60-Sekunden-Marke ueberspringt, den Hinweis nie ausloesen.
    /// `remaining > 0` schliesst den Fall aus, dass die App erst NACH
    /// Ablauf des Caps wieder aktiv wird - dann hat `checkCapReached()`
    /// bereits das eigentliche Fertig-Signal uebernommen, ein nachtraeglicher
    /// "eine Minute uebrig"-Hinweis waere falsch.
    private func checkLastMinuteWarning() {
        let remaining = capSeconds - elapsedSeconds
        guard !hasFiredLastMinuteWarning, !isFinished, remaining > 0, remaining <= 60 else { return }
        hasFiredLastMinuteWarning = true
        if timerSoundEnabled {
            // Gleicher lange Ton wie EMOMs Minutenwechsel (`resyncMinuteState`)
            // - im bestehenden Klang-Vokabular dieser App steht er fuer
            // "eine Zeit-Schwelle wurde ueberschritten", nicht nur fuer GO.
            TimerSoundPlayer.shared.playLong()
        }
        DeltiqHaptics.timerNotify(.warning)
    }

    /// `session.roundsCompleted` wird jetzt bei
    /// JEDER Runde mitgeschrieben, nicht erst bei `saveNow()` - sonst wuerde
    /// ein "Training fortsetzen" zwischen zwei Runden wieder auf den zuletzt
    /// GESPEICHERTEN Stand zurueckfallen statt auf den zuletzt GEZAEHLTEN.
    /// TestingBot-Regressionscheck (Block B, Deltiq-Abnahme): der
    /// vorherige Kommentar hier loeste nur das Problem "Training
    /// fortsetzen faellt auf den zuletzt GESPEICHERTEN Stand zurueck"
    /// (neue View-Instanz, altes `@State`) — ein echter Kaltstart verliert
    /// den Stand trotzdem, weil nie `context.save()` lief. `init(session:)`
    /// liest `session.roundsCompleted` als Marker "Vorlauf schon
    /// durchlaufen"; ohne Save faellt das nach Neustart auf `nil` zurueck,
    /// der Vorlauf startet faelschlich neu UND die gezaehlte Runde ist weg.
    private func completeRound() {
        roundsCompleted += 1
        session.roundsCompleted = roundsCompleted
        // Wie `finishPreroll()` oben - Fehler sichtbar machen,
        // die bereits gezaehlte Runde aber NICHT zurueckdrehen (der User
        // hat die Runde real geschafft; das waere ein irrefuehrender, nicht
        // ein ehrlicher Rueckbau).
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        DeltiqHaptics.timerNotify(.success)
        syncBackground()
    }

    private var roundBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                VStack(spacing: 2) {
                    Text("\(roundsCompleted)")
                        .font(.system(size: 22, weight: .heavy))
                        .fitnessNumberStyle()
                        .foregroundStyle(Color.primary)
                    Text("timedWorkout.amrap.roundsLabel", bundle: .module)
                        // HIG-Fix (apple-design-Skill-Audit): 10pt lag 1pt unter
                        // Apples iOS-Minimum von 11pt (typography.md).
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
                // Nachtrag 6. August, abends (README 2.9/18e): war 56pt fix,
                // der Knopf daneben bekommt seine Hoehe aus deltiqButtonStyle
                // (.headline + 14pt vertikales Padding ≈ 49pt) - beide standen
                // in der zentrierten HStack 3.5pt versetzt. 49 matcht die
                // tatsaechliche Knopf-Hoehe.
                // Nachtrag 13. August (README 2.34, Nutzer-Feedback): 49pt
                // erfuellt Apples 44pt-Minimum, ist fuer wiederholte, hastige
                // Taps mitten im Satz (ausser Atem, schwitzige/zitternde
                // Finger) knapp bemessen - zumal direkt neben einem gleich
                // hohen, nicht interaktiven Kasten. Beide auf 64pt.
                // deltiqButtonStyle() bleibt unveraendert (jeder andere Knopf
                // haette das Problem sonst mit) - der Rundenknopf baut dessen
                // Optik hier lokal mit expliziter Mindesthoehe nach.
                .frame(width: 76, height: 64)
                .background(Color.Deltiq.fill)
                .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))

                Button {
                    completeRound()
                } label: {
                    Text("timedWorkout.amrap.addRound", bundle: .module)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(Color.deltiqOnOrange)
                        .frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(.plain)
                .background(Color.Deltiq.primaryGradient)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.deltiqOrange.opacity(0.25), radius: 8, x: 0, y: 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }

    /// Nutzer-Feedback (13. August, zweite Runde): letzter Schritt, nachdem
    /// der Deckel erreicht wurde - anders als vor Ticket A NICHT durchgehend
    /// waehrend des Laufs sichtbar (das war der als "fiddly" entfernte
    /// Teil), sondern nur noch hier, einmalig. Uebungs-Picker nur bei einem
    /// Mehr-Uebungs-Zirkel noetig - bei genau einer Uebung (z.B. dem
    /// Ad-Hoc-Zeitformat-Start, README 2.35/43b) steht `partialRepsExercise`
    /// schon ohne jede Auswahl fest.
    private var finishBar: some View {
        VStack(spacing: 10) {
            timedWorkoutHintRow(String(localized: "timedWorkout.amrap.partialReps.hint", bundle: .module))
            if exercises.count > 1 {
                partialRepsExercisePickerRow
            }
            partialRepsStepperRow
            Button {
                saveNow()
            } label: {
                Text("timedWorkout.finish.save", bundle: .module)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }

    /// Wechsel der Uebung setzt `partialReps` zurueck auf 0 - ein
    /// mitgenommener Zaehler vom vorher gewaehlten Ziel waere fuer das neue
    /// Ziel (anderer Wiederholungs-/Sekunden-Deckel) i.d.R. falsch. Gleiches
    /// Verhalten wie der Stations-Wechsel vor Ticket A.
    private var partialRepsExercisePickerRow: some View {
        DeltiqControlRow(label: String(localized: "timedWorkout.amrap.partialReps.exercise", bundle: .module)) {
            Picker(selection: Binding<PersistentIdentifier?>(
                get: { partialRepsExerciseID ?? exercises.first?.persistentModelID },
                set: { newValue in
                    partialRepsExerciseID = newValue
                    partialReps = 0
                }
            )) {
                ForEach(exercises, id: \.persistentModelID) { exercise in
                    Text(exercise.displayName).tag(exercise.persistentModelID as PersistentIdentifier?)
                }
            } label: { EmptyView() }
            .pickerStyle(.menu)
        }
    }

    /// README 2.15/23d (wiederhergestellt): Label traegt den Namen der
    /// gewaehlten Uebung statt eines generischen "Zusaetzliche Wdh." - "7"
    /// allein sagt nicht, ob sieben Liegestuetze oder sieben Kniebeugen.
    /// Stepper-Range an das tatsaechliche Ziel gebunden statt 0...999 - die
    /// volle Wiederholungszahl MUSS man fuer eine komplette Runde sowieso
    /// schaffen, ein offener Zaehler bis 999 suggerierte faelschlich freie
    /// Wahl. Anders als vor Ticket A kein automatisches Vorruecken zur
    /// naechsten Station beim Erreichen des Ziels - die Zeit ist an dieser
    /// Stelle schon abgelaufen, es gibt kein "naechste Station" mehr.
    private var partialRepsStepperRow: some View {
        DeltiqControlRow(
            label: partialRepsExercise?.displayName ?? String(localized: "timedWorkout.amrap.partialReps", bundle: .module),
            showsDivider: false
        ) {
            HStack(spacing: 8) {
                Text(partialRepsValueText)
                    .font(.system(size: 17))
                    .fitnessNumberStyle()
                Stepper(value: $partialReps, in: 0...(partialRepsExercise?.repsMin ?? 999)) {
                    Text("\(partialReps)")
                        .fitnessNumberStyle()
                }
                .labelsHidden()
            }
        }
    }

    private var partialRepsValueText: String {
        guard let partialRepsExercise else { return "\(partialReps)" }
        return "\(partialReps) / \(partialRepsExercise.repsMin)"
    }
}

// MARK: - EMOM

@available(iOS 17.0, macOS 14.0, *)
private struct EMOMPlayerView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation
    @Environment(HealthKitController.self) private var healthKit
    @Environment(PRNotificationCenter.self) private var prNotifications
    @AppStorage("pref_pr_celebrations") private var prCelebrationsEnabled: Bool = true
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    /// Nutzer-Feedback: der Timer muss auch dann korrekt weiterlaufen, wenn
    /// die App im Hintergrund war - siehe `totalElapsedSeconds` unten.
    @Environment(\.scenePhase) private var scenePhase

    @State private var completedMinutes: Set<Int> = []
    /// Review TR1-03: gesetzt, wenn die Zeit schon beim Oeffnen des Players abgelaufen war.
    @State private var minutesSeenBeforeReopening: Int?
    @State private var isFinished = false
    @State private var showingDiscardConfirm = false
    /// Nutzer-Feedback: haelt fest, welche Minute beim LETZTEN Resync
    /// bekannt war - unterscheidet einen echten Live-Uebergang
    /// (`currentMinute` steigt genau um 1 -> langer Ton) von einem
    /// Hintergrund-Aufholsprung (mehrere Minuten auf einmal). Beim
    /// Aufholsprung wird still resynchronisiert statt den Ton nachtraeglich
    /// abzuspielen - das haben die Hintergrund-Notifications schon
    /// uebernommen (siehe `scheduleBackgroundSignals`).
    @State private var lastKnownMinute = 1
    /// Nutzer-Feedback (Verifikation): eine Hintergrund-Notification kann
    /// genau EINE Minutengrenze ueberqueren, waehrend die App kurz
    /// backgrounded war (z.B. Bildschirm gesperrt/entsperrt) - das sieht
    /// fuer `resyncMinuteState()` identisch zu einem normalen Live-Uebergang
    /// aus (`currentMinute == lastKnownMinute + 1`), obwohl iOS den Ton der
    /// Notification bereits abgespielt hat. Ohne dieses Flag wuerde der
    /// lange Ton beim Zurueckkehren ein zweites Mal ausgeloest.
    @State private var wasBackgroundedSinceLastResync = false
    #if DEBUG
    /// Issue #379 P0: steuert das Diagnostik-Export-Sheet (Dreifach-Tipp).
    @State private var _showDiagExport = false
    #endif
    @State private var saveErrorMessage: String?
    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.pauseOffset`/
    /// `.pauseStart` fuer die volle Begruendung - identisches Muster.
    @State private var pauseOffset: TimeInterval = 0
    @State private var pauseStart: Date?
    /// Audit Z4-01: nach dem Speichern liegt die Summary ueber dem Player - Takt, App-Status
    /// und Live-Activity-Knoepfe duerfen dann nichts mehr veraendern.
    @State private var hasSaved = false
    /// Review-Fix 3: siehe `AMRAPPlayerView.relayBridge` - identisches Muster.
    @State private var relayBridge = WorkoutIntentRelayBridge()
    /// Hintergrund-Lauf (stilles Audio + Live Activity), siehe
    /// `TimedWorkoutBackground`. Haengt an der Lebensdauer des Players: Wird er
    /// zerstoert, waehrend er nicht sichtbar ist (anderer Tab, dann App-Reset oder
    /// "Verwerfen & starten"), ruft kein `onDisappear` mehr `end()` - der Deinit des
    /// Handles raeumt dann auf.
    @State private var background = TimedWorkoutBackgroundRun()
    /// README 2.15/23b-23c: Vorlauf-Countdown vor der ersten Minute -
    /// `prerollTotal` ist die Einstellung zum Mount-Zeitpunkt (unveraenderlich
    /// waehrend die View lebt), `prerollRemaining` zaehlt runter. 0
    /// ueberspringt die Phase komplett (Einstellung war deaktiviert).
    @State private var prerollRemaining: Int
    private let prerollTotal: Int
    /// README 2.26: bleibt als `@State`, dient aber nur noch dem Deckel-
    /// Check und den Signaltoenen (`resyncMinuteState`) - die Live-ANZEIGE
    /// haengt seit diesem Fix an `TimelineView` statt an einem erzwungenen
    /// State-Schreiben pro Tick. Ausfuehrliche Begruendung bei derselben
    /// Property in `AMRAPPlayerView`.
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Siehe ausfuehrliche Begruendung bei
    /// `AMRAPPlayerView.init` - identisches Problem ("Training fortsetzen"
    /// erzeugt eine komplett neue View-Instanz fuer dieselbe Session),
    /// identische Loesung. `session.completedMinuteCount` ist `nil` bis zum
    /// allerersten echten Start (`finishPreroll`, bei Vorlauf "Aus"
    /// `startWithoutPrerollIfNeeded`) - ein Nicht-nil-Wert beweist also "schon
    /// gestartet".
    /// Persistiert ist nur die ANZAHL, nicht welche konkreten Minuten
    /// abgehakt wurden - "die ersten N Minuten" rekonstruiert das bei der
    /// ueblichen sequentiellen Abhak-Reihenfolge exakt; bei uebersprungenen
    /// Minuten weicht nur der Haekchen-Zustand DIESER einen Minute
    /// kosmetisch ab, die gespeicherte Gesamtzahl bleibt in jedem Fall
    /// korrekt. `lastKnownMinute` wird auf die AKTUELLE Minute vorbelegt
    /// (statt Default 1), sonst wuerde `resyncMinuteState()` beim ersten
    /// Tick nach dem Resume faelschlich einen Live-Uebergangston abspielen,
    /// wenn genau Minute 2 gerade laeuft.
    init(session: WorkoutSession) {
        self.session = session
        let isValid = session.modelContext != nil
        guard isValid else {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            return
        }
        // Vorlauf "Aus" auch ohne Marker: Sessions von vor `startWithoutPrerollIfNeeded` haben keinen.
        if session.completedMinuteCount != nil || storedPrerollSeconds() == 0 {
            // Audit S6-01: gespeicherte Pausen zaehlen nicht zur laufenden Minute.
            let pause = WorkoutPauseStore.load(sessionStart: session.startTime)
            _pauseOffset = State(initialValue: pause.offset)
            _pauseStart = State(initialValue: pause.since)
            let totalMinutesAtInit = max(1, session.contentSnapshotTimeCapMinutes ?? 12)
            let elapsedAtInit = pause.elapsedSeconds(since: session.startTime)
            _lastKnownMinute = State(initialValue: min(elapsedAtInit / 60 + 1, totalMinutesAtInit))
            // Review TR1-03: dann zaehlt beim Deckel nicht jede Minute als geschafft.
            if session.completedMinuteCount != nil, elapsedAtInit >= totalMinutesAtInit * 60 {
                _minutesSeenBeforeReopening = State(
                    initialValue: WorkoutPauseStore.seenMinutes(sessionStart: session.startTime)
                )
            }
        }
        if let existingCount = session.completedMinuteCount {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            _completedMinutes = State(initialValue: existingCount > 0 ? Set(1...existingCount) : [])
        } else {
            let stored = storedPrerollSeconds()
            prerollTotal = stored
            _prerollRemaining = State(initialValue: stored)
        }
    }

    /// Audit S6-01: nach jeder Aenderung an `pauseStart`/`pauseOffset` rufen, sonst geht der
    /// Pausenstand mit dem Player verloren.
    private func storePause() {
        WorkoutPauseStore.save(.init(offset: pauseOffset, since: pauseStart), sessionStart: session.startTime)
    }

    private var isSessionStillValid: Bool { session.modelContext != nil }

    /// P8 Stufe-2 (Resume-Isolation): siehe `AMRAPPlayerView.resolvedExercises`
    /// für die volle Begründung — hier zusätzlich kritisch, weil
    /// `currentExercise(atMinute:)` über `exercises.count` rotiert: eine
    /// extern geänderte Übungszahl würde sonst verschieben, WELCHE Übung in
    /// welcher Minute dran ist.
    private var resolvedExercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)] {
        guard let day = session.liveDay else { return [] }
        switch session.contentSnapshotState {
        case .available(let snapshot):
            return SessionContentResolver.resolve(snapshot: snapshot, liveExercises: day.activeExercises)
                .compactMap { item -> (TrainingDayContentSnapshot.ExerciseEntry, Exercise)? in
                    guard case .live(let entry, let exercise) = item else { return nil }
                    return (entry, exercise)
                }
        case .notCaptured, .unreadable:
            return day.activeExercises
                .sorted { $0.orderIndex < $1.orderIndex }
                .map { (TrainingDayContentSnapshotWriter.snapshotEntry(for: $0), $0) }
        }
    }
    private var exercises: [Exercise] { resolvedExercises.map(\.exercise) }
    private func entry(for exercise: Exercise) -> TrainingDayContentSnapshot.ExerciseEntry {
        resolvedExercises.first { $0.exercise.persistentModelID == exercise.persistentModelID }?.entry
            ?? TrainingDayContentSnapshotWriter.snapshotEntry(for: exercise)
    }
    // P8 Stufe-2: snapshot-first — steuert die tatsächliche Minuten-/Rotationslogik, nicht nur die Anzeige.
    private var totalMinutes: Int { max(1, session.contentSnapshotTimeCapMinutes ?? 12) }
    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.effectiveStart`.
    private var effectiveStart: Date { session.startTime.addingTimeInterval(pauseOffset) }
    /// Nutzer-Feedback: aus der Wanduhr abgeleitet statt Tick-fuer-Tick
    /// hochgezaehlt - gleiches Muster wie bei AMRAP/Auf Zeit. `Timer.publish`
    /// pausiert komplett im Hintergrund, ein Akkumulator wuerde die
    /// verpassten Sekunden verschlucken.
    private var totalElapsedSeconds: Int {
        totalElapsedSeconds(at: Date())
    }
    /// README 2.26: parametrisierte Fassung, damit `TimelineView` in `body`
    /// dieselbe Formel mit `context.date` statt `Date()` aufrufen kann -
    /// eine einzige Quelle der Wahrheit statt zweier paralleler
    /// Implementierungen. Die unparametrisierte `totalElapsedSeconds`
    /// bleibt fuer alle bestehenden, nicht-visuellen Aufrufstellen
    /// (Deckel-Check, Ton-Logik) unveraendert bestehen.
    ///
    /// Live-Activity-Pause-Feature: `effectiveStart` statt `session.startTime`
    /// als Anker (siehe dort), dazu friert eine laufende Pause (`pauseStart`
    /// != nil) den Rueckgabewert ein - `pauseStart` ersetzt dann `now` in der
    /// Differenz, exakt wie bei `AMRAPPlayerView.elapsedSeconds(at:)`.
    private func totalElapsedSeconds(at now: Date) -> Int {
        guard prerollRemaining == 0 else { return 0 }
        let effective = pauseStart ?? now
        return max(0, Int(effective.timeIntervalSince(effectiveStart)))
    }
    private var currentMinute: Int { currentMinute(elapsed: totalElapsedSeconds) }
    private func currentMinute(elapsed: Int) -> Int {
        min(elapsed / 60 + 1, totalMinutes)
    }
    private var secondsIntoMinute: Int {
        totalElapsedSeconds % 60
    }
    private var isPastCap: Bool {
        totalElapsedSeconds >= totalMinutes * 60
    }
    /// Bei mehr Minuten als Uebungen wiederholt sich der Zirkel (z.B. 2
    /// Uebungen ueber 12 Minuten = 6 Durchgaenge).
    private var currentExercise: Exercise? { currentExercise(atMinute: currentMinute) }
    private func currentExercise(atMinute minute: Int) -> Exercise? {
        guard !exercises.isEmpty else { return nil }
        return exercises[(minute - 1) % exercises.count]
    }
    private var nextExercise: Exercise? { nextExercise(atMinute: currentMinute) }
    private func nextExercise(atMinute minute: Int) -> Exercise? {
        guard !exercises.isEmpty, minute < totalMinutes else { return nil }
        return exercises[minute % exercises.count]
    }
    private var remainingInMinute: Int { remainingInMinute(elapsed: totalElapsedSeconds) }
    private func remainingInMinute(elapsed: Int) -> Int { max(0, 60 - elapsed % 60) }

    var body: some View {
        if isSessionStillValid {
            validBody
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private var validBody: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: "EMOM",
                title: session.displayDayName,
                onBack: { dismiss() },
                actions: [sessionMenuAction]
            )

            VStack(alignment: .leading, spacing: 18) {
                if prerollRemaining > 0 {
                    timedWorkoutPrerollCard(remaining: prerollRemaining, total: prerollTotal)
                    timedWorkoutPrerollExerciseList(exercises)
                } else {
                    // README 2.26 (Nutzer-Feedback): Kontextzeile, Ring und
                    // Naechste-Minute-Zeile bekommen ihren Takt jetzt von
                    // `TimelineView` statt von einem erzwungenen State-
                    // Schreiben pro Tick (siehe Kommentar bei `tick` oben) -
                    // alle drei haengen an derselben Wanduhr-Ablesung
                    // (`context.date`), also EINE gemeinsame `TimelineView`
                    // statt drei getrennter. Dazu dritte Kapsel "LÄUFT" -
                    // eine stehende Uhr war von einer laufenden nicht zu
                    // unterscheiden.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let liveElapsed = totalElapsedSeconds(at: context.date)
                        let liveMinute = currentMinute(elapsed: liveElapsed)
                        let liveRemaining = remainingInMinute(elapsed: liveElapsed)
                        let liveExercise = currentExercise(atMinute: liveMinute)
                        let liveNextExercise = nextExercise(atMinute: liveMinute)

                        // README 2.26 (Nutzer-Feedback): dritte Kapsel "LÄUFT",
                        // solange die Session noch wirklich laeuft - nach
                        // `isFinished` (Deckel erreicht, `finishBar` wartet auf
                        // "Speichern") waere sie selbst die Falschmeldung.
                        DeltiqContextRow(
                            (isFinished ? [] : [DeltiqContextItem(String(localized: pauseStart != nil ? "timedWorkout.enduranceIntervals.paused" : "timedWorkout.running.label", bundle: .module), style: .accent)]) + [
                            DeltiqContextItem(
                                String(format: String(localized: "timedWorkout.emom.completedPill", bundle: .module), completedMinutes.count).uppercased(with: .current),
                                style: .accent
                            ),
                            DeltiqContextItem(
                                String(
                                    format: String(localized: "timedWorkout.emom.minuteContext", bundle: .module),
                                    min(liveMinute, totalMinutes), totalMinutes
                                ).uppercased(with: .current),
                                style: .neutral
                            )
                        ])

                        DeltiqCard(accentEdge: true) {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .stroke(Color.Deltiq.fill, lineWidth: 11)
                                    Circle()
                                        .trim(from: 0, to: CGFloat(liveRemaining) / 60.0)
                                        .stroke(Color.deltiqOrange, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                    VStack(spacing: 2) {
                                        Text("\(liveRemaining)")
                                            .font(.system(size: 56, weight: .heavy))
                                            .fitnessNumberStyle()
                                            .foregroundStyle(Color.primary)
                                        Text("timedWorkout.emom.thisMinute", bundle: .module)
                                            // HIG-Fix (apple-design-Skill-Audit): 10pt
                                            // lag 1pt unter Apples iOS-Minimum von
                                            // 11pt (typography.md).
                                            .font(.system(size: 11, weight: .heavy))
                                            .tracking(1.0)
                                            .foregroundStyle(Color.Deltiq.textSecondary)
                                    }
                                }
                                .frame(width: 200, height: 200)

                                if let liveExercise {
                                    Text(liveExercise.displayName)
                                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                                        .foregroundStyle(Color.primary)
                                        .multilineTextAlignment(.center)
                                    Text(timedFormatTargetLabel(repsMin: entry(for: liveExercise).repsMin, isTimeBased: entry(for: liveExercise).isTimeBased))
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color.deltiqOrangeText)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }

                        if let liveNextExercise {
                            DeltiqSection {
                                DeltiqRow(
                                    label: liveNextExercise.displayName,
                                    subtitle: String(localized: "timedWorkout.emom.nextMinute", bundle: .module),
                                    value: timedFormatTargetLabel(repsMin: entry(for: liveNextExercise).repsMin, isTimeBased: entry(for: liveNextExercise).isTimeBased),
                                    showsDivider: false
                                )
                            }
                        }
                    }
                }
            }
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) also disables the swipe-back
        // gesture; re-enable it. See deltiqSwipeBackEnabled() in Theme.swift.
        .deltiqSwipeBackEnabled()
        .onAppear {
            guard !hasSaved else { return }
            relayBridge.start()
            if prerollRemaining > 0 {
                playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                background.beginPreroll(soundEnabled: timerSoundEnabled)
            } else {
                startWithoutPrerollIfNeeded()
                scheduleBackgroundSignals(audioRunning: startBackground())
            }
        }
        .onDisappear {
            // Muss in JEDEM Ausstiegspfad laufen (Finish, Discard, Zurueck-
            // Chevron) - sonst poppen spaeter Banner fuer eine laengst
            // verlassene Session auf (und das stille Audio liefe weiter).
            // Ausnahme Tab-Wechsel: Der Player lebt dann weiter (Uhr, Toene, Zaehlung)
            // und der Hintergrund-Lauf geht unveraendert weiter - Plan ist der Tab des
            // Workout-Stapels, ein anderer Tab bedeutet "weggeschaltet", nicht
            // "verlassen". Speichern (Summary ueberdeckt den Player) und Pop passieren
            // dagegen immer auf dem Plan-Tab. `end()` raeumt auch die Rueckfall-
            // Benachrichtigungen dieses EMOM ab (Token-geschuetzt: der Abgang eines
            // alten Players loescht nicht die Signale eines neueren Laufs).
            guard navigation.selectedTab == .plan else { return }
            background.end()
            relayBridge.stop()
        }
        // Live-Activity-Pause-Feature (Review-Fix 3): siehe `AMRAPPlayerView`s
        // identisches `.onReceive` statt eines rohen `.task {}`.
        .onReceive(relayBridge.commands) { cmd in
            handleIntentCommand(cmd)
        }
        .onReceive(tick) { _ in
            guard !hasSaved else { return }
            if prerollRemaining > 0 {
                prerollRemaining -= 1
                if prerollRemaining == 0 {
                    finishPreroll()
                } else {
                    playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                }
                return
            }
            // Live-Activity-Pause-Feature: waehrend der Pause steht die Uhr -
            // kein Minutenwechsel-Check, kein Pieps, kein Resend.
            guard pauseStart == nil else { return }
            guard !isFinished else { return }
            #if DEBUG
            // Issue #379 P0: Heartbeat alle 10s statt jede Sekunde - beweist,
            // ob der Tick im Hintergrund wirklich durchlaeuft, ohne den
            // Ringpuffer in einem 15-45min-Lauf zu sprengen.
            if totalElapsedSeconds % 10 == 0 {
                TimedWorkoutBackgroundDiagnostics.recordTick(minute: currentMinute, isPastCap: isPastCap)
            }
            #endif
            // Zehn Signaltoene ab 0:10 (Nutzerwunsch, vorher nur die letzten
            // drei) - kuendigt den bevorstehenden Minutenwechsel deutlich
            // frueher an, Blick bleibt auf der Hantel.
            if timerSoundEnabled, (1...10).contains(remainingInMinute) {
                TimerSoundPlayer.shared.playShort()
            }
            resyncMinuteState()
            syncBackground()
        }
        // Nutzer-Feedback: sofortige Pruefung beim Ruecksprung aus dem
        // Hintergrund statt bis zum naechsten Tick zu warten - gleiches
        // Muster wie bei AMRAP/Auf Zeit. Verifikation (Workflow): der
        // Uebergang IN den Hintergrund wird jetzt ebenfalls erfasst, damit
        // `resyncMinuteState()` einen genau-eine-Minute-Sprung waehrend eines
        // kurzen Hintergrund-Ausflugs nicht mit einem echten Live-Uebergang
        // verwechselt (siehe `wasBackgroundedSinceLastResync`).
        .onChange(of: scenePhase) { _, newPhase in
            guard !hasSaved else { return }
            if newPhase == .background {
                // Nur ohne Hintergrund-Audio kann eine Benachrichtigung den Ton schon
                // gespielt haben - mit Audio gibt es keine, und der naechste Tick spielt
                // den Ton selbst (sonst ginge ein Minutenwechsel in dieser Sekunde stumm
                // verloren).
                wasBackgroundedSinceLastResync = !TimedWorkoutBackground.shared.isAudioRunning
                return
            }
            guard newPhase == .active else { return }
            // Live-Activity-Pause-Feature: wie bei AMRAP - der Resync bleibt
            // waehrend der Pause aus, der Resend laeuft trotzdem immer.
            if pauseStart == nil {
                resyncMinuteState()
            }
            syncBackground(resend: true)
        }
        #if DEBUG
        // Issue #379 P0: Export laeuft jetzt ueber einen Menue-Eintrag in
        // sessionMenuAction (siehe unten) statt per Dreifach-Tipp - der war
        // an dieser ScrollView-Ansicht (.deltiqScreen()) nie zuverlaessig
        // erkennbar (Scroll-Gesten-Konflikt mit der Mehrfach-Tipp-Erkennung).
        .sheet(isPresented: $_showDiagExport) {
            if let url = TimedWorkoutBackgroundDiagnostics.diagnosticsFileURL {
                ShareLink(item: url, subject: Text("Issue #379 Diagnostics")) {
                    Label("Diagnostik exportieren", systemImage: "square.and.arrow.up")
                        .padding()
                }
            }
        }
        #endif
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if pauseStart != nil {
                    TimedWorkoutPausedBanner { handleIntentCommand(.resume) }
                }
                if prerollRemaining > 0 {
                    timedWorkoutPrerollStartBar { finishPreroll() }
                } else if isFinished {
                    finishBar
                } else {
                    doneBar
                }
            }
        }
        .confirmationDialog(
            String(localized: "timedWorkout.discard.confirmTitle", bundle: .module),
            isPresented: $showingDiscardConfirm,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if !discardTimedSession(session, modelContext: modelContext, dismiss: dismiss) {
                    showTimedWorkoutSaveErrorToast($saveErrorMessage)
                }
            } label: {
                Text("timedWorkout.discard.confirmButton", bundle: .module)
            }
        }
        .overlay(alignment: .bottom) {
            timedWorkoutSaveErrorOverlay(saveErrorMessage)
        }
    }

    private var sessionMenuAction: DeltiqHeaderAction {
        DeltiqHeaderAction(systemImage: "ellipsis", accessibilityLabel: String(localized: "common.moreOptions", bundle: .module), menu: {
            Button {
                saveNow()
            } label: {
                Label {
                    Text("timedWorkout.finish.save", bundle: .module)
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
            }
            Button(role: .destructive) {
                showingDiscardConfirm = true
            } label: {
                Label {
                    Text("timedWorkout.discard.menu", bundle: .module)
                } icon: {
                    Image(systemName: "xmark.circle")
                }
            }
            #if DEBUG
            // Issue #379 P0: zuverlaessiger Export-Trigger - ein echter
            // Button ausserhalb der ScrollView, statt der fruehereren
            // Dreifach-Tipp-Geste, die hier nie sicher ankam.
            Button {
                TimedWorkoutBackgroundDiagnostics.triggerExport()
                _showDiagExport = true
            } label: {
                Label {
                    Text(verbatim: "Diagnostik exportieren (#379)")
                } icon: {
                    Image(systemName: "ladybug")
                }
            }
            #endif
        })
    }

    /// Gemeinsamer Speicherpfad fuer den Menue-Eintrag UND den Knopf in
    /// `finishBar` — `completedTarget` spiegelt exakt, ob `isFinished` zum
    /// Zeitpunkt des Tippens schon (regulaer, Minuten schon auf
    /// `Set(1...totalMinutes)` aufgefuellt) oder noch nicht (vorzeitig)
    /// erreicht war.
    private func saveNow() {
        // Audit-Fix Modul 20: das Menu ist auch waehrend des Vorlaufs aktiv,
        // finishPreroll() hat den echten Start dann aber noch nicht gesetzt.
        guard prerollRemaining == 0 else { return }
        guard !hasSaved else { return }
        session.completedMinuteCount = completedMinutes.count
        session.completedTarget = isFinished && completedMinutes.count >= totalMinutes
        session.timeFormatSnapshot = .emom
        let paused = pauseOffset + (pauseStart.map { Date().timeIntervalSince($0) } ?? 0)
        if !finishTimedSession(
            session, modelContext: modelContext, healthKit: healthKit,
            prNotifications: prNotifications, navigation: navigation,
            prCelebrationsEnabled: prCelebrationsEnabled,
            pausedSeconds: paused,
            // Review TR1-02: die Dauer endet mit dem Lauf, nicht beim Tipp auf "Speichern".
            endTime: PlayerTiming.runEnd(
                start: session.startTime, pausedSeconds: paused, activeLimit: totalMinutes * 60
            )
        ) {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        } else {
            hasSaved = true
        }
    }

    /// README 2.15/23b-23c: Uebergang von Vorlauf in den echten Lauf - egal
    /// ob durch Ablauf des Countdowns oder "Jetzt starten". Setzt `startTime`
    /// neu auf jetzt (sonst zaehlten die Vorlauf-Sekunden in Dauer/HealthKit
    /// mit) und stoesst die Hintergrund-Signale erst JETZT an, nicht schon
    /// beim Mount - sonst waeren sie um die Vorlauf-Laenge zu frueh. Laeuft
    /// nur beim ALLERERSTEN echten Start (ein Resume ueberspringt den
    /// Vorlauf komplett, siehe `init`) - `session.completedMinuteCount = 0`
    /// markiert hier zuverlaessig "diese Session hat jetzt begonnen".
    private func finishPreroll() {
        prerollRemaining = 0
        finishTimedWorkoutPreroll(
            session: session, modelContext: modelContext, timerSoundEnabled: timerSoundEnabled,
            saveErrorMessage: $saveErrorMessage,
            markStarted: { session.completedMinuteCount = 0 },
            afterSave: { scheduleBackgroundSignals(audioRunning: startBackground()) }
        )
    }

    private func startWithoutPrerollIfNeeded() {
        guard session.completedMinuteCount == nil else { return }
        storeTimedWorkoutStartMarker(
            modelContext: modelContext, saveErrorMessage: $saveErrorMessage,
            markStarted: { session.completedMinuteCount = 0 }
        )
    }

    /// Hintergrund-Lauf (stilles Audio + Live Activity) starten bzw. beim
    /// Wiederaufnehmen ("Training fortsetzen") wieder aufnehmen - erst, wenn die Uhr
    /// laeuft: `session.startTime` ist erst nach dem Vorlauf der Anker. Gibt zurueck,
    /// ob das Hintergrund-Audio laeuft (siehe `scheduleBackgroundSignals`).
    @discardableResult
    private func startBackground() -> Bool {
        background.begin(for: session, format: .emom, soundEnabled: timerSoundEnabled)
        syncBackground()
        return TimedWorkoutBackground.shared.isAudioRunning
    }

    /// Billig genug fuer jeden Tick: `TimedLiveContent` ist innerhalb einer Minute
    /// gleich, nur der Minutenwechsel schickt ein Update an die Live Activity.
    ///
    /// Live-Activity-Pause-Feature: `currentMinute`/`remainingInMinute` lesen
    /// beide bereits `totalElapsedSeconds` (ohne Argument), das selbst schon
    /// pausen-bewusst ist (siehe dort) - sie frieren also von selbst mit ein,
    /// ohne hier eine zweite Berechnung zu brauchen. `counterTotal` MUSS
    /// mitgeschickt werden: `TimedWorkoutBackground.texts(for:content:)` liest
    /// `counterTotal ?? counter` fuer den "Minute X / Y"-Text - ohne das wuerde
    /// die Live Activity waehrend der Pause faelschlich "X / X" zeigen.
    private func syncBackground(resend: Bool = false) {
        if pauseStart != nil {
            background.sync(
                TimedLiveContent(
                    phase: .paused,
                    clock: .frozen(seconds: remainingInMinute),
                    runStart: session.startTime,
                    runEnd: effectiveStart.addingTimeInterval(TimeInterval(totalMinutes * 60)),
                    counter: currentMinute,
                    counterTotal: totalMinutes,
                    // Review TR1-14: auch pausiert steht da, welche Uebung dran ist.
                    currentExercise: currentExercise?.displayName
                ),
                resend: resend,
                pausedSince: pauseStart
            )
            return
        }
        background.sync(
            TimedLiveContent.emom(
                anchor: effectiveStart,
                totalMinutes: totalMinutes,
                exerciseNames: exercises.map(\.displayName),
                now: Date()
            ),
            resend: resend
        )
    }

    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.handleIntentCommand`
    /// fuer das Grundmuster. EMOM-Besonderheit: `.pause`/`.resume` muessen
    /// zusaetzlich die vorausgeplanten Minuten-Benachrichtigungen (siehe
    /// `scheduleBackgroundSignals`) anfassen - deren Zeitplan haengt am
    /// Sekunden-Offset seit Lauf-Start und wird durch eine Pause falsch, wenn
    /// kein Hintergrund-Audio laeuft (der einzige Fall, in dem sie ueberhaupt
    /// aktiv sind). `.pause` raeumt sie ab (sonst feuert waehrend der Pause
    /// noch der alte, jetzt falsche Plan), `.resume` plant sie mit dem neuen,
    /// pausenbereinigten `totalElapsedSeconds` neu - `scheduleBackgroundSignals`
    /// ruft intern selbst `cancelEMOMSignals()` vor dem Neuplanen auf und ist
    /// bei laufendem Hintergrund-Audio / deaktiviertem Ton ohnehin ein No-op.
    @MainActor
    private func handleIntentCommand(_ cmd: WorkoutIntentRelay.Command) {
        guard !hasSaved else { return }
        switch cmd {
        case .pause:
            guard pauseStart == nil, prerollRemaining == 0, !isFinished else { return }
            pauseStart = Date()
            storePause()
            Task { await ReminderScheduler.cancelEMOMSignals() }
            syncBackground()
        case .resume:
            guard let start = pauseStart else { return }
            pauseOffset += Date().timeIntervalSince(start)
            pauseStart = nil
            storePause()
            // Erst `syncBackground()`: Startet ein angehaltenes Audio wieder, braucht es keine Mitteilungen.
            syncBackground()
            scheduleBackgroundSignals(audioRunning: TimedWorkoutBackground.shared.isAudioRunning)
        case .skipPhase:
            break   // Kein Phasenwechsel bei EMOM - nur der Zirkel-Player kennt das.
        }
    }

    /// README 2.9 Phase 4: Alle Minutentrigger im Voraus planen, nicht erst
    /// reaktiv beim Minutenwechsel - `Timer.publish` oben pausiert sobald
    /// die App backgrounded wird, es gibt also keine Gelegenheit mehr,
    /// waehrend des Trainings nachzuplanen. Gated ueber denselben Pref wie
    /// der In-App-Ton (wer den ausgeschaltet hat, will vermutlich auch
    /// keine Notification-Toene). Laeuft entweder direkt beim Mount (kein
    /// Vorlauf eingestellt) oder beim Uebergang aus dem Vorlauf
    /// (`finishPreroll`) - nie beides, da sich die beiden Aufrufstellen
    /// gegenseitig ausschliessen (`prerollRemaining == 0` beim Mount
    /// bedeutet, dass der Vorlauf-Zweig in `onReceive` nie greift). Der Mount
    /// kommt allerdings auch bei jeder Rueckkehr auf den Tab: dann plant dieser Aufruf
    /// mitten im Lauf neu - siehe `elapsedSeconds` unten.
    /// Laeuft das Hintergrund-Audio (`audioRunning`, Einstellung "Im Hintergrund
    /// weiterlaufen"), spielt die App die Toene selbst weiter - Benachrichtigungen
    /// kaemen dann zusaetzlich und jeder Minutenwechsel klaenge doppelt. Sie bleiben
    /// der Rueckfall fuer ausgeschaltetes oder nicht startbares Hintergrund-Audio.
    /// Der Zeitplan haengt am START des Laufs (`elapsedSeconds`): Wer mitten im Lauf
    /// neu plant (Tab-Rueckkehr, "Training fortsetzen"), verschiebt die Signale sonst
    /// um die schon verstrichene Zeit - und fuer einen beendeten Lauf gibt es keine.
    ///
    /// Live-Activity-Pause-Feature: `pauseStart == nil` MUSS hier in die Guard, nicht
    /// nur in `handleIntentCommand(.pause)` - `.onAppear` ruft diese Funktion bei JEDER
    /// Rueckkehr auf den Tab neu auf (siehe Kommentar oben), auch waehrend eine Pause
    /// laeuft (Tab-Wechsel sperrt die In-App-Bedienung nicht, siehe `onDisappear`). Ohne
    /// diesen Guard wuerde ein solcher Tab-Ausflug mitten in einer Pause den Zeitplan
    /// gegen das eingefrorene `totalElapsedSeconds` NEU aufziehen - die Benachrichtigungen
    /// haengen aber an der Wanduhr (`Date()` + Rest-Sekunden), liefen also WAEHREND der
    /// Pause auf, lange bevor die entsprechende Minute tatsaechlich erreicht ist. Der
    /// `.resume`-Aufrufer (`handleIntentCommand`) loescht `pauseStart` immer VOR diesem
    /// Aufruf, ist also von diesem Guard nicht betroffen.
    private func scheduleBackgroundSignals(audioRunning: Bool) {
        guard timerSoundEnabled, !audioRunning, !isPastCap, pauseStart == nil else { return }
        let elapsed = totalElapsedSeconds
        Task {
            await ReminderScheduler.scheduleEMOMSignals(
                totalMinutes: totalMinutes,
                elapsedSeconds: elapsed,
                minuteTitle: "EMOM",
                minuteBodyFormat: String(localized: "timedWorkout.emom.notification.nextMinute", bundle: .module),
                finishTitle: "EMOM",
                finishBody: String(localized: "timedWorkout.emom.notification.complete", bundle: .module)
            )
        }
    }

    /// Nutzer-Feedback: `currentMinute`/`secondsIntoMinute` sind jetzt
    /// Wanduhr-basiert und daher immer korrekt - diese Funktion sorgt nur
    /// noch dafuer, dass der lange Uebergangston GENAU EINMAL pro echtem
    /// Live-Uebergang faellt (`currentMinute` steigt exakt um 1), waehrend
    /// ein Hintergrund-Aufholsprung ueber mehrere Minuten still
    /// resynchronisiert wird (die Hintergrund-Notifications haben das
    /// Audio-Feedback fuer die verpassten Minuten schon uebernommen), und
    /// dass `isFinished`/`completedMinutes` beim Erreichen des Deckels
    /// korrekt gesetzt werden.
    /// Verifikation (Workflow): ein Hintergrund-Ausflug kann GENAU EINE
    /// Minutengrenze ueberqueren (kurzes Sperren/Entsperren) - das sieht fuer
    /// den `+1`-Vergleich unten identisch zu einem echten Live-Uebergang
    /// aus, obwohl die Hintergrund-Notification den Ton dafuer schon
    /// gespielt hat. `wasBackgroundedSinceLastResync` unterscheidet die
    /// beiden Faelle zusaetzlich zur Sprunggroesse; `defer` setzt es bei
    /// jedem Durchlauf zurueck, damit ein spaeterer echter Live-Uebergang
    /// nicht faelschlich stumm bleibt.
    private func resyncMinuteState() {
        guard !isFinished else { return }
        defer { wasBackgroundedSinceLastResync = false }
        if isPastCap {
            isFinished = true
            // Nachtrag 6. August (README 2.9/OFFENE-VIEWS): ein komplett
            // durchgezogener Lauf zaehlt als alle Minuten geschafft,
            // unabhaengig davon ob "Minute geschafft" jedes Mal angetippt
            // wurde - sonst landet ein voll absolviertes EMOM als 0 im
            // Verlauf.
            // Review TR1-03: aber nur, wenn der Player bis zum Ende dabei war.
            completedMinutes = PlayerTiming.emomCreditedMinutes(
                totalMinutes: totalMinutes, tapped: completedMinutes,
                minutesSeenBeforeReopening: minutesSeenBeforeReopening
            )
            session.completedMinuteCount = completedMinutes.count
            WorkoutPauseStore.saveSeenMinutes(completedMinutes.count, sessionStart: session.startTime)
            if PlayerTiming.isSignalDue(overshootSeconds: totalElapsedSeconds - totalMinutes * 60) {
                DeltiqHaptics.timerNotify(.success)
            }
            // Ende des Laufs hoerbar machen (bei gesperrtem Bildschirm das einzige
            // Signal) und die Live Activity auf "Geschafft" stellen.
            // Eine zugestellte Benachrichtigung hat das Ende schon angezeigt
            // (`wasBackgroundedSinceLastResync`): dann nicht zusaetzlich der Ton der App.
            playTimeUpTone(
                overshootSeconds: totalElapsedSeconds - totalMinutes * 60,
                enabled: timerSoundEnabled && !wasBackgroundedSinceLastResync
            )
            syncBackground()
            return
        }
        // Review TR1-03: merkt sich, wie weit der Player den Lauf begleitet hat.
        WorkoutPauseStore.saveSeenMinutes(totalElapsedSeconds / 60, sessionStart: session.startTime)
        guard currentMinute != lastKnownMinute else { return }
        // `secondsIntoMinute <= 2`: nur ein LIVE erlebter Uebergang bekommt den Ton. Kehrt
        // die App erst spaeter zurueck (Hintergrund-Audio durch einen Anruf unterbrochen,
        // App angehalten), waere ein verspaeteter Ton falsch - dann bleibt es still.
        let liveTone = currentMinute == lastKnownMinute + 1 && timerSoundEnabled
            && !wasBackgroundedSinceLastResync && secondsIntoMinute <= 2
        #if DEBUG
        TimedWorkoutBackgroundDiagnostics.recordMinuteTransition(
            from: lastKnownMinute, to: currentMinute, liveTone: liveTone,
            backgroundedSinceResync: wasBackgroundedSinceLastResync
        )
        #endif
        if liveTone {
            TimerSoundPlayer.shared.playLong()
        }
        lastKnownMinute = currentMinute
    }

    /// Tippen markiert die LAUFENDE Minute als geschafft - ein einzelner
    /// Tap-Bereich pro Zeiteinheit, gleiches Interaktionsmuster wie AMRAPs
    /// "+1 Runde".
    private var doneBar: some View {
        Button {
            if completedMinutes.insert(currentMinute).inserted {
                // Laufend persistieren statt erst
                // bei `saveNow()` - sonst wuerde "Training fortsetzen"
                // zwischen zwei abgehakten Minuten wieder auf den zuletzt
                // GESPEICHERTEN statt den zuletzt ABGEHAKTEN Stand zurueckfallen.
                // TestingBot-Regressionscheck (Block B): dieselbe Mutation
                // ohne `context.save()` uebersteht keinen echten Kaltstart
                // (siehe `completeRound()`-Doku, identisches Muster).
                session.completedMinuteCount = completedMinutes.count
                WorkoutPauseStore.saveSeenMinutes(currentMinute, sessionStart: session.startTime)
                // Fehler sichtbar machen, die bereits abgehakte
                // Minute aber NICHT zurueckdrehen (real geschafft, siehe
                // AMRAPs `completeRound()`-Begruendung).
                do {
                    try modelContext.save()
                } catch {
                    showTimedWorkoutSaveErrorToast($saveErrorMessage)
                }
                DeltiqHaptics.timerNotify(.success)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: completedMinutes.contains(currentMinute) ? "checkmark.circle.fill" : "checkmark.circle")
                Text("timedWorkout.emom.markDone", bundle: .module)
            }
            .font(.headline.weight(.bold))
            .foregroundStyle(Color.deltiqOnOrange)
            // Nachtrag 13. August (README 2.34, Nutzer-Feedback): wie
            // AMRAPs Rundenknopf auf 64pt statt der 49pt aus
            // deltiqButtonStyle() (unveraendert) - derselbe Knopf wird
            // mitten in der Uebung, ausser Atem, wiederholt angetippt.
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.plain)
        .background(Color.Deltiq.primaryGradient)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.deltiqOrange.opacity(0.25), radius: 8, x: 0, y: 4)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }

    private var finishBar: some View {
        Button {
            saveNow()
        } label: {
            Text("timedWorkout.finish.save", bundle: .module)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .deltiqButtonStyle()
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }
}

// MARK: - Auf Zeit (For Time)

@available(iOS 17.0, macOS 14.0, *)
private struct ForTimePlayerView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation
    @Environment(HealthKitController.self) private var healthKit
    @Environment(PRNotificationCenter.self) private var prNotifications
    @AppStorage("pref_pr_celebrations") private var prCelebrationsEnabled: Bool = true
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    /// Nutzer-Feedback: der Timer muss auch dann korrekt weiterlaufen, wenn
    /// die App im Hintergrund war - siehe `elapsedSeconds` unten.
    @Environment(\.scenePhase) private var scenePhase

    /// "Training fortsetzen" erzeugt eine neue
    /// View-Instanz fuer dieselbe Session (siehe ausfuehrliche Begruendung
    /// bei `AMRAPPlayerView.init`) - anders als dort reicht hier kein
    /// einzelner Int als Restore-Signal, weil der Fortschritt PRO UEBUNG
    /// gezaehlt wird. `session.forTimeCheckedRoundsRaw` persistiert das
    /// jetzt (siehe `WorkoutSession.swift`), `init`/`toggleRound` halten
    /// diesen `@State` und das Modell synchron.
    @State private var checkedRounds: [PersistentIdentifier: Int] = [:]
    @State private var isFinished = false
    /// Verifikation (Workflow-Nachtrag): `elapsedSeconds` ist bewusst eine
    /// reine Wanduhr-Ablesung und waechst deshalb unbegrenzt weiter, AUCH
    /// nachdem `isFinished` schon feststeht - ohne diesen eingefrorenen
    /// Schnappschuss wuerde ein Zoegern vor dem Tippen auf "Speichern" die
    /// gespeicherte Zielzeit verfaelschen (frueher fror der reine Akkumulator
    /// automatisch ein, sobald `isFinished` griff). Wird bei Abschluss
    /// GENAU EINMAL gesetzt (`toggleRound` bei letztem Haekchen,
    /// `checkCapReached` bei Deckel-Ende) und beim Zurueck-Abhaken wieder
    /// geloescht.
    @State private var finishedElapsedSeconds: Int?
    @State private var showingDiscardConfirm = false
    @State private var saveErrorMessage: String?
    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.pauseOffset`/
    /// `.pauseStart` fuer die volle Begruendung - identisches Muster.
    @State private var pauseOffset: TimeInterval = 0
    @State private var pauseStart: Date?
    /// Audit Z4-01: nach dem Speichern liegt die Summary ueber dem Player - Takt, App-Status
    /// und Live-Activity-Knoepfe duerfen dann nichts mehr veraendern.
    @State private var hasSaved = false
    /// Review-Fix 3: siehe `AMRAPPlayerView.relayBridge` - identisches Muster.
    @State private var relayBridge = WorkoutIntentRelayBridge()
    /// Hintergrund-Lauf (stilles Audio + Live Activity), siehe
    /// `TimedWorkoutBackground`. Haengt an der Lebensdauer des Players: Wird er
    /// zerstoert, waehrend er nicht sichtbar ist (anderer Tab, dann App-Reset oder
    /// "Verwerfen & starten"), ruft kein `onDisappear` mehr `end()` - der Deinit des
    /// Handles raeumt dann auf.
    @State private var background = TimedWorkoutBackgroundRun()
    /// README 2.15/23b-23c: Vorlauf-Countdown vor dem eigentlichen Lauf -
    /// `prerollTotal` ist die Einstellung zum Mount-Zeitpunkt (unveraenderlich
    /// waehrend die View lebt), `prerollRemaining` zaehlt runter. 0
    /// ueberspringt die Phase komplett (Einstellung war deaktiviert).
    @State private var prerollRemaining: Int
    private let prerollTotal: Int
    /// README 2.26: bleibt als `@State`, dient aber nur noch dem Deckel-
    /// Check - die Live-ANZEIGE haengt seit diesem Fix an `TimelineView`
    /// statt an einem erzwungenen State-Schreiben pro Tick. Ausfuehrliche
    /// Begruendung bei derselben Property in `AMRAPPlayerView`.
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Siehe ausfuehrliche Begruendung bei
    /// `AMRAPPlayerView.init` - identisches Problem, analoge Loesung.
    /// `session.forTimeCheckedRoundsRaw` ist `nil` bis zum allerersten echten
    /// Start (`finishPreroll`, bei Vorlauf "Aus" `startWithoutPrerollIfNeeded`) -
    /// ein Nicht-nil-Wert beweist also "schon gestartet". Die Exercise-Liste wird
    /// hier ueber den PARAMETER `session` (nicht `self`) berechnet, um
    /// `decodeCheckedRounds` aufrufen zu koennen, bevor alle Stored
    /// Properties gesetzt sind - `self.exercises` waere an dieser Stelle
    /// nicht erlaubt.
    init(session: WorkoutSession) {
        self.session = session
        let isValid = session.modelContext != nil
        guard isValid else {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            return
        }
        // Vorlauf "Aus" auch ohne Marker: Sessions von vor `startWithoutPrerollIfNeeded` haben keinen.
        var pause = WorkoutPauseStore.Pause()
        if session.forTimeCheckedRoundsRaw != nil || storedPrerollSeconds() == 0 {
            // Audit S6-01: ohne den gespeicherten Stand zaehlten beendete Pausen wieder mit.
            pause = WorkoutPauseStore.load(sessionStart: session.startTime)
            _pauseOffset = State(initialValue: pause.offset)
            _pauseStart = State(initialValue: pause.since)
        }
        if let raw = session.forTimeCheckedRoundsRaw {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            // P8 Stufe-2: ueber die statische, snapshot-first Hilfsfunktion
            // (nicht `self.resolvedExercises`, die noch nicht erreichbar
            // waere) - schuetzt `decodeCheckedRounds` davor, nach einer
            // externen Umsortierung des Tages die falsche Uebung zu treffen.
            let exercisesAtInit = Self.resolvedExercises(for: session)
            let checked = Self.decodeCheckedRounds(raw, exercises: exercisesAtInit)
            _checkedRounds = State(initialValue: checked)
            // "Fertig" lebt nur im View-State: ohne das lief die Uhr nach "Training fortsetzen" weiter.
            let finished = ForTimeResume.finishedSeconds(
                checkedBoxes: checked.values.reduce(0, +),
                totalBoxes: exercisesAtInit.reduce(0) { $0 + max($1.entry.sets, 1) },
                storedSeconds: session.finishTimeSeconds,
                elapsedSeconds: pause.elapsedSeconds(since: session.startTime),
                capSeconds: session.contentSnapshotTimeCapMinutes.map { $0 * 60 }
            )
            _finishedElapsedSeconds = State(initialValue: finished)
            _isFinished = State(initialValue: finished != nil)
        } else {
            let stored = storedPrerollSeconds()
            prerollTotal = stored
            _prerollRemaining = State(initialValue: stored)
        }
    }

    /// Audit S6-01: nach jeder Aenderung an `pauseStart`/`pauseOffset` rufen, sonst geht der
    /// Pausenstand mit dem Player verloren.
    private func storePause() {
        WorkoutPauseStore.save(.init(offset: pauseOffset, since: pauseStart), sessionStart: session.startTime)
    }

    private var isSessionStillValid: Bool { session.modelContext != nil }

    /// Serialisiert `checkedRounds` (Schluessel: `Exercise.persistentModelID`,
    /// nicht selbst speicherbar) als "orderIndex=Anzahl"-Paare, kommagetrennt.
    /// P8 Stufe-2-Nachbesserung: `orderIndex` ist der EINGEFRORENE
    /// Snapshot-Wert (`entry.orderIndex`), NICHT mehr `exercise.orderIndex`
    /// live — die ursprüngliche Annahme ("ändert sich während einer
    /// laufenden Session nicht, kein Editieren der Übungsliste im Player")
    /// galt nur für DIESEN Player; eine externe Umsortierung über
    /// `DayEditorView`, während die Session offen bleibt, verschiebt den
    /// LIVEN `orderIndex` sehr wohl — `decodeCheckedRounds` hätte dann beim
    /// nächsten Resume die falsche Übung getroffen. Uebungen ohne abgehakte
    /// Runde werden weggelassen. Ergaebe das insgesamt den leeren String
    /// (frischer Start ODER die letzte verbliebene Markierung wurde gerade
    /// zurueckgenommen), wird statt dessen der Platzhalter "-"
    /// zurueckgegeben - ein leerer String wuerde beim CSV-Export/Import-
    /// Roundtrip zu `nil` normalisiert und damit "gestartet, 0 abgehakt"
    /// faelschlich zu "Vorlauf nie durchlaufen".
    private static func encodeCheckedRounds(
        _ checkedRounds: [PersistentIdentifier: Int],
        exercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)]
    ) -> String {
        let joined = exercises
            .compactMap { pair -> String? in
                guard let count = checkedRounds[pair.exercise.persistentModelID], count > 0 else { return nil }
                return "\(pair.entry.orderIndex)=\(count)"
            }
            .joined(separator: ",")
        return joined.isEmpty ? "-" : joined
    }

    /// Kehrt `encodeCheckedRounds` um. Robust gegen leere/kaputte Eintraege
    /// (ueberspringt sie statt zu crashen, deckt auch den "-"-Platzhalter
    /// ab - er hat kein "=" und faellt beim Parsen einfach durch) und gegen
    /// ein inzwischen entferntes `orderIndex` (kann dann keiner aktuellen
    /// Uebung mehr zugeordnet werden, faellt also ebenfalls weg statt einen
    /// Fehlerwert zu erzeugen). Matcht gegen `entry.orderIndex` (eingefroren),
    /// nicht gegen die ggf. extern verschobene Live-Position.
    private static func decodeCheckedRounds(
        _ raw: String,
        exercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)]
    ) -> [PersistentIdentifier: Int] {
        guard !raw.isEmpty else { return [:] }
        var result: [PersistentIdentifier: Int] = [:]
        for pair in raw.split(separator: ",") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2, let orderIndex = Int(parts[0]), let count = Int(parts[1]) else { continue }
            if let match = exercises.first(where: { $0.entry.orderIndex == orderIndex }) {
                result[match.exercise.persistentModelID] = count
            }
        }
        return result
    }

    /// P8 Stufe-2 (Resume-Isolation): siehe `AMRAPPlayerView.resolvedExercises`
    /// — hier zusätzlich kritisch für `totalBoxes`/`exerciseRoundsRow`, die
    /// pro Übung `sets` als Checkbox-Anzahl lesen (Satzvorgabe, nicht nur
    /// Anzeige).
    private var resolvedExercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)] {
        Self.resolvedExercises(for: session)
    }
    /// Statisch (statt nur Instanz-Property), damit `init` sie VOR dem
    /// Setzen aller Stored Properties aufrufen kann (`self.resolvedExercises`
    /// wäre dort nicht erlaubt) — identische Logik wie die Instanz-Property
    /// oben, auch fuer `encodeCheckedRounds`/`decodeCheckedRounds` genutzt
    /// (siehe dort: `orderIndex`-Matching muss den EINGEFRORENEN Snapshot-
    /// Wert nutzen, nicht den live ggf. durch externe Umsortierung
    /// verschobenen).
    private static func resolvedExercises(for session: WorkoutSession) -> [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)] {
        guard let day = session.liveDay else { return [] }
        switch session.contentSnapshotState {
        case .available(let snapshot):
            return SessionContentResolver.resolve(snapshot: snapshot, liveExercises: day.activeExercises)
                .compactMap { item -> (TrainingDayContentSnapshot.ExerciseEntry, Exercise)? in
                    guard case .live(let entry, let exercise) = item else { return nil }
                    return (entry, exercise)
                }
        case .notCaptured, .unreadable:
            return day.activeExercises
                .sorted { $0.orderIndex < $1.orderIndex }
                .map { (TrainingDayContentSnapshotWriter.snapshotEntry(for: $0), $0) }
        }
    }
    private var exercises: [Exercise] { resolvedExercises.map(\.exercise) }
    private func entry(for exercise: Exercise) -> TrainingDayContentSnapshot.ExerciseEntry {
        resolvedExercises.first { $0.exercise.persistentModelID == exercise.persistentModelID }?.entry
            ?? TrainingDayContentSnapshotWriter.snapshotEntry(for: exercise)
    }
    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.effectiveStart`.
    private var effectiveStart: Date { session.startTime.addingTimeInterval(pauseOffset) }
    /// Nutzer-Feedback: aus der Wanduhr abgeleitet statt Tick-fuer-Tick
    /// hochgezaehlt - gleiches Muster wie bei AMRAP (siehe dortiger
    /// Kommentar): `Timer.publish` pausiert komplett im Hintergrund, ein
    /// Akkumulator wuerde die verpassten Sekunden verschlucken.
    ///
    /// Live-Activity-Pause-Feature: `effectiveStart` statt `session.startTime`,
    /// und eine laufende Pause (`pauseStart` != nil) friert den Wert ein -
    /// identische Formel zu `AMRAPPlayerView.elapsedSeconds(at:)`. Geteilt mit
    /// `resultElapsedSeconds(at:)` unten statt einer zweiten, parallelen
    /// Pausen-Rechnung dort.
    private func elapsedSeconds(at now: Date) -> Int {
        guard prerollRemaining == 0 else { return 0 }
        let effective = pauseStart ?? now
        return max(0, Int(effective.timeIntervalSince(effectiveStart)))
    }
    private var elapsedSeconds: Int { elapsedSeconds(at: Date()) }
    /// Verifikation (Workflow-Nachtrag): das eigentliche Ergebnis - fuer
    /// Anzeige NACH Abschluss und fuer `saveNow()` - ist der eingefrorene
    /// Schnappschuss, sobald einer existiert, sonst die laufende Wanduhr.
    private var resultElapsedSeconds: Int {
        resultElapsedSeconds(at: Date())
    }
    /// README 2.26: parametrisierte Fassung, damit `TimelineView` in `body`
    /// dieselbe Formel mit `context.date` statt `Date()` aufrufen kann -
    /// der eingefrorene Schnappschuss (falls vorhanden) hat weiterhin
    /// Vorrang vor jeder Wanduhr-Ablesung, live oder nicht.
    private func resultElapsedSeconds(at now: Date) -> Int {
        guard let finishedElapsedSeconds else { return elapsedSeconds(at: now) }
        return finishedElapsedSeconds
    }
    /// Optionaler Abbruch-Deckel - anders als AMRAP/EMOM ist bei Auf Zeit
    /// meist gar keiner gesetzt, das Pensum selbst beendet den Lauf.
    private var capSeconds: Int? { session.contentSnapshotTimeCapMinutes.map { $0 * 60 } }
    // P8 Stufe-2: `entry.sets` statt `exercise.sets` — das Gesamtpensum ("wie
    // viele Haekchen insgesamt") ist eine eingefrorene Satzvorgabe dieser
    // Session, keine Live-Ableitung.
    private var totalBoxes: Int { resolvedExercises.reduce(0) { $0 + max($1.entry.sets, 1) } }
    private var checkedBoxes: Int {
        exercises.reduce(0) { $0 + (checkedRounds[$1.persistentModelID] ?? 0) }
    }

    var body: some View {
        if isSessionStillValid {
            validBody
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private var validBody: some View {
        // `exercises` re-invokes SessionContentResolver.resolve(...)
        // on every access; the ForEach below additionally re-read
        // `exercises.count` inside its own row closure (N+1 re-walks for N
        // exercises). Snapshot once, matching the pattern ActiveWorkoutView
        // already uses for the same resolver call.
        let exercises = self.exercises
        return VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: pillLabel.uppercased(with: .current),
                title: session.displayDayName,
                onBack: { dismiss() },
                actions: [sessionMenuAction]
            )

            VStack(alignment: .leading, spacing: 18) {
                if prerollRemaining > 0 {
                    timedWorkoutPrerollCard(remaining: prerollRemaining, total: prerollTotal)
                    timedWorkoutPrerollExerciseList(exercises)
                } else {
                    // README 2.26 (Nutzer-Feedback): zweite Kapsel "LÄUFT",
                    // solange die Session noch wirklich laeuft - nach
                    // `isFinished` (Pensum/Deckel erreicht, "Geschafft!" steht
                    // schon in der Karte) waere sie selbst die Falschmeldung.
                    DeltiqContextRow(
                        (isFinished ? [] : [DeltiqContextItem(String(localized: pauseStart != nil ? "timedWorkout.enduranceIntervals.paused" : "timedWorkout.running.label", bundle: .module), style: .accent)]) + [
                        DeltiqContextItem(
                            String(
                                format: String(localized: "timedWorkout.forTime.progressContext", bundle: .module),
                                checkedBoxes, totalBoxes
                            ).uppercased(with: .current),
                            style: .accent
                        )
                    ])

                    // README 2.26 (Nutzer-Feedback): die Hero-Zahl bekommt
                    // ihren Takt jetzt von `TimelineView` statt von einem
                    // erzwungenen State-Schreiben pro Tick (siehe Kommentar
                    // bei `tick` oben) - `resultElapsedSeconds(at:)` bevorzugt
                    // weiterhin den eingefrorenen Schnappschuss, falls einer
                    // existiert, sonst die Wanduhr-Ablesung aus `context.date`.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let liveResult = resultElapsedSeconds(at: context.date)
                        DeltiqCard(accentEdge: true) {
                            VStack(spacing: 4) {
                                Text(
                                    // README 2.26 (Kleinigkeit): "—" ist fuer
                                    // einen FEHLENDEN Wert richtig, fuer eine
                                    // echte Null falsch (direkt beim Start,
                                    // bevor die erste Sekunde vergangen ist) -
                                    // gleiche Unterscheidung wie AMRAPs
                                    // Verstrichen-Zeile.
                                    liveResult > 0 ? PaceCalculator.formatDuration(liveResult) : "0:00"
                                )
                                .font(.system(size: 64, weight: .heavy))
                                .fitnessNumberStyle()
                                .foregroundStyle(Color.primary)
                                if isFinished {
                                    Text("timedWorkout.forTime.finishedLabel", bundle: .module)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.Deltiq.success)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    DeltiqSection {
                        ForEach(Array(exercises.enumerated()), id: \.element.persistentModelID) { index, exercise in
                            exerciseRoundsRow(exercise)
                            if index != exercises.count - 1 {
                                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
                            }
                        }
                        if isLastBoxRemainingHintVisible {
                            timedWorkoutHintRow(String(localized: "timedWorkout.forTime.lastRoundHint", bundle: .module))
                        }
                    }
                }
            }
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) also disables the swipe-back
        // gesture; re-enable it. See deltiqSwipeBackEnabled() in Theme.swift.
        .deltiqSwipeBackEnabled()
        .onAppear {
            guard !hasSaved else { return }
            relayBridge.start()
            if prerollRemaining > 0 {
                playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                background.beginPreroll(soundEnabled: timerSoundEnabled)
            } else {
                startWithoutPrerollIfNeeded()
                startBackground()
            }
        }
        // Muss in JEDEM Ausstiegspfad laufen (Speichern, Verwerfen, Zurueck-Chevron):
        // sonst laeuft das stille Audio weiter und die Live Activity bleibt stehen.
        // Ausnahme Tab-Wechsel: Der Player lebt dann weiter (Uhr, Toene, Zaehlung) und
        // der Lauf geht unveraendert weiter - Plan ist der Tab des Workout-Stapels, ein
        // anderer Tab bedeutet "weggeschaltet", nicht "verlassen". Speichern (Summary
        // ueberdeckt den Player) und Pop passieren dagegen immer auf dem Plan-Tab.
        .onDisappear {
            guard navigation.selectedTab == .plan else { return }
            background.end()
            relayBridge.stop()
        }
        // Live-Activity-Pause-Feature (Review-Fix 3): siehe `AMRAPPlayerView`s
        // identisches `.onReceive` statt eines rohen `.task {}`.
        .onReceive(relayBridge.commands) { cmd in
            handleIntentCommand(cmd)
        }
        .onReceive(tick) { _ in
            guard !hasSaved else { return }
            if prerollRemaining > 0 {
                prerollRemaining -= 1
                if prerollRemaining == 0 {
                    finishPreroll()
                } else {
                    playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                }
                return
            }
            // Live-Activity-Pause-Feature: waehrend der Pause steht die Uhr -
            // kein Deckel-Check, kein Resend.
            guard pauseStart == nil else { return }
            guard !isFinished else { return }
            checkCapReached()
            syncBackground()
        }
        // Nutzer-Feedback: sofortige Pruefung beim Ruecksprung aus dem
        // Hintergrund statt bis zum naechsten Tick zu warten - gleiches
        // Muster wie bei AMRAP.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, !hasSaved else { return }
            // Live-Activity-Pause-Feature: wie bei AMRAP - der Deckel-Check
            // bleibt waehrend der Pause aus, der Resend laeuft immer.
            if pauseStart == nil {
                checkCapReached()
            }
            syncBackground(resend: true)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                // Review-Fix 1: Banner statt Bar-Ersatz - `finishBar` (Haekchen-
                // Zusammenfassung + "Speichern") bleibt laut Design auch waehrend
                // einer laufenden Pause bedienbar (siehe `toggleRound()`-Kommentar
                // weiter unten), ein Ersatz haette das stillschweigend gesperrt.
                if pauseStart != nil, finishedElapsedSeconds == nil {
                    TimedWorkoutPausedBanner { handleIntentCommand(.resume) }
                }
                if prerollRemaining > 0 {
                    timedWorkoutPrerollStartBar { finishPreroll() }
                } else {
                    finishBar
                }
            }
        }
        .confirmationDialog(
            String(localized: "timedWorkout.discard.confirmTitle", bundle: .module),
            isPresented: $showingDiscardConfirm,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if !discardTimedSession(session, modelContext: modelContext, dismiss: dismiss) {
                    showTimedWorkoutSaveErrorToast($saveErrorMessage)
                }
            } label: {
                Text("timedWorkout.discard.confirmButton", bundle: .module)
            }
        }
        .overlay(alignment: .bottom) {
            timedWorkoutSaveErrorOverlay(saveErrorMessage)
        }
    }

    private var pillLabel: String {
        String(localized: "timedWorkout.forTime.pillLabel", bundle: .module)
    }

    private var sessionMenuAction: DeltiqHeaderAction {
        DeltiqHeaderAction(systemImage: "ellipsis", accessibilityLabel: String(localized: "common.moreOptions", bundle: .module), menu: {
            Button {
                saveNow()
            } label: {
                Label {
                    Text("timedWorkout.finish.save", bundle: .module)
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
            }
            Button(role: .destructive) {
                showingDiscardConfirm = true
            } label: {
                Label {
                    Text("timedWorkout.discard.menu", bundle: .module)
                } icon: {
                    Image(systemName: "xmark.circle")
                }
            }
        })
    }

    /// Gemeinsamer Speicherpfad fuer den Menue-Eintrag UND den durchgehend
    /// sichtbaren `finishBar`-Knopf — `completedTarget` spiegelt exakt, ob
    /// `isFinished` zum Zeitpunkt des Tippens schon (alle Runden abgehakt
    /// bzw. Zeit-Deckel erreicht) oder noch nicht (vorzeitig) erreicht war.
    /// `PRDetector.detectTimedFormatPR` nutzt genau das, um zu verhindern
    /// dass ein frueh gespeicherter, kuerzerer Lauf als Bestzeit durchgeht.
    private func saveNow() {
        // Audit-Fix Modul 20: das Menu ist auch waehrend des Vorlaufs aktiv,
        // finishPreroll() hat den echten Start dann aber noch nicht gesetzt.
        guard prerollRemaining == 0 else { return }
        guard !hasSaved else { return }
        session.finishTimeSeconds = resultElapsedSeconds
        session.completedTarget = isFinished
        session.timeFormatSnapshot = .forTime
        let paused = pauseOffset + (pauseStart.map { Date().timeIntervalSince($0) } ?? 0)
        if !finishTimedSession(
            session, modelContext: modelContext, healthKit: healthKit,
            prNotifications: prNotifications, navigation: navigation,
            prCelebrationsEnabled: prCelebrationsEnabled,
            pausedSeconds: paused,
            // Review TR1-02: die Dauer endet mit dem Lauf, nicht beim Tipp auf "Speichern".
            endTime: PlayerTiming.runEnd(
                start: session.startTime, pausedSeconds: paused, activeLimit: finishedElapsedSeconds ?? capSeconds
            )
        ) {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        } else {
            hasSaved = true
        }
    }

    /// README 2.15/23b-23c: Uebergang von Vorlauf in den echten Lauf - egal
    /// ob durch Ablauf des Countdowns oder "Jetzt starten". Setzt `startTime`
    /// neu auf jetzt, sonst zaehlten die Vorlauf-Sekunden in Dauer/HealthKit
    /// mit (`finishTimedSession` liest `session.startTime`). Laeuft nur
    /// beim ALLERERSTEN echten Start (ein Resume ueberspringt den Vorlauf
    /// komplett, siehe `init`) - das Setzen von `session.forTimeCheckedRoundsRaw`
    /// (hier immer der "-"-Platzhalter, da `checkedRounds` waehrend des
    /// Vorlaufs garantiert noch leer ist) markiert hier zuverlaessig "diese
    /// Session hat jetzt begonnen".
    private func finishPreroll() {
        prerollRemaining = 0
        finishTimedWorkoutPreroll(
            session: session, modelContext: modelContext, timerSoundEnabled: timerSoundEnabled,
            saveErrorMessage: $saveErrorMessage,
            markStarted: {
                session.forTimeCheckedRoundsRaw = Self.encodeCheckedRounds(checkedRounds, exercises: resolvedExercises)
            },
            afterSave: { startBackground() }
        )
    }

    private func startWithoutPrerollIfNeeded() {
        guard session.forTimeCheckedRoundsRaw == nil else { return }
        storeTimedWorkoutStartMarker(
            modelContext: modelContext, saveErrorMessage: $saveErrorMessage,
            markStarted: {
                session.forTimeCheckedRoundsRaw = Self.encodeCheckedRounds(checkedRounds, exercises: resolvedExercises)
            }
        )
    }

    /// Hintergrund-Lauf (stilles Audio + Live Activity) starten bzw. beim
    /// Wiederaufnehmen ("Training fortsetzen") wieder aufnehmen - erst, wenn die Uhr
    /// laeuft: `session.startTime` ist erst nach dem Vorlauf der Anker.
    private func startBackground() {
        background.begin(for: session, format: .forTime, soundEnabled: timerSoundEnabled)
        syncBackground()
    }

    /// Billig genug fuer jeden Tick: `TimedLiveContent` ist bei unveraendertem
    /// Zustand gleich (die Uhr zaehlt das System selbst), dann geht nichts an die
    /// Live Activity.
    ///
    /// Live-Activity-Pause-Feature: anders als bei AMRAP/EMOM kann `toggleRound()`
    /// (Haekchen antippen) `finishedElapsedSeconds` JEDERZEIT setzen, auch waehrend
    /// `pauseStart` != nil - Haekchen bleiben absichtlich immer antippbar, eine
    /// Live-Activity-Pause soll die In-App-Bedienung nicht sperren. "Fertig"
    /// muss deshalb Vorrang vor "pausiert" haben: der Guard unten greift nur,
    /// solange NICHT schon fertig - ist `finishedElapsedSeconds` gesetzt, faellt
    /// dieser Aufruf durch zum normalen Factory-Pfad, der ueber genau dieses
    /// Feld ohnehin schon korrekt `.finished` meldet.
    private func syncBackground(resend: Bool = false) {
        if finishedElapsedSeconds == nil, pauseStart != nil {
            background.sync(
                TimedLiveContent(
                    phase: .paused,
                    clock: .frozen(seconds: resultElapsedSeconds),
                    runStart: session.startTime,
                    runEnd: capSeconds.map { effectiveStart.addingTimeInterval(TimeInterval($0)) },
                    counter: checkedBoxes,
                    counterTotal: totalBoxes
                ),
                resend: resend,
                pausedSince: pauseStart
            )
            return
        }
        background.sync(
            TimedLiveContent.forTime(
                anchor: effectiveStart,
                capSeconds: capSeconds,
                checkedBoxes: checkedBoxes,
                totalBoxes: totalBoxes,
                finishedElapsedSeconds: finishedElapsedSeconds,
                now: Date()
            ),
            resend: resend
        )
    }

    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.handleIntentCommand`
    /// fuer das Grundmuster.
    @MainActor
    private func handleIntentCommand(_ cmd: WorkoutIntentRelay.Command) {
        guard !hasSaved else { return }
        switch cmd {
        case .pause:
            guard pauseStart == nil, prerollRemaining == 0, !isFinished else { return }
            pauseStart = Date()
            storePause()
            syncBackground()
        case .resume:
            guard let start = pauseStart else { return }
            pauseOffset += Date().timeIntervalSince(start)
            pauseStart = nil
            storePause()
            syncBackground()
        case .skipPhase:
            break   // Kein Phasenwechsel bei Auf Zeit - nur der Zirkel-Player kennt das.
        }
    }

    /// Nutzer-Feedback: `elapsedSeconds` ist Wanduhr-basiert, prueft sich
    /// also von selbst korrekt nach - dieser Check muss nur EXISTIEREN,
    /// nicht selbst die Zeit fortschreiben. Gerufen vom Tick (Normalfall)
    /// UND vom Ruecksprung aus dem Hintergrund.
    private func checkCapReached() {
        guard !isFinished, let capSeconds, elapsedSeconds >= capSeconds else { return }
        isFinished = true
        // Verifikation (Workflow-Nachtrag): eingefroren auf den Deckel selbst,
        // nicht auf den zufaelligen `elapsedSeconds`-Wert im Moment des
        // Checks (Tick-Granularitaet oder ein Hintergrund-Ruecksprung
        // koennten sonst leicht darueber liegen).
        finishedElapsedSeconds = capSeconds
        // Review TR1-06: wer erst spaeter zurueckkehrt, bekommt kein nachgeholtes Signal.
        if PlayerTiming.isSignalDue(overshootSeconds: elapsedSeconds - capSeconds) {
            DeltiqHaptics.timerNotify(.success)
        }
        // Das Signal bei gesperrtem Bildschirm: Haptik allein wirkt im
        // Hintergrund nicht.
        playTimeUpTone(overshootSeconds: elapsedSeconds - capSeconds, enabled: timerSoundEnabled)
        syncBackground()
    }

    private var isLastBoxRemainingHintVisible: Bool {
        totalBoxes > 0 && checkedBoxes == totalBoxes - 1
    }

    private func exerciseRoundsRow(_ exercise: Exercise) -> some View {
        // P8 Stufe-2: Checkbox-Anzahl + Zielwert-Label kommen aus dem
        // eingefrorenen Snapshot-Eintrag, nicht aus der ggf. extern
        // geänderten Live-Übung.
        let targetEntry = entry(for: exercise)
        let rounds = max(targetEntry.sets, 1)
        let checked = checkedRounds[exercise.persistentModelID] ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.displayName)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                Text(timedFormatTargetLabel(repsMin: targetEntry.repsMin, isTimeBased: targetEntry.isTimeBased))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
            // Audit S6-02: in einer Zeile ragten die Kaestchen ab etwa sieben Runden aus dem Bild.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(0..<rounds, id: \.self) { roundIndex in
                    Button {
                        toggleRound(roundIndex, for: exercise)
                    } label: {
                        Image(systemName: roundIndex < checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(roundIndex < checked ? Color.Deltiq.success : Color.Deltiq.textTertiary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Haekchen sind sequentiell pro Uebung (kein wahlfreier Zugriff): ein
    /// Tap auf Index N markiert alle Runden bis N als erledigt bzw. nimmt
    /// bei einem bereits abgehakten Index alles ab N wieder zurueck.
    ///
    /// Nachtrag 6. August, abends (README 2.9/18e): das letzte Haekchen
    /// setzte bisher hart `isFinished` und alle Kreise wurden ab da
    /// `.disabled` - ein Fehltipp beendete den Lauf ohne Weg zurueck. Die
    /// Kreise bleiben jetzt immer tappbar; ein Zurueck-Abhaken macht
    /// `isFinished` rueckgaengig, AUSSER der Zeit-Deckel selbst hat schon
    /// beendet (dann ist die Uhr echt abgelaufen, das darf ein Haekchen
    /// nicht wieder aufleben lassen).
    private func toggleRound(_ tappedIndex: Int, for exercise: Exercise) {
        let current = checkedRounds[exercise.persistentModelID] ?? 0
        checkedRounds[exercise.persistentModelID] = tappedIndex < current ? tappedIndex : tappedIndex + 1
        // Laufend persistieren statt erst bei
        // `saveNow()` - sonst wuerde "Training fortsetzen" zwischen zwei
        // Haekchen wieder auf den zuletzt GESPEICHERTEN statt den zuletzt
        // ABGEHAKTEN Stand zurueckfallen.
        // TestingBot-Regressionscheck (Block B): dieselbe Mutation ohne
        // `context.save()` uebersteht keinen echten Kaltstart (siehe
        // `completeRound()`-Doku, identisches Muster).
        session.forTimeCheckedRoundsRaw = Self.encodeCheckedRounds(checkedRounds, exercises: resolvedExercises)
        DeltiqHaptics.timerNotify(.success)
        if checkedBoxes == totalBoxes {
            // Review-Fund (Live-Activity-Pause-Feature, Task 3): wie Circuits
            // `completeCurrentRound()` - eine noch offene Pause wird HIER, beim
            // Abschluss-Uebergang, aufgeraeumt, nicht erst bei `.resume`. Rechnerisch
            // aequivalent zum alten Verhalten (das Einfrieren auf `pauseStart` VOR
            // diesem Aufraeumen ergibt denselben Wert wie das Berechnen gegen `now`
            // DANACH - der neue `pauseOffset` gleicht die Differenz exakt aus), aendert
            // den gleich darunter gesetzten `finishedElapsedSeconds`-Wert also NICHT.
            // Ohne dieses Aufraeumen bliebe `pauseStart` stehen, falls der User DANACH
            // ueber das Zurueck-Abhaken (siehe `else`-Zweig unten) wieder "nicht fertig"
            // wird: `syncBackground()` zeigt dann faelschlich wieder eine eingefrorene
            // Uhr vom URSPRUENGLICHEN Pausenzeitpunkt, und ein spaeteres `.resume`
            // wuerde `pauseOffset` um die GESAMTE seither vergangene Zeit (inklusive
            // aller Checkbox-Interaktionen dazwischen) aufblasen statt nur um die echte
            // Pausendauer.
            if let start = pauseStart {
                pauseOffset += Date().timeIntervalSince(start)
                pauseStart = nil
                storePause()
            }
            isFinished = true
            if let capSeconds, elapsedSeconds >= capSeconds {
                // Der Deckel hatte die Zeit schon eingefroren,
                // BEVOR der letzte Kasten abgehakt wurde - `elapsedSeconds`
                // lief seither als reine Wanduhr weiter und ist inzwischen
                // groesser als der Deckel. Ohne diesen Zweig wuerde das
                // spaete Abhaken die bereits eingefrorene Zielzeit wieder
                // ueberschreiben und faelschlich verlaengern.
                finishedElapsedSeconds = capSeconds
            } else {
                // Verifikation (Workflow-Nachtrag): JETZT einfrieren, nicht erst
                // beim Speichern - `elapsedSeconds` ist Wanduhr-basiert und
                // wuerde sonst bis zum tatsaechlichen Speichern-Tap weiterlaufen.
                finishedElapsedSeconds = elapsedSeconds
            }
        } else if let capSeconds, finishedElapsedSeconds == capSeconds {
            // Zeit-Deckel hat schon beendet - ein Abhaken darf die Uhr nicht wieder starten.
        } else {
            isFinished = false
            finishedElapsedSeconds = nil
        }
        // Die eingefrorene Zeit zusammen mit dem Haekchen speichern: `init` braucht sie bei "Training fortsetzen".
        session.finishTimeSeconds = finishedElapsedSeconds
        // Fehler sichtbar machen, die bereits abgehakte Runde
        // aber NICHT zurueckdrehen (real geschafft, siehe AMRAPs
        // `completeRound()`-Begruendung).
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        syncBackground()
    }

    private var finishBar: some View {
        Button {
            saveNow()
        } label: {
            Text("timedWorkout.finish.save", bundle: .module)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .deltiqButtonStyle()
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }
}
#endif
