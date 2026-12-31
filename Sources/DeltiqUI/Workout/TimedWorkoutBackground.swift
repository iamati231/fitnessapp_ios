#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import Foundation
import DeltiqCore
import DeltiqData
import DeltiqActivities

/// Verbindet einen laufenden Zeitformat-Player (AMRAP, EMOM, Auf Zeit, Zirkel) mit
/// dem, was im Hintergrund weiterlaufen muss: das stille Hintergrund-Audio
/// (`BackgroundAudioKeepAlive`, haelt die Uhr- und Ton-Logik der Player am Leben)
/// und die Live Activity (`TimedWorkoutActivityController`).
///
/// Ablauf aus Sicht eines Players (ueber `TimedWorkoutBackgroundRun`):
///   0. Der Vorlauf beginnt -> `beginPreroll(...)`: Er laeuft ebenfalls vom
///      Sekundentakt der App; nur das stille Audio, noch keine Live Activity.
///   1. Die Uhr laeuft (nach dem Vorlauf, auch beim Wiederaufnehmen) ->
///      `begin(...)`: Lauf anmelden, Token merken.
///   2. Jeder Tick und jeder Zustandswechsel -> `sync(_:token:)`. Das ist
///      absichtlich billig und darf jede Sekunde gerufen werden: Der Inhalt
///      (`TimedLiveContent`) aendert sich nur bei echten Zustandswechseln, nur
///      dann geht ein Update an die Live Activity. Das stille Audio laeuft nur,
///      solange ein hoerbares Signal anstehen kann
///      (`TimedLiveContent.needsAudioInBackground`).
///   3. Der Player verschwindet (gespeichert, verworfen, zurueck) -> `end(token:)`.
///
/// **Token:** "Training fortsetzen" haengt einen NEUEN Player an den Pfad, waehrend
/// der alte noch verschwindet. Dessen `end` darf den Lauf des neuen nicht
/// abbauen - jedes `begin` vergibt ein neues Token, aeltere werden ignoriert.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class TimedWorkoutBackground {

    static let shared = TimedWorkoutBackground()

    /// `UserDefaults`-/`@AppStorage`-Schluessel des Schalters in den Einstellungen
    /// ("Im Hintergrund weiterlaufen"). Standard: an.
    static let audioPreferenceKey = "pref_timer_background_audio"

    private static let orphanGraceSeconds = 3

    private struct Run {
        let sessionKey: String
        let format: WorkoutTimeFormat
        let formatName: String
        let dayName: String
    }

    private let activities = TimedWorkoutActivityController()
    private let audio = BackgroundAudioKeepAlive.shared

    private var lastToken = 0
    // Testbarkeitsluecke (Audit Fix 4): read-only statt `private`, damit
    // `@testable import DeltiqUI` das Stale-Token-Verhalten (begin/end)
    // ohne echten Audio-/ActivityKit-Seiteneffekt verifizieren kann. Setzen
    // bleibt ausschliesslich dieser Klasse vorbehalten.
    private(set) var activeToken: Int?
    private var run: Run?
    private var lastSent: TimedLiveContent?
    /// Review TR1-09: stoppt das stille Audio nach einer langen Pause.
    private var pauseStop: Task<Void, Never>?
    /// Letzter Aufruf an die Mitteilungen - siehe `queueSignalCall`.
    private var signalCall: Task<Void, Never>?
    /// Darf fuer den laufenden Lauf Hintergrund-Audio laufen (Schalter + Ton an)?
    private var audioWanted = false

    /// `true`, wenn das stille Hintergrund-Audio gerade laeuft - dann spielt die App
    /// die Signale selbst, und der EMOM plant keine Benachrichtigungen dazu (sonst
    /// klaenge jeder Minutenwechsel doppelt).
    var isAudioRunning: Bool { audio.isRunning }

    private init() {}

    /// Gelesen wie `storedPrerollSeconds()`: `object(forKey:)`, damit ein fehlender
    /// Eintrag (Erstinstallation) "an" bedeutet statt des UserDefaults-Standards `false`.
    static func audioPreferenceEnabled() -> Bool {
        UserDefaults.standard.object(forKey: audioPreferenceKey) as? Bool ?? true
    }

    /// Der Vorlauf (5-15 s) laeuft ebenfalls vom Sekundentakt der App: Wird der
    /// Bildschirm waehrenddessen gesperrt, bliebe er sonst stehen, und das GO kaeme
    /// erst nach dem Entsperren. Nur das stille Audio - die Live Activity gibt es
    /// erst mit der Uhr (`begin`), die als neues Token den Vorlauf abloest.
    func beginPreroll(soundEnabled: Bool) -> Int {
        lastToken += 1
        activeToken = lastToken
        if run?.format == .emom {
            // Loest einen EMOM mit Rueckfall-Benachrichtigungen ab (z.B. "Verwerfen &
            // starten" auf dem Dashboard): Der Abgang des alten Players kommt dann mit
            // veraltetem Token an und raeumt sie nicht ab. Der neue Lauf plant seine
            // Signale erst nach dem Vorlauf - ein Cancel hier konkurriert mit nichts.
            queueSignalCall { await ReminderScheduler.cancelEMOMSignals() }
        }
        if Self.usesTimerSignals(run?.format) {
            queueSignalCall { await ReminderScheduler.cancelTimerSignals() }
        }
        run = nil
        lastSent = nil
        audioWanted = soundEnabled && Self.audioPreferenceEnabled()
        if audioWanted {
            audio.start()
        } else {
            audio.stop()
        }
        return lastToken
    }

    /// Die Uhr eines Laufs laeuft. `soundEnabled` ist der Schalter "Ton abspielen":
    /// Ohne hoerbare Signale gibt es keinen Grund fuer Hintergrund-Audio. Das Audio
    /// startet erst mit dem ersten `sync` - nur wenn dann ein Signal anstehen kann.
    func begin(sessionKey: String, format: WorkoutTimeFormat, dayName: String, soundEnabled: Bool) -> Int {
        lastToken += 1
        activeToken = lastToken
        let replacedEMOM = run?.format == .emom
        let replacedSignals = Self.usesTimerSignals(run?.format)
        run = Run(
            sessionKey: sessionKey,
            format: format,
            formatName: timedFormatDisplayName(format),
            dayName: dayName
        )
        if replacedEMOM, format != .emom {
            // Wie in `beginPreroll`. Ein neuer EMOM plant seine Signale selbst (ein
            // Cancel hier konkurrierte mit dessen Planung, denn die Kennungen sind je
            // Minute fest).
            queueSignalCall { await ReminderScheduler.cancelEMOMSignals() }
        }
        if replacedSignals, !Self.usesTimerSignals(format) {
            // Ein neuer Zirkel/Intervall-Lauf ersetzt die Signale selbst.
            queueSignalCall { await ReminderScheduler.cancelTimerSignals() }
        }
        lastSent = nil
        audioWanted = soundEnabled && Self.audioPreferenceEnabled()
        if !audioWanted {
            audio.stop()
        }
        return lastToken
    }

    /// Meldet den aktuellen Stand. Veraltete Token (ein ueberholter Player) werden
    /// ignoriert. `resend` sendet den Inhalt auch dann, wenn er sich nicht geaendert
    /// hat: beim Zurueckkehren in den Vordergrund, wo eine Live Activity, deren
    /// Anlegen im Hintergrund scheiterte (ActivityKit startet nur im Vordergrund),
    /// nachgeholt werden kann - ohne das schluckt der Vergleich unten den Inhalt.
    /// `pausedSince`: Beginn der laufenden manuellen Pause, `nil` = laeuft (Review TR1-09).
    func sync(_ content: TimedLiveContent, token: Int, resend: Bool = false, pausedSince: Date? = nil) {
        guard token == activeToken, let run else {
            #if DEBUG
            TimedWorkoutBackgroundDiagnostics.recordSync(
                tokenMatches: false, audioWanted: audioWanted, audioRunning: audio.isRunning,
                contentChanged: false, resend: resend
            )
            #endif
            return
        }
        if audioWanted {
            // Review TR1-09: nach langer Pause bleibt das Audio aus, bis es weitergeht - auch beim Tab-Wechsel.
            let pauseExpired = pausedSince.map { PlayerTiming.pausedAudioSecondsLeft(pausedSince: $0) <= 0 } ?? false
            if content.needsAudioInBackground, !pauseExpired {
                // Billig: haelt den Player am Laufen und stellt ihn nach einer
                // Unterbrechung wieder her.
                let wasRunning = audio.isRunning
                audio.start()
                if !wasRunning, audio.isRunning, run.format == .emom {
                    // Das Audio sprang erst nach dem Start an (z.B. Anruf beendet): Die
                    // als Rueckfall geplanten EMOM-Benachrichtigungen klaengen jetzt
                    // zusaetzlich zu den Toenen der App.
                    queueSignalCall { await ReminderScheduler.cancelEMOMSignals() }
                }
                if !wasRunning, audio.isRunning, Self.usesTimerSignals(run.format) {
                    queueSignalCall { await ReminderScheduler.cancelTimerSignals() }
                }
            } else {
                // Nichts, was ein Ton ankuendigen muesste (Ende erreicht, Auf Zeit ohne
                // Limit, Zirkel-Arbeitsphase): Das stille Audio muss nicht laufen. Der
                // Endton selbst spielt auf einem eigenen Player zu Ende. Beginnt wieder
                // eine Lage mit Signalen (Zirkel-Pause, Auf Zeit: ein Haekchen zurueck),
                // startet es hier erneut - dann ist die App im Vordergrund.
                audio.stop()
            }
        }
        planPauseStop(pausedSince: pausedSince, token: token)
        let changed = content != lastSent
        #if DEBUG
        TimedWorkoutBackgroundDiagnostics.recordSync(
            tokenMatches: true, audioWanted: audioWanted, audioRunning: audio.isRunning,
            contentChanged: changed, resend: resend
        )
        #endif
        guard resend || changed else { return }
        lastSent = content
        activities.apply(
            sessionKey: run.sessionKey,
            format: run.format,
            formatName: run.formatName,
            dayName: run.dayName,
            content: content,
            texts: Self.texts(for: run.format, content: content)
        )
    }

    /// Die Player takten waehrend einer Pause nicht, deshalb ein eigener Zeitgeber (Review TR1-09). Er laeuft,
    /// solange das stille Audio die App am Leben haelt.
    private func planPauseStop(pausedSince: Date?, token: Int) {
        pauseStop?.cancel()
        pauseStop = nil
        // Auch ohne laufendes Audio: nach einer Unterbrechung startet es sonst wieder und laeuft ohne Grenze.
        guard let pausedSince, audioWanted else { return }
        let secondsLeft = PlayerTiming.pausedAudioSecondsLeft(pausedSince: pausedSince)
        pauseStop = Task { [self] in
            try? await Task.sleep(for: .seconds(secondsLeft))
            guard !Task.isCancelled, activeToken == token else { return }
            audio.stop()
        }
    }

    /// Review TR1-04: Zirkel-Pause und Intervall-Abschnitte brauchen ohne laufendes Audio Mitteilungen.
    /// Nach `sync` rufen, damit `audio.isRunning` stimmt; leer = nichts mehr ankuendigen.
    func planFallbackSignals(_ signals: [ReminderScheduler.TimerSignal], token: Int) {
        guard token == activeToken else { return }
        let needed = audio.isRunning ? [] : signals
        queueSignalCall { await ReminderScheduler.scheduleTimerSignals(needed) }
    }

    /// Planen und Abraeumen in der Reihenfolge der Aufrufe: Freie Tasks koennen sich ueberholen, und ein zu
    /// spaet ankommendes "leer" naehme alle noch ausstehenden Mitteilungen mit.
    private func queueSignalCall(_ call: @escaping @Sendable @MainActor () async -> Void) {
        let previous = signalCall
        signalCall = Task {
            await previous?.value
            await call()
        }
    }

    private static func usesTimerSignals(_ format: WorkoutTimeFormat?) -> Bool {
        format == .circuit || format == .enduranceIntervals
    }

    /// Der Player verschwindet: Audio aus, Live Activity weg.
    func end(token: Int) {
        guard token == activeToken else { return }
        tearDown()
    }

    /// Beendet den laufenden Lauf, egal wem er gehoert: App-Reset ("Alle Daten
    /// loeschen") - dort ist kein Player mehr da, der `end` riefe.
    func endAll() {
        tearDown()
        cancelOrphanedSignals()
    }

    /// Review TR1-04: Nach einem beendeten Prozess raeumt kein Lauf dessen geplante Mitteilungen ab. Wird sein
    /// Training ausserhalb des Players verworfen oder abgeschlossen, geschieht es hier.
    func cancelOrphanedSignals() {
        guard activeToken == nil else { return }
        queueSignalCall { await ReminderScheduler.cancelTimerSignals() }
        queueSignalCall { await ReminderScheduler.cancelEMOMSignals() }
    }

    private func tearDown() {
        let wasEMOM = run?.format == .emom
        let usedSignals = Self.usesTimerSignals(run?.format)
        activeToken = nil
        run = nil
        lastSent = nil
        audioWanted = false
        pauseStop?.cancel()
        pauseStop = nil
        audio.stop()
        activities.end()
        if wasEMOM {
            // Die als Rueckfall geplanten EMOM-Benachrichtigungen gehoeren zum Lauf.
            // Hier statt im Player: Das Token schuetzt einen neueren Lauf davor, dass
            // der Abgang eines alten Players dessen frisch geplante Signale loescht.
            queueSignalCall { await ReminderScheduler.cancelEMOMSignals() }
        }
        if usedSignals {
            queueSignalCall { await ReminderScheduler.cancelTimerSignals() }
        }
    }

    /// Nach einem App-Start: Eine Live Activity eines frueheren Prozesses (App
    /// beendet, waehrend ein Lauf lief) hat keinen Player mehr, der sie fuehrt.
    /// Das Aufraeumen wartet einen Moment: Der Tipp auf die Live Activity, der die App
    /// kalt startet, oeffnet das Training und startet damit einen neuen Lauf - die
    /// Reihenfolge mit diesem Aufruf ist nicht festgelegt. Laeuft nach der Frist schon
    /// ein Lauf, bleibt er (und seine Live Activity) unberuehrt.
    func endOrphans() {
        Task { [self] in
            try? await Task.sleep(for: .seconds(Self.orphanGraceSeconds))
            guard activeToken == nil else { return }
            activities.end()
        }
    }

    // MARK: - Texte

    /// Die Texte der Live Activity in der Sprache der App - bestehende Schluessel
    /// der Player, damit nichts doppelt gepflegt wird.
    private static func texts(for format: WorkoutTimeFormat, content: TimedLiveContent) -> TimedWorkoutLiveTexts {
        let phase: String
        switch content.phase {
        case .running:  phase = String(localized: "timedWorkout.running.label", bundle: .module)
        // Wiederverwendet aus den Ausdauer-Intervallen (Paket 2): dieselbe
        // vollstaendig uebersetzte "PAUSED"/"PAUSIERT"-Zustandswort, jetzt auch
        // fuer den manuellen Live-Activity-Pause-Button aller Zeitformate.
        case .paused:   phase = String(localized: "timedWorkout.enduranceIntervals.paused", bundle: .module)
        case .rest:     phase = String(localized: "timedWorkout.circuit.pauseLabel", bundle: .module)
        case .finished: phase = String(localized: "timedWorkout.forTime.finishedLabel", bundle: .module)
        }

        let total = content.counterTotal ?? content.counter
        let status: String
        switch format {
        case .amrap:
            let pattern = content.counter == 1
                ? String(localized: "timedWorkout.amrap.rounds.one", bundle: .module)
                : String(localized: "timedWorkout.amrap.rounds.other", bundle: .module)
            status = String(format: pattern, content.counter)
        case .emom:
            status = String(
                format: String(localized: "timedWorkout.emom.minuteContext", bundle: .module),
                content.counter, total
            )
        case .forTime:
            status = String(
                format: String(localized: "timedWorkout.forTime.progressContext", bundle: .module),
                content.counter, total
            )
        case .circuit:
            status = String(
                format: String(localized: "timedWorkout.circuit.roundContext", bundle: .module),
                content.counter, total
            )
        case .enduranceIntervals:
            // Paket 2: reuse desselben Rundenkontext-Texts wie Zirkel - waehrend
            // Einlaufen/Auslaufen zeigt das zwar "Runde 1/N" bzw. "Runde N/N"
            // statt eines eigenen Einlauf-/Auslauf-Texts (die Phase-Unterscheidung
            // oben kennt nur running/rest/finished, keinen eigenen Fall dafuer) -
            // bewusst als kleine Ungenauigkeit auf der sekundaeren Live-Activity-
            // Oberflaeche akzeptiert statt einer eigenen vierten Textvariante;
            // der Player selbst (`EnduranceIntervalPlayerView`) zeigt den
            // Abschnitt korrekt.
            status = String(
                format: String(localized: "timedWorkout.circuit.roundContext", bundle: .module),
                content.counter, total
            )
        }

        let nextLabel = format == .emom
            ? String(localized: "timedWorkout.emom.nextMinute", bundle: .module)
            : ""
        return TimedWorkoutLiveTexts(phase: phase, status: status, nextLabel: nextLabel)
    }
}

