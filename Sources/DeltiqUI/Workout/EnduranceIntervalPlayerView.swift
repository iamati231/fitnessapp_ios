#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqActivities
import DeltiqHealth

/// Player fuer Paket 2 (Laufcoach-Konzept, `WorkoutTimeFormat.
/// enduranceIntervals`): Einlaufen -> N x (Belastung/Erholung) -> Auslaufen.
/// Anders als `CircuitPlayerView` (eine ungezeitete Arbeitsphase + eine
/// gezeitete Pause) sind hier ALLE vier Abschnitte potenziell gezeitet -
/// nur die Belastungsphase kann je nach Konfiguration auch ungezeitet sein
/// (Strecken- oder offenes Ziel, `isWorkTimed`). Kein Uebungs-Bezug (anders
/// als Zirkel/AMRAP/EMOM): die Einheit selbst IST die Uebung (Laufen/
/// Radfahren), es gibt keine Pro-Runde-Uebungsliste zum Abhaken.
///
/// Peer zu `CircuitPlayerView` - eigene Datei aus demselben Grund (eigener
/// State fuer die Vier-Phasen-Logik).
@available(iOS 17.0, macOS 14.0, *)
struct EnduranceIntervalPlayerView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation
    @Environment(HealthKitController.self) private var healthKit
    @Environment(PRNotificationCenter.self) private var prNotifications
    @AppStorage("pref_pr_celebrations") private var prCelebrationsEnabled: Bool = true
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    @Environment(\.scenePhase) private var scenePhase

    @State private var phase: EnduranceIntervalPhase = .warmup
    @State private var currentRoundNumber = 1
    @State private var roundsCompleted = 0
    @State private var phaseEndDate: Date?
    /// Geplantes Ende, wenn der letzte Abschnitt beim Nachholen schon vorbei war: die Dauer zaehlt nicht die Zeit danach.
    @State private var finishedAt: Date?
    @State private var pausedRemainingSeconds: Int?
    /// Kumulierte Pausendauer ueber den gesamten Lauf, analog `CircuitPlayerView.
    /// pauseOffset`/`.pauseStart` — `pausedRemainingSeconds` haelt nur die
    /// Restzeit der AKTUELLEN Phase fest, nicht die Gesamtpausendauer. Ohne
    /// das floss eine Pause (z.B. eine Ampel waehrend eines Laufs) als aktive
    /// Zeit in die geloggte/HealthKit-exportierte Dauer ein.
    @State private var pauseOffset: TimeInterval = 0
    @State private var pauseStart: Date?
    /// Audit Z4-01: nach dem Speichern liegt die Summary ueber dem Player - Takt und
    /// App-Status duerfen dann nichts mehr veraendern.
    @State private var hasSaved = false
    @State private var isFinished = false
    @State private var showingDiscardConfirm = false
    @State private var saveErrorMessage: String?

    @State private var prerollRemaining: Int
    private let prerollTotal: Int
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @State private var background = TimedWorkoutBackgroundRun()

    /// Wie `CircuitPlayerView.init`: "Training fortsetzen" erzeugt eine
    /// komplett neue View-Instanz fuer dieselbe Session - `session.
    /// endurancePhase` ist `nil` bis zum allerersten echten Start
    /// (`finishPreroll`, bei Vorlauf "Aus" `startWithoutPrerollIfNeeded`), ein
    /// Nicht-nil-Wert beweist also "schon gestartet".
    init(session: WorkoutSession) {
        self.session = session
        let isValid = session.modelContext != nil
        guard isValid else {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            return
        }
        if let existingPhase = session.endurancePhase {
            prerollTotal = 0
            _prerollRemaining = State(initialValue: 0)
            _phase = State(initialValue: existingPhase)
            _currentRoundNumber = State(initialValue: session.enduranceCurrentRoundNumber ?? 1)
            _roundsCompleted = State(initialValue: session.enduranceRoundsCompleted ?? 0)
            _phaseEndDate = State(initialValue: session.endurancePhaseEndDate)
            _pausedRemainingSeconds = State(initialValue: session.endurancePausedRemainingSeconds)
            // Audit S6-01: eine laufende Pause nur uebernehmen, wenn die Session pausiert ist.
            let pause = WorkoutPauseStore.load(sessionStart: session.startTime)
            _pauseOffset = State(initialValue: pause.offset)
            _pauseStart = State(initialValue: session.endurancePausedRemainingSeconds == nil ? nil : pause.since)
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

    /// Gleiche Loeschungs-Race wie PlanEditorView/DayEditorView
    ///.
    internal var isSessionStillValid: Bool { session.modelContext != nil }

    // MARK: - Konfiguration (snapshot-first, siehe WorkoutSessionContentSnapshotFirst)

    private var totalRounds: Int { session.contentSnapshotEnduranceIntervalRounds ?? defaultEnduranceIntervalRounds() }
    private var warmupSeconds: Int { session.contentSnapshotEnduranceWarmupDurationSeconds ?? defaultEnduranceWarmupSeconds() }
    private var cooldownSeconds: Int { session.contentSnapshotEnduranceCooldownDurationSeconds ?? defaultEnduranceCooldownSeconds() }
    private var restSeconds: Int { session.contentSnapshotEnduranceRestDurationSeconds ?? defaultEnduranceRestDurationSeconds() }
    private var workDurationSeconds: Int? { session.contentSnapshotEnduranceWorkDurationSeconds }
    private var workDistanceKm: Double? { session.contentSnapshotEnduranceWorkDistanceKm }
    /// Keine automatische Distanz/Pace-Erfindung (Komponente 3): eine
    /// Belastungsphase ohne Zeit-Ziel ist ungezeitet, egal ob ein
    /// Strecken-Ziel gesetzt ist oder nicht - der User bestaetigt das Ende
    /// manuell ueber `workDoneBar`.
    private var isWorkTimed: Bool { workDurationSeconds != nil }

    private var currentPhaseTotalSeconds: Int {
        switch phase {
        case .warmup:   return max(1, warmupSeconds)
        case .rest:     return max(1, restSeconds)
        case .cooldown: return max(1, cooldownSeconds)
        case .work:     return max(1, workDurationSeconds ?? 1)
        }
    }

    /// Paket 2 (Sportart-Unterscheidung): zeigt Laufen/Radfahren statt der
    /// generischen "Intervals"-Beschriftung, sobald die Sportart bekannt
    /// ist (reuse von `TrainingTypeKind.titleKey`, keine neuen Strings
    /// noetig). Altbestand ohne Sportart (`nil`) faellt auf den bisherigen
    /// generischen Text zurueck.
    private var pillLabel: String {
        guard let sportKind = session.contentSnapshotEnduranceSportKind else {
            return String(localized: "timedWorkout.enduranceIntervals.pillLabel", bundle: .module)
        }
        return String(localized: String.LocalizationValue(sportKind.titleKey), bundle: .module)
    }

    private var phaseDisplayName: String { Self.displayName(for: phase) }

    private static func displayName(for phase: EnduranceIntervalPhase) -> String {
        switch phase {
        case .warmup:   return String(localized: "timedWorkout.enduranceIntervals.warmup", bundle: .module)
        case .work:     return String(localized: "timedWorkout.enduranceIntervals.work", bundle: .module)
        case .rest:     return String(localized: "timedWorkout.enduranceIntervals.rest", bundle: .module)
        case .cooldown: return String(localized: "timedWorkout.enduranceIntervals.cooldown", bundle: .module)
        }
    }

    private var roundContextText: String {
        String(format: String(localized: "timedWorkout.circuit.roundContext", bundle: .module), currentRoundNumber, totalRounds).uppercased(with: .current)
    }

    private var workTargetLabel: String {
        guard let km = workDistanceKm else {
            return String(localized: "timedWorkout.enduranceIntervals.openTarget", bundle: .module)
        }
        let value = km.formattedWholeOrTwoDecimals
        return "\(value) " + String(localized: "unit.km.lower", bundle: .module)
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
                } else {
                    phaseContent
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
            if prerollRemaining > 0 {
                playPrerollTone(remaining: prerollRemaining, enabled: timerSoundEnabled)
                background.beginPreroll(soundEnabled: timerSoundEnabled)
            } else {
                startWithoutPrerollIfNeeded()
                startBackground()
            }
        }
        // Muss in jedem Ausstiegspfad laufen - identische Begruendung wie
        // `CircuitPlayerView.onDisappear`.
        .onDisappear {
            guard navigation.selectedTab == .plan else { return }
            background.end()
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
            guard !isFinished else { return }
            if timerSoundEnabled, pausedRemainingSeconds == nil, let remaining = remainingPhaseSeconds(), (1...10).contains(remaining) {
                TimerSoundPlayer.shared.playShort()
            }
            checkPhaseElapsed()
            syncBackground()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, !hasSaved else { return }
            checkPhaseElapsed()
            syncBackground(resend: true)
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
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

    // MARK: - Hauptinhalt

    @ViewBuilder
    private var phaseContent: some View {
        if phase == .work || phase == .rest {
            DeltiqContextRow([
                DeltiqContextItem(phaseDisplayName.uppercased(with: .current), style: .accent),
                DeltiqContextItem(roundContextText, style: phase == .rest ? .neutral : .accent)
            ])
        } else {
            DeltiqContextRow([
                DeltiqContextItem(phaseDisplayName.uppercased(with: .current), style: .accent)
            ])
        }

        if let pausedRemainingSeconds {
            pausedPhaseCard(remainingSeconds: pausedRemainingSeconds)
        } else if phase == .work, !isWorkTimed {
            untimedWorkCard
        } else if let phaseEndDate {
            timedPhaseCard(endDate: phaseEndDate)
        }

        DeltiqSection {
            timedWorkoutHintRow(String(localized: String.LocalizationValue(stringLiteral: phaseHintKey), bundle: .module))
        }
    }

    private var phaseHintKey: String {
        switch phase {
        case .warmup:   return "timedWorkout.enduranceIntervals.warmupHint"
        case .cooldown: return "timedWorkout.enduranceIntervals.cooldownHint"
        case .rest:     return "timedWorkout.circuit.pauseHint"
        case .work:     return isWorkTimed ? "timedWorkout.enduranceIntervals.workTimedHint" : "timedWorkout.enduranceIntervals.workOpenHint"
        }
    }

    @ViewBuilder
    private func timedPhaseCard(endDate: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(endDate.timeIntervalSince(context.date).rounded(.up)))
            let total = currentPhaseTotalSeconds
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
                    Text(phaseDisplayName)
                        // Apples iOS-Minimum von 11pt (typography.md).
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(1.0)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func pausedPhaseCard(remainingSeconds: Int) -> some View {
        DeltiqCard(accentEdge: true) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(Color.Deltiq.fill, lineWidth: 11)
                    Text("\(remainingSeconds)")
                        .font(.system(size: 56, weight: .heavy))
                        .fitnessNumberStyle()
                        .foregroundStyle(Color.primary)
                }
                .frame(width: 200, height: 200)
                Text("timedWorkout.enduranceIntervals.paused", bundle: .module)
                    // Apples iOS-Minimum von 11pt (typography.md).
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.0)
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Ungezeitete Belastung (Strecke/offen): kein Ring, keine erfundene
    /// Distanz/Pace - nur das konfigurierte Ziel als Info, bis der User
    /// manuell "Fertig" bestaetigt (`workDoneBar`).
    private var untimedWorkCard: some View {
        DeltiqCard(accentEdge: true) {
            VStack(spacing: 8) {
                Image(systemName: session.contentSnapshotEnduranceSportKind == .cycling ? "figure.outdoor.cycle" : "figure.run")
                    .font(.system(size: 56, weight: .heavy))
                    .foregroundStyle(Color.primary)
                Text(workTargetLabel)
                    // Apples iOS-Minimum von 11pt (typography.md).
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.0)
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    // MARK: - Fusszeile

    @ViewBuilder
    private var bottomBar: some View {
        if prerollRemaining > 0 {
            timedWorkoutPrerollStartBar { finishPreroll() }
        } else if phase == .work, !isWorkTimed {
            workDoneBar
        } else if pausedRemainingSeconds != nil {
            pausedActionBar
        } else {
            timedActionBar
        }
    }

    private var workDoneBar: some View {
        Button {
            advancePhase(skipped: false)
        } label: {
            Text("timedWorkout.enduranceIntervals.workDone", bundle: .module)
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

    private var timedActionBar: some View {
        HStack(spacing: 12) {
            Button {
                pausePhase()
            } label: {
                Text("timedWorkout.enduranceIntervals.pause", bundle: .module)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()

            Button {
                advancePhase(skipped: true)
            } label: {
                Text("timedWorkout.enduranceIntervals.skip", bundle: .module)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }

    private var pausedActionBar: some View {
        HStack(spacing: 12) {
            Button {
                resumePhase()
            } label: {
                Text("timedWorkout.enduranceIntervals.resume", bundle: .module)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()

            Button {
                advancePhase(skipped: true)
            } label: {
                Text("timedWorkout.enduranceIntervals.skip", bundle: .module)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.Deltiq.surface.ignoresSafeArea(edges: .bottom))
    }

    /// Punkte-Menue, identisches Muster zu `CircuitPlayerView.sessionMenuAction`.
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

    // MARK: - Phasenlogik

    /// Uebergang von Vorlauf in den echten Lauf - `session.endurancePhase`
    /// ist bis hierher `nil`, `beginPhase(.warmup)` setzt ihn zuverlaessig.
    private func finishPreroll() {
        prerollRemaining = 0
        finishTimedWorkoutPreroll(
            session: session, modelContext: modelContext, timerSoundEnabled: timerSoundEnabled,
            saveErrorMessage: $saveErrorMessage,
            markStarted: {
                roundsCompleted = 0
                session.enduranceRoundsCompleted = 0
            },
            afterSave: {
                beginPhase(.warmup)
                startBackground()
            }
        )
    }

    /// Vorlauf "Aus": `finishPreroll` laeuft nie, ohne das hier liefe das Aufwaermen ohne Uhr.
    private func startWithoutPrerollIfNeeded() {
        guard session.endurancePhase == nil else { return }
        session.enduranceRoundsCompleted = 0
        beginPhase(.warmup)
    }

    /// Startet einen Abschnitt neu: setzt die Phase, berechnet (falls
    /// gezeitet) einen neuen Wanduhr-Anker und speichert sofort - identisches
    /// "nach jeder Mutation speichern"-Muster wie `CircuitPlayerView.
    /// beginRest()` (TestingBot-Regressionscheck Block B).
    private func beginPhase(_ newPhase: EnduranceIntervalPhase, from anchor: Date = Date()) {
        phase = newPhase
        session.endurancePhase = newPhase
        pausedRemainingSeconds = nil
        session.endurancePausedRemainingSeconds = nil
        // "Skip" ist auch waehrend einer laufenden Pause tappbar
        // (`pausedActionBar`) - ohne das hier zu schliessen bliebe
        // `pauseStart` vom VERLASSENEN Abschnitt offen, waehrend die neue
        // Phase bereits aktiv (nicht pausiert) weiterlaeuft. `saveNow()`
        // wuerde dann bei der naechsten Pause-Berechnung die GESAMTE Zeit
        // seit diesem laengst beendeten Pausenstart als Pausenzeit zaehlen -
        // dieselbe Finalisierung wie in `resumePhase()`.
        if let start = pauseStart {
            pauseOffset += Date().timeIntervalSince(start)
            pauseStart = nil
            storePause()
        }
        if newPhase == .work {
            session.enduranceCurrentRoundNumber = currentRoundNumber
        }
        switch newPhase {
        case .warmup:
            phaseEndDate = anchor.addingTimeInterval(TimeInterval(max(0, warmupSeconds)))
        case .rest:
            phaseEndDate = anchor.addingTimeInterval(TimeInterval(max(1, restSeconds)))
        case .cooldown:
            phaseEndDate = anchor.addingTimeInterval(TimeInterval(max(0, cooldownSeconds)))
        case .work:
            phaseEndDate = workDurationSeconds.map { anchor.addingTimeInterval(TimeInterval($0)) }
        }
        session.endurancePhaseEndDate = phaseEndDate
        // Fehler sichtbar machen, Phasen-Uebergang selbst NICHT
        // zurueckgesetzt.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        // Nachgeholte Wechsel von vorhin bleiben stumm (Review TR1-01).
        if Date().timeIntervalSince(anchor) <= 2 {
            DeltiqHaptics.timerNotify(.warning)
            if timerSoundEnabled {
                TimerSoundPlayer.shared.playLong()
            }
        }
        syncBackground()
        planPhaseSignals()
    }

    /// Gemeinsamer Uebergangs-Pfad fuer natuerlich abgelaufene UND manuell
    /// beendete Abschnitte. `skipped` ist bei einer GEZEITETEN Phase immer
    /// `true`, wenn die Phase vor Ablauf manuell beendet wurde (der Timer
    /// haette sonst schon selbst `checkPhaseElapsed()` ausgeloest) - bei
    /// einer UNGEZEITETEN Belastungsphase bedeutet der manuelle "Fertig"-
    /// Knopf dagegen die regulaere, einzig moegliche Art, sie zu beenden
    /// (siehe `workDoneBar`), also `skipped: false` (Komponente 3: nur
    /// tatsaechlich uebersprungene Abschnitte duerfen nicht als vollstaendig
    /// absolviert gelten).
    private func advancePhase(skipped: Bool, endedAt: Date = Date()) {
        switch phase {
        case .warmup:
            session.enduranceWarmupSkipped = skipped
            beginPhase(.work, from: endedAt)
        case .work:
            if !skipped {
                roundsCompleted += 1
                session.enduranceRoundsCompleted = roundsCompleted
            }
            // Fehler sichtbar machen, die gezaehlte Runde aber
            // NICHT zurueckdrehen (real geschafft).
            do {
                try modelContext.save()
            } catch {
                showTimedWorkoutSaveErrorToast($saveErrorMessage)
            }
            beginPhase(.rest, from: endedAt)
        case .rest:
            if currentRoundNumber >= totalRounds {
                beginPhase(.cooldown, from: endedAt)
            } else {
                currentRoundNumber += 1
                session.enduranceCurrentRoundNumber = currentRoundNumber
                beginPhase(.work, from: endedAt)
            }
        case .cooldown:
            session.enduranceCooldownSkipped = skipped
            isFinished = true
            finishedAt = endedAt
            saveNow()
        }
    }

    private func pausePhase() {
        guard let phaseEndDate, pausedRemainingSeconds == nil else { return }
        let remaining = max(0, Int(phaseEndDate.timeIntervalSinceNow.rounded(.up)))
        pausedRemainingSeconds = remaining
        session.endurancePausedRemainingSeconds = remaining
        self.phaseEndDate = nil
        session.endurancePhaseEndDate = nil
        pauseStart = Date()
        storePause()
        // Fehler sichtbar machen, Pause selbst NICHT zurueckgesetzt.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        DeltiqHaptics.timerNotify(.success)
        syncBackground()
        planPhaseSignals()
    }

    private func resumePhase() {
        guard let pausedRemainingSeconds else { return }
        let end = Date().addingTimeInterval(TimeInterval(pausedRemainingSeconds))
        phaseEndDate = end
        session.endurancePhaseEndDate = end
        self.pausedRemainingSeconds = nil
        session.endurancePausedRemainingSeconds = nil
        if let start = pauseStart {
            pauseOffset += Date().timeIntervalSince(start)
            pauseStart = nil
            storePause()
        }
        // Fehler sichtbar machen, Fortsetzen selbst NICHT
        // zurueckgesetzt.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        DeltiqHaptics.timerNotify(.success)
        syncBackground()
        planPhaseSignals()
    }

    private func remainingPhaseSeconds(at now: Date = Date()) -> Int? {
        guard let phaseEndDate else { return nil }
        return max(0, Int(phaseEndDate.timeIntervalSince(now).rounded(.up)))
    }

    /// `!isFinished` zuerst, sonst feuert ein harmloses
    /// Sperrbildschirm-Auf/Zu NACH dem natuerlichen Ende (`.onChange(of:
    /// scenePhase)` unten hat keinen eigenen `isFinished`-Guard) erneut auf
    /// den laengst vergangenen `phaseEndDate`-Anker und ruft `advancePhase`
    /// ein zweites Mal - doppelter PersonalRecordEntry, doppelte
    /// HealthKit-Schreibung, doppelte Summary-Route. Gleiches Muster wie
    /// `TimedWorkoutPlayerView`s `checkCapReached()`/`resyncMinuteState()`.
    private func checkPhaseElapsed() {
        guard !isFinished, pausedRemainingSeconds == nil else { return }
        // Ohne Hintergrundton steht der Takt bei gesperrtem Bildschirm: alle abgelaufenen Abschnitte nachholen, jeden ab
        // dem Ende des vorigen, sonst verschiebt sich der ganze Ablauf (Review TR1-01).
        while !isFinished, let end = phaseEndDate, end <= Date() {
            advancePhase(skipped: false, endedAt: end)
        }
    }

    // MARK: - Hintergrund-Lauf (stilles Audio + Live Activity)

    private func startBackground() {
        background.begin(for: session, format: .enduranceIntervals, soundEnabled: timerSoundEnabled)
        syncBackground()
        planPhaseSignals()
    }

    /// Review TR1-04: ohne laufendes Hintergrund-Audio melden Mitteilungen die kommenden Abschnitte. Pausiert,
    /// in einer Belastung ohne Dauer oder fertig: der Aufruf raeumt sie ab.
    private func planPhaseSignals() {
        var signals: [ReminderScheduler.TimerSignal] = []
        if timerSoundEnabled, !isFinished, let phaseEndDate, phaseEndDate > Date() {
            signals = IntervalSequence.signals(
                from: IntervalSequence.Step(phase: phase, round: currentRoundNumber),
                remainingSeconds: Int(phaseEndDate.timeIntervalSinceNow.rounded(.up)),
                totalRounds: totalRounds,
                workSeconds: workDurationSeconds, restSeconds: restSeconds, cooldownSeconds: cooldownSeconds
            ).map { signal in
                ReminderScheduler.TimerSignal(
                    delaySeconds: signal.delaySeconds,
                    title: signal.next.map { Self.displayName(for: $0.phase) }
                        ?? String(localized: "timedWorkout.forTime.finishedLabel", bundle: .module),
                    body: signalBody(signal.next)
                )
            }
        }
        background.planFallbackSignals(signals)
    }

    private func signalBody(_ next: IntervalSequence.Step?) -> String {
        guard let next, next.phase == .work || next.phase == .rest else { return session.displayDayName }
        return String(
            format: String(localized: "timedWorkout.circuit.roundContext", bundle: .module), next.round, totalRounds
        )
    }

    private func syncBackground(resend: Bool = false) {
        background.sync(
            TimedLiveContent.enduranceIntervals(
                // Review TR1-12: beendete Pausen zaehlen nicht zur Gesamtzeit.
                anchor: session.startTime.addingTimeInterval(pauseOffset),
                currentPhase: phase,
                phaseEndDate: phaseEndDate,
                pausedRemainingSeconds: pausedRemainingSeconds,
                phaseDurationSeconds: currentPhaseTotalSeconds,
                roundNumber: currentRoundNumber,
                totalRounds: totalRounds,
                isFinished: isFinished,
                now: Date()
            ),
            resend: resend,
            pausedSince: pauseStart
        )
    }

    // MARK: - Speichern/Verwerfen

    private func saveNow() {
        // Audit-Fix Modul 20 (wie AMRAP/EMOM/ForTime/Circuit): das Menu ist
        // auch waehrend des Vorlaufs aktiv, der echte Lauf hat dann aber noch
        // nicht begonnen.
        guard prerollRemaining == 0 else { return }
        guard !hasSaved else { return }
        session.endurancePhase = phase
        session.enduranceCurrentRoundNumber = currentRoundNumber
        session.enduranceRoundsCompleted = roundsCompleted
        session.completedTarget = isFinished
        session.timeFormatSnapshot = .enduranceIntervals
        if !finishTimedSession(
            session, modelContext: modelContext, healthKit: healthKit,
            prNotifications: prNotifications, navigation: navigation,
            prCelebrationsEnabled: prCelebrationsEnabled,
            pausedSeconds: pauseOffset + (pauseStart.map { Date().timeIntervalSince($0) } ?? 0),
            endTime: finishedAt ?? Date()
        ) {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        } else {
            hasSaved = true
        }
    }
}
#endif
