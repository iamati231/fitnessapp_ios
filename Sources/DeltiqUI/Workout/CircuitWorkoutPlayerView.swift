#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Combine
import DeltiqCore
import DeltiqData
import DeltiqActivities
import DeltiqHealth

/// Player fuer das Zirkel-Zeitformat (Nutzer-Feedback, Kettlebell-Komplexe):
/// feste Rundenzahl, feste konfigurierbare Pause zwischen den Runden. Anders
/// als AMRAP/EMOM/Auf-Zeit (eine gemeinsame Uhr fuer den ganzen Tag) hat der
/// Zirkel ZWEI Phasen pro Runde - eine ungezeitete Arbeitsphase (der User
/// bestimmt selbst, wann eine Runde fertig ist) und eine gezeitete Pause
/// dazwischen (`restEndDate`, groser Countdown-Ring). `circuitMode`
/// entscheidet, WIE eine Runde als fertig erkannt wird: `.fixedReps` hakt
/// jede Uebung einzeln ab und erkennt automatisch, `.toFailure` hat keine
/// feste Wiederholungszahl und braucht den manuellen "Runde beenden"-Knopf.
///
/// Peer zu `AMRAPPlayerView`/`EMOMPlayerView`/`ForTimePlayerView` in
/// `TimedWorkoutPlayerView.swift` - eigene Datei, weil die Zwei-Phasen-
/// Logik (Arbeit + Pause) mehr eigenen State braucht als die anderen drei.
@available(iOS 17.0, macOS 14.0, *)
struct CircuitPlayerView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation
    @Environment(HealthKitController.self) private var healthKit
    @Environment(PRNotificationCenter.self) private var prNotifications
    @AppStorage("pref_pr_celebrations") private var prCelebrationsEnabled: Bool = true
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    /// Nutzer-Feedback: der Timer muss auch dann korrekt weiterlaufen, wenn
    /// die App im Hintergrund war - gleiches Muster wie bei den anderen drei
    /// Playern (siehe `restEndDate`/`checkRestElapsed()` unten).
    @Environment(\.scenePhase) private var scenePhase

    @State private var roundsCompleted = 0
    @State private var isFinished = false
    @State private var showingDiscardConfirm = false
    @State private var saveErrorMessage: String?
    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.pauseOffset`/
    /// `.pauseStart` (TimedWorkoutPlayerView.swift) fuer die volle Begruendung
    /// des Grundmusters. Zirkel-Besonderheit: eine Pause ist NUR waehrend der
    /// Arbeitsphase gueltig (`restEndDate == nil`) - das Live-Activity-Widget
    /// (Task 4 dieses Plans) zeigt den Pause-Knopf nur bei `.running`, waehrend
    /// der Pause einen Skip-Knopf. `handleIntentCommand(.pause)` gated das
    /// entsprechend; `completeCurrentRound()` raeumt eine trotzdem noch offene
    /// Pause VOR dem Rundenwechsel auf (siehe dort), damit nie beides
    /// gleichzeitig gilt.
    @State private var pauseOffset: TimeInterval = 0
    @State private var pauseStart: Date?
    /// Audit Z4-01: nach dem Speichern liegt die Summary ueber dem Player - Takt, App-Status
    /// und Live-Activity-Knoepfe duerfen dann nichts mehr veraendern.
    @State private var hasSaved = false
    /// Review-Fix 3: siehe `AMRAPPlayerView.relayBridge`
    /// (TimedWorkoutPlayerView.swift) - identisches Muster.
    @State private var relayBridge = WorkoutIntentRelayBridge()

    /// `.fixedReps`: welche Uebungen der LAUFENDEN Runde schon abgehakt
    /// sind. Anders als `ForTimePlayerView.checkedRounds` (kumulativ ueber
    /// die ganze Session) wird das bei jedem Rundenwechsel wieder geleert -
    /// eine Zirkel-Runde ist ein abgeschlossener Zyklus, keine fortlaufende
    /// Zaehlung.
    @State private var checkedInRound: [PersistentIdentifier: Int] = [:]

    /// `nil` = gerade wird eine Runde gearbeitet, non-nil = Pause laeuft,
    /// Ende der Pause. Wanduhr-Anker wie `session.startTime` bei den
    /// anderen Playern - ueberlebt Hintergrund/Resume korrekt.
    @State private var restEndDate: Date?
    /// Write-Once-Flags pro Pause (bei jedem `beginRest()` zurueckgesetzt) -
    /// gleiches Muster wie `AMRAPPlayerView.hasFiredLastMinuteWarning`.
    @State private var hasFiredRest60 = false
    @State private var hasFiredRest30 = false

    @State private var prerollRemaining: Int
    private let prerollTotal: Int
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// Hintergrund-Lauf (stilles Audio + Live Activity), siehe
    /// `TimedWorkoutBackground`. Haengt an der Lebensdauer des Players: Wird er
    /// zerstoert, waehrend er nicht sichtbar ist (anderer Tab, dann App-Reset oder
    /// "Verwerfen & starten"), ruft kein `onDisappear` mehr `end()` - der Deinit des
    /// Handles raeumt dann auf.
    @State private var background = TimedWorkoutBackgroundRun()

    /// Siehe ausfuehrliche Begruendung bei
    /// `AMRAPPlayerView.init` - "Training fortsetzen" erzeugt eine
    /// komplett neue View-Instanz fuer dieselbe Session, jedes `@State`
    /// faellt auf seinen Default zurueck. `session.circuitRoundsCompleted`
    /// ist `nil` bis zum ALLERERSTEN echten Start (`finishPreroll`, bei
    /// Vorlauf "Aus" `startWithoutPrerollIfNeeded`) - ein Nicht-nil-Wert
    /// beweist also "schon gestartet". Stellt zusaetzlich wieder her, ob gerade eine Pause
    /// lief (`circuitRestEndDate`) und welche Uebungen der laufenden Runde
    /// schon abgehakt waren (`circuitCurrentRoundCheckedRaw`).
    init(session: WorkoutSession) {
        self.session = session
        let isValid = session.modelContext != nil
        guard isValid else {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            return
        }
        // Vorlauf "Aus" auch ohne Marker: Sessions von vor `startWithoutPrerollIfNeeded` haben keinen.
        if session.circuitRoundsCompleted != nil || storedPrerollSeconds() == 0 {
            // Audit S6-01: ohne den gespeicherten Stand zaehlten beendete Pausen wieder mit.
            let pause = WorkoutPauseStore.load(sessionStart: session.startTime)
            _pauseOffset = State(initialValue: pause.offset)
            _pauseStart = State(initialValue: pause.since)
        }
        if let existingRounds = session.circuitRoundsCompleted {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            _roundsCompleted = State(initialValue: existingRounds)
            // Audit-Fund Modul 20: ohne dies bleibt isFinished nach Resume
            // faelschlich false, obwohl die letzte Runde schon persistiert
            // ist - completeCurrentRound() koennte sonst ein zweites Mal
            // durchlaufen (siehe Guard dort).
            _isFinished = State(initialValue: existingRounds >= (session.contentSnapshotCircuitRounds ?? defaultCircuitRounds()))
            _restEndDate = State(initialValue: session.circuitRestEndDate)
            // Ohne das hier haetten beide Flags nach
            // einem View-Neuaufbau waehrend einer laufenden Pause immer
            // false, selbst wenn ihre Schwelle in der vorigen Instanz schon
            // gefeuert hatte - checkRestElapsed() wuerde sie sofort erneut
            // ausloesen (siehe deren identisches Gate restSeconds > 60/30).
            if let end = session.circuitRestEndDate {
                let remaining = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
                let total = Self.restSeconds(for: session)
                _hasFiredRest60 = State(initialValue: total > 60 && remaining <= 60)
                _hasFiredRest30 = State(initialValue: total > 30 && remaining <= 30)
            }
            if let raw = session.circuitCurrentRoundCheckedRaw {
                // P8 Stufe-2: ueber die statische, snapshot-first
                // Hilfsfunktion (self.resolvedExercises waere hier noch
                // nicht erreichbar) - schuetzt vor Fehlzuordnung nach einer
                // externen Umsortierung des Tages.
                let exercisesAtInit = Self.resolvedExercises(for: session)
                _checkedInRound = State(initialValue: Self.decodeCheckedInRound(raw, exercises: exercisesAtInit))
            }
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

    internal var isSessionStillValid: Bool { session.modelContext != nil }

    /// Serialisiert, welche Uebungen der laufenden Runde abgehakt sind, als
    /// kommagetrennte `orderIndex`-Liste. P8 Stufe-2-Nachbesserung:
    /// `orderIndex` ist der EINGEFRORENE Snapshot-Wert (`entry.orderIndex`),
    /// nicht mehr `exercise.orderIndex` live — die ursprüngliche Annahme
    /// ("ändert sich während einer laufenden Session nicht") galt nur für
    /// diesen Player selbst; eine externe Umsortierung über `DayEditorView`
    /// verschiebt den LIVEN `orderIndex` sehr wohl (siehe `ForTimePlayerView`
    /// fuer dieselbe Korrektur). Anders als `ForTimePlayerView`s Format
    /// braucht es keine Anzahl pro Uebung (binaer: abgehakt oder nicht),
    /// daher genuegt die reine Liste. "-"-Platzhalter fuer "nichts
    /// abgehakt" - ein leerer String wuerde beim CSV-Roundtrip zu `nil`
    /// normalisiert (siehe `ForTimePlayerView`s identische Begruendung).
    private static func encodeCheckedInRound(
        _ checked: [PersistentIdentifier: Int],
        exercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)]
    ) -> String {
        let indices = exercises.compactMap { pair -> String? in
            guard (checked[pair.exercise.persistentModelID] ?? 0) > 0 else { return nil }
            return "\(pair.entry.orderIndex)"
        }
        return indices.isEmpty ? "-" : indices.joined(separator: ",")
    }

    private static func decodeCheckedInRound(
        _ raw: String,
        exercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)]
    ) -> [PersistentIdentifier: Int] {
        guard raw != "-", !raw.isEmpty else { return [:] }
        var result: [PersistentIdentifier: Int] = [:]
        for piece in raw.split(separator: ",") {
            guard let orderIndex = Int(piece), let match = exercises.first(where: { $0.entry.orderIndex == orderIndex }) else { continue }
            result[match.exercise.persistentModelID] = 1
        }
        return result
    }

    /// P8 Stufe-2 (Resume-Isolation): Mitgliedschaft/Reihenfolge/Identität
    /// kommen aus dem eingefrorenen Snapshot dieser Session, aufgelöst
    /// gegen die aktuell noch existierenden Live-Objekte
    /// (`SessionContentResolver`) — siehe `AMRAPPlayerView.resolvedExercises`
    /// für die volle Begründung. Entfernte Übungen werden stillschweigend
    /// ausgelassen (kein `ExerciseLog`-Pfad hier, der eine sichtbare
    /// Markierung bräuchte).
    private var resolvedExercises: [(entry: TrainingDayContentSnapshot.ExerciseEntry, exercise: Exercise)] {
        Self.resolvedExercises(for: session)
    }
    /// Statisch, damit `init` sie vor dem Setzen aller Stored Properties
    /// aufrufen kann (`self.resolvedExercises` wäre dort nicht erlaubt).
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
    // P8 Stufe-2: snapshot-first — `circuitMode` steuert die TATSÄCHLICHE
    // Rundenabschluss-Logik (`.toFailure` vs. `.fixedReps`), nicht nur die
    // Anzeige; `totalRounds`/`restSeconds` ebenso die Timer-/Abschlusslogik.
    private var totalRounds: Int { session.contentSnapshotCircuitRounds ?? defaultCircuitRounds() }
    private var restSeconds: Int { Self.restSeconds(for: session) }
    private static func restSeconds(for session: WorkoutSession) -> Int {
        session.contentSnapshotCircuitRestSeconds ?? defaultCircuitRestSeconds()
    }
    private var circuitMode: CircuitRoundMode { session.contentSnapshotCircuitMode ?? .fixedReps }
    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.effectiveStart`
    /// (TimedWorkoutPlayerView.swift). Nur fuer die ARBEITSPHASEN-Gesamtzeit
    /// relevant (`TimedLiveContent.circuit(anchor:)`) - die Pausen-Uhr
    /// zwischen den Runden (`restEndDate`) ist ein eigener, absoluter Anker,
    /// den eine Pause laut Zirkel-Design nie unterbricht (siehe `pauseStart`-
    /// Kommentar oben).
    private var effectiveStart: Date { session.startTime.addingTimeInterval(pauseOffset) }

    private var pillLabel: String {
        String(localized: "timedWorkout.circuit.pillLabel", bundle: .module)
    }

    private var roundContextText: String {
        // Waehrend der Arbeitsphase zeigt es die Runde, an der gerade
        // gearbeitet wird (`roundsCompleted + 1`), waehrend der Pause die
        // zuletzt ABGESCHLOSSENE Runde - beides liest sich als "wo stehe
        // ich gerade", nicht als off-by-one-Fehler.
        let displayedRound = restEndDate != nil ? roundsCompleted : min(roundsCompleted + 1, totalRounds)
        return String(format: String(localized: "timedWorkout.circuit.roundContext", bundle: .module), displayedRound, totalRounds).uppercased(with: .current)
    }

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
                eyebrow: pillLabel.uppercased(with: .current),
                title: session.displayDayName,
                onBack: { dismiss() },
                actions: [sessionMenuAction]
            )

            VStack(alignment: .leading, spacing: 18) {
                if prerollRemaining > 0 {
                    timedWorkoutPrerollCard(remaining: prerollRemaining, total: prerollTotal)
                    timedWorkoutPrerollExerciseList(exercises)
                } else if let restEndDate {
                    restContent(restEndDate)
                } else {
                    workingContent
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
        // identisches `.onReceive` statt eines rohen `.task {}`
        // (TimedWorkoutPlayerView.swift).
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
            // Live-Activity-Pause-Feature: waehrend der Pause (nur in der
            // Arbeitsphase moeglich, siehe `pauseStart`-Kommentar oben) steht
            // die Gesamtzeit - kein Pieps, kein Resend.
            guard pauseStart == nil else { return }
            guard !isFinished else { return }
            // Review-Fund (Zirkel-Feature): der Sekunden-Pieps darf NUR hier
            // im Tick-Handler leben, nicht in `checkRestElapsed()` selbst -
            // die Funktion wird auch vom `scenePhase`-Ruecksprung gerufen
            // (gleich unten), und `Timer.publish` kann kurz danach fuer
            // DIESELBE aufgerundete Sekunde nochmal feuern. Ohne diese
            // Trennung wuerde der Pieps beim Rueckkehren aus dem Hintergrund
            // gelegentlich doppelt erklingen. Exakt dasselbe Muster wie
            // `EMOMPlayerView`s Zehn-Sekunden-Pieps, der ebenfalls nur im
            // Tick-`onReceive` steht, waehrend `resyncMinuteState()` (dessen
            // Pendant zu `checkRestElapsed()`) von beiden Stellen gerufen
            // wird, aber selbst stumm bleibt.
            if timerSoundEnabled, let remaining = remainingRestSeconds(), (1...10).contains(remaining) {
                TimerSoundPlayer.shared.playShort()
            }
            checkRestElapsed()
            syncBackground()
        }
        // Nutzer-Feedback: sofortige Pruefung beim Ruecksprung aus dem
        // Hintergrund statt bis zum naechsten Tick zu warten - gleiches
        // Muster wie bei den anderen drei Playern.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, !hasSaved else { return }
            // Live-Activity-Pause-Feature: wie bei AMRAP - der Pausen-Check
            // bleibt waehrend einer laufenden Pause aus (kann laut Zirkel-
            // Design ohnehin nur in der Arbeitsphase gelten, `remainingRest-
            // Seconds()` waere also schon `nil`), der Resend laeuft immer.
            if pauseStart == nil {
                checkRestElapsed()
            }
            syncBackground(resend: true)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                // Review-Fix 1: mirrors syncBackground's own `.paused`-Bedingung
                // 1:1 (pauseStart-Kommentar oben) - Banner statt Bar-Ersatz, die
                // bestehenden Baende (Checkbox/"Runde beenden") bleiben laut
                // Design auch waehrend der Pause bedienbar.
                if pauseStart != nil, restEndDate == nil, !isFinished {
                    TimedWorkoutPausedBanner { handleIntentCommand(.resume) }
                }
                if prerollRemaining > 0 {
                    timedWorkoutPrerollStartBar { finishPreroll() }
                } else if isFinished {
                    // Review TR1-11: scheiterte das Speichern, geht es auch hier unten.
                    finishBar
                } else if restEndDate != nil {
                    restSkipBar
                } else if circuitMode == .toFailure {
                    roundActionBar
                } else {
                    fixedRepsProgressBar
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

    @ViewBuilder
    private var workingContent: some View {
        // `exercises` re-invokes SessionContentResolver.resolve(...)
        // on every access; the ForEach below additionally re-read
        // `exercises.count` inside its own row closure (N+1 re-walks for N
        // exercises). Snapshot once, matching the pattern ActiveWorkoutView
        // already uses for the same resolver call.
        let exercises = self.exercises

        DeltiqContextRow([
            DeltiqContextItem(String(localized: pauseStart != nil ? "timedWorkout.enduranceIntervals.paused" : "timedWorkout.running.label", bundle: .module), style: .accent),
            DeltiqContextItem(roundContextText, style: .accent)
        ])

        DeltiqSection {
            ForEach(Array(exercises.enumerated()), id: \.element.persistentModelID) { index, exercise in
                if circuitMode == .fixedReps {
                    exerciseCheckRow(exercise, showsDivider: index != exercises.count - 1)
                } else {
                    DeltiqRow(
                        label: exercise.displayName,
                        value: timedFormatTargetLabel(repsMin: entry(for: exercise).repsMin, isTimeBased: entry(for: exercise).isTimeBased),
                        showsDivider: index != exercises.count - 1
                    )
                }
            }
            timedWorkoutHintRow(String(
                localized: circuitMode == .fixedReps
                    ? "timedWorkout.circuit.fixedRepsHint"
                    : "timedWorkout.circuit.toFailureHint",
                bundle: .module
            ))
        }
    }

    private func exerciseCheckRow(_ exercise: Exercise, showsDivider: Bool) -> some View {
        let checked = (checkedInRound[exercise.persistentModelID] ?? 0) > 0
        let targetEntry = entry(for: exercise)
        return VStack(spacing: 0) {
            Button {
                toggleExerciseChecked(exercise)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.displayName)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.primary)
                        Text(timedFormatTargetLabel(repsMin: targetEntry.repsMin, isTimeBased: targetEntry.isTimeBased))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.Deltiq.textSecondary)
                    }
                    Spacer()
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(checked ? Color.Deltiq.success : Color.Deltiq.textTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Audit-Fund Modul 20: Icon trug den Abhak-Status, VoiceOver las nur den
            // vom SF-Symbol-Namen generierten Text vor statt eines verlaesslichen Status.
            .accessibilityAddTraits(checked ? .isSelected : [])
            if showsDivider {
                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
            }
        }
    }

    @ViewBuilder
    private func restContent(_ restEndDate: Date) -> some View {
        DeltiqContextRow([
            DeltiqContextItem(String(localized: "timedWorkout.circuit.pauseLabel", bundle: .module), style: .accent),
            DeltiqContextItem(roundContextText, style: .neutral)
        ])

        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(restEndDate.timeIntervalSince(context.date).rounded(.up)))
            DeltiqCard(accentEdge: true) {
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .stroke(Color.Deltiq.fill, lineWidth: 11)
                        Circle()
                            .trim(from: 0, to: restSeconds > 0 ? CGFloat(remaining) / CGFloat(restSeconds) : 0)
                            .stroke(Color.deltiqOrange, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(remaining)")
                            .font(.system(size: 56, weight: .heavy))
                            .fitnessNumberStyle()
                            .foregroundStyle(Color.primary)
                    }
                    .frame(width: 200, height: 200)
                    Text("timedWorkout.circuit.pauseLabel", bundle: .module)
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(1.0)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        }

        DeltiqSection {
            timedWorkoutHintRow(String(localized: "timedWorkout.circuit.pauseHint", bundle: .module))
        }
    }

    /// Punkte-Menue mit zwei Eintraegen statt nur Verwerfen (README 2.10/19e):
    /// "Speichern" sichert den aktuellen Stand jederzeit ohne Rueckfrage,
    /// "Verwerfen" bleibt destruktiv mit Bestaetigung wie bisher.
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

    /// Gemeinsamer Speicherpfad fuer den Menue-Eintrag UND das natuerliche
    /// Ende (letzte Runde abgeschlossen) — `completedTarget` spiegelt exakt,
    /// ob `isFinished` zum Zeitpunkt des Aufrufs schon (alle Runden
    /// geschafft) oder noch nicht (vorzeitig ueber das Menue) erreicht war.
    private func saveNow() {
        // Audit-Fix Modul 20 (wie AMRAP/EMOM/ForTime in TimedWorkoutPlayerView):
        // das Menu ist auch waehrend des Vorlaufs aktiv, der echte Lauf hat
        // dann aber noch nicht begonnen.
        guard prerollRemaining == 0 else { return }
        guard !hasSaved else { return }
        session.circuitRoundsCompleted = roundsCompleted
        session.completedTarget = isFinished
        session.timeFormatSnapshot = .circuit
        if !finishTimedSession(
            session, modelContext: modelContext, healthKit: healthKit,
            prNotifications: prNotifications, navigation: navigation,
            prCelebrationsEnabled: prCelebrationsEnabled,
            pausedSeconds: pauseOffset + (pauseStart.map { Date().timeIntervalSince($0) } ?? 0)
        ) {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        } else {
            hasSaved = true
        }
    }

    /// README 2.15/23b-23c: Uebergang von Vorlauf in den echten Lauf.
    /// `session.circuitRoundsCompleted = 0` markiert hier zuverlaessig
    /// "diese Session hat jetzt begonnen", der Wert war bis hierher `nil`.
    private func finishPreroll() {
        prerollRemaining = 0
        finishTimedWorkoutPreroll(
            session: session, modelContext: modelContext, timerSoundEnabled: timerSoundEnabled,
            saveErrorMessage: $saveErrorMessage,
            markStarted: { session.circuitRoundsCompleted = 0 },
            afterSave: { startBackground() }
        )
    }

    private func startWithoutPrerollIfNeeded() {
        guard session.circuitRoundsCompleted == nil else { return }
        storeTimedWorkoutStartMarker(
            modelContext: modelContext, saveErrorMessage: $saveErrorMessage,
            markStarted: { session.circuitRoundsCompleted = 0 }
        )
    }

    /// Hintergrund-Lauf (stilles Audio + Live Activity) starten bzw. beim
    /// Wiederaufnehmen ("Training fortsetzen") wieder aufnehmen - erst, wenn die Uhr
    /// laeuft: `session.startTime` ist erst nach dem Vorlauf der Anker.
    private func startBackground() {
        background.begin(for: session, format: .circuit, soundEnabled: timerSoundEnabled)
        syncBackground()
        planRestSignal()
    }

    /// Billig genug fuer jeden Tick: `TimedLiveContent` aendert sich nur beim
    /// Wechsel zwischen Arbeit und Pause und beim Rundenwechsel (die Uhren zaehlt
    /// das System selbst).
    ///
    /// Live-Activity-Pause-Feature: der manuelle `.paused`-Zweig greift NUR,
    /// solange weder die Pause (Zirkel-Rundenpause, `restEndDate`) noch das
    /// Ende schon Vorrang haben - beide kann `toggleExerciseChecked()`/
    /// `roundActionBar` jederzeit in-app ausloesen, auch waehrend
    /// `pauseStart` eigentlich noch gesetzt ist (siehe `completeCurrentRound()`,
    /// das eine solche Pause aber bereits VOR diesem Aufruf aufraeumt - dieser
    /// zusaetzliche Check hier ist defensiv, kein zweiter Mechanismus).
    /// `runEnd` bleibt bewusst `nil`: `.circuit()` setzt es fuer KEINE Phase
    /// (der Zirkel kennt keinen Deckel) - derselbe Wert, den `.running` der
    /// Arbeitsphase ohnehin schon hat, also keine Verhaltensaenderung durch
    /// die Pause.
    private func syncBackground(resend: Bool = false) {
        if pauseStart != nil, restEndDate == nil, !isFinished {
            let frozenNow = pauseStart ?? Date()
            background.sync(
                TimedLiveContent(
                    phase: .paused,
                    clock: .frozen(seconds: max(0, Int(frozenNow.timeIntervalSince(effectiveStart)))),
                    runStart: session.startTime,
                    counter: min(roundsCompleted + 1, totalRounds),
                    counterTotal: totalRounds
                ),
                resend: resend
            )
            return
        }
        background.sync(
            TimedLiveContent.circuit(
                anchor: effectiveStart,
                restEnd: restEndDate,
                restSeconds: restSeconds,
                roundsCompleted: roundsCompleted,
                totalRounds: totalRounds,
                isFinished: isFinished,
                now: Date()
            ),
            resend: resend
        )
    }

    /// Live-Activity-Pause-Feature: siehe `AMRAPPlayerView.handleIntentCommand`
    /// (TimedWorkoutPlayerView.swift) fuer das Grundmuster. Zirkel-Besonderheiten:
    /// `.pause` gated zusaetzlich auf `restEndDate == nil` (siehe `pauseStart`-
    /// Kommentar oben), `.skipPhase` ist hier - anders als bei den anderen drei
    /// Playern - der eigentliche Nutzlast-Fall und ruft die bestehende
    /// Skip-Rest-Funktion `endRest()` auf.
    @MainActor
    private func handleIntentCommand(_ cmd: WorkoutIntentRelay.Command) {
        guard !hasSaved else { return }
        switch cmd {
        case .pause:
            guard pauseStart == nil, prerollRemaining == 0, !isFinished, restEndDate == nil else { return }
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
            // Das Widget zeigt den Skip-Knopf nur waehrend `.rest`; ein
            // verspaetetes/verwaistes Kommando (z.B. knapp nach Rundenende)
            // darf trotzdem nichts anrichten.
            guard restEndDate != nil, !isFinished else { return }
            endRest()
        }
    }

    /// Anders als bei AMRAP/EMOM/Auf-Zeit ist die ARBEITSPHASE selbst nicht
    /// gezeitet - der User bestimmt selbst, wann eine Runde fertig ist
    /// (per Checkbox-Auto-Erkennung bei `.fixedReps` oder manuell bei
    /// `.toFailure`). Nur die PAUSE zwischen den Runden hat eine Uhr,
    /// deshalb kein "Deckel erreicht"-Check hier wie bei den anderen
    /// Formaten - siehe stattdessen `checkRestElapsed()`.
    private func toggleExerciseChecked(_ exercise: Exercise) {
        let key = exercise.persistentModelID
        let alreadyChecked = (checkedInRound[key] ?? 0) > 0
        checkedInRound[key] = alreadyChecked ? 0 : 1
        // TestingBot-Regressionscheck (Block B, Deltiq-Abnahme): ohne
        // `context.save()` uebersteht diese Mutation keinen echten
        // Kaltstart (siehe TimedWorkoutPlayerView.completeRound()-Doku,
        // identisches Muster).
        session.circuitCurrentRoundCheckedRaw = Self.encodeCheckedInRound(checkedInRound, exercises: resolvedExercises)
        // Fehler sichtbar machen, das Haekchen selbst aber NICHT
        // zurueckdrehen (real abgehakt, siehe AMRAPs `completeRound()`-
        // Begruendung).
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        DeltiqHaptics.timerNotify(.success)
        guard !alreadyChecked else { return }   // Nur beim NEUEN Abhaken pruefen, nicht beim Zurueck-Abhaken.
        if exercises.allSatisfy({ (checkedInRound[$0.persistentModelID] ?? 0) > 0 }) {
            completeCurrentRound()
        }
    }

    /// Gemeinsamer Pfad fuer die automatische Rundenerkennung (`.fixedReps`,
    /// alle Uebungen abgehakt) UND den manuellen "Runde beenden"-Knopf
    /// (`.toFailure`, oder als Override bei `.fixedReps`). Letzte Runde
    /// speichert direkt durch - anders als AMRAP's Deckel gibt es hier
    /// keine "angebrochene Runde" (die Arbeitsphase ist ungezeitet, eine
    /// Runde ist immer entweder fertig oder noch gar nicht beendet), also
    /// auch keinen Grund fuer einen zusaetzlichen Review-Schritt vor dem
    /// Speichern.
    private func completeCurrentRound() {
        // Audit-Fund Modul 20: ohne diesen Guard kann ein erneuter Aufruf
        // (z.B. nach Resume mit stale isFinished, siehe init()) die letzte
        // Runde ein zweites Mal abschliessen und finishTimedSession() samt
        // PR-Erkennung/Summary-Navigation doppelt durchlaufen lassen.
        guard roundsCompleted < totalRounds else { return }
        // Live-Activity-Pause-Feature: eine Pause gilt laut Design nur in der
        // Arbeitsphase (siehe `pauseStart`-Kommentar oben) - die In-App-Checkboxen/
        // der "Runde beenden"-Knopf bleiben aber auch waehrend einer noch offenen
        // Live-Activity-Pause bedienbar (keine In-App-Sperre durch die Pause).
        // Ohne dieses Aufraeumen bliebe `pauseStart` fuer immer gesetzt, sobald der
        // User so eine Runde abschliesst, OHNE vorher ueber die Live Activity
        // "Weiter" zu tippen - `handleIntentCommand(.pause)` liesse sich dann nie
        // wieder ausloesen (`guard pauseStart == nil`), obwohl die naechste
        // Arbeitsphase laengst wieder laeuft.
        if let start = pauseStart {
            pauseOffset += Date().timeIntervalSince(start)
            pauseStart = nil
            storePause()
        }
        roundsCompleted += 1
        session.circuitRoundsCompleted = roundsCompleted
        // Fehler sichtbar machen, die gezaehlte Runde aber NICHT
        // zurueckdrehen (real geschafft).
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        DeltiqHaptics.timerNotify(.success)
        if roundsCompleted >= totalRounds {
            isFinished = true
            saveNow()
        } else {
            beginRest()
        }
    }

    /// Nutzer-Feedback: der Uebergang in die Pause muss auffallen ("der
    /// User soll darauf aufmerksam gemacht werden, dass eine Pause folgt")
    /// - eigene Haptik + langer Ton HIER, direkt am Uebergang, zusaetzlich
    /// zum Erfolgs-Feedback aus `completeCurrentRound()` unmittelbar davor.
    private func beginRest() {
        checkedInRound = [:]
        session.circuitCurrentRoundCheckedRaw = nil
        let end = Date().addingTimeInterval(TimeInterval(restSeconds))
        restEndDate = end
        session.circuitRestEndDate = end
        // TestingBot-Regressionscheck (Block B, Deltiq-Abnahme): wie
        // `completeCurrentRound()` oben - ohne Save uebersteht weder das
        // Zuruecksetzen von `circuitCurrentRoundCheckedRaw` noch der neue
        // Pausen-Anker einen echten Kaltstart.
        // Fehler sichtbar machen, Pausen-Uebergang selbst NICHT
        // zurueckgesetzt.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        hasFiredRest60 = false
        hasFiredRest30 = false
        DeltiqHaptics.timerNotify(.warning)
        if timerSoundEnabled {
            TimerSoundPlayer.shared.playLong()
        }
        syncBackground()
        planRestSignal()
    }

    private func endRest() {
        // Review TR1-06: eine laengst abgelaufene Pause (spaete Rueckkehr) endet still.
        let signalDue = restEndDate.map { PlayerTiming.isSignalDue(end: $0) } ?? true
        restEndDate = nil
        session.circuitRestEndDate = nil
        // Fehler sichtbar machen, Pausen-Ende selbst NICHT
        // zurueckgesetzt.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        if signalDue {
            DeltiqHaptics.timerNotify(.success)
            if timerSoundEnabled {
                TimerSoundPlayer.shared.playLong()
            }
        }
        syncBackground()
        planRestSignal()
    }

    /// Review TR1-04: ohne laufendes Hintergrund-Audio meldet eine Mitteilung das Pausenende. Ohne laufende
    /// Pause raeumt der Aufruf sie ab.
    private func planRestSignal() {
        var signals: [ReminderScheduler.TimerSignal] = []
        if timerSoundEnabled, let remaining = remainingRestSeconds(), remaining > 0 {
            signals = [ReminderScheduler.TimerSignal(
                delaySeconds: remaining,
                title: String(localized: "rest.notification.title", bundle: .module),
                body: String(
                    format: String(localized: "timedWorkout.circuit.roundContext", bundle: .module),
                    min(roundsCompleted + 1, totalRounds), totalRounds
                )
            )]
        }
        background.planFallbackSignals(signals)
    }

    /// Wanduhr-Ablesung der laufenden Pause, `nil` wenn gerade keine Pause
    /// laeuft. Geteilt zwischen dem Tick-Handler (Sekunden-Pieps, siehe
    /// dortiger Kommentar) und `checkRestElapsed()` - EINE Quelle der
    /// Wahrheit statt zweier parallel berechneter Werte, die bei
    /// unterschiedlichen `Date()`-Aufrufen leicht auseinanderlaufen koennten.
    private func remainingRestSeconds(at now: Date = Date()) -> Int? {
        guard let restEndDate else { return nil }
        return max(0, Int(restEndDate.timeIntervalSince(now).rounded(.up)))
    }

    /// Nutzer-Feedback: Pieps-Schema "beim Start, bei 60, bei 30, dann jede
    /// Sekunde von 10 auf 0". Der Start-Pieps sitzt in `beginRest()`
    /// (Uebergangs-Moment, kein Tick-Check noetig), der Sekunden-Pieps lebt
    /// im Tick-Handler in `body` (siehe dortiger Kommentar, warum er NICHT
    /// hier stehen darf) - hier nur die 60/30-Schwellen und der Uebergang
    /// bei Ablauf. `restSeconds > 60`/`> 30` blendet die jeweilige Schwelle
    /// aus, wenn die konfigurierte Pause gar nicht so lang ist - sonst
    /// wuerde eine 45s-Pause sofort beim Start ein zweites Mal (redundant
    /// zum Start-Pieps) bei "60" ausloesen. Wird sowohl vom Tick ALS AUCH
    /// vom `scenePhase`-Ruecksprung gerufen - deshalb bleiben 60/30
    /// Write-Once-Flag-geschuetzt (ein zweifacher Aufruf fuer denselben
    /// Schwellenwert darf nicht zweimal piepen), waehrend der Sekunden-Pieps
    /// diesen Schutz nicht braucht, weil er hier gar nicht mehr steht.
    private func checkRestElapsed() {
        guard let remaining = remainingRestSeconds() else { return }
        if restSeconds > 60, remaining <= 60, remaining > 0, !hasFiredRest60 {
            hasFiredRest60 = true
            if timerSoundEnabled { TimerSoundPlayer.shared.playShort() }
        }
        if restSeconds > 30, remaining <= 30, remaining > 0, !hasFiredRest30 {
            hasFiredRest30 = true
            if timerSoundEnabled { TimerSoundPlayer.shared.playShort() }
        }
        if remaining <= 0 {
            endRest()
        }
    }

    private var restSkipBar: some View {
        Button {
            endRest()
        } label: {
            Text("timedWorkout.circuit.skipRest", bundle: .module)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .deltiqButtonStyle()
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

    /// `.toFailure`s einziger Weg, eine Runde zu beenden (keine feste
    /// Wiederholungszahl, die sich automatisch erkennen liesse) - bei
    /// `.fixedReps` bewusst NICHT zusaetzlich angeboten (siehe
    /// `fixedRepsProgressBar`), um nicht zwei widerspruechliche Wege
    /// ("Checkbox" vs. "Knopf, obwohl noch nicht alle abgehakt") nebeneinander
    /// zu haben.
    private var roundActionBar: some View {
        Button {
            completeCurrentRound()
        } label: {
            Text("timedWorkout.circuit.finishRound", bundle: .module)
                .font(.headline.weight(.bold))
                .foregroundStyle(Color.deltiqOnOrange)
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

    /// `.fixedReps` braucht keinen zusaetzlichen Knopf - die Checkboxen oben
    /// SIND die Interaktion, ein "Runde beenden"-Knopf daneben waere
    /// zweideutig (erzwingt er alle Haekchen, oder ignoriert er sie?). Reine
    /// Fortschritts-Anzeige statt eines Knopfes.
    private var fixedRepsProgressBar: some View {
        let checkedCount = exercises.filter { (checkedInRound[$0.persistentModelID] ?? 0) > 0 }.count
        return Text(String(format: String(localized: "timedWorkout.circuit.checkedProgress", bundle: .module), checkedCount, exercises.count))
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.Deltiq.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }
}
#endif