/// Haengt den Hintergrund-Lauf eines Players an dessen LEBENSDAUER: Liegt es als
/// `@State` im Player, ruft der Deinit `end`, sobald SwiftUI den Zustand freigibt.
///
/// Noetig, weil `onDisappear` allein nicht reicht: Bei einem Tab-Wechsel bleibt der
/// Lauf absichtlich bestehen (der Player lebt ja weiter). Wird der Player dann
/// zerstoert, waehrend er nicht sichtbar ist - "Alle Daten loeschen", "Verwerfen &
/// starten" auf dem Dashboard -, kommt kein `onDisappear` mehr, und das stille Audio
/// spielte bis zum Prozessende weiter. Das Token schuetzt wie immer einen neueren
/// Lauf: Ein `end` mit altem Token ist wirkungslos.
@available(iOS 17.0, macOS 14.0, *)
final class TimedWorkoutBackgroundRun {

    private(set) var token: Int?

    @MainActor
    func beginPreroll(soundEnabled: Bool) {
        token = TimedWorkoutBackground.shared.beginPreroll(soundEnabled: soundEnabled)
    }

    @MainActor
    func begin(sessionKey: String, format: WorkoutTimeFormat, dayName: String, soundEnabled: Bool) {
        token = TimedWorkoutBackground.shared.begin(
            sessionKey: sessionKey, format: format, dayName: dayName, soundEnabled: soundEnabled
        )
    }

    /// `startBackground()` sah in allen fuenf
    /// Zeitformat-Playern (AMRAP, EMOM, Auf Zeit, Zirkel, Endurance-Intervalle)
    /// identisch aus bis auf den `format:`-Fall — `sessionKey`/`dayName` kamen
    /// jedes Mal aus genau denselben zwei `session`-Properties. Dieser
    /// Convenience-Overload zieht NUR dieses identische Stueck zusammen; die
    /// anschliessende `syncBackground()` bleibt bewusst pro Player bestehen
    /// (unterschiedliche `TimedLiveContent`-Faelle, kein gemeinsamer Code).
    @MainActor
    func begin(for session: WorkoutSession, format: WorkoutTimeFormat, soundEnabled: Bool) {
        begin(
            sessionKey: session.backgroundSessionKey,
            format: format,
            dayName: session.displayDayName,
            soundEnabled: soundEnabled
        )
    }

    @MainActor
    func sync(_ content: TimedLiveContent, resend: Bool = false, pausedSince: Date? = nil) {
        guard let token else { return }
        TimedWorkoutBackground.shared.sync(content, token: token, resend: resend, pausedSince: pausedSince)
    }

    @MainActor
    func planFallbackSignals(_ signals: [ReminderScheduler.TimerSignal]) {
        guard let token else { return }
        TimedWorkoutBackground.shared.planFallbackSignals(signals, token: token)
    }

    @MainActor
    func end() {
        guard let token else { return }
        self.token = nil
        TimedWorkoutBackground.shared.end(token: token)
    }

    deinit {
        guard let token else { return }
        Task { @MainActor in
            TimedWorkoutBackground.shared.end(token: token)
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
extension WorkoutSession {
    /// Erkennt denselben Lauf ueber ein neu aufgebautes View hinweg: `startTime` wird
    /// beim Ende des Vorlaufs EINMAL gesetzt und aendert sich danach nicht mehr
    /// (anders als die `persistentModelID`, die sich beim ersten Speichern einer
    /// neuen Session aendern kann).
    var backgroundSessionKey: String {
        String(Int(startTime.timeIntervalSince1970))
    }
}

/// Langer Ton, wenn die Zeit eines Zeitformats ablaeuft (Deckel von AMRAP/EMOM/
/// Auf Zeit) - das Signal, auf das man bei gesperrtem Bildschirm wartet.
///
/// `overshootSeconds` ist, wie weit der Deckel schon ueberschritten ist. Nur ein
/// Ablauf, der gerade eben passiert ist, bekommt den Ton: Kehrt jemand erst
/// Minuten nach dem Ende in die App zurueck (Hintergrund-Audio aus, App war
/// angehalten), waere ein spaeter Ton falsch.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
func playTimeUpTone(overshootSeconds: Int, enabled: Bool) {
    guard enabled, PlayerTiming.isSignalDue(overshootSeconds: overshootSeconds) else { return }
    TimerSoundPlayer.shared.playLong()
}
#endif
